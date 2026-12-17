#!/usr/bin/env bash
# 『決めること』の行の選択肢を押して選べる選択肢ボタンの試験 (2026-12-01 user「rmvのこの選択肢の選び方、ラジオボタン見たいの仕込める？そのほうが楽。」)。
# 選択肢ボタンを押す → 選択肢ボタンに印が付くだけ (赤メモを出さない・赤メモに focus しない)、そのまま送れる。『＋ ひとこと』を押した時だけ赤メモが開き、字を足して送れる。
# 別の選択肢ボタン → 入れ替え、← → で残る、写真付きの行メモは同じ選択肢ボタンを押し直しても残る、入口で開いた赤メモを空のまま畳んでも選択は残る、
# 読み上げと引用は今と同じ字 (入口の字が混ざらない)、パスの選択肢はパスのまま、スマホ (1 列・2 列) で 44px 以上・押しても赤メモを出さない、
# 選んでも選択肢ボタンと入口が動かない、選択肢ボタンの間の隙間を押しても赤メモを開かない、スマホは一覧の形 (1 行 1 選択肢・行の幅いっぱい・入口は選んだ行の右端・長い選択肢は行の中で折り返し、下に空きを作らない)、
# 『残タスク』・番号段落・英字の項目には選択肢ボタンが出ないことを見る。切り分けの決まりそのものは test/choice-split.test.ts。
# (2026-12-01 user「ラジオボタンだけなら入力欄を出さない」「スマホ画面だと特に…選択だけでキーボードが出てきてしまうから良くないんだ」)
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/choice-chips.test.sh   (bun / uv / playwright の chromium / pillow が要る。SHOTS=<dir> で PC・スマホ (選ぶ前・後・長い選択肢)・2 列の静止画 (変わった所を赤枠) と PC・スマホの録画 (webm) と送った文を残す)
#   旧版で FAIL を見る: O=$(mktemp -d) && cp *.ts $O && git show origin/main:index.html > $O/index.html && RMV_DIR=$O bash test/choice-chips.test.sh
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
entry 100000 cccccccc <<'MD'
1\. 括弧つきの見出しの返事です。

**残タスク** (user にしてもらう作業)
ⅰ 置き場: 手元 / 共有

**決めること** (user がすべき意思決定)
ⅰ 短い: はい / いいえ

終了: NG (返事待ち: 決めること 1 つ)
MD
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
ⅳ 短い: はい / いいえ
ⅴ 長い: はい / とても長い選択肢の文字でスマホの幅では行の中で折り返して二行になる
(A) 版: 0.32.0 / 0.31.3

終了: NG (決めること待ち)
MD
last="$(ls "$STATE/history"/*.md | sort | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "${SHOTS:-}" "$RMV_DIR/ui/list.js" <<'EOF'
import io, json, os, re, sys, time
from PIL import Image, ImageDraw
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
LONG = "とても長い選択肢の文字でスマホの幅では行の中で折り返して二行になる"
ROW5 = '#reply [data-anchor="決めること-ⅴ"]'
# 札の間の隙間 (札でも入口でもない .choices の中) の座標。無ければ None
GAP = """(row) => { const s = document.querySelector(row + ' .choices'), r = s.getBoundingClientRect();
  for (let y = r.top + 1; y < r.bottom; y += 2) for (let x = r.left + 1; x < r.right; x += 2) if (document.elementFromPoint(x, y) === s) return [x, y];
  return null; }"""
READ = re.search(r"function readableText\(\) \{[\s\S]*?\n\}", open(index, encoding="utf-8").read())
READ = READ.group(0) if READ else "function readableText() { return '' }"
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
ROW = '#reply [data-anchor="決めること-ⅰ"]'
ADD = f"{ROW} .addc"
chip = lambda pg, t, row=ROW: pg.locator(f'{row} .choice[data-c="{t}"]')
# 札と入口の位置 (返事の左上から): 押す前と後で比べる
BOX = """(a) => { const [row, sel] = Array.isArray(a) ? a : [a, ':is(.choice, .addc)'], r0 = document.getElementById('reply').getBoundingClientRect();
  return [...document.querySelectorAll(row + ' ' + sel)].map((c) => { const r = c.getBoundingClientRect(); return [Math.round(r.left - r0.left), Math.round(r.top - r0.top), Math.round(r.width)]; }); }"""
ON = f"[...document.querySelectorAll('{ROW} .choice.on')].map((c) => c.dataset.c)"
KEY = f"document.querySelector('{ROW}').dataset.pin"
FIELD = "document.querySelector('.pin[data-k=\"' + " + KEY + " + '\"] textarea')"
# 欄が出ているか = そのピンの欄 (.pin) が document に付いていて見えている。焦点 = 入力を受ける要素か
OPEN = f"(() => {{ const n = document.querySelector('.pin[data-k=\"' + {KEY} + '\"]'); return !!n && n.getClientRects().length > 0; }})()"
TYPING = "!!document.activeElement?.matches('textarea, input, select, [contenteditable]:not([contenteditable=false])')"
SHOWN = f"(() => {{ const a = document.querySelector('{ADD}'); return !!a && getComputedStyle(a).visibility === 'visible'; }})()"
PHOTO = """async (k) => {  // ピンのひとこと欄へ写真を貼る (ClipboardEvent に File を載せる)
  const c = Object.assign(document.createElement('canvas'), { width: 40, height: 30 }); c.getContext('2d').fillRect(0, 0, 20, 20);
  const blob = await new Promise((r) => c.toBlob(r, 'image/png')), dt = new DataTransfer();
  dt.items.add(new File([blob], 'chip.png', { type: 'image/png' }));
  document.querySelector(`.pin[data-k="${k}"] textarea`).dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
}"""
def until(pg, js, arg=None, t=5000):  # js が真になるまで。ならなければ止めずに進み、この後の確かめに任せる
    try: pg.wait_for_function(js, arg=arg, timeout=t)
    except Exception: pass
FOCUSED = f"!!{FIELD} && document.activeElement === {FIELD}"  # 赤メモが開いて焦点が入った
def focus_on_tap(pg, selector):  # click の処理が終わった時点で、次の描画を待たずに調べる
    pg.locator(selector).evaluate("""(target) => {
      const key = target.closest('[data-pin]').dataset.pin;
      document.getElementById('reply').addEventListener('click', () => {
        const field = document.activeElement;
        window.noteFocusedOnTap = field.matches('textarea') && field.closest('#reply .pin')?.dataset.k === key;
      }, { once: true });
    }""")
    pg.locator(selector).tap()
    return pg.evaluate("window.noteFocusedOnTap")
SENT = "!drafts.has(curName()) && !sendingNotes.has(curName())"  # 送り終えて下書きが消えた
COPIED = "document.getElementById('akmsg').textContent === 'コピーしました'"
picked = lambda t, row=ROW: f"document.querySelector('{row} .choice.on')?.dataset.c === '{t}'"  # 選択肢ボタンに選んだ印が付いた
def cap(pg, text, ms=0):  # 録画の字幕 (SHOTS の時だけ)。画面の上に 1 行
    if not shots: return
    pg.evaluate("(t) => { let o = document.getElementById('__cap'); if (!o) { o = document.createElement('div'); o.id = '__cap'; o.style.cssText = 'position:fixed;left:8px;right:8px;top:8px;z-index:999;background:#000c;color:#fff;border:2px solid #ef4444;border-radius:8px;padding:8px 12px;font:600 15px/1.4 sans-serif;pointer-events:none'; document.body.append(o); } o.textContent = t; }", text)
    pg.wait_for_timeout(ms or 1800)
def uncap(pg):
    if shots: pg.evaluate("document.getElementById('__cap')?.remove()")
def frame(pg, path, sels):  # 画面を撮り、sels の要素を 1 つずつ赤い枠で囲む
    pg.mouse.move(1, 1); pg.wait_for_timeout(100)  # 押した所の hover の色を外して撮る
    uncap(pg)
    im = Image.open(io.BytesIO(pg.screenshot())).convert("RGB")
    s = im.width / pg.viewport_size["width"]; d = ImageDraw.Draw(im)
    for sel in sels:
        r = pg.evaluate("(s) => { const b = document.querySelector(s).getBoundingClientRect(); return [b.left, b.top, b.right, b.bottom]; }", sel)
        d.rectangle([(r[0] - 5) * s, (r[1] - 5) * s, (r[2] + 5) * s, (r[3] + 5) * s], outline=(239, 68, 68), width=int(3 * s))
    im.save(path)
def ctx(b, name, **kw):  # 録画は SHOTS の時だけ。閉じた後に <name>.webm へ移す
    rec = f"{shots}/.rec-{name}" if shots else None
    c = b.new_context(color_scheme="dark", record_video_dir=rec, record_video_size=kw["viewport"] if rec else None, **kw)
    pg = c.new_page(); sends = []
    pg.route("**/send", lambda r: (sends.append(json.loads(r.request.post_data)), r.fulfill(status=200, content_type="application/json", body='{"ok":true}')))
    pg.on("pageerror", lambda e: print("pageerror:", e)); pg.goto(base + "/?look=old")
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('決めること')", timeout=10000)
    pg.wait_for_timeout(400)
    def close():
        v = pg.video; c.close()
        if v: v.save_as(f"{shots}/{name}.webm"); v.delete()
    return pg, sends, close
def show_sent(pg, text):
    if not shots: return
    pg.evaluate("(t) => { const o = document.createElement('pre'); o.id = '__sent'; o.textContent = '送った文 (試験の server が受けた /send の text):\\n' + t; o.style.cssText = 'position:fixed;left:12px;right:12px;top:30%;z-index:99;background:#111;color:#eee;border:3px solid #ef4444;padding:12px;white-space:pre-wrap;font-size:15px'; document.body.append(o); }", text)
    pg.wait_for_timeout(3500); pg.evaluate("document.getElementById('__sent')?.remove()")
want0 = f"決めること-ⅰ「{QUOTE}」→ {C}"
want1 = f"決めること-ⅰ「{QUOTE}」→ {C} 足した字"
with sync_playwright() as p:
    b = p.chromium.launch()
    # ---- PC ----
    pg, sends, close = ctx(b, "pc", viewport={"width": 1400, "height": 900}, permissions=["clipboard-read", "clipboard-write"])
    check("札は『決めること』の ⅰ (3 枚)・ⅱ (2 枚)・ⅳ・ⅴ (2 枚ずつ) だけ。残タスク・番号段落の ⅰ・ⅲ (『 / 』無し)・(A) の行には出ない",
          pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.closest('[data-anchor]').dataset.anchor + ':' + c.dataset.c)")
          == [f"決めること-ⅰ:{B}", f"決めること-ⅰ:{C}", f"決めること-ⅰ:{D}", "決めること-ⅱ:/Users/x/docs/a.md", "決めること-ⅱ:/Users/x/docs/b.md", "決めること-ⅳ:はい", "決めること-ⅳ:いいえ", "決めること-ⅴ:はい", f"決めること-ⅴ:{LONG}"],
          pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.closest('[data-anchor]')?.dataset.anchor + ':' + c.dataset.c)"))
    check("推奨の印は 3-B だけ、初めはどれも選んでいない・入口も見えない",
          pg.evaluate(f"[...document.querySelectorAll('{ROW} .choice.rec')].map((c) => c.dataset.c)") == [B] and pg.evaluate(ON) == [] and pg.locator("#reply .pinned").count() == 0 and not pg.evaluate(SHOWN))
    check("札の見た目の字は『(推奨)』を除いた字", chip(pg, B).inner_text().startswith(B) and "(推奨)" not in chip(pg, B).inner_text(), chip(pg, B).inner_text())
    rt = pg.evaluate(f"() => {{ {READ}; return readableText(); }}")
    check("読み上げの文: 札の行が今と同じ全文の 1 行で入り、印の『推奨』も入口の字も足されない", LINE in rt.split("\n") and rt.count("推奨") == 3 and "ひとこと" not in rt, rt)
    cap(pg, "PC: 札を押すと、札に印が付くだけ。ひとことの欄は開かず、入力欄に焦点も移らない。", 3000)
    before = pg.evaluate(BOX, ROW)
    chip(pg, B).click(); pg.wait_for_timeout(300)
    check("札を押す → 3-B に選んだ印・行がピン、ひとことの欄は出ない", pg.evaluate(ON) == [B] and pg.locator(f"{ROW}.pinned").count() == 1 and not pg.evaluate(OPEN), [pg.evaluate(ON), pg.evaluate(OPEN)])
    check("札を押した後、焦点が入力欄に無い (document.activeElement)", not pg.evaluate(TYPING), pg.evaluate("document.activeElement?.tagName"))
    check("選んだ行に入口『＋ ひとこと』が 1 つ見え、閉じた印 (aria-pressed=false)", pg.locator(ADD).count() == 1 and pg.evaluate(SHOWN) and pg.locator(ADD).get_attribute("aria-pressed") == "false")
    check("札を押しても札と入口の位置と幅が変わらない (PC)", pg.evaluate(BOX, ROW) == before, [before, pg.evaluate(BOX, ROW)])
    cap(pg, "同じ行の別の札を押すと、選択が入れ替わる。")
    chip(pg, C).click(); pg.wait_for_timeout(300)
    check("別の札 → 印が 3-C に入れ替わり、欄は出ないまま・焦点も入力欄に無い", pg.evaluate(ON) == [C] and not pg.evaluate(OPEN) and not pg.evaluate(TYPING), [pg.evaluate(ON), pg.evaluate(OPEN)])
    check("入れ替えても札と入口の位置と幅が変わらない", pg.evaluate(BOX, ROW) == before, [before, pg.evaluate(BOX, ROW)])
    if shots: frame(pg, f"{shots}/pc.png", [f"{ROW} .choice.on", ADD])
    pg.locator("#copy").click(); until(pg, COPIED)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("コピーの文 (欄を開かずに): 『決めること-ⅰ「…」→ 3-C 今月は手で書く』", copied.split("\n")[1:] == [want0], copied)
    cap(pg, "欄を一度も開かずに、そのまま送る。")
    check("欄を開いていなくても送信ボタンが押せる", pg.locator("#send").is_enabled())
    pg.locator("#send").click(); until(pg, SENT)
    sent = sends[-1]["text"] if sends else ""
    check("送る文 (欄を開かずに): 『決めること-ⅰ「…」→ 3-C 今月は手で書く』", sent.split("\n")[1:] == [want0], sent)
    show_sent(pg, sent)
    if shots: open(f"{shots}/send-text-pc-chip.txt", "w").write(sent)
    g = pg.evaluate(GAP, ROW)
    if g: pg.mouse.click(g[0], g[1]); pg.wait_for_timeout(300)
    check("札と札の間の隙間を押す → ピンにならず、欄も開かず、焦点も入力欄に無い", g is not None and pg.locator(f"{ROW}.pinned").count() == 0 and not pg.evaluate(OPEN) and not pg.evaluate(TYPING), [g, pg.locator(f"{ROW}.pinned").count(), pg.evaluate("document.activeElement?.tagName")])
    cap(pg, "もう一度 3-C を選び、『＋ ひとこと』を押した時だけ欄が開く。")
    chip(pg, C).click(); until(pg, picked(C))
    pg.locator(ADD).click(); until(pg, FOCUSED)
    check("入口を押す → ひとことの欄が出て、そこに焦点・欄は空 (札の字を入れない)", pg.evaluate(OPEN) and pg.evaluate(f"document.activeElement === {FIELD}") and pg.evaluate(f"{FIELD}?.value") == "", [pg.evaluate(OPEN), pg.evaluate("document.activeElement?.tagName"), pg.evaluate(f"{FIELD}?.value")])
    check("入口は開いた後も同じ位置で押せる (開いた印 aria-pressed=true)", pg.evaluate(BOX, ROW) == before and pg.locator(ADD).get_attribute("aria-pressed") == "true", [before, pg.evaluate(BOX, ROW)])
    cap(pg, "欄に文字を足す。")
    pg.keyboard.type(" 足した字", delay=60 if shots else 0); pg.wait_for_timeout(200)
    check("選んだ上で字を足せる (欄には打った字だけ)", pg.evaluate(f"{FIELD}?.value") == " 足した字", pg.evaluate(f"{FIELD}?.value"))
    pg.evaluate("document.activeElement.blur()")
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('一つ前の返事')")
    pg.keyboard.press("ArrowRight"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('決めること')"); pg.wait_for_timeout(300)
    check("← → で別の返事へ行って戻っても、3-C の印と開いた欄の字が残る", pg.evaluate(ON) == [C] and pg.evaluate(OPEN) and pg.evaluate(f"{FIELD}?.value") == " 足した字", [pg.evaluate(ON), pg.evaluate(OPEN), pg.evaluate(f"{FIELD}?.value")])
    pg.locator(ADD).click(); until(pg, FOCUSED)
    check("字を足した後に入口をもう一度 → 欄は畳まず、欄に焦点が戻る (見えない字を送らない)", pg.evaluate(OPEN) and pg.evaluate(f"document.activeElement === {FIELD}"), [pg.evaluate(OPEN), pg.evaluate("document.activeElement?.tagName")])
    pg.evaluate("document.activeElement.blur()")
    cap(pg, "送る。札の字の後ろに、足した字が付く。")
    pg.locator("#send").click(); until(pg, SENT)
    sent = sends[-1]["text"] if sends else ""
    check("送る文 (字を足した行): 『決めること-ⅰ「…」→ 3-C 今月は手で書く 足した字』", sent.split("\n")[1:] == [want1], sent)
    show_sent(pg, sent)
    if shots: open(f"{shots}/send-text-pc-note.txt", "w").write(sent)
    uncap(pg)
    # 入口で開いた欄を空のまま畳む: 選択は残る。Esc (欄の外) は字のあるピンと同じく外さない
    chip(pg, B).click(); until(pg, picked(B)); pg.locator(ADD).click(); until(pg, FOCUSED)
    pg.evaluate("document.activeElement.blur()"); pg.locator(ADD).click(); until(pg, f"!{OPEN}")
    check("入口で開いた欄を空のまま入口で畳む → 欄は消え、3-B の選択とピンは残る", not pg.evaluate(OPEN) and pg.evaluate(ON) == [B] and pg.locator(f"{ROW}.pinned").count() == 1 and pg.locator(ADD).get_attribute("aria-pressed") == "false", [pg.evaluate(OPEN), pg.evaluate(ON)])
    pg.locator(ADD).click(); until(pg, FOCUSED); pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    check("開いた欄で Esc → 欄を抜けるだけ、選択とピンは残る (前と同じ)", pg.evaluate(ON) == [B] and pg.locator(f"{ROW}.pinned").count() == 1 and not pg.evaluate(TYPING), [pg.evaluate(ON), pg.evaluate("document.activeElement?.tagName")])
    pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    check("欄の外で Esc → 札で選んだピンは外さない (前と同じ: ひとことのあるピンで止まる)", pg.evaluate(ON) == [B] and pg.locator(f"{ROW}.pinned").count() == 1, pg.evaluate(ON))
    # 頭を手で直した後に別の札: 消さずに頭へ足す / 同じ札を押し直す: 頭だけ消し、字も写真も無ければピンを外す
    pg.evaluate(f"(() => {{ const f = {FIELD}; f.value = 'やっぱり'; f.dispatchEvent(new Event('input', {{ bubbles: true }})); }})()")
    chip(pg, D).click(); pg.wait_for_timeout(200)
    check("字を打った後に別の札 → 欄の字はそのまま、印が 3-D に", pg.evaluate(f"{FIELD}?.value") == "やっぱり" and pg.evaluate(ON) == [D], pg.evaluate(f"{FIELD}?.value"))
    chip(pg, D).click(); pg.wait_for_timeout(200)
    check("同じ札をもう一度 → 札の字だけ消え、打った字が残るのでピンも残る", pg.evaluate(f"{FIELD}?.value") == "やっぱり" and pg.evaluate(ON) == [] and pg.locator(f"{ROW}.pinned").count() == 1, pg.evaluate(f"{FIELD}?.value"))
    pg.evaluate(f"(() => {{ const f = {FIELD}; f.value = ''; f.dispatchEvent(new Event('input', {{ bubbles: true }})); }})()")
    chip(pg, B).click(); until(pg, picked(B)); chip(pg, B).click(); until(pg, f"!document.querySelector('{ROW}.pinned')")
    check("字も写真も無い時に同じ札をもう一度 → ピンが外れ、入口も消える", pg.locator(f"{ROW}.pinned").count() == 0 and pg.evaluate(ON) == [] and not pg.evaluate(SHOWN), pg.locator(f"{ROW}.pinned").count())
    chip(pg, B).click(); until(pg, picked(B)); pg.locator(ADD).click(); until(pg, FOCUSED)
    pg.evaluate(PHOTO, pg.evaluate(KEY))
    pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length === 1", timeout=5000)
    pg.evaluate("document.activeElement.blur()"); pg.locator(ADD).click(); pg.wait_for_timeout(200)
    check("写真を付けた欄は入口を押しても畳まない", pg.evaluate(OPEN), pg.evaluate(OPEN))
    chip(pg, B).click(); pg.wait_for_timeout(300)
    check("写真を付けたピンで同じ札をもう一度 → 札の字は消えるが、ピンと写真は残る",
          pg.locator(f"{ROW}.pinned").count() == 1 and pg.locator("#fimgs .cimg").count() == 1 and pg.evaluate(f"{FIELD}?.value") == "",
          [pg.locator(f"{ROW}.pinned").count(), pg.locator("#fimgs .cimg").count(), pg.evaluate(f"{FIELD}?.value")])
    pg.locator(f'.pin[data-k="{pg.evaluate(KEY)}"] [data-x]').click()
    row2 = '#reply [data-anchor="決めること-ⅱ"]'
    chip(pg, "/Users/x/docs/b.md", row2).click(); until(pg, picked("/Users/x/docs/b.md", row2))
    pg.locator("#copy").click(); until(pg, COPIED)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("パスの選択肢: 札の字と送る文の → の後ろが元のパスのまま", chip(pg, "/Users/x/docs/b.md", row2).inner_text() == "/Users/x/docs/b.md" and copied.endswith("→ /Users/x/docs/b.md"), copied)
    row4 = '#reply [data-anchor="決めること-ⅳ"]'
    chip(pg, "はい", row4).click(); until(pg, picked("はい", row4))
    pg.locator("#copy").click(); pg.wait_for_timeout(200)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("短い行の引用に入口の字が混ざらない: 『決めること-ⅳ「ⅳ 短い: はい / いいえ」→ はい』", copied.split("\n")[-1] == "決めること-ⅳ「ⅳ 短い: はい / いいえ」→ はい", copied)
    close()
    # ---- 括弧つきの見出し (『**決めること** (user がすべき意思決定)』) の返事 ----
    pg, sends, close = ctx(b, "paren", viewport={"width": 1400, "height": 900}, permissions=["clipboard-read", "clipboard-write"])
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('一つ前の返事')")
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('括弧つきの見出し')"); pg.wait_for_timeout(300)
    check("括弧つきの見出し: 段の区切りになり (残タスク・決めること)、札は『決めること』の ⅰ だけ、見出しの行に括弧の説明が残る",
          pg.evaluate("[...document.querySelectorAll('#reply .blk.nonum')].map((b) => b.dataset.label)") == ["残タスク", "決めること"]
          and pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.closest('[data-anchor]').dataset.anchor + ':' + c.dataset.c)") == ["決めること-ⅰ:はい", "決めること-ⅰ:いいえ"]
          and pg.evaluate("document.querySelector('#reply [data-label=\"決めること\"] .ln.head').textContent") == "決めること (user がすべき意思決定)",
          [pg.evaluate("[...document.querySelectorAll('#reply .blk')].map((b) => b.dataset.label ?? b.querySelector('.num').textContent)"), pg.evaluate("[...document.querySelectorAll('#reply .choice')].map((c) => c.dataset.c)")])
    pg.locator('#reply [data-anchor="決めること-ⅰ"] .choice[data-c="はい"]').click(); until(pg, picked("はい"))
    pg.locator("#copy").click(); until(pg, COPIED)
    copied = pg.evaluate("navigator.clipboard.readText()")
    check("括弧つきの見出し: 札を押した印が『決めること-ⅰ「ⅰ 短い: はい / いいえ」→ はい』", copied.split("\n")[1:] == ["決めること-ⅰ「ⅰ 短い: はい / いいえ」→ はい"], copied)
    close()
    # ---- スマホ (1 列): 札を押す → そのまま帯の送信で送る ----
    MOB = dict(viewport={"width": 360, "height": 780}, user_agent=ANDROID, has_touch=True, is_mobile=True)
    pg, sends, close = ctx(b, "mobile-chip-send", **MOB)
    pg.evaluate(f"document.querySelector('{ROW}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    hs = pg.evaluate(f"[...document.querySelectorAll('{ROW} .choice')].map((c) => [Math.round(c.getBoundingClientRect().height), Math.round(c.getBoundingClientRect().width)])")
    cw = pg.evaluate(f"Math.round(document.querySelector('{ROW} .choices').getBoundingClientRect().width)")
    check("スマホ: 一覧の形 = 選択肢が 1 行ずつ縦に並び、行の幅いっぱい・高さ 40px 以上", len(hs) == 3 and all(h >= 40 and w == cw for h, w in hs)
          and pg.evaluate(f"(() => {{ const t = [...document.querySelectorAll('{ROW} .choice')].map((c) => c.getBoundingClientRect().top); return t[0] < t[1] && t[1] < t[2]; }})()"), [hs, cw])
    check("スマホ: 選ぶ前は入口が場所を取らない", pg.evaluate(f"getComputedStyle(document.querySelector('{ADD}')).display") == "none")
    hbefore = pg.evaluate(f"document.querySelector('{ROW} .choices').getBoundingClientRect().height")
    if shots: frame(pg, f"{shots}/mobile-before.png", [f"{ROW} .choices"])
    cap(pg, "スマホ: 札を押す。欄は出ず、キーボードも出ない (入力欄に焦点が無い)。", 2600)
    before = pg.evaluate(BOX, [ROW, ".choice"])
    chip(pg, C).tap(); pg.wait_for_timeout(400)
    check("スマホ: 札を押した後に焦点が入力欄に無く、ひとことの欄も出ない", not pg.evaluate(TYPING) and not pg.evaluate(OPEN) and pg.evaluate(ON) == [C], [pg.evaluate("document.activeElement?.tagName"), pg.evaluate(OPEN)])
    check("スマホ: 選んでも選択肢の行の位置と幅、一覧の高さが変わらない", pg.evaluate(BOX, [ROW, ".choice"]) == before and pg.evaluate(f"document.querySelector('{ROW} .choices').getBoundingClientRect().height") == hbefore, [before, pg.evaluate(BOX, [ROW, ".choice"])])
    ab = pg.evaluate(f"(() => {{ const a = document.querySelector('{ADD}').getBoundingClientRect(), c = document.querySelector('{ROW} .choice.on').getBoundingClientRect(); return [a.right - c.right, a.top >= c.top - 1 && a.bottom <= c.bottom + 1, Math.round(a.width)]; }})()")
    check("スマホ: 入口は選んだ行の右端に重なる", abs(ab[0]) <= 1 and ab[1] and ab[2] > 0, ab)
    check("スマホ: 選んだ行は丸印が塗られ、左の赤線と薄い赤の地", pg.evaluate(f"(() => {{ const c = document.querySelector('{ROW} .choice.on'), s = getComputedStyle(c); return s.boxShadow.includes('inset') && s.backgroundColor !== 'rgba(0, 0, 0, 0)' && getComputedStyle(c, '::before').backgroundImage.includes('radial'); }})()"))
    check("スマホ: 入口が見え、下の帯に送信がある", pg.evaluate(SHOWN) and pg.locator("#dsend").is_visible() and pg.locator("#dsend").is_enabled())
    if shots: frame(pg, f"{shots}/mobile.png", [f"{ROW} .choice.on", ADD])
    pg.evaluate(f"document.querySelector('{ROW5}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    h5 = pg.evaluate(f"document.querySelector('{ROW5} .choices').getBoundingClientRect().height")
    chip(pg, LONG, ROW5).tap(); pg.wait_for_timeout(300)
    lh = pg.evaluate(f"(() => {{ const c = document.querySelector('{ROW5} .choice.on'), a = document.querySelector('{ROW5} .addc').getBoundingClientRect(), r = c.getBoundingClientRect(); return [Math.round(r.height), a.right <= r.right + 1 && a.top >= r.top - 1, document.querySelector('{ROW5} .choices').getBoundingClientRect().height]; }})()")
    check("スマホ: 長い選択肢は行の中で折り返し、選んでも一覧の下に空きが増えない (入口は行の中)", lh[0] >= 50 and lh[1] and lh[2] == h5, [lh, h5])
    if shots: frame(pg, f"{shots}/mobile-long.png", [f"{ROW5} .choice.on", f"{ROW5} .addc"])
    chip(pg, LONG, ROW5).tap(); until(pg, f"!document.querySelector('{ROW5} .choice.on')")
    pg.evaluate(f"document.querySelector('{ROW}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    cap(pg, "そのまま下の帯の送信を押す。")
    pg.locator("#dsend").tap(); until(pg, SENT)
    sent = sends[-1]["text"] if sends else ""
    check("スマホ: 欄を開かずに送る文が『決めること-ⅰ「…」→ 3-C 今月は手で書く』", sent.split("\n")[1:] == [want0], sent)
    show_sent(pg, sent)
    close()
    # ---- スマホ (1 列): 札を押す → 入口を押す → 入力して送る ----
    pg, sends, close = ctx(b, "mobile-gap", **MOB)
    pg.evaluate(f"document.querySelector('{ROW} .choices').dispatchEvent(new MouseEvent('click', {{ bubbles: true }}))"); pg.wait_for_timeout(300)
    check("スマホ: 札の並び (札でない所) を押しても、ピンにならず欄も開かない", pg.locator(f"{ROW}.pinned").count() == 0 and not pg.evaluate(OPEN) and not pg.evaluate(TYPING), [pg.locator(f"{ROW}.pinned").count(), pg.evaluate("document.activeElement?.tagName")])
    check("スマホ: 行を押した click の中で段の下の赤メモに焦点", focus_on_tap(pg, '#reply [data-anchor="1-ⅰ"]'))
    close()
    pg, sends, close = ctx(b, "mobile-note-send", **MOB)
    pg.evaluate(f"document.querySelector('{ROW}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    cap(pg, "スマホ: 札を押してから『＋ ひとこと』を押した時だけ、欄が開く。", 2600)
    chip(pg, C).tap(); pg.wait_for_timeout(400)
    check("スマホ: 入口を押す前は欄が無い", not pg.evaluate(OPEN))
    check("スマホ: 『＋ ひとこと』を押した click の中で段の下の赤メモに焦点", focus_on_tap(pg, ADD))
    until(pg, FOCUSED)
    check("スマホ: 入口を押す → 段の下に欄が出て、そこに焦点", pg.evaluate(OPEN) and pg.evaluate(f"document.activeElement === {FIELD}"), [pg.evaluate(OPEN), pg.evaluate("document.activeElement?.tagName")])
    cap(pg, "文字を足して、送信を押す。")
    pg.keyboard.type(" 足した字", delay=60 if shots else 0); pg.wait_for_timeout(200)
    pg.locator("#dsend").tap(); until(pg, SENT)
    sent = sends[-1]["text"] if sends else ""
    check("スマホ: 字を足して送る文が『決めること-ⅰ「…」→ 3-C 今月は手で書く 足した字』", sent.split("\n")[1:] == [want1], sent)
    show_sent(pg, sent)
    close()
    # ---- スマホ (2 列、Fold を開いた幅) ----
    pg, sends, close = ctx(b, "split", viewport={"width": 840, "height": 1100}, user_agent=ANDROID, has_touch=True, is_mobile=True)
    check("2 列: 幅 840 で split になっている", pg.evaluate("document.documentElement.classList.contains('split')"))
    pg.evaluate(f"document.querySelector('{ROW}').scrollIntoView({{ block: 'center' }})"); pg.wait_for_timeout(200)
    chip(pg, C).tap(); pg.wait_for_timeout(400)
    check("2 列: 札を押しても欄が出ず焦点も入力欄に無い、送信は押せる", not pg.evaluate(TYPING) and not pg.evaluate(OPEN) and pg.evaluate(ON) == [C] and pg.locator("#send").is_enabled(), [pg.evaluate("document.activeElement?.tagName"), pg.evaluate(OPEN)])
    if shots: frame(pg, f"{shots}/split.png", [f"{ROW} .choice.on", ADD])
    close()
    b.close()
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
