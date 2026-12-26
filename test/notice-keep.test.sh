#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# 軽い知らせは 4 秒で自分で消え、エラーは残って、直ったら消える事の試験。
# 例 1 = 『⧉ セッション』の『コピーしました』 / 例 2 = 『写真は 10 枚までです』 / 例 3 = 知らせが出ても、入力欄の焦点と変換・『送れず』『未確認』の行・判断待ちの行が変わらない
# PC (1440) とスマホ (384) で流す。例 2 は開いた Fold (840×640) も。端末・クリップボード・/send・/paste は偽物。
# 実行: bash test/notice-keep.test.sh   (bun / uv / playwright の chromium が要る。RMV_DIR=<写し> で別の版、WIDTHS='PC' で幅、ONLY='例 2' で名前を絞る、SHOTS=<dir> で絵、VIDEO=<dir> で録画)
set -u
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
HOME="$TMP" CODEX_HOME="$TMP/codex" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false \
  RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null' EXIT
curl -fs --retry 5 --retry-connrefused --retry-delay 1 "$BASE/history" >/dev/null || { cat "$TMP/server.log"; exit 1; }

uv run --with playwright python - "$BASE" "$STATE/history" "${SHOTS:-}" "${VIDEO:-}" "${WIDTHS:-PC スマホ Fold}" "${ONLY:-}" <<'PY'
import json, sys
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

base, history, shots, video, widths, only = sys.argv[1:]
UA = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
phone = lambda w, h: dict(viewport=dict(width=w, height=h), user_agent=UA, has_touch=True, is_mobile=True)
KIND = {"PC": dict(viewport=dict(width=1440, height=900)), "スマホ": phone(384, 832), "Fold": phone(840, 640)}
now = datetime.now().astimezone() - timedelta(minutes=5)
def reply(repo, sid, body):
    global now
    now += timedelta(seconds=1)
    f = Path(history, now.strftime("%Y%m%dT%H%M%S000-") + sid)
    f.with_suffix(".md").write_text(body)
    f.with_suffix(".json").write_text(json.dumps(dict(name=f.name + ".md", terminal="term_" + repo, session_id=sid, prompt="依頼", cwd="/tmp/rmv-fixture/" + repo, ts=now.isoformat(timespec="seconds"))))
LONG = "\n\n".join(f"{i}\\. 段 {i} の見本の字。" for i in range(1, 31))  # PC でまとめ送信枠が下に貼り付く長さ
for repo, sid, body in (("gamma", "sg", "1\\. 三つ目の会話。\n"), ("beta", "sb", LONG), ("alpha", "sa", "1\\. 会話 A の返事。\n\n2\\. 二つ目の段。\n")):
    reply(repo, sid, body)
A, B, C = "term_alpha", "term_beta", "term_gamma"
COPIED, LIMIT, BROKEN = "コピーしました", "写真は 10 枚までです", "画像を貼れませんでした"
# その字を出している、見えている一番内側の要素
SEEN = """say => [...document.querySelectorAll('body *')].filter(e => e.textContent.includes(say) && ![...e.children].some(c => c.textContent.includes(say)) && e.checkVisibility({ visibilityProperty: true, opacityProperty: true }) && e.getBoundingClientRect().height)"""
# 字が出た・消えた時刻を画面の中で控える (外から測ると、やり取りの遅れが混ざる)
WATCH = """say => { const seen = %s; window.seenLog = []; window.pressLog = []; let was = 0;
  document.addEventListener('click', () => pressLog.push(performance.now()), true);
  const look = () => { const n = seen(say).length; if (n !== was) seenLog.push([performance.now(), was = n]); requestAnimationFrame(look); }; look(); }""" % SEEN

class Fail(Exception): pass
def check(cond, label, got=None):
    if not cond: raise Fail(f"{label} (got {got!r})")

class Screen:
    def __init__(s, browser, kind):
        s.kind, s.mobile, s.one = kind, kind != "PC", kind == "スマホ"
        s.ctx = browser.new_context(**KIND[kind], color_scheme="dark", **(dict(record_video_dir=video, record_video_size=KIND[kind]["viewport"]) if video else {})); s.pg = s.ctx.new_page(); s.pg.set_default_timeout(5000)
        s.pg.add_init_script("Object.defineProperty(navigator, 'clipboard', { value: { writeText: async () => {} } })")
        s.photos, s.edit, s.paste, s.send, s.errors = 0, lambda rows: rows, [], lambda r: r.fulfill(json={}), []
        s.pg.on("pageerror", lambda e: s.errors.append(str(e)))
        s.pg.route("**/send", lambda r: s.send(r)); s.pg.route("**/paste", s.on_paste); s.pg.route("**/history", s.on_history)
        s.pg.goto(base); s.shown(A)
    def on_paste(s, r):  # s.paste = 先頭から順に使う答え (偽 = 失敗、関数 = その場で決める)。空なら成功
        how = s.paste.pop(0) if s.paste else True
        if callable(how): return how(r)
        s.photos += 1
        r.fulfill(json={"path": f"/tmp/rmv-fixture/{s.photos}.png"}) if how else r.fulfill(status=500, body="試験")
    def on_history(s, r):
        res = r.fetch(); r.fulfill(response=res, json=s.edit(res.json()))
    def js(s, code, arg=None): return s.pg.evaluate(code, arg)
    def until(s, code, arg=None): s.pg.wait_for_function(code, arg=arg)
    def wait(s, ms): s.pg.wait_for_timeout(ms)
    def press(s, sel): (s.pg.locator(sel).first.tap if s.mobile else s.pg.locator(sel).first.click)()
    def shown(s, session): s.until("s => cur?.session === s && shownName === cur.name && !marginFrame", session)
    def go(s, session):
        if s.one: s.press("#ptoggle"); s.until("document.querySelector('#cchips').checkVisibility()")
        s.press(f'#cchips .chip[data-s="{session}"]'); s.shown(session)
        if s.one and s.js("document.querySelector('#cchips').checkVisibility()"): s.press("#ptoggle")
        s.until("one => !one || !document.querySelector('#cchips').checkVisibility()", s.one)
    def files(s, n): return [dict(name=f"{i}.png", mimeType="image/png", buffer=s.pg.screenshot(clip=dict(x=0, y=0, width=40, height=30))) for i in range(n)]
    def attach(s, n, button=".pin .pa"):
        fs = s.files(n)
        with s.pg.expect_file_chooser() as c: s.press(button)
        c.value.set_files(fs)
    def tray(s):
        if s.one and not s.js("document.querySelector('#send').checkVisibility()"): s.press("#dpen"); s.until("document.querySelector('#send').checkVisibility()")
    def count(s): return s.js("drafts.get(curName())?.imgs.length ?? 0")
    def seen(s, say): return s.js(f"say => ({SEEN})(say).length", say)
    # 字を囲む一番小さい箱 (札・枠) と、そばの部品の場所
    def spot(s, say):
        return s.js("""say => { const e = (%s)(say)[0]; if (!e) return null; const box = (x) => { const r = x?.getBoundingClientRect(); return r && r.height ? { l: r.left, t: r.top, r: r.right, b: r.bottom } : null; }, q = (x) => box(document.querySelector(x));
          const pin = e.closest('.pin'); return { at: box(e), main: q('main'), chat: q('#chat'), dock: q('#dock'), tray: q('#tray'), photos: q('#fimgs'), text: q('#reply'), pin: box(pin), field: box(pin?.querySelector('textarea')), inTray: !!e.closest('#tray'), inReply: !!e.closest('#reply') }; }""" % SEEN, say)
    def shot(s, name):
        if shots: s.pg.screenshot(path=f"{shots}/{name}-{s.kind}.png")

def light_place(s, label):
    """軽い知らせの場所: PC と開いた Fold は本文エリアの左下、閉じたスマホは下の部品のすぐ上"""
    p = s.spot(COPIED) or s.spot("キューに登録"); check(p and not p["inReply"], f"{label}: 知らせが、返事の外に浮いて見える", p)
    a = p["at"]; floor = p["chat"]["t"] if s.one else p["main"]["b"]
    if not s.one and p["tray"] and p["tray"]["b"] > floor - 60: floor = p["tray"]["t"]  # まとめ送信枠が下に貼り付いている時は、その上
    check(a["b"] <= floor and floor - a["b"] < 40, f"{label}: 下端のすぐ上にあり、下の部品に重ならない", p)
    check(0 <= a["l"] - p["main"]["l"] and a["r"] < p["main"]["l"] + (p["main"]["r"] - p["main"]["l"]) * .6, f"{label}: 左に寄っている", p)

def ex1(s):
    s.js(WATCH, COPIED); s.press(".reply-session button"); s.until("seenLog.length"); check(s.seen(COPIED) == 1, "例 1: 『コピーしました』が 1 つだけ出る", s.seen(COPIED))
    light_place(s, "例 1"); s.shot("ex1"); s.wait(5000)
    log, at = s.js("[seenLog, pressLog[0]]"); check(len(log) == 2 and log[1][1] == 0 and 3500 < log[1][0] - at < 4500, "例 1: 4 秒で消える (3.5 秒ではまだ見え、4.5 秒では無い)", [log, at])

def ex1_again(s):
    s.js(WATCH, COPIED); s.press(".reply-session button"); s.wait(2000); s.press(".reply-session button"); s.wait(3000)
    check(s.seen(COPIED) == 1, "例 1: 2 秒の所でもう 1 回押すと、最初から 5 秒の所でも 1 つ見える", s.js("[seenLog, pressLog]"))
    s.wait(2000); log, at = s.js("[seenLog, pressLog[1]]"); check(log[-1][1] == 0 and 3500 < log[-1][0] - at < 4500 and max(n for _, n in log) == 1, "例 1: 2 回目から 4 秒で消える", [log, at])

def ex1_tray(s):
    """まとめ送信枠が下に貼り付いている時は、その上に出す"""
    s.go(B); s.press("#reply .num"); s.tray(); s.wait(300); s.press(".reply-session button"); s.wait(300); light_place(s, "例 1 まとめ送信枠がある時")

def ex1_send(s):
    """スマホ: パネルから Codex へ送ると右パネルが閉じる。閉じた後も、札は下の部品のすぐ上にある"""
    s.edit = lambda rs: [{**{k: v for k, v in rs[0].items() if k != "can"}, "codex": True, "terminal": False, "session": "codex-sa"}] + rs[1:]
    s.pg.goto(base); s.shown("codex-sa"); s.press("#ctoggle"); s.pg.locator("#ctext").fill("送る文"); s.press("#csend"); s.until("document.body.matches('.chat-closed')"); s.wait(400)
    light_place(s, "例 1 右パネルが閉じた後")

def near(s, label):
    """エラーの場所: まとめ送信枠が見えていれば写真のすぐ下、枠を畳んだスマホは押した行メモの中の一番下"""
    p = s.spot(LIMIT); check(p and s.seen(LIMIT) == 1, f"{label}: 『{LIMIT}』が 1 つ見える", p); a = p["at"]
    if p["tray"]: check(p["inTray"] and 0 <= a["t"] - p["photos"]["b"] < 24 and a["b"] <= p["tray"]["b"], f"{label}: 写真のすぐ下", p)
    else: check(p["pin"] and a["t"] >= p["field"]["b"] and a["b"] <= p["pin"]["b"], f"{label}: 押した行メモの中の一番下", p)

def fill_up(s, photos=10):
    s.press("#reply .num"); s.pg.locator(".pin textarea").first.fill("ひとこと"); s.attach(photos); s.until("n => drafts.get(curName())?.imgs.length === n", photos)

def take_one(s):  # 写真を 1 枚外す (外す所はまとめ送信枠の中)
    s.tray(); s.press("#fimgs .cimg button")

def ex2(s):
    fill_up(s); s.shot("ex2-before"); s.attach(1); s.wait(300); near(s, "例 2"); s.shot("ex2"); check(s.count() == 10, "11 枚目は入らない", s.count())
    s.wait(6000); near(s, "例 2: 6 秒後も残る")
    s.go(B); check(not s.seen(LIMIT), "例 2: 別の返事には出ない", s.spot(LIMIT)); s.go(A); s.wait(300); near(s, "例 2: 戻ると同じ場所に出る")
    x, y = (lambda a: ((a["l"] + a["r"]) / 2, (a["t"] + a["b"]) / 2))(s.spot(LIMIT)["at"]); (s.pg.touchscreen.tap if s.mobile else s.pg.mouse.click)(x, y); s.wait(300)
    check(s.js("drafts.get(curName()).pins.size") == 1, "例 2: エラーの字を押しても行メモは外れない"); near(s, "例 2: 字を押した後")
    if s.one: s.tray(); s.wait(300); near(s, "例 2: まとめ送信枠を開くと写真の下"); s.shot("ex2-tray")
    take_one(s); s.wait(300); check(s.count() == 9 and not s.seen(LIMIT), "例 2: 1 枚外すと消える", [s.count(), s.spot(LIMIT)])

def ex2_dismiss(s):
    """0 枚から 11 枚を選んだ時は、外す写真が無いので × で消せる"""
    s.press("#reply .num"); s.attach(11); s.wait(6000); check(s.seen(LIMIT) == 1 and s.count() == 0, "例 2: 0 枚から 11 枚を選んでも残る", [s.spot(LIMIT), s.count()])
    s.press('[data-held]:visible'); s.wait(200); check(not s.seen(LIMIT) and s.js("drafts.get(curName()).pins.size") == 1, "例 2: × で消え、行メモは残る", s.spot(LIMIT))

def ex2_flash(s):
    """2 枚のうち 1 枚目の失敗は、2 枚目が入っても消えない。後から足した分が全部入ると消える"""
    s.press("#reply .num"); s.paste = [False]; s.attach(2); s.until("drafts.get(curName())?.imgs.length === 1"); s.wait(6000)
    check(s.seen(BROKEN) == 1, "例 2: 1 枚目の失敗が残る", s.seen(BROKEN)); s.attach(1); s.until("drafts.get(curName())?.imgs.length === 2"); s.wait(300)
    check(not s.seen(BROKEN), "例 2: 足し直した写真が入ると消える", s.spot(BROKEN))

def ex2_late(s):
    """A で足した写真が、B へ移った後に失敗した時は、A に戻ると出る。B には出さない"""
    held = []; s.press("#reply .num"); s.paste = [held.append]; s.attach(1); s.until("noteUploads.size"); s.wait(200); s.go(B); held[0].fulfill(status=500, body="試験"); s.until("!noteUploads.size"); s.wait(300)
    check(not s.seen(BROKEN), "例 2: 移った先には出さない", s.spot(BROKEN)); s.go(A); s.wait(300); check(s.seen(BROKEN) == 1, "例 2: 始めた会話に戻ると出る", s.seen(BROKEN))

def ex2_two(s):
    """行メモ 1 の写真の失敗は、行メモ 2 とまとめ送信枠の写真が入っても残る。行メモ 1 に足し直すか、行メモ 1 を外すと消える"""
    first, second = ".pin:has(textarea.one) .pa", ".pin:has(textarea.two) .pa"
    def fail_first(): s.paste = [False]; s.attach(1, first); s.until("!noteUploads.size"); s.wait(300); check(s.seen(BROKEN) == 1, "例 2: 行メモ 1 の写真の失敗が出る", s.seen(BROKEN))
    def add(button): n = s.count(); s.attach(1, button); s.until("n => drafts.get(curName()).imgs.length === n", n + 1); s.wait(300)
    for i, name in enumerate(("one", "two")): s.press(f"#reply .num >> nth={i}"); s.js("name => document.activeElement.classList.add(name)", name); s.pg.locator(f"textarea.{name}").fill(name)
    fail_first(); add(second); check(s.seen(BROKEN) == 1, "例 2: 行メモ 2 の写真が入っても、行メモ 1 の失敗は残る", s.seen(BROKEN))
    s.tray(); add("#fattach"); check(s.seen(BROKEN) == 1, "例 2: まとめ送信枠の写真が入っても残る", s.seen(BROKEN))
    if s.one: s.press("#dpen"); s.wait(300)
    add(first); check(not s.seen(BROKEN), "例 2: 行メモ 1 に足し直した写真が入ると消える", s.spot(BROKEN))
    fail_first(); s.js("() => { const d = drafts.get(curName()); d.pins.delete([...d.pins.keys()][0]); refresh(); }"); s.wait(300); check(not s.seen(BROKEN), "例 2: 行メモ 1 を外すと消える", s.spot(BROKEN))

def ex2_moved(s):
    """返事待ちの行の下書きが、返事が届いてパネル入力欄へ移った後も、写真を 1 枚外すと消える"""
    waiting = True
    s.edit = lambda rs: ([{**rs[0], "name": "asking-term_alpha.md", "sid": None, "askSid": "sa", "asking": dict(prompt="依頼"), "live": True, "status": "busy"}] if waiting else []) + rs
    s.pg.route("**/history/asking-*", lambda r: r.fulfill(body="1\\. 依頼の一段目。\n", content_type="text/plain; charset=utf-8"))
    s.pg.goto(base); s.until("list.some(e => e.name.startsWith('asking-'))"); s.js("() => { showIdx(list.findIndex(e => e.name.startsWith('asking-'))); }"); s.until("shownName.startsWith('asking-') && cur?.name === shownName && !marginFrame")
    s.press("#reply .num"); s.pg.locator(".pin textarea").first.fill("ひとこと"); s.attach(10, "#fattach"); s.until("drafts.get(curName())?.imgs.length === 10"); s.attach(1, "#fattach"); s.wait(300); check(s.seen(LIMIT) == 1, "例 2: 返事待ちの行で 11 枚目を断る", s.seen(LIMIT))
    waiting = False; s.js("() => { document.activeElement.blur(); return poll(); }"); s.until("document.querySelectorAll('#cimgs .cimg').length === 10"); s.wait(300); check(s.seen(LIMIT) == 1, "例 2: パネル入力欄へ移っても残る", s.seen(LIMIT))
    s.press("#cimgs button"); s.wait(300); check(s.js("document.querySelectorAll('#cimgs .cimg').length") == 9 and not s.seen(LIMIT), "例 2: 移った先で 1 枚外すと消える", s.spot(LIMIT))

NOTE = dict(name="botitem-u0.k.md", session="botitem-u0", bot="Manager", repo="Manager", head="見本の問い", ts="2026-01-01T03:00:00+09:00", live=False, terminal=False, agent=None, perm=None, asking=None, notice=dict(kind="ask", number=1, seen=False, session=None))
ROWS = """() => [...document.querySelectorAll('#cchips .chip, #tstat .note')].map(e => { const c = e.cloneNode(true); c.querySelectorAll('time').forEach(t => t.remove()); return c.outerHTML; })"""
FIELD = "() => { const f = document.querySelector('.pin textarea'); return [document.activeElement === f, f === window.wasField, f.value, f.selectionStart, imeEnds]; }"
def ex3(s):
    s.edit = lambda rs: rs + [NOTE]
    for session, how in ((B, lambda r: r.fulfill(status=409, body="断り")), (C, lambda r: r.abort("connectionreset"))):
        s.go(session); s.send = how; s.js("() => { sendText('A', false); }"); s.until("s => [...sentKeep.values()].some(f => f.reason && f.to.session === s)", session)
    s.go(A); s.js("() => { noteMore = true; return poll(); }"); s.wait(300); rows = s.js(ROWS)
    check(all(sum(word in r for r in rows) == 1 for word in ("送れず", "未確認", "判断待ち")), "『送れず』『未確認』『判断待ち』の行がある", rows)
    held = []; s.press("#reply .num"); s.paste = [held.append]; s.attach(1); s.until("noteUploads.size"); f = s.pg.locator(".pin textarea").first; f.focus(); s.js("() => { window.wasField = document.querySelector('.pin textarea'); window.imeEnds = 0; addEventListener('compositionend', () => imeEnds++, true); }")
    ime = s.ctx.new_cdp_session(s.pg); ime.send("Input.imeSetComposition", dict(text="にほん", selectionStart=3, selectionEnd=3)); s.wait(100); was = s.js(FIELD)
    check(was == [True, True, "にほん", 3, 0], "変換中の字が入っている", was)
    s.js("() => document.querySelector('.reply-session button').click()"); s.until("say => document.body.textContent.includes(say)", COPIED); s.wait(100); check(s.js(FIELD) == was, "例 3: 軽い知らせが出ても、焦点と変換中の字は同じ", s.js(FIELD))
    held[0].fulfill(status=500, body="試験"); s.until("say => document.body.textContent.includes(say)", BROKEN); s.wait(300); p = s.spot(BROKEN)
    check(s.js(FIELD) == was and p and bool(p["pin"]) == s.one, "例 3: 遅れて届いた写真のエラーが (スマホでは、変換中の行メモの中に) 出ても同じ", [s.js(FIELD), p])
    s.pg.locator("#ffile").set_input_files(s.files(11)); s.until("say => document.body.textContent.includes(say)", LIMIT); s.wait(300); check(s.js(FIELD) == was, "例 3: エラーが出ても、焦点と変換中の字は同じ", s.js(FIELD))
    s.wait(5000); s.js("poll()"); s.wait(100); check(s.js(FIELD) == was, "例 3: 軽い知らせが消えた後も同じ", s.js(FIELD))
    ime.send("Input.imeSetComposition", dict(text="日本語", selectionStart=3, selectionEnd=3)); ime.send("Input.insertText", dict(text="日本語")); s.wait(100); check(s.js(FIELD)[:3] == [True, True, "日本語"], "例 3: 変換を続けて確定できる", s.js(FIELD))
    check(s.js(ROWS) == rows, "例 3: 『送れず』『未確認』『判断待ち』の行は前と同じ", [rows, s.js(ROWS)])

CASES = [("例 1 コピーしました", ex1, "PC スマホ"), ("例 1 続けて押す", ex1_again, "PC スマホ"), ("例 1 まとめ送信枠がある時", ex1_tray, "PC スマホ"), ("例 1 送って右パネルが閉じる", ex1_send, "スマホ"),
    ("例 2 写真は 10 枚まで", ex2, "PC スマホ Fold"), ("例 2 × で消す", ex2_dismiss, "PC スマホ"), ("例 2 続く成功で消えない", ex2_flash, "PC スマホ"), ("例 2 移った後の失敗", ex2_late, "PC スマホ"),
    ("例 2 行メモが 2 つ", ex2_two, "PC スマホ Fold"), ("例 2 下書きがパネルへ移る", ex2_moved, "PC"),
    ("例 3 変換と行", ex3, "PC スマホ")]
n = bad = 0
with sync_playwright() as p:
    browser = p.chromium.launch()
    for kind in widths.split():
        for label, test, kinds in CASES:
            if only not in label or kind not in kinds.split(): continue
            n += 1; s = None
            try:
                s = Screen(browser, kind); test(s); check(not s.errors, "画面のエラーなし", s.errors); print(f"ok   [{kind}] {label}", flush=True)
            except Exception as e:
                bad += 1; print(f"FAIL [{kind}] {label}: {type(e).__name__} {str(e)[:700]}", flush=True)
                if shots and s: s.pg.screenshot(path=f"{shots}/fail-{n}.png")
            finally:
                if s: s.pg.unroute_all(behavior="ignoreErrors"); s.ctx.close()
    browser.close()
print(f"scanned {n} cases, {bad} failed")
sys.exit(1 if bad or not n else 0)
PY
