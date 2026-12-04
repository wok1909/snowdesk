#!/bin/zsh
# SnowDesk.app 번들과 공유용 zip을 만든다.
#   ./scripts/make-app.sh          → dist/SnowDesk.app, dist/SnowDesk.zip
# Developer ID가 없으므로 임시(ad-hoc) 서명만 한다. 받은 사람은 처음 한 번 우클릭 → 열기로 실행해야 한다.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="SnowDesk"
BUNDLE_ID="com.snowdesk.SnowDesk"
VERSION="1.0"
DIST="dist"
APP="$DIST/$APP_NAME.app"

# Xcode 라이선스에 동의하지 않았으면 Command Line Tools로 빌드한다
if ! xcrun swift --version >/dev/null 2>&1; then
    export DEVELOPER_DIR=/Library/Developer/CommandLineTools
fi

# Apple Silicon과 Intel Mac 모두에서 돌도록 유니버설 빌드를 먼저 시도하고, 안 되면 이 Mac 아키텍처로만 빌드한다
ARCHS=(--arch arm64 --arch x86_64)
if swift build -c release "${ARCHS[@]}" >/dev/null 2>&1; then
    echo "유니버설(arm64 + x86_64) 빌드 완료"
else
    ARCHS=()
    swift build -c release
    echo "$(uname -m) 전용 빌드 완료 (유니버설 빌드는 이 환경에서 지원되지 않음)"
fi
BINARY="$(swift build -c release "${ARCHS[@]}" --show-bin-path)/$APP_NAME"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$APP_NAME"

# 아이콘
ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make-icon.swift "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <!-- Dock에 아이콘을 띄우지 않고 메뉴바에만 둔다 -->
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"

rm -f "$DIST/$APP_NAME.zip"
ditto -c -k --keepParent "$APP" "$DIST/$APP_NAME.zip"
echo "완료: $APP ($(lipo -archs "$APP/Contents/MacOS/$APP_NAME"))"
echo "공유용: $DIST/$APP_NAME.zip"
