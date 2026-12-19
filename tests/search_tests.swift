// search_tests.swift — V15 search lane: index, ordering, dedupe, UTF-16 ranges, capture parsing, speed, reveal math.
// No GUI, no tmux, no ssh. Build: tools/test.sh
import AppKit
var pass = 0, fail = 0
func ok(_ c: Bool, _ name: String) { if c { pass += 1 } else { fail += 1; print("FAIL: \(name)") } }
func pane(_ id: String, _ lines: [String], hist: Int = 0, active: Bool = true, session: String = "s") -> SrchPane {
    SrchPane(session: session, pane: id, active: active, history: hist, buf: SrchBuf(lines: lines))
}
func win(_ id: String, _ name: String, chats: [String] = []) -> SearchWin {
    SearchWin(id: id, name: name, session: "s-" + id, host: "studio-mac", local: true, chats: chats, changedAt: 1)
}

@main struct T { static func main() {
    Config.shared = Config()
    // --- capture cleaning
    let raw = Array("a\u{1B}[31mred\u{1B}[0m  \n\tx\u{07}y   \n\n\u{1B}]0;title\u{07}z\n".utf8)
    let c = SrchBuf(clean: srchCleanCapture(raw))
    ok(c.lines == ["ared", " xy", "", "z"], "clean: ANSI + OSC + BEL gone, tab = space, right-trim, empty lines kept (\(c.lines))")
    let long = String(repeating: "é", count: 2500)
    let cl = SrchBuf(clean: srchCleanCapture(Array((long + "\nok\n").utf8)))
    ok(cl.count == 2 && cl.line(0).unicodeScalars.count == SRCH_LINE_MAX && cl.line(1) == "ok", "clean: 2000-char cap on a multibyte line")
    ok(srchCleanCapture([UInt8]()).isEmpty && SrchBuf(clean: []).count == 0, "clean: empty capture = no lines")

    // --- buffer search
    let b = SrchBuf(lines: ["Deploy started", "nothing", "deploy deploy twice", "ÉCOLE école", ""])
    ok(b.matches(Array("deploy".utf8)) == [0, 2], "buf: case-insensitive, one hit per line")
    ok(b.matches(Array("école".utf8)) == [3], "buf: non-ASCII lowercase")
    ok(b.matches(Array("zzz".utf8)).isEmpty && b.matches([]).isEmpty, "buf: no match / empty needle")

    // --- batch script + parse
    let n = "abc123"
    let script = srchBatchScript(tmux: "/opt/homebrew/bin/tmux", sessions: ["chats", "it's"], chats: ["0a1b-2c", "bad;rm -rf"], chatBytes: 1000, nonce: n)
    ok(script.contains("'it'\\''s'") && script.contains("0a1b-2c") && !script.contains("bad;rm"), "script: sessions quoted, odd chat ids dropped")
    ok(script.contains("capture-pane -p -J -S -\(SRCH_ROWS)") && script.hasSuffix("echo '@@SW1E-abc123@@'; exit 0"), "script: capture + end marker")
    let S = TMUX_SEP
    let out = "Warning: noise\n@@SW1P-\(n)@@chats\(S)50\(S)00\(S)%3\nold 1\nold 2\n@@SW1P-\(n)@@chats\(S)12000\(S)11\(S)%7\nfront line\n" +
              "@@SW1C-\(n)@@sid-1\n{\"type\":\"user\",\"timestamp\":\"2026-12-15T10:00:00.000Z\",\"message\":{\"content\":\"hello there\"}}\n@@SW1E-\(n)@@\n"
    let bt = srchParseBatch(out, nonce: n)
    ok(bt.complete && bt.panes["chats"]?.map { $0.pane } == ["%7", "%3"], "parse: active pane first, noise ignored")
    ok(bt.panes["chats"]?[1].buf.lines == ["old 1", "old 2"] && bt.panes["chats"]?[0].base == 12000 - SRCH_ROWS, "parse: pane text + base from history size")
    ok(bt.chats["sid-1"]?.contains("hello there") == true, "parse: chat transcript")
    ok(!srchParseBatch("@@SW1P-\(n)@@chats\(S)1\(S)11\(S)%1\nx\n", nonce: n).complete, "parse: cut output = not complete")
    ok(srchParseBatch("@@SW1P-zzz@@chats\(S)1\(S)11\(S)%1\nx\n@@SW1E-\(n)@@", nonce: n).panes.isEmpty, "parse: other nonce = not a header")

    // --- chat lines
    let jl = """
    {"type":"user","timestamp":"2026-12-15T10:00:00.000Z","message":{"content":"fix the deploy\\nplease"}}
    {"type":"assistant","timestamp":"2026-12-15T10:00:05Z","message":{"content":[{"type":"text","text":"Deploy fixed."},{"type":"tool_use","name":"x"}]}}
    {"type":"system","message":{"content":"skip"}}
    """
    let cls = srchChatLines(jl)
    ok(cls.map { $0.text } == ["> fix the deploy", "please", "Deploy fixed."], "chat: user/assistant text lines, '> ' on the user's first line")
    ok(cls[0].at == 1_797_328_800_000 && cls[2].at == 1_797_328_805_000, "chat: timestamps with + without fractions (\(cls.map { $0.at ?? -1 }))")

    // --- index: ordering, name hit, dedupe, UTF-16, cap
    let ix = SearchIndex(sshTarget: nil)
    ix.setWindows([win("A", "my deploy box", chats: ["c1"]), win("B", "other"), win("C", "third")])
    ix._testSet(id: "A", panes: [pane("%1", ["deploy one", "x", "🎉 deploy two", "⏺ Deploy fixed."])],
                chat: [("old deploy plan", 100), ("Deploy fixed.", 200), ("ctx after", 300), ("newest deploy note", 400), ("tail", 500)])
    ix._testSet(id: "B", panes: [pane("%2", ["no", "deploy b"], hist: 15000)])
    let r = ix.query("Deploy", order: ["B", "A"])
    ok(r.hits.map { $0.id } == ["B", "A", "A", "A", "A", "A", "A"], "query: windows in the given order (\(r.hits.map { $0.id }))")
    ok(r.hits[1].k == "name" && r.hits[1].ms == 3 && r.hits[1].ml == 6, "query: name hit first in its window, range in the name")
    let a = r.hits.filter { $0.id == "A" }
    ok(a.map { $0.k } == ["name", "line", "line", "line", "chat", "chat"], "query: name → scrollback → chat (\(a.map { $0.k }))")
    ok(a[1].t == "⏺ Deploy fixed." && a[2].t == "🎉 deploy two" && a[3].t == "deploy one", "query: scrollback newest first")
    ok(a[2].ms == 3 && a[2].ml == 6, "query: ms/ml in UTF-16 with an emoji in front (🎉 = 2 units + space)")
    ok(a[2].line == 3 && a[2].of == 4 && a[2].pane == "%1" && a[2].at == nil, "query: line from the top, of, pane")
    ok(a[4].t == "newest deploy note" && a[5].t == "old deploy plan" && a[4].at == 400 && a[4].line == 0, "query: chat newest first, with time")
    ok(!a.contains { $0.k == "chat" && $0.t == "Deploy fixed." }, "query: chat line already in the scrollback is dropped (dedupe)")
    let bh = r.hits[0]
    ok(bh.line == 15000 - SRCH_ROWS + 2 && bh.of == 15000 - SRCH_ROWS + 2, "query: line numbers count the history tmux still has")
    ok(r.total == 7 && r.windows == 2, "query: total + windows (\(r.total), \(r.windows))")
    ok(r.searched["windows"] == 2 && r.searched["offline"] == 1 && r.searched["lines"] == 4 + 2 + 4 && r.searched["chats"] == 1 && r.searched[Config.local] == 2 && r.searched["laptop"] == nil, "query: searched stats (\(r.searched))")
    let rc = ix.query("DEPLOY", order: ["A"], perWindow: 2)
    ok(rc.hits.filter { $0.id == "A" }.count == 2 && rc.total == 7, "query: perWindow cap keeps the true total")
    ok(rc.hits.map { $0.id } == ["A", "A", "B"], "query: windows not in `order` come after")
    ok(ix.query("", order: []).hits.isEmpty && ix.query("nomatch", order: []).total == 0, "query: empty / no match")
    let js = r.json(seq: 7, q: "Deploy")
    let h0 = (js["hits"] as? [[String: Any]])?.first
    ok(js["seq"] as? Int == 7 && js["q"] as? String == "Deploy" && js["total"] as? Int == 7 && h0?["at"] is NSNull && h0?["k"] as? String == "line",
       "json: BRIDGE shape")
    ok(JSONSerialization.isValidJSONObject(js), "json: serializable")
    // closed windows are dropped
    ix.setWindows([win("A", "my deploy box", chats: ["c1"])])
    ok(ix.texts["B"] == nil && ix.query("other", order: []).total == 0, "setWindows: closed window's text gone")

    // --- cards + chat context
    ix._testSet(id: "A", panes: [pane("%1", ["build ok", "", "tests pass", "──────────", "❯", "? for shortcuts"])], chat: [("a", 1), ("b", 2), ("hit", 3), ("d", 4)])
    ok(ix.lastLines(id: "A", n: 3) == ["build ok", "tests pass"], "lastLines: TUI chrome + empty lines dropped (\(ix.lastLines(id: "A", n: 3)))")
    let cx = ix.chatContext(id: "A", text: "hit")
    ok(cx?.before == ["a", "b"] && cx?.after == ["d"], "chatContext: 2 around (fewer at the end)")
    ok(ix.chatContext(id: "A", text: "nope") == nil, "chatContext: unknown line = nil")

    // --- speed: 20 windows x 10k lines
    let big = SearchIndex(sshTarget: nil)
    var ws: [SearchWin] = []
    for w in 0..<20 { ws.append(win("W\(w)", "window \(w)")) }
    big.setWindows(ws)
    let words = ["build", "error", "deploy", "claude", "tmux", "swift", "pass", "fail", "ok", "warning", "the", "a", "network", "panel"]
    var seed: UInt64 = 42
    func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    for w in 0..<20 {
        var ls: [String] = []; ls.reserveCapacity(10_000)
        for i in 0..<10_000 { ls.append((0..<(4 + rnd(10))).map { _ in words[rnd(words.count)] }.joined(separator: " ") + " #\(i)") }
        if w == 7 { ls[5000] = "the rare Needle-XYZ here" }
        big._testSet(id: "W\(w)", panes: [pane("%\(w)", ls)])
    }
    var worst = 0.0
    for qq in ["needle-xyz", "deploy", "e", "zz", "fail ok", "#9999"] {
        let rr = big.query(qq, order: ws.map { $0.id })
        print(String(format: "  search speed: %-11@ %6.2f ms  total %7d  hits %4d", qq as NSString, rr.ms, rr.total, rr.hits.count))
        worst = max(worst, rr.ms)
        if qq == "needle-xyz" { ok(rr.total == 1 && rr.hits.first?.id == "W7" && rr.hits.first?.line == 5001, "speed: the one rare hit found") }
        if qq == "e" { ok(rr.hits.count <= 20 * 60, "speed: per-window cap on a 1-letter query") }
    }
    ok(worst < 50, "speed: every query < 50 ms on 20 x 10k lines (worst \(String(format: "%.2f", worst)) ms)")

    // --- reveal: pure parts
    ok(srchColumns("🎉 deploy", ms: 3, ml: 6) == (3, 9), "columns: emoji = 2 cells")
    ok(srchColumns("日本 ok", ms: 3, ml: 2) == (5, 7), "columns: CJK = 2 cells")
    let joined = ["a", "target", "b", "target", "c"]
    ok(revealFindLine(joined: joined, target: "target", q: "tar", near: 4) == 3, "find: nearest exact copy")
    ok(revealFindLine(joined: ["x", "the target moved", "y"], target: "target", q: "TARG", near: 1) == 1, "find: falls back to a line with q near")
    ok(revealFindLine(joined: ["x", "y"], target: "target", q: "targ", near: 0) == nil, "find: gone = nil (→ chat card)")
    // a 92-char line in 40 columns = 3 rows (same as a real tmux run: 322 joined vs 324 physical rows)
    let long92 = String(repeating: "A", count: 92)
    let jl2 = ["1", "2", long92, "3"]
    let ph = ["1", "2", String(repeating: "A", count: 40), String(repeating: "A", count: 40), String(repeating: "A", count: 12), "3"]
    ok(revealPhysicalRow(joined: jl2, physical: ph, index: 2, cols: 40).map { [$0.row, $0.rows] } == [2, 3], "rows: wrapped line = 3 rows")
    ok(revealPhysicalRow(joined: jl2, physical: ph, index: 3, cols: 40).map { [$0.row, $0.rows] } == [5, 1], "rows: line after the wrap")
    // emoji width guess off by one → resync finds the row by its text
    let ph2 = ["😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀", "x", "target"]
    ok(revealPhysicalRow(joined: ["😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀😀", "x", "target"], physical: ph2, index: 2, cols: 39)?.row == 2, "rows: resync by text")
    // a real tmux run: hsize 314, height 10, goto-line 100 → top row = absolute 214
    let s1 = revealScroll(absRow: 217, rows: 1, hsize: 314, height: 10)
    ok(s1.oy == 314 - 217 + 4 && s1.visRow == 4, "scroll: line mid-pane (\(s1))")
    let s2 = revealScroll(absRow: 2, rows: 1, hsize: 314, height: 10)
    ok(s2.oy == 314 && s2.visRow == 2, "scroll: near the top clamps at the oldest line")
    let s3 = revealScroll(absRow: 320, rows: 1, hsize: 314, height: 10)
    ok(s3.oy == 0 && s3.visRow == 6, "scroll: on the live screen = no scroll")
    let args = revealTmuxArgs(pane: "%12", oy: 101, visRow: 4, modeStyle: nil)
    ok(args == ["select-window", "-t", "%12", ";", "select-pane", "-t", "%12", ";", "copy-mode", "-t", "%12", ";",
                "send-keys", "-t", "%12", "-X", "goto-line", "101", ";", "send-keys", "-t", "%12", "-X", "top-line", ";",
                "send-keys", "-t", "%12", "-N", "4", "-X", "cursor-down", ";",
                "display-message", "-p", "-t", "%12", "#{pane_in_mode}\(S)#{scroll_position}\(S)#{copy_cursor_y}"], "tmux args: overlay path")
    let fb = revealTmuxArgs(pane: "%1", oy: 0, visRow: 0, modeStyle: RevealTheme.named("gruvbox").modeStyle)
    ok(!fb.contains("cursor-down") && fb.contains("bg=#ece0c6,fg=#141211,bold") && fb.contains("select-line"), "tmux args: mode-style fallback")
    ok(RevealTheme.named("tokyo").paper == 0xe6e0d6 && RevealTheme.named("plain").s1 == 0xf29a4a && RevealTheme.named("x").ink == 0x141211, "theme colors from shared.css")
    let info = parseRevealInfo(["314", "23", "116", "0", "0", "23", "116", "24", "116", "on", "top", "0", "0"].joined(separator: S) + "\n")
    ok(info?.hsize == 314 && info?.gridRows == 24 && info?.paneRow0 == 1 && info?.statusTop == true, "info: parsed, status on top = pane row 0 is client row 1")
    let info2 = parseRevealInfo(["10", "20", "80", "3", "40", "20", "120", "", "", "off", "bottom", "1", "5"].joined(separator: S))
    ok(info2?.gridRows == 20 && info2?.gridCols == 120 && info2?.paneRow0 == 3 && info2?.inMode == true, "info: no client = window size, status off")
    ok(parseRevealInfo("garbage") == nil, "info: garbage = nil")
    let pad = parseGhosttyPad("font-size = 18.5\nwindow-padding-x = 16\nwindow-padding-y = 12,14\n# window-padding-x = 99\nwindow-padding-balance = true\n")
    ok(pad == GhosttyPad(x: 16, y: 12, balance: true), "ghostty pad parsed (\(pad))")
    ok(parseGhosttyPad("") == GhosttyPad(), "ghostty pad defaults")
    // grid: 1200 x 800 surface, 30 rows x 116 cols, padding 16/12 balanced
    let sf = CGRect(x: 100, y: 200, width: 1200, height: 800)
    let g = revealGrid(surface: sf, pad: pad, rows: 30, cols: 116)
    if let g {
        ok(abs(g.cellH - (800 - 24) / 30.0) < 0.001 && abs(g.cellW - (1200 - 32) / 116.0) < 0.001, "grid: cell size from the surface")
        let mid = g.rect(row: 15, rows: 1, col: 0, cols: 116)
        ok(abs(mid.minY - sf.midY) < 0.001, "grid: balanced = middle row starts at the surface middle")
        let r2 = g.rect(row: 13, rows: 2, col: 4, cols: 10)
        ok(abs(r2.height - 2 * g.cellH) < 0.001 && abs(r2.minX - (g.origin.x + 4 * g.cellW)) < 0.001, "grid: row/col → rect")
    } else { ok(false, "grid: trusted for a sane surface") }
    let g2 = revealGrid(surface: sf, pad: GhosttyPad(x: 2, y: 2, balance: false), rows: 30, cols: 116)
    ok(g2?.origin == CGPoint(x: 102, y: 202), "grid: unbalanced = top-left padding")
    ok(revealGrid(surface: sf, pad: pad, rows: 24, cols: 400) == nil, "grid: cells too thin = not trusted (mode-style)")
    ok(revealGrid(surface: CGRect(x: 0, y: 0, width: 1200, height: 100), pad: pad, rows: 24, cols: 116) == nil, "grid: cells too short = not trusted")
    ok(revealTagText(q: "x", line: 3412, of: 9880) == "found “x” · line 3,412 of 9,880 · any key = back to the bottom", "tag text")
    ok(revealToCocoa(CGRect(x: 10, y: 20, width: 30, height: 40)).width == 30, "AX → Cocoa keeps the size")

    // review fix: bottom-anchored row map, exact block match (a short ">" row must not match an earlier ">" line)
    do {
        let j = [">", "aaaa bbbb cccc", ">", "target line here"]
        let ph = [">", "aaaa bbbb ", "cccc", ">", "target lin", "e here"]
        let r = revealPhysicalRow(joined: j, physical: ph, index: 3, cols: 10)
        ok(r?.row == 4 && r?.rows == 2, "reveal: wrapped line maps to its exact rows (\(String(describing: r)))")
        let r2 = revealPhysicalRow(joined: j, physical: ph, index: 2, cols: 10)
        ok(r2?.row == 3, "reveal: short '>' line maps to ITS row, not the first '>' (\(String(describing: r2)))")
    }
    print("search_tests: \(pass) passed, \(fail) failed")
    exit(fail == 0 ? 0 : 1)
} }
