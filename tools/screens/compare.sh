#!/usr/bin/env bash
# 2 つの木の全画面の書き出しを比べる (UI 刷新の各ステップの証拠。常設の試験ではない)。
#   ① = 引数の木 (前の main を git archive した物など)・② = この script のある repo (worktree)。どちらもこの script の隣の screens.py で書き出す
#   対照: ① を 2 回書き出して差 0 (比べ方が揺れない事)。揺れたらそこで止まる
#   ① の新と② の標準・新、① と② の旧の各 20 画面で、絵・矩形・HTML を比べる。
#   送信先リスト・稼働リストの innerHTML も、新と旧でそれぞれ比べる。
#   どの書き出しにも許可待ちの行 (term_b) がある事を見る (server の時計で 30 分過ぎると消える。無い組は差 0 でも無効)
# usage: tools/screens/compare.sh <① の木> [出力 dir]   (要る物は open.sh と同じ。SCREENS_NOW を渡さなければ今の時刻に固める)
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
NEW="$(cd "$HERE/../.." && pwd)"
OLD="$(cd "${1:?usage: compare.sh <① の木> [出力 dir]}" && pwd)"
OUT="${2:-$(mktemp -d "${TMPDIR:-/tmp}/rmv-compare.XXXXXX")}"; mkdir -p "$OUT"
NOW="${SCREENS_NOW:-$(python3 -c 'import datetime as d; print(d.datetime.now().astimezone().isoformat(timespec="seconds"))')}"
echo "① $OLD"; echo "② $NEW"; echo "時刻 $NOW"; echo "出力 $OUT"
shot() {  # shot <木> <名前> <look>
  SCREENS_NOW="$NOW" SCREENS_LOOK="$3" uv run --quiet --with playwright python "$HERE/screens.py" "$1" "$OUT/$2" >"$OUT/$2.log" 2>&1 || { echo "FAIL 書き出し $2"; tail -5 "$OUT/$2.log"; exit 1; }
}
cmp() { uv run --quiet --with pillow python "$HERE/compare.py" "$@"; }
shot "$OLD" old-new new; shot "$OLD" control new
cmp same "$OUT/old-new" "$OUT/control" "対照: ① と ① (?look=new)" || { echo "対照が揺れた。比べ方を直すまで止まる"; exit 1; }
F=0
shot "$NEW" default ""; cmp same "$OUT/old-new" "$OUT/default" "① の新と ② の標準" || F=1
shot "$NEW" new-new new; cmp same "$OUT/default" "$OUT/new-new" "② の標準と ?look=new" || F=1
shot "$OLD" old-old old; shot "$NEW" new-old old; cmp same "$OUT/old-old" "$OUT/new-old" "旧: ① と ② (?look=old)" || F=1
SCREENS_NOW="$NOW" uv run --quiet --with playwright python "$HERE/compare.py" html "$OLD" "$NEW" "$OUT/html" || F=1
[ "$F" = 0 ] && echo "PASS" || { echo "FAIL"; exit 1; }
