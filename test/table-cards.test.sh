#!/usr/bin/env bash
# スマホの幅の案表 (1 列目が A〜E の表) のカードを 1 案 2 行に詰めた試験 (2026-12-01 user「スマホの表 S評価とかのやつも場所取りすぎ」、3 案から T-B を選んだ)。
# 1 行目 = 記号・題・理由・右端に Tier の印 / 2 行目 = 見出しつきの値 (畳まず全部見える)、理由が長い時は折り返して横にはみ出さない、
# 行を押して送る文は前と同じ、PC の幅の表は前と同じことを見る。
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/table-cards.test.sh   (bun / uv / playwright の chromium / pillow が要る。SHOTS=<dir> でスマホ・PC の静止画 (変わった所を赤枠) と高さ (heights.json) を残す)
#   旧版で FAIL を見る: O=$(mktemp -d) && cp *.ts $O && git show origin/main:index.html > $O/index.html && RMV_DIR=$O bash test/table-cards.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

md="$STATE/history/20261201T120000-aaaaaaaa.md"
cat > "$md" <<'MD'
1\. 3 つの案を比べました。

| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |
|---|---|---|---|---|---|---|---|
| A | 一覧の形 | ■■■□□ | ■■■■■ | ○ | ○ | S | 見やすく押しやすい |
| B | 小さい札 | ■■■■■ | ■■■□□ | ○ | △ | B | 隣を押しやすい |
| C | 今のまま | ■■■■■ | ■□□□□ | ○ | × | C | 見づらいまま |

2\. 理由の長い案がある表です。

| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |
|---|---|---|---|---|---|---|---|
| A | 仕組みで直す | ■■□□□ | ■■■■■ | ○ | ○ | S | 一度作れば二度と手が要らず、同じ指摘を何度も受けなくて済むので長い目で見ると一番安い |
| B | 手で直す | ■■■■■ | ■■□□□ | ○ | × | B | すぐ済む |

終了: NG (決めること待ち)
MD
printf '{"cwd":"/tmp/rmv-table","session_id":"aaaaaaaa","ts":"2026-12-01T12:00:00+09:00","name":"%s","terminal":"term_a","agent_kind":"claude"}\n' "$(basename "$md")" > "${md%.md}.json"
cp "$md" "$STATE/latest.html"; cp "${md%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "${SHOTS:-}" "$A/test/cdn" <<'EOF'
import io, json, sys
from PIL import Image, ImageDraw
from playwright.sync_api import sync_playwright
base, shots, cdn = sys.argv[1:4]
MARKED = "marked@14.1.2/lib/marked.umd.js"  # index.html が CDN から読む物。手元の写し (test/cdn) を返し、CDN が読めない日にも落ちないようにする
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
T0, T1 = ("#reply table[data-ptbl='%d']" % i for i in range(2))
SENT = ["表 B「B | 小さい札 | ■■■■■ | ■■■□□ | ○ |…」"]  # 行を押して送る文 (origin/main の v0.33.0 で取った字)
# 行ごとに、1 行目 (記号・題・理由・Tier) が横に並ぶか、値が全部その下に見えるか、横にはみ出さないか
ROWS = """(t) => [...document.querySelector(t).tBodies[0].rows].map((r) => {
  const [k, ti, ...rest] = [...r.cells], tier = rest.at(-2), why = rest.at(-1), vals = rest.slice(0, -2), b = (e) => e.getBoundingClientRect();
  const mid = (e) => (b(e).top + b(e).bottom) / 2, head = Math.max(...[k, ti, why, tier].map((e) => b(e).bottom)), tops = vals.map((v) => b(v).top);
  return { line1: [k, why, tier].every((e) => Math.abs(mid(e) - mid(ti)) <= 4) && b(why).left >= b(ti).right - 1 && b(tier).left >= b(why).right - 1,
    vals: vals.every((v) => v.checkVisibility() && b(v).top >= head - 1), oneRow: Math.max(...tops) - Math.min(...tops) <= 4, next: Math.min(...tops) - head <= 6 && [k, ti, why, tier].every((e) => b(e).bottom <= Math.min(...tops) + 1),
    tierRight: b(r).right - b(tier).right <= 14, tierOnTitle: Math.abs(mid(tier) - mid(ti)) <= 4, whyBelow: b(why).top >= b(ti).bottom - 1 && b(why).width >= b(r).width * 0.7, inside: b(r).right <= b(r.closest('.tbl')).right + 0.5 && b(why).right <= b(r).right, h: Math.round(b(r).height) }; })"""
HEIGHT = "(t) => Math.round(document.querySelector(t).closest('.tbl').getBoundingClientRect().height)"
def page(b, w, h, mobile):
    kw = dict(viewport={"width": w, "height": h}, color_scheme="dark")
    if mobile: kw.update(user_agent=ANDROID, has_touch=True, is_mobile=True)
    pg = b.new_context(**kw).new_page()
    sends = []; served = []
    pg.route("https://cdn.jsdelivr.net/npm/" + MARKED, lambda r: (served.append(1), r.fulfill(path=f"{cdn}/{MARKED}")))
    pg.route("**/send", lambda r: (sends.append(json.loads(r.request.post_data)), r.fulfill(status=200, content_type="application/json", body='{"ok":true}')))
    pg.on("pageerror", lambda e: print("pageerror:", e)); pg.goto(base)
    check(f"marked は手元の写しを返した ({w}px)", len(served) == 1, served)
    pg.wait_for_function("document.querySelectorAll('#reply table').length === 2", timeout=10000)
    pg.evaluate("document.fonts.ready"); pg.wait_for_timeout(400)
    return pg, sends
def to_top(pg, q): pg.evaluate("(q) => { const m = document.querySelector('main'), e = document.querySelector(q); m.scrollTop += e.getBoundingClientRect().top - m.getBoundingClientRect().top - 8; }", q); pg.wait_for_timeout(150)
def frame(pg, path, sels):  # 画面を撮り、sels の要素ごとに赤枠を描く
    if not shots: return
    im = Image.open(io.BytesIO(pg.screenshot())).convert("RGB"); s = im.width / pg.viewport_size["width"]; d = ImageDraw.Draw(im)
    for sel in sels:
        r = pg.evaluate("(s) => { const b = [...document.querySelectorAll(s)].filter((e) => e.checkVisibility()).map((e) => e.getBoundingClientRect()); return b.length ? [Math.min(...b.map((x) => x.left)), Math.min(...b.map((x) => x.top)), Math.max(...b.map((x) => x.right)), Math.max(...b.map((x) => x.bottom))] : null; }", sel)
        if r: d.rectangle([max(r[0] - 4, 1) * s, (r[1] - 3) * s, min(r[2] + 4, pg.viewport_size["width"] - 1) * s, (r[3] + 3) * s], outline=(239, 68, 68), width=int(3 * s))
    im.save(path)
heights = {}
with sync_playwright() as p:
    b = p.chromium.launch()
    # ---- スマホ (360×780、閉じた Fold の幅) ----
    pg, sends = page(b, 360, 780, True)
    to_top(pg, T0)
    heights["width"] = 360; heights["table"] = pg.evaluate(HEIGHT, T0)
    frame(pg, f"{shots}/mobile.png", [f"{T0} tbody"])
    g = pg.evaluate(ROWS, T0)
    check("スマホ: 1 行目に記号・題・理由・右端に Tier が並ぶ", all(x["line1"] for x in g), g)
    check("スマホ: 2 行目に値の列 (手軽さ・効果・戻せる・恒久) が畳まれず全部見え、1 行に並ぶ (3 案の表)", all(x["vals"] and x["oneRow"] for x in g), g)
    check("スマホ: 1 案 = 2 行 (値の行が 1 行目のすぐ下、間に別の行が無い)", all(x["next"] for x in g), g)
    check("スマホ: 値の見出しは実際の見出しのまま", pg.evaluate("(t) => [...document.querySelector(t).tBodies[0].rows[0].cells].slice(2, 6).map((c) => getComputedStyle(c, '::before').content)", T0) == ['"手軽さ "', '"効果 "', '"戻せる "', '"恒久 "'],
          pg.evaluate("(t) => [...document.querySelector(t).tBodies[0].rows[0].cells].slice(2, 6).map((c) => getComputedStyle(c, '::before').content)", T0))
    to_top(pg, T1)
    g = pg.evaluate(ROWS, T1)
    check("スマホ: 理由が長い案は題の下の行で幅いっぱいに折り返し、Tier は 1 行目の右端のまま、値はその下、カードは横にはみ出さない (短い案は 2 行のまま)", g[0]["inside"] and g[0]["tierRight"] and g[0]["tierOnTitle"] and g[0]["whyBelow"] and g[0]["vals"] and g[1]["line1"] and g[1]["inside"] and g[1]["next"], g)
    frame(pg, f"{shots}/mobile-long-reason.png", [f"{T1} tbody tr:first-child td.cr"])
    to_top(pg, T0)
    pg.locator(f"{T0} tbody tr >> nth=1 >> td.ct").tap(); pg.wait_for_timeout(400)
    check("スマホ: 行を押すとその案がピンになる", pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((e) => e.dataset.anchor)") == ["表 B"], pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((e) => e.dataset.anchor)"))
    pg.evaluate("document.activeElement?.blur()"); to_top(pg, T0)
    frame(pg, f"{shots}/mobile-picked.png", [f"{T0} tr.pinned"])
    pg.evaluate("document.getElementById('send').onclick()"); pg.wait_for_timeout(500)
    sent = sends[-1]["text"].split("\n")[1:] if sends else []
    check("スマホ: 行を押して送る文は前と同じ", sent == SENT, sent)
    pg.context.close()
    # ---- PC (1400×900): 今までの表のまま ----
    pg, _ = page(b, 1400, 900, False)
    g = pg.evaluate("(t) => ({ cards: !!document.querySelector('#reply table.cards'), tr: getComputedStyle(document.querySelector(t + ' tbody tr')).display, td: [...document.querySelectorAll(t + ' tbody td')].every((c) => c.checkVisibility() && !c.className) })", T0)
    check("PC: 表は今までの表のまま (カードの印が付かず、全部の列が表の形で見える)", g == {"cards": False, "tr": "table-row", "td": True}, g)
    to_top(pg, T0)
    if shots: pg.screenshot(path=f"{shots}/pc.png")
    pg.context.close()
    b.close()
if shots: open(f"{shots}/heights.json", "w").write(json.dumps(heights))
print("高さ (px):", heights)
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
