#!/usr/bin/env bash
# PC: 打ちかけの字と写真は、同じ端末の会話が替わっても今の会話の入力欄に残る (item 792 の例 1〜9 のうち、mobile-plane-send の 19-* に無い組み合わせ)。
# 送れなかった文との分け方・端末ごと閉じた時・自動の再読み込み・変換中を見る。端末 (orca)・ps は偽物で、送信は途中で止めて端末へ届けない。
# 実行: bash test/draft-follow.test.sh   (bun と uv が要る)。RMV_DIR で試す版、SHOTS で絵の保存先、ONLY で流す番号 (正規表現) を指定する
set -eu
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}" exec uv run --with playwright python - <<'PY'
import json, os, re, socket, subprocess, sys, tempfile, time
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

d = Path(tempfile.mkdtemp()); state = d / "state"; shots = os.environ.get("SHOTS"); only = os.environ.get("ONLY")
# terms = Orca の端末の一覧 (無ければ一覧が取れない)、claudes = Claude が動いている端末、locked = Claude の動いていない端末は書けない印、bad_once = 次の 1 回だけ term_a の欠けた一覧を返す印
# panes = herdr の pane の番号 → listed (一覧に出る)・moved (別の workspace へ移した: 一覧には無く、前の番号で引ける)・closed (閉じた)・error (引けるか分からない)。無ければ herdr は答えない
FAKE = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
a, d, me = sys.argv[1:], Path(os.environ["HOME"]), Path(sys.argv[0]).name
handles = json.loads((d / "claudes").read_text())
if me == "ps":
    if "-p" in a: print("claude ORCA_TERMINAL_HANDLE=" + handles[int(a[a.index("-p") + 1]) - 101])
    else: print("\n".join(f"{101 + i} claude" for i in range(len(handles))))
elif me == "herdr":
    if not (d / "panes").exists() or not Path(os.environ.get("HERDR_SOCKET_PATH", d)).exists(): sys.exit(1)
    panes = json.loads((d / "panes").read_text()); listed = [dict(pane_id=k, agent="claude") for k, v in panes.items() if v == "listed"]
    if a[:2] in (["agent", "list"], ["pane", "list"]): print(json.dumps(dict(result={a[0] + "s": listed})))
    elif a[:2] == ["pane", "get"] and panes.get(a[2]) in ("listed", "moved"): print(json.dumps(dict(result=dict(pane=dict(pane_id="w2:p1")))))
    else: sys.exit('{"error":{"code":"pane_not_found"}}' if a[:2] == ["pane", "get"] and panes.get(a[2]) == "closed" else "答えない")
elif a[:2] == ["terminal", "list"]:
    if not (d / "terms").exists(): sys.exit("一覧が取れない")
    if (d / "bad_once").exists():
        (d / "bad_once").unlink()
        print(json.dumps(dict(result=dict(terminals=[dict(handle="term_b", connected=True, writable=True, worktreePath="/x/term_b")])))); sys.exit()
    print(json.dumps(dict(result=dict(terminals=[dict(handle=h, connected=True, writable=h in handles or not (d / "locked").exists(), worktreePath="/x/" + h) for h in json.loads((d / "terms").read_text())]))))
else: sys.exit("使わない口")
'''
for x in ("history", "prompt", "paste"): (state / x).mkdir(parents=True)
(d / "bin").mkdir()
for x in ("orca", "ps", "herdr"): (d / "bin" / x).write_text(FAKE); (d / "bin" / x).chmod(0o755)

def put(name, value):
    (d / (name + ".tmp")).write_text(json.dumps(value)); (d / (name + ".tmp")).replace(d / name)

def terminals(*handles, claudes=None):
    put("claudes", list(handles if claudes is None else claudes)); put("terms", list(handles))

terminals("term_a", "term_b")
with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
base = f"http://127.0.0.1:{port}"
env = {k: v for k, v in os.environ.items() if not k.startswith(("RMV_", "HERDR_", "ORCA_"))}
env.update(HOME=str(d), CODEX_HOME=str(d / "none"), RMV_STATE_DIR=str(state), RMV_PORT=str(port), RMV_LIVE_TTL_MS="0", RMV_MAIN_BOTS="Usher", RMV_PROJECTS_DIR=str(d / "none"), RMV_SESSIONS_DIR=str(d / "none"),
           RMV_ORCA_BOTS_DIR=str(d / "none"), RMV_CC_SETTINGS=str(d / "none.json"), RMV_ORCA_BIN=str(d / "bin/orca"), RMV_PS_BIN=str(d / "bin/ps"), RMV_HERDR_BIN=str(d / "bin/herdr"), **{f"RMV_{k}_BIN": "/usr/bin/false" for k in ("CODEX", "REX", "OSASCRIPT", "PBCOPY", "PBPASTE")})
now = None # 試験ごとに 5 分前から始める (古い依頼の記録は行にならない)

def tick():
    global now
    now += timedelta(seconds=5)
    return now.isoformat(timespec="seconds")

def reply(term, sid, **more):
    """端末 term の会話 sid に返事が届く"""
    ts = tick()
    if term: (state / "prompt" / f"{term}.json").unlink(missing_ok=True)
    md = state / "history" / (now.strftime("%Y%m%dT%H%M%S000-") + sid + ".md")
    md.write_text("返事 " + sid + "\n")
    md.with_suffix(".json").write_text(json.dumps(dict(name=md.name, terminal=term, session_id=sid, prompt="依頼", cwd="/x/" + (term or "bot"), ts=ts, **more)))

def ask(sid, term="term_a", text="依頼。\n\n1\\. 一つ目"):
    """端末 term の会話が sid に替わり、依頼が入る"""
    file = state / "prompt" / f"{term}.json"
    file.with_suffix(".tmp").write_text(json.dumps(dict(terminal=term, session_id=sid, prompt=text, cwd="/x/" + term, ts=tick())))
    file.with_suffix(".tmp").replace(file)

def usher(sid):
    reply(None, sid, orca_bot=dict(id="bot-u", name="Usher", chat="chat-" + sid, home=False))
    pg.wait_for_selector(f'#cchips [data-s="{sid}"]')

gone = lambda: [x.replace("\n", "") for x in pg.locator("#cgone .gone-row").all_inner_texts()]
written = lambda: (field.input_value(), photo.count())
stored = lambda: pg.evaluate("JSON.stringify([[...chatDrafts], ctext.value])")
polled = lambda: pg.evaluate("poll()")

def shot(name):
    if shots: pg.screenshot(path=f"{shots}/{name}.png")

def now_in(sid): pg.wait_for_function("s => convId(chatTo()) === s && !marginFrame", arg=sid)

def chosen(session):
    pg.click(f'#cchips [data-s="{session}"]')
    pg.wait_for_function("s => chatTo()?.session === s && cur?.session === s && shownName === curName() && !marginFrame", arg=session)

def attach():
    n = photo.count()
    with pg.expect_file_chooser() as chooser: pg.click("#cattach")
    chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=pg.locator("#ctext").screenshot()))
    photo.nth(n).wait_for()

def send(button="#csend", ok=False, moved=None):
    """押して、届く (ok) か断られる。moved = 結果を待つ間に端末の会話が替わる先"""
    sent.clear()
    with pg.expect_request("**/send"): pg.click(button)
    pg.wait_for_function("chatBusy")
    if moved:
        ask(moved); now_in(moved)
    held.pop().fulfill(**(dict(json={}) if ok else dict(status=409, body="試験の断り", headers={"X-Rmv-Unconfirmed": "0"})))
    pg.wait_for_function("!chatBusy")

def lost_body():
    if not pg.locator("#cgone .gone-body").count(): pg.click("#cgone .gone-toggle")
    body = pg.locator("#cgone .gone-body")
    return body.inner_text(), body.locator("img").count()

quick = '#cact .q[data-t="A"]'

note_text = r"【赤ペン】\(.*\)\n1「一つ目」→ 行メモ"

def note_on(sid):
    """依頼の行を開き、行メモを書く"""
    ask(sid)
    pg.wait_for_function("latestAt('term_a')?.askSid")
    chosen("term_a"); pg.wait_for_function("cur?.name === 'asking-term_a.md'")
    pg.locator("#reply .pinable .num:visible").first.click()
    pg.locator(".pin textarea").last.fill("行メモ")

def back_text():
    """送れなかった文と写真が残っている会話から /clear し、新しい会話に打ちかけてから、その会話へ戻す: 戻った欄にはもう字がある"""
    field.fill("送れなかった文")
    attach()
    send()
    sent.clear()
    ask("a2"); now_in("a2")
    assert written() == ("", 0), written()

# ---- 送っていない字と送れなかった文
def put_in(start, end, text):
    """欄の start〜end を選んで (同じならカーソルを置いて) text を打つ。None = 消す"""
    pg.evaluate("([a, b]) => { ctext.focus(); ctext.setSelectionRange(a, b); }", [start, end])
    pg.keyboard.press("Backspace") if text is None else pg.keyboard.insert_text(text)

def split(said, edits, moved, stays):
    """送れなかった文 said に手を入れてから /clear。edits = 順に打つ所と字、moved = 新しい会話の欄に出る字、stays = 『送れず』の行に残る字"""
    field.fill(said)
    attach()
    send()
    attach()
    for x in edits: put_in(*x) if isinstance(x, tuple) else pg.keyboard.press(x)
    ask("a2"); now_in("a2")
    assert written() == (moved, 1), written() # 後から付けた写真だけが移る
    assert len(gone()) == 1 and "送れず" in gone()[0], gone()
    assert lost_body() == (stays, 1), lost_body()
    pg.click("#cgone .gone-dismiss") # 行の × は、移した字に触らない
    assert not gone() and written() == (moved, 1), (gone(), written())

def ime_over():
    """送れなかった文を全部選び、日本語の変換で打ち替える"""
    field.fill("はい")
    send()
    field.press("ControlOrMeta+a")
    cdp = pg.context.new_cdp_session(pg)
    for x in ("は", "はいけ", "はいけい"): cdp.send("Input.imeSetComposition", dict(text=x, selectionStart=len(x), selectionEnd=len(x)))
    cdp.send("Input.insertText", dict(text="はい景の色を直して"))
    pg.wait_for_function("!panelComposing")
    ask("a2"); now_in("a2")
    assert field.input_value() == "はい景の色を直して" and len(gone()) == 1 and not pg.locator("#cgone .gone-toggle").count(), (written(), gone())

def picked(erase, down):
    """送れなかった /compact の終わりを消し、候補から選び直す"""
    pg.route("**/skills*", lambda r: r.fulfill(json=[dict(name="compact", desc="x"), dict(name="compare-all", desc="y")]))
    field.fill("/compact")
    send()
    field.press("End")
    for _ in range(erase): field.press("Backspace")
    pg.wait_for_selector("#sug:not([hidden]) div")
    if down: field.press("ArrowDown")
    field.press("Tab")
    want = "/compare-all " if down else "/compact "
    assert field.input_value() == want, written()
    ask("a2"); now_in("a2")
    assert field.input_value() == want and len(gone()) == 1 and not pg.locator("#cgone .gone-toggle").count(), (written(), gone())

def across():
    """送れなかった文が 2 つ (パネルの文と行メモ) ある下書きで、2 つをまたいで選んで打ち替える。取り消すと元の 2 つに戻り、もう一度打ち替えてから /clear"""
    note_on("a2")
    field.fill("再起動して")
    send()
    with pg.expect_request("**/send"): pg.click("#send")
    held.pop().fulfill(status=409, body="行メモの断り", headers={"X-Rmv-Unconfirmed": "0"})
    pg.wait_for_function("!sendingNotes.size")
    ask("a3"); now_in("a3")
    ask("a2"); now_in("a2")
    pg.wait_for_function("ctext.value.includes('行メモ')")
    said = field.input_value()
    places = lambda: pg.evaluate("saidAt.get(draftSession).map((s) => [s.at, s.now])")
    two = places()
    assert len(two) == 2 and said == "\n".join(x for _, x in two), (said, two)
    put_in(len(said), len(said), "\n追記してほしい事")
    i = said.index("【")
    put_in(i - 2, i + 2, "XY")
    pg.keyboard.press("ControlOrMeta+z")
    assert field.input_value() == said + "\n追記してほしい事" and places() == two, (written(), places())
    put_in(i - 2, i + 2, "XY")
    assert places() == [[0, "再起動しXY"], [i, said[i + 2:]]], places()
    ask("a4"); now_in("a4")
    assert field.input_value() == "追記してほしい事" and lost_body()[0] == "再起動しXY\n" + said[i + 2:], (written(), lost_body())

def quick_failed():
    field.fill("打ちかけ")
    send(quick)
    ask("a2"); now_in("a2")
    assert written() == ("打ちかけ", 0) and len(gone()) == 1 and "送れず" in gone()[0] and not pg.locator("#cgone .gone-toggle").count(), (written(), gone())

def near_field():
    """元の会話の入力欄のそばの × は、欄の字を残す"""
    field.fill("送れなかった文")
    attach()
    send()
    pg.click("#cfail button")
    assert not pg.locator("#cfail button").count() and written() == ("送れなかった文", 1) and not gone(), (written(), gone())

def dismissed(stage):
    """知らせを『×』で消した後に残した文は、送っていない字と同じ。reload = 間に自動の再読み込みが入る / quick = その後にクイックボタンだけが失敗する"""
    near_field()
    want = "送れなかった文"
    if stage == "reload":
        chosen("term_b")
        reloaded()
        chosen("term_a")
    if stage == "quick":
        field.press("End"); field.press("Enter"); field.type("足した字")
        want += "\n足した字"
        send(quick)
    sent.clear()
    ask("a2"); now_in("a2")
    assert written() == (want, 1) and not sent, (written(), sent)
    assert len(gone()) == (stage == "quick") and not pg.locator("#cgone .gone-toggle").count(), gone()
    shot("9-" + stage)
    if stage == "go": # 自分で送ると、新しい会話へ届く
        send(ok=True)
        assert [(x.get("expectedAskSid"), x["text"], len(x["images"])) for x in sent] == [("a2", want, 1)] and written() == ("", 0), (sent, written())

def dismissed_note():
    """送れなかった行メモの知らせを『×』で消した後も同じ"""
    note_on("a2")
    with pg.expect_request("**/send"): pg.click("#send")
    held.pop().fulfill(status=409, body="試験の断り", headers={"X-Rmv-Unconfirmed": "0"})
    pg.locator(":is(#akfail, #cfail) button:visible").click()
    sent.clear()
    ask("a3"); now_in("a3")
    pg.wait_for_function("ctext.value.includes('行メモ')")
    assert re.fullmatch(note_text, field.input_value()) and not gone() and not sent, (written(), gone(), sent)

def emptied():
    """欄を空にしてから打った字は、送れなかった文と同じ頭でも送っていない字"""
    field.fill("送れなかった文")
    send()
    field.fill("")
    field.fill("送れなかった文の件は別にします")
    ask("a2"); now_in("a2")
    assert field.input_value() == "送れなかった文の件は別にします" and len(gone()) == 1 and not pg.locator("#cgone .gone-toggle").count(), (written(), gone())

# ---- 例 8
def after_text(kind):
    if kind == "bot": # 2 + 8
        usher("u1"); chosen("u1"); name = pg.evaluate("curName()")
        usher("u2"); chosen("u2")
        field.fill("今ある字")
        attach()
        pg.evaluate("n => { SESS = 'u1'; chatPins[''] = 'u1'; renderChat(); }", name) # Bot の前の会話を送り先にする (上の一覧から選んだのと同じ)
        assert written() == ("", 0), written()
        field.fill("前の会話の字")
        attach()
        chosen("u2")
        want = "今ある字\n前の会話の字", 2
    elif kind in ("clear", "dismissed"): # 1 + 8: 戻った会話の欄に、送れなかった文が残っている
        back_text()
        if kind == "clear": field.fill("打ちかけ")
        else: # 9 + 8
            field.fill("打ちかけ")
            send()
            pg.click("#cfail button")
            sent.clear()
        attach()
        ask("a1"); now_in("a1")
        want = "送れなかった文\n打ちかけ", 2
    else: # 7 + 8: 入力欄に打ちかけがあり、依頼の行に行メモもある
        note_on("a2")
        field.fill("打ちかけ")
        field.press("Home")
        ask("a3"); now_in("a3")
        pg.wait_for_function("ctext.value.includes('行メモ')")
        assert re.fullmatch(r"打ちかけ\n" + note_text, field.input_value()), written()
        pg.keyboard.type("先") # 打っている途中なら、カーソルは元の所のまま
        assert field.input_value().startswith("先打ちかけ\n"), written()
        want = field.input_value(), 0
    assert written() == want and not gone() and not sent, (written(), gone(), sent)
    shot("8-" + kind)

# ---- 例 1 の打っている途中
def typing(at):
    field.click()
    pg.keyboard.type("前後")
    if at: pg.keyboard.press("ArrowLeft")
    ask("a2"); now_in("a2")
    pg.keyboard.type("中")
    assert field.input_value() == ("前中後" if at else "前後中"), written()
    pg.keyboard.press("ControlOrMeta+z")
    assert field.input_value() != "", "取り消しの履歴が切れた"
    field.fill("送る字")
    send(ok=True)
    assert [(x.get("expectedAskSid"), x["text"]) for x in sent] == [("a2", "送る字")] and not field.input_value(), sent

def composing(existing):
    """日本語の変換中に /clear。変換は切れず、確定した字が新しい会話の欄に出る。existing = 新しい会話の欄に字がある"""
    if existing: back_text()
    field.click()
    events = pg.evaluate_handle("() => { const l = []; for (const t of ['compositionstart', 'compositionend', 'blur']) ctext.addEventListener(t, () => l.push(t)); return l; }")
    cdp = pg.context.new_cdp_session(pg)
    cdp.send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4))
    last = "a1" if existing else "a2"
    ask(last); now_in(last)
    polled()
    assert events.json_value() == ["compositionstart"] and field.input_value() == "へんかん", (events.json_value(), written())
    cdp.send("Input.insertText", dict(text="変換"))
    want = "送れなかった文\n変換" if existing else "変換"
    pg.wait_for_function("w => ctext.value === w && draftSession === panelDraftKey(chatTo())", arg=want)
    pg.keyboard.type("後")
    assert field.input_value() == want + "後" and not gone(), (written(), gone())

def composing_send():
    """変換中に /clear が起き、変換を確定しないまま送信を押す。離すまでの間は置かない"""
    attach()
    field.click()
    pg.context.new_cdp_session(pg).send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4))
    ask("a2"); now_in("a2")
    polled()
    send(ok=True)
    assert [(x.get("expectedAskSid"), x["text"], len(x["images"])) for x in sent] == [("a2", "へんかん", 1)], sent
    pg.wait_for_function("!panelComposing")
    assert written() == ("", 0) and "へんかん" not in stored() and not gone(), (stored(), gone())

def composing_back(gap, said="送れなかった文"):
    """変換中に端末が /resume で元の会話へ戻り、そこに残っていた送れなかった文 (said) と写真が足される: 送信を押しても、見えていなかった物は送らずに見せるだけ。もう一度押すと送る。gap = 押してから離すまで (ms)"""
    field.fill(said)
    attach()
    send()
    want = "\n".join(x for x in (said, "へんかん") if x)
    ask("a2"); now_in("a2")
    field.click()
    pg.context.new_cdp_session(pg).send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4))
    ask("a1"); now_in("a1")
    polled()
    assert field.input_value() == "へんかん", written()
    sent.clear()
    pg.click("#csend", delay=gap)
    pg.wait_for_function("!panelComposing")
    pg.wait_for_timeout(300)
    assert not sent and written() == (want, 1), (sent, written())
    send(ok=True)
    assert [(x["name"][-5:], x["text"], len(x["images"])) for x in sent] == [("a1.md", want, 1)] and written() == ("", 0), (sent, written())

def composing_note():
    """依頼の行に行メモがあり、入力欄で変換中に /clear。変換は切れず、確定した字の後ろに行メモが付く"""
    note_on("a2")
    field.click()
    events = pg.evaluate_handle("() => { const l = []; for (const t of ['compositionstart', 'compositionend']) ctext.addEventListener(t, () => l.push(t)); return l; }")
    cdp = pg.context.new_cdp_session(pg)
    cdp.send("Input.imeSetComposition", dict(text="へんか", selectionStart=3, selectionEnd=3))
    ask("a3"); pg.wait_for_function("latestAt('term_a')?.askSid === 'a3'")
    polled()
    cdp.send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4))
    assert events.json_value() == ["compositionstart"] and field.input_value() == "へんかん", (events.json_value(), written())
    cdp.send("Input.insertText", dict(text="変換"))
    pg.wait_for_function("convId(chatTo()) === 'a3' && ctext.value.includes('行メモ')")
    assert re.fullmatch(r"変換\n" + note_text, field.input_value()) and not gone(), (written(), gone())

def following():
    """送り先を選ばず、新しい返事を追っている時の /clear。変換中かは見ない: 新しい会話の本文を取る間は欄が使えず、遅いと変換が切れる (字は残る)"""
    ask("a0")
    pg.goto(base); pg.wait_for_function("cur?.askSid === 'a0' && !chatPin() && !marginFrame")
    field.fill("打ちかけ")
    ask("a2"); now_in("a2")
    assert written() == ("打ちかけ", 0) and not gone() and not sent, (written(), gone(), sent)

# ---- 例 3
def closed(stage):
    """端末ごと閉じる。here = その会話を見ている / away = 別の会話を見ている / lost = 送れなかった文もある"""
    if stage == "lost":
        field.fill("送れなかった文")
        send()
        field.press("End"); field.press("Enter"); field.type("打ちかけ")
    else: field.fill("打ちかけ")
    attach()
    if stage == "away": chosen("term_b")
    terminals("term_b")
    pg.wait_for_function("all.find((e) => e.session === 'term_a')?.shut")
    pg.wait_for_function("!JSON.stringify([[...chatDrafts], ctext.value]).includes('打ちかけ') && !panelImgs.size")
    assert not photo.count() and len(gone()) == (0 if stage != "lost" else pg.evaluate("chatTo()?.session !== 'term_a'")), (written(), gone())
    assert ("送れなかった文" in stored()) == (stage == "lost"), stored()
    terminals("term_a", "term_b") # 戻っても出ない
    pg.wait_for_selector('#cchips [data-s="term_a"]'); chosen("term_a")
    assert written() == ("送れなかった文" if stage == "lost" else "", 0), written()

def not_closed(stage):
    """閉じたと言えない時は消さない。ended = Claude だけを終えて端末は開いている / locked = その端末に書けない / unknown = 端末の一覧が取れない / blink = 一覧から 1 回だけ消える / unseen = 行が一瞬見えない"""
    field.fill("打ちかけ")
    attach()
    chosen("term_b")
    pg.evaluate("() => { window.realPoll = poll; poll = async () => {}; }")
    pg.wait_for_timeout(300)
    if stage == "locked": (d / "locked").touch()
    if stage in ("ended", "locked"): terminals("term_a", "term_b", claudes=["term_b"])
    if stage == "unknown": (d / "terms").unlink(); put("claudes", ["term_b"])
    if stage == "blink": terminals("term_b")
    if stage == "unseen": unseen.append("term_a")
    for _ in range(1 if stage == "blink" else 4): pg.evaluate("realPoll()")
    state_now = pg.evaluate("(({ live, shut }) => [live, !!shut])(all.find((e) => e.session === 'term_a') ?? {})")
    assert state_now == dict(ended=[False, False], locked=[False, False], unknown=[False, False], blink=[False, True], unseen=[None, False])[stage], state_now
    assert not gone(), gone()
    unseen.clear()
    (d / "locked").unlink(missing_ok=True)
    terminals("term_a", "term_b")
    for _ in range(3): pg.evaluate("realPoll()")
    chosen("term_a")
    assert written() == ("打ちかけ", 1), written()

def real_list():
    """本番と同じ既定の設定 (一覧は 5 秒使い回し、画面は 2 秒ごとに聞く)。一覧が 1 回だけ欠けても消えず、本当に閉じると消える"""
    real[0] = True
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); own = s.getsockname()[1]
    server2 = subprocess.Popen(["bun", os.environ["RMV_DIR"] + "/server.ts"], env={k: v for k, v in env.items() if k != "RMV_LIVE_TTL_MS"} | dict(RMV_PORT=str(own)), stdout=(d / "log2").open("w"), stderr=subprocess.STDOUT)
    try:
        end = time.time() + 15
        while time.time() < end:
            with socket.socket() as s:
                if s.connect_ex(("127.0.0.1", own)) == 0: break
            time.sleep(0.1)
        pg.goto(f"http://127.0.0.1:{own}/")
        pg.wait_for_selector('#cchips [data-s="term_a"]'); chosen("term_a")
        field.fill("打ちかけ")
        attach()
        shut = "!!all.find((e) => e.session === 'term_a')?.shut"
        (d / "bad_once").touch()
        pg.wait_for_function(shut, timeout=15000)
        pg.wait_for_function("((e) => e && !e.shut)(all.find((e) => e.session === 'term_a'))", timeout=15000)
        assert written() == ("打ちかけ", 1), written()
        terminals("term_b")
        pg.wait_for_function(shut, timeout=15000)
        assert written() == ("打ちかけ", 1), written()
        pg.wait_for_function("!ctext.value && !panelImgs.size", timeout=15000)
    finally:
        server2.terminate(); server2.wait()

def herdr_panes():
    """herdr の pane: 閉じた時だけ消える。別の workspace へ移した・引けるか分からない間は残り、移した後に閉じると消える"""
    panes = {f"w1:p{i}": "listed" for i in (2, 3, 4)}
    put("panes", panes)
    for p in panes: reply(None, "h" + p[-1], herdr_pane=p)
    key = lambda p: pg.evaluate("s => all.find((e) => e.sid === s)?.session", "h" + p[-1])
    pg.wait_for_function("['h2', 'h3', 'h4'].every((s) => all.some((e) => e.sid === s))")
    for p in panes: chosen(key(p)); field.fill("打ちかけ " + p); attach()
    chosen("term_b")
    left = lambda: [p for p in panes if "打ちかけ " + p in stored()]
    put("panes", {"w1:p2": "moved", "w1:p3": "error", "w1:p4": "closed", "w2:p1": "listed"})
    pg.wait_for_function("![...chatDrafts.values()].includes('打ちかけ w1:p4')")
    for _ in range(3): polled()
    assert left() == ["w1:p2", "w1:p3"] and pg.evaluate("panelImgs.size") == 2 and not gone(), (stored(), gone())
    put("panes", {"w1:p2": "closed", "w1:p3": "error"})
    pg.wait_for_function("![...chatDrafts.values()].includes('打ちかけ w1:p2')")
    assert left() == ["w1:p3"], stored()

def herdr_socket():
    """名前付きの herdr session の socket が無くなっただけでは消さず、戻るとまた出る"""
    sock = d / "sessions" / "rv" / "herdr.sock"
    sock.parent.mkdir(parents=True); sock.write_text("")
    put("panes", {"w1:p2": "listed"}); reply(None, "h2", herdr_pane="w1:p2", herdr_socket=str(sock))
    row = "all.find((e) => e.sid === 'h2')"
    pg.wait_for_function(row + "?.live")
    chosen(pg.evaluate(row + ".session")); field.fill("打ちかけ"); attach()
    sock.unlink()
    pg.wait_for_function(row + "?.live === false")
    for _ in range(4): polled()
    assert "打ちかけ" in stored() and pg.evaluate("panelImgs.size") == 1 and not gone(), (stored(), gone())
    sock.write_text("")
    pg.wait_for_function(row + "?.live"); chosen(pg.evaluate(row + ".session"))
    assert written() == ("打ちかけ", 1), written()

def typed_after_closed():
    """閉じた後の会話を開いて打った字は消さない。間に自動の再読み込みが入っても同じ"""
    terminals("term_b")
    pg.wait_for_function("all.find((e) => e.session === 'term_a')?.shut && shutSeen.size")
    for _ in range(3): polled()
    field.fill("閉じた後の字")
    for _ in range(4): polled()
    assert field.input_value() == "閉じた後の字", written()
    chosen("term_b")
    reloaded()
    for _ in range(4): polled()
    assert "閉じた後の字" in stored(), stored()

def closed_while(stage):
    """端末ごと閉じた時に、結果を待っている (sending)・日本語の変換中 (composing)"""
    field.fill("送っている字" if stage == "sending" else "")
    if stage == "sending":
        with pg.expect_request("**/send"): pg.click("#csend")
        pg.wait_for_function("chatBusy")
    else:
        field.click()
        pg.context.new_cdp_session(pg).send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4))
    terminals("term_b")
    pg.wait_for_function("all.find((e) => e.session === 'term_a')?.shut")
    for _ in range(4): polled()
    if stage == "composing":
        assert field.input_value() == "へんかん", written()
        return
    held.pop().abort()
    pg.wait_for_function("!chatBusy")
    assert "送っている字" in stored() and pg.evaluate("[...sentKeep.values()].some((f) => f.unconfirmed && f.reason)"), stored()

def elsewhere():
    """端末を閉じても、同じ会話を別の端末で開き直していれば、そこの欄に出る"""
    field.fill("打ちかけ")
    attach()
    chosen("term_b")
    ask("a1", "term_c")
    terminals("term_b", "term_c")
    pg.wait_for_selector('#cchips [data-s="term_c"]'); chosen("term_c")
    for _ in range(3): polled()
    assert written() == ("打ちかけ", 1) and not gone(), (written(), gone())

# ---- 自動の再読み込み
def newer(route):
    """閉じたと言う一覧は、5 秒あけた物だけが別の回と数えられる。待たずに済むよう、聞くたびに 5 秒進める (real = 進めない)"""
    answer = route.fetch(); asked[0] += 1
    rows = [dict(x, archived=x["session"] in archived, **(dict(shut=x["shut"] + 5000 * asked[0]) if x.get("shut") and not real[0] else {})) for x in answer.json() if x["session"] not in unseen]
    route.fulfill(response=answer, json=rows, headers={**answer.headers, "x-rmv-page": page_ver[0]})

def reloaded(waits=False):
    pg.evaluate("window.before = true")
    page_ver[0] += "+"
    if waits:
        for _ in range(3): polled()
        assert pg.evaluate("window.before"), "待たずに読み直した"
    else:
        pg.wait_for_function("!window.before && typeof all === 'object' && all.length && !marginFrame")

def hidden_reload(stage):
    """見えない字 (アーカイブした会話の物) があっても読み直しが進み、戻って選ぶとまた出る。full = 控えを書けない時は待つ / now = いまの欄の字がある間は待つ / manual = 手での再読み込みでは残らない"""
    field.fill("見えない字")
    attach()
    chosen("term_b")
    archived.append("term_a")
    pg.wait_for_selector('#cchips [data-s="term_a"]', state="detached")
    assert written() == ("", 0) and not gone(), (written(), gone())
    if stage == "full":
        pg.evaluate("() => { Storage.prototype.setItem = () => { throw new Error('full'); }; }")
        reloaded(waits=True)
        assert "見えない字" in stored()
        return
    if stage == "now":
        field.fill("いまの字")
        pg.evaluate("document.activeElement.blur()")
        reloaded(waits=True)
        assert field.input_value() == "いまの字"
        field.fill("")
        pg.wait_for_function("!window.before && typeof all === 'object' && all.length")
    elif stage == "manual":
        pg.reload()
        pg.wait_for_function("typeof all === 'object' && all.length")
    else:
        reloaded()
    assert pg.evaluate("sessionStorage.getItem('rmx.chat.reload')") is None and not gone(), gone()
    archived.clear()
    pg.wait_for_selector('#cchips [data-s="term_a"]'); chosen("term_a")
    if stage == "manual":
        assert written() == ("", 0), written()
        return
    assert written() == ("見えない字", 1), written()
    pg.wait_for_function("document.querySelector('#cimgs img')?.naturalWidth > 0")
    send(ok=True)
    assert [(x["text"], x["images"]) for x in sent] == [("見えない字", photos)] and written() == ("", 0), (sent, written())

def failed_reload():
    """『送れず』の行がある間は、別の会話を見ていても自動の再読み込みを待ち、× で消すと進む"""
    field.fill("送れなかった文")
    attach()
    send()
    ask("a2"); now_in("a2")
    chosen("term_b")
    reloaded(waits=True)
    assert len(gone()) == 1 and "送れず" in gone()[0] and lost_body() == ("送れなかった文", 1), gone()
    pg.click("#cgone .gone-dismiss")
    pg.wait_for_function("!window.before && typeof all === 'object' && all.length && !marginFrame")

n = bad = 0
server = subprocess.Popen(["bun", os.environ["RMV_DIR"] + "/server.ts"], env=env, stdout=(d / "log").open("w"), stderr=subprocess.STDOUT)
try:
    end = time.time() + 15
    while True:
        with socket.socket() as s:
            if s.connect_ex(("127.0.0.1", port)) == 0: break
        if time.time() > end: sys.exit((d / "log").read_text())
        time.sleep(0.1)
    print(f"run={d} port={port} src={os.environ['RMV_DIR']}", flush=True)
    with sync_playwright() as p:
        browser = p.chromium.launch()
        for number, label, test, *args in [
            ("1-a", "例 1: 打っている途中で会話が替わっても、続きが同じ所に入り、自分で送ると新しい会話に届く", typing, True),
            ("1-b", "例 1: 字の終わりで打っている時も同じ", typing, False),
            ("1-c", "例 1: 変換中に会話が替わっても変換が切れず、確定した字が残る", composing, False),
            ("1-d", "例 1・8: 新しい会話の欄に字がある時も変換が切れず、確定した字が後ろに付く", composing, True),
            ("1-e", "例 1: 送り先を選ばずに追っている時も、字が新しい会話の欄に出て、自分で送るまで送られない", following),
            ("1-f", "例 1: 変換中に会話が替わった直後に送信を押すと、新しい会話へ 1 回だけ届き、欄に残らない", composing_send),
            ("1-g", "例 1・8: 変換中に元の会話へ戻り、残っていた文が欄に足された時は、送信を押しても送らずに見せる", composing_back, 0),
            ("1-h", "例 1・8: 押してから離すまでに変換が終わっても同じ", composing_back, 60),
            ("1-i", "例 1・8: 残っていたのが写真だけでも同じ", composing_back, 0, ""),
            ("3-a", "例 3: その会話を見ている間に端末ごと閉じると、字と写真が消え、行は出ない", closed, "here"),
            ("3-b", "例 3: 別の会話を見ている間に閉じても同じ", closed, "away"),
            ("3-c", "例 3: 送れなかった文は消えずに残る", closed, "lost"),
            ("3-d", "例 3: Claude だけを終えて端末が開いている間は消さない", not_closed, "ended"),
            ("3-e", "例 3: 端末の一覧が取れない時は消さない", not_closed, "unknown"),
            ("3-f", "例 3: 端末が一覧から 1 回だけ消えた時は消さない", not_closed, "blink"),
            ("3-m", "例 3: 既定の設定でも、端末が一覧から 1 回だけ消えた時は消さず、閉じると消す", real_list),
            ("3-n", "例 3: herdr の pane は、別の workspace へ移しただけでは消さず、閉じると消す", herdr_panes),
            ("3-o", "例 3: 名前付きの herdr session の socket が無くなっただけでは消さない", herdr_socket),
            ("3-g", "例 3: 会話の行が一瞬見えない時は消さない", not_closed, "unseen"),
            ("3-h", "例 3: 閉じた後に打った字は消さない", typed_after_closed),
            ("3-j", "例 3: 端末に書けないだけの時は消さない", not_closed, "locked"),
            ("3-k", "例 4: 結果を待つ間に端末ごと閉じても、送った文は『未確認』の知らせと残る", closed_while, "sending"),
            ("3-l", "例 3: 変換中に端末ごと閉じても、変換は切れない", closed_while, "composing"),
            ("3-i", "例外 5: 同じ会話を別の端末で開き直していれば、そこの入力欄に出る", elsewhere),
            ("4-a", "分け方: 送れなかった文に続けて足した字だけが移る", split, "送れなかった文です", [(9, 9, "。足した字")], "。足した字", "送れなかった文です"),
            ("4-b", "分け方: 行を替えて足した字だけが移る", split, "送れなかった文です", [(9, 9, "\n後に足した字"), (0, 0, "先に足した字\n")], "先に足した字\n後に足した字", "送れなかった文です"),
            ("4-c", "分け方: 書き直した字は全部が送っていない字", split, "送れなかった文です", [(1, 9, "まったく別の用件をここに書く"), (0, 1, None)], "まったく別の用件をここに書く", ""),
            ("4-d", "分け方: 送れなかった文の途中を直した字は、行に残る", split, "送れなかった文です", [(6, 6, "長い")], "", "送れなかった長い文です"),
            ("4-h", "分け方: 同じ行の前にどれだけ長く足しても、足した字だけが移る", split, "再起動して", [(0, 0, "至急お願いします。" * 9)], "至急お願いします。" * 9, "再起動して"),
            ("4-i", "分け方: 同じ行の前と後ろに足した字だけが移る", split, "再起動して", [(5, 5, "。その後にログを全部見て"), (0, 0, "至急お願いします。")], "至急お願いします。\n。その後にログを全部見て", "再起動して"),
            ("4-j", "分け方: 送れなかった短い文と同じ字を前に足しても、足した字は裂けない", split, "1", [(0, 0, "10 時に始めて。")], "10 時に始めて。", "1"),
            ("4-k", "分け方: 送れなかった文を全部選んで打ち替えると、同じ字で始まっても全部が移る", split, "1", [(0, 1, "10 時に始めて")], "10 時に始めて", ""),
            ("4-l", "分け方: 別の行を残して、送れなかった文だけを選んで打ち替えても同じ", split, "1", [(1, 1, "\n足した字"), (0, 1, "10 時に始めて")], "10 時に始めて\n足した字", ""),
            ("4-m", "分け方: 打ち替えを取り消して元の文に戻すと、送れなかった文に戻る", split, "再起動して", [(5, 5, "\n足した字"), (0, 5, "再起動は明日にして"), "ControlOrMeta+z"], "足した字", "再起動して"),
            ("4-n", "分け方: 送れなかった文の終わりを消して打ち直しても、送れなかった文のまま", split, "再起動して", [(3, 5, None), (3, 3, "して。足した字")], "。足した字", "再起動して"),
            ("4-o", "分け方: 日本語の変換で全部を打ち替えても、全部が移る", ime_over),
            ("4-p", "分け方: 送れなかった /compact を直して、候補から別の物を選ぶと、全部が移る", picked, 3, True),
            ("4-q", "分け方: 候補から同じ物を選び直しても、全部が移る", picked, 1, False),
            ("4-r", "分け方: 送れなかった 2 つの文をまたいで打ち替えても、字が消えず二重にもならない", across),
            ("4-e", "分け方: クイックボタンだけが失敗した会話の打ちかけは移り、知らせは行に残る", quick_failed),
            ("4-f", "例 4 の読み: 元の会話の入力欄のそばの × は、欄の字と写真を残す", near_field),
            ("4-g", "分け方: 欄を空にしてから打った字は、送れなかった文と同じ頭でも全部が移る", emptied),
            ("6-a", "例 6: 見えない字と写真があっても自動の再読み込みが進み、戻って選ぶとまた出て、送れる", hidden_reload, "go"),
            ("6-b", "自動の再読み込みは、いまの欄に字がある間は待つ", hidden_reload, "now"),
            ("6-c", "見えない字を控えられない時は、失わずに待つ", hidden_reload, "full"),
            ("6-e", "自動の再読み込みは、『送れず』の行がある間は待ち、× で消すと進む", failed_reload),
            ("7-a", "例 7: 行メモがあり変換中に会話が替わっても変換が切れず、行メモは確定した字の後ろに付く", composing_note),
            ("6-d", "手での再読み込みは今までどおり残らない", hidden_reload, "manual"),
            ("8-a", "例 1・8: 新しい会話の欄に字と写真がある時は、後ろに改行して足す", after_text, "clear"),
            ("8-b", "例 2・8: Usher の今の会話の欄に字と写真がある時も同じ", after_text, "bot"),
            ("8-c", "例 7・8: 行メモは、打ちかけの字の後ろに改行して足す", after_text, "note"),
            ("8-d", "例 9・8: 『×』の後に残った文と写真も、後ろに改行して足す", after_text, "dismissed"),
            ("9-a", "例 9: 『×』の後に残った文と写真は、/clear の後の会話の欄に出て、自分で送るまで送られない", dismissed, "go"),
            ("9-b", "例 9: 間に自動の再読み込みが入っても同じ", dismissed, "reload"),
            ("9-c", "例 9: 『×』の後にクイックボタンだけが失敗しても、残った文は移る", dismissed, "quick"),
            ("9-d", "例 7・9: 送れなかった行メモも、『×』の後の /clear で移る", dismissed_note),
        ]:
            if only and not re.fullmatch(only, number): continue
            n += 1
            now = datetime.now().astimezone() - timedelta(minutes=5)
            for f in [*(state / "history").iterdir(), *(state / "prompt").iterdir()]: f.unlink()
            terminals("term_a", "term_b"); (d / "panes").unlink(missing_ok=True); (d / "bad_once").unlink(missing_ok=True)
            reply("term_b", "b1"); reply("term_a", "a1")
            context = browser.new_context(viewport=dict(width=1280, height=882), device_scale_factor=2)
            pg = context.new_page()
            pg.set_default_timeout(4000)
            sent, held, photos, archived, unseen, page_ver, asked, real = [], [], [], [], [], ["v"], [0], [False]
            field, photo = pg.locator("#ctext"), pg.locator("#cimgs .cimg")
            pg.route("**/send", lambda r: (sent.append(r.request.post_data_json), held.append(r)))
            pg.route("**/paste", lambda r: (photos.append(f"{state}/paste/{len(photos)}.png"), r.fulfill(json=dict(path=photos[-1]))))
            pg.route("**/history", newer)
            try:
                pg.goto(base)
                pg.wait_for_selector('#cchips [data-s="term_a"]'); chosen("term_a")
                test(*args)
                print("ok", number, label, flush=True)
            except Exception as e:
                bad += 1
                print("FAIL", number, label, type(e).__name__, str(e)[:700], flush=True)
            pg.unroute_all(behavior="ignoreErrors")
            context.close()
        browser.close()
finally:
    server.terminate(); server.wait()
print(f"scanned {n} checks, {bad} failed")
sys.exit(1 if bad or not n else 0)
PY
