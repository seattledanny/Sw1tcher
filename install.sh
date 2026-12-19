#!/bin/bash
# Sw1tcher installer. Run it from the folder that holds Sw1tcher.app:
#
#   ./install.sh               install Sw1tcher (+ Ghostty if missing) and set up Ghostty
#   ./install.sh --dry-run     show everything it would do; change nothing
#   ./install.sh --no-ghostty  don't download Ghostty (you install it yourself)
#
# What it does, in order:
#   1. checks macOS 14 or newer
#   2. Ghostty: already in Applications? leave it. Missing? download the official,
#      signed Ghostty from ghostty.org, check its signature, copy it to Applications.
#      (Ghostty is its own app, unmodified, and keeps updating itself.)
#   3. copies Sw1tcher.app to Applications (tmux is bundled inside it)
#   4. adds 3 lines to your Ghostty config, only the ones you haven't set yourself:
#        macos-titlebar-style = hidden      (Sw1tcher's bars replace Ghostty's title strip)
#        command = <Sw1tcher's tmux launcher> (your shell runs inside one tmux session)
#        window-save-state = never          (tmux keeps your sessions, not Ghostty)
#      Your config is backed up first and every change is shown.
#   5. starts Sw1tcher and opens the Accessibility settings for you
# Safe to run again: nothing is added twice. Ends with DONE or FAILED and an undo line.
#
# Test hooks: SW1_APPS_DIR (install target instead of /Applications; also skips
# quitting/starting apps), HOME and XDG_CONFIG_HOME as usual.
set -uo pipefail

SRC="$(builtin cd "$(dirname "$0")" && pwd)"
DRY=0; NOGHOSTTY=0
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --no-ghostty) NOGHOSTTY=1 ;;
    -h|--help) /usr/bin/sed -n '2,23p' "$0"; exit 0 ;;
    *) echo "FAILED: unknown option $a (try --help)"; exit 1 ;;
  esac
done

TEST=0; [ -n "${SW1_APPS_DIR:-}" ] && TEST=1
if [ "$TEST" = 1 ]; then APPS="$SW1_APPS_DIR"
elif [ -w /Applications ]; then APPS=/Applications
else APPS="$HOME/Applications"; fi

GHOSTTY_TEAM="24VZTF6M5V"            # Ghostty's Developer ID team (Mitchell Hashimoto)
GHOSTTY_ID="com.mitchellh.ghostty"
GHOSTTY_FALLBACK_URL="https://release.files.ghostty.org/1.4.0/Ghostty.dmg"
STAMP="$(/bin/date +%Y%m%d-%H%M%S)"
TODAY="$(/bin/date +%Y-%m-%d)"
N=5
BEGIN_RE='^# --- Sw1tcher [(]added [0-9-]+[)] ---$'
END_LINE='# --- end Sw1tcher ---'
TMP="$(/usr/bin/mktemp -d /tmp/sw1-install.XXXXXX)"
MNT=""
cleanup() { [ -n "$MNT" ] && /usr/bin/hdiutil detach -quiet "$MNT" 2>/dev/null; rm -rf "$TMP"; }
trap cleanup EXIT

DONE_SO_FAR=""; BAK=""; CFG=""; DEST=""; GHOSTTY_NEW=""
say()  { echo "  $*"; }
undo_lines() {
  echo "Undo:"
  local any=0 cfg=0
  if [ -n "$BAK" ] && [ -f "$BAK" ] && case "$DONE_SO_FAR" in *"changed the Ghostty config"*) true ;; *) false ;; esac; then
    echo "  cp -p \"$BAK\" \"$CFG\"     # put your Ghostty config back"; any=1; cfg=1
  elif case "$DONE_SO_FAR" in *"changed the Ghostty config"*) true ;; *) false ;; esac \
       || { [ "${FINAL:-0}" = 1 ] && [ -f "$CFG" ] && /usr/bin/grep -qE "$BEGIN_RE" "$CFG"; }; then
    echo "  /usr/bin/sed -i '' -E '/^# --- Sw1tcher [(]added [0-9-]+[)] ---\$/,/^# --- end Sw1tcher ---\$/d' \"$CFG\"     # remove Sw1tcher's lines"; any=1; cfg=1
  fi
  if [ -n "$DEST" ] && [ -d "$DEST" ]; then
    if [ "$cfg" = 1 ]; then echo "  rm -rf \"$DEST\"     # remove Sw1tcher (undo the Ghostty config line above first, or Ghostty can't start its shell)"; else echo "  rm -rf \"$DEST\"     # remove Sw1tcher"; fi; any=1
  fi
  if [ -n "$GHOSTTY_NEW" ]; then echo "  (Ghostty was installed by this run: $GHOSTTY_NEW. Keep it, or move it to the Trash.)"; any=1
  else echo "  (Ghostty is left as is.)"; fi
  [ "$any" = 0 ] && echo "  nothing to undo"
}
fail() {
  echo "FAILED: $*"
  if [ -n "$DONE_SO_FAR" ]; then echo "Already done before this:$DONE_SO_FAR"; else echo "Nothing was changed."; fi
  [ "$DRY" = 0 ] && [ -n "$DONE_SO_FAR" ] && undo_lines
  exit 1
}
[ "$DRY" = 1 ] && echo "DRY RUN: nothing will be changed."
[ "$TEST" = 1 ] && echo "TEST MODE: apps go to $APPS; no apps are quit or started."

# ---------------------------------------------------------------- 1
echo "Step 1 of $N: check macOS"
OSV="$(/usr/bin/sw_vers -productVersion 2>/dev/null || true)"
case "${OSV%%.*}" in ''|*[!0-9]*) fail "couldn't read the macOS version" ;; esac
if [ "${OSV%%.*}" -lt 14 ]; then fail "Sw1tcher needs macOS 14 or newer (this Mac has $OSV)"; fi
say "macOS $OSV ok"
[ "$APPS" = "$HOME/Applications" ] && [ "$TEST" = 0 ] && say "no write access to /Applications: using $APPS"

# ---------------------------------------------------------------- 2
echo "Step 2 of $N: Ghostty"
GHOSTTY_APP=""
for g in "$APPS/Ghostty.app" "/Applications/Ghostty.app" "$HOME/Applications/Ghostty.app"; do
  [ "$TEST" = 1 ] && [ "$g" != "$APPS/Ghostty.app" ] && continue
  if [ -d "$g" ]; then GHOSTTY_APP="$g"; break; fi
done
if [ -z "$GHOSTTY_APP" ] && [ "$TEST" = 0 ]; then
  GHOSTTY_APP="$(/usr/bin/mdfind "kMDItemCFBundleIdentifier == '$GHOSTTY_ID'" 2>/dev/null | /usr/bin/grep -v -E '/\.Trash/|^/Volumes/' | /usr/bin/grep -m1 '\.app$' || true)"
fi
if [ -n "$GHOSTTY_APP" ]; then
  say "found $GHOSTTY_APP: left as is"
elif [ "$NOGHOSTTY" = 1 ]; then
  say "not found, and --no-ghostty: skipped. Get it from https://ghostty.org/download"
else
  # Newest Ghostty.dmg linked from the official download page; pinned link if the page changes.
  URL="$(/usr/bin/curl -fsSL --max-time 20 https://ghostty.org/download 2>/dev/null \
        | /usr/bin/grep -oE 'https://release\.files\.ghostty\.org/[0-9][0-9.]*/Ghostty\.dmg' \
        | /usr/bin/sort -u -t/ -k4,4V | /usr/bin/tail -1)"
  [ -n "$URL" ] || URL="$GHOSTTY_FALLBACK_URL"
  if [ "$DRY" = 1 ]; then
    say "[dry run] would download $URL, check it is signed by Ghostty ($GHOSTTY_TEAM) and notarized, then copy Ghostty.app to $APPS"
  else
    say "downloading $URL"
    /usr/bin/curl -fL --progress-bar --retry 2 --connect-timeout 15 --speed-limit 1000 --speed-time 60 -o "$TMP/Ghostty.dmg" "$URL" || fail "Ghostty download"
    MNT="$TMP/mnt"; mkdir -p "$MNT"
    /usr/bin/hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$TMP/Ghostty.dmg" || { MNT=""; fail "couldn't open the Ghostty disk image"; }
    G="$MNT/Ghostty.app"
    [ -d "$G" ] || fail "no Ghostty.app in the disk image"
    /usr/bin/codesign --verify --deep --strict "$G" 2>/dev/null || fail "Ghostty's signature didn't check out; not installed"
    INFO="$(/usr/bin/codesign -dv "$G" 2>&1)"
    echo "$INFO" | /usr/bin/grep -q "^TeamIdentifier=$GHOSTTY_TEAM\$" || fail "Ghostty isn't signed by Ghostty's team ($GHOSTTY_TEAM); not installed"
    echo "$INFO" | /usr/bin/grep -q "^Identifier=$GHOSTTY_ID\$" || fail "unexpected app id in the Ghostty image; not installed"
    /usr/sbin/spctl --assess --type execute "$G" 2>/dev/null || fail "macOS Gatekeeper rejected Ghostty; not installed"
    say "signature ok (Developer ID $GHOSTTY_TEAM, notarized)"
    mkdir -p "$APPS"
    rm -rf "$APPS/Ghostty.app.sw1-new"
    /usr/bin/ditto "$G" "$APPS/Ghostty.app.sw1-new" || { rm -rf "$APPS/Ghostty.app.sw1-new"; fail "couldn't copy Ghostty to $APPS"; }
    mv "$APPS/Ghostty.app.sw1-new" "$APPS/Ghostty.app" || { rm -rf "$APPS/Ghostty.app.sw1-new"; fail "couldn't put Ghostty in $APPS"; }
    /usr/bin/hdiutil detach -quiet "$MNT" 2>/dev/null; MNT=""
    GHOSTTY_APP="$APPS/Ghostty.app"; GHOSTTY_NEW="$GHOSTTY_APP"
    DONE_SO_FAR="$DONE_SO_FAR installed Ghostty;"
    say "installed $GHOSTTY_APP"
  fi
fi

# ---------------------------------------------------------------- 3
echo "Step 3 of $N: Sw1tcher"
NEW=""
for s in "$SRC/Sw1tcher.app" "$SRC/build/Sw1tcher.app"; do [ -d "$s" ] && { NEW="$s"; break; }; done
[ -n "$NEW" ] || fail "no Sw1tcher.app next to install.sh (looked in $SRC)"
/usr/bin/codesign --verify --strict --deep "$NEW" 2>/dev/null || fail "$NEW signature check failed (damaged download?)"
[ -x "$NEW/Contents/Resources/bin/sw1-attach" ] && [ -x "$NEW/Contents/Resources/bin/tmux" ] || fail "$NEW is missing its tmux launcher"
VER="$(/usr/bin/defaults read "$NEW/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo '?')"
DEST_PLANNED="$APPS/Sw1tcher.app"; [ "$DRY" = 0 ] && DEST="$DEST_PLANNED"
if [ "$DRY" = 1 ]; then
  say "[dry run] would copy Sw1tcher $VER to $DEST_PLANNED$([ -d "$DEST_PLANNED" ] && echo ' (replacing the copy there)')"
else
  if [ "$TEST" = 0 ] && /usr/bin/pkill -x Sw1tcher 2>/dev/null; then
    for _ in 1 2 3 4 5 6 7 8 9 10; do /usr/bin/pgrep -x Sw1tcher >/dev/null || break; sleep 0.3; done
    say "quit the running Sw1tcher (it starts again in Step 5)"
  fi
  mkdir -p "$APPS"
  if [ "$NEW" != "$DEST" ]; then
    rm -rf "$DEST.sw1-new" "$DEST.sw1-old"
    /usr/bin/ditto "$NEW" "$DEST.sw1-new" || { rm -rf "$DEST.sw1-new"; fail "couldn't copy Sw1tcher to $APPS"; }
    # Swap in place; the old copy stays until the new one is there.
    [ -e "$DEST" ] && { mv "$DEST" "$DEST.sw1-old" || fail "couldn't move the old $DEST aside"; }
    if ! mv "$DEST.sw1-new" "$DEST"; then
      [ -e "$DEST.sw1-old" ] && mv "$DEST.sw1-old" "$DEST"
      fail "couldn't put the new Sw1tcher in place (old copy restored)"
    fi
    rm -rf "$DEST.sw1-old"
  fi
  DONE_SO_FAR="$DONE_SO_FAR installed Sw1tcher;"
  say "installed Sw1tcher $VER to $DEST"
fi
LAUNCHER="$DEST_PLANNED/Contents/Resources/bin/sw1-attach"

# ---------------------------------------------------------------- 4
echo "Step 4 of $N: Ghostty settings"
CFG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
AS_DIR="$HOME/Library/Application Support/$GHOSTTY_ID"
FILES=()
for f in "$CFG_HOME/ghostty/config" "$CFG_HOME/ghostty/config.ghostty" "$AS_DIR/config" "$AS_DIR/config.ghostty"; do
  [ -f "$f" ] && FILES+=("$f")
done
CFG=""
for f in ${FILES[@]+"${FILES[@]}"}; do /usr/bin/grep -qE "$BEGIN_RE" "$f" && { CFG="$f"; break; }; done   # the file that already has our block
[ -z "$CFG" ] && { if [ "${#FILES[@]}" -gt 0 ]; then CFG="${FILES[0]}"; else CFG="$CFG_HOME/ghostty/config"; fi; }
say "config file: $CFG$([ -f "$CFG" ] || echo ' (new)')"

# Last active value of KEY outside our block, across all config files ("" if unset).
user_value() { # key
  local f v=""
  for f in ${FILES[@]+"${FILES[@]}"}; do
    local got
    got="$(/usr/bin/awk -v k="$1" -v b="$BEGIN_RE" -v e="$END_LINE" '
      $0 ~ b {inb=1; next} $0 == e {inb=0; next} inb {next}
      { line=$0; sub(/^[ \t]+/, "", line)
        if (index(line, k) == 1) { rest=substr(line, length(k)+1); if (rest ~ /^[ \t]*=/) { sub(/^[ \t]*=[ \t]*/, "", rest); sub(/[ \t]+$/, "", rest); val=rest; found=1 } } }
      END { if (found) print "=" val }' "$f")"
    [ -n "$got" ] && v="$got  ($f)"
  done
  echo "$v"
}

WANT_KEYS="macos-titlebar-style command window-save-state"
want() { case "$1" in
  macos-titlebar-style) echo "hidden" ;;
  command) echo "$LAUNCHER" ;;
  window-save-state) echo "never" ;;
esac; }
why() { case "$1" in
  macos-titlebar-style) echo "Sw1tcher's bars replace Ghostty's title strip" ;;
  command) echo "your shell runs inside Sw1tcher's tmux session" ;;
  window-save-state) echo "tmux keeps your sessions, so Ghostty doesn't need to" ;;
esac; }

BLOCK=""; KEPT=0
for k in $WANT_KEYS; do
  w="$(want "$k")"
  u="$(user_value "$k")"
  if [ -n "$u" ]; then
    cur="${u#=}"; cur_val="${cur%%  (*}"; cur_val="${cur_val%\"}"; cur_val="${cur_val#\"}"
    if [ "$cur_val" = "$w" ]; then
      say "$k: already $w (yours, left as is)"
    else
      KEPT=1
      say "$k: you set it to '$cur_val' in ${cur##*  (}" | /usr/bin/sed 's/)$//'
      say "    left as is. For Sw1tcher, change that line to:  $k = $w   ($(why "$k"))"
    fi
  else
    BLOCK="$BLOCK$k = $w"$'\n'
  fi
done
case "$LAUNCHER" in *" "*) say "note: the launcher path has a space; if Ghostty won't start it, move Sw1tcher.app to /Applications" ;; esac

# Our markers must pair up, or editing could drop your lines. Then stop and say so.
for f in ${FILES[@]+"${FILES[@]}"}; do
  nb="$(/usr/bin/grep -cE "$BEGIN_RE" "$f" || true)"; ne="$(/usr/bin/grep -cxF "$END_LINE" "$f" || true)"
  nb="${nb:-0}"; ne="${ne:-0}"
  inorder=1
  /usr/bin/awk -v b="$BEGIN_RE" -v e="$END_LINE" '$0 ~ b {if (inb) bad=1; inb=1; next} $0 == e {if (!inb) bad=1; inb=0} END {exit (bad || inb) ? 1 : 0}' "$f" || inorder=0
  if [ "$nb" != "$ne" ] || [ "$nb" -gt 1 ] || [ "$inorder" = 0 ]; then
    fail "$f has a broken Sw1tcher block ($nb start, $ne end lines, or the end line comes first). Fix or remove the lines between '# --- Sw1tcher (added ...) ---' and '$END_LINE', then run again. Nothing in it was changed"
  fi
done

# New file content: drop our old block (if any), then append a fresh one if there's anything to add.
NEWCFG="$TMP/config.new"
if [ -f "$CFG" ]; then
  /usr/bin/awk -v b="$BEGIN_RE" -v e="$END_LINE" '$0 ~ b {inb=1; next} inb && $0 == e {inb=0; next} !inb {print}' "$CFG" > "$NEWCFG"
else
  : > "$NEWCFG"
fi
if [ -n "$BLOCK" ]; then
  [ -s "$NEWCFG" ] && [ -n "$(/usr/bin/tail -c 1 "$NEWCFG")" ] && echo >> "$NEWCFG"
  # Keep the old block's date, so a re-run with the same lines changes nothing.
  OLD_HDR="$( [ -f "$CFG" ] && /usr/bin/grep -E "$BEGIN_RE" "$CFG" | /usr/bin/tail -1 )"
  HDR="# --- Sw1tcher (added $TODAY) ---"
  [ -n "$OLD_HDR" ] && HDR="$OLD_HDR"
  { echo "$HDR"; printf '%s' "$BLOCK"; echo "$END_LINE"; } >> "$NEWCFG"
fi
if [ -f "$CFG" ] && /usr/bin/cmp -s "$CFG" "$NEWCFG"; then
  say "no changes needed"
  BAK=""
elif [ ! -f "$CFG" ] && [ ! -s "$NEWCFG" ]; then
  say "no changes needed"
  BAK=""
else
  echo "  changes:"
  /usr/bin/diff -u "$([ -f "$CFG" ] && echo "$CFG" || echo /dev/null)" "$NEWCFG" \
    | /usr/bin/sed -e '1,2d' -e 's/^/    /'
  if [ "$DRY" = 1 ]; then
    BAK=""
    if [ -f "$CFG" ]; then say "[dry run] would back up $CFG to $CFG.bak-sw1-$STAMP and write the lines above"
    else say "[dry run] would create $CFG with the lines above"; fi
  else
    mkdir -p "$(dirname "$CFG")" || fail "couldn't make $(dirname "$CFG")"
    BAK=""
    if [ -f "$CFG" ]; then
      BAK="$CFG.bak-sw1-$STAMP"
      /bin/cp -p "$CFG" "$BAK" || fail "couldn't back up $CFG"
      say "backup: $BAK"
    fi
    if ! /bin/cat "$NEWCFG" > "$CFG"; then
      if [ -n "$BAK" ] && /bin/cp -p "$BAK" "$CFG"; then fail "couldn't write $CFG (put back from $BAK; nothing changed)"; fi
      fail "couldn't write $CFG$([ -n "$BAK" ] && echo ". Your old one is $BAK")"
    fi
    DONE_SO_FAR="$DONE_SO_FAR changed the Ghostty config;"
    say "saved $CFG"
  fi
fi

# ---------------------------------------------------------------- 5
echo "Step 5 of $N: start Sw1tcher and switch on Accessibility"
AX_URL="x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
if [ "$DRY" = 1 ] || [ "$TEST" = 1 ]; then
  say "[$([ "$DRY" = 1 ] && echo 'dry run' || echo 'test mode')] would open $DEST_PLANNED and $AX_URL"
else
  /usr/bin/open "$DEST" || fail "couldn't start Sw1tcher (open $DEST yourself)"
  /usr/bin/open "$AX_URL" 2>/dev/null || true
fi
say "In System Settings > Privacy & Security > Accessibility, switch Sw1tcher on."
say "Then quit Ghostty (Cmd+Q) and open it again, so it picks up the new settings."

echo
if [ "$DRY" = 1 ]; then
  echo "Undo (after a real run): restore the config backup it makes (or delete the Sw1tcher block), then delete $DEST_PLANNED"
else
  FINAL=1 undo_lines
fi
[ "$KEPT" = 1 ] && echo "Note: some of your own Ghostty settings differ from what Sw1tcher needs (see Step 4)."
if [ "$DRY" = 1 ]; then echo "DONE (dry run: nothing was changed)"; else echo "DONE: Sw1tcher $VER installed."; fi
exit 0
