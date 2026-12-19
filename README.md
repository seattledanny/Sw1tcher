# Sw1tcher

A window switcher and chat dashboard for [Ghostty](https://ghostty.org) on macOS.
Built for people who run many terminal chats (Claude Code and friends) at once.

Every Ghostty window shows one tmux session, so your chats keep running when you close Ghostty.
Sw1tcher puts a thin bar on top of Ghostty and lets you find, switch and tidy your chats fast.

- macOS 14 (Sonoma) or newer, Apple Silicon or Intel
- Free and open source (MIT)
- Everything stays on your Mac. Sw1tcher sends nothing anywhere.

## What you get out of the box

- **The bar**: a thin strip over Ghostty. `+ new chat`, Cards, Now, search and split.
- **Titles**: the chat's name in big type on top, with a short animation when you switch.
- **⌥ Space**: jump between chats. Hold ⌥ and tap ← / → to step through them.
- **Cards**: every chat as a card, full screen. Colored by when its last task finished. Filter by typing, sort by Recent, Status, Fullest or Name.
- **Now**: only the chats that are working or waiting for you.
- **Search**: find text in any open chat, and in chats you closed in the last 30 days (Enter reopens one).
- **Split**: Ghostty on the left, your front Chrome window on the right. Click again to put them back.
- **Close with wrap-up**: ✕ asks the chat to save its work first, then closes it. **Fresh start** hands a full chat over to a new one.
- **Skins**: 60+ looks, plus Skin Studio to make your own (sw1 menu → Skin).

## Install

> **Beta:** for now Sw1tcher is only here on GitHub. There's no ready-made download yet: build it (see [Build from source](#build-from-source)), then run `bash tools/package.sh` to make the zip in `dist/`. A download comes with the release.

1. Unzip `Sw1tcher-<version>.zip` (from `dist/`).
2. Open Terminal in that folder and run:

   ```
   bash install.sh
   ```

   It shows each step (Step X of N) and ends with DONE or FAILED. It:
   - installs Ghostty from ghostty.org if you don't have it (the official app, unchanged; it keeps updating itself),
   - copies Sw1tcher to /Applications (tmux is inside the app; no Homebrew needed),
   - adds three lines to your Ghostty config and shows you each one. It never changes a line you wrote. Your old config is backed up first.
   - `bash install.sh --dry-run` shows everything it would do and changes nothing.

3. The installer starts Sw1tcher and opens the settings page. Switch it on in **System Settings → Privacy & Security → Accessibility** (it needs this to see and move Ghostty windows).

The Ghostty lines it adds:

```
macos-titlebar-style = hidden                                   # Sw1tcher's bars replace Ghostty's title strip
command = /Applications/Sw1tcher.app/Contents/Resources/bin/sw1-attach   # every window shows one tmux session ("sw1")
window-save-state = never                                       # no duplicate windows after a restart
```

Uninstall: the installer prints the exact undo lines at the end (remove the Sw1tcher block from the Ghostty config, delete /Applications/Sw1tcher.app). Ghostty stays.

**If it ever messes up Ghostty** so you can't reach your terminal or your AI agent: open your agent in the Mac's built-in Terminal app (Applications → Utilities → Terminal) and have it fix things or undo the install with the lines above.

## Optional extras

All off and hidden until you turn them on in one file: `~/.config/sw1tcher/config.json`.
The easiest way: ask your AI assistant to read [AI-SETUP.md](AI-SETUP.md) and set up the one you want.

| Extra | What it adds |
|---|---|
| `remote` | Chats on a second Mac (over ssh) show up and can be searched and reopened, with that Mac's name on them. |
| `agents` | An "agents" tab and Agents view for headless AI jobs (jobs that never open a window), read from a folder of small job files. Optional roles list and a link to your own board page. |
| `newChat` | The folder and command for `+ new chat` (default: your home folder and `claude`). |
| `aiAbout` | A short "what is this chat for" line on each chat, written by Claude Haiku using your own Claude plan. Off by default. |
| `wrapUp` | Your own save steps for ✕ and Fresh start (for example "update the project notes and the changelog"). |
| `session` | The tmux session name (default `sw1`). |

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`). No full Xcode.

```
bash tools/build-tmux.sh      # once: builds the tmux that ships inside the app
bash build.sh --no-open       # builds and signs Sw1tcher.app
bash tools/test.sh            # tests that need no screen
SW1_SMOKE=1 <path to>/Sw1tcher.app/Contents/MacOS/Sw1tcher | grep smoke:   # quick self-check, ends "smoke: PASS"
```

## Privacy

Sw1tcher reads Ghostty's windows (Accessibility), tmux, and your Claude Code transcripts on this Mac to show names, status and search.
It never sends any of it anywhere. The only network use is what you turn on yourself: ssh to your own second Mac (`remote`),
your own roles / board URLs (`agents`), and the local `claude` command (`aiAbout`).

## License

MIT, see [LICENSE](LICENSE). Third-party parts (tmux, libevent, fonts, emoji data) and Ghostty: see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
Ghostty is a separate app by its own authors, installed unchanged from ghostty.org. Sw1tcher is not made by or tied to the Ghostty project.
