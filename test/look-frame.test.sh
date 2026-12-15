#!/usr/bin/env bash
# UI 刷新 5a。隔離した rmv を操作し、新しい見た目の広い PC の外枠を検査する。
# 実行: bash test/look-frame.test.sh
# 対象の木と例を絞る: RMV_DIR=<木> LOOK_FRAME_EXAMPLE=2 bash test/look-frame.test.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
RMV_DIR="${RMV_DIR:-$(cd "$HERE/.." && pwd)}"
PYTHONDONTWRITEBYTECODE=1 uv run --quiet --with playwright python "$HERE/look-frame-check.py" "$RMV_DIR"
