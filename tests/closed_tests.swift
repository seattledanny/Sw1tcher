// 0.5.4 Closed tab tests (no GUI): scanner on a fake HOME, parse, query + names, tmux names, the reopen script on a
// PRIVATE tmux server (-L sw1test-<pid>, detached, killed at the end: nothing on any screen, no real chat touched).
import Foundation

var ok = 0, bad = 0
func t(_ name: String, _ cond: Bool, _ extra: String = "") { if cond { ok += 1 } else { bad += 1; print("FAIL \(name) \(extra)") } }

@main struct ClosedTests {
    static func main() {
        Config.shared = Config()
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw1closed-\(getpid())")
        try? fm.removeItem(at: home)
        let proj = home.appendingPathComponent(".claude/projects/-Users-x-proj"), sess = home.appendingPathComponent(".claude/sessions")
        try! fm.createDirectory(at: proj, withIntermediateDirectories: true); try! fm.createDirectory(at: sess, withIntermediateDirectories: true)
        try! fm.createDirectory(at: proj.appendingPathComponent("aaaaaaaa-0000-4000-8000-000000000001/subagents"), withIntermediateDirectories: true)
        func line(_ o: [String: Any]) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
        func u(_ text: Any, ep: String = "cli", meta: Bool = false, side: Bool = false, ts: String = "2026-12-16T08:00:00.000Z") -> String {
            line(["type": "user", "entrypoint": ep, "cwd": "/Users/x/proj", "isSidechain": side, "isMeta": meta, "timestamp": ts, "message": ["role": "user", "content": text]]) }
        func a(_ text: String, ts: String = "2026-12-16T08:00:05.000Z") -> String {
            line(["type": "assistant", "entrypoint": "cli", "cwd": "/Users/x/proj", "timestamp": ts, "message": ["role": "assistant", "content": [["type": "text", "text": text], ["type": "tool_use", "name": "Bash"]]]]) }
        func write(_ sid: String, _ lines: [String], ageDays: Double = 0) {
            let f = proj.appendingPathComponent("\(sid).jsonl")
            try! (lines.joined(separator: "\n") + "\n").write(to: f, atomically: true, encoding: .utf8)
            try! fm.setAttributes([.modificationDate: Date().addingTimeInterval(-ageDays * 86400)], ofItemAtPath: f.path)
        }
        let s1 = "aaaaaaaa-0000-4000-8000-000000000001", s2 = "aaaaaaaa-0000-4000-8000-000000000002", s3 = "aaaaaaaa-0000-4000-8000-000000000003"
        let s4 = "aaaaaaaa-0000-4000-8000-000000000004", s5 = "aaaaaaaa-0000-4000-8000-000000000005", s6 = "aaaaaaaa-0000-4000-8000-000000000006"
        let s7 = "aaaaaaaa-0000-4000-8000-000000000007"
        write(s1, [u("<command-name>/clear</command-name>"), u("fix the gradient bar\nsecond line"), a("Done: the gradient is gone"),
                   line(["type": "ai-title", "aiTitle": "Gradient bar fix", "sessionId": s1])], ageDays: 0.1)
        write(s2, [u("hello"), a("hi"), line(["type": "custom-title", "customTitle": "kindle", "sessionId": s2]),
                   line(["type": "agent-name", "agentName": "kindle-agent", "sessionId": s2])], ageDays: 1)
        write(s3, [u("run this", ep: "sdk-cli"), a("ok")], ageDays: 0.2)                                     // headless job: skip
        write(s4, [u("skill text", meta: true), u([["type": "tool_result", "content": "x"]]), a("nothing real")], ageDays: 0.3)   // no real user turn: skip
        write(s5, [u("old one"), a("old")], ageDays: 40)                                                    // older than 30 days: skip
        write(s6, [u("i am open"), a("yes")], ageDays: 0.01)                                                // live: skip
        write(s7, [u("side", side: true), u("main question"), a("answer")], ageDays: 2)
        try! (u("subagent stuff") + "\n").write(to: proj.appendingPathComponent("\(s1)/subagents/agent-1.jsonl"), atomically: true, encoding: .utf8)
        try! line(["pid": getpid(), "sessionId": s6]).write(to: sess.appendingPathComponent("\(getpid()).json"), atomically: true, encoding: .utf8)
        try! line(["pid": 999_999, "sessionId": s7]).write(to: sess.appendingPathComponent("999999.json"), atomically: true, encoding: .utf8)   // dead pid = closed

        func scan(_ have: [String]) -> (Int32, String) { sh("/usr/bin/env", ["HOME=" + home.path, "/bin/sh", "-c", closedScanCommand(have: have)], timeout: 20) }
        let (st, out) = scan([])
        t("scan exit 0", st == 0, out.prefix(400).description)
        let r = parseClosedScan(out, mac: Config.local, local: true)
        t("scan complete", r.complete)
        t("live sid listed", r.live.contains(s6))
        t("not-a-chat transcripts come back as skip keys", Set(r.skip.map { String($0.prefix(36)) }) == [s3, s4], "\(r.skip)")
        let got = Set(r.fresh.map { $0.sid })
        t("closed = s1, s2, s7 only", got == [s1, s2, s7], "\(got)")
        let c1 = r.fresh.first { $0.sid == s1 }!
        t("ai-title name", c1.tname == "Gradient bar fix", c1.tname)
        t("first = first real user line (slash command skipped)", c1.first == "fix the gradient bar", c1.first)
        t("lines: user '> ' prefix + assistant text, no tool blocks", c1.buf.lines == ["> fix the gradient bar", "second line", "Done: the gradient is gone"], "\(c1.buf.lines)")
        t("cwd", c1.cwd == "/Users/x/proj")
        let want = Int64(ISO8601DateFormatter().date(from: "2026-12-16T08:00:00Z")!.timeIntervalSince1970 * 1000)
        t("line time parsed", c1.ats.first! == want, "\(String(describing: c1.ats.first))")
        t("custom-title wins over agent-name", r.fresh.first { $0.sid == s2 }?.tname == "kindle")
        t("sidechain line skipped", r.fresh.first { $0.sid == s7 }?.first == "main question")
        // have-list: unchanged chats come back as keys only
        let have = r.fresh.map { "\($0.sid):\($0.mt)" } + Array(r.skip)
        let r2 = parseClosedScan(scan(have).1, mac: Config.local, local: true)
        t("have = keys only (skips too)", r2.complete && r2.fresh.isEmpty && r2.skip.isEmpty && r2.keep.count == 5, "fresh \(r2.fresh.count) keep \(r2.keep.count) skip \(r2.skip.count)")
        t("first scan capped: more flag", { () -> Bool in
            let x = parseClosedScan(sh("/usr/bin/env", ["HOME=" + home.path, "/bin/sh", "-c", closedScanCommand(have: []).replacingOccurrences(of: " \(CLOSED_PER_SCAN);", with: " 2;")], timeout: 20).1, mac: Config.local, local: true)
            return x.complete && x.more && x.fresh.map { $0.sid } == [s1, s2] }())
        t("no python stub", parseClosedScan("{\"nopy\":1}\n", mac: Config.remote, local: false).noPython)
        t("cut output not trusted", !parseClosedScan(String(out.dropLast(12)), mac: Config.local, local: true).complete)

        // index + query
        let idx = ClosedIndex(sshTarget: nil)
        for c in r.fresh { idx._testSet(c) }
        idx._testSet(ClosedChat(sid: "bbbbbbbb-0000-4000-8000-000000000009", mac: Config.remote, local: false, mt: nowMs() - 5000, cwd: "/Users/someone/look",
                                tname: "", first: "remote chat about gradients", ats: [nil], buf: SrchBuf(lines: ["> remote chat about gradients"])))
        idx.names = { [s2: ("Kindle export", "emoji:📚"), "mini:bbbbbbbb-0000-4000-8000-000000000009": ("Look chat", nil)] }
        let all = idx.query("")
        t("empty query = all 4, newest closed first", all.hits.map { $0.c.sid.suffix(1) } == ["9", "1", "2", "7"], "\(all.hits.map { $0.c.sid.suffix(1) })")
        t("rename from sw1tcher.db wins (local key = sid)", all.hits.first { $0.c.sid == s2 }?.name == "Kindle export")
        t("icon comes along", all.hits.first { $0.c.sid == s2 }?.icon == "emoji:📚")
        t("older db rename key mini:<sid> still read", all.hits.first?.name == "Look chat")
        idx.names = { ["remote:bbbbbbbb-0000-4000-8000-000000000009": ("Remote name", nil), "mini:bbbbbbbb-0000-4000-8000-000000000009": ("Old", nil)] }
        t("remote rename key = remote:<sid> wins", idx.query("").hits.first?.name == "Remote name")
        idx.names = { [s2: ("Kindle export", "emoji:📚"), "mini:bbbbbbbb-0000-4000-8000-000000000009": ("Look chat", nil)] }
        let g = idx.query("GRADIENT")
        t("query: case-insensitive, one row per chat", g.hits.count == 2 && g.chats == 2, "\(g.hits.map { $0.name })")
        let h1 = g.hits.first { $0.c.sid == s1 }!
        t("newest matching line", h1.t == "Done: the gradient is gone" && h1.count == 2, h1.t)
        t("match range", (h1.t as NSString).substring(with: NSRange(location: h1.ms, length: h1.ml)) == "gradient")
        t("name/path hit (no line)", idx.query("proj").hits.allSatisfy { $0.k == "name" } && idx.query("proj").hits.count == 3)
        let j = h1.json()
        t("json fields", j["cid"] as? String == Config.local + ":" + s1 && j["path"] as? String == "~/proj" && j["mac"] as? String == Config.local)
        idx.forget(Config.local + ":" + s1)
        t("forget drops it", idx.query("").hits.count == 3)

        // names + tmux bits
        t("closedName order", closedName(rename: " ", tname: "T", first: "f") == "T" && closedName(rename: nil, tname: "", first: "first msg") == "first msg" && closedName(rename: nil, tname: "", first: "") == "(no name)")
        t("tmux session name: no . : #", tmuxSessionName("v0.5.4: fix #1") == "v0-5-4- fix -1", tmuxSessionName("v0.5.4: fix #1"))
        t("tmux session name: never empty, 40 max", tmuxSessionName("\u{1}") == "chat" && tmuxSessionName(String(repeating: "x", count: 60)).count == 40)
        t("free session name", freeSessionName("a", taken: ["a", "a 2"]) == "a 3" && freeSessionName("b", taken: ["a"]) == "b")
        t("validSid", validSid(s1) && !validSid("x; rm -rf ~") && !validSid("short"))
        t("resume line = binary, not the alias", resumeLine(sid: s1, claude: "/Users/x/.local/bin/claude") == "/Users/x/.local/bin/claude --resume " + s1)
        t("resume line quotes an odd path", resumeLine(sid: s1, claude: "/Users/a b/claude") == "'/Users/a b/claude' --resume " + s1)
        t("isShellCommand", isShellCommand("zsh") && isShellCommand("-zsh") && isShellCommand("/bin/bash") && !isShellCommand("claude") && !isShellCommand("node") && !isShellCommand("ssh"))
        t("parseReopenOK", parseReopenOK("warn\nSW1OK @12 %40\n").map { $0.win + $0.pane } == "@12%40" && parseReopenOK("SW1NODIR") == nil)
        t("newSession: exactly one new", newSession(before: ["$1"], after: [("$1", "a"), ("$7", "7")])?.id == "$7" && newSession(before: [], after: [("$1", "a"), ("$2", "b")]) == nil)
        let pane = ["⏺ Done: the gradient is gone", "> fix the gradient bar", "  other", "⏺ Done: the gradient is gone   "]
        t("reopenFindLine: newest copy, TUI marks ignored", reopenFindLine(joined: pane, target: "Done: the gradient is gone", q: "gradient") == 3)
        t("reopenFindLine: falls back to the query", reopenFindLine(joined: pane, target: "not there", q: "OTHER") == 2)
        t("reopenFindLine: nil when gone", reopenFindLine(joined: pane, target: "zzz", q: "zzz") == nil)

        // reopen script on a private tmux server (detached; killed after)
        if let tm = Peek.tmuxPath() {
            let sock = "sw1test-\(getpid())"
            let T = tm + " -L " + sock
            let cwd = home.path
            // a fake claude so the typed line runs harmlessly: HOME points at the temp dir
            let bin = home.appendingPathComponent(".local/bin"); try! fm.createDirectory(at: bin, withIntermediateDirectories: true)
            try! "#!/bin/sh\necho FAKECLAUDE \"$@\"\nsleep 30\n".write(to: bin.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
            chmod(bin.appendingPathComponent("claude").path, 0o755)
            let script = reopenScript(tmux: T, session: "chats", name: "Look chat; #(touch /tmp/sw1pwn)", cwd: cwd, sid: s2)
            // run it the way ssh does on a remote Mac whose login shell is zsh (review: zsh doesn't word-split $R)
            let (rs, rout) = sh("/usr/bin/env", ["HOME=" + home.path, "ZDOTDIR=" + home.path, "/bin/zsh", "-f", "-c", script], timeout: 10)
            let ok1 = parseReopenOK(rout)
            t("reopen script ok", rs == 0 && ok1 != nil, "\(rs) \(rout)")
            if let w = ok1 {
                let (_, name) = sh(tm, ["-L", sock, "display-message", "-p", "-t", w.win, "#{window_name}"], timeout: 3)
                t("window named, format not run", name.trimmingCharacters(in: .newlines) == "Look chat; #(touch /tmp/sw1pwn)" && !fm.fileExists(atPath: "/tmp/sw1pwn"), name)
                let (_, pth) = sh(tm, ["-L", sock, "display-message", "-p", "-t", w.pane, "#{pane_current_path}"], timeout: 3)
                t("pane in the chat folder", URL(fileURLWithPath: pth.trimmingCharacters(in: .newlines)).resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path, pth)
                var seen = ""
                for _ in 0..<20 { usleep(250_000); seen = sh(tm, ["-L", sock, "capture-pane", "-p", "-t", w.pane], timeout: 3).1; if seen.contains("FAKECLAUDE") { break } }
                t("resume line typed + ran in a login zsh", seen.contains("FAKECLAUDE --resume " + s2), seen.suffix(300).description)
                let (_, cmd) = sh(tm, ["-L", sock, "display-message", "-p", "-t", w.pane, "#{pane_current_command}"], timeout: 3)
                t("pane command = the chat, not zsh", !cmd.contains("zsh"), cmd)
                let (_, ar) = sh(tm, ["-L", sock, "show-window-options", "-t", w.win, "automatic-rename"], timeout: 3)
                t("automatic-rename off", ar.contains("off"), ar)
            }
            let (bs, bout) = sh("/bin/zsh", ["-f", "-c", reopenScript(tmux: T, session: "chats", name: "x", cwd: "/nope/gone", sid: s2)], timeout: 10)
            t("missing folder = SW1NODIR", bs != 0 && bout.contains("SW1NODIR"), bout)
            let (ns, nout) = sh("/usr/bin/env", ["HOME=/nonexistent-sw1", "/bin/zsh", "-f", "-c", reopenScript(tmux: T, session: "chats", name: "x", cwd: cwd, sid: s2)], timeout: 10)
            let sysClaude = ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].contains { fm.isExecutableFile(atPath: $0) }
            if !sysClaude { t("no claude binary = SW1NOCLAUDE", ns != 0 && nout.contains("SW1NOCLAUDE"), nout) } else { print("skip: claude in a system place") }
            let idx2 = ClosedIndex(sshTarget: nil); idx2._testSet(r.fresh[0]); idx2.forget(r.fresh[0].key)
            t("forgotten chat stays off the list", idx2.query("").hits.isEmpty)
            _ = sh(tm, ["-L", sock, "kill-server"], timeout: 3)
        } else { print("skip: no tmux") }
        try? fm.removeItem(at: home)
        print("closed tests: \(ok) ok, \(bad) failed")
        exit(bad == 0 ? 0 : 1)
    }
}
