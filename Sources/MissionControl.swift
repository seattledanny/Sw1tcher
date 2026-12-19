// MissionControl.swift — 0.4.3: watch the Dock for Mission Control / App Exposé (AX notifications, AX is already on).
// Re-attaches when the Dock restarts. Rule + names in Front.swift.
import AppKit
import ApplicationServices

final class MissionControlWatch {
    var onChange: ((Bool) -> Void)?
    private var obs: AXObserver?
    private var pid: pid_t = 0

    func start() {
        attach()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.dock" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self?.attach() }
            }
        }
    }

    func attach() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { Log.w("mission control: no Dock process"); return }
        if dock.processIdentifier == pid, obs != nil { return }
        if let o = obs { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes); obs = nil }
        pid = dock.processIdentifier
        var o: AXObserver?
        let cb: AXObserverCallback = { _, _, note, ref in
            guard let ref else { return }
            let me = Unmanaged<MissionControlWatch>.fromOpaque(ref).takeUnretainedValue()
            if let on = missionControlState(note as String) { DispatchQueue.main.async { me.onChange?(on) } }
        }
        guard AXObserverCreate(pid, cb, &o) == .success, let o else { Log.w("mission control: AX observer failed for Dock \(pid)"); return }
        let app = AXUIElementCreateApplication(pid)
        let ref = Unmanaged.passUnretained(self).toOpaque()
        let ok = MC_NOTES.filter { AXObserverAddNotification(o, app, $0 as CFString, ref) == .success }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        obs = o
        Log.w("mission control: watching Dock \(pid), \(ok.count)/\(MC_NOTES.count) notifications (\(ok.joined(separator: ",")))")
    }
}
