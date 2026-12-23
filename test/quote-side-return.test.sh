#!/usr/bin/env bash
# 行メモの引用に mermaid 図の <style> の字 (#mermaid-…{font…) が入らないこと  と、
# 会話へ戻った直後に人が操作したら、遅れて返ったサイドチャットの一覧で開き直さないこと  の試験。
# GET /side と POST /send は画面の手前で止めて答えるので、herdr・端末は要らない。
# 実行: bash test/quote-side-return.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で画面を png に残す。RMV_DIR=<写し> で別の版を見る)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
python3 - "$STATE/history" <<'EOF'
import json, sys
from pathlib import Path
FIG = """1\\. 図の段

```mermaid
flowchart LR
  A[受付] --> B[完了]
```

2\\. 図の無いふつうの段。`コード` と **太字** と [リンク](https://example.com)

ⅰ 項目ひとつめ
ⅱ 項目ふたつめ: A / B (推奨)

d61: 空行で区切った段落

| 案 | 内容 | 理由 |
|---|---|---|
| A | 濃い見出し | 読みやすい |
| B | 薄い見出し | 明るい背景向け |
"""
for n, body in ((1, "1\\. 会話 1 の返事。\n\n2\\. 二つめ。\n"), (2, "1\\. 会話 2 の返事。\n"), (3, FIG)):
    f = Path(sys.argv[1], f"20261220T0{n}0000000-{n}")
    f.with_suffix(".md").write_text(body)
    f.with_suffix(".json").write_text(json.dumps(dict(cwd=f"/tmp/w{n}", session_id=f"s{n}", ts=f"2026-12-20T0{n}:00:00+09:00", terminal=f"term_{n}", prompt="依頼", name=f.name + ".md")))
EOF
# 偽の Orca: 端末 3 つが動いている (送信先リストの行は動いている端末の分だけ出る)
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
t() { printf '{"handle":"term_%s","worktreePath":"/tmp/w%s","connected":true,"writable":true,"lastOutputAt":1}' "$1" "$1"; }
[ "$1 $2" = "terminal list" ] && echo "{\"ok\":true,\"result\":{\"terminals\":[$(t 1),$(t 2),$(t 3)]}}" || echo '{"ok":true,"result":{"workers":[]}}'
STUB
chmod +x "$TMP/orca"
RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN="$TMP/orca" RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" <<'EOF'
import json, sys
from urllib.parse import parse_qs, urlparse
from playwright.sync_api import sync_playwright
base, shots = sys.argv[1], sys.argv[2]
UA = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
# 行メモの引用 (図の無い 6 行)。直す前の版で控えた字
PLAIN = [["2", "図の無いふつうの段。コード と 太字 と リンクⅰ 項目ひと…"], ["2-ⅰ", "ⅰ 項目ひとつめ"], ["2-ⅱ", "ⅱ 項目ふたつめ: A / B (推奨)"],
         ["2-d61", "d61: 空行で区切った段落"], ["表 A", "A | 濃い見出し | 読みやすい"], ["表 B", "B | 薄い見出し | 明るい背景向け"]]
def branch(n):
    t = f"2026-12-20T0{n}:00:00+09:00"
    return dict(n=n, made=t, replyTs=t, replyHead="返事", reply=f"r{n}", nth=1, state="live", queue=[], msgs=[], hand=False)
with sync_playwright() as p:
    b = p.chromium.launch()
    def page(w, h, phone=False):
        pg = b.new_context(viewport=dict(width=w, height=h), color_scheme="dark", **(dict(user_agent=UA, has_touch=True, is_mobile=True) if phone else {})).new_page()
        pg.hold, pg.held, pg.sent, pg.phone = False, [], [], phone
        def side(r):
            n = int(parse_qs(urlparse(r.request.url).query)["name"][0].split("-")[1][0])
            a = lambda: r.fulfill(json=dict(parent=f"s{n}", herdr=True, rex=False, canOpen=True, limit=15, branches=[branch(n)] if n < 3 else [], all=[]))
            pg.held.append(a) if pg.hold else a()
        pg.route("**/side?name=*", side)
        pg.route("**/side/used", lambda r: r.fulfill(json={}))
        pg.route("**/send", lambda r: (pg.sent.append(r.request.post_data_json["text"]), r.fulfill(json={})))
        pg.goto(base)
        pg.wait_for_function("cchips.querySelectorAll('[data-s]').length === 3 && sideFor === curName()")
        return pg
    def until(pg, js):
        try: pg.wait_for_function(js, timeout=5000); return True
        except Exception: return False
    def conv(pg, n, wait=True): # 送信先リストの行を押す
        pg.evaluate("n => cchips.querySelector(`[data-s='${all.find((e) => e.sid === 's' + n).session}']`).click()", n)
        ok = until(pg, f"cur?.sid === 's{n}'")
        return ok and (not wait or until(pg, "sideFor === curName()"))
    def pick(pg, n): # サイドチャットタブを選ぶ (0 = メイン)
        pg.evaluate("n => document.querySelector(`#stabs button[data-n='${n}']`).click()", n)
        pg.evaluate("document.activeElement?.blur()")
    def back(pg): # 会話 1 でサイドチャットを開いたまま会話 2 へ移り、一覧を止めたまま会話 1 へ戻る
        ok = conv(pg, 1); pick(pg, 1); ok = conv(pg, 2) and ok
        pg.hold = True
        ok = conv(pg, 1, False) and ok; pg.wait_for_timeout(200)
        return ok and len(pg.held) > 0 and pg.evaluate("sideTab") == 0
    def release(pg): # 止めた一覧を返し、今出ているサイドチャットの番号 (0 = メイン)
        pg.hold = False
        while pg.held: pg.held.pop(0)()
        ok = until(pg, "sideFor === curName() && sideData.branches.length === 1"); pg.wait_for_timeout(300)
        return pg.evaluate("sideTab") if ok else "一覧が返らない"

    # ---- 行メモの引用 ----
    pg = page(1500, 1000)
    conv(pg, 3)
    drawn = until(pg, "document.querySelector('#reply pre.mermaid svg style')?.textContent.includes('#mermaid-')")
    pg.wait_for_timeout(300)
    got = []
    for a in ["1"] + [x[0] for x in PLAIN]:
        pg.evaluate("a => { const t = [...document.querySelectorAll('#reply [data-pin]')].find((x) => x.dataset.anchor === a); openPin(draftOf(curName()), t.dataset.pin, t); refresh(); }", a)
    got = pg.evaluate("[...drafts.get(curName()).pins.values()].map((p) => [p.anchor, p.quote])")
    if shots: pg.screenshot(path=f"{shots}/quote.png")
    pg.evaluate("document.activeElement?.blur()"); pg.locator("#send").click(); pg.wait_for_timeout(300)
    text = pg.sent[0] if pg.sent else ""
    check("3-①: 図のある段の行メモを送ると、届く引用に #mermaid- の字が無く、段の字と図の名札は残る", drawn and "#mermaid-" not in text and "1「図の段受付完了" in text, (drawn, text))
    check("3-②: 図の無い 6 行の引用は控えと 1 字も違わない", got[1:] == PLAIN and all(f"{a}「{q}」" in text for a, q in PLAIN), got)
    pg.context.close()

    # ---- 会話へ戻った直後 ----
    for w, h, phone, name in ((1500, 900, False, "PC"), (640, 800, False, "狭い幅 640"), (360, 800, True, "スマホ")):
        pg = page(w, h, phone)
        def note():
            n = pg.locator("#reply .num").first
            (n.tap if phone else n.click)()
            return pg.evaluate("drafts.get(curName())?.pins.size") == 1
        ok = back(pg); did = note(); n = release(pg)
        if shots: pg.screenshot(path=f"{shots}/return-note-{w}.png")
        check(f"5-① ({name}): 戻った直後、一覧が返る前に行メモを付けると、返った後もメイン", ok and did and n == 0, (ok, did, n))
        pg.evaluate("drafts.clear(); refresh()")
        if w < 900: # 広い幅の PC は、一覧が返るまで『メイン』のタブが画面に無い
            ok = back(pg); t = pg.locator("#stabs button[data-n='0']"); (t.tap if phone else t.click)(); n = release(pg)
            check(f"5-② ({name}): 『メイン』のタブを押すと開き直さない", ok and n == 0, (ok, n))
        if not phone:
            ok = back(pg); pg.keyboard.press("Escape"); n = release(pg)
            check(f"5-② ({name}): 欄の外でキーを押すと開き直さない", ok and n == 0, (ok, n))
            ok = back(pg); pg.locator("#ctext").focus(); pg.keyboard.type("abc"); n = release(pg); pg.locator("#ctext").fill("")
            check(f"5-② ({name}): パネル入力欄に字を打つと開き直さない", ok and n == 0, (ok, n))
        ok = back(pg); n = release(pg)
        check(f"5-③ ({name}): 何もしなければ、覚えたサイドチャットを開き直す", ok and n == 1, (ok, n))
        pg.context.close()

    pg = page(1500, 900)
    conv(pg, 1); pick(pg, 1); conv(pg, 2); pick(pg, 2); conv(pg, 1); one = pg.evaluate("sideTab"); conv(pg, 2); two = pg.evaluate("sideTab")
    check("5-④: 開いていたサイドチャットを会話ごとに覚える", (one, two) == (1, 2), (one, two))
    pick(pg, 0); conv(pg, 1); conv(pg, 2)
    check("5-④: メインを選んで離れた会話は、戻ってもメイン", pg.evaluate("sideTab") == 0, pg.evaluate("sideTab"))
    ok = back(pg); pg.keyboard.press("Escape"); conv(pg, 2, False); conv(pg, 1, False); n = release(pg)
    check("5-④: 操作した後、一覧が返る前にまた離れて戻っても、覚えた物は消えていない", ok and n == 1, (ok, n))
    # 会話 1 は一番古く、送信先リストの一番下。移る先の無い ↓・押しっぱなし・修飾キーだけ・同じ行をもう一度押すのは操作に数えない
    ok = back(pg); pg.keyboard.press("ArrowDown"); pg.keyboard.press("Shift"); conv(pg, 1, False); n = release(pg)
    check("5-③: 移る ↓・修飾キーだけ・送信先リストの行は操作に数えず、開き直す", ok and n == 1, (ok, n))
    conv(pg, 1); pick(pg, 1); pg.keyboard.press("ArrowUp"); ok = until(pg, "cur?.sid === 's2' && sideFor === curName()")
    pg.hold = True; pg.keyboard.press("ArrowDown"); ok = until(pg, "cur?.sid === 's1'") and ok; pg.wait_for_timeout(200); n = release(pg)
    check("5-③: ↑↓ で移って戻っても開き直す", ok and n == 1, (ok, n))
    b.close()
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
