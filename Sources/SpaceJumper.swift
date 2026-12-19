// SpaceJumper.swift — focus a window anywhere: this desktop, another desktop, or a full-screen Space.
// stage-plan "Cross-Space jumping" (after gate v2): AX can't see other Spaces, so:
//   same Space   → AXRaise + activate (3-12 ms in the gates)
//   other Space  → 1) focus by window id (private SkyLight calls, the technique AltTab uses; macOS then switches Space)
//                  2) fallback, public API: press the window's item in Ghostty's Window menu (unique title only)
//                  3) both fail → say so, never land on the wrong window
// Every jump is verified: the focused window id must be the target within 1 s.
import AppKit
import ApplicationServices

// SkyLight is a private framework (not in the SDK): look the two calls up at run time. Missing = use the public fallback.
private typealias SetFrontFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32
private typealias PostRecordFn = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> Int32
private let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
private let slpsSetFront: SetFrontFn? = dlsym(skyLight, "_SLPSSetFrontProcessWithOptions").map { unsafeBitCast($0, to: SetFrontFn.self) }
private let slpsPostRecord: PostRecordFn? = dlsym(skyLight, "SLPSPostEventRecordTo").map { unsafeBitCast($0, to: PostRecordFn.self) }
@_silgen_name("GetProcessForPID") func _GetProcessForPID(_ pid: pid_t, _ psn: UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

enum JumpResult { case ok(ms: Int, how: String), failed(String) }

final class SpaceJumper {
    var privateAllowed = true            // sw1 menu setting; off = Window-menu path only

    var script: GhosttyScript?           // 0.4.4: Ghostty AppleScript, primary path for background / saved tabs

    func jump(_ e: Entry, axEl: AXUIElement?, tty: String? = nil, done: @escaping (JumpResult) -> Void) {
        // 0.4.4: a background tab (AX lists only the selected tab) or a saved tab (no id): Ghostty's own script first
        if axEl == nil, e.wid == nil || e.here, let s = script, !s.ready { s.refresh() }   // Window menu this time; ask macOS once
        if axEl == nil, e.wid == nil || e.here, let s = script, s.ready {
            let t0 = CFAbsoluteTimeGetCurrent()
            var finished = false
            let fallback = { [weak self] in self?.jumpOld(e, axEl: axEl, done: done) }
            s.jump(tty: tty, title: e.title, ownPid: e.pid) { [weak self] out, used in
                guard let self, !finished else { return }
                finished = true
                guard out == .ok, let pid = used else { Log.w("jump: ghostty-script \(out) (tried Ghostty pids \(ghosttyApps().map { $0.processIdentifier })), Window menu instead"); fallback(); return }
                let how = "ghostty-script pid \(pid)"
                if let wid = e.wid { self.verify(wid: wid, pid: pid, t0: t0, how: how) { r in if case .ok = r { done(r) } else { fallback() } } }
                else { done(.ok(ms: Int((CFAbsoluteTimeGetCurrent() - t0) * 1000), how: how)) }
            }
            // the first jump may wait on the macOS Automation prompt: never hold the jump for it
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if !finished { finished = true; s.cancelPending(); Log.w("jump: ghostty-script slow (over 1.5 s), Window menu instead"); fallback() }
            }
            return
        }
        jumpOld(e, axEl: axEl, done: done)
    }

    private func jumpOld(_ e: Entry, axEl: AXUIElement?, done: @escaping (JumpResult) -> Void) {
        if e.wid == nil {   // 0.4.3: a saved background tab with no window id yet: Ghostty's Window menu by title (any Ghostty process)
            let t0 = CFAbsoluteTimeGetCurrent()
            for a in ghosttyApps() where pressWindowMenu(title: e.title, pid: a.processIdentifier) || pressWindowMenu(tmuxLike: e.title, pid: a.processIdentifier) {
                if #available(macOS 14.0, *) { NSApp.yieldActivation(to: a); a.activate() } else { a.activate(options: [.activateIgnoringOtherApps]) }
                done(.ok(ms: Int((CFAbsoluteTimeGetCurrent() - t0) * 1000), how: "Window menu (saved tab)")); return
            }
            done(.failed("Couldn't find that tab")); return
        }
        guard let wid = e.wid, let pid = e.pid ?? ghosttyApps().first?.processIdentifier else { done(.failed("window is gone")); return }
        let t0 = CFAbsoluteTimeGetCurrent()
        if let el = axEl {                                  // same Space: the plain way
            raise(el, pid: pid)
            verify(wid: wid, pid: pid, t0: t0, how: "raise") { r in
                if case .ok = r { done(r) } else { self.offSpace(e, wid: wid, pid: pid, t0: t0, done: done) }
            }
            return
        }
        offSpace(e, wid: wid, pid: pid, t0: t0, done: done)
    }

    private func offSpace(_ e: Entry, wid: CGWindowID, pid: pid_t, t0: CFAbsoluteTime, done: @escaping (JumpResult) -> Void) {
        if privateAllowed && focusByID(wid: wid, pid: pid) {
            verify(wid: wid, pid: pid, t0: t0, how: "window id") { r in
                if case .ok = r { done(r) } else { self.menuPath(e, wid: wid, pid: pid, t0: t0, done: done) }
            }
        } else { menuPath(e, wid: wid, pid: pid, t0: t0, done: done) }
    }

    private func menuPath(_ e: Entry, wid: CGWindowID, pid: pid_t, t0: CFAbsoluteTime, done: @escaping (JumpResult) -> Void) {
        guard pressWindowMenu(title: e.title, pid: pid) else {
            done(.failed(e.desktopNum.map { $0 == 0 ? "It's full screen, couldn't jump" : "On Desktop \($0), couldn't jump" } ?? "Couldn't jump")); return
        }
        verify(wid: wid, pid: pid, t0: t0, how: "Window menu") { r in
            if case .ok = r { done(r) } else { done(.failed(e.desktopNum.map { "On Desktop \($0), couldn't jump" } ?? "Couldn't jump")) }
        }
    }

    func raise(_ el: AXUIElement, pid: pid_t) {
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(el, kAXMainAttribute as CFString, kCFBooleanTrue)
        if let app = NSRunningApplication(processIdentifier: pid) {
            if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app); app.activate() } else { app.activate(options: [.activateIgnoringOtherApps]) }
        }
    }

    /// Private: bring the process front with this exact window, then make it key (two event records).
    func focusByID(wid: CGWindowID, pid: pid_t) -> Bool {
        guard let setFront = slpsSetFront, let post = slpsPostRecord else { Log.w("jump: SkyLight calls not found"); return false }
        var psn = ProcessSerialNumber()
        guard _GetProcessForPID(pid, &psn) == noErr else { return false }
        guard setFront(&psn, wid, 0x200 /* userGenerated */) == 0 else { return false }
        var w = wid
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8; bytes[0x3a] = 0x10
        withUnsafeBytes(of: &w) { raw in for i in 0..<4 { bytes[0x3c + i] = raw[i] } }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01; _ = post(&psn, &bytes)
        bytes[0x08] = 0x02; _ = post(&psn, &bytes)
        return true
    }

    /// Public fallback: Ghostty › Window › <title>. Only when exactly one item has that title.
    /// 0.4.3: a saved tab's title is old (tmux #W drifts): the ONE Window-menu item with the same tmux session + host.
    func pressWindowMenu(tmuxLike title: String, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard parseTmuxTitle(title) != nil, let bar = axAttr(app, kAXMenuBarAttribute) else { return false }
        guard let win = axChildren(bar as! AXUIElement).first(where: { axString($0, kAXTitleAttribute) == "Window" }), let menu = axChildren(win).first else { return false }
        let items = axChildren(menu).filter { sameTmuxPlace(axString($0, kAXTitleAttribute) ?? "", title) }
        guard items.count == 1 else { return false }
        return AXUIElementPerformAction(items[0], kAXPressAction as CFString) == .success
    }
    func pressWindowMenu(title: String, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = axAttr(app, kAXMenuBarAttribute) else { return false }
        let barEl = bar as! AXUIElement
        guard let win = axChildren(barEl).first(where: { axString($0, kAXTitleAttribute) == "Window" }),
              let menu = axChildren(win).first else { return false }
        let want = cleanTitle(title)
        let items = axChildren(menu).filter { cleanTitle(axString($0, kAXTitleAttribute) ?? "") == want }
        guard items.count == 1 else { return false }
        return AXUIElementPerformAction(items[0], kAXPressAction as CFString) == .success
    }

    /// Poll every 50 ms up to 1 s: Ghostty frontmost and its focused window = target.
    private func verify(wid: CGWindowID, pid: pid_t, t0: CFAbsoluteTime, how: String, done: @escaping (JumpResult) -> Void) {
        var tries = 0
        func check() {
            tries += 1
            let appEl = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(appEl, 0.3)
            let fw = (axAttr(appEl, kAXFocusedWindowAttribute)).flatMap { axWid($0 as! AXUIElement) }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            if front && fw == wid {
                if how != "raise", let el = axAttr(appEl, kAXFocusedWindowAttribute) { AXUIElementPerformAction(el as! AXUIElement, kAXRaiseAction as CFString) }
                done(.ok(ms: Int((CFAbsoluteTimeGetCurrent() - t0) * 1000), how: how)); return
            }
            if tries >= 20 { done(.failed("focus didn't land (\(how))")); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: check)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: check)
    }
}
