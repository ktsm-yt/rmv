#!/usr/bin/env python3
"""見本データで rmv を立ち上げ、画面の型ごとに『動かない HTML』を書き出す (tenaoshi bake の入力)。open.sh から呼ぶ。
usage: uv run --with playwright python screens.py <rmv の木> <出力 dir> [記録 (sp,pc,etc,full,set,side か sp-A の形、カンマ区切り)]
rmv の本物の state・Orca・herdr には触らない (一時 dir と stub、空いた port)。index.html の中身は読まず、ブラウザ越しにボタンを押して状態を作る。
押せなかった操作は止めずに screens.json の missed に残す (ボタンの名前を変えたら SCREENS の表も直す)。"""
import datetime as dt, json, os, socket, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path
from playwright.sync_api import sync_playwright

root, out = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve()
out.mkdir(parents=True, exist_ok=True)
# SCREENS_NOW (ISO の日時) で見本データの時刻とページの時計を固定する。前と後を見比べる時は、直前に取った今の時刻を両方に渡す (許可待ちは server の時計で 30 分過ぎると消える)
NOW = dt.datetime.fromisoformat(os.environ["SCREENS_NOW"]).astimezone() if os.environ.get("SCREENS_NOW") else dt.datetime.now().astimezone()
MOB = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36"

REPLY = """1\\. 設定画面の色を二案作る依頼でした。案 A と案 B を作り、どちらも試験は通っています。

2\\. 違いは見出しの色と余白だけです。

| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |
|---|---|---|---|---|---|---|---|
| A | 濃い見出し | ■■■■□ | ■■■■□ | ○ | ○ | S | 暗い背景で読める |
| B | 薄い見出し | ■■■■■ | ■■□□□ | ○ | △ | B | 明るい背景向け |

3\\. 流れは次のとおりです。

```mermaid
flowchart LR
  A[依頼] --> B[案を作る] --> C[選ぶ] --> D[反映]
```

ⅰ 🟢 試験 12 件は通過
ⅱ 🟡 スマホの幅は未確認
ⅲ 見本の置き場は `/work/sample-app/docs/color.md`

```bash
cd /work/sample-app && bun test
```

**決めること**
ⅰ 設定画面の色: 案 A (推奨) / 案 B

話題: 見本アプリの設定画面の色を決める
終了: NG (決めること待ち)"""

SESS = [("term_a", "aaaaaaaa", "/work/sample-app", "設定画面の色を二案作って"), ("term_b", "bbbbbbbb", "/work/sample-app", "帳票の並びを日付順に直して"),
        ("term_c", "cccccccc", "/work/sample-site", "トップの文言を見直して"), ("term_d", "dddddddd", "/work/sample-site", "問い合わせの宛先を替えて"),
        ("term_e", "eeeeeeee", "/work/notes", "先週の議事録をまとめて"), ("term_f", "ffffffff", "/work/notes", "面談の準備メモを作って"),
        ("term_g", "99999999", "/work/tools", "バックアップの時刻を 21 時に"), ("term_h", "88888888", "/work/tools", "古い枝を片付けて")]

with tempfile.TemporaryDirectory(prefix="rmv-screens-") as tmp:
    T = Path(tmp); S = T / "state"; H = S / "history"
    for d in (H, S / "prompt", S / "perm"): d.mkdir(parents=True)
    at = lambda m: (NOW - dt.timedelta(minutes=m)).isoformat(timespec="seconds")
    def put(m, sid, term, cwd, text, prompt=None):
        name = f"{(NOW - dt.timedelta(minutes=m)).strftime('%Y%m%dT%H%M%S000')}-{sid}.md"
        meta = {"session_id": sid, "ts": at(m), "name": name, "cwd": cwd, "terminal": term, **({"prompt": prompt} if prompt else {})}
        (H / name).write_text(text); (H / (name[:-3] + ".json")).write_text(json.dumps(meta))
    for i, (term, sid, cwd, prompt) in enumerate(SESS):
        for j in range(3): put(200 - i * 20 + j * 5 if i else 30 - j * 10, sid, term, cwd, REPLY if (i, j) == (0, 2) else f"1\\. {prompt} の途中報告 {j + 1} です。\n\n2\\. 見本の段です。\n\n話題: {prompt}\n終了: OK", prompt if j == 0 else None)
    (S / "prompt/term_b.json").write_text(json.dumps({"prompt": "帳票の並びを日付順に直して", "ts": at(2), "session_id": "bbbbbbbb", "cwd": "/work/sample-app", "terminal": "term_b", "waiting": True}))
    (S / "perm/term_b.json").write_text(json.dumps({"id": "p1", "tool": "Bash", "detail": "bun test --filter report", "ts": at(1), "session_id": "bbbbbbbb", "cwd": "/work/sample-app", "terminal": "term_b"}))
    (S / "prompt/term_c.json").write_text(json.dumps({"prompt": "トップの文言を見直して", "ts": at(3), "session_id": "cccccccc", "cwd": "/work/sample-site", "terminal": "term_c", "waiting": True}))
    (S / "notice-seen.json").write_text(json.dumps({"since": 0, "seen": {}}))
    def stub(name, body): p = T / name; p.write_text(f"#!{sys.executable}\nimport json, sys\na = sys.argv[1:]\n{body}"); p.chmod(0o700); return str(p)
    handles = [s[0] for s in SESS]
    orca = stub("orca", f"handles = {handles!r}\n" + '''
if a[:2] == ["terminal", "list"]: r = {"terminals": [{"handle": h, "connected": True, "writable": True, "title": "claude"} for h in handles]}
elif a[:3] == ["bot", "item", "list"]: r = {"items": []}
elif a[:2] == ["worktree", "list"]: r = {"worktrees": [{"path": p} for p in ("/work/sample-app", "/work/sample-site", "/work/notes", "/work/tools", "/work/sample-app/.worktrees/report-order", "/work/blog", "/work/infra")]}
else: r = {"workers": [], "agents": [], "events": []}
print(json.dumps({"ok": True, "result": r}))
''')
    herdr = stub("herdr", 'print(json.dumps({"result": {"panes": [], "agents": [], "tabs": []}}))\n')
    no = stub("no", "sys.exit(1)\n")
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    assert port not in (4310, 4311)
    env = {"PATH": os.environ["PATH"], "HOME": tmp, "RMV_STATE_DIR": str(S), "RMV_PORT": str(port), "RMV_ORCA_BIN": orca, "RMV_HERDR_BIN": herdr,
           "RMV_PROJECTS_DIR": f"{tmp}/p", "RMV_SESSIONS_DIR": f"{tmp}/s", "RMV_CC_SETTINGS": f"{tmp}/n.json", "RMV_ORCA_BOTS_DIR": f"{tmp}/bots",
           "RMV_TTS_KEYCHAIN_SERVICE": "rmv-screens-none", "RMV_VOICEVOX_URL": "http://127.0.0.1:9", "RMV_GHOSTEX_STATUS_DIR": f"{tmp}/g",
           **{f"RMV_{k}_BIN": no for k in ("CODEX", "OPEN", "OSASCRIPT", "PBCOPY", "PBPASTE", "PS")}}
    p = subprocess.Popen(["bun", "run", str(root / "server.ts")], env=env, cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    B = f"http://127.0.0.1:{port}"
    print(f"見本の server: {B} (state: {S})", file=sys.stderr)
    try:
        for _ in range(100):
            if p.poll() is not None: sys.exit("server が起動しなかった: " + p.stderr.read().decode()[-400:])
            try: urllib.request.urlopen(B + "/history", timeout=5).read(); break
            except OSError: time.sleep(.1)
        else: sys.exit("server が応答しない")
        # 動かない HTML に固める: script を外し、同じ出どころの絵を data: にし、入力欄の値を属性へ写す
        FREEZE = r"""async (dark) => {
          for (const e of document.querySelectorAll('textarea')) e.textContent = e.value;
          for (const e of document.querySelectorAll('input')) e.setAttribute('value', e.value);
          for (const e of document.querySelectorAll('select')) [...e.options].forEach(o => o.toggleAttribute('selected', o.selected));
          for (const img of document.querySelectorAll('img[src]')) { try { const r = await fetch(img.src); const b = await r.blob(); img.src = await new Promise(ok => { const f = new FileReader(); f.onload = () => ok(f.result); f.readAsDataURL(b) }) } catch {} }
          const css = {}; for (const l of document.querySelectorAll('link[rel=stylesheet][href]')) { try { css[l.getAttribute('href')] = await (await fetch(l.href)).text() } catch {} }
          const d = document.documentElement.cloneNode(true);
          d.querySelectorAll('link[rel=stylesheet][href]').forEach(l => { const t = css[l.getAttribute('href')]; if (t == null) return; const s = document.createElement('style'); s.textContent = t; l.replaceWith(s) });
          d.querySelectorAll('script, link[rel=icon], link[rel=manifest], link[rel=modulepreload]').forEach(e => e.remove());
          d.querySelectorAll('style').forEach(s => { let t = s.textContent.replace(/@font-face\s*\{[^}]*url\(\/[^}]*\}/g, '');
            if (dark) t = t.replace(/@media\s*\(prefers-color-scheme:\s*dark\)/g, '@media all').replace(/@media\s*\(prefers-color-scheme:\s*light\)/g, '@media not all');
            s.textContent = t });
          if (dark) { const s = document.createElement('style'); s.textContent = ':root{color-scheme:dark}'; d.querySelector('head').append(s) }
          return '<!doctype html>\n' + d.outerHTML }"""
        PIN = "#reply .blk[data-pin] >> nth={} >> .num"
        note = lambda t: ("fill", "#reply .pin textarea, #pins textarea, #margin textarea", t)
        SP, PC = (390, 844, 1), (1280, 800, 0)
        # サイドチャットの画面だけ、/side の応答を見本に替える (本物は herdr か Rex の会話でしか開かない)。行メモのサイドボタンで開き、選択肢・ひとこと・返信を入れて、引用行・青行メモ・選んだ選択肢ボタンまで出す
        asked = {"parent": "aaaaaaaa", "n": 1, "made": at(8), "state": "live", "why": None, "queued": False}
        branch = {"nth": 1, "state": "live", "why": None, "sid": "side", "reply": None, "to": None, "replyTs": at(10), "replyHead": "設定画面の色を二案作る依頼でした。", "queue": [], "msgs": []}
        side = {"parent": "aaaaaaaa", "herdr": True, "rex": False, "canOpen": True, "limit": 15, "all": [], "branches": [
            {**branch, "n": 1, "made": at(8), "msgs": [{"name": "side-1.md", "ts": at(7), "prompt": "スマホの幅で崩れないか見て", "body": "1\\. 表の見出しが 2 行に折れます。\n\n**決めること**\nⅰ 折れる見出し: 短くする (推奨) / 字を小さく"}]},
            {**branch, "n": 2, "nth": 2, "made": at(6), "hand": True}]}
        SIDE = [("tap", PIN.format(1)), ("tap", ".pin .ps"), ("tap", "#spanel .a .choice"), ("tap", "#spanel .choices .addc.show"),
                ("fill", "#spanel .spin textarea", "見出しだけでよい"), ("fill", "#spanel .si textarea", "表の幅も見て")]
        SCREENS = [  # (記録, key, 名前, 幅, 高さ, スマホ, 操作)
            ("sp", "A", "スマホ 1 列 · 開いた直後", *SP, []),
            ("sp", "B", "スマホ 1 列 · 送信欄を開く", *SP, [("tap", "#cto")]),
            ("sp", "C", "スマホ 1 列 · 送り先の一覧", *SP, [("tap", "#ptoggle")]),
            ("sp", "D", "スマホ 1 列 · 段に赤ペン", *SP, [("tap", PIN.format(1)), note("ここの余白を詰めたい")]),
            ("sp", "E", "スマホ 1 列 · 赤ペン欄", *SP, [("tap", PIN.format(0)), ("tap", PIN.format(1)), ("tap", "#dpen")]),
            ("sp", "F", "スマホ 1 列 · ☰ の一覧", *SP, [("tap", "#ptoggle"), ("tap", "#switch-view button:last-child")]),
            ("pc", "A", "PC 広い · 開いた直後", *PC, []),
            ("pc", "B", "PC 広い · 右の列を開く", *PC, [("tap", "#ptoggle:visible, #phead [data-view=main]")]),
            ("pc", "C", "PC 広い · ＋ の一覧", *PC, [("tap", "#newbtn")]),
            ("pc", "D", "PC 広い · 余白に赤ペン", 1600, 900, 0, [("tap", PIN.format(0)), note("見出しをもう少し小さく"), ("tap", PIN.format(1))]),
            ("pc", "E", "PC 広い · 送信欄を畳む", *PC, [("tap", "#ctoggle")]),
            ("pc", "F", "PC 広い · 列を左に置く", *PC, [("tap", "#ptoggle:visible, #phead [data-view=main]"), ("tap", "#pside")]),
            ("etc", "A", "スマホ 2 列 (開いた Fold)", 820, 900, 1, []),
            ("etc", "B", "スマホ 2 列 · 赤ペン欄", 820, 900, 1, [("tap", PIN.format(0)), ("tap", PIN.format(1))]),
            ("etc", "C", "PC 中 (幅 820)", 820, 800, 0, []),
            ("etc", "D", "PC 中 · 段に赤ペン", 820, 800, 0, [("tap", PIN.format(1)), note("ここを直したい")]),
            ("etc", "E", "PC 狭い (幅 640)", 640, 800, 0, []),
            ("etc", "F", "PC 細い (幅 400)", 400, 800, 0, []),
            ("full", "A", "返事の全文 · PC 広い", 1280, 1180, 0, []),
            ("full", "B", "返事の全文 · スマホ 1 列", 390, 1380, 1, []),
            ("set", "A", "設定 · PC", *PC, [("tap", "#settings-open")]),
            ("set", "B", "設定のクイックボタン · PC", *PC, [("tap", "#settings-open"), ("tap", "#key-open")]),
            ("set", "C", "設定 · スマホ 1 列", *SP, [("tap", "#ptoggle"), ("tap", "#settings-open")]),
            ("side", "A", "サイドチャット · PC 広い", 1600, 900, 0, SIDE),
            ("side", "B", "サイドチャット · スマホ 1 列", *SP, SIDE),
        ]
        only = set(sys.argv[3].split(",")) if len(sys.argv) > 3 else None
        dark = os.environ.get("SCREENS_LIGHT") != "1"
        # 画面の全要素の矩形と角丸 (DOM の順)。見た目で中身が替わる部品を比べる時は、送信先リスト・稼働リストの行とパネル入力欄の子孫を区別する
        RECTS = """() => [...document.querySelectorAll('*')].map(e => { const r = e.getBoundingClientRect(); return [e.tagName, e.id, r.x, r.y, r.width, r.height, getComputedStyle(e).borderRadius, !!e.parentElement?.closest('#cchips .chip, #tstat .trow'), e.matches('#tstat .lives'), !!e.parentElement?.closest('#cform'),
          !!e.closest('#tray, #margin, .pin, body.dsend #dock > :is(#ptoggle, #chead)'), !!e.parentElement?.closest('#proj'), e.matches('#chips button.chip:not(.mbot)')] })"""
        with sync_playwright() as pw:
            br = pw.chromium.launch(); res = []
            for rec, key, name, w, h, mob, steps in SCREENS:
                if only and rec not in only and f"{rec}-{key}" not in only: continue
                cx = br.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme="dark" if dark else "light", **({"user_agent": MOB, "has_touch": True, "is_mobile": True} if mob else {}))
                cx.route("**/*", lambda q: q.continue_() if q.request.url.startswith(B) or "jsdelivr" in q.request.url else q.abort())
                if rec == "side":
                    cx.route("**/side?*", lambda q: q.fulfill(json=side))
                    cx.route("**/side/*", lambda q: q.fulfill(json=asked))
                pg = cx.new_page(); errs = []; pg.on("pageerror", lambda e: errs.append(str(e)))
                if os.environ.get("SCREENS_NOW"): pg.clock.set_fixed_time(NOW)
                pg.goto(f"{B}/?s=term_a"); pg.wait_for_selector("#reply .blk", state="attached"); pg.wait_for_timeout(1500)
                missed = []
                for st in steps:
                    try:
                        loc = pg.locator(st[1]).first
                        if st[0] == "fill": loc.fill(st[2], timeout=5000)
                        elif mob: loc.tap(timeout=5000)
                        else: loc.click(timeout=5000)
                    except Exception as e: missed.append(f"{st[0]} {st[1]}")
                    pg.wait_for_timeout(350)
                # タップの色が段に残っている間は、同じ木を 2 回撮っても画素が揃わない。
                pg.wait_for_timeout(1000 if mob and steps else 300)
                # 図の描画中にも一時的な div の中に SVG がある。完成して pre の直下に移るまで待つ。
                if pg.evaluate("!!window.mermaid"):
                    pg.wait_for_selector("#reply pre.mermaid > svg", state="attached", timeout=15000)
                cls = pg.evaluate("() => [document.documentElement.className, document.body.className]")
                d = out / rec; d.mkdir(exist_ok=True)
                frozen = pg.evaluate(FREEZE, dark)
                if '--ic-send:' not in frozen: errs.append("固めた HTML に look-new.css が埋め込まれていない (CSS の取得に失敗)")
                (d / f"{key}.html").write_text(frozen); pg.screenshot(path=str(d / f"{key}-live.png"), animations="disabled")
                (d / f"{key}-rects.json").write_text(json.dumps(pg.evaluate(RECTS)))
                res.append({"rec": rec, "key": key, "name": name, "w": w, "h": h, "class": cls, "missed": missed, "errors": errs})
                if (rec, key) == ("sp", "B") and os.environ.get("SCREENS_SENDING") == "1":
                    # look-screens 用。通常の見本を保存してから、応答を返す前の右パネルも残す。
                    held = []
                    pg.route(B + "/send", lambda route: held.append(route))
                    pg.locator("#ctext").fill("見本の送信")
                    with pg.expect_request(B + "/send"):
                        pg.locator("#csend").tap()
                    pg.wait_for_selector('#csend[aria-busy="true"]')
                    (d / "B-sending.html").write_text(pg.evaluate(FREEZE, dark))
                    route, = held
                    assert route.request.method == "POST" and route.request.post_data_json["text"] == "見本の送信"
                    route.fulfill(json={})
                if (rec, key) == ("pc", "E"):
                    # 本文エリアの内側からサイドチャットに使える余白を測る。入れ替え後の #side 自体は広がる。
                    res[-1]["sideWidth"] = pg.eval_on_selector("main", """main => {
                      const css = getComputedStyle(main), zoom = parseFloat(document.documentElement.style.zoom) || 1;
                      const width = main.getBoundingClientRect().width / zoom * main.clientWidth / main.offsetWidth;
                      return width - parseFloat(css.paddingLeft) - parseFloat(css.paddingRight)
                        - parseFloat(css.getPropertyValue('--measure')) + 20;
                    }""")
                cx.close()
            # 見本 (UI 刷新の design-system。git に無いので場所を env で受ける)。渡された時だけ、色の対応を見比べる 3 枚を撮る (大きさは見本の catalog.js)
            if os.environ.get("RMV_DESIGN_DIR"):
                frame = Path(os.environ["RMV_DESIGN_DIR"]).resolve() / "frame.html"
                (out / "design").mkdir(exist_ok=True)
                for fk, w, h in (("pcA", 1280, 800), ("spB", 390, 844), ("etcB", 820, 900)):
                    cx = br.new_context(viewport={"width": w, "height": h}, device_scale_factor=2, color_scheme="dark"); pg = cx.new_page()
                    pg.goto(f"{frame.as_uri()}#{fk}"); pg.wait_for_timeout(800); pg.screenshot(path=str(out / "design" / f"{fk}.png"), animations="disabled"); cx.close()
            br.close()
        (out / "screens.json").write_text(json.dumps(res, ensure_ascii=False, indent=1))
        for r in res: print(r["rec"], r["key"], r["name"], "|", *r["class"], "| 外れた操作:", r["missed"] or "無し", "| エラー:", len(r["errors"]))
    finally:
        p.terminate()
