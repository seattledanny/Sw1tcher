// App.swift — Sw1tcher Stage 1 app: wiring, Accessibility first run, ⌥Space, actions, sw1 menu, the v3 check.
// Build 1 (J.P., 11/30/26). Nothing leaves the Mac: no network calls anywhere in the app.
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

let VERSION = "0.7.15 (agent projects + clones)"
let SMOKE = ProcessInfo.processInfo.environment["SW1_SMOKE"] == "1"

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var store: Store!
    var model: Model!
    var focus: FocusTracker!
    let jumper = SpaceJumper()
    var panels: Panels!
    var hotRef: EventHotKeyRef?
    var theme = "gruvbox"
    var toast: [String: Any]?
    var jumping: [String: Any]?
    var optionHeld = false
    var pushPending = false
    var setupWin: NSWindow?
    let peek = Peek()
    let team = TeamPoll()                // optional extra: agent jobs (who is busy, on what), config.json "agents"
    var room: Room?
    var lastSnap: ([[String: Any]], [String], Int)?
    // 0.4.7 ⌥← / ⌥→ stepping (Front.swift has the rules)
    var stepRefs: [EventHotKeyRef] = []
    var stepFrozen: [String]?          // bar order frozen while stepping (nil = not stepping)
    var stepId: String?                // the window we stepped to
    var stepDir = 1                    // V15: arrow direction for the title bar tag
    var stepCommit: DispatchWorkItem?
    // 0.4.8 ⌥Q close, press twice (Front.swift has the rules)
    var closeArmed: String?
    var closeArmAt: Date?
    var closeArmText = ""
    var closeTimer: DispatchWorkItem?
    var closeMonitors: [Any] = []
    // V15 search (Search.swift / SearchSource.swift / Highlight.swift = search lane)
    var search: SearchIndex!
    var reveal: HitReveal!
    var searchLast: [String: Any]?     // {"q","n","of","at"}: bar shows "<q> · hit n of of" for 30 s
    var searchSeq = 0
    var searchQ = ""
    // 0.5.4 Closed tab (Closed.swift + Reopen.swift)
    var closed: ClosedIndex!
    let reopener = Reopener()
    var closedTab = false
    var closedSeq = 0
    var closedQ = ""
    // 0.6.0 ✕ close with wrap-up + Fresh start (WrapUp.swift); plain tmux windows: ✕ twice in 3 s
    let wrap = WrapUp()
    var plainArm: (id: String, at: Date)?
    var reopenNames: [String: (name: String?, icon: String?, until: Date)] = [:]   // sid → rename/icon to put back once it shows up
    // V15 split: window id → (its frame before, the viewer window + its frame before)
    var splits: [String: (ghost: CGRect, viewer: AXUIElement?, viewerWas: CGRect?)] = [:]
    // 0.7.0 skins (Theme.swift): the saved pick, Match Ghostty, previews from the sw1 menu + the Custom colors page
    var themes: ThemeStore!
    let studio = StudioWindow()                                   // 0.7.6 Skin Studio
    // 0.7.7 auto Fresh start: the front chat, 75%+ full and done with its turn → 10 s countdown → fresh start
    var afArm: (id: String, sid: String, at: Date)?
    var afSnooze: [String: Date] = [:]      // chat session → not before
    var afOff: Set<String> = []             // chat session → "keep going" (never auto for this chat)
    var afTimer: Timer?
    let AF_PCT = 75
    var skinId = DEFAULT_SKIN
    var matchGhostty = false
    var skinPreviewing = false               // ui/skin.html is showing unsaved colors on the bars
    var menuPreviewing = false               // the Skin submenu is showing a hovered skin
    var lastPreviewKey: String?
    var skinMenu: NSMenu?
    var previewRestore: DispatchWorkItem?
    var lastMenuPoint = NSPoint.zero
    var reservedFor: (CGFloat, CGFloat)?     // bar heights the push-down last ran for
    var screensAsleep = false

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.w("Sw1tcher \(VERSION) starting, macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        Log.w("panels: level bars \(Panels.barLevel.rawValue), pop-ups \(Panels.popLevel.rawValue), dock \(NSWindow.Level.dock.rawValue)")
        do {
            guard let url = Bundle.main.url(forResource: "schema", withExtension: "sql") else { throw NSError(domain: "sw1", code: 1, userInfo: [NSLocalizedDescriptionKey: "schema.sql missing from the app"]) }
            let sql = try String(contentsOf: url, encoding: .utf8)
            store = SMOKE ? try Store(dir: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw1smoke"), schemaSQL: sql)
                          : try Store(schemaSQL: sql)
        } catch {
            alert("Sw1tcher can't open its database", "\(error.localizedDescription)\n\n\(Store.defaultDir().path)"); NSApp.terminate(nil); return
        }
        theme = store.setting("ui.theme").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: .fragmentsAllowed) as? String } ?? "gruvbox"
        // 0.7.0 skins: bundled themes + ~/.config/sw1tcher/skins; unknown id → Dark Red
        themes = ThemeStore(bundleDir: Bundle.main.resourceURL?.appendingPathComponent("ui/themes"))
        skinId = (store.setting("ui.skin") ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if !isSlug(skinId) { skinId = DEFAULT_SKIN }
        matchGhostty = store.setting("ui.matchGhostty") == "true"
        Log.w("skins: \(themes.items.count) themes, pick '\(skinId)'\(themes.item(skinId) == nil ? " (not found: Dark Red)" : "")\(matchGhostty ? ", Match Ghostty on" : "")")
        jumper.privateAllowed = store.setting("jump.private") != "false"
        if !SMOKE { let gs = GhosttyScript(); gs.onNote = { [weak self] t in self?.say(t) }; gs.logPermission(); jumper.script = gs; reopener.script = gs }   // 0.4.4
        peek.sshTarget = Config.shared.remoteSSH            // optional extra: a second Mac over ssh (config.json "remote")
        store.dailyCare()
        model = Model(store: store)
        team.config = Config.shared; team.changed = { [weak self] in self?.push() }   // 0.7.10
        model.sshTarget = peek.sshTarget         // the same one ssh host polls the remote Mac's chats
        search = SearchIndex(sshTarget: peek.sshTarget)        // V15: open windows only, all local (+ the remote Mac, if set)
        reveal = HitReveal(sshTarget: peek.sshTarget)
        search.onUpdated = { [weak self] in self?.searchUpdated() }
        closed = ClosedIndex(sshTarget: peek.sshTarget)
        closed.names = { [weak self] in self?.store.chatNames() ?? [:] }
        closed.onUpdated = { [weak self] in self?.closedUpdated() }
        reopener.say = { [weak self] t in self?.say(t) }
        panels = Panels()
        panels.barShown = store.setting("bar.show") != "false"
        applyHeights(themePayload())                                   // 0.7.0: bar + title heights from the theme, before placing
        panels.onVisibility = { [weak self] in self?.sendVisible() }
        themes.onChange = { [weak self] skins, ghostty in
            guard let self else { return }
            if skins || (ghostty && self.matchGhostty) { self.applyTheme() }
        }
        themes.start()
        afTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.autoFreshTick() }
        studio.onMessage = { [weak self] m in
            guard let self else { return }
            if (m["a"] as? String) == "studioSave", let sk = m["skin"] as? [String: Any] { self.saveStudioSkin(sk) }
            else if (m["a"] as? String) == "studioClose" { self.studio.close() }
        }
        for p in [panels.bar, panels.title] {
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: p.panel, queue: .main) { [weak self] _ in self?.sendVisible() }
        }
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = true; self?.sendVisible() }
        wnc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.screensAsleep = false; self?.sendVisible() }
        updateStatusItem()      // V12: sw1 tab in the Mac menu bar (setting; always on while the bar is hidden: never locked out)
        for p in panels.all { p.onMessage = { [weak self] p, m in self?.handle(p, m) } }
        model.onChange = { [weak self] in self?.push() }
        model.summaries.onChange = { [weak self] in DispatchQueue.main.async { self?.push() } }   // 0.7.2
        model.onNote = { [weak self] t in self?.say(t) }
        // 0.5.2: the title bar never keeps the keyboard: losing key (a click in Ghostty, a crashed page) ends the edit
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panels.title.panel, queue: .main) { [weak self] _ in
            guard let self, self.panels.title.panel.allowKey else { return }
            self.titleEdit(false); self.panels.title.call("cancelEdit", [:])
        }
        panels.onClosed = { [weak self] in self?.push() }
        registerHotkey()
        installKeyMonitor()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.panels.placeBar(); self?.room?.barChanged() }

        if SMOKE { smoke(); return }
        if AXIsProcessTrusted() { start() } else { firstRun() }
    }

    func applicationWillTerminate(_ n: Notification) { reveal?.dismiss(sync: true) }   // never leave the fallback tmux style behind

    var smokeBad = 0
    /// One panel at a time: open it, then read what it drew while it's open.
    func smokeStep(_ n: Int) {
        let after = { (t: Double, f: @escaping () -> Void) in DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
        switch n {
        case 0: after(1.5) { self.openJump(query: ""); self.smokeStep(1) }
        case 1: after(1.0) { self.smokeCheck(self.panels.jump, next: 2) }
        case 2: after(0.3) { self.handle(self.panels.bar, ["a": "card", "id": "smoke-1", "x": 300]); self.smokeStep(3) }
        case 3: after(1.0) { self.smokeCheck(self.panels.card, next: 4) }
        case 4: after(0.3) { self.handle(self.panels.bar, ["a": "menu", "id": "smoke-1", "x": 300, "y": 30]); self.smokeStep(5) }
        case 5: after(1.0) { self.smokeCheck(self.panels.menu, next: 6) }
        case 6: smokeCheck(panels.bar, next: 7)
        case 7: smokeCheck(panels.title, next: 8)
        case 8: after(0.2) { self.panels.dropdowns.forEach { $0.hide() }; self.handle(self.panels.bar, ["a": "cards"]); self.smokeStep(9) }
        case 9 where !panels.cards.isOpen: smokeBad += 1; print("smoke: cards panel did not open"); smokeStep(99)
        case 9: after(1.0) { self.smokeCheck(self.panels.cards, next: 10) }
        case 10: after(0.2) { self.handle(self.panels.bar, ["a": "cards"]); if self.panels.cards.isOpen { self.smokeBad += 1; print("smoke: cards again did not close") }; self.smokeStep(11) }
        case 11: after(0.2) { self.openJump(query: ""); self.handle(self.panels.jump, ["a": "search", "q": "smoke", "seq": 1]); self.smokeStep(12) }
        case 12: after(0.8) { self.smokeCheck(self.panels.jump, next: 13) }
        // 0.5.4: Closed tab (the real scan of this Mac's transcripts, read-only), then the page shows its rows or "no closed chats"
        case 13: after(0.2) { self.panels.jump.call("sw1SmokeTab", [:]); self.handle(self.panels.jump, ["a": "closedTab", "on": true])
                    self.handle(self.panels.jump, ["a": "closedSearch", "q": "", "seq": 1]); self.smokeStep(14) }
        case 14: after(8.0) {
            self.handle(self.panels.jump, ["a": "closedSearch", "q": "", "seq": 2])
            let js = "JSON.stringify({tab: document.getElementById('tClosed').classList.contains('on'), rows: document.querySelectorAll('.crow').length, cnt: document.getElementById('cnt').textContent})"
            after(0.5) { self.panels.jump.web.evaluateJavaScript(js) { r, err in
                let got = (r as? String) ?? "nil"
                let n = self.closed.query("").chats
                let line = "smoke: closed tab js=\(got) index=\(n) state=\(self.closed.state)"
                print(line); Log.w(line)
                if err != nil || !got.contains("\"tab\":true") || (n > 0 && got.contains("\"rows\":0")) { self.smokeBad += 1 }
                self.smokeStep(99) } } }
        default:
            let verdict = smokeBad == 0 ? "PASS" : "FAIL (\(smokeBad))"
            print("smoke: " + verdict); Log.w("smoke: " + verdict); exit(smokeBad == 0 ? 0 : 1)
        }
    }
    func smokeCheck(_ p: WebPanel, next: Int) {
        let js = "JSON.stringify({n: document.body ? document.body.innerText.length : -1})"
        p.web.evaluateJavaScript(js) { r, err in
            let got: String = (r as? String) ?? "nil"
            let line: String = "smoke: " + p.name + ".html ready=" + String(p.ready) + " open=" + String(p.isOpen) + " js=" + got
            print(line); Log.w(line)
            if !p.ready || err != nil || got.contains("\"n\":0") || got == "nil" { self.smokeBad += 1 }
            self.smokeStep(next)
        }
    }

    /// SW1_SMOKE=1: no Accessibility needed. Loads every page, opens Jump + card + menu, checks each page said `ready`
    /// and got a snapshot, writes the result to the log + stdout, quits. Used as a build check.
    func smoke() {
        Log.w("smoke: start (AX trusted: \(AXIsProcessTrusted()))")
        start()
        let demo = Entry(id: "smoke-1", machine: model.machine, createdAt: nowMs())
        var e = demo; e.title = "smoke test window"; e.cleanTitle = e.title; e.lastFocused = nowMs() - 600_000; e.wid = 1; e.here = true
        model.entries[e.id] = e; model.keepOpen.insert(e.id)
        smokeStep(0)
    }

    func start() {
        setupWin?.close(); setupWin = nil
        started = true
        focus = FocusTracker(model: model)
        focus.start()
        panels.placeBar()
        reservedFor = (panels.barVisible, panels.titleVisible)
        // V11 push-down + sw1 full screen: work area = under the button bar + title bar (read from the panels)
        let r = Room(model: model, reserve: { [weak self] in self?.panels.barReserve ?? 0 }, screen: { [weak self] in self?.panels.screen ?? NSScreen.main! })
        r.onChange = { [weak self] in self?.push() }
        r.mainWindow = { [weak self] in                       // 0.7.1: the one-window host is snapped under the title bar
            guard let m = self?.model, let h = m.oneHost, let e = m.entries[h], e.state == "live" else { return nil }
            return e.wid }
        model.isFull = { [weak r] wid in r?.isFull(wid) ?? false }
        room = r; r.start()
        // 0.6.0 wrap-up wiring
        wrap.say = { [weak self] t in self?.say(t) }
        wrap.changed = { [weak self] in self?.push() }
        wrap.status = { [weak self] id in
            guard let self, let sid = self.wrap.jobs[id]?.sid else { return ("gone", false) }
            return self.model.chatStatus(id, sid: sid) }
        wrap.closed = { [weak self] id in self?.afterChatClosed(id) }
        model.wrapOf = { [weak self] id in self?.wrap.snapshot(id) ?? NSNull() }
        // ages tick + "you're still here" heat + safety-net rescan (titles change without events sometimes)
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !AXIsProcessTrusted() { if self.setupWin == nil && !SMOKE { Log.w("Accessibility switched off"); self.say("Sw1tcher lost Accessibility: switch it on again"); self.firstRun() }; return }
            self.focus.scan("tick")
            self.team.tick()                                         // 0.7.10 (polls every 15 s itself)
            self.closeDuplicateOneWindows()                          // 0.7.12
            self.applyReopenNames(); self.model.rememberChatNames()     // 0.5.4 (review: put names back BEFORE remembering)
            if let p = NSWorkspace.shared.frontmostApplication, p.bundleIdentifier == GHOSTTY_ID { self.focus.attach(p.processIdentifier); self.focus.readFocus(p.processIdentifier) }
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.model.keepCurrentHot(); self?.push() }
        // V15 search index: read terminal text ONLY while the search panel or Cards is open (every 3 s; opening reads at once).
        // Review decision: no background capture (less work over ssh, terminal text held in memory only while you search).
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.panels.jump.isOpen || self.panels.cards.isOpen { self.feedSearch(); self.search.refresh() }
            if self.panels.jump.isOpen && self.closedTab { self.closed.refresh() }       // 0.5.4 (20 s per Mac; closed text is kept)
        }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)    // review: a hung app can't freeze us for 6 s per AX read
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.store.dailyCare() }
        if !SMOKE { watchFrontApp(); watchMissionControl() }
        Log.w("started: \(model.ordered.count) live windows")
    }

    // MARK: 0.4.1 bars only while Ghostty is in front (rule: Front.swift barsUp)
    private var frontCheck: DispatchWorkItem?
    func watchFrontApp() {
        applyFront(NSWorkspace.shared.frontmostApplication, delay: 0)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            self?.applyFront(n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, delay: 0.05)
        }
    }
    /// Up = at once. Down = after 50 ms, re-checked against the real front app, so a hop between two Ghostty
    /// processes (or through Sw1tcher) never blinks the bars.
    func applyFront(_ app: NSRunningApplication?, delay: Double) {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let up = barsUp(frontBundle: app?.bundleIdentifier, frontPid: app?.processIdentifier, ownPid: me, ghosttyId: GHOSTTY_ID) else { return }
        frontCheck?.cancel(); frontCheck = nil
        let rm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if up || delay == 0 { setFront(up, rm); return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let f = NSWorkspace.shared.frontmostApplication
            if let now = barsUp(frontBundle: f?.bundleIdentifier, frontPid: f?.processIdentifier, ownPid: me, ghosttyId: GHOSTTY_ID) { self.setFront(now, rm) }
        }
        frontCheck = w; DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }
    // 0.4.3: Mission Control / App Exposé hides the bars (also hidden by AppKit via .transient); back when it ends,
    // only if Ghostty is still in front. Safety net: an app coming forward means Mission Control is over.
    let mcWatch = MissionControlWatch()
    private var mcSince: Date?
    func watchMissionControl() {
        mcWatch.onChange = { [weak self] on in self?.setMissionControl(on) }
        mcWatch.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            if let s = self?.mcSince, Date().timeIntervalSince(s) > 0.3 { self?.setMissionControl(false) }
        }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in   // never stuck hidden if the Dock skipped "exit"
            if let s = self?.mcSince, Date().timeIntervalSince(s) > 120 { self?.setMissionControl(false) }
        }
    }
    func setMissionControl(_ on: Bool) {
        guard on != panels.missionControl else { return }
        mcSince = on ? Date() : nil
        Log.w(on ? "bars: hide (mission control)" : "bars: show (mission control ended)" + (panels.frontUp ? "" : ", stays hidden: another app in front"))
        panels.setMissionControl(on, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        syncStepKeys()
    }
    private func setFront(_ up: Bool, _ rm: Bool) {
        if up != panels.frontUp { Log.w("bars: \(up ? "show (Ghostty in front)" : "hide (another app in front)")") }
        panels.setFrontUp(up, reduceMotion: rm)
        syncStepKeys()
    }

    // MARK: first run (Accessibility), "Step X of N"
    func firstRun() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 230), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Sw1tcher setup"; w.center(); w.level = .floating
        let t = NSTextField(wrappingLabelWithString: """
        Step 1 of 2: let Sw1tcher see your Ghostty windows.

        Click "Open Settings", then switch Sw1tcher ON in Privacy & Security › Accessibility. \
        This window moves on by itself once it's on. Sw1tcher only reads and moves Ghostty windows, and nothing leaves this Mac.
        """)
        t.font = .systemFont(ofSize: 15); t.frame = NSRect(x: 24, y: 70, width: 472, height: 140)
        let b = NSButton(title: "Open Settings", target: self, action: #selector(askTrust)); b.frame = NSRect(x: 24, y: 20, width: 160, height: 32); b.bezelStyle = .rounded
        let q = NSButton(title: "Quit", target: NSApp, action: #selector(NSApplication.terminate(_:))); q.frame = NSRect(x: 400, y: 20, width: 96, height: 32); q.bezelStyle = .rounded
        w.contentView?.addSubview(t); w.contentView?.addSubview(b); w.contentView?.addSubview(q)
        setupWin = w
        NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] tm in
            if AXIsProcessTrusted() { tm.invalidate(); Log.w("Accessibility granted"); self?.firstRunDone() }
        }
    }
    @objc func askTrust() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    var started = false
    func firstRunDone() {
        if started { setupWin?.close(); setupWin = nil; return }
        start()
        alert("Step 2 of 2: done", "Sw1tcher is on. Your Ghostty windows show in the bar under the menu bar, hottest on the left.\nPress ⌥ Space any time to jump.")
    }

    // MARK: ⌥Space (Carbon hot key: no extra permission)
    func registerHotkey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, ev, ud in
            let me = Unmanaged<App>.fromOpaque(ud!).takeUnretainedValue()
            var hk = EventHotKeyID()
            let got = GetEventParameter(ev, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let which = got == noErr ? hk.id : 1
            DispatchQueue.main.async { me.hotKey(which) }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let st = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), EventHotKeyID(signature: OSType(0x5357_3152), id: 1), GetApplicationEventTarget(), 0, &hotRef)
        Log.w("hotkey ⌥Space: \(st == noErr ? "ok" : "error \(st)")")
        if st != noErr { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.say(st == OSStatus(eventHotKeyExistsErr) ? "⌥ Space is taken by another app" : "⌥ Space couldn't be set up") } }
        syncStepKeys()
        // ⌥ let go anywhere (we just made Ghostty the front app, so the local monitor doesn't see it) = commit
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] ev in
            if !ev.modifierFlags.contains(.option) { self?.endStep("option up") }
        }
    }
    func hotKey(_ id: UInt32) {
        switch id {
        case 4: closeKeyPressed()
        case 2: disarmClose("other key"); step(-1)
        case 3: disarmClose("other key"); step(1)
        default: disarmClose("other key"); toggleJump()
        }
    }

    // MARK: 0.4.7 ⌥← / ⌥→ step through the bar blocks
    /// Register the ⌥ arrows only while the bar is up: other apps keep ⌥ arrows (word-jump); Ghostty doesn't get
    /// them while we have them (a Carbon hot key swallows the key).
    func syncStepKeys() {
        let want = !SMOKE && started && panels != nil && stepKeysWanted(barShown: panels.barShown, barsUp: panels.barsUp)
        if want == !stepRefs.isEmpty { return }
        if want {
            for (key, id) in [(kVK_LeftArrow, UInt32(2)), (kVK_RightArrow, UInt32(3)), (kVK_ANSI_Q, UInt32(4))] {   // 0.4.8: + ⌥Q
                var r: EventHotKeyRef?
                let st = RegisterEventHotKey(UInt32(key), UInt32(optionKey), EventHotKeyID(signature: OSType(0x5357_3152), id: id), GetApplicationEventTarget(), 0, &r)
                if st == noErr, let r { stepRefs.append(r) } else { Log.w("hotkey ⌥\(id == 2 ? "←" : id == 3 ? "→" : "Q"): error \(st)") }
            }
            Log.w("hotkey ⌥←/⌥→/⌥Q: on (\(stepRefs.count)/3)")
        } else {
            stepRefs.forEach { UnregisterEventHotKey($0) }; stepRefs = []
            endStep("bars down"); disarmClose("bars down")
            Log.w("hotkey ⌥←/⌥→/⌥Q: off (bars down)")
        }
    }
    func step(_ dir: Int) {
        guard model != nil, panels.barsUp else { return }
        if stepFrozen == nil { stepFrozen = model.snapshotEntries().1 }      // V15: freeze the hot order (pins first)
        let order = frozenOrder(stepFrozen!, live: model.snapshotEntries().1)
        stepFrozen = order
        guard let to = stepTarget(order: order, from: stepId ?? model.current, dir: dir) else { endStep("no blocks"); return }
        stepId = to; stepDir = dir < 0 ? -1 : 1
        panels.dropdowns.forEach { $0.hide() }
        stepCommit?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.endStep("1.5 s idle") }
        stepCommit = w; DispatchQueue.main.asyncAfter(deadline: .now() + STEP_COMMIT_S, execute: w)
        Log.w("step \(dir < 0 ? "←" : "→") \(to.prefix(8))")
        pushNow()                           // title bar tag moves now, before the jump finishes
        jump(to)                            // same path as a click
    }
    // MARK: 0.4.8 ⌥Q = close the front Ghostty window (whole window), press twice
    func closeKeyPressed() {
        guard model != nil, panels.barsUp else { return }
        let ago = closeArmAt.map { Date().timeIntervalSince($0) } ?? -1
        switch closeKey(armed: closeArmed, armedAgo: ago, current: model.current) {
        case .none: return
        case .arm(let id):
            guard let e = model.entries[id], e.state == "live" else { return }
            disarmClose(nil)
            let row = model.snapshotEntries().0.first { ($0["id"] as? String) == id }
            closeArmText = closeToast(name: row?["title"] as? String ?? e.title, machine: row?["machine"] as? String ?? e.machine,
                                      tmux: row?["tmux"] as? Bool ?? false, chat: row?["chat"] as? Bool ?? false)
            closeArmed = id; closeArmAt = Date()
            let w = DispatchWorkItem { [weak self] in self?.disarmClose("1.5 s") }
            closeTimer = w; DispatchQueue.main.asyncAfter(deadline: .now() + CLOSE_ARM_S, execute: w)
            // any other key or click cancels (the 2nd ⌥Q is a hot key: it never reaches these)
            let kinds: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            func other(_ ev: NSEvent) -> Bool { !(ev.type == .keyDown && ev.keyCode == UInt16(kVK_ANSI_Q) && ev.modifierFlags.contains(.option)) }
            if let g = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] ev in if other(ev) { self?.disarmClose("other key/click") } }) { closeMonitors.append(g) }
            if let l = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] ev in if other(ev) { self?.disarmClose("other key/click") }; return ev }) { closeMonitors.append(l) }
            Log.w("close armed \(id.prefix(8)): \(closeArmText)")
            pushNow()
        case .fire(let id):
            disarmClose(nil)
            Log.w("close \(id.prefix(8)) (⌥Q twice)")
            panels.dropdowns.forEach { $0.hide() }
            // 0.6.0: a chat (in tmux) = the same wrap-up as ✕; a one-window tmux window = that tmux window only
            if model.entries[id]?.chatSession != nil, model.chatPane(id) != nil { closeChat(id, from: "⌥Q"); return }
            if model.oneWindowOf(id) != nil { closeChat(id, from: "⌥Q", armed: true); return }
            closeWindow(id) { [weak self] el in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    guard let self, let model = self.model else { return }
                    // still there = Ghostty asked "close?" (or refused): leave focus on it
                    if axAttr(el, kAXRoleAttribute) != nil { Log.w("close \(id.prefix(8)): window still open, focus stays"); return }
                    model.scan(reason: "post-close")        // fresh list: the closed window (and its tabs) gone
                    let shown = model.entries.values.filter { isShown($0) }      // never an archived (hidden) one
                    let seen = shown.filter { model.axEls[$0.id] != nil }         // real windows first (saved tabs keep a 3-scan grace)
                    let live = (seen.isEmpty ? shown : seen).map { (id: $0.id, lastFocused: $0.lastFocused) }
                    if let next = nextHottest(live, closed: id) { Log.w("close: next hottest \(next.prefix(8))"); self.jump(next) }
                }
            }
        }
    }
    func disarmClose(_ why: String?) {
        guard closeArmed != nil || !closeMonitors.isEmpty else { return }
        closeTimer?.cancel(); closeTimer = nil
        closeMonitors.forEach { NSEvent.removeMonitor($0) }; closeMonitors = []
        let was = closeArmed; closeArmed = nil; closeArmAt = nil
        if let why, let was { Log.w("close disarmed \(was.prefix(8)) (\(why))") }
        push()
    }
    func endStep(_ why: String) {
        guard stepFrozen != nil else { return }
        stepCommit?.cancel(); stepCommit = nil
        stepFrozen = nil; stepId = nil
        Log.w("step commit (\(why))")
        push()
    }

    /// ⌥1-9 only while one of our panels has the keyboard (Decision 5, pick C). ⌥ held → number badges.
    func installKeyMonitor() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] ev in
            guard let self else { return ev }
            if ev.type == .flagsChanged {
                let held = ev.modifierFlags.contains(.option)
                if !held { self.endStep("option up") }
                if held != self.optionHeld { self.optionHeld = held; self.push() }
                return ev
            }
            if ev.modifierFlags.contains(.option), !ev.modifierFlags.contains(.command),
               let c = ev.charactersIgnoringModifiers, let n = Int(c), (1...9).contains(n) {
                self.digit(n); return nil
            }
            return ev
        }
    }

    func toggleJump() {
        guard model != nil, AXIsProcessTrusted() else { return }
        // 0.5.1: 2nd ⌥Space closes. No race guard here: a hotkey can't be the click that closed the panel.
        if panels.jump.isOpen { panels.jump.hide(); Log.w("toggle search: close (⌥Space)"); push(); return }
        // V15: ⌥Space within 30 s of a search jump = the same query, next hit selected
        if let sl = searchLast, let at = sl["at"] as? Int64, nowMs() - at <= 30_000, let q = sl["q"] as? String, let n = sl["n"] as? Int, let of = sl["of"] as? Int, of > 0 {
            openJump(query: q, sel: n % of + 1); return
        }
        openJump(query: "")
    }
    /// 0.5.1: Search button on the thin bar: click = open, click again = close (with the self-close race guard).
    /// No AX check on purpose: same as the old "openSearch" path (the bar only shows when the app is running fully).
    func toggleSearchButton() {
        guard model != nil else { return }
        switch panelToggle(isOpen: panels.jump.isOpen, autoClosedAgoMs: panels.jump.autoClosedAgoMs) {
        case .close: panels.jump.hide(); Log.w("toggle search: close (button)"); push()
        case .stay: Log.w("toggle search: stay closed (it just closed itself)"); push()
        case .open: openJump(query: "")
        }
    }
    func openJump(query: String, sel: Int? = nil) {
        panels.jump.openedAt = nowMs(); panels.jump.arg = ["query": query, "sel": sel ?? NSNull()]
        searchQ = query
        feedSearch(); search.refresh()
        closed.refresh()                      // 0.5.4: so the Closed tab is ready (only new closed chats travel)
        panels.openJump(); pushNow()
    }

    // MARK: V15 search (index + reveal = search lane files)
    /// The OPEN windows → the index (closed chats are never searched).
    func feedSearch() {
        guard let model else { return }
        let (es, _, _) = lastSnap ?? model.snapshotEntries()
        var wins: [SearchWin] = []
        for row in es {
            guard let id = row["id"] as? String, let e = model.entries[id], e.state == "live" else { continue }
            let ti = model.tmuxOf[id], tt = parseTmuxTitle(e.title)
            let host = ti?.host ?? model.hostOf[id] ?? tt?.host
            wins.append(SearchWin(id: id, name: row["title"] as? String ?? e.title, session: ti?.session ?? tt?.session, host: host,
                                  local: host.map { model.isLocal($0) } ?? true, chats: model.searchChats(id), changedAt: e.lastActivity))
        }
        search.setWindows(wins)
    }
    func runSearch(_ q: String, seq: Int) {
        guard model != nil else { return }
        searchQ = q; searchSeq = max(searchSeq, seq)
        if q.isEmpty { return }
        let order = lastSnap?.1 ?? model.snapshotEntries().1
        let r = search.query(q, order: order)
        panels.jump.call("results", r.json(seq: seq, q: q))
    }
    /// A refresh landed: re-run the open query (same seq: the page keeps it) and feed Cards.
    func searchUpdated() {
        if panels.jump.isOpen && !searchQ.isEmpty { runSearch(searchQ, seq: searchSeq) }
        if panels.cards.isOpen { pushNow(only: panels.cards) }
    }
    func searchJump(_ m: [String: Any]) {
        let id = m["id"] as? String ?? "", k = m["k"] as? String ?? "name", t = m["t"] as? String ?? "", q = m["q"] as? String ?? ""
        let line = (m["line"] as? NSNumber)?.intValue ?? 0, pane = m["pane"] as? String ?? ""
        let n = (m["n"] as? NSNumber)?.intValue ?? 1, of = (m["of"] as? NSNumber)?.intValue ?? 1
        panels.dropdowns.forEach { $0.hide() }
        Log.w("search jump \(id.prefix(8)) \(k) line \(line) (hit \(n) of \(of))")
        jump(id) { [weak self] in
            guard let self else { return }
            self.searchLast = ["q": q, "n": n, "of": of, "at": nowMs()]      // only after the jump worked
            switch k {
            case "chat": self.openChatHit(id, text: t, q: q)
            case "line":
                guard let ti = self.model.tmuxOf[id] else { self.openChatHit(id, text: t, q: q); return }
                let ns = t as NSString, r = ns.range(of: q, options: .caseInsensitive)
                let hit = SearchHit(id: id, k: k, t: t, ms: r.location == NSNotFound ? 0 : r.location, ml: r.location == NSNotFound ? 0 : r.length,
                                    line: line, of: (m["hist"] as? NSNumber)?.intValue ?? 0, pane: pane, at: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {      // let the window land first (frame for the overlay)
                    self.reveal.reveal(hit: hit, q: q, host: ti.host, local: self.model.isLocal(ti.host), session: ti.session,
                                       window: self.model.axEl(id), theme: self.theme) { [weak self] res in
                        switch res {
                        case let .shown(row, how): Log.w("search reveal: row \(row) via \(how)")
                        case .notFound: Log.w("search reveal: line rolled out of the scrollback → card"); self?.openChatHit(id, text: t, q: q)
                        case let .failed(why): Log.w("search reveal failed: \(why)"); self?.say("Couldn't scroll to that line")
                        }
                    }
                }
            default: break
            }
        }
        push()
    }
    // MARK: 0.5.4 Closed tab
    func runClosed(_ q: String, seq: Int) {
        closedQ = q; closedSeq = max(closedSeq, seq)
        let r = closed.query(q)
        let rem = closed.state[Config.remote], loc = closed.state[Config.local]
        panels.jump.call("closedResults", ["seq": seq, "q": q, "total": r.total, "chats": r.chats, "hits": r.hits.map { $0.json() },
                                           "state": [Config.local: loc ?? "loading", Config.remote: peek.sshTarget == nil ? "none" : (rem ?? "loading")],
                                           "days": CLOSED_DAYS] as [String: Any])
    }
    func closedUpdated() { if panels.jump.isOpen && closedTab { runClosed(closedQ, seq: closedSeq) } }

    /// Enter on a closed chat: reopen it on its Mac, then highlight the hit line once claude has drawn it.
    func reopenClosed(_ m: [String: Any]) {
        let cid = m["cid"] as? String ?? "", t = m["t"] as? String ?? "", q = m["q"] as? String ?? ""
        guard let c = closed.chat(cid) else { say("That chat isn't in the closed list any more"); return }
        panels.dropdowns.forEach { $0.hide() }
        // review: it may be open again already (the list can be 20 s old): jump there, never a 2nd claude on one transcript
        if let id = model.entryForChat(c.sid) { Log.w("reopen: \(c.sid.prefix(8)) is open in \(id.prefix(8)), jumping"); closed.forget(cid); jump(id); return }
        closed.forget(cid)            // off the list now (a 2nd Enter can't resume it twice); a failed reopen comes back on the next scan
        let nm = closedRename(c, store.chatNames())
        let name = closedName(rename: nm?.name, tname: c.tname, first: c.first)
        Log.w("reopen \(c.mac) \(c.sid.prefix(8)) '\(name)'")
        reopenNames[c.sid] = ((nm?.name).flatMap { $0.isEmpty ? nil : $0 }, nm?.icon, Date().addingTimeInterval(90))
        let after: (String?, String?) -> Void = { [weak self] pane, ssh in
            guard let self, let pane else { self?.closed.refresh(force: true); return }
            if t.isEmpty || q.isEmpty { return }
            self.reopener.findLine(pane: pane, ssh: ssh, target: t, q: q) { [weak self] hit in
                guard let self else { return }
                guard let hit else { Log.w("reopen: hit line not on screen"); self.say("Reopened · that line is further back (claude shows recent messages)"); return }
                let host = ssh.map { String($0.split(separator: "@").last ?? Substring($0)) }      // matches remote.ssh in sshHostFor
                self.reveal.reveal(hit: hit, q: q, host: host, local: ssh == nil, session: "", window: nil, theme: self.theme) { res in
                    switch res {
                    case let .shown(row, how): Log.w("reopen reveal: row \(row) via \(how)")
                    case .notFound: self.say("Reopened · that line is further back")
                    case let .failed(why): Log.w("reopen reveal failed: \(why)")
                    }
                }
            }
        }
        if c.local && model.oneHost != nil {             // 0.6.0: one window = a new tmux window in it, not a new Ghostty tab
            reopener.one(c, name: name, session: model.oneSession) { [weak self] r in
                guard let self, let r else { after(nil, nil); return }
                self.model.refreshChatsAsync()
                func land(_ n: Int) {
                    if let id = self.model.oneWin.first(where: { $0.value == r.win })?.key { self.jump(id) { after(r.pane, nil) }; return }
                    if n > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.model.refreshChatsAsync(); land(n - 1) } } else { after(r.pane, nil) }
                }
                land(8)
            }
            return
        }
        if c.local {
            reopener.local(c, name: name) { pane in after(pane, nil) }
            return
        }
        guard let ssh = peek.sshTarget, !ssh.isEmpty else { say("No ssh to the other Mac (config.json remote.ssh)"); return }
        // the remote tmux session a live remote window shows (the configured session first), else the configured session
        let remoteWins = model.entries.values.filter { $0.state == "live" }.compactMap { e -> (String, String)? in
            guard let ti = model.tmuxOf[e.id], !model.isLocal(ti.host) else { return nil }; return (e.id, ti.session) }
        let sortedWins = remoteWins.sorted { ($0.1, $0.0) < ($1.1, $1.0) }          // review: never dictionary order
        let pick = sortedWins.first { $0.1 == Config.shared.session } ?? sortedWins.first
        let session = pick?.1 ?? Config.shared.session
        reopener.remote(c, name: name, session: session, ssh: ssh) { [weak self] pane in
            guard let self else { return }
            if pane != nil, let id = pick?.0 { self.jump(id) { after(pane, ssh) } }
            else { if pane != nil { self.say("Reopened on \(Config.shared.remoteName) in tmux '\(session)'") }; after(pane, ssh) }
        }
    }
    /// A reopened chat shows up as a live window: put its Sw1tcher name + icon back (only if the window has none).
    func applyReopenNames() {
        let now = Date()
        for (sid, v) in reopenNames {
            if now > v.until { reopenNames[sid] = nil; continue }
            guard let id = model.entryForChat(sid), let e = model.entries[id] else { continue }
            reopenNames[sid] = nil
            if let n = v.name, e.userName?.isEmpty ?? true { model.rename(id, n) }
            if let i = v.icon, e.icon == nil { model.setIcon(id, i) }
            Log.w("reopen: \(sid.prefix(8)) is window \(id.prefix(8)) again")
        }
    }

    /// Older than the scrollback: can't scroll there → the window card shows the line with 2 lines around it.
    func openChatHit(_ id: String, text: String, q: String) {
        let ns = text as NSString, r = ns.range(of: q, options: .caseInsensitive)
        let ctx = search.chatContext(id: id, text: text)
        panels.card.openedAt = nowMs()
        panels.card.arg = ["id": id, "from": "search", "rename": false,
                           "chatHit": ["t": text, "ms": r.location == NSNotFound ? 0 : r.location, "ml": r.location == NSNotFound ? 0 : r.length,
                                       "before": ctx?.before ?? [], "after": ctx?.after ?? [], "note": "older than the scrollback · from the chat history"] as [String: Any]]
        panels.openUnder(panels.card, barX: panels.screen.frame.width / 2, width: 532)
        pushNow()
    }

    // MARK: V15 Cards (chats only)
    func toggleCards(filter: String?) {
        guard model != nil else { return }
        if panels.cards.isOpen {
            let cur = panels.cards.arg?["filter"] as? String ?? "all"
            if let f = filter, f != cur { panels.cards.arg = ["filter": f, "mac": "both"]; panels.cards.openedAt = nowMs(); pushNow(); return }   // other filter = switch, not close
            panels.cards.hide(); Log.w("toggle cards: close"); push(); return
        }
        if panelToggle(isOpen: false, autoClosedAgoMs: panels.cards.autoClosedAgoMs) == .stay { Log.w("toggle cards: stay closed (it just closed itself)"); push(); return }
        panels.cards.openedAt = nowMs(); panels.cards.arg = ["filter": filter ?? "all", "mac": "both"]
        feedSearch(); search.refresh()
        panels.openCards(); pushNow()
    }

    // MARK: V15 Split: front Ghostty window left, the front Chrome window right (the page it sent); again = back as they were
    func toggleSplit() {
        guard let model else { return }
        for k in splits.keys where model.entries[k]?.state != "live" { splits[k] = nil }     // review: windows that closed
        guard let id = model.current, let el = model.axEl(id) else { say("Split: no Ghostty window in front"); return }
        if let was = splits.removeValue(forKey: id) {
            axPlace(el, axRect: was.ghost)
            if let v = was.viewer, let vf = was.viewerWas {
                if axFrame(v) != nil { axPlace(v, axRect: vf) } else { say("Split off: the Chrome window is gone, left it") }
            }
            Log.w("split off \(id.prefix(8))"); push(); return
        }
        guard let gf = axFrame(el) else { say("Split: couldn't read the window"); return }
        let viewer = frontChromeWindow()
        let s = panels.screen, v = room?.workArea(for: s) ?? s.visibleFrame
        let primaryH = NSScreen.screens.first?.frame.height ?? s.frame.height       // AX flips against the PRIMARY screen
        let g: CGFloat = 10, w = floor((v.width - 3 * g) / 2), h = v.height - 2 * g, top = primaryH - v.maxY + g
        splits[id] = (gf, viewer, viewer.flatMap { axFrame($0) })
        axPlace(el, axRect: CGRect(x: v.minX + g, y: top, width: viewer == nil ? v.width - 2 * g : w, height: h))
        if let viewer { axPlace(viewer, axRect: CGRect(x: v.minX + 2 * g + w, y: top, width: w, height: h)) }
        else { say("Split: no Chrome window open for the right side") }
        Log.w("split on \(id.prefix(8)) viewer \(viewer == nil ? "none" : "chrome")"); push()
    }
    private func frontChromeWindow() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first else { return nil }
        let a = AXUIElementCreateApplication(app.processIdentifier)
        if let w = axAttr(a, kAXMainWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() { return (w as! AXUIElement) }
        return (axAttr(a, kAXWindowsAttribute) as? [AXUIElement])?.first
    }
    private func axPlace(_ el: AXUIElement, axRect r: CGRect) { axSetPos(el, r.origin); axSetSize(el, r.size); axSetPos(el, r.origin) }   // pos → size → pos (gate)

    // MARK: snapshots (BRIDGE.md)
    func push() {
        if pushPending { return }
        pushPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.pushNow() }
    }
    func pushNow(only: WebPanel? = nil) {
        if only == nil { pushPending = false }
        guard let model else { return }
        if only == nil || lastSnap == nil { lastSnap = model.snapshotEntries() }
        let (es, liveOrder, needsN) = lastSnap!
        let order = stepFrozen.map { frozenOrder($0, live: liveOrder) } ?? liveOrder      // 0.4.7: frozen while stepping
        let anyDropdown = panels.dropdowns.contains { $0.isOpen }
        // V15 title bar: while stepping it shows the window we stepped to (the jump may still be on its way)
        panels.title.arg = ["id": (stepFrozen != nil ? stepId : nil) ?? model.current ?? NSNull()]
        if !anyDropdown { optionHeld = false }      // ⌥ let go while another app had the keys
        let stepTag: Any = { () -> Any in
            guard stepFrozen != nil, let sid = stepId, let i = order.firstIndex(of: sid) else { return NSNull() }
            return ["dir": stepDir, "n": i + 1, "of": order.count] as [String: Any]
        }()
        if let sl = searchLast, let at = sl["at"] as? Int64, nowMs() - at > 30_000 { searchLast = nil }
        if skinPreviewing && !panels.skin.isOpen { skinPreviewing = false; sendTheme() }     // 0.7.0: skin page closed unsaved
        let openDrop: Any = panels.cards.isOpen ? "cards" as Any : panels.jump.isOpen ? "search" as Any : NSNull() as Any
        for p in panels.all where p.ready && (p === panels.bar || p.isOpen) && (only == nil || p === only) {
            var s: [String: Any] = ["v": 1, "now": nowMs(), "theme": theme, "reduceMotion": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                    "panel": p.name, "openedAt": p.openedAt, "arg": p.arg ?? NSNull(),
                                    "digits": p === panels.jump || (optionHeld && anyDropdown),
                                    "entries": es, "order": order, "needsCount": needsN, "hotkey": "⌥ Space", "version": VERSION,
                                    "toast": toast ?? NSNull(), "jumping": jumping ?? NSNull(), "skin": effectiveSkin, "team": team.jobs, "people": team.people, "features": Config.shared.features, "autoFresh": afArm.map { ["id": $0.id, "at": Int64($0.at.timeIntervalSince1970 * 1000)] as [String: Any] } ?? NSNull()]
            if p === panels.bar {
                s["digits"] = false
                s["split"] = model.current.map { splits[$0] != nil } ?? false
                s["searchLast"] = searchLast ?? NSNull()
                s["open"] = openDrop                                   // 0.7.0: which dropdown the segmented tabs light up
                s["cardsFilter"] = panels.cards.isOpen ? (panels.cards.arg?["filter"] ?? NSNull()) : NSNull()
            }
            if p === panels.title {
                s["step"] = stepTag
                s["closeArm"] = closeArmed.map { ["id": $0, "text": closeArmText] as [String: Any] } ?? NSNull()
            }
            if p === panels.cards {
                var lines: [String: Any] = [:]
                for e in es where (e["chat"] as? Bool) == true { if let id = e["id"] as? String { lines[id] = search.lastLines(id: id, n: 3) } }
                s["lines"] = lines
            }
            p.send(s)
        }
    }
    func say(_ text: String) { toast = ["text": text, "at": nowMs()]; push() }

    // MARK: page → app
    func handle(_ p: WebPanel, _ m: [String: Any]) {
        let a = m["a"] as? String ?? "", id = m["id"] as? String ?? ""
        func num(_ k: String) -> CGFloat? { (m[k] as? NSNumber).map { CGFloat($0.doubleValue) } }
        switch a {
        case "ready":
            p.call("theme", themePayload())     // 0.7.0 bar/title/skin; 0.7.3 every panel (cards, search, menus)
            if p === panels.bar || p === panels.title { sendVisible() }
            push()
        case "crashed": say("A Sw1tcher panel restarted")
        case "resize": if let h = num("h") { panels.resize(p, h: h) }      // whole page height incl. shadow margins (ui/NOTES.md)
        case "error": Log.w("page \(p.name) error: \(String(describing: m["msg"] ?? "").prefix(200))")
        case "jump": panels.dropdowns.forEach { $0.hide() }; jump(id)
        case "digit": if let n = m["n"] as? Int { digit(n) }
        case "card":
            panels.card.openedAt = nowMs(); panels.card.arg = ["id": id, "from": p.name, "rename": (m["rename"] as? Bool) ?? false, "icon": (m["icon"] as? Bool) ?? false]
            if p === panels.title { titleEdit(false) }
            let x = num("x") ?? (p === panels.bar ? panels.screen.frame.width / 2 : p.panel.frame.midX - panels.screen.frame.minX)
            if p === panels.bar { panels.openUnder(panels.card, barX: x, width: 532) }
            else if p === panels.cards || p === panels.jump || p === panels.title, let cx = num("x"), let cy = num("y") { let f = p.panel.frame; panels.openAt(panels.card, point: NSPoint(x: f.minX + cx, y: f.maxY - cy), width: 532, height: 460) }
            else { panels.openAt(panels.card, point: NSPoint(x: p.panel.frame.maxX - 40, y: p.panel.frame.maxY - 20), width: 532, height: 460) }
            push()
        case "menu":
            panels.menu.openedAt = nowMs(); panels.menu.arg = ["id": id, "from": p.name]
            let f = p.panel.frame, x = num("x") ?? 0, y = num("y") ?? 0
            panels.openAt(panels.menu, point: NSPoint(x: f.minX + x, y: f.maxY - y), width: 332, height: 320)
            push()
        case "pin": model.pin(id, true)
        case "unpin": model.pin(id, false)
        case "pinMove": model.pin(id, true, at: m["to"] as? Int)
        case "shrink": model.shrink(id, true)
        case "unshrink": model.shrink(id, false)
        case "rename": model.rename(id, m["value"] as? String ?? ""); if p === panels.title { titleEdit(false) }
        case "openBoard":                                                    // optional extra: the board page from config.json (only that page)
            if let url = Config.shared.boardURL { panels.dropdowns.forEach { $0.hide() }; NSWorkspace.shared.open(url) }
        case "aboutEdit":                                                    // 0.7.2: the user's own about (empty = automatic again)
            if let s = model.entries[id]?.chatSession { model.summaries.setUser(s, m["value"] as? String ?? "") }
            if p === panels.title { titleEdit(false) }
        case "icon": model.setIcon(id, m["value"] as? String)               // 0.5.2: "emoji:🎵" | "sticker:<id>" | null = none
        case "titleEdit": if p === panels.title { titleEdit((m["on"] as? Bool) ?? false) }
        case "close":                                                      // card / Jump "Close" (the page already asked "Sure?")
            panels.dropdowns.forEach { $0.hide() }
            if (model.entries[id]?.chatSession != nil && model.chatPane(id) != nil) || model.oneWindowOf(id) != nil { closeChat(id, from: "card", armed: true) } else { closeWindow(id) }
        case "closeChat": closeChat(id, from: "✕")                          // 0.6.0: 1st = wrap-up, again = close now
        case "fresh": freshStart(id)
        case "afNow": afArm = nil; freshStart(id); push()
        case "afSnooze": if let sid = model.entries[id]?.chatSession { afSnooze[sid] = Date().addingTimeInterval(600) }; afArm = nil; Log.w("auto fresh: +10 min"); say("Fresh start pushed 10 minutes"); push()
        case "afCancel": if let sid = model.entries[id]?.chatSession { afOff.insert(sid) }; afArm = nil; Log.w("auto fresh: keep going"); say("OK, no auto fresh start for this chat"); push()
        case "left", "right": panels.dropdowns.forEach { $0.hide() }; half(id, left: a == "left")
        case "openJump": openJump(query: m["query"] as? String ?? "")
        case "openSearch": toggleSearchButton()                                    // 0.5.1: the bar's Search button = toggle
        case "sw1":                                                               // V15: native sw1 menu under the bar's sw1 button
            let f = p.panel.frame
            showSettingsMenu(at: NSPoint(x: f.minX + (num("x") ?? 8), y: f.maxY - panels.barVisible))
        case "cards": toggleCards(filter: m["filter"] as? String)               // filter all|needs|working|done|agents: the page owns it
        case "newChat": newChat()                                              // 0.7.3 "+ new chat"
        case "window": backToWindow()                                            // 0.7.0 "▭ window" tab
        case "saveSkin": saveSkin(m)                                             // 0.7.0 ui/skin.html
        case "skinPreview": skinPreview(m)
        case "skinCancel": skinPreviewing = false; panels.skin.hide(); sendTheme(); push()
        case "split": toggleSplit()
        case "search": runSearch(m["q"] as? String ?? "", seq: (m["seq"] as? NSNumber)?.intValue ?? 0)
        case "searchJump": searchJump(m)
        case "closedTab": closedTab = (m["on"] as? Bool) ?? false; if closedTab { closed.refresh() }        // 0.5.4
        case "closedSearch": runClosed(m["q"] as? String ?? "", seq: (m["seq"] as? NSNumber)?.intValue ?? 0)
        case "reopen": reopenClosed(m)
        case "theme": setTheme(m["value"] as? String ?? "")
        case "settings":
            let f = p.panel.frame
            showSettingsMenu(at: NSPoint(x: f.minX + (num("x") ?? 0), y: f.maxY - (num("y") ?? 0)))
        case "quit": NSApp.terminate(nil)
        case "dismiss":
            if SMOKE { print("smoke: \(p.name).html dismissed by its page (Esc / click outside)") }
            if p !== panels.bar { if m["why"] as? String == "outside" { p.autoHide() } else { p.hide() }; push() }
        default: Log.w("page \(p.name): unknown action \(a)")
        }
    }

    /// 0.5.2: double-click the title bar name = inline rename. The title panel takes the keyboard only while editing, then the
    /// keyboard goes back to Ghostty (ordering the non-activating panel out + in lets the active app's window be key again).
    private var titleEditTimer: DispatchWorkItem?
    func titleEdit(_ on: Bool) {
        let tp = panels.title.panel
        titleEditTimer?.cancel(); titleEditTimer = nil
        if on {
            if SMOKE { return }
            tp.allowKey = true; tp.makeKeyAndOrderFront(nil); tp.makeFirstResponder(panels.title.web)
            let t = DispatchWorkItem { [weak self] in self?.titleEdit(false); self?.panels.title.call("cancelEdit", [:]) }   // safety: 60 s max
            titleEditTimer = t; DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: t)
        } else if tp.allowKey {
            tp.allowKey = false
            if tp.isKeyWindow { tp.orderOut(nil); if panels.barShown { tp.orderFrontRegardless() } }
        }
    }

    func digit(_ n: Int) {
        if panels.jump.isOpen && !searchQ.isEmpty { return }      // review: numbers only on the empty list (= what the page numbers)
        var ord = model.ordered
        if panels.jump.isOpen { let nd = ord.filter { $0.activity == "ask" || $0.unread }; ord = nd + ord.filter { !($0.activity == "ask" || $0.unread) } }   // V15: = the empty search list
        guard n >= 1, n <= ord.count else { return }
        panels.dropdowns.forEach { $0.hide() }
        jump(ord[n - 1].id)
    }

    // MARK: actions on real windows
    func jump(_ id: String, then: (() -> Void)? = nil) {
        guard let e = model.entries[id], e.state == "live" else { say("That window is gone"); return }
        if let w = model.oneWindowOf(id) { jumpOne(id, window: w, then: then); return }      // 0.6.0
        if !e.here { jumping = ["id": id, "desktop": e.desktopNum ?? NSNull(), "at": nowMs()]; push() }
        jumper.jump(e, axEl: model.axEl(id), tty: model.jumpTTY(id)) { [weak self] r in
            guard let self else { return }
            self.jumping = nil
            switch r {
            case let .ok(ms, how):
                Log.w("jump \(id.prefix(8)) ok \(ms) ms via \(how)")
                self.model.focused(wid: e.wid)
                self.room?.didSwitch()
                then?()
            case let .failed(why):
                Log.w("jump \(id.prefix(8)) failed: \(why)"); self.say(why)
            }
            self.push()
        }
    }

    // MARK: 0.6.0 one window: a tmux window of the one session = select it, then bring the Ghostty window showing it
    func jumpOne(_ id: String, window w: String, then: (() -> Void)?) {
        let t0 = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (st, out) = realTmux(["select-window", "-t", w], nil)
            DispatchQueue.main.async {
                guard let self else { return }
                if st != 0 { Log.w("jump \(id.prefix(8)): select-window \(w) failed \(out.prefix(100))"); self.say("That tmux window is gone"); self.model.refreshChatsAsync(); return }
                guard let host = self.model.oneHost, let he = self.model.entries[host], he.state == "live" else { self.reattach(id, then: then); return }
                self.jumper.jump(he, axEl: self.model.axEls[host], tty: self.model.jumpTTY(host)) { [weak self] r in
                    guard let self else { return }
                    switch r {
                    case let .ok(ms, how):
                        Log.w("jump \(id.prefix(8)) ok \(Int(Date().timeIntervalSince(t0) * 1000)) ms (tmux \(w) + window \(ms) ms via \(how))")
                        self.model.focusedOne(id)
                        self.room?.didSwitch()
                        then?()
                    case let .failed(why): Log.w("jump \(id.prefix(8)) failed: \(why)"); self.say(why)
                    }
                    self.push()
                }
            }
        }
    }
    /// No Ghostty window shows the one session (it was closed; the chats live on in tmux): open one. Ghostty's command
    /// (~/bin/ghostty-tmux after the 0.6.0 move) attaches it to the one session.
    func reattach(_ id: String, then: (() -> Void)?) {
        // 0.7.1.1: Sw1tcher may just have lost track of the window (bad ps / scan). If tmux says a client is still
        // attached to the one session, a window IS showing it: rescan and jump again, never open a 2nd window.
        if let tm = Peek.tmuxPath() {
            let (st, out) = sh(tm, ["list-clients", "-t", "=" + model.oneSession + ":", "-F", "#{client_tty}"], timeout: 1.0)
            if st == 0 && !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Log.w("one: lost the window for tmux '\(model.oneSession)' but a client is attached; rescanning, not opening one")
                focus.scan("reattach-check")             // re-links the host window for the next jump
                // the tmux window was already selected by jumpOne: just bring Ghostty forward (no jump again = no loop)
                if let pid = mainGhosttyPid() { NSRunningApplication(processIdentifier: pid)?.activate(options: []) }
                model.focusedOne(id); then?(); push(); return
            }
        }
        Log.w("one: no window shows tmux '\(model.oneSession)', opening one")
        say("Opening the chats window…")
        guard let pid = mainGhosttyPid() else {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Ghostty.app"), configuration: NSWorkspace.OpenConfiguration()) { _, err in
                if let err { Log.w("one: couldn't start Ghostty: \(err.localizedDescription)") } }
            return
        }
        guard let gs = reopener.script else { say("Allow Sw1tcher to control Ghostty first"); return }
        gs.newTab(pid: pid) { [weak self] r in
            if r != .ok { Log.w("one: new window failed \(r)"); self?.say("Couldn't open a Ghostty window") ; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { self?.focus.scan("reattach"); self?.model.focusedOne(id); then?(); self?.push() }
        }
    }

    // MARK: 0.6.0 ✕ close = wrap-up first; ✕ again while it runs = close now
    func closeChat(_ id: String, from: String, armed: Bool = false) {
        guard let e = model.entries[id], e.state == "live" else { say("That window is gone"); return }
        if wrap.jobs[id] != nil { if wrap.force(id) { say("Closed now, no wrap-up") }; return }
        if e.chatSession != nil {
            guard let cp = model.chatPane(id) else { say("This chat isn't in tmux: save and close it yourself"); return }
            Log.w("close chat \(id.prefix(8)) via \(from)")
            wrap.start(id: id, mode: .close, sid: cp.sid, pid: cp.pid, pane: cp.pane, ssh: cp.ssh, cwd: cp.cwd)
            return
        }
        // no chat: a one-window tmux window = kill that tmux window (✕ twice within 3 s; ⌥Q already asked twice)
        if let w = model.oneWindowOf(id) {
            if !armed, plainArm?.id != id || Date().timeIntervalSince(plainArm!.at) > 3 {
                plainArm = (id, Date()); say("✕ again to close this tmux window"); return
            }
            plainArm = nil
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let (st, out) = realTmux(["kill-window", "-t", w], nil)
                Log.w("close one-window \(w): \(st == 0 ? "ok" : "failed \(out.prefix(100))")")
                DispatchQueue.main.async { if st == 0 { self?.afterChatClosed(id) } else { self?.say("Couldn't close that tmux window") } }
            }
            return
        }
        if !armed, plainArm?.id != id || Date().timeIntervalSince(plainArm!.at) > 3 { plainArm = (id, Date()); say("✕ again to close this window"); return }
        plainArm = nil
        closeWindow(id)
    }
    func autoFreshTick() {
        guard started, let model, panels != nil else { return }
        let now = Date()
        if let a = afArm {
            guard let e = model.entries[a.id], e.state == "live", e.chatSession == a.sid, e.activity == "idle", wrap.jobs[a.id] == nil,
                  panels.barsUp, model.current == a.id else { afArm = nil; Log.w("auto fresh: called off"); push(); return }
            if now >= a.at { afArm = nil; Log.w("auto fresh: go \(a.id.prefix(8))"); freshStart(a.id); push() }
            return
        }
        guard panels.barsUp, let id = model.current, let e = model.entries[id], e.state == "live", e.activity == "idle",
              let sid = e.chatSession, wrap.jobs[id] == nil, !afOff.contains(sid) else { return }
        if let u = afSnooze[sid], u > now { return }
        if let c = model.chatBySid[sid], !c.agent.isEmpty { return }                    // agent jobs: the team handles those
        guard let cx = model.ctxBySid[sid], cx.tok > 0, ctxPct(cx, window: ctxWindow(tok: cx.tok, setting: model.ctxSetting)) >= AF_PCT else { return }
        guard model.chatPane(id) != nil else { return }
        afArm = (id, sid, now.addingTimeInterval(10)); Log.w("auto fresh: armed \(id.prefix(8))"); pushNow()
    }
    func freshStart(_ id: String) {
        guard let e = model.entries[id], e.state == "live", e.chatSession != nil else { say("Fresh start needs a chat"); return }
        if wrap.jobs[id] != nil { say("Already wrapping up. ✕ = close now"); return }
        guard let cp = model.chatPane(id) else { say("This chat isn't in tmux: Fresh start needs tmux"); return }
        Log.w("fresh start \(id.prefix(8))")
        wrap.start(id: id, mode: .fresh, sid: cp.sid, pid: cp.pid, pane: cp.pane, ssh: cp.ssh, cwd: cp.cwd)
    }
    /// After a chat / tmux window closed: rescan; if it was the window in front, go to the next hottest.
    func afterChatClosed(_ id: String) {
        let wasCurrent = model.current == id
        model.refreshChatsAsync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, let model = self.model else { return }
            model.scan(reason: "post-close")
            if wasCurrent || model.current == id {
                let shown = model.entries.values.filter { isShown($0) && !model.oneHosts.contains($0.id) && $0.id != id }
                if let next = nextHottest(shown.map { (id: $0.id, lastFocused: $0.lastFocused) }, closed: id) { Log.w("close: next hottest \(next.prefix(8))"); self.jump(next) }
            }
            self.push()
        }
    }

    /// 0.7.12: only ONE Ghostty window may show the chats (tmux "sw1"). Extras (⌘N, Ghostty restoring
    /// its windows after a restart) are copies of the same screen: after 3 s, close every one but oneHost. Closing a
    /// window only drops its tmux client; the chats keep running (destroy-unattached off).
    var dupSince: Date?
    func closeDuplicateOneWindows() {
        guard !SMOKE, let keep = model.oneHost else { dupSince = nil; return }   // the self-test never touches windows
        let extra = model.oneHosts.subtracting([keep]).filter { model.entries[$0]?.state == "live" }
        guard !extra.isEmpty else { dupSince = nil; return }
        guard let since = dupSince else { dupSince = Date(); return }
        guard Date().timeIntervalSince(since) >= 3 else { return }
        dupSince = nil
        var n = 0
        for id in extra {
            guard let el = model.axEls[id], let btn = axAttr(el, kAXCloseButtonAttribute) else { Log.w("one: extra window \(id.prefix(8)) has no close button"); continue }
            AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString); n += 1
            Log.w("one: closed extra window \(id.prefix(8)) (keeping \(keep.prefix(8)))")
        }
        if n > 0 { focus.scan("dup-close"); say(n == 1 ? "Closed an extra copy of the chats window" : "Closed \(n) extra copies of the chats window") }
    }

    func closeWindow(_ id: String, then: ((AXUIElement) -> Void)? = nil) {
        if model.oneWindowOf(id) != nil { closeChat(id, from: "close", armed: true); return }   // 0.6.0: never the whole one window
        func doClose() {
            guard let el = model.axEl(id), let btn = axAttr(el, kAXCloseButtonAttribute) else { say("Couldn't close that window"); return }
            AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString)
            focus.scan("close")
            then?(el)
            watchCloseSheet(el)
        }
        if model.axEl(id) != nil { doClose() } else { jump(id) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.focus.scan("pre-close"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: doClose) } } }
    }

    /// 0.7.3: Ghostty's "Close window? a process is running" sheet drops from the window's top edge,
    /// which sits under Sw1tcher's title bar. While a sheet is up, the bars step aside (same fade as Mission Control).
    func watchCloseSheet(_ el: AXUIElement, tries: Int = 0, hidden: Bool = false) {
        var kids: CFTypeRef?
        let gone = AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &kids) != .success
        let sheet = !gone && ((kids as? [AXUIElement]) ?? []).contains { (axAttr($0, kAXRoleAttribute) as? String) == "AXSheet" }
        if sheet && !hidden { Log.w("close: Ghostty asked first, bars step aside"); panels.setMissionControl(true, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
        if hidden && !sheet { Log.w("close: sheet answered, bars back"); panels.setMissionControl(false, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion); syncStepKeys(); return }
        let on = hidden || sheet
        if !on && tries >= 8 { return }                       // no sheet within ~2 s: Ghostty just closed it
        if on && tries >= 400 { panels.setMissionControl(false, reduceMotion: false); syncStepKeys(); return }   // 2 min cap, never stuck hidden
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.watchCloseSheet(el, tries: tries + 1, hidden: on) }
    }

    /// Left / right half of the window's screen, under the menu bar and the Sw1tcher bar, 10 pt margins + gap.
    func half(_ id: String, left: Bool) {
        func place() {
            guard let el = model.axEl(id) else { say("Couldn't move that window"); return }
            if axBool(el, "AXFullScreen") {   // leave full screen first, then come back (no sleeping on the main thread)
                AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, kCFBooleanFalse)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.focus.scan("unfullscreen"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: place) }
                return
            }
            let primaryH = NSScreen.screens.first!.frame.height
            let fr = axFrame(el) ?? .zero
            let center = NSPoint(x: fr.midX, y: primaryH - fr.midY)
            let s = NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) } ?? panels.screen
            let v = room?.workArea(for: s) ?? s.visibleFrame      // V11: under both bars on the bar's screen
            let g: CGFloat = 10, w = floor((v.width - 3 * g) / 2), h = v.height - 2 * g
            let axTop = primaryH - v.maxY + g                          // AppKit → AX (top-left) flip (protos/move slots.swift)
            let target = CGRect(x: v.minX + g + (left ? 0 : w + g), y: axTop, width: w, height: h)
            let r1 = axSetPos(el, target.origin), r2 = axSetSize(el, target.size), r3 = axSetPos(el, target.origin)   // pos → size → pos (gate)
            if r1 == .success && r2 == .success && r3 == .success { model.store.event(id, "moved", left ? "left" : "right") }
            else { Log.w("half: move failed \(r1.rawValue)/\(r2.rawValue)/\(r3.rawValue)"); say("Couldn't move that window") }
        }
        if model.axEl(id) != nil { place() } else { jump(id) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.focus.scan("pre-move"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: place) } } }
    }

    // MARK: V15 sw1 = a native menu (the pull tab is gone), from the bar's sw1 button or the Mac menu bar item
    @objc func statusClicked() {
        guard let b = statusItem?.button, let w = b.window else { return }
        let r = w.convertToScreen(b.convert(b.bounds, to: nil))
        showSettingsMenu(at: NSPoint(x: r.minX, y: r.minY - 2))
    }

    /// The old sw1 menu's switches (theme lives in the tab itself). `at` = screen point (AppKit).
    func showSettingsMenu(at pt: NSPoint) {
        let m = NSMenu()
        m.addItem(withTitle: "Sw1tcher \(VERSION)", action: nil, keyEquivalent: "")
        m.addItem(.separator())
        lastMenuPoint = pt
        m.addItem(skinMenuItem())                                      // 0.7.0
        let th = NSMenuItem(title: "Search + cards colors", action: nil, keyEquivalent: ""); let tm = NSMenu()
        for t in ["gruvbox", "tokyo", "plain"] { let i = NSMenuItem(title: t, action: #selector(pickTheme(_:)), keyEquivalent: ""); i.target = self; i.representedObject = t; i.state = t == theme ? .on : .off; tm.addItem(i) }
        th.submenu = tm; m.addItem(th)
        func item(_ t: String, _ sel: Selector, _ on: Bool?) { let i = NSMenuItem(title: t, action: sel, keyEquivalent: ""); i.target = self; if let on { i.state = on ? .on : .off }; m.addItem(i) }
        item("Open at login", #selector(toggleLogin), SMAppService.mainApp.status == .enabled)
        item(panels.barShown ? "Hide the bar (⌥ Space still works)" : "Show the bar", #selector(toggleBar), nil)
        if panels.barShown { item("Show sw1 in the Mac menu bar", #selector(toggleMenuItem), menuItemOn) }
        else { let i = NSMenuItem(title: "Show sw1 in the Mac menu bar (on while the bar is hidden)", action: nil, keyEquivalent: ""); i.state = .on; m.addItem(i) }
        m.addItem(.separator())
        item("Fast jump to other desktops (window id)", #selector(togglePrivate), jumper.privateAllowed)
        item("Check tabs + desktops (test)…", #selector(runCheck), nil)
        item("Show the log", #selector(showLog), nil)
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Sw1tcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        m.popUp(positioning: nil, at: pt, in: nil)
        if menuPreviewing, let sm = skinMenu { menuDidClose(sm) }     // closed without a pick: same delayed restore (a pick cancels it)
        skinMenu = nil
    }
    @objc func pickTheme(_ i: NSMenuItem) { setTheme(i.representedObject as? String ?? "") }
    var menuItemOn: Bool { store.setting("menubar.item") != "false" }
    @objc func toggleMenuItem() { store.setSetting("menubar.item", menuItemOn ? "false" : "true"); updateStatusItem(); push() }

    func setTheme(_ t: String) { guard ["gruvbox", "tokyo", "plain"].contains(t) else { return }; theme = t; store.setSetting("ui.theme", "\"\(theme)\""); push() }
    @objc func toggleLogin() {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { say("Open at login: \(error.localizedDescription)") }
    }
    @objc func toggleBar() {
        panels.barShown.toggle(); store.setSetting("bar.show", panels.barShown ? "true" : "false"); panels.syncTitle(); panels.placeBar(); room?.barChanged(); syncStepKeys()
        reservedFor = (panels.barVisible, panels.titleVisible)
        updateStatusItem(); sendVisible(); push()
    }
    var statusItem: NSStatusItem?
    /// sw1 in the Mac menu bar: one press opens the tab panel under it (no NSMenu list). On per setting, forced on while the bar is hidden.
    func updateStatusItem() {
        let want = menuItemOn || !panels.barShown
        if want && statusItem == nil {
            let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            s.button?.title = "sw1"; s.button?.target = self; s.button?.action = #selector(statusClicked)
            s.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
            s.button?.setAccessibilityLabel("sw1tcher menu")
            statusItem = s
        } else if !want, let s = statusItem { NSStatusBar.system.removeStatusItem(s); statusItem = nil }
    }
    @objc func showLog() { NSWorkspace.shared.open(Log.url) }
    @objc func togglePrivate() { jumper.privateAllowed.toggle(); store.setSetting("jump.private", jumper.privateAllowed ? "true" : "false") }

    // MARK: the v3 check (tabs, raise on this desktop, cross-desktop jump), report into ~/Library/Logs/Sw1tcher
    @objc func runCheck() { Check(app: self).run() }

    // MARK: 0.7.0 skins (Theme.swift) → window.sw1.theme(T) on bar + title
    /// The id the bars show (Match Ghostty wins; a missing file = Dark Red).
    var effectiveSkin: String { matchGhostty ? GHOSTTY_MATCH : (themes?.item(skinId) != nil ? skinId : DEFAULT_SKIN) }
    /// T for the pages. ghostty: nil = the saved Match Ghostty switch.
    func themePayload(_ id: String? = nil, ghostty: Bool? = nil, preview: Bool = false) -> [String: Any] {
        let g = ghostty ?? matchGhostty
        var t = themes.resolve(g ? GHOSTTY_MATCH : (id ?? skinId))
        if g, let gp = themes.ghostty { t["ghostty"] = gp }
        t["preview"] = preview
        return t
    }
    func sendTheme(_ t: [String: Any]? = nil) {
        let t = t ?? themePayload()
        for p in [panels.bar, panels.title, panels.jump, panels.card, panels.menu, panels.cards] { p.call("theme", t) }   // 0.7.3: skins reach every view
    }
    /// Bar + title heights from T.shape. Re-places the panels when they change. true = changed.
    @discardableResult func applyHeights(_ t: [String: Any]) -> Bool {
        let sh = t["shape"] as? [String: Any]
        func n(_ k: String, _ d: CGFloat) -> CGFloat { (sh?[k] as? NSNumber).map { CGFloat($0.doubleValue) } ?? d }
        guard panels.setHeights(bar: n("barH", 44), title: n("titleH", 148)) else { return false }
        Log.w("skins: bars now \(Int(panels.barVisible)) + \(Int(panels.titleVisible)) pt")
        if started { panels.placeBar() }
        return true
    }
    /// The saved pick (or the files) changed: heights, push-down, pages.
    func applyTheme() {
        menuPreviewing = false; lastPreviewKey = nil
        let t = themePayload()
        applyHeights(t)
        if started, reservedFor.map({ $0 != (panels.barVisible, panels.titleVisible) }) ?? true {
            reservedFor = (panels.barVisible, panels.titleVisible); room?.barChanged()
        }
        if !skinPreviewing { sendTheme(t) }                   // the Custom colors page keeps its unsaved preview on the bars
        push()
    }
    /// Hover preview: the bars resize (if the theme says so) but Ghostty windows don't move until a pick.
    func previewTheme(_ t: [String: Any], key: String) {
        previewRestore?.cancel(); previewRestore = nil
        if lastPreviewKey == key { return }
        lastPreviewKey = key; menuPreviewing = true
        applyHeights(t); sendTheme(t)
    }
    func endPreview() {
        previewRestore?.cancel(); previewRestore = nil
        guard menuPreviewing else { return }
        menuPreviewing = false; lastPreviewKey = nil
        let t = themePayload(); applyHeights(t); sendTheme(t)
    }
    /// window.sw1.visible(bool) when it changes: off while faded / Mission Control / screens asleep / covered.
    func sendVisible() {
        guard panels != nil else { return }
        let base = panels.barShown && panels.barsUp && !screensAsleep
        for p in [panels.bar, panels.title] where p.ready {
            let v = base && p.panel.isVisible && p.panel.occlusionState.contains(.visible)
            if p.sentVisible != v { p.sentVisible = v; p.call("visible", v) }
        }
    }

    func skinMenuItem() -> NSMenuItem {
        let top = NSMenuItem(title: "Skin", action: nil, keyEquivalent: ""), sm = NSMenu()
        sm.delegate = self; sm.autoenablesItems = false
        let cur = effectiveSkin
        for (g, its) in themes.grouped {
            if sm.numberOfItems > 0 { sm.addItem(.separator()) }
            sm.addItem(NSMenuItem.sectionHeader(title: g))
            for t in its {
                let i = NSMenuItem(title: t.name, action: #selector(pickSkin(_:)), keyEquivalent: "")
                i.target = self; i.representedObject = t.id; i.state = !matchGhostty && t.id == cur ? .on : .off
                sm.addItem(i)
            }
        }
        sm.addItem(.separator())
        func add(_ title: String, _ sel: Selector, rep: String? = nil, on: Bool? = nil) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: ""); i.target = self; i.representedObject = rep
            if let on { i.state = on ? .on : .off }; sm.addItem(i)
        }
        add("Match Ghostty", #selector(toggleMatchGhostty), rep: "@ghostty", on: matchGhostty)
        add("Skin Studio…", #selector(openStudio))
        add("Custom colors…", #selector(openSkinEditor))
        add("Open skins folder", #selector(openSkinsFolder))
        add("Reload skins", #selector(reloadSkins))
        skinMenu = sm; top.submenu = sm
        return top
    }
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard menu === skinMenu else { return }
        guard let item else { if menuPreviewing { menuDidClose(menu) }; return }     // between items: delayed restore (next hover cancels it)
        let rep = item.representedObject as? String
        if rep == "@ghostty" { previewTheme(themePayload(ghostty: true, preview: true), key: "@ghostty") }
        else if let id = rep, themes.item(id) != nil { previewTheme(themePayload(id, ghostty: false, preview: true), key: id) }
        else { endPreview() }
    }
    func menuDidClose(_ menu: NSMenu) {
        guard menu === skinMenu, menuPreviewing else { return }
        previewRestore?.cancel()                                   // a pick comes right after the close: wait a beat
        let w = DispatchWorkItem { [weak self] in self?.endPreview() }
        previewRestore = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }
    @objc func pickSkin(_ i: NSMenuItem) {
        guard let id = i.representedObject as? String, themes.item(id) != nil else { return }
        previewRestore?.cancel(); previewRestore = nil
        skinId = id; matchGhostty = false
        store.setSetting("ui.skin", "\"\(id)\""); store.setSetting("ui.matchGhostty", "false")
        Log.w("skins: pick \(id)")
        applyTheme()
    }
    @objc func toggleMatchGhostty() {
        previewRestore?.cancel(); previewRestore = nil
        matchGhostty.toggle(); store.setSetting("ui.matchGhostty", matchGhostty ? "true" : "false")
        if matchGhostty { themes.reloadGhostty() }
        Log.w("skins: Match Ghostty \(matchGhostty ? "on" : "off")")
        applyTheme()
    }
    @objc func openSkinEditor() {
        previewRestore?.cancel(); endPreview()
        let t = themePayload()
        var core: [String: Any] = [:]
        let tc = (t["colors"] as? [String: Any]) ?? [:]
        for k in CORE_COLORS { core[k] = tc[k] }
        if let g = t["ghostty"] as? [String: Any] {                     // Match Ghostty: what the bars really show
            let pal = g["palette"] as? [String] ?? []
            core["bar"] = g["bg"]; core["text"] = g["fg"]
            if pal.count > 9 { core["accent"] = pal[1]; core["alert"] = pal[9] }
        }
        panels.skin.openedAt = nowMs()
        panels.skin.arg = ["skin": effectiveSkin, "name": t["name"] as? String ?? "", "colors": core, "dir": homePath(themes.skinsDir.path)]
        panels.openAt(panels.skin, point: lastMenuPoint, width: 420, height: 360)
        pushNow()
    }
    @objc func openStudio() { previewRestore?.cancel(); endPreview(); studio.show() }
    /// 0.7.6: a whole recipe from Skin Studio → ~/.config/sw1tcher/skins/<id>.json, then wear it.
    func saveStudioSkin(_ raw: [String: Any]) {
        var name = (raw["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .control }).prefix(40))
        if name.isEmpty { name = "My skin" }
        let hex = { (v: Any?) -> Bool in guard let s = v as? String else { return false }; return s.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil }
        guard let c = raw["colors"] as? [String: Any], hex(c["bar"]), hex(c["accent"]), hex(c["text"]) else { say("Skin not saved: colors must be #rrggbb"); return }
        let mine = themes.items.filter { !$0.bundled }
        let files = Set(((try? FileManager.default.contentsOfDirectory(atPath: themes.skinsDir.path)) ?? []).filter { $0.lowercased().hasSuffix(".json") }.map { String($0.dropLast(5)).lowercased() })
        let same = mine.first { $0.name == name && $0.file == $0.id }
        let taken = files.union(mine.map { $0.id.lowercased() }).subtracting(same.map { [$0.id] } ?? [])
        let id = same?.id ?? skinSlug(name, bundled: themes.bundledIds, taken: taken)
        var f = raw
        f["$schema"] = "sw1tcher-theme/1"; f["id"] = id; f["name"] = name; f["group"] = MY_SKINS; f["default"] = false
        f["derived"] = nil; f["contrast"] = nil; f["preview"] = nil
        let url = themes.skinsDir.appendingPathComponent(id + ".json")
        do {
            try FileManager.default.createDirectory(at: themes.skinsDir, withIntermediateDirectories: true)
            let d = try JSONSerialization.data(withJSONObject: f, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try d.write(to: url, options: .atomic)
        } catch { Log.w("studio: save \(id) failed: \(error.localizedDescription)"); say("Skin not saved: \(error.localizedDescription)"); return }
        Log.w("studio: saved \(url.lastPathComponent)")
        themes.reload()
        guard themes.item(id) != nil else { say("Skin saved but couldn't load it (see the log)"); return }
        skinId = id; matchGhostty = false
        store.setSetting("ui.skin", "\"\(id)\""); store.setSetting("ui.matchGhostty", "false")
        applyTheme()
        say("Skin saved and on: \(name)")
    }
    @objc func openSkinsFolder() { NSWorkspace.shared.open(themes.skinsDir) }
    @objc func reloadSkins() {
        let n = themes.reload(); themes.reloadGhostty()
        say("Skins reloaded: \(n) (\(themes.items.filter { !$0.bundled }.count) yours)")
        applyTheme()
    }
    /// Custom colors page → a preview theme (4 core colors; the page derives the rest). Bad colors = ignored.
    func customTheme(_ m: [String: Any], name: String) -> [String: Any]? {
        guard let c = m["colors"] as? [String: Any], var f = skinFile(id: "custom-preview", name: name, colors: c) else { return nil }
        f["group"] = MY_SKINS
        return f
    }
    func skinPreview(_ m: [String: Any]) {
        guard var t = customTheme(m, name: "Custom") else { Log.w("skins: preview colors refused"); return }
        t["preview"] = true
        skinPreviewing = true
        sendTheme(t)
    }
    func saveSkin(_ m: [String: Any]) {
        var name = (m["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        name = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .control }).prefix(40))
        if name.isEmpty { name = "My skin" }
        // same name as one of your skins = update it; any other clash (a hand-made file, another name) gets -2, -3…
        let mine = themes.items.filter { !$0.bundled }
        let files = Set(((try? FileManager.default.contentsOfDirectory(atPath: themes.skinsDir.path)) ?? []).filter { $0.lowercased().hasSuffix(".json") }.map { String($0.dropLast(5)).lowercased() })   // APFS: case-insensitive
        let same = mine.first { $0.name == name && $0.file == $0.id }                       // one of yours by this name: update it
        let taken = files.union(mine.map { $0.id.lowercased() }).subtracting(same.map { [$0.id] } ?? [])
        let id = same?.id ?? skinSlug(name, bundled: themes.bundledIds, taken: taken)
        guard let c = m["colors"] as? [String: Any], let f = skinFile(id: id, name: name, colors: c) else { say("Skin not saved: colors must be #rrggbb"); return }
        let url = themes.skinsDir.appendingPathComponent(id + ".json")
        do {
            try FileManager.default.createDirectory(at: themes.skinsDir, withIntermediateDirectories: true)
            let d = try JSONSerialization.data(withJSONObject: f, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try d.write(to: url, options: .atomic)
        } catch { Log.w("skins: save \(id) failed: \(error.localizedDescription)"); say("Skin not saved: \(error.localizedDescription)"); return }
        Log.w("skins: saved \(url.lastPathComponent)")
        themes.reload()
        if themes.item(id)?.file != id { Log.w("skins: \(id).json written but not loaded"); say("Skin saved but couldn't load it (see the log)"); return }
        skinPreviewing = false; panels.skin.hide()
        skinId = id; matchGhostty = false
        store.setSetting("ui.skin", "\"\(id)\""); store.setSetting("ui.matchGhostty", "false")
        applyTheme()
        say("Skin saved: \(name)")
    }
    /// 0.7.0 "▭ window" tab: close Cards / search, split off for the front window = back to the plain window.
    // MARK: 0.7.3 "+ new chat": a new tmux window in the one session, in the newChat folder (default home), running
    // the newChat command (default claude; a plain shell if it isn't installed); then show it.
    // Types only into the fresh pane it just made (like Reopen).
    func newChat() {
        backToWindow()
        guard let tm = Peek.tmuxPath() else { say("tmux not found"); return }
        var cmd = Config.shared.newChatCommand
        if cmd == "claude" {      // find it the way a login shell would; none = a plain shell, said once
            let home = NSHomeDirectory()
            let found = [home + "/.local/bin/claude", home + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
                .first { FileManager.default.isExecutableFile(atPath: $0) }
            if let f = found { cmd = "'" + f.replacingOccurrences(of: "'", with: "'\\''") + "'" } else { cmd = ""; say("claude isn't installed: opening a plain shell") }
        }
        let S = model?.oneSession ?? Config.shared.session
        var dir = Config.shared.newChatFolder ?? NSHomeDirectory()
        if !FileManager.default.fileExists(atPath: dir) { dir = NSHomeDirectory() }
        say("Starting a new chat…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if sh(tm, ["has-session", "-t", "=" + S], timeout: 2).0 != 0 {
                _ = sh(tm, ["new-session", "-d", "-s", S, "-c", dir], timeout: 3)
                _ = sh(tm, ["set-option", "-t", S, "destroy-unattached", "off"], timeout: 2)
            }
            let (st, out) = sh(tm, ["new-window", "-P", "-F", "#{window_id} #{pane_id}", "-t", "=" + S + ":", "-n", "new chat", "-c", dir] + NO_ZSH_UPDATE + [loginShell() + " -l"], timeout: 3)
            let f = out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
            guard st == 0, f.count == 2, f[0].hasPrefix("@"), f[1].hasPrefix("%") else {
                Log.w("newChat: new-window failed \(st) \(out.prefix(120))")
                DispatchQueue.main.async { self?.say("Couldn't start a new chat") }; return
            }
            let W = String(f[0]), P = String(f[1])
            _ = sh(tm, ["set-window-option", "-t", W, "automatic-rename", "off"], timeout: 2)
            if !cmd.isEmpty {
                Thread.sleep(forTimeInterval: 0.6)
                _ = sh(tm, ["send-keys", "-t", P, "-l", cmd], timeout: 2)
                _ = sh(tm, ["send-keys", "-t", P, "Enter"], timeout: 2)
            }
            _ = sh(tm, ["select-window", "-t", W], timeout: 2)
            let attached = !sh(tm, ["list-clients", "-t", "=" + S + ":", "-F", "#{client_tty}"], timeout: 1).1
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            Log.w("newChat: \(W) \(P) in \(dir), window showing it: \(attached)")
            DispatchQueue.main.async {
                guard let self else { return }
                if attached, let pid = mainGhosttyPid() {
                    NSRunningApplication(processIdentifier: pid)?.activate(options: [])
                } else if let pid = mainGhosttyPid(), let gs = self.reopener.script {
                    gs.newTab(pid: pid) { r in if r != .ok { self.say("Couldn't open a Ghostty window") } }
                } else {
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/Applications/Ghostty.app"), configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.focus.scan("newChat"); self.push() }
            }
        }
    }

    func backToWindow() {
        if panels.jump.isOpen { panels.jump.hide() }
        if panels.cards.isOpen { panels.cards.hide() }
        if let c = model?.current, splits[c] != nil { toggleSplit() }
        push()
    }

    func alert(_ t: String, _ s: String) {
        let a = NSAlert(); a.messageText = t; a.informativeText = s; NSApp.activate(ignoringOtherApps: true); a.runModal()
    }
}

