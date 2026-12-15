#!/usr/bin/env bash
# UI 刷新 5a・5a-2。隔離した rmv で、新しい見た目の広い PC の外枠とサイドバーを検査する。
# 実行: bash test/look-frame.test.sh
# 対象の木と例を絞る: RMV_DIR=<木> LOOK_FRAME_EXAMPLE=2 bash test/look-frame.test.sh
# 5a-2 の例 1〜6 は LOOK_FRAME_EXAMPLE=14〜19。
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
RMV_DIR="${RMV_DIR:-$(cd "$HERE/.." && pwd)}"
PYTHONDONTWRITEBYTECODE=1 uv run --quiet --with playwright python "$HERE/look-frame-check.py" "$RMV_DIR"
