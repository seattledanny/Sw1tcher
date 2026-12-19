// Context.swift — 0.6.0 fullness bar: how full each chat's context is, and whether it was compacted.
// Source = the chat's transcript ~/.claude/projects/<dir>/<sid>.jsonl:
//   context now = the LAST main-chain assistant message's usage: input + cache_creation_input + cache_read_input tokens;
//   a compaction = a {"type":"system","subtype":"compact_boundary"} line (its compactMetadata.postTokens = the new size).
// Read incrementally (only the bytes added since the last poll); lines are only JSON-parsed if they can matter.
// The remote Mac: its ssh poll prints "@@CTX@@ <sid> <in>,<cc>,<cr> <compactions>" lines (tmuxRemoteScript).
import Foundation

struct CtxInfo: Equatable {
    var tok: Int = 0          // tokens in context now (0 = no assistant reply yet)
    var cmp: Int = 0          // compactions in this chat so far
    var model: String = ""    // 0.7.14: the model of the last main-chain reply ("claude-opus-5-5"), "" = not known yet
}

/// The window used for "% full". Default 400k: chats were seen to auto-compact at ~370k (compactMetadata.preTokens 368-372k),
/// so 100% ≈ compaction. A chat already past it (1M models) uses 1M. Setting `ctx.window` overrides.
func ctxWindow(tok: Int, setting: Int?) -> Int {
    let base = (setting ?? 0) >= 50_000 ? setting! : 400_000
    return tok > base ? 1_000_000 : base
}
func ctxPct(_ c: CtxInfo, window: Int) -> Int { window > 0 ? min(100, Int((Double(c.tok) / Double(window) * 100).rounded())) : 0 }
/// Amber nudge: past ~70% full or after a compaction.
func ctxNudge(_ c: CtxInfo, window: Int) -> Bool { c.cmp > 0 || ctxPct(c, window: window) >= 70 }

/// One transcript line → (tokens now?, compaction?). nil = the line doesn't matter.
func ctxScanLine(_ line: Substring) -> (tok: Int?, compact: Bool, model: String?)? {
    let isUsage = line.contains("\"usage\""), isCmp = line.contains("\"compact_boundary\"")
    guard isUsage || isCmp, let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
    if (j["type"] as? String) == "system" && (j["subtype"] as? String) == "compact_boundary" {
        let post = ((j["compactMetadata"] as? [String: Any])?["postTokens"] as? NSNumber)?.intValue
        return (post, true, nil)
    }
    guard (j["type"] as? String) == "assistant", (j["isSidechain"] as? Bool) != true,
          let msg = j["message"] as? [String: Any], let u = msg["usage"] as? [String: Any] else { return nil }
    func n(_ k: String) -> Int { (u[k] as? NSNumber)?.intValue ?? 0 }
    let t = n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens")
    let m = (msg["model"] as? String).flatMap { $0.isEmpty || $0.hasPrefix("<") ? nil : $0 }   // "<synthetic>" = not a model
    return t > 0 || m != nil ? (t > 0 ? t : nil, false, m) : nil
}

/// Fold lines (oldest → newest) into the running info.
func ctxFold(_ start: CtxInfo, lines: [Substring]) -> CtxInfo {
    var c = start
    for l in lines { guard let r = ctxScanLine(l) else { continue }; if r.compact { c.cmp += 1 }; if let t = r.tok { c.tok = t }; if let m = r.model { c.model = m } }
    return c
}

/// "@@CTX@@ <sid> <in>,<cc>,<cr> <n>" (remote poll) → (sid, info). The usage part may be empty (no reply yet).
func parseCtxLine(_ line: Substring) -> (String, CtxInfo)? {
    guard line.hasPrefix("@@CTX@@ ") else { return nil }
    let f = line.dropFirst(8).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    guard f.count == 3 || f.count == 4, validSidLoose(f[0]), let cmp = Int(f[2]) else { return nil }
    let nums = f[1].split(separator: ",", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
    let m = f.count == 4 && f[3].range(of: #"\A[A-Za-z0-9._\[\]-]{1,64}\z"#, options: .regularExpression) != nil ? f[3] : ""   // 0.7.14
    return (f[0], CtxInfo(tok: nums.count == 3 ? nums.reduce(0, +) : 0, cmp: cmp, model: m))
}
func validSidLoose(_ s: String) -> Bool { !s.isEmpty && s.count <= 64 && s.range(of: #"\A[A-Za-z0-9-]+\z"#, options: .regularExpression) != nil }

/// Incremental reader, one per Mac (local files). Thread-safe; called from the chats poll queue.
final class CtxReader {
    private struct St { var size: Int; var mtime: Date?; var info: CtxInfo; var tail: Data }
    private var st: [String: St] = [:]
    private let lock = NSLock()

    /// nil = no file. A file that shrank (rewritten) is read again from the start.
    func read(_ path: String) -> CtxInfo? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path), let size = (attrs[.size] as? NSNumber)?.intValue else { return nil }
        let mt = attrs[.modificationDate] as? Date
        lock.lock(); var s = st[path]; lock.unlock()
        if let x = s, x.size == size, x.mtime == mt { return x.info }
        if s == nil || size <= s!.size { s = St(size: 0, mtime: nil, info: CtxInfo(), tail: Data()) }      // shrank / rewritten same size: from the start
        guard let h = FileHandle(forReadingAtPath: path) else { return s?.info }
        defer { try? h.close() }
        var cur = s!
        do { try h.seek(toOffset: UInt64(cur.size)) } catch { return cur.info }
        var buf = cur.tail
        while true {
            guard let chunk = try? h.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            buf.append(chunk); cur.size += chunk.count
            if let nl = buf.lastIndex(of: 0x0A) {
                let whole = buf[buf.startIndex...nl]
                let text = String(decoding: whole, as: UTF8.self)
                cur.info = ctxFold(cur.info, lines: text.split(separator: "\n"))
                buf = Data(buf[buf.index(after: nl)...])
            }
            if buf.count > 8 << 20 { buf = Data() }          // one giant line (pasted file): skip it, don't hold it
        }
        cur.tail = buf; cur.mtime = mt
        lock.lock(); st[path] = cur; if st.count > 300 { st = [path: cur] }; lock.unlock()
        return cur.info
    }
}

/// The remote side: appended to the one ssh poll. Per live chat: the last usage triple in the last 400 KB + compactions.
func ctxRemoteScriptPart() -> String {
    "for f in ~/.claude/sessions/*.json; do p=${f##*/}; p=${p%.json}; case $p in *[!0-9]*) continue;; esac; kill -0 \"$p\" 2>/dev/null || continue; " +
    "s=$(sed -n 's/.*\"sessionId\":\"\\([A-Za-z0-9-]*\\)\".*/\\1/p' \"$f\" | head -n 1); [ -n \"$s\" ] || continue; " +
    "t=$(ls ~/.claude/projects/*/\"$s\".jsonl 2>/dev/null | head -n 1); [ -n \"$t\" ] || continue; " +
    // review: the last usage object, each field on its own (any key order)
    "z=$(tail -c 400000 \"$t\" | grep -o '\"usage\":{[^}]*' | tail -n 1); " +
    "g(){ printf '%s' \"$z\" | grep -o \"\\\"$1\\\":[0-9]*\" | head -n 1 | tr -cd '0-9'; }; " +
    "u=\"$(g input_tokens),$(g cache_creation_input_tokens),$(g cache_read_input_tokens)\"; [ \"$u\" = ',,' ] && u=''; " +
    "c=$(tail -c 3000000 \"$t\" | grep -c '\"subtype\":\"compact_boundary\"'); m=$(tail -c 400000 \"$t\" | grep -o '\"model\":\"[A-Za-z0-9._-]*\"' | tail -n 1 | cut -d'\"' -f4); echo \"@@CTX@@ $s $u $c $m\"; done"
}
