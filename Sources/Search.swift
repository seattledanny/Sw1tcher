// Search.swift — V15 search index (BUILD-NOTE-V15 §3, BRIDGE.md "V15 FINAL" results shape).
// Open windows only: window names, tmux scrollback (every pane of the window's session), saved chat history of the chats
// open in that window (only lines NOT already in its scrollback). In memory; case-insensitive substring; < 50 ms per key
// on 20 windows x 10k lines (tests/search_tests.swift prints the number). Main-thread API; fetching runs in the background.
import Foundation

struct SearchWin: Equatable {
    let id: String
    let name: String
    let session: String?        // tmux session (nil = no tmux: chats only)
    let host: String?           // tmux host (title host); used with `local == false` to pick the ssh target
    let local: Bool             // tmux on this Mac
    let chats: [String]         // Claude session ids of the chats open in this window
    let changedAt: Int64?       // entry lastActivity ms (moved = refresh this window)
    var window: String? = nil   // 0.6.0 one window: only this tmux window's panes ("@12"); nil = the whole session
}

struct SearchHit {
    let id: String
    let k: String               // name | line | chat
    let t: String
    let ms: Int                 // match start, UTF-16 units of t
    let ml: Int                 // match length, UTF-16
    let line: Int               // 1-based from the top of the pane's history; 0 for name/chat
    let of: Int                 // history length (chat: chat lines; name: 0)
    let pane: String            // "%12"; "" for name/chat
    let at: Int64?              // chat line time (chat hits only)
    func json() -> [String: Any] {
        ["id": id, "k": k, "t": t, "ms": ms, "ml": ml, "line": line, "of": of, "pane": pane, "at": at.map { NSNumber(value: $0) } ?? NSNull()]
    }
}

struct SearchResult {
    let hits: [SearchHit]
    let total: Int              // all matching lines (+ names), before the per-window cap
    let windows: Int            // windows with at least one hit
    let ms: Double
    let searched: [String: Int] // windows, local, remote, chats, lines, offline
    func json(seq: Int, q: String) -> [String: Any] {
        ["seq": seq, "q": q, "ms": (ms * 10).rounded() / 10, "total": total, "windows": windows,
         "searched": searched, "hits": hits.map { $0.json() }]
    }
}

/// One window's searchable text (immutable; replaced whole by a refresh).
final class SrchWinText {
    let session: String?
    let host: String?
    let panes: [SrchPane]
    let chatAll: [(text: String, at: Int64?)]     // every chat line (context for the card), oldest → newest
    let chatBuf: SrchBuf                          // only chat lines NOT in the scrollback
    let chatIdx: [Int]                            // chatBuf line → chatAll index
    let chatIds: [String]
    let fetchedAt: Date
    let chatAt: Date
    let changedAt: Int64?
    init(session: String?, host: String?, panes: [SrchPane], chatAll: [(text: String, at: Int64?)], chatIds: [String],
         fetchedAt: Date, chatAt: Date, changedAt: Int64?) {
        self.session = session; self.host = host; self.panes = panes; self.chatAll = chatAll; self.chatIds = chatIds
        self.fetchedAt = fetchedAt; self.chatAt = chatAt; self.changedAt = changedAt
        var seen = Set<Substring>()
        for p in panes where !chatAll.isEmpty { for i in 0..<p.buf.count { let k = srchDedupeKey(Substring(p.buf.line(i))); if !k.isEmpty { seen.insert(k) } } }
        var keep: [String] = [], idx: [Int] = []
        for (i, c) in chatAll.enumerated() where !seen.contains(srchDedupeKey(Substring(c.text))) { keep.append(c.text); idx.append(i) }
        chatBuf = SrchBuf(lines: keep); chatIdx = idx
    }
    var lineCount: Int { panes.reduce(0) { $0 + $1.buf.count } + chatBuf.count }
}

/// UTF-16 start/length of `q` in `t`, case-insensitive (0,0 if the fold differs; the row still shows).
func srchMatchRange(_ t: String, _ q: String) -> (Int, Int) {
    let r = (t as NSString).range(of: q, options: [.caseInsensitive])
    return r.location == NSNotFound ? (0, 0) : (r.location, r.length)
}

final class SearchIndex {
    private let sshTarget: String?
    var onUpdated: (() -> Void)?
    /// A window's text is refreshed when its changedAt moved or it is older than this (the app calls refresh ~3 s open / ~30 s closed).
    var staleAfter: TimeInterval = 10
    /// Chat transcripts: at most this often (unless the chat list changed or force).
    var chatEvery: TimeInterval = 60

    private var wins: [String: SearchWin] = [:]
    private var order: [String] = []
    private(set) var texts: [String: SrchWinText] = [:]
    private var localBusy = false, remoteBusy = false
    private var sshDownUntil = Date.distantPast
    private var localDownUntil = Date.distantPast   // review fix: a failed local batch backs off too (logged once)
    private let q = DispatchQueue(label: "sw1.search", qos: .utility, attributes: .concurrent)

    init(sshTarget: String?) { self.sshTarget = sshTarget }

    /// The OPEN windows now. Text of windows no longer open is dropped (closed chats are never searched).
    func setWindows(_ ws: [SearchWin]) {
        var m: [String: SearchWin] = [:]
        for w in ws { m[w.id] = w }
        wins = m; order = ws.map { $0.id }
        for (id, t) in texts {
            guard let w = m[id] else { texts[id] = nil; continue }
            if t.session != w.session || (w.session != nil && t.host != w.host) { texts[id] = nil }   // moved to another session
        }
    }

    private func sshFor(_ w: SearchWin) -> String? {
        guard !w.local, let h = w.host else { return nil }
        return sshHostFor(target: sshTarget, titleHost: h)
    }

    /// Background refresh of windows that changed or went stale. Remote = ONE ssh per batch; 30 s back-off on failure.
    func refresh(force: Bool = false) {
        let now = Date()
        struct Job { let w: SearchWin; let panes: Bool; let chats: Bool; let old: SrchWinText? }
        var localJobs: [Job] = [], remoteJobs: [Job] = [], remoteHost: String?
        for id in order {
            guard let w = wins[id] else { continue }
            let old = texts[id]
            let ssh = sshFor(w)
            let remote = !w.local && (w.session != nil || !w.chats.isEmpty)
            if remote && ssh == nil { continue }                     // a remote window but no `remote.ssh`: name only
            let paneDue = w.session != nil && (force || old == nil || old!.changedAt != w.changedAt || now.timeIntervalSince(old!.fetchedAt) > staleAfter)
            let chatDue = !w.chats.isEmpty && (force || old == nil || old!.chatIds != w.chats || now.timeIntervalSince(old!.chatAt) > chatEvery)
            let chatGone = w.chats.isEmpty && !(old?.chatAll.isEmpty ?? true)      // its chat closed: drop those lines
            if !paneDue && !chatDue && !chatGone { continue }
            let j = Job(w: w, panes: paneDue, chats: chatDue, old: old)
            if remote { remoteJobs.append(j); remoteHost = remoteHost ?? ssh } else { localJobs.append(j) }
        }
        func run(_ jobs: [Job], ssh: String?, done: @escaping (Bool) -> Void) {
            let sessions = Array(Set(jobs.filter { $0.panes }.compactMap { $0.w.session })).sorted()
            let chats = Array(Set(jobs.filter { $0.chats }.flatMap { $0.w.chats })).sorted()
            q.async { [weak self] in
                let batch = (sessions.isEmpty && chats.isEmpty) ? SrchBatch(complete: true) : srchRunBatch(sessions: sessions, chats: chats, ssh: ssh)
                var built: [String: SrchWinText] = [:]
                if let b = batch {
                    let t = Date()
                    var parsed: [String: [(text: String, at: Int64?)]] = [:]
                    for (c, s) in b.chats { parsed[c] = srchChatLines(s) }
                    for j in jobs {
                        let panes = j.panes ? (b.panes[j.w.session ?? ""] ?? []).filter { j.w.window == nil || $0.window == j.w.window } : (j.old?.panes ?? [])
                        var chatAll = j.old?.chatAll ?? []
                        if j.chats || j.w.chats.isEmpty {
                            chatAll = j.w.chats.flatMap { parsed[$0] ?? [] }
                            if j.w.chats.count > 1 { chatAll.sort { ($0.at ?? 0) < ($1.at ?? 0) } }    // stable: same-time lines keep order
                        }
                        built[j.w.id] = SrchWinText(session: j.w.session, host: j.w.host, panes: panes, chatAll: chatAll, chatIds: j.w.chats,
                                                    fetchedAt: j.panes ? t : (j.old?.fetchedAt ?? t), chatAt: j.chats ? t : (j.old?.chatAt ?? t),
                                                    changedAt: j.w.changedAt)
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    for (id, t) in built where self.wins[id] != nil {
                        let w = self.wins[id]!
                        if w.session == t.session { self.texts[id] = t }        // the window moved session meanwhile → next refresh
                    }
                    done(batch != nil)
                    if !built.isEmpty { self.onUpdated?() }
                }
            }
        }
        if !localJobs.isEmpty && !localBusy && now >= localDownUntil {
            localBusy = true
            run(localJobs, ssh: nil) { [weak self] ok in
                guard let self else { return }
                self.localBusy = false
                if !ok {
                    if Date() >= self.localDownUntil { Log.w("search: local tmux batch failed (timeout?), pausing 15 s") }
                    self.localDownUntil = Date().addingTimeInterval(15)
                }
            }
        }
        if !remoteJobs.isEmpty, let host = remoteHost, !remoteBusy, now >= sshDownUntil {
            remoteBusy = true
            run(remoteJobs, ssh: host) { [weak self] ok in
                guard let self else { return }
                self.remoteBusy = false
                if !ok {
                    if Date() >= self.sshDownUntil { Log.w("search: ssh \(host) batch failed, pausing 30 s") }
                    self.sshDownUntil = Date().addingTimeInterval(30)
                }
            }
        }
    }

    /// Synchronous search over what is in memory. `order` = entry ids hot first (windows not in it come after, in setWindows order).
    func query(_ qs: String, order ord: [String], perWindow: Int = 60) -> SearchResult {
        let t0 = DispatchTime.now().uptimeNanoseconds
        let needle = Array(qs.lowercased().utf8)
        var hits: [SearchHit] = [], total = 0, winsHit = 0
        var seen = Set<String>(), ids: [String] = []
        for id in ord + order where wins[id] != nil && !seen.contains(id) { seen.insert(id); ids.append(id) }
        if !needle.isEmpty && !qs.contains("\n") {
            for id in ids {
                let w = wins[id]!
                var mine: [SearchHit] = []
                var count = 0
                if w.name.lowercased().contains(qs.lowercased()) {
                    let (s, l) = srchMatchRange(w.name, qs)
                    mine.append(SearchHit(id: id, k: "name", t: w.name, ms: s, ml: l, line: 0, of: 0, pane: "", at: nil)); count += 1
                }
                if let tx = texts[id] {
                    for p in tx.panes {
                        let m = p.buf.matches(needle)
                        count += m.count
                        for i in m.reversed() {                       // newest (bottom) first
                            if mine.count >= perWindow { break }
                            let t = p.buf.line(i); let (s, l) = srchMatchRange(t, qs)
                            mine.append(SearchHit(id: id, k: "line", t: t, ms: s, ml: l, line: p.base + i + 1, of: p.total, pane: p.pane, at: nil))
                        }
                    }
                    let m = tx.chatBuf.matches(needle)
                    count += m.count
                    for i in m.reversed() {
                        if mine.count >= perWindow { break }
                        let t = tx.chatBuf.line(i); let (s, l) = srchMatchRange(t, qs)
                        mine.append(SearchHit(id: id, k: "chat", t: t, ms: s, ml: l, line: 0, of: tx.chatAll.count, pane: "", at: tx.chatAll[tx.chatIdx[i]].at))
                    }
                }
                total += count
                if count > 0 { winsHit += 1 }
                hits += mine
            }
        }
        // review fix: count windows whose text is LOADED (a remote window with ssh down is not "searched"; names still are)
        var st = ["windows": 0, Config.local: 0, Config.remote: 0, "chats": 0, "lines": 0, "offline": 0]
        for (id, w) in wins {
            let loaded = texts[id] != nil || (w.session == nil && w.chats.isEmpty)
            if loaded { st["windows", default: 0] += 1; st[w.local ? Config.local : Config.remote, default: 0] += 1 } else { st["offline", default: 0] += 1 }
        }
        st["lines"] = texts.values.reduce(0) { $0 + $1.lineCount }
        st["chats"] = Set(texts.values.filter { !$0.chatAll.isEmpty }.flatMap { $0.chatIds }).count
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
        return SearchResult(hits: hits, total: total, windows: winsHit, ms: ms, searched: st)
    }

    /// Last n non-empty lines for Cards (TUI chrome dropped): the window's active pane, else its chat history.
    func lastLines(id: String, n: Int) -> [String] {
        guard let tx = texts[id], n > 0 else { return [] }
        if let p = tx.panes.first, p.buf.count > 0 {
            let from = max(0, p.buf.count - max(80, n * 20))
            let text = dropTUIChrome((from..<p.buf.count).map { p.buf.line($0) }.joined(separator: "\n"))
            let l = text.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            if !l.isEmpty { return Array(l.suffix(n)) }
        }
        return Array(tx.chatAll.suffix(n).map { $0.text })
    }

    /// 2 lines before and after a chat-history line (the newest copy of that text), for the card pop-up.
    func chatContext(id: String, text: String) -> (before: [String], after: [String])? {
        guard let tx = texts[id], let i = tx.chatAll.lastIndex(where: { $0.text == text }) else { return nil }
        let a = tx.chatAll
        return (Array(a[max(0, i - 2)..<i].map { $0.text }), Array(a[(i + 1)..<min(a.count, i + 3)].map { $0.text }))
    }

    // tests: load text without tmux / ssh
    func _testSet(id: String, panes: [SrchPane], chat: [(text: String, at: Int64?)] = []) {
        let w = wins[id]
        texts[id] = SrchWinText(session: w?.session, host: w?.host, panes: panes, chatAll: chat, chatIds: w?.chats ?? [],
                                fetchedAt: Date(), chatAt: Date(), changedAt: w?.changedAt)
    }
}
