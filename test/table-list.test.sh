#!/usr/bin/env bash
# スマホの幅の案表 (1 列目が A〜E の表) を一覧の形にした試験 (2026-12-01 user「スマホの表 S評価とかのやつも場所取りすぎ」、3 案から一覧の形を選んだ)。
# 1 案 = 2 行 (記号・題・Tier / 理由)、値の列は最初は見えない、表の下の『▸ … を見る』で開く・もう一度で畳む、開閉は表ごとに別々、
# 畳む列の無い表には 1 行を出さない、1 行の字は実際の見出しから作る、押しても案は選ばれない (赤ペンに入らない)・1 行は同じ位置に残る・描き直しで畳まれない、
# その後に行を押して送る文は前と同じ、PC の幅の表は前と同じことを見る。
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/table-list.test.sh   (bun / uv / playwright の chromium / pillow が要る。SHOTS=<dir> でスマホ・PC の静止画 (変わった所を赤枠)・開閉の録画 (webm)・高さ (heights.json) を残す)
#   旧版で FAIL を見る: O=$(mktemp -d) && cp *.ts $O && git show origin/main:index.html > $O/index.html && RMV_DIR=$O bash test/table-list.test.sh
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

2\. 列の名前が違う案表です。

| 案 | 内容 | 速さ | 費用 | Tier | 理由 |
|---|---|---|---|---|---|
| A | 手で直す | ■■□□□ | ■□□□□ | A | すぐ済む |
| B | 仕組みで直す | ■■■■□ | ■■■□□ | S | 二度と起きない |

3\. 畳む列の無い案表です。

| 案 | 内容 | 理由 |
|---|---|---|
| A | 待つ | 急がない |
| B | 今やる | 早い |

終了: NG (決めること待ち)
MD
printf '{"cwd":"/tmp/rmv-table","session_id":"aaaaaaaa","ts":"2026-12-01T12:00:00+09:00","name":"%s","terminal":"term_a","agent_kind":"claude"}\n' "$(basename "$md")" > "${md%.md}.json"
cp "$md" "$STATE/latest.html"; cp "${md%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "${SHOTS:-}" <<'EOF'
import io, json, sys
from PIL import Image, ImageDraw
from playwright.sync_api import sync_playwright
base, shots = sys.argv[1:3]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
T0, T1, T2 = ("#reply table[data-ptbl='%d']" % i for i in range(3))
SENT = ["表 B「B | 小さい札 | ■■■■■ | ■■■□□ | ○ |…」"]  # 行を押して送る文 (origin/main の v0.33.0 で取った字)
VIS = "(q) => [...document.querySelectorAll(q)].map((e) => e.checkVisibility())"
FOLD = "(t) => { const b = document.querySelector(t)?.nextElementSibling; return b?.matches('.cfold') ? b : null; }"
POS = f"(t) => {{ const b = ({FOLD})(t); if (!b) return null; const r = b.getBoundingClientRect(); return {{ t: Math.round(r.top), l: Math.round(r.left), w: Math.round(r.width), h: Math.round(r.height), hit: document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) === b, open: b.getAttribute('aria-expanded') }}; }}"
PINS = "document.querySelectorAll('#reply .pinned, #reply .pin, #margin .pin, #pins .pin').length"  # ピンの印とひとこと欄 (送る文に余計な行が無いことは最後の送る文の検査でも見る)
HEIGHT = "(t) => Math.round(document.querySelector(t).closest('.tbl').getBoundingClientRect().height)"  # 表と、その下の『▸ … を見る』の 1 行 (包みの .tbl の中)
def page(b, w, h, mobile, video=False):
    kw = dict(viewport={"width": w, "height": h}, color_scheme="dark")
    if mobile: kw.update(user_agent=ANDROID, has_touch=True, is_mobile=True)
    if video: kw.update(record_video_dir=shots, record_video_size={"width": w, "height": h})
    pg = b.new_context(**kw).new_page()
    sends = []
    pg.route("**/send", lambda r: (sends.append(json.loads(r.request.post_data)), r.fulfill(status=200, content_type="application/json", body='{"ok":true}')))
    pg.on("pageerror", lambda e: print("pageerror:", e)); pg.goto(base)
    pg.wait_for_function("document.querySelectorAll('#reply table').length === 3", timeout=10000)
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
    heights["width"] = 360; heights["closed"] = pg.evaluate(HEIGHT, T0)
    frame(pg, f"{shots}/mobile-closed.png", [f"{T0} tbody", f"{T0} + .cfold"])
    check("スマホ: 値の列 (手軽さ・効果・戻せる・恒久) は最初は見えない", pg.evaluate(VIS, f"{T0} td.cm") == [False] * 12, pg.evaluate(VIS, f"{T0} td.cm"))
    g = pg.evaluate("(t) => [...document.querySelector(t).tBodies[0].rows].map((r) => { const [k, ti, , , , , tier, why] = [...r.cells].map((c) => c.getBoundingClientRect()); return { line1: Math.abs(k.top - ti.top) <= 3 && Math.abs((tier.top + tier.bottom) / 2 - (ti.top + ti.bottom) / 2) <= 3 && tier.right > ti.right, line2: why.top >= ti.bottom - 1 && why.top <= ti.bottom + 6, h: Math.round(r.getBoundingClientRect().height) }; })", T0)
    check("スマホ: 1 案 = 2 行 (記号・題・右端に Tier / その下に理由)", all(x["line1"] and x["line2"] for x in g), g)
    check("スマホ: 1 行の字は実際の見出しから作る (表ごとに違う)", [pg.evaluate(f"(t) => ({FOLD})(t)?.dataset.l ?? null", t) for t in (T0, T1)] == ["手軽さ・効果・戻せる・恒久", "速さ・費用"],
          [pg.evaluate(f"(t) => ({FOLD})(t)?.dataset.l ?? null", t) for t in (T0, T1)])
    check("スマホ: 畳む列の無い表 (案・内容・理由) には 1 行を出さない", pg.evaluate(f"(t) => ({FOLD})(t)", T2) is None and pg.evaluate("document.querySelectorAll('#reply .cfold').length") == 2)
    g = pg.evaluate("(t) => { const b = document.querySelector(t + ' + .cfold'); if (!b) return null; const h0 = b.getBoundingClientRect().height; b.dataset.l = '見出しの長い列その一・見出しの長い列その二・見出しの長い列その三'; const r = b.getBoundingClientRect(), o = { h0: Math.round(h0), h: Math.round(r.height), over: b.scrollWidth - b.clientWidth, right: r.right <= innerWidth }; return o; }", T1)
    check("スマホ: 見出しが長くても 1 行のまま (高さが変わらず、幅からはみ出さない。見出しの所を『…』で切る)", g and g["h"] == g["h0"] and g["over"] <= 0 and g["right"], g)
    if g and shots: pg.locator(f"{T1} + .cfold").scroll_into_view_if_needed(); pg.wait_for_timeout(150); frame(pg, f"{shots}/mobile-long-label.png", [f"{T1} + .cfold"])
    pg.evaluate("(t) => { const b = document.querySelector(t + ' + .cfold'); if (b) b.dataset.l = '速さ・費用'; }", T1); to_top(pg, T0)
    p0 = pg.evaluate(POS, T0)
    check("スマホ: 1 行は押せる高さ (44px 以上)", p0 and p0["h"] >= 44 and p0["hit"], p0)
    if p0:  # 旧版 (1 行が無い) は開閉の検査を飛ばし、送る文の検査だけ回す
        pg.locator(f"{T0} + .cfold").tap(); pg.wait_for_timeout(300)
        heights["open"] = pg.evaluate(HEIGHT, T0)
        check("スマホ: 1 行を押すと、その表の全部の案で値の列が見える", pg.evaluate(VIS, f"{T0} td.cm") == [True] * 12, pg.evaluate(VIS, f"{T0} td.cm"))
        check("スマホ: 開閉は表ごとに別々 (もう 1 つの表は畳んだまま)", pg.evaluate(VIS, f"{T1} td.cm") == [False] * 4, pg.evaluate(VIS, f"{T1} td.cm"))
        check("スマホ: 1 行を押しても案は選ばれない (赤ペンに何も入らない、欄に焦点が行かない)", pg.evaluate(PINS) == 0 and pg.evaluate("document.activeElement?.tagName") != "TEXTAREA", [pg.evaluate(PINS), pg.evaluate("document.activeElement?.tagName")])
        p1 = pg.evaluate(POS, T0)
        check("スマホ: 開いた後も 1 行は同じ位置で押せる (1px 以内、字は『を畳む』)", abs(p1["t"] - p0["t"]) <= 1 and p1["l"] == p0["l"] and p1["w"] == p0["w"] and p1["hit"] and p1["open"] == "true", [p0, p1])
        to_top(pg, T0)
        frame(pg, f"{shots}/mobile-open.png", [f"{T0} td.cm", f"{T0} + .cfold"])
        pg.wait_for_timeout(2500)
        check("スマホ: 2.5 秒待っても開いたまま (描き直しで畳まれない)", pg.evaluate(VIS, f"{T0} td.cm") == [True] * 12)
        p1 = pg.evaluate(POS, T0)
        pg.locator(f"{T0} + .cfold").tap(); pg.wait_for_timeout(300)
        p2 = pg.evaluate(POS, T0)
        check("スマホ: もう一度押すと畳み、1 行は同じ位置に残る", pg.evaluate(VIS, f"{T0} td.cm") == [False] * 12 and abs(p2["t"] - p1["t"]) <= 1 and p2["hit"] and p2["open"] == "false", [p1, p2])
        check("スマホ: 開閉の後も赤ペンは空", pg.evaluate(PINS) == 0, pg.evaluate(PINS))
    to_top(pg, T0)
    pg.locator(f"{T0} tbody tr >> nth=1 >> td.ct").tap(); pg.wait_for_timeout(400)
    check("スマホ: 行を押すとその案がピンになる", pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((e) => e.dataset.anchor)") == ["表 B"], pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((e) => e.dataset.anchor)"))
    pg.evaluate("document.activeElement?.blur()"); to_top(pg, T0)
    frame(pg, f"{shots}/mobile-picked.png", [f"{T0} tr.pinned"])
    pg.evaluate("document.getElementById('send').onclick()"); pg.wait_for_timeout(500)
    sent = sends[-1]["text"].split("\n")[1:] if sends else []
    check("スマホ: 行を押して送る文は前と同じ", sent == SENT, sent)
    pg.context.close()
    # ---- 開閉の録画 (SHOTS の時だけ) ----
    if shots and p0:
        pg, _ = page(b, 360, 780, True, video=True)
        to_top(pg, T0); pg.wait_for_timeout(1200)
        for _ in range(2):
            pg.locator(f"{T0} + .cfold").tap(); pg.wait_for_timeout(1500)
            pg.locator(f"{T0} + .cfold").tap(); pg.wait_for_timeout(1500)
        pg.context.close()
    # ---- PC (1400×900): 今までの表のまま ----
    pg, _ = page(b, 1400, 900, False)
    g = pg.evaluate("(t) => ({ cards: !!document.querySelector('#reply table.cards'), fold: document.querySelectorAll('#reply .cfold').length, tr: getComputedStyle(document.querySelector(t + ' tbody tr')).display, cm: [...document.querySelectorAll(t + ' tbody td')].every((c) => c.checkVisibility() && !c.className) })", T0)
    check("PC: 表は今までの表のまま (カードの印も 1 行も無く、全部の列が見える)", g == {"cards": False, "fold": 0, "tr": "table-row", "cm": True}, g)
    to_top(pg, T0)
    if shots: pg.screenshot(path=f"{shots}/pc.png")
    pg.context.close()
    b.close()
if shots: open(f"{shots}/heights.json", "w").write(json.dumps(heights))
print("高さ (px):", heights)
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
