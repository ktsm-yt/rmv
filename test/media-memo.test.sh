#!/usr/bin/env bash
# 右下の図と画像の一覧: 送り先を替えるたびに返事を取り直して図を描き直すと Float が止まった (item 298)。
# 2 回目に開いた会話は図を描かず返事も取り直さない / 新しい返事が来たらその 1 本だけ取る / 続けて押して通り過ぎた会話の図は描かない
# 実行: bash rmv/test/media-memo.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
H="$TMP/state/history"; mkdir -p "$H"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
# name, pane, 本文の図の文字 ("" = 図なし)。pane ごとに別の会話になる
put() { python3 - "$H" "$@" <<'PY'
import json, sys
h, name, pane, label = sys.argv[1:5]
ts = f"{name[:4]}-{name[4:6]}-{name[6:8]}T{name[9:11]}:{name[11:13]}:{name[13:15]}+09:00"
json.dump({"cwd": "/x/demo", "ts": ts, "session_id": pane + "-sid", "herdr_pane": "wS:" + pane}, open(f"{h}/{name}.json", "w"))
open(f"{h}/{name}.md", "w").write("返事\n\n" + (f"```mermaid\nflowchart LR\n  {label}1 --> {label}2\n```\n" if label else ""))
PY
}
put 20261207T100000000-aaaaaaaa pa A
put 20261207T100100000-aaaaaaaa pa B
put 20261207T100200000-bbbbbbbb pb C
put 20261207T100300000-dddddddd pd D
put 20261207T100400000-cccccccc pc ""
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$H" <<'PY'
import sys
from playwright.sync_api import sync_playwright
base, h = sys.argv[1:3]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
COUNT = "() => { window.__mr = 0; window.__fx = 0; const r = mermaid.render; mermaid.render = function (...a) { window.__mr++; return r.apply(this, a); }; const f = window.fetch; window.fetch = function (u, ...a) { if (String(u).startsWith('/history/')) window.__fx++; return f.call(this, u, ...a); }; }"
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    pg.goto(base)
    pg.wait_for_function("typeof mermaid !== 'undefined' && all.length === 5", timeout=20000)
    S = pg.evaluate("Object.fromEntries(all.map((e) => [e.name.slice(19, 20), e.session]))")  # a / b / c / d → 会話
    pg.wait_for_timeout(1500); pg.evaluate(COUNT)  # 開いた直後の会話 (c) の分を数えない
    n = lambda: pg.evaluate("[window.__mr, window.__fx]")
    pick = lambda s, wait=1500: (pg.evaluate("(s) => pickChip(s)", S[s]), pg.wait_for_timeout(wait))
    mm = lambda: pg.evaluate("document.querySelectorAll('#cmedia button.mm').length")
    # /history/ の数には、切り替えるたびに表示する返事の本文 1 本 (一覧とは別) が入る
    pick("a"); a1 = n()
    check("1 回目の会話 a: 図 2 枚を描き返事 2 本を取る (+表示 1 本)", a1 == [2, 3] and mm() == 2, [a1, mm()])
    pick("b"); pick("a"); a2 = n()
    check("2 回目の会話 a: 図を描かず返事も取り直さない (b の 1 枚・1 本と表示 2 本だけ増える)", a2 == [3, 6] and mm() == 2, [a2, mm()])
    open(f"{h}/20261207T100500000-aaaaaaaa.json", "w").write('{"cwd": "/x/demo", "ts": "2026-12-07T10:05:00+09:00", "session_id": "pa-sid", "herdr_pane": "wS:pa"}')
    open(f"{h}/20261207T100500000-aaaaaaaa.md", "w").write("返事\n\n```mermaid\nflowchart LR\n  E1 --> E2\n```\n")
    pg.wait_for_function("document.querySelectorAll('#cmedia button.mm').length === 3", timeout=8000)
    a3 = n()
    check("会話 a に新しい返事: その 1 本だけ取り (+表示 1 本)、増えた図 1 枚だけ描く", a3 == [4, 8], a3)
    pg.evaluate("(s) => pickChip(s)", S["d"]); pg.wait_for_timeout(60); pick("a")
    a4 = n()
    check("d を通り過ぎて a に戻る: d の図は描かない", a4[0] == 4 and mm() == 3, [a4, mm()])
    b.close()
print("PASS" if fail == 0 else f"{fail} FAIL")
sys.exit(1 if fail else 0)
PY
