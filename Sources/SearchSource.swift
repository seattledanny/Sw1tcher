// SearchSource.swift — V15 search: where the text comes from (BUILD-NOTE-V15 §3 "Sources").
// tmux scrollback of every pane of every tmux window in a window's session (this Mac: local tmux; remote Mac: ONE ssh per batch),
// plus the saved Claude chat history (.jsonl) of the chats open in that window. Pure parsing here (tests/search_tests.swift);
// SearchIndex (Search.swift) owns the state. Nothing leaves the Macs.
import Foundation

/// Physical rows kept per pane (`capture-pane -S -N`). Line numbers count from the top of what tmux still has.
let SRCH_ROWS = 10_000
/// Max characters (Unicode scalars) kept per line.
let SRCH_LINE_MAX = 2000
/// Chat history tail read per chat (bytes). Remote chats come over the same ssh batch, so keep it modest.
let SRCH_CHAT_BYTES_LOCAL = 1_500_000
let SRCH_CHAT_BYTES_REMOTE = 600_000

/// Single-quote a word for /bin/sh.
func srchQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

// MARK: text buffer (fast case-insensitive substring search over many lines)

/// Lines stored as one UTF-8 byte buffer + start offsets (no String per line until a hit needs it), plus a lowercased copy
/// for search. `starts.count == count + 1` (the last one = end sentinel); each line excludes its "\n".
struct SrchBuf {
    private(set) var orig: [UInt8] = []
    private(set) var starts: [Int] = [0]
    private(set) var low: [UInt8] = []
    private(set) var lowStarts: [Int] = [0]
    var count: Int { starts.count - 1 }

    init() {}
    /// From clean lines (already stripped + capped).
    init(lines: [String]) {
        orig.reserveCapacity(lines.reduce(0) { $0 + $1.utf8.count + 1 })
        for l in lines { orig.append(contentsOf: l.utf8); orig.append(0x0A); starts.append(orig.count) }
        buildLower()
    }
    /// From the raw byte form `[line\n]*` (what srchCleanCapture returns).
    init(clean bytes: [UInt8]) {
        orig = bytes
        if let last = orig.last, last != 0x0A { orig.append(0x0A) }
        orig.withUnsafeBufferPointer { b in for i in 0..<b.count where b[i] == 0x0A { starts.append(i + 1) } }
        buildLower()
    }
    private mutating func buildLower() {
        // Lowercase in one go; newlines never change, so the line count stays (checked; else per line).
        let s = String(decoding: orig, as: UTF8.self).lowercased()
        var l = Array(s.utf8); var ls = [0]
        ls.reserveCapacity(starts.count)
        l.withUnsafeBufferPointer { b in for i in 0..<b.count where b[i] == 0x0A { ls.append(i + 1) } }
        if ls.count != starts.count {      // should not happen; keep the indexes aligned anyway
            l = []; ls = [0]
            for i in 0..<count { l.append(contentsOf: line(i).lowercased().utf8); l.append(0x0A); ls.append(l.count) }
        }
        low = l; lowStarts = ls
    }
    func line(_ i: Int) -> String {
        guard i >= 0, i < count else { return "" }
        return String(decoding: orig[starts[i]..<(starts[i + 1] - 1)], as: UTF8.self)
    }
    /// Indexes of the lines whose lowercased text contains `needle` (already lowercased UTF-8), oldest → newest.
    func matches(_ needle: [UInt8]) -> [Int] {
        guard !needle.isEmpty, !low.isEmpty, count > 0 else { return [] }
        var out: [Int] = []
        low.withUnsafeBytes { hay in
            needle.withUnsafeBytes { nd in
                guard let base = hay.baseAddress, let np = nd.baseAddress else { return }
                var off = 0, li = 0
                let n = hay.count
                while off < n {
                    guard let p = memmem(base + off, n - off, np, nd.count) else { break }
                    let at = base.distance(to: p)
                    while li + 1 < lowStarts.count && lowStarts[li + 1] <= at { li += 1 }   // lines only move forward
                    if li >= count { break }
                    out.append(li)
                    off = lowStarts[li + 1]                                             // one hit per line
                }
            }
        }
        return out
    }
    var lines: [String] { (0..<count).map(line) }
}

// MARK: capture parsing

/// Raw `capture-pane -p -J` output → clean bytes: ANSI/control chars dropped, tabs → space, right-trimmed, lines capped at
/// SRCH_LINE_MAX scalars. Keeps empty lines (line numbers must match the pane). Drops the final trailing newline only.
func srchCleanCapture<S: Collection>(_ raw: S) -> [UInt8] where S.Element == UInt8 {
    var out: [UInt8] = []; out.reserveCapacity(raw.count)
    var lineStart = 0, scalars = 0
    var esc = 0                               // 0 none, 1 after ESC, 2 in CSI, 3 in OSC
    func endLine() {
        while out.count > lineStart, out[out.count - 1] == 0x20 { out.removeLast() }
        out.append(0x0A); lineStart = out.count; scalars = 0
    }
    for b in raw {
        if esc == 1 { esc = b == 0x5B ? 2 : b == 0x5D ? 3 : 0; continue }
        if esc == 2 { if b >= 0x40 && b <= 0x7E { esc = 0 }; continue }
        if esc == 3 { if b == 0x07 { esc = 0 } else if b == 0x1B { esc = 1 }; continue }
        if b == 0x0A { endLine(); continue }
        if b == 0x1B { esc = 1; continue }
        if b == 0x09 { if scalars < SRCH_LINE_MAX { out.append(0x20); scalars += 1 }; continue }
        if b < 0x20 || b == 0x7F { continue }
        let lead = b & 0xC0 != 0x80
        if lead { if scalars >= SRCH_LINE_MAX { scalars += 1; continue }; scalars += 1 }
        else if scalars > SRCH_LINE_MAX { continue }      // continuation of a dropped scalar
        out.append(b)
    }
    if out.count > lineStart { endLine() }
    if raw.isEmpty { return [] }
    // `capture-pane` ends with "\n": that produced no extra line above (we only end lines on "\n").
    return out
}

/// One pane's text from a capture batch.
struct SrchPane {
    let session: String
    let pane: String          // "%12"
    let active: Bool          // the session's active window + its active pane (searched first)
    let history: Int          // #{history_size} at capture time
    let buf: SrchBuf
    var window: String = ""   // 0.6.0: "@12" ("" = older header without it)
    /// First stored line is line `base + 1` from the top of the pane's history.
    var base: Int { max(0, history - SRCH_ROWS) }
    var total: Int { base + buf.count }
}

/// Fields of the pane header line: history<SEP>window_active pane_active<SEP>pane_id
let SRCH_PANE_FMT = "#{history_size}" + TMUX_SEP + "#{window_active}#{pane_active}" + TMUX_SEP + "#{pane_id}" + TMUX_SEP + "#{window_id}"   // 0.6.0: + window id

/// The batch script: every pane of the given sessions, then the chat transcripts. One `/bin/sh -c` locally, one ssh for the remote Mac.
/// `nonce` makes the markers unique (a pane showing this very source can't fake a header).
func srchBatchScript(tmux: String, sessions: [String], chats: [String], chatBytes: Int, nonce: String) -> String {
    var s = "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; T=\(srchQuote(tmux)); "
    if !sessions.isEmpty {
        s += "for s in \(sessions.map(srchQuote).joined(separator: " ")); do "
        s += "\"$T\" list-panes -s -t \"=$s\" -F \(srchQuote(SRCH_PANE_FMT)) 2>/dev/null | while IFS= read -r l; do "
        s += "p=${l%\(TMUX_SEP)*}; p=${p##*\(TMUX_SEP)}; printf '@@SW1P-\(nonce)@@%s\(TMUX_SEP)%s\\n' \"$s\" \"$l\"; "
        s += "\"$T\" capture-pane -p -J -S -\(SRCH_ROWS) -t \"$p\" 2>/dev/null; done; done; "
    }
    let ids = chats.filter { $0.range(of: #"\A[A-Za-z0-9-]+\z"#, options: .regularExpression) != nil }   // session ids only
    if !ids.isEmpty {
        s += "for c in \(ids.joined(separator: " ")); do f=$(ls ~/.claude/projects/*/\"$c\".jsonl 2>/dev/null | head -n 1); "
        // a cut first line could end mid UTF-8 character (the whole output would then fail to decode): drop it
        s += "[ -n \"$f\" ] && { printf '@@SW1C-\(nonce)@@%s\\n' \"$c\"; if [ $(wc -c < \"$f\") -gt \(chatBytes) ]; then tail -c \(chatBytes) \"$f\" | tail -n +2; else cat \"$f\"; fi; echo; }; done; "
    }
    s += "echo '@@SW1E-\(nonce)@@'; exit 0"
    return s
}

struct SrchBatch {
    var panes: [String: [SrchPane]] = [:]     // session → panes (active first, then as listed)
    var chats: [String: String] = [:]         // chat session id → jsonl tail
    var complete = false                      // saw the end marker (a cut ssh output is not trusted)
}

func srchParseBatch(_ out: String, nonce: String) -> SrchBatch {
    var r = SrchBatch()
    let pm = "@@SW1P-\(nonce)@@", cm = "@@SW1C-\(nonce)@@", em = "@@SW1E-\(nonce)@@"
    enum Cur { case none, pane(String, String, Bool, Int, String), chat(String) }
    var cur = Cur.none
    var body: [Substring] = []
    func flush() {
        switch cur {
        case .none: break
        case let .pane(sess, pane, act, hist, win):
            let raw = body.joined(separator: "\n")
            let p = SrchPane(session: sess, pane: pane, active: act, history: hist, buf: SrchBuf(clean: srchCleanCapture(Array(raw.utf8))), window: win)
            r.panes[sess, default: []].append(p)
        case let .chat(id): r.chats[id] = body.joined(separator: "\n")
        }
        body = []; cur = .none
    }
    for line in out.split(separator: "\n", omittingEmptySubsequences: false) {
        if line.hasPrefix(pm) {
            flush()
            let f = line.dropFirst(pm.count).components(separatedBy: TMUX_SEP)    // session, history, flags, pane
            if f.count >= 4, let h = Int(f[1]), f[3].hasPrefix("%") { cur = .pane(f[0], f[3], f[2] == "11", h, f.count >= 5 && f[4].hasPrefix("@") ? f[4] : "") }
        } else if line.hasPrefix(cm) {
            flush(); cur = .chat(String(line.dropFirst(cm.count)))
        } else if line.hasPrefix(em) {
            flush(); r.complete = true; break
        } else if case .none = cur { continue }
        else { body.append(line) }
    }
    if !r.complete { flush() }
    for (k, v) in r.panes { r.panes[k] = v.filter { $0.active } + v.filter { !$0.active } }
    return r
}

// MARK: chat history

/// Lines of a Claude Code transcript (jsonl) with their time, oldest → newest. Same blocks as Peek's transcriptText
/// (user + assistant text), split into lines, empty lines dropped, capped at SRCH_LINE_MAX.
func srchChatLines(_ jsonl: String) -> [(text: String, at: Int64?)] {
    var out: [(text: String, at: Int64?)] = []
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let iso2 = ISO8601DateFormatter()
    for line in jsonl.split(separator: "\n") {
        guard line.first == "{", let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let type = j["type"] as? String, type == "assistant" || type == "user",
              let msg = j["message"] as? [String: Any] else { continue }
        let at = (j["timestamp"] as? String).flatMap { iso.date(from: $0) ?? iso2.date(from: $0) }.map { Int64($0.timeIntervalSince1970 * 1000) }
        var texts: [String] = []
        if let s = msg["content"] as? String { texts = [s] }
        else { for b in (msg["content"] as? [[String: Any]]) ?? [] where b["type"] as? String == "text" { if let s = b["text"] as? String { texts.append(s) } } }
        for (n, t) in texts.enumerated() { out += srchMsgLines(t, user: type == "user" && n == 0, at: at) }
    }
    return out
}

/// One message's text -> lines (control chars out, tabs -> space, right-trimmed, empty dropped, capped). A user message's
/// first line gets "> ". Shared by the open-chat history and the 0.5.4 closed chats (Closed.swift).
func srchMsgLines(_ t: String, user: Bool, at: Int64?) -> [(text: String, at: Int64?)] {
    var out: [(text: String, at: Int64?)] = []
    var firstDone = false
    for l in t.split(separator: "\n", omittingEmptySubsequences: true) {
        var s = String(l.unicodeScalars.filter { $0.value >= 0x20 || $0 == "\t" }.map(Character.init)).replacingOccurrences(of: "\t", with: " ")
        while s.last?.isWhitespace == true { s.removeLast() }
        if s.trimmingCharacters(in: .whitespaces).isEmpty { continue }
        if s.unicodeScalars.count > SRCH_LINE_MAX { s = String(String.UnicodeScalarView(s.unicodeScalars.prefix(SRCH_LINE_MAX))) }
        out.append(((user && !firstDone ? "> " : "") + s, at))
        firstDone = true
    }
    return out
}

/// Dedupe key: a chat line and its scrollback copy rarely match byte for byte (the TUI adds "⏺ ", "> ", "❯ ", "⎿ ").
func srchDedupeKey(_ s: Substring) -> Substring {
    var t = s
    let lead: Set<Character> = ["⏺", "●", "❯", ">", "⎿", "│", " ", "\u{00A0}"]
    while let f = t.first, lead.contains(f) { t = t.dropFirst() }
    while let l = t.last, l == " " { t = t.dropLast() }
    return t
}

// MARK: local files

private var srchURLCache: [String: URL] = [:]
private let srchURLLock = NSLock()
/// ~/.claude/projects/*/<sid>.jsonl on this Mac (cached).
func srchTranscriptURL(_ sid: String) -> URL? {
    srchURLLock.lock(); let known = srchURLCache[sid]; srchURLLock.unlock()
    if let u = known, FileManager.default.fileExists(atPath: u.path) { return u }
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    for d in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
        let u = d.appendingPathComponent("\(sid).jsonl")
        if FileManager.default.fileExists(atPath: u.path) { srchURLLock.lock(); srchURLCache[sid] = u; srchURLLock.unlock(); return u }
    }
    return nil
}
func srchTail(_ url: URL, _ bytes: Int) -> String {
    guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
    defer { try? h.close() }
    let end = (try? h.seekToEnd()) ?? 0
    try? h.seek(toOffset: end > UInt64(bytes) ? end - UInt64(bytes) : 0)
    let d = (try? h.readToEnd()) ?? Data()
    return String(decoding: d, as: UTF8.self)      // a cut first line fails JSON parsing and is skipped
}

/// Run a batch: local = /bin/sh, remote = one ssh (BatchMode, short connect timeout). nil = failed.
func srchRunBatch(sessions: [String], chats: [String], ssh: String?) -> SrchBatch? {
    let nonce = String(UUID().uuidString.prefix(8))
    if let host = ssh {
        let script = srchBatchScript(tmux: "tmux", sessions: sessions, chats: chats, chatBytes: SRCH_CHAT_BYTES_REMOTE, nonce: nonce)
        let (st, out) = sh("/usr/bin/ssh", ["-n", "-C", "-o", "BatchMode=yes", "-o", "ConnectTimeout=2", "--", host, script], timeout: 10)
        guard st == 0 else { return nil }
        let b = srchParseBatch(out, nonce: nonce)
        return b.complete ? b : nil
    }
    var b = SrchBatch(complete: true)
    if !sessions.isEmpty, let tm = Peek.tmuxPath() {
        let script = srchBatchScript(tmux: tm, sessions: sessions, chats: [], chatBytes: 0, nonce: nonce)
        let (st, out) = sh("/bin/sh", ["-c", script], timeout: 10)
        if st == 0 { b = srchParseBatch(out, nonce: nonce) } else { return nil }
    }
    for c in chats { if let u = srchTranscriptURL(c) { b.chats[c] = srchTail(u, SRCH_CHAT_BYTES_LOCAL) } }
    return b
}
