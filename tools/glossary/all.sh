#!/bin/sh
# 絵を全部撮り直す。状態が混ざらないように 1 枚ごとに server を立て直す
cd "$(dirname "$0")" && for n in ${@:-pc-1 pc-2 pc-3 pc-4 pc-5 pc-6 pc-7 pc-8 pc-9 pc-10 pc-11 pc-12 pc-13 pc-14 pc-15 pc-16 pc-17 pc-18 pc-19 sp-1 sp-2 sp-3 sp-4 sp-5 sp-6 sp-7 sp-8 sp-9 sp-10 sp-11 sp-12 sp-13 float-1 cut-1}; do uv run -q --with playwright --with pillow --with numpy python shoot.py $n 2>&1 | tail -3; done
