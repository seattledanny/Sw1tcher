import AppKit
import WebKit

/// 0.7.6 Skin Studio ("The Workbench"): a normal window with ui/studio.html.
/// The page builds a whole skin recipe; "save" posts {a:"studioSave", skin:{...}} and the app writes it to the skins folder.
final class StudioWindow: NSObject, WKScriptMessageHandler, NSWindowDelegate {
    private var win: NSWindow?
    var onMessage: (([String: Any]) -> Void)?
    var isOpen: Bool { win != nil }

    func show() {
        if let w = win { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("ui") else { return }
        let cfg = WKWebViewConfiguration(), uc = WKUserContentController()
        uc.add(self, name: "sw1"); cfg.userContentController = uc
        let scr = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let w = min(1312, scr.width - 40), h = min(860, scr.height - 40)
        let win = NSWindow(contentRect: NSRect(x: scr.midX - w / 2, y: scr.midY - h / 2, width: w, height: h),
                           styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        win.title = "Skin Studio"; win.isReleasedWhenClosed = false; win.delegate = self
        win.minSize = NSSize(width: 1000, height: 640)
        let web = WKWebView(frame: win.contentView?.bounds ?? .zero, configuration: cfg)
        web.autoresizingMask = [.width, .height]
        win.contentView?.addSubview(web)
        web.loadFileURL(dir.appendingPathComponent("studio.html"), allowingReadAccessTo: dir)
        self.win = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        Log.w("studio: open")
    }
    func close() { win?.close() }
    func windowWillClose(_ n: Notification) {
        (win?.contentView?.subviews.first as? WKWebView)?.configuration.userContentController.removeScriptMessageHandler(forName: "sw1")
        win = nil; Log.w("studio: closed")
    }
    func userContentController(_ uc: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let d = m.body as? [String: Any] else { return }
        if (d["a"] as? String) == "error" { Log.w("page studio error: \(d["msg"] as? String ?? "")"); return }
        onMessage?(d)
    }
}
