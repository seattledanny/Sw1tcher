// GhosttyScript.swift — fast jump to a Ghostty TAB through Ghostty 1.4's scripting (Ghostty.sdef).
// 0.4.4: AppleScript by bundle id. 0.4.5: TWO Ghostty processes can share the bundle id (main Ghostty + a second
// copy of the app, e.g. a renamed Ghostty.app for one host) and a bundle-id target reached only one of them ("none" on every jump). Now: raw
// Apple Events sent to ONE Ghostty pid (the target window's owner first, then the others), never by name / bundle id.
// tty path: get `tty of every terminal` → focus terminal N. Title path: get `name of every tab of every window` →
// select tab J of window I + activate window I. One serial queue, never the main thread. Window menu stays the fallback.
// Needs Automation permission for Ghostty (one macOS prompt). Nothing leaves the Mac.
import AppKit
import Carbon

enum ScriptOutcome: Equatable { case ok, none, denied, failed(String) }

/// Error number → outcome. -1743 = not allowed (Automation off), -1744 = would need consent, -600/-609 = process gone.
func scriptOutcome(result: String?, errorNumber: Int?) -> ScriptOutcome {
    if let n = errorNumber {
        if n == -1743 || n == -1744 { return .denied }
        return .failed("error \(n)")
    }
    return result == "ok" ? .ok : .none
}

/// Four-char code → OSType ("Gtrm" → 'Gtrm').
func fourCC(_ s: String) -> OSType { s.utf8.prefix(4).reduce(0) { ($0 << 8) | OSType($1) } }

/// Ghostty.sdef codes (Gtrm terminal, Gtty tty, Gtab tab, Gwnd window, events GhstFcus / GhstSlTb / GhstAcWn).
enum GC {
    static let terminal = fourCC("Gtrm"), tty = fourCC("Gtty"), tab = fourCC("Gtab"), window = fourCC("Gwnd"), name = fourCC("pnam"), id = fourCC("ID  ")
    static let suite = fourCC("Ghst"), focus = fourCC("Fcus"), selectTab = fourCC("SlTb"), activateWindow = fourCC("AcWn")
}

/// Object specifier: `<want> <form> <seld> of <from>` (from nil = the application).
func objSpec(want: OSType, form: OSType, seld: NSAppleEventDescriptor, from: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
    let r = NSAppleEventDescriptor.record()
    r.setDescriptor(NSAppleEventDescriptor(typeCode: want), forKeyword: AEKeyword(keyAEDesiredClass))
    r.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
    r.setDescriptor(seld, forKeyword: AEKeyword(keyAEKeyData))
    r.setDescriptor(from ?? NSAppleEventDescriptor.null(), forKeyword: AEKeyword(keyAEContainer))
    return r.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? r
}
/// "every X": formAbsolutePosition with an ABSOLUTE ORDINAL 'all ' (typeAbsoluteOrdinal, not an enum: review 0.4.5).
func everySpec(_ cls: OSType, of from: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
    var all = OSType(kAEAll)
    let seld = NSAppleEventDescriptor(descriptorType: DescType(typeAbsoluteOrdinal), bytes: &all, length: 4) ?? NSAppleEventDescriptor(enumCode: OSType(kAEAll))
    return objSpec(want: cls, form: OSType(formAbsolutePosition), seld: seld, from: from)
}
/// By Ghostty's stable id ('ID  '): indexes can shift between two events (select tab reorders windows).
func idSpec(_ cls: OSType, _ id: String, of from: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
    objSpec(want: cls, form: OSType(formUniqueID), seld: NSAppleEventDescriptor(string: id), from: from)
}
/// Error number from either place (reply or thrown) → outcome. -1728 = no such object = "not in this process".
func eventErrorOutcome(_ n: Int, pid: Int32) -> ScriptOutcome {
    if n == -1743 || n == -1744 { return .denied }
    if n == -1728 { return .none }
    return .failed("error \(n) pid \(pid)")
}
func indexSpec(_ cls: OSType, _ i: Int, of from: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
    objSpec(want: cls, form: OSType(formAbsolutePosition), seld: NSAppleEventDescriptor(int32: Int32(i)), from: from)
}
func propSpec(_ prop: OSType, of from: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
    objSpec(want: OSType(cProperty), form: OSType(formPropertyID), seld: NSAppleEventDescriptor(typeCode: prop), from: from)
}

/// 1-based index of the ONE terminal with this tty (nil = none or ambiguous).
func terminalIndex(ttys: [String], tty: String) -> Int? {
    let hits = ttys.indices.filter { ttys[$0] == tty }
    return hits.count == 1 ? hits[0] + 1 : nil
}
/// (window, tab), 1-based, of the ONE tab with this exact name in this process (nil = none or ambiguous).
func tabIndex(names: [[String]], title: String) -> (window: Int, tab: Int)? {
    var hits: [(Int, Int)] = []
    let want = cleanTitle(title)      // spinner / bell glyphs differ between our copy and Ghostty's live name
    for (w, tabs) in names.enumerated() { for (t, n) in tabs.enumerated() where cleanTitle(n) == want { hits.append((w + 1, t + 1)) } }
    return hits.count == 1 ? hits[0] : nil
}
/// Reply list → strings (nested one level for "of every window").
func strings(_ d: NSAppleEventDescriptor?) -> [String] {
    guard let d else { return [] }
    if d.descriptorType != DescType(typeAEList) { return d.stringValue.map { [$0] } ?? [] }
    return d.numberOfItems == 0 ? [] : (1...d.numberOfItems).map { d.atIndex($0)?.stringValue ?? "" }
}
func nestedStrings(_ d: NSAppleEventDescriptor?) -> [[String]] {
    guard let d, d.descriptorType == DescType(typeAEList), d.numberOfItems > 0 else { return [] }
    return (1...d.numberOfItems).map { strings(d.atIndex($0)) }
}

/// Which Ghostty pids to try: the window's own first, then the rest (a saved tab after a restart has no pid).
func pidOrder(own: Int32?, all: [Int32]) -> [Int32] {
    guard let o = own, all.contains(o) else { return all }
    return [o] + all.filter { $0 != o }
}

final class GhosttyScript {
    private let q = DispatchQueue(label: "sw1.ghostty-script", qos: .userInteractive)        // events go out from here only
    private let permQ = DispatchQueue(label: "sw1.ghostty-permission", qos: .utility)      // permission checks / the one prompt
    private let lock = NSLock()
    private var _allowed = false, _denied = false, _asked = false, _gen = 0
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    var ready: Bool { locked { _allowed } }
    var denied: Bool { locked { _denied } }
    var onNote: ((String) -> Void)?

    /// TCC is per app (bundle id): any running Ghostty pid answers for all of them. No pid running = "Ghostty not running".
    private func check(ask: Bool) -> OSStatus {
        guard let p = ghosttyApps().first?.processIdentifier else { return OSStatus(procNotFound) }
        return AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(processIdentifier: p).aeDesc, typeWildCard, typeWildCard, ask)
    }
    private func apply(_ st: OSStatus, log: Bool) {
        let wasDenied = denied
        locked { _allowed = st == noErr; _denied = st == OSStatus(errAEEventNotPermitted) }
        if log || (denied && !wasDenied) {
            let word = st == noErr ? "allowed" : st == OSStatus(errAEEventWouldRequireUserConsent) ? "not asked yet (macOS asks on the first tab jump)"
                : st == OSStatus(errAEEventNotPermitted) ? "OFF (tab jumps use the Window menu)" : st == OSStatus(procNotFound) ? "Ghostty not running" : "status \(st)"
            Log.w("ghostty-script: Automation for Ghostty = \(word) (Ghostty pids \(ghosttyApps().map { $0.processIdentifier }))")
        }
        if denied && !wasDenied {
            DispatchQueue.main.async { self.onNote?("Fast tab jumps are off: allow Sw1tcher to control Ghostty in Privacy & Security › Automation") }
        }
    }
    func logPermission() { permQ.async { self.apply(self.check(ask: false), log: true) } }

    /// Not ready: the caller uses the Window menu NOW; here, re-check quietly and ask macOS once (own queue: nothing replays).
    func refresh() {
        permQ.async {
            let st = self.check(ask: false)
            self.apply(st, log: false)
            if st == OSStatus(errAEEventWouldRequireUserConsent), !self.locked({ self._asked }) {
                self.locked { self._asked = true }
                Log.w("ghostty-script: asking macOS for Automation (Ghostty), fast tab jumps after you allow it")
                self.apply(self.check(ask: true), log: true)
            }
        }
    }

    /// For each Ghostty pid (own first): tty, then the tab title. done(on main) = outcome + the pid that took it.
    /// Only the newest jump runs (older queued ones are dropped).
    func jump(tty: String?, title: String, ownPid: Int32?, done: @escaping (ScriptOutcome, Int32?) -> Void) {
        let my = locked { () -> Int in _gen += 1; return _gen }
        let pids = pidOrder(own: ownPid, all: ghosttyApps().map { $0.processIdentifier })
        q.async {
            var out: ScriptOutcome = .none, used: Int32?
            for p in pids {
                guard self.locked({ self._gen == my && self._allowed }) else { break }
                if let t = tty { out = self.byTTY(pid: p, tty: t) }
                if out != .ok, out != .denied, !title.isEmpty { out = self.byTitle(pid: p, title: title) }
                if out == .ok { used = p; break }
                if out == .denied { break }
            }
            if out == .denied { self.apply(OSStatus(errAEEventNotPermitted), log: false) }
            DispatchQueue.main.async { done(out, used) }
        }
    }
    func cancelPending() { locked { _gen += 1 } }

    /// 0.5.4 reopen: a new tab in this Ghostty's front window = `perform action "new_tab" on (focused terminal of selected
    /// tab of front window)` (the way that works; a shell hook may make its tmux session). No window = a new window.
    /// Sent to ONE pid (the main Ghostty, never a second copy). done on main.
    func newTab(pid: Int32, done: @escaping (ScriptOutcome) -> Void) {
        if !ready { refresh() }
        q.async {
            guard self.ready else { DispatchQueue.main.async { done(.denied) }; return }
            let front = objSpec(want: OSType(cProperty), form: OSType(formPropertyID), seld: NSAppleEventDescriptor(typeCode: fourCC("GFWn")))
            let term = propSpec(fourCC("GTfT"), of: propSpec(fourCC("GWsT"), of: front))
            var (_, e) = self.send(pid, GC.suite, fourCC("PfAc"), NSAppleEventDescriptor(string: "new_tab"), extra: [(fourCC("GonT"), term)], timeout: 4)
            if e == ScriptOutcome.none {                       // -1728: no front window → a new window (it runs ghostty-tmux too)
                Log.w("ghostty-script: no front window in pid \(pid), new window instead")
                e = self.send(pid, GC.suite, fourCC("NWin"), nil, timeout: 4).1
            }
            // review: a slow reply (-1712 timeout) may still have made the tab: the caller polls tmux for it either way
            if case .failed(let why)? = e, why.hasPrefix("error -1712") { Log.w("ghostty-script: new tab reply timed out, checking tmux anyway"); e = nil }
            if e == nil { self.activate(pid) }
            DispatchQueue.main.async { done(e ?? .ok) }
        }
    }

    // MARK: raw events to ONE pid (queue `q` only)
    private func get(_ pid: Int32, _ spec: NSAppleEventDescriptor) -> (NSAppleEventDescriptor?, ScriptOutcome?) {
        send(pid, OSType(kAECoreSuite), OSType(kAEGetData), spec)
    }
    private func byTTY(pid: Int32, tty: String) -> ScriptOutcome {
        let every = everySpec(GC.terminal)
        let (r, e) = get(pid, propSpec(GC.tty, of: every)); if let e { return e }
        let (ri, ie) = get(pid, propSpec(GC.id, of: every)); if let ie { return ie }
        let ids = strings(ri)
        guard let i = terminalIndex(ttys: strings(r), tty: tty), i <= ids.count, !ids[i - 1].isEmpty else { return .none }
        if let fe = send(pid, GC.suite, GC.focus, idSpec(GC.terminal, ids[i - 1])).1 { return fe }
        activate(pid); return .ok
    }
    private func byTitle(pid: Int32, title: String) -> ScriptOutcome {
        let wins = everySpec(GC.window)
        let (r, e) = get(pid, propSpec(GC.name, of: everySpec(GC.tab, of: wins))); if let e { return e }
        let (rw, we) = get(pid, propSpec(GC.id, of: wins)); if let we { return we }
        let (rt, te) = get(pid, propSpec(GC.id, of: everySpec(GC.tab, of: wins))); if let te { return te }
        let wids = strings(rw), tids = nestedStrings(rt)
        guard let (w, t) = tabIndex(names: nestedStrings(r), title: title), w <= wids.count, w <= tids.count, t <= tids[w - 1].count else { return .none }
        let win = idSpec(GC.window, wids[w - 1])
        if let ae = send(pid, GC.suite, GC.activateWindow, win).1 { return ae }                       // window first, then its tab
        if let se = send(pid, GC.suite, GC.selectTab, idSpec(GC.tab, tids[w - 1][t - 1], of: win)).1 { return se }
        activate(pid); return .ok
    }
    private func activate(_ pid: Int32) {
        guard let a = NSRunningApplication(processIdentifier: pid) else { return }
        DispatchQueue.main.async { if #available(macOS 14.0, *) { NSApp.yieldActivation(to: a); a.activate() } else { a.activate(options: [.activateIgnoringOtherApps]) } }
    }
    /// One event to one pid, wait ≤ 0.5 s for the reply. (result, nil) or (nil, error outcome).
    private func send(_ pid: Int32, _ cls: OSType, _ id: OSType, _ direct: NSAppleEventDescriptor?,
                      extra: [(OSType, NSAppleEventDescriptor)] = [], timeout: TimeInterval = 0.5) -> (NSAppleEventDescriptor?, ScriptOutcome?) {
        let ev = NSAppleEventDescriptor.appleEvent(withEventClass: cls, eventID: id, targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                                                   returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let d = direct { ev.setDescriptor(d, forKeyword: AEKeyword(keyDirectObject)) }
        for (k, v) in extra { ev.setParam(v, forKeyword: AEKeyword(k)) }
        do {
            let reply = try ev.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
            if let n = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, n != 0 { return (nil, eventErrorOutcome(Int(n), pid: pid)) }
            return (reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject)), nil)
        } catch {
            return (nil, eventErrorOutcome((error as NSError).code, pid: pid))
        }
    }
}
