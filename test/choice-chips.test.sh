#!/usr/bin/env bash
# 『決めること』の行の選択肢を押して選べる札の試験 (2026-12-01 user「rmvのこの選択肢の選び方、ラジオボタン見たいの仕込める？そのほうが楽。」)。
# 札を押す → ピンとひとこと、別の札 → 入れ替え、字を足す → 送る文。← → で残る、写真付きのピンは同じ札を押し直しても残る、
# 読み上げと引用は今と同じ字、パスの選択肢はパスのまま、スマホで 44px 以上・押しても欄に focus しない、選んでも札が動かない、
# 『残タスク』・番号段落・英字の項目には札が出ないことを見る。切り分けの決まりそのものは test/choice-split.test.ts。
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/choice-chips.test.sh   (bun / uv / playwright の chromium / pillow が要る。SHOTS=<dir> で PC・スマホの静止画と PC の録画 (webm) と送った文を残す)
#   旧版で FAIL を見る: mkdir -p /tmp/old && cp *.ts /tmp/old && git show origin/main:index.html > /tmp/old/index.html && RMV_DIR=/tmp/old bash test/choice-chips.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

entry() { # entry <時刻 HHMMSS> <session> : 本文は stdin
  local md="$STATE/history/20261201T$1000-$2.md"
  cat > "$md"
  printf '{"cwd":"/tmp/rmv-choice","session_id":"%s","ts":"2026-12-01T%s:%s:%s+09:00","name":"%s","terminal":"term_a","agent_kind":"claude"}\n' \
    "$2" "${1:0:2}" "${1:2:2}" "${1:4:2}" "$(basename "$md")" > "${md%.md}.json"
}
entry 110000 bbbbbbbb <<'MD'
1\. 一つ前の返事です。
MD
entry 120000 aaaaaaaa <<'MD'
1\. 設定診断の直し方を 3 つ比べました。
ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く / 3-D このまま出す

**残タスク**
ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く / 3-D このまま出す

**決めること**
ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く / 3-D このまま出す
ⅱ 置き場: /Users/x/docs/a.md / /Users/x/docs/b.md
ⅲ 取り込み: 待つか、今やるか
(A) 版: 0.32.0 / 0.31.3

終了: NG (決めること待ち)
MD
last="$(ls "$STATE/history"/*.md | sort | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "${SHOTS:-}" "$RMV_DIR/index.html" <<'EOF'
import io, json, re, sys, time
from PIL import Image
from playwright.sync_api import sync_playwright
base, shots, index = sys.argv[1:4]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
LINE = "ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く / 3-D このまま出す"
QUOTE = LINE[:30] + "…"  # index.html の cut(textOf(行), 30)
B, C, D = "3-B あなたが 1 行流す", "3-C 今月は手で書く", "3-D このまま出す"
READ = re.search(r"function readableText\(\) \{[\s\S]*?\n\}", open(index, encoding="utf-8").read())
READ = READ.group(0) if READ else "function readableText() { return '' }"
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
ROW = '#reply [data-anchor="決めること-ⅰ"]'
chip = lambda pg, t, row=ROW: pg.locator(f'{row} .choice[data-c="{t}"]')
# ナレーション (SHOTS の時) は録画の後に say と ffmpeg で重ねる。待ち時間は Kyoko 230 語/分の長さに合わせた
# 札の位置 (返事の左上から): 押す前と後で比べる
BOX = """(row) => { const r0 = document.getElementById('reply').getBoundingClientRect();
  return [...document.querySelectorAll(row + ' .choice')].map((c) => { const r = c.getBoundingClientRect(); return [Math.round(r.left - r0.left), Math.round(r.top - r0.top), Math.round(r.width)]; }); }"""
ON = f"[...document.querySelectorAll('{ROW} .choice.on')].map((c) => c.dataset.c)"
FIELD = "document.querySelector('.pin[data-k=\"' + document.querySelector('" + ROW + "').dataset.pin + '\"] textarea')"
PHOTO = """async (k) => {  // ピンのひとこと欄へ写真を貼る (ClipboardEvent に File を載せる)
  const c = Object.assign(document.createElement('canvas'), { width: 40, height: 30 }); c.getContext('2d').fillRect(0, 0, 20, 20);
  const blob = await new Promise((r) => c.toBlob(r, 'image/png')), dt = new DataTransfer();
  dt.items.add(new File([blob], 'chip.png', { type: 'image/png' }));
  document.querySelector(`.pin[data-k="${k}"] textarea`).dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
}"""
steps = []  # 録画のナレーション用: (秒, 文)
def mark(t0, text): steps.append((round(time.time() - t0, 2), text))
def frame(pg, path, sel):  # 画面を撮り、sel の範囲を赤い枠で囲む
    pg.mouse.move(1, 1); pg.wait_for_timeout(100)  # 押した所の hover の色を外して撮る
    png = pg.screenshot(); im = Image.open(io.BytesIO(png)).convert("RGB")
    r = pg.evaluate("(s) => { const b = [...document.querySelectorAll(s)].map((e) => e.getBoundingClientRect()); return [Math.min(...b.map((x) => x.left)), Math.min(...b.map((x) => x.top)), Math.max(...b.map((x) => x.right)), Math.max(...b.map((x) => x.bottom))]; }", sel)
    from PIL import ImageDraw
    s = im.width / pg.viewport_size["width"]; d = ImageDraw.Draw(im)
    d.rectangle([(r[0] - 8) * s, (r[1] - 6) * s, (r[2] + 8) * s, (r[3] + 6) * s], outline=(239, 68, 68), width=int(4 * s))
    im.save(path)
with sync_playwright() as p:
    b = p.chromium.launch()
    # ---- PC ----
    c = b.new_context(viewport={"width": 1400, "height": 900}, color_scheme="dark", permissions=["clipboard-read", "clipboard-write"],
                      record_video_dir=shots or None, record_video_size={"width": 1400, "height": 900} if shots else None)
    pg = c.new_page(); t0 = time.time()
    sends = []
    pg.route("**/send", lambda r: (sends.append(json.loads(r.request.post_data)), r.fulfill(status=200, content_type="application/json", body='{"ok":true}')))
    pg.on("pageerror", lambda e: print("pageerror:", e)); pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('決めること')", timeout=10000)
    pg.wait_for_timeout(400)
    check("札は『決めること』の ⅰ (3 枚) と ⅱ (2 枚) だけ。残タスク・番号段落の ⅰ・ⅲ (『 / 』無し)・(A) の行には出ない",
          pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.closest('[data-anchor]').dataset.anchor + ':' + c.dataset.c)")
          == [f"決めること-ⅰ:{B}", f"決めること-ⅰ:{C}", f"決めること-ⅰ:{D}", "決めること-ⅱ:/Users/x/docs/a.md", "決めること-ⅱ:/Users/x/docs/b.md"],
          pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.closest('[data-anchor]')?.dataset.anchor + ':' + c.dataset.c)"))
    check("推奨の印は 3-B だけ、初めはどれも選んでいない",
          pg.evaluate(f"[...document.querySelectorAll('{ROW} .choice.rec')].map((c) => c.dataset.c)") == [B] and pg.evaluate(ON) == [] and pg.locator("#reply .pinned").count() == 0)
    check("札の見た目の字は『(推奨)』を除いた字", chip(pg, B).inner_text().startswith(B) and "(推奨)" not in chip(pg, B).inner_text(), chip(pg, B).inner_text())
    rt = pg.evaluate(f"() => {{ {READ}; return readableText(); }}")
    check("読み上げの文: 札の行が今と同じ全文の 1 行で入り、印の『推奨』が足されない", LINE in rt.split("\n") and rt.count("推奨") == 3, rt)
    if shots:
        mark(t0, "決めることの行の選択肢が、押せる札になりました。推奨の札には黄色い印が付きます。")
        pg.wait_for_timeout(6500)
    before = pg.evaluate(BOX, ROW)
    if shots: mark(t0, "3-B の札を押します。行が赤ペンに入り、ひとことに選択肢の文字が入ります。")
    chip(pg, B).click(); pg.wait_for_timeout(300)
    check("札を押す → その行がピンになり、3-B に選んだ印、ひとことに札の字", pg.evaluate(ON) == [B] and pg.evaluate(f"{FIELD}?.value") == B, [pg.evaluate(ON), pg.evaluate(f"{FIELD}?.value")])
    check("札を押してもひとこと欄に focus しない", pg.evaluate("document.activeElement?.tagName") != "TEXTAREA", pg.evaluate("document.activeElement?.tagName"))
    check("ピンにしても札の位置と幅が変わらない (PC)", pg.evaluate(BOX, ROW) == before, [before, pg.evaluate(BOX, ROW)])
    q = pg.evaluate("[...document.querySelectorAll('#margin .pin .q, #tray .q')].map((x) => x.textContent).join('|')")
    check("引用は今と同じ字 (行の頭 30 字、印の字が混ざらない)", q == f"「{QUOTE}」", q)
    if shots: pg.wait_for_timeout(5500); mark(t0, "同じ行の 3-C を押すと、選択が入れ替わります。")
    chip(pg, C).click(); pg.wait_for_timeout(300)
    check("別の札 → 印とひとことの頭が 3-C に入れ替わる", pg.evaluate(ON) == [C] and pg.evaluate(f"{FIELD}?.value") == C, [pg.evaluate(ON), pg.evaluate(f"{FIELD}?.value")])
    check("入れ替えても札の位置と幅が変わらない", pg.evaluate(BOX, ROW) == before, [before, pg.evaluate(BOX, ROW)])
    if shots: pg.wait_for_timeout(3500); mark(t0, "ひとことの欄に文字を足します。")
    pg.evaluate(f"{FIELD}.focus()"); pg.keyboard.press("End"); pg.keyboard.type(" 足した字", delay=60 if shots else 0); pg.wait_for_timeout(200)
    check("選んだ上で字を足せる", pg.evaluate(f"{FIELD}?.value") == f"{C} 足した字", pg.evaluate(f"{FIELD}?.value"))
    pg.evaluate("document.activeElement.blur()")
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('一つ前の返事')")
    pg.keyboard.press("ArrowRight"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('決めること')"); pg.wait_for_timeout(300)
    check("← → で別の返事へ行って戻っても、3-C の印とひとことが残る", pg.evaluate(ON) == [C] and pg.evaluate(f"{FIELD}?.value") == f"{C} 足した字", [pg.evaluate(ON), pg.evaluate(f"{FIELD}?.value")])
    if shots: frame(pg, f"{shots}/pc.png", f"{ROW} .choices")
    want = f"決めること-ⅰ「{QUOTE}」→ {C} 足した字"
    pg.locator("#copy").click(); pg.wait_for_timeout(200)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("コピーの文: 赤ペンの形のまま、→ の後ろが選んだ札の字と足した字", copied.split("\n")[1:] == [want], copied)
    if shots: pg.wait_for_timeout(2000); mark(t0, "送ります。送った文には、記号だけでなく選択肢の文字が入ります。")
    pg.locator("#send").click(); pg.wait_for_timeout(500)
    sent = sends[-1]["text"] if sends else ""
    check("送る文: 『決めること-ⅰ「…」→ 3-C 今月は手で書く 足した字』", sent.split("\n")[1:] == [want], sent)
    if shots:
        pg.evaluate("(t) => { const o = document.createElement('pre'); o.textContent = '送った文 (試験の server が受けた /send の text):\\n' + t; o.style.cssText = 'position:fixed;left:24px;right:24px;top:35%;z-index:99;background:#111;color:#eee;border:3px solid #ef4444;padding:16px;white-space:pre-wrap;font-size:18px'; document.body.append(o); }", sent)
        pg.wait_for_timeout(7000)
        open(f"{shots}/send-text.txt", "w").write(sent)
        pg.evaluate("document.querySelector('body > pre:last-child')?.remove()")
    # 頭を手で直した後に別の札: 消さずに頭へ足す / 同じ札を押し直す: 頭だけ消し、字も写真も無ければピンを外す
    chip(pg, B).click(); pg.wait_for_timeout(200)
    pg.evaluate(f"(() => {{ const f = {FIELD}; f.value = 'やっぱり'; f.dispatchEvent(new Event('input', {{ bubbles: true }})); }})()")
    chip(pg, D).click(); pg.wait_for_timeout(200)
    check("頭を手で直した後に別の札 → 打った字は消さず、札の字 + 空白を頭に足す", pg.evaluate(f"{FIELD}?.value") == f"{D} やっぱり" and pg.evaluate(ON) == [D], pg.evaluate(f"{FIELD}?.value"))
    chip(pg, D).click(); pg.wait_for_timeout(200)
    check("同じ札をもう一度 → 札の字だけ消え、打った字が残るのでピンも残る", pg.evaluate(f"{FIELD}?.value") == "やっぱり" and pg.evaluate(ON) == [] and pg.locator(f"{ROW}.pinned").count() == 1, pg.evaluate(f"{FIELD}?.value"))
    pg.evaluate(f"(() => {{ const f = {FIELD}; f.value = ''; f.dispatchEvent(new Event('input', {{ bubbles: true }})); }})()")
    chip(pg, B).click(); pg.wait_for_timeout(200); chip(pg, B).click(); pg.wait_for_timeout(200)
    check("字も写真も無い時に同じ札をもう一度 → ピンが外れる", pg.locator(f"{ROW}.pinned").count() == 0 and pg.evaluate(ON) == [], pg.locator(f"{ROW}.pinned").count())
    chip(pg, B).click(); pg.wait_for_timeout(200)
    pg.evaluate(PHOTO, pg.evaluate(f"document.querySelector('{ROW}').dataset.pin"))
    pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length === 1", timeout=5000)
    chip(pg, B).click(); pg.wait_for_timeout(300)
    check("写真を付けたピンで同じ札をもう一度 → 札の字は消えるが、ピンと写真は残る",
          pg.locator(f"{ROW}.pinned").count() == 1 and pg.locator("#fimgs .cimg").count() == 1 and pg.evaluate(f"{FIELD}?.value") == "",
          [pg.locator(f"{ROW}.pinned").count(), pg.locator("#fimgs .cimg").count(), pg.evaluate(f"{FIELD}?.value")])
    pg.locator(f'.pin[data-k="{pg.evaluate(f"document.querySelector(\'{ROW}\').dataset.pin")}"] [data-x]').click()
    row2 = '#reply [data-anchor="決めること-ⅱ"]'
    chip(pg, "/Users/x/docs/b.md", row2).click(); pg.wait_for_timeout(200)
    v2 = pg.evaluate(f"document.querySelector('.pin[data-k=\"' + document.querySelector('{row2}').dataset.pin + '\"] textarea')?.value")
    check("パスの選択肢: 札の字・ひとことは元のパスのまま", chip(pg, "/Users/x/docs/b.md", row2).inner_text() == "/Users/x/docs/b.md" and v2 == "/Users/x/docs/b.md", v2)
    pg.locator("#copy").click(); pg.wait_for_timeout(200)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("パスの選択肢: 送る文の → の後ろも元のパスのまま", copied.endswith("→ /Users/x/docs/b.md"), copied)
    c.close()
    # ---- スマホ (1 列) ----
    m = b.new_context(viewport={"width": 360, "height": 780}, user_agent=ANDROID, has_touch=True, is_mobile=True, color_scheme="dark")
    pg = m.new_page()
    pg.on("pageerror", lambda e: print("pageerror:", e)); pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('決めること')", timeout=10000)
    pg.wait_for_timeout(400)
    pg.evaluate(f"document.querySelector('{ROW}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    hs = pg.evaluate(f"[...document.querySelectorAll('{ROW} .choice')].map((c) => c.getBoundingClientRect().height)")
    check("スマホ: 札の高さが 44px 以上", len(hs) == 3 and min(hs) >= 44, hs)
    before = pg.evaluate(BOX, ROW)
    chip(pg, C).tap(); pg.wait_for_timeout(400)
    check("スマホ: 札を押した後に焦点がひとこと欄に無い (キーボードを出さない)", pg.evaluate("document.activeElement?.tagName") != "TEXTAREA" and pg.evaluate(ON) == [C], pg.evaluate("document.activeElement?.tagName"))
    check("スマホ: ピンにしても札の位置と幅が変わらない", pg.evaluate(BOX, ROW) == before, [before, pg.evaluate(BOX, ROW)])
    if shots: frame(pg, f"{shots}/mobile.png", f"{ROW} .choices")
    m.close()
    b.close()
if shots: open(f"{shots}/steps.json", "w").write(json.dumps(steps, ensure_ascii=False))
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
