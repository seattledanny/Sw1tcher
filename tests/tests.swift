// tests.swift — no-GUI checks (no Accessibility needed). Build: tools/test.sh
import AppKit
var pass = 0, fail = 0
func ok(_ c: Bool, _ name: String) { if c { pass += 1 } else { fail += 1; print("FAIL: \(name)") } }

@main struct T { static func main() {
    Config.shared = Config()                 // never the config file of the Mac running the tests
    ok(Config.machineId("laptop") == Config.local && Config.machineId("mini") == Config.remote && Config.machineId(nil) == Config.local && Config.machineId("remote") == Config.remote, "old machine ids map to local / remote")
    // store: fresh db, schema v1, save/load, pins renumber, unique pin index, nesting trigger, backup
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw1test-\(UUID().uuidString.prefix(6))")
    let sql = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    let s = try! Store(dir: dir, schemaSQL: sql)
    ok(s.db.userVersion() == 2, "user_version = 2 (0.5.2 icon)")
    s.ensureMachine(Config.local, host: "test")
    let now = nowMs()
    var a = Entry(id: "A", machine: Config.local, createdAt: now - 5000); a.lastFocused = now - 60_000; a.title = "✳ Fox story"; a.cleanTitle = cleanTitle(a.title)
    var b = Entry(id: "B", machine: Config.local, createdAt: now - 4000); b.lastFocused = now - 1_000
    var c = Entry(id: "C", machine: Config.local, createdAt: now - 3000)                       // never seen
    var d = Entry(id: "D", machine: Config.local, createdAt: now - 2000); d.lastFocused = now - 10; d.state = "closed"
    var e = Entry(id: "E", machine: Config.local, createdAt: now - 1000); e.lastFocused = now - 5; e.archivedAt = now
    for x in [a, b, c, d, e] { s.save(x) }
    ok(s.loadEntries().count == 5, "5 entries saved + loaded")
    ok(s.loadEntries().first { $0.id == "A" }?.cleanTitle == "Fox story", "clean title stored")
    ok(orderEntries([a, b, c, d, e]).map { $0.id } == ["B", "A", "C"], "order: hot → cold, never-seen last, closed + archived hidden")
    // 0.4.1 (smoke FAIL 12/15): hover only for entries the snapshot carries; a plain no-tmux window still counts
    ok(isShown(b) && isShown(c) && !isShown(d) && !isShown(e), "hover: live plain windows shown, closed + archived not")
    ok([a, b, c, d, e].filter(isShown).map { $0.id }.sorted() == orderEntries([a, b, c, d, e]).map { $0.id }.sorted(), "hover gate = snapshot set")
    a.pinOrder = 1; c.pinOrder = 2
    ok(orderEntries([a, b, c, d, e]).map { $0.id } == ["A", "C", "B"], "order: pins first in pin order")
    s.savePins(["C", "A"])
    let pins = s.loadEntries().filter { $0.pinOrder != nil }.sorted { $0.pinOrder! < $1.pinOrder! }.map { $0.id }
    ok(pins == ["C", "A"], "pins renumbered 1..n in one transaction")
    ok((try? s.db.run("UPDATE entries SET pin_order=1 WHERE id='B'")) == nil, "unique pin index refuses a second #1")
    ok((try? s.db.run("UPDATE entries SET parent_id='A' WHERE id='B'")) != nil, "nest one level ok")
    ok((try? s.db.run("UPDATE entries SET parent_id='B' WHERE id='C'")) == nil, "nest two levels refused")
    ok((try? s.db.run("UPDATE entries SET activity='ask' WHERE id='A'")) != nil, "activity 'ask' allowed")
    s.bind("A", "cgwid", "123"); s.bind("A", "cgwid", "123", live: false)
    ok(s.bindings(kind: "cgwid").first?.live == false, "binding upsert")
    s.event("A", "focus"); ok(((try? s.db.rows("SELECT count(*) n FROM events"))?.first?["n"] as? Int64) == 1, "event logged")
    s.dailyCare()
    ok(FileManager.default.fileExists(atPath: dir.appendingPathComponent("backups").path), "daily backup made")
    let attrs = try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("sw1tcher.db").path)
    ok((attrs?[.posixPermissions] as? Int) == 0o600, "db file mode 600")
    // fts5 present
    ok((try? s.db.run("INSERT INTO text_index(text, role, source_id, at) VALUES('hello world','user',1,1)")) != nil, "fts5 insert")
    ok(((try? s.db.rows("SELECT count(*) n FROM text_index WHERE text_index MATCH 'hel*'"))?.first?["n"] as? Int64) == 1, "fts5 prefix search")
    // titles
    ok(cleanTitle("✳ Office PC network visibility") == "Office PC network visibility", "clean ✳")
    ok(cleanTitle("⠋ Building (3)") == "Building", "clean spinner + counter")
    ok(cleanTitle("~/code") == "~/code", "plain title kept")
    // spaces + skylight (no AX needed)
    let (map, active) = spaceTable()
    ok(!map.isEmpty && !active.isEmpty, "space table readable (\(map.count) spaces, active \(active.sorted()))")
    let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    ok(dlsym(sky, "_SLPSSetFrontProcessWithOptions") != nil && dlsym(sky, "SLPSPostEventRecordTo") != nil, "SkyLight focus calls present")
    try? FileManager.default.removeItem(at: dir)
    // V11 Peek + tmux title (12/2)
    ok(parseTmuxTitle("bbb-drums · claude — studio-mac") == TmuxTitle(session: "bbb-drums", window: "claude", host: "studio-mac"), "tmux title parsed")
    ok(parseTmuxTitle("✳ build-job · 2.1.330 — studio-mac")?.session == "build-job", "tmux title with Claude glyph")
    ok(parseTmuxTitle("Fox story with delayed Bash run") == nil, "plain title = no tmux")
    ok(parseTmuxTitle("a b · c — host") == nil, "session with a space = not tmux")
    ok(lastLines("a\n\n  \nb\nc  \n\u{1B}[31md\u{1B}[0m\ne\n\n") == ["b", "c", "d", "e"], "last 4 non-empty lines, ANSI stripped")
    ok(lastLines("") == [], "no text = no lines")
    ok(lastLines(dropTUIChrome("built the bar\nall 34 pass\n────────\n❯ \n────────\n  ⏵⏵ auto mode on (shift+tab to cycle)\n")) == ["built the bar", "all 34 pass"], "Claude TUI chrome dropped")
    let tj = #"{"type":"user","message":{"content":"fix the bar"}}"# + "\n" + #"{"type":"assistant","message":{"content":[{"type":"tool_use"},{"type":"text","text":"Done.\nBar fixed."}]}}"# + "\n" + #"{"type":"mode"}"#
    ok(lastLines(transcriptText(tj)) == ["> fix the bar", "Done.", "Bar fixed."], "transcript tail → text lines")
    // ALL-TMUX (12/2): tmux list, chats per session, names, hosts
    let U = TMUX_SEP
    let rows: [[String]] = [
        ["bbb-drums", "@8", "1", "", "claude", "0", "✳ Drum fills"],
        ["bbb-drums-32", "@8", "1", "", "claude", "0", "✳ Drum fills"],
        ["3", "@20", "0", "", "zsh", "1", "my-macbook.local"],
        ["3", "@21", "1", "", "claude", "0", "⠋ Fox story"],
        ["4", "@22", "1", "", "zsh", "0", "my-macbook"],
        ["home", "@30", "1", "Face chat", "node", "0", "x"]]
    let lw: String = rows.map { $0.joined(separator: U) }.joined(separator: "\n") + "\njunk line\n"
    let tws = parseTmuxWindows(lw)
    ok(tws.count == 6 && tws[3] == TmuxWin(session: "3", windowId: "@21", active: true, gibson: "", name: "claude", paneTitle: "⠋ Fox story", index: 0), "tmux list parsed, junk skipped")
    ok(chatWindowId("bbb-drums:@8.%8") == "@8" && chatWindowId("a:b:@491.%507") == "@491" && chatWindowId("") == nil, "chat tmux field → window id")
    ok(titleHost("3 · claude — my-macbook") == "my-macbook" && titleHost("Fox story") == nil && titleHost("a — b c") == nil, "title host")
    ok(tmuxSession(title: "bbb-drums-32 · claude — studio-mac", wins: tws) == "bbb-drums-32", "session from #S · #W title")
    ok(tmuxSession(title: "Face chat — studio-mac", wins: tws) == "home", "session from @gibson_title")
    ok(tmuxSession(title: "gone · zsh — studio-mac", wins: tws) == nil, "unknown session = nil")
    func chat(_ sid: String, _ tm: String, _ st: String, _ at: Int64) -> ChatSession { ChatSession(pid: 1, session: sid, cwd: "/", status: st, statusAt: at, name: "", tmux: tm) }
    var sn = TmuxSnap(); sn.wins = tws
    sn.chats = [chat("d1", "bbb-drums:@8.%8", "idle", 5), chat("f1", "3:@21.%30", "busy", 9), chat("z1", "3:@20.%29", "waiting", 7)]
    let a3 = tmuxActivity(session: "3", snap: sn)
    ok(a3.status == "ask" && a3.chat == "f1" && a3.at == 9 && a3.winCount == 2 && a3.activeName == "claude", "session 3: background ask wins, on-screen chat picked, 2 tabs")
    ok(a3.tabs == [TmuxTab(index: 0, name: "claude", active: true, status: "busy"), TmuxTab(index: 1, name: "zsh", active: false, status: "ask")], "V13 tabs: by index, own status per tmux window")
    ok(parseTmuxWindows(["s", "@1", "1", "", "w", "x", "t"].joined(separator: U)).isEmpty, "bad window index = skipped")
    // 0.4.2: pane_current_path (8 fields) → the title bar folder; the 7-field list still parses
    let p8 = parseTmuxWindows(["4", "@7", "1", "", "notes-f4", "1", "/Users/someone/Documents/My Notes", "✳ Notes chat"].joined(separator: U))
    ok(p8.count == 1 && p8[0].path == "/Users/someone/Documents/My Notes" && p8[0].paneTitle == "✳ Notes chat" && p8[0].index == 1, "tmux list with pane path parsed")
    let p7 = parseTmuxWindows(["4", "@7", "1", "", "w", "1", "plain title"].joined(separator: U))
    ok(p7.count == 1 && p7[0].path == "" && p7[0].paneTitle == "plain title", "tmux list without pane path still parsed")
    let actP = tmuxActivity(session: "4", snap: TmuxSnap(wins: p8, chats: []))
    ok(actP.path == "/Users/someone/Documents/My Notes", "activity carries the on-screen pane folder")
    ok(tmuxFolder(FileManager.default.homeDirectoryForCurrentUser.path + "/Documents/My Notes") == "~/Documents/My Notes", "own home → ~")
    ok(tmuxFolder("/Users/someone/Documents/My Notes") == "~/Documents/My Notes", "other Mac's home (remote over ssh) → ~")
    ok(tmuxFolder("/Users/someone") == "~" && tmuxFolder("/opt/x") == "/opt/x", "home alone = ~, outside home unchanged")
    // 0.4.2: titled window just switched (stale poll still marks the other window active) → still the same session
    let sw = [TmuxWin(session: "4", windowId: "@1", active: true, gibson: "", name: "zsh", paneTitle: "", index: 0),
              TmuxWin(session: "4", windowId: "@2", active: false, gibson: "Fox story", name: "claude", paneTitle: "", index: 1)]
    ok(tmuxSession(title: "Fox story — my-macbook", wins: sw) == "4", "gibson title matches right after a tmux window switch")
    let two = sw + [TmuxWin(session: "5", windowId: "@9", active: false, gibson: "Fox story", name: "claude", paneTitle: "", index: 0)]
    ok(tmuxSession(title: "Fox story — my-macbook", wins: two) == nil, "same title in two sessions stays unknown")
    ok(tmuxActivity(session: "bbb-drums-32", snap: sn).chat == "d1", "grouped session sees the base session's chat (same @id)")
    ok(tmuxActivity(session: "4", snap: sn).status == "none", "plain shell session = none")
    ok(tmuxDisplayName(session: "3", window: "claude", paneTitle: "⠋ Fox story", host: "my-macbook") == "Fox story", "numbered session → pane title")
    ok(tmuxDisplayName(session: "4", window: "zsh", paneTitle: "my-macbook.local", host: "my-macbook") == "zsh", "numbered, pane title = host → window name")
    ok(tmuxDisplayName(session: "bbb-drums", window: "claude", paneTitle: "x", host: "h") == "bbb-drums · claude", "named session keeps session · window, host dropped")
    let rs = parseRemoteSnap(lw + "@@SW1@@\n" + #"{"pid":11,"sessionId":"m1","cwd":"/","status":"busy","tmux":"home:@30.%1"}"# + "\n" + #"{"pid":12,"sessionId":"m2","cwd":"/","status":"idle"}"# + "\nnot json\n")
    ok(rs?.wins.count == 6 && rs?.chats.map { $0.session } == ["m1"], "remote poll parsed (tmux chats only)")
    ok(parseRemoteSnap("ssh: connect refused") == nil, "remote poll without marker = failed")
    ok(parseRemoteSnap(["x", "@9", "1", "", "w", "0", "see @@SW1@@ here"].joined(separator: U) + "\n@@SW1@@\n")?.wins.count == 1, "marker inside a pane title is not the marker")
    ok(tmuxRemoteScript().hasSuffix("exit 0"), "remote poll ends ok even if the last chat file is dead")
    var sn2 = TmuxSnap(); sn2.wins = tws; sn2.chats = [chat("q", "4:@22.%1", "", 3)]
    ok(tmuxActivity(session: "4", snap: sn2).status == "unknown", "chat with no status = unknown, not idle")
    ok(a3.onScreen == "f1" && tmuxActivity(session: "bbb-drums", snap: sn).onScreen == "d1", "on-screen chat for Peek")
    ok(sshHostFor(target: "me@studio-mac", titleHost: "studio-mac") != nil && sshHostFor(target: "me@studio-mac", titleHost: "evil") == nil && sshHostFor(target: "-oProxy", titleHost: "-oProxy") == nil, "ssh only to the configured host")
    Config.shared.remoteSSH = "me@studio-mac"; Config.shared.remoteHosts = ["studio.lan"]
    ok(sshHostFor(target: "me@studio-mac", titleHost: "studio") == "me@studio-mac" && sshHostFor(target: "me@other", titleHost: "studio") == nil, "remote.hosts aliases only for the configured target")
    ok(machineFor(host: "studio-mac") == Config.remote && machineFor(host: "studio") == Config.remote && machineFor(host: "someone-else") == Config.local, "machine id from the host")
    Config.shared = Config()
    ok(machineFor(host: "studio-mac") == Config.local && sshHostFor(target: nil, titleHost: "studio-mac") == nil, "remote off = everything local, no ssh")
    // 0.4.2 #3: only a restarted / new Ghostty expires its window ids
    ok(survivingPids(old: "100@5,200@9", new: "100@5,200@9,300@12") == [100, 200], "ids kept when a second Ghostty starts")
    ok(survivingPids(old: "100@5", new: "100@7") == [], "same pid, new launch = expired")
    ok(survivingPids(old: "", new: "100@5") == [], "first run = nothing kept")
    // 0.4.2 #5: prompt on screen
    ok(promptOnScreen("⏺ Bash(rm x)\n\n Do you want to proceed?\n ❯ 1. Yes\n   2. No\n"), "permission prompt = needs you")
    ok(promptOnScreen(" ❯ 1. Option A\n   2. Option B\n   3. Type something\n"), "question menu = needs you")
    ok(!promptOnScreen("⏺ Done. Fixed the hover.\n\n> \n  ? for shortcuts\n"), "idle prompt box = not needs you")
    ok(!promptOnScreen("1. first step\n2. second step\n"), "plain numbered list = not needs you")
    ok(chatPaneId("chats:@12.%40") == "%40" && chatPaneId("x:@1") == nil, "pane id from tmux field")
    // 0.4.2 #2: a Ghostty window that runs ssh into the remote Mac's tmux
    let ps = parsePsLine("  4321   999 ssh -t -o ServerAliveInterval=10 studio tmux new -A -s chats")
    ok(ps?.0 == 4321 && ps?.1 == 999 && ps?.2 == "ssh -t -o ServerAliveInterval=10 studio tmux new -A -s chats", "ps line parsed")
    let alias = ["/usr/bin/ssh -t -o ServerAliveInterval=10 studio tmux new -A -s chats", "/bin/bash /Users/x/bin/attach-script"]
    ok(sshTmuxHint(chain: alias, peekTarget: "me@studio-mac") == nil, "an alias host not in remote.hosts = no hint")
    Config.shared.remoteSSH = "me@studio-mac"; Config.shared.remoteHosts = ["studio"]
    let h1 = sshTmuxHint(chain: alias, peekTarget: "me@studio-mac")
    ok(h1?.host == "studio-mac" && h1?.session == "chats", "ssh alias in remote.hosts → remote host + session")
    Config.shared = Config()
    let h2 = sshTmuxHint(chain: ["ssh me@studio-mac.local tmux attach -t chats-2"], peekTarget: "me@studio-mac")
    ok(h2?.host == "studio-mac" && h2?.session == "chats-2", "ssh full host, attach -t")
    ok(sshTmuxHint(chain: ["ssh -t studio-mac"], peekTarget: "me@studio-mac")?.session == nil, "ssh -t alone names no session")
    ok(sshTmuxHint(chain: ["ssh github.com"], peekTarget: "me@studio-mac") == nil, "ssh elsewhere = no hint")
    ok(sshTmuxHint(chain: ["ssh studio-mac"], peekTarget: nil) == nil, "no remote.ssh = no hint")
    ok(sshTmuxHint(chain: ["ssh-agent -l"], peekTarget: "me@studio-mac") == nil, "ssh-agent is not ssh")
    // 0.4.3: Ghostty / Claude glyphs in front of a tmux title ("🔔 4 · tw0 — my-macbook" = no tmux, no needs-you)
    for pre in ["🔔 ", "✳ ", "◐ ", "🔔\u{FE0F} ", "⠋ ", "● ", "🔔 ✳ ", "  🔔  "] {
        let t = parseTmuxTitle(pre + "4 · tw0 — my-macbook")
        ok(t?.session == "4" && t?.window == "tw0" && t?.host == "my-macbook", "tmux title with prefix '\(pre)' parses")
        ok(tmuxSession(title: pre + "4 · tw0 — my-macbook", wins: [TmuxWin(session: "4", windowId: "@1", active: true, gibson: "", name: "tw0", paneTitle: "")]) == "4", "session found with prefix '\(pre)'")
    }
    ok(cleanTitle("🔔 ~/Documents/My Notes") == "~/Documents/My Notes" && cleanTitle("~/x") == "~/x" && cleanTitle("/usr/bin") == "/usr/bin", "glyphs stripped, ~ and / kept")
    ok(cleanTitle("4 · tw0 🔔") == "4 · tw0 🔔" && cleanTitle("1password") == "1password", "only LEADING glyphs go; digits stay")
    // needs-you from tmux state, not the title: a title we can't read keeps the last session
    do {
        let m = Model(store: s)
        let h = ProcessInfo.processInfo.hostName.split(separator: ".").first.map(String.init) ?? "h"
        var w = Entry(id: "T4", machine: Config.local, createdAt: nowMs()); w.title = "4 · tw0 — \(h)"; w.cleanTitle = cleanTitle(w.title)
        m.entries["T4"] = w
        var sn = TmuxSnap(); sn.wins = [TmuxWin(session: "4", windowId: "@1", active: true, gibson: "", name: "tw0", paneTitle: ""),
                                        TmuxWin(session: "4", windowId: "@2", active: false, gibson: "", name: "tw1", paneTitle: "", index: 1)]
        sn.chats = [ChatSession(pid: 1, session: "q1", cwd: "/", status: "waiting", statusAt: 5, name: "", tmux: "4:@2.%9")]
        m.applyChats([], local: sn)
        ok(m.entries["T4"]?.activity == "ask", "needs-you from a BACKGROUND tmux window")
        w = m.entries["T4"]!; w.title = "🔔 4 · tw0 — \(h)"; m.entries["T4"] = w; m.applyChats([], local: sn)
        ok(m.entries["T4"]?.activity == "ask" && m.tmuxOf["T4"]?.session == "4", "bell title: still tmux 4, still needs you")
        w = m.entries["T4"]!; w.title = "⚠︎ something else — \(h)"; m.entries["T4"] = w; m.applyChats([], local: sn)
        ok(m.tmuxOf["T4"]?.session == "4" && m.entries["T4"]?.activity == "ask", "unreadable title keeps the last tmux session")
    }
    // 0.5.3 last seen (plain tab in use said "quiet 13 days")
    do {
        let n: Int64 = 2_000_000_000_000, day: Int64 = 86_400_000
        ok(chatLastSeen(statusAt: n - 13 * day, transcriptAt: n - 60_000, ttyAt: nil, now: n) == (n - 60_000) / 30_000 * 30_000, "last seen: transcript beats an old status")
        ok(chatLastSeen(statusAt: n - 13 * day, transcriptAt: n - 60_000, ttyAt: n - 5_000, now: n) == (n - 5_000) / 30_000 * 30_000, "last seen: tty output beats both (30 s steps)")
        ok(chatLastSeen(statusAt: n - 1_000, transcriptAt: n - 2_000, ttyAt: n - 1_500, now: n) == n - 1_000, "last seen: a fresh status stays exact")
        ok(chatLastSeen(statusAt: 0, transcriptAt: n - 31_000, ttyAt: n - 29_000, now: n) == chatLastSeen(statusAt: 0, transcriptAt: n - 31_000, ttyAt: n - 28_000, now: n), "last seen: busy tty writes inside one 30 s step = no change")
        ok(chatLastSeen(statusAt: n - day, transcriptAt: nil, ttyAt: nil, now: n) == n - day, "last seen: nothing else = status time")
        ok(chatLastSeen(statusAt: n - day, transcriptAt: n + 9_000_000, ttyAt: nil, now: n) == n, "last seen: never in the future")
        ok(claudeProjectDir("/Users/me/Documents/My Notes") == "-Users-me-Documents-My-Notes", "project dir: / and space → -")
        ok(claudeProjectDir("/a/b.c_d") == "-a-b-c-d", "project dir: . and _ → -")
        let root = dir.appendingPathComponent("proj").path
        try? FileManager.default.createDirectory(atPath: root + "/-x-y", withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: root + "/-other", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root + "/-x-y/s1.jsonl", contents: Data("{}".utf8))
        FileManager.default.createFile(atPath: root + "/-other/s2.jsonl", contents: Data("{}".utf8))
        ok(transcriptMtimeMs(session: "s1", cwd: "/x/y", root: root).map { abs($0 - nowMs()) < 60_000 } == true, "transcript: found in the cwd folder")
        ok(transcriptMtimeMs(session: "s2", cwd: "/x/y", root: root) != nil, "transcript: found by scan when the cwd moved")
        ok(transcriptMtimeMs(session: "nope", cwd: "/x/y", root: root) == nil && transcriptMtimeMs(session: "../s1", cwd: "/x", root: root) == nil && transcriptMtimeMs(session: "..", cwd: "/x", root: root) == nil, "transcript: missing / bad id = nil")
        FileManager.default.createFile(atPath: root + "/-other/nope.jsonl", contents: Data("{}".utf8))
        ok(transcriptMtimeMs(session: "nope", cwd: "/x/y", root: root) == nil, "transcript: a miss is not rescanned for 30 s")
        FileManager.default.createFile(atPath: root + "/-x-y/nope.jsonl", contents: Data("{}".utf8))
        ok(transcriptMtimeMs(session: "nope", cwd: "/x/y", root: root) != nil, "transcript: the cwd folder is still checked every time")
        ok(ttyPath(pid: 0) == nil || ttyPath(pid: 0)?.hasPrefix("/dev/") == true, "tty: kernel pid has none (or a real path)")
        ok(ttyPath(pid: 999_999) == nil, "tty: dead pid = nil")
        var c = ChatSession(pid: 1, session: "q", cwd: "/", status: "idle", statusAt: 100, name: "")
        ok(c.lastSeen == 100, "lastSeen = statusAt when seenAt unknown"); c.seenAt = 500; ok(c.lastSeen == 500, "lastSeen = seenAt when newer")
        // plain (no tmux) chat window: the age comes from the newest sign, and a title change counts
        let m = Model(store: s)
        var w = Entry(id: "P1", machine: Config.local, createdAt: n); w.title = "~/v"; w.cleanTitle = "~/v"; w.folder = "/v"
        m.entries["P1"] = w
        var pc = ChatSession(pid: 4242, session: "p1", cwd: "/v", status: "idle", statusAt: n - 13 * day, name: ""); pc.seenAt = chatLastSeen(statusAt: n - 13 * day, transcriptAt: n - 120_000, ttyAt: nil, now: n)
        m.applyChats([pc])
        ok(m.entries["P1"]?.lastActivity == pc.seenAt && pc.seenAt > n - 150_000, "plain chat: transcript/tty time, not the 13-day-old status")
        m.titleAt["P1"] = n - 1_000; m.applyChats([pc])
        ok(m.entries["P1"]?.lastActivity == n - 1_000, "plain chat: a newer title change wins")
    }
    // saved background tabs (AX lists only the selected tab): kept while unclaimed windows share their frame
    let fr = CGRect(x: 0, y: 138, width: 1312, height: 710), other = CGRect(x: 50, y: 50, width: 800, height: 600)
    ok(ghostTabsKept(ghosts: [("a", fr), ("b", fr), ("c", fr)], unbound: [fr, fr, fr]) == ["a", "b", "c"], "3 saved tabs, 3 unclaimed windows = all listed")
    ok(ghostTabsKept(ghosts: [("a", fr), ("b", fr), ("c", fr)], unbound: [fr, fr]) == ["a", "b"], "one tab closed while quit = hottest 2 kept")
    ok(ghostTabsKept(ghosts: [("a", fr)], unbound: [other]) == [], "no window at that frame = closed")
    ok(ghostTabsKept(ghosts: [("a", fr.offsetBy(dx: 0.4, dy: -0.3))], unbound: [fr]) == ["a"], "sub-point frame noise still matches")
    ok(ghostTabsKept(ghosts: [("a", CGRect(x: 0.49, y: 138, width: 1312, height: 710))], unbound: [CGRect(x: 0.51, y: 138, width: 1312, height: 710)]) == ["a"], "x .49 vs .51 still matches (no rounding edge)")
    ok(ghostTabsKept(ghosts: [("a", fr)], unbound: [fr.offsetBy(dx: 5, dy: 0)]) == [], "5 pt off = a different window")
    ok(sameTmuxPlace("4 · zsh — my-macbook", "🔔 4 · claude — my-macbook") && !sameTmuxPlace("4 · zsh — A", "5 · zsh — A") && !sameTmuxPlace("4 · zsh — A", "4 · zsh — B"), "tmux place = session + host, window name ignored")
    // 0.4.4: tmux clients → Ghostty terminal tty (tab jump by tty)
    let cl = parseTmuxClients(["/dev/ttys016", "4"].joined(separator: TMUX_SEP) + "\n" + ["/dev/ttys020", "chats"].joined(separator: TMUX_SEP) + "\n" + ["/dev/ttys021", "chats"].joined(separator: TMUX_SEP) + "\njunk\n")
    ok(ttyFor(session: "4", clients: cl) == "/dev/ttys016", "session → its one client tty")
    ok(ttyFor(session: "chats", clients: cl) == nil, "two clients on one session = can't tell → title")
    ok(ttyFor(session: nil, clients: cl) == nil && ttyFor(session: "5", clients: cl) == nil, "no session / not attached = nil")
    ok(cl["4"] == ["/dev/ttys016"] && cl["chats"] == ["/dev/ttys020", "/dev/ttys021"] && cl.count == 2, "tmux list-clients parsed, junk skipped")

    // 0.5.2: rename + icon
    do {
        // an old v1 file moves to v2 and keeps its data
        let d1 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw1v1-\(UUID().uuidString.prefix(6))")
        let v1 = sql.replacingOccurrences(of: "PRAGMA user_version = 2;", with: "PRAGMA user_version = 1;")
            .split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains("-- 0.5.2:") }.joined(separator: "\n")   // the 3 new columns out
        do { let s1 = try! Store(dir: d1, schemaSQL: v1); try! s1.db.run("INSERT INTO machines(id,hostname) VALUES('laptop','t')")
             try! s1.db.run("INSERT INTO entries(id,kind,state,machine_id,created_at,user_name) VALUES('Z','window','live','laptop',1,'kept')") }
        let s2 = try! Store(dir: d1, schemaSQL: v1)        // opened as v1 → migrate
        ok(s2.db.userVersion() == 2, "v1 file → v2")
        ok(s2.loadEntries().first?.userName == "kept" && s2.loadEntries().first?.icon == nil, "migration keeps the rename, icon empty")
        ok(s2.loadEntries().first?.machine == Config.local, "an old 'laptop' row reads as local")
        try! s2.db.run("INSERT INTO entries(id,kind,state,machine_id,created_at) VALUES('A','window','live','laptop',2)")
        let m = Model(store: s2)
        m.entries["A"] = s2.loadEntries().first { $0.id == "A" }
        m.rename("A", "  Music   ")
        ok(m.entries["A"]?.userName == "Music", "rename trimmed")
        m.setIcon("A", "emoji:🎵")
        let back = Store.self; _ = back
        let re = try! Store(dir: d1, schemaSQL: sql).loadEntries().first { $0.id == "A" }
        ok(re?.userName == "Music" && re?.icon == "emoji:🎵", "name + icon survive a restart (sw1tcher.db)")
        m.setIcon("A", "emoji:<b>"); ok(m.entries["A"]?.icon == "emoji:🎵", "bad icon refused, old one kept")
        m.setIcon("A", nil); ok(m.entries["A"]?.icon == nil, "icon none")
        m.rename("A", ""); ok(m.entries["A"]?.userName == nil, "empty rename = automatic name")
        ok(Model.validIcon("emoji:🏠") == "emoji:🏠" && Model.validIcon("emoji:👩‍💻") != nil && Model.validIcon("emoji:🇺🇸") != nil, "emoji (ZWJ + flag) ok")
        ok(Model.validIcon("emoji:a") == nil && Model.validIcon("emoji:🎵🎵🎵") == nil && Model.validIcon("emoji:") == nil, "letters / 3 emoji / empty refused")
        ok(Model.validIcon("sticker:robot-2") == "sticker:robot-2" && Model.validIcon("sticker:../x") == nil && Model.validIcon("x:🎵") == nil, "sticker ids")
        // tmux: names are escaped; the active window of the session is renamed; local vs the remote Mac over ssh
        ok(tmuxEscapeName("#(rm -rf ~)") == "##(rm -rf ~)" && tmuxEscapeName("a;") == "a\\;" && tmuxEscapeName("a;b") == "a;b", "tmux name escape (# and trailing ;)")
        ok(tmuxRenameArgs(window: "@3", name: "-x") == ["rename-window", "-t", "@3", "--", "-x", ";", "set-option", "-w", "-t", "@3", "automatic-rename", "off"], "rename args + automatic-rename off")
        ok(tmuxRenameArgs(window: "@3", name: " ") == ["set-option", "-w", "-u", "-t", "@3", "automatic-rename"], "clear = automatic-rename back")
        ok(shQuote("it's") == "'it'\\''s'", "ssh quoting")
        var calls: [([String], String?)] = []
        let done = DispatchSemaphore(value: 0)
        m.tmuxRunner = { a, h in calls.append((a, h)); done.signal(); return (0, "") }
        var snap = TmuxSnap()
        snap.wins = [TmuxWin(session: "4", windowId: "@7", active: false, gibson: "", name: "zsh", paneTitle: ""),
                     TmuxWin(session: "4", windowId: "@9", active: true, gibson: "", name: "claude", paneTitle: "")]
        m.testSetLocalTmux(snap)
        m.tmuxOf["A"] = (session: "4", host: ProcessInfo.processInfo.hostName, act: tmuxActivity(session: "4", snap: snap))
        m.rename("A", "Music")
        _ = done.wait(timeout: .now() + 2)
        ok(calls.count == 1 && calls[0].0.contains("@9") && calls[0].0.contains("Music") && calls[0].1 == nil, "rename → local tmux, active window @9")
        m.tmuxOf["A"] = (session: "chats", host: "studio-mac", act: tmuxActivity(session: "chats", snap: snap))
        calls = []; m.rename("A", "x")
        ok(calls.isEmpty, "remote window without its tmux list / ssh target = no tmux call (name still saved)")
        ok(m.entries["A"]?.userName == "x", "name saved anyway")
        func waitN(_ n: Int) { let t = Date(); while calls.count < n && Date().timeIntervalSince(t) < 3 { usleep(5_000) } }
        // review fixes: the clear goes to the SAME tmux window even after a tmux tab switch; the automatic name is kept
        m.tmuxOf["A"] = (session: "4", host: ProcessInfo.processInfo.hostName, act: tmuxActivity(session: "4", snap: snap))
        m.rename("A", ""); usleep(300_000); calls = []
        m.rename("A", "Pinned"); waitN(1)
        ok(calls.last?.0.contains("@9") == true, "rename pins to the window on screen (@9)")
        ok(m.entries["A"]?.tmuxWin?.hasSuffix("\t@9") == true, "pinned window stored")
        var snap2 = TmuxSnap()
        snap2.wins = [TmuxWin(session: "4", windowId: "@7", active: true, gibson: "", name: "zsh", paneTitle: ""),
                      TmuxWin(session: "4", windowId: "@9", active: false, gibson: "", name: "Pinned", paneTitle: "")]
        m.testSetLocalTmux(snap2)
        m.rename("A", ""); waitN(2)
        ok(calls.last?.0 == ["set-option", "-w", "-u", "-t", "@9", "automatic-rename"], "clear after a tab switch still hits @9, not @7")
        ok(m.entries["A"]?.tmuxWin == nil && m.entries["A"]?.autoName == nil, "clear forgets the pin + saved auto name")
        m.rename("A", "Again"); waitN(3)
        ok(calls.last?.0.contains("@7") == true, "a new rename pins to the window on screen now")
        ok(m.entries["A"]?.autoName != nil && m.entries["A"]?.autoName != "Again", "automatic name kept while renamed")
        let n0 = calls.count; m.rename("A", "Again"); usleep(100_000)
        ok(calls.count == n0, "same name again = no tmux call")
        ok(Model.validIcon("emoji:a🎵") == nil && Model.validIcon("emoji:1️⃣") == nil, "letter + emoji, keycap refused")
        ok(((try? s2.db.rows("SELECT count(*) n FROM events WHERE entry_id='A' AND kind='title'"))?.first?["n"] as? Int64 ?? 0) >= 4, "rename / icon events logged")
    }
    print("tests: \(pass) passed, \(fail) failed"); exit(fail == 0 ? 0 : 1)
} }
