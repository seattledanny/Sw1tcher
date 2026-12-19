// front_tests.swift — the 0.4.1 "bars only while Ghostty is in front" rule. Build: tools/test.sh
import Foundation
var fpass = 0, ffail = 0
func fok(_ c: Bool, _ n: String) { if c { fpass += 1 } else { ffail += 1; print("FAIL: \(n)") } }
@main struct FT { static func main() {
    Config.shared = Config()
    let G = "com.mitchellh.ghostty", me: Int32 = 500
    fok(barsUp(frontBundle: G, frontPid: 101, ownPid: me, ghosttyId: G) == true, "Ghostty in front = bars up")
    fok(barsUp(frontBundle: G, frontPid: 202, ownPid: me, ghosttyId: G) == true, "a 2nd Ghostty process (a second Ghostty copy) = bars up")
    fok(barsUp(frontBundle: "com.google.Chrome", frontPid: 303, ownPid: me, ghosttyId: G) == false, "Chrome in front = bars down")
    fok(barsUp(frontBundle: "com.spotify.client", frontPid: 304, ownPid: me, ghosttyId: G) == false, "Spotify in front = bars down")
    fok(barsUp(frontBundle: "com.example.sw1tcher", frontPid: me, ownPid: me, ghosttyId: G) == true, "Sw1tcher itself in front = bars up (no flicker)")
    fok(barsUp(frontBundle: nil, frontPid: me, ownPid: me, ghosttyId: G) == true, "Sw1tcher with no bundle id (dev build) = bars up")
    fok(barsUp(frontBundle: nil, frontPid: nil, ownPid: me, ghosttyId: G) == nil, "no front app for a moment = keep as is")
    fok(barsUp(frontBundle: "com.mitchellh.ghostty.debug", frontPid: 9, ownPid: me, ghosttyId: G) == false, "look-alike bundle id = down")
    // 0.4.3 Mission Control
    fok(missionControlState("AXExposeShowAllWindows") == true, "MC open (F3 / 4-finger up / open -a Mission Control) = on")
    fok(missionControlState("AXExposeShowFrontWindows") == true, "App Exposé = on")
    fok(missionControlState("AXExposeExit") == false, "MC closed = off")
    fok(missionControlState("AXExposeShowDesktop") == nil && missionControlState("AXFocusedWindowChanged") == nil, "other Dock notes = ignored")
    fok(MC_NOTES.allSatisfy { missionControlState($0) != nil }, "every watched note has a meaning")
    fok(barsVisible(frontUp: true, missionControl: false), "Ghostty front, no MC = bars")
    fok(!barsVisible(frontUp: true, missionControl: true), "Ghostty front + MC = no bars")
    fok(!barsVisible(frontUp: false, missionControl: false), "Chrome front = no bars (0.4.2)")
    fok(!barsVisible(frontUp: false, missionControl: true), "MC ends into Chrome = stays hidden")
    // 0.4.7 ⌥← / ⌥→ stepping
    let o = ["p1", "a", "b", "c"]          // pin first, then hot → cold
    fok(stepTarget(order: o, from: "a", dir: 1) == "b", "→ = next block")
    fok(stepTarget(order: o, from: "a", dir: -1) == "p1", "← from first window = pin (pins are normal blocks)")
    fok(stepTarget(order: o, from: "c", dir: 1) == "p1", "→ past the last block wraps to the first")
    fok(stepTarget(order: o, from: "p1", dir: -1) == "c", "← past the first block wraps to the last (overflow too)")
    fok(stepTarget(order: o, from: nil, dir: 1) == "p1" && stepTarget(order: o, from: "zz", dir: -1) == "c", "no current: → first, ← last")
    fok(stepTarget(order: [], from: "a", dir: 1) == nil, "no blocks = nothing to do")
    fok(stepTarget(order: ["a"], from: "a", dir: 1) == "a" && stepTarget(order: ["a"], from: "a", dir: -1) == "a", "one block = stays")
    fok(frozenOrder(["c", "a", "b"], live: ["a", "b", "c"]) == ["c", "a", "b"], "frozen order holds while the live one reorders")
    fok(frozenOrder(["c", "a", "b"], live: ["d", "a", "c"]) == ["c", "a", "d"], "gone window dropped, new window at the end")
    fok(stepKeysWanted(barShown: true, barsUp: true), "bars up = ⌥ arrows ours")
    fok(!stepKeysWanted(barShown: true, barsUp: false), "Chrome front / Mission Control = ⌥ arrows stay normal")
    fok(!stepKeysWanted(barShown: false, barsUp: true), "bar hidden by setting = ⌥ arrows stay normal")
    fok(STEP_COMMIT_S == 1.5, "commit after 1.5 s with no step")
    // 0.4.7 levels under the Dock
    let L = panelLevels(dock: 20)
    fok(L.bars < 20 && L.popups < 20, "bars + pop-ups under the Dock (20)")
    fok(L.bars > 3 && L.popups > 3, "still above floating (3) Ghostty windows")
    fok(L.popups > L.bars, "Jump / hover / tab above the bars")
    fok(L.popups < 24, "under the main menu (24) and its menus (101)")
    // 0.4.8 ⌥Q close (press twice)
    fok(closeKey(armed: nil, armedAgo: 0, current: "w1") == .arm("w1"), "1st ⌥Q arms the front window")
    fok(closeKey(armed: "w1", armedAgo: 0.6, current: "w1") == .fire("w1"), "2nd ⌥Q within 1.5 s closes")
    fok(closeKey(armed: "w1", armedAgo: 1.5, current: "w1") == .fire("w1"), "2nd ⌥Q at exactly 1.5 s still closes")
    fok(closeKey(armed: "w1", armedAgo: 1.6, current: "w2") == .arm("w2"), "too late = arms again (front window)")
    fok(closeKey(armed: "w1", armedAgo: 0.3, current: "w2") == .fire("w1"), "armed one closes even if focus moved")
    fok(closeKey(armed: nil, armedAgo: 0, current: nil) == .none, "no front window = nothing")
    // 0.5.1 toggles (Search button, ⌥Space, Cards button) + the close-then-reopen race guard
    fok(panelToggle(isOpen: false, autoClosedAgoMs: nil) == .open, "toggle: closed (never auto-closed) → open")
    fok(panelToggle(isOpen: true, autoClosedAgoMs: nil) == .close, "toggle: open → 2nd press closes")
    fok(panelToggle(isOpen: true, autoClosedAgoMs: 50) == .close, "toggle: open always closes, whatever the guard says")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: 0) == .stay, "race: panel closed itself 0 ms before the button click → stays closed")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: 120) == .stay, "race: closed itself 120 ms ago (same click) → stays closed")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: 399) == .stay, "race: 399 ms = still the same click")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: 400) == .open, "race: 400 ms later = a new click → opens")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: 5000) == .open, "long after a self-close → opens")
    fok(panelToggle(isOpen: false, autoClosedAgoMs: -5) == .open, "clock went back: don't block opening")
    // sequence: open → user clicks the button again → panel loses focus first (auto close at t=1000) → button at t=1030
    do {
        // the click outside closes it (stamp t=1000), the same click lands on the button at t=1030
        let open = false, closedAt: Int64 = 1000
        let r = panelToggle(isOpen: open, autoClosedAgoMs: 1030 - closedAt)
        fok(r == .stay, "race sequence: focus-loss close then the same click on the button = stays closed (no reopen)")
        // a real second click later reopens
        fok(panelToggle(isOpen: open, autoClosedAgoMs: 1800 - closedAt) == .open, "race sequence: next real click opens again")
    }
    fok(closeToast(name: "build", machine: Config.local, tmux: true, chat: true) == "⌥Q again to close build (saves first)", "0.6.0: local tmux + chat = wrap-up first")
    fok(closeToast(name: "notes", machine: Config.remote, tmux: true, chat: true) == "⌥Q again to close notes (saves first)", "0.6.0: remote chat = wrap-up first too")
    fok(closeToast(name: "zsh", machine: Config.remote, tmux: true, chat: false) == "⌥Q again to close zsh (disconnects)", "remote, no chat = disconnects")
    fok(closeToast(name: "zsh", machine: Config.local, tmux: true, chat: false) == "⌥Q again to close zsh", "local tmux, no chat = plain")
    fok(closeToast(name: "zsh", machine: Config.local, tmux: false, chat: true) == "⌥Q again to close zsh", "plain window = plain")
    fok(nextHottest([("a", 5), ("b", 9), ("c", nil)], closed: "b") == "a", "next hottest skips the closed one")
    fok(nextHottest([("a", nil), ("b", 9)], closed: "b") == "a", "never-focused still counts when it's all that's left")
    fok(nextHottest([("b", 9)], closed: "b") == nil, "last window closed = none")
    print("front tests: \(fpass) pass, \(ffail) fail"); exit(ffail == 0 ? 0 : 1)
} }
