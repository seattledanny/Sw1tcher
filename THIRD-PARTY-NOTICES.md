# Third-party notices

Sw1tcher itself is MIT licensed (see `LICENSE`). It ships with, or sets up, the
following open-source software. Full license texts are in the `licenses/` folder.

## Bundled inside Sw1tcher.app

| Software | Version | License | Where it is | Source |
|---|---|---|---|---|
| tmux | 3.8a | ISC (plus BSD-style notices for some files) | `Contents/Resources/bin/tmux` | https://github.com/tmux/tmux |
| libevent | 2.1.13-stable | BSD 3-Clause (plus notices for some files) | statically linked into tmux | https://libevent.org, https://github.com/libevent/libevent |
| utf8proc | 2.12.0 | MIT (plus the Unicode data license) | statically linked into tmux | https://github.com/JuliaStrings/utf8proc |
| Emojibase data | 17 | MIT | `Contents/Resources/ui/emoji-data.js` | https://github.com/milesj/emojibase |

tmux is built from the official release tarballs by `tools/build-tmux.sh`, which
checks each download against a recorded SHA-256. No changes are made to the source.

License files: `licenses/tmux-ISC.txt`, `licenses/libevent-BSD-3-Clause.txt`,
`licenses/utf8proc-MIT.txt`, `licenses/emojibase-MIT.txt`.

## Fonts (bundled in `Contents/Resources/ui/studio/fonts`)

All under the SIL Open Font License 1.1. Each font's license and copyright notice is in
`licenses/fonts/<Font>-OFL.txt`. Source: https://github.com/google/fonts (folder `ofl/`),
Geist Mono from https://github.com/vercel/geist-font.

| Font | License file |
|---|---|
| Geist Mono | `licenses/fonts/GeistMono-OFL.txt` |
| JetBrains Mono | `licenses/fonts/JetBrainsMono-OFL.txt` |
| Fira Code | `licenses/fonts/FiraCode-OFL.txt` |
| IBM Plex Mono | `licenses/fonts/IBMPlexMono-OFL.txt` |
| Space Mono | `licenses/fonts/SpaceMono-OFL.txt` |
| Bungee | `licenses/fonts/Bungee-OFL.txt` |
| Monoton | `licenses/fonts/Monoton-OFL.txt` |
| Press Start 2P | `licenses/fonts/PressStart2P-OFL.txt` |
| VT323 | `licenses/fonts/VT323-OFL.txt` |
| Major Mono Display | `licenses/fonts/MajorMonoDisplay-OFL.txt` |
| Silkscreen | `licenses/fonts/Silkscreen-OFL.txt` |
| Righteous | `licenses/fonts/Righteous-OFL.txt` |
| Orbitron | `licenses/fonts/Orbitron-OFL.txt` |
| Rubik Glitch | `licenses/fonts/RubikGlitch-OFL.txt` |
| Shrikhand | `licenses/fonts/Shrikhand-OFL.txt` |

## Installed next to Sw1tcher, not bundled

| Software | License | Source |
|---|---|---|
| Ghostty | MIT | https://ghostty.org, https://github.com/ghostty-org/ghostty |

Ghostty is not part of Sw1tcher and is not modified or repackaged. If it is missing,
`install.sh` downloads the official signed release from ghostty.org, checks its
signature, and copies it to Applications as its own app, where it keeps updating itself.
Its license: `licenses/ghostty-MIT.txt`.
