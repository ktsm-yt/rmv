"""UI 刷新 5a の例 1〜9 をブラウザから操作する。"""
import os
import re
import runpy
import sys
import traceback
from contextlib import contextmanager
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

fixture = runpy.run_path(str(Path(__file__).with_name("look-frame-fixture.py")))
MOBILE, TOPIC, TITLE, START = (fixture[k] for k in ("MOBILE", "TOPIC", "TITLE", "START"))
CLOSED = re.compile(r"\bproj-closed\b")
PEEK = re.compile(r"\bproj-peek\b")
WIDE = re.compile(r"\bwide\b")
ON = "#cchips .chip.on"
GALLERY = "#cmedia button.mt"
MODES = [("main", ""), ("bot", "bots"), ("agent", "agents")]


def view(pg, name):
    return pg.locator(f'#phead [data-view="{name}"]')


def box(pg, selector):
    value = pg.locator(selector).bounding_box()
    assert value, selector
    x, y, w, h = (round(value[k], 3) for k in ("x", "y", "width", "height"))
    return x, y, x + w, y + h


def position(pg, selectors):
    return {s: box(pg, s) for s in selectors}


@contextmanager
def page(br, base, *, width=1280, height=800, look="new", mobile=False, photos=True, sessions=None, unseen=False,
         notices=1, context_usage=False):
    ctx = br.new_context(viewport={"width": width, "height": height}, color_scheme="dark",
                         **({"user_agent": MOBILE, "has_touch": True, "is_mobile": True} if mobile else {}))
    fixture["prepare_context"](ctx, base, photos=photos, sessions=sessions, notices=notices)
    if context_usage:
        ctx.route("**/now?**", lambda r: r.fulfill(json={"model": "opus", "effort": "high",
                  "ctx": {"used": 190000, "limit": 420000, "pct": 45}}))
    if unseen:
        ctx.add_init_script("localStorage.setItem('rmx.seen', '{}')")
    pg = ctx.new_page()
    pg.set_default_timeout(5000)
    errors = []
    pg.on("pageerror", lambda e: errors.append(str(e)))
    try:
        pg.goto(base + START.replace("look=new", "look=" + look))
        expect(pg.locator("#reply .num").first).to_be_visible()
        expect(pg.locator('#cchips .chip[data-s="term_112"]')).to_have_count(1)
        yield pg
        assert not errors, errors
    finally:
        ctx.unroute_all(behavior="ignoreErrors")
        ctx.close()


def named(btn):
    assert btn.get_attribute("title"), btn
    assert btn.get_attribute("aria-label"), btn


def header(br, base, tmp):
    with page(br, base) as pg:
        bar, plus, popup = pg.locator("#bar"), pg.locator("#newbtn"), pg.locator("#newpop")
        assert bar.evaluate("e => getComputedStyle(e, '::before').content") == '"rmv"'
        assert TOPIC in pg.locator("#stamp").inner_text()
        expect(pg.locator("#ask summary")).to_contain_text("依頼:")
        for id in ("#prev", "#next", "#newbtn"):
            named(pg.locator(id))
        rect = position(pg, ("#bar", "#prev", "#pos", "#next", "#speak", "#rate", "#newbtn"))
        assert rect["#bar"] == (0, 0, 1280, rect["#bar"][3]), rect
        assert all(rect[a][2] <= rect[b][0] for a, b in zip(list(rect)[1:], list(rect)[2:])), rect
        assert rect["#rate"][2] + 2 <= rect["#newbtn"][0], rect
        assert rect["#newbtn"][0] >= box(pg, "#proj")[0], rect
        assert rect["#newbtn"][2] <= 1280 and 1280 - rect["#newbtn"][2] < 24, rect
        for side in ("right", "left"):
            plus.click()
            expect(popup.get_by_text("どのフォルダで新しく始める?")).to_be_visible()
            expect(popup.locator(".it").first).to_be_visible()
            px1, py1, px2, _ = box(pg, "#newpop")
            assert px1 > 640 and py1 >= rect["#newbtn"][3] and px2 <= 1280, (side, px1, py1, px2)
            assert position(pg, rect) == rect
            plus.click()
            expect(popup).to_be_hidden()
            pg.keyboard.press("Control+n")
            expect(popup.locator(".it").first).to_be_focused()
            pg.keyboard.press("Control+n")
            expect(popup).to_be_hidden()
            if side == "right":
                view(pg, "main").click()
                assert position(pg, rect) == rect
                pg.locator("#pside").click()
                assert position(pg, rect) == rect
        print("例1 ヘッダートップと右上の一覧", rect, flush=True)


def activate_mode(pg, name, mode):
    view(pg, name).click()
    expect(pg.locator("body")).not_to_have_class(CLOSED)
    expect(view(pg, name)).to_have_attribute("aria-pressed", "true")
    pg.wait_for_function("m => (new URL(location.href).searchParams.get('mode') || '') === m", arg=mode)


def keep_view(pg):
    def current():
        return pg.evaluate("""() => ({
            repo: new URL(location.href).searchParams.get("repo"),
            session: new URL(location.href).searchParams.get("s"),
            filter: document.querySelector("#filter").textContent,
            position: document.querySelector("#pos").textContent,
            reply: shownName, to: chatTo()?.session, pin: chatPin()
        })""")

    main = view(pg, "main")
    mark = pg.locator("#filter")
    activate_mode(pg, *MODES[0])
    repo = pg.locator('#plist button[data-r="sample-app"]')
    repo.click()
    expect(mark).to_contain_text("sample-app")
    expect(main).to_have_attribute("aria-pressed", "true")
    pg.locator("#prev").click()
    expect(pg.locator("#pos")).to_have_text("1 / 2")
    pg.wait_for_function("cur?.name === shownName")
    before = current()
    assert before["repo"] == "sample-app" and before["reply"] and before["to"], before
    for closed in (True, False, True):
        main.click()
        expect(main).to_have_attribute("aria-pressed", "false" if closed else "true")
        assert pg.locator("body").evaluate("e => e.classList.contains('proj-closed')") == closed
        assert current() == before, (before, current())
    print("例2 B 絞ったまま畳む・開く・畳む", before, flush=True)
    pg.set_viewport_size({"width": 899, "height": 800})
    expect(pg.locator("span#filter")).to_have_text("[repo: sample-app]")
    pg.set_viewport_size({"width": 1400, "height": 800})
    expect(pg.locator("button#filter")).to_be_visible()
    named(mark)
    assert "×" in mark.evaluate("e => getComputedStyle(e, '::after').content")
    mark.click()
    expect(mark).to_be_hidden()
    expect(pg.locator("body")).to_have_class(CLOSED)
    assert not current()["repo"] and not current()["session"]
    expect(pg.locator("#pos")).to_have_text("4 / 4")
    select_conversation(pg)
    expect(pg.locator("#pos")).to_have_text("2 / 2")
    pg.keyboard.press("ArrowLeft")
    expect(pg.locator("#pos")).to_have_text("1 / 2")
    before = current()
    assert before["session"] == before["pin"] == before["to"] == "term_112", before
    for name in ("images", "main"):
        view(pg, name).click()
        expect(view(pg, name)).to_have_attribute("aria-pressed", "true")
        assert current() == before, (before, current())
    print("例2 E-1・E-2 画像を開いて戻る", before, flush=True)
    repo.click()
    expect(mark).to_be_visible()
    activate_mode(pg, *MODES[1])
    expect(mark).to_be_hidden()
    expect(pg.locator("#reply")).to_contain_text("見本の会話です。")
    activate_mode(pg, *MODES[0])
    expect(pg.locator("#pos")).to_have_text("4 / 4")
    assert not current()["repo"] and not current()["session"]
    print("例2 畳んだまま絞りを解除、会話 → Bot → 会話で最新", current()["position"], flush=True)


def sidebar(br, base, tmp):
    with page(br, base, width=1400, sessions={"term_112", "term_104"}) as pg:
        keep_view(pg)
    # 終了した会話の行は生きている会話が少ない時に出る (既存の 5 件の枠)。
    with page(br, base, sessions={"term_111", "term_112", "term_113"}, unseen=True) as pg:
        expect(pg.locator("body")).to_have_class(CLOSED)
        buttons = pg.locator("#phead [data-view]")
        assert buttons.evaluate_all("es => es.map(e => e.dataset.view)") == ["main", "bot", "agent", "history", "images"]
        for b in buttons.all():
            named(b)
        named(pg.locator("#pside"))
        boxes = [b.bounding_box() for b in buttons.all()] + [pg.locator("#pside").bounding_box()]
        assert all(a["y"] + a["height"] <= b["y"] for a, b in zip(boxes, boxes[1:])), boxes
        assert box(pg, "#proj")[2] == 1280
        expect(view(pg, "main")).to_have_class(re.compile(r"\bunread\b"))
        assert all("unread" not in (view(pg, k).get_attribute("class") or "") for k in ("bot", "agent", "history", "images"))
        view(pg, "main").hover()
        expect(pg.locator("body")).not_to_have_class(PEEK)
        expect(pg.locator("#plist")).to_be_hidden()
        activate_mode(pg, *MODES[0])
        expect(pg.locator('#plist button[data-r="sample-app"]')).to_be_visible()
        for (key, mode), repo in zip(MODES[1:], ("通知を整理", "見出しを点検")):
            activate_mode(pg, key, mode)
            expect(pg.locator(f'#plist button[data-r="{repo}"]')).to_be_visible()
            expect(pg.locator("#reply")).to_contain_text("見本の会話です。")
        view(pg, "agent").click()
        expect(pg.locator("body")).to_have_class(CLOSED)
        activate_mode(pg, *MODES[0])
        ended = pg.locator('#cchips .chip[data-s="term_113"]')
        expect(ended).to_have_count(0)
        h = view(pg, "history")
        h.click()
        expect(h).to_have_attribute("aria-pressed", "true")
        expect(ended).to_have_count(1)
        expect(pg.locator('#plist [data-r="sample-113"]')).to_be_visible()
        h.click()
        expect(h).to_have_attribute("aria-pressed", "false")
        expect(ended).to_have_count(0)
        expect(pg.locator('#plist [data-r="sample-113"]')).to_have_count(0)
        pg.locator("#pside").click()
        expect(pg.locator("html")).to_have_class(re.compile(r"\bproj-left\b"))
        assert box(pg, "#proj")[0] == 0
        pg.reload()
        expect(pg.locator("html")).to_have_class(re.compile(r"\bproj-left\b"))
        assert box(pg, "#proj")[0] == 0
        pg.locator("#pside").click()
        assert box(pg, "#proj")[2] == 1280
    with page(br, base, sessions={"term_111", "term_112"}) as pg:
        expect(view(pg, "history")).to_be_disabled()
        assert float(view(pg, "history").evaluate("e => getComputedStyle(e).opacity")) < .5
    print("例2 会話・Bot・Agent・履歴と左右の保存、未読、ホバーで開かない", flush=True)


def projects(br, base, tmp):
    with page(br, base) as pg:
        activate_mode(pg, *MODES[0])
        buttons = pg.locator("#phead [data-view]").all()
        boxes = [b.bounding_box() for b in buttons]
        assert all(abs(a["y"] - b["y"]) < 1 and a["x"] + a["width"] <= b["x"] for a, b in zip(boxes, boxes[1:])), boxes
        repo = pg.locator('#plist button[data-r="sample-app"]')
        expect(repo).to_be_visible()
        expect(pg.locator("#plist .ptabs")).to_be_hidden()
        expect(pg.locator("#porder")).to_be_visible()
        repo.click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        pg.wait_for_function("new URL(location.href).searchParams.get('repo') === 'sample-app'")
        order = pg.locator("#porder")
        before = order.inner_text()
        order.click()
        expect(order).not_to_have_text(before)
        order.click()
        expect(order).to_have_text(before)
        print("例3 開いたサイドバーの横並びと既存の repo 絞り込み・並び順", boxes, flush=True)


def panel(br, base, tmp):
    with page(br, base, width=1673, height=1006) as pg:
        expect(pg.locator("#cwait")).to_contain_text("返事待ち")
        expect(pg.locator("#chead #ctoggle")).to_be_visible()
        expect(pg.locator("#chead")).to_contain_text(re.compile(r"\d{2}:\d{2}"))
        for sel in ("#key-open", "#csend", '[data-cmd="model"]', '[data-cmd="effort"]'):
            expect(pg.locator(f"#cbar {sel}")).to_be_visible()
        expect(pg.locator("#chat #cmedia")).to_have_count(0)
        rows = position(pg, ("#chat", "#chead", "#cchips", "#tstat", '#cact .q[data-k="1"]', "#ctext", "#cbar"))
        forward = [v for k, v in rows.items() if k != "#chat"]
        assert all(a[3] <= b[1] + 1 for a, b in zip(forward, forward[1:])), rows
        assert rows["#chat"][3] == 1006 and 0 <= 1006 - rows["#cbar"][3] <= 16, rows
        print("例4 1673×1006 の右パネルの矩形", rows, flush=True)


def boundary(br, base, tmp):
    with page(br, base, width=900, height=600) as pg:
        expect(pg.locator('#cchips .chip[data-s^="term_"]')).to_have_count(12)
        expect(pg.locator("#cchips .chip.mbot")).to_have_count(1)
        expect(pg.locator("#tstat .trow.perm")).to_have_count(3)
        expect(pg.locator("#tstat .notes .note").first).to_be_visible()
        expect(pg.locator("#stamp")).not_to_contain_text(TITLE)
        expect(pg.locator("#topic")).to_have_text(TOPIC)
        sizes = pg.evaluate("""() => {
          const data = e => { const r = e.getBoundingClientRect(), s = getComputedStyle(e);
            return [r.top, r.bottom, e.clientHeight, e.scrollHeight, s.overflowY, s.textOverflow, e.clientWidth, e.scrollWidth] };
          return Object.fromEntries(['body','#chat','#cchips','#tstat','#cform','#ctext','#cbar','#stamp']
            .map(s => [s, data(document.querySelector(s))]));
        }""")
        controls = [box(pg, s) for s in ("#ctext", "#cbar")] + [
            (b["x"], b["y"], b["x"] + b["width"], b["y"] + b["height"])
            for b in (k.bounding_box() for k in pg.locator("#cact .q").all())
        ]
        assert len(controls) >= 7
        assert all(0 <= l < r <= 900 and 0 <= t < b <= 600 for l, t, r, b in controls), controls
        assert sizes["#cchips"][3] > sizes["#cchips"][2] > 0 and sizes["#cchips"][4] in ("scroll", "auto"), sizes
        for sel in ("body", "#chat", "#tstat", "#cform"):
            assert sizes[sel][3] <= sizes[sel][2] + 1, (sel, sizes)
        stamp = sizes["#stamp"]
        assert stamp[5] == "ellipsis" and stamp[7] <= stamp[6] + 1 and stamp[6] > 0, stamp
        pg.locator("#cchips").hover()
        pg.mouse.wheel(0, 430)
        pg.wait_for_function("document.getElementById('cchips').scrollTop > 0")
        assert pg.evaluate("[document.body.scrollTop, document.getElementById('chat').scrollTop]") == [0, 0]
        for sel in ("#speak", "#rate", "#pos"):
            expect(pg.locator(sel)).to_be_in_viewport()
        pg.locator("#prev").click()
        expect(pg.locator("#next")).to_be_enabled()
        pg.locator("#next").click()
        pg.locator("#rate").select_option("1.5")
        pg.locator("#speak").click(trial=True)
        print("例5 900×600 の上端・下端・表示高・内容高・overflowY・省略・表示幅・内容幅", sizes,
              "クイックボタンとパネル入力欄の矩形", controls, flush=True)


def zoom_source(pg, name):
    expect(pg.locator("#mmzoom")).to_be_visible()
    expect(pg.locator("#mmzoom image")).to_have_attribute("href", re.compile(name + r"\.png"))


def gallery(br, base, tmp):
    with page(br, base) as pg:
        expect(pg.locator(GALLERY)).to_have_count(3)
        expect(pg.locator(GALLERY).first).to_be_hidden()
        expect(pg.locator("body")).to_have_class(CLOSED)
        # 右パネルも畳んだまま G が使える。
        pg.locator("#ctoggle").click()
        pg.keyboard.press("g")
        zoom_source(pg, "latest")
        pg.keyboard.press("ArrowRight")
        zoom_source(pg, "middle")
        pg.keyboard.press("ArrowLeft")
        zoom_source(pg, "latest")
        pg.keyboard.press("Escape")
        expect(pg.locator("#mmzoom")).to_be_hidden()
        view(pg, "images").click()
        expect(pg.locator("#proj #cmedia")).to_be_visible()
        cards = [
            (loc.locator("img").get_attribute("alt"), loc.bounding_box())
            for loc in pg.locator(GALLERY).all()
        ]
        assert [name for name, _ in cards] == ["latest.png", "middle.png", "oldest.png"], cards
        a, b, c = [r for _, r in cards]
        assert abs(a["y"] - b["y"]) < 1 and b["x"] >= a["x"] + a["width"] and c["y"] >= a["y"] + a["height"] and c["x"] == a["x"], cards
        pg.locator(GALLERY).nth(1).click()
        zoom_source(pg, "middle")
        pg.keyboard.press("Escape")
        expect(pg.locator("#mmzoom")).to_be_hidden()
        view(pg, "images").click()
        expect(pg.locator("body")).to_have_class(CLOSED)
    with page(br, base, photos=False) as pg:
        with pg.expect_response(re.compile(r"/media\?")):
            pg.reload()
        expect(pg.locator(GALLERY)).to_have_count(0)
        pg.keyboard.press("g")
        expect(pg.locator("#mmzoom")).to_be_hidden()
        print("例6 畳んだまま G、前後、Esc、2 列の順番、0 枚", cards, flush=True)


def arrows(pg):
    active = pg.locator(ON)
    expect(active).to_have_attribute("data-s", "term_112")
    pg.keyboard.press("ArrowDown")
    expect(active).to_have_attribute("data-s", "term_111")
    pg.keyboard.press("ArrowUp")
    expect(active).to_have_attribute("data-s", "term_112")


def select_conversation(pg):
    pg.locator('#cchips .chip[data-s="term_112"]').click()
    expect(pg.locator(ON)).to_have_attribute("data-s", "term_112")


def conversation_chips(br, base, tmp):
    with page(br, base) as pg:
        expect(pg.locator("#chips")).to_be_hidden()
        assert pg.locator("#chips").evaluate("e => e.children.length") > 0
        select_conversation(pg)
        arrows(pg)
        pg.locator("#ctoggle").click()
        expect(pg.locator("#cchips")).to_be_hidden()
        arrows(pg)
        print("例7 会話チップの DOM を保持し、右パネルの開閉の両方で ↓↑", flush=True)


def focus_after_send(br, base, tmp):
    for source in ("まとめ送信枠", "パネル入力欄"):
        with page(br, base) as pg:
            select_conversation(pg)
            text = pg.locator("#ctext")
            text.fill("パネル入力欄の試験")
            if source == "まとめ送信枠":
                pg.locator("#reply .num").first.click()
                pg.locator(".pin textarea").first.fill("まとめ送信枠の試験")
            sent_to = tmp / "terminal"
            offset = sent_to.stat().st_size if sent_to.exists() else 0
            with pg.expect_response(base + "/send") as response:
                pg.keyboard.press("Meta+Enter")
            r = response.value
            assert r.ok
            if source == "まとめ送信枠":
                expect(pg.locator("#tray")).to_be_hidden()
                expect(text).to_have_value("パネル入力欄の試験")
                assert not pg.evaluate("document.activeElement.matches('input, textarea, [contenteditable]')")
            else:
                expect(pg.locator("#csend")).to_be_enabled()
                expect(text).to_have_value("")
                expect(text).to_be_focused()
            sent = r.request.post_data_json["text"]
            assert f"terminal send --terminal term_112 --text {sent} --json" in sent_to.read_bytes()[offset:].decode()
            active = pg.evaluate("() => [document.activeElement.tagName, document.activeElement.id]")
            print(f"例8 {source} の送信は HTTP {r.status}、偽の端末に到達、焦点 {active}", flush=True)
            arrows(pg)
            print(f"例8 {source} の送信後は ↓ で term_111、↑ で term_112", flush=True)


def scope(br, base, tmp):
    with page(br, base, width=900, height=750) as pg:
        select_conversation(pg)
        text = pg.locator("#ctext")
        text.fill("入力途中の字")
        text.evaluate("e => { e.setSelectionRange(1, 4); window.frameDraft = e }")
        for w in (899, 900, 899, 900):
            pg.set_viewport_size({"width": w, "height": 750})
            wide = w == 900
            if wide:
                expect(pg.locator("html")).to_have_class(WIDE)
                expect(view(pg, "main")).to_be_visible()
                expect(pg.locator("#chips")).to_be_hidden()
                assert pg.locator("#cmedia").evaluate("e => e.closest('#proj')?.id") == "proj"
            else:
                expect(pg.locator("html")).not_to_have_class(WIDE)
                expect(view(pg, "main")).to_have_count(0)
                expect(pg.locator("#chips")).to_be_visible()
                assert pg.locator("#cmedia").evaluate("e => e.parentElement.id") == "chat"
                assert pg.locator("#bar").evaluate("e => e.parentElement.id") == "band"
                assert pg.locator("#newbtn").evaluate("e => e.parentElement.id") == "phead"
            expect(text).to_be_focused()
            expect(text).to_have_value("入力途中の字")
            assert text.evaluate("e => [e === window.frameDraft, e.selectionStart, e.selectionEnd]") == [True, 1, 4]
        pg.keyboard.press("Control++")
        expect(pg.locator("html")).not_to_have_class(WIDE)
        pg.keyboard.press("Control+0")
        expect(pg.locator("html")).to_have_class(WIDE)
        # ツリーなどの追加対象は今回の外。元から設定の歯車と会話チップを持つ。
        assert pg.locator("#bar button").evaluate_all("es => es.map(e => e.id)") == ["filter", "prev", "next", "speak", "newbtn"]
        expect(pg.locator("#filter")).to_be_hidden()
        expect(pg.locator("#cbar #key-open")).to_be_visible()
    for width, look, mobile in ((1280, "old", False), (820, "new", False), (1006, "new", True), (390, "new", True)):
        with page(br, base, width=width, look=look, mobile=mobile) as pg:
            expect(view(pg, "main")).to_have_count(0)
            assert pg.locator("#cmedia").evaluate("e => e.parentElement.id") == "chat"
            assert pg.locator("#bar").evaluate("e => e.parentElement.id") == "band"
            expect(pg.locator("span#filter")).to_have_count(1)
            if not mobile:
                pg.locator("#ptoggle").hover()
                expect(pg.locator("body")).to_have_class(PEEK)
                expect(pg.locator("#plist")).to_be_visible()
                pg.mouse.move(width // 2, 300)
                expect(pg.locator("body")).not_to_have_class(PEEK)
    print("例9 900/899px と拡大率を往復、同じ入力欄・字・選択・焦点、従来のホバーとスマホの配置", flush=True)


def topic_fit(br, base, tmp):
    with page(br, base) as pg:
        for w in (1280, 1673, 900, 1280):
            pg.set_viewport_size({"width": w, "height": 800})
            for closed in (True, False, True):
                if pg.locator("body").evaluate("e => e.classList.contains('proj-closed')") != closed:
                    view(pg, "main").click()
                stamp, topic = pg.locator("#stamp"), pg.locator("#topic")
                if w == 900:
                    expect(topic).to_have_text(TOPIC)
                    expect(topic).to_be_visible()
                else:
                    expect(stamp).to_contain_text(TOPIC)
                    expect(topic).to_be_hidden()
                assert TITLE not in stamp.inner_text()
                assert stamp.evaluate("e => e.scrollWidth <= e.clientWidth + 1")
                print("話題", w, "畳む" if closed else "開く", "下" if topic.is_visible() else "帯", flush=True)


def expanded_panel(br, base, tmp):
    with page(br, base, notices=8) as pg:
        expect(pg.locator("#tstat .note.more")).to_contain_text("8 件")
        pg.locator("#tstat .note.more").click()
        pg.locator("#tstat .lmore").click()
        expect(pg.locator("#tstat .notes [data-note]")).to_have_count(8)
        expect(pg.locator('#cchips .chip[data-s^="term_"]')).to_have_count(12)
        expect(pg.locator("#tstat .perm button[data-approve]")).to_have_count(3)
        for w, h in ((1280, 800), (1280, 600), (1673, 1006)):
            pg.set_viewport_size({"width": w, "height": h})
            for z in (1, 1.1, 1.2):
                pg.evaluate("z => setPageZoom(z)", z)
                rects = pg.evaluate("""() => {
                  const sel = '#ctext,#csend,#cact .q,#tstat .perm button,#tstat .lmore,#tstat .note.more';
                  return [...document.querySelectorAll(sel)].map(e => {
                    const r = e.getBoundingClientRect();
                    const hit = y => e.contains(document.elementFromPoint(r.x+r.width/2, y));
                    return [e.id || e.className, r.top, r.bottom,
                      r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight &&
                      r.height > 0 && hit(r.top+2) && hit(r.bottom-2)];
                  });
                }""")
                print("両方開く", w, h, z, rects, flush=True)
                assert len(rects) >= 13 and all(r[-1] for r in rects), rects
                for sel in ("#chat", "#tstat"):
                    assert pg.locator(sel).evaluate("e => e.scrollHeight <= e.clientHeight + 1"), sel
                for sel in ("#tstat .lives", "#tstat .notes"):
                    assert pg.locator(sel).evaluate("""e => {
                      e.scrollTop = e.scrollHeight;
                      const ok = e.lastElementChild.getBoundingClientRect().bottom <= e.getBoundingClientRect().bottom + 2;
                      e.scrollTop = 0;
                      return ok;
                    }"""), sel


def heading_time(br, base, tmp):
    with page(br, base, context_usage=True) as pg:
        expect(pg.locator("#cctx")).to_contain_text("45%")
        expect(pg.locator("#cwait")).to_contain_text("返事待ち")
        label = pg.locator("#cto")
        assert "Sample 設定画面" in (label.get_attribute("title") or "")
        assert label.evaluate("e => e.scrollWidth > e.clientWidth && getComputedStyle(e).textOverflow === 'ellipsis'")
        expect(pg.locator("#ctime")).to_have_text(re.compile(r"\d{2}:\d{2}"))
        rows = position(pg, ("#cto", "#ctime", "#cctx", "#cwait"))
        print("送り先の見出し", rows, flush=True)
        assert all(a[2] <= b[0] for a, b in zip(rows.values(), list(rows.values())[1:]))
        assert rows["#cwait"][2] <= box(pg, "#chat")[2]
        for sel in ("#ctime", "#cctx", "#cwait"):
            assert pg.locator(sel).evaluate("e => e.scrollWidth <= e.clientWidth + 1")


def chip_return(br, base, tmp):
    with page(br, base) as pg:
        for _ in range(8):
            pg.keyboard.press("ArrowDown")
        selected = pg.locator(ON).get_attribute("data-s")
        pg.set_viewport_size({"width": 880, "height": 800})
        expect(pg.locator("#chips")).to_be_visible()
        expect(pg.locator("#chips .on")).to_have_attribute("data-s", selected)
        row, chip = box(pg, "#chips"), box(pg, "#chips .on")
        print("1280 → 880", selected, row, chip, flush=True)
        assert row[0] - 1 <= chip[0] < chip[2] <= row[2] + 1


def run():
    examples = [header, sidebar, projects, panel, boundary, gallery, conversation_chips, focus_after_send, scope]
    regressions = [topic_fit, expanded_panel, heading_time, chip_return]
    selected = int(os.environ.get("LOOK_FRAME_EXAMPLE", "0"))
    assert 0 <= selected <= len(examples)
    failed = 0
    with fixture["serve"](sys.argv[1]) as (base, tmp), sync_playwright() as pw:
        for name in ("chromium", "webkit"):
            engine = getattr(pw, name)
            if name == "webkit" and not Path(engine.executable_path).is_file() and not os.environ.get("LOOK_FRAME_REQUIRE_WEBKIT"):
                print("WebKit は未導入", flush=True)
                continue
            br = engine.launch()
            try:
                for i, test in enumerate(examples + regressions, 1):
                    case = f"例{i}" if i <= len(examples) else "回帰"
                    if selected and selected != i:
                        continue
                    try:
                        test(br, base, tmp)
                    except Exception:
                        failed += 1
                        print(f"FAIL {name} {case} {test.__name__}", flush=True)
                        traceback.print_exc()
                    else:
                        print(f"PASS {name} {case} {test.__name__}", flush=True)
            finally:
                br.close()
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    run()
