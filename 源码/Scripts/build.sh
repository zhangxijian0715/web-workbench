#!/bin/zsh
# 编译通用二进制并打包为 网页工作台.app，输出到项目目录。
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
APP_NAME="网页工作台"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
EXECUTABLE="WebWorkbench"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Resources/Info.plist")"

rm -rf "$BUILD_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$PROJECT_DIR/Resources/StatusIcon.png" \
   "$PROJECT_DIR/Resources/home.html" "$PROJECT_DIR/Resources/browser.html" "$PROJECT_DIR/Resources/logs.html" \
   "$PROJECT_DIR/Resources/server.py" "$PROJECT_DIR/Resources/threejs_offline.py" \
   "$APP_DIR/Contents/Resources/"

for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos12" \
    "$PROJECT_DIR"/Sources/*.swift \
    -o "$BUILD_DIR/$EXECUTABLE-$ARCH"
done

lipo -create "$BUILD_DIR/$EXECUTABLE-arm64" "$BUILD_DIR/$EXECUTABLE-x86_64" \
  -output "$APP_DIR/Contents/MacOS/$EXECUTABLE"

codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

rm -f "$BUILD_DIR/$EXECUTABLE-arm64" "$BUILD_DIR/$EXECUTABLE-x86_64"
echo "已构建 v$VERSION：$APP_DIR"
