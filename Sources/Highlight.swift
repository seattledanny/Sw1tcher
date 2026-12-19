// Highlight.swift — V15 "Enter on a hit = jump + highlight" (BUILD-NOTE-V15 §3, "Known edges").
// After the app has raised the Ghostty window: select the hit's tmux window + pane, copy-mode, scroll so the line sits mid-screen
// (re-found by its text near the stored line: scrollback may have rolled), then draw the band on top of the terminal:
//   overlay (preferred) = a click-through, non-activating panel on the line's cells: paper band + ink bold text,
//     match underline 3 pt --s0, 5 pt --s1 left edge; after 3 s the band fades to just the edge; plus the tag top right.
//   mode-style (fallback, when the cell geometry can't be trusted) = tmux mode-style paper/ink/bold + select-line.
// Any key (or leaving copy-mode / scrolling) removes it all. Pure parts are tested in tests/search_tests.swift.
import AppKit
import ApplicationServices

enum RevealResult { case shown(row: Int, how: String), notFound, failed(String) }

/// Theme colors from ui/shared.css (lines 3-24, [data-theme=gruvbox|tokyo|plain]): --paper --ink --s0 --s1 --bg0 --fgx.
struct RevealTheme {
    let paper: UInt32, ink: UInt32, s0: UInt32, s1: UInt32, bg0: UInt32, fgx: UInt32
    static func named(_ n: String) -> RevealTheme {
        switch n {
        case "tokyo": return RevealTheme(paper: 0xe6e0d6, ink: 0x111219, s0: 0xf7768e, s1: 0xff9e64, bg0: 0x1a1b26, fgx: 0xc0caf5)
        case "plain": return RevealTheme(paper: 0xe8e2d8, ink: 0x0e0e0f, s0: 0xff5e52, s1: 0xf29a4a, bg0: 0x111113, fgx: 0xf2f2f2)
        default:      return RevealTheme(paper: 0xece0c6, ink: 0x141211, s0: 0xfb4934, s1: 0xfe8019, bg0: 0x1d2021, fgx: 0xebdbb2)   // gruvbox
        }
    }
    static func hex(_ v: UInt32) -> String { String(format: "#%06x", v) }
    static func color(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
    }
    /// The fallback's tmux mode-style.
    var modeStyle: String { "bg=\(RevealTheme.hex(paper)),fg=\(RevealTheme.hex(ink)),bold" }
}

// MARK: pure helpers (tested)

/// Terminal cells a character takes (wide = 2: emoji presentation, CJK, Hangul, fullwidth).
func srchCellWidth(_ c: Character) -> Int {
    for s in c.unicodeScalars {
        let v = s.value
        if s.properties.isEmojiPresentation { return 2 }
        if (0x1100...0x115F).contains(v) || (0x2E80...0xA4CF).contains(v) || (0xAC00...0xD7A3).contains(v) || (0xF900...0xFAFF).contains(v)
            || (0xFE30...0xFE4F).contains(v) || (0xFF00...0xFF60).contains(v) || (0xFFE0...0xFFE6).contains(v) || (0x20000...0x3FFFD).contains(v) { return 2 }
    }
    return 1
}
func srchWidth<S: StringProtocol>(_ s: S) -> Int { s.reduce(0) { $0 + srchCellWidth($1) } }

/// Cell columns [start, end) of a UTF-16 range in `t`.
func srchColumns(_ t: String, ms: Int, ml: Int) -> (Int, Int) {
    let u = t.utf16
    guard ms >= 0, ml >= 0, ms + ml <= u.count,
          let a = u.index(u.startIndex, offsetBy: ms, limitedBy: u.endIndex).flatMap({ String.Index($0, within: t) }),
          let b = u.index(u.startIndex, offsetBy: ms + ml, limitedBy: u.endIndex).flatMap({ String.Index($0, within: t) }) else { return (0, 0) }
    let s = srchWidth(t[t.startIndex..<a])
    return (s, s + srchWidth(t[a..<b]))
}

/// The joined line to reveal: exact text nearest to `near` (0-based), else a line holding `q` within ±200 of it. nil = gone.
func revealFindLine(joined: [String], target: String, q: String, near: Int) -> Int? {
    var best: Int?
    for (i, l) in joined.enumerated() where l == target { if best == nil || abs(i - near) < abs(best! - near) { best = i } }
    if let b = best { return b }
    guard !q.isEmpty else { return nil }
    let lo = max(0, near - 200), hi = min(joined.count, near + 201)
    guard lo < hi else { return nil }
    for i in lo..<hi where joined[i].range(of: q, options: .caseInsensitive) != nil { if best == nil || abs(i - near) < abs(best! - near) { best = i } }
    return best
}

/// Joined line j → its first physical row (index into `physical`) + how many rows it wraps to.
/// Review fix: predicts from the BOTTOM (the hit is usually recent, so width drift stays small), and a row block only
/// counts when its rows joined EQUAL the line (a short row like ">" no longer matches many lines). Resyncs ±60 rows;
/// a strong prefix (≥ 12 chars) is the last resort (wide chars at a wrap edge can pad a row).
func revealPhysicalRow(joined: [String], physical: [String], index j: Int, cols: Int) -> (row: Int, rows: Int)? {
    guard j >= 0, j < joined.count, cols > 0 else { return nil }
    func span(_ s: String) -> Int { max(1, (srchWidth(s) + cols - 1) / cols) }
    var after = 0
    for i in j..<joined.count { after += span(joined[i]) }
    let pred = physical.count - after
    let target = joined[j], rows = span(target)
    func rstrip(_ s: String) -> String { var t = s; while t.last?.isWhitespace == true { t.removeLast() }; return t }
    let want = rstrip(target)
    func exact(_ r: Int) -> Bool {
        guard r >= 0, r + rows <= physical.count else { return false }
        return rstrip(physical[r..<(r + rows)].joined()) == want
    }
    func strong(_ r: Int) -> Bool {
        guard r >= 0, r < physical.count else { return false }
        let p = rstrip(physical[r]); return p.count >= min(want.count, 12) && !p.isEmpty && want.hasPrefix(p)
    }
    for test in [exact, strong] {
        if test(pred) { return (pred, rows) }
        for d in 1...60 {
            if test(pred - d) { return (pred - d, rows) }
            if test(pred + d) { return (pred + d, rows) }
        }
    }
    return nil
}

/// Scroll so absolute row `absRow` (0 = top of history; history rows first, then the screen) and its `rows` wrapped rows sit
/// mid-pane. Returns tmux copy-mode `goto-line` value (= rows scrolled up from the bottom) and the row on the pane (0 = top).
func revealScroll(absRow: Int, rows: Int, hsize: Int, height: Int) -> (oy: Int, visRow: Int) {
    let want = max(0, (height - rows) / 2)
    let oy = min(max(0, hsize - absRow + want), hsize)
    return (oy, absRow - (hsize - oy))
}

/// One tmux invocation (";"-chained): window + pane, copy-mode, scroll, cursor on the line, optional fallback style + select,
/// then print in_mode / scroll / cursor so we can check it landed.
func revealTmuxArgs(pane: String, oy: Int, visRow: Int, modeStyle: String?) -> [String] {
    var a: [[String]] = [["select-window", "-t", pane], ["select-pane", "-t", pane], ["copy-mode", "-t", pane],
                         ["send-keys", "-t", pane, "-X", "goto-line", String(oy)], ["send-keys", "-t", pane, "-X", "top-line"]]
    if visRow > 0 { a.append(["send-keys", "-t", pane, "-N", String(visRow), "-X", "cursor-down"]) }
    if let m = modeStyle {
        a.append(["set-option", "-w", "-t", pane, "mode-style", m])
        a.append(["send-keys", "-t", pane, "-X", "select-line"])
    }
    a.append(["display-message", "-p", "-t", pane, "#{pane_in_mode}" + TMUX_SEP + "#{scroll_position}" + TMUX_SEP + "#{copy_cursor_y}"])
    return Array(a.joined(separator: [";"]))
}

/// What tmux says about the pane before we move (one display-message).
struct RevealInfo: Equatable {
    var hsize = 0, height = 0, width = 0, top = 0, left = 0, winH = 0, winW = 0, clientH = 0, clientW = 0
    var statusLines = 0, statusTop = false, inMode = false, scroll = 0
    /// Rows / cols of the whole terminal (the tmux client = the Ghostty surface grid).
    var gridRows: Int { clientH > 0 ? clientH : winH + statusLines }
    var gridCols: Int { clientW > 0 ? clientW : winW }
    /// Client row of pane row 0.
    var paneRow0: Int { (statusTop ? statusLines : 0) + top }
}
let REVEAL_INFO_FMT = ["#{history_size}", "#{pane_height}", "#{pane_width}", "#{pane_top}", "#{pane_left}", "#{window_height}", "#{window_width}",
                       "#{client_height}", "#{client_width}", "#{status}", "#{status-position}", "#{pane_in_mode}", "#{scroll_position}"].joined(separator: TMUX_SEP)
func parseRevealInfo(_ s: String) -> RevealInfo? {
    let f = s.trimmingCharacters(in: .newlines).components(separatedBy: TMUX_SEP)
    guard f.count >= 13, let h = Int(f[0]), let ph = Int(f[1]), let pw = Int(f[2]) else { return nil }
    var r = RevealInfo()
    r.hsize = h; r.height = ph; r.width = pw; r.top = Int(f[3]) ?? 0; r.left = Int(f[4]) ?? 0
    r.winH = Int(f[5]) ?? ph; r.winW = Int(f[6]) ?? pw; r.clientH = Int(f[7]) ?? 0; r.clientW = Int(f[8]) ?? 0
    switch f[9] { case "off", "0", "": r.statusLines = 0; case "on": r.statusLines = 1; default: r.statusLines = Int(f[9]) ?? 1 }
    r.statusTop = f[10] == "top"; r.inMode = f[11] == "1"; r.scroll = Int(f[12]) ?? 0
    return r
}

/// Ghostty's window padding from its config text (defaults 2 / 2 / no balance). "16" or "16,20" (first value = the near side).
struct GhosttyPad: Equatable { var x: Double = 2, y: Double = 2, balance = false }
func parseGhosttyPad(_ text: String) -> GhosttyPad {
    var p = GhosttyPad()
    for raw in text.split(separator: "\n") {
        let l = raw.trimmingCharacters(in: .whitespaces)
        guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
        let k = l[..<eq].trimmingCharacters(in: .whitespaces), v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        let n = Double(v.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
        if k == "window-padding-x", let n { p.x = n }
        if k == "window-padding-y", let n { p.y = n }
        if k == "window-padding-balance" { p.balance = v == "true" }
    }
    return p
}

/// The cell grid inside the Ghostty surface (top-left origin coords, same as AX). nil = can't be trusted → mode-style.
struct RevealGrid: Equatable {
    let origin: CGPoint; let cellW: CGFloat; let cellH: CGFloat
    func rect(row: Int, rows: Int, col: Int, cols: Int) -> CGRect {
        CGRect(x: origin.x + CGFloat(col) * cellW, y: origin.y + CGFloat(row) * cellH, width: CGFloat(cols) * cellW, height: CGFloat(rows) * cellH)
    }
}
func revealGrid(surface s: CGRect, pad: GhosttyPad, rows: Int, cols: Int) -> RevealGrid? {
    guard rows >= 3, cols >= 10, s.width > 100, s.height > 60 else { return nil }
    let cw = (s.width - 2 * pad.x) / CGFloat(cols), chh = (s.height - 2 * pad.y) / CGFloat(rows)
    // estimates (true cell ≤ these; the rest is padding). Monospace sanity: cells 4-40 wide, 8-64 tall, h/w 1.3-3.2.
    guard cw >= 4, cw <= 40, chh >= 8, chh <= 64, chh / cw >= 1.3, chh / cw <= 3.2 else { return nil }
    if pad.balance {
        // balanced padding centers the grid: exact at the middle row/col, ≤ half a cell off at the edges (we center the hit)
        return RevealGrid(origin: CGPoint(x: s.midX - CGFloat(cols) * cw / 2, y: s.midY - CGFloat(rows) * chh / 2), cellW: cw, cellH: chh)
    }
    return RevealGrid(origin: CGPoint(x: s.minX + pad.x, y: s.minY + pad.y), cellW: cw, cellH: chh)
}

/// "found “x” · line 3,412 of 9,880 · any key = back to the bottom"
func revealTagText(q: String, line: Int, of: Int) -> String {
    let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US")
    let n = { (v: Int) in f.string(from: NSNumber(value: v)) ?? String(v) }
    return "found “\(q)” · line \(n(line)) of \(n(of)) · any key = back to the bottom"
}

// MARK: HitReveal

final class HitReveal {
    private let sshTarget: String?
    private var panel: NSPanel?
    private var band: NSView?
    private var monitors: [Any] = []
    private var poll: Timer?
    private var active: (pane: String, ssh: String?, oy: Int, style: Bool, at: Date)?
    private let q = DispatchQueue(label: "sw1.reveal", qos: .userInitiated)
    private var gen = 0
    private var wsObs: [NSObjectProtocol] = []

    init(sshTarget: String?) { self.sshTarget = sshTarget }

    /// Run tmux args locally or on the remote Mac (one ssh).
    private func tmux(_ args: [String], ssh: String?, timeout: Double = 3) -> (Int32, String) {
        if let h = ssh {
            return sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2", "--", h,
                                       "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH tmux " + args.map(srchQuote).joined(separator: " ")], timeout: timeout + 2)
        }
        guard let tm = Peek.tmuxPath() else { return (-1, "no tmux") }
        return sh(tm, args, timeout: timeout)
    }
    /// info + joined capture + physical capture in one round trip.
    private func fetch(pane: String, ssh: String?) -> (RevealInfo, [String], [String])? {
        let nonce = String(UUID().uuidString.prefix(8)), m1 = "@@SW1R1-\(nonce)@@", m2 = "@@SW1R2-\(nonce)@@"
        let tm = ssh == nil ? (Peek.tmuxPath() ?? "tmux") : "tmux"
        let p = srchQuote(pane)
        let script = "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; T=\(srchQuote(tm)); \"$T\" display-message -p -t \(p) \(srchQuote(REVEAL_INFO_FMT)) && " +
            "echo '\(m1)' && \"$T\" capture-pane -p -J -S -\(SRCH_ROWS) -t \(p) && echo '\(m2)' && \"$T\" capture-pane -p -S -\(SRCH_ROWS) -t \(p)"
        let (st, out) = ssh.map { sh("/usr/bin/ssh", ["-n", "-C", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2", "--", $0, script], timeout: 6) }
            ?? sh("/bin/sh", ["-c", script], timeout: 6)
        guard st == 0, let r1 = out.range(of: m1 + "\n"), let r2 = out.range(of: m2 + "\n"), r1.upperBound <= r2.lowerBound else { return nil }
        // the info line is the last line before m1 (ssh may print warnings first)
        guard let info = parseRevealInfo(out[..<r1.lowerBound].split(separator: "\n").last.map(String.init) ?? "") else { return nil }
        let j = SrchBuf(clean: srchCleanCapture(Array(out[r1.upperBound..<r2.lowerBound].utf8))).lines
        let p2 = SrchBuf(clean: srchCleanCapture(Array(out[r2.upperBound...].utf8))).lines
        return (info, j, p2)
    }

    func reveal(hit: SearchHit, q qs: String, host: String?, local: Bool, session: String, window: AXUIElement?, theme: String,
                done: @escaping (RevealResult) -> Void) {
        dismiss()
        gen += 1; let myGen = gen
        guard hit.k == "line", hit.pane.hasPrefix("%") else { done(.notFound); return }
        let ssh: String? = local ? nil : host.flatMap { sshHostFor(target: sshTarget, titleHost: $0) }
        if !local && ssh == nil { done(.failed("no ssh target for \(host ?? "?")")); return }
        let th = RevealTheme.named(theme)
        // AX reads on main (cheap): the surface rect + the window frame for the tag
        let winFrame = window.flatMap(axFrame)
        let surface = window.flatMap(revealSurface)
        let pad = revealGhosttyPad()
        q.async { [weak self] in
            guard let self else { return }
            func finish(_ r: RevealResult) { DispatchQueue.main.async { if myGen == self.gen { done(r) } } }
            guard let (info, joined, physical) = self.fetch(pane: hit.pane, ssh: ssh) else { finish(.failed("tmux read failed")); return }
            let base = max(0, info.hsize - SRCH_ROWS)
            guard let j = revealFindLine(joined: joined, target: hit.t, q: qs, near: hit.line - 1 - base) else {
                Log.w("reveal: \(hit.pane) line gone (scrollback rolled) → chat card"); finish(.notFound); return
            }
            guard let (prow, nrows) = revealPhysicalRow(joined: joined, physical: physical, index: j, cols: info.width) else {
                Log.w("reveal: \(hit.pane) row map failed"); finish(.notFound); return
            }
            let (oy, vis) = revealScroll(absRow: base + prow, rows: nrows, hsize: info.hsize, height: info.height)
            let grid = surface.flatMap { revealGrid(surface: $0, pad: pad, rows: info.gridRows, cols: info.gridCols) }
            let how = grid == nil ? "mode-style" : "overlay"
            let (st, out) = self.tmux(revealTmuxArgs(pane: hit.pane, oy: oy, visRow: vis, modeStyle: grid == nil ? th.modeStyle : nil), ssh: ssh)
            guard st == 0 else { finish(.failed("tmux: \(out.prefix(120))")); return }
            let landed = out.split(separator: "\n").last.map { $0.components(separatedBy: TMUX_SEP) } ?? []
            let lineNo = base + j + 1, total = base + joined.count
            let rowsText = Array(physical[min(prow, physical.count)..<min(physical.count, prow + nrows)])
            Log.w("reveal: \(how) \(hit.pane) line \(lineNo)/\(total) oy \(oy) row \(vis) (tmux says \(landed.joined(separator: " ")))"
                  + (grid == nil ? (surface == nil ? " (no AX surface)" : " (grid not trusted)") : ""))
            DispatchQueue.main.async {
                guard myGen == self.gen else { return }
                self.active = (hit.pane, ssh, info.hsize - oy, grid == nil, Date())   // oy field = anchor (top of view from the top of history)
                let (ms, ml) = srchMatchRange(joined[j], qs)
                self.show(grid: grid, info: info, visRow: vis, rowsText: rowsText, joinedLine: joined[j], ms: ms, ml: ml,
                          surface: surface, winFrame: winFrame, tag: revealTagText(q: qs, line: lineNo, of: total), theme: th)
                self.watch()
                done(.shown(row: vis, how: how))
            }
        }
    }

    /// `sync` = on quit: unset the fallback style before the app exits (never leave paper mode-style stuck in tmux).
    func dismiss(sync: Bool = false) {
        if sync, let a = active, a.style { _ = tmux(["set-option", "-w", "-u", "-t", a.pane, "mode-style"], ssh: a.ssh, timeout: 1); active = nil }
        poll?.invalidate(); poll = nil
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        wsObs.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; wsObs = []
        panel?.orderOut(nil); panel = nil; band = nil
        if let a = active, a.style {
            let pane = a.pane, ssh = a.ssh
            q.async { [weak self] in _ = self?.tmux(["set-option", "-w", "-u", "-t", pane, "mode-style"], ssh: ssh) }
        }
        active = nil
    }

    /// Any key = back to the bottom (leave copy-mode) + remove. Leaving copy-mode or scrolling away also removes it.
    private func watch() {
        let onKey: (NSEvent) -> Void = { [weak self] _ in
            guard let self, let a = self.active else { return }
            let pane = a.pane, ssh = a.ssh
            self.dismiss()
            self.q.async { [weak self] in _ = self?.tmux(["send-keys", "-t", pane, "-X", "cancel"], ssh: ssh) }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { e in DispatchQueue.main.async { onKey(e) } }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in onKey(e); return e }) { monitors.append(l) }
        // review fix: a click anywhere, another app coming forward or a Space change also removes band + tag
        if let c = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in DispatchQueue.main.async { self?.dismiss() } }) { monitors.append(c) }
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            wsObs.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == "com.mitchellh.ghostty" { return }
                self?.dismiss()
            })
        }
        let every: TimeInterval = active?.ssh == nil ? 0.5 : 2.5
        var checking = false
        poll = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            guard let self, let a = self.active, !checking else { return }
            if Date().timeIntervalSince(a.at) > 300 { self.dismiss(); return }
            checking = true
            let pane = a.pane, ssh = a.ssh, oy = a.oy
            self.q.async { [weak self] in
                let (st, out) = self?.tmux(["display-message", "-p", "-t", pane, "#{pane_in_mode}" + TMUX_SEP + "#{scroll_position}" + TMUX_SEP + "#{history_size}"], ssh: ssh, timeout: 1.5) ?? (-1, "")
                let f = out.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: TMUX_SEP)
                DispatchQueue.main.async {
                    checking = false
                    guard let self, self.active?.pane == pane else { return }
                    // review fix: compare a fixed anchor (history_size - scroll_position): new output in a busy pane is not "scrolled away"
                    let anchor = f.count > 2 ? Int(f[2]).flatMap { h in Int(f[1]).map { h - $0 } } : nil
                    if st == 0 && (f.first != "1" || (anchor != nil && anchor != oy)) { self.dismiss() }   // left copy-mode / scrolled away
                }
            }
        }
    }

    // MARK: drawing

    private func show(grid: RevealGrid?, info: RevealInfo, visRow: Int, rowsText: [String], joinedLine: String, ms: Int, ml: Int,
                      surface: CGRect?, winFrame: CGRect?, tag: String, theme th: RevealTheme) {
        guard let area = surface ?? winFrame else { return }          // no window → tmux did the work, no tag
        let p = NSPanel(contentRect: revealToCocoa(area), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
        p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let root = RevealFlipped(frame: NSRect(origin: .zero, size: area.size))
        p.contentView = root
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -area.minX, dy: -area.minY) }

        var tagTop: CGFloat = 12
        if let g = grid {
            let rows = rowsText.count
            let band = local(g.rect(row: info.paneRow0 + visRow, rows: max(1, rows), col: info.left, cols: info.width))
            let v = RevealBand(frame: band, rows: rowsText, cols: info.width, cellW: g.cellW, cellH: g.cellH,
                               match: srchColumns(joinedLine, ms: ms, ml: ml), theme: th)
            root.addSubview(v)
            let edge = NSView(frame: CGRect(x: band.minX - 6, y: band.minY, width: 5, height: band.height))
            edge.wantsLayer = true; edge.layer?.backgroundColor = RevealTheme.color(th.s1).cgColor
            root.addSubview(edge)
            self.band = v
            tagTop = local(g.rect(row: info.statusTop ? info.statusLines : 0, rows: 1, col: 0, cols: 1)).maxY + 8
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak v] in
                guard let v, self?.band === v else { return }
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { v.alphaValue = 0; return }
                NSAnimationContext.runAnimationGroup { c in c.duration = 0.4; v.animator().alphaValue = 0 }
            }
        } else if surface == nil {
            tagTop = 44                                                 // window frame only: clear of the title bar
        }
        let t = RevealTag(text: tag, theme: th)
        let sz = t.fitting
        t.frame = CGRect(x: area.width - sz.width - 16, y: tagTop, width: sz.width, height: sz.height)
        root.addSubview(t)
        p.orderFrontRegardless()
        panel = p
    }
}

/// AX (top-left origin) → Cocoa (bottom-left origin of the primary screen).
func revealToCocoa(_ r: CGRect) -> NSRect {
    let h0 = NSScreen.screens.first?.frame.height ?? 0
    return NSRect(x: r.minX, y: h0 - r.minY - r.height, width: r.width, height: r.height)
}

/// The Ghostty terminal surface inside a window: an AXTextArea (or scroll area) covering most of it. nil = not exposed.
func revealSurface(_ win: AXUIElement) -> CGRect? {
    guard let wf = axFrame(win) else { return nil }
    var queue: [(AXUIElement, Int)] = axChildren(win).map { ($0, 1) }
    var best: CGRect?
    var seen = 0
    while !queue.isEmpty && seen < 120 {      // review: bounded AX walk (App sets a 1 s system-wide AX timeout)
        let (el, d) = queue.removeFirst(); seen += 1
        let role = axString(el, kAXRoleAttribute) ?? ""
        if role == "AXTextArea" || role == "AXScrollArea", let f = axFrame(el),
           f.width >= wf.width * 0.6, f.height >= wf.height * 0.5, wf.insetBy(dx: -2, dy: -2).contains(f) {
            if best == nil || f.width * f.height > best!.width * best!.height { best = f }
        }
        if d < 6 { queue += axChildren(el).map { ($0, d + 1) } }
    }
    return best
}

/// Ghostty's config padding (~/.config/ghostty/config, or the App Support copy).
func revealGhosttyPad() -> GhosttyPad {
    let home = FileManager.default.homeDirectoryForCurrentUser
    for p in [".config/ghostty/config", "Library/Application Support/com.mitchellh.ghostty/config"] {
        if let s = try? String(contentsOf: home.appendingPathComponent(p), encoding: .utf8) { return parseGhosttyPad(s) }
    }
    return GhosttyPad()
}

private final class RevealFlipped: NSView { override var isFlipped: Bool { true } }

/// The paper band: the line's rows redrawn ink + bold on paper, match underlined 3 pt --s0.
private final class RevealBand: NSView {
    let rows: [String], cols: Int, cellW: CGFloat, cellH: CGFloat, match: (Int, Int), th: RevealTheme
    init(frame: CGRect, rows: [String], cols: Int, cellW: CGFloat, cellH: CGFloat, match: (Int, Int), theme: RevealTheme) {
        self.rows = rows; self.cols = cols; self.cellW = cellW; self.cellH = cellH; self.match = match; self.th = theme
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func draw(_ dirty: NSRect) {
        RevealTheme.color(th.paper).setFill(); bounds.fill()
        let size = max(8, min(cellH / 1.32, cellW / 0.6))
        let font = NSFontManager.shared.font(withFamily: "GeistMono Nerd Font Mono", traits: .boldFontMask, weight: 9, size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: RevealTheme.color(th.ink)]
        let yOff = (cellH - (font.ascender - font.descender)) / 2
        for (r, text) in rows.enumerated() {
            var col = 0
            for ch in text {
                let w = srchCellWidth(ch)
                if col >= cols { break }
                NSAttributedString(string: String(ch), attributes: attrs).draw(at: CGPoint(x: CGFloat(col) * cellW, y: CGFloat(r) * cellH + yOff))
                col += w
            }
        }
        // underline the match cells, row by row (a wrapped line splits at `cols`)
        RevealTheme.color(th.s0).setFill()
        var c = match.0
        while c < match.1 && cols > 0 {
            let r = c / cols, end = min(match.1, (r + 1) * cols)
            if r < rows.count { NSRect(x: CGFloat(c - r * cols) * cellW, y: CGFloat(r + 1) * cellH - 3, width: CGFloat(end - c) * cellW, height: 3).fill() }
            c = end
        }
    }
}

/// The tag: bg0, fgx text 14 pt, 2 pt --s1 ring.
private final class RevealTag: NSView {
    let str: NSAttributedString, th: RevealTheme
    init(text: String, theme: RevealTheme) {
        th = theme
        str = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: RevealTheme.color(theme.fgx)])
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    var fitting: CGSize { let s = str.size(); return CGSize(width: ceil(s.width) + 24, height: ceil(s.height) + 12) }
    override func draw(_ dirty: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        RevealTheme.color(th.bg0).setFill(); path.fill()
        RevealTheme.color(th.s1).setStroke(); path.lineWidth = 2; path.stroke()
        str.draw(at: CGPoint(x: 12, y: (bounds.height - str.size().height) / 2))
    }
}
