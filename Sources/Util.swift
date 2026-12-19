// Util.swift — shared helpers: AX reads/writes, private window + Space calls, logging, time.
// Nothing here talks to the network.
import AppKit
import ApplicationServices

// MARK: private calls (all used by the gate tests on macOS 15.6.1; wrapped so a failure = "unknown", never a crash)
@_silgen_name("_AXUIElementGetWindow") func _AXUIElementGetWindow(_ e: AXUIElement, _ w: UnsafeMutablePointer<CGWindowID>) -> AXError
@_silgen_name("CGSMainConnectionID") func CGSMainConnectionID() -> Int32
@_silgen_name("CGSCopySpacesForWindows") func CGSCopySpacesForWindows(_ cid: Int32, _ mask: Int32, _ wids: CFArray) -> CFArray?
@_silgen_name("CGSGetActiveSpace") func CGSGetActiveSpace(_ cid: Int32) -> Int
@_silgen_name("CGSCopyManagedDisplaySpaces") func CGSCopyManagedDisplaySpaces(_ cid: Int32) -> CFArray?

let GHOSTTY_ID = "com.mitchellh.ghostty"
let CID = CGSMainConnectionID()

// MARK: time
func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

// MARK: log (~/Library/Logs/Sw1tcher/sw1tcher.log, trimmed at 2 MB; never titles of other apps, only Ghostty)
enum Log {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Sw1tcher")
    static let url = dir.appendingPathComponent("sw1tcher.log")
    static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss.SSS"; return f }()
    static let ready: Bool = { (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil }()
    static func w(_ s: String) {
        let line = "\(fmt.string(from: Date())) \(s)\n"
        if ProcessInfo.processInfo.environment["SW1_STDOUT"] != nil { print(line, terminator: "") }
        _ = ready
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!)
            let big = h.offsetInFile > 2_000_000
            h.closeFile()
            if big {   // keep one old copy instead of dropping the log
                let old = dir.appendingPathComponent("sw1tcher.1.log")
                try? FileManager.default.removeItem(at: old); try? FileManager.default.moveItem(at: url, to: old)
            }
        } else { try? line.write(to: url, atomically: true, encoding: .utf8) }
    }
}

// MARK: AX
func axAttr(_ el: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?; return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}
func axString(_ el: AXUIElement, _ name: String) -> String? { axAttr(el, name) as? String }
func axBool(_ el: AXUIElement, _ name: String) -> Bool { (axAttr(el, name) as? Bool) ?? false }
func axWid(_ el: AXUIElement) -> CGWindowID? { var w: CGWindowID = 0; return _AXUIElementGetWindow(el, &w) == .success && w != 0 ? w : nil }
func axPos(_ el: AXUIElement) -> CGPoint? {
    guard let v = axAttr(el, kAXPositionAttribute) else { return nil }
    var p = CGPoint.zero; return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}
func axSize(_ el: AXUIElement) -> CGSize? {
    guard let v = axAttr(el, kAXSizeAttribute) else { return nil }
    var s = CGSize.zero; return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}
func axFrame(_ el: AXUIElement) -> CGRect? { guard let p = axPos(el), let s = axSize(el) else { return nil }; return CGRect(origin: p, size: s) }
@discardableResult func axSetPos(_ el: AXUIElement, _ p: CGPoint) -> AXError {
    var q = p; return AXUIElementSetAttributeValue(el, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &q)!)
}
@discardableResult func axSetSize(_ el: AXUIElement, _ s: CGSize) -> AXError {
    var q = s; return AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &q)!)
}
func axChildren(_ el: AXUIElement) -> [AXUIElement] { (axAttr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }

// MARK: Spaces
struct SpaceInfo { var desktop: Int?; var fullScreen: Bool }
/// Map of managed Space id → desktop number (1-based among normal desktops on its display; full-screen Spaces → 0).
func spaceTable() -> (map: [Int: SpaceInfo], active: Set<Int>) {
    var map: [Int: SpaceInfo] = [:]; var active = Set<Int>()
    guard let displays = CGSCopyManagedDisplaySpaces(CID) as? [[String: Any]] else { return (map, active) }
    for d in displays {
        var n = 0
        for s in (d["Spaces"] as? [[String: Any]]) ?? [] {
            guard let id = (s["ManagedSpaceID"] as? Int) ?? (s["id64"] as? Int) else { continue }
            let type = (s["type"] as? Int) ?? 0
            if type == 0 { n += 1; map[id] = SpaceInfo(desktop: n, fullScreen: false) }
            else { map[id] = SpaceInfo(desktop: 0, fullScreen: true) }
        }
        if let cur = d["Current Space"] as? [String: Any], let id = (cur["ManagedSpaceID"] as? Int) ?? (cur["id64"] as? Int) { active.insert(id) }
    }
    return (map, active)
}
func spacesOf(_ wid: CGWindowID) -> [Int] { (CGSCopySpacesForWindows(CID, 7, [wid] as CFArray) as? [Int]) ?? [] }

// MARK: Ghostty processes
func ghosttyApps() -> [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: GHOSTTY_ID) }

// MARK: title cleaning (spinners, ✳, counters) — used for matching and the 2-letter chip
func cleanTitle(_ raw: String) -> String {
    var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // leading status glyphs Claude Code / shells put in titles: ✳ ✻ ✽ ✶ · braille spinners ⠋… · ● ○
    let lead = CharacterSet(charactersIn: "✳✻✽✶✢·•●○◐◓◑◒⏺*").union(CharacterSet(charactersIn: "\u{2800}"..."\u{28FF}"))
    // 0.4.3: ANY leading emoji / symbol too: Ghostty puts "🔔 " in front on a tmux bell (Claude asking), which broke
    // "#S · #W — #h" parsing (no tmux, folder "~", needs-you never shown). Letters, digits, "~", "/", "." etc. stay.
    func junk(_ s: Unicode.Scalar) -> Bool {
        if lead.contains(s) || s == " " || s == "\u{00A0}" { return true }
        switch s.properties.generalCategory {
        case .otherSymbol, .modifierSymbol, .nonspacingMark, .enclosingMark, .format, .privateUse: return true
        default: return s.properties.isEmojiPresentation
        }
    }
    while let f = t.unicodeScalars.first, junk(f) { t.unicodeScalars.removeFirst() }
    // trailing counters like " (3)" or " — 12"
    if let r = t.range(of: #"\s*[\(\[]\d+[\)\]]$"#, options: .regularExpression) { t.removeSubrange(r) }
    return t.trimmingCharacters(in: .whitespaces)
}

// MARK: shell (short commands only, with a timeout)
@discardableResult func sh(_ path: String, _ args: [String], timeout: Double = 5) -> (Int32, String) {
    // 0.7.3: no readabilityHandler (it leaked an fd per call: ~2,500 open pipes in 11 min, then ps / tmux /
    // Haiku all failed, cards went missing, "no client on sw1" opened extra Ghostty windows). Now: raw pipe, one
    // reader thread reads to EOF, both ends closed on every path.
    var fds: [Int32] = [0, 0]
    guard pipe(&fds) == 0 else { return (-1, "pipe failed \(errno)") }
    let rd = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true), wr = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    p.standardOutput = wr; p.standardError = wr; p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { try? rd.close(); try? wr.close(); return (-1, "\(error)") }
    try? wr.close()                                        // parent's write end: EOF comes when the child (and its kids) exit
    var data = Data(); let done = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .utility).async { data = (try? rd.readToEnd()) ?? Data(); done.signal() }   // reads while it runs (big output can't stall it)
    if done.wait(timeout: .now() + timeout) == .timedOut {
        if p.isRunning { p.terminate() }
        if done.wait(timeout: .now() + 1) == .timedOut { kill(p.processIdentifier, SIGKILL); _ = done.wait(timeout: .now() + 1) }
        try? rd.close(); return (-2, "timeout")
    }
    try? rd.close()
    let t0 = Date(); while p.isRunning && Date().timeIntervalSince(t0) < 1 { usleep(5_000) }
    let s = String(decoding: data, as: UTF8.self)          // 0.7.1.1: lossy. One cut multi-byte char in any ps line used to make the WHOLE output "" (= "ps gave nothing")
    return (p.isRunning ? -2 : p.terminationStatus, s)
}

import SystemConfiguration
/// Computer name without a network lookup (Host.current() can block on DNS).
func computerName() -> String { (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? ProcessInfo.processInfo.hostName }

/// 0.4.2: a tmux pane folder for the title bar. Any /Users/<name> home becomes "~" (remote panes come over ssh with that Mac's home).
func tmuxFolder(_ s: String) -> String {
    let h = homePath(s)
    if h.hasPrefix("~") { return h }
    let p = s.split(separator: "/", omittingEmptySubsequences: false)
    if p.count >= 3 && p[0].isEmpty && p[1] == "Users" && !p[2].isEmpty { return "~" + (p.count > 3 ? "/" + p[3...].joined(separator: "/") : "") }
    return s
}

func homePath(_ s: String) -> String {
    let h = FileManager.default.homeDirectoryForCurrentUser.path
    return s.hasPrefix(h) ? "~" + s.dropFirst(h.count) : s
}
