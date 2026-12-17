#!/usr/bin/env bash
# ＋ 新規の一覧でフォルダを押したら、/new (Claude の起動完了まで返らない) を待たずに一覧と列が閉じること (2026-11-11 user「すぐに閉じない」)。
# Ctrl+N で開いた時は、直前にマウスで何を押していても最初の行に枠が出ること (2026-12-11 user「必ず出るようにしたい」)。
# /worktrees と /new は playwright で差し替え、/new は応答を保留する。本物の herdr・state は触らない。
# 実行: bash rmv/test/new-close.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
mkdir -p "$TMP/state/history"
for n in 1 2; do # /x/rmv の返事 2 つ: rmv の行が『選択中』になり、ヘッダーの『◀ 前』が押せる
  echo "返事 $n" > "$TMP/state/history/20261211T10000$n-rmv.md"
  printf '{"cwd":"/x/rmv","session_id":"s-rmv","ts":"2026-12-11T10:00:0%s+09:00","name":"20261211T10000%s-rmv.md","prompt":"p"}\n' "$n" "$n" > "$TMP/state/history/20261211T10000$n-rmv.json"
done
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" <<'PY'
import sys, json
from playwright.sync_api import sync_playwright
base = sys.argv[1]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
held = []  # /new の応答を保留して、起動待ちの数秒を作る (sleep は playwright 自体を止めるので使わない)
def slow_new(route): held.append(route)
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    pg.route("**/worktrees", lambda r: r.fulfill(status=200, body=json.dumps(["/x/rmv", "/x/usher"]), content_type="application/json"))
    pg.route("**/new", slow_new)
    pg.goto(base + "/?look=old")
    pg.evaluate("document.body.classList.add('proj-closed')")
    box = pg.locator("#newbtn").bounding_box()
    pg.mouse.move(box["x"] + 5, box["y"] + 5); pg.mouse.click(box["x"] + 5, box["y"] + 5)
    pg.wait_for_selector("#newpop:not([hidden]) [data-cwd]")
    pg.locator("#newpop [data-cwd]").first.click(no_wait_after=True)
    pg.wait_for_timeout(300)
    check("押して 0.3 秒で一覧が閉じる", pg.evaluate("document.getElementById('newpop').hidden"), "open")
    check("押して 0.3 秒で列も畳む", pg.evaluate("!document.body.classList.contains('new-open')"), "new-open")
    check("起動中を出す", "起動中" in pg.evaluate("document.getElementById('cmsg').textContent"), pg.evaluate("document.getElementById('cmsg').textContent"))
    while not held: pg.wait_for_timeout(50)
    held[0].fulfill(status=200, body='{"handle":"w1:p9","mode":"herdr"}', content_type="application/json")
    pg.wait_for_timeout(300)
    check("成功したら表示を消す", pg.evaluate("document.getElementById('cmsg').textContent") == "", pg.evaluate("document.getElementById('cmsg').textContent"))
    pg.close()

    # Ctrl+N の枠。色と太さはブラウザと OS で違うので値を決め打ちせず、ページを開いた直後の Ctrl+N (例 2) の枠と比べる
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    order, posted = ["/x/usher", "/x/rmv"], []
    pg.route("**/worktrees", lambda r: r.fulfill(status=200, headers={"x-rmv-fixed": "2"}, body=json.dumps(order), content_type="application/json"))
    def new(route): posted.append(route.request.post_data_json["cwd"]); route.fulfill(status=200, body="{}", content_type="application/json")
    pg.route("**/new", new)
    def load():
        pg.goto(base + "/?look=old")
        pg.wait_for_selector("#prev:not([disabled])")
        pg.evaluate("Object.defineProperty(Object.assign(document.getElementById('ctext'), { disabled: false }), 'disabled', { set() {} })") # 送り先の端末が無いと欄を押せない。定期の描き直しで無効に戻るのも止める
    def rings(): # 枠のある行 [何行目か, 枠の計算値]
        return pg.evaluate("""[...document.querySelectorAll('#newpop .it')].flatMap((b, i) => {
          const s = getComputedStyle(b); return s.outlineStyle === 'none' ? [] : [[i, [s.outlineStyle, s.outlineWidth, s.outlineColor, s.outlineOffset].join(' ')]]; })""")
    def ctrl_n():
        pg.keyboard.press("Control+n")
        pg.wait_for_function("document.activeElement === document.querySelector('#newpop:not([hidden]) .it')")
        return rings()
    def after_click(sel): load(); pg.click(sel); return ctrl_n()
    closed = lambda: pg.evaluate("document.getElementById('newpop').hidden")
    load()
    first = ctrl_n()
    check(f"例2 ページを開いた直後の Ctrl+N: 最初の行に枠 {first}", len(first) == 1 and first[0][0] == 0, first)
    ring = first[0][1] if first else "枠なし"
    load(); pg.mouse.click(*[pg.locator("#reply").bounding_box()[k] + 5 for k in ("x", "y")])
    got = ctrl_n(); check("例2 本文をクリック → Ctrl+N: 同じ枠", got == [[0, ring]], got)
    for name, sel in (("パネル入力欄", "#ctext"), ("☰", "#ptoggle"), ("ヘッダーの『◀ 前』", "#prev")):
        got = after_click(sel); check(f"例1 {name}をクリック → Ctrl+N: 最初の行に例2 と同じ枠", got == [[0, ring]], got)
        pg.keyboard.press("ArrowDown")
        got = rings(); check(f"例3 {name} → Ctrl+N → ↓: 枠は次の行だけ", got == [[1, ring]], got)
        pg.keyboard.press("Escape"); check("例3 Esc で閉じる", closed(), "open")
        after_click(sel); pg.keyboard.press("Control+n"); check("例3 Ctrl+N で閉じる", closed(), "open")
        after_click(sel); pg.keyboard.press("ArrowDown")
        with pg.expect_response("**/new"): pg.keyboard.press("Enter")
        check("例3 ↓ → Enter で 2 行目のフォルダを起動", posted == ["/x/rmv"], posted); posted.clear()
    order.reverse()
    got = after_click("#ctext"); cur = pg.evaluate("document.querySelector('#newpop .it').classList.contains('cur')")
    check("例4 最初の行が『選択中』でも同じ枠", cur and got == [[0, ring]], [cur, got])
    pg.keyboard.press("Escape"); pg.click("#newbtn"); pg.wait_for_selector("#newpop:not([hidden]) .it")
    got = rings(); check("例5 ＋をクリックして開くと、どの行にも枠なし", got == [], got)
    pg.keyboard.press("ArrowDown")
    got = rings(); check("例5 ＋で開いた後の ↓: 最初の行に同じ枠", got == [[0, ring]], got)
    b.close()
print("PASS" if fail == 0 else f"{fail} FAIL")
sys.exit(1 if fail else 0)
PY
