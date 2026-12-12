#!/usr/bin/env bash
# 比べる道具: 送る経路を通る既存のテストを 2 つの版 (作り替えの前と後) で同じように流し、server が偽の bin (orca・herdr・rex・codex・汎用の相手の送るコマンド・pbcopy・osascript…)
# に渡した argv と標準入力を並べて diff する。記録は test/argv-log.ts (preload) が取る。テストの合否の行 (ok / FAIL) も並べて diff する。
# 実行: bash test/argv-compare.sh <前の版の dir> <後の版の dir> <出力 dir> [テスト名…]   (名前は test/<名前>.test.sh の <名前>。省くと下の SEND_TESTS)
# 出力: <出力 dir>/{a,b}/<名前>.argv (読むだけの呼び出しを除いて正規化した 1 行 1 回) と <名前>.result (ok / FAIL の行)、<出力 dir>/diff.txt。違いが 0 なら exit 0
# 記録は PATH の先頭に置いた bun の入口 (<出力 dir>/bin/bun) が BUN_OPTIONS=--preload=<path> を付けて渡す (python のテストは env を作り直し PATH だけ引き継ぐため。
# `--preload <path>` と空白で区切ると `bun run <file>` が引数を読み違えて server が起きない)。CI では流さない (名前が .test.sh でない)。版ごとに自分の test/ を使うので、テストの中身が 2 つの版で同じことが前提
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; BUN="$(command -v bun)"
[ $# -ge 3 ] || { echo "usage: $0 <before dir> <after dir> <out dir> [test…]" >&2; exit 2; }
A="$(cd "$1" && pwd)"; B="$(cd "$2" && pwd)"; mkdir -p "$3"; OUT="$(cd "$3" && pwd)"; shift 3
SEND_TESTS="akapen codex-chat codex-queue enter-confirm ext-deliver generic-peer herdr-codex-panes mainbot-slot named-gone new-close orca-bot orca-notice orca-notice-perm orca-worker rex-send side-tabs side-tabs-server stale-handle"
TESTS="${*:-$SEND_TESTS}"

# 読むだけの呼び出し (一覧・画面の読み取り・ps・クリップボードの中身を見る) は数がタイミングで揺れるので落とす。送る・打つ・作る・閉じる・切り替えるは残す
norm() { # $1 = 記録の dir、$2 = 版の dir
  python3 - "$1" "$2" <<'PY'
import json, os, re, sys
d, root = sys.argv[1], sys.argv[2]
READ = re.compile(r"^(terminal (list|read|show)|orchestration (worker-list|inbox|check)|worktree (list|ps)|bot (chats|list|connectors)|status"
                  r"|agent (list|get)|tab (list|get)|pane (list|get|read|process-info)|workspace (list|get)"
                  r"|app-server|thread (list|read|get)|list|screen|read|get|-e clipboard info)\b")
def is_read(argv): # 偽の bin の名前はテストごとに違う (herdr・no・fake-…) ので、名前でなく後ろの引数で見る
    if os.path.basename(argv[0]) in ("ps", "pbpaste"): return True
    rest = re.sub(r"^--autostart=false (--timeout=\S+ )?(-S \S+ )?", "", " ".join(argv[1:])) # rex の前置き
    return bool(READ.match(rest))
def clean(s):
    s = s.replace(root, "<ROOT>")
    s = re.sub(r"/(private/)?var/folders/[^ \"'|]*?/T/", "<T>/", s)
    s = re.sub(r"\btmp[.]?[A-Za-z0-9_]{6,}", "<tmp>", s)
    s = re.sub(r"(127\.0\.0\.1|localhost):\d+", r"\1:<port>", s)
    s = re.sub(r"\(\d\d:\d\d の返事へ\)", "(<hh:mm> の返事へ)", s) # 赤ペンの文の頭の時刻
    return s
for f in sorted(os.listdir(d), key=lambda n: float(n.split("_")[0])): # 起動の順 (1 つのテストで server を順に立てる時の並び)
    for line in open(os.path.join(d, f)):
        e = json.loads(line)
        argv = [os.path.basename(e["argv"][0])] + e["argv"][1:]
        line = clean(json.dumps(argv, ensure_ascii=False)) # 改行・制御文字は \n \r で書く
        if is_read(e["argv"]): continue
        extra = "".join(f" |{k}={clean(json.dumps(e[k], ensure_ascii=False))}" for k in ("stdin", "env") if k in e)
        print(line + extra)
PY
}

run() { # $1 = a|b、$2 = 版の dir
  mkdir -p "$OUT/$1"; : > "$OUT/$1/exit.txt"
  for t in $TESTS; do
    raw="$OUT/$1/$t.raw"; mkdir -p "$raw"
    mkdir -p "$OUT/bin"; printf '#!/bin/sh\nBUN_OPTIONS="--preload=%s" RMV_ARGV_LOG="%s" exec "%s" "$@"\n' "$HERE/argv-log.ts" "$raw" "$BUN" > "$OUT/bin/bun"; chmod +x "$OUT/bin/bun"
    env -i HOME="$HOME" PATH="$OUT/bin:$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 bash "$2/test/$t.test.sh" > "$OUT/$1/$t.log" 2>&1
    echo "$? $t" >> "$OUT/$1/exit.txt"
    norm "$raw" "$2" > "$OUT/$1/$t.argv"
    rg '^(ok|FAIL) ' "$OUT/$1/$t.log" | sed -E 's/[0-9]+(\.[0-9]+)? ?(ms|s|秒)\b/<n>\2/g' > "$OUT/$1/$t.result"
  done
}
run a "$A"; run b "$B"
: > "$OUT/diff.txt"
for t in $TESTS; do
  for k in argv result; do diff -u "$OUT/a/$t.$k" "$OUT/b/$t.$k" >> "$OUT/diff.txt"; done
done
diff "$OUT/a/exit.txt" "$OUT/b/exit.txt" >> "$OUT/diff.txt"
n=$(rg -c '^[-+][^-+]' "$OUT/diff.txt" || echo 0)
for t in $TESTS; do printf '%-20s 呼び出し %5s 行 / 合否 %4s 行\n' "$t" "$(wc -l < "$OUT/b/$t.argv" | tr -d ' ')" "$(wc -l < "$OUT/b/$t.result" | tr -d ' ')"; done
echo "違いの行: $n ($OUT/diff.txt)"
[ "$n" = 0 ]
