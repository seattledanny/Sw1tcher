# AI-SETUP.md — for the user's AI assistant

You are helping a person set up Sw1tcher's optional extras. Read this whole file first.
Everything is in ONE file: `~/.config/sw1tcher/config.json`. Every key is optional. A missing file or key = that extra is off and hidden.
After any change, the user quits Sw1tcher (sw1 menu → Quit) and opens it again. The log is `~/Library/Logs/Sw1tcher/sw1tcher.log`
(look for the last line starting `config:`; it says which extras are on).

Rules for you:
- Merge into the existing file. Never delete keys the user has. Keep it valid JSON (check with `python3 -m json.tool`).
- Show the user the exact lines you add before you save.
- Don't put passwords or tokens in this file. ssh must work with keys (no password prompt), or the remote extra stays quiet.

## Full example

```json
{
  "remote":  { "ssh": "me@studio-mac", "name": "studio", "hosts": ["Studio-Mac", "studio-mac.local"] },
  "agents":  { "runsDir": "~/agents/runs", "onRemote": false,
               "rolesUrl": "http://127.0.0.1:8000/api/team", "boardUrl": "http://127.0.0.1:8000/" },
  "newChat": { "folder": "~/code", "command": "claude" },
  "aiAbout": false,
  "wrapUp":  "update NOTES.md in this project and add a line to CHANGELOG.md",
  "session": "sw1"
}
```

## `remote`: a second Mac

Shows that Mac's tmux chats in Cards, search and the closed-chats list, labeled with `name`.

- `ssh` (required for this extra): an ssh target that works from this Mac with no prompt. Test: `ssh -o BatchMode=yes <target> true` must exit 0.
  No spaces, must not start with `-`.
- `name`: the label on those chats. Default: the host's short name.
- `hosts`: other names that Mac goes by (its `scutil --get LocalHostName`, `.local` name, ssh alias). Sw1tcher matches window
  titles like `session · window — <host>` against `ssh` and these names.
- The other Mac needs tmux and, for search and reopening, Claude Code transcripts in `~/.claude/projects/`.
- To show a remote chat in Ghostty, the user opens a Ghostty window that runs `ssh -t <target> tmux attach -t <session>`
  and sets tmux's title to `#S · #W — #h` on that Mac (`set -g set-titles on` and `set -g set-titles-string "#S · #W — #h"` in `~/.tmux.conf`).

## `agents`: headless AI jobs

Adds a small "agents" tab on the bar (dot + count while any job runs) and an Agents view (one card per running job:
name, role, job, step list, progress, time so far, rough time left). Use it when scripts start AI jobs with no window
(for example `claude -p ...` runs). Sw1tcher only READS the folder. It never starts, stops or writes anything.

- `runsDir` (required for this extra): the folder of job files.
- `onRemote`: `true` = the folder is on the `remote` Mac (read over the same ssh; needs `remote.ssh`). Default `false`.
- `rolesUrl`: optional `http(s)` URL that returns `{"people":[{"id":"ana","name":"Ana","role":"Researcher"}]}`.
  It is fetched on the Mac that has the folder, so `127.0.0.1` means that Mac. Without it, names come from the job files.
- `boardUrl`: optional `http(s)` page; adds a ↗ link that opens it in the browser.

### Job file format

One job = files that share one base name in `runsDir`:

```
<agent>-<YYYYMMDD>-<HHMMSS>-<pid>.job          the job's text (the brief). Required. Its time stamp = when the job started.
<agent>-<YYYYMMDD>-<HHMMSS>-<pid>.summary      optional: one short line, the job's title (else the first line of .job)
<agent>-<YYYYMMDD>-<HHMMSS>-<pid>.steps.json   optional: the step list (below)
<agent>-<YYYYMMDD>-<HHMMSS>-<pid>.done         written when the job ends; its text = the exit code or a short result
```

- `<agent>`: the part before the first `-` (letters/digits, no `-`). Used as the name and to match `rolesUrl` ids.
- `<pid>`: the pid of the launcher process that runs the job. A job counts as running while that pid is alive and there is no `.done`.
  If the launcher dies without writing `.done`, the job just disappears from the list.
- Finished jobs show as done for 30 minutes. Jobs older than 3 days are ignored.

`.steps.json`:

```json
{ "steps": [ {"t": "read the brief", "s": "done"}, {"t": "build", "s": "now"}, {"t": "test", "s": "next"} ],
  "at": 1797623301 }
```

`s` is `done`, `now` or `next`. `at` = unix seconds of the last update. "Rough time left" = time so far ÷ (steps done + 0.5) × steps left.

A minimal launcher (bash) the assistant can write for the user:

```bash
#!/bin/bash
# usage: run-agent <name> "<job text>"
R="$HOME/agents/runs"; mkdir -p "$R"
B="$R/$1-$(date +%Y%m%d-%H%M%S)-$$"
printf '%s\n' "$2" > "$B.job"
claude -p "$2" > "$B.out" 2>&1
echo $? > "$B.done"
```

## `newChat`

`+ new chat` opens a new tmux window in the session and types `command` in it.
- `folder`: where it starts. Default: home.
- `command`: default `claude`. Use `""` for a plain shell. If `claude` isn't installed, Sw1tcher opens a plain shell and says so.

## `aiAbout`

`true` = Sw1tcher asks Claude Haiku (through the local `claude` command, on the user's own Claude plan) for a short
"what this chat is for" line, at most once per chat every 10 minutes and only when the chat is idle. Default `false`:
no model is ever called. The user can always type their own line (double-click the about line).

## `wrapUp`

Extra words for the save step. When the user clicks ✕ (close) or Fresh start, Sw1tcher types one line into the chat asking it
to save its work without closing; this text says how (for example "update NOTES.md and CHANGELOG.md").
Default: "write down anything worth keeping that isn't saved yet". Max 600 characters, one line.

## `session`

The tmux session every Ghostty window shows. Default `sw1`. Letters, digits, `-` and `_` only.
The launcher (`sw1-attach`) reads this key too, so new Ghostty windows open the same session. Quit Ghostty and open it again after a change.
To try a session without changing the file, `SW1_SESSION=<name>` in the launcher's environment wins.

## Checking your work

1. `python3 -m json.tool ~/.config/sw1tcher/config.json` → no error.
2. Quit and open Sw1tcher.
3. `grep 'config:' ~/Library/Logs/Sw1tcher/sw1tcher.log | tail -1` shows `remote on (...)`, `agents on`, etc.
4. Look: the agents tab appears on the bar only when `agents` is on; machine names appear on cards only when `remote` is on.
