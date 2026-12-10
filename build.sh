#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MeetBrief"
APP_BUNDLE="$SCRIPT_DIR/build/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS" "$RESOURCES"

# Generate AppIcon.icns if not already present
ICON_ICNS="$SCRIPT_DIR/Resources/AppIcon.icns"
mkdir -p "$SCRIPT_DIR/Resources"
if [ ! -f "$ICON_ICNS" ] || [ "$SCRIPT_DIR/generate_icon.swift" -nt "$ICON_ICNS" ]; then
    echo "Generating AppIcon.icns..."
    swift "$SCRIPT_DIR/generate_icon.swift" "$SCRIPT_DIR/Resources"
fi
cp "$ICON_ICNS" "$RESOURCES/AppIcon.icns"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>MeetBrief</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.MeetBrief</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MeetBrief</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.0</string>
    <key>CFBundleVersion</key>
    <string>12</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>MeetBrief 需要麦克风权限以录制会议发言并进行语音转文字。</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>MeetBrief 需要语音识别权限以将会议英文音频转为文字稿。</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>MeetBrief 需要屏幕与系统音频录制权限以捕获 Teams / Zoom 通话声音（仅录制音频，不保存画面）。</string>
</dict>
</plist>
EOF

echo "Compiling $APP_NAME..."
swiftc \
    -O \
    -swift-version 5 \
    -target arm64-apple-macosx14.0 \
    -sdk "$(xcrun --show-sdk-path)" \
    -framework SwiftUI \
    -framework AppKit \
    -framework AVFoundation \
    -framework ScreenCaptureKit \
    -framework Speech \
    -framework CoreMedia \
    -framework UserNotifications \
    -framework Security \
    -framework Carbon \
    "$SCRIPT_DIR/Sources/Models.swift" \
    "$SCRIPT_DIR/Sources/DesignSystem.swift" \
    "$SCRIPT_DIR/Sources/SpeechHelper.swift" \
    "$SCRIPT_DIR/Sources/WindowHelper.swift" \
    "$SCRIPT_DIR/Sources/GlobalHotkeyManager.swift" \
    "$SCRIPT_DIR/Sources/FloatingHUD.swift" \
    "$SCRIPT_DIR/Sources/AIService.swift" \
    "$SCRIPT_DIR/Sources/MeetingRecorder.swift" \
    "$SCRIPT_DIR/Sources/MeetingRecorderView.swift" \
    "$SCRIPT_DIR/Sources/ProjectMemoryView.swift" \
    "$SCRIPT_DIR/Sources/FollowUpView.swift" \
    "$SCRIPT_DIR/Sources/VocabAndTranslateViews.swift" \
    "$SCRIPT_DIR/Sources/ContentView.swift" \
    "$SCRIPT_DIR/Sources/MeetBriefApp.swift" \
    -o "$MACOS/$APP_NAME"

codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built successfully: $APP_BUNDLE"
