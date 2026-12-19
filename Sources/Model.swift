// Model.swift — the window model: entries, scanning (AX current Space + CG every Space), binding ladder,
// chat links (Claude Code session files), activity, focus/heat, and THE one order engine.
// Gate v2 rules baked in: AX sees the current Space only → off-Space windows come from the CG list + Space ids;
// frames from AX; CG never read sooner than 100 ms after a move; chats ↔ windows by folder (AXDocument), ties stay unknown.
import AppKit
import ApplicationServices

struct AXWin {
    let el: AXUIElement
    let pid: pid_t
    let wid: CGWindowID
    let title: String
    let frame: CGRect?
    let fullScreen: Bool
    let folder: String?
    let isTab: Bool
    let tabGroup: String?
}

struct ChatSession { let pid: Int32; let session: String; let cwd: String; var status: String; let statusAt: Int64; let name: String; var tmux: String = ""
    /// 0.5.3: newest sign of life (ms): status change, transcript write or terminal output (local chats only; 0 = unknown)
    var seenAt: Int64 = 0
    var lastSeen: Int64 { max(statusAt, seenAt) }
    /// 0.7.0: `agent` in the session file (the agent name for an agent job; "" = a plain chat)
    var agent: String = "" }

// MARK: 0.7.0 title bar facts (about / kw)
/// The chat's last finished reply from the END of its transcript (main chain, assistant text blocks). Plain text:
/// markdown marks out, whitespace collapsed, ≤ 200 characters. nil = none in this tail.
func lastAssistantText(tail: Data) -> String? {
    let nl = UInt8(ascii: "\n")
    var end = tail.endIndex
    while end > tail.startIndex {
        let start = tail[..<end].lastIndex(of: nl).map { $0 + 1 } ?? tail.startIndex
        let line = tail[start..<end]
        end = start > tail.startIndex ? start - 1 : tail.startIndex
        if line.count < 20 || line.range(of: Data("\"assistant\"".utf8)) == nil { continue }
        guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any], j["type"] as? String == "assistant",
              (j["isSidechain"] as? Bool) != true, let msg = j["message"] as? [String: Any] else { continue }
        var text = ""
        if let c = msg["content"] as? [[String: Any]] { text = c.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ") }
        else if let c = msg["content"] as? String { text = c }
        if let t = plainAbout(text) { return t }
    }
    return nil
}
func plainAbout(_ raw: String, max n: Int = 200) -> String? {
    var lines: [String] = []
    for l in raw.split(whereSeparator: \.isNewline) {
        var x = l.trimmingCharacters(in: .whitespaces)
        if x.hasPrefix("```") || x.range(of: #"^\|?[\s:|-]+\|?$"#, options: .regularExpression) != nil && x.contains("-") { continue }   // fences, table rules
        x = x.replacingOccurrences(of: #"^(#{1,6}\s+|[-*+]\s+|>\s*)"#, with: "", options: .regularExpression)
        lines.append(x)
    }
    var t = lines.joined(separator: " ")
    for m in ["**", "__", "`"] { t = t.replacingOccurrences(of: m, with: "") }
    t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    if t.isEmpty { return nil }
    if t.count > n { t = String(t.prefix(n - 1)).trimmingCharacters(in: .whitespaces) + "…" }
    return t
}
/// The last 256 KB of a file (the transcript tail).
func fileTail(_ path: String, bytes: Int = 262_144) -> Data? {
    guard let h = FileHandle(forReadingAtPath: path) else { return nil }
    defer { try? h.close() }
    let size = (try? h.seekToEnd()) ?? 0
    try? h.seek(toOffset: size > UInt64(bytes) ? size - UInt64(bytes) : 0)
    return try? h.readToEnd()
}
/// Title bar keywords: folder name, then the git repo's name if it's different. Max 2. Home = "~".
func folderKeywords(path: String, local: Bool, home: String = NSHomeDirectory(), gitTop: (String) -> String?) -> [String] {
    let p = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
    if p.isEmpty { return [] }
    if p == home || p == "~" { return ["~"] }
    let base = (p as NSString).lastPathComponent
    var out = base.isEmpty ? [] : [base]
    if local, let top = gitTop(p) { let r = (top as NSString).lastPathComponent; if !r.isEmpty && r != base { out.append(r) } }
    return Array(out.prefix(2))
}
/// The folder holding `.git` at or above `path` (stops at the home folder / root). nil = not in a repo.
func gitTopLevel(_ path: String, home: String = NSHomeDirectory()) -> String? {
    let fm = FileManager.default
    var d = path
    for _ in 0..<24 {
        if fm.fileExists(atPath: d + "/.git") { return d }
        if d == home || d == "/" || d.isEmpty { return nil }
        d = (d as NSString).deletingLastPathComponent
    }
    return nil
}

/// 0.4.2 (#3): Ghostty processes alive in BOTH runs ("pid@launch" lists). Window ids stay valid inside a
/// live process, so only the windows of a new / restarted Ghostty expire. (Before: any change in the list, e.g. a second
/// Ghostty copy opened mid-run, expired ALL ids, and background tabs, which AX never lists, were closed on the next start.)
func survivingPids(old: String, new: String) -> Set<Int32> {
    let o = Set(old.split(separator: ",").map(String.init))
    return Set(new.split(separator: ",").map(String.init).filter { o.contains($0) }.compactMap { $0.split(separator: "@").first.flatMap { Int32($0) } })
}

/// 0.4.2 (#5): a Claude permission / question prompt on screen.
/// The session file says "waiting" seconds later; the screen says it at once.
func promptOnScreen(_ screen: String) -> Bool {
    let tail = screen.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.suffix(10).joined(separator: "\n")
    if tail.contains("Do you want to") || tail.contains("Do you want me to") { return true }
    return tail.range(of: #"❯\s*1\.\s"#, options: .regularExpression) != nil && tail.range(of: #"(?m)^\s*2\.\s"#, options: .regularExpression) != nil
}

/// "%40" from a chat's tmux field "<session>:@12.%40".
func chatPaneId(_ tmux: String) -> String? {
    guard let r = tmux.range(of: ".%", options: .backwards) else { return nil }
    let p = String(tmux[tmux.index(after: r.lowerBound)...])
    return p.count > 1 && p.dropFirst().allSatisfy(\.isNumber) ? p : nil
}

/// One `ps -A -o pid=,ppid=,args=` line → (pid, ppid, args).
func parsePsLine(_ line: Substring) -> (Int32, Int32, String)? {
    var rest = line.drop { $0 == " " }
    func num() -> Int32? { let n = rest.prefix { $0.isNumber }; rest = rest.dropFirst(n.count).drop { $0 == " " }; return Int32(n) }
    guard let pid = num(), let ppid = num() else { return nil }
    return (pid, ppid, String(rest))
}

/// 0.4.2 (#2): a Ghostty window whose shell runs `ssh … <remote> … tmux … -s|-t <session>` (an attach script or app)
/// but whose title doesn't carry "— <remote host>". chain = args of the ssh process, then its parents (up to Ghostty).
/// The ssh destination must be the configured remote Mac (the target's host, or one of `remote.hosts`).
/// Returns the remote.ssh host's short name (so sshHostFor matches) and the tmux session if the args name one.
func sshTmuxHint(chain: [String], peekTarget: String?) -> (host: String, session: String?)? {
    guard let t = peekTarget, !t.isEmpty, !t.hasPrefix("-"), let ssh = chain.first else { return nil }
    let short = { (x: String) in (x.split(separator: "@").last.map(String.init) ?? x).lowercased().split(separator: ".").first.map(String.init) ?? "" }
    let peekHost = String(t.split(separator: "@").last ?? Substring(t)).split(separator: ".").first.map(String.init) ?? t
    let toks = ssh.split(separator: " ").map(String.init)
    guard let exe = toks.first, (exe as NSString).lastPathComponent == "ssh" else { return nil }
    let withValue: Set<String> = ["-o", "-p", "-i", "-l", "-J", "-F", "-E", "-L", "-R", "-D", "-b", "-c", "-e", "-m", "-O", "-Q", "-S", "-W", "-w", "-B", "-I"]
    var i = 1, dest: String?
    while i < toks.count { let k = toks[i]; if k == "--" { i += 1; dest = i < toks.count ? toks[i] : nil; break }
        if k.hasPrefix("-") { i += withValue.contains(k) ? 2 : 1; continue }; dest = k; break }
    guard let d = dest else { return nil }
    let aliases = t == Config.shared.remoteSSH ? Config.shared.remoteHosts.map(short) : []
    guard short(d) == short(peekHost) || aliases.contains(short(d)) else { return nil }
    var sess: String?
    // only the tmux part of the command (ssh has its own -t): "… tmux new -A -s chats" / "tmux attach -t chats-2"
    for a in chain { guard let tx = a.range(of: "tmux ") else { continue }; let tail = String(a[tx.upperBound...])
        if let r = tail.range(of: #"(?:^|[\s'"])-[st]\s+['"]?[A-Za-z0-9._][A-Za-z0-9._-]*"#, options: .regularExpression) {
            sess = String(tail[r]).split(whereSeparator: { $0 == " " || $0 == "'" || $0 == "\"" }).last.map(String.init); break } }
    return (peekHost, sess)
}

/// THE order (BRIDGE.md, schema-v1 §2): pins (pin order) → live, not archived, hottest first → never-seen last (newest first).
/// An entry the pages can see: live and not archived. The snapshot only carries these, so the hover pop-up
/// must only open for these (0.4.1: a closed entry gave an empty hover box).
func isShown(_ e: Entry) -> Bool { e.state == "live" && e.archivedAt == nil }

/// 0.4.3: AX lists only the SELECTED tab of each Ghostty window; background tabs exist only as CG window ids. After a
/// restart whose saved ids were lost, keep the saved tab entries listed while Ghostty still has that many unclaimed
/// windows at the same frame (a tab group shares one frame). `ghosts` in keep order (hottest first); returns the ids kept.
func ghostTabsKept(ghosts: [(id: String, frame: CGRect)], unbound: [CGRect]) -> Set<String> {
    func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2 }
    var free = unbound, out = Set<String>()
    for g in ghosts { if let i = free.firstIndex(where: { near($0, g.frame) }) { free.remove(at: i); out.insert(g.id) } }
    return out
}

/// Same tmux session + host (numbered titles "4 · zsh" / "4 · claude": #W drifts, the session doesn't).
func sameTmuxPlace(_ a: String, _ b: String) -> Bool {
    guard let x = parseTmuxTitle(a), let y = parseTmuxTitle(b) else { return false }
    return x.session == y.session && x.host.lowercased() == y.host.lowercased()
}

func orderEntries(_ es: [Entry]) -> [Entry] {
    let live = es.filter(isShown)
    let pins = live.filter { $0.pinOrder != nil }.sorted { $0.pinOrder! < $1.pinOrder! }
    let rest = live.filter { $0.pinOrder == nil }.sorted { a, b in
        switch (a.lastFocused, b.lastFocused) {
        case let (x?, y?): return x != y ? x > y : a.createdAt > b.createdAt
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.createdAt > b.createdAt
        }
    }
    return pins + rest
}

final class Model {
    let store: Store
    let machine: String
    var entries: [String: Entry] = [:]
    var widToEntry: [CGWindowID: String] = [:]
    var axEls: [String: AXUIElement] = [:]          // live AX element per entry (current Space only)
    var current: String?
    /// Entries the scan must never close (SW1_SMOKE fake window: its wid is not a real window, and on a Mac with AX on
    /// the scan closed it, so the hover page had nothing to show = smoke FAIL).
    var keepOpen: Set<String> = []
    /// 0.4.2 (#2): host for a window whose title doesn't name it (ssh into the remote Mac's tmux). Runtime only.
    var hostOf: [String: String] = [:]
    private var lastGhosts = Set<String>()
    /// 0.5.3: when each window's title last changed (this run only), one of the plain-chat "last seen" signs
    var titleAt: [String: Int64] = [:]
    /// 0.4.4: local tmux session → client ttys (= Ghostty terminal ttys), from the 2 s poll
    var clientTTYs: [String: [String]] = [:]
    /// The Ghostty terminal tty showing this entry's local tmux session (nil = remote, plain, or ambiguous).
    func jumpTTY(_ id: String) -> String? {
        guard let ti = tmuxOf[id], isLocal(ti.host) else { return nil }
        return ttyFor(session: ti.session, clients: clientTTYs)
    }
    private var ghostMiss: [String: Int] = [:]
    private var sshHints: [pid_t: (host: String, session: String?)] = [:]
    private var lastSession = ""
    var onChange: (() -> Void)?
    var isFull: ((CGWindowID) -> Bool)?             // V11: sw1tcher full screen on (Room)
    private var lastChats: Date = .distantPast
    /// ALL-TMUX: per live entry, its tmux session + what's in it (from the last poll). Runtime only.
    var tmuxOf: [String: (session: String, host: String, act: TmuxActivity)] = [:]
    // 0.6.0 ONE WINDOW: one Ghostty window shows ONE local tmux session (Config `session`, default "sw1");
    // each of its tmux windows is its own entry (a card, a search row, a ⌥←/→ step). The Ghostty window's own entry
    // (oneHost) is hidden; focusing it = the session's active tmux window.
    let oneSession: String
    var oneHost: String?                              // entry id of the Ghostty window showing it (nil = none open: reattach on jump)
    var oneHosts = Set<String>()                      // every Ghostty window showing it (2 after a ⌘N): all hidden, oneHost = the latest focused
    var tmuxPollOK = true                             // the last local tmux list really answered (a hiccup never closes one-window entries)
    var oneWin: [String: String] = [:]               // virtual entry id → tmux window id "@12"
    var virt = Set<String>()                          // every virtual entry id (also closed ones loaded from the db)
    private var oneEmptyPolls = 0                     // 0.7.1.1: polls in a row where tmux listed no window of the one session
    static let oneEmptyLimit = 5                      // close one-window entries only after this many (one hiccup wiped all 16 cards)
    private var oneKey: [String: String] = [:]        // binding value "one:<created>:@12" → entry id
    // 0.6.0 context fullness
    var ctxBySid: [String: CtxInfo] = [:]
    let ctxReader = CtxReader()
    var ctxSetting: Int?
    var wrapOf: (String) -> Any = { _ in NSNull() }    // App: the wrap-up state per entry (WrapUp.snapshot)
    var sshTarget: String?                           // `remote.ssh` (nil = remote off): one ssh poll for all its windows
    private var remoteSnap: (at: Date, host: String, snap: TmuxSnap)?
    private var sshDownUntil = Date.distantPast
    private var remoteBusy = false
    private var lastLocal: (snap: TmuxSnap, misses: Int)?   // a tmux hiccup (timeout) keeps the last good list for 2 polls
    private var bound = Set<String>()                // bindings already written this run (skip repeat writes)
    private var savedSig: [String: String] = [:]     // last saved row per entry (write only on change)

    func bindOnce(_ id: String, _ kind: String, _ value: String) {
        let k = id + "|" + kind + "|" + value
        if !bound.contains(k), store.bind(id, kind, value) { bound.insert(k) }
    }
    func saveIfChanged(_ e: Entry) {
        let f = e.frame.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width)),\(Int($0.height))" } ?? ""
        let sig = "\(e.state)|\(e.kind)|\(e.title)|\(e.userName ?? "")|\(e.lastFocused ?? 0)|\(e.lastActivity ?? 0)|\(e.activity)|\(e.unread)|\(e.pinOrder ?? 0)|\(e.shrunk)|\(e.spaceId ?? 0)|\(e.desktopNum ?? -1)|\(f)|\(e.fullScreen)|\(e.tabGroup ?? "")|\(e.icon ?? "")"
        if savedSig[e.id] != sig { savedSig[e.id] = sig; store.save(e) }
    }
    private var lastFocusEvent: (String, Date)?

    init(store: Store) {
        self.store = store
        // the config's `session` wins; an older db setting `one.session` is used only when the config keeps the default
        let os1 = (store.setting("one.session") ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        let dbOK = os1.range(of: #"\A[A-Za-z0-9_-]{1,40}\z"#, options: .regularExpression) != nil
        oneSession = Config.shared.session != "sw1" || !dbOK ? Config.shared.session : os1
        let host = computerName()
        machine = Config.local                            // entries made here are always this Mac's
        store.ensureMachine(machine, host: host)
        for var e in store.loadEntries() { e.cleanTitle = cleanTitle(e.title); entries[e.id] = e }   // 0.4.3: re-clean (older builds kept "🔔")
        // Window ids are only valid inside one Ghostty session (macOS reuses them after a reboot / Ghostty restart).
        // Same session as last run → keep them; otherwise expire them and let the binding ladder re-find each window.
        // 0.4.2: per Ghostty process (pid@launch), not all-or-nothing; a wid counts only if a surviving process owns it now.
        let session = Model.ghosttySession()
        let keep = survivingPids(old: store.setting("ghostty.session") ?? "", new: session)
        if !keep.isEmpty {
            let owners = Model.cgOwners()
            var kept = 0, dropped = 0
            for b in store.bindings(kind: "cgwid") where b.live {
                if let w = UInt32(b.value), let p = owners[w], keep.contains(p) { widToEntry[w] = b.entry; kept += 1 } else { store.expireWindowID(b.value); dropped += 1 }
            }
            Log.w("model: window ids kept \(kept), expired \(dropped) (Ghostty pids alive in both runs: \(keep.sorted()))")
        } else { store.expireWindowIDs() }
        store.setSetting("ghostty.session", session); lastSession = session
        for b in store.bindings(kind: "tmux") where b.value.hasPrefix("one:") { virt.insert(b.entry); if b.live { oneKey[b.value] = b.entry } }
        ctxSetting = store.setting("ctx.window").flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))) }
        Log.w("model: loaded \(entries.count) entries (\(entries.values.filter { $0.state == "live" }.count) live last run), machine=\(machine)")
    }

    var ordered: [Entry] { orderEntries(entries.values.filter { !oneHosts.contains($0.id) }) }
    /// Owner pid of every window id (all Spaces).
    static func cgOwners() -> [CGWindowID: pid_t] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var out: [CGWindowID: pid_t] = [:]
        for d in list { if let n = d[kCGWindowNumber as String] as? UInt32, let p = d[kCGWindowOwnerPID as String] as? Int32 { out[n] = p } }
        return out
    }
    /// "pid@launchtime" of every running Ghostty: changes when Ghostty restarts or the Mac reboots.
    static func ghosttySession() -> String {
        ghosttyApps().map { "\($0.processIdentifier)@\(Int($0.launchDate?.timeIntervalSince1970 ?? 0))" }.sorted().joined(separator: ",")
    }

    // MARK: scan
    /// nil = AX didn't answer (timeout / error): callers must not treat that as "no windows".
    func axWindows(_ app: NSRunningApplication) -> [AXWin]? {
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.5)
        var v: AnyObject?
        let err = AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute as CFString, &v)
        if err == .noValue { return [] }
        guard err == .success, let ws = v as? [AXUIElement] else { return nil }
        var out: [AXWin] = []
        for w in ws {
            guard let wid = axWid(w) else { continue }
            let title = axString(w, kAXTitleAttribute) ?? ""
            let sub = axString(w, kAXSubroleAttribute) ?? ""
            let fr = axFrame(w)
            if sub != "AXStandardWindow" || (fr?.height ?? 0) < 100 { continue }   // junk filter (gate)
            var folder: String?
            if let doc = axString(w, "AXDocument"), let u = URL(string: doc), u.isFileURL { folder = u.path }
            // native tabs: an AXTabGroup child with 2+ tabs (gate v2 hint: each tab = its own window id) — checked live in build 1
            var isTab = false, group: String?
            for c in axChildren(w) where axString(c, kAXRoleAttribute) == "AXTabGroup" {
                let tabs = axChildren(c).filter { axString($0, kAXRoleAttribute) == "AXRadioButton" }
                if tabs.count >= 2 { isTab = true; group = "\(app.processIdentifier):\(Int(fr?.minX ?? 0)),\(Int(fr?.minY ?? 0))" }
            }
            out.append(AXWin(el: w, pid: app.processIdentifier, wid: wid, title: title, frame: fr, fullScreen: axBool(w, "AXFullScreen"),
                             folder: folder, isTab: isTab, tabGroup: group))
        }
        return out
    }

    /// Ghostty windows on EVERY Space (CG). No titles without Screen Recording — those come from AX sightings.
    func cgWindows(pids: Set<pid_t>) -> [CGWindowID: CGRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        var out: [CGWindowID: CGRect] = [:]
        for d in list {
            guard let pid = d[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid),
                  (d[kCGWindowLayer as String] as? Int) == 0, let n = d[kCGWindowNumber as String] as? UInt32 else { continue }
            var r = CGRect.zero
            if let b = d[kCGWindowBounds as String] as? NSDictionary { CGRectMakeWithDictionaryRepresentation(b, &r) }
            if r.height < 100 || r.width < 100 { continue }
            out[n] = r
        }
        return out
    }

    func scan(reason: String) {
        guard AXIsProcessTrusted() else { return }
        let t0 = CFAbsoluteTimeGetCurrent()
        let apps = ghosttyApps()
        let pids = Set(apps.map { $0.processIdentifier })
        let sessNow = apps.map { "\($0.processIdentifier)@\(Int($0.launchDate?.timeIntervalSince1970 ?? 0))" }.sorted().joined(separator: ",")
        if sessNow != lastSession { lastSession = sessNow; store.setSetting("ghostty.session", sessNow) }   // 0.4.2 #3: saved on change, not just at launch
        var ax: [AXWin] = [], axFailed = Set<pid_t>()
        for a in apps { if let ws = axWindows(a) { ax += ws } else { axFailed.insert(a.processIdentifier) } }
        if !axFailed.isEmpty { Log.w("scan: AX didn't answer for pid \(axFailed.sorted())") }
        let cg = cgWindows(pids: pids)
        let (spaces, active) = spaceTable()
        let now = nowMs()
        var seen = Set<String>()
        var changed = false
        var newAX: [String: AXUIElement] = [:]

        for w in ax {
            var id = widToEntry[w.wid]
            if id == nil || entries[id!] == nil { id = matchLadder(w); if id != nil { Log.w("bind: wid \(w.wid) → entry \(id!.prefix(8)) by ladder") } }
            var e: Entry
            if let i = id, let old = entries[i] { e = old } else {
                e = Entry(id: UUID().uuidString, machine: machine, createdAt: now)
                e.title = w.title; e.cleanTitle = cleanTitle(w.title)
                store.save(e); store.event(e.id, "created"); changed = true
                Log.w("new entry \(e.id.prefix(8)) wid \(w.wid)")
            }
            if e.state != "live" { e.state = "live"; e.closedAt = nil; store.event(e.id, "reopened"); changed = true }
            let clean = cleanTitle(w.title)
            if clean != e.cleanTitle {
                if !e.cleanTitle.isEmpty && e.chatSession == nil { e.lastActivity = now }   // a plain window "did something"
                if !e.cleanTitle.isEmpty { titleAt[e.id] = now }                              // 0.5.3: also for a plain chat window
                if !e.cleanTitle.isEmpty { store.event(e.id, "title", String(clean.prefix(60))) }
                changed = true
            }
            if w.title != e.title { changed = true }
            e.title = w.title; e.cleanTitle = clean
            e.wid = w.wid; e.pid = w.pid; e.frame = w.frame ?? e.frame; e.fullScreen = w.fullScreen; e.folder = w.folder ?? e.folder
            e.kind = w.isTab ? "tab" : "window"; e.tabGroup = w.tabGroup
            let sp = spacesOf(w.wid).first
            if sp != e.spaceId { changed = true }
            e.spaceId = sp; e.desktopNum = sp.flatMap { spaces[$0]?.desktop } ?? e.desktopNum
            if !e.here { changed = true }
            e.here = true
            entries[e.id] = e; widToEntry[w.wid] = e.id; newAX[e.id] = w.el; seen.insert(e.id)
            bindOnce(e.id, "cgwid", String(w.wid)); if let f = w.folder { bindOnce(e.id, "ax_document", f) }
            bindOnce(e.id, "cwd_title", (w.folder ?? "") + "|" + clean)
            if savedSig[e.id] == nil { store.saveRecipe(e) }
            saveIfChanged(e)
        }
        axEls = newAX
        if titleAt.count > entries.count / 2 + 20 { titleAt = titleAt.filter { entries[$0.key]?.state == "live" } }   // 0.5.3: forget closed windows

        // 0.4.3: saved background tabs with no window id (lost ids, restart): kept while unclaimed CG windows match their frame
        let claimed = Set(widToEntry.keys).union(entries.values.compactMap { $0.wid })
        let unbound = cg.filter { !claimed.contains($0.key) }.map { $0.value }      // any Space: a desktop switch must not drop them
        let ghostCands = orderEntries(entries.values.filter { $0.state == "live" && !seen.contains($0.id) && !virt.contains($0.id) && $0.kind == "tab" && $0.wid == nil
                                                              && !widToEntry.values.contains($0.id) && $0.frame != nil })
        let ghosts = ghostTabsKept(ghosts: ghostCands.map { ($0.id, $0.frame!) }, unbound: unbound)
        for g in ghostCands.map(\.id) { ghostMiss[g] = ghosts.contains(g) ? 0 : (ghostMiss[g] ?? 0) + 1 }
        let ghostsGrace = Set(ghostCands.map(\.id).filter { !ghosts.contains($0) && (ghostMiss[$0] ?? 0) < 3 })   // 3 missed scans (~6 s) before closing
        if !ghosts.isEmpty && ghosts != lastGhosts { Log.w("tabs: \(ghosts.count) background tab(s) listed from saved state (no window id until visited)") }
        lastGhosts = ghosts

        // Entries AX can't see: alive on another Space (or a hidden tab) if CG still lists the window id.
        for (id, var e) in entries where e.state == "live" && !seen.contains(id) && !keepOpen.contains(id) && !virt.contains(id) && !(e.pid.map { axFailed.contains($0) } ?? !axFailed.isEmpty) {
            if let wid = e.wid ?? widToEntry.first(where: { $0.value == id })?.key, cg[wid] != nil {
                let sp = spacesOf(wid).first
                let onActive = sp.map { active.contains($0) } ?? true
                let here = onActive              // on this desktop but hidden (background tab): no "D2" mark
                if e.here != here || e.spaceId != sp { changed = true }
                e.wid = wid; e.here = here; e.spaceId = sp
                e.desktopNum = sp.flatMap { spaces[$0]?.desktop } ?? e.desktopNum
                if onActive { e.kind = "tab" }          // on this Space but not in AX's list → most likely a background tab (to confirm in the probe)
                entries[id] = e; saveIfChanged(e)
            } else if ghosts.contains(id) || ghostsGrace.contains(id) {
                if !e.here { e.here = true; entries[id] = e; changed = true }
            } else {
                e.state = "closed"; e.closedAt = now; e.wid = nil; e.here = false
                if current == id { current = nil }
                entries[id] = e; saveIfChanged(e); store.event(id, "closed"); store.unbindLive(id, "cgwid")
                bound = bound.filter { !$0.hasPrefix(id + "|cgwid|") }
                widToEntry = widToEntry.filter { $0.value != id }
                changed = true
                Log.w("closed \(id.prefix(8))")
            }
        }

        if Date().timeIntervalSince(lastChats) > 1.5 { lastChats = Date(); refreshChatsAsync() }   // 0.4.2 #5: every 2 s tick (was 4 s)
        let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
        if ms > 120 { Log.w("scan(\(reason)) slow: \(ms) ms, ax \(ax.count), cg \(cg.count)") }
        if changed { onChange?() }
    }

    /// Binding ladder for a window with no live cgwid binding: claude session → folder + clean title → clean title alone.
    /// Only entries that aren't live right now are candidates. A tie = new entry ("unknown beats wrong").
    func matchLadder(_ w: AXWin) -> String? {
        let clean = cleanTitle(w.title)
        let cands = entries.values.filter { ($0.state != "live" || $0.wid == nil) && !virt.contains($0.id) }
        guard !cands.isEmpty, !clean.isEmpty else { return nil }
        func unique(_ xs: [Entry]) -> String? { xs.count == 1 ? xs[0].id : nil }
        if let f = w.folder, !(parseTmuxTitle(w.title)?.session.allSatisfy(\.isNumber) ?? false) {
            let key = f + "|" + clean
            let ids = Set(store.bindings(kind: "cwd_title").filter { $0.value == key }.map { $0.entry })
            if let id = unique(cands.filter { ids.contains($0.id) }) { return id }
        }
        // title alone only when the window reports no folder, and only distinctive titles (not "~" or "zsh")
        if let t = parseTmuxTitle(w.title), t.session.allSatisfy(\.isNumber) {
            // 0.4.3: except a saved background tab (live, no id) with this exact title: it's that tab, now selected
            let ghosts = cands.filter { $0.state == "live" && $0.wid == nil && $0.kind == "tab" }
            return unique(ghosts.filter { $0.cleanTitle == clean }) ?? unique(ghosts.filter { sameTmuxPlace($0.title, w.title) })
        }   // ALL-TMUX: "3 · zsh" numbers get reused
        if w.folder == nil && clean.count >= 8 { return unique(cands.filter { $0.cleanTitle == clean && $0.folder == nil }) }
        return nil
    }

    // MARK: chats (~/.claude/sessions/<pid>.json gives pid, sessionId, cwd, status, and "tmux" when the chat runs in tmux)
    // ALL-TMUX: tmux chats → window by the title's tmux session (either Mac); no-tmux chats (old windows,
    // `ghostty -e`) → window by folder, the fallback.
    func readSessions() -> [ChatSession] {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var out: [ChatSession] = []
        for f in files where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), let c = parseSessionJSON(d) else { continue }
            if kill(c.pid, 0) != 0 { continue }      // dead chat
            var c2 = c                               // 0.5.3: an old chat process can leave statusUpdatedAt at its start time
            c2.agent = ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["agent"] as? String) ?? ""   // 0.7.0
            c2.seenAt = chatLastSeen(statusAt: c.statusAt, transcriptAt: transcriptMtimeMs(session: c.session, cwd: c.cwd),
                                     ttyAt: ttyPath(pid: c.pid).flatMap(mtimeMs), now: nowMs())
            out.append(c2)                            // tmux chats keep their "tmux" field: matched through tmux (ALL-TMUX)
        }
        return out
    }

    /// Parent + args of every process: Ghostty pid of each chat (parent chain), so chats in other terminals (VS Code…)
    /// don't count; 0.4.2 #2: ssh into the remote Mac under a Ghostty pid.
    func procTable() -> (parents: [Int32: Int32], args: [Int32: String]) {
        let (_, s) = sh("/bin/ps", ["-A", "-o", "pid=,ppid=,args="], timeout: 2)
        var m: [Int32: Int32] = [:], a: [Int32: String] = [:]
        for line in s.split(separator: "\n") { if let (p, pp, ar) = parsePsLine(line) { m[p] = pp; a[p] = ar } }
        return (m, a)
    }

    private var chatsBusy = false
    private var ctxWarm = false                       // 0.7.3: first poll skips the transcript reads
    // 0.7.0 title bar facts: every live chat by session id (local + remote), last reply per chat (local transcripts)
    var chatBySid: [String: ChatSession] = [:]
    var aboutBySid: [String: String] = [:]
    let summaries = Summaries()                                          // 0.7.2: Haiku about + topic, project from paths
    private var gitTops: [String: String?] = [:]
    private var ctxDirty = false
    /// Session files + `ps` run off the main thread (ps can take a moment); results applied on main.
    func refreshChatsAsync() {
        if chatsBusy { return }
        chatsBusy = true
        let gpids = Set(ghosttyApps().map { $0.processIdentifier })
        // remote poll (remote.ssh only): only when a live window shows that host, every 10 s, 30 s back-off
        let remoteHosts = Set(entries.values.filter { $0.state == "live" }.compactMap { titleHost($0.title) }.filter { !self.isLocal($0) }).union(hostOf.values)
        let ssh = remoteHosts.lazy.compactMap { sshHostFor(target: self.sshTarget, titleHost: $0) }.first
        if ssh == nil { remoteSnap = nil }            // no remote window open any more → nothing remote to keep
        if let host = ssh, !remoteBusy, Date() >= sshDownUntil, remoteSnap.map({ Date().timeIntervalSince($0.at) > 10 || $0.host != host }) ?? true {
            pollRemote(host)                          // its own queue: a slow ssh never holds up the local update
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let (parents, args) = self.procTable()
            var sessions = self.readSessions()
            // 0.4.2 #2: Ghostty pid → ssh into the remote Mac's tmux (from the process tree, for windows whose title has no host)
            var hints: [pid_t: (host: String, session: String?)] = [:]
            for (p, a) in args where a.hasPrefix("ssh ") || a.contains("/ssh ") {
                var chain = [a], q = p, g: Int32?
                for _ in 0..<12 { guard let up = parents[q] else { break }; if gpids.contains(up) { g = up; break }; if let ua = args[up] { chain.append(ua) }; q = up }
                if self.sshTarget != nil, let g, hints[g] == nil, let h = sshTmuxHint(chain: chain, peekTarget: self.sshTarget) { hints[g] = h }
            }
            // 0.4.2 #5: a prompt on screen = needs you NOW (the session file says "waiting" seconds later)
            if let tm = Peek.tmuxPath() {
                var looked = 0      // at most 12 captures per 2 s poll (each is one short tmux call)
                for i in sessions.indices.sorted(by: { sessions[$0].statusAt > sessions[$1].statusAt }) where sessions[i].status != "waiting" && !sessions[i].tmux.isEmpty && looked < 12 {
                    looked += 1
                    guard let pane = chatPaneId(sessions[i].tmux) else { continue }
                    let (st, out) = sh(tm, ["capture-pane", "-p", "-t", pane], timeout: 0.5)
                    if st == 0 && promptOnScreen(out) { sessions[i].status = "waiting" }
                }
            }
            var local = TmuxSnap(); var tmuxOK = true; var clients: [String: [String]]?
            if let tm = Peek.tmuxPath() {
                let (cst, cout) = sh(tm, ["list-clients", "-F", TMUX_CLIENTS_FMT], timeout: 1.0)   // 0.4.4: tab jump by tty
                if cst == 0 { clients = parseTmuxClients(cout) } else if cst != -2 { clients = [:] }   // no tmux server = no ttys (never keep stale ones); timeout = keep
                let (st, out) = sh(tm, ["list-windows", "-a", "-F", TMUX_LIST_FMT], timeout: 1.5)
                if st == 0 {
                    local.wins = parseTmuxWindows(out)
                    // V13 review: a format mismatch drops every line silently; say so once per poll
                    if local.wins.isEmpty && !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Log.w("chats: tmux list gave lines but none parsed (format?)") }
                }
                else if !out.contains("no server running") && !out.contains("error connecting") { tmuxOK = false }   // a hiccup, not "no tmux"
            }
            local.chats = sessions.filter { !$0.tmux.isEmpty }
            // 0.6.0: context fullness of every local chat (incremental reads) + the one-window session's birth time
            // 0.7.3: the FIRST poll skips the full transcript reads (~10 s for 19 chats), so the window links to
            // its chats right away; the title bar no longer shows the bare pre-link view for 10 s after every start.
            let warm = self.ctxWarm; self.ctxWarm = true
            if warm { for c in sessions { if let f = transcriptFile(session: c.session, cwd: c.cwd), let i = self.ctxReader.read(f) { local.ctx[c.session] = i } } }
            // 0.7.0 about: the last finished reply, read again only when the transcript changed and the chat is not busy
            // 0.7.2: what the chat is FOR (Haiku, idle chats only, cached), not its last reply
            var about: [String: String] = [:]
            for c in sessions {
                guard let f = transcriptFile(session: c.session, cwd: c.cwd), let mt = mtimeMs(f) else { continue }
                self.summaries.consider(sid: c.session, file: f, mt: mt, status: c.status)
                if let a = self.summaries.get(c.session) { about[c.session] = [a.user ?? a.about ?? "", a.project ?? "", a.topic ?? ""].joined(separator: "\t") }
            }
            if let tm = Peek.tmuxPath(), local.wins.contains(where: { $0.session == self.oneSession }) {
                let (st, out) = sh(tm, ["display-message", "-p", "-t", "=" + self.oneSession + ":", "#{session_created}"], timeout: 1.0)
                if st == 0 { local.oneCreated = out.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            DispatchQueue.main.async {
                self.chatsBusy = false
                if let c = clients { self.clientTTYs = c }
                self.sshHints = parents.isEmpty ? self.sshHints : hints
                self.tmuxPollOK = tmuxOK
                if tmuxOK { self.lastLocal = (local, 0) }
                else if let l = self.lastLocal, l.misses < 2 { local.wins = l.snap.wins; local.oneCreated = l.snap.oneCreated; self.lastLocal = (l.snap, l.misses + 1) }
                var cx = local.ctx; if let r = self.remoteSnap?.snap.ctx { cx.merge(r) { a, _ in a } }
                if warm && cx != self.ctxBySid { self.ctxBySid = cx; self.ctxDirty = true }
                var bySid: [String: ChatSession] = [:]                      // 0.7.0 (remote first, this Mac wins)
                for c in self.remoteSnap?.snap.chats ?? [] { bySid[c.session] = c }
                for c in sessions { bySid[c.session] = c }
                let factSig = { (m: [String: ChatSession]) in m.mapValues { "\($0.agent)|\($0.status)|\($0.statusAt)" } }
                if factSig(bySid) != factSig(self.chatBySid) || about != self.aboutBySid { self.ctxDirty = true }
                self.chatBySid = bySid; self.aboutBySid = about
                var plain: [ChatSession] = []
                if parents.isEmpty { Log.w("chats: ps gave nothing, keeping old no-tmux links") }
                else {
                    func underGhostty(_ pid: Int32) -> Bool { var p = pid; for _ in 0..<12 { guard let q = parents[p] else { return false }; if gpids.contains(q) { return true }; p = q }; return false }
                    plain = sessions.filter { $0.tmux.isEmpty && underGhostty($0.pid) }
                }
                let ch = self.applyChats(plain, local: local, remote: self.remoteSnap.map { ($0.host, $0.snap) }, keepPlain: parents.isEmpty)
                if ch || self.ctxDirty { self.ctxDirty = false; self.onChange?() }
            }
        }
    }

    /// The remote Mac: ONE ssh for all its windows (tmux list + live session files), every 10 s, 30 s back-off.
    private func pollRemote(_ host: String) {
        remoteBusy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let (st, out) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2", "--", host, tmuxRemoteScript()], timeout: 4)
            let snap = st == 0 ? parseRemoteSnap(out) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.remoteBusy = false
                if let r = snap {
                    if r.wins.isEmpty, let m = out.range(of: "@@SW1@@"), !out[..<m.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Log.w("chats: ssh \(host) tmux list gave lines but none parsed (format?)")
                    }
                    self.remoteSnap = (Date(), host, r); return
                }
                if Date() >= self.sshDownUntil {
                    Log.w("chats: ssh \(host) poll failed (\(st)): \(out.split(separator: "\n").first.map { String($0.prefix(120)) } ?? ""), pausing 30 s")
                }
                self.sshDownUntil = Date().addingTimeInterval(30)
                self.remoteSnap = nil                  // stale remote states must not linger as "busy"
            }
        }
    }

    func isLocal(_ host: String) -> Bool { isLocalHost(host) }

    /// One chat state onto one entry (both paths). Returns true if anything changed.
    private func setChat(_ e: inout Entry, session: String?, pid: Int32?, status st: String, at: Int64, mach: String) -> Bool {
        var changed = false
        if let sid = session, e.chatSession != sid { e.chatSession = sid; store.bind(e.id, "claude_session", "\(mach):\(sid)"); store.saveRecipe(e); changed = true }
        if let p = pid, mach == machine { bindOnce(e.id, "claude_pid", String(p)) }
        if e.activity != st {
            let looking = current == e.id && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == GHOSTTY_ID
            if e.activity == "busy" && st == "idle" && !looking { e.unread = true }   // finished while you were elsewhere
            e.activity = st; store.event(e.id, "activity", st); changed = true
        }
        if at > 0 && at != e.lastActivity { e.lastActivity = at; changed = true }
        if session != nil { e.cmd = "claude" }
        return changed
    }

    /// keepPlain: `ps` failed this time → leave the no-tmux links alone (can't tell which chats are under Ghostty).
    @discardableResult func applyChats(_ chats: [ChatSession], local: TmuxSnap = TmuxSnap(), remote: (host: String, snap: TmuxSnap)? = nil, keepPlain: Bool = false) -> Bool {
        var changed = false
        var linked = Set<String>()
        // 1) tmux windows (ALL-TMUX): the title's host picks the Mac, the title's session picks the chats
        var seen = Set<String>()
        var hosts: [String: String] = [:]
        func snapFor(_ host: String) -> TmuxSnap? { isLocal(host) ? local : (remote.flatMap { sshHostFor(target: $0.host, titleHost: host) != nil ? $0.snap : nil }) }
        for (id, var e) in entries where e.state == "live" && !virt.contains(id) {
            var host: String? = titleHost(e.title), title = e.title, sessHint: String?
            // 0.4.2 #2 case B: a local tmux window whose screen is the remote Mac's tmux (ssh attach inside the outer tmux):
            // the outer pane's title is the remote's own "#S · #W — <remote>" title
            if let h = host, isLocal(h), let s = tmuxSession(title: title, wins: local.wins),
               let pt = local.wins.first(where: { $0.session == s && $0.active })?.paneTitle, let inner = titleHost(pt), !isLocal(inner) { host = inner; title = pt }
            // case C: no host in the title: its Ghostty process runs ssh into the remote Mac's tmux
            if host == nil, let p = e.pid, let hn = sshHints[p], entries.values.filter({ $0.state == "live" && $0.pid == p }).count == 1 { host = hn.host; sessHint = hn.session }
            if let h = host, !isLocal(h), h != titleHost(e.title) {
                if hostOf[id] != h { Log.w("remote: window \(id.prefix(8)) title '\(e.title.prefix(80))' → host \(h) session \(sessHint ?? "(from title)")") }
                hosts[id] = h
            }
            guard let host else { continue }
            guard let sn = snapFor(host) else { continue }
            let sess: String? = sessHint.flatMap { s in sn.wins.contains { $0.session == s } ? s : nil } ?? tmuxSession(title: title, wins: sn.wins)
                ?? tmuxOf[id].flatMap { o in o.host == host && sn.wins.contains { $0.session == o.session } ? o.session : nil }   // 0.4.3: a title we can't read (bell, glyphs) keeps the last known session: needs-you never depends on the title
            guard let sess else { continue }
            let act = tmuxActivity(session: sess, snap: sn)
            if let old = tmuxOf[id], old.session == sess, old.host == host, old.act == act {} else { changed = true }
            tmuxOf[id] = (sess, host, act); seen.insert(id)
            guard act.status != "none" else { continue }      // no chat in it: plain shell(s); the end loop clears old links
            linked.insert(id)
            let mach = machineFor(host: host)
            if setChat(&e, session: act.chat, pid: act.chatPid, status: act.status, at: act.at, mach: mach) { changed = true }
            entries[id] = e; saveIfChanged(e)
        }
        if expandOne(local, seen: &seen, linked: &linked) { changed = true }      // 0.6.0 one window
        for k in tmuxOf.keys where !seen.contains(k) { tmuxOf[k] = nil; changed = true }
        if hosts != hostOf { hostOf = hosts; changed = true }
        // 2) chats with no tmux (old windows, `ghostty -e`): by folder, the fallback
        let liveWins = entries.values.filter { $0.state == "live" && $0.folder != nil && !linked.contains($0.id) && tmuxOf[$0.id] == nil && !virt.contains($0.id) }
        for c in chats {
            let wins = liveWins.filter { $0.folder == c.cwd }
            let sameFolderChats = chats.filter { $0.cwd == c.cwd }
            var target: Entry?
            if wins.count == 1 && sameFolderChats.count == 1 { target = wins[0] }
            else if wins.count >= 1 {
                // tie-break by the chat's name in the window title; still tied → unknown
                let n = c.name.lowercased()
                let hits = wins.filter { !n.isEmpty && $0.cleanTitle.lowercased().contains(n) }
                if hits.count == 1 { target = hits[0] }
            }
            guard var e = target, !linked.contains(e.id) else { continue }
            linked.insert(e.id)
            let st: String = c.status == "busy" ? "busy" : c.status == "waiting" ? "ask" : c.status == "idle" ? "idle" : "unknown"
            // 0.5.3 ("quiet 13 days" on a chat in use): newest of status, transcript, tty, title change
            let seen = max(c.lastSeen, titleAt[e.id] ?? 0)
            if setChat(&e, session: c.session, pid: c.pid, status: st, at: seen, mach: machine) { changed = true }
            entries[e.id] = e; saveIfChanged(e)
        }
        for (id, var e) in entries where e.chatSession != nil && !linked.contains(id) && e.state == "live" && !(keepPlain && tmuxOf[id] == nil) {
            e.chatSession = nil; e.cmd = ""; e.unread = false; e.activity = "unknown"; changed = true; entries[id] = e; saveIfChanged(e)
        }
        return changed
    }

    // MARK: focus (heat)
    func focused(wid: CGWindowID?) {
        guard let w = wid, var id = widToEntry[w] else { return }
        if oneHosts.contains(id) { if let h = entries[id] { var hh = h; hh.lastFocused = nowMs(); entries[id] = hh }; oneHost = id; if let a = oneActive() { id = a } }                 // 0.6.0: the one window = its tmux window on screen
        guard var e = entries[id] else { return }
        let now = nowMs()
        e.lastFocused = now; e.unread = false
        entries[id] = e; store.save(e)
        if current != id || (lastFocusEvent.map { Date().timeIntervalSince($0.1) > 60 } ?? true) {
            store.event(id, "focus"); lastFocusEvent = (id, Date())
        }
        current = id
        onChange?()
    }
    /// While you stay in a window it stays "now" (refreshed on the 30 s tick when Ghostty is frontmost).
    func keepCurrentHot() {
        guard let id = current, var e = entries[id], NSWorkspace.shared.frontmostApplication?.bundleIdentifier == GHOSTTY_ID else { return }
        e.lastFocused = nowMs(); entries[id] = e; store.save(e)
    }

    // MARK: actions
    func pin(_ id: String, _ on: Bool, at: Int? = nil) {
        guard entries[id] != nil else { return }
        var pins = entries.values.filter { $0.pinOrder != nil }.sorted { $0.pinOrder! < $1.pinOrder! }.map { $0.id }.filter { $0 != id }
        if on {
            // `at` counts the pins you can see (live ones); map it onto the full list (closed pins keep their slots)
            let visible = ordered.filter { $0.pinOrder != nil && $0.id != id }.map { $0.id }
            var i = pins.count
            if let a = at, a >= 1, a <= visible.count, let j = pins.firstIndex(of: visible[a - 1]) { i = j }
            pins.insert(id, at: i)
        }
        store.savePins(pins)
        for (k, var e) in entries { e.pinOrder = pins.firstIndex(of: k).map { $0 + 1 }; entries[k] = e }
        store.event(id, on ? "pinned" : "unpinned")
        onChange?()
    }
    func shrink(_ id: String, _ on: Bool) { guard var e = entries[id] else { return }; e.shrunk = on; entries[id] = e; store.save(e); onChange?() }
    /// 0.5.2: the name is used everywhere (card, title bar, search rows + search) AND on the tmux window (this Mac, or the
    /// remote Mac over ssh), with tmux's automatic-rename off for that window. "" = back to the automatic name (tmux too).
    func rename(_ id: String, _ name: String) {
        guard var e = entries[id] else { return }
        // control characters out first, then trim; 80 characters max, cut on whole characters (never half an emoji)
        let clean = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .control && $0.properties.generalCategory != .format || $0.value == 0x200D }))
        let n = String(clean.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if (e.userName ?? "") == n { return }                      // nothing changed: no event, no tmux call
        if n.isEmpty { e.autoName = nil } else if e.userName == nil { e.autoName = autoTitle(e) }   // remember the automatic name
        e.userName = n.isEmpty ? nil : n; entries[id] = e; store.save(e)
        store.event(id, "title", n.isEmpty ? "rename cleared" : "renamed")
        onChange?()
        renameTmux(id, n.isEmpty ? nil : n)
    }
    /// The automatic name (no rename): tmux window/pane name for tmux windows, else the cleaned Ghostty title.
    func autoTitle(_ e: Entry) -> String {
        // 0.7.2: never show Claude's version number ("sw1tcher · 2.1.348", a window named "2.1.350")
        let raw = autoTitleRaw(e)
        if let t = stripVersion(raw) { return t }
        if let s = e.chatSession, let a = summaries.get(s), let p = a.project { return p }
        return "chat"
    }
    func autoTitleRaw(_ e: Entry) -> String {
        if oneWin[e.id] != nil, let ti = tmuxOf[e.id] {                  // 0.6.0: a tmux window of the one window
            let pt = cleanTitle(ti.act.paneTitle), h = ti.host.lowercased()
            let hostish = pt.isEmpty || pt.lowercased() == h || pt.lowercased().hasPrefix(h + ".")
            return hostish ? (ti.act.activeName.isEmpty ? "window" : ti.act.activeName) : pt
        }
        if let ti = tmuxOf[e.id] { return tmuxDisplayName(session: ti.session, window: ti.act.activeName, paneTitle: ti.act.paneTitle, host: ti.host) }
        if let tm = parseTmuxTitle(e.title) { return tmuxDisplayName(session: tm.session, window: tm.window, paneTitle: "", host: tm.host) }
        return e.cleanTitle.isEmpty ? e.title : e.cleanTitle
    }
    var tmuxRunner: ((_ args: [String], _ ssh: String?) -> (Int32, String))?    // tests swap this; nil = the real tmux
    var onNote: ((String) -> Void)?                                              // a short toast (tmux rename failed)
    func testSetLocalTmux(_ snap: TmuxSnap) { lastLocal = (snap, 0) }            // tests only
    private let tmuxQ = DispatchQueue(label: "sw1.tmux.rename")                 // one at a time, in order (rename then clear)
    /// The rename goes to the tmux window that was ON SCREEN the first time, and stays pinned to it (entries.tmux_win), so a
    /// later rename or a clear hits the same tmux window even after a tmux tab switch.
    func renameTmux(_ id: String, _ name: String?) {
        guard var e = entries[id], let ti = tmuxOf[id] else { return }   // plain window (no tmux): the name stays in Sw1tcher only
        let local = isLocal(ti.host)
        let pinned: String? = e.tmuxWin.flatMap { v in
            let p = v.split(separator: "\t", maxSplits: 1).map(String.init)
            return p.count == 2 && p[0] == ti.host && p[1].hasPrefix("@") ? p[1] : nil }
        let snap = local ? lastLocal?.snap : remoteSnap?.snap
        let target = pinned ?? (name == nil ? nil : snap.flatMap { tmuxActiveWindow(session: ti.session, wins: $0.wins) })
        guard let w = target else {
            if name != nil { Log.w("rename: no tmux window for \(id.prefix(8))"); onNote?("Renamed here; tmux not reachable, its name stays") }
            return }
        let ssh: String? = local ? nil : sshHostFor(target: sshTarget, titleHost: ti.host)
        if !local && ssh == nil { Log.w("rename: no ssh target for \(ti.host)"); onNote?("Renamed here; no ssh to \(ti.host) for tmux"); return }
        e.tmuxWin = name == nil ? nil : ti.host + "\t" + w; entries[id] = e; store.save(e)
        let args = tmuxRenameArgs(window: w, name: name), run = tmuxRunner
        tmuxQ.async { [weak self] in
            let (st, out) = run?(args, ssh) ?? {
                if let h = ssh { return sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", h,
                                                           "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH tmux " + args.map(shQuote).joined(separator: " ")], timeout: 6) }
                guard let tm = Peek.tmuxPath() else { return (-1, "no tmux") }
                return sh(tm, args, timeout: 3)
            }()
            Log.w("rename: tmux \(w) on \(ssh ?? "this Mac") \(st == 0 ? "ok" : "failed \(st) \(out.prefix(120))")")
            if st != 0 { DispatchQueue.main.async { self?.onNote?("tmux didn't take the name (see the log)") } }
        }
    }
    /// 0.5.2 icon: "emoji:<one emoji, max 2 characters, no ASCII at all>" | "sticker:<a-z0-9-, 1-40>" | nil = none.
    /// (Keycaps like 1️⃣ start with ASCII, so they are refused; the picker list leaves them out.)
    static func validIcon(_ v: String?) -> String? {
        guard let v, !v.isEmpty else { return nil }
        if v.hasPrefix("emoji:") {
            let x = String(v.dropFirst(6))
            guard !x.isEmpty, x.count <= 2, x.utf16.count <= 32,
                  x.unicodeScalars.contains(where: { $0.properties.isEmoji && $0.value > 0x7F }),
                  !x.unicodeScalars.contains(where: { $0.value <= 0x7F || $0.properties.generalCategory == .control }) else { return nil }
            return "emoji:" + x
        }
        if v.hasPrefix("sticker:") {
            let x = String(v.dropFirst(8))
            return x.range(of: "^[a-z0-9-]{1,40}$", options: .regularExpression) != nil ? v : nil
        }
        return nil
    }
    func setIcon(_ id: String, _ value: String?) {
        guard var e = entries[id] else { return }
        let v = Model.validIcon(value)
        if value != nil && !(value ?? "").isEmpty && v == nil { Log.w("icon: refused \(String(describing: value).prefix(40))"); return }
        if e.icon == v { return }
        e.icon = v; entries[id] = e; store.save(e); store.event(id, "title", "icon " + (v ?? "none")); onChange?()
    }

    /// 0.5.4: remember the Sw1tcher name + icon of the ONE chat open in each renamed window (sw1tcher.db chat_names), so the
    /// Closed tab can show it after the chat closes. Key = sid (this Mac) or "remote:<sid>". Writes only on change.
    private var chatNameMemo: [String: String] = [:]
    func rememberChatNames() {
        for e in entries.values where e.state == "live" {
            let chats = searchChats(e.id)
            guard chats.count == 1 else { continue }
            let remote = tmuxOf[e.id].map { !isLocal($0.host) } ?? false
            let k = (remote ? Config.remote + ":" : "") + chats[0]
            let name = (e.userName?.isEmpty ?? true) ? nil : e.userName
            if name == nil && e.icon == nil && chatNameMemo[k] == nil { continue }      // never named: nothing to keep
            let v = (name ?? "") + "\t" + (e.icon ?? "")
            if chatNameMemo[k] == v { continue }
            chatNameMemo[k] = v
            store.saveChatName(k, name: name, icon: e.icon)
        }
    }
    /// 0.5.4: the live window whose (single or not) chats include this session id.
    func entryForChat(_ sid: String) -> String? {
        entries.values.first { $0.state == "live" && searchChats($0.id).contains(sid) }?.id
    }

    // MARK: 0.6.0 one window
    /// The one-window session's tmux windows → their own entries (binding tmux "one:<session_created>:@id", so a tmux
    /// server restart never reuses an old entry). The Ghostty window showing the session = oneHost (hidden).
    func expandOne(_ local: TmuxSnap, seen: inout Set<String>, linked: inout Set<String>) -> Bool {
        var changed = false
        let now = nowMs()
        let hosts = tmuxOf.filter { $0.value.session == oneSession && isLocal($0.value.host) && !virt.contains($0.key) && entries[$0.key]?.state == "live" }.map { $0.key }
        // review: never dictionary order. The one you are in, else the latest focused, else the oldest.
        let host = hosts.first { $0 == current } ?? hosts.max { a, b in
            let fa = entries[a]?.lastFocused ?? 0, fb = entries[b]?.lastFocused ?? 0
            return fa != fb ? fa < fb : (entries[a]?.createdAt ?? 0) > (entries[b]?.createdAt ?? 0) }
        if Set(hosts) != oneHosts { oneHosts = Set(hosts); changed = true }
        if host != oneHost { Log.w("one: window for tmux '\(oneSession)' = \(host.map { String($0.prefix(8)) } ?? "none")"); oneHost = host; changed = true }
        let ws = local.wins.filter { $0.session == oneSession }
        if !tmuxPollOK || (!ws.isEmpty && local.oneCreated.isEmpty) {    // tmux hiccup / no birth time this poll: keep what we have
            for i in virt where entries[i]?.state == "live" { seen.insert(i); if entries[i]?.chatSession != nil { linked.insert(i) } }
            return changed
        }
        // 0.7.1.1: no window of the one session this poll while entries are live = maybe a hiccup. Keep everything until
        // it happens oneEmptyLimit polls in a row (~10 s); same rule as WrapUp. Ids stay stable, so names/icons survive.
        if ws.isEmpty && virt.contains(where: { entries[$0]?.state == "live" }) {
            oneEmptyPolls += 1
            if oneEmptyPolls < Model.oneEmptyLimit {
                if oneEmptyPolls == 1 { Log.w("one: tmux listed no '\(oneSession)' windows; keeping the cards (miss 1 of \(Model.oneEmptyLimit))") }
                for i in virt where entries[i]?.state == "live" { seen.insert(i); if entries[i]?.chatSession != nil { linked.insert(i) } }
                return changed
            }
        } else { oneEmptyPolls = 0 }
        let h = host.flatMap { entries[$0] }
        let hostName = host.flatMap { tmuxOf[$0]?.host } ?? (ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "localhost")
        var live = Set<String>()
        for w in ws {
            let key = "one:\(local.oneCreated):\(w.windowId)"
            var id = oneKey[key]
            if id == nil || entries[id!] == nil {
                var e = Entry(id: UUID().uuidString, machine: machine, createdAt: now); e.kind = "tab"
                e.title = w.name; e.cleanTitle = cleanTitle(w.name)
                store.save(e); store.event(e.id, "created"); store.bind(e.id, "tmux", key)
                entries[e.id] = e; oneKey[key] = e.id; virt.insert(e.id); id = e.id; changed = true
                Log.w("one: new entry \(e.id.prefix(8)) for tmux window \(w.windowId)")
            }
            let i = id!
            guard var e = entries[i] else { continue }
            if e.state != "live" { e.state = "live"; e.closedAt = nil; store.event(i, "reopened"); store.bind(i, "tmux", key); changed = true }
            if e.wid != h?.wid || e.here != (h?.here ?? true) || e.desktopNum != h?.desktopNum { changed = true }
            e.wid = h?.wid; e.pid = h?.pid; e.here = h?.here ?? true; e.spaceId = h?.spaceId; e.desktopNum = h?.desktopNum
            e.frame = h?.frame ?? e.frame; e.fullScreen = h?.fullScreen ?? false; e.kind = "tab"
            let title = !w.gibson.isEmpty ? w.gibson : (w.paneTitle.isEmpty ? w.name : w.paneTitle)
            if title != e.title { if !e.title.isEmpty { titleAt[i] = now }; e.title = title; e.cleanTitle = cleanTitle(title); changed = true }
            if !w.path.isEmpty { e.folder = w.path }
            let me = TmuxWin(session: w.session, windowId: w.windowId, active: true, gibson: w.gibson, name: w.name, paneTitle: w.paneTitle, index: w.index, path: w.path)
            let act = tmuxActivity(session: oneSession, snap: TmuxSnap(wins: [me], chats: local.chats))
            if let old = tmuxOf[i], old.session == oneSession, old.host == hostName, old.act == act {} else { changed = true }
            tmuxOf[i] = (oneSession, hostName, act); seen.insert(i)
            oneWin[i] = w.windowId; live.insert(i)
            if act.status != "none" {
                linked.insert(i)
                if setChat(&e, session: act.chat, pid: act.chatPid, status: act.status, at: max(act.at, titleAt[i] ?? 0), mach: machine) { changed = true }
            }
            entries[i] = e; saveIfChanged(e)
        }
        for i in virt where !live.contains(i) {
            guard var e = entries[i], e.state == "live" else { continue }
            e.state = "closed"; e.closedAt = now; e.wid = nil; e.here = false
            e.chatSession = nil; e.activity = "unknown"; e.unread = false; e.cmd = ""
            entries[i] = e; saveIfChanged(e); store.event(i, "closed"); store.unbindLive(i, "tmux")
            oneKey = oneKey.filter { $0.value != i }; oneWin[i] = nil; tmuxOf[i] = nil
            if current == i { current = nil }
            changed = true
            Log.w("one: tmux window of \(i.prefix(8)) is gone → closed")
        }
        // the tmux window on screen follows: while the one window is the current window, current = its active tmux window
        if let c = current, oneHosts.contains(c) || virt.contains(c), let a = oneActive(in: ws), a != c, var e = entries[a] {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == GHOSTTY_ID { e.lastFocused = now; e.unread = false; entries[a] = e; store.save(e); store.event(a, "focus") }
            current = a; changed = true
        }
        return changed
    }
    /// After a jump to a one-window entry: it is the window in front now (the tmux poll catches up within 2 s).
    func focusedOne(_ id: String) {
        guard var e = entries[id] else { return }
        e.lastFocused = nowMs(); e.unread = false; entries[id] = e; store.save(e)
        if current != id { store.event(id, "focus") }
        current = id; onChange?()
    }
    /// The AX window of an entry; a one-window entry = the Ghostty window showing the session.
    func axEl(_ id: String) -> AXUIElement? { axEls[id] ?? (oneWin[id] != nil ? oneHost.flatMap { axEls[$0] } : nil) }
    /// The entry of the one session's tmux window on screen.
    func oneActive(in ws: [TmuxWin]? = nil) -> String? {
        let list = ws ?? (lastLocal?.snap.wins ?? []).filter { $0.session == oneSession }
        guard let a = list.first(where: { $0.active }) else { return nil }
        return oneWin.first { $0.value == a.windowId }?.key
    }
    /// 0.6.0: the chat's tmux pane (for wrap-up / Fresh start). nil = not a chat, or not in tmux, or no ssh to its Mac.
    func chatPane(_ id: String) -> (sid: String, pid: Int32, pane: String, ssh: String?, cwd: String)? {
        guard let e = entries[id], e.state == "live", let sid = e.chatSession, let ti = tmuxOf[id] else { return nil }
        let local = isLocal(ti.host)
        let snap = local ? lastLocal?.snap : remoteSnap?.snap
        guard let c = snap?.chats.first(where: { $0.session == sid }), let p = chatPaneId(c.tmux) else { return nil }
        let ssh = local ? nil : sshHostFor(target: sshTarget, titleHost: ti.host)
        if !local && ssh == nil { return nil }
        return (sid, c.pid, p, ssh, c.cwd)
    }
    /// busy | ask | idle | … and whether the chat is still running (its session file live).
    func chatStatus(_ id: String, sid: String) -> (st: String, alive: Bool) {
        guard let e = entries[id], e.state == "live" else { return ("gone", false) }
        let all = (lastLocal?.snap.chats ?? []) + (remoteSnap?.snap.chats ?? [])
        return (e.activity, all.contains { $0.session == sid })
    }
    /// 0.7.0: agent / about / dn / kw for the title bar (all optional: NSNull when unknown).
    func titleFacts(_ e: Entry, folder: String?, local: Bool, now: Int64) -> [String: Any] {
        let c = e.chatSession.flatMap { chatBySid[$0] }
        let agent: Any = c.flatMap { $0.agent.isEmpty ? nil : $0.agent } ?? NSNull()
        let sum = e.chatSession.flatMap { summaries.get($0) }
        let about: Any = sum.flatMap { $0.user ?? $0.about } ?? NSNull()
        var dn: Any = NSNull()
        if let c, c.status == "idle" || c.status == "waiting", c.statusAt > 0 { dn = max(0, Double(now - c.statusAt) / 60000) }
        // 0.7.2: tags = project + topic. Never the launch / home folder (many chats start in the same one).
        let kw = [sum?.project, sum?.topic].compactMap { $0 }.filter { !$0.isEmpty }
        return ["agent": agent, "about": about, "dn": dn, "kw": kw, "aboutMine": sum?.user != nil]
    }
    func ctxRow(_ e: Entry) -> Any {
        guard let sid = e.chatSession, let c = ctxBySid[sid] else { return NSNull() }
        let w = ctxWindow(tok: c.tok, setting: ctxSetting)
        return ["pct": ctxPct(c, window: w), "tok": c.tok, "win": w, "cmp": c.cmp, "model": c.model] as [String: Any]
    }
    /// 0.7.14: which AI a window runs, for the model tag. Claude chats: "claude" (the model is in ctx.model).
    /// Otherwise the tmux pane's program: codex / openai / gpt → "gpt", gemini / agy → "gemini". "" = not an AI chat.
    func engineOf(_ e: Entry) -> String {
        if e.chatSession != nil { return "claude" }
        guard let w = oneWin[e.id] else { return "" }
        let snaps = [lastLocal?.snap, remoteSnap?.snap].compactMap { $0 }
        guard let c = snaps.lazy.compactMap({ $0.wins.first { $0.windowId == w } }).first?.cmd.lowercased(), !c.isEmpty else { return "" }
        if c.contains("codex") || c.contains("openai") || c.contains("gpt") { return "gpt" }
        if c.contains("gemini") || c == "agy" { return "gemini" }
        if c.contains("claude") { return "claude" }
        return ""
    }
    func ctxNudgeOf(_ e: Entry) -> Bool {
        guard let sid = e.chatSession, let c = ctxBySid[sid] else { return false }
        return ctxNudge(c, window: ctxWindow(tok: c.tok, setting: ctxSetting))
    }
    /// The tmux window an entry is (one-window entries), for select-window / kill-window. nil = not one of them.
    func oneWindowOf(_ id: String) -> String? { oneWin[id] }

    // MARK: snapshot for the panels (BRIDGE.md)
    /// V15 search: the Claude chats open in this window (its tmux session's chats; a plain window = its linked chat).
    func searchChats(_ id: String) -> [String] {
        guard let ti = tmuxOf[id] else { return entries[id]?.chatSession.map { [$0] } ?? [] }
        let snap = isLocal(ti.host) ? lastLocal?.snap : remoteSnap?.snap
        if let w = oneWin[id] { return (snap?.chats ?? []).filter { chatWindowId($0.tmux) == w }.map { $0.session } }
        return (snap?.chats ?? []).filter { $0.tmux.hasPrefix(ti.session + ":") }.map { $0.session }
    }
    func snapshotEntries() -> ([[String: Any]], [String], Int) {
        let now = nowMs()
        let ord = ordered
        var list: [[String: Any]] = []
        var needsN = 0
        for e in ord {
            let f: Any = e.lastFocused.map { Double(now - $0) / 60000 } ?? NSNull()
            let a: Any = e.lastActivity.map { max(0, Double(now - $0) / 60000) } ?? NSNull()
            let st: String = e.activity == "ask" ? "ask" : e.unread ? "done" : e.activity == "busy" ? "busy" : e.activity == "idle" ? "idle" : "unknown"
            let needs = st == "ask" ? "asking you a question" : st == "done" ? "finished since you looked" : ""
            if !needs.isEmpty { needsN += 1 }
            // ALL-TMUX: the title's " — host" names the machine on either Mac; tmux info from the last poll
            let tm = parseTmuxTitle(e.title)
            let ti = tmuxOf[e.id]
            let host = ti?.host ?? hostOf[e.id] ?? titleHost(e.title)
            let mach = (tm != nil || ti != nil || hostOf[e.id] != nil) ? (host.map(machineFor) ?? e.machine) : e.machine
            // 0.5.2: `auto` = the automatic name (what an empty rename goes back to); `title` = the rename if any, else auto
            let renamed = !(e.userName?.isEmpty ?? true)
            let auto = renamed ? (e.autoName ?? autoTitle(e)) : autoTitle(e)   // while renamed, tmux shows the new name: keep the old automatic one
            let title = renamed ? e.userName! : auto
            let rawFolder = ti.flatMap { $0.act.path.isEmpty ? nil : $0.act.path } ?? e.folder
            let facts = titleFacts(e, folder: rawFolder, local: ti.map { isLocal($0.host) } ?? (mach == machine), now: now)
            var row: [String: Any] = [
                "id": e.id, "title": title, "auto": auto, "renamed": renamed, "icon": e.icon.map { $0 as Any } ?? NSNull(), "kind": e.kind, "machine": mach, "f": f, "a": a, "st": st, "needs": needs,
                "tmux": tm != nil || ti != nil, "fs": e.wid.map { isFull?($0) ?? false } ?? false,
                "tsess": ti?.session ?? tm?.session ?? "", "twins": ti?.act.winCount ?? 0,
                "twl": (ti?.act.tabs ?? []).map { ["i": $0.index, "n": $0.name, "on": $0.active, "st": $0.status] as [String: Any] },
                "pin": e.pinOrder.map { $0 as Any } ?? NSNull(), "shrunk": e.shrunk, "current": e.id == current,
                "desktop": e.desktopNum.map { $0 as Any } ?? NSNull(), "here": e.here,
                "folder": ti.flatMap { $0.act.path.isEmpty ? nil : tmuxFolder($0.act.path) } ?? e.folder.map(homePath) ?? "", "cmd": e.cmd, "chat": e.chatSession != nil,
                "ctx": ctxRow(e), "engine": engineOf(e), "nudge": ctxNudgeOf(e), "wrap": wrapOf(e.id), "twin": chatPane(e.id) != nil, "one": oneWin[e.id] != nil,
            ]
            for (k, v) in facts { row[k] = v }
            list.append(row)
        }
        return (list, ord.map { $0.id }, needsN)
    }
}
