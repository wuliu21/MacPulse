#!/bin/zsh
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$PROJECT_DIR"

VERSION="1.1.0"
BUILD_NUM="2"
APP_NAME="MacPulse.app"
ARCH="$(uname -m)"
MAKE_DMG=false
INSTALL_APP=false

for arg in "$@"; do
  case "$arg" in
    --dmg) MAKE_DMG=true ;;
    --install) INSTALL_APP=true ;;
    --all) MAKE_DMG=true; INSTALL_APP=true ;;
  esac
done

# 1. Ensure AppIcon.icns exists
if [ ! -f "$PROJECT_DIR/assets/AppIcon.icns" ]; then
  echo "🎨 [0/4] 正在生成 macOS 高分应用图标 (AppIcon.icns)..."
  swift "$PROJECT_DIR/scripts/generate_icon.swift" "$PROJECT_DIR"
fi

echo "🔨 [1/4] 正在编译 MacPulse v${VERSION} Release 原生二进制..."
swift build -c release

CONTENTS_DIR="$PROJECT_DIR/$APP_NAME/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "📦 [2/4] 正在组装正式版 $APP_NAME 应用包..."
rm -rf "$PROJECT_DIR/$APP_NAME"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$PROJECT_DIR/.build/release/MacPulse" "$MACOS_DIR/MacPulse"
chmod +x "$MACOS_DIR/MacPulse"
cp "$PROJECT_DIR/assets/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>MacPulse</string>
    <key>CFBundleIdentifier</key>
    <string>com.macpulse.hud</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacPulse</string>
    <key>CFBundleDisplayName</key>
    <string>MacPulse</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh_CN</string>
        <string>zh_TW</string>
        <string>en</string>
        <string>ja</string>
        <string>ko</string>
        <string>es</string>
        <string>fr</string>
        <string>de</string>
    </array>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 wuliu21. MIT License.</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "🔏 [3/4] 正在签名并校验应用完整性..."
codesign --force --deep --sign - "$PROJECT_DIR/$APP_NAME"
codesign --verify --deep --strict "$PROJECT_DIR/$APP_NAME"

if [ "$MAKE_DMG" = true ]; then
  echo "💿 [4/4] 正在生成 macOS 正式版安装镜像 (DMG)..."
  DIST_DIR="$PROJECT_DIR/dist"
  STAGING_DIR="$PROJECT_DIR/.build/dmg_staging"
  DMG_PATH="$DIST_DIR/MacPulse-${VERSION}-macOS-${ARCH}.dmg"
  mkdir -p "$DIST_DIR"
  rm -rf "$STAGING_DIR" "$DMG_PATH"
  mkdir -p "$STAGING_DIR"
  cp -R "$PROJECT_DIR/$APP_NAME" "$STAGING_DIR/$APP_NAME"
  ln -s /Applications "$STAGING_DIR/Applications"

  hdiutil create \
    -volname "MacPulse ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null
  rm -rf "$STAGING_DIR"
  echo "✅ DMG 安装包已生成: $DMG_PATH"
fi

if [ "$INSTALL_APP" = true ]; then
  echo "🚀 正在安装到 /Applications/$APP_NAME..."
  pkill -f "MacPulse.app/Contents/MacOS/MacPulse" || true
  sleep 0.4
  rm -rf "/Applications/$APP_NAME"
  cp -R "$PROJECT_DIR/$APP_NAME" "/Applications/$APP_NAME"
  xattr -dr com.apple.quarantine "/Applications/$APP_NAME" 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME" 2>/dev/null || true
  open "/Applications/$APP_NAME"
  echo "✅ 已安装并从 /Applications/$APP_NAME 启动！"
fi

echo "✅ 构建完成: $PROJECT_DIR/$APP_NAME"
