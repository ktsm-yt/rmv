#!/usr/bin/env bash
# 隔離した rmv で、新しい見た目の PC の外枠とサイドバーを検査する。
# 実行: bash test/look-frame.test.sh
# 対象の木と例を絞る: RMV_DIR=<木> LOOK_FRAME_EXAMPLE=2 bash test/look-frame.test.sh
# 5a-2 の例 1〜6 は LOOK_FRAME_EXAMPLE=14〜19。
# 5b の例 1〜5 は LOOK_FRAME_EXAMPLE=26〜30。
# LOOK_FRAME_COMPARE_DIR に origin/main の写しを渡すと行メモとまとめ送信枠の置き場を比較する。
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
RMV_DIR="${RMV_DIR:-$(cd "$HERE/.." && pwd)}"
PYTHONDONTWRITEBYTECODE=1 uv run --quiet --with playwright python "$HERE/look-frame-check.py" "$RMV_DIR"
