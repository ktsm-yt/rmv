#!/usr/bin/env bash
# 狭い幅 (サイドパネル) と幅の広いパネル (Zen のサイドバー) では右端の畳んだサイドバーを横切ってもサイドバーが開かず、上のハンバーガーメニュー ＋ に乗った時だけ開くことの再現テスト (2026-10-25 user)。
# 広い幅も同じ (2026-11-10 右端に移した時に揃えた)。本物の state は触らない (RMV_STATE_DIR を一時領域へ)。
# 実行: bash rmv/test/narrow-hover.test.sh   (bun / uv / playwright の chromium が要る)
#   RMV_DIR=<dir> で index.html の置き場を差し替えられる (旧 index.html に当てると FAIL = negative control)
#   SHOTS=<dir> で狭い幅の開く前・開いた後の画面を保存する
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
md="$STATE/history/20261025T120000000-aaaaaaaa.md"
{ echo "# HOVER"; for i in $(seq 1 40); do echo "HOVER 行 $i"; echo; done; } > "$md"
printf '{"cwd":"/Users/i/Dev/rmv","session_id":"test-a","ts":"2026-10-25T12:00:00+09:00","name":"20261025T120000000-aaaaaaaa.md","terminal":"term_a"}\n' > "${md%.md}.json"
cp "$md" "$STATE/latest.html"; cp "${md%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" <<'PY'
import sys
from playwright.sync_api import sync_playwright
base, shots = sys.argv[1], sys.argv[2]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
W = "document.getElementById('proj').getBoundingClientRect().width"
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 400, "height": 700})
    pg.goto(base + "/?look=old")
    pg.wait_for_function("document.querySelector('main')?.innerText.includes('HOVER 行 40')", timeout=10000)
    pg.mouse.move(200, 400); pg.mouse.move(390, 400); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("狭い幅: 帯の真ん中を通っても開かない", w < 60, w)
    if shots: pg.screenshot(path=f"{shots}/narrow-hover-1-strip.png")
    box = pg.locator("#ptoggle").bounding_box()
    pg.mouse.move(box["x"] + 5, box["y"] + 5); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("狭い幅: ☰ に乗ると開く", w > 200, w)
    pg.mouse.move(300, 400); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("狭い幅: 開いた一覧の上を下へ動かしても開いたまま", w > 200, w)
    if shots: pg.screenshot(path=f"{shots}/narrow-hover-2-open.png")
    pg.mouse.move(50, 400); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("狭い幅: 一覧から返事へ出ると閉じる", w < 60, w)
    pg.close()
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    pg.goto(base + "/?look=old")
    pg.evaluate("document.body.classList.add('proj-closed')")
    pg.mouse.move(600, 400); pg.mouse.move(1190, 400); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("広い幅: 帯の真ん中を通っても開かない", w < 60, w)
    box = pg.locator("#ptoggle").bounding_box()
    pg.mouse.move(box["x"] + 5, box["y"] + 5); pg.wait_for_timeout(100)
    w = pg.evaluate(W)
    check("広い幅: ☰ に乗ると開く", w > 200, w)
    r = pg.evaluate("document.getElementById('proj').getBoundingClientRect().right")
    check("広い幅: 列は右端にあり、重ねて開く", r >= 1199 and pg.evaluate("getComputedStyle(document.getElementById('proj')).position") == "fixed", r)
    pg.goto(base + "/?look=old"); pg.evaluate("localStorage.clear()"); pg.reload(); pg.wait_for_timeout(200)
    check("広い幅: 既定は畳んだ細帯", pg.evaluate(W) < 60, pg.evaluate(W))
    order = pg.evaluate("['main','#chat','#proj'].map(q => Math.round(document.querySelector(q).getBoundingClientRect().left))")
    check("広い幅: 左から 返事 | 送信欄 | 列 の順で 1 行", order[0] < order[1] < order[2] and pg.evaluate("document.querySelector('main').getBoundingClientRect().top") < 5, order)
    pg.locator("#pside").click(); pg.mouse.move(600, 400); pg.wait_for_timeout(100)
    order = pg.evaluate("['#proj','main','#chat'].map(q => Math.round(document.querySelector(q).getBoundingClientRect().left))")
    check("⇆ で左へ: 左から 列 | 返事 | 送信欄 の順で 1 行", order[0] < order[1] < order[2] and pg.evaluate("document.querySelector('main').getBoundingClientRect().top") < 5, order)
    pg.reload(); pg.wait_for_timeout(200); pg.mouse.move(600, 400); box = pg.locator("#ptoggle").bounding_box(); pg.mouse.move(box["x"] + 5, box["y"] + 5); pg.wait_for_timeout(100)
    w = pg.evaluate(W); l = pg.evaluate("document.getElementById('proj').getBoundingClientRect().left")
    check("左に置いた選択は読み直しても残り、左端の ☰ で重ねて開く", w > 200 and l == 0, (w, l))
    pg.close()
    # Zen のサイドバー: 700px を超える幅の iframe の中でも、帯を通るだけでは開かない (2026-10-30 user)
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    pg.set_content(f'<body style="margin:0"><iframe src="{base}/?look=old" style="border:0;width:900px;height:700px;display:block"></iframe>')
    fr = pg.frames[1]
    fr.wait_for_function("document.querySelector('main')?.innerText.includes('HOVER 行 40')", timeout=10000)
    fr.evaluate("document.body.classList.add('proj-closed')")
    pg.mouse.move(600, 400); pg.mouse.move(890, 400); pg.wait_for_timeout(100)
    w = fr.evaluate(W)
    check("パネル内の広い幅: 帯の真ん中を通っても開かない", w < 60, w)
    box = fr.locator("#ptoggle").bounding_box()
    pg.mouse.move(box["x"] + 5, box["y"] + 5); pg.wait_for_timeout(100)
    w = fr.evaluate(W)
    check("パネル内の広い幅: ☰ に乗ると開く", w > 200, w)
    pg.close()
    # Ctrl + で拡大した時は拡大後の幅で並びを決める。950px の 150% は 633px 相当なので 3 列にしない (2026-10-31 user、Zen のサイドバー)
    pg = b.new_page(viewport={"width": 950, "height": 700})
    pg.goto(base + "/?look=old")
    pg.evaluate("localStorage.setItem('rmx.zoom', '1.5')")
    pg.reload()
    pg.wait_for_function("document.querySelector('main')?.innerText.includes('HOVER 行 40')", timeout=10000)
    cols = pg.evaluate("getComputedStyle(document.body).gridTemplateColumns.split(' ').length")
    check("150% 拡大の 950px: 3 列にしない", cols < 3, cols)
    narrow = pg.evaluate("document.documentElement.classList.contains('narrow')")
    check("150% 拡大の 950px: 狭い幅の並びになる", narrow, narrow)
    # html の zoom は 100dvh にも掛かる。割り戻さないと本文が枠より高くなり、外側にもスクロールが出て返事欄が上に残らない (2026-10-31 user、Zen)
    over = pg.evaluate("document.scrollingElement.scrollHeight - innerHeight")
    check("150% 拡大: ページ全体はスクロールしない (本文の中だけ)", over <= 1, over)
    pg.keyboard.press("Control+0"); pg.wait_for_timeout(100)
    cols = pg.evaluate("getComputedStyle(document.body).gridTemplateColumns.split(' ').length")
    check("拡大を戻すと 950px は 3 列に戻る", cols == 3, cols)
    b.close()
print(f"scanned 17 checks, {fail} failed")
sys.exit(1 if fail else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
