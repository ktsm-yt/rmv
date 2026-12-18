#!/usr/bin/env bash
# 右下の画像ギャラリー: 送り先を替えるたびに返事を取り直して図を描き直すと Float が止まった (item 298)。
# 2 回目に開いた会話は図を描かず返事も取り直さない / 新しい返事が来たらその 1 本だけ取る / 続けて押して通り過ぎた会話の図は描かない
# 画像ギャラリーの画像は縮小版 (thumb=1) を頼み、押して開く全画面は原寸 (item 299)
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
# 会話 a の transcript に画像 1 件 (/media が拾う。CDN の mermaid が届かない時もこれが画像ギャラリーに出る)
mkdir -p "$TMP/projects/p"
python3 -c 'import base64,sys; open(sys.argv[1],"wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))' "$TMP/img.png"
printf '{"timestamp":"2026-12-07T01:00:30Z","text":"%s"}\n' "$TMP/img.png" > "$TMP/projects/p/pa-sid.jsonl"
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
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
    mm = lambda: pg.evaluate("document.querySelectorAll('#cmedia button.mm').length")
    html = lambda: pg.evaluate("cmedia.innerHTML")
    def settle(s, k):  # 送り先が s になり、一覧の図が k 枚になるまで待ち、遅れて描く分も待つ
        pg.wait_for_function("([s, k]) => chatTo()?.session === s && document.querySelectorAll('#cmedia button.mm').length === k", arg=[S[s], k], timeout=15000)
        pg.wait_for_timeout(600)
    pick = lambda s, k: (pg.evaluate("(s) => pickChip(s)", S[s]), settle(s, k))
    # /history/ の数には、切り替えるたびに表示する返事の本文 1 本 (一覧とは別) が入る
    pick("a", 2); a1 = n(); h1 = html()
    check("1 回目の会話 a: 図 2 枚を描き返事 2 本を取る (+表示 1 本)、画像も並ぶ", a1 == [2, 3] and pg.evaluate("cmedia.querySelectorAll('img').length") == 1, [a1, mm()])
    pick("b", 1); pick("a", 2); a2 = n()
    check("2 回目の会話 a: 図を描かず返事も取り直さない (b の 1 枚・1 本と表示 2 本だけ増える)", a2 == [3, 6], a2)
    check("2 回目の会話 a: 一覧の中身は 1 回目と同じ", html() == h1, html()[:200])
    open(f"{h}/20261207T100500000-aaaaaaaa.json", "w").write('{"cwd": "/x/demo", "ts": "2026-12-07T10:05:00+09:00", "session_id": "pa-sid", "herdr_pane": "wS:pa"}')
    open(f"{h}/20261207T100500000-aaaaaaaa.md", "w").write("返事\n\n```mermaid\nflowchart LR\n  E1 --> E2\n```\n")
    settle("a", 3); a3 = n()
    check("会話 a に新しい返事: その 1 本だけ取り (+表示 1 本)、増えた図 1 枚だけ描く", a3 == [4, 8], a3)
    pg.evaluate("async ([d, a]) => { pickChip(d); await new Promise((r) => setTimeout(r, 30)); await pickChip(a); }", [S["d"], S["a"]]); settle("a", 3)
    a4 = n()
    check("d を通り過ぎて a に戻る: d の図は描かない", a4[0] == 4, a4)
    # CDN の mermaid が届かない: 図は無し、画像の一覧は出る
    pg2 = b.new_page(viewport={"width": 1200, "height": 700})
    pg2.route("**/mermaid*", lambda r: r.abort())
    pg2.goto(base)
    pg2.wait_for_function("all.length === 6", timeout=20000)
    pg2.evaluate("(s) => pickChip(s)", S["a"])
    try: pg2.wait_for_function("cmedia.querySelectorAll('img').length === 1", timeout=8000); ok = True
    except Exception: ok = False
    check("mermaid が届かない時も、図のある会話の画像の一覧は出る", ok, pg2.evaluate("cmedia.innerHTML")[:200])
    # 一覧の画像は縮小版 (thumb=1)、押して開く全画面は原寸 (item 299)
    src = pg2.evaluate("cmedia.querySelector('img')?.getAttribute('src') ?? ''")
    pg2.click("#phead [data-view=images]")
    pg2.click("#cmedia button.mt")
    try: pg2.wait_for_selector("#mmzoom svg image", timeout=5000); zsrc = pg2.evaluate("document.querySelector('#mmzoom svg image').getAttribute('href')")
    except Exception: zsrc = None
    check("一覧の画像は縮小版を頼み、全画面は同じパスの原寸を開く", src.endswith("&thumb=1") and (zsrc or "").endswith(src.removesuffix("&thumb=1")) and "thumb" not in zsrc, [src, zsrc])
    b.close()
print("PASS" if fail == 0 else f"{fail} FAIL")
sys.exit(1 if fail else 0)
PY
