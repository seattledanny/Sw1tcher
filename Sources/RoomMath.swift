// RoomMath.swift — pure geometry for V11 push-down + sw1 full screen (no AppKit, no AX: the no-GUI tests compile it).
// Coordinates: AX = top-left origin at the primary screen's top-left (y grows down). AppKit = bottom-left (y grows up).
import CoreGraphics

enum RoomMath {
    static let minSize = CGSize(width: 360, height: 200)

    /// AppKit rect → AX rect (flip with the primary screen height).
    static func toAX(_ r: CGRect, primaryH: CGFloat) -> CGRect { CGRect(x: r.minX, y: primaryH - r.maxY, width: r.width, height: r.height) }
    /// AX rect → AppKit rect.
    static func toAppKit(_ r: CGRect, primaryH: CGFloat) -> CGRect { CGRect(x: r.minX, y: primaryH - r.maxY, width: r.width, height: r.height) }

    /// Work area (AppKit): the screen's visible frame minus `reserve` points taken from its top by our bars.
    static func workArea(visible v: CGRect, reserve: CGFloat) -> CGRect {
        let r = max(0, min(reserve, v.height - minSize.height))
        return CGRect(x: v.minX, y: v.minY, width: v.width, height: v.height - r)
    }

    /// V10 §9 + V11 §2: a window whose top is above the work-area top moves down to it (x, width, height kept).
    /// If its bottom would leave the work area, it gets shorter: it ends at the work-area bottom (the work area itself
    /// is never under min height, see workArea). nil = nothing to do. All AX coords. 1 pt slack (rounding).
    static func pushDown(frame f: CGRect, work w: CGRect) -> CGRect? {
        guard f.minY < w.minY - 1 else { return nil }
        return CGRect(x: f.minX, y: w.minY, width: f.width, height: min(f.height, w.height))
    }

    /// One Ghostty cell row/column of slack when comparing frames (Ghostty snaps sizes to its cell grid).
    static let cellTol: CGFloat = 30

    /// sw1 full screen = the whole work area, edge to edge.
    static func fill(work w: CGRect) -> CGRect { w }

    /// 0.7.1: the main Ghostty window (the one showing tmux "sw1") sits right under the title bar: top edge = work-area
    /// top, full width, down to the work-area bottom (Dock / screen bottom). Same rect as sw1 full screen.
    static func snap(work w: CGRect) -> CGRect { w }
    /// Is it snapped? Top-left within 1 pt (no gap, no overlap); size within one cell (Ghostty may round to its grid).
    static func isSnapped(_ f: CGRect, work w: CGRect) -> Bool {
        abs(f.minX - w.minX) <= 1 && abs(f.minY - w.minY) <= 1 && abs(f.width - w.width) <= cellTol && abs(f.height - w.height) <= cellTol
    }

    /// Is the window's center on this screen (AX rects)?
    static func onScreen(_ f: CGRect, screenAX s: CGRect) -> Bool { s.contains(CGPoint(x: f.midX, y: f.midY)) }

    /// Two frames are "the same" within `tol` points (Ghostty snaps to its cell grid).
    static func close(_ a: CGRect, _ b: CGRect, tol: CGFloat = 24) -> Bool {
        abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol
    }
}
