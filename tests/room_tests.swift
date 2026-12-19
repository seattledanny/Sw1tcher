// room_tests.swift — no-GUI checks for RoomMath (V11 push-down + sw1 full screen). Build: tools/test.sh
import CoreGraphics
var pass = 0, fail = 0
func ok(_ c: Bool, _ name: String) { if c { pass += 1 } else { fail += 1; print("FAIL: \(name)") } }

@main struct RT { static func main() {
    // laptop-ish primary screen 1512×982, notch menu bar 32, Dock hidden: visible frame = 0,0 1512×950 (AppKit)
    let primaryH: CGFloat = 982
    let visible = CGRect(x: 0, y: 0, width: 1512, height: 950)
    let workAK = RoomMath.workArea(visible: visible, reserve: 36 + 72)
    ok(workAK == CGRect(x: 0, y: 0, width: 1512, height: 842), "work area = visible minus both bars")
    let work = RoomMath.toAX(workAK, primaryH: primaryH)
    ok(work.minY == 140, "notch: work top in AX = 32 + 36 + 72 = 140 (got \(work.minY))")
    ok(RoomMath.toAppKit(work, primaryH: primaryH) == workAK, "flip round-trips")
    ok(RoomMath.workArea(visible: visible, reserve: 0) == visible, "bar off: work area = visible frame")
    ok(RoomMath.workArea(visible: visible, reserve: 5000).height == RoomMath.minSize.height, "silly reserve never leaves less than min height")

    // below the bars: no change (also within 1 pt slack)
    ok(RoomMath.pushDown(frame: CGRect(x: 100, y: 200, width: 800, height: 500), work: work) == nil, "window below the bars: no-op")
    ok(RoomMath.pushDown(frame: CGRect(x: 100, y: 139.5, width: 800, height: 500), work: work) == nil, "1 pt slack: no-op")

    // under the bars, fits: moved down, height + x + width kept
    let m = RoomMath.pushDown(frame: CGRect(x: 120, y: 40, width: 800, height: 500), work: work)
    ok(m == CGRect(x: 120, y: 140, width: 800, height: 500), "move down, x/width/height kept (got \(String(describing: m)))")

    // under the bars, bottom would leave the work area: shrink to fit
    let s = RoomMath.pushDown(frame: CGRect(x: 0, y: 32, width: 1512, height: 950), work: work)
    ok(s == CGRect(x: 0, y: 140, width: 1512, height: 842), "shrink when bottom would go off (got \(String(describing: s)))")
    ok(s!.maxY <= work.maxY, "shrunk window ends at the work-area bottom")

    // tiny work area: never under min height, never taller than the area
    let tinyWork = CGRect(x: 0, y: 140, width: 1000, height: 150)
    let t = RoomMath.pushDown(frame: CGRect(x: 10, y: 50, width: 400, height: 600), work: tinyWork)
    ok(t?.height == 150, "tiny area: height capped at the area (got \(String(describing: t?.height)))")
    let roomy = CGRect(x: 0, y: 140, width: 1000, height: 700)
    let u = RoomMath.pushDown(frame: CGRect(x: 10, y: 50, width: 400, height: 900), work: roomy)
    ok(u == CGRect(x: 10, y: 140, width: 400, height: 700), "tall window shrinks to the area")
    ok(RoomMath.pushDown(frame: CGRect(x: 10, y: 0, width: 400, height: 120), work: work)?.height == 120, "short window keeps its own height")

    // fill = whole work area, edge to edge
    ok(RoomMath.fill(work: work) == work, "full screen fills the work area")
    ok(RoomMath.fill(work: work).minY == 140 && RoomMath.fill(work: work).width == 1512, "fill starts under both bars, full width")

    // second screen to the right: on-screen test by window center
    let scr = RoomMath.toAX(CGRect(x: 0, y: 0, width: 1512, height: 982), primaryH: primaryH)
    ok(RoomMath.onScreen(CGRect(x: 100, y: 100, width: 400, height: 300), screenAX: scr), "window on the bar's screen")
    ok(!RoomMath.onScreen(CGRect(x: 1700, y: 100, width: 400, height: 300), screenAX: scr), "window on another screen: untouched")
    ok(RoomMath.close(CGRect(x: 0, y: 140, width: 800, height: 497), CGRect(x: 0, y: 140, width: 800, height: 500)), "cell-grid size counts as the same")

    // 0.7.1 main window snap: right under the title bar, full width, to the work-area bottom
    ok(RoomMath.snap(work: work) == work, "snap = the whole work area")
    ok(RoomMath.isSnapped(work, work: work), "exactly there = snapped")
    ok(RoomMath.isSnapped(CGRect(x: 0, y: 140.5, width: 1512, height: 830), work: work), "cell-grid short height still snapped")
    ok(!RoomMath.isSnapped(CGRect(x: 0, y: 142, width: 1512, height: 842), work: work), "2 pt gap under the title bar = not snapped")
    ok(!RoomMath.isSnapped(CGRect(x: 0, y: 120, width: 1512, height: 862), work: work), "under the title bar (overlap) = not snapped")
    ok(!RoomMath.isSnapped(CGRect(x: 40, y: 140, width: 1472, height: 842), work: work), "moved right = not snapped")
    ok(!RoomMath.isSnapped(CGRect(x: 0, y: 140, width: 1100, height: 842), work: work), "narrower = not snapped")
    ok(!RoomMath.isSnapped(CGRect(x: 0, y: 140, width: 1512, height: 600), work: work), "shorter than the work area = not snapped")

    print("room tests: \(pass) pass, \(fail) fail")
    if fail > 0 { exit(1) }
} }
import Foundation
