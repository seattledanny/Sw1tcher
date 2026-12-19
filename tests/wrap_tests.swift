// wrap_tests.swift — 0.6.0: wrap-up text + done check, fullness, one-window entries, and a real tmux run on a private socket.
// Build: tools/test.sh. No GUI, never touches your tmux (own -L socket) or your chats.
import AppKit
var pass = 0, fail = 0
func ok(_ c: Bool, _ name: String) { if c { pass += 1 } else { fail += 1; print("FAIL: \(name)") } }

func jl(_ d: [String: Any]) -> String { String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)! }
func userLine(_ t: String) -> String { jl(["type": "user", "message": ["role": "user", "content": t]]) }
func asstLine(_ t: String, side: Bool = false, usage: [String: Int]? = nil) -> String {
    var m: [String: Any] = ["role": "assistant", "content": [["type": "text", "text": t]]]
    if let u = usage { m["usage"] = u }
    return jl(["type": "assistant", "isSidechain": side, "message": m])
}

@main struct T { static func main() {
    Config.shared = Config()
    // ---------- wrap-up prompt + done check ----------
    let code = "48213"
    for mode in [WrapMode.close, .fresh] {
        let p = wrapPrompt(mode: mode, code: code)
        ok(!p.contains("SW1-WRAPPED \(code)") && !p.contains("SW1-WRAPPED  \(code)"), "\(mode): the request never contains the done line itself")
        ok(p.hasPrefix(wrapMarker(code)), "\(mode): starts with the marker")
        ok(!p.contains("\n"), "\(mode): one line (one Enter)")
        ok(p.contains("WITHOUT closing") && !p.contains("CTT"), "\(mode): save without closing")
        ok(wrapPrompt(mode: mode, code: code, howToSave: "run /save-notes").contains("run /save-notes"), "\(mode): howToSave used")
        ok(p.contains("SW1-HANDOFF-BEGIN") == (mode == .fresh), "\(mode): handoff asked only for Fresh start")
    }
    let req = userLine(wrapPrompt(mode: .close, code: code))
    ok(!wrapCheck(tail: req, code: code).done && wrapCheck(tail: req, code: code).sent, "request alone = sent, not done")
    ok(!wrapCheck(tail: asstLine("SW1-WRAPPED \(code)"), code: code).sent, "done line BEFORE any request doesn't count")
    let old = [userLine(wrapPrompt(mode: .close, code: "11111")), asstLine("SW1-WRAPPED 11111")].joined(separator: "\n")
    ok(!wrapCheck(tail: old + "\n" + req, code: code).done, "an older wrap-up's done line doesn't count")
    ok(wrapCheck(tail: [req, asstLine("Saved brief + log.\n\nSW1-WRAPPED \(code)")].joined(separator: "\n"), code: code).done, "done line after the request = done")
    ok(!wrapCheck(tail: [req, asstLine("Plan: save, then end with SW1-WRAPPED \(code). Saving now…"), asstLine("Updating the brief")].joined(separator: "\n"), code: code).done, "review: the line mentioned mid-plan ≠ done")
    ok(!wrapCheck(tail: [req, asstLine("SW1-WRAPPED \(code)\nOne more thing: …")].joined(separator: "\n"), code: code).done, "done line not LAST ≠ done")
    ok(wrapReplied(tail: [req, asstLine("hm?")].joined(separator: "\n"), code: code) && !wrapReplied(tail: req, code: code), "replied = any assistant text after the request")
    ok(wrapCheck(tail: [req, asstLine("`SW1-WRAPPED \(code)`")].joined(separator: "\n"), code: code).done, "done line in backticks = done")
    ok(wrapCheck(tail: [req, asstLine("**SW1-WRAPPED** \(code)")].joined(separator: "\n"), code: code).done, "done line in bold = done")
    ok(!wrapCheck(tail: [req, asstLine("SW1-WRAPPED \(code)9")].joined(separator: "\n"), code: code).done, "longer number ≠ done")
    ok(!wrapCheck(tail: [req, asstLine("SW1-WRAPPED \(code)", side: true)].joined(separator: "\n"), code: code).done, "a subagent's text ≠ done")
    let freq = userLine(wrapPrompt(mode: .fresh, code: code))
    let r = wrapCheck(tail: [freq, asstLine("ok\nSW1-HANDOFF-BEGIN\nGoal: x\nNext: y\nSW1-HANDOFF-END\nSW1-WRAPPED \(code)")].joined(separator: "\n"), code: code)
    ok(r.done && r.handoff == "Goal: x\nNext: y", "fresh: handoff cut out between the markers")
    ok(wrapCheck(tail: [freq, asstLine("SW1-WRAPPED \(code)")].joined(separator: "\n"), code: code).handoff == nil, "fresh: the request's own markers are never the handoff")
    ok(freshDoc(handoff: "H", oldSid: "abcdef0123").contains("H") && freshDoc(handoff: "H", oldSid: "abcdef0123").contains("abcdef01"), "fresh doc carries the handoff")
    ok(carryFlags("claude --agent helper --model opus --resume abc") == ["--agent", "helper", "--model", "opus"], "carry --agent/--model, never --resume")
    ok(carryFlags("/Users/x/.local/bin/claude --agent=helper --dangerously-skip-permissions") == ["--agent=helper", "--dangerously-skip-permissions"], "carry = forms + skip-permissions")
    ok(carryFlags("claude --agent $(rm -rf ~)") == [], "odd flag values are dropped")
    ok(freshLine(file: "~/.sw1tcher/fresh/1.md", flags: ["--agent", "helper"]) == "~/.local/bin/claude '--agent' 'helper' \"$(cat ~/.sw1tcher/fresh/1.md)\"", "fresh line")
    ok(parsePpid(" 412 claude --agent helper") == 412, "ppid parse")

    // ---------- the chat's input box ----------
    let rule = "\u{1B}[38;5;244m" + String(repeating: "─", count: 40)
    ok(promptState(["✻ done", rule, "\u{1B}[39m❯\u{00A0}", rule, "  ⏵⏵ auto mode on"].joined(separator: "\n")) == .empty, "empty prompt (real capture shape)")
    ok(promptState([rule, "❯ fix the bug in", "  the parser", rule].joined(separator: "\n")) == .draft, "typed text = draft")
    ok(promptState([rule, "❯ \u{1B}[2mTry \"how does x work?\"\u{1B}[22m", rule].joined(separator: "\n")) == .empty, "grey placeholder = empty")
    ok(promptState([rule, "❯ \u{1B}[38;5;246mTry \"refactor\"\u{1B}[39m", rule].joined(separator: "\n")) == .empty, "246 placeholder = empty")
    ok(promptState(["Do you want to proceed?", "❯ 1. Yes", "  2. No"].joined(separator: "\n")) == .none, "a menu (no rule above ❯) = no prompt: wait")
    ok(promptState("plain shell $ ") == .none, "a shell = no prompt")
    ok(freshLine(file: "~/f.md", flags: ["--model", "opus[1m]"]) == "~/.local/bin/claude '--model' 'opus[1m]' \"$(cat ~/f.md)\"", "fresh flags quoted (zsh globs)")

    // ---------- fullness ----------
    let u1 = asstLine("x", usage: ["input_tokens": 4, "cache_creation_input_tokens": 4922, "cache_read_input_tokens": 142226, "output_tokens": 50])
    ok(ctxScanLine(Substring(u1))?.tok == 147152, "tokens = input + cache create + cache read")
    ok(ctxScanLine(Substring(asstLine("x", side: true, usage: ["input_tokens": 9]))) == nil, "subagent usage ignored")
    let cb = jl(["type": "system", "subtype": "compact_boundary", "compactMetadata": ["postTokens": 27220, "preTokens": 371553]])
    var c = ctxFold(CtxInfo(), lines: [Substring(u1), Substring(cb)])
    ok(c.cmp == 1 && c.tok == 27220, "compaction: count + new size")
    c = ctxFold(c, lines: [Substring(asstLine("y", usage: ["input_tokens": 1, "cache_read_input_tokens": 290_000]))])
    ok(c.tok == 290_001 && c.cmp == 1, "next reply after compaction")
    ok(ctxWindow(tok: 100, setting: nil) == 400_000 && ctxWindow(tok: 500_000, setting: nil) == 1_000_000 && ctxWindow(tok: 1, setting: 200_000) == 200_000, "window: 400k default, 1M past it, setting wins")
    ok(ctxPct(CtxInfo(tok: 280_000, cmp: 0), window: 400_000) == 70 && ctxNudge(CtxInfo(tok: 280_000, cmp: 0), window: 400_000), "70% = amber")
    ok(!ctxNudge(CtxInfo(tok: 270_000, cmp: 0), window: 400_000) && ctxNudge(CtxInfo(tok: 1, cmp: 1), window: 400_000), "under 70% no amber; compacted = amber")
    ok(ctxPct(CtxInfo(tok: 900_000, cmp: 0), window: 400_000) == 100, "pct capped at 100")
    ok(parseCtxLine("@@CTX@@ abc-123 4,4922,142226 2")?.1 == CtxInfo(tok: 147152, cmp: 2), "remote ctx line")
    ok(parseCtxLine("@@CTX@@ abc-123  0")?.1 == CtxInfo(tok: 0, cmp: 0), "remote ctx line, no reply yet")
    ok(parseCtxLine("@@CTX@@ a;rm 1,2,3 0") == nil, "bad sid refused")
    // incremental reader: append, then rewrite
    let tdir = NSTemporaryDirectory() + "sw1wrap-\(UUID().uuidString.prefix(6))"
    try! FileManager.default.createDirectory(atPath: tdir, withIntermediateDirectories: true)
    let tf = tdir + "/t.jsonl"
    try! (u1 + "\n").write(toFile: tf, atomically: true, encoding: .utf8)
    let rd = CtxReader()
    ok(rd.read(tf)?.tok == 147152, "reader: first read")
    let fh = FileHandle(forWritingAtPath: tf)!; fh.seekToEndOfFile(); fh.write(Data((cb + "\n" + asstLine("half")).utf8)); try? fh.close()   // last line not finished
    ok(rd.read(tf) == CtxInfo(tok: 27220, cmp: 1), "reader: only new whole lines; a half line waits")
    let fh2 = FileHandle(forWritingAtPath: tf)!; fh2.seekToEndOfFile(); fh2.write(Data("\n".utf8)); try? fh2.close()
    ok(rd.read(tf) == CtxInfo(tok: 27220, cmp: 1), "reader: finished line without usage changes nothing")
    try! (asstLine("z", usage: ["input_tokens": 7]) + "\n").write(toFile: tf, atomically: true, encoding: .utf8)
    ok(rd.read(tf) == CtxInfo(tok: 7, cmp: 0), "reader: a shorter (rewritten) file is read from the start")
    // the remote script part, run here against a fake HOME (pid = this shell, alive)
    do {
        let home = tdir + "/home"
        try! FileManager.default.createDirectory(atPath: home + "/.claude/sessions", withIntermediateDirectories: true)
        try! FileManager.default.createDirectory(atPath: home + "/.claude/projects/-x", withIntermediateDirectories: true)
        try! ([u1, cb, asstLine("q", usage: ["input_tokens": 3, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 1000])].joined(separator: "\n") + "\n")
            .write(toFile: home + "/.claude/projects/-x/abcd-1234.jsonl", atomically: true, encoding: .utf8)
        let script = "echo '{\"pid\":'$$',\"sessionId\":\"abcd-1234\",\"cwd\":\"/x\"}' > ~/.claude/sessions/$$.json; " + ctxRemoteScriptPart()
        let (st, out) = sh("/usr/bin/env", ["HOME=" + home, "/bin/sh", "-c", script], timeout: 5)
        let line = out.split(separator: "\n").first { $0.hasPrefix("@@CTX@@") }
        ok(st == 0 && line.flatMap { parseCtxLine($0) }.map { $0.0 == "abcd-1234" && $0.1 == CtxInfo(tok: 1003, cmp: 1) } == true, "remote script: last usage + compactions (\(out.prefix(80)))")
        let snap = parseRemoteSnap("@@SW1@@\n" + out)
        ok(snap?.ctx["abcd-1234"]?.tok == 1003 && snap?.chats.isEmpty == true, "remote snap: ctx lines kept apart from chat lines")
    }

    // ---------- one window: tmux windows → entries ----------
    let sql = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    let s = try! Store(dir: URL(fileURLWithPath: tdir + "/db"), schemaSQL: sql)
    s.ensureMachine(Config.local, host: "test")
    let h = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "h"
    do {
        let m = Model(store: s)
        ok(m.oneSession == "sw1", "one session default = sw1")
        var g = Entry(id: "G", machine: Config.local, createdAt: nowMs()); g.title = "sw1 · work — \(h)"; g.cleanTitle = cleanTitle(g.title); g.wid = 77
        m.entries["G"] = g
        var other = Entry(id: "O", machine: Config.local, createdAt: nowMs()); other.title = "3 · zsh — \(h)"; other.cleanTitle = cleanTitle(other.title)
        m.entries["O"] = other
        var sn = TmuxSnap(); sn.oneCreated = "1700000000"
        sn.wins = [TmuxWin(session: "sw1", windowId: "@1", active: true, gibson: "", name: "claude", paneTitle: "work: 0.6.0 build", index: 0, path: "/Users/x/app"),
                   TmuxWin(session: "sw1", windowId: "@2", active: false, gibson: "", name: "zsh", paneTitle: h, index: 1),
                   TmuxWin(session: "3", windowId: "@9", active: true, gibson: "", name: "zsh", paneTitle: "")]
        sn.chats = [ChatSession(pid: 1, session: "sid-one-1", cwd: "/Users/x/app", status: "busy", statusAt: 5, name: "", tmux: "sw1:@1.%11")]
        sn.ctx = ["sid-one-1": CtxInfo(tok: 300_000, cmp: 0)]
        m.testSetLocalTmux(sn); m.ctxBySid = sn.ctx
        m.applyChats([], local: sn)
        ok(m.oneHost == "G", "the Ghostty window showing sw1 = the host")
        ok(m.oneWin.count == 2 && Set(m.oneWin.values) == ["@1", "@2"], "each sw1 tmux window = its own entry")
        let e1 = m.oneWin.first { $0.value == "@1" }!.key, e2 = m.oneWin.first { $0.value == "@2" }!.key
        ok(m.entries[e1]?.chatSession == "sid-one-1" && m.entries[e1]?.activity == "busy", "chat + busy on its own tmux window")
        ok(m.entries[e2]?.chatSession == nil, "plain shell window: no chat")
        ok(m.entries[e1]?.wid == 77, "virtual entries share the host's window id")
        let ids = m.ordered.map { $0.id }
        ok(!ids.contains("G") && ids.contains(e1) && ids.contains(e2) && ids.contains("O"), "host hidden; tmux windows + other windows listed")
        let rows = m.snapshotEntries().0
        let r1 = rows.first { ($0["id"] as? String) == e1 }!
        ok(r1["title"] as? String == "work: 0.6.0 build", "name = the pane title Claude sets")
        ok((rows.first { ($0["id"] as? String) == e2 }!["title"] as? String) == "zsh", "plain window: host-ish pane title → window name")
        ok((r1["ctx"] as? [String: Any])?["pct"] as? Int == 75 && r1["nudge"] as? Bool == true, "snapshot: ctx 75% + amber")
        ok(r1["twin"] as? Bool == true && r1["one"] as? Bool == true, "snapshot: twin + one")
        ok(r1["wrap"] is NSNull, "snapshot: no wrap job")
        ok(m.searchChats(e1) == ["sid-one-1"] && m.searchChats(e2).isEmpty, "search chats per tmux window, not the whole session")
        let cp = m.chatPane(e1)
        ok(cp?.pane == "%11" && cp?.ssh == nil && cp?.sid == "sid-one-1" && cp?.cwd == "/Users/x/app", "chat pane for the wrap-up")
        ok(m.chatPane(e2) == nil, "no chat → no wrap-up pane")
        // focus on the host = its active tmux window
        m.focused(wid: nil); m.widToEntry[77] = "G"; m.focused(wid: 77)
        ok(m.current == e1, "focusing the one window = its active tmux window")
        // switch tmux windows inside it
        sn.wins[0] = TmuxWin(session: "sw1", windowId: "@1", active: false, gibson: "", name: "claude", paneTitle: "work: 0.6.0 build", index: 0)
        sn.wins[1] = TmuxWin(session: "sw1", windowId: "@2", active: true, gibson: "", name: "zsh", paneTitle: h, index: 1)
        m.testSetLocalTmux(sn); m.applyChats([], local: sn)
        ok(m.current == e2, "current follows the tmux window on screen")
        // a window closes
        sn.wins.remove(at: 1); m.testSetLocalTmux(sn); m.applyChats([], local: sn)
        ok(m.entries[e2]?.state == "closed" && m.oneWin[e2] == nil && m.current == nil, "tmux window gone → entry closed")
        // tmux hiccup: no session_created → keep
        var hic = sn; hic.oneCreated = ""; m.applyChats([], local: hic)
        ok(m.entries[e1]?.state == "live" && m.tmuxOf[e1] != nil, "no birth time this poll → keep the entries")
        // Ghostty window closed: chats live on (entries stay, no host)
        m.entries["G"]?.state = "closed"; m.applyChats([], local: sn)
        ok(m.oneHost == nil && m.entries[e1]?.state == "live", "Ghostty window closed: tmux windows stay live (reattach on jump)")
        // a new model run (restart) keeps the same entry for the same tmux window
        m.entries["G"]?.state = "live"; m.applyChats([], local: sn)
        let m2 = Model(store: s)
        m2.entries["G"] = m.entries["G"]!
        m2.testSetLocalTmux(sn); m2.applyChats([], local: sn)
        ok(m2.oneWin.first { $0.value == "@1" }?.key == e1, "restart: same tmux window → same entry (name/icon kept)")
        var sn3 = sn; sn3.oneCreated = "1800000000"; m2.testSetLocalTmux(sn3); m2.applyChats([], local: sn3)
        ok(m2.oneWin.first { $0.value == "@1" }?.key != e1, "tmux server restarted (new birth time) → never the old entry")
        // 0.7.1.1: tmux lists NO sw1 windows for a poll or few (hiccup) → keep every card, same ids; only N in a row closes
        let m3 = Model(store: s); m3.entries["G"] = m.entries["G"]!
        m3.testSetLocalTmux(sn); m3.applyChats([], local: sn)
        let k1 = m3.oneWin.first { $0.value == "@1" }!.key
        var none = sn; none.wins = none.wins.filter { $0.session != "sw1" }
        for _ in 1..<Model.oneEmptyLimit { m3.testSetLocalTmux(none); m3.applyChats([], local: none) }
        ok(m3.entries[k1]?.state == "live", "0.7.1.1: \(Model.oneEmptyLimit - 1) empty polls in a row → cards kept")
        m3.testSetLocalTmux(sn); m3.applyChats([], local: sn)
        ok(m3.oneWin.first { $0.value == "@1" }?.key == k1 && m3.entries[k1]?.state == "live", "0.7.1.1: windows back → same entry id (name/icon kept)")
        for _ in 1...Model.oneEmptyLimit { m3.testSetLocalTmux(none); m3.applyChats([], local: none) }
        ok(m3.entries[k1]?.state == "closed", "0.7.1.1: \(Model.oneEmptyLimit) empty polls in a row → really gone, closed")
    }

    // ---------- real tmux on a private socket: wrap-up types, done → kill-pane; fresh start restarts the pane ----------
    if let tm = ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
        let sock = "sw1wt\(getpid())"
        let run: TmuxRun = { args, _ in sh(tm, ["-L", sock] + args, timeout: 3) }
        _ = run(["-f", "/dev/null", "new-session", "-d", "-s", "sw1", "-x", "200", "-y", "50", "cat"], nil)
        _ = run(["new-window", "-t", "sw1:", "cat"], nil)
        let panes = run(["list-panes", "-s", "-t", "sw1", "-F", "#{pane_id}"], nil).1.split(separator: "\n").map(String.init)
        ok(panes.count == 2, "test tmux: 2 panes")
        let w = WrapUp(); w.tmux = run; w.checkPane = false
        var st = "busy", closedIds: [String] = []
        w.status = { _ in (st, true) }
        w.closed = { closedIds.append($0) }
        var said: [String] = []; w.say = { said.append($0) }
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        w.start(id: "X", mode: .close, sid: "abcd-ffff-0000", pid: 1, pane: panes[0], ssh: nil, cwd: "/tmp")
        ok(w.jobs["X"]?.st == .wait, "busy chat: waits")
        ok((w.snapshot("X") as? [String: Any])?["st"] as? String == "wait", "snapshot says wait")
        spin(1.3)
        ok(!run(["capture-pane", "-p", "-t", panes[0]], nil).1.contains("[sw1 wrap"), "nothing typed while busy")
        st = "idle"; spin(1.5)
        let screen = run(["capture-pane", "-p", "-J", "-t", panes[0]], nil).1
        ok(w.jobs["X"]?.st == .wrap && screen.contains("[sw1 wrap "), "idle → the wrap-up line is typed into ITS pane only")
        ok(!run(["capture-pane", "-p", "-t", panes[1]], nil).1.contains("[sw1 wrap"), "other pane untouched")
        // force = close now
        _ = w.force("X"); spin(0.6)
        ok(w.jobs["X"] == nil && closedIds == ["X"], "✕ again: closed now")
        ok(!run(["list-panes", "-s", "-t", "sw1", "-F", "#{pane_id}"], nil).1.contains(panes[0]), "its pane is gone")
        // fresh start: done via a fake transcript in a temp projects dir is covered by wrapCheck; here the restart step
        // (respawn + type) on the remaining pane, through a fake handoff (direct call of the same tmux steps)
        _ = run(["respawn-pane", "-k", "-t", panes[1], "-c", "/tmp", "/bin/sh"], nil); usleep(300_000)
        _ = run(["send-keys", "-t", panes[1], "-l", "echo SW1FRESH-\(getpid())"], nil); _ = run(["send-keys", "-t", panes[1], "Enter"], nil); usleep(400_000)
        ok(run(["capture-pane", "-p", "-t", panes[1]], nil).1.contains("SW1FRESH-\(getpid())"), "respawned pane takes the typed line (fresh-start path)")
        // the real pane check: the chat's tty must be the pane's tty, and its prompt must be empty
        let box = "printf '%s\\n' '────────' '❯ ' '────────'; exec cat"
        let draft = "printf '%s\\n' '────────' '❯ half typed' '────────'; exec cat"
        let mk = { (c: String) -> [String] in run(["new-window", "-P", "-F", "#{pane_id} #{pane_pid}", "-t", "sw1:", "/bin/sh", "-c", c], nil).1
            .trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init) }
        let boxP = mk(box), draftP = mk(draft)
        usleep(400_000)
        let w2 = WrapUp(); w2.tmux = run
        var said2: [String] = []; w2.say = { said2.append($0) }
        w2.status = { _ in ("idle", true) }
        w2.start(id: "D", mode: .close, sid: "abcd-0000-0001", pid: Int32(draftP[1])!, pane: draftP[0], ssh: nil, cwd: "/tmp"); spin(1.0)
        ok(w2.jobs["D"] == nil && said2.last?.contains("typed") == true, "draft in the prompt: refused, nothing typed (\(said2))")
        ok(!run(["capture-pane", "-p", "-t", draftP[0]], nil).1.contains("[sw1 wrap"), "draft pane untouched")
        w2.start(id: "W", mode: .close, sid: "abcd-0000-0002", pid: Int32(draftP[1])!, pane: boxP[0], ssh: nil, cwd: "/tmp"); spin(1.0)
        ok(w2.jobs["W"] == nil && said2.last?.contains("moved") == true, "chat pid not in that pane (tty differs): refused")
        w2.start(id: "B", mode: .close, sid: "abcd-0000-0003", pid: Int32(boxP[1])!, pane: boxP[0], ssh: nil, cwd: "/tmp"); spin(1.0)
        ok(w2.jobs["B"]?.st == .wrap && run(["capture-pane", "-p", "-J", "-t", boxP[0]], nil).1.contains("[sw1 wrap "), "empty prompt + same tty: typed")
        // give-up: no transcript ever (request never seen) → stops after 20 s idle; here sped up via idleSince
        w2.jobs["B"]?.idleSince = Date().addingTimeInterval(-30); w2.jobs["B"]?.lastCheck = .distantPast; w2.tick(); spin(1.0)
        ok(w2.jobs["B"] == nil && said2.last?.contains("didn't reach") == true, "request never in the transcript → stop, nothing closed")
        ok(run(["list-panes", "-s", "-t", "sw1", "-F", "#{pane_id}"], nil).1.contains(boxP[0]), "…and the pane is still there")
        // a chat missing from ONE poll never closes anything
        var alive = false
        let w3 = WrapUp(); w3.tmux = run; w3.checkPane = false; w3.status = { _ in ("busy", alive) }; w3.say = { _ in }
        w3.start(id: "M", mode: .close, sid: "abcd-0000-0004", pid: 1, pane: boxP[0], ssh: nil, cwd: "/tmp")
        w3.tick(); w3.tick(); alive = true; w3.tick()
        ok(w3.jobs["M"] != nil && w3.jobs["M"]?.deadMisses == 0, "2 missed polls: job kept")
        alive = false; for _ in 0..<5 { w3.tick() }
        ok(w3.jobs["M"] == nil && run(["list-panes", "-s", "-t", "sw1", "-F", "#{pane_id}"], nil).1.contains(boxP[0]), "5 misses: job stops, pane NOT killed")
        // ✕ during the fresh chat's start = ignored
        let w4 = WrapUp(); w4.say = { _ in }; w4.jobs["F"] = WrapJob(id: "F", mode: .fresh, st: .start, code: "1", sid: "s", pid: 1, pane: boxP[0], ssh: nil, cwd: "/", at: nowMs())
        ok(!w4.force("F") && w4.jobs["F"] != nil, "✕ while the fresh chat starts: ignored")
        _ = run(["kill-server"], nil)
    } else { print("skip: no tmux here") }

    print("wrap tests: \(pass) pass, \(fail) fail")
    exit(fail == 0 ? 0 : 1)
} }
