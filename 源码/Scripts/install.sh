#!/bin/bash
# 编译、安装到「应用程序」，并设为 HTML 默认打开方式
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/build/网页工作台.app"
TARGET="/Applications/网页工作台.app"

bash "$ROOT/Scripts/build.sh"

if [ -d "$TARGET" ]; then
  osascript -e 'tell application "网页工作台" to quit' >/dev/null 2>&1 || true
  rm -rf "$TARGET"
fi
cp -R "$SOURCE" "$TARGET"
xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
touch "$TARGET"

# 先退出旧实例，再以参数方式注册默认打开方式
"$TARGET/Contents/MacOS/WebWorkbench" --set-html-handler || true

# 备选：用 duti 设置（已安装时）
if command -v duti >/dev/null 2>&1; then
  duti -s local.web-workbench.v2 public.html all || true
  duti -s local.web-workbench.v2 public.xhtml all || true
fi

echo "已安装到 $TARGET，并设为 HTML 默认打开方式"
