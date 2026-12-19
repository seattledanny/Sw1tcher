// Front.swift — 0.4.1 change: the button bar + title bar show ONLY while Ghostty is the front app.
// Any Ghostty process counts (a second copy of Ghostty.app runs its own). Sw1tcher itself counts too (its setup window,
// alerts, Settings): no flicker when our own things take focus. Our panels are non-activating, so opening Jump / tab /
// card / hover never changes the front app at all. Pure rule here (tests/front_tests.swift); the wiring is in App.swift.
import Foundation

/// true = bars up, false = bars down, nil = no answer (no front app for a moment): keep what is showing.
func barsUp(frontBundle: String?, frontPid: Int32?, ownPid: Int32, ghosttyId: String) -> Bool? {
    guard let pid = frontPid else { return nil }
    if pid == ownPid { return true }
    return frontBundle == ghosttyId
}

// 0.4.3: Mission Control / App Exposé hides the bars and every Sw1tcher panel; they come back when it
// closes, only if Ghostty is still in front (0.4.2 rule). Two independent ways, so one failing doesn't show the bars
// over Mission Control: (1) the panels are `.transient` (AppKit: "hidden by Exposé"; was `.stationary` = "stays visible,
// unaffected by Exposé" = the bug); (2) the Dock's Exposé AX notifications (same signal yabai uses) fade them + log.

/// Dock AX notification → Mission Control on (true) / off (false) / not ours (nil).
func missionControlState(_ note: String) -> Bool? {
    switch note {
    case "AXExposeShowAllWindows", "AXExposeShowFrontWindows": return true     // Mission Control (F3, 4-finger up) / App Exposé
    case "AXExposeExit": return false
    default: return nil
    }
}
let MC_NOTES = ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeExit"]

/// The bars show only when BOTH hold.
func barsVisible(frontUp: Bool, missionControl: Bool) -> Bool { frontUp && !missionControl }

/// 0.5.1: the Search button, ⌥Space and the Cards button are toggles: press again = close.
/// Race guard: if the panel just closed ITSELF (focus loss / click outside) as part of the same click that hits the
/// button, that click must not reopen it. `autoClosedAgoMs` = ms since the panel closed itself (nil = never).
enum PanelToggle: Equatable { case open, close, stay }
let toggleGuardMs: Int64 = 400
func panelToggle(isOpen: Bool, autoClosedAgoMs: Int64?) -> PanelToggle {
    if isOpen { return .close }
    if let ago = autoClosedAgoMs, ago >= 0, ago < toggleGuardMs { return .stay }
    return .open
}

// 0.4.7: ⌥← / ⌥→ step through the bar blocks (previous / next) and jump at once. Keys are ours ONLY
// while the bars are up (Carbon hot keys registered then, unregistered when they go down), so in Chrome etc. ⌥ arrows
// stay word-jump; in Ghostty we take them over. The bar order is FROZEN while stepping: the window you
// land on doesn't fly to the far left until you let go of ⌥ (or 1.5 s with no step). Pins count as normal blocks.

/// The ⌥ arrows are ours only while the bar is on (setting) and up (Ghostty / Sw1tcher in front, no Mission Control).
func stepKeysWanted(barShown: Bool, barsUp: Bool) -> Bool { barShown && barsUp }

/// Next block id in the frozen order, wrapping at both ends. Not in the order (or nothing yet): → = first, ← = last.
func stepTarget(order: [String], from: String?, dir: Int) -> String? {
    guard !order.isEmpty else { return nil }
    guard let f = from, let i = order.firstIndex(of: f) else { return dir >= 0 ? order[0] : order[order.count - 1] }
    let n = order.count
    return order[((i + dir) % n + n) % n]
}

/// The order the bar shows while stepping: the frozen one (gone windows dropped), new windows at the end.
func frozenOrder(_ frozen: [String], live: [String]) -> [String] {
    let have = Set(live), was = Set(frozen)
    return frozen.filter { have.contains($0) } + live.filter { !was.contains($0) }
}

/// Seconds with no step before the stepped order is committed (normal hot → cold reorder).
let STEP_COMMIT_S = 1.5

// 0.4.7: the Dock (left, auto-hide) must slide OVER the bars. Levels as raw numbers
// (kCGDockWindowLevel = 20, floating = 3, main menu = 24, menus = 101): bars just under the Dock, our pop-ups one
// above the bars, both still above normal and floating Ghostty windows, and under the menu bar and its menus.
func panelLevels(dock: Int) -> (bars: Int, popups: Int) { (dock - 2, dock - 1) }

// 0.4.8: ⌥Q = close the front Ghostty window (the one the title bar shows), the WHOLE window (⌘W
// already closes tabs). Only while the bars are up (same Carbon hot-key switch as the ⌥ arrows); in Ghostty it takes
// over zsh ESC-q push-line. Safety: press twice. 1st ⌥Q arms (bar toast + red edge on the block) for 1.5 s,
// 2nd ⌥Q inside 1.5 s closes (same path as the card's Close). Any other key or click cancels. After closing, the next
// hottest window comes forward, so the bars stay up.

let CLOSE_ARM_S = 1.5

enum CloseKey: Equatable { case arm(String), fire(String), none }

/// What one ⌥Q press does. Armed and still fresh = close the armed window (even if focus moved); else arm the front one.
func closeKey(armed: String?, armedAgo: Double, current: String?) -> CloseKey {
    if let a = armed, armedAgo >= 0, armedAgo <= CLOSE_ARM_S { return .fire(a) }
    if let c = current { return .arm(c) }
    return .none
}

/// The armed toast. Local tmux = closing may end the session (destroy-unattached).
/// Remote windows only detach: the chat keeps running on the remote Mac.
/// 0.6.0: a chat in tmux (either Mac) gets the wrap-up first, like ✕.
func closeToast(name: String, machine: String, tmux: Bool, chat: Bool) -> String {
    let base = "⌥Q again to close \(name)"
    if tmux && chat { return base + " (saves first)" }
    if machine == Config.remote { return base + " (disconnects)" }
    return base
}

/// After a close: the next hottest live window (most recently focused), never the closed one. Nil = none left.
func nextHottest(_ items: [(id: String, lastFocused: Int64?)], closed: String) -> String? {
    items.filter { $0.id != closed }
         .max { ($0.lastFocused ?? Int64.min) < ($1.lastFocused ?? Int64.min) }?.id
}
