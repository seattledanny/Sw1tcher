#!/bin/bash
# Make the release zip: dist/Sw1tcher-<version>.zip
#   Sw1tcher-<version>/  Sw1tcher.app  install.sh  README.md  LICENSE  THIRD-PARTY-NOTICES.md  licenses/
# Run ./build.sh --no-open first (with --timestamp for a release you will notarize).
# Nothing is uploaded and nothing is notarized here.
set -euo pipefail
HERE="$(builtin cd "$(dirname "$0")/.." && pwd)"
APP="${SW1_BUILD_DIR:-$HERE/build}/Sw1tcher.app"
DIST="$HERE/dist"

echo "Step 1 of 3: check the built app"
[ -d "$APP" ] || { echo "FAILED: no $APP. Run ./build.sh --no-open first."; exit 1; }
/usr/bin/codesign --verify --strict --deep "$APP" || { echo "FAILED: $APP signature check"; exit 1; }
VER="$(/usr/bin/defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString)"
NAME="Sw1tcher-$VER"
echo "  Sw1tcher $VER"

echo "Step 2 of 3: stage the files"
STAGE="$DIST/stage/$NAME"
rm -rf "$DIST/stage"; mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/Sw1tcher.app"
cp "$HERE/install.sh" "$STAGE/"; chmod 755 "$STAGE/install.sh"
for f in README.md LICENSE THIRD-PARTY-NOTICES.md; do
  if [ -f "$HERE/$f" ]; then cp "$HERE/$f" "$STAGE/"; else echo "  note: $f missing, skipped"; fi
done
[ -d "$HERE/licenses" ] && /usr/bin/ditto "$HERE/licenses" "$STAGE/licenses"

echo "Step 3 of 3: zip"
ZIP="$DIST/$NAME.zip"
rm -f "$ZIP"
( builtin cd "$DIST/stage" && /usr/bin/xattr -cr "$NAME" && /usr/bin/ditto -c -k --norsrc --noextattr --keepParent "$NAME" "$ZIP" )
rm -rf "$DIST/stage"
echo "  $(/usr/bin/du -h "$ZIP" | /usr/bin/cut -f1)  sha256 $(/usr/bin/shasum -a 256 "$ZIP" | /usr/bin/cut -d' ' -f1)"

# Notarizing (NOT done here; it uploads the app to Apple). With a Developer ID build made
# with ./build.sh --timestamp, it would go roughly:
#   ditto -c -k --keepParent build/Sw1tcher.app /tmp/Sw1tcher-notary.zip
#   xcrun notarytool submit /tmp/Sw1tcher-notary.zip --keychain-profile <profile> --wait
#   xcrun stapler staple build/Sw1tcher.app
# then run this script again so the zip holds the stapled app.
echo "DONE: $ZIP (not notarized, not uploaded)"
