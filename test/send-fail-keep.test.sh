#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# 送信中に別の会話へ移っても、送信の失敗と送れなかった文が元の会話に残り、直るか『×』で消すまで見えること (item 731) の試験。
# パネル入力欄・クイックボタン・赤ペン (まとめ送信枠) の 3 つの口を、PC (1440) とスマホ (384) で試す。例 6 (右パネルを畳んだ時の輪) は PC だけ。
# POST /send・/paste は画面の手前で受けて答えるので、端末には何も打たない。クリップボードも偽物にする。
# 実行: bash test/send-fail-keep.test.sh   (bun / uv / playwright の chromium が要る。RMV_DIR=<写し> で別の版、WIDTHS='PC' で幅、ONLY='例 4' で名前を絞る、SHOTS=<dir> で落ちた場面の png)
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

uv run --with playwright python - "$BASE" "$STATE/history" "${SHOTS:-}" "${WIDTHS:-PC スマホ}" "${ONLY:-}" <<'PY'
import json, sys
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

base, history, shots, widths, only = sys.argv[1:]
UA = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
KIND = {"PC": dict(viewport=dict(width=1440, height=900)), "スマホ": dict(viewport=dict(width=384, height=832), user_agent=UA, has_touch=True, is_mobile=True)}
SURE = "届いているか確かめてください"
RED, YELLOW, RING_RED = "rgb(228, 66, 58)", "rgb(239, 190, 87)", "rgb(238, 117, 101)"  # 字と印の赤・黄、輪の赤 (許可待ちと同じ色)
now = datetime.now().astimezone() - timedelta(minutes=5)
def reply(repo, sid, body):
    global now
    now += timedelta(seconds=1)
    f = Path(history, now.strftime("%Y%m%dT%H%M%S000-") + sid)
    f.with_suffix(".md").write_text(f"1\\. {body}。\n")
    f.with_suffix(".json").write_text(json.dumps(dict(name=f.name + ".md", terminal="term_" + repo, session_id=sid, prompt="依頼", cwd="/tmp/rmv-fixture/" + repo, ts=now.isoformat(timespec="seconds"))))
    return f.name + ".md"
for repo, sid, body in (("delta", "sd", "四つ目の会話"), ("gamma", "sg", "三つ目の会話"), ("beta", "sb", "会話 B の返事"), ("alpha", "sa", "会話 A の前の返事"), ("alpha", "sa", "会話 A の返事")):
    LATEST = reply(repo, sid, body)
A, B, C = "term_alpha", "term_beta", "term_gamma"
TEXT = {"パネル": "パネルから送る文", "クイック": "A", "赤ペン": "赤ペンで送る文"}
MARKS = """() => Object.fromEntries([...document.querySelectorAll('#cchips .chip')].map(e => [e.dataset.s, e.querySelector('.gone-mark')?.textContent ?? '']))"""
# 見えている失敗の理由 (どこに出ているか・字・色)
WHY = """() => [...document.querySelectorAll('#cfail > span, #akfail > span, #cgone .gone-reason')].filter(e => e.checkVisibility()).map(e => [e.closest('#cfail, #akfail, #cgone').id, e.textContent, getComputedStyle(e).color])"""

class Fail(Exception): pass
def check(cond, label, got=None):
    if not cond: raise Fail(f"{label} (got {got!r})")

class Screen:
    def __init__(s, browser, kind):
        s.kind, s.mobile = kind, kind != "PC"
        s.ctx = browser.new_context(**KIND[kind], color_scheme="dark"); s.pg = s.ctx.new_page(); s.pg.set_default_timeout(5000)
        s.pg.add_init_script("Object.defineProperty(navigator, 'clipboard', { value: { writeText: async () => {} } })")
        s.held, s.sent, s.photos, s.edit, s.paste_ok, s.errors = [], [], 0, lambda rows: rows, True, []
        s.pg.on("pageerror", lambda e: s.errors.append(str(e)))
        s.pg.route("**/send", s.on_send); s.pg.route("**/paste", s.on_paste); s.pg.route("**/history", s.on_history)
        s.pg.goto(base); s.shown(A)
    def on_send(s, r): s.sent.append(r.request.post_data_json); s.held.append(r)
    def on_paste(s, r):
        s.photos += 1
        r.fulfill(json={"path": f"/tmp/rmv-fixture/{s.photos}.png"}) if s.paste_ok else r.fulfill(status=500, body="試験")
    def on_history(s, r):
        res = r.fetch(); r.fulfill(response=res, json=s.edit(res.json()))
    def js(s, code, arg=None): return s.pg.evaluate(code, arg)
    def until(s, code, arg=None): s.pg.wait_for_function(code, arg=arg)
    def press(s, sel): (s.pg.locator(sel).first.tap if s.mobile else s.pg.locator(sel).first.click)()
    def shown(s, session): s.until("s => cur?.session === s && shownName === cur.name && !marginFrame", session)
    def poll(s, n=1):
        for _ in range(n): s.js("poll()")
    def rows(s, edit): s.edit = edit; s.poll()
    def list(s, open=True):  # スマホの送信先リストはサイドバーの中
        if s.mobile and s.js("document.querySelector('#cchips').checkVisibility()") != open: s.press("#ptoggle"); s.until("on => document.querySelector('#cchips').checkVisibility() === on", open)
    def go(s, session):
        s.list(); s.press(f'#cchips .chip[data-s="{session}"]'); s.until("s => chatTo()?.session === s", session); s.shown(session)
    def panel(s, open=True):  # スマホの右パネルを開け閉めする
        if s.mobile and s.js("document.body.matches('.chat-closed')") == open: s.press("#ctoggle"); s.until("on => document.body.matches('.chat-closed') !== on", open)
    def photo(s, button):
        n = s.js("document.querySelectorAll('.cimg').length")
        with s.pg.expect_file_chooser() as c: s.press(button)
        c.value.set_files(dict(name="a.png", mimeType="image/png", buffer=s.pg.screenshot(clip=dict(x=0, y=0, width=40, height=30))))
        s.until("n => document.querySelectorAll('.cimg').length > n", n)
    def tray(s):
        if s.mobile and not s.js("document.querySelector('#send').checkVisibility()"): s.press("#dpen"); s.until("document.querySelector('#send').checkVisibility()")
    def write(s, via, photo=False):
        if via == "赤ペン":
            s.press("#reply .num"); s.pg.locator(".pin textarea").first.fill(TEXT[via])
            if photo: s.tray(); s.photo("#fattach" if s.mobile else ".pin .pa")
        else:
            s.panel()
            if via == "パネル":
                s.pg.locator("#ctext").fill(TEXT[via])
                if photo: s.photo("#cattach")
    def send(s, via):
        n = len(s.sent)
        if via == "赤ペン": s.tray(); s.press("#send")
        else: s.panel(); s.press("#csend" if via == "パネル" else '#cact .q[data-t="A"]')
        for _ in range(100):
            if len(s.sent) > n: break
            s.pg.wait_for_timeout(20)
        check(len(s.sent) == n + 1 and TEXT[via] in s.sent[-1]["text"], "1 通だけ送った", s.sent)
    def answer(s, status=200, body="試験の失敗", unsure=None, at=0):
        r = s.held.pop(at); n = s.js("sendingNotes.size + !!chatBusy")
        if status == 0: r.abort("connectionreset")
        elif status == 200: r.fulfill(json={})
        else: r.fulfill(status=status, body=body, headers={} if unsure is None else {"X-Rmv-Unconfirmed": unsure})
        s.until("n => sendingNotes.size + !!chatBusy < n", n); s.poll()
    def mark(s, session): return s.js(MARKS).get(session)
    def why(s): return s.js(WHY)
    def field(s): return s.js("() => [ctext.value, document.querySelectorAll('#cimgs .cimg').length]")
    def notes(s): return s.js("() => [...document.querySelectorAll('.pin textarea')].map(e => e.value)")
    def clean(s, session=A): return not s.mark(session) and not s.why() and not s.js("cfail.textContent + akfail.textContent")
    def dismiss(s): s.press(f"#{s.why()[0][0]} button")

def left(s, via, photo=False):  # A で送り、待つ間に B へ移る
    s.write(via, photo); s.send(via); s.go(B)

def nothing_on_b(s, label):
    s.list(False); s.panel()
    check(not s.js("cmsg.textContent + akmsg.textContent"), f"{label}: B の入力欄のそばに何も出ない", s.why())
    check(s.field() == ["", 0] and not s.notes(), f"{label}: B の欄に A の文も写真も出ない", [s.field(), s.notes()])

def text_is_back(s, via, photo):
    if via == "パネル": check(s.field() == [TEXT[via], int(photo)], "A の入力欄に文と写真がある", s.field())
    if via == "赤ペン": check(s.notes() == [TEXT[via]] and s.js("drafts.get(curName()).imgs.length") == int(photo), "A の赤メモに文と写真がある", s.notes())

def ex1_2_3_5(s, via):
    photo = via != "クイック"
    left(s, via, photo); check(not s.mark(A), "答えが来るまで印は無い")
    s.answer(409, "断りの理由"); s.list()
    check(s.mark(A) == "送れず" and s.js("s => getComputedStyle(document.querySelector(`#cchips [data-s=${s}] .gone-mark`)).color", A) == RED, "例 1: A の行に赤い『送れず』", s.js(MARKS))
    check(not s.mark(B) and not s.js("!!document.querySelector('#cgone')"), "例 1: ほかの行と一番下の行には出ない", s.js(MARKS))
    nothing_on_b(s, "例 1・5")
    where = "akfail" if via == "赤ペン" and not s.mobile else "cfail"
    for turn in range(2):  # 時間がたっても、行き来しても消えない
        s.go(A); s.poll(3); s.panel()
        w = s.why()
        check(len(w) == 1 and w[0][0] == where and "断りの理由" in w[0][1] and SURE not in w[0][1] and w[0][2] == RED, f"例 2: A に戻ると入力欄のそばに赤い理由が 1 つ ({turn})", w)
        text_is_back(s, via, photo)
        s.panel(False); s.go(B); nothing_on_b(s, f"例 2 往復 {turn}"); s.panel(False)
    s.go(A)
    if via != "赤ペン": s.panel()
    elif s.mobile: s.tray(); check([w[0] for w in s.why()] == ["akfail"], "例 2: まとめ送信枠を開くと、その中に出る", s.why())
    s.send(via); check(s.mark(A) == "送れず" and len(s.why()) <= 1, "例 3: 送り直している間は残る", [s.mark(A), s.why()])
    s.answer(); check(s.clean(), "例 3: 届くと印も理由も消える", [s.mark(A), s.why()])
    check(not s.held and len(s.sent) == 2, "送ったのは 2 通だけ", len(s.sent))

def ex3_dismiss(s, via):
    s.write(via, via == "パネル"); s.send(via); s.answer(409, "断りの理由")
    before = s.js("() => [...document.querySelectorAll('#cchips .chip')].map(e => { const r = e.getBoundingClientRect(); return [r.y, r.height]; })")
    check(s.mark(A) == "送れず" and len(s.why()) == 1, "理由が 1 つ出ている", s.why())
    s.dismiss(); check(s.clean(), "例 3: 『×』で印も理由も消える", [s.mark(A), s.why()])
    text_is_back(s, via, via == "パネル")
    if via == "パネル" and not s.mobile:  # 送れずに残した文と、まだ送っていない書きかけを、記録で見分けられる
        s.go(B); s.pg.locator("#ctext").fill("まだ送っていない文"); s.go(C)
        f = s.js("() => Object.fromEntries([...sentKeep.values()].filter(hasKeptDraft).map(f => [readChatDraft(f.key), !!f.failed]))")
        check(f == {TEXT[via]: True, "まだ送っていない文": False}, "『×』の後も、送れなかった文と書きかけは記録で別", f)
        s.go(B); s.pg.locator("#ctext").fill(""); s.go(A)
    s.poll(2); s.go(B); s.go(A); check(s.clean(), "例 3: 行き来しても戻らない", s.why())
    after = s.js("() => [...document.querySelectorAll('#cchips .chip')].map(e => { const r = e.getBoundingClientRect(); return [r.y, r.height]; })")
    if not s.mobile: check(all(abs(x - y) < .6 for p, q in zip(before, after) for x, y in zip(p, q)), "印が出ても消えても、送信先リストの行の位置と高さは同じ", [before, after])

def ex3_gone_for_good(s, first, second, then):
    """別の口で続けて失敗 → 『×』→ 別の送信が届く: 下に隠れていた 1 つ目の知らせも戻らない"""
    s.write(first); s.send(first); s.answer(409, "1 つ目の理由")
    s.panel(); s.write(second); s.send(second); s.answer(409, "2 つ目の理由")
    w = s.why(); check(len(w) == 1 and "2 つ目の理由" in w[0][1], "新しい理由が 1 つ出ている", w)
    s.dismiss(); check(s.clean(), "例 3: 『×』で印も理由も消える", [s.mark(A), s.why()])
    if then != second: s.write(then)
    s.send(then); s.answer(); s.poll(2); check(s.clean(), f"例 3: 『×』の後に {then} が届いても戻らない", [s.mark(A), s.why()])
    s.panel(False); s.go(B); s.go(A); s.panel(); check(s.clean(), "行き来しても戻らない", [s.mark(A), s.why()])

def typed(s):  # スマホ: 送った後、届くのを待つ間に、見えている欄の終わりへ字を足す
    f = s.pg.locator("#free" if s.js("document.querySelector('#free').checkVisibility()") else "#ctext"); f.press("End"); s.pg.keyboard.insert_text("足した字")

def ex3_typed(s, first, then):
    """スマホ: 送れなかった文が届いたら、待つ間に欄へ字を足していても、印も理由も消える。足した字は欄に残る"""
    text = TEXT["パネル"]
    if first == "全体メモ": s.write("赤ペン"); s.tray(); s.pg.locator("#free").fill(text); s.send("赤ペン")
    else: s.write("パネル"); s.send("パネル")
    s.answer(409, "断りの理由")
    if first == "全体メモ": s.press(".pin [data-x]"); s.until("!document.querySelector('.pin')")  # 行メモを外し、全体メモだけが残る
    check(s.mark(A) == "送れず", "失敗の印", s.mark(A))
    if then == "赤ペン": s.panel(False); s.write("赤ペン")
    s.send(then); check(text in s.sent[-1]["text"], "送れなかった文も一緒に送った", s.sent[-1]); typed(s); s.answer()
    if shots: s.panel(); s.list(); s.pg.screenshot(path=f"{shots}/typed-{first}-{then}-list.png"); s.list(False)
    s.panel()
    if shots: s.pg.screenshot(path=f"{shots}/typed-{first}-{then}.png")
    check(s.clean(), "例 3: 届くと印も理由も消える", [s.mark(A), s.why()])
    check(s.field()[0] == "足した字" and len(s.sent) == 2, "足した字だけが欄に残る", [s.field(), len(s.sent)])

def ex3_photo_left(s):
    """スマホ: 写真つきの文が送れず、字だけが『まとめ送信』で届いた: 写真はまだ送れていないので、印と理由は残る"""
    s.write("パネル", True); s.send("パネル"); s.answer(409, "断りの理由"); s.panel(False); s.write("赤ペン"); s.send("赤ペン"); s.answer(); s.panel()
    check(s.field() == ["", 1] and not s.sent[-1]["images"], "写真は運ばれず、欄に残っている", [s.field(), s.sent[-1]])
    w = s.why(); check(s.mark(A) == "送れず" and len(w) == 1 and "断りの理由" in w[0][1], "写真の分の印と理由が残る", [s.mark(A), w])

def ex3_older(s):
    """赤ペンが失敗 → クイックボタンも失敗 → クイックボタンだけ届く: 赤ペンの印と理由は残る"""
    s.write("赤ペン"); s.send("赤ペン"); s.answer(409, "赤ペンの理由"); s.send("クイック"); s.answer(409, "クイックの理由")
    w = s.why(); check(len(w) == 1 and "クイックの理由" in w[0][1], "新しい理由が 1 つ出ている", w)
    s.send("クイック"); s.answer(); s.poll(2)
    w = s.why(); check(s.mark(A) == "送れず" and len(w) == 1 and "赤ペンの理由" in w[0][1], "赤ペンの印と理由が残る", [s.mark(A), w])
    s.send("赤ペン"); s.answer(); check(s.clean() and not s.notes(), "赤ペンも届くと消える", [s.mark(A), s.why(), s.notes()])

FAILED = "() => Object.fromEntries([...sentKeep.values()].filter(hasKeptDraft).map(f => [readChatDraft(f.key), !!f.failed]))"
def failed_text(s):
    """PC: 送れなかった文の記録の印: その文が手元に残っている間だけ付く (画面には出ない)"""
    text = TEXT["パネル"]; seen = lambda want, label: check(s.js(FAILED) == want, f"記録の印: {label}", s.js(FAILED))
    s.write("パネル"); s.send("パネル"); s.answer(409); s.dismiss(); seen({text: True}, "『×』の後")
    s.send("クイック"); s.answer(); check(s.field()[0] == text, "入力欄の文は残る", s.field()); seen({text: True}, "クイックボタンが届いた後")
    s.send("クイック"); s.answer(409); s.dismiss(); s.send("クイック"); s.answer(); seen({text: True}, "クイックボタンも失敗 → 『×』→ 届いた後")
    s.send("パネル"); s.answer(); check(s.field()[0] == "", "送り直した文は消える", s.field())
    check(True not in s.js(FAILED).values(), "記録の印: 送り直しが届いた後", s.js(FAILED))
    s.pg.locator("#ctext").fill("まだ送っていない文"); s.send("クイック"); s.answer(409); s.dismiss(); s.send("クイック"); s.answer()
    check(True not in s.js(FAILED).values(), "記録の印: 送り直しが届いた後に書いた文には付かない", s.js(FAILED))

def dismissed_then_gone(s):
    """スマホ: 『×』の後にクイックボタンが届いて行が消えても、一番下に行は出ず、自動の再読み込みも待たせない"""
    s.write("パネル"); s.send("パネル"); s.answer(409); s.dismiss(); s.send("クイック"); s.answer()
    check(s.field()[0] == TEXT["パネル"] and not s.js("holdPanelReload()"), "文は欄に残り、再読み込みは待たせない", [s.field(), s.js("holdPanelReload()")])
    s.rows(lambda rows: [r for r in rows if r["session"] != A]); s.poll(2); check(not bottom(s), "行が消えても、一番下に行は出ない", bottom(s))

def pinned(s):
    """A を開いて、送り先だけ B に置く (本文と送り先が違う形を直に作る)"""
    s.pg.goto(f"{base}/?s={A}"); s.shown(A); s.js("s => { chatPins[''] = s; renderChat(); }", B); s.panel()
    check(s.js("chatTo().session") == B, "送り先は B・開いている返事は A", s.js("chatTo().session"))

def new_reply_a(rows):  # A の端末で /clear した後の会話の返事が届く
    return [dict(next(r for r in rows if r["session"] == A), name="20991231T000000000-sa2.md", sid="sa2", ts=datetime.now().astimezone().isoformat())] + rows

def ex2_other_reply(s, via):
    """送り先と開いている返事が違う会話の時も、送った欄のそばに理由と『×』が出る"""
    s.pg.route("**/history/20991231*", lambda r: r.fulfill(body="1\\. A の /clear の後の返事。\n"))
    pinned(s); s.write(via); s.send(via); check(s.sent[-1]["name"].endswith("-sb.md"), "送ったのは B", s.sent)
    s.answer(409, "断りの理由")
    def near(label):
        w = s.why(); check(len(w) == 1 and w[0][0] == "cfail" and "断りの理由" in w[0][1] and s.js("cfail.querySelector('button').checkVisibility()"), f"例 2: {label}、理由と『×』が送った欄のそばにある", w)
    near("失敗した時"); s.poll(3); near("時間がたっても")
    s.js("() => showIdx(1)"); s.until("cur?.sid === 'sa' && !following && shownName === cur.name"); near("同じ会話の前の返事を開いても")
    s.js("() => { SESS = 'term_gamma'; }"); s.poll(); check(not s.why(), "自分で C を選んだ画面には出さない", s.why())
    s.js("() => { SESS = 'term_alpha'; return showIdx(0); }"); s.poll(); s.shown(A); near("送った時に開いていた A の返事に戻ると")
    s.js("() => { document.activeElement.blur(); }"); s.rows(new_reply_a)
    if s.mobile or via == "クイック": s.until("cur?.sid === 'sa2' && shownName === cur.name")  # PC は、入力欄に文が残っている間は新しい返事に進まない
    near("A に /clear の後の返事が届いて、画面が自動で進んでも")
    s.dismiss(); check(s.clean(B), "例 3: 『×』で印も理由も消える", [s.js(MARKS), s.why()])
    s.send(via); s.answer(409, "断りの理由"); near("もう一度失敗した時"); s.send(via); s.answer(); check(s.clean(B), "例 3: 届くと消える", [s.js(MARKS), s.why()])

def ex2_other_reply_pen(s):
    """送り先が B のまま、A の返事に書いた赤ペンの失敗は、まとめ送信枠の中に出る。B への失敗と混ざらない"""
    pinned(s); s.write("パネル"); s.send("パネル"); s.answer(409, "B の理由"); s.panel(False)
    s.write("赤ペン"); s.send("赤ペン"); check(s.sent[-1]["name"] == LATEST, "赤ペンは A へ", s.sent); s.answer(409, "A の理由")
    near = lambda: {w[0]: w[1] for w in s.why()}
    check("A の理由" in near().get("akfail", "") and "A の理由" not in near().get("cfail", ""), "まとめ送信枠の中に A の理由", near())
    if not s.mobile: check("B の理由" in near().get("cfail", ""), "パネル入力欄のそばに B の理由", near())
    check([s.mark(A), s.mark(B)] == ["送れず", "送れず"], "両方の行に印", s.js(MARKS))
    s.press("#akfail button"); check("akfail" not in near() and [s.mark(A), s.mark(B)] == ["", "送れず"], "『×』は A だけを消す", [near(), s.js(MARKS)])

def asked(s):
    """A が依頼の行になる。返した辞書の字を替えると、次の依頼に替わる"""
    now = dict(sid="sa", prompt="依頼 1"); s.edit = lambda rows: [dict(rows[0], name="asking-term_alpha.md", sid=None, askSid=now["sid"], asking=dict(prompt=now["prompt"]))] + rows
    s.pg.route("**/history/asking-*", lambda r: r.fulfill(body="(返事待ち)\n\n" + now["prompt"]))
    return now

def pen_on_ask(s): s.press('#reply [data-pin="1"]'); s.pg.locator(".pin textarea").first.fill(TEXT["赤ペン"])

def moved_text(s, label): f = s.js(FAILED); check([v for k, v in f.items() if TEXT["赤ペン"] in k] == [True], f"記録の印: {label}", f)
def failed_note_moved(s):
    """PC: 送れなかった行メモは、/clear の後の依頼で元の会話の下書きへ移っても、送れなかった文の印が付いている"""
    now = asked(s); s.pg.goto(base); s.shown(A); pen_on_ask(s); s.send("赤ペン"); s.answer(409); s.dismiss()
    now.update(sid="s2", prompt="依頼 2"); s.js("() => { document.activeElement.blur(); }"); s.poll(2)
    moved_text(s, "移した行メモ")
    now.update(sid="sa", prompt="依頼 3"); s.poll(2); s.send("クイック"); s.answer(); moved_text(s, "元の会話に戻り、クイックボタンが届いた後")

def ex2_other_reply_ask(s):
    """スマホ: 送り先が B のまま、A の依頼の行に書いた赤ペンを、依頼が替わって止めた時も、理由が見える (まとめ送信枠は隠れる)"""
    now = asked(s); pinned(s); s.panel(False); pen_on_ask(s); s.tray(); now["prompt"] = "依頼 2"; s.press("#send"); s.until("sendingNotes.size === 0 && [...sentKeep.values()].some(f => f.reason)"); s.poll(2)
    s.panel(); w = s.why(); check(len(w) == 1 and w[0][0] == "cfail" and "依頼が替わったか終わったので、送りませんでした" in w[0][1] and not s.sent, "例 2: 止めた理由が見える", w)
    s.go(A); s.panel(); s.send("クイック"); s.answer(); w = s.why(); check(len(w) == 1 and "依頼が替わったか" in w[0][1], "クイックボタンが届いても、パネルの下書きへ移した行メモの理由は残る", w)
    s.panel(); s.press("#csend"); s.until("chatBusy === 'send'"); s.pg.wait_for_timeout(100); check(len(s.sent) == 2 and TEXT["赤ペン"] in s.sent[-1]["text"], "移した行メモを送った", s.sent); typed(s); s.answer(); s.panel(); check(s.clean() and s.field()[0] == "足した字", "例 3: 移した行メモが届くと印も理由も消える", [s.mark(A), s.why(), s.field()])

def ex4(s, via):
    for status, unsure, yellow in ((0, None, True), (502, None, True), (409, "1", True), (502, "0", False)):
        left(s, via) if via == "クイック" or not s.sent else (s.send(via), s.go(B))
        s.answer(status, "断りの理由", unsure); s.list()
        check(s.mark(A) == ("未確認" if yellow else "送れず"), f"例 4: {status} (印 {unsure}) の行", s.js(MARKS))
        check(s.js("s => getComputedStyle(document.querySelector(`#cchips [data-s=${s}] .gone-mark`)).color", A) == (YELLOW if yellow else RED), "例 4: 行の印の色")
        s.go(A)
        if via != "赤ペン": s.panel()
        w = s.why(); check(len(w) == 1 and w[0][1].endswith(SURE) == yellow and w[0][2] == (YELLOW if yellow else RED), f"例 4: {status} (印 {unsure}) の理由", w)
        if status == 0: check("通信が切れました" in w[0][1], "例 4: 通信が切れた", w)
        if via != "赤ペン": s.panel()

def ex5_other_text(s):
    """クイックボタン・赤ペンの失敗で、パネル入力欄の書きかけは動かない。B の書きかけにも混ざらない"""
    s.go(B); s.panel(); s.pg.locator("#ctext").fill("B の書きかけ"); s.panel(False); s.go(A)
    s.panel(); s.pg.locator("#ctext").fill("A の別の文"); s.panel(False)
    for via in ("クイック",) if s.mobile else ("クイック", "赤ペン"):  # スマホの全体メモ欄はパネル入力欄と同じ下書きで、赤ペンと一緒に送る
        s.write(via); s.send(via); s.go(B); s.answer(409); s.panel()
        check(s.field()[0] == "B の書きかけ", f"{via}: B の欄は動かない", s.field()); s.panel(False); s.go(A); s.panel()
        check(s.field()[0] == "A の別の文", f"{via}: A の書きかけは動かない", s.field()); s.panel(False)
    if not s.mobile: check(s.notes() == [TEXT["赤ペン"]], "赤メモも残る", s.notes())
    s.go(C); s.write("パネル"); s.send("パネル"); s.go(B); s.answer(409); s.panel()
    check(s.field()[0] == "B の書きかけ", "パネル: B の書きかけに混ざらない", s.field()); s.panel(False); s.go(C); s.panel()
    check(s.field()[0] == TEXT["パネル"], "パネル: 送った会話の欄に文が戻る", s.field())

def ex6(s):
    ring = lambda: s.js("() => { const c = getComputedStyle(ctoggle).boxShadow; return c === 'none' ? '' : c.split(' 0px')[0]; }")
    s.pg.locator("#ctext").fill("書きかけ"); s.go(B); s.js("document.activeElement.blur()")
    s.press("#ctoggle"); check(ring() == "", "例 6: 書きかけだけでは輪は付かない", ring()); s.press("#ctoggle")
    s.go(A); s.pg.locator("#ctext").fill(""); left(s, "クイック"); s.answer(0)
    s.press("#ctoggle"); check(ring() == YELLOW, "例 6: 未確認だけなら黄の輪", ring()); s.press("#ctoggle")
    s.write("クイック"); s.send("クイック"); s.answer(409)
    s.press("#ctoggle"); check(ring() == RING_RED, "例 6: 赤と黄の両方なら赤い輪", ring()); s.press("#ctoggle")
    s.dismiss(); s.press("#ctoggle"); check(ring() == YELLOW, "例 6: 赤を消すと黄の輪に戻る", ring()); s.press("#ctoggle")
    s.go(A); s.send("クイック"); s.answer(409)
    s.rows(lambda rows: [dict(r, live=True, perm=dict(tool="Bash", id="p1")) if r["session"] == C else r for r in rows])
    s.dismiss(); s.press("#ctoggle"); check(ring() == RING_RED, "例 6: 許可待ちが残っていれば輪も残る", ring())
    s.rows(lambda rows: rows); check(ring() == "", "例 6: 全部無くなると輪も消える", ring())

def bottom(s):
    s.list(); return s.js("() => [...document.querySelectorAll('#cgone .gone-row')].filter(e => e.checkVisibility()).map(e => e.innerText.replace(/\\s+/g, ' ').trim())")

def ex7(s, via):
    photo = via != "クイック"
    left(s, via, photo); s.answer(409, "断りの理由")
    s.rows(lambda rows: [r for r in rows if r["session"] != A]); g = bottom(s)
    check(len(g) == 1 and all(x in g[0] for x in ("alpha", "送れず", "断りの理由", "×")) and (via == "クイック" or TEXT[via] not in g[0]), "例 7: 一番下の行に名前・印・理由・×。文は出ない", g)
    check(s.js("cgone === cchips.lastElementChild && !cgone.querySelector('[data-s], img') && !cchips.querySelector('.chip[data-s=term_alpha]')"), "例 7: リストの一番下で、送り先にできない")
    if photo:
        s.press("#cgone .gone-toggle"); body = s.pg.locator("#cgone .gone-body")
        check(TEXT[via] in body.inner_text() and body.locator("img").count() == 1, "例 7: 押すと文と写真が出る", body.inner_text())
        s.press("#cgone .gone-toggle"); check(not body.count(), "例 7: もう一度押すと閉じる")
    check(s.js("chatTo()?.session") == B and len(s.sent) == 1, "例 7: 送り先は B のまま")
    s.rows(lambda rows: rows); check(s.mark(A) == "送れず" and not bottom(s), "A が一覧に戻ると、行の印に戻り、一番下の行は消える", [s.mark(A), bottom(s)])
    s.rows(lambda rows: [r for r in rows if r["session"] != A]); bottom(s); s.press("#cgone .gone-dismiss")
    check("送れず" not in " ".join(bottom(s)), "例 7: 『×』で知らせが消える", bottom(s))

def lost_while_open(s, via):
    """A を選んだまま A の行が消えて送り先が B に替わる: A の文と写真は B の欄に残らず、B へ送れない"""
    s.write(via, True); s.send(via); s.answer(409, "断りの理由")
    s.rows(lambda rows: [r for r in rows if r["session"] != A]); s.until("s => chatTo()?.session === s", B); s.shown(B)
    nothing_on_b(s, "行が消えた時"); g = bottom(s); check(len(g) == 1 and "送れず" in g[0], "A は一番下の行に残る", g)
    s.list(False); s.panel(); n = len(s.sent); s.press("#csend"); s.js("document.querySelector('#send').onclick({})"); s.pg.wait_for_timeout(100)
    check(len(s.sent) == n, "B へは何も送らない", s.sent)

def after_clear(s, via):
    """端末で /clear した後は別の会話: 印・理由・文・写真を渡さない"""
    left(s, via, via != "クイック"); s.answer(409, "断りの理由")
    new = lambda rows: [dict(rows[0], name="20991231T000000000-s2.md", sid="s2", session=A, ts=datetime.now().astimezone().isoformat())] + rows
    s.pg.route("**/history/20991231*", lambda r: r.fulfill(body="1\\. 次の会話の返事。\n")); s.rows(new)
    g = bottom(s); check(not s.mark(A) and len(g) == 1 and "送れず" in g[0] and "断りの理由" in g[0], "行に印は無く、一番下の行に残る", [s.js(MARKS), g])
    s.go(A); s.panel(); check(not s.why() or s.why()[0][0] == "cgone", "次の会話の入力欄のそばに理由は無い", s.why())
    check(s.field() == ["", 0] and not s.notes(), "次の会話の欄に文も写真も無い", [s.field(), s.notes()])

def both(s):
    left(s, "クイック"); s.answer(409, "A の失敗"); s.write("クイック"); s.send("クイック"); s.answer(409, "B の失敗")
    s.list(); check([s.mark(A), s.mark(B)] == ["送れず", "送れず"], "両方の行に印", s.js(MARKS))
    s.go(A); s.send("クイック"); s.answer(); check([s.mark(A), s.mark(B)] == ["", "送れず"], "片方を直しても、もう片方は残る", s.js(MARKS))

def with_wait(s):
    """許可待ち・返事待ちの印は、失敗の印と並んで残る"""
    left(s, "クイック"); s.answer(409); dot = lambda: s.js("s => document.querySelector(`#cchips [data-s=${s}] > i`).className", A)
    for want, extra in (("perm", dict(perm=dict(tool="Bash", id="p1"))), ("wait", dict(status="waiting"))):
        s.rows(lambda rows: [dict(r, live=True, **extra) if r["session"] == A else r for r in rows]); s.list()
        check(want in dot() and s.mark(A) == "送れず", f"{want} の印と『送れず』が両方出る", [dot(), s.mark(A)])

def again(s, via):
    s.write(via); s.send(via); s.answer(409, "1 回目の理由"); s.send(via); s.answer(409, "2 回目の理由")
    w = s.why(); check(len(w) == 1 and "2 回目の理由" in w[0][1], "理由は新しい物 1 つだけ", w)

def overtaken(s, late):
    """スマホ: 先に始めたパネルの送信が後から終わっても、後に始めた赤ペンの失敗を消さない・書き換えない"""
    s.write("赤ペン"); s.panel();
    s.pg.locator("#ctext").fill(TEXT["パネル"]); s.js("() => { sendText(ctext.value, true); }"); s.until("chatBusy === 'send'")
    for _ in range(50):
        if s.held: break
        s.pg.wait_for_timeout(20)
    s.js("() => { sendNotes(); }"); s.until("sendingNotes.size === 1")
    for _ in range(50):
        if len(s.held) == 2: break
        s.pg.wait_for_timeout(20)
    check(len(s.held) == 2, "2 つの送信が重なっている", len(s.held))
    s.answer(409, "後に始めた失敗", at=1); s.answer(late, "先に始めた失敗")
    f = s.js("[...sentKeep.values()].filter(f => f.reason).map(f => f.reason)")
    check(len(f) == 1 and "後に始めた失敗" in f[0] and s.mark(A) == "送れず", "後に始めた送信の失敗が残る", [f, s.mark(A)])

def notices(s, via):
    """ほかの知らせが出ても、理由と × が残る"""
    s.write(via); s.send(via); s.answer(409, "断りの理由"); was = s.why(); check(len(was) == 1, "理由が出ている", was)
    x = lambda: s.js("[...document.querySelectorAll('#cfail button, #akfail button')].filter(e => e.checkVisibility()).length")
    if via == "赤ペン": s.js("() => { document.getElementById('copy').onclick(); }"); s.until("aknote.textContent === 'コピーしました'")
    s.paste_ok = False
    if via == "赤ペン": s.pg.locator("#ffile").set_input_files(dict(name="a.png", mimeType="image/png", buffer=b"x")); s.until("aknote.textContent.includes('画像を貼れません')")
    else: s.panel(); s.pg.locator("#cfile").set_input_files(dict(name="a.png", mimeType="image/png", buffer=b"x")); s.until("cnote.textContent.includes('画像を貼れません')")
    check(s.why() == was and x() == 1, "写真の知らせが出ても理由と × が残る", [s.why(), x()])
    s.js("n => { const i = list.findIndex(e => e.name === n); showIdx(i); }", LATEST); s.poll(2)
    check(s.why() == was and x() == 1, "返事を描き直しても残る", s.why())
    s.dismiss(); check(s.clean(), "× は効く", s.why())

def codex(s):
    """Codex: 返事から送った赤ペンの失敗を、同じ会話の pane の行に出す"""
    def rows(rs):
        r = dict(rs[0], codex=True, terminal=False, session="codex-sa", sid="sa"); r.pop("can", None)
        return [r, dict(r, name="codex-pane-w-p.md", session="codex-pane-w-p", codexPane=True, titleSid=True, live=True, status="done", label="試験", ts=None)] + [x for x in rs[1:] if x["session"] != A]
    s.edit = rows; s.pg.goto(base); s.shown("codex-sa"); s.write("赤ペン"); s.send("赤ペン"); s.go(B); s.answer(409, "断りの理由")
    check(s.mark("codex-pane-w-p") == "送れず" and not bottom(s), "pane の行に印", [s.js(MARKS), bottom(s)])

CASES = [(f"例 1・2・3・5 {v}", ex1_2_3_5, v) for v in TEXT] + [(f"例 3 『×』 {v}", ex3_dismiss, v) for v in TEXT] + [(f"例 3 『×』の後に届く {a} → {b} → {c}", ex3_gone_for_good, a, b, c) for a, b, c in (("パネル", "クイック", "クイック"), ("赤ペン", "パネル", "パネル"), ("赤ペン", "クイック", "クイック"), ("パネル", "クイック", "パネル"))] \
    + [(f"例 3 待つ間に字を足して届く {a} → {b}", ex3_typed, a, b) for a, b in (("パネル", "赤ペン"), ("パネル", "パネル"), ("全体メモ", "パネル"))] + [("例 3 写真だけ残る", ex3_photo_left), ("例 3 先に失敗した赤ペンが残る", ex3_older)] \
    + [("送れなかった文の記録の印", failed_text), ("送れなかった文の記録の印 移した行メモ", failed_note_moved), ("『×』の後に行が消える", dismissed_then_gone)] + [(f"例 2 送り先と開いている返事が違う {v}", ex2_other_reply, v) for v in ("パネル", "クイック")] + [("例 2 送り先と開いている返事が違う 赤ペン", ex2_other_reply_pen), ("例 2 送り先と開いている返事が違う 依頼が替わった", ex2_other_reply_ask)] \
    + [(f"例 4 {v}", ex4, v) for v in TEXT] \
    + [("例 5 別の文がある時", ex5_other_text), ("例 6 輪", ex6)] + [(f"例 7 {v}", ex7, v) for v in TEXT] + [(f"例 5・7 A を開いたまま行が消える {v}", lost_while_open, v) for v in ("パネル", "赤ペン")] \
    + [(f"/clear の後 {v}", after_clear, v) for v in TEXT] + [("A と B の両方", both), ("許可待ち・返事待ちの行", with_wait)] + [(f"続けて失敗 {v}", again, v) for v in TEXT] \
    + [("先に始めた送信が後から届く", overtaken, 200), ("先に始めた送信が後から失敗する", overtaken, 409)] + [(f"ほかの知らせ {v}", notices, v) for v in ("パネル", "赤ペン")] + [("Codex の pane の行", codex)]
n = bad = 0
with sync_playwright() as p:
    browser = p.chromium.launch()
    for kind in widths.split():
        for label, test, *args in CASES:
            if only not in label or (test in (ex6, failed_text, failed_note_moved) and kind != "PC") or (test in (overtaken, ex2_other_reply_ask, ex3_typed, ex3_photo_left, dismissed_then_gone) and kind == "PC"): continue
            n += 1; s = None
            try:
                s = Screen(browser, kind); test(s, *args); check(not s.errors, "画面のエラーなし", s.errors); print(f"ok   [{kind}] {label}", flush=True)
            except Exception as e:
                bad += 1; print(f"FAIL [{kind}] {label}: {type(e).__name__} {str(e)[:600]}", flush=True)
                if shots and s: s.pg.screenshot(path=f"{shots}/fail-{n}.png")
            finally:
                if s: s.pg.unroute_all(behavior="ignoreErrors"); s.ctx.close()
    browser.close()
print(f"scanned {n} cases, {bad} failed")
sys.exit(1 if bad or not n else 0)
PY
