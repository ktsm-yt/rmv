#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。PR では残り時間の分だけ回る
# PC の幅 (html.narrow でない) で、返事のヘッダーエリア (#bar #topic #chips #ask を包む #band) が main の上に残ることと、
# 依頼の行の有無で返事の 1 段目の位置が動かないこと (rmv-dfp) の試験。state は一時領域、値は全部作り物。
# 2026-12-01 user「この部分もスクロールしない方がいい」/ 「タイトルあたりの文章量によって段の高さpx が変わるのが見てて気持ち悪い」
# 実行: bash test/band-sticky.test.sh   (bun / uv / playwright の chromium が要る。ENG=webkit で WebKit)
#   対照: RMV_DIR=<旧版の木 (git archive で取り出す)> で落ちる。ONLY=dfp で依頼の行の確かめだけを回す
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history" "$STATE/prompt" "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
NOW="$(date +%s)"
# 話題は、スマホの幅ではどの時刻でもヘッダートップに入らず折り返す長さにする (短いと時刻の字の幅で入ったり折り返したりして、依頼の行と別の理由で高さが変わる)
# 長い返事 4 件 (新しい順): none = 依頼の行なし / prev = 同じ会話の 1 つ前の依頼 / own = 依頼あり / topic = ヘッダートップに入らない話題 (#topic の行が出る)
put() { # key 分前 session 話題 [依頼]
  local ts name; ts="$(date -r $((NOW - $2 * 60)) +%Y-%m-%dT%H:%M:%S%z)"; name="$(date -r $((NOW - $2 * 60)) +%Y%m%dT%H%M%S000)-$3.md"
  { for i in $(seq 1 60); do printf '%s\\. %s の段 %s の本文。長い返事を下まで読む見本です。\n\n' "$i" "$1" "$i"; done; printf '話題: %s\n終了: OK\n' "$4"; } > "$STATE/history/$name"
  python3 -c 'import json,sys; m={"session_id":sys.argv[1],"ts":sys.argv[2],"name":sys.argv[3],"cwd":"/work/sample-app","terminal":"term_"+sys.argv[1][:1]}; sys.argv[4] and m.update(prompt=sys.argv[4]); print(json.dumps(m))' "$3" "${ts:0:22}:${ts:22}" "$name" "${5:-}" > "$STATE/history/${name%.md}.json"
}
put topic 70 dddddddd "見本アプリの設定画面の色を二案から決めて、帳票の並びを日付順に直し、空の行を出さない作業の続きと確認"
put own 60 aaaaaaaa "帯の見本の続きを確かめる" "設定画面の色を二案作って"
put prev 50 aaaaaaaa "帯の見本の続きを確かめる"
put none 40 bbbbbbbb "帯の見本の続きを確かめる"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_SESSIONS_DIR="$TMP/none" RMV_HERDR_BIN=/usr/bin/false bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --quiet --with playwright python - "$BASE" <<'EOF'
import json, os, sys
from playwright.sync_api import sync_playwright
base = sys.argv[1]; eng = os.environ.get("ENG", "chromium"); only = os.environ.get("ONLY", "")
fail = n = 0
def check(label, cond, got=""):
    global fail, n
    n += 1; fail += 0 if cond else 1
    print(("ok   " if cond else "FAIL ") + f"[{eng}] " + label + ("" if cond else f" (got {got})"), flush=True)
ANDROID = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
R = "(s) => { const e = document.querySelector(s); if (!e) return null; const r = e.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right, h: r.height }; }"
def rect(pg, s): return pg.evaluate(f"({R})({json.dumps(s)})")
def top(pg): pg.evaluate("document.querySelector('main').scrollTop = 0"); pg.wait_for_timeout(150)
def bottom(pg): pg.evaluate("(() => { const m = document.querySelector('main'); m.scrollTop = m.scrollHeight; })()"); pg.wait_for_timeout(250)
def st(pg): return pg.evaluate("document.querySelector('main').scrollTop")
def goto(pg, key):  # #prev / #next で key の返事へ送る (帯の外の所から押しても同じ処理)
    for _ in range(6):
        if f"{key} の段 1 の" in pg.evaluate("document.getElementById('reply').innerText"): return True
        older = pg.evaluate("idx") < pg.evaluate(f"list.findIndex(e => e.head.includes('{key} の段'))")
        pg.evaluate(f"document.getElementById('{'prev' if older else 'next'}').click()"); pg.wait_for_timeout(300)
    return False
def page(b, vw, vh, z="1", mobile=False):
    opts = {"viewport": {"width": vw, "height": vh}, "color_scheme": "dark"}
    if mobile: opts.update(user_agent=ANDROID, has_touch=True, **({"is_mobile": True} if eng == "chromium" else {}))
    ctx = b.new_context(**opts)
    if z != "1": ctx.add_init_script(f"localStorage.setItem('rmx.zoom', '{z}')")
    pg = ctx.new_page(); pg.goto(base + "/?look=old")
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段 60')", timeout=10000); pg.wait_for_timeout(400)
    return pg

with sync_playwright() as p:
    b = getattr(p, eng).launch()
    if only != "dfp":
        # 1・2: PC の幅 3 つで一番下まで流しても帯が main の上端に残る / 外側にスクロールが出ない
        for vw, vh, z, kind in [(1280, 800, "1", "wide"), (1600, 900, "1.5", "wide"), (1280, 800, "1.5", "700〜899")]:
            pg = page(b, vw, vh, z); goto(pg, "own"); top(pg); tag = f"{vw}×{vh} × {z} ({kind})"
            check(f"{tag}: 型が {kind}", pg.evaluate("document.documentElement.classList.contains('wide')") == (kind == "wide") and not pg.evaluate("document.documentElement.classList.contains('narrow')"), pg.evaluate("document.documentElement.className"))
            m0, bar0 = rect(pg, "main"), rect(pg, "#bar")
            check(f"{tag}: 一番上で #bar が画面の中", bar0["top"] >= m0["top"] and bar0["bottom"] <= m0["bottom"], bar0)
            bottom(pg)
            check(f"{tag}: main が一番下まで流れた (scrollTop > 1000)", st(pg) > 1000, st(pg))
            bar1 = rect(pg, "#bar")
            check(f"{tag}: 流した後も #bar の上端が一番上の時と同じ (±1px)", abs(bar1["top"] - bar0["top"]) <= 1, (round(bar0["top"], 1), round(bar1["top"], 1)))
            band, m = rect(pg, "#band"), rect(pg, "main")
            check(f"{tag}: #band の上端 = main の上端 (±1px)", band is not None and abs(band["top"] - m["top"]) <= 1, (band, m["top"]))
            inside = band is not None and all(r and r["top"] >= band["top"] - 1 and r["bottom"] <= band["bottom"] + 1 and r["top"] >= m["top"] - 1 for r in [rect(pg, "#bar"), rect(pg, "#chips"), rect(pg, "#ask summary")])
            check(f"{tag}: #bar・#chips・#ask の行が帯の中で画面に見えている", inside and pg.evaluate("getComputedStyle(document.getElementById('ask')).visibility") == "visible", [rect(pg, s) for s in ["#bar", "#chips", "#ask summary"]])
            check(f"{tag}: 外側にスクロールが出ない", pg.evaluate("document.scrollingElement.scrollHeight - innerHeight") <= 0, pg.evaluate("document.scrollingElement.scrollHeight - innerHeight"))
            # 3: PageDown は帯の下に隠れる行を飛ばさない
            pg.evaluate("(() => { const m = document.querySelector('main'); m.scrollTop = 1500; m.tabIndex = -1; m.focus({ preventScroll: true }); })()"); pg.wait_for_timeout(150)
            s0 = st(pg); pg.keyboard.press("PageDown"); pg.wait_for_timeout(900)
            room = pg.evaluate("document.querySelector('main').clientHeight - document.getElementById('band')?.offsetHeight")
            check(f"{tag}: PageDown で進む量 <= main の高さ − 帯の高さ", 0 < st(pg) - s0 <= room + 1, (st(pg) - s0, room))
            pg.context.close()
        has_band = (lambda pg: (pg.evaluate("!!document.getElementById('band')"), pg.context.close())[0])(page(b, 1280, 800))
        check("#band がある (無い木では以下の帯の確かめを飛ばす)", has_band)
        if has_band:
            # 3 の続き: 流した後に帯の高さが変わった直後 (話題の行が出る返事へ送る)
            pg = page(b, 1280, 800); goto(pg, "own"); pg.evaluate("document.querySelector('main').scrollTop = 1500"); pg.wait_for_timeout(200)
            h0 = pg.evaluate("document.getElementById('band')?.offsetHeight"); goto(pg, "topic"); pg.wait_for_timeout(300)
            h1 = pg.evaluate("document.getElementById('band')?.offsetHeight"); bh = pg.evaluate("getComputedStyle(document.querySelector('main')).getPropertyValue('--bandh')")
            check("送って帯が高くなった直後: --bandh が帯の高さと同じ", h1 is not None and h1 > h0 and bh.strip() == f"{h1}px" and st(pg) > 0, (h0, h1, bh, st(pg)))
            pg.evaluate("(() => { const m = document.querySelector('main'); m.tabIndex = -1; m.focus({ preventScroll: true }); })()"); s0 = st(pg); pg.keyboard.press("PageDown"); pg.wait_for_timeout(900)
            room = pg.evaluate("document.querySelector('main').clientHeight - document.getElementById('band')?.offsetHeight")
            check("送って帯が高くなった直後: PageDown で進む量 <= main の高さ − 帯の高さ", 0 < st(pg) - s0 <= room + 1, (st(pg) - s0, room))
            pg.context.close()
            # 4: 流した後に付けたピンの余白のカードが段落と同じ高さ (余白にカードが出る幅。1280×800 は右に送信欄があり余白が 0 で、下の #tray に出る)
            pg = page(b, 1700, 800); goto(pg, "own"); pg.evaluate("document.querySelector('main').scrollTop = 1500"); pg.wait_for_timeout(200)
            k = pg.evaluate("(() => { const b = document.getElementById('band').getBoundingClientRect().bottom; return [...document.querySelectorAll('#reply [data-anchor]')].find(a => a.getBoundingClientRect().top > b + 40)?.dataset.anchor; })()")
            pg.locator(f'#reply [data-anchor="{k}"]').click(); pg.wait_for_timeout(500)
            rows = pg.evaluate("""[...document.querySelectorAll('#margin .pin')].map(c => [document.querySelector(`#reply [data-pin="${c.dataset.k}"]`).getBoundingClientRect().top, c.getBoundingClientRect().top])""")
            check("1700×800 流した後: 余白のカードが段落と同じ高さ (±2px)", len(rows) == 1 and abs(rows[0][0] - rows[0][1]) <= 2, rows)
            pg.context.close()
            # 5: 一番上で依頼を開くと帯は流れ (static)、返事は依頼文の下へ押される
            pg = page(b, 1280, 800); goto(pg, "own"); top(pg)
            pg.click("#ask summary"); pg.wait_for_timeout(300)
            check("一番上で依頼を開く: #band は static、返事は依頼文の下", pg.evaluate("getComputedStyle(document.getElementById('band')).position") == "static" and rect(pg, "#reply")["top"] >= rect(pg, "#ask")["bottom"], (pg.evaluate("getComputedStyle(document.getElementById('band')).position"), rect(pg, "#reply"), rect(pg, "#ask")))
            # 下へ読んでいる途中で帯の依頼の行を開くと、一番上へ戻って依頼文が見える (2026-12-01 user 1-B)
            pg.click("#ask summary"); top(pg); pg.wait_for_timeout(200); pg.evaluate("document.querySelector('main').scrollTop = 2000"); pg.wait_for_timeout(250)
            check("下へ読んでいる途中: 依頼の行は帯の中に見えて閉じている", st(pg) > 1000 and not pg.evaluate("document.getElementById('ask').open") and rect(pg, "#ask summary")["top"] >= 0, (st(pg), rect(pg, "#ask summary")))
            pg.click("#ask summary"); pg.wait_for_timeout(300)
            ad, m = rect(pg, "#ask div"), rect(pg, "main")
            check("下へ読んでいる途中で依頼の行を開く: 一番上へ戻り、開いた依頼文が画面の中", st(pg) == 0 and pg.evaluate("document.getElementById('ask').open") and ad["top"] >= m["top"] and ad["top"] < m["bottom"], (st(pg), ad))
            pg.context.close()
            # 6: 帯の下端をまたぐ段 (上が帯に隠れている)・帯のすぐ下の段をマウスで押してピンを付けても、本文は飛ばず、ひとこと欄は帯の下に全部見える。
            #    #margin の形 (1700×800・サイドを開いた 1920×1080。ピンを付けると RM のタブに戻り #margin に出る、既存の決まり) は、動かないか、欄の上端が帯の下端に揃う所までだけ動く。
            #    #tray の形 (1280×800・× 1.5) は動かない。直す前は focus が欄を画面の中ほどへ寄せ、scrollTop が 1530 → 1165 と飛んでいた (2026-12-01 Reviewer の確認・item 211)
            def pin_hidden(pg, tag, where, kind, z="1"):
                pg.evaluate("document.activeElement.blur(); document.querySelector('main').scrollTop = 1500"); pg.wait_for_timeout(200)
                bb = rect(pg, "#band")["bottom"]
                k, h = pg.evaluate(f"(() => {{ const a = [...document.querySelectorAll('#reply [data-anchor]')].find(a => {{ const r = a.getBoundingClientRect(); return r.top > {bb} + 60 && r.height > 16; }}); return a ? [a.dataset.anchor, a.getBoundingClientRect().height] : [null, 0]; }})()")
                to = bb - round(h * 0.4) if kind == "またぐ" else bb + 4  # 段の上端をここへ寄せてから押す
                for _ in range(3):  # 拡大 (× 1.5) の時は画面の px と scrollTop の px が違うので、測り直して寄せる
                    pg.evaluate(f"(() => {{ const m = document.querySelector('main'), a = document.querySelector('#reply [data-anchor=\"{k}\"]'); m.scrollTop += (a.getBoundingClientRect().top - {to}) / {z}; }})()"); pg.wait_for_timeout(150)
                r0, s0 = rect(pg, f'#reply [data-anchor="{k}"]'), st(pg)
                pg.mouse.click(r0["left"] + 40, (max(r0["top"], bb) + r0["bottom"]) / 2); pg.wait_for_timeout(700)
                ta, m, dy = rect(pg, f"{where} .pin textarea:focus"), rect(pg, "main"), s0 - st(pg)
                seen = ta is not None and ta["top"] >= bb - 1 and ta["bottom"] <= m["bottom"] + 1
                still = abs(dy) <= 1 if where == "#tray" or kind == "すぐ下" else (abs(dy) <= 1 or (dy > 0 and ta is not None and ta["top"] <= bb + 2))
                check(f"{tag}: 帯の{'下端をまたぐ' if kind == 'またぐ' else 'すぐ下の'}段 {k} にピン → 欄 ({where}) が帯の下に全部見え、本文は{'動かない' if where == '#tray' or kind == 'すぐ下' else '欄が帯の下端に出るぶんだけ動く'}", k is not None and seen and still, dict(k=k, row=r0["top"], row_bottom=r0["bottom"], band=bb, ta=ta, start=s0, moved=dy))
            for vw, vh, z, where in [(1700, 800, "1", "#margin"), (1280, 800, "1", "#tray"), (1280, 800, "1.5", "#tray")]:
                for kind in ["またぐ", "すぐ下"]:
                    pg = page(b, vw, vh, z); goto(pg, "own"); pin_hidden(pg, f"{vw}×{vh}" + (f" × {z}" if z != "1" else ""), where, kind, z); pg.context.close()
            def side_page():
                pg = page(b, 1920, 1080)
                pg.route("**/side?*", lambda r: r.fulfill(json={"parent": "aaaaaaaa", "herdr": False, "limit": 3, "branches": [{"n": 1, "state": "idle", "why": "", "msgs": []}], "all": []}))
                goto(pg, "own"); pg.wait_for_timeout(2500)
                pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(400)
                check("1920×1080: サイドのタブが開いた", pg.evaluate("document.body.classList.contains('side-open')"), pg.evaluate("document.body.className"))
                return pg
            pg = side_page(); pin_hidden(pg, "1920×1080 サイドを開いた時", "#margin", "すぐ下"); pg.context.close()
            # 3: サイドのタブを開いた時 (1920×1080) の #side・#sbox・#tray の位置は、帯の箱の有無で変わらない
            pg = side_page(); pin_hidden(pg, "1920×1080 サイドを開いた時", "#margin", "またぐ")
            pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(400)  # ピンを残したままサイドを開き直す (#tray が出る)
            check("1920×1080: ピンがあるままサイドを開き直すと #tray が出る", pg.evaluate("document.body.classList.contains('side-open') && !document.getElementById('tray').hidden"), pg.evaluate("document.body.className"))
            S = ["#side", "#sbox", "#tray"]
            pg.evaluate("document.activeElement.blur()"); top(pg); with_band = [rect(pg, s) for s in S]
            pg.add_style_tag(content="#band { display: contents !important; }"); pg.wait_for_timeout(200); no_band = [rect(pg, s) for s in S]
            same = all(a and c and all(abs(a[x] - c[x]) <= 1 for x in a) for a, c in zip(with_band, no_band))
            check("1920×1080 サイドを開いた時: #side・#sbox・#tray の位置が箱の有無で同じ (±1px)", same, (with_band, no_band))
            pg.context.close()
            # 5 (狭い幅・スマホ): 箱は作らず、流すと帯も流れる (今と同じ)
            for vw, vh, mob, tag in [(650, 800, False, "PC 650×800 (narrow)"), (360, 780, True, "スマホ 360×780")]:
                pg = page(b, vw, vh, mobile=mob)
                check(f"{tag}: #band は display: contents", pg.evaluate("getComputedStyle(document.getElementById('band')).display") == "contents")
                bottom(pg)
                check(f"{tag}: 流すと #bar は画面の外へ流れる", rect(pg, "#bar")["bottom"] <= rect(pg, "main")["top"] + 1, rect(pg, "#bar"))
                pg.context.close()
    # dfp: 依頼の行あり・1 つ前の依頼・依頼の行なしの返事を前後に送っても、返事の 1 段目の上端が動かない
    for vw, vh, mob, tag in [(1280, 800, False, "PC 1280×800"), (360, 780, True, "スマホ 1 列 360×780")]:
        pg = page(b, vw, vh, mobile=mob); tops = {}
        for key in ["none", "prev", "own", "prev", "none"]:
            goto(pg, key); top(pg)
            tops.setdefault(key, []).append(round(rect(pg, "#reply")["top"], 2))
        asks = pg.evaluate("document.getElementById('ask').hidden")
        vals = [v for vs in tops.values() for v in vs]
        check(f"{tag}: 依頼の行の有無で返事の 1 段目の上端が同じ (±0.5px)", max(vals) - min(vals) <= 0.5 and asks, tops)
        pg.context.close()
    b.close()
print(f"{n} checks, {fail} FAIL" if fail else f"ALL OK ({n} checks)")
sys.exit(1 if fail or n == 0 else 0)
EOF
