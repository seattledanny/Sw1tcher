// Focus.swift — focus + change tracking. Gate v2: in one Ghostty process AX fires FocusedWindowChanged AND
// MainWindowChanged (a tab switch shows up as MainWindowChanged); between apps only app activation fires;
// a desktop change only shows as NSWorkspace.activeSpaceDidChange → rescan (AX sees the new Space now).
import AppKit
import ApplicationServices

final class FocusTracker {
    let model: Model
    private var observers: [pid_t: AXObserver] = [:]
    private var scanPending = false
    private var tokens: [NSObjectProtocol] = []

    init(model: Model) { self.model = model }

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        tokens.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.bundleIdentifier == GHOSTTY_ID { self.attach(app.processIdentifier); self.readFocus(app.processIdentifier) }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == GHOSTTY_ID else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.attach(app.processIdentifier); self?.scan("launch") }
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.bundleIdentifier == GHOSTTY_ID else { return }
            self?.detach(app.processIdentifier); self?.scan("terminate")
        })
        tokens.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // let the Space settle, then list what AX sees there (CG lags ~100 ms after changes: gate v2 8d)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.scan("space"); if let p = NSWorkspace.shared.frontmostApplication, p.bundleIdentifier == GHOSTTY_ID { self?.readFocus(p.processIdentifier) } }
        })
        for app in ghosttyApps() { attach(app.processIdentifier) }
        scan("start")
        if let p = NSWorkspace.shared.frontmostApplication, p.bundleIdentifier == GHOSTTY_ID { readFocus(p.processIdentifier) }
    }

    /// Coalesce bursts (title spinners, window creation) into one scan.
    func scan(_ why: String) {
        if scanPending { return }
        scanPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.scanPending = false; self?.model.scan(reason: why) }
    }

    func readFocus(_ pid: pid_t) {
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.4)
        guard let fw = axAttr(appEl, kAXFocusedWindowAttribute) else { return }
        let wid = axWid(fw as! AXUIElement)
        if let w = wid, model.widToEntry[w] == nil { model.scan(reason: "focus-new") }
        model.focused(wid: wid)
    }

    func attach(_ pid: pid_t) {
        guard observers[pid] == nil, AXIsProcessTrusted() else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, element, note, refcon in
            guard let refcon else { return }
            let me = Unmanaged<FocusTracker>.fromOpaque(refcon).takeUnretainedValue()
            var pid: pid_t = 0; AXUIElementGetPid(element, &pid)
            let n = note as String
            DispatchQueue.main.async { me.event(n, pid: pid) }
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let o = obs else { Log.w("focus: observer for \(pid) failed"); return }
        let appEl = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        var okCount = 0
        for n in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification,
                  kAXTitleChangedNotification, kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification] {
            let r = AXObserverAddNotification(o, appEl, n as CFString, me)
            if r == .success || r == .notificationAlreadyRegistered { okCount += 1 } else { Log.w("focus: \(n) on pid \(pid) failed \(r.rawValue)") }
        }
        guard okCount >= 2 else { Log.w("focus: pid \(pid) not watched (retry on next activation)"); return }   // don't store a dead observer
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
        observers[pid] = o
        Log.w("focus: watching Ghostty pid \(pid)")
    }

    func detach(_ pid: pid_t) {
        if let o = observers.removeValue(forKey: pid) { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
    }

    private func event(_ n: String, pid: pid_t) {
        switch n {
        case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { readFocus(pid) }
            scan("focus")
        default:
            scan(n)
        }
    }
}
