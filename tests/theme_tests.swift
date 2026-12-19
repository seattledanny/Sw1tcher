// theme_tests.swift — 0.7.0 skins + title bar facts, no GUI. Build: tools/test.sh (arg 1 = ui/themes folder)
import Foundation
var pass = 0, fail = 0
func ok(_ c: Bool, _ name: String) { if c { pass += 1 } else { fail += 1; print("FAIL: \(name)") } }
func js(_ s: String) -> Data { Data(s.utf8) }

@main struct TT { static func main() {
    let themesDir = URL(fileURLWithPath: CommandLine.arguments[1])
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("sw1theme-\(UUID().uuidString.prefix(6))")
    try! FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }

    // full theme (Dark Red)
    let dr = try! Data(contentsOf: themesDir.appendingPathComponent("dark-red.json"))
    let (full, _) = parseTheme(dr, fileId: "dark-red", bundled: true)
    ok(full?.id == "dark-red" && full?.group == "Signature" && full?.name == "Dark Red", "full theme: id, group, name")
    ok((full?.json["colors"] as? [String: Any])?["titleFill"] as? String == "#6e1d14", "full theme: extra colors kept")
    ok(((full?.json["shape"] as? [String: Any])?["barH"] as? NSNumber)?.intValue == 44, "full theme: shape kept")

    // core-4 skin (user file): valid, lands in My skins, mode from the bar color
    let (core, w1) = parseTheme(js(##"{"name":"Mint","colors":{"bar":"#F0FFF0","accent":"#0a7","text":"#102010","alert":"#c00"}}"##), fileId: "mint", bundled: false)
    ok(core != nil, "core-4 skin parses (\(w1))")
    ok(core?.group == MY_SKINS && core?.json["mode"] as? String == "light", "core-4: My skins + light mode")
    ok((core?.json["colors"] as? [String: Any])?["accent"] as? String == "#00aa77", "core-4: #0a7 → #00aa77")
    let (forced, _) = parseTheme(js(##"{"id":"x1","group":"Cool","colors":{"bar":"#000000","accent":"#ff0000","text":"#ffffff","alert":"#ff0000"}}"##), fileId: "x1", bundled: false)
    ok(forced?.group == MY_SKINS, "user skin group is always My skins")

    // broken files skipped
    ok(parseTheme(js("{not json"), fileId: "b", bundled: false).0 == nil, "bad JSON = skipped")
    ok(parseTheme(js(##"{"colors":{"bar":"#000","accent":"#fff","text":"#fff"}}"##), fileId: "b", bundled: false).0 == nil, "missing alert = skipped")
    ok(parseTheme(js(##"{"colors":{"bar":"red","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "b", bundled: false).0 == nil, "named color = skipped")
    ok(parseTheme(js(##"{"id":"Bad Id","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "b", bundled: false).0 == nil, "bad id = skipped")
    ok(parseTheme(js(##"{"$schema":"other/2","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "b", bundled: false).0 == nil, "other schema = skipped")
    let (dropped, _) = parseTheme(js(##"{"colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00","meter":"nope"}}"##), fileId: "ok1", bundled: false)
    ok(dropped != nil && (dropped?.json["colors"] as? [String: Any])?["meter"] == nil, "bad extra color dropped, theme kept")

    // the store: bundle + skins folder (good, broken, a copy of a bundled id)
    let skins = tmp.appendingPathComponent("skins")
    let store0 = ThemeStore(bundleDir: themesDir, skinsDir: skins)
    ok(FileManager.default.fileExists(atPath: skins.path), "skins folder created")
    let bundledN = store0.items.count
    ok(bundledN >= 40, "all bundled themes parse (\(bundledN))")
    try! js(##"{"name":"Mint","colors":{"bar":"#f0fff0","accent":"#00aa77","text":"#102010","alert":"#cc0000"}}"##).write(to: skins.appendingPathComponent("mint.json"))
    try! js("{broken").write(to: skins.appendingPathComponent("broken.json"))
    try! js(##"{"id":"dark-red","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##).write(to: skins.appendingPathComponent("evil.json"))
    let n = store0.reload()
    ok(n == bundledN + 1, "reload: +1 good skin, broken + bundled-id copy skipped (\(n))")
    ok(store0.item("dark-red")?.bundled == true, "bundled Dark Red not replaced")
    ok(store0.resolve("nope")["id"] as? String == "dark-red", "unknown id → Dark Red")
    ok(store0.resolve("mint")["id"] as? String == "mint", "user skin resolves")
    let emptyStore = ThemeStore(bundleDir: tmp.appendingPathComponent("none"), skinsDir: tmp.appendingPathComponent("s2"))
    ok((emptyStore.resolve("x")["colors"] as? [String: Any])?.count == 4, "no themes at all → built-in core-4 Dark Red")

    // group order = the skin index, My skins last; item order inside a group
    let g = store0.grouped
    let gn = g.map(\.group)
    ok(Array(gn.prefix(THEME_GROUPS.count)) == THEME_GROUPS && gn.last == MY_SKINS, "group order: the 7 built-in groups first, My skins last (got \(gn))")
    ok(g.first?.items.map(\.id) == ["dark-red", "dark-red-ember", "ghostty-match", "dictate", "agent-board", "night-shift"], "Signature item order")
    ok(g.last?.items.map(\.id) == ["mint"], "My skins holds the user skin")
    let odd = parseTheme(js(##"{"id":"zz","group":"Weird","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "zz", bundled: true).0!
    let g2 = groupThemes(store0.items + [odd]).map(\.group)
    ok(g2.firstIndex(of: "Weird") == g2.count - 2 && Array(g2.prefix(THEME_GROUPS.count)) == THEME_GROUPS, "unknown group after the built-in groups, before My skins (\(g2))")
    let a1 = parseTheme(js(##"{"id":"b-one","group":"Zeta","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "a-file", bundled: true).0!
    let a2 = parseTheme(js(##"{"id":"a-two","group":"Alpha","colors":{"bar":"#000","accent":"#fff","text":"#fff","alert":"#f00"}}"##), fileId: "b-file", bundled: true).0!
    ok(groupThemes([a2, a1]).map(\.group) == ["Zeta", "Alpha"], "unknown groups in file order")

    // Ghostty config: quotes, light:/dark: form, palette lines, background without #
    let conf = parseGhosttyConfig("""
    # comment
    theme = "light:Paper,dark:Gruvbox Dark"
    background = 1d2021
    palette = 1=#ff0000
    palette = 9 = #ee0000
    palette = bogus
    macos-titlebar-style = tabs
    """)
    ok(conf.theme == "Gruvbox Dark", "light:/dark: → dark (\(conf.theme ?? "nil"))")
    ok(conf.bg == "#1d2021" && conf.palette[1] == "#ff0000" && conf.palette[9] == "#ee0000", "background + palette lines")
    ok(conf.titlebarStyle == "tabs", "titlebar style read")
    ok(parseGhosttyConfig("theme = dark:Nord,light:Paper").theme == "Nord", "dark first works too")
    ok(parseGhosttyConfig("theme = Nord\ntheme = Dracula").theme == "Dracula", "later line wins")
    let tfile = "palette = 0=#282828\npalette = 1=#cc241d\nbackground = #282828\nforeground = #ebdbb2\n"
    let pay = ghosttyPayload(config: conf, themeText: tfile)
    ok(pay["bg"] as? String == "#1d2021", "config background beats the theme file")
    ok(pay["fg"] as? String == "#ebdbb2", "theme file foreground")
    let pal = pay["palette"] as? [String] ?? []
    ok(pal.count == 16 && pal[0] == "#282828" && pal[1] == "#ff0000" && pal[9] == "#ee0000" && pal[2] == GHOSTTY_DEFAULT_PALETTE[2], "palette: theme, config on top, defaults fill")
    // theme file lookup: ~/.config/ghostty/themes first, then the app; no path tricks
    let home = tmp.appendingPathComponent("home").path
    try! FileManager.default.createDirectory(atPath: home + "/.config/ghostty/themes", withIntermediateDirectories: true)
    try! tfile.write(toFile: home + "/.config/ghostty/themes/Mine", atomically: true, encoding: .utf8)
    ok(ghosttyThemePath("Mine", home: home, apps: []) == home + "/.config/ghostty/themes/Mine", "user theme file found")
    ok(ghosttyThemePath("../x", home: home, apps: []) == nil && ghosttyThemePath("Nope", home: home, apps: []) == nil, "no traversal, missing = nil")
    if FileManager.default.fileExists(atPath: "/Applications/Ghostty.app") {
        ok(ghosttyThemePath("Gruvbox Dark", home: home) != nil, "Ghostty.app bundled theme found")
    }

    // slug rules + skin file
    ok(skinSlug("My Cool Skin!", bundled: []) == "my-cool-skin", "slug basic")
    ok(skinSlug("  --Ünïcode ✨ 42--", bundled: []) == "n-code-42", "slug: only a-z0-9-, trimmed (\(skinSlug("  --Ünïcode ✨ 42--", bundled: [])))")
    ok(skinSlug("✨✨", bundled: []) == "skin", "slug: nothing left → skin")
    ok(skinSlug(String(repeating: "abc ", count: 30), bundled: []).count <= 40, "slug ≤ 40")
    ok(!skinSlug(String(repeating: "abc ", count: 30), bundled: []).hasSuffix("-"), "slug never ends in -")
    ok(skinSlug("Dark Red", bundled: ["dark-red"]) == "dark-red-my", "never a bundled id")
    ok(skinSlug("Dark Red", bundled: ["dark-red", "dark-red-my"]) == "dark-red-my2", "never a bundled id (2)")
    ok(skinSlug("Index", bundled: []) == "index-my", "index is reserved")
    ok(skinSlug("Dark Red", bundled: ["dark-red"], taken: ["dark-red-my"]) == "dark-red-my-2", "bundled rename then taken → -2")
    ok(skinSlug("Mint", bundled: [], taken: ["mint"]) == "mint-2", "taken by another skin → -2")
    ok(skinSlug("Mint", bundled: [], taken: ["mint", "mint-2"]) == "mint-3", "taken twice → -3")
    ok(isSlug(skinSlug(String(repeating: "q", count: 50), bundled: [], taken: [String(repeating: "q", count: 40)])), "long + taken still a slug")
    ok(isSlug(skinSlug(String(repeating: "x", count: 60), bundled: [String(repeating: "x", count: 40)])), "long bundled clash still a slug")
    let sf = skinFile(id: "mint", name: "Mint", colors: ["bar": "#101010", "accent": "#0a7", "text": "#fff", "alert": "#f00", "extra": "x"])
    ok(sf?["group"] as? String == MY_SKINS && sf?["mode"] as? String == "dark" && sf?["$schema"] as? String == "sw1tcher-theme/1", "skin file fields")
    ok((sf?["colors"] as? [String: String])?.count == 4, "skin file = 4 core colors only")
    ok(skinFile(id: "m", name: "M", colors: ["bar": "#101010", "accent": "#0a7", "text": "#fff"]) == nil, "skin file: missing color refused")
    ok(skinFile(id: "m", name: "M", colors: ["bar": "url(x)", "accent": "#0a7", "text": "#fff", "alert": "#f00"]) == nil, "skin file: bad hex refused")
    // a saved skin file reads back as a valid theme
    let d = try! JSONSerialization.data(withJSONObject: sf!, options: [.prettyPrinted, .sortedKeys])
    ok(parseTheme(d, fileId: "mint", bundled: false).0?.id == "mint", "saved skin reads back")

    // title bar facts: about (last finished reply), keywords
    let lines = [
        ##"{"type":"user","message":{"role":"user","content":"hi"}}"##,
        ###"{"type":"assistant","isSidechain":false,"message":{"role":"assistant","content":[{"type":"text","text":"## Done\n\n- **Built** the `bar`\n- tests   green"}]}}"###,
        ##"{"type":"assistant","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"side chain text"}]}}"##,
        ##"{"type":"assistant","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","name":"Bash"}]}}"##,
    ]
    let tail = Data(("partial line}\n" + lines.joined(separator: "\n") + "\n").utf8)
    ok(lastAssistantText(tail: tail) == "Done Built the bar tests green", "about: last main-chain text, plain (\(lastAssistantText(tail: tail) ?? "nil"))")
    ok(lastAssistantText(tail: Data("garbage\n".utf8)) == nil, "about: none")
    let long = plainAbout(String(repeating: "word ", count: 100))!
    ok(long.count <= 200 && long.hasSuffix("…"), "about ≤ 200 with …")
    let h = "/Users/x"
    ok(folderKeywords(path: "/Users/x/code/app/src", local: true, home: h, gitTop: { _ in "/Users/x/code/app" }) == ["src", "app"], "kw: folder + repo")
    ok(folderKeywords(path: "/Users/x/code/app", local: true, home: h, gitTop: { _ in "/Users/x/code/app" }) == ["app"], "kw: repo = folder → one")
    ok(folderKeywords(path: "/Users/x", local: true, home: h, gitTop: { _ in nil }) == ["~"], "kw: home = ~")
    ok(folderKeywords(path: "/srv/a", local: false, home: h, gitTop: { _ in "/srv" }) == ["a"], "kw: remote = no git lookup")
    ok(folderKeywords(path: "", local: true, home: h, gitTop: { _ in nil }) == [], "kw: no folder")

    print("theme tests: \(pass) passed, \(fail) failed")
    exit(fail == 0 ? 0 : 1)
} }
