// Tmux.swift — ALL-TMUX: every Ghostty window runs tmux (this Mac: one session per window, or the one shared session;
// windows showing the remote Mac's tmux over ssh: that Mac's tmux title passes through).
// One `tmux list-windows -a` per Mac (+ the live Claude session files) gives, per Ghostty window:
// its tmux session, the session's windows (the "tabs"), and busy / done / needs-you from the chats in them.
// Pure functions here (tested in tests/tests.swift); the polling lives in Model.refreshChatsAsync.
import Foundation

/// One tmux window, as seen from one session (grouped sessions list the same @id under each name).
struct TmuxWin: Equatable {
    let session: String
    let windowId: String     // "@12"
    let active: Bool         // the session's current window (what its Ghostty window shows)
    let gibson: String       // the @gibson_title user option ("" = none): replaces "#S · #W" in the title
    let name: String         // #W
    let paneTitle: String    // #T of the active pane (Claude Code puts the chat's name here)
    var index: Int = 0       // #I (V13: the hover lists the session's windows in this order)
    var path: String = ""    // #{pane_current_path} of the active pane (0.4.2: the title bar folder; Ghostty's own is the outer shell's "~")
    var cmd: String = ""     // 0.7.14: #{pane_current_command} of the active pane ("codex" = a GPT chat)
}

/// V13: one tmux window as the hover pop-up lists it (tmux keeps its own bar; this list is read-only).
struct TmuxTab: Equatable {
    let index: Int
    let name: String
    let active: Bool
    let status: String       // ask | busy | "" (the chats in THIS tmux window)
}

/// What one Mac's tmux looks like right now (local, or the remote Mac over the one ssh poll).
struct TmuxSnap {
    var wins: [TmuxWin] = []
    var chats: [ChatSession] = []     // live chats with a `tmux` field ("<session>:@w.%p")
    var oneCreated = ""               // 0.6.0: #{session_created} of the one-window session ("" = none / not asked)
    var ctx: [String: CtxInfo] = [:]  // 0.6.0: sid → context fullness (remote: from the poll; local: CtxReader)
}

let TMUX_SEP = "\u{1F}"   // unit separator: never in session / window names or titles
/// `tmux list-windows -a -F` format matching parseTmuxWindows.
let TMUX_LIST_FMT = ["#{session_name}", "#{window_id}", "#{window_active}", "#{@gibson_title}", "#{window_name}", "#{window_index}", "#{pane_current_path}", "#{pane_current_command}", "#{pane_title}"].joined(separator: TMUX_SEP)

func parseTmuxWindows(_ out: String) -> [TmuxWin] {
    out.split(separator: "\n").compactMap { line in
        let f = line.components(separatedBy: TMUX_SEP)
        guard f.count >= 7, !f[0].isEmpty, f[1].hasPrefix("@"), let ix = Int(f[5]) else { return nil }
        // 8 fields = with pane_current_path (0.4.2); 7 = the older list without it
        // 0.7.14: 9+ fields = with pane_current_command before the title (the title is always last)
        let hasPath = f.count >= 8, hasCmd = f.count >= 9
        return TmuxWin(session: f[0], windowId: f[1], active: f[2] == "1", gibson: f[3], name: f[4],
                       paneTitle: f[(hasCmd ? 8 : hasPath ? 7 : 6)...].joined(separator: TMUX_SEP), index: ix, path: hasPath ? f[6] : "",
                       cmd: hasCmd ? f[7] : "")
    }
}

/// 0.4.4: `tmux list-clients -F "#{client_tty}<SEP>#{session_name}"` → session → client ttys.
let TMUX_CLIENTS_FMT = "#{client_tty}" + TMUX_SEP + "#{session_name}"
func parseTmuxClients(_ out: String) -> [String: [String]] {
    var m: [String: [String]] = [:]
    for line in out.split(separator: "\n") {
        let f = line.components(separatedBy: TMUX_SEP)
        guard f.count == 2, f[0].hasPrefix("/dev/"), !f[1].isEmpty else { continue }
        m[f[1], default: []].append(f[0])
    }
    return m
}

/// The tmux client tty of a session = the tty of the Ghostty terminal showing it (one session per Ghostty
/// window / tab). Only when exactly one client shows that session (two = can't tell which tab).
func ttyFor(session: String?, clients: [String: [String]]) -> String? {
    guard let s = session, let ts = clients[s], ts.count == 1, ts[0].hasPrefix("/dev/") else { return nil }
    return ts[0]
}

// MARK: 0.5.3 last seen (a plain tab in use said "quiet 13 days" = its start time)
/// Newest of the chat's signs of life, never in the future. nil/0 = that sign is unknown.
/// The file signs move in 30 s steps: a busy chat writes its tty all the time, and a new value every 2 s poll would
/// redraw + save every busy entry (review 0.5.3). Status changes stay exact.
func chatLastSeen(statusAt: Int64, transcriptAt: Int64?, ttyAt: Int64?, now: Int64) -> Int64 {
    let step: Int64 = 30_000
    let files = max(transcriptAt ?? 0, ttyAt ?? 0) / step * step
    return min(max(statusAt, files), max(now, statusAt))
}
/// Claude Code's project folder name for a cwd: every character that isn't A-Z a-z 0-9 becomes "-".
func claudeProjectDir(_ cwd: String) -> String {
    String(cwd.unicodeScalars.map { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) ? Character($0) : "-" })
}
func mtimeMs(_ path: String) -> Int64? {
    var st = stat()
    guard stat(path, &st) == 0 else { return nil }
    return Int64(st.st_mtimespec.tv_sec) * 1000 + Int64(st.st_mtimespec.tv_nsec) / 1_000_000
}
private let transcriptLock = NSLock()
private var transcriptPaths: [String: String] = [:]
private var transcriptMiss: [String: Date] = [:]      // no file yet (new chat): don't rescan every folder each poll
/// ~/.claude/projects/<dir>/<sessionId>.jsonl mtime. The cwd's folder first; else one scan of every project folder
/// (cached per session; a chat that `cd`s or was resumed elsewhere still finds its file).
func transcriptMtimeMs(session: String, cwd: String, root: String = NSHomeDirectory() + "/.claude/projects") -> Int64? {
    transcriptFile(session: session, cwd: cwd, root: root).flatMap(mtimeMs)
}
/// 0.6.0: the transcript path itself (same cache as the mtime lookup).
func transcriptFile(session: String, cwd: String, root: String = NSHomeDirectory() + "/.claude/projects") -> String? {
    guard !session.isEmpty, !session.contains("/"), !session.hasPrefix(".") else { return nil }
    let key = root + "\t" + session
    transcriptLock.lock(); let cached = transcriptPaths[key], missAt = transcriptMiss[key]; transcriptLock.unlock()
    if let p = cached, mtimeMs(p) != nil { return p }
    var found: String?
    let first = root + "/" + claudeProjectDir(cwd) + "/" + session + ".jsonl"
    if mtimeMs(first) != nil { found = first }
    else if let m = missAt, Date().timeIntervalSince(m) < 30 { return nil }      // scanned < 30 s ago, nothing then
    else if let dirs = try? FileManager.default.contentsOfDirectory(atPath: root) {
        found = dirs.lazy.map { root + "/" + $0 + "/" + session + ".jsonl" }.first { mtimeMs($0) != nil }
    }
    transcriptLock.lock()
    if transcriptPaths.count > 500 { transcriptPaths.removeAll() }; if transcriptMiss.count > 500 { transcriptMiss.removeAll() }
    if let f = found { transcriptPaths[key] = f; transcriptMiss[key] = nil } else { transcriptMiss[key] = Date() }
    transcriptLock.unlock()
    return found
}
/// The controlling terminal of a process ("/dev/ttys004"), nil if none.
func ttyPath(pid: Int32) -> String? {
    var info = kinfo_proc(); var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    let dev = info.kp_eproc.e_tdev
    guard dev != -1 else { return nil }
    var buf = [CChar](repeating: 0, count: 64)                 // devname_r: readSessions runs off the main thread
    guard let n = devname_r(dev, S_IFCHR, &buf, Int32(buf.count)) else { return nil }
    let name = String(cString: n)
    return name.isEmpty || name == "??" ? nil : "/dev/" + name
}

/// One ~/.claude/sessions/<pid>.json (already known to be live) → a chat. nil if it isn't a chat file.
func parseSessionJSON(_ d: Data) -> ChatSession? {
    guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let pid = (j["pid"] as? NSNumber)?.int32Value, let sid = j["sessionId"] as? String, let cwd = j["cwd"] as? String else { return nil }
    return ChatSession(pid: pid, session: sid, cwd: cwd, status: (j["status"] as? String) ?? "",
                       statusAt: (j["statusUpdatedAt"] as? NSNumber)?.int64Value ?? 0, name: (j["name"] as? String) ?? "",
                       tmux: (j["tmux"] as? String) ?? "")
}

/// "@12" from a chat's tmux field "<session>:@12.%40".
func chatWindowId(_ tmux: String) -> String? {
    guard let c = tmux.range(of: ":@", options: .backwards) else { return nil }
    let rest = tmux[tmux.index(after: c.lowerBound)...]
    let id = rest.split(separator: ".").first.map(String.init) ?? ""
    return id.count > 1 ? id : nil
}

/// The " — host" every tmux title ends with (both Macs' set-titles-string).
func titleHost(_ raw: String) -> String? {
    guard let r = raw.range(of: " — ", options: .backwards) else { return nil }
    let h = String(raw[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    return h.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil ? h : nil
}

/// A Ghostty window title → its tmux session, using that Mac's windows:
/// "#S · #W — #h" → S (if tmux knows S); "<@gibson_title> — #h" → the one session showing that title. Else nil.
func tmuxSession(title raw: String, wins: [TmuxWin]) -> String? {
    if let t = parseTmuxTitle(raw), wins.contains(where: { $0.session == t.session }) { return t.session }
    guard let r = raw.range(of: " — ", options: .backwards) else { return nil }
    let head = cleanTitle(String(raw[..<r.lowerBound]))
    guard !head.isEmpty else { return nil }
    let hits = Set(wins.filter { $0.active && !$0.gibson.isEmpty && cleanTitle($0.gibson) == head }.map { $0.session })
    if hits.count == 1 { return hits.first }
    // 0.4.2: right after a tmux window switch (tw1 -> tw0) the last poll still has the OLD window marked active, so the
    // active-only match failed and the title bar said "no tmux" until the next change. Any window with that title counts
    // too, as long as it points at one session only.
    let any = Set(wins.filter { !$0.gibson.isEmpty && cleanTitle($0.gibson) == head }.map { $0.session })
    return hits.isEmpty && any.count == 1 ? any.first : nil
}

/// Busy / done / needs-you for one Ghostty window = ALL the chats in its tmux session's windows
/// (a chat in a background tmux window still counts: "needs you" is never hidden behind a tmux tab).
struct TmuxActivity: Equatable {
    let status: String       // ask | busy | idle | none (no chat in the session)
    let chat: String?        // the chat on screen (active window), else the only chat, else the latest one
    let onScreen: String?    // only the chat in the window on screen (Peek reads this, else the screen itself)
    let chatPid: Int32?
    let at: Int64            // newest status change
    let winCount: Int        // tmux windows in the session (= the Ghostty window's "tabs")
    let activeName: String   // #W of the window on screen
    let paneTitle: String    // #T of the pane on screen
    var tabs: [TmuxTab] = [] // V13: the session's windows by index (hover list)
    var path: String = ""    // 0.4.2: folder of the pane on screen ("" = unknown)
}

func tmuxActivity(session s: String, snap: TmuxSnap) -> TmuxActivity {
    let ws = snap.wins.filter { $0.session == s }
    let ids = Set(ws.map { $0.windowId })
    let act = ws.first { $0.active }
    let cs = snap.chats.filter { chatWindowId($0.tmux).map(ids.contains) ?? false }
    let st = cs.isEmpty ? "none" : cs.contains { $0.status == "waiting" } ? "ask" : cs.contains { $0.status == "busy" } ? "busy"
        : cs.allSatisfy { $0.status == "idle" } ? "idle" : "unknown"
    let onScreen = cs.filter { chatWindowId($0.tmux) == act?.windowId }
    let pick = onScreen.count == 1 ? onScreen[0] : cs.count == 1 ? cs[0] : cs.max { $0.statusAt < $1.statusAt }
    return TmuxActivity(status: st, chat: pick?.session, onScreen: onScreen.count == 1 ? onScreen[0].session : nil, chatPid: pick?.pid, at: cs.map { $0.lastSeen }.max() ?? 0,
                        winCount: ws.count, activeName: act?.name ?? "", paneTitle: act?.paneTitle ?? "",
                        tabs: ws.sorted { $0.index < $1.index }.map { w in
                            let here = cs.filter { chatWindowId($0.tmux) == w.windowId }
                            return TmuxTab(index: w.index, name: w.name, active: w.active,
                                           status: here.contains { $0.status == "waiting" } ? "ask" : here.contains { $0.status == "busy" } ? "busy" : "") },
                        path: act?.path ?? "")
}

/// Block name for a tmux window (the user's rename wins, decided by the caller):
/// named session ("bbb-drums") → "bbb-drums · claude" (host dropped, it shows as the machine);
/// numbered session (one per Ghostty window) → the pane title Claude / the shell set, else the window name.
func tmuxDisplayName(session s: String, window w: String, paneTitle: String, host: String) -> String {
    let numbered = !s.isEmpty && s.allSatisfy(\.isNumber)
    if !numbered { return w.isEmpty ? s : "\(s) · \(w)" }
    let pt = cleanTitle(paneTitle)
    let hostish = pt.isEmpty || pt.lowercased() == host.lowercased() || pt.lowercased().hasPrefix(host.lowercased() + ".")
    return hostish ? (w.isEmpty ? s : w) : pt
}

/// The remote script for the one ssh poll: tmux windows, a marker line, then each LIVE session file on one line.
func tmuxRemoteScript() -> String {
    "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; tmux list-windows -a -F '\(TMUX_LIST_FMT)' 2>/dev/null; echo '@@SW1@@'; " +
    "for f in ~/.claude/sessions/*.json; do p=${f##*/}; p=${p%.json}; case $p in *[!0-9]*) continue;; esac; " +
    "kill -0 \"$p\" 2>/dev/null && { tr -d '\\n' < \"$f\"; echo; }; done; " + ctxRemoteScriptPart() + "; exit 0"
}

func parseRemoteSnap(_ out: String) -> TmuxSnap? {
    let m = out.hasPrefix("@@SW1@@\n") ? out.range(of: "@@SW1@@\n") : out.range(of: "\n@@SW1@@\n")
    guard let r = m ?? (out.hasSuffix("\n@@SW1@@") || out == "@@SW1@@" ? out.range(of: "@@SW1@@", options: .backwards) : nil) else { return nil }
    var s = TmuxSnap()
    s.wins = parseTmuxWindows(String(out[..<r.lowerBound]))
    let rest = out[r.upperBound...].split(separator: "\n")
    s.chats = rest.filter { !$0.hasPrefix("@@CTX@@") }.compactMap { parseSessionJSON(Data($0.utf8)) }.filter { !$0.tmux.isEmpty }
    for l in rest { if let (sid, c) = parseCtxLine(l) { s.ctx[sid] = c } }      // 0.6.0
    return s
}

/// Is a title's host this Mac? (#h = short host name)
/// Both names read ONCE (ProcessInfo.hostName can wait on DNS): never on every poll.
private let LOCAL_NAMES: (host: String, computer: String) = (ProcessInfo.processInfo.hostName.lowercased(),
    computerName().lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: " ", with: "-"))
func isLocalHost(_ host: String) -> Bool {
    let h = host.lowercased(), mine = LOCAL_NAMES.host
    return mine == h || mine.hasPrefix(h + ".") || LOCAL_NAMES.computer == h
}
/// Machine id for a host name: Config.remote only for the configured remote Mac, else Config.local.
func machineFor(host: String) -> String { !isLocalHost(host) && Config.shared.isRemoteHost(host) ? Config.remote : Config.local }

/// The ssh target (`remote.ssh`), only when it names the title's host (short names match, or one of `remote.hosts`
/// when it is the configured target). A title never picks the host.
func sshHostFor(target: String?, titleHost h: String) -> String? {
    guard let t = target, !t.isEmpty, !t.hasPrefix("-") else { return nil }
    let short = { (x: String) in x.lowercased().split(separator: ".").first.map(String.init) ?? "" }
    let tail = short(t.split(separator: "@").last.map(String.init) ?? t)
    if tail == short(h) { return t }
    return t == Config.shared.remoteSSH && Config.shared.isRemoteHost(h) ? t : nil
}

// MARK: 0.5.2 rename: the user's name also goes on the tmux window, and tmux stops renaming it.
/// tmux expands formats in a new window name (`#(cmd)` RUNS cmd) and a trailing `;` ends the command:
/// `#` → `##`, a trailing `;` → `\;`. Control characters dropped, 80 characters max (the same cap as the stored name).
func tmuxEscapeName(_ raw: String) -> String {
    var s = String(String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(80))
    s = s.replacingOccurrences(of: "#", with: "##")
    if s.hasSuffix(";") { s = String(s.dropLast()) + "\\;" }
    return s
}
/// One tmux call. name = the new name; nil / blank = give the window back to tmux (automatic-rename follows the global again).
func tmuxRenameArgs(window w: String, name: String?) -> [String] {
    let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    if n.isEmpty { return ["set-option", "-w", "-u", "-t", w, "automatic-rename"] }
    return ["rename-window", "-t", w, "--", tmuxEscapeName(n), ";", "set-option", "-w", "-t", w, "automatic-rename", "off"]
}
/// Single-quote for the remote shell (the ssh command line).
func shQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
/// The tmux window an entry shows right now: its session's ACTIVE window (ids like "@12" are unique per tmux server).
func tmuxActiveWindow(session: String, wins: [TmuxWin]) -> String? {
    wins.first { $0.session == session && $0.active }?.windowId
}
