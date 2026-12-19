// Check.swift — "Check tabs + desktops (test)…" in the sw1 menu = the short v3 probe (stage-plan, after gate v2).
// 1) writes what AX / CG / Spaces see right now, 2) jumps to each window in order and records how (raise / window id /
// Window menu) and how long, 3) jumps back. Report: ~/Library/Logs/Sw1tcher/check3-*.md (stays on this Mac).
// Titles are cut to 40 characters.
import AppKit
import ApplicationServices

final class Check {
    let app: App
    var lines: [String] = []
    var rows: [(String, String, String)] = []
    let started = Date()
    init(app: App) { self.app = app }

    var path: String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let host = (Host.current().localizedName ?? "mac").components(separatedBy: CharacterSet.alphanumerics.inverted).joined(separator: "-")
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Sw1tcher")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("check3-\(f.string(from: started))-\(host).md").path
    }
    lazy var file = path
    func log(_ s: String) { lines.append(s); Log.w("check: " + s) }
    func row(_ n: String, _ r: String, _ d: String) { rows.append((n, r, d)); log("[\(r)] \(n): \(d)"); save() }
    func save() {
        var md = "# Sw1tcher check (v3 probe) — \(VERSION)\n\nRun: \(started) · \(Host.current().localizedName ?? "?") · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n\n"
        md += "| Check | Result | Detail |\n|---|---|---|\n" + rows.map { "| \($0.0) | \($0.1) | \($0.2.replacingOccurrences(of: "|", with: "/")) |" }.joined(separator: "\n")
        md += "\n\n## Log\n```\n" + lines.joined(separator: "\n") + "\n```\n"
        try? md.write(toFile: file, atomically: true, encoding: .utf8)
    }
    func t40(_ s: String) -> String { s.count > 40 ? String(s.prefix(40)) + "…" : s }

    func run() {
        let a = NSAlert()
        a.messageText = "Check tabs + desktops"
        a.informativeText = "Before you start: have one Ghostty window with 2 tabs on Desktop 1, and one Ghostty window on Desktop 2.\n\nSw1tcher will jump to each Ghostty window in turn (about 1 s each, it switches desktops by itself), then come back here and save a report. Don't touch the mouse or keys until it says done."
        a.addButton(withTitle: "Start"); a.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        snapshot("before")
        let start = app.model.current
        let order = app.model.ordered.filter { $0.state == "live" }.prefix(10).map { $0.id }
        var i = 0
        func next() {
            guard i < order.count else { finish(start); return }
            let id = order[i]; i += 1
            guard let e = app.model.entries[id] else { next(); return }
            let wasHere = e.here, hadAX = app.model.axEls[id] != nil
            let t0 = CFAbsoluteTimeGetCurrent()
            app.jumper.jump(e, axEl: app.model.axEls[id]) { r in
                let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)
                let place = e.desktopNum.map { $0 == 0 ? "full screen" : "desktop \($0)" } ?? "desktop ?"
                let kind = "\(e.kind), \(wasHere ? "this desktop" : "other desktop")\(hadAX ? "" : ", AX can't see it")"
                switch r {
                case let .ok(_, how): self.row("Jump #\(i) (\(place))", "PASS", "\(ms) ms via \(how) · \(kind) · \"\(self.t40(e.displayTitle))\"")
                case let .failed(why): self.row("Jump #\(i) (\(place))", "FAIL", "\(why) after \(ms) ms · \(kind) · \"\(self.t40(e.displayTitle))\"")
                }
                self.app.focus.scan("check")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: next)
            }
        }
        next()
    }

    func finish(_ start: String?) {
        snapshot("after")
        let pass = rows.filter { $0.1 == "PASS" }.count, fail = rows.filter { $0.1 == "FAIL" }.count
        row("Summary", fail == 0 ? "PASS" : "FAIL", "\(pass) jumps ok, \(fail) failed")
        let back = { let b = NSAlert(); b.messageText = "Check done: \(pass) ok, \(fail) failed"; b.informativeText = "Report saved:\n\(self.file)"; NSApp.activate(ignoringOtherApps: true); b.runModal() }
        // always say where the report is, even if the jump back fails
        if let s = start, let e = app.model.entries[s] { app.jumper.jump(e, axEl: app.model.axEls[s]) { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: back) } } else { back() }
    }

    /// Everything the three sources see right now (the tab + Space questions from gate v2).
    func snapshot(_ label: String) {
        let (spaces, active) = spaceTable()
        log("== \(label): spaces \(spaces.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.fullScreen ? "fs" : "D\($0.value.desktop ?? 0)")" }.joined(separator: " ")) active \(active.sorted())")
        for g in ghosttyApps() {
            let appEl = AXUIElementCreateApplication(g.processIdentifier)
            let ws = (axAttr(appEl, kAXWindowsAttribute) as? [AXUIElement]) ?? []
            log("pid \(g.processIdentifier): AX lists \(ws.count) windows")
            for w in ws {
                let tabs = axChildren(w).filter { axString($0, kAXRoleAttribute) == "AXTabGroup" }.flatMap { axChildren($0) }
                    .filter { axString($0, kAXRoleAttribute) == "AXRadioButton" }
                let wid = axWid(w)
                log("  AX wid \(wid.map(String.init) ?? "nil") \"\(t40(axString(w, kAXTitleAttribute) ?? ""))\" sub=\(axString(w, kAXSubroleAttribute) ?? "?") fs=\(axBool(w, "AXFullScreen")) main=\(axBool(w, kAXMainAttribute)) doc=\(axString(w, "AXDocument") != nil ? "yes" : "no") tabs=\(tabs.count)\(tabs.isEmpty ? "" : " [" + tabs.map { "\"\(t40(axString($0, kAXTitleAttribute) ?? ""))\"\(axBool($0, kAXValueAttribute) ? "*" : "")" }.joined(separator: ", ") + "]") spaces=\(wid.map(spacesOf) ?? [])")
            }
            if label == "before" { row("AX windows on this desktop (pid \(g.processIdentifier))", "INFO", "\(ws.count); tab bars: \(ws.filter { w in axChildren(w).contains { axString($0, kAXRoleAttribute) == "AXTabGroup" } }.count)") }
        }
        let cg = app.model.cgWindows(pids: Set(ghosttyApps().map { $0.processIdentifier }))
        log("CG Ghostty windows (all desktops): \(cg.count)")
        for (wid, r) in cg.sorted(by: { $0.key < $1.key }) {
            let e = app.model.widToEntry[wid].flatMap { app.model.entries[$0] }
            log("  CG wid \(wid) \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))x\(Int(r.height)) spaces=\(spacesOf(wid)) entry=\(e.map { "\($0.kind) here=\($0.here) D\($0.desktopNum.map(String.init) ?? "?") \"\(t40($0.displayTitle))\"" } ?? "none")")
        }
        let live = app.model.entries.values.filter { $0.state == "live" }
        let tabs = live.filter { $0.kind == "tab" }.count, off = live.filter { !$0.here }.count
        row("Sw1tcher list (\(label))", "INFO", "\(live.count) live windows · \(tabs) look like tabs · \(off) on other desktops · \(live.filter { $0.chatSession != nil }.count) linked to a Claude chat")
    }
}
