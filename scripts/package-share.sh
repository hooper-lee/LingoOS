#!/bin/bash
# Build an ad-hoc signed universal macOS package for sharing outside this Mac.
# A Developer ID certificate can replace the ad-hoc signature in a future notarised release.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
STAMP="$(date +%Y%m%d.%H%M%S)"
BUILD_ROOT="$(mktemp -d "$ROOT/tmp/share-build.XXXXXX")"
STAGE="$BUILD_ROOT/LingoOS-${VERSION}-macOS"
APP="$STAGE/LingoOS.app"
OUTPUT="$ROOT/dist/LingoOS-${VERSION}-macOS-universal-${STAMP}.zip"

cleanup() { rm -rf "$BUILD_ROOT"; }
trap cleanup EXIT

echo "==> building Apple Silicon"
swift build -c release --arch arm64 --scratch-path "$BUILD_ROOT/arm64"
echo "==> building Intel"
swift build -c release --arch x86_64 --scratch-path "$BUILD_ROOT/x86_64"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create \
  "$BUILD_ROOT/arm64/arm64-apple-macosx/release/LingoOS" \
  "$BUILD_ROOT/x86_64/x86_64-apple-macosx/release/LingoOS" \
  -output "$APP/Contents/MacOS/LingoOS"

cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $STAMP" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
for resource in Resources/AppIcon.icns Resources/MenuBarIcon*.png Resources/AlienPet.png Resources/AlienPetSide.png; do
  [[ -e "$resource" ]] && cp "$resource" "$APP/Contents/Resources/"
done

codesign --force --sign - --entitlements Resources/LingoOS.entitlements "$APP"
codesign --verify --deep --strict --verbose=1 "$APP"

cat > "$STAGE/安装说明.txt" <<EOF
LingoOS ${VERSION} - macOS 通用测试版

系统要求
- macOS 15.0 或更高版本
- 支持 Apple Silicon 与 Intel Mac

安装
1. 把“LingoOS.app”拖到“应用程序”文件夹。
2. 第一次启动时，按住 Control 点击“LingoOS.app”，选择“打开”，再确认“打开”。
3. 如果系统仍阻止启动：打开“系统设置 -> 隐私与安全性”，在安全性区域点击“仍要打开”。

首次授权
- 辅助功能：用于读取选中文字及确认写回。
- 屏幕与系统音频录制：用于截图 OCR、Office 悬停和页面读取。
- 麦克风与语音识别：仅在麦克风实时字幕时使用。
- 自动化：用于浏览器网页翻译。

浏览器网页翻译
- Chrome / Edge：需要在“视图 -> 开发者”中允许 Apple 事件中的 JavaScript。
- Safari：需要在“开发”菜单中允许 Apple 事件中的 JavaScript。

翻译模型
- 分享包不包含制作者的 API Key、历史记录或本机设置。
- 首次启动后，请在 LingoOS 设置中填写自己的翻译服务配置并测试连接。

说明
- 此包使用临时签名，尚未经过 Apple 公证，所以首次启动会出现安全确认。
- 升级覆盖安装新版后，由于临时签名与旧版不同，若系统设置里原本勾选的权限仍然显示未授权，请在 LingoOS 的「设置 → 权限与关于」点击「一键重置旧版权限记录」（或在系统设置中选中 LingoOS 点左下角「-」移除旧条目后重新「+」添加），再点「重启 App 使权限生效」。
- 应用会在本机保存设置；卸载时可同时删除 ~/Library/Application Support/LingoOS。
EOF

mkdir -p "$ROOT/dist"
ditto -c -k --norsrc --keepParent "$STAGE" "$OUTPUT"
find "$ROOT/dist" -maxdepth 1 -type f -name 'LingoOS-*-macOS-universal-*.zip' -print0 \
  | xargs -0 ls -1t 2>/dev/null | tail -n +2 | while IFS= read -r old; do rm -f "$old"; done

echo "==> package: $OUTPUT"
file "$APP/Contents/MacOS/LingoOS"
shasum -a 256 "$OUTPUT"
