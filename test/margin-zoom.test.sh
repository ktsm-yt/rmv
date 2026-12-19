#!/usr/bin/env bash
# rmv 自前の拡大率 (Ctrl + / -、localStorage rmx.zoom → html の zoom) が 1 以外の時、右余白の行メモが対応する行の高さに来ることの再現テスト。
# 2026-11-15 user「X軸がずれるんだよなぁ」: zoom 0.9 で行メモが行より上、1.2 で下にずれた。行メモ位置 ≒ 行位置 × zoom
# (見た目の px で測った値を、拡大前の px として描く style.top に入れていた)。スクロールした状態でも見る。
# 実行: bash rmv/test/margin-zoom.test.sh   (bun / uv / playwright の chromium が要る。ENG=webkit で RMV Float と同じ WebKit)
#   旧版で FAIL を見る: mkdir -p /tmp/old && cp *.ts /tmp/old && git show <直す前の commit>:index.html > /tmp/old/index.html && RMV_DIR=/tmp/old bash test/margin-zoom.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
stem=20261115T120000000-aaaaaaaa
# 画面より長い返事。行メモは隣り合う 2 行 (決めること-ⅰ ⅱ) と、少し離れた段落に付ける。新では長い行メモが段落 44 まで届くので、48 で位置を測る
{ for i in $(seq 1 40); do printf '%s\\. 段落 %s の本文。\n\n' "$i" "$i"; done
  printf '**決めること**\nⅰ 一つ目の問い\nⅱ 二つ目の問い\n\n'
  for i in $(seq 41 60); do printf '%s\\. 段落 %s の本文。\n\n' "$i" "$i"; done; } > "$STATE/history/$stem.md"
printf '{"cwd":"/Users/i/Dev/rmv","session_id":"test-a","ts":"2026-11-15T12:00:00+09:00","name":"%s.md","terminal":"term_a"}\n' "$stem" > "$STATE/history/$stem.json"
cp "$STATE/history/$stem.md" "$STATE/latest.html"; cp "$STATE/history/$stem.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" <<'EOF'
import os, sys
from playwright.sync_api import sync_playwright
base, shots = sys.argv[1], sys.argv[2]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
ROWS = """[...document.querySelectorAll('#margin .pin')].map(n => { const a = document.querySelector(`#reply [data-pin="${n.dataset.k}"]`); return [Math.round(a.getBoundingClientRect().top), Math.round(n.getBoundingClientRect().top)] })"""
with sync_playwright() as p:
    b = getattr(p, os.environ.get("ENG", "chromium")).launch()
    for z in ("0.9","1.2"):
        anchor = "48"
        pg = b.new_page(viewport={"width": 1700, "height": 700}, color_scheme="dark")
        pg.add_init_script(f"localStorage.setItem('rmx.zoom', '{z}')")
        pg.goto(base + "/")
        pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 60')", timeout=10000)
        check(f"zoom {z}: 拡大率が html に掛かっている", pg.evaluate("document.documentElement.style.zoom") == z, pg.evaluate("document.documentElement.style.zoom"))
        pg.evaluate("document.querySelector('main').scrollTop = 900")  # 決めることが画面に入る所までスクロールしてから付ける
        pg.wait_for_timeout(200)
        check(f"zoom {z}: 本文をスクロールした状態 (scrollTop > 0)", pg.evaluate("document.querySelector('main').scrollTop") > 0)
        for k in ["決めること-ⅰ", "決めること-ⅱ", anchor]:
            pg.locator(f'#reply [data-anchor="{k}"]').click(); pg.wait_for_timeout(150)
        pg.wait_for_timeout(300)
        rows = pg.evaluate(ROWS)
        check(f"zoom {z}: カード 3 枚が右余白に出る", len(rows) == 3, rows)
        check(f"zoom {z}: 1 枚目のカードが行と同じ高さ (±2px)", len(rows) > 0 and abs(rows[0][0] - rows[0][1]) <= 2, rows)
        check(f"zoom {z}: 3 枚目 (離れた段落 {anchor}) のカードが行と同じ高さ (±2px)", len(rows) > 2 and abs(rows[2][0] - rows[2][1]) <= 2, rows)
        # 1 枚目を数行にして 2 枚目を下に積ませる。積む間隔は拡大前の 4px (見た目は 4 × zoom)。カードの高さの単位を取り違えると重なるか離れすぎる
        pg.locator("#margin .pin textarea").first.fill("長いひとこと。" * 12); pg.wait_for_timeout(400)
        gap = pg.evaluate("(() => { const c = [...document.querySelectorAll('#margin .pin')]; return c[1].getBoundingClientRect().top - c[0].getBoundingClientRect().bottom; })()")
        check(f"zoom {z}: 積んだ 2 枚目が 1 枚目の下に 4px (× zoom) 空けて並ぶ", abs(gap - 4 * float(z)) <= 1.5, round(gap, 1))
        rest = pg.evaluate("(() => { const m = document.getElementById('margin').getBoundingClientRect(), c = [...document.querySelectorAll('#margin .pin')].pop().getBoundingClientRect(); return m.bottom - c.bottom; })()")
        check(f"zoom {z}: 余白の下端が最後のカードの 32px (× zoom) 下", abs(rest - 32 * float(z)) <= 1.5, round(rest, 1))
        pg.evaluate("document.querySelector('main').scrollTop -= 200"); pg.wait_for_timeout(200)
        rows = pg.evaluate(ROWS)
        check(f"zoom {z}: スクロールし直してもカードが行と同じ高さ (±2px)", all(abs(a - c) <= 2 for a, c in [rows[0], rows[2]]), rows)
        if shots:
            pg.evaluate("document.querySelector('#reply [data-anchor=\"決めること-ⅰ\"]').scrollIntoView({ block: 'center' })"); pg.wait_for_timeout(300)
            pg.screenshot(path=f"{shots}/margin-zoom-{z}.png")
        pg.close()
    for z in ("0.9", "1", "1.2"):
        pg = b.new_page(viewport={"width": 2200, "height": 800}, color_scheme="dark")
        pg.set_default_timeout(5000)
        pg.add_init_script(f"localStorage.setItem('rmx.zoom', '{z}')")
        pg.route("**/side?*", lambda r: r.fulfill(json=dict(canOpen=True, parent="sample", branches=[], all=[], limit=8)))
        sent = []
        def ask(route):
            sent.append(route.request.post_data_json["text"])
            if len(sent) == 1:
                route.fulfill(status=503, body="送れませんでした")
            else:
                route.fulfill(json=dict(parent="sample", n=1, made="test", state="starting"))
        pg.route("**/side/ask", ask)
        pg.goto(base + "/")
        for k in (10, 30, 38):
            pg.locator(f'#reply [data-anchor="{k}"]').click()
        pins = pg.locator("#margin .pin")
        pin = pins.nth(1)
        pin.locator("textarea").fill("もう一度")
        button = pin.locator(".ps")
        main = pg.locator("main")
        start = pin.evaluate("e => e.offsetTop")
        def scroll_to(offset):
            main.hover()
            pg.mouse.wheel(0, float(z) * main.evaluate("(e,y) => y - e.scrollTop", start - offset))
            pg.wait_for_function("y => Math.abs(document.querySelector('main').scrollTop - y) < 3", arg=start - offset)
        scroll_to(38)
        assert pins.first.bounding_box()["y"] + pins.first.bounding_box()["height"] < main.bounding_box()["y"]
        rect = button.bounding_box()
        pg.mouse.click(rect["x"] + rect["width"]/2, rect["y"] + rect["height"]/2)
        pg.locator("#snote").wait_for()
        assert abs(main.evaluate("e => e.scrollTop") - start + 38) < 3
        unobstructed = """() => {
          const note = document.querySelector('#snote').getBoundingClientRect();
          const main = document.querySelector('main').getBoundingClientRect();
          return [...document.querySelectorAll('#margin .pin')].every((p,i) => {
            const r = p.getBoundingClientRect(), b = p.querySelector('.ps'), a = b.getBoundingClientRect();
            const y = a.top + a.height/2;
            if (!i) return r.bottom <= main.top;
            return r.top >= note.bottom && (i !== 1 || r.top < note.bottom + 100) &&
              (y >= main.bottom || document.elementFromPoint(a.left + a.width/2, y)?.closest('.ps') === b);
          });
        }"""
        pg.wait_for_function(unobstructed)
        if shots: pg.screenshot(path=f"{shots}/notice-{z}.png")
        for offset in (80, -12, 38):
            scroll_to(offset)
            pg.wait_for_function(unobstructed)
        button.click()
        pg.locator("#snote").wait_for(state="hidden")
        pg.wait_for_function("document.querySelectorAll('#margin .pin').length === 2")
        check(f"zoom {z}: 注意書きと行メモが重ならず、上下に送ってもサイドボタンで同じ文を再送できる",
              len(sent) == 2 and sent[0] == sent[1] and "もう一度" in sent[1], sent)
        pg.close()
    b.close()
print("FAIL" if fail else "ALL OK")
sys.exit(1 if fail else 0)
EOF
