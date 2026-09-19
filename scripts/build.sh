#!/bin/bash
#
# Builds LingoOS and assembles a proper .app bundle (SwiftPM alone produces a bare
# executable, which is not enough for TCC permissions / bundle identifier to work).
#
# Usage:
#   scripts/build.sh              release build -> dist/LingoOS.app
#   scripts/build.sh --debug      debug build (faster, keeps assertions)
#   scripts/build.sh --sign "Developer ID Application: Name (TEAMID)"
#   scripts/build.sh --run        build then launch
#
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

CONFIG=release
SIGN_ID="-"          # "-" = ad-hoc
RUN_AFTER=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug)   CONFIG=debug; shift ;;
    --release) CONFIG=release; shift ;;
    --sign)    SIGN_ID="$2"; shift 2 ;;
    --run)     RUN_AFTER=1; shift ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"

BIN="$ROOT/.build/$CONFIG/LingoOS"
[[ -x "$BIN" ]] || { echo "binary not found: $BIN" >&2; exit 1; }

APP="$ROOT/dist/LingoOS.app"
echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN" "$APP/Contents/MacOS/LingoOS"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
for f in "$ROOT"/Resources/MenuBarIcon*.png; do
  [[ -e "$f" ]] && cp "$f" "$APP/Contents/Resources/"
done
if [[ -f "$ROOT/Resources/AlienPet.png" ]]; then
  cp "$ROOT/Resources/AlienPet.png" "$APP/Contents/Resources/AlienPet.png"
fi
if [[ -f "$ROOT/Resources/AlienPetSide.png" ]]; then
  cp "$ROOT/Resources/AlienPetSide.png" "$APP/Contents/Resources/AlienPetSide.png"
fi
# Stamp the build time into CFBundleVersion so the running app can always prove how new it is
# (menu-bar popover + Settings -> About read it). Must happen before codesign.
BUILD_STAMP="$(date +%Y%m%d.%H%M%S)"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_STAMP" "$APP/Contents/Info.plist"
echo "==> build stamp: $BUILD_STAMP"

printf 'APPL????' > "$APP/Contents/PkgInfo"

# Prefer the stable local dev certificate (scripts/setup-signing.sh, lives in the login
# keychain) over ad-hoc signing: ad-hoc identities change cdhash on every rebuild, which
# silently invalidates TCC grants.
if [[ "$SIGN_ID" == "-" ]] \
   && security find-identity -v -p codesigning 2>/dev/null | grep -q "LingoOS Local Dev"; then
  SIGN_ID="LingoOS Local Dev"
elif [[ "$SIGN_ID" == "-" ]] \
   && security find-identity -v -p codesigning 2>/dev/null | grep -q "PageTranslator Local Dev"; then
  SIGN_ID="PageTranslator Local Dev"
fi
echo "==> codesign ($SIGN_ID)"

# Hardened runtime only matters for notarised distribution; for local builds it can
# interfere with Apple Events, so we leave it off unless a real identity was supplied.
RUNTIME_FLAGS=()
if [[ "$SIGN_ID" != "-" && "$SIGN_ID" != "LingoOS Local Dev" && "$SIGN_ID" != "PageTranslator Local Dev" ]]; then RUNTIME_FLAGS=(--options runtime); fi

codesign --force --sign "$SIGN_ID" \
  ${RUNTIME_FLAGS[@]+"${RUNTIME_FLAGS[@]}"} \
  --entitlements "$ROOT/Resources/LingoOS.entitlements" \
  "$APP"

codesign --verify --verbose=1 "$APP"

# Retainable install package: a stamped zip next to the .app, so uninstalling never loses the
# build. Keep only the newest few to avoid unbounded growth.
PKG="$ROOT/dist/LingoOS-${BUILD_STAMP}.zip"
ditto -c -k --norsrc --keepParent "$APP" "$PKG"
ls -1t "$ROOT"/dist/LingoOS-????????.??????.zip 2>/dev/null | tail -n +4 | xargs -I{} rm -f {}
# Remove pre-rename build artifacts after the LingoOS package is safely complete.
rm -rf "$ROOT/dist/PageTranslator.app"
rm -f "$ROOT"/dist/PageTranslator-*.zip
echo "==> package: $PKG"

echo
echo "✅ 构建完成：$APP"
echo "   启动：open \"$APP\""
echo "   日志：PAGE_TRANSLATOR_DEBUG=1 \"$APP/Contents/MacOS/LingoOS\""

if [[ $RUN_AFTER -eq 1 ]]; then
  echo "==> launching"
  open "$APP"
fi
