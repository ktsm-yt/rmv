#!/usr/bin/env bash
# 開いた Fold で行メモを付けている間も、右パネルに送信先リストが残る (R-101)。
# 本物の state・herdr・Orca・走っている Claude は見ない (RMV_STATE_DIR を一時領域へ、orca / herdr / ps は差し替え)。送信・許可は押さない。
# 実行: bash test/fold-note-list.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意: 無ければ SKIP)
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
for i in 1 2 3 4 5 6 7 8; do # 会話 8 つ。一番新しい 8 番に、行メモを付ける段と選択肢ボタンを置く
  N="20261219T10000${i}000-$i$i$i$i$i$i$i$i"
  { for k in $(seq 1 12); do printf '%s\\. 見本の会話 %s の %s つ目の段です。\n\n' "$k" "$i" "$k"; done
    printf '**決めること**\nⅰ 色はどうするか: 赤 / 青 (推奨)\n話題: 見本\n終了: NG (返事待ち: 決めること 1 つ)\n'; } > "$STATE/history/$N.md"
  printf '{"cwd":"/tmp/rmv-fixture/work%s","session_id":"%s","ts":"2026-12-19T10:00:0%s+09:00","name":"%s.md","terminal":"term_%s","prompt":"見本"}\n' "$i" "$i$i$i$i$i$i$i$i" "$i" "$N" "$i" > "$STATE/history/$N.json"
done
cp "$STATE/history/$N.md" "$STATE/latest.html"; cp "$STATE/history/$N.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --quiet --with playwright python - "$BASE" "${SHOTS:-}" "$STATE" <<'PY'
import base64, json, os, sys, time
from playwright.sync_api import sync_playwright
base, shots, state = sys.argv[1:4]
UA = {"chromium": "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36",
      "firefox": "Mozilla/5.0 (Android 16; Mobile; rv:140.0) Gecko/140.0 Firefox/140.0"}
PNG = f"{state}/dummy.png"
open(PNG, "wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
DOCK = ("#mobile-images", "#mobile-history", "#dpen", "#chead", "#ptoggle")
n = fail = 0
def check(label, cond, got=""):
    global n, fail
    n += 1
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
# hit = その部品の中央を押すと本当にその部品に当たる (画面の外・別の部品の下なら false)
GEO = """(dock) => {
  const box = (q) => { const e = typeof q === 'string' ? document.querySelector(q) : q; if (!e?.checkVisibility()) return null; const b = e.getBoundingClientRect();
    return b.width && b.height ? { l: b.left, t: b.top, r: b.right, b: b.bottom, hit: e.contains(document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2)) } : null; };
  const list = box('#cchips'), pins = document.querySelector('#pins');
  return { list, rows: list ? [...document.querySelectorAll('#cchips .chip')].map(box).filter(c => c.t >= list.t - 1 && c.b <= list.b + 1).length : 0,
    tray: box('#tray'), free: box('#free'), send: box('#send'), perm: box('#tstat .trow button'), dock: dock.map(box), kbd: document.documentElement.classList.contains('kbd'),
    notes: pins.childElementCount, seen: [...pins.children].map(box).filter(c => c?.hit).length, scroll: pins.scrollHeight - pins.clientHeight };
}"""
# 行メモ k 番が全部見えて押せる: 枠の 4 隅の内側と字の欄の中央が、どれもその行メモに当たる (一部だけ見えている・別の部品の下なら false)
NOTE = """(k) => { const e = document.querySelectorAll('#pins .pin')[k], ta = e.querySelector('textarea'), b = e.getBoundingClientRect(), t = ta.getBoundingClientRect();
  return [[b.left + 8, b.top + 3], [b.right - 8, b.top + 3], [b.left + 8, b.bottom - 3], [b.right - 8, b.bottom - 3]].every(([x, y]) => e.contains(document.elementFromPoint(x, y)))
    && document.elementFromPoint(t.left + t.width / 2, t.top + t.height / 2) === ta; }"""
# 行メモ k 番の字を書く欄が全部見えて押せる: 欄の 4 隅の内側と中央が、どれもその欄に当たる (行メモの枠の残りは見えなくてよい)
FIELD = """(k) => { const e = document.querySelectorAll('#pins .pin textarea')[k], b = e.getBoundingClientRect();
  return [[b.left + 6, b.top + 4], [b.right - 6, b.top + 4], [b.left + 6, b.bottom - 4], [b.right - 6, b.bottom - 4], [b.left + b.width / 2, b.top + b.height / 2]].every(([x, y]) => document.elementFromPoint(x, y) === e); }"""
# 行メモの列が止まるまで待つ (0.3 秒続けて同じ位置)。決まった時間だけ待つと、遅い機械では送っている途中を見る
STILL = """() => new Promise(done => { const p = document.querySelector('#pins'); let top = p.scrollTop, t = performance.now(); const end = t + 5000;
  const f = () => { const now = performance.now(); if (p.scrollTop !== top) { top = p.scrollTop; t = now; } now - t >= 300 || now > end ? done() : requestAnimationFrame(f); }; f(); })"""
def perm(ids): # 会話 ids の端末に許可待ちを置く
    for i in range(1, 9):
        f = f"{state}/perm/term_{i}.json"
        if i in ids: open(f, "w").write(json.dumps({"id": f"p{i}", "tool": "Bash", "detail": "git status", "ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "terminal": f"term_{i}"}))
        elif os.path.exists(f): os.remove(f)
def tests(b, name):
    def page(w=821, h=900):
        opt = {"is_mobile": True} if name == "chromium" else {}  # firefox は is_mobile を受けない。rmv は UA だけでスマホの並びにする
        c = b.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme="dark", user_agent=UA[name], has_touch=True, **opt)
        pg = c.new_page(); pg.route("**/paste", lambda r: r.fulfill(status=200, body=json.dumps({"path": PNG}), content_type="application/json"))
        pg.goto(base); pg.locator("#reply .choice").first.wait_for(); pg.wait_for_function("document.querySelectorAll('#cchips .chip').length === 8"); pg.evaluate("document.fonts.ready")
        return pg
    geo = lambda pg: (pg.wait_for_timeout(250), pg.evaluate(GEO, DOCK))[1]
    blur = lambda pg: pg.evaluate("document.activeElement?.blur()")
    def num(pg, k): pg.locator(f'#reply [data-anchor="{k}"] > .num').tap()
    def shot(pg, s):
        if shots: pg.screenshot(path=f"{shots}/{name}-{s}.png")
    def same(a, b, keys="ltr"): return bool(a and b) and all(abs(a[k] - b[k]) <= 1 for k in keys)  # 左・上・右
    usable = lambda g: all(g[k] and g[k]["hit"] for k in ("free", "send")) and g["tray"]["b"] <= g["dock"][0]["t"]
    at = f"{name} {b.version}"
    # 例 1: 選択肢ボタン。パネル入力欄を開いている時と畳んでいる時
    for closed in (False, True):
        pg = page(); how = "畳んで" if closed else "開いて"
        if closed: pg.locator("#ctoggle").tap()
        before = geo(pg); shot(pg, f"ex1-{int(closed)}-none")
        pg.locator("#reply .choice").first.tap(); g = geo(pg); shot(pg, f"ex1-{int(closed)}-choice")
        check(f"例1 {at} パネル入力欄を{how}いて選択肢ボタンを押す: 送信先リストは左・上・右が同じまま 8 行とも見え、まとめ送信枠はその下",
              same(before["list"], g["list"]) and g["rows"] == 8 and g["tray"] and g["list"]["b"] <= g["tray"]["t"] and usable(g), (before["list"], g))
        check(f"例1 {at} パネル入力欄を{how}いて: スマホ下部バーの 5 つは動かない", all(same(x, y, "ltrb") for x, y in zip(before["dock"], g["dock"])), (before["dock"], g["dock"]))
        pg.context.close()
    # 例 2: 赤メモと、別の会話との往復
    pg = page(); before = geo(pg)
    num(pg, 2); memo = pg.locator("#pins .pin textarea"); memo.fill("見本の赤メモ"); pg.locator("#free").fill("見本の全体メモ"); g = geo(pg); shot(pg, "ex2-memo")
    check(f"例2 {at}: 赤メモを出して書いている間も (焦点があっても) 一覧は同じ位置で、行メモも見える", same(before["list"], g["list"]) and g["rows"] >= 3 and g["seen"] == 1 and usable(g), (before["list"], g))
    row = lambda i: pg.locator(f'#cchips .chip[data-s="term_{i}"]')
    if row(5).is_visible():
        row(5).tap(); pg.wait_for_function("document.querySelector('#reply').textContent.includes('見本の会話 5 ')"); g = geo(pg); shot(pg, "ex2-other")
        check(f"例2 {at}: 一覧の行を押すと別の会話へ移る (行メモは付いてこず、一覧は同じ位置)", g["notes"] == 0 and not g["tray"] and same(before["list"], g["list"]), g)
        row(8).tap(); pg.wait_for_function("document.querySelector('#reply').textContent.includes('見本の会話 8 ')"); g = geo(pg); shot(pg, "ex2-return")
        check(f"例2 {at}: 戻ると行メモと書いた字が残る", g["notes"] == 1 and memo.input_value() == "見本の赤メモ" and pg.locator("#free").input_value() == "見本の全体メモ" and same(before["list"], g["list"]), g)
    else: check(f"例2 {at}: 一覧の行を押して別の会話へ移り、戻る", False, "一覧が無い")
    if name == "chromium":  # 日本語の変換の模擬 (CDP)。実機のキーボードは通らない
        memo.fill(""); memo.focus(); ime = pg.context.new_cdp_session(pg); pg.evaluate("window.memoNode = document.activeElement")
        for s in ("p", "ぱ", "ぱs", "ぱす"): ime.send("Input.imeSetComposition", {"text": s, "selectionStart": len(s), "selectionEnd": len(s)}); pg.wait_for_timeout(60)
        ime.send("Input.insertText", {"text": "パス"}); pg.wait_for_timeout(60)
        check(f"日本語の変換 (模擬) {at}: 変換中の字が混ざらず、同じ欄のまま", memo.input_value() == "パス" and pg.evaluate("document.activeElement === window.memoNode"), memo.input_value())
    pg.context.close()
    # 例 3: 行メモ 12 件。縦の Fold と、横にした時の近似
    for w, h in ((821, 900), (1006, 700), (821, 600)):
        pg = page(w, h); before = geo(pg)
        for k in range(1, 13): num(pg, k)
        blur(pg); g = geo(pg); shot(pg, f"ex3-{h}")
        print(f"     {at} {w}x{h} 行メモ {g['notes']} 件: 一覧 {round(g['list']['b'] - g['list']['t']) if g['list'] else 0}px・{g['rows']} 行、見えている行メモ {g['seen']} 件")
        check(f"例3 {at} {w}x{h}: 行メモ 12 件でも一覧が 3 行残り、位置は同じ。行メモの列がスクロールする", g["notes"] == 12 and g["rows"] == 3 and same(before["list"], g["list"]) and g["scroll"] > 0 and g["seen"] >= 1, g)
        ok = []
        for k in (0, 11):  # 最初と最後の行メモまで送れて、その間も送信は見えたまま
            pg.locator("#pins .pin").nth(k).evaluate("e => e.scrollIntoView({ block: 'nearest' })"); x = geo(pg)
            ok.append(usable(x) and pg.locator("#pins .pin textarea").nth(k).evaluate("e => { const b = e.getBoundingClientRect(); return document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2) === e; }"))
        check(f"例3 {at} {w}x{h}: 最初と最後の行メモへ送れて、全体メモ欄と送信ボタンは見えて押せる", all(ok) and usable(g), (ok, g))
        pg.context.close()
    for notes, photos in ((2, 0), (1, 5)):  # 少ない時: 空きが余っているのに、行メモや写真が途中で切れない
        pg = page(); before = geo(pg)
        for k in range(1, notes + 1): num(pg, k)
        if photos:
            with pg.expect_file_chooser() as fc: pg.locator("#tray .row #fattach").tap()
            fc.value.set_files([PNG] * photos); pg.wait_for_function("n => document.querySelectorAll('#fimgs .cimg').length === n", arg=photos)
        blur(pg); g = geo(pg); shot(pg, f"ex3-few-{notes}-{photos}")
        cut = pg.evaluate("['#pins', '#fimgs'].map(q => document.querySelector(q)).map(e => e.scrollHeight - e.clientHeight)")
        check(f"例3 {at} 821x900: 行メモ {notes} 件・写真 {photos} 枚なら全部見えて、一覧も 3 行以上残る", g["notes"] == notes and max(cut) <= 1 and g["rows"] >= 3 and same(before["list"], g["list"]) and usable(g), (f"切れている高さ {cut}", g))
        pg.context.close()
    for w, h in ((821, 900), (1006, 700), (821, 600)):  # 許可待ち 5 件・写真 10 枚・行メモ 12 件。空きが足りないので一覧を 3 行未満に縮める
        perm(range(1, 6)); pg = page(w, h); pg.locator("#tstat .trow").nth(4).wait_for()
        for k in range(1, 13): num(pg, k)
        with pg.expect_file_chooser() as fc: pg.locator("#tray .row #fattach").tap()
        fc.value.set_files([PNG] * 10); pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length === 10")
        blur(pg); g = geo(pg); shot(pg, f"ex3-crowded-{h}")
        # 821x600 は許可待ちと送信まわりを除いた空きが 61px で、94px の行メモは全部は入らない。字を書く欄が全部見えて押せればよい
        see, part = (NOTE, "行メモ") if h > 600 else (FIELD, "行メモの入力欄")
        seen = [k + 1 for k in range(12) if pg.evaluate(see, k)]
        check(f"例3 {at} {w}x{h}: 許可待ち 5 件と写真 10 枚が重なっても、{part}が 1 件は全部見えて押せる", g["notes"] == 12 and len(seen) >= 1, (f"全部見えている{part} {seen}", g))
        pin = pg.locator("#pins").bounding_box(); reached, ok = set(seen), True
        if pin and pin["height"] >= 1:  # 行メモの列の上でホイールを回し、端から端まで送る (字の欄を直接呼び出して寄せない)
            pg.mouse.move(pin["x"] + pin["width"] / 2, pin["y"] + min(pin["height"] / 2, 6))
            pg.mouse.wheel(0, -5000); pg.evaluate(STILL)
            for _ in range(60):
                for k in range(12):
                    if k + 1 not in reached and pg.evaluate(see, k): reached.add(k + 1)
                ok = ok and usable(geo(pg))
                if pg.evaluate("(() => { const p = document.querySelector('#pins'); return p.scrollTop + p.clientHeight >= p.scrollHeight - 1; })()"): break
                pg.mouse.wheel(0, 100); pg.evaluate(STILL)
        check(f"例3 {at} {w}x{h}: 同じ混雑で、行メモの列を送ると {part}が 12 件とも全部見えて押せる所に来て、その間も全体メモ欄と送信ボタンが使える", len(reached) == 12 and ok, f"届いた{part} {sorted(reached)}")
        if len(reached) == 12:  # 最後の行メモを実際に押して書く
            pg.locator("#pins .pin textarea").nth(11).tap(); pg.keyboard.type("last"); check(f"例3 {at} {w}x{h}: 最後の行メモを押して字を書ける", pg.locator("#pins .pin textarea").nth(11).input_value() == "last"); blur(pg)
        perm([])
        check(f"例3 {at} {w}x{h}: 許可待ち 5 件と写真 10 枚が重なっても、全体メモ欄と送信ボタンは見えて押せる", usable(g) and g["list"], g)
        pg.context.close()
    # 例 4: キーボード・閉じたスマホ・許可待ち・低い 2 列
    pg = page(); num(pg, 2); pg.locator("#pins .pin textarea").focus()
    pg.set_viewport_size({"width": 821, "height": 680}); g = geo(pg); shot(pg, "ex4-kbd")  # 600px 以上に留める (低い画面の条件でなく kbd で隠れるのを見る)
    check(f"例4 {at}: キーボードが出ている間 (高さの模擬) は一覧を隠す", g["kbd"] and not g["list"] and g["seen"] == 1 and usable({**g, "dock": [{"t": 680}]}), g)
    blur(pg); pg.set_viewport_size({"width": 821, "height": 900}); g = geo(pg)
    check(f"例4 {at}: キーボードを閉じると一覧が戻る", not g["kbd"] and g["list"] and g["rows"] >= 3, g)
    pg.context.close()
    pg = page(360, 860); num(pg, 2); blur(pg); pg.locator("#dpen").tap(); g = geo(pg); shot(pg, "ex4-closed")
    check(f"例4 {at}: 閉じたスマホ (1 列) のまとめ送信枠には一覧を出さない", not g["list"] and g["notes"] == 1 and g["tray"], g)
    pg.context.close()
    perm([3]); pg = page(); pg.locator("#tstat .trow button").first.wait_for(); before = geo(pg)
    pg.locator("#reply .choice").first.tap(); g = geo(pg); shot(pg, "ex4-perm"); perm([])
    check(f"例4 {at}: 許可待ちの行は行メモ中も同じ位置で、一覧の上に出る", same(before["perm"], g["perm"], "ltrb") and g["perm"]["hit"] and g["list"] and g["perm"]["b"] <= g["list"]["t"] and same(before["list"], g["list"]), (before["perm"], g))
    pg.context.close()
    for w, h, least in ((915, 412, 0), (821, 560, 1)):  # 600px 未満も高さだけで一律に隠さず、空きの分だけ出す
        pg = page(w, h); before = geo(pg)
        for k in range(1, 4): num(pg, k)
        blur(pg); g = geo(pg); shot(pg, f"ex4-low-{h}")
        print(f"     {at} {w}x{h} 行メモ 3 件: 一覧 {round(g['list']['b'] - g['list']['t']) if g['list'] else 0}px・{g['rows']} 行")
        check(f"例4 {at} {w}x{h}: 低い 2 列は空きの分だけ一覧を出し、行メモが 1 件は全部見えて、全体メモ欄と送信ボタンが使える", same(before["list"], g["list"]) and g["rows"] >= least and any(pg.evaluate(NOTE, k) for k in range(3)) and usable(g), g)
        pg.locator("#pins .pin textarea").last.focus(); pg.set_viewport_size({"width": w, "height": h - 130}); g = geo(pg)
        check(f"例4 {at} {w}x{h}: 低い 2 列でも、キーボードが出ている間 (高さの模擬) は一覧を隠す", g["kbd"] and not g["list"], g)
        pg.context.close()
    # 横長の低い 2 列に許可待ちが出て、行メモ 1 件と一覧 1 行の両方は入らない時。一覧の切れ端に場所を取られて行メモが狭くならない (数字は一覧を出す前の版 v0.56.5 の行メモの列の高さ)
    for waits, notes, least in ((1, 1, 94), (1, 12, 105), (2, 1, 47), (2, 12, 47)):
        perm(range(1, waits + 1)); pg = page(915, 412); pg.locator("#tstat .trow").nth(waits - 1).wait_for()
        for k in range(1, notes + 1): num(pg, k)
        blur(pg); g = geo(pg); shot(pg, f"ex3-low-{waits}-{notes}"); perm([])
        box = pg.evaluate("(() => { const p = document.querySelector('#pins').getBoundingClientRect(), t = document.querySelector('#tstat').getBoundingClientRect(); return [p.height, p.top - t.bottom]; })()")
        check(f"例3 {at} 915x412: 許可待ち {waits} 件・行メモ {notes} 件は、一覧を隠して行メモの列が {least}px 以上になり、許可待ちの行に重ならず、全体メモ欄と送信ボタンが使える",
              g["notes"] == notes and box[0] >= least and box[1] >= 0 and not g["list"] and any(pg.evaluate(FIELD, k) for k in range(notes)) and usable(g), (f"行メモの列の高さと上の間隔 {box}", g))
        pg.context.close()
with sync_playwright() as p:
    b = p.chromium.launch(); tests(b, "chromium"); b.close()
    try: fb = p.firefox.launch()
    except Exception as e: fb = None; print(f"SKIP firefox ({str(e).splitlines()[0][:80]})")
    if fb: tests(fb, "firefox"); fb.close()
print(f"checked {n} cases, failed {fail}")
sys.exit(1 if fail or n == 0 else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
