# Sw1tcher web panels: dev notes

The panels are plain HTML pages in a WKWebView: `bar.html` (thin bar), `title.html` (title bar), `jump.html` (search: Open + Closed tabs), `card.html` (window card), `cards.html` (Cards / Now / Agents views), `menu.html`. Shared code: `shared.js`, `shared.css`, `x.css`, `theme.js` (skins), `fx.js` (skin effects), `iconpick.js` + `emoji-data.js` (icon picker). Skins: `themes/*.json`. Skin Studio: `studio.html` + `studio/`.

## Bridge
- Swift calls `window.sw1.update(snapshot)` on every change (up to ~10 times a second). Pages post messages back with `webkit.messageHandlers.sw1.postMessage({a: ...})`.
- `snapshot.features` = `{remote, remoteName, agents, board, aiAbout}` from `~/.config/sw1tcher/config.json`. Missing = all off. Pages hide every extra whose flag is off:
  - `remote` off: no machine tags anywhere (cards, search, closed chats, card, title). On: this Mac shows "this Mac", the other Mac shows `remoteName`.
  - `agents` off: no agents tab on the bar, no Agents view in Cards, no agent badge in the title.
  - `board` off: no ↗ board links. On: the link posts `{a:'openBoard'}`; the app opens the URL from the config (the page never sees it).
- Machine ids in the data: `"local"` (this Mac) and `"remote"`. Closed-chats `state` keys: `{local, remote}`. Search `searched` keys: `local`, `remote`.
- Untrusted text (titles, folders, lines) only goes in via `textContent` or `esc()`. Every page has a CSP meta tag and no network access.

## Demo mode (no app needed)
Open any page with `?demo=1` in a browser (serve `ui/` from a local web server). 17 made-up windows. Handy params:
- `&feat=remote,agents,board,ai` (or `feat=all`) turns extras on; `&rname=<label>` names the other Mac.
- `&skin=<theme id>`, `&id=<window id>` (title/card), `&q=build` (search), `&filter=needs|working|done|now|agents` (cards), `&need=0|1`, `&split=1`, `&open=search|cards`, `&last=gradient&hit=2&of=10`, `&step=2&dir=1`, `&arm=1`, `&icons=1`, `&plain=<id>` (a window outside tmux), `&chat=1` (card chat hit), `&states=0`, `&wrap=<id>:<wait|wrap|start>:<close|fresh>`, `&nudge=<id>:<pct>`, `&cremote=offline` (closed tab), `&frame=1` (no demo wallpaper).
- Window ids: blog, api, login, notes, web, docs, cli, game, video, budget, led, playlist, grep, pricing, printer, parts, shader.
- In demo, posted actions are logged as `[sw1 ->] {...}`; pin, rename, icon, close and search update the fake data.

## Tools (headless only; need Playwright)
`npm i -D playwright && npx playwright install chromium-headless-shell`, or set `SW1_PLAYWRIGHT` (a playwright folder) and `SW1_CHROMIUM` (a browser path).
- `node tools/interact.js`: clicks and keys on each page, checks the actions it posts. Some checks still describe an older card layout.
- `node tools/audit.js`: contrast (7:1) and text size (14 px) sweep over pages, skins and ages.
- `node tools/fx-check.js`: every skin's effects on `fx-lab.html`.
- `node tools/shots.js` + `tools/screen.html`: screenshots of the pages placed like the app places them.
- `tools/sw1-themes.js`: all skins in one file, used by demo pages. `tools/gen-emoji.py`: rebuilds `emoji-data.js` from emojibase.

## Rules kept on purpose
- No chase or meteor animations on the bar. The title animates in from blank, never blinks out.
- Card age = when the chat last finished a task.
- Text stays at 7:1 contrast or better and 14 px or bigger.
