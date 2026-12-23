"""UI 刷新の外枠とサイドバーをブラウザから操作する。"""
import base64
import io
import os
import re
import runpy
import sys
import traceback
import wave
from contextlib import ExitStack, contextmanager
from itertools import combinations, product
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

fixture = runpy.run_path(str(Path(__file__).with_name("look-frame-fixture.py")))
MOBILE, TOPIC, TITLE, START = (fixture[k] for k in ("MOBILE", "TOPIC", "TITLE", "START"))
CLOSED = re.compile(r"\bproj-closed\b")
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
def page(br, base, *, width=1280, height=800, mobile=False, photos=True, sessions=None, unseen=False,
         notices=1, context_usage=False, tree=False, update_rows=None, destination="term_112", start=START,
         choice_table=False, side_allowed=None, side_data=None):
    ctx = br.new_context(viewport={"width": width, "height": height}, color_scheme="dark",
                         **({"user_agent": MOBILE, "has_touch": True, "is_mobile": True} if mobile else {}))
    fixture["prepare_context"](ctx, base, photos=photos, sessions=sessions, notices=notices, tree=tree,
                               update_rows=update_rows, choice_table=choice_table)
    if side_data is not None:
        ctx.route("**/side?*", lambda route: route.fulfill(json=side_data))
    elif side_allowed is not None:
        ctx.route("**/side?*", lambda route: route.fulfill(
            json=dict(canOpen=side_allowed, parent="sample", branches=[], all=[], limit=8)))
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
        pg.goto(base + start)
        expect(pg.locator("#reply .num").first).to_be_visible()
        expect(pg.locator(f'#cchips .chip[data-s="{destination}"]')).to_have_count(1)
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
        assert pg.evaluate("""() => ['#bar', '#head-reply'].some(sel => {
            const el = document.querySelector(sel);
            return el && getComputedStyle(el, '::before').content === '"rmv"';
        })""")
        expect(pg.locator("#ask summary")).to_contain_text("依頼:")
        for id in ("#prev", "#next", "#newbtn"):
            named(pg.locator(id))
        controls = ("#prev", "#pos", "#next", "#speak", "#rate")
        plus_home = box(pg, "#newbtn")
        for side in ("right", "left"):
            rect = position(pg, ("#bar", *controls, "#newbtn"))
            row, body = rect["#bar"], box(pg, "main")
            assert row[1] == 0 and row[3] == 34 == body[1], rect
            assert all(rect[a][2] <= rect[b][0] + 1 for a, b in zip(controls, controls[1:])), rect
            assert body[0] <= rect["#prev"][0] and rect["#rate"][2] <= body[2], (rect, body)
            assert all(0 <= rect[s][0] < rect[s][2] <= 1280 and
                       row[1] - 1 <= rect[s][1] < rect[s][3] <= row[3] + 1
                       for s in (*controls, "#newbtn")), rect
            assert 1280 - rect["#newbtn"][2] < 24 and rect["#newbtn"] == plus_home, rect
            plus.click()
            expect(popup.get_by_text("どのフォルダで新しく始める?")).to_be_visible()
            expect(popup.locator(".it").first).to_be_visible()
            px1, py1, px2, _ = box(pg, "#newpop")
            assert px1 > 640 and py1 >= rect["#newbtn"][3] - 1 and px2 <= 1280, (side, px1, py1, px2)
            assert position(pg, rect) == rect
            plus.click()
            expect(popup).to_be_hidden()
            pg.keyboard.press("Control+n")
            expect(popup.locator(".it").first).to_be_focused()
            pg.keyboard.press("Control+n")
            expect(popup).to_be_hidden()
            if side == "right":
                view(pg, "main").click()
                assert box(pg, "#newbtn") == plus_home
                pg.locator("#pside").click()
                assert box(pg, "#newbtn") == plus_home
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
    expect(pg.locator("button#filter")).to_contain_text("sample-app")
    assert current() == before, (before, current())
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
        pg.add_script_tag(path=Path(__file__).with_name("toggle-row.js"))
        options = {"items": "#phead :is([data-view], #pside)", "band": "#phead", "key": ["data-view", "id"]}
        for side in ("right", "left"):
            closed = pg.evaluate("o => ToggleRow.snap(o)", options)
            closed_parts = closed["parts"]
            for key in ("main", "bot", "agent", "images"):
                bounds = closed_parts[key]
                x = (bounds["l"] + bounds["r"]) / 2
                y = (bounds["t"] + bounds["b"]) / 2
                pg.mouse.click(x, y)
                expect(view(pg, key)).to_have_attribute("aria-pressed", "true")
                opened = pg.evaluate("([o, row]) => ToggleRow.snap(o, row)", [options, closed["row"]])
                assert opened["parts"].keys() == closed_parts.keys(), (side, key, opened)
                diff = pg.evaluate("([a, b]) => ToggleRow.diff(a, b)", [closed, opened])
                assert diff["ok"], (side, key, diff)
                content = "#cmedia" if key == "images" else "#plist"
                expect(pg.locator(content)).to_be_visible()
                left, _, right, _ = box(pg, content)
                assert (right <= bounds["l"] if side == "right" else left >= bounds["r"]), (side, key, bounds)
                pg.mouse.click(x, y)
                expect(pg.locator("body")).to_have_class(CLOSED)
            pg.locator("#pside").click()
        activate_mode(pg, *MODES[0])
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
        print("例3 サイドバータブの位置を両側で維持、フォルダでの絞り込みと並び順", flush=True)


def panel(br, base, tmp):
    with page(br, base, width=1673, height=1006) as pg:
        expect(pg.locator("#cwait")).to_contain_text("返事待ち")
        expect(pg.locator("#chead #ctoggle")).to_be_visible()
        expect(pg.locator("#chead")).to_contain_text(re.compile(r"\d{2}:\d{2}"))
        expect(pg.locator("#phead #settings-open")).to_be_visible()
        for sel in ("#csend", '[data-cmd="model"]', '[data-cmd="effort"]'):
            expect(pg.locator(f"#cbar {sel}")).to_be_visible()
        expect(pg.locator("#chat #cmedia")).to_have_count(0)
        rows = position(pg, ("#chat", "#chead", "#cchips", '#cact .q[data-k="1"]', "#ctext", "#cbar", "#tstat"))
        forward = [v for k, v in rows.items() if k != "#chat"]
        assert all(a[3] <= b[1] + 1 for a, b in zip(forward, forward[1:])), rows
        chat, head = rows["#chat"], rows["#chead"]
        assert chat[1] == 34 and 0 <= head[1] and head[3] <= chat[1] + 1, rows
        assert chat[0] <= head[0] < head[2] <= chat[2], rows
        assert chat[3] == 1006 and rows["#tstat"][3] <= chat[3], rows
        assert abs(rows["#cchips"][3] - rows["#cchips"][1] - 360) <= 1, rows
        print("例4 1673×1006 の右パネルの矩形", rows, flush=True)


def wide_panel_destinations(br, base, tmp):
    sessions = {"term_110", "term_111", "term_112"}
    anchors = ("#cchips", '#cact .q[data-k="1"]', "#ctext", "#csend")
    with page(br, base, width=900, height=600, tree=True, notices=8, sessions=sessions) as pg:
        select_conversation(pg)
        chips = pg.locator("#cchips")
        expect(chips.locator(".chip")).to_have_count(3)
        for height, list_height in ((800, 320), (1006, 360), (600, 270)):
            pg.set_viewport_size({"width": 900, "height": height})
            before = position(pg, anchors)
            assert abs(before["#cchips"][3] - before["#cchips"][1] - list_height) <= 1, before
            for count in (10, 12, 3):
                sessions.clear()
                sessions.update(f"term_{n}" for n in range(113 - count, 113))
                expect(chips.locator(".chip")).to_have_count(count)
                total, visible, full_rows = chips.evaluate("""e => {
                    const bounds = e.getBoundingClientRect();
                    const rows = [...e.children].map(row => row.getBoundingClientRect());
                    const visible = rows.filter(row => row.top >= bounds.top && row.bottom <= bounds.bottom);
                    return [e.scrollHeight, e.clientHeight, visible.length];
                }""")
                assert full_rows == min(count, 10) and (total > visible) == (count > 10), (height, count, total, visible, full_rows)
                assert position(pg, anchors) == before, (height, count, before, position(pg, anchors))
                if count == 10:
                    ninth = box(pg, "#cchips .chip:nth-child(9)")
                    tenth = box(pg, "#cchips .chip:nth-child(10)")
                    gap = before[anchors[1]][1] - tenth[3]
                    assert abs(gap - 6) <= 1 and abs(tenth[1] - ninth[3] - 4) <= 1, (height, gap, ninth, tenth)
                if count > 10:
                    chips.hover()
                    pg.mouse.wheel(0, 300)
                    pg.wait_for_function("document.getElementById('cchips').scrollTop > 0")
        for toggle in ("#tstat .lmore", "#tstat .note.more", "#tstat .lmore", "#tstat .note.more"):
            pg.locator(toggle).click()
            assert position(pg, anchors) == before, (toggle, before, position(pg, anchors))
            assert pg.locator("#chat").evaluate("e => e.scrollTop === 0 && e.scrollHeight <= e.clientHeight + 1")
        pg.route("**/skills?**", lambda r: r.fulfill(json=[{"name": "sample", "desc": "見本の案"}]))
        draft = pg.locator("#ctext")
        draft.fill("/sa")
        expect(pg.locator("#sug")).to_contain_text("sample")
        draft.press("Tab")
        expect(draft).to_have_value("/sample ")
        draft.fill("長い依頼を入力します。" * 100)
        attach_image(pg, base)
        pg.locator("#cimgs button").click(trial=True)
        for selector in ("#csend", "#tstat .perm button"):
            pg.locator(selector).click(trial=True)
        assert pg.locator("#chat").evaluate("e => e.scrollTop === 0 && e.scrollHeight <= e.clientHeight + 1")
        pg.locator("#ctoggle").click()
        expect(pg.locator("#tstat")).to_be_hidden()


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
        assert stamp[5] == "ellipsis" and stamp[4] == "hidden", stamp
        # 送信後は会話名が省略されても、送信済の時刻は最後まで読める。
        pg.route("**/send", lambda route: route.fulfill(json={"ok": True}))
        pg.locator("#reply .num").first.click()
        pg.locator(".pin textarea").first.fill("確認")
        pg.locator("#send").click()
        sent = pg.locator("#sent")
        expect(sent).to_have_text(re.compile(r"^送信済 \d+:\d{2}$"))
        expect(sent).to_be_in_viewport(ratio=1)
        assert sent.evaluate("e => e.clientWidth > 0 && e.scrollWidth <= e.clientWidth + 1")
        assert box(pg, "#stamp")[2] <= box(pg, "#sent")[0] and box(pg, "#sent")[2] <= box(pg, "#prev")[0]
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
        selectors = "#prev,#pos,#next,#speak,#rate,#newbtn"
        for side in ("right", "left"):
            in_window(pg, selectors, 900, 600)
            view(pg, "main").click()
            in_window(pg, selectors, 900, 600)
            if side == "right":
                pg.locator("#pside").click()
            view(pg, "main").click()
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
            if w == 900:
                expect(pg.locator("html")).to_have_class(WIDE)
            else:
                expect(pg.locator("html")).not_to_have_class(WIDE)
                assert pg.locator("#bar").evaluate("e => e.parentElement.tagName") == "BODY"
                assert pg.locator("#newbtn").evaluate("e => e.parentElement.id") == "bar"
            expect(view(pg, "main")).to_be_visible()
            expect(pg.locator("#chips")).to_be_hidden()
            assert pg.locator("#cmedia").evaluate("e => e.closest('#proj')?.id") == "proj"
            expect(text).to_be_focused()
            expect(text).to_have_value("入力途中の字")
            assert text.evaluate("e => [e === window.frameDraft, e.selectionStart, e.selectionEnd]") == [True, 1, 4]
        pg.keyboard.press("Control++")
        expect(pg.locator("html")).not_to_have_class(WIDE)
        pg.keyboard.press("Control+0")
        expect(pg.locator("html")).to_have_class(WIDE)
        # 設定アイコン、ヘッダートップは幅を戻しても同じ。
        expect(pg.locator("#head-reply #reply-controls")).to_be_visible()
        expect(pg.locator("#reply-controls button")).to_have_count(3)
        expect(pg.locator("#head-new #newbtn")).to_be_visible()
        expect(pg.locator("#filter")).to_be_hidden()
        expect(pg.locator("#phead #settings-open")).to_be_visible()
    for width in (1006, 900, 820, 390):
        with page(br, base, width=width, mobile=True) as pg:
            expect(view(pg, "main")).to_have_count(0)
            media, field = pg.locator("#cmedia"), pg.locator("#ctext")
            expect(media.locator(".mt").first).to_be_attached()
            expect(pg.locator("#chat #cmedia")).to_have_count(0)
            if not field.is_visible():
                pg.locator("#cto").tap()
            field.fill("入力途中")
            field.blur()
            expect(media).to_be_hidden()
            pg.locator("#mobile-images").tap()
            expect(media).to_be_visible()
            pg.locator("#mobile-images").tap()
            expect(media).to_be_hidden()
            pg.locator("#cto").tap()
            expect(field).to_be_hidden()
            pg.locator("#cto").tap()
            expect(field).to_have_value("入力途中")
            expect(media).to_be_hidden()
            expect(pg.locator("#chat > #dock")).to_be_visible()
            expect(pg.locator("#bar > #prev")).to_be_visible()
            expect(pg.locator("span#filter")).to_have_count(1)
    with page(br, base, width=820) as pg:
        view(pg, "main").hover()
        expect(pg.locator("body")).to_have_class(CLOSED)
        expect(pg.locator("#chips")).to_be_hidden()
        expect(pg.locator("button#filter")).to_have_count(1)
    print("例9 900/899px と拡大率を往復、同じ入力欄・字・選択・焦点、サイドバータブにマウスを重ねた時の動作とスマホの配置", flush=True)


def full_topic(pg, topic):
    # #topic に全文を置くのはヘッダートップで収まらない時だけ。
    where = pg.wait_for_function("""text => {
        const stamp = document.querySelector("#stamp"), row = document.querySelector("#topic");
        const inline = stamp.textContent.includes(text), below = !row.hidden && row.textContent === text;
        if (inline === below) return false;
        return below ? "下" : stamp.scrollWidth <= stamp.clientWidth + 1 && "帯";
    }""", arg=topic)
    return where.json_value()


def topic_fit(br, base, tmp):
    with page(br, base) as pg:
        for w in (1280, 1673, 900, 1280):
            pg.set_viewport_size({"width": w, "height": 800})
            for closed in (True, False, True):
                if pg.locator("body").evaluate("e => e.classList.contains('proj-closed')") != closed:
                    view(pg, "main").click()
                where = full_topic(pg, TOPIC)
                assert where == "下", (w, closed, where)
                topic = pg.locator("#topic")
                expect(topic).to_be_visible()
                assert topic.evaluate("e => e.scrollWidth <= e.clientWidth + 1 && e.scrollHeight <= e.clientHeight + 1"), (w, closed)
                expect(pg.locator("#stamp")).not_to_contain_text(TITLE)
                print("話題", w, "畳む" if closed else "開く", where, flush=True)
        pg.locator("#prev").click()
        for w in (1280, 1673):
            pg.set_viewport_size({"width": w, "height": 800})
            assert full_topic(pg, "前の返事") == "帯", w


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
                tight = h == 600 and z > 1
                rects = pg.evaluate("""() => {
                  const sel = '#ctext,#csend,#cact .q,#tstat .perm button,#tstat .lmore,#tstat .note.more';
                  return [...document.querySelectorAll(sel)].map(e => {
                    const r = e.getBoundingClientRect();
                    const hit = y => e.contains(document.elementFromPoint(r.x+r.width/2, y));
                    return [e.id || e.className, r.top, r.bottom, !!e.closest('#tstat'),
                      r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight &&
                      r.height > 0 && hit(r.top+2) && hit(r.bottom-2)];
                  });
                }""")
                print("両方開く", w, h, z, rects, flush=True)
                assert len(rects) >= 13 and all(hit for _, _, _, activity, hit in rects if not (tight and activity)), rects
                activity = pg.locator("#tstat")
                if tight:
                    assert activity.evaluate("e => e.scrollHeight > e.clientHeight")
                    for control in activity.locator(".perm button, .lmore, .note.more").all():
                        control.click(trial=True)
                        assert pg.locator("#chat").evaluate("e => e.scrollTop === 0")
                    activity.evaluate("e => e.scrollTop = 0")
                else:
                    assert activity.evaluate("e => e.scrollHeight <= e.clientHeight + 1")
                assert pg.locator("#chat").evaluate("e => e.scrollHeight <= e.clientHeight + 1")
                for sel in ("#tstat .lives", "#tstat .notes"):
                    assert pg.locator(sel).evaluate("""(e, tight) => {
                      e.scrollTop = e.scrollHeight;
                      const last = e.lastElementChild;
                      const bounds = last.getBoundingClientRect();
                      const reachesEnd = bounds.bottom <= e.getBoundingClientRect().bottom + 2;
                      const hit = tight || last.contains(document.elementFromPoint(bounds.x + bounds.width / 2, bounds.bottom - 4));
                      e.scrollTop = 0;
                      return reachesEnd && hit;
                    }""", tight), (sel, w, h, z)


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
        viewport(pg, 880)
        expect(pg.locator("#chips")).to_be_hidden()
        expect(pg.locator("#chips .on")).to_have_attribute("data-s", selected)
        expect(pg.locator(ON)).to_have_attribute("data-s", selected)
        row, chip = box(pg, "#cchips"), box(pg, ON)
        print("1280 → 880", selected, row, chip, flush=True)
        assert row[0] - 1 <= chip[0] < chip[2] <= row[2] + 1


TREE_SESSION = "#plist button.tree-session"


def folder(pg, name):
    return pg.locator(f'#plist button.prow[data-r="{name}"]')


def folder_box(pg, name):
    return folder(pg, name).locator("..")


def children(pg, name):
    return pg.locator(f'.tree-folder:has(> [data-r="{name}"]) + .tree-children')


def fold(pg, name):
    row = folder_box(pg, name)
    return row.locator("[data-fold]").first


def session(pg, num):
    return pg.locator(f'{TREE_SESSION}[data-session="{num if isinstance(num, str) else f"term_{num}"}"]')


def chip(pg, num):
    return pg.locator(f'#cchips .chip[data-s="term_{num}"]')


def compare_colors(pg, num, parts):
    # /worktrees の応答で行が入れ替わるため、両方の検索と色の取得を同じ描画で行う。
    row, dest = pg.evaluate("""([selectors, parts]) => selectors.map(selector => {
        const el = document.querySelector(selector);
        return parts.map(s => getComputedStyle(el.querySelector(s)).color);
    })""", [[f'{TREE_SESSION}[data-session="term_{num}"]', f'#cchips .chip[data-s="term_{num}"]'], parts])
    assert all(row) and row == dest, (num, parts, row, dest)


def tree_state(pg):
    pg.wait_for_function("cur?.name === shownName")
    return pg.evaluate("""() => ({
        url: location.href,
        repo: new URL(location.href).searchParams.get("repo"),
        reply: document.getElementById("reply").textContent,
        shown: cur?.session,
        to: chatTo()?.session,
        pin: chatPin() ?? null,
        pins: JSON.parse(localStorage.getItem("rmx.chat.pin") ?? "{}"),
        list: [...document.querySelectorAll("#cchips .chip")].map(e => e.dataset.s)
    })""")


def tree_content(br, base, tmp):
    with page(br, base, tree=True, width=1673, height=1006) as pg:
        # Route で startCwd を補わず、実サーバーの値を確認する。
        response = pg.request.get(base + "/history")
        assert response.ok
        moved = next(e for e in response.json() if e["session"] == "term_107")
        fallback = next(e for e in response.json() if e["session"] == "term_106")
        assert (moved["startCwd"], moved["cwd"], moved["repo"]) == (fixture["MOVED_FROM"], "/work/sample-app", "sample-app"), moved
        assert not fallback.get("startCwd") and fallback["repo"] == "sample-docs", fallback
        activate_mode(pg, *MODES[0])
        expect(pg.locator(f"{TREE_SESSION}:visible")).to_have_count(12)
        expect(pg.locator("#plist .tree-folder")).to_have_count(8)
        expect(children(pg, "sample-tools").locator('[data-session="term_107"]')).to_have_count(1)
        expect(children(pg, "sample-docs").locator('[data-session="term_106"]')).to_have_count(1)
        expect(session(pg, 106)).to_contain_text(fixture["FALLBACK_HEAD"])
        expect(session(pg, 112)).to_contain_text(TOPIC)
        expect(session(pg, 110)).to_contain_text(fixture["LONG_TOPIC"])
        full_topic(pg, TOPIC)
        expect(session(pg, 112)).to_have_class(re.compile(r"\bon\b"))
        for n, status in ((109, "ng"), (110, "perm")):
            row = session(pg, n)
            expect(row.locator(f"i.{status}")).to_have_count(1)
            expect(chip(pg, n).locator(f"i.{status}")).to_have_count(1)
            expect(row.locator("time")).to_have_text(chip(pg, n).locator("time").inner_text())
            compare_colors(pg, n, ["span", "time", "i"])
        # グループ内の並びを送信先リストと比較。位置を逆順に与えるので差が出る。
        expected = [f"term_{n}" for n in range(112, 107, -1)]
        def orders():
            return [
                locator.evaluate_all("(es, keys) => es.map(e => e.dataset.session ?? e.dataset.s).filter(s => keys.includes(s))", expected)
                for locator in (pg.locator(TREE_SESSION), pg.locator("#cchips .chip"))
            ]
        assert orders() == [expected, expected], orders()
        with pg.expect_response(lambda r: r.url == base + "/history" and r.request.headers.get("x-rmv-order") == "pane"):
            pg.locator("#porder").click()
        pg.wait_for_function("document.querySelector('#cchips .chip[data-s=\"term_108\"]')?.nextElementSibling?.dataset.s === 'term_109'")
        assert orders() == [expected[::-1], expected[::-1]], orders()
        for width, height in ((1673, 1006), (1280, 600)):
            pg.set_viewport_size({"width": width, "height": height})
            expect(pg.locator(f"{TREE_SESSION}:visible")).to_have_count(12)
            row = session(pg, 110).evaluate("""e => {
                const r = e.getBoundingClientRect(), t = e.querySelector('time').getBoundingClientRect();
                const text = [...e.querySelectorAll('*')].find(el => getComputedStyle(el).textOverflow === 'ellipsis');
                return [r.left, r.right, r.height, t.width, t.right, !!text && text.scrollWidth > text.clientWidth];
            }""")
            assert 0 <= row[0] < row[1] <= width and row[2] > 0 and row[3] > 0 and row[4] <= row[1] and row[5], row
        print("5a-2 例1 12会話・6親と2 worktree、話題・時刻・塗り・状態、並び順、開始と現在の cwd、1280×600", flush=True)
    def joined(rows):
        reply = next(e for e in rows if e["session"] == "term_112")
        reply["codex"] = True
        rows.append({**reply, "session": "codex-pane-demo", "name": "codex-pane-demo.md",
                     "titleSid": True, "codexPane": True, "status": "idle", "label": "Demo"})
    with page(br, base, tree=True, update_rows=joined, destination="codex-pane-demo") as pg:
        activate_mode(pg, *MODES[0])
        expect(session(pg, 112)).to_have_count(0)
        expect(session(pg, "codex-pane-demo")).to_have_class(re.compile(r"\bon\b"))
        expect(session(pg, "codex-pane-demo")).to_contain_text(TOPIC)


def tree_switch(br, base, tmp):
    with page(br, base, tree=True) as pg:
        activate_mode(pg, *MODES[0])
        session(pg, 111).click()
        first = tree_state(pg)
        compare_colors(pg, 111, ["span", "time"])
        assert first["repo"] is None and first["shown"] == first["to"] == first["pin"] == "term_111", first
        folder(pg, "sample-app").click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        session(pg, 112).click()
        session(pg, 102).click()
        within = tree_state(pg)
        assert within["repo"] == "sample-app" and within["shown"] == within["to"] == within["pin"] == "term_102", within
        session(pg, 107).click()
        away = tree_state(pg)
        assert away["repo"] == "sample-tools" and away["shown"] == away["to"] == away["pin"] == "term_107", away
        assert away["pins"]["sample-app"] == "term_102" and away["pins"]["sample-tools"] == "term_107", away
        expect(pg.locator("#stamp")).to_contain_text("sample-app")
        session(pg, 101).click()
        orphan = tree_state(pg)
        assert orphan["repo"] == "sample-map" and orphan["shown"] == orphan["to"] == orphan["pin"] == "term_101", orphan
        assert orphan["pins"]["sample-tools"] == "term_107", orphan
        print("5a-2 例2 絞りなし・親の範囲内・範囲外に切り替え、前の固定を保持", flush=True)


def tab_to(pg, target):
    # macOS WebKit でボタンも含めて移るのは Option + Tab。
    key = "Alt+Tab" if pg.context.browser.browser_type.name == "webkit" else "Tab"
    for _ in range(120):
        if target.evaluate("e => e === document.activeElement"):
            return
        pg.keyboard.press(key)
    expect(target).to_be_focused(timeout=500)


def start_once(pg, base, tmp, act, path):
    expect(pg.locator("#newpop")).to_be_hidden()
    target = tmp / "new"
    offset = target.stat().st_size if target.exists() else 0
    posts = []
    def watch(r):
        if r.url == base + "/new" and r.method == "POST":
            posts.append(r.post_data_json)
    pg.on("request", watch)
    before = tree_state(pg)
    try:
        with pg.expect_response(base + "/new") as response:
            act()
        assert response.value.ok, response.value.text()
        expect(pg.locator("#newpop")).to_be_hidden()
        expect(pg.locator("#cmsg")).to_have_text("")
        assert posts == [{"cwd": path, "near": before["to"]}], posts
        lines = target.read_bytes()[offset:].decode().splitlines()
        assert len(lines) == 2 and lines[0].startswith("workspace create --cwd " + path + " ") and lines[1].startswith("agent start "), lines
        assert tree_state(pg) == before
    finally:
        pg.remove_listener("request", watch)


def tree_folder_actions(br, base, tmp):
    first = None
    def change_history(rows):
        nonlocal first
        if first:
            pg.mouse.click(*first)
            for row in rows:
                if row["session"] == "term_110":
                    row["topic"] = "取り直した表示"
            first = None
    with page(br, base, tree=True, update_rows=change_history) as pg:
        activate_mode(pg, *MODES[0])
        name = folder(pg, "sample-app")
        branch = fold(pg, "sample-app")
        named(branch)
        name.click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        assert tree_state(pg)["shown"] == "term_112"
        session(pg, 111).click()
        before = tree_state(pg)
        # 2 秒ごとの取り直しが到着する時に一押しし、新しい履歴が届いてから二押しする。
        # Locator の再解決で行の差し替えを隠さないよう、同じ座標と DOM ノードを観測する。
        name.evaluate("e => { window.testFolderButton = e; }")
        rect = name.bounding_box()
        x, y = rect["x"] + rect["width"] / 2, rect["y"] + rect["height"] / 2
        first = (x, y)
        pg.wait_for_function("all.some(e => e.topic === '取り直した表示')", timeout=3500)
        assert name.evaluate("e => e === window.testFolderButton")
        pg.mouse.click(x, y)
        expect(branch).to_have_attribute("aria-expanded", "false")
        assert name.bounding_box() == rect
        expect(session(pg, 111)).to_be_hidden()
        pg.wait_for_timeout(400)
        after = tree_state(pg)
        assert after == before, (before, after)
        pg.reload()
        expect(branch).to_have_attribute("aria-expanded", "false")
        branch.click()
        expect(branch).to_have_attribute("aria-expanded", "true")
        plus = folder_box(pg, "sample-app").locator('[data-cwd="/work/sample-app"]')
        named(plus)
        name.hover()
        assert float(plus.evaluate("e => getComputedStyle(e).opacity")) > 0
        start_once(pg, base, tmp, plus.click, "/work/sample-app")
        expect(branch).to_have_attribute("aria-expanded", "true")
    with page(br, base, tree=True) as pg:
        tab_to(pg, view(pg, "main"))
        pg.keyboard.press("Enter")
        name = folder(pg, "sample-app")
        branch = fold(pg, "sample-app")
        tab_to(pg, name)
        expect(folder_box(pg, "sample-app").locator("[data-cwd]")).to_be_attached()
        pg.keyboard.press("Enter")
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        tab_to(pg, branch)
        pg.keyboard.press("Enter")
        expect(branch).to_have_attribute("aria-expanded", "false")
        plus = folder_box(pg, "sample-app").locator('[data-cwd="/work/sample-app"]')
        tab_to(pg, plus)
        assert float(plus.evaluate("e => getComputedStyle(e).opacity")) > 0
        start_once(pg, base, tmp, lambda: pg.keyboard.press("Enter"), "/work/sample-app")
        expect(branch).to_have_attribute("aria-expanded", "false")
    with page(br, base, tree=True, height=600) as pg:
        activate_mode(pg, *MODES[0])
        order = pg.locator("#porder")
        tab_to(pg, order)
        scroll = pg.locator("#plist")
        top = scroll.evaluate("e => e.scrollTop")
        assert top > 0
        pg.keyboard.press("Enter")
        expect(order).to_have_text("送信先の並びを新しい順に")
        expect(order).to_be_focused()
        assert scroll.evaluate("e => e.scrollTop") == top
    print("5a-2 例3 1回・2回、履歴取り直しで同じ行・焦点、保存、山形、マウスとキーで POST /new 各1件", flush=True)


def tree_worktrees(br, base, tmp):
    with page(br, base, tree=True) as pg:
        activate_mode(pg, *MODES[0])
        for parent, child, num in (("sample-app", "app-feature", 102), ("sample-map", "map-feature", 101)):
            expect(children(pg, parent).locator(f'button[data-r="{child}"]')).to_have_count(1)
            expect(children(pg, child).locator(f'[data-session="term_{num}"]')).to_have_count(1)
            # /worktrees の応答で行が替わるため、親子の検索と位置の取得を一度に行う。
            outer, inner = pg.evaluate("""names => names.map(name => {
                const button = document.querySelector(`#plist button.prow[data-r="${name}"]`);
                const {x, width, height} = button.getBoundingClientRect();
                return [x, width, height];
            })""", [parent, child])
            assert min(*outer[1:], *inner[1:]) > 0 and inner[0] > outer[0], (parent, child, outer, inner)
        folder(pg, "sample-app").click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        state = tree_state(pg)
        assert state["shown"] == "term_112" and state["list"] == [f"term_{n}" for n in (112, 111, 110, 109, 108, 102)], state
        chip(pg, 108).click()
        pg.keyboard.press("ArrowDown")
        expect(pg.locator(ON)).to_have_attribute("data-s", "term_102")
        pg.keyboard.press("ArrowUp")
        expect(pg.locator(ON)).to_have_attribute("data-s", "term_108")
        pg.set_viewport_size({"width": 899, "height": 800})
        expect(pg.locator(TREE_SESSION).first).to_be_attached()
        expect(chip(pg, 102)).to_have_count(1)
        expect(chip(pg, 107)).to_have_count(0)
        expect(pg.locator("button#filter")).to_contain_text("sample-app")
        pg.set_viewport_size({"width": 900, "height": 800})
        expect(chip(pg, 102)).to_have_count(1)
        expect(chip(pg, 107)).to_have_count(0)
        expect(pg.locator("button#filter")).to_contain_text("sample-app")
        folder(pg, "app-feature").click()
        expect(pg.locator("#filter")).to_contain_text("app-feature")
        state = tree_state(pg)
        assert state["list"] == ["term_102"] and state["shown"] == "term_102", state
        folder(pg, "sample-map").click()
        expect(pg.locator("#filter")).to_contain_text("sample-map")
        pg.wait_for_event("response", predicate=lambda r: r.url == base + "/history", timeout=3500)
        expect(chip(pg, 101)).to_have_count(1)
        expect(pg.locator("#filter")).to_contain_text("sample-map")
    print("5a-2 例4 親・worktree の範囲、親だけの行、送信先リストと ↑↓、幅 899/900 で保持", flush=True)


def tree_boundaries(br, base, tmp):
    with page(br, base, tree=True, unseen=True) as pg:
        activate_mode(pg, *MODES[0])
        expect(folder(pg, "empty-folder")).to_have_count(0)
        expect(folder_box(pg, "sample-docs").locator("[data-cwd]")).to_have_count(0)
        expect(session(pg, 113)).to_have_count(0)
        view(pg, "history").click()
        ended = session(pg, 113)
        expect(ended).to_be_visible()
        expect(ended).to_have_class(re.compile(r"\bdead\b"))
        view(pg, "history").click()
        expect(ended).to_have_count(0)
        branch = fold(pg, "sample-app")
        branch.click()
        expect(branch).to_have_attribute("aria-expanded", "false")
        row = folder_box(pg, "sample-app")
        for sel in ("i.dot", "i.ng", "i.perm"):
            expect(row.locator(f"{sel}:visible").first).to_be_visible()
        expect(session(pg, 109)).to_be_hidden()
        expect(session(pg, 110)).to_be_hidden()
    print("5a-2 例5 空フォルダと開始先不明、履歴の有無、畳んだ時の未読・返事待ち・許可待ち", flush=True)


def tree_retained(br, base, tmp):
    def moved(rows):
        for row in rows:
            if row["session"] == "term_107":
                row.update(repo="current-only", cwd="/work/current-only")
    with page(br, base, tree=True, update_rows=moved) as pg:
        activate_mode(pg, *MODES[0])
        expect(folder(pg, "current-only")).to_have_count(0)
        pg.set_viewport_size({"width": 899, "height": 800})
        expect(folder(pg, "current-only")).to_have_count(0)
        expect(children(pg, "sample-tools").locator('[data-session="term_107"]')).to_have_count(1)
    with page(br, base, tree=True, unseen=True) as pg:
        activate_mode(pg, *MODES[0])
        app = folder_box(pg, "sample-app")
        expect(app.locator("i.dot:visible").first).to_be_visible()
        folder(pg, "sample-app").click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        expect(folder(pg, "sample-app").locator("i.dot:visible")).to_have_count(0)
        pg.locator("#filter").click()
        expect(pg.locator("#filter")).to_be_hidden()
        for (name, mode), repo, key in zip(MODES[1:], ("通知を整理", "見出しを点検"), ("bot_worker", "agent_worker")):
            activate_mode(pg, name, mode)
            expect(children(pg, repo).locator(f'[data-session="{key}"]')).to_be_visible()
            fold(pg, repo).click()
            expect(session(pg, key)).to_be_hidden()
            fold(pg, repo).click()
            session(pg, key).click()
            expect(pg.locator("#reply")).to_contain_text("見本の会話です。")
            state = tree_state(pg)
            assert state["to"] == state["pin"] == key, state
    for width in (390, 1006):
        with page(br, base, tree=True, width=width, mobile=True) as pg:
            pg.locator("#ptoggle").click()
            if width == 390:
                pg.get_by_role("button", name="フォルダ", exact=True).tap()
            expect(pg.locator(TREE_SESSION).first).to_be_visible()
            expect(folder(pg, "sample-app")).to_have_count(1)
            expect(folder(pg, "app-feature")).to_have_count(1)
            expect(folder(pg, "sample-map")).to_have_count(1)
    with page(br, base, tree=True, width=899) as pg:
        activate_mode(pg, *MODES[0])
        expect(children(pg, "sample-app").locator('button[data-r="app-feature"]')).to_be_visible()
    print("5a-2 例6 未読と絞り解除、Bot・Agent、スマホ・Fold、899 のツリー", flush=True)


def tree_start_once(br, base, tmp):
    path = "/work/sample-app"
    with page(br, base, tree=True) as pg:
        posts = []
        pg.route("**/new", lambda r: posts.append(r))
        for _ in range(2):
            pg.keyboard.press("Control+n")
            with pg.expect_request(base + "/new"):
                pg.locator(f'#newpop [data-cwd="{path}"]').click()
        pg.wait_for_timeout(150)
        assert [r.request.post_data_json["cwd"] for r in posts] == [path, path]
        for r in posts:
            r.fulfill(json={})
        print("新規セッションの一覧から 2 回", flush=True)
    with page(br, base, tree=True) as pg:
        activate_mode(pg, *MODES[0])
        plus = folder_box(pg, "sample-app").locator("[data-cwd]")
        posts = []
        pg.route("**/new", lambda r: posts.append(r))
        plus.dblclick()
        pg.keyboard.press("Space")
        pg.keyboard.press("Enter")
        plus.focus()
        for _ in range(8):
            pg.keyboard.down("Enter")
        pg.keyboard.up("Enter")
        pg.wait_for_timeout(150)
        assert len(posts) == 1, len(posts)
        posts[0].fulfill(status=500, body="start failed")
        expect(pg.locator("#cmsg")).to_have_text("start failed")
        plus.focus()
        for _ in range(8):
            pg.keyboard.down("Enter")
        pg.keyboard.up("Enter")
        pg.wait_for_timeout(150)
        assert len(posts) == 2, len(posts)
        posts[1].fulfill(json={})
        expect(pg.locator("#cmsg")).to_be_empty()
        pg.keyboard.press("Space")
        pg.keyboard.press("Enter")
        pg.wait_for_timeout(100)
        assert len(posts) == 2 and not pg.locator("#ctext").evaluate("e => e === document.activeElement")
        with pg.expect_request(base + "/new"):
            plus.click()
        expect(pg.locator("#cmsg")).to_contain_text("起動中")
        assert len(posts) == 3
        posts[2].fulfill(json={})


def tree_aim(br, base, tmp):
    flip = False
    def reorder(rows):
        if flip:
            tools = next(e for e in rows if e["session"] == "term_107")
            rows.remove(tools)
            rows.insert(0, tools)
            next(e for e in rows if e["session"] == "term_110")["perm"] = None
    with page(br, base, tree=True, update_rows=reorder) as pg:
        activate_mode(pg, *MODES[0])
        posts = []
        def start(route):
            posts.append(route.request.post_data_json["cwd"])
            route.fulfill(json={})
        pg.route("**/new", start)
        mark = session(pg, 110).locator("i.perm")
        expect(mark).to_have_count(1)
        plus = folder_box(pg, "sample-app").locator("[data-cwd]")
        plus.hover()
        x1, y1, x2, y2 = box(pg, '#plist [data-cwd="/work/sample-app"]')
        x, y = int((x1 + x2) / 2), int((y1 + y2) / 2)
        pg.mouse.move(x, y)
        flip = True
        pg.evaluate("poll()")
        expect(mark).to_have_count(0)
        assert pg.evaluate("([x,y]) => document.elementFromPoint(x,y).dataset.cwd", [x,y]) == "/work/sample-tools"
        pg.mouse.move(x, y)
        pg.mouse.click(x, y)
        pg.wait_for_timeout(150)
        assert not posts, posts
        pg.mouse.move(x + 3, y)
        with pg.expect_response(base + "/new"):
            pg.mouse.click(x + 3, y)
        plus.focus()
        with pg.expect_response(base + "/new"):
            pg.keyboard.press("Enter")
        assert posts == ["/work/sample-tools", "/work/sample-app"], posts


def tree_later_choice(br, base, tmp):
    for key in ("ArrowDown", "ArrowUp", "ArrowLeft", "ArrowRight", "chip"):
        with page(br, base, tree=True) as pg:
            activate_mode(pg, *MODES[0])
            initial = 112 if key in ("ArrowLeft", "ArrowRight") else 111
            session(pg, initial).click()
            pg.wait_for_function("s => cur?.session === s && cur.name === shownName", arg=f"term_{initial}")
            if key == "ArrowRight":
                pg.keyboard.press("ArrowLeft")
                expect(pg.locator("#pos")).to_have_text("1 / 2")
            folder(pg, "sample-tools").click()
            if key == "chip":
                chip(pg, 103).click()
            else:
                pg.keyboard.press(key)
            pg.wait_for_timeout(400)
            after = tree_state(pg)
            expected = {"ArrowDown": 110, "chip": 103}.get(key, 112)
            assert not after["repo"] and after["shown"] == after["to"] == f"term_{expected}", (key, after)
            if initial == 112:
                expect(pg.locator("#pos")).to_have_text("1 / 2" if key == "ArrowLeft" else "2 / 2")


def tree_missing_path(br, base, tmp):
    def mixed(rows):
        for row in rows:
            if row["session"] == "term_111":
                row.pop("cwd", None)
                row.pop("startCwd", None)
            if row["session"] == "term_104":
                row["cwd"] = "/other/sample-tools"
    with page(br, base, tree=True, update_rows=mixed) as pg:
        activate_mode(pg, *MODES[0])
        expect(folder_box(pg, "app-feature").locator("[data-cwd]")).to_have_count(1)
        expect(folder_box(pg, "sample-tools").locator("[data-cwd]")).to_have_count(0)
        plus = folder_box(pg, "sample-app").locator("[data-cwd]")
        assert plus.count() == 1
        with pg.expect_request(base + "/new") as hit:
            plus.click()
        assert hit.value.post_data_json["cwd"] == "/work/sample-app"


def tree_read_scope(br, base, tmp):
    with page(br, base, tree=True, unseen=True) as pg:
        activate_mode(pg, *MODES[0])
        def dot(name):
            return folder(pg, name).locator("i.dot")
        def choose(name):
            folder(pg, name).click()
            expect(pg.locator("#filter")).to_contain_text(name)
        choose("sample-app")
        assert not dot("app-feature").count()
        expect(dot("sample-app")).to_have_count(0)
        choose("map-feature")
        expect(dot("sample-map")).to_have_count(0)
        pg.locator("#filter").click()
        pg.set_viewport_size({"width": 899, "height": 800})
        expect(folder(pg, "sample-app")).to_have_count(1)
        # term_107 は sample-tools で始まり、最後は sample-app。幅をまたいでも未読のフォルダは移らない。
        expect(dot("sample-app")).to_have_count(0)
        expect(dot("sample-tools")).to_have_count(1)
    def sibling(rows):
        for row in rows:
            if row["session"] == "term_105":
                row.update(cwd="/work/sample-map/.worktrees/map-next", repo="map-next")
    with page(br, base, tree=True, unseen=True, update_rows=sibling) as pg:
        activate_mode(pg, *MODES[0])
        choose("map-feature")
        expect(dot("map-feature")).to_have_count(0)
        expect(dot("sample-map")).to_have_count(1)
        expect(dot("map-next")).to_have_count(1)
        choose("map-next")
        expect(dot("sample-map")).to_have_count(0)
        expect(dot("map-next")).to_have_count(0)
    with page(br, base, tree=True, unseen=True) as pg:
        activate_mode(pg, *MODES[0])
        choose("app-feature")
        expect(dot("app-feature")).to_have_count(0)
        expect(dot("sample-app")).to_have_count(1)


def tree_wheel(br, base, tmp):
    for change in ("wheel", "replace", "restore"):
        changed = False
        def update(rows):
            if not changed:
                return
            if change == "replace":
                # 子の 2 行が消えると、同じ位置に sample-tools の ＋ が来る。
                rows[:] = [e for e in rows if e["session"] != "term_102"]
            else:
                # 行が減って元の scrollTop に戻せず、ブラウザが先頭に戻して scroll を出す。
                rows[:] = [e for e in rows if e["session"] in ("term_112", "term_107")]
        with page(br, base, tree=True, height=420, update_rows=update) as pg:
            activate_mode(pg, *MODES[0])
            posts = []
            def start(route):
                posts.append(route.request.post_data_json["cwd"])
                route.fulfill(json={})
            pg.route("**/new", start)
            app = "/work/sample-app"
            child = fixture["TREE_CWD"][102]
            expect(folder_box(pg, "app-feature").locator("[data-cwd]")).to_be_attached()
            x1, y1, x2, y2 = box(pg, f'#plist [data-cwd="{app}"]')
            x, y = int((x1 + x2) / 2), int((y1 + y2) / 2)
            delta = round(box(pg, f'#plist [data-cwd="{child}"]')[1] - y1)
            at = "([x,y]) => document.elementFromPoint(x,y)?.closest('button')?.dataset.cwd"
            pg.mouse.move(x, y)
            assert pg.evaluate(at, [x, y]) == app
            for top in (delta // 2, delta):
                pg.mouse.wheel(0, top - pg.locator("#plist").evaluate("e => e.scrollTop"))
                pg.wait_for_function("t => document.querySelector('#plist').scrollTop === t", arg=top)
            assert pg.evaluate(at, [x, y]) == child
            if change != "wheel":
                pg.evaluate("""() => {
                    window.scrolls = [];
                    const list = document.querySelector('#plist');
                    list.addEventListener('scroll', () => window.scrolls.push(list.scrollTop));
                }""")
                changed = True
                pg.evaluate("poll()")
                expect(folder(pg, "app-feature")).to_have_count(0)
                if change == "restore":
                    pg.wait_for_function("window.scrolls.includes(0)")
                assert pg.evaluate(at, [x, y]) == (app if change == "restore" else "/work/sample-tools")
            pg.mouse.down()
            pg.mouse.up()
            pg.wait_for_timeout(200)
            print("wheel", change, pg.evaluate(at, [x, y]), "POST", posts, flush=True)
            assert posts == ([child] if change == "wheel" else []), (change, posts)


def viewport(pg, width, height=800):
    pg.set_viewport_size({"width": width, "height": height})
    pg.wait_for_function("""w => {
        const h = document.documentElement.classList, measured = pageWidth();
        return innerWidth === w && h.contains("wide") === (measured >= 900) &&
            h.contains("narrow") === (measured < 700) && h.contains("xs") === (measured < 600);
    }""", arg=width)


def limit_permissions(num):
    def limit(rows):
        permitted = [e for e in rows if e.get("perm")]
        for row in permitted[num:]:
            row["perm"] = None
    return limit


def in_window(pg, selectors, width, height):
    rects = pg.evaluate("""sel => [...document.querySelectorAll(sel)].map(e => {
        const {left, top, right, bottom} = e.getBoundingClientRect();
        const hit = y => e.contains(document.elementFromPoint((left + right) / 2, y));
        return [e.id || e.className, left, top, right, bottom, hit(top + 2) && hit(bottom - 2)];
    })""", selectors)
    assert rects and all(0 <= l < r <= width + 0.1 and 0 <= t < b <= height + 0.1 and hit
                         for _, l, t, r, b, hit in rects), (width, height, rects)
    for (a, l, t, r, b, _), (c, x, y, u, v, _) in combinations(rects, 2):
        assert min(r, u) - max(l, x) <= 0.1 or min(b, v) - max(t, y) <= 0.1, (width, height, a, c, rects)
    assert pg.evaluate("document.documentElement.scrollWidth === innerWidth"), (width, height)
    return rects


def panel_order(pg, narrow):
    rects = position(pg, ("#chead", "#cchips", "#tstat .trow.perm >> nth=0", "#cact > .q:first-child", "#ctext", "main"))
    header, chips, permission, quick, text, reply = rects.values()
    assert header[3] <= chips[1] + 1 and chips[3] <= permission[1] + 1, rects
    assert quick[3] <= text[1] + 1 and max(permission[3], text[3]) <= reply[1] + 1, rects
    if narrow:
        assert permission[3] <= quick[1] + 1 and abs(chips[0] - text[0]) <= 1, rects
    else:
        assert max(chips[2], permission[2]) <= min(quick[0], text[0]) + 1, rects
        anchor = box(pg, "#cwhy") if pg.locator("#cwhy").is_visible() else header
        assert 0 <= chips[1] - anchor[3] <= 10, rects
        if not pg.locator("#sug:visible, #cimgs:visible").count():
            assert abs(chips[1] - quick[1]) <= 10, rects


def attach_image(pg, base):
    png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAAKklEQVR4nGMIbNlAU8Qw"
                           "asGoBaMWjFowasGoBaMWjFowasGoBaMWDBULAPjXFFskP2CJAAAAAElFTkSuQmCC")
    with pg.expect_file_chooser() as chooser:
        pg.locator("#cattach").click()
    with pg.expect_response(base + "/paste") as response:
        chooser.value.set_files({"name": "sample.png", "mimeType": "image/png", "buffer": png})
    assert response.value.ok
    expect(pg.locator("#cimgs img")).to_be_visible()
    pg.wait_for_function("document.querySelector('#cimgs img').naturalWidth === 32")


def stack_sizes(br, base, *, widths, narrow):
    # 入力・添付・稼働リストを通常の操作で開き、許可待ちと Bot通知欄を同時に残す。
    w = widths[0]
    with page(br, base, width=w, tree=True, update_rows=limit_permissions(2)) as pg:
        select_conversation(pg)
        expect(pg.locator("#tstat .trow.perm")).to_have_count(2)
        expect(pg.locator("#tstat .notes .note").first).to_be_visible()
        expect(pg.locator("#chips")).to_be_hidden()
        expect(pg.locator("#chat #cwait")).to_contain_text("返事待ち")
        header = "#prev,#pos,#next,#speak,#rate,#newbtn"
        controls = "#ctext,#csend,#cact .q,#tstat .perm button"
        for state in ("表示直後", "長い依頼", "画像", "稼働リスト"):
            if state == "長い依頼":
                pg.locator("#ctext").press_sequentially("Check the reply and preserve the draft. " * 6)
            elif state == "画像":
                attach_image(pg, base)
            elif state == "稼働リスト":
                pg.locator("#tstat .lmore").click()
                expect(pg.locator("#tstat .lives .trow").first).to_be_visible()
            for w, h in product(widths, (800, 600)):
                viewport(pg, w, h)
                panel_order(pg, narrow)
                in_window(pg, header, w, h)
                in_window(pg, controls, w, h)
                for sel in ("body", "#chat", "#tstat"):
                    assert pg.locator(sel).evaluate("e => e.scrollHeight <= e.clientHeight + 1"), (state, w, h, sel)
                if state in ("画像", "稼働リスト"):
                    imgs, text = box(pg, "#cimgs"), box(pg, "#ctext")
                    assert imgs[3] <= text[1] + 1 and abs(imgs[0] - text[0]) <= 1, (imgs, text)
                print(f"5b 入る事 {w}×{h} {state}", flush=True)
        if narrow:
            # 文字幅によって折り返しが増えても、送信ボタンを窓内に残す。
            pg.locator("#ctext").press_sequentially("More text for wrapping. " * 8)
            in_window(pg, controls, w, h)
            assert pg.locator("body").evaluate("e => e.scrollHeight <= e.clientHeight + 1")
        pg.locator("#cchips").hover()
        pg.mouse.wheel(0, 200)
        pg.wait_for_function("document.getElementById('cchips').scrollTop > 0")
        pg.locator("#tstat .lives").hover()
        pg.mouse.wheel(0, 200)
        pg.wait_for_function("document.querySelector('#tstat .lives').scrollTop > 0")
        assert pg.evaluate("document.documentElement.scrollTop === 0 && document.getElementById('chat').scrollTop === 0")


def measure_body(br, base, width):
    sessions = {"term_" + str(n) for n in (112, 111, 110, 109, 108, 107, 102)}
    with page(br, base, width=width, tree=True, sessions=sessions, notices=0, update_rows=limit_permissions(1)) as pg:
        expect(pg.locator("#cchips .chip")).to_have_count(7)
        expect(pg.locator("#tstat .trow.perm")).to_have_count(1)
        for h in (800, 600):
            viewport(pg, width, h)
            reply = box(pg, "main")
            print(f"5b 実測 {width}×{h} 本文エリア {reply[3] - reply[1]:.1f}px", flush=True)


def panel_extras(pg, base, width):
    pg.route("**/skills?**", lambda r: r.fulfill(json=[{"name": "sample", "desc": "見本の案"}]))
    pg.route(base + "/send", lambda r: r.fulfill(status=409, body="試験用の送信結果"))
    draft = pg.locator("#ctext")
    top = box(pg, "#cchips")[1]
    draft.press_sequentially("/sa")
    expect(pg.locator("#sug")).to_contain_text("sample")
    assert box(pg, "#cchips")[1] == top
    suggestion, text = box(pg, "#sug"), box(pg, "#ctext")
    assert abs(suggestion[0] - text[0]) <= 1 and suggestion[3] <= text[1] + 1, (width, suggestion, text)
    pg.keyboard.press("Tab")
    expect(draft).to_have_value("/sample ")
    expect(pg.locator("#sug")).to_be_hidden()
    pg.keyboard.press("Meta+Enter")
    expect(pg.locator("#cmsg")).to_contain_text("試験用の送信結果")
    assert box(pg, "#cchips")[1] == top
    draft_box = box(pg, "#ctext")
    notice = box(pg, "#cmsg")
    assert abs(draft_box[0] - notice[0]) <= 1, (width, draft_box, notice)
    assert min(notice[3], draft_box[3]) <= max(notice[1], draft_box[1]) + 1, (width, draft_box, notice)


def panel_reason(br, base, width):
    def unavailable(rows):
        next(row for row in rows if row["session"] == "term_111")["can"] = {"send": False}
    with page(br, base, width=width, tree=True, update_rows=unavailable) as pg:
        chip(pg, 111).click()
        expect(pg.locator("#ctext")).to_be_disabled()
        expect(pg.locator("#cwhy")).to_contain_text("送れない")
        head, why, senders, text = (box(pg, q) for q in ("#chead", "#cwhy", "#cchips", "#ctext"))
        assert head[3] <= why[1] + 1 and why[3] <= senders[1] + 1, (width, head, why, senders)
        assert why[0] <= senders[0] + 1 and why[2] >= text[2] - 1, (width, why, senders, text)


def stack_mid(br, base, tmp):
    stack_sizes(br, base, widths=(864, 820, 720, 640), narrow=False)
    measure_body(br, base, 820)
    with page(br, base, width=820, tree=True, choice_table=True) as pg:
        table = pg.locator("#reply .tbl:has(table)")
        expect(table.locator("tbody tr")).to_have_count(2)
        for w in (600, 640, 720, 820, 899):
            viewport(pg, w)
            assert table.evaluate("e => e.scrollWidth <= e.clientWidth + 1"), w
        viewport(pg, 820)
        panel_extras(pg, base, 820)
        pg.locator("#ctoggle").click()
        expect(pg.locator("#ctext")).to_be_hidden()
        expect(pg.locator("#chead")).to_be_visible()
        head, chat = box(pg, "#chead"), box(pg, "#chat")
        assert chat[3] - head[3] < 12, (head, chat)
        pg.reload()
        expect(pg.locator("#ctext")).to_be_hidden()
        pg.locator("#ctoggle").click()
        expect(pg.locator("#ctext")).to_be_visible()
    panel_reason(br, base, 820)


def stack_narrow(br, base, tmp):
    stack_sizes(br, base, widths=(400,), narrow=True)
    measure_body(br, base, 400)
    with page(br, base, width=400, tree=True) as pg:
        sizes = pg.locator("#cchips").evaluate("""e => {
            const end = e.getBoundingClientRect().bottom;
            return [e.scrollHeight > e.clientHeight, [...e.children].filter(c => c.getBoundingClientRect().bottom <= end + 1).length];
        }""")
        assert sizes == [True, 3], sizes
        pg.locator("#newbtn").click()
        expect(pg.locator("#newpop")).to_be_visible()
        new, plus = box(pg, "#newpop"), box(pg, "#newbtn")
        assert 0 <= new[0] < new[2] <= 400 and plus[3] <= new[1], (new, plus)
        pg.keyboard.press("Escape")
        expect(pg.locator("#newpop")).to_be_hidden()
        panel_extras(pg, base, 400)
    panel_reason(br, base, 400)


def overlay_sidebar(br, base, tmp):
    for w in (820, 400):
        with page(br, base, tree=True, width=w, height=600) as pg:
            main = view(pg, "main")
            saved = pg.evaluate("localStorage.getItem('rmx.projR')")
            rail = box(pg, '#phead [data-view="main"]')
            main.hover()
            expect(pg.locator("body")).to_have_class(CLOSED)
            activate_mode(pg, *MODES[0])
            assert box(pg, '#phead [data-view="main"]') == rail
            head, tree = box(pg, "#bar"), box(pg, "#plist")
            assert abs(head[3] - tree[1]) <= 2 and abs(tree[3] - 600) <= 2, (head, tree)
            assert 220 <= tree[2] - tree[0] <= 290, tree
            assert tree[2] <= rail[0] + 1, (tree, rail)
            reply = box(pg, "#reply")
            pg.mouse.click(reply[0] + 4, reply[1] + 4)
            pg.keyboard.press("Escape")
            expect(main).to_have_attribute("aria-pressed", "true")
            target = folder(pg, "sample-app")
            target.click()
            expect(pg.locator("#filter")).to_contain_text("sample-app")
            expect(main).to_have_attribute("aria-pressed", "true")
            target.dblclick()
            expect(fold(pg, "sample-app")).to_have_attribute("aria-expanded", "false")
            expect(main).to_have_attribute("aria-pressed", "true")
            target.dblclick()
            expect(fold(pg, "sample-app")).to_have_attribute("aria-expanded", "true")
            # 1 行スクロールした直後に同じフォルダから作る。
            scroll = pg.locator("#plist")
            assert scroll.evaluate("e => e.scrollHeight > e.clientHeight")
            target.hover()
            pg.mouse.wheel(0, 28)
            pg.wait_for_function("document.getElementById('plist').scrollTop > 0")
            start_once(pg, base, tmp, folder_box(pg, "sample-app").locator("[data-cwd]").click, "/work/sample-app")
            expect(main).to_have_attribute("aria-pressed", "true")
            session(pg, 111).click()
            expect(main).to_have_attribute("aria-pressed", "false")
            expect(pg.locator(ON)).to_have_attribute("data-s", "term_111")
            main.click()
            pg.locator("#pside").click()
            tree, rail = box(pg, "#plist"), box(pg, '#phead [data-view="main"]')
            assert tree[0] >= rail[2] - 1 and rail[0] < 16, (tree, rail)
            main.click()
            expect(main).to_have_attribute("aria-pressed", "false")
            expect(pg.locator("#plist")).to_be_hidden()
            assert pg.evaluate("localStorage.getItem('rmx.projR')") == saved
            tab_to(pg, main)
            pg.keyboard.press("Enter")
            expect(main).to_have_attribute("aria-pressed", "true")
            tab_to(pg, session(pg, 112))
            pg.keyboard.press("Enter")
            expect(main).to_have_attribute("aria-pressed", "false")
            expect(pg.locator(ON)).to_have_attribute("data-s", "term_112")
            viewport(pg, 1280, 600)
            expect(main).to_have_attribute("aria-pressed", "false")
            main.click()
            expect(main).to_have_attribute("aria-pressed", "true")
            assert pg.evaluate("localStorage.getItem('rmx.projR')") == "open"
            viewport(pg, 820, 600)
            expect(main).to_have_attribute("aria-pressed", "false")
            main.click()
            main.click()
            assert pg.evaluate("localStorage.getItem('rmx.projR')") == "open"
            viewport(pg, 1280, 600)
            expect(main).to_have_attribute("aria-pressed", "true")
            print(f"5b 例3 {w}px ツリー開閉・左右・選択・＋・キー・幅をまたいだ保存", flush=True)


def mobile_tree_url(br, base, tmp):
    for repo, num in (("sample-app", 102), ("sample-tools", 107)):
        expected = f"term_{num}"
        with page(br, base, tree=True) as pc:
            activate_mode(pc, *MODES[0])
            folder(pc, repo).click()
            expect(pc.locator("#filter")).to_contain_text(repo)
            session(pc, num).click()
            before = tree_state(pc)
            assert before["repo"] == repo and before["shown"] == expected, before
        for width in (390, 1006):
            with page(br, base, tree=True, mobile=True, width=width, destination=expected,
                      start=before["url"].removeprefix(base)) as pg:
                state = tree_state(pg)
                assert state["url"] == before["url"] and state["shown"] == state["to"] == expected, state
                assert state["reply"] == before["reply"] and state["reply"].strip(), state
                assert pg.evaluate("document.documentElement.classList.contains('split')") == (width == 1006)

    def active(rows):
        for row in rows:
            if row["session"] in ("term_102", "term_111"):
                row["live"] = True

    with page(br, base, tree=True, mobile=True, width=390, update_rows=active,
              start="/?repo=sample-app&s=term_102", destination="term_102") as pg:
        pg.locator("#ptoggle").tap()
        chip(pg, 102).tap()
        pg.locator('#chips .chip[data-s="term_111"]').tap()
        for reload in (False, True):
            if reload:
                pg.reload()
            expect(pg.locator('#chips .on[data-s="term_111"]')).to_be_visible()
            state = tree_state(pg)
            assert state["shown"] == "term_111" and state["pin"] == state["to"] == "term_102", state
            assert "term_102" in state["list"], state
            if pg.locator("#proj").is_visible():
                pg.locator("#ptoggle").tap()
            pg.locator("#ptoggle").tap()
            expect(chip(pg, 102)).to_be_visible()

    # term_107 の repo は sample-app、始めたフォルダは sample-tools。
    with page(br, base, tree=True, start="/?repo=sample-app") as pc:
        order = tree_state(pc)["list"]
        assert "term_107" not in order and "term_112" in order, order
    with page(br, base, tree=True, mobile=True, width=390, start="/?repo=sample-app") as pg:
        assert tree_state(pg)["list"] == order
        expect(chip(pg, 102)).to_have_count(1)  # app-feature は sample-app 配下
        pg.goto(base + "/?repo=sample-app&s=term_107")
        expect(pg.locator('#chips .on[data-s="term_107"]')).to_contain_text("返事なし")
        pg.goto(base + "/?repo=sample-tools&s=term_107")
        expect(pg.locator("#reply .num").first).to_be_visible()
        assert tree_state(pg)["shown"] == "term_107"
        pg.goto(base + "/?repo=sample-tools&s=term_102")
        expect(pg.locator('#chips .on[data-s="term_102"]')).to_contain_text("返事なし")
        expect(pg.locator("#reply .num")).to_have_count(0)
        pg.goto(base + "/?repo=sample-app&s=term_102")
        expect(pg.locator('#chips .on[data-s="term_102"]')).to_contain_text("app-feature")
        expect(pg.locator("#reply .num").first).to_be_visible()


def mobile_history(br, base, tmp):
    def archive(rows):
        for row in rows:
            if row["session"] == "term_107":
                row.update(archived=True, live=False)

    for initial, route in product(("hide", "show"), ("履歴", "☰", "外", "会話", "終了", "フォルダ", "戻る", "画像", "再読み込み", "設定")):
        with page(br, base, tree=True, mobile=True, width=390, update_rows=archive) as pg:
            history = pg.locator("#mobile-history")
            pg.evaluate("v => localStorage.setItem('rmx.proj.dead', v)", initial)
            # 再読み込みで /media の取得が中断されると WebKit が pageerror を出すため、完了を待つ。
            pg.wait_for_load_state("networkidle")
            pg.reload()
            history.tap()
            expect(history).to_have_attribute("aria-pressed", "true")
            expect(session(pg, 107)).to_be_visible()
            saved = "localStorage.getItem('rmx.proj.dead')"
            assert pg.evaluate(saved) == initial, (initial, route)
            expected = initial
            if route == "履歴":
                history.tap()
            elif route == "☰":
                pg.locator("#ptoggle").tap()
            elif route == "外":
                pg.touchscreen.tap(195, 200)
            elif route in ("会話", "終了"):
                num = 107 if route == "会話" else 113
                session(pg, num).tap()
            elif route == "フォルダ":
                folder(pg, "sample-app").tap()
            elif route == "戻る":
                pg.go_back()
            elif route == "画像":
                pg.locator("#mobile-images").tap()
            elif route == "設定":
                pg.locator("#settings-open").tap()
                pg.locator("[data-toggle=projDead]").tap()
                pg.locator("#settings-close").tap()
                expected = "hide" if initial == "show" else "show"
                history.tap()
            for reload in (False, True):
                if reload:
                    pg.wait_for_load_state("networkidle")
                    pg.reload()
                elif route == "再読み込み":
                    continue
                expect(history).to_have_attribute("aria-pressed", "false")
                if route == "画像" and not reload:
                    expect(pg.locator("#mobile-images")).to_have_attribute("aria-pressed", "true")
                    pg.locator("#mobile-images").tap()
                expect(pg.locator("body")).to_have_class(CLOSED)
                if route in ("会話", "終了"):
                    pg.wait_for_function("s => cur?.session === s", arg=f"term_{num}")
                    expect(pg.locator("#reply")).to_contain_text("送信先と下書き")
                assert pg.evaluate(saved) == expected, (initial, route, reload)
                pg.locator("#ptoggle").tap()
                expect(session(pg, 107)).to_have_count(int(expected == "show"))
                pg.locator("#ptoggle").tap()


def mobile_history_setting(br, base, tmp):
    """終了した会話 (term_113) の設定は、スマホで履歴を開いていても保存値を見せ、1 回押すと逆の値を保存する。"""
    for width, initial, in_history in product((390, 820), ("hide", "show"), (True, False)):
        with page(br, base, tree=True, mobile=True, width=width) as pg:
            case = (width, initial, in_history)
            history, ended = pg.locator("#mobile-history"), session(pg, 113)
            switch = pg.locator("[data-toggle=projDead]")

            def state(value):
                expect(switch).to_have_attribute("aria-checked", str(value == "show").lower())
                assert pg.evaluate("localStorage.getItem('rmx.proj.dead')") == value, case

            pg.evaluate("v => localStorage.setItem('rmx.proj.dead', v)", initial)
            pg.wait_for_load_state("networkidle")
            pg.reload()
            (history if in_history else pg.locator("#ptoggle")).tap()
            expect(ended).to_have_count(int(in_history or initial == "show"))
            pg.locator("#settings-open").tap()
            state(initial)
            flipped = "hide" if initial == "show" else "show"
            for value in (flipped, initial, flipped):
                switch.tap()
                state(value)
                # 履歴は保存値によらず終了した会話を見せ、履歴の外の一覧は設定にすぐ従う。
                expect(ended).to_have_count(int(in_history or value == "show"))
            pg.locator("#settings-close").tap()
            if in_history:
                expect(history).to_have_attribute("aria-pressed", "true")
                expect(ended).to_be_visible()
                history.tap()
                pg.locator("#ptoggle").tap()
            expect(ended).to_have_count(int(flipped == "show"))
            pg.locator("#settings-open").tap()
            state(flipped)
            print("設定", *case, "→", flipped, flush=True)


def mobile_review(br, base, tmp):
    controls = ("#mobile-images", "#mobile-history", "#dpen", "#chead", "#ptoggle")
    compared = controls + ("#ctoggle", "#cto")

    def current(pg):
        return pg.evaluate("() => [cur?.session, chatTo()?.session]")

    def dock_position(pg):
        pg.locator("#cto").element_handle().wait_for_element_state("stable", timeout=2000)
        return position(pg, compared)

    def verify_dock(pg, before):
        assert pg.evaluate("""ids => {
          const dock = document.querySelector('#chat > #dock');
          return dock === window.testDock && ids.every((sel, i) => {
            const node = document.querySelector(sel);
            return node?.parentElement === dock && node === window.testControls[i] &&
              document.querySelectorAll(sel).length === 1;
          });
        }""", controls)
        after = dock_position(pg)
        assert all(abs(a - b) <= 1 for sel in compared for a, b in zip(before[sel], after[sel])), (before, after)
        assert all(after[a][2] <= after[b][0] + .5 for a, b in zip(controls, controls[1:])), after
        gaps = [after[b][0] - after[a][2] for a, b in zip(controls, controls[1:])]
        if not split:
            # スマホ下部バーは鉛筆の右だけを広げ、パネル展開トグルを画面の中央に保つ。
            left, _, right, _ = after["#ctoggle"]
            assert abs((left + right) / 2 - width / 2) <= 1, after
            assert gaps[2] >= gaps[0] - 1, gaps
            gaps.pop(2)
        assert max(gaps) - min(gaps) <= 1, gaps
        assert max(after[sel][3] for sel in controls) - min(after[sel][3] for sel in controls) <= 1, after
        assert pg.evaluate("""() => {
          const index = document.getElementById('pos');
          return index.parentElement.id === 'bar' && index.previousElementSibling.id === 'prev' &&
            index.nextElementSibling.id === 'next';
        }""")
        prev, index, next_ = (box(pg, sel) for sel in ("#prev", "#pos", "#next"))
        assert prev[2] <= index[0] + 1 and index[2] <= next_[0] + 1, (prev, index, next_)
        assert pg.evaluate("""ids => ids.every(sel => {
          const el = document.querySelector(sel), r = el.getBoundingClientRect();
          return el.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2));
        })""", [s for s in controls if s != "#chead"] + ["#ctoggle", "#cto"])

    def plus_above_menu(pg):
        plus, menu = box(pg, "#newbtn"), box(pg, "#ptoggle")
        assert plus[3] <= menu[1] and abs(plus[0] + plus[2] - menu[0] - menu[2]) <= 2, (plus, menu)

    def add_history(rows):
        for row in rows:
            # 時刻が分をまたぐと同名を区別する末尾が消える。比較する送り先は両方とも固定の名前にする。
            if row["session"] == "term_111":
                row.update(label="Sample 一覧画面")
            if row["session"] == "term_113":
                row.update(archived=True, live=False)

    sent_log = tmp / "terminal"
    def sends():
        return sent_log.stat().st_size if sent_log.exists() else 0

    for width, height in ((360, 800), (390, 844), (430, 932), (720, 900), (820, 900)):
        initial_sends = sends()
        with page(br, base, width=width, height=height, mobile=True, tree=True, notices=0,
                  side_allowed=width != 430, update_rows=add_history) as pg:
            split = width >= 720
            pg.evaluate("""ids => {
              window.testDock = document.querySelector('#chat > #dock');
              window.testControls = ids.map(sel => document.querySelector(sel));
            }""", controls)
            initially = dock_position(pg)
            verify_dock(pg, initially)
            expect(pg.locator("#newbtn")).to_be_hidden()
            pencil = pg.locator("#dpen")
            field = pg.locator("#ctext")
            if split:
                expect(field).to_be_visible()
                before = position(pg, ("#cform", "#ctext", "#cbar", "#cact > .q:first-child"))
                pg.locator("#ptoggle").tap()
                expect(pg.locator("#newbtn")).to_be_visible()
                plus_above_menu(pg)
                verify_dock(pg, initially)
                assert position(pg, before) == before
                first = box(pg, '#proj .ptabs [data-m=""]')
                plus = box(pg, "#newbtn")
                quick = before["#cact > .q:first-child"]
                assert abs(first[1] - plus[1]) < 1 and abs(first[3] - plus[3]) < 1
                assert abs(first[0] - quick[0]) < 1 and abs(first[0] - initially["#mobile-images"][0]) < 1
                assert abs(plus[2] - before["#ctext"][2]) < 1
                gaps = (quick[1] - first[3], before["#ctext"][1] - quick[3], initially["#ptoggle"][1] - before["#cbar"][3])
                assert all(abs(gap - 6) < 1 for gap in gaps), gaps
                pg.locator("#ptoggle").tap()
                pg.locator("#ctoggle").tap()
                expect(field).to_be_hidden()
                expect(pg.locator("#cchips")).to_be_visible()
                pg.locator("#ptoggle").tap()
                assert box(pg, "#proj")[3] > height / 2
                plus_above_menu(pg)
                pg.locator("#ctoggle").tap()
                expect(field).to_be_visible()
            else:
                expect(pg.locator("#chat #chips")).to_be_visible()
                assert box(pg, "#chips")[3] <= initially["#ptoggle"][1], initially
                pg.locator("#cto").tap()
                expect(field).to_be_visible()
                expect(pg.locator("#chips")).to_be_hidden()
            verify_dock(pg, initially)
            expect(field).to_have_attribute("placeholder", "メッセージを入力")
            expect(pg.locator("#cbar #chead")).to_have_count(0)
            field.fill("入力中の確認")
            field.blur()
            if not split:
                pg.locator("#ctoggle").tap()
                expect(field).to_be_hidden()

            pg.locator("#reply .num").first.tap()
            memo = pg.locator(".pin textarea:visible").first
            expect(memo).to_be_visible()
            memo.fill("この行について確認します")
            memo.blur()
            expect(pencil.locator("b")).to_have_text("1")
            verify_dock(pg, initially)
            if not split:
                side, clip, text = (box(pg, s) for s in ("#reply .pin .ps", "#reply .pin .pa", "#reply .pin textarea"))
                assert text[2] <= side[0] and side[2] <= clip[0] and max(abs(text[3] - side[3]), abs(side[3] - clip[3])) <= 1, (side, clip, text)
                assert side[2] - side[0] >= 44 and clip[2] - clip[0] >= 44, (side, clip)
            if not pg.locator("#free").is_visible():
                pencil.tap()
            expect(pg.locator("#tray .pin")).to_be_visible()
            expect(pg.locator("#tray .ps")).to_be_visible()
            if width == 430:
                expect(pg.locator("#tray .ps")).to_be_disabled()
            else:
                expect(pg.locator("#tray .ps")).to_be_enabled()
            expect(pg.locator("#tray .pa")).to_be_visible()
            expect(pg.locator("#tray .row #fattach")).to_be_visible()
            verify_dock(pg, initially)
            expect(pg.locator("#chips")).to_be_hidden()
            free = pg.locator("#free")
            expect(free).to_have_value("入力中の確認")
            # スマホと Fold の全体メモ欄。添付と送信までが一続きの枠で、写真は枠の上に出る。
            assert free.evaluate("""el => {
              const row = document.querySelector("#tray .row");
              const top = getComputedStyle(el), bottom = getComputedStyle(row, "::before");
              const a = el.getBoundingClientRect(), b = row.getBoundingClientRect();
              return top.borderBottomWidth === "0px" && bottom.borderTopWidth === "0px"
                && bottom.content !== "none" && bottom.backgroundColor === top.backgroundColor
                && a.left === b.left && a.right === b.right && Math.abs(a.bottom - b.top - parseFloat(bottom.top)) < 1
                && Number(getComputedStyle(document.querySelector("#fimgs")).order) < Number(top.order);
            }""")
            left, _, right, _ = box(pg, "#free")
            assert abs(box(pg, "#fattach")[0] - left - 8) < 1 and abs(box(pg, "#send")[2] - right) < 1
            free.fill("全体の下書き")
            free.blur()

            gallery = pg.locator("#mobile-images")
            gallery.tap()
            expect(pg.locator("#proj #cmedia")).to_be_visible()
            expect(pg.locator("#newbtn")).to_be_hidden()
            verify_dock(pg, initially)
            gallery.tap()
            expect(pg.locator("#proj #cmedia")).to_be_hidden()
            expect(pg.locator("#free")).to_have_value("全体の下書き")

            history = pg.locator("#mobile-history")
            expect(history).to_be_enabled()
            history.tap()
            expect(history).to_have_attribute("aria-pressed", "true")
            expect(pg.locator("#proj .tree-session.dead").first).to_be_visible()
            expect(pg.locator("#newbtn")).to_be_hidden()
            verify_dock(pg, initially)
            history.tap()
            expect(pg.locator("#proj .tree-session.dead").first).to_be_hidden()
            expect(memo).to_have_value("この行について確認します")

            pg.locator("#cto").tap()
            expect(field).to_be_visible()
            expect(field).to_have_value("全体の下書き")
            expect(pg.locator("#free")).to_be_hidden()
            verify_dock(pg, initially)
            pencil.tap()
            expect(memo).to_have_value("この行について確認します")
            expect(pg.locator("#free")).to_have_value("全体の下書き")
            verify_dock(pg, initially)

            pg.locator("#ptoggle").tap()
            expect(pg.locator("#newbtn")).to_be_visible()
            plus_above_menu(pg)
            if split:
                # 送信先リストを開いたまま、キーボードで表示領域が狭くなっても送信できる。
                for h in (440, height):
                    pg.set_viewport_size({"width": width, "height": h})
                    pg.wait_for_function("h => Math.abs(document.querySelector('#chat').getBoundingClientRect().bottom - h) < 1", arg=h)
                    assert box(pg, "#send")[3] <= box(pg, "#dock")[1]
                expect(free).to_have_value("全体の下書き")
                plus = box(pg, "#newbtn")
                tabs = [box(pg, f'#proj .ptabs [data-m="{m}"]') for m in ("", "bots", "agents")]
                assert all(abs(tab[1] - plus[1]) <= 1 for tab in tabs), (tabs, plus)
                assert all(0 <= b[0] - a[2] <= 6 for a, b in zip(tabs, tabs[1:] + [plus])), tabs
            verify_dock(pg, initially)
            if not split:
                pg.get_by_role("button", name="送信先リスト", exact=True).tap()
                expect(pg.locator("#proj #cchips")).to_be_visible()
            prior = current(pg)
            for mode in ("bots", "agents"):
                pg.locator(f'#proj .ptabs [data-m="{mode}"]').tap()
                assert current(pg) == prior
                expect(pg.locator("#member-list")).to_be_visible()
                expect(pg.locator("#proj .mobile-list" if split else "#proj #cchips")).to_be_hidden()
            if split:
                pg.locator('#proj .ptabs [data-m=""]').tap()
                expect(pg.locator("#member-list")).to_be_hidden()
            else:
                pg.get_by_role("button", name="フォルダ", exact=True).tap()
                expect(pg.locator("#proj .ptabs > [data-m]").first).to_be_hidden()
            expect(pg.locator("#proj .tree-session").first).to_be_visible()
            pg.locator('#proj .tree-session[data-session="term_111"]').tap()
            pg.wait_for_function("() => cur?.session === 'term_111' && chatTo()?.session === 'term_111'")
            expect(pencil.locator("b")).to_have_text("0")
            expect(pg.locator("#newbtn")).to_be_hidden()
            verify_dock(pg, initially)
            if not field.is_visible():
                pg.locator("#cto").tap()
            expect(field).to_have_value("")
            pg.locator("#ptoggle").tap()
            if not split:
                pg.get_by_role("button", name="フォルダ", exact=True).tap()
            pg.locator('#proj .tree-session[data-session="term_112"]').tap()
            pg.wait_for_function("() => cur?.session === 'term_112' && chatTo()?.session === 'term_112'")
            if not field.is_visible():
                pg.locator("#cto").tap()
            expect(field).to_have_value("全体の下書き")
            expect(pencil.locator("b")).to_have_text("1")
            verify_dock(pg, initially)
            assert sends() == initial_sends, "スマホ下部バーの検査から送信が発生"
            print(f"スマホ/Fold {width}px: 下段の実ノードと位置、開閉、行メモと下書き", flush=True)


def retained_width(br, base, tmp):
    for repo, num in (("sample-app", 102), ("sample-tools", 107)):
        with page(br, base, tree=True) as pg:
            activate_mode(pg, *MODES[0])
            folder(pg, repo).click()
            expect(pg.locator("#filter")).to_contain_text(repo)
            session(pg, num).click()
            expected = f"term_{num}"
            before = tree_state(pg)
            assert before["repo"] == repo and before["shown"] == before["to"] == before["pin"] == expected, before
            assert before["reply"].strip(), before
            for w in (820, 400, 1280):
                viewport(pg, w)
                expect(pg.locator("#reply .num").first).to_be_visible()
                assert tree_state(pg) == before, (repo, w, before, tree_state(pg))
                for _ in range(2):
                    pg.wait_for_event("response", predicate=lambda r: r.url == base + "/history", timeout=3500)
                assert tree_state(pg) == before, (repo, w, before, tree_state(pg))
            viewport(pg, 820)
            pg.goto(before["url"])
            expect(pg.locator("#reply .num").first).to_be_visible()
            expect(pg.locator(ON)).to_have_attribute("data-s", expected)
            assert tree_state(pg) == before, (repo, before, tree_state(pg))
            print(f"5b 例4 {repo} {expected} 1280→820→400→1280、各幅で履歴2回、820で直接表示", flush=True)

    with page(br, base, tree=True, width=820) as pg:
        activate_mode(pg, *MODES[0])
        folder(pg, "sample-app").click()
        expect(pg.locator("#filter")).to_contain_text("sample-app")
        session(pg, 102).click()
        editor = pg.locator("#ctext")
        editor.press_sequentially("Keep the draft")
        editor.press("Shift+ArrowLeft")
        editor.press("Shift+ArrowLeft")
        selection = editor.evaluate("e => [e.selectionStart, e.selectionEnd]")
        assert selection == [12, 14], selection
        before = tree_state(pg)
        for w in (599, 600, 699, 700, 899, 900, 899, 700, 699, 600, 599):
            viewport(pg, w)
            expect(editor).to_be_focused()
            expect(editor).to_have_value("Keep the draft")
            assert editor.evaluate("e => [e.selectionStart, e.selectionEnd]") == selection
            assert tree_state(pg) == before, (w, before, tree_state(pg))
        for w in (600, 700, 900):
            viewport(pg, w)
            pg.keyboard.press("Control++")
            assert pg.evaluate("pageWidth()") < w
            expect(editor).to_be_focused()
            expect(editor).to_have_value("Keep the draft")
            assert editor.evaluate("e => [e.selectionStart, e.selectionEnd]") == selection
            assert tree_state(pg) == before, (w, before, tree_state(pg))
            pg.keyboard.press("Control+0")
            assert pg.evaluate("pageWidth()") == w
            assert editor.evaluate("e => [e.selectionStart, e.selectionEnd]") == selection
            assert tree_state(pg) == before, (w, before, tree_state(pg))
        print("5b 境 599/600・699/700・899/900 と Ctrl + の往復で下書き・選択・焦点・絞り・返事・送り先・固定を保持", flush=True)


def pin_placement(pg):
    items = pg.locator("#tray .pin, #margin .pin, #reply .pin")
    tray = box(pg, "#tray")
    rects = [e.bounding_box() for e in items.all()]
    assert tray[0] < tray[2] and tray[1] < tray[3] <= pg.viewport_size["height"] + 1
    assert all(rect and tray[0] <= rect["x"] <= rect["x"] + rect["width"] <= tray[2] + 1 and
               tray[1] <= rect["y"] <= rect["y"] + rect["height"] <= tray[3] + 1 for rect in rects), (tray, rects)
    assert all(a["y"] + a["height"] <= b["y"] + 1 for a, b in zip(rects, rects[1:])), rects
    order = items.evaluate_all("""es => es.map(e => [e.parentElement.id, e.dataset.k, [...e.parentElement.children].indexOf(e)])""")
    return order, pg.locator("#tray").evaluate("e => [e.parentElement.tagName, e.previousElementSibling.id]")


def retained_controls(br, base, tmp, compare_base=None):
    for w in (820, 400):
        with page(br, base, tree=True, width=w) as pg:
            select_conversation(pg)
            arrows(pg)
            pg.keyboard.press("ArrowLeft")
            expect(pg.locator("#pos")).to_have_text("1 / 2")
            pg.keyboard.press("ArrowRight")
            expect(pg.locator("#pos")).to_have_text("2 / 2")
            expect(pg.locator(GALLERY)).to_have_count(3)
            pg.keyboard.press("g")
            zoom_source(pg, "latest")
            pg.keyboard.press("Escape")
            expect(pg.locator("#mmzoom")).to_be_hidden()
            speak = []
            pg.route(base + "/speak", lambda route: speak.append(route))
            with pg.expect_request(base + "/speak") as request:
                pg.keyboard.press("r")
            assert request.value.post_data_json["text"]
            pg.keyboard.press("r")
            expect(pg.locator("#speak")).to_have_text("🔊")
            for route in speak:
                route.abort()
            with pg.expect_response(base + "/send") as response:
                pg.keyboard.press("1")
            assert response.value.ok and response.value.request.post_data_json["text"] == "A"
            expect(pg.locator("#csend")).to_be_enabled()
            chip(pg, 110).click()
            with pg.expect_request(base + "/approve") as request:
                pg.keyboard.press("y")
            assert request.value.post_data_json == {"session": "term_110", "id": "p110"}
            select_conversation(pg)
            text = pg.locator("#ctext")
            text.press_sequentially("Check focus after send.")
            with pg.expect_response(base + "/send") as response:
                pg.keyboard.press("Meta+Enter")
            assert response.value.ok
            expect(text).to_have_value("")
            expect(text).to_be_focused()
            arrows(pg)
        with ExitStack() as stack:
            # main の縦積みでまとめ送信枠を開いた後も、2 段目をクリックできる高さにする。
            pg = stack.enter_context(page(br, base, tree=True, width=w, height=1006))
            baseline = stack.enter_context(page(br, compare_base, tree=True, width=w, height=1006)) if compare_base else None
            for p in (pg, baseline):
                if p:
                    select_conversation(p)
            for n in (1, 2):
                pg.locator(f'#reply [data-anchor="{n}"] .num').click()
                expect(pg.locator("#tray .pin")).to_have_count(n)
                if baseline:
                    baseline.locator(f'#reply [data-anchor="{n}"] .num').click()
                    expect(baseline.locator("#tray .pin")).to_have_count(n)
                    assert pin_placement(pg) == pin_placement(baseline), (w, n, pin_placement(pg), pin_placement(baseline))
                print(f"5b 例5 {w}px 行メモ {n} 件とまとめ送信枠の親と順番 {pin_placement(pg)}", flush=True)
            pg.locator(".pin textarea").last.fill("Check red pen send.")
            with pg.expect_response(base + "/send") as response:
                pg.keyboard.press("Meta+Enter")
            assert response.value.ok
            expect(pg.locator("#tray")).to_be_hidden()
            assert not pg.evaluate("document.activeElement.matches('input, textarea, [contenteditable]')")
            arrows(pg)
        print(f"5b 例5 {w}px ↑↓・←→・y・数字キー・r・G、両方の送信後の焦点", flush=True)


def switch_position(br, base, tmp):
    for width in (1280, 864, 400):
        with page(br, base, tree=True, width=width, height=900) as pg:
            for _ in range(2):
                closed = position(pg, ("#pside", "#settings-open"))
                activate_mode(pg, *MODES[0])
                opened = position(pg, ("#pside", "#settings-open"))
                assert closed == opened and abs(closed["#settings-open"][3] - 892) <= 1, (width, closed, opened)
                assert abs(closed["#settings-open"][1] - closed["#pside"][3] - 7) <= 1, closed
                pg.locator("#pside").click()
                view(pg, "main").click()
                expect(pg.locator("body")).to_have_class(CLOSED)
            print("⇆", width, closed, opened, flush=True)


def three_rows(br, base, tmp):
    with page(br, base, width=864, notices=8, tree=True) as pg:
        select_conversation(pg)
        expect(pg.locator("#tstat .trow.perm")).to_have_count(3)
        for w in (864, 600, 640, 899):
            viewport(pg, w)
            before = box(pg, "#ctext")
            for state in ("許可待ち", "知らせ", "畳む"):
                if state != "許可待ち":
                    pg.locator("#tstat .note.more").click()
                chips = box(pg, "#cchips")
                assert chips[3] - chips[1] >= 76 and box(pg, "#ctext") == before, (w, state, chips, before)
                assert pg.locator("#cchips").evaluate("""e => [...e.children].filter(c => {
                    const r = c.getBoundingClientRect(), b = e.getBoundingClientRect();
                    return r.top >= b.top - 1 && r.bottom <= b.bottom + 1;
                }).length >= 3"""), chips
                print("3 行", w, state, chips, before, flush=True)


def list_top(br, base, tmp):
    for w in (864, 640):
        with page(br, base, tree=True, width=w, update_rows=limit_permissions(2)) as pg:
            select_conversation(pg)
            top = box(pg, "#cchips")[1]
            attach_image(pg, base)
            assert box(pg, "#cchips")[1] == top, (w, top, box(pg, "#cchips"))
            pg.locator("#cimgs button").click()
            expect(pg.locator("#cimgs")).to_be_hidden()
            panel_extras(pg, base, w)
            assert box(pg, "#cchips")[1] == top
            print("送信先リスト上端", w, top, flush=True)


def send_status(br, base, tmp):
    def outside(rows):
        for row in rows:
            row["terminal"] = None

    with page(br, base, tree=True, update_rows=outside) as pg:
        expect(pg.locator("#send")).to_have_attribute("title", "この返事は Orca / herdr の外で出たので送れません。")
        expect(pg.locator("#copy")).to_be_hidden()

    def codex(rows):
        limit_permissions(2)(rows)
        next(row for row in rows if row["session"] == "term_112")["codex"] = True
    for w in (864, 640, 400):
        with page(br, base, width=w, tree=True, update_rows=codex) as pg:
            select_conversation(pg)
            expect(pg.locator("#ctext")).to_have_attribute("placeholder", re.compile(r"^メッセージを入力 \("))
            msg = pg.locator("#cmsg")
            controls = "#ctext,#csend,#cact .q"

            def bounds():
                return pg.locator(controls).evaluate_all("els => els.map(e => e.getBoundingClientRect().toJSON())")

            for accepted in (True, False):
                pg.route(base + "/send", lambda r: r.fulfill(json={"ok": True}) if accepted
                         else r.fulfill(status=409, body="試験用の拒否"), times=1)
                pg.locator("#ctext").fill("見本")
                before = bounds()
                pg.keyboard.press("Meta+Enter")
                expect(msg).to_contain_text("キューに登録" if accepted else "試験用の拒否")
                assert bounds() == before, (w, accepted, before[0], bounds()[0])
                assert box(pg, "#cmsg")[1] >= box(pg, "#csend")[3]
                chip(pg, 111).click()
                expect(msg).to_be_hidden()
                assert bounds() == before, (w, accepted, "消えた後")
                select_conversation(pg)
                print("送信結果", w, accepted, "位置の差 0", flush=True)


def zoom_half_more(pg):
    for _ in range(12):
        if pg.evaluate("parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--z')) === 1.5"):
            return
        pg.keyboard.press("Control++")
    raise AssertionError("拡大率 1.5")


def crowded_panel(br, base, tmp):
    controls = "#ctext,#csend,#cact .q,#tstat .perm button"
    with page(br, base, tree=True, width=400, notices=8, update_rows=limit_permissions(2)) as pg:
        select_conversation(pg)
        pg.locator("#ctext").press_sequentially("長い依頼の文をここに書いて折り返しを見る。" * 12)
        attach_image(pg, base)
        pg.locator("#tstat .note.more").click()
        pg.locator("#tstat .lmore").click()
        expect(pg.locator("#tstat .notes [data-note]")).to_have_count(8)
        expect(pg.locator("#tstat .lives .trow").first).to_be_visible()
        for w, h in ((400, 600), (400, 700), (400, 800), (600, 900)):
            if w == 600:
                zoom_half_more(pg)
            viewport(pg, w, h)
            expect(pg.locator("#tstat .trow.perm")).to_have_count(2)
            print("全て展開", w, h, position(pg, ("#csend", "#ctext", "#cchips", ".notes", ".lives")), flush=True)
            in_window(pg, controls, w, h)
            assert pg.locator("#chat").evaluate("e => e.scrollHeight <= e.clientHeight + 1")
        pg.locator("#ctoggle").click()
        expect(pg.locator("#tstat .lmore")).to_be_hidden()
        expect(pg.locator("#ctext")).to_be_hidden()
        pg.locator("#ctoggle").click()
        pg.locator("#tstat .lmore").click()
        pg.locator("#tstat .note.more").click()
        expect(pg.locator("#tstat .lives.fold")).to_be_visible()
        expect(pg.locator("#tstat .notes [data-note]")).to_have_count(0)
    with page(br, base, tree=True, width=600, height=600, notices=8) as pg:
        select_conversation(pg)
        zoom_half_more(pg)
        expect(pg.locator("#tstat .trow.perm")).to_have_count(3)
        print("高さ 400 相当", position(pg, ("#csend", "#cchips")), flush=True)
        in_window(pg, controls, 600, 600)
        with pg.expect_request(base + "/approve") as request:
            pg.locator("#tstat button[data-approve]").first.click()
        assert request.value.post_data_json["id"]


def quick_help(br, base, tmp):
    with page(br, base, width=864, tree=True) as pg:
        for length in (60, 140):
            value = "見" * length
            pg.route(base + "/keys", lambda r: r.fulfill(json={"1": value, "8": value}), times=1)
            pg.reload()
            expect(pg.locator('#cact .q[data-k="8"]')).to_have_attribute("data-t", value)
            expect(pg.locator("#tstat .trow.perm")).to_have_count(3)
            select_conversation(pg)
            for w in (864, 640, 600, 400):
                viewport(pg, w, 600)
                for key in (1, 8):
                    button = pg.locator(f'#cact .q[data-k="{key}"]')
                    button.hover()
                    # 疑似要素の座標は包含ブロックと使用値から求める。
                    rect = pg.wait_for_function("""key => {
                      const e = document.querySelector('#cact .q[data-k="' + key + '"]');
                      const s = getComputedStyle(e, '::after'), r = e.closest('#cform').getBoundingClientRect();
                      if (s.content === 'none') return false;
                      const c = document.querySelector('#chat').getBoundingClientRect();
                      const x = r.left + parseFloat(s.left), y = r.top + parseFloat(s.top);
                      const extra = prop => s.boxSizing === 'border-box' ? 0 : parseFloat(s[prop]);
                      const dx = 2 * (extra('paddingLeft') + extra('borderLeftWidth'));
                      const dy = 2 * (extra('paddingTop') + extra('borderTopWidth'));
                      return [x, y, x + parseFloat(s.width) + dx, y + parseFloat(s.height) + dy, c.left, c.top,
                              c.right, c.bottom, s.content];
                    }""", arg=key).json_value()
                    x, y, right, bottom, l, t, r, b, content = rect
                    assert "".join(re.findall(r'"([^"]*)"', content)) == f"{key}　{value}", rect
                    assert max(0, l) <= x < right <= min(w, r) and max(0, t) <= y < bottom <= min(600, b), (w, key, length, rect)
                print("説明", w, length, rect[:4], flush=True)


def device_settings(br, base, tmp):
    def pref(pg, key):
        return pg.evaluate("key => localStorage.getItem('rmx.' + key)", key)

    with page(br, base, tree=True) as pg:
        posts = []
        pg.on("request", lambda r: posts.append(r.url) if r.method == "POST" and r.url.endswith(("/keys", "/send")) else None)
        pg.keyboard.press("Meta+Comma")
        expect(pg.locator("#device-settings")).to_be_visible()
        pg.locator("#settings-rate").select_option("1.5")
        pg.locator("[data-side=left]").click()
        for key in ("projR", "chatOpen", "chatLives", "projDead"):
            pg.locator(f"[data-toggle={key}]").click()
        pg.locator('#key-open').click()
        draft = pg.locator('#key-settings [name=text]')
        draft.fill("書きかけ")
        pg.locator("#device-open").click()
        pg.locator("#key-open").click()
        expect(draft).to_have_value("書きかけ")
        pg.keyboard.press("Escape")
        expect(pg.locator("#settings")).to_be_hidden()
        assert not posts, posts
        pg.reload()
        expect(pg.locator("#rate")).to_have_value("1.5")
        expect(pg.locator("html")).to_have_class(re.compile(r"\bproj-left\b"))
        expect(pg.locator("body")).not_to_have_class(CLOSED)
        expect(pg.locator("body")).to_have_class(re.compile(r"\bchat-closed\b"))
        assert pref(pg, "chat.lives") == "1" and pref(pg, "proj.dead") == "show"
        pg.locator("#settings-open").click()
        pg.locator('#key-open').click()
        expect(draft).not_to_have_value("書きかけ")

    for width in (390, 555, 820):
        with page(br, base, width=width, height=844, mobile=True, tree=True) as pg:
            def show_settings():
                pg.locator("#ptoggle").tap()
                pg.locator("#settings-open").tap()
                expect(pg.locator("#settings")).to_be_visible()

            show_settings()
            expect(pg.locator("#key-open")).to_have_count(0)
            height = pg.locator('[data-layout=menuHeight]')
            if width < 720:
                left, top, right, bottom = box(pg, "#settings")
                assert abs(left + right - width) < 1 and abs(right - left - 390) < 1 and bottom == 844
                heights = []
                for size in ("low", "normal", "high"):
                    height.locator(f"[data-size={size}]").tap()
                    pg.locator("#settings-close").tap()
                    heights.append(box(pg, "#proj")[1])
                    pg.locator("#settings-open").tap()
                assert heights[0] > heights[1] > heights[2], heights
            else:
                expect(height).to_be_hidden()
                pg.locator("#settings-close").tap()
                for _ in range(2):
                    pg.locator("#porder").tap()
                    expect(pg.locator("#porder")).to_have_count(1)
                    expect(pg.locator("#settings-row #settings-open")).to_have_count(1)
                pg.locator("#settings-open").tap()
            pg.locator('[data-layout=listSpacing] [data-size=high]').tap()
            pg.locator('[data-scale=replyFont] [data-step="1"]').tap()
            pg.locator("#settings-close").tap()
            pg.reload()
            show_settings()
            assert pref(pg, "listSpacing") == "high"
            assert pref(pg, "menuHeight") == ("high" if width < 720 else None)
            expect(pg.locator('[data-scale=replyFont] [data-step="0"]')).to_have_text("110%")
            expect(pg.locator('#cchips')).to_have_css("row-gap", "13px")
            if width == 820:
                pg.set_viewport_size({"width": 390, "height": 844})
                expect(height).to_be_visible()
                pg.locator("#settings-close").tap()
                expect(pg.locator("#switch-view #settings-open")).to_have_count(1)



def side_choices(br, base, tmp):
    ts = "2026-12-17T07:30:00Z"
    body = "1\\. 月額は 2 文字です。\n\n**決めること**\nⅰ 見出し: 短くする (推奨) / 字を小さくする\n\n終了: OK"
    branch = dict(n=1, nth=1, made=ts, reply="main.md", replyHead="表の見出し", replyTs=ts, state="live",
                  msgs=[dict(ts=ts, name="side.md", body=body)])
    data = dict(parent="sample", canOpen=True, herdr=True, branches=[branch], all=[], limit=8)
    for width, height in ((390, 844), (820, 900), (1700, 920)):
        with page(br, base, width=width, height=height, mobile=width < 1000, tree=True, side_data=data) as pg:
            sent = []

            def capture(route):
                sent.append(route.request.post_data_json)
                route.fulfill(json={})

            pg.route("**/side/send", capture)
            pg.route("**/side/used", lambda route: route.fulfill(json={}))
            tab = pg.locator('#stabs [data-n="1"]')
            tab.click()
            expect(pg.locator("#spanel .sh b")).to_have_text("表の見出し")
            pick = pg.locator("#spanel .choices .choice").first
            plus = pg.locator("#spanel .choices .addc")
            note = pg.locator("#spanel .spin textarea")
            send = pg.get_by_role("button", name="サイドチャットに送信", exact=True)
            expect(plus).to_be_hidden()
            pos = box(pg, "#spanel .si")
            pick.click()
            expect(plus).to_be_visible()
            expect(note).to_be_hidden()
            expect(tab.locator(".bn")).to_have_text("1")
            assert box(pg, "#spanel .si") == pos and pos[3] <= height
            if width == 820:
                assert abs(box(pg, "#spanel .choices .choice:first-of-type")[1] - box(pg, "#spanel .choices .addc")[1]) < 1
            send.click()
            pg.wait_for_function("!sideSending")
            assert len(sent) == 1 and "短くする" in sent[0]["text"] and "ひとこと" not in sent[0]["text"]
            expect(plus).to_be_hidden()
            pick.click()
            plus.click()
            expect(note).to_be_focused()
            assert box(pg, "#spanel .si") == pos
            plus.click()
            expect(note).to_be_hidden()
            expect(pick).to_have_attribute("aria-pressed", "true")
            plus.click()
            note.fill("ほかの列も揃えて")
            pg.locator('#stabs [data-n="0"]').click()
            tab.click()
            expect(note).to_have_value("ほかの列も揃えて")
            send.click()
            pg.wait_for_function("!sideSending")
            assert len(sent) == 2 and "短くする" in sent[1]["text"] and "ほかの列も揃えて" in sent[1]["text"]
            expect(note).to_be_hidden()
            pg.locator('#spanel .blk[data-anchor="1"] .num').click()
            expect(note).to_be_focused()



def desktop_header_tabs(br, base, tmp):
    stamp = "2026-12-17T07:30:00Z"
    branch = dict(n=1, nth=1, made=stamp, reply="main.md", replyHead="表の見出し", replyTs=stamp,
                  state="live", msgs=[dict(ts=stamp, name="side.md", body="横から質問します。")])
    controls = ("#stamp", "#prev", "#pos", "#next", "#speak", "#rate", "#ctoggle", "#cto",
                "#cwait", "#cctx", "#ctime", "#newbtn", "#stabs .add")
    for width, swap in ((1700, False), (1200, True)):
        data = dict(parent="sample", canOpen=True, herdr=True, branches=[], all=[], limit=8)
        with page(br, base, width=width, height=920, side_data=data, context_usage=True) as pg:
            add = pg.locator("#stabs .add")
            primary = pg.locator('#stabs [data-n="0"]')
            tab = pg.locator('#stabs [data-n="1"]')
            expect(primary).to_be_hidden()
            expect(add).to_be_visible()
            expect(add).to_be_enabled()
            pg.add_script_tag(path=Path(__file__).with_name("toggle-row.js"))
            options = {"items": ", ".join(controls), "band": "#bar", "key": ["id", "class"]}
            before = pg.evaluate("opt => ToggleRow.snap(opt)", options)
            assert {"add", "rate", "newbtn"}.issubset(before["parts"]), before

            def create(route):
                data["branches"] = [branch]
                route.fulfill(json={"n": 1})

            pg.route("**/side/open", create)
            pg.route("**/side/used", lambda route: route.fulfill(json={}))
            add.click()
            expect(pg.locator("#spanel")).to_be_visible()
            expect(pg.locator("#spanel .sh b")).to_have_text("表の見出し")
            expect(primary).to_be_visible()
            expect(tab).to_have_class(re.compile(r"\bcur\b"))
            expect(pg.locator("#bar #stabs")).to_be_visible()
            if swap:
                expect(pg.locator("html")).to_have_class(re.compile(r"\bsswap\b"))
                expect(pg.locator("#reply")).to_be_hidden()
            else:
                expect(pg.locator("html")).not_to_have_class(re.compile(r"\bsswap\b"))
                expect(pg.locator("#reply")).to_be_visible()
            tab_boxes = position(pg, ("#stabs", "#head-reply", "main"))
            stabs, reply_head, main = tab_boxes.values()
            assert main[0] <= stabs[0] and stabs[2] <= main[2] and stabs[3] <= main[1] + 1, tab_boxes
            assert reply_head[2] <= stabs[0] + 1, tab_boxes
            for active in (primary, tab):
                active.click()
                expect(active).to_have_class(re.compile(r"\bcur\b"))
                inactive = tab if active == primary else primary
                assert active.evaluate("e => getComputedStyle(e).boxShadow") != inactive.evaluate(
                    "e => getComputedStyle(e).boxShadow")
                after = pg.evaluate("([opt, row]) => ToggleRow.snap(opt, row)", [options, before["row"]])
                diff = pg.evaluate("([a, b]) => ToggleRow.diff(a, b)", [before, after])
                assert set(before["parts"]) == set(after["parts"]) and diff["ok"], (width, diff, before, after)
                expect(add).to_be_enabled()
                add.click(trial=True)

    # 幅を使うサイドバーを開くと、サイドチャットタブは本文エリアの先頭に戻る。
    with page(br, base, width=900, height=700, side_data=data) as pg:
        expect(pg.locator("#bar #stabs")).to_be_visible()
        view(pg, "main").click()
        tab = pg.locator('#sbox #stabs [data-n="1"]')
        expect(tab).to_be_visible()
        tab.click()
        expect(pg.locator("#spanel .sh b")).to_have_text("表の見出し")
        in_window(pg, "#prev,#pos,#next,#speak,#rate,#newbtn", 900, 700)


def rate_owns_keys(br, base, tmp):
    with page(br, base) as pg:
        select_conversation(pg)
        rate = pg.locator("#rate")
        def change_then(key):
            rate.focus()
            rate.select_option("2" if rate.input_value() == "1.5" else "1.5")
            pg.keyboard.press(key)

        change_then("ArrowDown")
        expect(pg.locator(ON)).to_have_attribute("data-s", "term_111")
        expect(rate).to_have_value("1.5")
        change_then("ArrowUp")
        expect(pg.locator(ON)).to_have_attribute("data-s", "term_112")
        for path in ("/send", "/approve"):
            pg.route(base + path, lambda route: route.fulfill(json={"ok": True}))
        with pg.expect_response(base + "/send") as sent:
            change_then("1")
        assert sent.value.request.post_data_json["text"] == "A"
        speak = []
        pg.route(base + "/speak", lambda route: speak.append(route))
        with pg.expect_request(base + "/speak") as request:
            change_then("r")
        assert request.value.post_data_json["text"]
        pg.keyboard.press("r")
        for route in speak:
            route.abort()
        chip(pg, 110).click()
        with pg.expect_response(base + "/approve") as approved:
            change_then("y")
        assert approved.value.request.post_data_json == {"session": "term_110", "id": "p110"}
        select_conversation(pg)
        pos, active = pg.locator("#pos"), pg.locator(ON)
        current_pos, current_session = pos.inner_text(), active.get_attribute("data-s")
        expect(pg.locator("#prev")).to_be_enabled()
        pg.locator("#reply .num").first.click()
        expect(pg.locator(".pin")).to_have_count(1)
        pg.evaluate("""() => {
            window.sendClicks = 0;
            for (const button of document.querySelectorAll("#send, #csend"))
                button.addEventListener("click", () => window.sendClicks++);
        }""")
        for key in ("ArrowLeft", "ArrowRight", "Escape", "Meta+Enter", "Control+Enter"):
            rate.focus()
            pg.keyboard.press(key)
            expect(pos).to_have_text(current_pos)
            expect(active).to_have_attribute("data-s", current_session)
            expect(pg.locator(".pin")).to_have_count(1)
            assert pg.evaluate("window.sendClicks") == 0, key
        change_then("ArrowLeft")
        expect(pos).not_to_have_text(current_pos)
        pg.keyboard.press("ArrowRight")
        expect(pos).to_have_text(current_pos)


def playback_rate(br, base, tmp):
    with io.BytesIO() as buffer:
        with wave.open(buffer, "wb") as wav:
            wav.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
            wav.writeframes(bytes(16000 * 2 * 12))
        silence = buffer.getvalue()
    with page(br, base) as pg:
        pg.evaluate("""() => {
            if ("speechSynthesis" in window) speechSynthesis.speak = () => {};
        }""")
        pg.route(base + "/speak", lambda route: route.fulfill(body=silence, content_type="audio/wav"))
        rate, speak = pg.locator("#rate"), pg.locator("#speak")
        rate.select_option("2")
        with pg.expect_request(base + "/speak") as request:
            speak.click()
        assert request.value.post_data_json["text"]
        pg.wait_for_function("speaking?.audio?.currentTime > 0 && !speaking.audio.paused")
        assert pg.evaluate("speaking.audio.playbackRate") == 2
        rate.select_option("1.5")
        assert pg.evaluate("speaking.audio.playbackRate") == 1.5
        speak.click()
        expect(speak).to_have_text("▶")
        assert pg.evaluate("speaking.audio.paused")
        paused_at = pg.evaluate("speaking.audio.currentTime")
        speak.click()
        pg.wait_for_function("time => speaking?.audio?.currentTime > time && !speaking.audio.paused", arg=paused_at)
        assert pg.evaluate("speaking.audio.playbackRate") == 1.5
        pg.evaluate("window.playedAudio = speaking.audio")
        pg.locator("#prev").click()
        expect(speak).to_have_text("🔊")
        assert pg.evaluate("speaking === null && window.playedAudio.paused")


def run():
    examples = [header, sidebar, projects, panel, boundary, gallery, conversation_chips, focus_after_send, scope]
    regressions = [topic_fit, expanded_panel, heading_time, chip_return]
    trees = [tree_content, tree_switch, tree_folder_actions, tree_worktrees, tree_boundaries, tree_retained]
    cases = [(test, f"例{i}", False) for i, test in enumerate(examples, 1)]
    cases += [(test, "回帰", False) for test in regressions]
    cases += [(test, f"5a-2例{i}", True) for i, test in enumerate(trees, 1)]
    cases += [(test, "5a-2修正", True) for test in
              (tree_start_once, tree_aim, tree_later_choice, tree_missing_path, tree_read_scope, tree_wheel)]
    cases += [(test, f"5b例{i}", True) for i, test in enumerate(
        (stack_mid, stack_narrow, overlay_sidebar, retained_width, retained_controls), 1)]
    cases += [(test, f"5b修正{i}", True) for i, test in enumerate(
        (switch_position, three_rows, list_top, send_status, crowded_panel, quick_help), 1)]
    cases += [(mobile_tree_url, "5c", True), (mobile_review, "スマホとFoldの手直し", True)]
    cases.append((device_settings, "設定", True))
    cases.append((side_choices, "サイドチャット", True))
    cases.extend((test, "ヘッダートップ", True) for test in (desktop_header_tabs, rate_owns_keys, playback_rate))
    cases.append((wide_panel_destinations, "ワイドの送信先リスト", True))
    cases.append((mobile_history, "スマホの履歴", True))
    cases.append((mobile_history_setting, "スマホの履歴と設定", True))
    selected = int(os.environ.get("LOOK_FRAME_EXAMPLE", "0"))
    assert 0 <= selected <= len(cases)
    if selected:
        cases = [cases[selected - 1]]
    failed = 0
    with ExitStack() as stack:
        servers = {tree: stack.enter_context(fixture["serve"](sys.argv[1], tree=tree)) for tree in {c[2] for c in cases}}
        baseline = os.environ.get("LOOK_FRAME_COMPARE_DIR")
        compare_base = stack.enter_context(fixture["serve"](baseline, tree=True))[0] if baseline and any(
            test is retained_controls for test, _, _ in cases) else None
        pw = stack.enter_context(sync_playwright())
        for name in ("chromium", "webkit"):
            engine = getattr(pw, name)
            if name == "webkit" and not Path(engine.executable_path).is_file() and not os.environ.get("LOOK_FRAME_REQUIRE_WEBKIT"):
                print("WebKit は未導入", flush=True)
                continue
            br = engine.launch()
            try:
                for test, case, tree in cases:
                    base, tmp = servers[tree]
                    try:
                        if test is retained_controls:
                            test(br, base, tmp, compare_base)
                        else:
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
