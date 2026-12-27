#!/bin/zsh
# 构建并安装到「应用程序」文件夹，同时把本程序设为 HTML 文件的默认打开方式。
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="网页工作台"
BUILD_APP="$PROJECT_DIR/build/$APP_NAME.app"
DEST="/Applications/$APP_NAME.app"

"$PROJECT_DIR/Scripts/build.sh"

if pgrep -xq WebWorkbench; then
  echo "网页工作台正在运行，请先从菜单栏退出后再安装。"
  exit 1
fi

rm -rf "$DEST"
cp -R "$BUILD_APP" "$DEST"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREGISTER" -f "$DEST" >/dev/null 2>&1 || true
"$DEST/Contents/MacOS/WebWorkbench" --set-html-handler

echo "已安装并设为 HTML 默认打开方式：$DEST"
