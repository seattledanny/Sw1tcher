// Closed.swift — 0.5.4 "Closed" tab of the search panel: Claude chats closed in the last 30 days, this Mac + the remote Mac.
// Source: the saved transcripts ~/.claude/projects/*/<sid>.jsonl on each Mac. Closed = no live claude has that sid
// (~/.claude/sessions/<pid>.json + pid alive). Skipped: headless jobs (entrypoint sdk-cli), subagent/sidechain lines,
// transcripts with no real user turn. ONE small python scan per Mac (here: /bin/sh, remote: one ssh), both the same script.
// Closed chats never change, so their text is fetched once and kept (the scan only sends sid:mtime keys we already have).
// Enter = reopen (Reopen in App.swift + GhosttyScript.newTab). Nothing leaves the Macs.
import Foundation

let CLOSED_DAYS = 30
/// Text kept per closed chat (characters, newest kept).
let CLOSED_CHARS = 400_000

/// Fresh chats per scan (newest first): the first scan of a Mac comes in several small runs, never one huge one (review).
let CLOSED_PER_SCAN = 30

/// The scanner. argv[1] = comma list of "sid:mtimeMs" we already hold (those come back as {"sid","mt","have":1} only),
/// argv[2] days, argv[3] chars per chat, argv[4] max fresh chats this run.
/// Output: line 1 {"live":[sids]}, then one JSON object per closed chat, then {"end":1,"more":0|1}. ASCII only (json default).
let CLOSED_SCAN_PY = #"""
import json,glob,os,sys,time
H=os.path.expanduser('~'); now=time.time()
have=set(x for x in (sys.argv[1] if len(sys.argv)>1 else '').split(',') if x)
DAYS=int(sys.argv[2]) if len(sys.argv)>2 else 30; CAP=int(sys.argv[3]) if len(sys.argv)>3 else 400000; MAXN=int(sys.argv[4]) if len(sys.argv)>4 else 30
live=set()
for f in glob.glob(H+'/.claude/sessions/*.json'):
  try:
    j=json.load(open(f)); pid=int(j.get('pid') or 0)
    if pid<=0: continue
    try: os.kill(pid,0)
    except ProcessLookupError: continue
    except Exception: pass
    if j.get('sessionId'): live.add(j['sessionId'])
  except Exception: pass
w=sys.stdout.write
w(json.dumps({'live':sorted(live)})+'\n')
NOISE=('<command-','<local-command','Caveat:','<system-reminder','<bash-','<task-notification')
fs=[]
for f in glob.glob(H+'/.claude/projects/*/*.jsonl'):
  try: mt=os.path.getmtime(f)
  except OSError: continue
  if now-mt<=DAYS*86400: fs.append((mt,f))
fs.sort(reverse=True); fresh=0; more=0
for mt,f in fs:
  sid=os.path.basename(f)[:-6]
  if sid in live: continue
  mts=int(mt*1000)
  if '%s:%d'%(sid,mts) in have: w(json.dumps({'sid':sid,'mt':mts,'have':1})+'\n'); continue
  if fresh>=MAXN or time.time()-now>12: more=1; continue
  ep=None; names={}; first=None; cwd=None; real=0; msgs=[]; n=0
  try:
    for line in open(f,encoding='utf-8',errors='replace'):
      n+=1
      if ep is None and n>60: break
      if '"entrypoint":"sdk-cli"' in line: ep='sdk-cli'; break
      try: j=json.loads(line)
      except Exception: continue
      t=j.get('type')
      if t=='custom-title' and j.get('customTitle'): names['c']=j['customTitle']
      elif t=='agent-name' and j.get('agentName'): names['a']=j['agentName']
      elif t=='ai-title' and j.get('aiTitle'): names['i']=j['aiTitle']
      if t not in ('user','assistant'): continue
      if j.get('isSidechain'): continue
      if ep is None and j.get('entrypoint'): ep=j['entrypoint']
      if cwd is None and j.get('cwd'): cwd=j['cwd']
      if j.get('isMeta'): continue
      c=(j.get('message') or {}).get('content')
      if isinstance(c,str): tx=[c]
      elif isinstance(c,list): tx=[b.get('text') or '' for b in c if isinstance(b,dict) and b.get('type')=='text']
      else: tx=[]
      tx=[x for x in tx if x.strip() and not x.lstrip().startswith(NOISE)]
      if not tx: continue
      u=t=='user'
      if u:
        real+=1
        if first is None: first=tx[0].strip().split('\n')[0][:200]
      msgs.append([1 if u else 0,j.get('timestamp') or '','\n'.join(tx)])
  except Exception: continue
  if ep!='cli' or real==0: w(json.dumps({'sid':sid,'mt':mts,'skip':1})+'\n'); continue
  tot=0; keep=[]
  for m in reversed(msgs):
    tot+=len(m[2]); keep.append(m)
    if tot>=CAP: break
  keep.reverse(); fresh+=1
  w(json.dumps({'sid':sid,'mt':mts,'cwd':cwd or '','name':names.get('c') or names.get('a') or names.get('i') or '','first':first or '','msgs':keep})+'\n')
w(json.dumps({'end':1,'more':more})+'\n')
"""#

/// The shell line that runs the scan (same on both Macs).
/// No Command Line Tools = /usr/bin/python3 is only an installer stub (it would pop a dialog): say so instead (review).
func closedScanCommand(have: [String]) -> String {
    "if /usr/bin/xcode-select -p >/dev/null 2>&1; then /usr/bin/python3 -c " + srchQuote(CLOSED_SCAN_PY) + " " + srchQuote(have.joined(separator: ","))
        + " \(CLOSED_DAYS) \(CLOSED_CHARS) \(CLOSED_PER_SCAN); else echo '{\"nopy\":1}'; fi"
}

/// One closed chat.
struct ClosedChat {
    let sid: String
    let mac: String            // Config.local | Config.remote
    let local: Bool
    let mt: Int64              // transcript mtime ms = when it closed
    let cwd: String
    let tname: String          // the transcript's own name (custom title / -n name / ai title), "" = none
    let first: String          // first real user line
    let ats: [Int64?]          // time of each line (the text lives in buf only: review, half the memory)
    let buf: SrchBuf
    var key: String { mac + ":" + sid }
}

struct ClosedScan {
    var live: Set<String> = []
    var keep: [String: Int64] = [:]          // sid → mt, for chats we already have (unchanged)
    var skip: Set<String> = []               // "sid:mt" of transcripts that are not chats (jobs, empty): sent back as have
    var fresh: [ClosedChat] = []
    var complete = false
    var more = false                         // more fresh chats wait for the next run
    var noPython = false
}

/// Parse the scanner output. A cut output (no end line) is not trusted (complete = false).
func parseClosedScan(_ out: String, mac: String, local: Bool) -> ClosedScan {
    var r = ClosedScan()
    let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let iso2 = ISO8601DateFormatter()
    for line in out.split(separator: "\n") {
        guard line.first == "{", let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
        if j["nopy"] != nil { r.noPython = true; break }
        if j["end"] != nil { r.complete = true; r.more = (j["more"] as? NSNumber)?.intValue == 1; break }
        if let l = j["live"] as? [String] { r.live = Set(l); continue }
        guard let sid = j["sid"] as? String, let mt = (j["mt"] as? NSNumber)?.int64Value else { continue }
        if j["have"] != nil { r.keep[sid] = mt; continue }
        if j["skip"] != nil { r.skip.insert("\(sid):\(mt)"); continue }
        var lines: [(text: String, at: Int64?)] = []
        for m in (j["msgs"] as? [[Any]]) ?? [] where m.count >= 3 {
            let user = (m[0] as? NSNumber)?.intValue == 1
            let at = (m[1] as? String).flatMap { iso.date(from: $0) ?? iso2.date(from: $0) }.map { Int64($0.timeIntervalSince1970 * 1000) }
            lines += srchMsgLines(m[2] as? String ?? "", user: user, at: at)
        }
        let c = ClosedChat(sid: sid, mac: mac, local: local, mt: mt, cwd: j["cwd"] as? String ?? "", tname: j["name"] as? String ?? "",
                           first: j["first"] as? String ?? "", ats: lines.map { $0.at }, buf: SrchBuf(lines: lines.map { $0.text }))
        r.fresh.append(c)
    }
    return r
}

/// One closed-tab row.
struct ClosedHit {
    let c: ClosedChat
    let name: String
    let icon: String?
    let k: String              // "line" | "name" | "none" (empty query)
    let t: String              // matching line ("" for none / name)
    let ms: Int, ml: Int
    let count: Int             // matching lines in this chat
    let at: Int64?
    func json() -> [String: Any] {
        ["cid": c.key, "sid": c.sid, "mac": c.mac, "name": name, "icon": icon.map { $0 as Any } ?? NSNull(), "path": tmuxFolder(c.cwd),
         "mt": NSNumber(value: c.mt), "k": k, "t": t, "ms": ms, "ml": ml, "count": count, "first": c.first,
         "at": at.map { NSNumber(value: $0) } ?? NSNull()]
    }
}

/// The Sw1tcher rename of a closed chat: key sid on this Mac, "remote:<sid>" for the remote Mac ("mini:<sid>" in older
/// databases), falling back to the bare sid.
func closedRename(_ c: ClosedChat, _ nm: [String: (name: String, icon: String?)]) -> (name: String, icon: String?)? {
    c.local ? nm[c.sid] : nm[Config.remote + ":" + c.sid] ?? nm["mini:" + c.sid] ?? nm[c.sid]
}

/// Name order: the Sw1tcher rename, else the transcript's own name, else the first user message.
func closedName(rename: String?, tname: String, first: String) -> String {
    if let r = rename?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty { return r }
    let t = tname.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty { return t }
    let f = first.trimmingCharacters(in: .whitespacesAndNewlines)
    return f.isEmpty ? "(no name)" : String(f.prefix(80))
}

/// tmux session name from a chat name: no '.' or ':' (tmux uses them), no control characters, 40 max, never empty.
func tmuxSessionName(_ name: String) -> String {
    var s = String(name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }.map(Character.init))
    s = s.replacingOccurrences(of: ".", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: "#", with: "-")
    s = s.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.count > 40 { s = String(s.prefix(40)).trimmingCharacters(in: .whitespaces) }
    return s.isEmpty ? "chat" : s
}

/// A free session name: "name", "name 2", "name 3"… (tmux refuses a taken name).
func freeSessionName(_ want: String, taken: Set<String>) -> String {
    if !taken.contains(want) { return want }
    var n = 2
    while taken.contains("\(want) \(n)") { n += 1 }
    return "\(want) \(n)"
}

/// Session ids only (they go into a shell line).
func validSid(_ s: String) -> Bool { s.range(of: #"\A[A-Za-z0-9-]{8,64}\z"#, options: .regularExpression) != nil }

/// The line that resumes the chat in a fresh login shell: the binary's full path, not a `claude` alias (an alias may cd
/// somewhere else first, and a resume only finds the chat from its own folder). Quoted only when the path needs it.
func resumeLine(sid: String, claude: String) -> String {
    let c = claude.range(of: #"\A[A-Za-z0-9_./~+-]+\z"#, options: .regularExpression) != nil ? claude : srchQuote(claude)
    return c + " --resume " + sid
}
/// Where claude usually lives (native installer first). Same list in the reopen script (remote side).
let CLAUDE_PLACES = ["$HOME/.local/bin/claude", "$HOME/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
/// The claude binary on this Mac. nil = not found.
func localClaudePath() -> String? {
    CLAUDE_PLACES.map { $0.replacingOccurrences(of: "$HOME", with: NSHomeDirectory()) }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// Find the hit line in a reopened chat's pane (joined capture): the newest line whose dedupe key contains the hit's key,
/// else the newest one holding the query. 0-based, nil = not on screen yet.
func reopenFindLine(joined: [String], target: String, q: String) -> Int? {
    let key = srchDedupeKey(Substring(target)).lowercased()
    let probe = key.count > 120 ? String(key.prefix(120)) : key
    if !probe.isEmpty, let i = joined.lastIndex(where: { srchDedupeKey(Substring($0)).lowercased().contains(probe) }) { return i }
    if !q.isEmpty, let i = joined.lastIndex(where: { $0.range(of: q, options: .caseInsensitive) != nil }) { return i }
    return nil
}

final class ClosedIndex {
    var sshTarget: String?                        // remote.ssh (nil = remote off: this Mac only)
    var onUpdated: (() -> Void)?
    var names: () -> [String: (name: String, icon: String?)] = { [:] }   // sid → Sw1tcher rename (sw1tcher.db chat_names)
    var staleAfter: TimeInterval = 20
    private(set) var chats: [String: ClosedChat] = [:]       // key mac:sid
    private var at: [String: Date] = [:]                     // mac → last good scan
    private var busy: Set<String> = []
    private var downUntil: [String: Date] = [:]
    private(set) var state: [String: String] = [:]           // mac → "ok" | "loading" | "offline" | "nopython"
    private var skips: [String: Set<String>] = [:]           // mac → "sid:mt" not-a-chat keys (never read again)
    private var forgotten: [String: Date] = [:]              // key → until: just reopened, a scan in flight must not bring it back
    private let q = DispatchQueue(label: "sw1.closed", qos: .utility, attributes: .concurrent)
    var scanner: ((_ have: [String], _ ssh: String?) -> (Int32, String))?    // tests swap this

    init(sshTarget: String?) { self.sshTarget = sshTarget }

    /// This Mac's id (state key and ClosedChat.mac).
    let localMac = Config.local

    func refresh(force: Bool = false) {
        let lm = localMac
        scan(mac: lm, local: true, ssh: nil, force: force)
        if let t = sshTarget, !t.isEmpty, !t.hasPrefix("-") { scan(mac: Config.remote, local: false, ssh: t, force: force) }
    }

    private func scan(mac: String, local: Bool, ssh: String?, force: Bool) {
        if busy.contains(mac) { return }
        if let d = downUntil[mac], Date() < d { return }
        if !force, let t = at[mac], Date().timeIntervalSince(t) < staleAfter { return }
        busy.insert(mac)
        if at[mac] == nil { state[mac] = "loading" }
        let have = chats.values.filter { $0.mac == mac }.map { "\($0.sid):\($0.mt)" } + Array(skips[mac] ?? [])
        let run = scanner
        q.async { [weak self] in
            let (st, out) = run?(have, ssh) ?? {
                let cmd = closedScanCommand(have: have)
                if let h = ssh { return sh("/usr/bin/ssh", ["-n", "-C", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", h, cmd], timeout: 45) }
                return sh("/bin/sh", ["-c", cmd], timeout: 30)
            }()
            let r = st == 0 ? parseClosedScan(out, mac: mac, local: local) : ClosedScan()
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy.remove(mac)
                if r.noPython {
                    if self.state[mac] != "nopython" { Log.w("closed: \(mac) has no Command Line Tools (python3), no closed chats from it") }
                    self.downUntil[mac] = Date().addingTimeInterval(600); self.state[mac] = "nopython"; self.onUpdated?(); return
                }
                guard r.complete else {
                    Log.w("closed: scan \(mac) failed (\(st)) \(out.prefix(160).replacingOccurrences(of: "\n", with: " ")), pausing 30 s")
                    self.downUntil[mac] = Date().addingTimeInterval(30); self.state[mac] = "offline"; self.onUpdated?(); return
                }
                var next = self.chats.filter { $0.value.mac != mac }
                var sk = r.skip
                for (sid, mt) in r.keep {
                    if let c = self.chats[mac + ":" + sid], c.mt == mt { next[c.key] = c }
                    else if self.skips[mac]?.contains("\(sid):\(mt)") == true { sk.insert("\(sid):\(mt)") }
                }
                self.skips[mac] = sk
                let now = Date(); self.forgotten = self.forgotten.filter { $0.value > now }
                for c in r.fresh where self.forgotten[c.key] == nil { next[c.key] = c }
                let added = r.fresh.count, gone = self.chats.values.filter { $0.mac == mac }.count + added - next.values.filter { $0.mac == mac }.count
                self.chats = next; self.at[mac] = r.more ? .distantPast : Date(); self.state[mac] = r.more ? "loading" : "ok"   // more = next run soon
                if added > 0 || gone > 0 { Log.w("closed: \(mac) +\(added) new, \(gone) gone, \(next.values.filter { $0.mac == mac }.count) closed chats") }
                self.onUpdated?()
                if r.more { self.scan(mac: mac, local: local, ssh: ssh, force: true) }      // next chunk right away
            }
        }
    }

    /// Rows: one per chat, newest-closed first. Empty query = every closed chat. `cap` rows max.
    func query(_ qs: String, cap: Int = 200) -> (hits: [ClosedHit], total: Int, chats: Int) {
        let nm = names()
        let needle = Array(qs.lowercased().utf8)
        var out: [ClosedHit] = [], total = 0
        for c in chats.values.sorted(by: { $0.mt != $1.mt ? $0.mt > $1.mt : $0.key < $1.key }) {
            let r = closedRename(c, nm)
            let name = closedName(rename: r?.name, tname: c.tname, first: c.first)
            if needle.isEmpty {
                out.append(ClosedHit(c: c, name: name, icon: r?.icon, k: "none", t: "", ms: 0, ml: 0, count: 0, at: nil)); continue
            }
            let m = c.buf.matches(needle)
            let nameHit = name.lowercased().contains(qs.lowercased()) || tmuxFolder(c.cwd).lowercased().contains(qs.lowercased())
            if m.isEmpty && !nameHit { continue }
            total += m.count + (nameHit ? 1 : 0)
            if let i = m.last {
                let t = c.buf.line(i); let (s, l) = srchMatchRange(t, qs)
                out.append(ClosedHit(c: c, name: name, icon: r?.icon, k: "line", t: t, ms: s, ml: l, count: m.count, at: i < c.ats.count ? c.ats[i] : nil))
            } else {
                out.append(ClosedHit(c: c, name: name, icon: r?.icon, k: "name", t: "", ms: 0, ml: 0, count: 0, at: nil))
            }
        }
        let n = out.count
        return (Array(out.prefix(cap)), total, n)
    }

    func chat(_ key: String) -> ClosedChat? { chats[key] }
    /// It is open again: drop it now (the next scan agrees).
    func forget(_ key: String) { chats[key] = nil; forgotten[key] = Date().addingTimeInterval(60); onUpdated?() }

    func _testSet(_ c: ClosedChat) { chats[c.key] = c }
}
