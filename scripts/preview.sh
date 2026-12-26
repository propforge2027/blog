#!/usr/bin/env bash
# 本地预览：hugo server + public 变化时自动重跑字体子集
set -euo pipefail
cd "$(dirname "$0")/.."
PORT="${1:-8789}"
STAMP=/tmp/zhuque-subset.stamp

lsof -ti:"$PORT" | xargs kill -9 2>/dev/null || true
hugo server --port "$PORT" --baseURL "http://localhost:$PORT/" --bind 127.0.0.1 --disableFastRender --quiet &
HUGO_PID=$!
trap 'kill "$HUGO_PID" 2>/dev/null || true' EXIT

for _ in $(seq 1 40); do
  [ -f public/index.html ] && break
  sleep 0.5
done

run_subset() {
  python3 scripts/subset-fonts.py public
  touch "$STAMP"
}

run_subset
while kill -0 "$HUGO_PID" 2>/dev/null; do
  sleep 1
  if [ -n "$(find public -name '*.html' -newer "$STAMP" -print -quit 2>/dev/null)" ]; then
    run_subset
  fi
done
