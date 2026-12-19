// Reopen.swift — 0.5.4: Enter on a closed chat = open it again.
// This Mac, one window: a new tmux window in the one session (reopenScript, run here).
// This Mac, per-tab tmux: main Ghostty `perform action new_tab` → a shell hook makes a tmux session → respawn-pane
//   '<login shell> -l' in the chat's folder → send-keys the resume line + Enter → rename-session to the chat name.
//   (NOT 'claude …; exec zsh' as the pane command: pane_current_command then says zsh and Sw1tcher misses the chat.)
// Remote Mac: a new window in its tmux session (ONE ssh, same reopenScript), login shell in the folder, resume line,
//   window named after the chat; then jump to the window showing that session.
// Then: find the hit line in the pane once claude has drawn it and highlight it (HitReveal). It is just an open chat again.
// Only ever types into the fresh pane it made.
import AppKit

/// tmux command runner (local binary or one ssh). Tests swap it.
typealias TmuxRun = (_ args: [String], _ ssh: String?) -> (Int32, String)
/// 0.6.0: a fresh login zsh can stop at oh-my-zsh's "update? [Y/n]" and eat the typed claude line: off for shells we open.
let NO_ZSH_UPDATE = ["-e", "DISABLE_AUTO_UPDATE=true", "-e", "DISABLE_UPDATE_PROMPT=true"]

func realTmux(_ args: [String], _ ssh: String?) -> (Int32, String) {
    if let h = ssh {
        return sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", h,
                                   "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH tmux " + args.map(srchQuote).joined(separator: " ")], timeout: 8)
    }
    guard let tm = Peek.tmuxPath() else { return (-1, "no tmux") }
    return sh(tm, args, timeout: 3)
}

/// Reopen in ONE shell run (here, or over ONE ssh on the remote Mac): make the session if needed, new window in the chat's
/// folder, names off auto-rename, wait for the shell, type the resume line. Prints "SW1OK <window id> <pane id>".
/// `tmux` = a command word list split by the shell ("tmux", or "tmux -L <sock>" in the tests); no spaces inside a word.
/// `shell` = the login shell for the new pane (this Mac: loginShell()); nil = that Mac's own $SHELL (else /bin/zsh).
/// claude is looked up on that Mac in CLAUDE_PLACES; none = SW1NOCLAUDE.
func reopenScript(tmux: String, session: String, name: String, cwd: String, sid: String, shell: String? = nil) -> String {
    let S = srchQuote(session), N = srchQuote(tmuxEscapeName(name)), C = srchQuote(cwd), F = "'#{window_id} #{pane_id}'"
    var s = "PATH=/opt/homebrew/bin:/usr/local/bin:$PATH; T=\(srchQuote(tmux)); D=\(C); [ -d \"$D\" ] || { echo SW1NODIR; exit 3; }; "
    s += "SH=\(shell.map(srchQuote) ?? "\"${SHELL:-/bin/zsh}\""); case $SH in /*) ;; *) SH=/bin/zsh;; esac; "
    s += "CL=; for x in \(CLAUDE_PLACES.map { "\"" + $0 + "\"" }.joined(separator: " ")); do [ -x \"$x\" ] && { CL=$x; break; }; done; "
    s += "[ -n \"$CL\" ] || { echo SW1NOCLAUDE; exit 6; }; "
    // no session yet: make it WITH the chat's window (review: no stray empty shell window)
    s += "if $T has-session -t =\(S) 2>/dev/null; then R=$($T new-window -P -F \(F) -t =\(S): -n \(N) -c \"$D\" \(NO_ZSH_UPDATE.joined(separator: " ")) \"$SH -l\") || exit 5; "
    s += "else R=$($T new-session -d -P -F \(F) -s \(S) -n \(N) -c \"$D\" \(NO_ZSH_UPDATE.joined(separator: " ")) \"$SH -l\") || exit 4; fi; W=${R%% *}; P=${R##* }; echo \"SW1WIN $W $P\"; "
    s += "$T set-window-option -t \"$W\" automatic-rename off >/dev/null; $T set-window-option -t \"$W\" allow-rename off >/dev/null; "
    s += "case $CL in *[!A-Za-z0-9_./+-]*) CL=\"'$CL'\";; esac; "
    s += "sleep 0.6; $T send-keys -t \"$P\" -l \"$CL --resume \(sid)\" && $T send-keys -t \"$P\" Enter && echo \"SW1OK $W $P\""
    return "/bin/sh -c " + srchQuote(s)          // review: the remote ssh shell may be zsh (no word splitting, other rules): always sh
}

/// "SW1OK @12 %40" → (window, pane).
func parseReopenOK(_ out: String) -> (win: String, pane: String)? {
    guard let l = out.split(separator: "\n").last(where: { $0.hasPrefix("SW1OK ") }) else { return nil }
    let f = l.split(separator: " ")
    guard f.count == 3, f[1].hasPrefix("@"), f[2].hasPrefix("%") else { return nil }
    return (String(f[1]), String(f[2]))
}

/// A pane that runs only a shell (safe to respawn): zsh, -zsh, bash, sh, fish, login.
func isShellCommand(_ c: String) -> Bool {
    let n = c.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    return ["zsh", "bash", "sh", "fish", "login", "tcsh", "ksh"].contains((n as NSString).lastPathComponent)
}

/// The new tmux session ghostty-tmux made: the one id in `after` that was not in `before`.
func newSession(before: Set<String>, after: [(id: String, name: String)]) -> (id: String, name: String)? {
    let n = after.filter { !before.contains($0.id) }
    return n.count == 1 ? n[0] : nil
}

/// The main Ghostty. Some setups run a second copy of Ghostty.app under another name (same bundle id) as a window for one
/// host; new tabs and windows must go to the real one: the bundle named Ghostty.app, else the one running longest.
func mainGhosttyPid() -> Int32? {
    let apps = ghosttyApps()
    if let a = apps.first(where: { $0.bundleURL?.lastPathComponent == "Ghostty.app" }) { return a.processIdentifier }
    return apps.min(by: { ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture) })?.processIdentifier
}

final class Reopener {
    var tmux: TmuxRun = realTmux
    var script: GhosttyScript?
    var say: (String) -> Void = { _ in }
    private let q = DispatchQueue(label: "sw1.reopen", qos: .userInitiated)
    private let findQ = DispatchQueue(label: "sw1.reopen.find", qos: .utility)     // review: the line hunt never blocks a reopen
    private var busy = false

    /// This Mac, per-tab tmux. done(on main): the tmux pane (for the reveal) or nil.
    func local(_ c: ClosedChat, name: String, done: @escaping (String?) -> Void) {
        guard !busy else { say("Still opening the last one"); return }
        guard validSid(c.sid) else { say("That chat id looks wrong"); return }
        guard FileManager.default.fileExists(atPath: c.cwd) else { say("Its folder is gone: \(tmuxFolder(c.cwd))"); return }
        guard let claude = localClaudePath() else { say("Can't find claude (looked in ~/.local/bin and the usual places)"); return }
        guard let gs = script, let pid = mainGhosttyPid() else { say("Ghostty isn't running"); return }
        busy = true
        let fmt = "#{session_id}\t#{session_name}"
        func sessions() -> [(id: String, name: String)]? {
            let (st, out) = tmux(["list-sessions", "-F", fmt], nil)
            if st != 0 { return out.contains("no server running") || out.contains("error connecting") ? [] : nil }
            return out.split(separator: "\n").compactMap { l in let f = l.split(separator: "\t", maxSplits: 1).map(String.init); return f.count == 2 ? (f[0], f[1]) : nil }
        }
        q.async { [self] in
            // review: without a good "before" list ANY session could look new, and respawn-pane -k would kill a live chat
            guard let b = sessions() else {
                DispatchQueue.main.async { self.busy = false; Log.w("reopen: tmux list failed, not opening"); self.say("tmux didn't answer, try again"); done(nil) }; return
            }
            let before = Set(b.map { $0.id })
            let started = Int64(Date().timeIntervalSince1970) - 1
            DispatchQueue.main.async {
                gs.newTab(pid: pid) { [self] r in
                    guard r == .ok else {
                        busy = false
                        Log.w("reopen: new tab failed \(r)")
                        say(r == .denied ? "Allow Sw1tcher to control Ghostty (Privacy & Security › Automation)" : "Couldn't open a Ghostty tab")
                        done(nil); return
                    }
                    q.async { [self] in
                        var made: (id: String, name: String)?
                        for _ in 0..<30 { if let a = sessions(), let n = newSession(before: before, after: a) { made = n; break }; usleep(150_000) }
                        guard let s = made else {
                            DispatchQueue.main.async { self.busy = false; Log.w("reopen: no new tmux session after the new tab"); self.say("No new tmux tab showed up (Ghostty busy, or the tab has no tmux)"); done(nil) }
                            return
                        }
                        // review: only a fresh session (made after the click) with ONE pane running a shell is ours to respawn
                        let (pst, pout) = tmux(["list-panes", "-s", "-t", s.id, "-F", "#{pane_id}\t#{session_created}\t#{pane_current_command}"], nil)
                        let rows = pout.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
                        guard pst == 0, rows.count == 1, rows[0].count == 3, rows[0][0].hasPrefix("%"),
                              (Int64(rows[0][1]) ?? 0) >= started, isShellCommand(rows[0][2]) else {
                            Log.w("reopen: new session \(s.id) doesn't look fresh (\(pout.prefix(120))), not touching it")
                            DispatchQueue.main.async { self.busy = false; self.say("The new tab isn't a plain tmux shell, not touching it"); done(nil) }; return
                        }
                        let pane = rows[0][0]
                        var ok = tmux(["respawn-pane", "-k", "-t", pane, "-c", c.cwd] + NO_ZSH_UPDATE + [loginShell() + " -l"], nil).0 == 0
                        if ok { usleep(600_000) }                           // the login shell reads its rc files first
                        ok = ok && tmux(["send-keys", "-t", pane, "-l", resumeLine(sid: c.sid, claude: claude)], nil).0 == 0
                        ok = ok && tmux(["send-keys", "-t", pane, "Enter"], nil).0 == 0
                        let taken = Set((sessions() ?? []).filter { $0.id != s.id }.map { $0.name })
                        let sname = freeSessionName(tmuxSessionName(name), taken: taken)
                        _ = tmux(["rename-session", "-t", s.id, sname], nil)
                        Log.w("reopen: local \(c.sid.prefix(8)) in tmux \(s.id) → '\(sname)' pane \(pane) \(ok ? "ok" : "FAILED")")
                        DispatchQueue.main.async { self.busy = false; if !ok { self.say("Couldn't start the chat in the new tab") }; done(ok ? pane : nil) }
                    }
                }
            }
        }
    }

    /// 0.6.0 one window (this Mac): a new tmux window in the one session (same script as the remote side, run here). done(on main): (window, pane) or nil.
    func one(_ c: ClosedChat, name: String, session: String, done: @escaping ((win: String, pane: String)?) -> Void) {
        guard !busy else { say("Still opening the last one"); done(nil); return }
        guard validSid(c.sid) else { say("That chat id looks wrong"); done(nil); return }
        guard let tm = Peek.tmuxPath() else { say("tmux isn't installed"); done(nil); return }
        busy = true
        q.async { [self] in
            let (st, out) = sh("/bin/sh", ["-c", reopenScript(tmux: tm, session: session, name: name, cwd: c.cwd, sid: c.sid, shell: loginShell())], timeout: 10)
            let r = parseReopenOK(out)
            Log.w("reopen: one-window \(c.sid.prefix(8)) in tmux \(session) → \(r.map { "\($0.win) \($0.pane)" } ?? "FAILED \(st) \(out.prefix(120))")")
            DispatchQueue.main.async {
                self.busy = false
                if r == nil { self.say(out.contains("SW1NODIR") ? "Its folder is gone: \(tmuxFolder(c.cwd))" : out.contains("SW1NOCLAUDE") ? "Can't find claude (looked in ~/.local/bin and the usual places)" : "Couldn't reopen it (see the log)") }
                done(r)
            }
        }
    }

    /// The remote Mac (ONE ssh). session = its tmux session to add the window to. done(on main): the pane or nil.
    func remote(_ c: ClosedChat, name: String, session: String, ssh: String, done: @escaping (String?) -> Void) {
        guard !busy else { say("Still opening the last one"); return }
        guard validSid(c.sid) else { say("That chat id looks wrong"); return }
        busy = true
        q.async { [self] in
            let script = reopenScript(tmux: "tmux", session: session, name: name, cwd: c.cwd, sid: c.sid)
            let (st, out) = sh("/usr/bin/ssh", ["-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", "--", ssh, script], timeout: 10)
            let r = parseReopenOK(out)
            Log.w("reopen: remote \(c.sid.prefix(8)) in tmux \(session) → \(r.map { "\($0.win) \($0.pane)" } ?? "FAILED \(st) \(out.prefix(120))")")
            DispatchQueue.main.async {
                self.busy = false
                let on = Config.shared.remoteName.isEmpty ? "the other Mac" : Config.shared.remoteName
                if r == nil { self.say(out.contains("SW1NODIR") ? "Its folder is gone on \(on): \(tmuxFolder(c.cwd))"
                                   : out.contains("SW1NOCLAUDE") ? "Can't find claude on \(on)"
                                   : out.contains("SW1WIN") ? "Opened a window on \(on), but the chat didn't start (see the log)" : "Couldn't reopen it on \(on) (ssh)") }
                done(r?.pane)
            }
        }
    }

    /// Wait for claude to draw the chat, then find the hit line. done(on main) = a hit for HitReveal, or nil (not on screen).
    func findLine(pane: String, ssh: String?, target: String, q qs: String, tries: Int = 16, done: @escaping (SearchHit?) -> Void) {
        findQ.async { [self] in
            for i in 0..<tries {
                usleep(i == 0 ? 1_500_000 : 750_000)
                let (st, out) = tmux(["capture-pane", "-p", "-J", "-S", "-\(SRCH_ROWS)", "-t", pane], ssh)
                if st != 0 { Log.w("reopen: can't read pane \(pane) (\(st)): \(out.prefix(100))"); break }
                let joined = SrchBuf(clean: srchCleanCapture(Array(out.utf8))).lines
                if let j = reopenFindLine(joined: joined, target: target, q: qs) {
                    let (hst, hout) = tmux(["display-message", "-p", "-t", pane, "#{history_size}"], ssh)
                    let hist = hst == 0 ? Int(hout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 : 0
                    let base = max(0, hist - SRCH_ROWS)                   // same numbering as SrchPane (line 1 = top of history)
                    let (ms, ml) = srchMatchRange(joined[j], qs)
                    let hit = SearchHit(id: "", k: "line", t: joined[j], ms: ms, ml: ml, line: base + j + 1, of: base + joined.count, pane: pane, at: nil)
                    DispatchQueue.main.async { done(hit) }; return
                }
            }
            DispatchQueue.main.async { done(nil) }
        }
    }
}
