#!/usr/bin/env bash
# rmv の全画面を見本データで書き出し → tenaoshi で焼く → 記録ごとに手直しのページを開く。
# usage: tools/screens/open.sh [記録 (sp,pc,etc,full のカンマ区切り。省くと全部)]
# 画面はこの script のある repo (worktree) から作る。使い方と env は README.md。
# 出力の最後に記録ごとの ID / URL / VIEW。待ち受け (tenaoshi wait <id> --told) は呼んだ側が張る。
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
RMV_DIR="$(cd "$HERE/../.." && pwd)"
T="${TMPDIR:-/tmp}"; W="$(mktemp -d "${T%/}/rmv-screens.XXXXXX")"   # 書き出しと焼いた物の作業場 (記録には tenaoshi open が写す)
uv run --quiet --with playwright python "$HERE/screens.py" "$RMV_DIR" "$W/html" ${1:+"$1"} >&2
python3 - "$W/html/screens.json" > "$W/list.tsv" <<'PY'
import json, sys
for r in json.load(open(sys.argv[1])):
    if r["missed"] or r["errors"]: print("warn: 狙った状態になっていないかもしれない:", r["rec"], r["key"], r["missed"], r["errors"][:1], file=sys.stderr)
    print(r["rec"], r["key"], r["w"], r["h"], r["name"], sep="\t")
PY
if [ -z "${TENAOSHI:-}" ]; then
  echo "書き出した HTML: $W/html  手直しのページには tenaoshi が要る。TENAOSHI で tenaoshi.mjs の場所を渡す"
  exit 0
fi
if [ -z "${CHROME_BIN:-}" ]; then   # playwright が入れた headless shell (Dock に出ない)。無ければ tenaoshi の探索に任せる
  CHROME_BIN="$(ls -d "$HOME"/Library/Caches/ms-playwright/chromium_headless_shell-*/chrome-headless-shell-*/chrome-headless-shell 2>/dev/null | sort -V | tail -1 || true)"
  [ -n "$CHROME_BIN" ] && export CHROME_BIN
fi
tenaoshi() { node "$TENAOSHI" "$@"; }
while IFS=$'\t' read -r rec key w h name; do
  tenaoshi bake "$W/html/$rec/$key.html" "$W/baked/$rec/$key" --frame "$key" --width "$w" --screen-height "$h" --name "$name" >/dev/null 2>"$W/bake-$rec-$key.err" || { echo "FAIL bake $rec-$key" >&2; cat "$W/bake-$rec-$key.err" >&2; exit 1; }
done < "$W/list.tsv"
NEW=""; [ "${SCREENS_LOOK:-}" != old ] && NEW=1   # 新の見た目は別の記録に出す (今の見た目の記録を上書きしない)
title() { case "$1" in sp) echo "スマホ 1 列";; pc) echo "PC 広い";; etc) echo "スマホ 2 列と PC のほかの幅";; full) echo "返事の全文";; *) echo "$1";; esac; }
for rec in $(cut -f1 "$W/list.tsv" | awk '!s[$0]++'); do
  echo "== $rec"
  tenaoshi open "$W/baked/$rec"/? --title "rmv 全画面${NEW:+ (新)} · $(title "$rec")" --slug "rmv-screens${NEW:+-new}-$rec" --project rmv-screens --summary "直したい所に描いてください (画面は見本データです)" --no-browser 2>/dev/null | grep -E '^(ID|URL|VIEW) '
done
