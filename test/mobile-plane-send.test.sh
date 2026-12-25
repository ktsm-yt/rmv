#!/usr/bin/env bash
# スマホ1列の送信ボタンで、表示中の返事の行メモを元の会話にまとめて送る。
# RMV_DIR で試す版、SHOTS で絵、VIDEO で録画の保存先を指定する。
set -eu
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
HOME="$TMP" CODEX_HOME="$TMP/codex" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" \
  RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false \
  RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_MAIN_BOTS=Usher \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true' EXIT
echo "run=$TMP port=$PORT src=$RMV_DIR"
curl -fs --retry 5 --retry-connrefused --retry-delay 1 "$BASE/history" >/dev/null || { cat "$TMP/server.log"; exit 1; }

uv run --with playwright python - "$BASE" "$STATE" "${SHOTS:-}" "${VIDEO:-}" <<'PY'
import base64, json, sys
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

base, state, shots, video = sys.argv[1:]
ua = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
history = Path(state, "history")
history.mkdir(exist_ok=True)
now = datetime.now().astimezone() - timedelta(minutes=3)
def reply(repo, sid, text, **more):
    global now
    now += timedelta(seconds=1)
    md = history / (now.strftime("%Y%m%dT%H%M%S000-") + sid + ".md")
    meta = dict(name=md.name, session_id=sid, prompt="依頼",
                cwd="/tmp/rmv-fixture/" + repo, ts=now.isoformat(timespec="seconds"), **{"terminal": "term_" + repo, **more})
    md.with_suffix(".json").write_text(json.dumps(meta))
    md.write_text(f"1\\. {text}。\n")
    return md.name

other = reply("beta", "sb", "別の会話")
old = reply("alpha", "sa", "前の返事")
latest = reply("alpha", "sa", "今回の返事")
pane = "codex-pane-wF-pA-term_a"
quick = '#cact .q[data-t="A"]'

def shot(name):
    if shots:
        pg.screenshot(path=f"{shots}/{name}.png")

def press(sel):
    if mobile:
        pg.locator(sel).tap()
    else:
        pg.locator(sel).click()

def shown(name):
    pg.wait_for_function("n => curName() === n && !marginFrame", arg=name)

def pick(session):
    press("#ptoggle")
    press(f'#proj #cchips [data-s="{session}"]')
    pg.wait_for_function("s => chatPin() === s && chatTo()?.session === s", arg=session)

def aim(session):
    """本文はそのままで、送り先だけを session にする (本文と送り先が違う形を直に作る)"""
    pg.evaluate("s => { chatPins[''] = s; renderChat(); }", session)

def note():
    press("#reply .num")
    red.fill("テスト")

def panel(text=""):
    if not field.is_visible():
        press("#ctoggle")
    field.wait_for()
    if text:
        field.fill(text)

def paste(route):
    photos.append(f"/tmp/rmv-fixture/{len(photos)}.png")
    route.fulfill(json={"path": photos[-1]})

def attach(button="#cattach", container="#cimgs", source="#reply .num"):
    imgs = pg.locator(container + " .cimg")
    index = imgs.count()
    png = pg.locator(source).screenshot()
    with pg.expect_file_chooser() as chooser:
        press(button)
    chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=png))
    imgs.nth(index).wait_for()

def switch(route):
    switches.append(route.request.post_data_json["cmd"])
    route.fulfill(json={})

def intercept(route):
    assert route.request.method == "POST"
    sent.append(route.request.post_data_json)
    if outcome == "hold":
        held.append(route)
    elif outcome == "500":
        route.fulfill(status=500, body="試験の失敗")
    elif outcome == "offline":
        route.abort("connectionreset")
    else:
        route.fulfill(json={})

def send(button="#csend", result="ok"):
    global outcome
    outcome = result
    sent.clear()
    press(button)
    if result == "hold":
        return
    pg.wait_for_function("!chatBusy && !sendingNotes.size && !marginFrame")
    return sent[:]

def posted(name=latest, *words):
    assert len(sent) == 1 and sent[0]["name"] == name, sent
    text = sent[0]["text"]
    assert text.startswith("【赤ペン】") and text.count("テスト") == 1, text
    assert all(text.count(w) == 1 for w in words if w), text
    return text

def cleared():
    assert count.inner_text() == "0" and not red.count()
    assert field.input_value() == free.input_value() == ""

def alone():
    note()
    panel()
    shot("1-before")
    first = send()
    shot("1-after")
    posted()
    cleared()
    note()
    press("#dpen")
    assert send("#send") == first, sent

def twice():
    button = pg.locator("#csend")
    def edges():
        return pg.evaluate("""() => [csend.getBoundingClientRect().bottom,
            document.querySelector('#dock').getBoundingClientRect().top]""")

    panel("追伸")
    send(result="hold")
    pg.wait_for_selector('#csend[aria-busy="true"]')
    plain = edges()
    held.pop().fulfill(json={})
    pg.wait_for_function("!chatBusy")

    note()
    panel()
    field.tap()
    send(result="hold")
    press("#csend")
    busy = edges()
    shot("1-b")
    print("1-b 送信ボタン下端・スマホ下部バー上端", plain, busy, flush=True)
    try:
        assert all(abs(a - b) <= 1 for a, b in zip(plain, busy)), (plain, busy)
        assert not cmsg.text_content(), cmsg.text_content()
        assert button.get_attribute("aria-busy") == "true" and button.text_content() == "送信"
        assert pg.evaluate("document.activeElement === ctext")
    finally:
        for route in held:
            route.fulfill(json={})
    pg.wait_for_function("!sendingNotes.size && !marginFrame")
    assert button.get_attribute("aria-busy") is None
    posted()
    cleared()

def together():
    note()
    panel("追伸")
    send()
    assert posted(latest, "追伸").endswith("\n追伸")
    cleared()

def different(same_session=False):
    pick(pane if number == "3-d" else "term_alpha")
    if number == "3-d":
        press('#chips [data-s="codex-sa"]')
        shown(latest)
        aim(pane)
    elif same_session:
        press("#prev")
        shown(old)
        assert pg.evaluate("cur.session === chatTo().session && convId(cur) !== convId(chatTo())")
    else:
        press('#chips [data-s="term_beta"]')
        shown(other)
        aim("term_alpha")
    note()
    panel("追伸")
    if number == "7-d":
        attach()
    send()
    if number == "7-d":
        assert photo.is_visible()
    shot(number + "-different")
    msg = cmsg.inner_text()
    assert not sent and cmsg.is_visible() and "送" in msg and "alpha" in msg and (same_session or "beta" in msg), (sent, msg)
    assert red.input_value() == "テスト" and field.input_value() == "追伸"

def earlier():
    pick("term_alpha")
    press("#prev")
    shown(old)
    assert pg.evaluate("chatTo().name") == latest
    note()
    panel()
    send()
    posted(old, "前の返事")
    cleared()

def opacity():
    return pg.locator("#csend").evaluate("b => getComputedStyle(b).opacity")

def empty():
    panel()
    shot("4-empty")
    send()
    assert not sent and pg.locator(quick).is_enabled() and pg.locator("#cattach").is_enabled()
    assert opacity() == "0.35", opacity()
    field.fill("追伸")
    assert opacity() == "1"
    field.fill("")
    assert opacity() == "0.35"

def colors():
    note()
    panel()
    assert opacity() == "1"
    press("#reply .num")
    assert opacity() == "0.35", opacity()
    attach()
    assert opacity() == "1"

def attachment(text="", tray=False):
    note()
    panel(text)
    attach()
    if tray:
        press("#dpen")
        send("#send")
        assert not sent[0]["images"]
        panel()
        assert photo.is_visible()
    else:
        shot(number + "-before")
        send()
        assert sent[0]["images"] == photos and not photo.count(), sent
        shot(number + "-after")
    posted(latest, text)
    cleared()

def added():
    note()
    panel()
    attach()
    send(result="hold")
    attach()
    field.fill("次の文")
    press("#dpen")  # 行メモの下書きにも次の文が反映された状態で応答を返す
    assert free.input_value() == "次の文"
    panel()
    held.pop().fulfill(json={})
    pg.wait_for_function("!sendingNotes.size && !marginFrame")
    posted()
    assert len(photos) == 2 and sent[0]["images"] == photos[:1], sent
    assert count.inner_text() == "0" and not red.count()
    assert field.input_value() == "次の文" and photo.is_visible()
    shot("7-e-next")
    assert send() == [dict(name=latest, text="次の文", images=photos[1:], focus=False, reset=False)], sent
    assert not photo.count() and not field.input_value()

def mixed():
    note()
    press("#dpen")
    attach("#fattach", "#fimgs")
    panel()
    attach()
    send()
    posted()
    assert len(photos) == 2 and sent[0]["images"] == photos, sent
    assert not pg.locator("#fimgs .cimg, #cimgs .cimg").count()
    cleared()

def kept_for_claude():
    pick("term_beta")
    shown(other)
    panel()
    attach()
    pick("codex-sa")
    shown(latest)
    note()
    panel("追伸")
    shot(number + "-before")
    send()
    posted(latest, "追伸")
    assert sent[0]["images"] == [], sent
    shot(number + "-after")
    pick("term_beta")
    shown(other)
    panel()
    assert len(photos) == photo.count() == 1 and photo.is_visible(), (photos, photo.count())
    shot(number + "-claude")

def failure(kind, text, retry="#csend"):
    note()
    panel(text)
    if number.startswith("7-c"):
        attach()
    send(result=kind)
    if photos:
        assert sent[0]["images"] == photos and photo.is_visible()
    shot(number + "-" + kind)
    posted(latest, text)
    msg = cmsg.inner_text()
    assert cmsg.is_visible() and ("500 試験の失敗" in msg if kind == "500" else "通信が切れました" in msg) and msg.endswith("届いているか確かめてください"), msg
    assert red.input_value() == "テスト" and field.input_value() == text
    if retry == "#send":
        press("#dpen")
    send(retry)
    if photos:
        assert sent[0]["images"] == photos and not photo.count()
    posted(latest, text)
    cleared()
    assert not cmsg.inner_text() and not akmsg.inner_text()

def plane():
    button = pg.locator("#csend")
    def background():
        png = base64.b64encode(button.screenshot()).decode()
        return pg.evaluate("""async data => {
            const img = new Image();
            img.src = "data:image/png;base64," + data;
            await img.decode();
            const ctx = document.createElement("canvas").getContext("2d");
            ctx.drawImage(img, 0, 0);
            return [...ctx.getImageData(img.width / 5, img.height / 2, 1, 1).data].slice(0, 3);
        }""", png)

    panel("追伸")
    original = background()
    icon = button.evaluate("b => getComputedStyle(b, '::before').maskImage")
    assert icon != "none" and original[0] > max(150, *original[1:]), original
    for status in (200, 500):
        box = button.bounding_box()
        send(result="hold")
        pg.wait_for_selector('#csend[aria-busy="true"]')
        during = background()
        assert all(a < b for a, b in zip(during, original)), ("暗さ", during, original)
        assert during[0] > max(during[1:]) * 2, ("暗い赤", during)
        assert button.bounding_box() == box, ("位置と大きさ", box, button.bounding_box())
        assert button.text_content() == "送信"
        assert button.evaluate("""(b, icon) => {
            const mark = getComputedStyle(b, "::before");
            return mark.content === '""' && mark.maskImage === icon && getComputedStyle(b).opacity === "1" &&
                getComputedStyle(b).webkitTextFillColor === "rgba(0, 0, 0, 0)";
        }""", icon), "紙飛行機"
        assert pg.get_by_role("button", name="送信", exact=True).and_(button).count() == 1
        assert button.is_disabled()
        print(number, status, "背景", original, during, "紙飛行機・位置と大きさ・aria", box, flush=True)
        button.tap(force=True)
        held.pop().fulfill(status=status, body="試験の失敗" if status == 500 else "{}")
        pg.wait_for_function("!chatBusy")
        assert [r["text"] for r in sent] == ["追伸"], sent
        assert button.get_attribute("aria-busy") is None and button.is_enabled()
        panel("追伸")
        restored = background()
        assert restored == original, ("背景の復帰", restored, original)
        print(number, status, "復帰", restored, "連打で1通", flush=True)

def plain():
    panel("追伸")
    height = pg.locator("main").bounding_box()["height"]
    send(result="hold")
    pg.wait_for_selector('#csend[aria-busy="true"]')
    assert sent == [dict(name=latest, text="追伸", images=[], focus=False, reset=False)], sent
    assert field.is_visible() and field.input_value() == "追伸"
    field.tap()
    held.pop().fulfill(json={})
    pg.wait_for_function("!chatBusy")
    assert not field.input_value() and not field.is_visible()
    assert pg.evaluate("document.activeElement !== ctext") and pg.locator("#dock").is_visible()
    assert pg.locator("main").bounding_box()["height"] > height

def panel_failure():
    panel("追伸")
    for button in ("#csend", quick):
        assert len(send(button, "500")) == 1
        assert field.is_visible() and field.input_value() == "追伸"
        assert cmsg.is_visible() and "試験の失敗" in cmsg.inner_text()

def more_text(button):
    panel("追伸")
    send(button, "hold")
    pg.wait_for_selector('#csend[aria-busy="true"]')
    assert field.is_editable() and pg.locator("#csend").is_disabled() and pg.locator(quick).is_disabled()
    field.tap()
    pg.keyboard.press("End")
    pg.keyboard.insert_text("あと字も大きく")
    held.pop().fulfill(json={})
    pg.wait_for_function("!chatBusy")
    assert [r["text"] for r in sent] == (["追伸"] if button == "#csend" else ["A"]), sent
    assert field.is_visible() and pg.evaluate("document.activeElement === ctext")
    assert field.input_value() == ("あと字も大きく" if button == "#csend" else "追伸あと字も大きく")

def shortcut():
    note()
    panel("書きかけ")
    for text in ("A", "続き"):
        assert send(f'#cact .q[data-t="{text}"]') == [dict(name=latest, text=text, images=[], focus=False, reset=True)], sent
        assert not field.is_visible() and pg.locator("#dock").is_visible()
        panel()
        assert field.input_value() == "書きかけ"
    assert red.input_value() == "テスト"

def tray():
    note()
    press("#dpen")
    free.fill("追伸")
    send("#send", "500")
    assert akmsg.is_visible() and "500 試験の失敗" in akmsg.inner_text() and not cmsg.inner_text()
    assert red.input_value() == "テスト" and free.input_value() == "追伸"
    send("#send")
    posted(latest, "追伸")
    cleared()
    assert not akmsg.inner_text()

def reverse():
    note()
    press("#dpen")
    send("#send", "500")
    assert "500" in akmsg.inner_text()
    panel()
    send()
    posted()
    cleared()
    assert not akmsg.inner_text() and not cmsg.inner_text()

def wide():
    assert pg.evaluate("document.documentElement.matches('html.mob.split')" if mobile else "!isMobileUA")
    assert opacity() == "1"
    note()
    panel()
    assert opacity() == "1"
    field.fill("追伸")
    assert send() == [dict(name=latest, text="追伸", images=[], focus=False, reset=False)], sent
    assert red.input_value() == "テスト" and not field.input_value() and opacity() == "1"
    assert field.is_visible() and pg.evaluate("document.activeElement === ctext")
    assert len(send(quick)) == 1 and field.is_visible()

def busy(value):
    button = pg.locator("#csend")
    assert button.is_enabled() and button.get_attribute("aria-busy") == ("true" if value else None)
    assert button.text_content() == "送信"
    assert pg.locator(quick).is_disabled() == value
    assert all(b.is_disabled() == value for b in picks)

def overlap(result):
    note()
    panel()
    pg.wait_for_function("nowDone === curName()")
    for i, sel in enumerate(picks):
        sel.select_option(index=1)
        pg.wait_for_function("!chatBusy")
        assert switches == ["model", "effort"][:i+1], switches
        assert field.is_visible()
    switches.clear()
    field.tap()
    send(result="hold")
    busy(True)
    assert field.is_enabled() and pg.locator("#cattach").is_enabled()
    assert pg.evaluate("document.activeElement === ctext")
    cdp = pg.context.new_cdp_session(pg)
    cdp.send("Input.imeSetComposition", dict(text="次の文", selectionStart=3, selectionEnd=3))
    for b in [pg.locator(quick)] * 2 + picks:
        b.tap(force=True)  # 無効の間も同じ場所を押す
    shot(number + "-busy")
    assert pg.evaluate("document.activeElement === ctext"), "操作後の焦点"
    assert not pg.locator("#cact .q:enabled").count()
    posted()
    assert not switches and field.input_value() == "次の文"
    held.pop().fulfill(status=result, body="試験の失敗" if result == 500 else "{}")
    pg.wait_for_function("!sendingNotes.size")
    busy(False)
    assert pg.evaluate("document.activeElement === ctext")
    cdp.send("Input.insertText", dict(text="次の文"))
    assert field.input_value() == "次の文" and not switches
    assert len(send(quick)) == 1 and sent[0]["text"] == "A", sent

def previous(with_note):
    note()
    panel("追伸")
    send(result="hold")
    press("#prev")
    shown(old)
    if with_note:
        note()
    panel()
    assert field.input_value() == "追伸"
    press("#csend")
    busy(True)
    if with_note:
        press("#dpen")
        pg.locator("#send").tap(force=True)
        assert pg.locator("#send").is_disabled()
    posted()
    held.pop().fulfill(json={})
    pg.wait_for_function("!sendingNotes.size")
    busy(False)
    assert pg.locator("#send").is_enabled()
    if with_note:
        send("#send")
        posted(old, "前の返事")
    else:
        field.fill("次の文")
        assert len(send()) == 1 and sent[0]["text"] == "次の文", sent

def unfold():
    pick(pane)
    note()
    press("#dpen")
    busy(False)
    send("#send", "hold")
    pg.set_viewport_size(dict(width=820, height=882))
    pg.wait_for_selector("html.mob.split")
    panel()
    busy(True)
    held.pop().abort("connectionreset")
    pg.wait_for_function("!sendingNotes.size")
    busy(False)
    assert pg.locator("#send").is_enabled()

def composing():
    note()
    panel()
    field.tap()
    events = pg.evaluate_handle("""() => {
        const events = [];
        for (const type of ['compositionstart','compositionend','blur','input'])
            ctext.addEventListener(type, e => events.push(e.isComposing ? '変換中' : type));
        return events;
    }""")
    cdp = pg.context.new_cdp_session(pg)
    cdp.send("Input.imeSetComposition", dict(text="ついしん", selectionStart=4, selectionEnd=4))
    cdp.send("Input.imeSetComposition", dict(text="追伸", selectionStart=2, selectionEnd=2))
    pg.wait_for_event("requestfinished", predicate=lambda r: r.url == base + "/history")
    shot("ime")
    trace = events.json_value()
    assert "compositionstart" in trace and "変換中" in trace and "compositionend" not in trace and "blur" not in trace, trace
    assert pg.evaluate("document.activeElement === ctext") and field.input_value() == "追伸"
    cdp.send("Input.insertText", dict(text="追伸"))
    assert "compositionend" in events.json_value() and red.input_value() == "テスト"

def codex():
    pick(pane)
    pg.wait_for_function("cur.livePane && cur.sid === chatTo().sid && sharedNoteDraftKey() !== chatDraftKey(chatTo())")
    note()
    press("#dpen")
    free.fill("全体の文")
    panel("追伸")
    send(result="500")
    assert red.input_value() == "テスト" and field.input_value() == "追伸" and free.input_value() == "全体の文"
    assert cmsg.is_visible() and "500" in cmsg.inner_text(), (sent, cmsg.inner_text())
    send()
    posted(latest, "追伸", "全体の文")
    assert sent[0]["livePane"] == pane + ".md", sent
    cleared()

def blocked():
    note()
    panel("追伸")
    assert pg.evaluate("!canSendNotes()")
    send()
    assert not sent and cmsg.is_visible() and "送れ" in cmsg.inner_text(), (sent, cmsg.inner_text())
    assert red.input_value() == "テスト" and field.input_value() == "追伸"

def polled():
    for _ in range(2):  # 一覧の読み直しで理由が消えない・出ないことまで見る
        pg.wait_for_event("requestfinished", predicate=lambda r: r.url == base + "/history")
    pg.wait_for_function("!marginFrame")

def start(button):
    note()
    panel("追伸")
    if button == "#send":
        press("#dpen")
    send(button, "hold")
    posted(latest, "追伸")

def finish(result):
    route = held.pop()
    if result == "offline":
        route.abort("connectionreset")
    else:
        route.fulfill(status=result, body="試験の失敗" if result == 500 else "{}")
    pg.wait_for_function("!sendingNotes.size")
    polled()

def reason(result):
    want = "500 試験の失敗" if result == 500 else "通信が切れました"
    assert cmsg.is_visible() and want in cmsg.inner_text() and cmsg.inner_text().endswith("届いているか確かめてください") and not akmsg.text_content(), (cmsg.text_content(), akmsg.text_content())

def kept():
    assert red.input_value() == "テスト" and field.input_value() == free.input_value() == "追伸"

def moved(button, result):
    start(button)
    if button == "#send":
        press("#dpen")
    press("#prev")
    shown(old)
    shot(number + "-sending")
    finish(result)
    assert pg.evaluate("curName()") == old
    shot(number + "-failed")
    reason(result)
    press("#next")
    shown(latest)
    reason(result)
    kept()

def loading():
    start("#send")
    press("#dpen")
    wait = []
    pg.route("**/history/" + old, lambda r: wait.append(r))
    press("#prev")
    pg.wait_for_function("n => shownName === n && curName() !== n", arg=old)
    held.pop().fulfill(status=500, body="試験の失敗")
    pg.wait_for_function("!sendingNotes.size")
    wait.pop().continue_()
    shown(old)
    polled()
    reason(500)

def lost_row(): # 入力欄のそばには出さず、送信先リストの一番下の行に印と理由を出す
    row = pg.locator("#cgone .gone-row").text_content()
    assert "未確認" in row and "500 試験の失敗" in row and not cmsg.text_content() and not akmsg.text_content(), (row, cmsg.text_content(), akmsg.text_content())

def no_target(empty):
    rows = pg.request.get(base + "/history").json()
    if empty:
        pick("term_alpha")
        start("#csend")
        pg.route("**/history", lambda r: r.fulfill(json=[e for e in rows if e["session"] != "term_alpha"]))
        pg.wait_for_function("!cur && !chatTo()")
    else:  # 固定した Codex の pane が一覧から消え、表示中の返事だけが残っている
        pick("term_alpha")  # 選んだ会話は ?s= がある間だけ残る
        pg.evaluate("chatPins[''] = 'codex-pane-gone'; renderChat()")
        note()
        press("#dpen")
        free.fill("追伸")
        send("#send", "hold")
        press("#dpen")
        press("#prev")
        shown(old)
    finish(500)
    assert pg.evaluate("chatTo()") is None
    shot(number + "-failed")
    if empty: # 一覧から消えた会話は、送信先リストの一番下の行に出す
        lost_row()
    else:
        reason(500)
    if empty:
        pg.unroute("**/history")
        pg.route("**/history", lambda r: r.fulfill(json=rows))
    else:
        press("#next")
    shown(latest)
    assert red.input_value() == "テスト" and free.input_value() == "追伸"

def no_target_elsewhere():
    pick("term_alpha")
    aim("codex-pane-gone")
    note()
    press("#dpen")
    send("#send", "hold")
    press("#dpen")
    press('#chips [data-s="term_beta"]')
    shown(other)
    aim("codex-pane-gone")
    finish(500)
    assert pg.evaluate("chatTo()") is None and not cmsg.text_content() and not akmsg.text_content(), (cmsg.text_content(), akmsg.text_content())

def around(result):
    start("#csend")
    press("#prev")
    shown(old)
    press("#next")
    shown(latest)
    press("#dpen")
    assert akmsg.is_visible() and akmsg.inner_text() == "送信中…", akmsg.text_content()
    shot(number + "-sending")
    finish(result)
    if result == 200:  # 送れて空になったので、次の行メモを書いてまとめ送信枠をまた開く
        assert not cmsg.text_content() and count.inner_text() == "0"
        note()
        press("#dpen")
    shot(number + "-done")
    assert free.is_visible() and not akmsg.text_content(), akmsg.text_content()
    if result == 500:
        reason(500)
        kept()

def ask(sid, text, repo="gamma", **more):
    file = Path(state, "prompt", f"term_{repo}.json")
    file.parent.mkdir(exist_ok=True)
    tmp = file.with_suffix(".tmp")
    tmp.write_text(json.dumps(dict(terminal="term_" + repo, session_id=sid, prompt=text, cwd="/tmp/rmv-fixture/" + repo,
                                   ts=(now + timedelta(seconds=30)).isoformat(timespec="seconds"), **more)))
    tmp.replace(file)
    return file

def panel_ask():
    file = ask("sg1", "最初の依頼")
    try:
        press('#chips [data-s="term_gamma"]')
        shown("asking-term_gamma.md")
        panel("追伸")
        attach(source="#ctext")
        with pg.expect_request("**/send") as request:
            send(result="hold")
        assert request.value.post_data_json == dict(name="asking-term_gamma.md", expectedAskSid="sg1",
                                                    text="追伸", images=photos, focus=False, reset=False)
        held.pop().fulfill(status=409, body="元の会話を確認できません")
        pg.wait_for_function("!chatBusy")
        assert field.is_visible() and field.input_value() == "追伸" and photo.is_visible()
        assert cmsg.is_visible() and "元の会話" in cmsg.inner_text()
        ask("sg2", "次の会話")
        pg.wait_for_function("chatTo()?.askSid === 'sg2'")
        assert not field.input_value() and not photo.is_visible()
        press("#ptoggle")
        row = pg.locator("#cgone .gone-toggle")
        assert "送れず" in row.inner_text() and not pg.locator("#cgone .gone-body").is_visible()
        row.tap()
        assert "追伸" in pg.locator("#cgone .gone-body").inner_text()
        assert pg.locator("#cgone img").is_visible()
        assert pg.evaluate("chatTo()?.askSid") == "sg2" and len(sent) == 1
    finally:
        file.unlink()

def first_reply():
    global now
    file = ask("sg1", "最初の依頼")
    pg.goto(base)
    shown("asking-term_gamma.md")
    press("#prev")
    shown(latest)
    panel("別の返事の下書き")
    attach(source="#ctext")
    press("#next")
    shown("asking-term_gamma.md")
    assert not field.input_value() and not photo.count()
    panel("書きかけ")
    attach(source="#ctext")
    file.unlink()
    now += timedelta(seconds=30)
    name = reply("gamma", "sg1", "最初の返事")
    try:
        shown(name)
        assert field.input_value() == "書きかけ" and photo.is_visible()
        press("#prev")
        shown(latest)
        assert field.input_value() == "別の返事の下書き" and photo.is_visible()
        press("#prev")
        shown(old)
        assert field.input_value() == "別の返事の下書き" and photo.is_visible()
    finally:
        (history / name).unlink()
        (history / name).with_suffix(".json").unlink()

gone = lambda: pg.locator("#cgone .gone-row").all_inner_texts()

def old_notes(stage):
    """PC: 依頼の行に行メモを付けた後、端末で /clear して別の依頼が入る。stage = here (打っている間に替わる) / window (打ちかけたまま窓を離れている間に替わる) / press (打っている間に替わり、『送信』をマウスで押す) / clip (打っている間に替わり、行メモの 📎 をマウスで押して写真を選ぶ) / photo・cancel (行メモに付ける写真を選ぶ窓を開いている間に替わり、選ぶ・やめる) / away (別の会話を見ている間に替わる) / late (送るのを押してから、画面が替わりに気づく)"""
    global outcome
    outcome = "hold"
    file = ask("sg1", "前の依頼。\n\n1\\. 一つ目")
    try:
        if stage == "clip": # 広い PC では、行メモは余白に出る
            pg.set_viewport_size(dict(width=1600, height=882))
        pg.goto(base)
        shown("asking-term_gamma.md")
        pg.locator("#reply .pinable .num:visible").first.click()
        red.last.fill("前の依頼へのメモ")
        attach("#fattach", "#fimgs", "#send")
        if stage == "away":
            pg.evaluate("n => { showIdx(list.findIndex((e) => e.name === n)); }", latest)
            shown(latest)
        if stage == "late": # 一覧を取り直す前に送る: server が元の会話を確かめて止める
            pg.evaluate("() => { window.realPoll = poll; poll = async () => {}; }")
            with pg.expect_request("**/send"):
                pg.locator("#send").click()
            assert sent[0]["name"] == "asking-term_gamma.md" and sent[0].get("expectedAskSid") == "sg1", sent
            ask("sg2", "次の依頼。\n\n1\\. 別の一つ目")
            pg.evaluate("realPoll()")
            pg.wait_for_function("cur.askSid === 'sg2'")
            assert not gone(), gone() # 送った結果を待つ間は、届いているかもしれないので出さない
            held.pop().fulfill(status=409, body="元の会話への送信を止めました。")
            pg.wait_for_function("document.querySelector('#cgone')?.textContent.includes('元の会話への送信を止めました')")
        else:
            if stage in ("here", "window", "press", "clip"):
                red.last.focus()
            if stage == "window": # 窓を離れると、焦点の欄はそのままで focusout だけが来る
                pg.evaluate("() => { document.hasFocus = () => false; document.activeElement.dispatchEvent(new FocusEvent('focusout', { bubbles: true })); }")
            if stage in ("photo", "cancel"):
                with pg.expect_file_chooser() as chooser:
                    press(".pin .pa")
            ask("sg2", "次の依頼。\n\n1\\. 別の一つ目")
        if stage in ("photo", "cancel"): # 選ぶ窓を閉じるまで移さない
            pg.wait_for_function("cur.askSid === 'sg2' && !marginFrame")
            assert not gone() and red.count() == 1, (gone(), red.count())
            if stage == "photo":
                chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=pg.locator("#ctext").screenshot()))
            else:
                pg.evaluate("ffile.dispatchEvent(new Event('cancel'))")
        if stage == "clip":
            pg.wait_for_function("cur.askSid === 'sg2' && !marginFrame && document.querySelector('#margin .pin')")
            with pg.expect_file_chooser() as chooser:
                pg.locator("#margin .pin .pa").click(delay=90)
            chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=pg.locator("#ctext").screenshot()))
        if stage == "press": # ⌘+Enter と同じに、server が止めた理由を出す
            pg.wait_for_function("cur.askSid === 'sg2' && !marginFrame")
            box = pg.locator("#send").bounding_box()
            pg.mouse.move(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2)
            pg.mouse.down()
            pg.wait_for_timeout(150)
            pg.mouse.up()
            pg.wait_for_function("sendingNotes.size === 1")
            assert [(x["name"], x.get("expectedAskSid")) for x in sent] == [("asking-term_gamma.md", "sg1")], sent
            held.pop().fulfill(status=409, body="元の会話への送信を止めました。 依頼の行の会話が替わりました。")
            pg.wait_for_function("document.querySelector('#cgone')?.checkVisibility() && cgone.textContent.includes('依頼の行の会話が替わりました')")
        if stage in ("here", "window"): # 打っている間は欄を消さない: 続きの数字がクイックボタンとして次の会話へ届かない。欄を離れると移る
            pg.wait_for_function("cur.askSid === 'sg2' && !marginFrame")
            pg.keyboard.type("1")
            pg.wait_for_timeout(150)
            assert not sent and not gone() and red.last.input_value() == "前の依頼へのメモ1", (sent, gone(), red.count())
            pg.evaluate("delete document.hasFocus")
            red.last.press("Backspace")
            red.last.blur()
        row = pg.locator("#cgone .gone-row")
        row.wait_for()
        assert len(gone()) == 1 and ("送れず" if stage in ("late", "press") else "書きかけ") in gone()[0] and not cmsg.text_content(), (gone(), cmsg.text_content())
        if stage == "away":
            pg.evaluate("() => { showIdx(list.findIndex((e) => e.name === 'asking-term_gamma.md')); }")
        pg.wait_for_function("cur.askSid === 'sg2' && !marginFrame")
        assert not red.count() and pg.locator("#send").is_hidden(), red.count()
        before = len(sent)
        pg.evaluate("() => sendNotes()")
        pg.keyboard.press("Meta+Enter")
        pg.wait_for_timeout(150)
        assert len(sent) == before, sent
        shot(number + "-closed")
        row.locator(".gone-toggle").click()
        shot(number + "-open")
        lines = row.locator(".gone-body").inner_text().split("\n")
        assert lines[0].startswith("【赤ペン】(") and lines[1] == "1「一つ目」→ 前の依頼へのメモ", lines
        assert row.locator("img").count() == 1 and [x.strip() for x in lines[2:]] == (["📎 " + photos[1]] if stage in ("photo", "clip") else []), lines
        ask("sg1", "元の会話をまた開いた")
        pg.wait_for_function("convId(chatTo()) === 'sg1'")
        assert not gone() and field.input_value().split("\n")[1] == lines[1], (gone(), field.input_value())
    finally:
        file.unlink()

def text_and_notes(stage):
    """PC: 依頼の行に送っていない行メモがある時に、パネル入力欄の文を送っている間に会話が替わる。stage = 送る行 (ask = 依頼の行 / reply = 最初の返事)。届いた文は『書きかけ』に残らず、行メモだけが残る"""
    global now
    name, file = None, ask("sg1", "最初の依頼。\n\n1\\. 一つ目")
    try:
        pg.goto(base)
        shown("asking-term_gamma.md")
        pg.locator("#reply .pinable .num:visible").first.click()
        red.last.fill("依頼へのメモ")
        red.last.blur()
        if stage == "reply":
            file.unlink()
            now += timedelta(seconds=30)
            name = reply("gamma", "sg1", "最初の返事")
            shown(name)
        field.fill("パネルの文")
        send(result="hold")
        ask("sg2", "次の依頼。\n\n1\\. 別の一つ目")
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        held.pop().fulfill(json={})
        pg.wait_for_function("!chatBusy")
        pg.locator("#cgone .gone-row").wait_for()
        press("#cgone .gone-toggle")
        lines = pg.locator("#cgone .gone-body").inner_text().split("\n")
        assert [x["text"] for x in sent] == ["パネルの文"] and len(gone()) == 1, (sent, gone())
        assert lines[0].startswith("【赤ペン】(") and lines[1:] == ["1「一つ目」→ 依頼へのメモ"], lines
    finally:
        file.unlink(missing_ok=True)
        if name:
            (history / name).unlink()
            (history / name).with_suffix(".json").unlink()

def next_notes(stage, at, delay=0):
    """PC: 依頼の行に行メモがある時に会話が替わり、次の依頼の at 番目の番号を delay ms 押す。stage = typing (行メモの欄に焦点を残したまま) / panel (パネル入力欄の文を送っている間) / back (panel の後、元の会話に戻る) / stopped・sent (その行メモを送っている間。止まる・届く) / upload (その行メモの写真を預けている間)"""
    file, pastes, waits = ask("sg1", "前の依頼。\n\n1\\. 一つ目"), [], stage != "typing"
    try:
        pg.goto(base)
        shown("asking-term_gamma.md")
        num = pg.locator("#reply .pinable .num:visible")
        num.first.click()
        red.last.fill("前の依頼へのメモ")
        if waits:
            red.last.blur()
        if stage in ("panel", "back"):
            field.fill("パネルの文")
            send(result="hold")
        if stage in ("stopped", "sent"):
            send("#send", "hold")
        if stage == "upload":
            pg.route("**/paste", lambda route: pastes.append(route))
            with pg.expect_file_chooser() as chooser:
                press(".pin .pa")
            chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=pg.locator("#ctext").screenshot()))
            pg.wait_for_function("noteUploads.size === 1")
        ask("sg2", "次の依頼。\n\n1\\. 別の一つ目\n\n2\\. 別の二つ目")
        pg.wait_for_function("cur.askSid === 'sg2' && document.querySelectorAll('#reply .pinable .num').length === 2 && !marginFrame")
        num.nth(at).click(delay=delay)
        assert red.count() == 1 and red.input_value() == "", red.evaluate_all("(l) => l.map((x) => x.value)")
        pg.keyboard.type("次の依頼へのメモ")
        if stage == "back":
            ask("sg1", "元の会話をまた開いた")
            pg.wait_for_function("cur.askSid === 'sg1'")
        if waits:
            assert not any("前の依頼へのメモ" in x for x in gone()), gone()
        if held:
            held.pop().fulfill(**(dict(status=409, body="元の会話への送信を止めました。") if stage == "stopped" else dict(json={})))
            pg.wait_for_function("!chatBusy && !sendingNotes.size")
        if pastes:
            paste(pastes.pop())
            pg.wait_for_function("!noteUploads.size")
        old = ["1「一つ目」→ 前の依頼へのメモ"]
        if stage == "back":
            red.last.blur()
            pg.wait_for_function("ctext.value")
            assert field.input_value().split("\n")[1:] == old, field.input_value()
            return
        if stage == "sent": # 届いた行メモは残らない
            pg.wait_for_timeout(150)
            assert not gone(), gone()
        else:
            press("#cgone .gone-toggle")
            lines = pg.locator("#cgone .gone-body").inner_text().split("\n")
            assert len(gone()) == 1 and lines[0].startswith("【赤ペン】(") and [x.strip() for x in lines[1:]] == old + ["📎 " + x for x in photos], (gone(), lines)
        assert red.count() == 1 and red.input_value() == "次の依頼へのメモ", red.evaluate_all("(l) => l.map((x) => x.value)")
        body, = send("#send")
        assert body["expectedAskSid"] == "sg2" and body["text"].split("\n")[1:] == [f"{at + 1}「別の{'一二'[at]}つ目」→ 次の依頼へのメモ"], body
    finally:
        file.unlink()

def notes_stay():
    """PC: 同じ会話の次の依頼では、行メモは今までどおり残る"""
    before = reply("gamma", "sg0", "/clear の前の会話")
    file = ask("sg1", "前の依頼。\n\n1\\. 一つ目")
    try:
        pg.goto(base)
        shown("asking-term_gamma.md")
        pg.locator("#reply .pinable .num:visible").first.click()
        red.last.fill("続きのメモ")
        ask("sg1", "同じ会話の次の依頼。\n\n1\\. 一つ目")
        pg.wait_for_function("all.some((e) => e.asking?.prompt.startsWith('同じ会話'))")
        file.unlink() # 依頼の記録が消えて返事が出るまでの間は、前の会話の行が一番新しい
        pg.wait_for_function("latestAt('term_gamma')?.sid === 'sg0'")
        assert not gone(), gone()
        ask("sg1", "同じ会話の 3 つ目の依頼。\n\n1\\. 一つ目")
        shown("asking-term_gamma.md")
        assert not gone() and red.count() == 1 and red.last.input_value() == "続きのメモ", (gone(), red.count())
    finally:
        file.unlink(missing_ok=True)
        (history / before).unlink()
        (history / before).with_suffix(".json").unlink()

def left_behind(stage, text, picture):
    """PC: 送る前に端末の会話が替わる。stage = 書いた時の行 (ask = 依頼の行 / reply = 最初の返事 / startup = 依頼の行で、替わる先は起動し直し / shared = 開いた時から返事の行 / late = 替わった後に写真の預けが終わる / late-shared = 開いた時から返事の行で late)"""
    global now, outcome
    names, outcome = [], "ok"
    def answer(sid):
        global now
        file.unlink(missing_ok=True)
        now += timedelta(seconds=30)
        names.append(reply("gamma", sid, "返事 " + sid))
        shown(names[-1])
    file = ask("sg1", "最初の依頼")
    try:
        if stage.endswith("shared"):
            answer("sg1")
        pg.goto(base)
        pg.wait_for_function("chatTo()?.session === 'term_gamma' && !marginFrame")
        if stage == "reply":
            answer("sg1")
        panel(text)
        if stage.startswith("late"):
            waiting = []
            pg.unroute("**/paste")
            pg.route("**/paste", lambda route: waiting.append(route))
            with pg.expect_file_chooser() as chooser:
                press("#cattach")
            with pg.expect_request("**/paste"):
                chooser.value.set_files(dict(name="sample.png", mimeType="image/png", buffer=pg.locator("#ctext").screenshot()))
        elif picture:
            attach(source="#ctext")
        assert not gone(), gone()
        ask("sg2", "" if stage == "startup" else "次の依頼", waiting=stage == "startup")
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        if stage.startswith("late"):
            assert not gone(), gone()
            pg.wait_for_function("panelUploads.size === 1")
            paste(waiting.pop())
        pg.wait_for_function("document.querySelectorAll('#cgone .gone-row').length === 1")
        assert not field.input_value() and not photo.count()
        assert [x.replace("\n", "") for x in gone()] == ["gamma書きかけ×"], gone()
        assert not pg.locator("#cgone :is(img, .gone-body)").count() and (not text or text not in pg.content())
        shot(number + "-closed")
        press("#cgone .gone-toggle")
        body = pg.locator("#cgone .gone-body")
        assert body.inner_text() == text and body.locator("img").count() == bool(picture), body.inner_html()
        if picture:
            pg.wait_for_function("document.querySelector('#cgone img').naturalWidth > 0")
        shot(number + "-open")
        assert pg.evaluate("[convId(chatTo()), chatPin()]") == ["sg2", ""]
        pg.evaluate("document.activeElement.blur()")
        for key in ("ArrowUp", "1", "Enter", "ArrowDown", "ArrowDown", "ArrowDown", "ArrowDown", "Enter"): # 行は送り先にならない
            pg.keyboard.press(key)
            pg.wait_for_function("!chatBusy")
            assert pg.evaluate("convId(chatTo())") != "sg1", key
        assert [(x["name"], x["text"], x["images"]) for x in sent] == [("asking-term_gamma.md", "A", [])], sent # 1 = 今の会話へのクイックボタン
        press('#cchips [data-s="term_gamma"]')
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        field.fill("新しい会話へ")
        send()
        assert [(x["expectedAskSid"], x["text"], x["images"]) for x in sent] == [("sg2", "新しい会話へ", [])], sent
        assert len(gone()) == 1
        answer("sg1")
        assert field.input_value() == text and photo.count() == bool(picture) and not gone(), gone()
        send()
        assert [(x["name"], x["text"], x["images"]) for x in sent] == [(names[-1], text, photos)], sent
        assert not field.input_value() and not photo.count() and not gone(), gone()
    finally:
        file.unlink(missing_ok=True)
        for name in names:
            (history / name).unlink()
            (history / name).with_suffix(".json").unlink()

def in_flight(stage):
    """PC: 送った結果を待つ間に会話が替わる。届いているかもしれないので『書きかけ』は出さず、前からある別の会話の行は残す"""
    global now
    name, file = None, ask("sg0", "前の依頼")
    try:
        pg.goto(base)
        pg.wait_for_function("convId(chatTo()) === 'sg0' && !marginFrame")
        panel("前の書きかけ")
        if stage == "shared": # 依頼の行を通らずに返事の行へ替わった会話
            file.unlink()
            now += timedelta(seconds=30)
            name = reply("gamma", "sg1", "返事")
        else:
            ask("sg1", "最初の依頼")
        pg.wait_for_function("convId(chatTo()) === 'sg1' && !marginFrame")
        rows = lambda: [x.replace("\n", "") for x in gone()]
        assert rows() == ["gamma書きかけ×"], rows()
        field.fill("追伸")
        attach(source="#ctext")
        send(result="hold")
        ask("sg2", "次の依頼")
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        assert not field.input_value() and not photo.count() and rows() == ["gamma書きかけ×"], rows()
        shot(number + "-waiting")
        press("#cgone .gone-toggle")
        assert pg.locator("#cgone .gone-body").inner_text() == "前の書きかけ"
        if stage == "shared":
            held.pop().fulfill(json={})
        else:
            held.pop().fulfill(status=409, body="受付を確かめられません", headers={"X-Rmv-Unconfirmed": "1"})
        pg.wait_for_function("!chatBusy")
        assert rows() == ["gamma書きかけ×前の書きかけ"] + ([] if stage == "shared" else ["gamma未確認受付を確かめられません。届いているか確かめてください×"]), rows()
    finally:
        file.unlink(missing_ok=True)
        if name:
            (history / name).unlink()
            (history / name).with_suffix(".json").unlink()

def chosen(session):
    press(f'#cchips [data-s="{session}"]')
    pg.wait_for_function("s => chatTo()?.session === s && cur.session === s && shownName === curName() && !marginFrame", arg=session)

def chip(repo):
    chosen("term_" + repo)

def with_replies(run):
    """gamma の最初の会話 sg1 の返事を開いて run(answer) を回し、足した依頼と返事を消す。answer(端末, 会話) = その端末に返事が届く"""
    names = []
    def answer(repo, sid, **more):
        global now
        Path(state, "prompt", f"term_{repo}.json").unlink(missing_ok=True)
        now += timedelta(seconds=30)
        names.append(reply(repo, sid, "返事 " + sid, **more))
    def go():
        answer("gamma", "sg1")
        pg.goto(base)
        shown(names[0])
        chip("gamma")
        run(answer)
    try:
        go()
    finally:
        for file in Path(state, "prompt").glob("*.json"):
            file.unlink()
        for name in names:
            (history / name).unlink()
            (history / name).with_suffix(".json").unlink()

written = lambda: (field.input_value(), photo.count())
def rowed(text="Aの字", pictures=1):
    """末尾の行を開くと、字と写真がある"""
    if not pg.locator("#cgone .gone-body").count():
        press("#cgone .gone-toggle")
    body = pg.locator("#cgone .gone-body")
    assert body.inner_text() == text and body.locator("img").count() == pictures, body.inner_html()

def apart():
    """PC: 送り先を変えると書きかけは付いて来ず、元の会話に戻ると出る。alpha = 返事が届いた会話、beta = 返事待ち"""
    def run(answer):
        ask("sb2", "beta の依頼", "beta")
        pg.wait_for_function("latestAt('term_beta').askSid === 'sb2'")
        panel("Aの字")
        attach(source="#ctext")
        shot(number + "-1-a")
        chip("alpha")
        assert written() == ("", 0), written()
        shot(number + "-2-b")
        field.fill("Bの字")
        chip("beta")
        assert written() == ("", 0), written()
        field.fill("Cの字")
        for repo, want in (("gamma", ("Aの字", 1)), ("alpha", ("Bの字", 0)), ("beta", ("Cの字", 0)), ("gamma", ("Aの字", 1))):
            chip(repo)
            assert written() == want and not gone(), (repo, written(), gone())
        shot(number + "-3-back")
        send()
        assert [(x["name"], x["text"], x["images"]) for x in sent] == [(pg.evaluate("curName()"), "Aの字", photos)], sent
        chip("alpha")
        assert written() == ("Bの字", 0), written()
    with_replies(run)

def lost(stage):
    """PC: gamma に書いて beta を見ている間に、gamma の会話が替わる。asks = 全部の会話が返事待ち / replies = その後で全部に返事が届く / one = alpha だけは一度も返事待ちになっていない / resume = 元の会話を開き直す"""
    def run(answer):
        if stage in ("asks", "replies"):
            ask("sa2", "alpha の依頼", "alpha")
            pg.wait_for_function("latestAt('term_alpha').askSid === 'sa2'")
            chip("alpha")
            chip("gamma")
        panel("Aの字")
        attach(source="#ctext")
        ask("sb2", "beta の依頼", "beta")
        pg.wait_for_function("latestAt('term_beta').askSid === 'sb2'")
        chip("beta")
        ask("sg2", "次の依頼")
        pg.wait_for_function("latestAt('term_gamma').askSid === 'sg2'")
        pg.wait_for_function("document.querySelectorAll('#cgone .gone-row').length === 1")
        if stage != "asks":
            answer("gamma", "sg2")
            answer("beta", "sb2")
            if stage == "replies":
                answer("alpha", "sa2")
            pg.wait_for_function("['gamma', 'beta', 'alpha'].every(x => !latestAt('term_' + x).name.startsWith('asking-'))")
        for repo in ("gamma", "beta", "alpha"):
            chip(repo)
            assert written() == ("", 0) and len(gone()) == 1 and "書きかけ" in gone()[0], (repo, written(), gone())
            rowed()
        if stage == "resume":
            ask("sg1", "開き直した会話の依頼")
            pg.wait_for_function("latestAt('term_gamma').askSid === 'sg1'")
            chip("gamma")
            assert written() == ("Aの字", 1) and not gone(), (written(), gone())
            answer("gamma", "sg1")
            pg.wait_for_function("!latestAt('term_gamma').name.startsWith('asking-')")
            assert written() == ("Aの字", 1) and not gone(), (written(), gone())
    with_replies(run)

def stopped(stage):
    """PC: 返事の行から送って『会話が替わった』の 409。later = 409 の後で画面が替わる / other = 替わった後に別の会話へ書いて送る"""
    def run(answer):
        panel("Aの字")
        attach(source="#ctext")
        send(result="hold")
        def switched():
            ask("sg2", "次の依頼")
            pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        if stage == "other":
            switched()
        held.pop().fulfill(status=409, body="端末の会話が替わりました", headers={"X-Rmv-Moved": "1"})
        pg.wait_for_function("!chatBusy")
        if stage == "later":
            assert written() == ("Aの字", 1) and "端末の会話が替わりました" in cmsg.inner_text() and not gone(), gone()
            switched()
        def kept_row():
            assert len(gone()) == 1 and "送れず" in gone()[0] and "端末の会話が替わりました" in gone()[0] and "書きかけ" not in gone()[0], gone()
            rowed()
        kept_row()
        chip("alpha")
        assert written() == ("", 0), written()
        field.fill("Bの字")
        kept_row()
        send()
        assert [(x["name"], x["text"], x["images"]) for x in sent] == [(latest, "Bの字", [])], sent
        kept_row()
    with_replies(run)

def composing_reply():
    """PC: 日本語の変換中に、同じ会話の次の返事が届いても変換が続く"""
    def run(answer):
        panel()
        field.click()
        events = pg.evaluate_handle("""() => {
            const events = [];
            for (const type of ['compositionstart', 'compositionend', 'blur']) ctext.addEventListener(type, () => events.push(type));
            return events;
        }""")
        cdp = pg.context.new_cdp_session(pg)
        cdp.send("Input.imeSetComposition", dict(text="追伸", selectionStart=2, selectionEnd=2))
        before = pg.evaluate("latestAt('term_gamma').name")
        answer("gamma", "sg1")
        pg.wait_for_function("n => latestAt('term_gamma').name !== n", arg=before)
        assert events.json_value() == ["compositionstart"] and field.input_value() == "追伸", events.json_value()
        cdp.send("Input.insertText", dict(text="追伸です"))
        assert field.input_value() == "追伸です" and not gone(), field.input_value()
    with_replies(run)

def dismissed():
    file = ask("sg1", "最初の依頼")
    try:
        pg.goto(base)
        shown("asking-term_gamma.md")
        panel("追伸")
        send(result="hold")
        held.pop().fulfill(status=409, body="元の会話が替わりました", headers={"X-Rmv-Unconfirmed": "1"})
        pg.wait_for_function("!chatBusy")
        ask("sg2", "次の依頼")
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        assert "未確認" in gone()[0], gone()
        press("#cgone .gone-dismiss")
        assert [x.replace("\n", "") for x in gone()] == ["gamma書きかけ×"], gone()
        press("#cgone .gone-toggle")
        assert pg.locator("#cgone .gone-body").inner_text() == "追伸"
    finally:
        file.unlink()

def bot(answer, sid, name="Usher"):
    answer("gamma", sid, terminal=None, orca_bot=dict(id="bot-" + name, name=name, chat="chat-" + sid, home=False))
    pg.wait_for_selector(f'#cchips [data-s="{sid}"]')

def only_row(name, pictures=1):
    """入力欄は空で、末尾の行から字と写真が出る"""
    assert written() == ("", 0) and len(gone()) == 1 and gone()[0].startswith(name) and "書きかけ" in gone()[0], (written(), gone())
    rowed(pictures=pictures)

def bot_moves():
    """PC: 送信先リストに 1 行だけ出る窓口役の Bot の返事が、別の会話で届く"""
    def run(answer):
        bot(answer, "u1")
        chosen("u1")
        panel("Aの字")
        attach(source="#ctext")
        chip("alpha")
        assert written() == ("", 0) and not gone(), (written(), gone())
        chosen("u1")
        assert written() == ("Aの字", 1) and not gone(), (written(), gone())
        chip("alpha")
        bot(answer, "u2")
        shot(number + "-closed")
        only_row("Usher")
        chosen("u2")
        shot(number + "-open")
        only_row("Usher")
        bot(answer, "u1")
        chosen("u1")
        assert written() == ("Aの字", 1) and not gone(), (written(), gone())
    with_replies(run)

def bot_tab():
    """PC: 窓口役でない Bot は会話ごとに行がある。行がある間は選べば戻り、5 件の枠から出たら末尾の行に出る"""
    def run(answer):
        for sid in ("w1", "w2"):
            answer("gamma", sid, terminal=None, orca_bot=dict(id="bot-Worker", name="Worker", chat="chat-" + sid, home=False))
        pg.goto(base + "/?mode=bots")
        chosen("w1")
        panel("Aの字")
        attach(source="#ctext")
        chosen("w2")
        assert written() == ("", 0) and not gone(), (written(), gone())
        chosen("w1")
        assert written() == ("Aの字", 1) and not gone(), (written(), gone())
        chosen("w2")
        for sid in ("w3", "w4", "w5", "w6"):
            bot(answer, sid, "Worker")
        assert not pg.locator('#cchips [data-s="w1"]').count()
        only_row("Worker")
    with_replies(run)

def codex_moves(stage):
    """PC: Codex の会話の行が送信先リストから無くなる。many = 5 件の枠から出る / fold = 端末の行にまとまる"""
    def run(answer):
        answer("gamma", "c1", terminal=None, agent_kind="codex")
        pg.wait_for_selector('#cchips [data-s="c1"]')
        chosen("c1")
        panel("Aの字")
        chip("alpha")
        assert written() == ("", 0) and not gone(), (written(), gone())
        if stage == "many":
            for i in range(2, 8):
                answer("gamma", f"c{i}", terminal=None, agent_kind="codex")
        else:
            rows = pg.request.get(base + "/history").json()
            row = next(x for x in rows if x["session"] == "c1")
            rows.insert(0, dict(row, name=pane + ".md", session=pane, codexPane=True, titleSid=True, live=True, status="done", label="試験", ts=None))
            pg.route("**/history", lambda r: r.fulfill(json=rows))
        pg.wait_for_selector('#cchips [data-s="c1"]', state="detached")
        only_row("gamma", 0)
        last = "c7" if stage == "many" else pane
        press(f'#cchips [data-s="{last}"]')
        pg.wait_for_function("s => chatTo()?.session === s", arg=last)
        only_row("gamma", 0)
    with_replies(run)

def archived():
    """PC: 書いた会話がアーカイブされる。『終了したものも表示』で行が出ても、選んで送り先にはならない"""
    def run(answer):
        panel("Aの字")
        attach(source="#ctext")
        chip("alpha")
        rows = [dict(x, archived=x["session"] == "term_gamma") for x in pg.request.get(base + "/history").json()]
        pg.route("**/history", lambda r: r.fulfill(json=rows))
        pg.wait_for_selector('#cchips [data-s="term_gamma"]', state="detached")
        only_row("gamma")
        pg.evaluate("showDead = true; renderChat()")
        pg.evaluate("poll()")
        pg.wait_for_selector('#cchips [data-s="term_gamma"]')
        only_row("gamma")
    with_replies(run)

def two_rows():
    """『書きかけ』の行を 2 つ (Aの字・Bの字) 作り、入力欄に Cの字 を書く。どれも写真 1 枚つき"""
    panel("Aの字")
    attach(source="#ctext")
    for sid, text in (("sg2", "Bの字"), ("sg3", "Cの字")):
        ask(sid, "次の依頼")
        pg.wait_for_function("s => convId(chatTo()) === s && !marginFrame", arg=sid)
        field.fill(text)
        attach(source="#ctext")
    pg.wait_for_function("document.querySelectorAll('#cgone .gone-row').length === 2")

def erased():
    """PC: 『書きかけ』の × で、その行の字と写真だけが消える。最後の書きかけが消えたら、止まっていた自動の再読み込みが戻る"""
    def run(answer):
        two_rows()
        shot(number + "-two")
        press("#cgone .gone-row:first-child .gone-dismiss")
        assert len(gone()) == 1 and written() == ("Cの字", 1), (written(), gone())
        rowed("Bの字")
        assert pg.evaluate("[...panelImgs.values()].flat().length") == 2 and "Aの字" not in pg.evaluate("JSON.stringify([...chatDrafts])")
        shot(number + "-one")
        def newer(route):
            answer = route.fetch()
            route.fulfill(response=answer, headers={**answer.headers, "x-rmv-page": "new"})
        pg.route("**/history", newer)
        pg.evaluate("window.before = true")
        polls = lambda: pg.evaluate("poll().then(poll)")
        press("#cimgs .cimg button")
        field.fill("")
        polls()
        assert pg.evaluate("window.before") and len(gone()) == 1, gone()
        pg.wait_for_timeout(800)
        press("#cgone .gone-dismiss")
        assert not gone(), gone()
        pg.wait_for_function("!window.before")
        pg.unroute_all(behavior="wait") # 答えている途中で閉じると、試験の記録にエラーが混ざる
    with_replies(run)

def twice_dismissed(stage):
    """PC: × を素早く 2 回押す。notice = 『送れず』の行 / draft = 『書きかけ』が 2 行ある時の上の行"""
    def run(answer):
        x = pg.locator("#cgone .gone-row:first-child .gone-dismiss")
        again = "() => { for (let i = 0; i < 2; i++) document.querySelector('#cgone .gone-dismiss').click(); }"
        if stage == "draft":
            two_rows()
            x.dblclick()
            assert len(gone()) == 1 and written() == ("Cの字", 1), (written(), gone())
            rowed("Bの字")
            return
        for press_twice in (x.dblclick, lambda: pg.evaluate(again)):
            if not written()[0]:
                panel("Aの字")
                attach(source="#ctext")
            send(result="hold")
            ask("sg2", "次の依頼")
            pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
            held.pop().fulfill(status=409, body="端末の会話が替わりました", headers={"X-Rmv-Moved": "1"})
            pg.wait_for_function("!chatBusy")
            assert len(gone()) == 1 and "送れず" in gone()[0], gone()
            press_twice()
            only_row("gamma")
            answer("gamma", "sg1")
            pg.wait_for_function("convId(chatTo()) === 'sg1' && !marginFrame")
            assert written() == ("Aの字", 1) and not gone(), (written(), gone())
    with_replies(run)

def back_and_send(moved):
    """PC: 依頼の行に書き、◀ で同じ端末の前の会話の返事へ移ってから送る。moved = 端末の会話が替わっていて、server が止める"""
    def run(answer):
        before = pg.evaluate("curName()")
        pg.evaluate("localStorage.removeItem('rmx.chat.pin')") # 固定していると、前の返事を見ていても送り先は依頼の行のまま
        pg.goto(base)
        shown(before)
        ask("sg2", "次の依頼")
        shown("asking-term_gamma.md")
        panel("Aの字")
        attach(source="#ctext")
        press("#prev")
        shown(before)
        assert written() == ("Aの字", 1), written()
        send(result="hold")
        stops = moved and sent[0].get("expectedAskSid") == "sg2" # 元の会話を渡さない送信は、server が止められない
        held.pop().fulfill(**dict(status=409, body="依頼の行の会話が替わりました") if stops else dict(json={}))
        pg.wait_for_function("!chatBusy")
        assert written() == (("Aの字", 1) if moved else ("", 0)) and not gone(), (written(), gone())
        assert ("依頼の行の会話が替わりました" in cmsg.inner_text()) == moved, cmsg.inner_text()
        assert [(x["name"], x["expectedAskSid"], x["text"], x["images"]) for x in sent] == [("asking-term_gamma.md", "sg2", "Aの字", photos)], sent
        if moved:
            ask("sg3", "その次の依頼")
            pg.wait_for_function("latestAt('term_gamma').askSid === 'sg3'")
            pg.wait_for_function("document.querySelectorAll('#cgone .gone-row').length === 1")
            assert "送れず" in gone()[0] and "依頼の行の会話が替わりました" in gone()[0], gone()
            rowed()
    with_replies(run)

def moved_in_queue():
    """依頼の行でない写真つきの送信が、列で待つ間に会話が替わって止まった"""
    global now
    now += timedelta(seconds=30)
    name = reply("gamma", "sg1", "返事")
    file = None
    try:
        pg.goto(base)
        shown(name)
        panel("追伸")
        attach(source="#ctext")
        send(result="hold")
        file = ask("sg2", "次の依頼")
        pg.wait_for_function("convId(chatTo()) === 'sg2' && !marginFrame")
        held.pop().fulfill(status=409, body="端末の会話が替わりました", headers={"X-Rmv-Moved": "1"})
        pg.wait_for_function("!chatBusy")
        assert not field.input_value() and not photo.count() and len(gone()) == 1, gone()
        assert "送れず" in gone()[0] and "端末の会話が替わりました" in gone()[0], gone()
        press("#cgone .gone-toggle")
        assert "追伸" in gone()[0] and pg.locator("#cgone img").count() == 1, gone()
    finally:
        if file:
            file.unlink()
        (history / name).unlink()
        (history / name).with_suffix(".json").unlink()

def clear(result):
    file, name = ask("sg1", "最初の依頼"), "asking-term_gamma.md"
    try:
        press('#chips [data-s="term_gamma"]')
        shown(name)
        pg.locator("#reply [data-pin]").first.tap()
        red.fill("テスト")
        panel("追伸")
        send(result="hold")
        for _ in range(100): sent or pg.wait_for_timeout(50) # v0.56.17: スマホの依頼の行は送る前に /history を取り直すので、/send が少し後に出る
        posted(name, "追伸")
        ask("sg2", "次の依頼")
        pg.wait_for_function("cur?.askSid === 'sg2' && !marginFrame")
        assert akmsg.text_content() == "送信中…"
        finish(result)
        assert pg.evaluate("cur.askSid") == "sg2" and not akmsg.text_content(), akmsg.text_content()
        if result == 500: # /clear の後は別の会話
            lost_row()
    finally:
        file.unlink()

def elsewhere(pinned):
    if pinned:
        pick("term_alpha")
    start("#csend")
    press("#ctoggle")
    press('#chips [data-s="term_beta"]')
    shown(other)
    if pinned:
        aim("term_alpha")
    assert pg.evaluate("chatTo().session") == ("term_alpha" if pinned else "term_beta")
    finish(500)
    shot(number + "-other")
    assert pg.evaluate("curName()") == other and not cmsg.text_content() and not akmsg.text_content(), (cmsg.text_content(), akmsg.text_content())
    press('#chips [data-s="term_alpha"]')
    shown(latest)
    kept()

def silent():
    note()
    if mobile:
        panel()
    send("#csend" if mobile else "#send", "hold")
    press("#prev")
    shown(old)
    assert pg.evaluate("[cur.session, convId(cur)]") == ["term_alpha", "sb" if mobile else "sa"]
    finish(500)
    if mobile:
        assert not cmsg.text_content() and not akmsg.text_content(), (cmsg.text_content(), akmsg.text_content())
    else: # 同じ会話の前の返事を開いている時も、元の会話に戻ったのと同じ
        reason(500)

def two_replies():
    for name in (latest, old):
        if name == old:
            press("#prev")
            shown(old)
        note()
        with pg.expect_request("**/send"):
            send("#send", "hold")
        posted(name)
    held.pop(0).fulfill(status=500, body="試験の失敗")
    pg.wait_for_function("sendingNotes.size === 1 && sendingNotes.has(curName())")
    assert akmsg.is_visible() and akmsg.inner_text() == "送信中…", akmsg.text_content()
    held.pop().fulfill(json={})
    pg.wait_for_function("!sendingNotes.size")
    assert not akmsg.text_content(), akmsg.text_content()

n = fail = 0
with sync_playwright() as p:
    browser = p.chromium.launch()
    for number, label, test, *args in [
        ("1-a", "まとめ送信枠と同じ1通、鉛筆0、赤メモなし", alone),
        ("1-b", "応答前に続けて押しても1通、送信中も位置と焦点を保つ", twice),
        ("2", "行メモと追伸が1回ずつ、両欄が空", together),
        ("3-a", "別会話なら両方の名前を出し送らない", different),
        ("3-b", "同じ会話の前の返事には送る", earlier),
        ("3-c", "同じ端末でも会話が違えば送らない", different, True),
        ("3-d", "Codexの返事とpaneで会話IDが違えば送らない", different),
        ("3-e", "どちらも会話IDがなく端末が違えば送らない", different),
        ("4-a", "空なら薄く送らず、クイックボタンと添付は使える。入力と全削除", empty),
        ("4-b", "行メモの付け外しと添付で色が変わる", colors),
        ("5-a", "パネル入力欄が空で500、理由を出して再送", failure, "500", ""),
        ("5-b", "500で両方残して再送", failure, "500", "追伸"),
        ("5-c", "通信断で両方残して再送", failure, "offline", "追伸"),
        ("5-d", "まとめ送信枠で再送後に失敗の文が消える", failure, "500", "追伸", "#send"),
        ("5-e", "送信ボタンで再送後にまとめ送信枠の失敗の文が消える", reverse),
        ("6-i", "1列で紙飛行機の背景だけが暗くなり、失敗・成功で戻る。連打は1通", plane),
        ("6-j", "2列で紙飛行機の背景だけが暗くなり、失敗・成功で戻る。連打は1通", plane),
        ("6-a", "行メモなしならパネル入力欄の文だけ送り、成功後に本文エリアに戻る", plain),
        ("6-b", "クイックボタンのAと続きで閉じ、開き直すと書きかけが残る", shortcut),
        ("6-f", "送信失敗では右パネルに文と理由が残る", panel_failure),
        ("6-g", "送信中に書き足した文だけが残り、閉じない", more_text, "#csend"),
        ("6-h", "クイックボタンの送信中に書き足しても閉じない", more_text, quick),
        ("6-c", "鉛筆から失敗の理由を見てまとめて再送", tray),
        ("6-d", "Foldの2列は文だけ、空でも濃い", wide),
        ("6-e", "PCは文だけ、空でも濃い", wide),
        ("7-a", "行メモと写真だけを1通で送り両方消す", attachment),
        ("7-b", "行メモと追伸と写真を1通で送り全部消す", attachment, "追伸"),
        ("7-c1", "500で行メモと追伸と写真が残り、再送で消える", failure, "500", "追伸"),
        ("7-c2", "通信断で行メモと追伸と写真が残り、再送で消える", failure, "offline", "追伸"),
        ("7-d", "別会話なら送らず行メモと追伸と写真を残す", different),
        ("7-e", "送信中に足した写真と文だけ残り、次の1通で送れる", added),
        ("7-f", "鉛筆からの送信ではパネル入力欄の写真を送らず残す", attachment, "追伸", True),
        ("7-g", "まとめ送信枠の写真とパネル入力欄の写真をこの順で送る", mixed),
        ("7-h", "Claudeに付けた写真はCodexの行メモと一緒に送らず残す", kept_for_claude),
        ("8", "Codexの返事とpaneで鍵が違っても両方残し、再送で両方消す", codex),
        ("9", "行メモを送れない時は知らせて両方残す", blocked),
        ("10", "日本語の変換と焦点を保つ", composing),
        ("11-a", "行メモの送信中はクイックボタンと切り替えを止め、成功で戻す", overlap, 200),
        ("11-b", "500でもクイックボタンと切り替えが戻る", overlap, 500),
        ("11-c", "前の返事でも送信中を保ち、応答後は文を送れる", previous, False),
        ("11-d", "前の返事の行メモは送信ボタンでもまとめ送信枠でも重ねて送らない", previous, True),
        ("11-e", "Codexのpaneでまとめ送信中にFoldを開いても通信断まで止める", unfold),
        ("12-a", "送信中に前の返事へ移っても500の理由を出し、行メモと字が残る", moved, "#csend", 500),
        ("12-b", "送信中に前の返事へ移っても通信断の理由を出し、行メモと字が残る", moved, "#csend", "offline"),
        ("12-c", "まとめ送信枠から送って前の返事へ移っても500の理由を出す", moved, "#send", 500),
        ("12-d", "前の返事を読み込んでいる間に失敗しても理由が消えない", loading),
        ("13-a", "送信中に送り先も返事も無くなると、失敗の理由は送信先リストの一番下の行に出る", no_target, True),
        ("13-b", "送り先なしで前の返事へ移っても失敗の理由を出す", no_target, False),
        ("13-c", "送り先なしでも、別の会話を開いている画面には理由を出さない", no_target_elsewhere),
        ("14-a", "送信中に往復して鉛筆を開いても、成功で『送信中…』が消える", around, 200),
        ("14-b", "送信中に往復して鉛筆を開いても、500で『送信中…』が消え理由が出る", around, 500),
        ("15-a", "送信中に/clearしても、成功で『送信中…』が消える", clear, 200),
        ("15-b", "送信中に/clearしても、500で『送信中…』が消え、理由は次の会話でなく一番下の行に出る", clear, 500),
        ("15-c", "依頼の行から押した時の会話に送り、409で字と写真を残す", panel_ask),
        ("15-d", "PCで依頼の行が最初の返事に替わっても字と写真が残る", first_reply),
        ("19-a", "PC: 送る前に会話が替わると、字が元の会話の『書きかけ』の行から出て、戻ると送れる", left_behind, "ask", "書きかけた字", False),
        ("19-b", "PC: 送る前に会話が替わると、写真が『書きかけ』の行から出る", left_behind, "ask", "", True),
        ("19-c", "PC: 送る前に会話が替わると、字と写真が『書きかけ』の行から出る", left_behind, "ask", "書きかけた字", True),
        ("19-d", "PC: 最初の返事の後に書いて会話が替わっても『書きかけ』の行から出る", left_behind, "reply", "書きかけた字", True),
        ("19-e", "PC: claude を起動し直しても『書きかけ』の行から出る", left_behind, "startup", "書きかけた字", True),
        ("19-f", "PC: 開いた時から返事の行だった会話でも『書きかけ』の行から出る", left_behind, "shared", "書きかけた字", True),
        ("19-g", "PC: 会話が替わった後に預け終わった写真も『書きかけ』の行から出る", left_behind, "late", "", True),
        ("19-h", "PC: 『×』で知らせを消すと『書きかけ』の行になり、字は残る", dismissed),
        ("19-i", "PC: 列で待つ間に会話が替わって止まった送信は、理由と写真が末尾の行から出る", moved_in_queue),
        ("19-j", "PC: 依頼の行から送った結果を待つ間に会話が替わっても『書きかけ』は出ず、受付不明なら『未確認』が出る", in_flight, "ask"),
        ("19-k", "PC: 返事の行から送った結果を待つ間に会話が替わっても『書きかけ』は出ず、届けば行は出ない", in_flight, "shared"),
        ("19-l", "PC: 返事の行で、会話が替わった後に預け終わった写真も『書きかけ』の行から出る", left_behind, "late-shared", "", True),
        ("19-m", "PC: 送り先を変えると書きかけは付いて来ず、元の会話に戻ると出る", apart),
        ("19-n", "PC: 別の会話を見ている間に替わり、全部の会話が返事待ちでも『書きかけ』の行から出る", lost, "asks"),
        ("19-o", "PC: その後で全部の会話に返事が届いても『書きかけ』の行から出る", lost, "replies"),
        ("19-p", "PC: 返事待ちになっていない会話の欄に、別の会話の書きかけが出ない", lost, "one"),
        ("19-q", "PC: 元の会話を開き直すと入力欄に戻り、行は消える", lost, "resume"),
        ("19-r", "PC: 『会話が替わった』で止まった後に画面が替わっても『送れず』と理由が残る", stopped, "later"),
        ("19-s", "PC: 『送れず』の行の字は、別の会話の欄に出ず、別の会話から送っても残る", stopped, "other"),
        ("19-t", "PC: 変換中に同じ会話の返事が届いても、変換が続く", composing_reply),
        ("19-u", "PC: 窓口役の Bot の返事が別の会話で届くと『書きかけ』の行から出る", bot_moves),
        ("19-v", "PC: 窓口役でない Bot は、行がある間は末尾の行に出ず、枠から出ると『書きかけ』の行から出る", bot_tab),
        ("19-w", "PC: Codex の会話が 5 件の枠から出ると『書きかけ』の行から出る", codex_moves, "many"),
        ("19-ad", "PC: アーカイブした会話の行が出ていても『書きかけ』の行から出る", archived),
        ("19-x", "PC: Codex の返事の行が端末の行にまとまると『書きかけ』の行から出る", codex_moves, "fold"),
        ("19-y", "PC: 『書きかけ』の × はその行の字と写真だけを消し、最後の 1 つが消えると自動の再読み込みが戻る", erased),
        ("19-z", "PC: 『送れず』の × を素早く 2 回押しても字と写真は消えない", twice_dismissed, "notice"),
        ("19-aa", "PC: 『書きかけ』の × を素早く 2 回押しても隣の行は消えない", twice_dismissed, "draft"),
        ("19-ab", "PC: 依頼の行に書いて前の返事から送る時も、会話が替わっていたら止まり、字と写真と理由が残る", back_and_send, True),
        ("19-ac", "PC: 依頼の行に書いて前の返事から送ると、依頼の行の会話へ 1 回だけ届く", back_and_send, False),
        ("19-ae", "PC: 依頼の行の行メモは、会話が替わると次の会話へ送られず『書きかけ』の行から出て、元の会話に戻ると入力欄に戻る", old_notes, "here"),
        ("19-af", "PC: 別の会話を見ている間に替わっても、行メモが『書きかけ』の行から出る", old_notes, "away"),
        ("19-ag", "PC: 行メモを送っている間に替わると、元の会話を確かめて止まり、『送れず』の行から理由と一緒に出る", old_notes, "late"),
        ("19-ah", "PC: 同じ会話の次の依頼では、行メモは残る", notes_stay),
        ("19-ai", "PC: 行メモを打ちかけたまま窓を離れている間に替わっても欄が残り、戻って打った字は欄に入って次の会話へ届かない", old_notes, "window"),
        ("19-aj", "PC: 行メモを打っている間に替わり、『送信』をマウスで押しても、送らなかった理由が『送れず』の行に出る", old_notes, "press"),
        ("19-ak", "PC: 行メモに付ける写真を選ぶ間に替わっても、選んだ写真が行メモと一緒に『書きかけ』の行から出る", old_notes, "photo"),
        ("19-al", "PC: 写真を選ぶ間に替わり、選ばずに閉じると、行メモが『書きかけ』の行へ移る", old_notes, "cancel"),
        ("19-am", "PC: 依頼の行からパネル入力欄の文を送る間に替わると、届いた文は残らず、行メモだけが『書きかけ』の行に残る", text_and_notes, "ask"),
        ("19-an", "PC: 返事の行からパネル入力欄の文を送る間に替わっても、依頼の行の行メモだけが『書きかけ』の行に残る", text_and_notes, "reply"),
        ("19-ao", "PC: 行メモを打っている間に替わり、行メモの 📎 をマウスで押すと、選んだ写真が行メモと一緒に『書きかけ』の行から出る", old_notes, "clip"),
        ("19-ap", "PC: 行メモの欄に焦点を残したまま替わり、同じ番号をタップしても、前の行メモは『書きかけ』の行に残り、次の行メモと混ざらない", next_notes, "typing", 0),
        ("19-aq", "PC: 同じ番号をふつうの長さで押しても同じ", next_notes, "typing", 0, 90),
        ("19-ar", "PC: 別の番号をタップしても同じ", next_notes, "typing", 1),
        ("19-as", "PC: 別の番号をふつうの長さで押しても同じ", next_notes, "typing", 1, 90),
        ("19-at", "PC: パネル入力欄の文を送る間に替わり、同じ番号を押しても同じで、届いた文は残らない", next_notes, "panel", 0, 90),
        ("19-au", "PC: パネル入力欄の文を送る間に替わり、別の番号を押しても同じで、届いた文は残らない", next_notes, "panel", 1, 90),
        ("19-av", "PC: その後で元の会話に戻ると、前の行メモが入力欄に出る", next_notes, "back", 1, 90),
        ("19-aw", "PC: 行メモを送る間に替わり、同じ番号を押した後で送信が止まっても、前の行メモが残る", next_notes, "stopped", 0, 90),
        ("19-ax", "PC: 行メモを送る間に替わり、別の番号を押した後で届けば、前の行メモは残らない", next_notes, "sent", 1, 90),
        ("19-ay", "PC: 行メモの写真を預ける間に替わり、番号を押しても、写真が前の行メモと一緒に『書きかけ』の行から出る", next_notes, "upload", 0, 90),
        ("16-a", "別の会話を開いている画面には失敗の理由を出さない", elsewhere, False),
        ("16-b", "送り先を送った会話に固定していても、別の会話の画面には理由を出さない", elsewhere, True),
        ("16-c", "同じ端末でも、/clear前の別の会話の画面には理由を出さない", silent),
        ("17", "PCでも、同じ会話の前の返事へ移った画面に理由を出す", silent),
        ("18", "PCで1通目が失敗しても2通目の送信中の表示は完了まで残る", two_replies),
    ]:
        mobile = number not in ("6-e", "15-d", "17", "18") and not number.startswith("19-")
        size = dict(width=1280 if not mobile else 820 if test == wide or number == "6-j" else 344, height=882)
        context = browser.new_context(viewport=size, user_agent=ua if mobile else None, has_touch=mobile,
            is_mobile=mobile, device_scale_factor=2, record_video_dir=video or None, record_video_size=size if video else None)
        pg = context.new_page()
        pg.set_default_timeout(5000)
        switches = []
        pg.route("**/switch", switch)
        pg.route("**/send", intercept)
        photos = []
        photo = pg.locator("#cimgs .cimg")
        pg.route("**/paste", paste)
        sent, held = [], []
        field, free, red, count, cmsg, akmsg = map(pg.locator, ("#ctext", "#free", ".pin textarea", "#dpen b", "#cmsg", "#akmsg"))
        picks = [pg.locator(f"#cact [data-cmd={cmd}]") for cmd in ("model", "effort")]
        n += 1
        try:
            if number in ("3-c", "16-c"):
                rows = pg.request.get(base + "/history").json()[:2]
                rows[1].update(sid="sb")
                pg.route("**/history", lambda r: r.fulfill(json=rows))
            if number == "3-e":
                rows = [dict(r, sid=None, askSid=None) for r in pg.request.get(base + "/history").json()]
                pg.route("**/history", lambda r: r.fulfill(json=rows))
            if test == kept_for_claude:
                rows = pg.request.get(base + "/history").json()
                rows[0].pop("can", None)
                rows[0].update(codex=True, terminal=False, session="codex-sa", sid="sa")
                pg.route("**/history", lambda r: r.fulfill(json=rows))
            if test in (codex, unfold, blocked) or number == "3-d":
                row = pg.request.get(base + "/history").json()[0]
                if test != blocked:
                    row.pop("can", None)
                    row.update(codex=True, terminal=False, session="codex-sa", sid="sa")
                    rows = [row, dict(row, name=pane + ".md", session=pane, codexPane=True, titleSid=True,
                                      live=True, status="done", label="試験", ts=None)]
                    if number == "3-d":
                        rows[1].update(sid="sb", label="beta")
                    if test == unfold:
                        rows[1]["can"] = dict(send=True, model=True)
                else:
                    rows = [dict(row, terminal=False)]
                pg.route("**/history", lambda r: r.fulfill(json=rows))
            pg.goto(base)
            shown(latest)
            test(*args)
            print("ok", number, label, flush=True)
        except Exception as e:
            fail += 1
            print("FAIL", number, label, type(e).__name__, e, flush=True)
        finally:
            context.close()
            if video:
                pg.video.path().rename(Path(video, number + ".webm"))
    browser.close()
print(f"scanned {n} checks, {fail} failed")
sys.exit(1 if fail or not n else 0)
PY
