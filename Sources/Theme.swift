// Theme.swift — 0.7.0 skins: the theme files (schema sw1tcher-theme/1) from the app + ~/.config/sw1tcher/skins,
// Match Ghostty (reads the Ghostty config + its theme file), custom skins saved from ui/skin.html.
// Nothing here talks to the network. Pure parts are free functions (tests/theme_tests.swift).
import Foundation
import CoreServices

// MARK: fixed order (index.json): group order + item order inside a group. Files that exist win;
// anything not listed sorts after, by name. User skins = "My skins", always last.
let THEME_GROUPS = ["Signature", "Classic terminal", "Dark warm", "Cool", "Neon / synth", "Retro CRT", "Light"]
let THEME_ORDER = ["dark-red", "dark-red-ember", "ghostty-match", "dictate", "agent-board", "night-shift",
                   "gruvbox-dark", "solarized-dark", "monokai", "one-dark", "dracula", "nord",
                   "kanagawa-dragon", "everforest", "rose-pine", "catppuccin-mocha", "copper-booth",
                   "tokyo-night", "night-owl", "ayu-dark", "github-dark", "oceanic-next", "glacier",
                   "synthwave-84", "cyberpunk", "outrun", "vaporwave", "tron-grid", "sunset-rave",
                   "green-phosphor", "amber-phosphor", "p4-white", "c64", "hologram",
                   "solarized-light", "catppuccin-latte", "rose-pine-dawn", "github-light", "paper", "gruvbox-light"]
let MY_SKINS = "My skins"
let DEFAULT_SKIN = "dark-red"
let GHOSTTY_MATCH = "ghostty-match"
let CORE_COLORS = ["bar", "accent", "text", "alert"]

struct ThemeItem {
    let id: String
    let name: String
    let group: String
    let bundled: Bool
    let file: String
    var json: [String: Any]
}

/// "#abc" / "#aabbcc" / "aabbcc" (Ghostty writes both) → "#aabbcc" lowercase. Anything else → nil.
func normHex(_ s: String?) -> String? {
    guard var x = s?.trimmingCharacters(in: .whitespaces) else { return nil }
    if x.hasPrefix("#") { x.removeFirst() }
    guard x.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil else { return nil }
    if x.count == 3 { x = x.map { "\($0)\($0)" }.joined() }
    return x.count == 6 ? "#" + x.lowercased() : nil
}
func isSlug(_ s: String) -> Bool { s.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil }

/// One theme file → item. nil = not a usable theme (caller logs + skips). A skin with only the 4 core colors is fine.
/// User skins always land in "My skins". Bad extra colors are dropped (the page derives them).
func parseTheme(_ d: Data, fileId: String, bundled: Bool) -> (ThemeItem?, String) {
    guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return (nil, "not a JSON object") }
    if let s = j["$schema"] as? String, !s.hasPrefix("sw1tcher-theme/") { return (nil, "schema \(s.prefix(40)) unknown") }
    let id = (j["id"] as? String) ?? fileId
    guard isSlug(id) else { return (nil, "id '\(id.prefix(40))' not a-z0-9-") }
    guard let c = j["colors"] as? [String: Any] else { return (nil, "no colors") }
    var colors: [String: Any] = [:]
    for (k, v) in c {
        if let h = normHex(v as? String) { colors[k] = h }
        else if CORE_COLORS.contains(k) { return (nil, "colors.\(k) not a hex color") }
        else { Log.w("skins: \(fileId): colors.\(k) not a hex color, dropped") }
    }
    for k in CORE_COLORS where colors[k] == nil { return (nil, "colors.\(k) missing") }
    var out = j
    out["id"] = id
    out["colors"] = colors
    let name = ((j["name"] as? String).map { String($0.prefix(60)) }).flatMap { $0.isEmpty ? nil : $0 } ?? id
    out["name"] = name
    let group = bundled ? ((j["group"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "More") : MY_SKINS
    out["group"] = group
    if out["mode"] as? String == nil { out["mode"] = isLightHex(colors["bar"] as! String) ? "light" : "dark" }
    return (ThemeItem(id: id, name: name, group: group, bundled: bundled, file: fileId, json: out), "")
}

/// Groups in index.json order, then unknown groups (first appearance in file-name order), then "My skins".
/// Items: index.json order first, the rest by name.
func groupThemes(_ items: [ThemeItem]) -> [(group: String, items: [ThemeItem])] {
    var groups: [String] = THEME_GROUPS.filter { g in items.contains { $0.group == g } }
    for it in items.sorted(by: { ($0.file, $0.id) < ($1.file, $1.id) }) where it.group != MY_SKINS && !groups.contains(it.group) { groups.append(it.group) }
    if items.contains(where: { $0.group == MY_SKINS }) { groups.append(MY_SKINS) }
    func rank(_ t: ThemeItem) -> Int { THEME_ORDER.firstIndex(of: t.id) ?? Int.max }
    return groups.map { g in
        (g, items.filter { $0.group == g }.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra < rb : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending })
    }
}

// MARK: colors
func hexRGB(_ h: String) -> (Double, Double, Double)? {
    guard let n = normHex(h), let v = UInt32(n.dropFirst(), radix: 16) else { return nil }
    return (Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
}
func relLuminance(_ h: String) -> Double {
    guard let (r, g, b) = hexRGB(h) else { return 0 }
    func l(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    return 0.2126 * l(r) + 0.7152 * l(g) + 0.0722 * l(b)
}
func isLightHex(_ h: String) -> Bool { relLuminance(h) > 0.4 }

// MARK: custom skins (ui/skin.html → saveSkin)
/// Name → file id: lowercase a-z0-9-, max 40, never a bundled id (gets "-my") nor "index", nor an id in `taken`
/// (other user skins: gets "-2", "-3"…).
func skinSlug(_ name: String, bundled: Set<String>, taken: Set<String> = []) -> String {
    var s = ""
    for ch in name.lowercased().unicodeScalars {
        if ("a"..."z").contains(ch) || ("0"..."9").contains(ch) { s.unicodeScalars.append(ch) }
        else if !s.isEmpty && !s.hasSuffix("-") { s += "-" }
    }
    while s.hasSuffix("-") { s.removeLast() }
    s = String(s.prefix(40)); while s.hasSuffix("-") { s.removeLast() }
    if s.isEmpty { s = "skin" }
    let bundled = bundled.union(["index"])
    if bundled.contains(s) {
        let base = String(s.prefix(37)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var c = base + "-my", n = 2
        while bundled.contains(c) { c = String(base.prefix(36 - String(n).count)) + "-my\(n)"; n += 1 }
        s = c
    }
    if taken.contains(s) {
        var n = 2, c = s
        repeat { let suf = "-\(n)"; c = String(s.prefix(40 - suf.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) + suf; n += 1 }
        while taken.contains(c) || bundled.contains(c)
        s = c
    }
    return s
}
/// The file written for a custom skin (pretty JSON). nil = a color isn't a hex color.
func skinFile(id: String, name: String, colors: [String: Any]) -> [String: Any]? {
    var c: [String: String] = [:]
    for k in CORE_COLORS { guard let h = normHex(colors[k] as? String) else { return nil }; c[k] = h }
    return ["$schema": "sw1tcher-theme/1", "id": id, "name": name, "group": MY_SKINS,
            "mode": isLightHex(c["bar"]!) ? "light" : "dark", "colors": c]
}

// MARK: Ghostty (Match Ghostty)
struct GhosttyConf: Equatable {
    var theme: String?
    var bg: String?
    var fg: String?
    var palette: [Int: String] = [:]
    var titlebarStyle: String?
}
/// `key = value` lines (config or theme file); later lines win. `theme = light:X,dark:Y` → Y. Quotes stripped.
func parseGhosttyConfig(_ text: String, into base: GhosttyConf = GhosttyConf()) -> GhosttyConf {
    var c = base
    for raw in text.split(whereSeparator: \.isNewline) {
        let line = raw.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        guard let eq = line.firstIndex(of: "=") else { continue }
        let k = line[..<eq].trimmingCharacters(in: .whitespaces)
        var v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()) }
        switch k {
        case "theme":
            if v.isEmpty { c.theme = nil; continue }
            if v.contains(","), v.contains(":") {      // light:X,dark:Y (either order)
                var dark: String?, light: String?
                for part in v.split(separator: ",") {
                    let p = part.trimmingCharacters(in: .whitespaces)
                    if p.hasPrefix("dark:") { dark = String(p.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
                    if p.hasPrefix("light:") { light = String(p.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                }
                c.theme = dark ?? light
            } else if v.hasPrefix("dark:") { c.theme = String(v.dropFirst(5)) }
            else if v.hasPrefix("light:") { c.theme = String(v.dropFirst(6)) }
            else { c.theme = v }
        case "background": if let h = normHex(v) { c.bg = h }
        case "foreground": if let h = normHex(v) { c.fg = h }
        case "palette":
            let p = v.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if p.count == 2, let i = Int(p[0]), (0..<256).contains(i), let h = normHex(p[1]) { c.palette[i] = h }
        case "macos-titlebar-style": c.titlebarStyle = v
        default: break
        }
    }
    return c
}
/// Ghostty's built-in 16 colors (used for any palette slot the theme / config leaves out).
let GHOSTTY_DEFAULT_PALETTE = ["#1d1f21", "#cc6666", "#b5bd68", "#f0c674", "#81a2be", "#b294bb", "#8abeb7", "#c5c8c6",
                               "#666666", "#d54e53", "#b9ca4a", "#e7c547", "#7aa6da", "#c397d8", "#70c0b1", "#eaeaea"]
/// T.ghostty for the page: theme file first, then the config's own background / foreground / palette on top.
func ghosttyPayload(config: GhosttyConf, themeText: String?) -> [String: Any] {
    var c = themeText.map { parseGhosttyConfig($0) } ?? GhosttyConf()
    if let b = config.bg { c.bg = b }
    if let f = config.fg { c.fg = f }
    for (i, h) in config.palette { c.palette[i] = h }
    let pal = (0..<16).map { c.palette[$0] ?? GHOSTTY_DEFAULT_PALETTE[$0] }
    return ["bg": c.bg ?? "#282c34", "fg": c.fg ?? "#ffffff", "palette": pal, "theme": config.theme ?? NSNull()]
}
/// Config files in Ghostty's load order (later wins).
func ghosttyConfigPaths(home: String = NSHomeDirectory()) -> [String] {
    [home + "/.config/ghostty/config", home + "/Library/Application Support/com.mitchellh.ghostty/config"]
}
func ghosttyThemePath(_ name: String, home: String = NSHomeDirectory(),
                      apps: [String] = ["/Applications/Ghostty.app", NSHomeDirectory() + "/Applications/Ghostty.app"]) -> String? {
    let fm = FileManager.default
    if name.hasPrefix("/") { return fm.fileExists(atPath: name) ? name : nil }
    guard !name.contains("/"), !name.hasPrefix(".") else { return nil }
    let cands = [home + "/.config/ghostty/themes/" + name] + apps.map { $0 + "/Contents/Resources/ghostty/themes/" + name }
    return cands.first { fm.fileExists(atPath: $0) }
}

// MARK: the store (main thread)
final class ThemeStore {
    let bundleDir: URL?
    let skinsDir: URL
    private(set) var items: [ThemeItem] = []
    private(set) var ghostty: [String: Any]?
    private(set) var ghosttySig = ""
    var onChange: ((_ skins: Bool, _ ghostty: Bool) -> Void)?
    private var stream: FSEventStreamRef?
    private var debounce: DispatchWorkItem?

    init(bundleDir: URL?, skinsDir: URL = URL(fileURLWithPath: NSHomeDirectory() + "/.config/sw1tcher/skins")) {
        self.bundleDir = bundleDir; self.skinsDir = skinsDir
        try? FileManager.default.createDirectory(at: skinsDir, withIntermediateDirectories: true)
        reload(); reloadGhostty()
    }
    deinit { stop() }

    var bundledIds: Set<String> { Set(items.filter(\.bundled).map(\.id)) }
    func item(_ id: String) -> ThemeItem? { items.first { $0.id == id } }
    var grouped: [(group: String, items: [ThemeItem])] { groupThemes(items) }

    /// Read every theme file again. Bad file = log + skip. A user skin can't replace a bundled id.
    @discardableResult func reload() -> Int {
        var out: [ThemeItem] = [], seen = Set<String>()
        func scan(_ dir: URL?, bundled: Bool) {
            guard let dir, let fs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for f in fs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "json" {
                let fid = f.deletingPathExtension().lastPathComponent
                if fid == "index" { continue }                    // the index file, not a theme
                guard let d = try? Data(contentsOf: f), d.count < 512_000 else { Log.w("skins: \(f.lastPathComponent) unreadable, skipped"); continue }
                let (t, why) = parseTheme(d, fileId: fid, bundled: bundled)
                guard let t else { Log.w("skins: \(bundled ? "bundled " : "")\(f.lastPathComponent) skipped: \(why)"); continue }
                if seen.contains(t.id) { Log.w("skins: \(f.lastPathComponent) skipped: id '\(t.id)' already used"); continue }
                seen.insert(t.id); out.append(t)
            }
        }
        scan(bundleDir, bundled: true)
        scan(skinsDir, bundled: false)
        items = out
        return out.count
    }
    /// Ghostty colors now; true if they changed.
    @discardableResult func reloadGhostty() -> Bool {
        var conf = GhosttyConf()
        for p in ghosttyConfigPaths() { if let t = try? String(contentsOfFile: p, encoding: .utf8) { conf = parseGhosttyConfig(t, into: conf) } }
        let themeText = conf.theme.flatMap { ghosttyThemePath($0) }.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        if let n = conf.theme, themeText == nil { Log.w("skins: Ghostty theme '\(n.prefix(60))' file not found, using the config colors") }
        let g = ghosttyPayload(config: conf, themeText: themeText)
        let sig = (try? JSONSerialization.data(withJSONObject: g, options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let changed = sig != ghosttySig
        ghostty = g; ghosttySig = sig
        return changed
    }

    /// Theme object for the pages. Unknown id → Dark Red; no Dark Red either (broken bundle) → a minimal core-4 theme.
    func resolve(_ id: String) -> [String: Any] {
        if let t = item(id) { return t.json }
        if let t = item(DEFAULT_SKIN) { return t.json }
        return ["$schema": "sw1tcher-theme/1", "id": DEFAULT_SKIN, "name": "Dark Red", "group": "Signature", "mode": "dark",
                "colors": ["bar": "#1b0f0d", "accent": "#d2412c", "text": "#fbf1c7", "alert": "#ff5a47"]]
    }

    // MARK: watching (FSEvents, file-level, 300 ms debounce): the skins folder + Ghostty's config folders
    func start() {
        guard stream == nil else { return }
        let fm = FileManager.default
        var paths = [skinsDir.path]
        for p in ghosttyConfigPaths() { let d = (p as NSString).deletingLastPathComponent; if fm.fileExists(atPath: d) { paths.append(d) } }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, n, pathsPtr, _, _ in
            guard let info else { return }
            let me = Unmanaged<ThemeStore>.fromOpaque(info).takeUnretainedValue()
            let ps = (unsafeBitCast(pathsPtr, to: NSArray.self) as? [String]) ?? []
            me.changed(Array(ps.prefix(n)))
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, cb, &ctx, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else {
            Log.w("skins: folder watch failed (use Reload skins)"); return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
        Log.w("skins: watching \(paths.count) folder(s), \(items.count) themes (\(items.filter { !$0.bundled }.count) yours)")
    }
    func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
    }
    private var pendSkins = false, pendGhostty = false
    private func changed(_ paths: [String]) {
        let sk = skinsDir.resolvingSymlinksInPath().path
        for p in paths {
            let rp = URL(fileURLWithPath: p).resolvingSymlinksInPath().path
            if rp == sk || rp.hasPrefix(sk + "/") || p.hasPrefix(skinsDir.path + "/") { if p.hasSuffix(".json") || rp == sk { pendSkins = true } }
            else if (p as NSString).lastPathComponent == "config" || p.contains("/themes/") { pendGhostty = true }   // not Ghostty's logs
        }
        guard pendSkins || pendGhostty else { return }
        debounce?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let s = self.pendSkins, g = self.pendGhostty
            self.pendSkins = false; self.pendGhostty = false
            if s { Log.w("skins: folder changed, \(self.reload()) themes") }
            let gc = g ? self.reloadGhostty() : false
            if gc { Log.w("skins: Ghostty config changed") }
            if s || gc { self.onChange?(s, gc) }
        }
        debounce = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
}
