import Foundation

// 0.7.2: title bar tags + about.
//   tags  = the Projects/<X> folder the chat touches most + one topic word (never the launch / home folder)
//   about = what the chat is FOR, ~15 words. OPTIONAL extra (config.json "aiAbout": true; OFF by default because it
//           uses the user's own Claude plan): Haiku via the local `claude -p --model haiku`, only when the chat is idle
//           and its transcript changed, at most once per chat every 10 min, one call at a time.
//           The user's own text (double-click the about line) always wins.
// Cache: ~/Library/Application Support/Sw1tcher/about.json

struct ChatAbout: Codable { var about: String?; var topic: String?; var project: String?; var mt: Int64; var at: Int64; var user: String? }

/// Plain text of the user's messages and the last assistant reply in a transcript chunk (main chain only).
func transcriptTexts(_ data: Data) -> (users: [String], lastReply: String?) {
    var users: [String] = []; var last: String?
    for line in data.split(separator: UInt8(ascii: "\n")) where line.count > 20 {
        guard let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], (j["isSidechain"] as? Bool) != true,
              let t = j["type"] as? String, t == "user" || t == "assistant", let msg = j["message"] as? [String: Any] else { continue }
        var text = ""
        if let s = msg["content"] as? String { text = s }
        else if let c = msg["content"] as? [[String: Any]] { text = c.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: " ") }
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if text.isEmpty || text.hasPrefix("<") { continue }                     // tool results, command wrappers, reminders
        if t == "user" { users.append(String(text.prefix(400))) } else { last = String(text.prefix(600)) }
    }
    return (users, last)
}

/// The Projects/<X> folder named most often in this text (file paths the chat read or wrote). nil = none.
func topProject(_ text: String) -> String? {
    var n: [String: Int] = [:]
    let re = try! NSRegularExpression(pattern: #"Projects/([A-Za-z0-9][A-Za-z0-9 ._&+-]{0,40}?)/"#)
    re.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { m, _, _ in
        guard let m, let r = Range(m.range(at: 1), in: text) else { return }
        let p = String(text[r]).trimmingCharacters(in: .whitespaces)
        if !p.isEmpty && !p.hasPrefix(".") { n[p, default: 0] += 1 }
    }
    // files the chat itself read / wrote / edited count 5x (paths that only show up in reminders or memory count once)
    let tool = try! NSRegularExpression(pattern: #""(?:file_path|notebook_path|path)":"[^"]{0,200}?Projects/([A-Za-z0-9][A-Za-z0-9 ._&+-]{0,40}?)/"#)
    tool.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { m, _, _ in
        guard let m, let r = Range(m.range(at: 1), in: text) else { return }
        let p = String(text[r]).trimmingCharacters(in: .whitespaces); if !p.isEmpty { n[p, default: 0] += 4 }
    }
    return n.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key
}

/// "sw1tcher · 2.1.348" → "sw1tcher"; a name that is only a version → nil.
func stripVersion(_ s: String) -> String? {
    let ver = #"^v?\d+\.\d+(\.\d+)*$"#
    let parts = s.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
    let kept = parts.filter { !$0.isEmpty && $0.range(of: ver, options: .regularExpression) == nil }
    if kept.isEmpty { return nil }
    return kept.joined(separator: " · ")
}

final class Summaries {
    private let lock = NSLock()
    private var cache: [String: ChatAbout] = [:]
    private var busy = false
    private let file: URL
    private let q = DispatchQueue(label: "sw1.about", qos: .utility)
    var onChange: (() -> Void)?
    var aiOn = Config.shared.aiAbout      // off = never call a model; tags still work
    var claudePath: String? = [NSHomeDirectory() + "/.local/bin/claude", NSHomeDirectory() + "/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first { FileManager.default.isExecutableFile(atPath: $0) }

    init(dir: URL = Store.defaultDir()) {
        file = dir.appendingPathComponent("about.json")   // 0.7.2
        if let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode([String: ChatAbout].self, from: d) { cache = c }
    }
    func get(_ sid: String) -> ChatAbout? { lock.lock(); defer { lock.unlock() }; return cache[sid] }
    private func save() {   // call with the lock held
        if cache.count > 400 { cache = Dictionary(uniqueKeysWithValues: cache.sorted { $0.value.at > $1.value.at }.prefix(300).map { ($0.key, $0.value) }) }
        if let d = try? JSONEncoder().encode(cache) { try? d.write(to: file, options: .atomic) }
    }
    /// The user's own about (double-click). Empty = back to the automatic one.
    func setUser(_ sid: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock(); var c = cache[sid] ?? ChatAbout(mt: 0, at: 0)
        c.user = t.isEmpty ? nil : String(t.prefix(160)); if t.isEmpty { c.mt = 0 }   // cleared: write a fresh one next idle
        cache[sid] = c; save(); lock.unlock(); onChange?()
    }
    /// Called from the chats poll (background queue) for each local chat. Cheap when nothing changed.
    func consider(sid: String, file f: String, mt: Int64, status: String) {
        lock.lock()
        let c = cache[sid]
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let due = c == nil || (c!.mt != mt && nowMs - c!.at > 600_000) || (c!.about == nil && c!.mt != mt && nowMs - c!.at > 60_000)
        if busy || status == "busy" || !due || (aiOn && claudePath == nil) { lock.unlock(); return }
        busy = true
        lock.unlock()
        q.async { [weak self] in self?.write(sid: sid, file: f, mt: mt) }
    }
    private func write(sid: String, file f: String, mt: Int64) {
        defer { lock.lock(); busy = false; lock.unlock() }
        // the head (what the chat started as) + the tail (where it is now)
        var head = Data(); if let h = FileHandle(forReadingAtPath: f) { head = (try? h.read(upToCount: 131_072)) ?? Data(); try? h.close() }
        let tail = fileTail(f, bytes: 393_216) ?? Data()
        let a = transcriptTexts(head), b = transcriptTexts(tail)
        let raw = String(decoding: head, as: UTF8.self) + String(decoding: tail, as: UTF8.self)
        let project = topProject(raw)
        var users = Array(a.users.prefix(2)); for u in b.users.suffix(8) where !users.contains(u) { users.append(u) }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if users.isEmpty || !aiOn {   // nothing to summarize yet, or the AI about is off: tags only
            lock.lock(); var c = cache[sid] ?? ChatAbout(mt: mt, at: nowMs); c.mt = mt; c.at = nowMs; c.project = project; cache[sid] = c; save(); lock.unlock(); onChange?(); return
        }
        var excerpt = "What the user asked, in order:\n" + users.map { "- " + $0 }.joined(separator: "\n")
        if let r = b.lastReply ?? a.lastReply { excerpt += "\n\nClaude's latest reply (start): " + r }
        excerpt = String(excerpt.prefix(6000))
        let prompt = """
        Below is an excerpt of one Claude Code chat\(project.map { " in the project \"\($0)\"" } ?? ""). Say what this chat is FOR, as a short label for a window switcher.
        Reply with ONLY one line of JSON: {"about":"<what the chat is for, 8-15 plain words, no period>","topic":"<one lowercase word, the kind of work: design, build, bug, research, music, shopping, setup...>"}

        \(excerpt)
        """
        guard let cl = claudePath else { return }
        let tmp = FileManager.default.temporaryDirectory.path
        let (st, out) = sh("/usr/bin/env", ["-C", tmp, cl, "-p", "--model", "haiku", "--no-session-persistence", "--strict-mcp-config",
                                           "--tools", "", "--setting-sources", "", prompt], timeout: 60)
        var about: String?, topic: String?
        if st == 0, let s = out.range(of: "{"), let e = out.range(of: "}", options: .backwards), s.lowerBound < e.upperBound,
           let j = try? JSONSerialization.jsonObject(with: Data(out[s.lowerBound..<e.upperBound].utf8)) as? [String: Any] {
            about = (j["about"] as? String).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(140)) }
            topic = (j["topic"] as? String).map { String($0.lowercased().filter { $0.isLetter || $0 == "-" }.prefix(16)) }
            if topic?.isEmpty == true { topic = nil }; if about?.isEmpty == true { about = nil }
        } else { Log.w("about: haiku call failed (\(st)): \(out.prefix(160))") }
        lock.lock()
        var c = cache[sid] ?? ChatAbout(mt: mt, at: nowMs)
        c.mt = mt; c.at = nowMs; c.project = project
        if let about { c.about = about }; if let topic { c.topic = topic }
        cache[sid] = c; save(); lock.unlock()
        onChange?()
    }
}
