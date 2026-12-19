// Config.swift — the ONE optional config file for the extras.
// File: ~/.config/sw1tcher/config.json (missing or empty = every extra OFF and hidden).
// Every key is optional. See AI-SETUP.md for what each one does and the formats it reads.
//
// {
//   "remote":  { "ssh": "me@other-mac", "name": "studio",       // a second Mac's tmux chats over ssh
//                "hosts": ["other-mac"] },                         //   optional: other names that Mac goes by
//   "agents":  { "runsDir": "~/agents/runs", "onRemote": false,  // the agents tab + Agents view (job files)
//                "rolesUrl": "http://127.0.0.1:8000/api/team",   //   optional: name → role list (JSON)
//                "boardUrl": "http://127.0.0.1:8000/" },         //   optional: "open the board" link
//   "newChat": { "folder": "~/code", "command": "claude" },        // "+ new chat" folder and command
//   "aiAbout": false,                                              // let Claude (Haiku) write a short "about" per chat
//   "wrapUp": "update the brief + notes",                          // how a chat should save itself before ✕ / Fresh start
//   "session": "sw1"                                               // the tmux session every Ghostty window shows
// }
import Foundation

struct Config {
    var remoteSSH: String? = nil          // ssh target, e.g. "me@other-mac" (BatchMode, no password prompts)
    var remoteName: String = ""           // label shown on that Mac's chats; default = the ssh host's short name
    var remoteHosts: [String] = []        // extra host names that mean the remote Mac (its hostname, aliases)
    var agentsDir: String? = nil          // folder of job files (expanded path); nil = agents extra off
    var agentsOnRemote = false            // read agentsDir on the remote Mac (needs remoteSSH)
    var rolesURL: String? = nil           // optional JSON list of agents and roles
    var boardURL: URL? = nil              // optional board page (http/https only)
    var newChatFolder: String? = nil      // nil = home folder
    var newChatCommand: String = "claude" // run in a new chat window
    var aiAbout = false                   // off: no model is ever called for you
    var wrapUp: String? = nil             // extra save steps typed into a chat before ✕ / Fresh start (nil = a plain "save your work")
    var session: String = "sw1"

    var hasRemote: Bool { remoteSSH != nil }
    var hasAgents: Bool { agentsDir != nil && (!agentsOnRemote || remoteSSH != nil) }

    static let path = (NSHomeDirectory() as NSString).appendingPathComponent(".config/sw1tcher/config.json")
    static var shared = Config.load()

    static func expand(_ p: String) -> String { (p as NSString).expandingTildeInPath }

    /// Reads the file. Bad JSON or a bad value = that extra stays off (logged), the app still starts.
    static func load(path: String = Config.path) -> Config {
        var c = Config()
        guard let d = FileManager.default.contents(atPath: path), !d.isEmpty else { return c }
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            Log.w("config: \(path) is not valid JSON; extras off"); return c
        }
        func str(_ o: Any?) -> String? {
            guard let s = (o as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        // text that gets typed into a chat: no control characters (a stray return would send it early); nil when empty
        func clean(_ v: String?) -> String? {
            guard let v else { return nil }
            let t = String(String.UnicodeScalarView(v.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : $0 }))
                .trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }
        if let r = j["remote"] as? [String: Any], let s = str(r["ssh"]) {
            // user@host or host (an ssh alias, a name, an IP): plain characters only, so it can never become shell text
            let okTarget = s.range(of: #"^([A-Za-z0-9._-]+@)?[A-Za-z0-9_][A-Za-z0-9._:-]*$"#, options: .regularExpression) != nil
            if !okTarget { Log.w("config: remote.ssh '\(s)' ignored (use user@host or host)") }
            else {
                c.remoteSSH = s
                c.remoteHosts = ((r["hosts"] as? [Any]) ?? []).compactMap { str($0) }
                c.remoteName = clean(str(r["name"]) ?? Config.shortHost(s)).map { String($0.prefix(40)) } ?? "remote"
            }
        }
        if let a = j["agents"] as? [String: Any], let dir = str(a["runsDir"]) {
            c.agentsOnRemote = (a["onRemote"] as? Bool) ?? false
            c.agentsDir = c.agentsOnRemote ? dir : expand(dir)          // a remote path is expanded over there
            c.rolesURL = str(a["rolesUrl"]).flatMap { $0.hasPrefix("http://") || $0.hasPrefix("https://") ? $0 : nil }
            c.boardURL = str(a["boardUrl"]).flatMap { u in (u.hasPrefix("http://") || u.hasPrefix("https://")) ? URL(string: u) : nil }
        }
        if let n = j["newChat"] as? [String: Any] {
            c.newChatFolder = str(n["folder"]).map(expand)
            if let raw = n["command"] as? String {    // "" = a plain shell (documented in AI-SETUP.md)
                c.newChatCommand = clean(raw) ?? ""
            }
        }
        c.aiAbout = (j["aiAbout"] as? Bool) ?? false
        c.wrapUp = clean(str(j["wrapUp"])).map { String($0.prefix(600)) }
        if let s = str(j["session"]), s.range(of: #"^[A-Za-z0-9_-]{1,32}$"#, options: .regularExpression) != nil { c.session = s }
        Log.w("config: remote \(c.hasRemote ? "on (\(c.remoteName))" : "off"), agents \(c.hasAgents ? "on" : "off"), board \(c.boardURL == nil ? "off" : "on"), aiAbout \(c.aiAbout)")
        return c
    }

    /// What the pages may know (no hosts, no paths). Pages hide every extra whose flag is false.
    var features: [String: Any] {
        ["remote": hasRemote, "remoteName": remoteName, "agents": hasAgents, "board": boardURL != nil, "aiAbout": aiAbout]
    }

    /// Machine ids used everywhere (store, snapshots, pages): "local" = this Mac, "remote" = the `remote.ssh` Mac.
    static let local = "local", remote = "remote"
    /// Older databases said "laptop" (this Mac) / "mini" (the ssh Mac).
    static func machineId(_ stored: String?) -> String {
        switch stored { case "mini", "remote": return remote; default: return local }
    }
    static func hostPart(_ target: String) -> String { String(target.split(separator: "@").last ?? Substring(target)) }
    /// Short label for a host: "me@studio-mac.local" → "studio-mac"; an IP address stays whole.
    static func shortHost(_ target: String) -> String {
        let h = hostPart(target)
        if h.range(of: #"^[0-9.]+$"#, options: .regularExpression) != nil || h.contains(":") { return h }
        return h.split(separator: ".").first.map(String.init) ?? h
    }
    /// Is this host name the configured remote Mac? (short names match: "a.local" == "a")
    func isRemoteHost(_ host: String) -> Bool {
        guard let t = remoteSSH else { return false }
        func short(_ s: String) -> String { Config.shortHost(s.lowercased()) }
        let h = short(host)
        return !h.isEmpty && ([t] + remoteHosts).contains { short($0) == h }
    }
}

/// The user's login shell (for new tmux windows); /bin/zsh when $SHELL is missing or odd.
func loginShell() -> String {
    let s = ProcessInfo.processInfo.environment["SHELL"] ?? ""
    return s.hasPrefix("/") && !s.contains(" ") && FileManager.default.isExecutableFile(atPath: s) ? s : "/bin/zsh"
}
