// WrapUp.swift — 0.6.0 ✕ close with wrap-up + Fresh start.
// ✕ (card corner, title bar) or ⌥Q twice on a chat:
//   chat busy / asking → WAIT ("Closes when done"), then wrap-up when it goes idle;
//   wrap-up = Sw1tcher types ONE line into that chat: save what's worth keeping (config.json "wrapUp" can say how) without closing,
//   and end the reply with "SW1-WRAPPED <code>"; when the chat is idle again and its transcript has that line after our
//   request → Sw1tcher closes the chat's tmux pane (kill-pane; the last pane takes the tmux window with it).
//   ✕ again while waiting / wrapping = close NOW (no wrap-up).
// Fresh start = the same wrap-up + a handoff between SW1-HANDOFF-BEGIN / -END → Sw1tcher saves it to ~/.sw1tcher/fresh/<code>.md
//   on that Mac, restarts the pane with a login shell in the chat's folder and starts `claude "$(cat <file>)"` there
//   (same --agent / --model as the old chat).
// Sw1tcher only ever types into a chat here, after the user's click.
import Foundation

enum WrapMode: String { case close, fresh }
enum WrapSt: String { case wait, wrap, start }

struct WrapJob {
    let id: String              // entry id
    var mode: WrapMode
    var st: WrapSt = .wait
    let code: String
    let sid: String
    let pid: Int32              // the chat's process (its tty must be the pane's tty before anything is typed)
    let pane: String            // "%40"
    let ssh: String?            // nil = this Mac
    let cwd: String
    let at: Int64               // when the user clicked
    var sentAt: Date?
    var ask = false
    var lastCheck = Date.distantPast
    var warned = false
    var idleSince: Date?        // wrap: the chat stopped working without the done line (give up after a while)
    var deadMisses = 0          // polls in a row the chat wasn't seen (one missed poll never counts)
}

/// What the chat's input box holds right now (from `capture-pane -p -e`): its prompt line "❯" between two rules.
enum PromptState: Equatable { case empty, draft, none }
func promptState(_ cap: String) -> PromptState {
    let lines = cap.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    func plain(_ l: String) -> String { l.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression) }
    guard let i = lines.lastIndex(where: { plain($0).hasPrefix("❯") }) else { return .none }
    // the prompt must be the box at the bottom: a rule line right above it
    guard i > 0, plain(lines[i - 1]).hasPrefix("──") else { return .none }
    var body = [String(lines[i].drop { $0 != "❯" }.dropFirst())]
    for l in lines[(i + 1)...] { if plain(l).hasPrefix("──") { break }; body.append(l) }
    // visible text that isn't grey/dim (a placeholder like 'Try "…"' is grey) = a draft
    for l in body {
        var dim = false, idx = l.startIndex
        while idx < l.endIndex {
            if l[idx] == "\u{1B}", let r = l.range(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", options: [.regularExpression, .anchored], range: idx..<l.endIndex) {
                let code = String(l[r]).dropFirst(2).dropLast()
                let ps = code.split(separator: ";").map(String.init)
                if ps.isEmpty || ps == ["0"] || ps.contains("22") || ps == ["39"] { dim = false }
                if ps.contains("2") || (ps.count >= 3 && ps[0] == "38" && ps[1] == "5" && (Int(ps[2]).map { (232...250).contains($0) || $0 == 8 || $0 == 102 || $0 == 145 || $0 == 246 || $0 == 244 } ?? false)) || ps.contains("90") { dim = true }
                idx = r.upperBound; continue
            }
            let ch = l[idx]
            if !dim && !ch.isWhitespace && ch != "\u{00A0}" { return .draft }
            idx = l.index(after: idx)
        }
    }
    return .empty
}

func wrapCode() -> String { String(format: "%05d", Int.random(in: 10000...99999)) }
func wrapMarker(_ code: String) -> String { "[sw1 wrap \(code)]" }

/// The one line typed into the chat. The done line is described, never written out, so the request itself can't match it.
func wrapPrompt(mode: WrapMode, code: String, howToSave: String? = Config.shared.wrapUp) -> String {
    var s = wrapMarker(code) + " Sw1tcher wrap-up: the user clicked " + (mode == .close ? "close (✕) on this chat" : "Fresh start on this chat") + ". "
    if let h = howToSave { s += "Save this chat now, WITHOUT closing: " + h + " " }
    else { s += "Save this chat now, WITHOUT closing: write down anything worth keeping that isn't saved yet (notes, docs, unsaved files). " }
    s += "Don't start new work and don't exit: Sw1tcher "
    s += mode == .close ? "closes this window itself. " : "restarts this window with a fresh chat. "
    if mode == .fresh {
        s += "The fresh chat only gets what you hand it: in your reply, put a handoff between a line that says SW1-HANDOFF-BEGIN and a line that says "
        s += "SW1-HANDOFF-END (goal, where it stands, next steps, key files with full paths, open questions, rules the user set; max 40 lines). "
    }
    s += "Last line of your reply: the word SW1-WRAPPED, one space, then the number \(code)."
    return s
}

/// Look at the transcript tail: the assistant text AFTER our request line. done = it has "SW1-WRAPPED <code>".
func wrapCheck(tail: String, code: String) -> (sent: Bool, done: Bool, handoff: String?) {
    let lines = tail.split(separator: "\n")
    let mk = wrapMarker(code)
    guard let start = lines.lastIndex(where: { $0.contains(mk) && $0.contains("\"user\"") }) else { return (false, false, nil) }
    var text = "", last = ""
    for l in lines[lines.index(after: start)...] where l.contains("\"assistant\"") {
        guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any], (j["type"] as? String) == "assistant",
              (j["isSidechain"] as? Bool) != true, let m = j["message"] as? [String: Any] else { continue }
        var t = ""
        if let parts = m["content"] as? [[String: Any]] { for p in parts where (p["type"] as? String) == "text" { t += ((p["text"] as? String) ?? "") + "\n" } }
        else if let x = m["content"] as? String { t = x + "\n" }
        if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text += t; last = t }
    }
    // review: only the LAST text message's last non-empty line counts (a plan that mentions the line doesn't)
    let tailLine = last.split(separator: "\n").last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map(String.init) ?? ""
    let done = tailLine.range(of: "SW1-WRAPPED[`* ]+\(code)\\b", options: .regularExpression) != nil
    var handoff: String?
    if let b = text.range(of: "SW1-HANDOFF-BEGIN", options: .backwards), let e = text.range(of: "SW1-HANDOFF-END", range: b.upperBound..<text.endIndex) {
        let h = text[b.upperBound..<e.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: "`*\n ").union(.whitespacesAndNewlines))
        if !h.isEmpty { handoff = String(h.prefix(20_000)) }
    }
    return (true, done, handoff)
}
/// Did the chat answer at all after our request (any assistant text)? Used to give up on a reply with no done line.
func wrapReplied(tail: String, code: String) -> Bool {
    let lines = tail.split(separator: "\n")
    guard let start = lines.lastIndex(where: { $0.contains(wrapMarker(code)) && $0.contains("\"user\"") }) else { return false }
    return lines[lines.index(after: start)...].contains { $0.contains("\"assistant\"") && $0.contains("\"text\"") }
}

/// The fresh chat's first message.
func freshDoc(handoff: String, oldSid: String) -> String {
    "Fresh start (Sw1tcher). The last chat in this window (\(oldSid.prefix(8))) wrapped up and handed off this:\n\n" + handoff +
    "\n\nRead it (and the project brief / files it points to if you need them). Then tell the user in 3 short lines where things stand, and wait."
}

/// `--agent X` / `--model X` / `--permission-mode X` of the old chat's command line carry over to the fresh chat.
func carryFlags(_ args: String) -> [String] {
    let t = args.split(separator: " ").map(String.init)
    var out: [String] = []
    var i = 0
    while i < t.count {
        let k = t[i]
        if ["--agent", "--model", "--permission-mode"].contains(k), i + 1 < t.count, t[i + 1].range(of: #"\A[A-Za-z0-9._:\[\]-]{1,60}\z"#, options: .regularExpression) != nil {
            out += [k, t[i + 1]]; i += 2; continue
        }
        if let eq = k.firstIndex(of: "="), ["--agent", "--model", "--permission-mode"].contains(String(k[..<eq])),
           String(k[k.index(after: eq)...]).range(of: #"\A[A-Za-z0-9._:\[\]-]{1,60}\z"#, options: .regularExpression) != nil { out.append(k) }
        if k == "--dangerously-skip-permissions" { out.append(k) }
        i += 1
    }
    return out
}

/// The line typed into the fresh shell.
func freshLine(file: String, flags: [String]) -> String {
    (["~/.local/bin/claude"] + flags.map(shQuote)).joined(separator: " ") + " \"$(cat " + file + ")\""      // review: quoted ('opus[1m]' is a zsh glob)
}

final class WrapUp {
    var jobs: [String: WrapJob] = [:]
    var tmux: TmuxRun = realTmux
    var say: (String) -> Void = { _ in }
    var changed: () -> Void = {}
    var closed: (String) -> Void = { _ in }                 // entry id whose chat was closed (App picks the next window)
    /// entry → (status "busy"|"ask"|"idle"|…, chat seen in the last poll?)
    var status: (String) -> (st: String, alive: Bool) = { _ in ("unknown", false) }
    /// tests: skip the tty + prompt check (no real claude in the test pane)
    var checkPane = true
    var giveUpIdle: Double = 90                             // idle this long after replying, no done line → stop (chat stays open)
    var giveUpTotal: Double = 1800                          // 30 min hard stop (chat stays open)
    private let q = DispatchQueue(label: "sw1.wrap", qos: .userInitiated)
    private var timer: Timer?
    private var inFlight = Set<String>()

    func snapshot(_ id: String) -> Any {
        guard let j = jobs[id] else { return NSNull() }
        return ["st": j.st.rawValue, "mode": j.mode.rawValue, "at": j.at, "ask": j.ask] as [String: Any]
    }

    func start(id: String, mode: WrapMode, sid: String, pid: Int32, pane: String, ssh: String?, cwd: String) {
        guard validSidLoose(sid), pane.hasPrefix("%") else { say("Can't find that chat's tmux pane"); return }
        var j = WrapJob(id: id, mode: mode, code: wrapCode(), sid: sid, pid: pid, pane: pane, ssh: ssh, cwd: cwd, at: nowMs())
        let s = status(id)
        j.ask = s.st == "ask"
        jobs[id] = j
        Log.w("wrap: \(mode.rawValue) \(id.prefix(8)) sid \(sid.prefix(8)) pane \(pane) on \(ssh ?? "this Mac"), chat \(s.st)")
        if s.st != "busy" && s.st != "ask" { send(id) }
        ensureTimer(); changed()
    }

    /// ✕ again: close now, no wrap-up. Not while the fresh chat is starting (that pane is the NEW chat).
    func force(_ id: String) -> Bool {
        guard let j = jobs[id] else { return false }
        if j.st == .start { say("The fresh chat is starting"); return false }
        jobs[id] = nil
        Log.w("wrap: FORCE close \(id.prefix(8)) (was \(j.st.rawValue))")
        killPane(j); changed()
        return true
    }

    private func ensureTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func stop(_ id: String, _ why: String, toast: String) {
        guard jobs[id] != nil else { return }
        jobs[id] = nil; Log.w("wrap: stop \(id.prefix(8)): \(why)"); say(toast); changed()
    }

    /// Check the pane (the chat's tty IS the pane's tty, the prompt is empty), then type the one line + Enter.
    private func send(_ id: String) {
        guard let j = jobs[id], !inFlight.contains(id) else { return }
        let line = wrapPrompt(mode: j.mode, code: j.code), run = tmux, check = checkPane
        inFlight.insert(id)
        q.async { [weak self] in
            var verdict = "ok"
            if check {
                let (tst, tty) = run(["display-message", "-p", "-t", j.pane, "#{pane_tty}"], j.ssh)
                let paneTTY = tty.trimmingCharacters(in: .whitespacesAndNewlines)
                let chatTTY: String? = j.ssh == nil ? ttyPath(pid: j.pid)
                    : { let (st, o) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", j.ssh!, "ps -o tty= -p \(j.pid)"], timeout: 6)
                        let t = o.trimmingCharacters(in: .whitespacesAndNewlines); return st == 0 && !t.isEmpty ? (t.hasPrefix("/dev/") ? t : "/dev/" + t) : nil }()
                if tst != 0 || chatTTY == nil || chatTTY != paneTTY { verdict = "tty" }
                else {
                    let (cst, cap) = run(["capture-pane", "-p", "-e", "-t", j.pane, "-S", "-30"], j.ssh)
                    switch cst == 0 ? promptState(cap) : .none { case .empty: break; case .draft: verdict = "draft"; case .none: verdict = "noprompt" }
                }
            }
            var ok = verdict == "ok"
            if ok { ok = run(["send-keys", "-t", j.pane, "-l", line], j.ssh).0 == 0 }
            if ok { usleep(150_000); ok = run(["send-keys", "-t", j.pane, "Enter"], j.ssh).0 == 0 }
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(id)
                guard self.jobs[id]?.code == j.code else { return }
                Log.w("wrap: request into \(j.pane): \(verdict == "ok" ? (ok ? "typed" : "FAILED") : verdict)")
                switch verdict {
                case "ok":
                    if ok { self.jobs[id]?.st = .wrap; self.jobs[id]?.sentAt = Date(); self.jobs[id]?.ask = false; self.changed() }
                    else { self.stop(id, "send-keys failed", toast: "Couldn't type the wrap-up into that chat") }
                case "tty": self.stop(id, "chat pid \(j.pid) is not in pane \(j.pane)", toast: "That chat moved or ended. Nothing typed")
                case "draft": self.stop(id, "text typed in the prompt", toast: "Something is typed in that chat. Clear it, then ✕ again")
                default: break          // no prompt on screen (a menu / question): stay waiting, try again next tick
                }
            }
        }
    }

    func tick() {
        if jobs.isEmpty { timer?.invalidate(); timer = nil; return }
        for (id, j) in jobs where !inFlight.contains(id) {
            let s = status(id)
            // review: one missed poll (ssh / tmux hiccup) never ends anything; 5 in a row (~5 s+) = the chat is gone. Never kill then.
            if !s.alive { jobs[id]?.deadMisses += 1; if (jobs[id]?.deadMisses ?? 0) >= 5 { stop(id, "chat gone", toast: "That chat ended on its own. ✕ again closes the window") }; continue }
            jobs[id]?.deadMisses = 0
            if Double(nowMs() - j.at) / 1000 > giveUpTotal { stop(id, "30 min", toast: "Wrap-up gave up after 30 min. The chat is still open"); continue }
            if j.ask != (s.st == "ask") { jobs[id]?.ask = s.st == "ask"; changed() }
            switch j.st {
            case .wait:
                if s.st != "busy" && s.st != "ask" { send(id) }      // a prompt check inside: no prompt = keep waiting
            case .wrap:
                if s.st == "busy" || s.st == "ask" { jobs[id]?.idleSince = nil; continue }
                let every: Double = j.ssh == nil ? 1.5 : 4
                guard Date().timeIntervalSince(j.lastCheck) >= every else { continue }
                jobs[id]?.lastCheck = Date()
                if j.idleSince == nil { jobs[id]?.idleSince = Date() }
                check(id)
            case .start: break
            }
        }
    }

    private func check(_ id: String) {
        guard let j = jobs[id] else { return }
        inFlight.insert(j.id)
        q.async { [weak self] in
            let tail = Self.tail(sid: j.sid, cwd: j.cwd, ssh: j.ssh)
            let r = tail.map { wrapCheck(tail: $0, code: j.code) }
            let replied = tail.map { wrapReplied(tail: $0, code: j.code) } ?? false
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(j.id)
                guard let cur = self.jobs[j.id], cur.code == j.code else { return }     // forced / replaced meanwhile
                let idleFor = cur.idleSince.map { Date().timeIntervalSince($0) } ?? 0
                if let r, r.done {
                    if j.mode == .close { Log.w("wrap: \(j.id.prefix(8)) saved → closing"); self.jobs[j.id] = nil; self.killPane(j); self.changed() }
                    else if let h = r.handoff { self.restart(j, handoff: h) }
                    else { self.stop(j.id, "fresh: no handoff", toast: "Saved, but no handoff came back. Fresh start stopped") }
                } else if !(r?.sent ?? false), idleFor > 20 {             // no transcript / no request in it
                    self.stop(j.id, "request never reached the transcript", toast: "The wrap-up didn't reach that chat. Nothing closed")
                } else if replied, idleFor > self.giveUpIdle {
                    self.stop(j.id, "replied without the done line", toast: "The chat answered but didn't finish the wrap-up. Look at it; nothing closed")
                }
            }
        }
    }

    /// Last 600 KB of the chat's transcript on its Mac.
    static func tail(sid: String, cwd: String, ssh: String?) -> String? {
        if let h = ssh {
            let sc = "f=$(ls ~/.claude/projects/*/\(sid).jsonl 2>/dev/null | head -n 1); [ -n \"$f\" ] || exit 0; if [ $(wc -c < \"$f\") -gt 600000 ]; then tail -c 600000 \"$f\" | tail -n +2; else cat \"$f\"; fi"
            let (st, out) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", h, "/bin/sh -c " + shQuote(sc)], timeout: 8)
            return st == 0 ? out : nil
        }
        guard let f = transcriptFile(session: sid, cwd: cwd), let h = FileHandle(forReadingAtPath: f) else { return nil }
        defer { try? h.close() }
        let end = (try? h.seekToEnd()) ?? 0
        let from = end > 600_000 ? end - 600_000 : 0
        try? h.seek(toOffset: from)
        let d = (try? h.readToEnd()) ?? Data()
        var s = String(decoding: d, as: UTF8.self)
        if from > 0, let nl = s.firstIndex(of: "\n") { s = String(s[s.index(after: nl)...]) }
        return s
    }

    private func killPane(_ j: WrapJob) {
        let run = tmux
        q.async { [weak self] in
            let (st, out) = run(["kill-pane", "-t", j.pane], j.ssh)
            Log.w("wrap: kill-pane \(j.pane) on \(j.ssh ?? "this Mac") \(st == 0 ? "ok" : "failed \(st) \(out.prefix(100))")")
            DispatchQueue.main.async {
                if st == 0 { self?.closed(j.id) } else if !out.contains("can't find pane") { self?.say("Couldn't close that chat (see the log)") }
                else { self?.closed(j.id) }
            }
        }
    }

    /// Fresh start: handoff → file on that Mac → new login shell in the same pane → claude with the handoff.
    private func restart(_ j: WrapJob, handoff: String) {
        jobs[j.id]?.st = .start; changed()
        inFlight.insert(j.id)
        let run = tmux
        let doc = freshDoc(handoff: handoff, oldSid: j.sid)
        q.async { [weak self] in
            let rel = ".sw1tcher/fresh/\(j.code).md", file = "~/" + rel
            var ok: Bool
            var flags: [String] = []
            if let h = j.ssh {
                let b64 = Data(doc.utf8).base64EncodedString()
                let sc = "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; mkdir -p ~/.sw1tcher/fresh && find ~/.sw1tcher/fresh -name '*.md' -mtime +7 -delete 2>/dev/null; printf %s \(shQuote(b64)) | base64 -D > ~/\(rel) || exit 3; " +
                         "P=$(tmux display-message -p -t \(shQuote(j.pane)) '#{pane_pid}' 2>/dev/null); " +
                         "[ -n \"$P\" ] && ps -A -o pid=,ppid=,args= | awk -v p=\"$P\" '$1==p || $2==p'; echo SW1FILE"
                let (st, out) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", h, "/bin/sh -c " + shQuote(sc)], timeout: 8)
                ok = st == 0 && out.contains("SW1FILE")
                if let l = out.split(separator: "\n").first(where: { $0.contains("claude") }) { flags = carryFlags(String(l)) }
            } else {
                let dir = NSHomeDirectory() + "/.sw1tcher/fresh"
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".md") {     // handoffs older than 7 days go
                    if let m = mtimeMs(dir + "/" + f), nowMs() - m > 7 * 86_400_000 { try? FileManager.default.removeItem(atPath: dir + "/" + f) } }
                ok = (try? doc.write(toFile: NSHomeDirectory() + "/" + rel, atomically: true, encoding: .utf8)) != nil
                let (pst, pout) = run(["display-message", "-p", "-t", j.pane, "#{pane_pid}"], nil)
                if pst == 0, let pp = Int32(pout.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    let (_, ps) = sh("/bin/ps", ["-A", "-o", "ppid=,args="], timeout: 2)
                    let (_, ps2) = sh("/bin/ps", ["-A", "-o", "pid=,args="], timeout: 2)
                    let mine = ps.split(separator: "\n").filter { parsePpid($0) == pp } + ps2.split(separator: "\n").filter { parsePpid($0) == pp }
                    if let l = mine.first(where: { $0.contains("claude") }) { flags = carryFlags(String(l)) }
                }
            }
            if ok { ok = run(["respawn-pane", "-k", "-t", j.pane, "-c", j.cwd] + NO_ZSH_UPDATE + [(j.ssh == nil ? loginShell() : "/bin/zsh") + " -l"], j.ssh).0 == 0 }
            if ok { usleep(700_000) }                                   // the login shell reads its rc files first
            if ok { ok = run(["send-keys", "-t", j.pane, "-l", freshLine(file: file, flags: flags)], j.ssh).0 == 0 }
            if ok { ok = run(["send-keys", "-t", j.pane, "Enter"], j.ssh).0 == 0 }
            Log.w("wrap: fresh start \(j.id.prefix(8)) in \(j.pane) flags \(flags) \(ok ? "ok" : "FAILED")")
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(j.id)
                if !ok { self.say("Saved, but the fresh chat didn't start (see the log)") }
                DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 4 : 0)) { if self.jobs[j.id]?.code == j.code { self.jobs[j.id] = nil; self.changed() } }
            }
        }
    }
}

/// " 1234 claude --agent helper" → 1234.
func parsePpid(_ l: Substring) -> Int32? { Int32(l.drop { $0 == " " }.prefix { $0.isNumber }) }
