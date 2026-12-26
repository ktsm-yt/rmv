"""絵を 2 組撮る (out/num = 番号だけ、out/named = 呼び名入り)。usage: uv run --with playwright --with pillow --with numpy python tools/glossary/shoot.py [名前…]。描けた番号は shots.json に書く (md の『どの絵』はここから出す)"""
import base64, html, json, re, sys
from playwright.sync_api import sync_playwright
from fixture import *; from overlay import *; from parts import PARTS, BY, TITLE
OUT = Path(__file__).parent / "out"; RAW = Path(__file__).parent / "raw"; [d.mkdir(parents=True, exist_ok=True) for d in (OUT / "num", OUT / "named", RAW)]
only = set(sys.argv[1:]); J = Path(__file__).parent / "shots.json"; shots = json.loads(J.read_text()) if J.exists() else {}
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
# Float の窓の上の行は AppKit の略図。中だけ幅 1200 の実画面を撮って貼る。
FLOAT_BAR, FLOAT_WEB = 32, 640
_IC = lambda d: f'<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="#d1d5db" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{d}</svg>'
FLDOC = f"""<style>*{{box-sizing:border-box}}body{{margin:0;background:#15171b;font:600 14px Helvetica,'Hiragino Sans';color:#e5e7eb}}
#flwin{{width:1200px;height:{FLOAT_BAR + FLOAT_WEB}px;overflow:hidden;border-radius:12px;background:#25272d}}
.t{{height:{FLOAT_BAR}px;display:flex;align-items:center;gap:7px;padding:0 10px 0 14px}}.t>i{{width:12px;height:12px;border-radius:6px}}
.t>small{{margin-left:12px;margin-right:auto;font-weight:500;color:#aeb6c4}}
#fltool{{display:flex;align-items:center;gap:12px;height:24px}}#fltool u{{width:64px;height:3px;border-radius:2px;background:#717884;position:relative}}#fltool s{{position:absolute;right:0;top:-4px;width:11px;height:11px;border-radius:50%;background:#e5e7eb}}
img{{display:block;width:1200px;height:{FLOAT_WEB}px}}</style>
<div id="flwin"><div class="t"><i style="background:#ff5f57"></i><i style="background:#febc2e"></i><i style="background:#28c840"></i><small>略図 (この行はアプリのソースから描いた)</small>
<div id="fltool">{_IC('<path d="M20 12a8 8 0 1 1-2.3-5.6M20 3v4h-4"/>')}{_IC('<path d="M3 11 12 4l9 7M6 9v11h12V9"/>')}{_IC('<path d="M9 3h6l-1 7 4 4H6l4-4zM12 14v7"/>')}<u><s></s></u><span style="font:400 19px Apple Symbols,Helvetica;color:#d1d5db">⚙&#xFE0E;</span></div></div><img src="data:image/png;base64,IMG"></div>"""

with server() as (B, S, put), sync_playwright() as pw:
    br = pw.chromium.launch(); texts = []
    def page(w, h, mob=False, extra=False, url="/"):
        cx = br.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme="dark", timezone_id="Asia/Tokyo", **({"user_agent": UA, "has_touch": True, "is_mobile": True} if mob else {}))
        pg = cx.new_page(); pg.on("pageerror", lambda e: print("画面のエラー", e))
        def hist(q):
            if q.request.method != "GET" or not q.request.url.endswith("/history"): return q.continue_()
            try: r = q.fetch(); q.fulfill(json=extra(r.json()) if callable(extra) else [{**x, "perm": None} for x in rows_extra(r.json(), worker=False)] if extra == "unread" else rows_extra(r.json()) if extra else r.json())
            except Exception: pass  # 画面を閉じた後に残った取得
        pg.route("**/history", hist)
        pg.route("**/file?**", lambda q: q.fulfill(body=picture(urllib.parse.unquote(q.request.url.split("p=")[1].split("&")[0])), content_type="image/png") if re.search("/(work|tmp)/", urllib.parse.unquote(q.request.url)) else q.continue_())
        pg.route("**/media?**", lambda q: q.fulfill(json=[{"p": f"/work/sample-app/{n}", "t": 0} for n in ("shot-1.png", "demo.mp4", "a.png", "memo.png")]))
        pg.goto(B + url); pg.wait_for_selector("#reply .blk, #reply p", state="attached"); pg.wait_for_timeout(1800); return pg
    def shoot(name, title, pg, want, R=13, gut=(0, 0, 0, 0), clip=None, selectors=None):
        m = pg.evaluate(MEASURE, [[k, (selectors or {}).get(k, BY[k]["sel"])] for k in want]); png = pg.screenshot(); texts.append(pg.evaluate("document.body.innerText"))
        miss = [k for k in want if k not in m["found"]]; assert not miss, f"{name}: 見えない部品 {miss}"
        if clip:  # 切り出し: 枠をずらし、外の物を捨てる
            x, y, w, h = clip; import PIL.Image as I; im = I.open(io.BytesIO(png)).crop((int(x * 2), int(y * 2), int((x + w) * 2), int((y + h) * 2))); b = io.BytesIO(); im.save(b, "PNG"); png = b.getvalue()
            m["found"] = {k: [r[0] - x, r[1] - y, r[2], r[3]] for k, r in m["found"].items()}; m["obst"] = [[r[0] - x, r[1] - y, r[2], r[3]] for r in m["obst"] if x < r[0] + r[2] and r[0] < x + w and y < r[1] + r[3] and r[1] < y + h]; m["W"], m["H"] = w, h
        emit(name, title, png, m, want, R, gut)
    def emit(name, title, png, m, want, R=13, gut=(0, 0, 0, 0)):
        (RAW / f"{name}.png").write_bytes(png); (RAW / f"{name}.json").write_text(json.dumps(m["found"]))
        W, H, *docs = compose(png, m, {k: BY[k]["n"] for k in want}, {BY[k]["n"]: BY[k]["rec"] for k in want}, R, gut)
        for d, doc in zip(("num", "named"), docs):
            c = br.new_context(viewport={"width": int(W), "height": int(H)}, device_scale_factor=2 if W < 1100 else 1.5).new_page(); c.set_content(doc); c.wait_for_timeout(150); c.screenshot(path=str(OUT / d / f"{name}.png")); c.context.close()
        shots[name] = {"title": title, "keys": want, "labels": {str(BY[k]["n"]): BY[k]["rec"] for k in want}}; print(name, sorted(BY[k]["n"] for k in want))
    go = lambda *n: not only or bool(only & set(n))
    def pins(pg, mob=False):
        rows = pg.locator("#reply [data-pin]"); pg.locator('#reply [data-anchor="3-ⅰ"]').first.click(); pg.wait_for_timeout(300)
        if mob: pg.locator("#reply .addc:visible").first.click() if pg.locator("#reply .addc:visible").count() else None
        pg.locator(".pin textarea:visible").first.fill("もう少し大きくしたい"); pg.wait_for_timeout(200)
        pg.locator('#reply [data-anchor="3-ⅱ"]').first.click(); pg.wait_for_timeout(300)
    def to_choice(pg):  # 行メモと選択肢ボタンを 1 枚に入れる
        pg.locator("#reply .choice").first.evaluate("el => el.scrollIntoView({block: 'end'})"); pg.wait_for_timeout(250)
    def photo(pg):
        f = RAW / "見本.png"; f.write_bytes(picture("/work/shot-1.png"))
        with pg.expect_file_chooser() as fc: pg.locator(".pin .pa:visible").first.click()
        fc.value.set_files(str(f)); pg.wait_for_selector(".cimg .pk", state="attached"); pg.wait_for_timeout(500)
    def back(pg, sel):
        for _ in range(6):
            if pg.locator("#reply " + sel).count(): return
            pg.locator("#prev").click(); pg.wait_for_timeout(700)
        raise SystemExit("見つからない " + sel)
    def goto(pg, btn, word):
        for _ in range(8):
            if word in pg.inner_text("#reply"): return pg.wait_for_function("sideFor === curName()")
            pg.locator(btn).click(); pg.wait_for_timeout(700)
        raise SystemExit("見つからない " + word)
    if go("pc-1"):
        pg = page(1700, 960)
        shoot("pc-1", TITLE["pc-1"], pg, "band main pri choice col to dot bulb ctext quick tstat proj top toggle pick".split())
        pg.context.close()
    if go("pc-13"):
        pg = page(1700, 960, extra=True, url="/?repo=sample-app")
        pg.route("**/worktrees", lambda q: q.fulfill(json=["/work/sample-site"]))
        pg.locator('#phead [data-view="main"]').click()
        pg.wait_for_selector("#porder")
        pg.wait_for_selector("#tstat .note")
        pg.wait_for_selector('#plist [data-cwd="/work/sample-site"]')
        pg.locator('#plist [data-r="sample-site"]').hover()
        shoot("pc-13", TITLE["pc-13"], pg, "top proj ptabs folder session folderplus porder keyopen col toggle to tstat fold quick ctext".split(),
              gut=(30, 150, 36, 30), selectors={"ptabs": '#phead [data-view] >> union',
                                                "quick": "#cact .q >> union",
                                                "ctext": "#ctext, #cbar >> union"})
        pg.context.close()
    if go("pc-14"):
        pg = page(1280, 800, url="/")
        pg.locator('#phead [data-view="images"]').click()
        pg.wait_for_selector("#cmedia img")
        for img in pg.locator("#cmedia img").all():
            img.evaluate("(e) => e.decode()")
        pg.mouse.move(600, 550)
        r = pg.locator("#proj").bounding_box()
        shoot("pc-14", TITLE["pc-14"], pg, ["media"], gut=(50, 45, 20, 20),
              clip=(int(r["x"]) - 14, int(r["y"]), int(r["width"]) + 14, 290),
              selectors={"media": "#cmedia .mt >> union"})
        pg.context.close()
    for name, width in (("pc-15", 864), ("pc-16", 400)):
        if go(name):
            pg = page(width, 800, url="/")
            shoot(name, TITLE[name], pg, "top proj keyopen col toggle to tstat quick ctext".split(),
                  gut=(176, 152, 52, 40), selectors={"quick": "#cact .q >> union", "ctext": "#ctext, #cbar >> union"})
            pg.context.close()
    if go("pc-10"):
        pg = page(1280, 800, url="/")
        r = pg.locator("#cform").bounding_box()
        shoot("pc-10", TITLE["pc-10"], pg, ["ctext", "quick", "pick", "csend"], gut=(32, 32, 44, 116),
              clip=(r["x"] - 8, r["y"] - 7, r["width"] + 16, r["height"] + 14),
              selectors={"ctext": "#ctext, #cbar >> union", "pick": "#cbar .cpick >> union"}); pg.context.close()
    if go("pc-18"):
        pg = page(1700, 960); pg.locator('#cchips [data-s="herdr__wS-p1"]').click(); pg.wait_for_selector("#chead.dest-pin"); pg.mouse.move(700, 900); pg.wait_for_timeout(500)
        r = pg.locator("#chat").bounding_box()
        shoot("pc-18", TITLE["pc-18"], pg, ["desthl"], gut=(130, 130, 10, 10), clip=(int(r["x"]), 0, int(r["width"]), 330)); pg.context.close()
    if go("pc-11"):
        pg = page(1280, 900, url="/")
        pg.locator("#settings-open").click()
        pg.locator("#key-open").click()
        r = pg.locator("#settings").bounding_box()
        shoot("pc-11", TITLE["pc-11"], pg, ["keysettings", "keyslots", "keypreview"], gut=(32, 32, 44, 44),
              clip=(r["x"] - 8, r["y"] - 8, r["width"] + 16, r["height"] + 16)); pg.context.close()
    if go("pc-2"):
        pg = page(1700, 960); pins(pg); photo(pg); pg.wait_for_timeout(300)
        shoot("pc-2", TITLE["pc-2"], pg, "main badge pin say ask margin tray free pinpk".split(), gut=(130, 0, 0, 0)); pg.context.close()
    if go("pc-12"):
        # 見本の herdr を止め、サイドチャットを開けない時のサイドボタンを撮る。
        stub = S.parent / "herdr"
        name = put(1, MAIN, "wS:p1", "/work/sample-app",
                   "## 設定画面の見出しを見比べる\n\n濃い見出しの案です。\n\n暗い背景でも読みやすくしました。\n\n" + REPLY,
                   SESS[0][3])
        stub.chmod(0o600)
        try:
            pg = page(1700, 960, url="/")
            pg.locator('#reply [data-anchor$="-段落2"]').first.click()
            pg.locator("#margin .pin textarea").fill("見出しをもう少し大きくして、本文との間も少し広げてください。")
            pg.locator('#reply [data-anchor="3-ⅱ"]').first.click()
            photo(pg); pg.wait_for_timeout(300)
            pg.wait_for_selector(".pin .ps:disabled")
            shoot("pc-12", TITLE["pc-12"], pg, "main badge pin say ask margin tray free pinpk".split(), gut=(130, 0, 0, 0)); pg.context.close()
        finally:
            stub.chmod(0o700)
            reply = S / "history" / name
            reply.unlink()
            reply.with_suffix(".json").unlink()
    for key in ("pc-3", "pc-17"):
        if not go(key): continue
        (S.parent / "p" / "x").mkdir(parents=True); (S.parent / "p" / "x" / f"{MAIN}.jsonl").write_text("{}\n")  # 読まれたかを見る記録 (読まれた行は足さない = 『待ち』のまま)
        pg = page(1700, 960, url="/"); goto(pg, "#prev", "見出しの色を 2 案、絵に"); pg.locator("#stabs .add").click(); pg.wait_for_function("sideData.branches[0]?.state === 'live'", timeout=9000)
        pg.locator("#spanel .si textarea").fill("濃い見出しで進める"); pg.locator("#spanel .sho button").click(); pg.wait_for_selector("#stabs button.hand"); goto(pg, "#next", "どちらも試験は通っています")
        pins(pg); pg.locator(".pin:has(textarea)").nth(1).locator(".ps").click(); pg.wait_for_function("Number(document.querySelector('#stabs .cur')?.dataset.n) > 0", timeout=9000)
        b = next(iter(json.loads((S / "side.json").read_text()).values()))[-1]
        put(0, "77777777-0000-4000-8000-000000000007", b["pane"], "/work/sample-app", "1\\. スマホの幅では表の見出しが 2 行に折れます。\n\n2\\. 直し方は 2 つあります。\n\n**決めること**\nⅰ 折れる見出し: 短くする (推奨) / 字を小さく\n\n終了: OK", "スマホの幅で崩れないか見て")
        pg.wait_for_selector("#spanel .a .choice", timeout=12000); pg.locator("#spanel .a .choice").first.click()
        keys = "main side sidetab tabnum quote sideta col".split()
        if key == "pc-17":
            pg.locator("#spanel .choices .addc.show").first.click()
            pg.wait_for_selector("#spanel .spin")
            keys.extend(["spin", "spinsay"])
        pg.wait_for_timeout(500)
        shoot(key, TITLE[key], pg, keys, gut=(0, 0, 30, 0))
        pg.context.close()
        (S / "side.json").unlink(missing_ok=True)
    if go("pc-4"):
        pg = page(1700, 960, extra=True); pg.wait_for_selector("#tstat .note.more"); pg.wait_for_timeout(600)
        x = pg.evaluate("document.querySelector('#chat').getBoundingClientRect().left")
        shoot("pc-4", TITLE["pc-4"], pg, "dot tstat perm workerok answer fold".split(), gut=(150, 130, 10, 10), clip=(x, 0, 1700 - x - 36, 900)); pg.context.close()
    if go("pc-7"):
        pg = page(1700, 960, extra=True); pg.wait_for_selector("#tstat .note.more"); pg.locator("#tstat .note.more").click(); pg.wait_for_function("document.querySelectorAll('#tstat [data-note]').length === 3"); pg.locator("#tstat [data-lives]").click(); pg.wait_for_selector("#tstat .lives:not(.fold)"); pg.locator("#tstat [data-note]").first.hover(); pg.wait_for_selector("#ncard:not([hidden])"); pg.wait_for_timeout(300)  # 知らせカードも写す
        x = pg.evaluate("document.querySelector('#ncard').getBoundingClientRect().left - 10")
        shoot("pc-7", TITLE["pc-7"], pg, "tstat fold ncard".split(), gut=(150, 130, 10, 10), clip=(x, 0, 1700 - x - 36, 960)); pg.context.close()
    if go("pc-5"):
        pg = page(1700, 1000); back(pg, ".rpic"); pg.wait_for_timeout(900); w = pg.evaluate("document.querySelector('#band').getBoundingClientRect().right")
        shoot("pc-5", TITLE["pc-5"], pg, "main choice pic rpic".split(), clip=(0, 0, w + 30, 1000)); pg.context.close()
    if go("pc-6"):
        pg = page(1700, 960); pg.goto(B + "/?mode=agents"); pg.wait_for_function("document.querySelector('#stamp')?.textContent.includes('Agent:')"); pg.wait_for_timeout(1200); w = pg.evaluate("document.querySelector('#band').getBoundingClientRect().right")
        shoot("pc-6", TITLE["pc-6"], pg, "band agent main".split(), clip=(0, 0, w + 30, 330)); pg.context.close()
    if go("sp-1"):
        pg = page(360, 800, True); shoot("sp-1", TITLE["sp-1"], pg, "band chip mbot main pri dock top toggle".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-2"):
        pg = page(360, 800, True); pins(pg, True); to_choice(pg); shoot("sp-2", TITLE["sp-2"], pg, "main badge pin say ask choice dock".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-5"):
        pg = page(360, 800, True, url="/"); pins(pg, True); to_choice(pg); shoot("sp-5", TITLE["sp-5"], pg, "main badge pin say ask choice chip dock toggle".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-7"):
        pg = page(820, 920, True, url="/")
        shoot("sp-7", TITLE["sp-7"], pg, "top main col dock menu toggle to quick ctext pick csend".split(), gut=(110, 110, 10, 10)); pg.context.close()
    if go("sp-8"):
        pg = page(360, 800, True, url="/")
        pg.locator("#ctoggle").tap(); pg.wait_for_timeout(500)
        shoot("sp-8", TITLE["sp-8"], pg, "top col dock menu toggle quick ctext pick csend".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-9"):
        pg = page(390, 844, True, url="/")
        pg.locator("#ptoggle").tap(); pg.locator("#proj #cchips").wait_for()
        shoot("sp-9", TITLE["sp-9"], pg, "proj to ptabs menu keyopen".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-10"):
        pg = page(390, 844, True, url="/")
        pins(pg, True); pg.locator("#dpen").tap(); pg.locator("#tray .pin").first.wait_for()
        pg.locator("#reply [data-badge]").first.evaluate("el => el.scrollIntoView({block: 'center'})")
        pg.wait_for_timeout(250)
        shoot("sp-10", TITLE["sp-10"], pg, "main badge tray pin say ask free dock toggle menu".split(), R=11, gut=(130, 130, 10, 10),
              selectors={"pin": "#tray .pin", "say": "#tray .pin textarea", "ask": "#tray .pin .ps"})
        pg.context.close()
    if go("sp-11"):
        pg = page(820, 920, True, url="/")
        pg.locator("#ptoggle").tap(); pg.locator("#proj .ptabs [data-m]").first.wait_for()
        shoot("sp-11", TITLE["sp-11"], pg, "proj ptabs ctext dock toggle menu keyopen porder".split(), gut=(110, 110, 10, 10)); pg.context.close()
    for name, w, h, mob in (("pc-19", 1280, 900, False), ("sp-13", 390, 844, True)):
        if go(name):
            pg = page(w, h, mob, url="/"); pg.route("**/paste", lambda q: q.fulfill(json={"path": "/work/shot-1.png"}))
            pg.evaluate("Object.defineProperty(navigator, 'clipboard', { value: { writeText: async () => {} } })"); pg.add_style_tag(content="#tip { pointer-events: auto !important }")  # 測る時は、押下を通す物が見えない扱いになる
            pg.locator("#reply [data-badge], #reply [data-pin]").last.click(); f = RAW / "見本.png"; f.write_bytes(picture("/work/shot-1.png"))
            for n in (10, 1):
                with pg.expect_file_chooser() as fc: pg.locator(".pin .pa:visible").first.click()
                fc.value.set_files([str(f)] * n); pg.wait_for_function("drafts.get(curName())?.imgs.length === 10")
            pg.wait_for_selector(".trouble"); pg.locator(".reply-session button").click(); pg.wait_for_selector("#tip:not(:empty)")
            shoot(name, TITLE[name], pg, ["main", "pin", *([] if mob else ["tray"]), "tip", "trouble"], R=11 if mob else 13, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-12"):
        pg = page(390, 844, True, url="/"); pg.locator("#ptoggle").tap(); pg.locator('#cchips [data-s="herdr__wS-p1"]').tap(); pg.wait_for_selector("#chead.dest-pin"); pg.wait_for_timeout(500)
        if not pg.evaluate("document.body.classList.contains('proj-closed')"): pg.locator("#ptoggle").tap()
        pg.wait_for_timeout(500); shoot("sp-12", TITLE["sp-12"], pg, "desthl chip dock toggle menu".split(), R=11, gut=(130, 130, 10, 10)); pg.context.close()
    if go("sp-3"):
        pg = page(820, 920, True); shoot("sp-3", TITLE["sp-3"], pg, "band main pri to dot bulb quick ctext".split(), gut=(110, 110, 10, 10)); pg.context.close()
    if go("sp-4"):
        pg = page(1006, 920, True)
        pg.locator("#mobile-images").tap()
        pg.wait_for_selector("#proj #cmedia .mt")
        shoot("sp-4", TITLE["sp-4"], pg, "main media dock toggle menu".split(), gut=(140, 170, 10, 10))
        pg.context.close()
    if go("sp-6"):
        pg = page(820, 920, True, url="/"); pins(pg, True); shoot("sp-6", TITLE["sp-6"], pg, "main badge tabnum tray pin say ask free dock toggle menu".split(), gut=(140, 170, 10, 10)); pg.context.close()
    if go("float-1"):
        pg = page(1200, FLOAT_WEB, url="/")
        fields = "band main col to ctext tstat".split()
        png = pg.screenshot()
        m0 = pg.evaluate(MEASURE, [[k, "#bar" if k == "band" else BY[k]["sel"]] for k in fields])
        fl = br.new_context(viewport={"width": 1200, "height": FLOAT_BAR + FLOAT_WEB}, device_scale_factor=2, color_scheme="dark").new_page()
        fl.set_content(FLDOC.replace("IMG", base64.b64encode(png).decode()))
        fl.wait_for_timeout(200)
        m = fl.evaluate(MEASURE, [[k, BY[k]["sel"]] for k in ("float", "fltool")])
        m["found"].update({k: [r[0], r[1] + FLOAT_BAR, r[2], r[3]] for k, r in m0["found"].items()})
        m["obst"] = [o for o in m["obst"] if o[1] < FLOAT_BAR] + [[x, y + FLOAT_BAR, w, h] for x, y, w, h in m0["obst"]]
        emit("float-1", TITLE["float-1"], fl.screenshot(), m, ["float", "fltool", *fields], gut=(130, 60, 44, 10))
        texts.append("Float")
        pg.context.close()
        fl.context.close()
    def cells(name, cols, width, zmax, items):  # 切り出しを並べ、番号は絵の上に置く (同じ番号を 2 回出す絵・枠を離す絵)。items = (key, 説明, png, 切り出す範囲, 枠, 枠を離す幅)
        import PIL.Image as I
        col = "#60c8ff"; out = [[], []]
        for k, cap, png, (x, y, w, h), (a, b, c, d), pad in items:
            im = I.open(io.BytesIO(png)); s = im.width / pg.viewport_size["width"]; t = io.BytesIO(); im.crop([int(v * s) for v in (x, y, x + w, y + h)]).save(t, "PNG"); z = min(zmax, (width / cols - 48) / w)
            for j in (0, 1): out[j].append(f'<div class="c"><p><b>{BY[k]["n"]}</b>{f"<i>{BY[k]['rec']}</i>" if j else ""}<span>{html.escape(cap)}</span></p><div class="v" style="width:{w*z}px;height:{h*z}px"><img src="data:image/png;base64,{base64.b64encode(t.getvalue()).decode()}" style="width:100%;height:100%"><u style="left:{(a-x-pad)*z}px;top:{(b-y-pad)*z}px;width:{(c+2*pad)*z}px;height:{(d+2*pad)*z}px"></u></div></div>')
        for d, c in zip(("num", "named"), out):
            g = br.new_context(viewport={"width": width, "height": 400}, device_scale_factor=2).new_page(); g.set_content(f"""<style>*{{box-sizing:border-box;margin:0}}body{{background:#05060a;font:700 17px 'Hiragino Sans'}}main{{display:grid;grid-template-columns:repeat({cols},minmax(0,1fr));gap:14px;padding:16px;width:{width}px}}.c{{border:1px solid #30343c;border-radius:10px;padding:10px 14px 14px}}p{{display:flex;align-items:center;gap:10px;height:34px;margin-bottom:8px}}b{{min-width:30px;height:30px;border-radius:15px;font:800 16px/30px Helvetica;text-align:center;color:#000;background:{col}}}i{{font-style:normal;color:{col}}}span{{font-weight:500;font-size:14px;color:#c9ced6}}.v{{position:relative}}img{{display:block}}u{{position:absolute;border:2px solid {col};border-radius:6px}}</style><main>{"".join(c)}</main>"""); g.wait_for_timeout(200); g.locator("main").screenshot(path=str(OUT / d / f"{name}.png")); g.context.close()
        keys = list(dict.fromkeys(i[0] for i in items)); shots[name] = {"title": TITLE[name], "keys": keys, "labels": {str(BY[k]["n"]): BY[k]["rec"] for k in keys}}; print(name, [BY[k]["n"] for k in keys])
    if go("pc-8"):  # 畳んだ右パネル。赤い輪は黄の輪を上書きするので 2 つの状態を撮る
        items = []
        for cap, how in (("許可待ちがある時: 赤い輪", True), ("まだ見ていない Bot の知らせがある時: 黄の輪", "unread")):
            pg = page(1000, 700, extra=how); pg.wait_for_function("document.querySelector('#ctoggle').classList.contains('unread')"); pg.locator("#ctoggle").click(); pg.mouse.move(400, 690); pg.wait_for_timeout(600)
            t = pg.evaluate("[...['#ctoggle','#chat']].map(s=>{const r=document.querySelector(s).getBoundingClientRect();return [r.left,r.top,r.width,r.height]})"); print(t, pg.evaluate("[getComputedStyle(document.querySelector('#ctoggle')).boxShadow,getComputedStyle(document.querySelector('#ctoggle'),'::before').content,document.querySelector('#ctoggle').className]"))
            b = t[0]; items.append(("toggle", cap, pg.screenshot(), (1000 - 560, 0, 560, 118), b, 6))
        cells("pc-8", 1, 900, 1.5, items)
    if go("pc-9"):  # 送信先リストの行の頭の字。『🤖』は Bot のタブ、『Codex:』はメインに出る。見本はこの絵だけに足す
        put(20, "c0de0000-0000-4000-8000-000000000001", None, "/work/sample-site", "見出しの大きさをそろえました。\n\n話題: 見出しの大きさ\n終了: OK", "見出しの大きさをそろえて", agent_kind="codex")
        for m, k, n, t in ((10, 2, "見本の係", "表の順番を直しました。"), (18, 3, "資料の係", "写しを 3 部作りました。")):
            put(m, f"8888888{k}-0000-4000-8000-00000000000{k}", None, "/work/bot", f"{t}\n\n話題: {t}\n終了: OK", "お願いします", orca_bot={"id": f"1111111{k}-1111-4111-8111-111111111111", "name": n, "chat": f"2000000{k}-2222-4222-8222-222222222222", "home": "/work/bot"})
        items = []; few = lambda rows: [r for r in rows if not any(x in r["session"] for x in ("p4", "p5", "p6"))]  # 動いている端末が 5 つ以上だと PC の一覧に Codex の行が入らない
        for cap, url, word in (("送信先リスト (サイドバータブが『Bot』の時)", "/?mode=bots", "🤖 見本の係:"), ("送信先リスト (サイドバータブが『会話』の時)", "/", "Codex:")):
            pg = page(1700, 960, extra=few, url=url); pg.mouse.move(700, 900); r = pg.evaluate("""(w) => { for (const el of document.querySelectorAll('#cchips .chip > span')) { const t = el.firstChild, i = t?.data?.indexOf(w) ?? -1; if (i !== 0) continue; const q = document.createRange(); q.setStart(t, 0); q.setEnd(t, w.length); const r = q.getBoundingClientRect(), c = document.querySelector('#chat').getBoundingClientRect(), f = document.querySelector('#cchips').getBoundingClientRect(); return { r: [r.left, r.top, r.width, r.height], c: [c.left, c.width, f.bottom], text: document.querySelector('#cchips').innerText }; } }""", word)
            assert r, (word, pg.inner_text("#cchips")); print(word, r); items.append(("agent", cap, pg.screenshot(), (r["c"][0], 0, r["c"][1], 190), r["r"], 2))
        cells("pc-9", 2, 1100, 1.6, items)
    if go("cut-1"):  # 『札』と呼ばれる 14 種だけ。各絵の中の部品を切り出して並べる
        import PIL.Image as I
        FROM = {"pc-1": "choice", "sp-1": "chip mbot", "pc-5": "pic rpic", "pc-6": "agent", "pc-2": "badge pinpk", "pc-17": "sidetab tabnum spin quote", "pc-4": "workerok answer"}; at = {k: n for n, v in FROM.items() for k in v.split()}
        if lack := [n for n in sorted(FROM) if not (RAW / f"{n}.json").exists()]: sys.exit(f"cut-1 は先に撮った絵から切り出す。足りない絵と続けて撮る: sh tools/glossary/all.sh {' '.join(lack)} cut-1")
        keys = [p["key"] for p in PARTS if p["fuda"]]; assert set(keys) == set(at), set(keys) ^ set(at)
        PAD = {"tabnum": (66, 10, 10, 10), "badge": (24, 10, 190, 10), "pinpk": (10, 12, 84, 40), "agent": (10, 12, 230, 12), "workerok": (230, 14, 8, 14)}; cells = [[], []]
        for i, k in enumerate(keys):
            x, y, w, h = json.loads((RAW / f"{at[k]}.json").read_text())[k]; l, t, r, b = PAD.get(k, (12, 12, 12, 12)); im = I.open(RAW / f"{at[k]}.png"); X, Y = max(0, x - l), max(0, y - t)
            c = im.crop((int(X * 2), int(Y * 2), int(min(im.width, (x + w + r) * 2)), int(min(im.height, (y + h + b) * 2)))); f = io.BytesIO(); c.save(f, "PNG"); cw, ch = c.width / 2, c.height / 2; z = min(1.5, 384 / cw, 190 / ch); col = COL[i % 8]
            for j in (0, 1):
                cells[j].append(f'<div class="c"><p><b style="background:{col}">{BY[k]["n"]}</b>{f"<i style=color:{col}>{BY[k]['rec']}</i>" if j else ""}</p><div class="v" style="width:{cw*z}px;height:{ch*z}px"><img src="data:image/png;base64,{base64.b64encode(f.getvalue()).decode()}" style="width:100%;height:100%"><u style="left:{(x-X-2)*z}px;top:{(y-Y-2)*z}px;width:{(w+4)*z}px;height:{(h+4)*z}px;border-color:{col}"></u></div></div>')
        for d, c in zip(("num", "named"), cells):
            g = br.new_context(viewport={"width": 1320, "height": 400}, device_scale_factor=2).new_page(); g.set_content(f"""<style>*{{box-sizing:border-box;margin:0}}body{{background:#05060a;font:700 17px 'Hiragino Sans'}}main{{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px;padding:16px;width:1320px}}.c{{border:1px solid #30343c;border-radius:10px;padding:10px 14px 14px;min-height:96px}}p{{display:flex;align-items:center;gap:10px;height:34px;margin-bottom:8px}}b{{min-width:30px;height:30px;border-radius:15px;font:800 16px/30px Helvetica;text-align:center;color:#000}}i{{font-style:normal}}.v{{position:relative}}img{{display:block}}u{{position:absolute;border:2px solid;border-radius:5px}}</style><main>{"".join(c)}</main>"""); g.wait_for_timeout(200); g.locator("main").screenshot(path=str(OUT / d / "cut-1.png")); g.context.close()
        shots["cut-1"] = {"title": TITLE["cut-1"], "keys": keys, "labels": {str(BY[k]["n"]): BY[k]["rec"] for k in keys}}; print("cut-1", [BY[k]["n"] for k in keys])
    J.write_text(json.dumps(shots, ensure_ascii=False, indent=1)); [(RAW / f"text-{n}.txt").write_text("\n".join(texts)) for n in only]
