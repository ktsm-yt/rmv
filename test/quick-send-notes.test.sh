#!/usr/bin/env bash
# クイックボタンの文を送っている間は、同じ送り先への行メモの送信 (まとめ送信枠の『送信』・1 列の送信ボタン・⌘+Enter) を止め、終わったら戻すこと  の試験。
# PC・細い PC・1 列・2 列を別々に試し、1 つが外れても残りの結果を出す。POST /send と /switch は画面の手前で止めて答えるので、端末には何も打たない。
# 実行: bash test/quick-send-notes.test.sh   (bun / uv / playwright の chromium が要る。RMV_DIR=<写し> で別の版、SHOTS=<dir> で png、WIDTHS='PC 1列' で幅を絞る)
set -u
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
HOME="$TMP" CODEX_HOME="$TMP/codex" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false \
  RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
trap 'kill %1 2>/dev/null' EXIT # %1 = 上で起こした server だけ (番号でなく、この shell の子として止める)
curl -fs --retry 5 --retry-connrefused --retry-delay 1 "$BASE/history" >/dev/null || { cat "$TMP/server.log"; exit 1; }

uv run --with playwright python - "$BASE" "$STATE/history" "${SHOTS:-}" "${WIDTHS:-PC 細いPC 1列 2列}" <<'PY'
import json, sys
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

base, history, shots, widths = sys.argv[1:]
UA = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
PHONE = dict(user_agent=UA, has_touch=True, is_mobile=True, device_scale_factor=2)
KIND = {"PC": dict(viewport=dict(width=1500, height=900), device_scale_factor=2), "細いPC": dict(viewport=dict(width=520, height=900), device_scale_factor=2),
        "1列": dict(PHONE, viewport=dict(width=360, height=800)), "2列": dict(PHONE, viewport=dict(width=884, height=1000))}
WORD, QUICK = "クイック送信中…", '#cact .q[data-t="A"]'
now = datetime.now().astimezone() - timedelta(minutes=5)

def reply(term, sid, body):
    global now
    now += timedelta(seconds=1)
    f = Path(history, now.strftime("%Y%m%dT%H%M%S000-") + sid)
    f.with_suffix(".md").write_text(f"1\\. {body}。\n")
    f.with_suffix(".json").write_text(json.dumps(dict(name=f.name + ".md", terminal="term_" + term, session_id=sid, prompt="依頼", cwd="/tmp/rmv-fixture/" + term, ts=now.isoformat(timespec="seconds"))))
    return f.name + ".md"

MOVED = reply("old", "sa", "同じ会話を前の端末で")       # 会話は同じで端末が違う
CLEARED = reply("alpha", "s0", "同じ端末の前の会話")     # 端末は同じで会話が違う (/clear の前)
OTHER = reply("beta", "sb", "別の会話")
HERE = reply("alpha", "sa", "今の会話")

STATE = """() => { const q = document.querySelector('#quickmsg'), s = document.querySelector('#send'), d = drafts.get(curName());
  return { off: s.disabled, opacity: getComputedStyle(s).opacity, word: q?.checkVisibility() ? q.textContent : '', notes: [...(d?.pins.values() ?? [])].map(p => p.comment), free: document.querySelector('#free').value, ak: akmsg.textContent }; }"""
# 行メモ・まとめ送信枠・スマホ下部バーの、見えている部品の位置。#quickmsg は別に返す
PARTS = """() => { const out = {}, box = (e) => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height].map(v => Math.round(v * 10) / 10); };
  document.querySelectorAll('#tray, #tray *, #margin .pin, #margin .pin *, #reply .blk, #reply .pin *, #dock, #dock *').forEach((e, i) => {
    if (e.id !== 'quickmsg' && e.checkVisibility() && e.getBoundingClientRect().width) out[i + ' ' + e.tagName + '#' + e.id + '.' + e.className] = box(e); });
  const q = document.querySelector('#quickmsg'); return { parts: out, word: q?.checkVisibility() ? box(q) : null, view: [innerWidth, innerHeight] }; }"""

total = bad = 0
def check(label, cond, got=""):
    global total, bad
    total += 1; bad += not cond
    print(("ok   " if cond else "FAIL ") + f"[{kind}] {label}" + ("" if cond else f" (got {got})"), flush=True)

class Screen:
    def __init__(self):
        self.ctx = browser.new_context(color_scheme="dark", **KIND[kind])
        self.pg = pg = self.ctx.new_page()
        pg.set_default_timeout(4000)
        self.sent, self.held, self.switched, self.errors = [], [], [], []
        pg.on("pageerror", lambda e: self.errors.append(str(e)))
        pg.route("**/send", lambda r: (self.sent.append(r.request.post_data_json["text"]), self.held.append(r)))
        pg.route("**/switch", lambda r: (self.switched.append(r.request.post_data_json["cmd"]), self.held.append(r)))
        pg.goto(base)
        self.open(HERE)
    def open(self, name):
        self.pg.wait_for_function("n => list.some(e => e.name === n)", arg=name)
        self.pg.evaluate("n => { showIdx(list.findIndex(e => e.name === n)); }", name)
        self.pg.wait_for_function("n => curName() === n && shownName === n && !marginFrame", arg=name)
    def press(self, sel, **k):
        l = self.pg.locator(sel).first
        l.tap(**k) if "列" in kind else l.click(**k)
    def note(self, text="行のメモ"):
        self.press("#reply .num")
        self.pg.locator(".pin textarea").last.fill(text)
    def tray(self):
        if not self.pg.locator("#send").is_visible(): self.press("#dpen")
        self.pg.locator("#send").wait_for()
        self.pg.wait_for_timeout(400) # 開く動きが終わるまで
    def panel(self):
        if kind == "1列" and not self.pg.locator("#ctext").is_visible(): self.press("#ctoggle")
        if kind == "2列" and not self.pg.locator("#ctext").is_visible(): self.press("#dpen")
        self.pg.locator("#ctext").wait_for()
    def asked(self, n):
        for _ in range(60):
            if len(self.sent) + len(self.switched) >= n: break
            self.pg.wait_for_timeout(50)
        self.pg.wait_for_timeout(60)
    def quick(self):
        self.panel()
        self.press(QUICK)
        self.asked(len(self.sent) + 1)
    def answer(self, i=0, status=200, body="{}"):
        r = self.held.pop(i)
        r.abort() if status == 0 else r.fulfill(status=status, body=body)
        self.pg.wait_for_timeout(300)
    def state(self): return self.pg.evaluate(STATE)
    def shot(self, name):
        if shots: self.pg.screenshot(path=f"{shots}/{kind}-{name}.png")

def stopped(s): return s["off"] and s["word"] == WORD and float(s["opacity"]) < 1
def free(s): return not s["off"] and s["word"] == "" and s["opacity"] == "1"

def stop_and_back(s):
    s.note(); s.tray(); s.pg.locator("#free").fill("全体のメモ")
    check("平時は『送信』が押せて、停止の字は無い", free(s.state()), s.state()); s.shot("idle")
    s.quick(); s.tray(); got = s.state(); s.shot("quick")
    check("① クイック送信中は『送信』が押せない", got["off"], got)
    check("④ 『送信』が薄く、『クイック送信中…』が見える", stopped(got), got)
    s.press("#send", force=True)
    for key in ("Meta+Enter", "Control+Enter"): s.pg.locator("#free").press(key)
    s.pg.evaluate("() => { document.activeElement.blur(); }")
    for key in ("Meta+Enter", "Control+Enter"): s.pg.keyboard.press(key)
    s.pg.evaluate("() => { sendNotes(); }"); s.pg.wait_for_timeout(150)
    check("② 押す・⌘+Enter・Ctrl+Enter でも 2 通目が出ない", s.sent == ["A"], s.sent)
    s.pg.locator("#free").press("End"); s.pg.keyboard.type("の続き"); got = s.state()
    check("③ 停止中も行メモと全体メモが残り、打ち足せる", got["notes"] == ["行のメモ"] and got["free"] == "全体のメモの続き" and stopped(got), got)
    s.answer(); got = s.state(); s.shot("done")
    check("① 送り終わると戻り、メモは残る", free(got) and got["notes"] == ["行のメモ"] and got["free"] == "全体のメモの続き", got)
    s.pg.locator("#free").press("Meta+Enter"); s.asked(2); got = s.state()
    check("② ⌘+Enter で、行メモと全体メモだけの別の 1 通になる", len(s.sent) == 2 and s.sent[1].split("\n")[1:] == ["1「今の会話。」→ 行のメモ", "全体のメモの続き"], s.sent)
    check("③ 行メモの送信中の表示は今までどおり『送信中…』", got["off"] and got["ak"] == "送信中…" and got["word"] == "", got)
    s.answer(); got = s.state()
    check("③ 送れたらメモが空になる", got["notes"] == [] and got["free"] == "" and got["ak"] == "", got)

def back_after_failure(s):
    s.note()
    for status, why in ((500, "断られた"), (0, "通信が切れた")):
        s.quick(); s.tray(); mid = s.state(); s.answer(status=status, body="試験の失敗"); got = s.state()
        check(f"① クイックの送信が{why}時も戻り、メモは残る", stopped(mid) and free(got) and got["notes"] == ["行のメモ"], (mid, got))

def message_kept(s):
    s.note(); s.tray(); s.press("#send"); s.asked(1); s.answer(status=500, body="前の失敗"); s.pg.wait_for_timeout(100)
    was = s.state()["ak"]
    s.quick(); s.tray(); mid = s.state(); s.shot("old-error"); geo = s.pg.evaluate(PARTS); s.answer(); got = s.state()
    check("前の失敗の理由が、停止中も終わった後も残る", "前の失敗" in was and mid["ak"] == got["ak"] == was and stopped(mid) and free(got), (was, mid, got))
    check("失敗の理由が出ていても、停止の字がほかの部品に重ならない", geo["word"] and not over(geo), over(geo) or geo["word"])
    s.quick(); s.tray(); s.pg.evaluate("() => document.getElementById('copy').onclick()"); later = s.state()["ak"]; s.answer()
    check("停止中に来た知らせが、終わった後も残る", later.startswith("コピー") and s.state()["ak"] == later, (later, s.state()))

def over(g): # 停止の字と重なる部品。枠そのもの (#tray・.row・#dock) と、その中の空きは数えない
    x, y, w, h = g["word"] or [0, 0, 0, 0]
    return [k for k, (a, b, c, d) in g["parts"].items() if not any(t in k for t in ("#tray", ".row", "DIV#dock")) and x < a + c and a < x + w and y < b + d - .5 and b < y + h - .5]

def nothing_moves(s):
    s.note(); s.tray(); s.pg.locator("#free").fill("全体のメモ" * 12); s.pg.evaluate("() => { document.activeElement.blur(); }"); s.pg.wait_for_timeout(200)
    a = s.pg.evaluate(PARTS)
    # 部品を開き閉めせずに送る: 画面の切り替えが混ざらないよう、ボタンと同じ呼び出しをする
    s.pg.evaluate("() => { sendText('A', false); }"); s.asked(1); b = s.pg.evaluate(PARTS); s.answer(); c = s.pg.evaluate(PARTS)
    moved = lambda p, q: [k for k in p["parts"].keys() | q["parts"].keys() if p["parts"].get(k) != q["parts"].get(k)]
    check(f"送信中も後も {len(a['parts'])} 個の部品の位置と大きさが同じ", len(a["parts"]) > 8 and not moved(a, b) and not moved(a, c), (moved(a, b), moved(a, c)))
    x, y, w, h = b["word"] or [-1, -1, 0, 0]
    check("停止の字が画面の中にあり、ほかの部品に重ならない", w > 50 and h > 8 and x >= 0 and y >= 0 and x + w <= b["view"][0] and y + h <= b["view"][1] and not over(b), (b["word"], over(b)))

def same_target(s):
    s.note(); s.quick()
    for name, what in ((CLEARED, "同じ端末の前の会話の返事"), (MOVED, "同じ会話の、前の端末の返事")):
        s.open(name); s.note("別のメモ"); s.tray(); got = s.state()
        check(f"① {what}からも止まる", stopped(got), got)
    s.open(OTHER); s.note("別の会話のメモ"); s.tray(); got = s.state()
    check("別の会話の行メモは止めない", free(got), got)
    s.press("#send"); s.asked(2)
    check("別の会話へは送れる", len(s.sent) == 2 and s.sent[1].split("\n")[1:] == ["1「別の会話。」→ 別の会話のメモ"], s.sent)
    s.answer(1) # 1 列は、別の会話へ行メモを送る間も全部の行メモの送信が止まる (前からの動き)。先に終える
    s.open(HERE); s.tray(); got = s.state()
    check("① 元の会話へ戻ると、まだ止まっている", stopped(got) and got["notes"] == ["行のメモ"], got)
    s.answer(); got = s.state()
    check("① そのまま終わると戻る", free(got), got)

def not_stopped(s):
    s.note(); s.panel(); s.pg.locator("#ctext").fill("ふつうの文") if kind != "1列" else None
    s.pg.evaluate("() => { sendText('ふつうの文', true); }"); s.asked(1); s.tray(); got = s.state()
    check("パネル入力欄の送信では止めない", free(got), got)
    s.press("#send"); s.asked(2)
    check("パネル入力欄の送信中も行メモを送れる", len(s.sent) == 2, s.sent)

def not_stopped_by_switch(s):
    s.note()
    for i, cmd in enumerate(("model", "effort")):
        s.panel()
        s.pg.evaluate("c => { const e = document.querySelector(`#cact .cpick[data-cmd=${c}]`), o = [...e.options].find(o => o.value && o.value !== e.value); e.value = o.value; e.dispatchEvent(new Event('change', { bubbles: true })); }", cmd)
        s.asked(len(s.sent) + i + 1); s.tray(); got = s.state()
        check(f"{cmd} の切り替え中は止めない", s.switched[i:] == [cmd] and free(got), (s.switched, got))
        n = len(s.sent); s.press("#send"); s.pg.wait_for_timeout(200)
        check(f"{cmd} の切り替え中も行メモを送れる", len(s.sent) == n + 1, s.sent)
        s.answer(1, 500, "試験の失敗"); s.answer(0)

def side_open(s): # 細い PC はサイドチャットの下にまとめ送信枠が並ぶ。停止の字がその枠の上の線に付いていること
    b = dict(n=1, made=now.isoformat(), replyTs=now.isoformat(), replyHead="返事", reply="r1", nth=1, state="live", queue=[], msgs=[], hand=False)
    s.pg.route("**/side?name=*", lambda r: r.fulfill(json=dict(parent="sa", herdr=True, rex=False, canOpen=True, limit=15, branches=[b], all=[])))
    s.pg.route("**/side/used", lambda r: r.fulfill(json={}))
    s.note(); s.pg.evaluate("() => { document.activeElement.blur(); sideLoad(); }"); s.pg.locator("#stabs button[data-n='1']").click(); s.pg.locator("body.side-open").wait_for()
    box = "() => ['#tray', '#quickmsg'].map(q => document.querySelector(q)).map(e => e?.checkVisibility() ? [e.getBoundingClientRect().top, e.getBoundingClientRect().bottom] : null)"
    was = s.pg.evaluate(box); s.pg.evaluate("() => { sendText('A', false); }"); s.asked(1); tray, word = s.pg.evaluate(box)
    check("サイドチャットを開いていても枠は動かず、停止の字は枠の上の線に付く", was[0] == tray and bool(word) and word[0] < tray[0] < word[1], (was, tray, word))

def one_column_button(s):
    s.note(); s.panel(); s.pg.locator("#ctext").fill("全体のメモ"); s.press(QUICK); s.asked(1); s.shot("panel-quick")
    check("① 1 列の送信ボタンもクイック送信中は押せない", s.pg.evaluate("() => csend.disabled"))
    s.press("#csend", force=True); s.pg.keyboard.press("Meta+Enter")
    s.pg.evaluate("() => { csend.onclick(); }"); s.pg.wait_for_timeout(150)
    check("② 1 列の送信ボタンからも 2 通目が出ない", s.sent == ["A"], s.sent)
    s.answer(); got = s.pg.evaluate("() => [csend.disabled, ctext.value]")
    check("① 1 列の送信ボタンが戻り、全体メモが残る", got == [False, "全体のメモ"], got)
    check("① 追記なしの成功で右パネルが閉じる", not s.pg.locator("#ctext").is_visible() and s.pg.locator("#dock").is_visible())
    s.panel()
    s.press("#csend"); s.asked(2)
    check("② 1 列の送信ボタンで、行メモと全体メモだけの別の 1 通になる", len(s.sent) == 2 and s.sent[1].split("\n")[1:] == ["1「今の会話。」→ 行のメモ", "全体のメモ"], s.sent)

with sync_playwright() as p:
    browser = p.chromium.launch()
    for kind in widths.split():
        for example in (stop_and_back, back_after_failure, message_kept, nothing_moves, same_target, not_stopped, not_stopped_by_switch) + {"1列": (one_column_button,), "細いPC": (side_open,)}.get(kind, ()):
            s = None
            try:
                s = Screen(); example(s)
                check(f"{example.__name__}: 画面のエラー 0 件", not s.errors, s.errors)
            except Exception as e:
                check(f"{example.__name__}: 最後まで試せた", False, str(e).split("\n")[0])
            finally:
                while s and s.held: s.answer(status=0)
                if s: s.ctx.close()
    browser.close()
print(f"{total} checks, {bad} failed")
sys.exit(bool(bad) or not total)
PY
