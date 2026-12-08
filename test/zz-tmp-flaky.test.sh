#!/usr/bin/env bash
# 一時: 夜の流し直しの確かめ用 (merge 前に外す)。1 回目だけ落ちる
m="${RUNNER_TEMP:-/tmp}/zz-tmp-flaky.mark"
if [ -e "$m" ]; then echo "2 回目: 緑"; exit 0; fi
touch "$m"; echo "1 回目: わざと赤"; exit 1
