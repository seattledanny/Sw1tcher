#!/bin/bash
# Build Sw1tcher.app from source (macOS 14+, Command Line Tools only; no Xcode needed).
#
#   ./build.sh                 build to build/Sw1tcher.app and start it
#   ./build.sh --no-open       build only
#   ./build.sh --install       also copy to /Applications (or ~/Applications if you can't write there)
#   ./build.sh --timestamp     sign with a secure timestamp (needed before notarizing; goes online)
#
# Signing: a "Developer ID Application" identity in your keychain is used if there is one
# (hardened runtime). Otherwise ad-hoc. Keep the same identity and bundle id every build,
# or macOS asks for the Accessibility switch again.
# Nothing is uploaded. Ghostty setup lives in install.sh, not here.
set -euo pipefail
HERE="$(builtin cd "$(dirname "$0")" && pwd)"
OUT="${SW1_BUILD_DIR:-$HERE/build}"
APP="$OUT/Sw1tcher.app"
ID="com.dannyg.sw1tcher"
TMUX_BIN="${SW1_TMUX_BIN:-$OUT/tmux/tmux}"
NOOPEN=0; INSTALL=0; TS="--timestamp=none"
for a in "$@"; do
  case "$a" in
    --no-open) NOOPEN=1 ;;
    --install) INSTALL=1 ;;
    --timestamp) TS="--timestamp" ;;
    -h|--help) /usr/bin/sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "FAILED: unknown option $a (try --help)"; exit 1 ;;
  esac
done
N=6; [ "$INSTALL" = 1 ] && N=$((N+1)); [ "$NOOPEN" = 0 ] && N=$((N+1))
S=0; step() { S=$((S+1)); echo "Step $S of $N: $*"; }

step "check the build tools"
if ! /usr/bin/xcrun --find swiftc >/dev/null 2>&1; then echo "FAILED: Command Line Tools missing. Run: xcode-select --install"; exit 1; fi
mkdir -p "$OUT"

step "bundled tmux"
if [ ! -x "$TMUX_BIN" ]; then
  echo "  not built yet: running tools/build-tmux.sh (a few minutes, once)"
  SW1_TMUX_OUT="$(dirname "$TMUX_BIN")" "$HERE/tools/build-tmux.sh" || { echo "FAILED: tmux build"; exit 1; }
fi
echo "  $("$TMUX_BIN" -V) ($(/usr/bin/lipo -archs "$TMUX_BIN"))"

step "build the app (about a minute per arch)"
rm -rf "$APP" "$OUT/obj"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin" "$OUT/obj"
SLICES=()
for ARCH in arm64 x86_64; do
  if /usr/bin/xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" "$HERE"/Sources/*.swift \
       -o "$OUT/obj/Sw1tcher-$ARCH" 2> "$OUT/build-errors-$ARCH.txt"; then
    SLICES+=("$OUT/obj/Sw1tcher-$ARCH"); echo "  $ARCH ok"
  elif [ "$ARCH" = arm64 ]; then
    echo "FAILED: build error. Details: $OUT/build-errors-$ARCH.txt"; /usr/bin/grep -m10 "error:" "$OUT/build-errors-$ARCH.txt"; exit 1
  else
    echo "  note: $ARCH slice failed to build (details: $OUT/build-errors-$ARCH.txt); this app is arm64 only"
  fi
done
/usr/bin/lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/Sw1tcher"

step "copy pages, schema and the tmux launcher"
cp "$HERE/Resources/schema.sql" "$APP/Contents/Resources/"
/usr/bin/rsync -a --delete --exclude shots --exclude tools --exclude NOTES.md --exclude .DS_Store "$HERE/ui/" "$APP/Contents/Resources/ui/"
cp "$HERE/Resources/bin/sw1-attach" "$APP/Contents/Resources/bin/sw1-attach"
cp "$TMUX_BIN" "$APP/Contents/Resources/bin/tmux"
chmod 755 "$APP/Contents/Resources/bin/sw1-attach" "$APP/Contents/Resources/bin/tmux"
VER=$(/usr/bin/grep -o 'VERSION = "[^"]*"' "$HERE/Sources/App.swift" | /usr/bin/cut -d'"' -f2)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>Sw1tcher</string>
  <key>CFBundleDisplayName</key><string>Sw1tcher</string>
  <key>CFBundleExecutable</key><string>Sw1tcher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VER%% *}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Sw1tcher asks Ghostty to bring a tab to the front (fast tab jumps). Nothing leaves this Mac.</string>
  <key>NSAccessibilityUsageDescription</key><string>Sw1tcher lists, focuses and places your Ghostty windows. Nothing leaves this Mac.</string>
</dict></plist>
PLIST

step "sign (inside out: tmux first, then the app)"
DEV=$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/grep -m1 "Developer ID Application" | /usr/bin/awk '{print $2}' || true)
if [ -n "$DEV" ]; then
  # Hardened runtime needs this entitlement for Apple Events to Ghostty (fast tab jumps).
  cat > "$OUT/sw1.entitlements" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.automation.apple-events</key><true/></dict></plist>
ENT
  /usr/bin/codesign --force --options runtime $TS --sign "$DEV" --identifier "$ID.tmux" "$APP/Contents/Resources/bin/tmux"
  /usr/bin/codesign --force --options runtime $TS --entitlements "$OUT/sw1.entitlements" --sign "$DEV" --identifier "$ID" "$APP"
  echo "  Developer ID (not notarized)"
else
  echo "  no Developer ID on this Mac: ad-hoc sign (Accessibility may need switching on again after each build)"
  /usr/bin/codesign --force --options runtime --sign - --identifier "$ID.tmux" "$APP/Contents/Resources/bin/tmux"
  /usr/bin/codesign --force --sign - --identifier "$ID" "$APP"
fi

step "check the signature and the bundled tmux"
/usr/bin/codesign --verify --strict --deep "$APP" || { echo "FAILED: signature check"; exit 1; }
"$APP/Contents/Resources/bin/tmux" -V >/dev/null || { echo "FAILED: bundled tmux won't run"; exit 1; }
echo "  ok: $(/usr/bin/lipo -archs "$APP/Contents/MacOS/Sw1tcher") app, $("$APP/Contents/Resources/bin/tmux" -V)"
LAUNCH="$APP"

if [ "$INSTALL" = 1 ]; then
  if [ -w /Applications ]; then DEST_DIR=/Applications; else DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; fi
  step "install to $DEST_DIR (quits the old copy first)"
  /usr/bin/pkill -x Sw1tcher 2>/dev/null || true; sleep 0.5
  rm -rf "$DEST_DIR/Sw1tcher.app"; /usr/bin/ditto "$APP" "$DEST_DIR/Sw1tcher.app"
  LAUNCH="$DEST_DIR/Sw1tcher.app"
fi

if [ "$NOOPEN" = 1 ]; then echo "DONE: built $LAUNCH ($VER), not started"; exit 0; fi
step "start Sw1tcher"
/usr/bin/pkill -x Sw1tcher 2>/dev/null || true; sleep 0.5
/usr/bin/open "$LAUNCH"
echo "DONE: Sw1tcher $VER is running from $LAUNCH. Log: ~/Library/Logs/Sw1tcher/sw1tcher.log"
