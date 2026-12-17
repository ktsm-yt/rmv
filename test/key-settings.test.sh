#!/usr/bin/env bash
# ステップ 3b。用語集の見本 server を使う (毎回別の一時 state と空きポート、端末は偽物)。
set -eu
cd "$(dirname "$0")/.."
PYTHONDONTWRITEBYTECODE=1 uv run --with playwright --with pillow python -u - <<'PY'
import json, sys
from pathlib import Path
from playwright.sync_api import expect, sync_playwright
sys.path.insert(0, "tools/glossary")
from fixture import server

with server() as (base, state, _), sync_playwright() as pw:
    path = state / "keys.json"
    extra = {"models": ["sample"], "other": {"n": 7}}
    original = {**extra, "6": "", "7": "/diff", "8": "/status", "9": "sync", "0": ""}
    path.write_text(json.dumps(original))
    api = pw.request.new_context()
    def post(data, origin=base):
        return api.post(base + "/keys", data=data, headers={"Origin": origin} if origin else {})
    valid = {k: dict(text=k, icon="", name="", tint="") for k in "1234567890"}
    before = path.read_bytes()
    for origin in (None, "https://wrong.invalid"):
        r = post(valid, origin)
        assert (r.status, r.text(), path.read_bytes()) == (403, "forbidden origin", before)
    print("ok 403 Origin 無し・不一致で書かない")
    for bad in [None, [], {}, {**valid, "x": {}}, {**valid, "1": []},
                *[{**valid, "1": {**valid["1"], k:v}} for k, v in [
                    ("text", 1), ("text", ""), ("text", "a\nb"), ("text", "a"*100001),
                    ("name", "1234"), ("name", "a\r"), ("icon", "constructor"), ("icon", ["A"]),
                    ("tint", "#000"), ("tint", 1), ("extra", True)]]]:
        r = post(bad)
        assert (r.status, r.text(), path.read_bytes()) == (400, "bad keys", before)
    print("ok 400 形式違いで書かない")
    r = post(valid)
    assert r.status == 200 and r.json() == api.get(base+"/keys").json() == json.loads(path.read_text())
    assert all(r.json()[k] == v for k, v in extra.items()) and r.json()["9"] == "9"
    print("ok 200 保存・models と未知の項目を維持")
    path.write_text("{")
    assert post(valid).status == 500 and path.read_text() == "{"
    print("ok 読めない既存ファイルは上書きしない")

    def exercise(engine):
        path.write_text(json.dumps(original))
        browser = engine.launch()
        def page(look="new", width=1280, mobile=False):
            opts = {"user_agent":"Mozilla/5.0 (Linux; Android 14) Chrome/130 Mobile Safari/537.36", "is_mobile":True, "has_touch":True} if mobile else {}
            p = browser.new_page(viewport={"width":width, "height":800}, **opts)
            p.set_default_timeout(6000)
            p.goto(base + "/?look=" + look)
            expect(p.locator('#cact [data-k="9"]')).to_have_attribute("data-t", "sync")
            return p
        p = page()
        q = lambda k: p.locator(f'#cact [data-k="{k}"]')
        slot = lambda k: p.locator(f'[data-slot="{k}"]')
        dialog = p.locator("#key-settings")
        msg = dialog.locator('[name="text"]')
        name = dialog.locator('[name="name"]')
        gear = p.locator("#settings-open")
        def open_keys():
            gear.click()
            p.locator("#key-open").click()
        def save():
            with p.expect_response(lambda r: r.url == base+"/keys" and r.request.method == "POST") as response:
                p.locator(".key-save").click()
            assert response.value.status == 200
            expect(dialog).not_to_be_visible()
        def appearances():
            result = {}
            for look,w in [("old",1280), ("old",390), ("old",820), ("new",390), ("new",820)]:
                old = page(look,w,w < 900)
                if w == 390:
                    old.locator("#dto:visible, #chead:visible").first.tap()
                expect(old.locator('#cact [data-k="9"]')).to_be_visible()
                expect(old.locator('#cact [data-k="9"]')).to_have_text("sync9")
                assert not old.locator("#key-open,#key-settings").count()
                keys = old.locator("#cact .q").evaluate_all("els=>els.map(e=>[e.dataset.k,e.innerText,e.getBoundingClientRect().width])")
                assert len(keys) == 8 and all(width > 0 for _,_,width in keys), (look,w,keys)
                result[look,w] = keys
                old.close()
            return result
        expect(gear).to_have_attribute("aria-label", "設定")
        open_keys()
        assert dialog.locator("[data-slot]").evaluate_all("els=>els.map(e=>[e.dataset.slot,e.title])") == list(map(list, zip("1234567890", ["A","B","C","全て推奨","続き","追加","/diff","/status","sync","追加"])))
        for w,h in [(1200,560),(400,800),(1280,800)]:
            p.set_viewport_size({"width":w,"height":h})
            assert p.evaluate("""[...document.querySelectorAll('#key-settings,.key-body,#cbar')].every(e=>e.scrollWidth<=e.clientWidth)
              && document.querySelector('.key-save').getBoundingClientRect().bottom<=innerHeight""")
        print("ok 例1 歯車・10 枠・3 幅", engine.name)
        initial = appearances()
        save()
        unchanged = appearances()
        # 9 番だけ変える場合も 4 番の指定がない状態から始める。
        path.write_bytes(before)
        p.reload()
        open_keys()
        other = page()
        slot(9).click()
        p.locator('[data-icon="star"]').click()
        p.locator('[data-tint="紫"]').click()
        expect(dialog.locator('[data-preview="9"] svg')).to_have_count(1)
        assert not q(9).locator("svg").count() and path.read_bytes() == before
        save()
        expect(q(9).locator("svg")).to_have_count(1)
        expect(q(9)).to_have_css("color", "rgb(187, 155, 255)")
        expect(q(9)).to_have_attribute("data-t", "sync")
        print("ok 例2 未保存の隔離・保存後のマークと色", engine.name)
        assert not other.locator('#cact [data-k="9"] svg').count()
        other.reload()
        expect(other.locator('#cact [data-k="9"] svg')).to_have_count(1)
        edited = appearances()
        for screen in initial:
            print(engine.name, screen, "4 番 (保存前・変更なし・9 番だけ変更)", initial[screen][3], unchanged[screen][3], edited[screen][3])
        assert initial == unchanged == edited
        print("ok 例5 ほかの端末の再読み込み・今の見た目とスマホ・Fold の字と幅", engine.name)
        open_keys()
        assert not dialog.locator('[draggable=true], [role=tab], .cpick').count()
        assert all(s not in dialog.inner_text() for s in ("この端末","サーバー","画面操作","画面で試す"))
        assert dialog.locator("select").count() == 1
        print("ok 例6 対象外の設定・入口なし", engine.name)
        slot(6).click()
        msg.fill("見直す")
        name.fill("確認")
        save()
        expect(q(6).locator("span")).to_have_text("確認")
        open_keys()
        slot(9).click()
        p.locator(".key-clear").click()
        slot(7).click()
        name.fill("差分")
        p.locator('[data-icon="diff"]').click()
        p.locator('[data-tint="青"]').click()
        dialog.locator("select").select_option("8")
        slot(1).click()
        msg.fill("変更")
        save()
        data = json.loads(path.read_text())
        assert (data["7"],data["8"],data["9"],data["quickButtons"]["8"]) == ("/status","/diff","",dict(name="差分",icon="diff",tint="青"))
        assert not q(9).count() and q(1).get_attribute("data-t") == "変更"
        open_keys()
        slot(1).click()
        p.locator(".key-clear").click()
        save()
        expect(q(1)).to_have_attribute("data-t","A")
        print("ok 例3 追加・外す・入れ替え・固定の番号を戻す", engine.name)
        posts = []
        p.on("request", lambda r: posts.append(r.url) if r.method=="POST" and r.url in (base+"/keys",base+"/send") else None)
        p.locator("#cchips .chip:not(.mbot)").nth(1).click()
        expect(q(1)).to_be_enabled()
        open_keys()
        slot(1).focus()
        current = p.locator("#cchips .chip.on").first
        chosen = current.get_attribute("data-s")
        for key in ("1","Meta+Enter","ArrowDown","ArrowUp"):
            p.keyboard.press(key)
            expect(current).to_have_attribute("data-s",chosen)
        dialog.locator('[data-preview="1"]').click()
        p.keyboard.press("1")
        msg.fill("")
        if engine.name == "chromium":
            msg.focus()
            msg.evaluate("""e=>{window.ime=[];e.onkeydown=v=>{if(v.key==="Enter")ime.push(v.isComposing)};e.addEventListener("compositionend",v=>ime.push(v.data))}""")
            cdp = p.context.new_cdp_session(p)
            cdp.send("Input.imeSetComposition",dict(text="かくにん",selectionStart=4,selectionEnd=4))
            for kind in ("rawKeyDown","keyUp"):
                cdp.send("Input.dispatchKeyEvent",dict(type=kind,key="Enter",code="Enter",windowsVirtualKeyCode=13))
            cdp.send("Input.insertText",dict(text="確認"))
            events = (p.evaluate("ime"),msg.input_value())
            assert events == ([True,"確認"],"確認"), events
            print("ok 例4 isComposing=true, compositionend=確認")
        p.keyboard.press("Escape")
        expect(dialog).not_to_be_visible()
        open_keys()
        expect(msg).to_have_value("A")
        msg.fill("途中")
        p.locator(".key-cancel").click()
        open_keys()
        expect(msg).to_have_value("A")
        assert posts == [], posts
        print("ok 例4 数字・⌘Enter・↑↓・見本・Esc・やめる /send=0 /keys POST=0",engine.name)
        msg.fill("残す")
        p.route("**/keys", lambda r: r.fulfill(status=500))
        p.locator(".key-save").click()
        expect(dialog.get_by_role("alert")).to_have_text("保存できませんでした")
        expect(msg).to_have_value("残す")
        expect(dialog).to_be_visible()
        print("ok 例4 失敗時の入力維持",engine.name)
        browser.close()

    exercise(pw.chromium)
    if Path(pw.webkit.executable_path).exists(): exercise(pw.webkit)
    else: print("skip WebKit 未導入")
PY
