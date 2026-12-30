#!/bin/bash
# 命令行控制脚本：查询状态、打开页面、停止或启动服务
# 用法：bash Scripts/webworkbench.sh [status|home|files|open 路径|scan]
set -euo pipefail

PORT="${WEBWORKBENCH_PORT:-8765}"
BASE="http://127.0.0.1:$PORT"

case "${1:-status}" in
  status)
    curl -s "$BASE/__api/status"
    echo
    ;;
  home)
    open "$BASE/"
    ;;
  files)
    open "$BASE/files"
    ;;
  scan)
    curl -s "$BASE/__three/status"
    echo
    ;;
  open)
    shift
    RAW="${1:?缺少路径}"
    ENCODED=$(python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$RAW")
    open "$BASE/~/$ENCODED"
    ;;
  *)
    echo "用法：$0 [status|home|files|open 路径|scan]"
    exit 1
    ;;
esac
