#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VERSION="1.2.0"
APP_BUNDLE="$SCRIPT_DIR/build/MeetBrief.app"
DIST_DIR="$SCRIPT_DIR/dist"
STAGE_DIR="$DIST_DIR/MeetBrief-${VERSION}"
ZIP_PATH="$DIST_DIR/MeetBrief-${VERSION}-macOS-arm64.zip"
DMG_PATH="$DIST_DIR/MeetBrief-${VERSION}-macOS-arm64.dmg"

# Ensure fresh build
bash "$SCRIPT_DIR/build.sh"

rm -rf "$DIST_DIR"
mkdir -p "$STAGE_DIR"

# Copy app bundle preserving symlinks & signatures
cp -R "$APP_BUNDLE" "$STAGE_DIR/MeetBrief.app"

cat > "$STAGE_DIR/安装与使用说明.txt" << 'EOF'
MeetBrief v1.2.0（macOS Apple Silicon / M1-M4）
==================================================

一、安装方式
1. 解压后，将 MeetBrief.app 拖入「应用程序（Applications）」文件夹即可使用。

二、首次打开提示「已损坏」或「无法验证开发者」怎么办？
本软件采用本地自签名打包（未走 Apple 付费公证通道），发给朋友或同事首次打开时，如遇 macOS 系统拦截，任选以下一种方式放行即可：
  - 方式 A（推荐）：打开「终端」，执行以下一行命令后重新双击打开：
    xattr -cr /Applications/MeetBrief.app
  - 方式 B：在访达中「右键」MeetBrief.app → 选择「打开」→ 在弹窗中点「仍要打开」。

三、会议双轨录音权限（重要）
要同时录制 Teams / Zoom 对方声音与你自己的麦克风：
  1. 系统设置 → 隐私与安全性 →「屏幕与系统音频录制」→ 勾选 MeetBrief
  2. 系统设置 → 隐私与安全性 →「麦克风」→ 勾选 MeetBrief
  3. 系统设置 → 隐私与安全性 →「语音识别」→ 勾选 MeetBrief
  （首次勾选后重启一次 MeetBrief 即可生效）

四、AI 接口配置
打开应用左下角「设置（齿轮图标）」，填入小米 MiMo / Gemini / OpenAI 兼容 API Key 即可使用；不填 Key 也可直接体验演示模式。
EOF

# Create macOS-native ZIP (preserves resource forks, symlinks, code signature & icon)
(cd "$DIST_DIR" && ditto -c -k --sequesterRsrc --keepParent "MeetBrief-${VERSION}" "$ZIP_PATH")

# Try DMG if running outside sandbox (add Applications symlink for drag-to-install)
ln -sfn /Applications "$STAGE_DIR/Applications"
if hdiutil create -volname "MeetBrief ${VERSION}" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null 2>&1; then
    echo "DMG created: $DMG_PATH"
    ls -lh "$DMG_PATH"
else
    rm -f "$DMG_PATH"
fi
rm -f "$STAGE_DIR/Applications"

ls -lh "$ZIP_PATH"
