// script_tests.swift — 0.4.5 Ghostty tab jump by raw Apple Events to ONE pid. Builds descriptors only: never sends
// an event, nothing on screen.
import AppKit
import Carbon
var spass = 0, sfail = 0
func sok(_ c: Bool, _ n: String) { if c { spass += 1 } else { sfail += 1; print("FAIL: \(n)") } }
@main struct ST { static func main() {
    sok(fourCC("Gtrm") == 0x4774_726D && fourCC("Ghst") == 0x4768_7374, "four-char codes")
    // codes match Ghostty.sdef (Ghostty 1.4.0); checked against the file when it's installed
    let sdef = (try? String(contentsOfFile: "/Applications/Ghostty.app/Contents/Resources/Ghostty.sdef", encoding: .utf8)) ?? ""
    if !sdef.isEmpty {
        for c in ["\"ID  \"", "\"Gtrm\"", "\"Gtty\"", "\"Gtab\"", "\"Gwnd\"", "\"GhstFcus\"", "\"GhstSlTb\"", "\"GhstAcWn\""] { sok(sdef.contains("code=\(c)"), "sdef has \(c)") }
    } else { print("script tests: Ghostty.sdef not here, code check skipped") }
    // tty of every terminal
    let s = propSpec(GC.tty, of: everySpec(GC.terminal))
    sok(s.descriptorType == DescType(typeObjectSpecifier), "property spec is an object specifier")
    sok(s.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == GC.tty, "…of property tty")
    let from = s.forKeyword(AEKeyword(keyAEContainer))
    let allSeld = from?.forKeyword(AEKeyword(keyAEKeyData))
    sok(from?.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == GC.terminal && allSeld?.descriptorType == DescType(typeAbsoluteOrdinal)
        && allSeld?.data == withUnsafeBytes(of: OSType(kAEAll)) { Data($0) }, "…of EVERY terminal (absolute ordinal 'all ', not an enum)")
    let byId = idSpec(GC.window, "w-12")
    sok(byId.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formUniqueID) && byId.forKeyword(AEKeyword(keyAEKeyData))?.stringValue == "w-12", "window by Ghostty id")
    sok(eventErrorOutcome(-1728, pid: 1) == .none && eventErrorOutcome(-1743, pid: 1) == .denied && eventErrorOutcome(-600, pid: 7) == .failed("error -600 pid 7"), "one error mapping (reply or thrown)")
    sok(tabIndex(names: [["⠋ 4 · claude — Mac"]], title: "✳ 4 · claude — Mac")! == (1, 1), "title match ignores spinner glyphs")
    sok(from?.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == DescType(typeNull), "…of the application (null container)")
    let tab = indexSpec(GC.tab, 3, of: indexSpec(GC.window, 2))
    sok(tab.forKeyword(AEKeyword(keyAEKeyData))?.int32Value == 3 && tab.forKeyword(AEKeyword(keyAEContainer))?.forKeyword(AEKeyword(keyAEKeyData))?.int32Value == 2, "tab 3 of window 2")
    // replies
    sok(terminalIndex(ttys: ["/dev/ttys024"], tty: "/dev/ttys016") == nil, "second Ghostty process: no such tty → next pid")
    sok(terminalIndex(ttys: ["/dev/ttys001", "/dev/ttys016", "/dev/ttys020"], tty: "/dev/ttys016") == 2, "main Ghostty: terminal 2")
    sok(terminalIndex(ttys: ["/dev/ttys016", "/dev/ttys016"], tty: "/dev/ttys016") == nil, "same tty twice = ambiguous")
    sok(tabIndex(names: [["a", "4 · tw0 — Mac"], ["b"]], title: "4 · tw0 — Mac")! == (1, 2), "title → window 1 tab 2")
    sok(tabIndex(names: [["x"], ["x"]], title: "x") == nil && tabIndex(names: [], title: "x") == nil, "title twice / no windows = none")
    let l = NSAppleEventDescriptor.list(); let w1 = NSAppleEventDescriptor.list()
    w1.insert(NSAppleEventDescriptor(string: "t1"), at: 1); w1.insert(NSAppleEventDescriptor(string: "t2"), at: 2); l.insert(w1, at: 1)
    sok(nestedStrings(l) == [["t1", "t2"]] && strings(w1) == ["t1", "t2"], "nested reply lists parsed")
    // which pid
    sok(pidOrder(own: 65972, all: [1077, 65972]) == [65972, 1077], "window's own Ghostty pid first")
    sok(pidOrder(own: nil, all: [1077, 65972]) == [1077, 65972] && pidOrder(own: 5, all: [1077]) == [1077], "no / dead pid = every Ghostty pid")
    sok(scriptOutcome(result: nil, errorNumber: -1743) == .denied && scriptOutcome(result: nil, errorNumber: -1744) == .denied, "Automation off = denied")
    print("script tests: \(spass) pass, \(sfail) fail"); exit(sfail == 0 ? 0 : 1)
} }
