#!/bin/bash
# Build a self-contained tmux for Sw1tcher.app (macOS 14+, universal arm64 + x86_64).
# libevent and utf8proc are linked in statically; the only dynamic libraries are
# the ones every Mac has (libSystem, libncurses, libresolv).
#
#   tools/build-tmux.sh            -> build/tmux/tmux   (build.sh copies it into the app)
#   tools/build-tmux.sh --force    -> rebuild even if the binary is already there
#
# Sources are downloaded to a cache folder and checked against the sha256 below.
# Env: SW1_TMUX_CACHE (default ~/Library/Caches/sw1tcher-tmux), SW1_TMUX_OUT (default <repo>/build/tmux).
set -euo pipefail

TMUX_VER="3.8a"
TMUX_URL="https://github.com/tmux/tmux/releases/download/$TMUX_VER/tmux-$TMUX_VER.tar.gz"
TMUX_SHA="fabf29af2d69e2760f3d07aed912f281907290a25ec4459e31e4b8cff154d0c9"

LIBEVENT_VER="2.1.13-stable"
LIBEVENT_URL="https://github.com/libevent/libevent/releases/download/release-$LIBEVENT_VER/libevent-$LIBEVENT_VER.tar.gz"
LIBEVENT_SHA="f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c"

UTF8PROC_VER="2.12.0"
UTF8PROC_URL="https://github.com/JuliaStrings/utf8proc/archive/refs/tags/v$UTF8PROC_VER.tar.gz"
UTF8PROC_SHA="f564011d38b2888d583d510b08e69ffa15aa117155db1b9b49ef1dfe1fa25111"

HERE="$(builtin cd "$(dirname "$0")/.." && pwd)"
CACHE="${SW1_TMUX_CACHE:-$HOME/Library/Caches/sw1tcher-tmux}"
OUTDIR="${SW1_TMUX_OUT:-$HERE/build/tmux}"
OUT="$OUTDIR/tmux"
FORCE=0; [ "${1:-}" = "--force" ] && FORCE=1

ARCH_LIST="arm64 x86_64"
MINOS="14.0"
SDK="$(/usr/bin/xcrun --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET="$MINOS" SDKROOT="$SDK"
CLANG="$(/usr/bin/xcrun --find clang)"
JOBS="$(/usr/sbin/sysctl -n hw.ncpu)"

fail() { echo "FAILED: $*"; exit 1; }

if [ "$FORCE" = 0 ] && [ -x "$OUT" ] && "$OUT" -V 2>/dev/null | /usr/bin/grep -q "tmux $TMUX_VER"; then
  echo "tmux $TMUX_VER already built: $OUT (use --force to rebuild)"; exit 0
fi

echo "Step 1 of 6: download sources (cache: $CACHE)"
mkdir -p "$CACHE/src"
fetch() { # url sha file
  local f="$CACHE/src/$3"
  if [ ! -f "$f" ]; then /usr/bin/curl -fsSL --retry 3 -o "$f.part" "$1" || fail "download $1"; mv "$f.part" "$f"; fi
  local got; got="$(/usr/bin/shasum -a 256 "$f" | /usr/bin/awk '{print $1}')"
  if [ "$got" != "$2" ]; then rm -f "$f"; fail "sha256 mismatch for $3 (got $got)"; fi
  echo "  ok $3"
}
fetch "$TMUX_URL" "$TMUX_SHA" "tmux-$TMUX_VER.tar.gz"
fetch "$LIBEVENT_URL" "$LIBEVENT_SHA" "libevent-$LIBEVENT_VER.tar.gz"
fetch "$UTF8PROC_URL" "$UTF8PROC_SHA" "utf8proc-$UTF8PROC_VER.tar.gz"

WORK="$CACHE/work"
rm -rf "$WORK"; mkdir -p "$WORK"

# One pass per arch, then lipo. (configure's preprocessor checks break with two -arch flags.)
build_arch() { # arch
  local A="$1" W="$WORK/$1" P="$WORK/$1/prefix" HOST=""
  [ "$A" != "$(/usr/bin/uname -m)" ] && HOST="--host=$([ "$A" = arm64 ] && echo aarch64 || echo "$A")-apple-darwin"
  mkdir -p "$W" "$P/lib/pkgconfig" "$P/include"
  for t in "tmux-$TMUX_VER" "libevent-$LIBEVENT_VER" "utf8proc-$UTF8PROC_VER"; do
    /usr/bin/tar -xzf "$CACHE/src/$t.tar.gz" -C "$W" || fail "unpack $t"
  done
  local CF="-O2 -arch $A -mmacosx-version-min=$MINOS -isysroot $SDK"
  local LF="-arch $A -mmacosx-version-min=$MINOS -isysroot $SDK"

  echo "  [$A] libevent $LIBEVENT_VER (static)"
  ( builtin cd "$W/libevent-$LIBEVENT_VER" &&
    CC="$CLANG" CFLAGS="$CF" LDFLAGS="$LF" ./configure $HOST --prefix="$P" --disable-shared --enable-static \
      --disable-openssl --disable-samples --disable-libevent-regress --disable-debug-mode \
      --disable-dependency-tracking >"$W/libevent.log" 2>&1 &&
    make -j"$JOBS" >>"$W/libevent.log" 2>&1 && make install >>"$W/libevent.log" 2>&1 ) || fail "libevent $A (log: $W/libevent.log)"

  echo "  [$A] utf8proc $UTF8PROC_VER (static)"
  ( builtin cd "$W/utf8proc-$UTF8PROC_VER" &&
    make libutf8proc.a CC="$CLANG" CFLAGS="$CF" >"$W/utf8proc.log" 2>&1 &&
    cp libutf8proc.a "$P/lib/" && cp utf8proc.h "$P/include/" ) || fail "utf8proc $A (log: $W/utf8proc.log)"

  echo "  [$A] tmux $TMUX_VER"
  # tiparm/tiparm_s are off on purpose: older macOS libncurses may not have them; tparm is everywhere.
  ( builtin cd "$W/tmux-$TMUX_VER" &&
    PKG_CONFIG=/usr/bin/false CC="$CLANG" CPPFLAGS="-isysroot $SDK -I$P/include -DUTF8PROC_STATIC" CFLAGS="$CF" LDFLAGS="$LF -L$P/lib" \
    LIBEVENT_CORE_CFLAGS="-I$P/include" LIBEVENT_CORE_LIBS="-L$P/lib -levent_core" \
    LIBEVENT_CFLAGS="-I$P/include" LIBEVENT_LIBS="-L$P/lib -levent_core" \
    LIBUTF8PROC_CFLAGS="-I$P/include -DUTF8PROC_STATIC" LIBUTF8PROC_LIBS="-L$P/lib -lutf8proc" \
    ac_cv_func_tiparm=no ac_cv_func_tiparm_s=no \
    ./configure $HOST --enable-utf8proc --disable-jemalloc --disable-dependency-tracking >"$W/tmux.log" 2>&1 &&
    make -j"$JOBS" >>"$W/tmux.log" 2>&1 ) || fail "tmux $A (log: $W/tmux.log)"
}

echo "Step 2 of 6: build arm64"
build_arch arm64
echo "Step 3 of 6: build x86_64"
build_arch x86_64
echo "Step 4 of 6: join into one universal binary"
mkdir -p "$OUTDIR"
/usr/bin/lipo -create "$WORK/arm64/tmux-$TMUX_VER/tmux" "$WORK/x86_64/tmux-$TMUX_VER/tmux" -output "$OUT.new" || fail "lipo"

echo "Step 5 of 6: check the binary"
/usr/bin/strip -S "$OUT.new" 2>/dev/null || true
ARCHS_GOT="$(/usr/bin/lipo -archs "$OUT.new")"
echo "  archs: $ARCHS_GOT"
for a in arm64 x86_64; do echo "$ARCHS_GOT" | /usr/bin/grep -qw "$a" || fail "missing arch $a"; done
BAD="$(/usr/bin/otool -L "$OUT.new" | /usr/bin/grep "^[[:space:]]" | /usr/bin/awk '{print $1}' | /usr/bin/grep -v -E '^/usr/lib/|^/System/Library/' || true)"
[ -z "$BAD" ] || fail "non-system dynamic libraries: $BAD"
/usr/bin/otool -L "$OUT.new" | /usr/bin/grep "^[[:space:]]" | /usr/bin/awk '{print "  links " $1}' | /usr/bin/sort -u
"$OUT.new" -V | /usr/bin/grep -q "tmux $TMUX_VER" || fail "version check"

echo "Step 6 of 6: smoke test on a private socket"
SOCK="sw1-buildtest-$$"
"$OUT.new" -f /dev/null -L "$SOCK" new-session -d -s smoke -x 80 -y 24 || fail "new-session"
"$OUT.new" -L "$SOCK" list-sessions | /usr/bin/grep -q '^smoke:' || { "$OUT.new" -L "$SOCK" kill-server 2>/dev/null; fail "list-sessions"; }
"$OUT.new" -L "$SOCK" kill-server || true
mv -f "$OUT.new" "$OUT"
echo "DONE: $OUT ($("$OUT" -V), $ARCHS_GOT)"
