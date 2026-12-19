// Panels.swift — NSPanel + WKWebView for each surface (bar, title, search, card, menu, cards; V15 0.5.1). Pages live in Resources/ui/ (BRIDGE.md).
import AppKit
import WebKit

final class KeyPanel: NSPanel {
    var allowKey = false
    override var canBecomeKey: Bool { allowKey }
    override var canBecomeMain: Bool { false }
}

/// 0.4.2: no WebKit right-click menu (it offered "Reload", which blanks a panel). Text fields keep Cut / Copy / Paste.
final class PanelWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        let keep = ["Cut", "Copy", "Paste"]
        for it in menu.items where !keep.contains(where: { (it.identifier?.rawValue ?? "").hasSuffix($0) }) { menu.removeItem(it) }
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        super.willOpenMenu(menu, with: event)
    }
}

final class WebPanel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let name: String
    let panel: KeyPanel
    let web: WKWebView
    var ready = false
    var onMessage: ((WebPanel, [String: Any]) -> Void)?
    var openedAt: Int64 = 0
    var arg: [String: Any]?
    var autoClosedAt: Int64 = 0                    // 0.5.1: when the panel last closed itself (focus loss / click outside)

    init(name: String, takesKeys: Bool, level: NSWindow.Level) {
        self.name = name
        panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.allowKey = takesKeys
        panel.isFloatingPanel = true
        panel.level = level
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false                       // the page draws its own shadow
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]   // 0.4.3: .transient = hidden by Mission Control / Exposé (.stationary kept them on top)
        panel.isMovable = false
        let cfg = WKWebViewConfiguration()
        let uc = WKUserContentController()
        cfg.userContentController = uc
        cfg.websiteDataStore = .nonPersistent()       // nothing stored, nothing fetched (pages are local files)
        // Nothing leaves the Mac: block every non-file load (fetch, img, script, css, fonts), not just navigation.
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "sw1-local-only", encodedContentRuleList:
            #"[{"trigger":{"url-filter":"^https?:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^wss?:"},"action":{"type":"block"}},{"trigger":{"url-filter":"^ftp:"},"action":{"type":"block"}}]"#) { list, err in
            if let list { uc.add(list) } else { Log.w("panel: content rules failed \(err?.localizedDescription ?? "?")") }
        }
        web = PanelWebView(frame: .zero, configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        super.init()
        uc.add(self, name: "sw1")
        web.navigationDelegate = self
        panel.contentView = web
        let dir = Bundle.main.resourceURL!.appendingPathComponent("ui")
        web.loadFileURL(dir.appendingPathComponent("\(name).html"), allowingReadAccessTo: dir)
    }

    // Local files only: block any navigation away from the bundle (nothing leaves the Mac).
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.request.url?.isFileURL == true ? .allow : .cancel)
    }

    /// A crashed page: say so, reload, wait for `ready` again.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Log.w("panel \(name): page process died, reloading"); ready = false; webView.reload()
        onMessage?(self, ["a": "crashed"])
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Log.w("panel \(name): load failed \(error.localizedDescription)") }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { Log.w("panel \(name): load failed \(error.localizedDescription)") }

    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let o = m.body as? [String: Any] else { return }
        if o["a"] as? String == "ready" { ready = true; sentVisible = nil }
        onMessage?(self, o)
    }

    func send(_ snapshot: [String: Any]) {
        guard ready, let d = try? JSONSerialization.data(withJSONObject: snapshot), let s = String(data: d, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.sw1 && window.sw1.update(\(s))", completionHandler: nil)
    }

    /// V15: call a page function with one JSON argument (search results). 0.7.0: any JSON value (theme object, a bool).
    func call(_ fn: String, _ obj: Any) {
        guard ready else { return }
        guard JSONSerialization.isValidJSONObject([obj]), let d = try? JSONSerialization.data(withJSONObject: obj, options: .fragmentsAllowed), let s = String(data: d, encoding: .utf8) else { Log.w("panel \(name): \(fn) payload not JSON, dropped"); return }
        web.evaluateJavaScript("window.sw1 && window.sw1.\(fn) && window.sw1.\(fn)(\(s))", completionHandler: nil)
    }
    /// 0.7.0: last `visible` value sent (nil = never / page reloaded): send only on change.
    var sentVisible: Bool?

    var isOpen: Bool { panel.isVisible }
    /// 0.7.1: called after every show / hide (Panels keeps the title bar tucked away while Cards is open).
    var onShownChange: (() -> Void)?
    func show(frame: NSRect, key: Bool) {
        autoClosedAt = 0                               // 0.5.1: a fresh open clears the old self-close stamp
        panel.setFrame(frame, display: true)
        if key { panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(web) } else { panel.orderFrontRegardless() }
        onShownChange?()
    }
    func hide() { let was = panel.isVisible; panel.orderOut(nil); if was { onShownChange?() } }
    /// 0.5.1: closed by focus loss / a click outside (not by its own button): remember when, for the toggle race guard.
    func autoHide() { if isOpen { autoClosedAt = nowMs() }; hide() }
    var autoClosedAgoMs: Int64? { autoClosedAt == 0 ? nil : nowMs() - autoClosedAt }
}

/// Owns the panels, places them, and closes dropdowns on a click outside.
final class Panels {
    // 0.4.7: under the Dock (it slides out over us), above normal + floating windows, under the menu bar (Front.swift)
    static let barLevel = NSWindow.Level(rawValue: panelLevels(dock: NSWindow.Level.dock.rawValue).bars)
    static let popLevel = NSWindow.Level(rawValue: panelLevels(dock: NSWindow.Level.dock.rawValue).popups)
    let bar = WebPanel(name: "bar", takesKeys: false, level: Panels.barLevel)
    let title = WebPanel(name: "title", takesKeys: false, level: Panels.barLevel)          // V11 title bar, under the bar
    let jump = WebPanel(name: "jump", takesKeys: true, level: Panels.popLevel)            // V15: the search panel (Spotlight)
    let card = WebPanel(name: "card", takesKeys: true, level: Panels.popLevel)
    let menu = WebPanel(name: "menu", takesKeys: true, level: Panels.popLevel)
    let cards = WebPanel(name: "cards", takesKeys: true, level: Panels.popLevel)          // V15: Cards (chats only)
    let skin = WebPanel(name: "skin", takesKeys: true, level: Panels.popLevel)            // 0.7.0: Custom colors… (ui/skin.html)
    var all: [WebPanel] { [bar, title, jump, card, menu, cards, skin] }
    var dropdowns: [WebPanel] { [jump, card, menu, cards, skin] }
    var barShown = true
    var onClosed: (() -> Void)?
    private var outsideMonitor: Any?
    // 0.7.0 Bar Lab: heights come from the theme (shape.barH / shape.titleH); page = visible + shadow room
    static let barShadow: CGFloat = 8
    static let titleShadow: CGFloat = 60
    private(set) var barVisible: CGFloat = 44
    private(set) var titleVisible: CGFloat = 148
    var barHeight: CGFloat { barVisible + Panels.barShadow }
    var titleHeight: CGFloat { titleVisible + Panels.titleShadow }
    static let searchWidth: CGFloat = 800 + 32  // V15 search box + 16 pt see-through margins
    static let searchTop: CGFloat = 150         // box top, pt below the screen top (0.7.0: never above the bottom of the bars)
    /// 0.7.0: sane theme heights (a broken skin can't eat the screen). true = changed.
    @discardableResult func setHeights(bar: CGFloat, title: CGFloat) -> Bool {
        let b = min(max(bar, 24), 96), t = min(max(title, 40), 260)
        guard b != barVisible || t != titleVisible else { return false }
        barVisible = b; titleVisible = t
        return true
    }
    /// 0.7.0: bar + title visibility changed (fade, Mission Control): App sends window.sw1.visible.
    var onVisibility: (() -> Void)?

    init() {
        cards.onShownChange = { [weak self] in self?.syncTitle() }     // 0.7.1 (before the SMOKE return: smoke checks it too)
        // 0.4.6: SW1_SMOKE = deterministic: no panel takes the keyboard (a key typed on that Mac can't Esc a panel) and no
        // outside-click close (a click in another app during the run closed the tab = false "did not close" on 0.4.5)
        if SMOKE { all.forEach { $0.panel.allowKey = false }; return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            let wasOpen = self.dropdowns.contains { $0.isOpen }
            self.dropdowns.forEach { $0.autoHide() }
            if wasOpen { self.onClosed?() }          // e.g. the bar's tab goes back to its closed look
        }
        // 0.7.0: title shadow room lets clicks through (updateTitleMouse). Global = pointer over other apps; local = over our
        // panels (WKWebView's always-on tracking area delivers mouseMoved to the non-key title panel too).
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in self?.updateTitleMouse(NSEvent.mouseLocation) }) { mouseMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .mouseExited], handler: { [weak self] ev in self?.updateTitleMouse(NSEvent.mouseLocation); return ev }) { mouseMonitors.append(l) }
    }
    private var mouseMonitors: [Any] = []

    /// The screen with the menu bar (screens[0]). Multi-screen bars = later.
    var screen: NSScreen { NSScreen.screens.first ?? NSScreen.main! }

    func placeBar() {
        guard barShown else { bar.hide(); title.hide(); return }
        let s = screen, top = s.visibleFrame.maxY      // just under the macOS menu bar (read at run time, never hard-coded)
        // V11 title bar right under the button bar; always on (full screen + split too), never shrinks.
        // V12: the bar is ordered IN FRONT of the title bar so the pull tab can hang 8 px over it (the bar page drops its
        // own shadow while the title bar shows, so the shadow room stays see-through).
        let tf = NSRect(x: s.frame.minX, y: top - barVisible - titleHeight, width: s.frame.width, height: titleHeight)
        if titleTucked { title.panel.setFrame(tf, display: false) } else { title.show(frame: tf, key: false) }   // 0.7.1: Cards keeps it away
        bar.show(frame: NSRect(x: s.frame.minX, y: top - barHeight, width: s.frame.width, height: barHeight), key: false)
        guard !titleTucked else { return }
        title.panel.acceptsMouseMovedEvents = true
        updateTitleMouse(NSEvent.mouseLocation)
    }
    /// 0.7.0: the title page has 60 pt of shadow room under the bar. Clicks there belong to the window under it, so the
    /// title panel lets the mouse through while the pointer is in that band (and always while the bars are faded down).
    func updateTitleMouse(_ pt: NSPoint) {
        let f = title.panel.frame
        let inShadow = pt.y >= f.minY && pt.y < f.minY + Panels.titleShadow && pt.x >= f.minX && pt.x <= f.maxX
        let want = !barsUp || inShadow
        if title.panel.ignoresMouseEvents != want { title.panel.ignoresMouseEvents = want }
    }

    /// 0.4.1: bars only while Ghostty (or Sw1tcher) is the front app. Down = faded out + click-through, but
    /// still ordered in: barReserve stays the same, so Ghostty windows never move while you're in another app.
    /// Open panels (Jump, tab, card, menu, hover) close when another app comes forward.
    private(set) var frontUp = true
    private(set) var missionControl = false          // 0.4.3: Mission Control / App Exposé open
    var barsUp: Bool { barsVisible(frontUp: frontUp, missionControl: missionControl) }
    private func closeOpenPanels() {
        let was = dropdowns.contains { $0.isOpen }
        dropdowns.forEach { $0.hide() }              // app switch / Mission Control: not a click, so no race stamp
        if was { onClosed?() }
    }
    func setFrontUp(_ up: Bool, reduceMotion: Bool) {
        if !up { closeOpenPanels() }   // every "another app came forward", also app → app while already down (Jump opened from Safari, then ⌘Tab)
        let before = barsUp; frontUp = up; fade(from: before, reduceMotion: reduceMotion)
    }
    func setMissionControl(_ on: Bool, reduceMotion: Bool) {
        if on { closeOpenPanels() }
        let before = barsUp; missionControl = on; fade(from: before, reduceMotion: reduceMotion)
    }
    private func fade(from before: Bool, reduceMotion: Bool) {
        let up = barsUp
        guard up != before else { return }
        let a: CGFloat = up ? 1 : 0
        bar.panel.ignoresMouseEvents = !up
        updateTitleMouse(NSEvent.mouseLocation)
        NSAnimationContext.runAnimationGroup { c in                   // plain fade, 100 ms; Reduce Motion = 0 s (still cancels a running fade)
            c.duration = reduceMotion ? 0 : 0.1; c.timingFunction = CAMediaTimingFunction(name: .linear)
            bar.panel.animator().alphaValue = a; title.panel.animator().alphaValue = a
        }
        onVisibility?()
    }

    /// Height both bars take from the top of the visible screen (work area for push-down, halves, snaps).
    /// 0.7.1: the title bar counts even while Cards tucks it away, so Ghostty never moves when Cards opens or closes.
    var barReserve: CGFloat { barShown && bar.isOpen ? barVisible + ((title.isOpen || titleTucked) ? titleVisible : 0) : 0 }

    /// 0.7.1: Cards / Agents use the whole screen under the top bar: the title bar hides while Cards is
    /// open and comes back with the window view (tab, Esc, a jump, a click outside). Nothing else moves.
    private(set) var titleTucked = false
    func syncTitle() {
        let want = barShown && cards.isOpen
        guard want != titleTucked else { return }
        titleTucked = want
        if want { title.hide() } else if barShown && bar.isOpen { placeBar() }
        onVisibility?()                               // title page: animations pause while it's away
    }
    /// 0.7.0: pt from the screen top to the bottom of the bars (menu bar + both visible bars; just the menu bar when hidden).
    var barsBottomFromTop: CGFloat { let s = screen; return (s.frame.maxY - s.visibleFrame.maxY) + barReserve }

    /// V15 search panel: Spotlight box, 800 wide, box top 150 pt below the screen top (page has an 8 pt top margin).
    func openJump(height: CGFloat = 520) {
        dropdowns.filter { $0 !== jump }.forEach { $0.hide() }
        let s = screen, w = Panels.searchWidth
        let h = jump.isOpen ? jump.panel.frame.height : height
        let top = s.frame.maxY - max(Panels.searchTop, barsBottomFromTop + 12) + 8      // 0.7.0: below the taller bars
        jump.show(frame: NSRect(x: s.frame.midX - w / 2, y: max(s.visibleFrame.minY, top - h), width: w, height: h), key: true)   // non-activating: Ghostty stays active
    }
    /// V15 Cards: the whole work area. 0.7.1: under the top bar only (the title bar tucks away while Cards is open).
    func openCards() {
        dropdowns.filter { $0 !== cards }.forEach { $0.hide() }
        let v = screen.visibleFrame
        let top = v.maxY - (barShown && bar.isOpen ? barVisible : 0)
        cards.show(frame: NSRect(x: v.minX, y: v.minY, width: v.width, height: max(200, top - v.minY)), key: true)
    }

    /// Card / menu under a point given in bar-page CSS px (x from the bar's left; y = bottom of the bar).
    func openUnder(_ p: WebPanel, barX: CGFloat, width: CGFloat, height: CGFloat = 420) {
        dropdowns.filter { $0 !== p }.forEach { $0.hide() }
        let s = screen
        let top = bar.isOpen ? bar.panel.frame.maxY - barVisible : s.visibleFrame.maxY
        var x = s.frame.minX + barX - width / 2
        x = min(max(s.frame.minX + 4, x), s.frame.maxX - width - 4)
        p.show(frame: NSRect(x: x, y: top - height, width: width, height: height), key: true)
    }
    /// Menu at a screen point (AppKit coordinates).
    func openAt(_ p: WebPanel, point: NSPoint, width: CGFloat, height: CGFloat = 300) {
        dropdowns.filter { $0 !== p }.forEach { $0.hide() }
        let s = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? screen
        let x = min(max(s.frame.minX + 4, point.x - 12), s.frame.maxX - width - 4)
        let y = max(s.visibleFrame.minY, point.y - height + 12)
        p.show(frame: NSRect(x: x, y: y, width: width, height: height), key: true)
    }

    /// Page asked for a height: keep the top edge where it is.
    func resize(_ p: WebPanel, h: CGFloat) {
        guard p !== bar, p !== title, p !== cards, p.isOpen else { return }
        var f = p.panel.frame
        let newH = min(max(80, h), screen.visibleFrame.height - 40)
        f.origin.y += f.height - newH; f.size.height = newH
        p.panel.setFrame(f, display: true)
    }
}
