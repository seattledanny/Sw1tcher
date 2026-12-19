// Team.swift — OPTIONAL extra (config.json "agents"; off and hidden when unset): which headless agent jobs are busy, on what.
// Headless jobs (e.g. `claude -p` runs started by a script) never show as a chat window, so a launcher writes job files
// into one folder (format: AI-SETUP.md). Every 15 s we read that folder (here, or on the remote Mac over the one ssh):
// running jobs (no .done, launcher pid alive) + jobs done in the last 30 min.
// Per job: agent, its short title (.summary, else the brief's first line) and the step it's on (.steps.json).
// Read-only: the script only reads files and checks pids. Nothing is written or started anywhere.
import Foundation

final class TeamPoll {
    private var missingSaid = false
    var config = Config()               // agentsDir / agentsOnRemote / rolesURL / remoteSSH
    private(set) var jobs: [[String: Any]] = []
    private(set) var people: [[String: Any]] = []     // 0.7.11: every agent (name, role, last job) for the Agents view
    private var busy = false
    private var lastAt = Date.distantPast
    private var downUntil = Date.distantPast
    private var lastSig = ""
    var changed: (() -> Void)?

    static let script = """
import os,json,time,glob
R=os.path.expanduser(RUNS); now=time.time(); out=[]; last={}
def rd(p):
    try:
        with open(p) as f: return f.read()
    except Exception: return None
def title(b,j):
    ab=(rd(b+'.summary') or '').strip().split('\\n')[0]
    if not ab:
        ab=(rd(j) or '').strip().split('\\n')[0]
        for sep in (' — ',' - ','. '):
            if sep in ab: ab=ab.split(sep)[0]; break
    return ab[:120]
def alive(pid):
    try: os.kill(pid,0); return pid>0
    except Exception: return False
def clones(base):
    # 0.7.15: running clones (sub-agents) of a job: clones/<id>.log start/stop lines (hook), task names from the
    # job's transcript (toolUseResult agentId + description). Unnamed running ones are matched to open Agent calls in order.
    L=rd(R+'/clones/'+base+'.log')
    if not L: return []
    run={}; tps=[]
    for ln in L.split('\\n'):
        f=ln.split(' ',3)
        if len(f)>=3 and f[1]=='start': run[f[2]]={'id':f[2],'type':(f[3] if len(f)>3 else ''),'start':int(f[0])*1000}
        elif len(f)>=3 and f[1]=='stop': run.pop(f[2],None)
        elif len(f)==4 and f[1]=='session': tps.append(f[3])
    if not run: return []
    names={}; opens=[]
    for tp in tps[-3:]:
        try:
            with open(tp,'rb') as fh:
                fh.seek(0,2); n=fh.tell(); fh.seek(max(0,n-12000000)); data=fh.read().decode('utf-8','ignore')
        except Exception: continue
        done=set()
        for ln in data.split('\\n'):
            if '"Agent"' not in ln and '"Task"' not in ln and '"agentId"' not in ln and 'tool_result' not in ln: continue
            try: x=json.loads(ln)
            except Exception: continue
            tr=x.get('toolUseResult')
            if isinstance(tr,dict) and tr.get('agentId'): names[tr['agentId']]=str(tr.get('description') or '')[:90]
            c=(x.get('message') or {}).get('content')
            if isinstance(c,list):
                for bk in c:
                    if bk.get('type')=='tool_use' and bk.get('name') in ('Agent','Task'): opens.append((bk.get('id'),str((bk.get('input') or {}).get('description') or '')[:90]))
                    elif bk.get('type')=='tool_result': done.add(bk.get('tool_use_id'))
        opens=[o for o in opens if o[0] not in done]
    out=[]; spare=[o[1] for o in opens]
    for k,v in sorted(run.items(),key=lambda kv:kv[1]['start']):
        nm=names.get(k) or (spare.pop(0) if spare else '')
        out.append({'name':nm or ((v['type'] or 'clone')+' clone'),'type':v['type'],'start':v['start']})
    return out[:12]
for j in glob.glob(R+'/*.job'):
    try: mt=os.path.getmtime(j)
    except Exception: continue
    b=j[:-4]; base=os.path.basename(b); parts=base.split('-'); agent=parts[0]
    if agent not in last or mt>last[agent][0]: last[agent]=(mt,b,j)
    if now-mt>3*86400: continue
    pid=int(parts[-1]) if parts[-1].isdigit() else 0
    st='busy'; dt=None; ex=None
    if os.path.exists(b+'.done'):
        dt=os.path.getmtime(b+'.done')
        if now-dt>1800: continue
        st='done'; ex=(rd(b+'.done') or '').strip()
    elif not alive(pid): continue
    step=None; n=None; of=None; S=[]; sat=None
    try:
        D=json.loads(rd(b+'.steps.json') or '{}'); S=[{'t':str(x.get('t',''))[:90],'s':x.get('s')} for x in (D.get('steps') or [])]; sat=D.get('at')
        of=len(S) or None
        for i,x in enumerate(S):
            if x.get('s')=='now': step=x.get('t'); n=i+1; break
        if n is None and S and st=='done': n=of
    except Exception: pass
    cl=clones(base) if st=='busy' else []
    out.append({'id':base,'agent':agent,'st':st,'about':title(b,j),'clones':cl,'step':step,'n':n,'of':of,'steps':S if st=='busy' else [],
                'stepsAt':int(sat*1000) if sat else None,'start':int(mt*1000),'doneAt':int(dt*1000) if dt else None,'exit':ex})
out.sort(key=lambda x:(x['st']!='busy',-(x['doneAt'] or x['start'])))
people=[]
try:
    import urllib.request
    d=json.load(urllib.request.urlopen(ROLES,timeout=2)) if ROLES else {}
    for p in d.get('people',[]):
        pid=str(p.get('id') or '')
        if pid: people.append({'id':pid,'name':p.get('name') or pid,'role':str(p.get('role') or '').split(' · ')[0][:40]})
except Exception: pass
if not people: people=[{'id':a,'name':a,'role':''} for a in sorted(last)]
for p in people:
    L=last.get(p['id'])
    if not L: continue
    mt,b,j=L; dn=os.path.exists(b+'.done')
    p['last']={'about':title(b,j),'start':int(mt*1000),'doneAt':int(os.path.getmtime(b+'.done')*1000) if dn else None,
               'exit':(rd(b+'.done') or '').strip() if dn else None}
print(json.dumps({'jobs':out,'people':people}))
"""

    /// The script with the folder + roles URL set (JSON strings are valid Python string literals).
    static func script(runs: String, roles: String?) -> String {
        func lit(_ v: String?) -> String {
            guard let v, let d = try? JSONSerialization.data(withJSONObject: [v], options: .withoutEscapingSlashes), let s = String(data: d, encoding: .utf8) else { return "None" }
            return String(s.dropFirst().dropLast())
        }
        return "RUNS=\(lit(runs))\nROLES=\(lit(roles))\n" + TeamPoll.script
    }

    /// Called often (every 2 s tick); polls at most every 15 s, 60 s back-off when the folder can't be read.
    func tick() {
        guard config.hasAgents, let dir = config.agentsDir else { return }       // extra off: never runs
        guard !busy, Date().timeIntervalSince(lastAt) >= 15, Date() >= downUntil else { return }
        let local = !config.agentsOnRemote
        if local && !FileManager.default.fileExists(atPath: dir) {      // wrong or missing runsDir: say so once, show no old jobs
            if !missingSaid { Log.w("team: runsDir \(dir) not found; checking again every 60 s"); missingSaid = true }
            downUntil = Date().addingTimeInterval(60)
            if !jobs.isEmpty || !people.isEmpty { jobs = []; people = []; lastSig = ""; changed?() }
            return
        }
        missingSaid = false
        busy = true; lastAt = Date()
        let b64 = Data(TeamPoll.script(runs: dir, roles: config.rolesURL).utf8).base64EncodedString()
        let target = config.remoteSSH
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let cmd = "echo \(b64) | base64 -D | /usr/bin/python3 -"
            let (st, out) = local ? sh("/bin/sh", ["-c", cmd], timeout: 6)
                                  : sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", target!, cmd], timeout: 8)
            let line = out.split(separator: "\n").last.map(String.init) ?? ""
            let obj = st == 0 ? (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] : nil
            let parsed = obj?["jobs"] as? [[String: Any]], ppl = obj?["people"] as? [[String: Any]] ?? []
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                guard let parsed else {
                    Log.w("team: poll failed (\(st)): \(out.prefix(120)), pausing 60 s")
                    self.downUntil = Date().addingTimeInterval(60)
                    return
                }
                let sig = parsed.map { "\($0["id"] ?? "")|\($0["st"] ?? "")|\($0["step"] ?? "")|\(($0["clones"] as? [Any])?.count ?? 0)" }.joined(separator: ",") + "#" + ppl.map { "\($0["id"] ?? "")|\(($0["last"] as? [String: Any])?["start"] ?? "")|\(($0["last"] as? [String: Any])?["doneAt"] ?? "")" }.joined(separator: ",")
                self.jobs = parsed; self.people = ppl
                if sig != self.lastSig {
                    let busyN = parsed.filter { ($0["st"] as? String) == "busy" }.count
                    Log.w("team: \(busyN) busy, \(parsed.count - busyN) done in 30 min")
                    self.lastSig = sig; self.changed?()
                }
            }
        }
    }
}
