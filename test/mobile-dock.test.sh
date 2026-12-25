#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# スマホ下部バー、画像ギャラリー、行メモ、キーボード、戻る操作の回帰試験。
# 本物の state・herdr・Orca・走っている Claude は見ない (RMV_STATE_DIR を一時領域へ、orca / herdr / ps は差し替え)。送信は画面の試験内で受ける。
# 実行: bash rmv/test/mobile-dock.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意: あれば戻る操作の試験を firefox でも回し、無ければ SKIP)
#   RMV_DIR=<dir> で server.ts + index.html の置き場を差し替えられる (旧 index.html に当てると FAIL = negative control)
#   SHOTS=<dir> で各状態の画面を 1 画面 1 ファイルで保存する
# 幅と高さは仮の値: 360×860 = 閉じた Fold / 820×900 = 開いた Fold (実機は短い辺 821、2026-11-14 実測) / 高さ 480・505・420 = キーボードが出た近似。
# 『返事の見えている高さ』は、返事の本文までスクロールした位置で測る (一番上では件数の行と chip の行が約 110px を取る)。
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history" "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

entry() { # entry <時刻 HHMMSS> <repo> <session> <terminal> : 本文は stdin
  local md="$STATE/history/20261113T$1000-$3.md"
  cat > "$md"
  printf '{"cwd":"/tmp/rmv-fixture/%s","session_id":"%s","ts":"2026-11-13T%s:%s:%s+09:00","name":"%s","terminal":"%s","prompt":"スマホの画面を確かめて"}\n' \
    "$2" "$3" "${1:0:2}" "${1:2:2}" "${1:4:2}" "$(basename "$md")" "$4" > "${md%.md}.json"
}
entry 031000 gamma cccccccc term_c <<'MD'
1\. gamma の返事です。

締めの行はありません。
MD
entry 032000 beta bbbbbbbb term_b <<'MD'
1\. beta の返事です。

終了: OK
MD
entry 033000 alpha aaaaaaaa term_a <<'MD'
1\. alpha の 1 つ前の返事です。

終了: OK
MD
entry 040000 alpha aaaaaaaa term_a <<'MD'
1\. 🔴 スマホの画面を確かめるための返事です。
段落の本文です。
ⅰ 項目その 1
ⅱ 項目その 2

```text
before
╭──────────────────────────────────────────╮
│ request -> parse -> plan -> build -> ok  │
╰──────────────────────────────────────────╯
                     ▼
after
╭──────────────────────────────────────────╮
│ request -> build -> ok                   │
╰──────────────────────────────────────────╯
```

2\. 案は次の 4 つです。

| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |
|---|---|---|---|---|---|---|---|
| A | 組み上げ済みを配る | ■■■■□ | ■■■□□ | ○ | ○ | S | 手順が減る |
| B | 入れ方を書き直す | ■■■■■ | ■■■■□ | ○ | ○ | A | 説明だけで済む |
| C | 仕組みで消す | ■■□□□ | ■■■■□ | ○ | △ | B | 作り込みが要る |
| D | 限定公開にする | ■□□□□ | ■■■□□ | △ | × | C | 審査が要る |

A: 一番の推奨です。

B: 次点です。

3\. 記録の一覧です。

| 日付 | 何をしたか | 結果 | 補足の説明 | 担当した人 | 次の予定 |
|---|---|---|---|---|---|
| 11-01 | 画面の並びを変えた | 通過 | 幅 360 で確かめた | 自分 | 実機で確かめる |
| 11-02 | 試験を足した | 通過 | 旧版では落ちる | 自分 | 取り込み |

4\. 列の少ない案表です。

| 案 | 内容 | 理由 |
|---|---|---|
| A | 今のまま | 手間が無い |
| B | 作り直す | 見やすい |
| C | 半分だけ直す | 手間が半分 |
| D | 別の画面に出す | 邪魔にならない |
| E | 消す | 迷わない |

5\. 長い 1 行のコードです。

```bash
echo this-is-a-very-long-single-line-command --with many --flags that --cannot fit --even at --the smallest --font size --on a phone --screen at all
```

6\. 続きの段落です。
読み進めるための本文です。

7\. 続きの段落です。
読み進めるための本文です。

8\. 続きの段落です。
読み進めるための本文です。

9\. 続きの段落です。
読み進めるための本文です。

**決めること**
ⅰ 色はどうするか: 赤 / 青 (推奨)
ⅱ 形はどうするか: 丸 / 四角 (推奨)
話題: 試験
終了: NG (返事待ち: 決めること 2 つ)
MD
last="$(ls "$STATE/history"/*.md | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" "$STATE" <<'PY'
import json, re, sys, time
from playwright.sync_api import sync_playwright
base, shots, state = sys.argv[1], sys.argv[2], sys.argv[3]
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
n = fail = 0
def check(label, cond, got=""):
    global n, fail
    n += 1
    print(f"{'ok' if cond else 'FAIL'} {n} {label}" + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
LIB = r"""
window.T = {
  r: (q) => { const e = typeof q === 'string' ? document.querySelector(q) : q; if (!e || !e.checkVisibility()) return null; const b = e.getBoundingClientRect(); return b.width && b.height ? { l: b.left, t: b.top, r: b.right, b: b.bottom, w: b.width, h: b.height } : null; },
  // 画面 (0〜innerWidth × 0〜innerHeight) に全部入っているか
  inView: (q) => { const b = T.r(q); return !!b && b.l >= -0.5 && b.t >= -0.5 && b.r <= innerWidth + 0.5 && b.b <= innerHeight + 0.5; },
  // 返事の上を指で横に払う (dx > 0 = 右へ = 前の返事)
  swipe: (q, dx) => { const e = document.querySelector(q), b = e.getBoundingClientRect(), x = b.left + b.width / 2, y = b.top + b.height / 2; const t = (cx) => new Touch({ identifier: 1, target: e, clientX: cx, clientY: y }); e.dispatchEvent(new TouchEvent('touchstart', { bubbles: true, touches: [t(x)], changedTouches: [t(x)] })); e.dispatchEvent(new TouchEvent('touchend', { bubbles: true, touches: [], changedTouches: [t(x + dx)] })); },
  toTop: (q) => { const m = document.querySelector('main'), e = document.querySelector(q); m.scrollTop += e.getBoundingClientRect().top - m.getBoundingClientRect().top - 8; },
};
"""
def live_ok(route): # 生死を判定できた時の一覧: gamma を終了扱いにする (『終了したものも表示』を出す)
    try: r = route.fetch(); items = r.json()
    except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
    for e in items: e["live"] = e["repo"] != "gamma"
    route.fulfill(response=r, headers={**r.headers, "x-rmv-live": "ok"}, body=json.dumps(items))
def more_hist(route, note=False): # 会話を 8 つにする (見本は 3 つ): 一番古い会話を写して名前と session を替えた 5 つを後ろに足す。note = 畳んだ『▼ Bot の知らせ』の行も出す
    try: r = route.fetch(); items = r.json()
    except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
    old = items[-1]
    items += [{**old, "session": f"{n}{n}{n}{n}{n}{n}{n}{n}"[:8] + "-x", "repo": f"more{i}", "cwd": f"/tmp/rmv-fixture/more{i}", "root": f"/tmp/rmv-fixture/more{i}", "name": old["name"]} for i, n in enumerate("dehij")]
    if note: items.append({"name": "botitem-u0.k.md", "session": "botitem-u0", "bot": "Manager", "repo": "Manager", "head": "見本の知らせ", "ts": "2026-11-13T03:00:00+09:00", "live": False, "terminal": False, "agent": None, "perm": None, "asking": None, "notice": {"kind": "done", "seen": True, "session": None}})
    route.fulfill(response=r, body=json.dumps(items))
def with_notes(route): # Bot の知らせを 20 件足す (判断待ち 4 件・完了 16 件)
    try: r = route.fetch(); items = r.json()
    except Exception: return # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の page() に例外を持ち越さない
    items += [{"name": f"botitem-u{k}.k.md", "session": f"botitem-u{k}", "bot": "Manager", "repo": "Manager", "head": f"見本の知らせ {k} の題はこのくらいの長さで折り返す", "ts": "2026-11-13T03:00:00+09:00", "live": False, "terminal": False, "agent": None, "perm": None, "asking": None, "notice": {"kind": "ask" if k < 4 else "done", "seen": k > 1, "session": None}} for k in range(20)]
    route.fulfill(response=r, body=json.dumps(items))
def page(b, w, h, ua=ANDROID, mobile=True, init="", dead=False, start=None, more=False, notes=False, media=1):
    c = b.new_context(viewport={"width": w, "height": h}, user_agent=ua, has_touch=mobile, is_mobile=mobile, device_scale_factor=2)
    c.add_init_script(LIB + init)
    pg = c.new_page()
    pg.route("**/worktrees", lambda r: r.fulfill(status=200, body=json.dumps(["/tmp/rmv-fixture/alpha", "/tmp/rmv-fixture/alpha/.worktrees/try", "/tmp/rmv-fixture/beta"]), content_type="application/json"))
    pg.route("**/new", lambda r: r.abort())  # 万一押しても端末を作らない
    # 会話の画像がすでに届いている状態で開閉する。
    pg.route(re.compile(r"/now\?"), lambda r: r.fulfill(status=200, body=json.dumps({"model": "fable[1m]", "effort": "medium", "ctx": {"used": 271000, "limit": 1000000}}), content_type="application/json"))
    pg.route(re.compile(r"/media\?"), lambda r: r.fulfill(status=200, body=json.dumps([{"p": "/tmp/rmv-fixture/shot.png", "t": 1}] * media), content_type="application/json"))
    if dead: pg.route(re.compile(r"/history$"), live_ok)
    if more: pg.route(re.compile(r"/history$"), lambda r: more_hist(r, more == "note"))
    if notes: pg.route(re.compile(r"/history$"), with_notes)
    if start: pg.goto(start)  # 戻る操作の試験: rmv の前のページ
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply table') && document.querySelector('#reply pre')", timeout=10000)
    pg.evaluate("document.fonts.ready"); pg.wait_for_timeout(300)
    return pg
def tap(pg, sel): # 見えていれば押す。無い・隠れている時は False (旧版で例外にしない)
    try: pg.locator(sel).first.tap(timeout=1500); pg.wait_for_timeout(250); return True
    except Exception: return False
def open_sheet(pg): return tap(pg, "#cto")
def pin(pg, k): return tap(pg, f"#reply .blk[data-pin] >> nth={k} >> .num") # 段を押して赤ペンのピンを付ける / 外す
def perm(on): # beta の端末に許可待ちを置く / 消す。画面は 2 秒ごとに読む
    import os
    f = f"{state}/perm/term_b.json"
    if on: open(f, "w").write(json.dumps({"id": "p1", "tool": "Bash", "detail": "git status", "ts": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "terminal": "term_b"}))
    elif os.path.exists(f): os.remove(f)
FOCUS = "(() => { const a = document.activeElement; return a && a.matches('textarea') ? T.inView(a) : false; })()"
def shot(pg, name):
    if shots: pg.screenshot(path=f"{shots}/{name}.png")
def resize(pg, w, h):
    pg.set_viewport_size({"width": w, "height": h}); pg.wait_for_timeout(250)

with sync_playwright() as p:
    b = p.chromium.launch()

    for w in (390, 820):
        pg = page(b, w, 900)
        shot(pg, f"new-{w}-read")
        for sel in ("#csend", "#send"):
            if sel == "#send":
                if w == 390: tap(pg, "#ctoggle")
                pin(pg, 5)
                if not pg.locator("#free").is_visible(): tap(pg, "#dpen")
                check(f"{w} 送信はまとめ送信枠の中にある", pg.locator("#tray #send").is_visible())
            elif w == 390:
                tap(pg, "#ctoggle")
            centered = pg.locator("#ctoggle").evaluate("""el => {
                const r = el.getBoundingClientRect();
                const hit = document.elementFromPoint(r.x+r.width/2, r.y+r.height/2);
                return el.contains(hit);
            }""")
            check(f"{w} {sel} 表示中もパネル展開トグルの中央を押せる", centered)
            btn = pg.locator(sel)
            btn.wait_for(state="visible", timeout=3000)
            shot(pg, f"new-{w}-{sel[1:]}")
            g = btn.evaluate("""el => {
                const r = el.getBoundingClientRect(), icon = getComputedStyle(el, '::before');
                return { plane: icon.maskImage !== 'none' && icon.maskImage === getComputedStyle(el).getPropertyValue('--ic-send').trim(),
                         red: getComputedStyle(el).backgroundImage.includes('linear-gradient'),
                         hit: r.width >= 44 && r.height >= 44 && document.elementFromPoint(r.x+r.width/2, r.y+r.height/2) === el };
            }""")
            check(f"{w} {sel} 紙飛行機と送信の名前、中央を押せる", all(g.values()) and '送信' in btn.aria_snapshot(), g)
        pg.context.close()

    # 画面を開いた Fold、横向きのスマホでも、画像は明示して開いた時だけ表示する。
    for w, h in ((320, 800), (360, 860), (554, 690), (624, 820), (719, 860),
                 (720, 860), (820, 900), (900, 800), (1000, 700), (1090, 670)):
        pg = page(b, w, h, more=True, media=8)
        pg.wait_for_function("document.querySelectorAll('#cmedia .mt').length === 8")
        split = w >= 720
        check(f"{w} 起動時の表示", pg.locator("html.split").count() == int(split) and pg.locator("#ctext").is_visible() == split)
        if not split: open_sheet(pg)
        field, images = pg.locator("#ctext"), pg.locator("#cmedia")
        field.fill("書きかけ")
        field.blur()
        check(f"{w} パネル入力欄だけを開く", field.is_visible() and not images.is_visible() and pg.evaluate("T.inView('#csend')"))
        for sel in ("#mobile-images", "#mobile-history", "#dpen", "#chead", "#ptoggle"):
            check(f"{w} スマホ下部バー {sel}", pg.evaluate("q => T.inView(q)", sel))
        tap(pg, "#mobile-images")
        check(f"{w} 画像ボタンで開く", images.is_visible() and pg.locator("#proj #cmedia .mt").count() == 8)
        tap(pg, "#mobile-images")
        check(f"{w} 閉じても下書きが残る", not images.is_visible() and field.input_value() == "書きかけ")
        field.focus()
        resize(pg, w, h-220)
        check(f"{w} 入力時は画像を出さず送信を残す", not images.is_visible() and pg.evaluate("T.inView('#csend')"))
        resize(pg, w, h)
        field.blur()
        pg.context.close()

    pg = page(b, 390, 844, init="localStorage.setItem('rmx.side','left');")
    for w in (820, 390, 1006, 360):
        resize(pg, w, 844)
        check(f"Fold を開閉して {w}", pg.locator("#ctext").is_visible() == (w >= 720) and not pg.locator("#cmedia").is_visible())
    pg.context.close()
    pg = page(b, 360, 860)
    pin(pg, 5)
    pg.locator("#reply .pin textarea").fill("開閉しても残る")
    for w, h, where in ((820, 900, "#pins"), (360, 860, "#reply .blk.pinned")):
        pg.set_viewport_size({"width": w, "height": h})
        pg.wait_for_function("split => document.documentElement.classList.contains('split') === split && !marginFrame", arg=w == 820)
        g = pg.evaluate("""where => ({
            focus: document.activeElement.matches(where + ' .pin textarea'),
            text: document.activeElement.value, tray: T.inView('#tray'), closed: !T.r('#tray')
        })""", where)
        check(f"Fold {w} で行メモは{'まとめ送信枠の中' if w == 820 else '段の下'}、赤メモの焦点と字を保つ",
              g["focus"] and g["text"] == "開閉しても残る" and g["tray" if w == 820 else "closed"], g)
        shot(pg, f"fold-{w}")
    # mermaid が描画中だけ body の末尾に置く要素を再現する。
    bottom = pg.evaluate("T.r('#dock').b")
    pg.evaluate("""document.body.insertAdjacentHTML('beforeend', '<div id="dmmg999" style="height:159px">x</div>')""")
    after = pg.evaluate("T.r('#dock').b")
    check("mermaid の描画中もスマホ下部バーの下端は動かない", abs(after - bottom) <= 1, (bottom, after))
    pg.context.close()
    pg = page(b, 360, 844)
    # Esc (item 144 の戻る操作が乗る): 空の欄で Esc → そのピンを外す
    pin(pg, 5); pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    check("空の行メモで Esc を押すと外れる", not pg.locator("#reply .pin").count() and pg.locator("#dpen b").text_content() == "0")
    # 返事を行き来して描き直しても書きかけは残る (同じ下書き)
    pin(pg, 5)
    if pg.locator("#reply .pin textarea").count(): pg.locator("#reply .pin textarea").fill("行き来しても残る")
    tap(pg, "#prev"); tap(pg, "#next")
    check("◀ ▶ で返事を行き来して描き直しても、段の下の欄の書きかけは残る", pg.evaluate("document.querySelector('.blk.pinned .pin textarea')?.value") == "行き来しても残る")
    # 変換の途中で返事を払って替えると、欄ごと描き直されて compositionend が届かない。戻った時に段の下の欄が出ること
    pg.evaluate("document.querySelector('#reply .pin textarea')?.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))")
    pg.evaluate("T.swipe('#reply .blk[data-pin] .body', 120)"); pg.wait_for_timeout(400); tap(pg, "#next")
    pin(pg, 7)
    g = pg.evaluate("({ back: document.querySelector('.blk.pinned .pin textarea')?.value, rows: document.querySelectorAll('#reply .blk.pinned .pin').length })")
    check("変換の途中で返事を払って替えても、戻ると段の下の欄が書きかけのまま出て、次に刺した段にも欄が出る", g["back"] == "行き来しても残る" and g["rows"] == 2, g)
    pin(pg, 7)
    # まとめ送信枠から下書きと写真を一緒に送り、失敗時に再送できる。
    sent = []; held = []
    pg.route("**/send", lambda r: (sent.append(r.request.post_data), r.fulfill(status=200, body="試験")))
    pg.route("**/send", lambda r: held.append(r), times=1)
    pg.route("**/paste", lambda r: r.fulfill(status=200, body=json.dumps({"path": "/tmp/rmv-fixture/pin.png"}), content_type="application/json"))
    pin(pg, 3)
    png = state + "/pin.png"; open(png, "wb").write(bytes.fromhex("89504e470d0a1a0a0000000d4948445200000001000000010806000000" "1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082"))
    if pg.locator(".blk.pinned .pin .pa").count(): # 旧版には段の下の欄が無い (例外にせず下の検査で落とす)
        with pg.expect_file_chooser() as fc: pg.locator(".blk.pinned .pin .pa").first.tap()
        fc.value.set_files(png)
        pg.locator("#fimgs .cimg").wait_for(state="attached")
    if not pg.locator("#send").is_visible(): tap(pg, "#dpen")
    pg.locator("#send").tap()
    pg.locator("#dpen").tap()
    pg.wait_for_function("!marginFrame")
    folded = not pg.locator("#tray").is_visible()
    if held:
        held[0].fulfill(status=500, body="試験の失敗")
        pg.wait_for_function("!sendingNotes.size && !marginFrame")
    g = pg.evaluate("({ closed: !T.r('#tray'), rows: document.querySelectorAll('#reply .pin').length })")
    check("送信中に鉛筆で畳み、失敗後も畳んだまま行メモが2件残る", held and folded and g["closed"] and g["rows"] == 2, g)
    tap(pg, "#dpen")
    g = pg.evaluate("""() => ({ msg: document.querySelector('#akmsg').textContent, seen: T.inView('#akmsg'),
        notes: [...document.querySelectorAll('#pins .pin textarea')].map(e => e.value), photo: !!T.r('#fimgs .cimg') })""")
    check("鉛筆で開くと失敗の理由が読め、行メモと写真が残る",
          "500 試験の失敗" in g["msg"] and g["seen"] and len(g["notes"]) == 2 and "行き来しても残る" in g["notes"] and g["photo"], g)
    shot(pg, "4c-A-send")
    if not pg.locator("#send").is_visible(): tap(pg, "#dpen")
    tap(pg, "#send"); pg.wait_for_timeout(500)
    a = json.loads(sent[0]) if sent else {}
    check("再送するとメモと添付が1通で届き、下書きが消える", len(sent) == 1 and a.get("name") and "📎 /tmp/rmv-fixture/pin.png" in a["text"] and "行き来しても残る" in a["text"] and pg.locator("#dpen b").text_content() == "0", (len(sent), a))
    pg.context.close()

    # ---- 段 4: スマホの戻る操作 = Esc (開いた物を上から 1 つ閉じる。何も開いていなければ前のページ、2026-11-27 user)。前のページは /history
    PREV = base + "/history"
    ST = "({ url: location.pathname, proj: !document.body.classList.contains('proj-closed'), pop: document.querySelector('#newpop')?.hidden === false, zoom: document.querySelector('#mmzoom')?.hidden === false, send: !document.body.classList.contains('chat-closed'), pen: document.body.classList.contains('pen'), pins: document.querySelectorAll('#pins .pin').length, rows: document.querySelectorAll('#reply .pin').length })"
    MM = "document.querySelector('#reply').insertAdjacentHTML('afterbegin', '<pre class=\"mermaid\" id=\"mmt\"><svg viewBox=\"0 0 200 100\" width=\"200\" height=\"100\"><rect width=\"200\" height=\"100\" fill=\"#ddd\"/></svg></pre>')"
    IMG = f"{state}/pin.png"
    import base64
    open(IMG, "wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
    def st(pg):
        try: return pg.evaluate(ST)
        except Exception as e: return {"url": "?", "err": str(e)[:80]}
    def back(pg, fwd=False):
        try: (pg.go_forward if fwd else pg.go_back)(timeout=3000)
        except Exception: pass
        pg.wait_for_timeout(600)
    def zoom_open(pg): # 図の拡大を開く (旧版で前のページへ出ていたら False)
        try: pg.evaluate(MM)
        except Exception: return False
        return tap(pg, "#mmt svg")
    def notes(pg): # [場所, まとめ送信枠が開いているか, 行メモのキー (古い順)]。rmv の外では [場所] だけ
        try: return [pg.evaluate("location.pathname")] + pg.evaluate("[document.body.classList.contains('pen'), [...(drafts.get(curName())?.pins.keys() ?? [])]]")
        except Exception: return [pg.url.removeprefix(base)]
    def back_tests(bb, name):
        # 1. 開いた物を 1 つずつ閉じる
        pg = page(bb, 360, 860, start=PREV)
        o = tap(pg, "#ptoggle"); back(pg); g = st(pg)
        check(f"{name}: ☰ を開いて戻る → ☰ だけ閉じ、ページはそのまま", o and g["url"] == "/" and not g["proj"], g)
        tap(pg, "#ptoggle"); tap(pg, "#newbtn"); g0 = st(pg); back(pg); g = st(pg)
        check(f"{name}: ☰ → ＋ と開いて戻る → ＋ が閉じる", g0.get("pop") and g["url"] == "/" and not g["pop"] and not g["proj"], (g0, g))
        back(pg); g = st(pg)
        check(f"{name}: 続けて戻る → 前のページ", g["url"] == "/history", g)
        pg.context.close()
        pg = page(bb, 360, 860, start=PREV)
        open_sheet(pg); z = zoom_open(pg); back(pg); g = st(pg)
        check(f"{name}: 送信欄 → 図の拡大と開いて戻る → 図だけ閉じ、送信欄は開いたまま", z and g["url"] == "/" and not g["zoom"] and g["send"], g)
        back(pg); g = st(pg)
        check(f"{name}: もう 1 回戻る → 送信欄が閉じる (ページはそのまま)", g["url"] == "/" and not g["send"], g)
        # 3. 進む: 開き直さず、ページも変わらない
        open_sheet(pg); zoom_open(pg); back(pg); back(pg, fwd=True); g = st(pg)
        check(f"{name}: 図を閉じた後に進む → 送信欄は開いたまま、図は閉じたまま、ページも同じ", g["url"] == "/" and g["send"] and not g["zoom"], g)
        pg.context.close()
        # 2. 何も開いていない時と、余りの印がある時は 1 回で前のページ
        pg = page(bb, 360, 860, start=PREV)
        back(pg); g = st(pg)
        check(f"{name}: 何も開かずに戻る → 前のページ", g["url"] == "/history", g)
        pg.context.close()
        pg = page(bb, 360, 860, start=PREV)
        open_sheet(pg); tap(pg, "#ctoggle"); back(pg); g = st(pg)
        check(f"{name}: 送信欄を開いて ▼ で閉じてから戻る → 1 回で前のページ", g["url"] == "/history", g)
        pg.context.close()
        # 4. 赤ペン (1 列 = 段の下の欄、案 A): 新しいピンから 1 つずつ外し、ひとことか写真のあるピンで止まる
        pg = page(bb, 360, 860, start=PREV)
        for k in (2, 3, 4): pin(pg, k)
        try: pg.locator("#reply .pin textarea >> nth=1").fill("メモ", timeout=1500)
        except Exception: pass
        pg.evaluate("document.activeElement?.blur()")
        back(pg); g = st(pg)
        check(f"{name}: 段の下の欄 3 つ (真ん中にひとこと) で戻る → 一番新しい欄だけ外れる", g["url"] == "/" and not g["pen"] and g["rows"] == 2, g)
        back(pg); g = st(pg)
        check(f"{name}: もう 1 回戻る → ひとことのある欄で止まる (ページも同じ)", g["url"] == "/" and g["rows"] == 2, g)
        back(pg); g = st(pg)
        check(f"{name}: 触らずにもう 1 回戻っても同じ", g["url"] == "/" and g["rows"] == 2, g)
        pg.context.close()
        pg = page(bb, 360, 860, start=PREV)
        for k in (2, 3): pin(pg, k)
        try:
            with pg.expect_file_chooser(timeout=3000) as fc: pg.locator("#reply .pin >> nth=1 >> .pa").click()
            fc.value.set_files(IMG); pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length > 0", timeout=5000)
        except Exception: pass
        pg.evaluate("document.activeElement?.blur()")
        back(pg); g = st(pg)
        check(f"{name}: 写真だけの欄でも止まる", g["url"] == "/" and g["rows"] == 2, g)
        pg.context.close()
        # 『赤N』で開いた赤ペン欄は 1 回目の戻るで畳んで段の下に戻し、その後は段の下の欄を 1 つずつ
        pg = page(bb, 360, 860, start=PREV)
        for k in (2, 3, 4): pin(pg, k)
        tap(pg, "#dpen")
        seen = []
        for _ in range(4): back(pg); seen.append(st(pg))
        check(f"{name}: 段の下の欄 3 つで『赤N』から赤ペン欄を開いて戻る 4 回 → 赤ペン欄を畳み、欄が 0 になるまでページはそのまま", [(s["url"], s["pen"], s["rows"]) for s in seen] == [("/", False, 3), ("/", False, 2), ("/", False, 1), ("/", False, 0)], seen)
        back(pg); g = st(pg)
        check(f"{name}: 5 回目の戻る → 前のページ", g["url"] == "/history", g)
        pg.context.close()
        # 段の下の欄があるまま送信欄を開いた時は、送信欄を先に閉じる
        pg = page(bb, 360, 860, start=PREV)
        pin(pg, 2); pg.evaluate("document.activeElement?.blur()"); open_sheet(pg)
        g0 = st(pg); back(pg); g = st(pg)
        check(f"{name}: 段の下の欄 1 つ → 送信欄を開いて戻る → 送信欄だけ閉じ、欄は残る", g0.get("send") and g["url"] == "/" and not g["send"] and g["rows"] == 1, (g0, g))
        back(pg); g = st(pg)
        check(f"{name}: もう 1 回戻る → 欄が外れる (ページはそのまま)", g["url"] == "/" and g["rows"] == 0, g)
        pg.context.close()
        # 2 列 (開いた Fold) は今までどおり: 開いた赤ペン欄のピンを 1 つずつ外す
        pg = page(bb, 820, 900, start=PREV)
        for k in (2, 3): pin(pg, k)
        pg.evaluate("document.activeElement?.blur()")
        back(pg); g = st(pg)
        check(f"{name}: 820×900 (2 列) でピン 2 つ → 戻ると赤ペン欄のピンが 1 つ外れる (今までどおり)", g["url"] == "/" and g["pen"] and g["pins"] == 1, g)
        pg.context.close()
        # 2 列でまとめ送信枠を畳んでも同じ: 新しい行メモから 1 つずつ外し、ひとことか写真のある行メモで止まる (v0.56.4 までは前のページへ出ていた)
        for way, sel in (("鉛筆", "#dpen"), ("パネル展開トグル", "#ctoggle")):
            at = f"{name}: 821×900 (2 列) で行メモ 2 つ → {way}で畳んで"
            pg = page(bb, 821, 900, start=PREV)
            for k in (2, 3): pin(pg, k)
            pg.evaluate("document.activeElement?.blur()")
            keys = notes(pg)[2]; tap(pg, sel)
            seen = [notes(pg)]; field = pg.locator("#ctext").is_visible()
            for _ in range(3): back(pg); seen.append(notes(pg))
            check(f"{at}戻る 2 回 → 新しい方から 1 つずつ外れ、ページはそのまま", field and len(keys) == 2 and seen[:3] == [["/", False, keys], ["/", False, keys[:1]], ["/", False, []]], (field, keys, seen))
            check(f"{at}行メモが 0 になった後の戻る 1 回 → 前のページ", len(seen[2]) == 3 and seen[2][2] == [] and seen[3] == ["/history"], seen)
            pg.context.close()
            for what in ("ひとこと", "写真"):
                pg = page(bb, 821, 900, start=PREV)
                for k in (2, 3): pin(pg, k)
                if what == "ひとこと": pg.locator("#pins .pin textarea >> nth=1").fill("書きかけ")
                else:
                    with pg.expect_file_chooser(timeout=3000) as fc: pg.locator("#pins .pin >> nth=1 >> .pa").click()
                    fc.value.set_files(IMG); pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length > 0", timeout=5000)
                pg.evaluate("document.activeElement?.blur()")
                keys = notes(pg)[2]; tap(pg, sel); seen = [notes(pg)]
                for _ in range(2): back(pg); seen.append(notes(pg))
                tap(pg, "#dpen") # 開き直して、書きかけが画面に残っているのを見る
                left = pg.evaluate("[[...document.querySelectorAll('#pins .pin textarea')].map((e) => e.value), document.querySelectorAll('#fimgs .cimg').length]")
                check(f"{at}も、新しい方に{what}があれば戻る 2 回で外れず、開き直すと残っている", len(keys) == 2 and seen == [["/", False, keys]] * 3 and left == ([["", "書きかけ"], 0] if what == "ひとこと" else [["", ""], 1]), (keys, seen, left))
                pg.context.close()
            # 選択肢を選んだだけの行メモは戻るで外れない。畳んでいる間は数えず、戻る 1 回で前のページへ出る
            at = f"{name}: 821×900 (2 列) で{way}で畳んで戻る: "
            def folded(*ops): # 行メモを付けて畳み、戻るを 2 回。畳んだ直後から順に場所と行メモの数
                pg = page(bb, 821, 900, start=PREV)
                for op in ops:
                    if op == "選択肢": tap(pg, "#reply .choice")
                    else: pin(pg, 2)
                    if op == "ひとこと": pg.locator("#pins .pin textarea").first.fill("書きかけ")
                    if op == "写真":
                        with pg.expect_file_chooser(timeout=3000) as fc: pg.locator("#pins .pin .pa").first.click()
                        fc.value.set_files(IMG); pg.wait_for_function("document.querySelectorAll('#fimgs .cimg').length > 0", timeout=5000)
                    pg.evaluate("document.activeElement?.blur()")
                tap(pg, sel); seen = [notes(pg)]
                for _ in range(2): back(pg); seen.append(notes(pg))
                tap(pg, "#dpen"); text = pg.evaluate("[...document.querySelectorAll('#pins .pin textarea')].map((e) => e.value).join('')")
                pg.context.close()
                return [(s[0], len(s[2]) if len(s) == 3 else None) for s in seen], text
            g = folded("選択肢")
            check(f"{at}選択肢だけの行メモ → 1 回で前のページ", g[0][:2] == [("/", 1), ("/history", None)], g)
            g = folded("行", "選択肢")
            check(f"{at}空の行メモの後に選択肢だけ → 1 回で前のページ", g[0][:2] == [("/", 2), ("/history", None)], g)
            g = folded("選択肢", "行")
            check(f"{at}選択肢だけの後に空の行メモ → 空の方が外れ、次の 1 回で前のページ", g[0] == [("/", 2), ("/", 1), ("/history", None)], g)
            g = folded("ひとこと", "選択肢")
            check(f"{at}ひとことのある行メモの後に選択肢だけ → 外れず、書きかけが残る", g == ([("/", 2)] * 3, "書きかけ"), g)
            g = folded("写真", "選択肢")
            check(f"{at}写真のある行メモの後に選択肢だけ → 外れない", g[0] == [("/", 2)] * 3, g)
        for w, h in ((360, 860), (821, 900)): # 選択肢だけの行メモは、1 列と、2 列でまとめ送信枠を開いている間は今までどおり rmv に残る
            pg = page(bb, w, h, start=PREV); tap(pg, "#reply .choice"); seen = [notes(pg)]
            for _ in range(2): back(pg); seen.append(notes(pg))
            check(f"{name}: {w}×{h} で畳まずに選択肢だけ → 戻る 2 回でも残る", [(x[0], len(x[2]) if len(x) == 3 else None) for x in seen] == [("/", 1)] * 3, seen)
            pg.context.close()
    back_tests(b, "chromium")
    try: fb = p.firefox.launch()
    except Exception as e: fb = None; print(f"SKIP firefox ({str(e).splitlines()[0][:80]})")
    if fb: back_tests(fb, "firefox"); fb.close()
    # 5. 定型キー: 1 列では 1 行に並べて小さく (32px)
    pg = page(b, 360, 860)
    open_sheet(pg)
    KEYS = "(() => { const q = [...document.querySelectorAll('#cact .q')].filter((e) => e.checkVisibility()).map((e) => e.getBoundingClientRect()); return { n: q.length, rows: new Set(q.map((r) => Math.round(r.top))).size, minH: Math.min(...q.map((r) => r.height)), minW: Math.min(...q.map((r) => r.width)), band: Math.max(...q.map((r) => r.bottom)) - Math.min(...q.map((r) => r.top)) }; })()"
    g = pg.evaluate(KEYS)
    check("360×860 の送信欄: 定型キー 7 個が 1 行、1 個 32px 以上 × 24px 以上、段の高さ 40px 以下", g["n"] == 7 and g["rows"] == 1 and g["minH"] >= 32 and g["minW"] >= 24 and g["band"] <= 40, g)
    print("     keys", g)
    k4 = pg.evaluate("(() => { const b = document.querySelector('#cact .q[data-k=\"4\"]'); return [b.firstChild.textContent, b.dataset.t, b.title]; })()")
    check("4 番の既定: ボタンの字は『全推奨』、押すと『全て推奨』を送る", k4 == ["全推奨", "全て推奨", "全て推奨 を送る (4)"], k4)
    pg.evaluate("const c = document.querySelector('#copt'); for (const t of ['x1', 'x2', 'x3']) { const q = document.querySelector('#cact .q').cloneNode(true); q.textContent = t; c.append(q); }")
    g = pg.evaluate(KEYS)
    check("定型キーが 10 個になっても 2 行以内で、どれも 32px 以上 × 24px 以上", g["n"] == 10 and g["rows"] <= 2 and g["minH"] >= 32 and g["minW"] >= 24, g)
    pg.context.close()
    # 6. PC の UA では履歴に積まない
    pg = page(b, 1280, 800, ua=None, mobile=False)
    h0 = pg.evaluate("history.length")
    for sel in ("#phead [data-view=main]", "#phead [data-view=main]", "#ctoggle", "#ctoggle"): pg.click(sel); pg.wait_for_timeout(150)
    pg.evaluate(MM); pg.click("#mmt svg"); pg.wait_for_timeout(150); z = pg.evaluate("!document.querySelector('#mmzoom').hidden"); pg.keyboard.press("Escape"); pg.wait_for_timeout(150)
    g = pg.evaluate("history.length")
    check("PC の UA: ☰・送信欄・図の拡大を開いて閉じても history.length は増えない", z and g == h0, (h0, g, z))
    for k in (2, 3): pg.click(f"#reply .blk[data-pin] >> nth={k} >> .num"); pg.wait_for_timeout(150)
    g = notes(pg) + [pg.evaluate("history.length")]
    check("PC の UA: 行メモを 2 つ付けても history.length は増えない", len(g[2]) == 2 and g[3] == h0, (h0, g))
    pg.context.close()

    b.close()
print(f"scanned {n} checks, {fail} failed")
if n == 0: print("WARN: 検査が 0 件")
sys.exit(1 if fail or n == 0 else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
