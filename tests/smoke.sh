#!/bin/bash
# 只做只读 smoke test；不会修改显示设置。
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -x ./displayctl ]] || ./build.sh >/dev/null

./displayctl --help | grep -q "displayctl"
./displayctl list >/dev/null

if ./displayctl ui </dev/null >/dev/null 2>&1; then
  echo "smoke: ui should refuse a non-tty stdin"
  exit 1
fi

if ./displayctl modes --all >/dev/null 2>&1; then
  ./displayctl color-mode current >/dev/null 2>&1 || true
  ./displayctl color-mode modes >/dev/null 2>&1 || true
  echo "smoke: ok"
else
  echo "smoke: no external display (list-only check passed)"
fi
