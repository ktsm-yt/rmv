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
  RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true' EXIT
echo "run=$TMP port=$PORT src=$RMV_DIR"
curl -fs --retry 5 --retry-connrefused --retry-delay 1 "$BASE/history" >/dev/null || { cat "$TMP/server.log"; exit 1; }

uv run --with playwright python - "$BASE" "$STATE" "${SHOTS:-}" "${VIDEO:-}" <<'PY'
import json, sys
from datetime import datetime, timedelta
from pathlib import Path
from playwright.sync_api import sync_playwright

base, state, shots, video = sys.argv[1:]
ua = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
history = Path(state, "history")
history.mkdir(exist_ok=True)
now = datetime.now().astimezone() - timedelta(minutes=3)
def reply(repo, sid, text):
    global now
    now += timedelta(seconds=1)
    md = history / (now.strftime("%Y%m%dT%H%M%S000-") + sid + ".md")
    meta = dict(name=md.name, terminal="term_" + repo, session_id=sid, prompt="依頼",
                cwd="/tmp/rmv-fixture/" + repo, ts=now.isoformat(timespec="seconds"))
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

def attach(button="#cattach", container="#cimgs"):
    imgs = pg.locator(container + " .cimg")
    index = imgs.count()
    png = pg.locator("#reply .num").screenshot()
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
        assert button.get_attribute("aria-busy") == "true" and button.text_content() == "送信中…"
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
    elif same_session:
        press("#prev")
        shown(old)
        assert pg.evaluate("cur.session === chatTo().session && convId(cur) !== convId(chatTo())")
    else:
        press('#chips [data-s="term_beta"]')
        shown(other)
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
    assert cmsg.is_visible() and ("500 試験の失敗" in msg if kind == "500" else "送れませんでした" in msg), msg
    assert red.input_value() == "テスト" and field.input_value() == text
    if retry == "#send":
        press("#dpen")
    send(retry)
    if photos:
        assert sent[0]["images"] == photos and not photo.count()
    posted(latest, text)
    cleared()
    assert not cmsg.inner_text() and not akmsg.inner_text()

def plain():
    panel("追伸")
    assert send() == [dict(name=latest, text="追伸", images=[], focus=False, reset=False)], sent
    assert not field.input_value()

def shortcut():
    note()
    panel()
    assert send(quick) == [dict(name=latest, text="A", images=[], focus=False, reset=True)], sent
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

def busy(value):
    button = pg.locator("#csend")
    assert button.is_enabled() and button.get_attribute("aria-busy") == ("true" if value else None)
    assert button.text_content() == ("送信中…" if value else "送信")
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
        ("6-a", "行メモなしならパネル入力欄の文だけ", plain),
        ("6-b", "クイックボタンはAだけ", shortcut),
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
    ]:
        mobile = number != "6-e"
        size = dict(width=1280 if not mobile else 820 if test == wide else 344, height=882)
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
            if number == "3-c":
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
