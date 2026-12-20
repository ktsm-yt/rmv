#!/usr/bin/env bash
# 好みの保存値 (ui/mode.js の PREFS、端末ごとの localStorage) を、前の版で保存した値のまま新しい版が同じ意味で読み、同じ字で書くことの試験。
# 鍵 10 個それぞれに: 値が無い時 = 今の初期値 / 前の版が書く値 / 形の違う値 を入れて開き、画面の側の結果 (html の zoom・#reply の --rf・#rate の値・
# サイドバーの左右と開閉・右パネルの開閉・稼働リストの会話の行の開閉・終了したものの表示・見た目・送信先リストの並び) を見る。続けて操作し、保存される字が前の版と同じかを見る。
# 実行: bash rmv/test/prefs.test.sh   (bun / uv / playwright の chromium が要る)
#   前の版で同じ結果になるのを見る: mkdir -p /tmp/old && git archive <前の commit> | tar -x -C /tmp/old && RMV_DIR=/tmp/old bash test/prefs.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
stem=20261212T120000000-aaaaaaaa
printf '1\\. 段落 1 の本文。\n\n2\\. 段落 2 の本文。\n' > "$STATE/history/$stem.md"
printf '{"cwd":"/Users/i/Dev/rmv","session_id":"test-a","ts":"2026-12-12T12:00:00+09:00","name":"%s.md","terminal":"term_a"}\n' "$stem" > "$STATE/history/$stem.json"
cp "$STATE/history/$stem.md" "$STATE/latest.html"; cp "$STATE/history/$stem.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" <<'EOF'
import json, sys
from playwright.sync_api import expect, sync_playwright
base = sys.argv[1]
fail = 0
def check(label, got, want):
    global fail
    ok = got == want
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {got!r}, want {want!r})"))
    fail += 0 if ok else 1
PC = {"viewport": {"width": 1280, "height": 800}}
SP = {"viewport": {"width": 360, "height": 800}, "user_agent": "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36", "has_touch": True, "is_mobile": True}
# 画面の側で読む所。livesOpen・showDead は ui/chat.js・ui/nav.js の頂上の let (画面の外から読める)
READ = {
    "rmx.zoom": "document.documentElement.style.zoom",
    "rmx.replyFont": "document.getElementById('reply').style.getPropertyValue('--rf')",
    "rmx.ttsRate": "document.getElementById('rate').value",
    "rmx.side": "document.documentElement.classList.contains('proj-left')",
    "rmx.projR": "document.body.classList.contains('proj-closed')",
    "rmx.chat.open": "document.body.classList.contains('chat-closed')",
    "rmx.chat.lives": "livesOpen",
    "rmx.proj.dead": "showDead",
    "rmx.chat.order": "paneOrder",
}
# (鍵, 保存した値 (None = 無い), 期待する画面の側の値, 開く端末)。期待は前の版 (2ef5d0b) の読み方そのもの
CASES = [
    ("rmx.zoom", None, "", PC), ("rmx.zoom", "1.5", "1.5", PC), ("rmx.zoom", "0.8", "0.8", PC), ("rmx.zoom", "abc", "", PC),
    ("rmx.replyFont", None, "1", SP), ("rmx.replyFont", "1.6", "1.6", SP), ("rmx.replyFont", "9", "2.5", SP), ("rmx.replyFont", "abc", "1", SP),
    ("rmx.ttsRate", None, "2", PC), ("rmx.ttsRate", "1.5", "1.5", PC), ("rmx.ttsRate", "3", "3", PC), ("rmx.ttsRate", "7", "2", PC),
    ("rmx.side", None, False, PC), ("rmx.side", "left", True, PC), ("rmx.side", "right", False, PC), ("rmx.side", "left", False, SP),
    ("rmx.projR", None, True, PC), ("rmx.projR", "open", False, PC), ("rmx.projR", "closed", True, PC), ("rmx.projR", "open", True, SP),
    ("rmx.chat.open", None, False, PC), ("rmx.chat.open", "0", True, PC), ("rmx.chat.open", "1", False, PC), ("rmx.chat.open", "1", True, SP),
    ("rmx.chat.lives", None, False, PC), ("rmx.chat.lives", "1", True, PC), ("rmx.chat.lives", "0", False, PC), ("rmx.chat.lives", "true", False, PC),
    ("rmx.proj.dead", None, False, PC), ("rmx.proj.dead", "show", True, PC), ("rmx.proj.dead", "hide", False, PC), ("rmx.proj.dead", "1", False, PC),
    ("rmx.chat.order", None, False, PC), ("rmx.chat.order", "pane", True, PC), ("rmx.chat.order", "new", False, PC), ("rmx.chat.order", "Pane", False, SP),
]
def open_page(b, dev, init=""):
    ctx = b.new_context(**dev)
    pg = ctx.new_page()
    if init: pg.add_init_script(init)
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 2')", timeout=10000)
    return ctx, pg
with sync_playwright() as p:
    b = p.chromium.launch()
    # 読む: 古い版が保存した値を入れて開く
    for key, val, want, dev in CASES:
        ctx, pg = open_page(b, dev, "" if val is None else f"localStorage.setItem({json.dumps(key)}, {json.dumps(val)})")
        check(f"読む {key} = {val if val is not None else '(無い)'} ({'スマホ' if dev is SP else 'PC'})", pg.evaluate(READ[key]), want)
        ctx.close()
    # localStorage が読めない (ブラウザの設定で塞いだ) 時: 前の版と同じく、サイドバーは開き、右パネルは開き、拡大率と読み上げの速さは初期値
    ctx, pg = open_page(b, PC, "Object.defineProperty(window, 'localStorage', { get() { throw new Error('blocked') } })")
    check("読めない時: サイドバーは開く", pg.evaluate(READ["rmx.projR"]), False)
    check("読めない時: 右パネルは開く", pg.evaluate(READ["rmx.chat.open"]), False)
    check("読めない時: 拡大率は 1", pg.evaluate(READ["rmx.zoom"]), "")
    check("読めない時: 読み上げの速さは 2x", pg.evaluate(READ["rmx.ttsRate"]), "2")
    check("読めない時: サイドバーは右", pg.evaluate(READ["rmx.side"]), False)
    check("読めない時: 会話の行は畳む", pg.evaluate(READ["rmx.chat.lives"]), False)
    check("読めない時: 終了したものは隠す", pg.evaluate(READ["rmx.proj.dead"]), False)
    check("読めない時: 送信先リストは新しい順", pg.evaluate(READ["rmx.chat.order"]), False)
    pg.keyboard.press("Meta+Comma")
    alert = "#device-settings [role=alert]"
    expect(pg.locator(alert)).to_be_visible()
    ctx.close()

    for before, other in (("right", "left"), ("left", "right")):
        ctx, pg = open_page(b, PC, f"localStorage.setItem('rmx.side', '{before}')")
        tab = ctx.new_page()
        tab.goto(base)
        for page in (pg, tab):
            page.keyboard.press("Meta+Comma")
        pg.click(f"[data-side={other}]")
        assert tab.evaluate("localStorage.getItem('rmx.side')") == other
        assert tab.evaluate(READ["rmx.side"]) == (before == "left")
        tab.click(f"[data-side={before}]")
        check("別タブで表示中の位置を保存", tab.evaluate("localStorage.getItem('rmx.side')"), before)
        assert tab.evaluate(READ["rmx.side"]) == (before == "left")
        ctx.close()

    ctx, pg = open_page(b, PC)
    pg.keyboard.press("Meta+Comma")
    pg.evaluate("""() => {
        window.restore = [Storage.prototype.setItem, Storage.prototype.removeItem];
        Storage.prototype.setItem = Storage.prototype.removeItem = () => { throw Error("full") };
    }""")
    pg.select_option("#settings-rate", "1.5")
    expect(pg.locator(alert)).to_have_text("このブラウザには設定を保存できません。")
    expect(pg.locator(alert)).to_be_visible()
    pg.evaluate("[Storage.prototype.setItem, Storage.prototype.removeItem] = window.restore")
    pg.select_option("#settings-rate", "2")
    expect(pg.locator(alert)).to_be_hidden()
    ctx.close()
    # 書く: 操作した後に保存される字
    ctx, pg = open_page(b, PC, "")
    st = lambda k: pg.evaluate(f"localStorage.getItem({json.dumps(k)})")
    pg.click("#pside"); check("書く rmx.side: ⇆ で左", st("rmx.side"), "left")
    pg.click("#pside"); check("書く rmx.side: もう 1 回で右", st("rmx.side"), "right")
    pg.click("#phead [data-view=main]"); check("書く rmx.projR: 会話で開く", st("rmx.projR"), "open")
    pg.click("#phead [data-view=main]"); check("書く rmx.projR: もう 1 回で畳む", st("rmx.projR"), "closed")
    pg.click("#ctoggle"); check("書く rmx.chat.open: パネル展開トグルで畳む", st("rmx.chat.open"), "0")
    pg.click("#ctoggle"); check("書く rmx.chat.open: もう 1 回で開く", st("rmx.chat.open"), "1")
    pg.select_option("#rate", "1.5"); check("書く rmx.ttsRate: 1.5x を選ぶ", st("rmx.ttsRate"), "1.5")
    pg.select_option("#rate", "2"); check("書く rmx.ttsRate: 2x (初期値) も字で残す", st("rmx.ttsRate"), "2")
    pg.keyboard.press("Control+="); check("書く rmx.zoom: Ctrl + で 1.1", st("rmx.zoom"), "1.1")
    pg.keyboard.press("Control+0"); check("書く rmx.zoom: Ctrl 0 (初期値) で消す", st("rmx.zoom"), None)
    # 会話の行の開閉と終了したものの表示は、押す物 (会話・終了した repo がある時だけ出る。Linux では試験の会話が終了扱いにならない) が無ければ置いて押す。どちらも畳んだサイドバー・右パネルの中なので JS で押す
    PDEAD = "(document.getElementById('pdead') || document.getElementById('plist').appendChild(Object.assign(document.createElement('button'), { id: 'pdead' }))).click()"
    pg.evaluate("document.getElementById('tstat').insertAdjacentHTML('beforeend', '<div id=tl data-lives=1>x</div>'); document.getElementById('tl').click()")
    check("書く rmx.chat.lives: 会話の行を開く", st("rmx.chat.lives"), "1")
    pg.evaluate("document.getElementById('tstat').insertAdjacentHTML('beforeend', '<div id=tl data-lives=1>x</div>'); document.getElementById('tl').click()")
    check("書く rmx.chat.lives: 畳む", st("rmx.chat.lives"), "0")
    pg.evaluate(PDEAD)
    check("書く rmx.proj.dead: 終了したものも表示", st("rmx.proj.dead"), "show")
    pg.evaluate(PDEAD)
    check("書く rmx.proj.dead: 隠す", st("rmx.proj.dead"), "hide")
    pg.evaluate("document.getElementById('porder').click()")
    check("書く rmx.chat.order: 送信先の並びを固定", st("rmx.chat.order"), "pane")
    pg.evaluate("document.getElementById('porder').click()")
    check("書く rmx.chat.order: 新しい順に", st("rmx.chat.order"), "new")
    ctx.close()
    # スマホのピンチ (返事の字の大きさ)。2 本指を広げて離すと覚え、初期値 1 に戻すと消す
    ctx, pg = open_page(b, SP)
    PINCH = """(f) => { const r = document.getElementById('reply'), t = (id, x) => new Touch({ identifier: id, target: r, clientX: x, clientY: 300 });
      r.dispatchEvent(new TouchEvent('touchstart', { touches: [t(1, 150), t(2, 210)], bubbles: true }));
      r.dispatchEvent(new TouchEvent('touchmove', { touches: [t(1, 150), t(2, 150 + 60 * f)], bubbles: true, cancelable: true }));
      return new Promise((ok) => requestAnimationFrame(() => { r.dispatchEvent(new TouchEvent('touchend', { touches: [], bubbles: true })); ok(); })); }"""
    pg.evaluate(PINCH, 1.5); check("書く rmx.replyFont: ピンチで 1.5 倍", st("rmx.replyFont"), "1.5")
    pg.evaluate(PINCH, 1 / 1.5); check("書く rmx.replyFont: 1 倍 (初期値) に戻すと消す", st("rmx.replyFont"), None)
    ctx.close()
    b.close()
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
