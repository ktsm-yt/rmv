#!/usr/bin/env bash
# 閉じたスマホの段の下の行メモ: 空の赤メモ・サイドボタン・添付ボタンが 1 行に並び、字が増えた時だけ赤メモが下へ伸びる。
# 本物の state・herdr・Orca・走っている Claude は見ない (RMV_STATE_DIR を一時領域へ、orca / herdr / ps は差し替え)。送信は押さない。
# 中身に合わせて伸びる指定 (field-sizing) の無いブラウザは 2 通りで真似る: Firefox は設定で機能そのものを切る / Chromium は切る設定が効かないので、対応の判定と CSS をページの側で上書きする。
# 実行: bash test/mobile-note-row.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意: 無ければ SKIP)
#   RMV_DIR=<dir> で server.ts + index.html の置き場を差し替えられる (旧版に当てると FAIL = negative control)
#   SHOTS=<dir> で各状態の画面を保存する
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history" "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
N="20261219T100000000-aaaaaaaa"
printf '1\\. 見本の 1 つ目の段です。\n\n2\\. 見本の 2 つ目の段です。ここに行メモを付けます。\n\n3\\. 見本の 3 つ目の段です。\n\n**見出しの長い見本の報告です**\n\n見出しの下の段落です。\n\nⅰ 見出しの下の項目です。\n\n終了: OK\n' > "$STATE/history/$N.md"
printf '{"cwd":"/tmp/rmv-fixture/alpha","session_id":"aaaaaaaa","ts":"2026-12-19T10:00:00+09:00","name":"%s.md","terminal":"term_a","prompt":"見本"}\n' "$N" > "$STATE/history/$N.json"
cp "$STATE/history/$N.md" "$STATE/latest.html"; cp "$STATE/history/$N.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --quiet --with playwright python - "$BASE" "${SHOTS:-}" "$TMP" <<'PY'
import base64, json, sys
from playwright.sync_api import TimeoutError as PWTimeout, sync_playwright
base, shots, tmp = sys.argv[1:4]
UA = {"chromium": "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36",
      "firefox": "Mozilla/5.0 (Android 16; Mobile; rv:140.0) Gecko/140.0 Firefox/140.0"}
PNG = f"{tmp}/dummy.png"
open(PNG, "wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
LONG = "空の時は 1 行のまま、字が増えて収まらなくなった時だけ下へ伸びて、書いた文が全部見えることを確かめるための長い見本の文です。"
n = fail = 0
def check(label, cond, got=""):
    global n, fail
    n += 1
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
GEO = """() => {
  const pin = document.querySelector('#reply .pin');
  const box = (e) => { const b = e.getBoundingClientRect(); return { l: b.left, r: b.right, t: b.top, b: b.bottom, w: b.width, h: b.height, hit: e.contains(document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2)) }; };
  const text = pin.querySelector('textarea');
  return { height: getComputedStyle(pin).height, pin: box(pin), text: box(text), side: box(pin.querySelector('.ps')), clip: box(pin.querySelector('.pa')),
    font: getComputedStyle(text).fontSize, hidden: text.scrollHeight - text.clientHeight, count: pin.querySelector('.pa').textContent, pageOver: document.documentElement.scrollWidth - innerWidth };
}"""
def in_row(g):  # 左から 赤メモ・サイドボタン・添付ボタン。下端が揃い、重ならず、行メモの枠と画面からはみ出さない
    a, b, c, p = g["text"], g["side"], g["clip"], g["pin"]
    return (a["r"] <= b["l"] + .5 and b["r"] <= c["l"] + .5 and abs(a["b"] - b["b"]) <= 1 and abs(b["b"] - c["b"]) <= 1
            and a["l"] >= p["l"] and c["r"] <= p["r"] and min(x["t"] for x in (a, b, c)) >= p["t"] and max(x["b"] for x in (a, b, c)) <= p["b"] and g["pageOver"] <= 0)
def usable(g): return g["font"] == "16px" and all(g[k]["w"] >= 43.99 and g[k]["h"] >= 43.99 and g[k]["hit"] for k in ("side", "clip"))
brief = lambda g: {k: ({x: round(v[x], 1) if isinstance(v[x], float) else v[x] for x in ("l", "r", "t", "b", "w", "h", "hit")} if isinstance(v, dict) else v) for k, v in g.items()}
def shot(pg, name):
    if shots: pg.screenshot(path=f"{shots}/{name}.png")
# Chromium 用: 対応の判定を偽にし、伸びる指定を打ち消す (機能そのものは切れていない)
NO_GROW = """(() => {
  const real = CSS.supports.bind(CSS);
  CSS.supports = (...a) => a.join(':').includes('field-sizing') ? false : real(...a);
  const put = () => document.head.append(Object.assign(document.createElement('style'), { textContent: 'textarea { field-sizing: fixed !important }' }));
  document.head ? put() : new MutationObserver((_, o) => { if (document.head) { o.disconnect(); put(); } }).observe(document, { childList: true, subtree: true });
})()"""
# rmv の外の素の欄に長い字を入れ、ブラウザが自分で伸ばすかを見る
PROBE = """(text) => {
  const t = document.createElement('textarea'); t.rows = 1; t.style.cssText = 'position:fixed;width:100px;field-sizing:content'; document.body.append(t);
  const before = t.offsetHeight; t.value = text; const after = t.offsetHeight; t.remove();
  return { supports: CSS.supports('field-sizing', 'content'), before, after };
}"""
def tests(b, name, grows=True):
    for w in (360, 555, 624):  # 閉じた Fold: 狭い近似 / Soul・Chrome / Waterfox (ui/mode.js の実測)
        tag = name if grows else f"{name}-nogrow"
        at = f"{name} {b.version}{'' if grows else ' 自動で伸びない設定'} 幅 {w}"
        opt = {"is_mobile": True} if name == "chromium" else {}  # firefox は is_mobile を受けない。rmv は UA だけでスマホの並びにする
        c = b.new_context(viewport={"width": w, "height": 860}, device_scale_factor=2, color_scheme="dark", user_agent=UA[name], has_touch=True, **opt)
        if not grows and name == "chromium": c.add_init_script(NO_GROW)
        pg = c.new_page(); pg.goto(base)
        pr = pg.evaluate(PROBE, LONG); print(f"     {at} 素の欄:", json.dumps(pr))
        check(f"前提 {at}: ブラウザの対応判定と自動の伸びが両方とも{'有効' if grows else '無効'}", pr["supports"] == grows and (pr["after"] > pr["before"]) == grows, pr)
        pg.locator('#reply [data-anchor="2"] > .num').tap()
        memo = pg.locator("#reply .pin textarea"); memo.wait_for(state="visible")
        pg.evaluate("document.fonts.ready")
        empty = g = pg.evaluate(GEO); shot(pg, f"{tag}-{w}-empty")
        print("     " + at, json.dumps({k: [round(g[k]["w"], 1), round(g[k]["h"], 1)] for k in ("pin", "text", "side", "clip")}))
        check(f"例1・例3 {at}: 空の赤メモ・サイドボタン・添付ボタンが横 1 列で、枠の高さ 64px 以下", in_row(g) and g["pin"]["h"] <= 64, brief(g))
        check(f"例4 {at}: 両ボタンは 44px 以上で押せ、赤メモの字は 16px", usable(g), brief(g))
        memo.fill("見本の一言"); g = pg.evaluate(GEO)
        check(f"例1 {at}: 1 行に収まる字では高さが変わらない", in_row(g) and g["pin"]["h"] == empty["pin"]["h"], brief(g))
        memo.fill(LONG); g = pg.evaluate(GEO); shot(pg, f"{tag}-{w}-long")
        check(f"例2・例3 {at}: 長い字で赤メモが下に伸びて全文が見え、両ボタンは下端揃えの横並びのまま", in_row(g) and g["pin"]["t"] == empty["pin"]["t"] and g["text"]["h"] > empty["text"]["h"] + 10 and g["hidden"] <= 0 and usable(g), brief(g))
        check(f"例2 {at}: 高さを書き込むのは自動で伸びない時だけ", bool(pg.evaluate("document.querySelector('#reply .pin textarea').style.height")) != grows)
        memo.fill("長い文\n" * 60); g = pg.evaluate(GEO)
        check(f"例2 {at}: とても長い字は画面の高さの 40% で止まり、欄の中で送れる", abs(g["text"]["h"] - 860 * .4) <= 1 and g["hidden"] > 0 and in_row(g), brief(g))
        memo.fill(""); g = pg.evaluate(GEO)
        check(f"例1 {at}: 字を消すと 1 行の高さに戻る", g["pin"]["h"] == empty["pin"]["h"], brief(g))
        memo.press_sequentially("一"); memo.press("Enter"); memo.press_sequentially("二"); g = pg.evaluate(GEO)
        check(f"例4 {at}: Enter で改行し、2 行とも見える", memo.input_value() == "一\n二" and g["text"]["h"] > empty["text"]["h"] + 10 and g["hidden"] <= 0 and in_row(g), (memo.input_value(), brief(g)))
        memo.fill("")
        for k in range(1, 11):  # 件数が 2 桁でも 1 列
            try:
                with pg.expect_file_chooser(timeout=5000) as fc: pg.locator("#reply .pin .pa").tap()
                fc.value.set_files(PNG)
            except PWTimeout:  # playwright の firefox は、rmv が選択欄を開いても知らせを約 250 回に 1 回落とす (変更前の版でも同じ)。押した行メモは rmv が覚えているので、欄へ直接渡す (押せていなければ下の件数で落ちる)
                print(f"     {at} 添付 {k}: 選択欄の知らせが来ないので直接渡す"); pg.locator("#ffile").set_input_files(PNG)
            pg.wait_for_function("k => document.querySelector('#reply .pin .pa').textContent.includes(String(k))", arg=k)
            if k in (1, 10):
                g = pg.evaluate(GEO); shot(pg, f"{tag}-{w}-attached{k}")
                check(f"例3 {at}: 添付件数 {k} 付きでも横 1 列・64px 以下・44px 以上", in_row(g) and g["pin"]["h"] <= 64 and usable(g), brief(g))
        if name == "chromium":  # 日本語の変換の模擬 (CDP)。実機のキーボードは通らない
            memo.focus(); ime = c.new_cdp_session(pg)
            pg.evaluate("window.memoNode = document.querySelector('#reply .pin textarea')")
            for s in ("p", "ぱ", "ぱs", "ぱす"): ime.send("Input.imeSetComposition", {"text": s, "selectionStart": len(s), "selectionEnd": len(s)}); pg.wait_for_timeout(60)
            ime.send("Input.insertText", {"text": "パス"}); pg.wait_for_timeout(60)
            done = memo.input_value()
            ime.send("Input.imeSetComposition", {"text": LONG, "selectionStart": len(LONG), "selectionEnd": len(LONG)}); pg.wait_for_timeout(60); g = pg.evaluate(GEO)
            check(f"例2 {at}: 変換中 (模擬) の長い字でも赤メモが伸びる", g["text"]["h"] > empty["text"]["h"] + 10 and g["hidden"] <= 0 and in_row(g), brief(g))
            ime.send("Input.imeSetComposition", {"text": "", "selectionStart": 0, "selectionEnd": 0}); pg.wait_for_timeout(60)
            check(f"日本語の変換 (模擬) {at}: 変換中の字が混ざらず、同じ欄のまま", done == memo.input_value() == "パス" and pg.evaluate("document.querySelector('#reply .pin textarea') === window.memoNode && document.activeElement === window.memoNode"), (done, memo.input_value()))
        memo.fill(""); pg.evaluate("sessionStorage.clear()"); pg.reload()  # スマホの行メモは読み直しても戻るので消しておく。長い見出しの下の行。薄い字『番号 へのひとこと』が欄の幅より長い
        pg.locator("#reply [data-anchor$='-ⅰ']").get_by_text("見出しの下の項目です").tap()
        memo.wait_for(state="visible"); g = pg.evaluate(GEO); shot(pg, f"{tag}-{w}-long-label")
        # 高さは計算後の値で比べる。Firefox の矩形は、同じ高さでも縦の位置が違うと 0.00002px ずれる
        check(f"例1 {at}: 番号が長い行でも、空の赤メモは 1 行の高さ", len(memo.get_attribute("placeholder")) > 18 and in_row(g) and g["height"] == empty["height"], (memo.get_attribute("placeholder"), brief(g)))
        memo.fill(LONG); g = pg.evaluate(GEO); shot(pg, f"{tag}-{w}-long-label-text")
        check(f"例2 {at}: 番号が長い行でも、入力した字は切れずに折り返して全文が見える", in_row(g) and g["hidden"] <= 0 and g["text"]["h"] > empty["text"]["h"] + 10 and memo.evaluate("e => getComputedStyle(e).whiteSpace") == "pre-wrap", brief(g))
        pg.evaluate("async (md) => { await show(md, cur); await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))); }", open(f"{tmp}/state/latest.html").read()); g = pg.evaluate(GEO)
        check(f"例2 {at}: 書いたまま返事が描き直されても全文が見える", memo.input_value() == LONG and in_row(g) and g["hidden"] <= 0, brief(g))
        pg.set_viewport_size({"width": w, "height": 420}); pg.wait_for_timeout(200)  # 返事のいちばん下で打つ。高さを測る間に本文エリアが上へ戻ると、打っている行が隠れる
        memo.press("End"); pg.evaluate("document.querySelector('main').scrollTop = 1e6"); pg.wait_for_timeout(100)
        top = pg.evaluate("document.querySelector('main').scrollTop"); memo.press_sequentially("字"); pg.wait_for_timeout(100); now = pg.evaluate("document.querySelector('main').scrollTop")
        check(f"例2 {at}: 返事のいちばん下で打っても、本文の位置が上へ戻らない", top > 0 and now >= top - 1, (top, now))
        memo.fill(LONG)
        pg.set_viewport_size({"width": 340, "height": 860}); pg.wait_for_timeout(200); g = pg.evaluate(GEO)
        check(f"例2 {at}: 書いたまま幅が 340 に縮んでも全文が見える", in_row(g) and g["hidden"] <= 0, brief(g))
        pg.set_viewport_size({"width": 821, "height": 860}); wide = pg.locator("#pins .pin textarea"); wide.wait_for(state="attached")
        check(f"例4 {at}: Fold を開いて右パネルへ移ると、書き込んだ高さが残らない", wide.evaluate("e => e.style.height") == "" and wide.input_value() == LONG, wide.evaluate("e => e.style.height"))
        pg.set_viewport_size({"width": w, "height": 860}); memo.wait_for(state="visible"); pg.wait_for_timeout(200); g = pg.evaluate(GEO)
        check(f"例2 {at}: 閉じて段の下へ戻ると、また全文が見える", in_row(g) and g["hidden"] <= 0 and g["text"]["h"] > empty["text"]["h"] + 10, brief(g))
        c.close()
with sync_playwright() as p:
    b = p.chromium.launch(); tests(b, "chromium"); tests(b, "chromium", grows=False); b.close()
    try: fb = p.firefox.launch()
    except Exception as e: fb = None; print(f"SKIP firefox ({str(e).splitlines()[0][:80]})")
    if fb:
        tests(fb, "firefox"); fb.close()
        fb = p.firefox.launch(firefox_user_prefs={"layout.css.field-sizing.enabled": False}); tests(fb, "firefox", grows=False); fb.close()
print(f"checked {n} cases, failed {fail}")
sys.exit(1 if fail or n == 0 else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
