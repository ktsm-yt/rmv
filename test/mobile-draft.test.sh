#!/usr/bin/env bash
# スマホ1列で最初の返事、/clear、送り先の切り替えをまたぐ下書き。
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
history, prompt = Path(state, "history"), Path(state, "prompt")
ua = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
size = {"width": 360, "height": 860}
# 実行速度によらず、次の依頼の時刻を直前の返事より新しくする。
now = datetime.now().astimezone() - timedelta(minutes=2)
def record(term, sid, text):
    global now
    now += timedelta(seconds=1)
    return dict(terminal=term, session_id=sid, prompt=text, ts=now.isoformat(timespec="seconds"),
                cwd=f"/tmp/rmv-fixture/{term}")

def ask(sid, text):
    tmp = prompt / "new.tmp"
    tmp.write_text(json.dumps(record("term_n", sid, text)))
    tmp.replace(prompt / "term_n.json")

def reply(text, term="term_n", sid="s1"):
    meta = record(term, sid, "依頼")
    md = history / (now.strftime("%Y%m%dT%H%M%S000-") + sid + ".md")
    md.with_suffix(".json").write_text(json.dumps(dict(meta, name=md.name)))
    md.write_text(f"1\\. {text}。\n")
    (prompt / f"{term}.json").unlink(missing_ok=True)
    return md.name

def shot(name, field="#ctext"):
    if shots:
        pg.screenshot(path=f"{shots}/{name}.png", style=field + " {outline: 3px solid red !important}")

def shown(name):
    pg.wait_for_function("name => cur?.name === name && !marginFrame", arg=name)

def pick(term):
    pg.locator("#ptoggle").tap()
    pg.locator(f'#proj #cchips [data-s="{term}"]').tap()
    pg.wait_for_function("s => chatPin() === s && chatTo()?.session === s && cur?.session === s", arg=term)

def panel():
    if not field.is_visible():
        pg.locator("#cto").tap()
    field.tap()

def memo(text):
    pg.locator("#reply .num").first.tap()
    pg.locator("#reply .pin textarea").tap()
    pg.keyboard.insert_text("行メモ")
    pencil.tap()
    free.tap()
    pg.keyboard.insert_text(text)

def intercept(route):
    sent.append(route.request.post_data_json)
    route.fulfill(json={})

def send(button):
    sent.clear()
    with pg.expect_response(base + "/send"):
        pg.locator(button).tap()
    pg.wait_for_function("!chatBusy && !sendingNotes.size")
    assert len(sent) == 1, sent
    return sent[0]

def first_request(fixed=False):
    ask("s1", "最初の依頼")
    pg.goto(base)
    shown("asking-term_n.md")
    if fixed:
        pick("term_n")
    assert pg.evaluate("!!chatPin()") == fixed
    panel()

def first_reply():
    # 一覧から本文の到着までに一度描画させ、無効化に伴う blur を取りこぼさない。
    def after_frame(route):
        pg.evaluate("new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))")
        route.continue_()
    pg.route("**/history/*-s1.md", after_frame, times=1)
    shown(reply("最初の返事"))

def clear():
    # /clear 後に同じ場所から依頼。仮の行の名前は前と同じでも、一覧の依頼は変わる。
    ask("s2", "次の会話の最初の依頼")
    pg.wait_for_function("all[0]?.asking?.prompt === '次の会話の最初の依頼'")
    # 同名の行で本文を読み直さない版でも、次の一覧確認までには判定する。
    pg.wait_for_event("request", predicate=lambda r: r.url == base + "/history")
    return pg.evaluate("""() => ({
        name: cur.name, body: document.querySelector('#reply').innerText,
        panel: ctext.value, free: document.querySelector('#free').value,
        saved: chatDrafts.get('mobile:term_n:s1')
    })""")

def empty(g):
    return (g["name"] == "asking-term_n.md" and "次の会話の最初の依頼" in g["body"]
            and g["panel"] == g["free"] == "")

def first_and_send():
    first_request()
    pg.keyboard.insert_text("つづき")
    shot("1-before")
    trace = pg.evaluate_handle("""() => {
        const changes = [];
        new MutationObserver(records => changes.push(...records.map(r => r.oldValue === null)))
            .observe(ctext, {attributeFilter: ['disabled'], attributeOldValue: true});
        ctext.addEventListener('blur', () => changes.push('blur'));
        return changes;
    }""")
    first_reply()
    value = field.input_value()
    focus = trace.evaluate("changes => ({changes, focused: document.activeElement === ctext})")
    check("1-a", "最初の返事の後もパネル入力欄に残る", value == "つづき", repr(value))
    check("1-b", "無効にならず焦点を保つ", not focus["changes"] and focus["focused"], focus)
    shot("1-after")
    if value != "つづき":
        field.fill("つづき")
    posted = send("#csend")
    assert posted["text"] == "つづき" and field.input_value() == "", posted
    shown(reply("つづきの返事"))
    g = clear()
    shot("2-after")
    check("2-a", "送信済みの字を次の会話へ持ち越さない", empty(g), g)

def composing():
    first_request()
    trace = pg.evaluate_handle("""() => {
        const events = [];
        for (const type of ['compositionstart','compositionend','blur','input'])
            ctext.addEventListener(type, e => events.push(e.isComposing ? '変換中' : type));
        return events;
    }""")
    pg.context.new_cdp_session(pg).send("Input.imeSetComposition",
        {"text": "つづき", "selectionStart": 3, "selectionEnd": 3})
    first_reply()
    events = trace.json_value()
    shot("1-ime")
    check("1-c", "変換中の字を保ち、変換も焦点も切れない",
          field.input_value() == "つづき" and "compositionstart" in events and "変換中" in events
          and "compositionend" not in events and "blur" not in events, (field.input_value(), events))

def unsent(number, fixed=False):
    first_request(fixed)
    pg.keyboard.insert_text("つづき")
    if number == "2-b":
        first_reply()
    g = clear()
    check(number, "未送信の字は前の会話だけに残る", empty(g) and g.get("saved") == "つづき", g)

def same_conversation(replacement):
    one = reply("一つ目の返事")
    two = reply("二つ目の返事")
    pg.goto(base)
    shown(two)
    pg.locator("#prev").tap()
    shown(one)
    memo("元の字")
    pencil.tap()
    pg.locator("#next").tap()
    shown(two)
    panel()
    assert field.input_value() == "元の字", field.input_value()
    if replacement is None:
        posted = send("#csend")
        assert posted["text"] == "元の字" and posted["name"] == two, posted
        assert not field.is_visible()
    else:
        field.fill(replacement)
        pg.locator("#ctoggle").tap()
    pg.locator("#prev").tap()
    shown(one)
    pencil.tap()
    free.wait_for()
    value = free.input_value()
    if replacement is None:
        check("2-c", "同じ会話で送った字は前の返事に戻っても空", value == "", repr(value))
        return
    posted = send("#send")
    text = posted["text"]
    good = (posted["name"] == one and value == replacement and "行メモ" in text and "元の字" not in text
            and text.endswith(replacement or "行メモ"))
    check("2-e", "書き換え" if replacement else "全削除", good, (value, text))

def separate(number):
    a = reply("A の返事", "term_a", "sa")
    b = reply("B の返事", "term_b", "sb")
    pg.goto(base)
    shown(b)
    pick("term_b")
    if number == "3-c":
        panel()
        pg.keyboard.insert_text("bbb")
        pg.locator("#ctoggle").tap()
    pg.locator('#chips [data-s="term_a"]').tap()
    shown(a)
    pg.evaluate("chatPins[''] = 'term_b'; renderChat()")  # 本文は A、送り先は B (Botチップを押した後のように、本文と送り先が違う形)
    assert pg.evaluate("chatTo().name") == b
    memo("foo")
    before = free.input_value()
    if number == "3-a":
        shot("3-before", "#free")
    pick("term_a")
    if number == "3-b":
        posted = send("#send")
        text = posted["text"]
        check(number, "A の返事に全体メモと行メモを1回ずつ送る",
              posted["name"] == a and text.count("foo") == text.count("行メモ") == 1, posted)
        return
    pencil.tap()
    folded = free.input_value()
    pencil.tap()
    free.wait_for()
    opened = free.input_value()
    if number == "3-a":
        shot("3-after", "#free")
        note = pg.locator("#pins .pin textarea").input_value()
        check(number, "鉛筆を押した直後も開き直しても両方残る",
              folded == opened == "foo" and note == "行メモ", (folded, opened, note))
    else:
        pick("term_b")
        panel()
        check(number, "A と B の字を分けて保つ", before == folded == opened == "foo" and field.input_value() == "bbb",
              dict(before=before, folded=folded, opened=opened, b=field.input_value()))

n = fail = 0
def check(number, label, good, got):
    global n, fail
    n += 1
    fail += not good
    print("ok" if good else "FAIL", number, label + ("" if good else f" ({got})"))

with sync_playwright() as p:
    browser = p.chromium.launch()
    for numbers, test, *args in [
        ("1-a 1-b 2-a", first_and_send),
        ("1-c", composing),
        ("2-b", unsent, "2-b"),
        ("2-c", same_conversation, None),
        ("2-d", unsent, "2-d 固定なし"),
        ("2-d", unsent, "2-d 固定あり", True),
        ("2-e", same_conversation, "新しい字"),
        ("2-e", same_conversation, ""),
        ("3-a", separate, "3-a"),
        ("3-b", separate, "3-b"),
        ("3-c", separate, "3-c"),
    ]:
        for folder in (history, prompt):
            if folder.exists():
                folder.rename(folder.with_name(f"{folder.name}-{n}"))
            folder.mkdir()
        context = browser.new_context(viewport=size, user_agent=ua, has_touch=True, is_mobile=True,
            device_scale_factor=2, record_video_dir=video or None, record_video_size=size if video else None)
        pg = context.new_page()
        pg.set_default_timeout(10000)
        pg.route("**/send", intercept)
        sent = []
        field, free, pencil = map(pg.locator, ("#ctext", "#free", "#dpen"))
        start = n
        try:
            test(*args)
        except Exception as e:
            for number in numbers.split()[n-start:]:
                check(number, "操作失敗", False, e)
        finally:
            context.close()
    browser.close()
print(f"scanned {n} checks, {fail} failed")
sys.exit(1 if fail or not n else 0)
PY
