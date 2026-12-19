// Room.swift — V11 PUSH-DOWN ("the bar always makes room") + sw1 FULL SCREEN (option A).
// Spec: directions/a11-final/SPEC-v5.md §V11 §2 + §9. Risks: stage-plan.md "Push-down risks".
// Only Ghostty windows, only on the bar's screen. Moves happen only at these moments: start / bar on, new window,
// drag end (mouse up, only windows that really moved), Space change, screen change, a switch through sw1tcher.
// Never mid-drag, never on a keystroke, never to the focused window while it is being typed in (deferred until it
// loses focus or the next switch).
// Full screen: ⌃⌘F is caught by a key tap while Ghostty is in front; the green button / menu is caught through AX
// (AXFullScreen turns on → we turn it off → fill the work area under both bars). Same key again = old frame back.
// Windows on other screens keep the normal macOS full screen.
// 0.7.1 SNAP: the MAIN Ghostty window (the one showing tmux "sw1", one-window mode) always fills the work
// area: top edge = bottom of the title bar, full width, down to the Dock. Re-snapped on the same moments as push-down,
// plus a move/resize that didn't come from a drag (keyboard tiling, Ghostty itself) once things are quiet. A drag is
// never fought: the snap waits for mouse up. Other Ghostty windows (other windows) keep the normal push-down.
// Room lives as long as the app (callbacks hold an unretained self; no teardown).
import AppKit
import ApplicationServices
import Carbon.HIToolbox

final class Room {
    enum Why: String { case start, barOn, newWindow, dragEnd, space, screen, switched, deferred }

    let model: Model
    let reserve: () -> CGFloat
    let screen: () -> NSScreen
    var onChange: (() -> Void)?
    /// 0.7.1: window id of the main Ghostty window (one-window host), nil = none / one-window mode off.
    var mainWindow: () -> CGWindowID? = { nil }
    private var snapWork: DispatchWorkItem?
    private var lastSnap: [CGWindowID: Date] = [:]
    private var snapMisses: [CGWindowID: Int] = [:]      // snaps Ghostty didn't take: after 3, only drag end / switch / screen retry
    private func isMain(_ wid: CGWindowID) -> Bool { mainWindow() == wid }

    private var started = false
    private var observers: [pid_t: AXObserver] = [:]
    private var attachTries: [pid_t: Int] = [:]
    private var ourMove: [CGWindowID: Date] = [:]        // our own AX sets: ignore moved/resized events until this time
    private var full: [CGWindowID: CGRect] = [:]         // sw1-full windows → frame to restore (AX coords)
    private var lastFrame: [CGWindowID: CGRect] = [:]    // last frame seen per window (drag detection + green-button restore)
    private var catching = Set<CGWindowID>()             // native full screen exit in progress
    private var nativeFails: [CGWindowID: Int] = [:]     // windows that won't leave macOS full screen: stop after 2 tries
    private var deferred = Set<CGWindowID>()             // fixes waiting for the window to lose focus
    private var settleUntil = Date.distantPast           // macOS is moving windows itself (screen / Space change)
    private var mouseUpWork: DispatchWorkItem?
    private var tokens: [NSObjectProtocol] = []
    private var monitors: [Any] = []

    // key tap: runs on its own thread; it only reads these two flags (set on main), never AX.
    private let tapLock = NSLock()
    private var _armed = false, _ghosttyFront = false, _lastKey = Date.distantPast
    private var tap: CFMachPort?
    private var tapThread: Thread?
    private var lastKey: Date { tapLock.lock(); defer { tapLock.unlock() }; return _lastKey }
    private func noteKey() { tapLock.lock(); _lastKey = Date(); tapLock.unlock() }
    private func setFlags() {
        let armed = active, front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == GHOSTTY_ID
        tapLock.lock(); _armed = armed; _ghosttyFront = front; tapLock.unlock()
    }

    init(model: Model, reserve: @escaping () -> CGFloat, screen: @escaping () -> NSScreen) {
        self.model = model; self.reserve = reserve; self.screen = screen
    }

    // MARK: geometry
    var primaryH: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    /// Work area in AppKit coords: visible frame minus our bars (bar's screen only; other screens = their visible frame).
    func workArea(for s: NSScreen) -> CGRect {
        RoomMath.workArea(visible: s.visibleFrame, reserve: s == screen() ? reserve() : 0)
    }
    /// Work area of the bar's screen in AX (top-left) coords.
    var workAreaAX: CGRect { RoomMath.toAX(workArea(for: screen()), primaryH: primaryH) }
    private var screenAX: CGRect { RoomMath.toAX(screen().frame, primaryH: primaryH) }
    func isFull(_ wid: CGWindowID?) -> Bool { wid.map { full[$0] != nil } ?? false }
    private var active: Bool { reserve() > 0 && AXIsProcessTrusted() }
    private func onBarScreen(_ el: AXUIElement) -> Bool { axFrame(el).map { RoomMath.onScreen($0, screenAX: screenAX) } ?? false }

    // MARK: start
    func start() {
        guard !started else { return }
        started = true
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)   // global AX timeout: a stuck Ghostty can't hang us 6 s
        let nc = NSWorkspace.shared.notificationCenter
        tokens.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == GHOSTTY_ID else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.attach(app.processIdentifier); self?.fixAll(.newWindow) }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == GHOSTTY_ID else { return }
            self?.detach(app.processIdentifier)
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self else { return }
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == GHOSTTY_ID { self.attach(app.processIdentifier) }
            self.setFlags()
            self.runDeferred()                               // focus moved: deferred fixes may go now
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.settleUntil = Date().addingTimeInterval(1)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self?.fixAll(.space) }   // AX sees the new Space after it settles
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.settleUntil = Date().addingTimeInterval(1.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.fixAll(.screen) }
        })
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: { [weak self] _ in self?.mouseUp() }) { monitors.append(m) }
        setFlags()
        makeTap()
        for app in ghosttyApps() { attach(app.processIdentifier) }
        fixAll(.start)
    }

    /// Call after the bar is shown or hidden (or the bars' height changed).
    func barChanged() {
        setFlags()
        if reserve() > 0 { fixAll(.barOn) }
        else if !full.isEmpty { full.removeAll(); onChange?() }   // bar off: windows stay where they are, "full" no longer means anything
    }
    /// Call after every jump / switch through sw1tcher: deferred fixes (incl. the focused window) may run now.
    func didSwitch() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.fixAll(.switched) } }

    // MARK: drag end (any mouse-up; only windows whose frame changed since the last pass are touched)
    private func mouseUp() {
        mouseUpWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.fixAll(.dragEnd) }
        mouseUpWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    // MARK: the fix pass
    private func ghosttyWindows(_ pid: pid_t) -> [AXUIElement] {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.4)
        return (axAttr(appEl, kAXWindowsAttribute) as? [AXUIElement]) ?? []
    }
    private func isStandard(_ el: AXUIElement) -> Bool { axString(el, kAXSubroleAttribute) == kAXStandardWindowSubrole as String }
    private func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == GHOSTTY_ID else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.4)
        guard let fw = axAttr(appEl, kAXFocusedWindowAttribute), CFGetTypeID(fw) == AXUIElementGetTypeID() else { return nil }
        return (fw as! AXUIElement)
    }

    /// One pass over every Ghostty window AX can see (current Space).
    func fixAll(_ why: Why, only: Set<CGWindowID>? = nil) {
        guard active else { return }
        if tap == nil { makeTap() }                          // Accessibility may have come on after start
        let apps = ghosttyApps()
        guard !apps.isEmpty else { return }
        let focused = focusedWindow().flatMap(axWid)
        for app in apps {
            for el in ghosttyWindows(app.processIdentifier) where isStandard(el) {
                guard let wid = axWid(el) else { continue }
                if let o = only, !o.contains(wid) { continue }
                fix(el, wid: wid, why: why, focused: focused)
            }
        }
        pruneGone(apps)
    }

    private func fix(_ el: AXUIElement, wid: CGWindowID, why: Why, focused: CGWindowID?) {
        if catching.contains(wid) { return }
        let work = workAreaAX
        if axBool(el, "AXFullScreen") {                      // its frame = the whole screen it's on
            if onBarScreen(el) { catchNative(el, wid: wid) }
            return
        }
        if isMain(wid) { snapMain(el, wid: wid, why: why, focused: focused); return }
        guard let f = axFrame(el), RoomMath.onScreen(f, screenAX: screenAX) else { return }
        let prev = lastFrame[wid]
        lastFrame[wid] = f
        if full[wid] != nil {                                 // sw1-full: keep it filling the (maybe new) work area
            if [.start, .barOn, .screen, .switched].contains(why), !RoomMath.close(f, work, tol: RoomMath.cellTol) {
                _ = apply(el, wid: wid, RoomMath.fill(work: work), why: "refill")
            }
            return
        }
        // a mouse-up anywhere: only windows that really moved (a drag) are fixed
        if why == .dragEnd, let p = prev, RoomMath.close(p, f, tol: 1) { return }
        guard let target = RoomMath.pushDown(frame: f, work: work) else { deferred.remove(wid); return }
        let typing = Date().timeIntervalSince(lastKey) < 2
        let forced: Set<Why> = [.newWindow, .dragEnd, .switched]
        if wid == focused && typing && !forced.contains(why) {
            if deferred.insert(wid).inserted { Log.w("room: wid \(wid) is being typed in, fix waits (\(why.rawValue))") }
            return
        }
        deferred.remove(wid)
        if apply(el, wid: wid, target, why: why.rawValue) { lastFrame[wid] = target }
    }

    /// 0.7.1: main window → the whole work area (any screen it's on comes to the bar's screen). Typing guard as push-down.
    private func snapMain(_ el: AXUIElement, wid: CGWindowID, why: Why, focused: CGWindowID?) {
        guard let f = axFrame(el) else { return }
        lastFrame[wid] = f
        if full.removeValue(forKey: wid) != nil { onChange?() }   // the main window is always "full": no separate state
        let target = RoomMath.snap(work: workAreaAX)
        if RoomMath.isSnapped(f, work: target) { deferred.remove(wid); snapMisses[wid] = nil; return }
        if NSEvent.pressedMouseButtons != 0 && why != .dragEnd { return }   // mid-drag: never fight it; mouse up snaps
        let strong: Set<Why> = [.dragEnd, .switched, .start, .barOn, .screen]
        if (snapMisses[wid] ?? 0) >= 3 && !strong.contains(why) { return }
        let typing = Date().timeIntervalSince(lastKey) < 2
        if wid == focused && typing && ![.newWindow, .dragEnd, .switched].contains(why) {
            if deferred.insert(wid).inserted { Log.w("room: main window is being typed in, snap waits (\(why.rawValue))") }
            return
        }
        if let t = lastSnap[wid], Date().timeIntervalSince(t) < 1, why == .deferred { return }   // Ghostty refused: no loop
        deferred.remove(wid)
        lastSnap[wid] = Date()
        if apply(el, wid: wid, target, why: "snap main, " + why.rawValue) { lastFrame[wid] = target }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in      // did Ghostty take it?
            guard let self, let now = axFrame(el) else { return }
            if RoomMath.isSnapped(now, work: RoomMath.snap(work: self.workAreaAX)) { self.snapMisses[wid] = nil; return }
            let n = (self.snapMisses[wid] ?? 0) + 1; self.snapMisses[wid] = n
            if n == 3 { Log.w("room: main window won't stay snapped (3 tries); waiting for a drag end / switch") }
        }
    }

    /// 0.7.1: the main window moved / resized without a drag. Wait until it's quiet and no mouse button is down
    /// (a drag ends with mouse up, which fixes it anyway), then snap. At most once a second.
    private func snapSoon(_ wid: CGWindowID, after: TimeInterval = 0.6) {
        snapWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.isMain(wid), NSEvent.pressedMouseButtons == 0 else { return }   // button down: mouse up snaps
            if let t = self.lastSnap[wid], Date().timeIntervalSince(t) < 1 {                      // too soon: try again when allowed
                self.snapSoon(wid, after: 1.05 - Date().timeIntervalSince(t)); return }
            self.fixAll(.deferred, only: [wid])
        }
        snapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }

    private func runDeferred() {
        guard !deferred.isEmpty else { return }
        let ids = deferred
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.fixAll(.deferred, only: ids) }
    }

    /// One pos → size → pos set (gate: 1-32 ms). No retry loop: Ghostty snaps to its cell grid, accept what it gives.
    @discardableResult private func apply(_ el: AXUIElement, wid: CGWindowID, _ r: CGRect, why: String) -> Bool {
        ourMove[wid] = Date().addingTimeInterval(0.3)
        let t0 = Date()
        let a = axSetPos(el, r.origin), b = axSetSize(el, r.size), c = axSetPos(el, r.origin)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        if a != .success || b != .success || c != .success { Log.w("room: move wid \(wid) failed \(a.rawValue)/\(b.rawValue)/\(c.rawValue) (\(why))"); return false }
        Log.w("room: wid \(wid) → \(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))×\(Int(r.height)) in \(ms) ms (\(why))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {    // Stage Manager / macOS tiling may fight us: log only
            if let now = axFrame(el), !RoomMath.close(now, r, tol: 40) {
                Log.w("room: wid \(wid) frame didn't stick (now \(Int(now.minX)),\(Int(now.minY)) \(Int(now.width))×\(Int(now.height))); Stage Manager or tiling?")
            }
        }
        return true
    }

    /// Forget windows that are gone (window ids get reused).
    private func pruneGone(_ apps: [NSRunningApplication]) {
        let pids = Set(apps.map { $0.processIdentifier })
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return }
        var live = Set<CGWindowID>()
        for w in list where pids.contains((w[kCGWindowOwnerPID as String] as? Int32) ?? -1) {
            if let n = w[kCGWindowNumber as String] as? UInt32 { live.insert(n) }
        }
        if live.isEmpty { return }                           // CG gave nothing: keep state
        let before = full.count
        full = full.filter { live.contains($0.key) }
        lastFrame = lastFrame.filter { live.contains($0.key) }
        nativeFails = nativeFails.filter { live.contains($0.key) }
        deferred = deferred.filter { live.contains($0) }
        ourMove = ourMove.filter { $0.value > Date() }
        lastSnap = lastSnap.filter { live.contains($0.key) }
        snapMisses = snapMisses.filter { live.contains($0.key) }
        if full.count != before { onChange?() }
    }

    // MARK: sw1 full screen
    /// ⌃⌘F: toggle "fill the work area under both bars" for the focused Ghostty window.
    func toggleFocused() {
        guard let el = focusedWindow() else { Log.w("room: ⌃⌘F but no focused Ghostty window"); return }
        if !onBarScreen(el) {                                 // other screen: give it the normal macOS full screen (we ate the key)
            let on = axBool(el, "AXFullScreen")
            AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, on ? kCFBooleanFalse : kCFBooleanTrue)
            return
        }
        toggleFull(el)
    }

    func toggleFull(_ el: AXUIElement) {
        guard active, let wid = axWid(el) else { Log.w("room: full screen toggle skipped (bar off, no Accessibility or no window id)"); return }
        if isMain(wid) {                                      // 0.7.1: always snapped; native full screen just comes back to it
            if axBool(el, "AXFullScreen") { catchNative(el, wid: wid) } else { fixAll(.switched, only: [wid]) }
            return
        }
        if axBool(el, "AXFullScreen") { catchNative(el, wid: wid); return }
        if let back = full[wid] {
            let target = RoomMath.pushDown(frame: back, work: workAreaAX) ?? back
            if apply(el, wid: wid, target, why: "full off") { full.removeValue(forKey: wid); lastFrame[wid] = target; onChange?() }
        } else {
            let keep = axFrame(el) ?? lastFrame[wid] ?? defaultFrame()
            let target = RoomMath.fill(work: workAreaAX)
            if apply(el, wid: wid, target, why: "full on") { full[wid] = keep; lastFrame[wid] = target; onChange?() }
        }
    }

    /// No normal frame known (window opened in full screen): two thirds of the work area, centered.
    private func defaultFrame() -> CGRect { let w = workAreaAX; return w.insetBy(dx: w.width / 6, dy: w.height / 6) }

    /// macOS full screen turned on (green button, menu, Ghostty keybind): leave it, then fill / restore.
    private func catchNative(_ el: AXUIElement, wid: CGWindowID) {
        guard active, !catching.contains(wid), (nativeFails[wid] ?? 0) < 2 else { return }
        catching.insert(wid)
        Log.w("room: wid \(wid) went macOS full screen → sw1 full screen")
        let r = AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, kCFBooleanFalse)
        if r != .success { Log.w("room: wid \(wid) leave full screen failed \(r.rawValue)") }
        let t0 = Date()
        func poll() {
            if !axBool(el, "AXFullScreen") {
                // let the exit animation finish, then place it (one extra set if the animation overwrote us)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let self else { return }
                    self.catching.remove(wid); self.nativeFails[wid] = nil
                    self.toggleFull(el)
                    guard self.full[wid] != nil else { return }
                    let want = RoomMath.fill(work: self.workAreaAX)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        guard let self, let now = axFrame(el), !RoomMath.close(now, want, tol: RoomMath.cellTol) else { return }
                        self.apply(el, wid: wid, want, why: "full on (after animation)")
                    }
                }
                return
            }
            if Date().timeIntervalSince(t0) > 1.5 {
                catching.remove(wid); nativeFails[wid, default: 0] += 1
                Log.w("room: wid \(wid) wouldn't leave macOS full screen (try \(nativeFails[wid]!) of 2)"); return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { poll() }
    }

    // MARK: ⌃⌘F key tap: own thread, tiny callback (flags only, no AX), so a busy main thread never stalls typing
    private func makeTap() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let cb: CGEventTapCallBack = { _, type, ev, refcon in
            guard let refcon else { return Unmanaged.passUnretained(ev) }
            let me = Unmanaged<Room>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                DispatchQueue.main.async { Log.w("room: key tap was switched off (\(type.rawValue)), on again") }
                return Unmanaged.passUnretained(ev)
            }
            guard type == .keyDown else { return Unmanaged.passUnretained(ev) }
            me.tapLock.lock(); me._lastKey = Date(); let armed = me._armed && me._ghosttyFront; me.tapLock.unlock()
            let f = ev.flags
            let isCtlCmdF = ev.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_F)
                && f.contains(.maskControl) && f.contains(.maskCommand) && !f.contains(.maskAlternate) && !f.contains(.maskShift)
            guard isCtlCmdF, armed else { return Unmanaged.passUnretained(ev) }
            if ev.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async { me.toggleFocused() } }
            return nil                                        // eaten: Ghostty never sees it, no macOS full-screen Space
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                        eventsOfInterest: mask, callback: cb, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            Log.w("room: ⌃⌘F key tap not allowed; full screen caught through AX only (a short macOS animation shows)")
            if monitors.count < 2, let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] _ in self?.noteKey() }) { monitors.append(m) }   // typing guard fallback
            return
        }
        tap = t
        let src = CFMachPortCreateRunLoopSource(nil, t, 0)
        let th = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        th.name = "sw1.keytap"; th.qualityOfService = .userInteractive
        tapThread = th; th.start()
        Log.w("room: ⌃⌘F key tap on")
    }

    // MARK: AX observers (own ones; FocusTracker keeps its own)
    func attach(_ pid: pid_t) {
        guard observers[pid] == nil, AXIsProcessTrusted() else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, element, note, refcon in
            guard let refcon else { return }
            let me = Unmanaged<Room>.fromOpaque(refcon).takeUnretainedValue()
            let n = note as String
            DispatchQueue.main.async { me.event(n, element) }
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let o = obs else { Log.w("room: observer for \(pid) failed"); return }
        let appEl = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        let names = [kAXWindowCreatedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification, kAXFocusedWindowChangedNotification]
        var okN = 0
        for n in names {
            let r = AXObserverAddNotification(o, appEl, n as CFString, me)
            if r == .success || r == .notificationAlreadyRegistered { okN += 1 } else { Log.w("room: \(n) on pid \(pid) failed \(r.rawValue)") }
        }
        let tries = attachTries[pid, default: 0] + 1; attachTries[pid] = tries
        // all four, or (after 3 tries, e.g. Ghostty still starting) at least the window-created one + one more
        guard okN == names.count || (tries >= 3 && okN >= 2) else { Log.w("room: pid \(pid) only \(okN)/4 watched, retry on next activation"); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observers[pid] = o
    }

    func detach(_ pid: pid_t) {
        if let o = observers.removeValue(forKey: pid) { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes) }
        attachTries[pid] = nil
        if ghosttyApps().filter({ $0.processIdentifier != pid && !$0.isTerminated }).isEmpty {   // Ghostty gone: window ids will be reused
            let had = !full.isEmpty
            full.removeAll(); lastFrame.removeAll(); deferred.removeAll(); catching.removeAll(); nativeFails.removeAll(); ourMove.removeAll(); lastSnap.removeAll(); snapMisses.removeAll()
            if had { onChange?() }
        }
    }

    private func event(_ n: String, _ el: AXUIElement) {
        switch n {
        case kAXWindowCreatedNotification:
            guard active, let wid = axWid(el), isStandard(el) else { return }
            // fix it at once (may flash one frame); Ghostty restoring old frames on launch comes this way too
            fix(el, wid: wid, why: .newWindow, focused: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.fixAll(.newWindow, only: [wid]) }   // Ghostty sets its frame late sometimes
        case kAXWindowMovedNotification, kAXWindowResizedNotification:
            guard let wid = axWid(el) else { return }
            if let until = ourMove[wid], until > Date() { return }   // our own move
            if active, axBool(el, "AXFullScreen") { if onBarScreen(el) { catchNative(el, wid: wid) }; return }
            if active, isMain(wid), Date() > settleUntil { snapSoon(wid); return }   // 0.7.1 (drags: mouse up does it)
            // The user moved or resized a sw1-full window by hand: it isn't full any more (not while macOS moves windows itself)
            if full[wid] != nil, !catching.contains(wid), Date() > settleUntil, let f = axFrame(el), !RoomMath.close(f, workAreaAX, tol: RoomMath.cellTol) {
                full.removeValue(forKey: wid); onChange?()
            }
            // drags are fixed on mouse up (never mid-drag)
        case kAXFocusedWindowChangedNotification:
            runDeferred()
        default: break
        }
    }
}
