// Peek.swift — the last 4 non-empty lines of a window, for the V11 hover pop-up (SPEC-v5 §V11 §4).
// Sources: tmux windows → `tmux capture-pane` (local tmux, or the remote Mac over ssh when the title says so);
// a linked Claude chat with no tmux (this Mac) → the tail of its transcript. Plain shells → nil (the box hides).
// Runs off the main thread, cached 2 s per window.
import Foundation

/// The tmux config sets the window title to "#S · #W — #h" (set-titles-string): session · window — host.
struct TmuxTitle: Equatable { let session: String; let window: String; let host: String }
func parseTmuxTitle(_ raw: String) -> TmuxTitle? {
    let t = cleanTitle(raw)
    guard let r = t.range(of: #"^(.+?) · (.*) — ([A-Za-z0-9._-]+)$"#, options: .regularExpression), r == t.startIndex..<t.endIndex else { return nil }
    let dot = t.range(of: " · ")!, dash = t.range(of: " — ", options: .backwards)!
    let s = String(t[t.startIndex..<dot.lowerBound]), w = String(t[dot.upperBound..<dash.lowerBound]), h = String(t[dash.upperBound...])
    guard !s.isEmpty, !s.contains(" ") else { return nil }      // tmux session names here never have spaces
    return TmuxTitle(session: s, window: w, host: h)
}

/// Last `n` non-empty lines, trimmed on the right, no control characters.
func lastLines(_ text: String, _ n: Int = 4) -> [String] {
    let clean = text.replacingOccurrences(of: #"\x{1B}\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)   // stray ANSI
    let lines = clean.split(whereSeparator: \.isNewline).map { l -> String in
        var s = String(l.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" }.map(Character.init))
        while s.last?.isWhitespace == true { s.removeLast() }
        return s.replacingOccurrences(of: "\t", with: "  ")
    }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    return Array(lines.suffix(n))
}

/// Screen text minus TUI chrome (Claude Code's input box, rules, status footer) so Peek shows real output.
func dropTUIChrome(_ text: String) -> String {
    let box = CharacterSet(charactersIn: "─━│┃┌┐└┘╭╮╰╯├┤┬┴┼═║╔╗╚╝▔▁ ")
    return text.split(separator: "\n", omittingEmptySubsequences: false).filter { l in
        let t = l.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return true }
        if t.unicodeScalars.allSatisfy({ box.contains($0) }) { return false }            // rules + box edges
        if t == "❯" || t == ">" || t.hasPrefix("⏵") || t.hasPrefix("? for shortcuts") { return false }   // empty prompt, mode footer
        return true
    }.joined(separator: "\n")
}

/// Text lines out of a Claude Code transcript tail (jsonl): user + assistant text blocks, oldest → newest.
func transcriptText(_ tail: String) -> String {
    var out: [String] = []
    for line in tail.split(separator: "\n") {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let type = j["type"] as? String, type == "assistant" || type == "user",
              let msg = j["message"] as? [String: Any] else { continue }
        if let s = msg["content"] as? String { out.append((type == "user" ? "> " : "") + s); continue }
        for b in (msg["content"] as? [[String: Any]]) ?? [] where b["type"] as? String == "text" {
            if let s = b["text"] as? String { out.append((type == "user" ? "> " : "") + s) }
        }
    }
    return out.joined(separator: "\n")
}

final class Peek {
    private var cache: [String: (at: Date, key: String, lines: [String]?)] = [:]
    private var busy = Set<String>()
    private let q = DispatchQueue(label: "sw1.peek", qos: .userInitiated, attributes: .concurrent)   // a slow ssh never blocks other windows
    private var sshDownUntil = Date.distantPast       // main thread only: back off 30 s after an ssh failure
    /// ssh target for the remote Mac when a window here shows its tmux title. OFF unless `remote.ssh` is set in the config,
    /// and used only when the title's host is that same machine (short names match). A title never picks the host.
    var sshTarget: String? = nil
    func sshHost(forTitleHost h: String) -> String? { sshHostFor(target: sshTarget, titleHost: h) }

    /// The user's own tmux first (a different tmux version on the default socket = "protocol version mismatch" against
    /// their running server), then the one Sw1tcher bundles (Sw1tcher.app/Contents/Resources/bin/tmux). Found once.
    static func tmuxPath() -> String? { _tmuxPath }
    private static let _tmuxPath: String? = {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/tmux").path
        return (["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"] + [bundled].compactMap { $0 }).first { FileManager.default.isExecutableFile(atPath: $0) }
    }()
    func isLocal(_ host: String) -> Bool { isLocalHost(host) }

    /// Cached lines now (maybe stale or nil); `fresh` is called on main when a new read lands.
    /// `session` = the tmux session the Model resolved for this window (ALL-TMUX: also @gibson_title windows, whose
    /// titles have no "#S · #W"); nil → parsed from the title.
    func lines(id: String, title: String, chatSession: String?, session: (name: String, host: String)? = nil, fresh: @escaping ([String]?) -> Void) -> [String]? {
        let key = title + "|" + (chatSession ?? "") + "|" + (session?.name ?? "")
        let c = cache[id].flatMap { $0.key == key && Date().timeIntervalSince($0.at) < 10 ? $0 : nil }   // old text for another title never flashes
        if let c, Date().timeIntervalSince(c.at) < 2 { return c.lines }
        if !busy.contains(id) {
            busy.insert(id)
            let tt = session.map { TmuxTitle(session: $0.name, window: "", host: $0.host) } ?? parseTmuxTitle(title)
            let resolved = session != nil
            let ssh = tt.flatMap { isLocal($0.host) ? nil : sshHost(forTitleHost: $0.host) }
            let sshOK = ssh != nil && Date() >= sshDownUntil
            q.async { [weak self] in
                guard let self else { return }
                let (got, sshFailed) = self.read(title: tt, chatSession: chatSession, resolved: resolved, ssh: sshOK ? ssh : nil)
                DispatchQueue.main.async {
                    self.busy.remove(id); self.cache[id] = (Date(), key, got)
                    if sshFailed { if Date() >= self.sshDownUntil { Log.w("peek: ssh \(ssh ?? "?") failed, pausing 30 s") }; self.sshDownUntil = Date().addingTimeInterval(30) }
                    fresh(got)
                }
            }
        }
        return c?.lines
    }

    /// resolved = the Model matched this window to its tmux session; then `chatSession` is the chat ON SCREEN (or nil = read the screen).
    private func read(title tt: TmuxTitle?, chatSession: String?, resolved: Bool, ssh: String?) -> ([String]?, Bool) {
        if let t = tt {
            let target = "=\(t.session):"         // exact session name (no prefix match); the session's active window + pane = what the client shows
            if isLocal(t.host) {
                // a Claude chat in that tmux session → its transcript reads far better than the TUI screen
                // (the Model's pick first: it knows grouped sessions + which tmux window is on screen)
                if let sid = resolved ? chatSession : localChatInTmux(t.session), let url = transcriptURL(sid),
                   let l = nonEmpty(lastLines(transcriptText(tail(url, 96_000)))) { return (l, false) }      // no text in the tail → the screen
                guard let tm = Peek.tmuxPath() else { return (nil, false) }
                let (st, out) = sh(tm, ["capture-pane", "-p", "-J", "-S", "-80", "-t", target], timeout: 1.5)
                return (st == 0 ? nonEmpty(lastLines(dropTUIChrome(out))) : nil, false)
            }
            guard let host = ssh else { return (nil, false) }
            // the configured `remote.ssh` Mac only; no password prompts (BatchMode), short timeouts.
            let (st, out) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2", "--", host,
                                               "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH tmux capture-pane -p -J -S -40 -t '\(target.replacingOccurrences(of: "'", with: ""))'"], timeout: 3)
            return (st == 0 ? nonEmpty(lastLines(dropTUIChrome(out))) : nil, st != 0)
        }
        if let s = chatSession, let url = transcriptURL(s) { return (nonEmpty(lastLines(transcriptText(tail(url, 96_000)))), false) }
        return (nil, false)
    }
    /// ~/.claude/sessions/<pid>.json with "tmux": "<session>:@w.%p" and a live pid → that chat's session id.
    /// Exactly one chat in that tmux session, else nil (two chats = can't tell which one shows → read the screen).
    private func localChatInTmux(_ session: String) -> String? {
        var hits: [String] = []
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/sessions")
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "json" {
            guard let d = try? Data(contentsOf: f), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let tm = j["tmux"] as? String, tm.hasPrefix(session + ":"), let pid = (j["pid"] as? NSNumber)?.int32Value, kill(pid, 0) == 0,
                  let sid = j["sessionId"] as? String else { continue }
            hits.append(sid)
        }
        return hits.count == 1 ? hits[0] : nil
    }
    private func nonEmpty(_ l: [String]) -> [String]? { l.isEmpty ? nil : l }

    private var urlCache: [String: URL] = [:]       // touched only inside read() → guard it (the queue is concurrent)
    private let urlLock = NSLock()
    private func transcriptURL(_ session: String) -> URL? {
        urlLock.lock(); let known = urlCache[session]; urlLock.unlock()
        if let u = known, FileManager.default.fileExists(atPath: u.path) { return u }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let u = d.appendingPathComponent("\(session).jsonl")
            if FileManager.default.fileExists(atPath: u.path) { urlLock.lock(); urlCache[session] = u; urlLock.unlock(); return u }
        }
        return nil
    }
    private func tail(_ url: URL, _ bytes: Int) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
        let d = (try? h.readToEnd()) ?? Data()
        var s = String(decoding: d, as: UTF8.self)
        if end > UInt64(bytes), let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) }   // drop the cut first line
        return s
    }
}
