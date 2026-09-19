#!/bin/bash
#
# Builds LingoOS, installs it into /Applications and launches it.
#
# Note: TCC permissions (Accessibility / Screen Recording) are bound to the app's code
# signature and path. Installing to a stable location like /Applications avoids having to
# re-grant them after every rebuild from a moving build directory.
#
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

DEST="/Applications/LingoOS.app"
LEGACY_DEST="/Applications/PageTranslator.app"

# Re-sign with a real identity to keep permissions stable across rebuilds:
#   SIGN_ID="Developer ID Application: Your Name (TEAMID)" ./scripts/install.sh
SIGN_ID="${SIGN_ID:--}"

echo "==> building"
if [[ -n "${SIGN_ID:-}" && "$SIGN_ID" != "-" ]]; then
  "$ROOT/scripts/build.sh" --sign "$SIGN_ID"
else
  "$ROOT/scripts/build.sh"
fi

echo "==> quitting any running instance"
osascript -e 'tell application id "com.hooper.LingoOS" to quit' 2>/dev/null || true
osascript -e 'tell application id "com.hooper.PageTranslator" to quit' 2>/dev/null || true
pkill -x LingoOS 2>/dev/null || true
pkill -x PageTranslator 2>/dev/null || true
sleep 1

echo "==> installing to $DEST"
rm -rf "$DEST"
cp -R "$ROOT/dist/LingoOS.app" "$DEST"
if [[ -d "$LEGACY_DEST" ]]; then rm -rf "$LEGACY_DEST"; fi

# The pre-rename app used the same display name/path with another bundle identifier.
# Remove its stale grants so System Settings cannot show a misleading legacy row whose
# code requirement will never match LingoOS.
tccutil reset Accessibility com.hooper.PageTranslator >/dev/null 2>&1 || true
tccutil reset ScreenCapture com.hooper.PageTranslator >/dev/null 2>&1 || true

# Locally-built ad-hoc apps carry a provenance marker that makes Gatekeeper refuse a
# Finder double-click ("cannot be opened because the developer cannot be verified").
# Stripping the xattrs is the standard local-dev fix; right-click -> Open also works.
echo "==> clearing Gatekeeper provenance/quarantine flags"
xattr -cr "$DEST" 2>/dev/null || true

echo "==> launching"
open "$DEST"

# dist/ is kept on purpose: it is the retainable install package (plus a stamped .zip).
# The running copy is always /Applications/LingoOS.app; the build stamp shown in the
# menu-bar popover and Settings -> About tells you which build is live.

STAMP="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$DEST/Contents/Info.plist" 2>/dev/null)"
cat <<EOF

✅ 已安装并启动：${DEST}（构建 ${STAMP}）
   安装包保留在：${ROOT}/dist/（.app 与带构建号的 .zip）
   菜单栏弹窗与 设置 → 权限与关于 会显示当前运行构建号。

首次使用请完成授权（菜单栏 📖 → 设置… → 权限与关于 → 运行自检）：
  1. 自动化           首次按 ⌥⌘T 时弹窗点「好」
  2. 浏览器开关        Chrome: 视图 → 开发者 → 允许 Apple 事件中的 JavaScript
                      Safari: 开发 → 允许 Apple 事件中的 JavaScript
  3. 辅助功能          系统设置 → 隐私与安全性 → 辅助功能
  4. 屏幕录制          系统设置 → 隐私与安全性 → 屏幕录制（授权后重启 App）

快捷键：⌥⌘T 浮窗翻译 · ⌥⌘B 网页就地对照 · ⇧⌥⌘O OCR 翻译
EOF
