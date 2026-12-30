#!/bin/bash
# 编译并打包 网页工作台.app
# 用法：bash Scripts/build.sh [--debug]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/网页工作台.app"
BIN="$APP/Contents/MacOS/WebWorkbench"
MODE="${1:-release}"

rm -rf "$ROOT/build"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"

FLAGS=(-swift-version 5 -target arm64-apple-macos13.0 -framework AppKit -framework Network -framework CoreServices -framework UniformTypeIdentifiers -framework UserNotifications -framework SwiftUI -o "$BIN")
if [ "$MODE" = "--debug" ]; then
  FLAGS=(-g -Onone "${FLAGS[@]}")
else
  FLAGS=(-O "${FLAGS[@]}")
fi

find "$ROOT/Sources" -name "*.swift" -print0 | xargs -0 swiftc "${FLAGS[@]}"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Resources/StatusIcon.png" "$APP/Contents/Resources/StatusIcon.png"
cp -R "$ROOT/Resources/web/." "$APP/Contents/Resources/web/"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "已生成 $APP"
