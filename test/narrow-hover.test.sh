#!/usr/bin/env bash
# PC のサイドバーはマウスを重ねても開かず、会話を押して開閉する。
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
with sync_playwright() as p:
    b = p.chromium.launch()
    for width in (400, 699, 700, 899, 900, 1280):
        pg = b.new_page(viewport={"width":width,"height":700})
        pg.goto(base)
        pg.wait_for_function("document.querySelector('main')?.innerText.includes('HOVER 行 40')", timeout=10000)
        tab, tree = pg.locator("#phead [data-view=main]"), pg.locator("#plist")
        tab.hover()
        pg.wait_for_timeout(350)
        check(f"{width}: 会話にマウスを重ねても閉じたまま", tree.is_hidden())
        tab.click()
        tree.wait_for()
        pg.mouse.move(140, 450)
        check(f"{width}: 外へ動かしても開いたまま", tree.is_visible())
        if shots: pg.screenshot(path=f"{shots}/click-{width}.png")
        tab.focus()
        pg.keyboard.press("Enter")
        check(f"{width}: キーボードで畳める", tree.is_hidden())
        pg.close()
    b.close()
sys.exit(1 if fail else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
