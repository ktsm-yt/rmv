#!/usr/bin/env bash
# orca-notice.test.sh から、許可まわり (知らせを開いている間は y で許可しない・許可中・409・Bot許可ボタン・作業役の行の y) と /notice/seen の Origin 403 だけを分けた (毎回の CI で回す小さい束)。
# 準備 (Orca の stub・server の起こし方・場面) は orca-notice.test.sh と同じ。知らせの行・画面の確かめは orca-notice.test.sh
# 実行: bash test/orca-notice-perm.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> でスマホ 1 列の許可待ちがある時の画面を png に残す)
# 対照: RMV_SERVER=<旧 server.ts> で server の項目、RMV_DIR=<旧 index.html を置いた dir> で画面の項目が落ちる
set -eu
A="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
uv run --quiet --with playwright python - "$A" <<'PY'
import datetime as dt, json, os, re, socket, subprocess, sys, tempfile, time, urllib.request, urllib.error
from pathlib import Path
from playwright.sync_api import sync_playwright
root = Path(sys.argv[1]); server = os.environ.get("RMV_SERVER", str(root / "server.ts"))
n = fail = 0
shots = os.environ.get("SHOTS")
def check(label, ok, got=""):
    global n, fail
    n += 1; fail += not ok
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {str(got)[:300]})"), flush=True)
BOT = "11111111-1111-4111-8111-111111111111"
CHAT = lambda k: f"{20000000 + k}-2222-4222-8222-222222222222"
UID = lambda k: f"{30000000 + k}-3333-4333-8333-333333333333"
NOW = time.time()
ms = lambda ago: int((NOW - ago) * 1000)
with tempfile.TemporaryDirectory(prefix="rmv-notice-") as tmp:
    tmp = Path(tmp); state = tmp / "state"; hist = state / "history"; hist.mkdir(parents=True)
    (state / "config.json").write_text(json.dumps({"noticeBot": "Manager"}))  # 知らせの Bot は設定から (既定は無し)。下の RMV_NOTICE_BOT="" は空の環境変数がこれに勝つのを見る
    def reply(ago, chat, body, bot="Manager"):
        t = dt.datetime.fromtimestamp(NOW - ago).astimezone(); name = f"{t.strftime('%Y%m%dT%H%M%S000')}-{chat[:8]}-bot.md"
        (hist / name).write_text(body); (hist / (name[:-3] + ".json")).write_text(json.dumps({"session_id": f"s-{chat[:8]}", "ts": t.isoformat(timespec="seconds"), "name": name, "cwd": "/work/bot", "orca_bot": {"id": BOT, "name": bot, "chat": chat, "home": "/work/bot"}}))
        return name
    fix = {"mode": "ok", "items": [], "events": {}, "terminals": []}
    def put():
        (tmp / "fix.new").write_text(json.dumps(fix)); (tmp / "fix.new").rename(tmp / "fix.json")
    def item(k, status, ago, chat, actor="bot", comment="", question=None, closed_by_chat=None, title=None):
        eid = f"e{k}{int(ago)}"
        fix["items"] = [i for i in fix["items"] if i["number"] != k] + [{"uid": UID(k), "number": k, "title": title or f"見本 {k}", "status": status, "chat": {"id": chat}, "question": {"eventId": eid + "q", "text": question} if question else None, "closeNote": None, "lastEventId": eid, "snoozedUntil": None, "updatedAt": ms(ago), "closedAt": ms(ago) if status in ("done", "canceled") else None}]
        a = {"kind": actor, "chatId": closed_by_chat or chat}
        fix["events"][str(k)] = [{"id": eid + "q", "kind": "commented", "actor": {"kind": "bot"}, "data": {"text": comment}, "at": ms(ago)}, {"id": eid, "kind": "status", "actor": a, "data": {"from": "in_progress", "to": status}, "at": ms(ago)}]
        put()
    stub = tmp / "orca"
    stub.write_text(f"#!{sys.executable}\n" + '''
import json, os, sys, time
from pathlib import Path
d = Path(__file__).parent; f = json.loads((d / "fix.json").read_text()); a = sys.argv[1:]
ok = lambda r: print(json.dumps({"ok": True, "result": r}))
if a[:2] == ["bot", "item"]:
    with (d / "calls").open("a") as c: c.write(json.dumps([a, sorted(k for k in os.environ if k.startswith("ORCA_")), os.getcwd()]) + "\\n")
    if f["mode"] == "error": sys.exit(1)
    if f["mode"] == "slow": time.sleep(20)
    if f["mode"] == "bad": print("{"); sys.exit(0)
    if a[2] == "list":
        st = a[a.index("--status") + 1].split(","); ok({"items": [i for i in f["items"] if i["status"] in st]})
    elif f["mode"] == "noshow": sys.exit(1)
    else:
        ev = f["events"][a[3]]; after = a[a.index("--after") + 1] if "--after" in a else None
        if len(ev) > 50 and not after: ok({"events": ev[:50], "nextCursor": ev[49]["id"]})
        else: ok({"events": ev[50:] if after else ev})
elif a[:2] == ["orchestration", "inbox"]: # 頼んだ会話を引く。inbox_fail の会話は失敗させる (f["mode"] とは別)
    chat = a[a.index("--terminal") + 1].split(":", 1)[1]
    with (d / "icalls").open("a") as c: c.write(json.dumps([chat, sorted(k for k in os.environ if k.startswith("ORCA_")), os.getcwd(), a]) + "\\n")
    if chat in f.get("inbox_fail", []): sys.exit(1)
    m = f.get("inbox", {}).get(chat, []); ok({"messages": m, "count": len(m)})
elif a[:2] == ["orchestration", "worker-list"]: ok({"workers": []})
elif a[:2] == ["agent", "list"]: ok({"agents": []})
elif a[:2] == ["terminal", "send"]: # 端末に打った字を残す (許可の y がどの端末に届いたかを見る、item 276)
    with (d / "sends").open("a") as c: c.write(json.dumps(a) + "\\n")
    ok({"terminals": f["terminals"]}) # 応答は今までの else と同じ
else: ok({"terminals": f["terminals"]})
'''); stub.chmod(0o700)
    put()
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    proc = None
    def start(extra={}):
        global proc
        if proc: proc.terminate(); proc.wait()
        env = {"PATH": os.environ["PATH"], "HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_PORT": str(port), "RMV_ORCA_BIN": str(stub), "RMV_HERDR_BIN": "/usr/bin/false", "RMV_PS_BIN": "/usr/bin/false", "RMV_LIVE_TTL_MS": "0", "RMV_NOTICE_TTL_MS": "0", "ORCA_AGENT_SESSION_ID": "x", **extra}
        proc = subprocess.Popen(["bun", "run", server], env=env, stdout=open(tmp / "log", "a"), stderr=subprocess.STDOUT)
        for _ in range(200):
            try: urllib.request.urlopen(url + "/favicon.png", timeout=1).read(); return
            except OSError: time.sleep(.05)
        raise SystemExit("server が起きない")
    def rows(): # 1 回目で裏の取り直しが走り、後の回で出る
        for _ in range(4): r = json.load(urllib.request.urlopen(urllib.request.Request(url + "/history", headers={"x-rmv-notices": "1"}), timeout=9)); time.sleep(.35)
        return r
    def notes(): return {e["notice"]["number"]: e for e in rows() if e["name"].startswith("botitem-")}
    def body(e):
        try: return urllib.request.urlopen(url + "/history/" + e["name"]).read().decode()
        except (urllib.error.HTTPError, TypeError): return ""
    def seen(e, origin=url):
        q = urllib.request.Request(url + "/notice/seen", data=json.dumps({"name": e["name"]}).encode(), headers={"content-type": "application/json", **({"origin": origin} if origin else {})}, method="POST")
        try: return urllib.request.urlopen(q).status
        except urllib.error.HTTPError as x: return x.code
    calls = lambda: [json.loads(l) for l in (tmp / "calls").read_text().splitlines()] if (tmp / "calls").exists() else []
    try:
        # 4 済み: Origin 違い・無しは 403。完了の知らせ 1 件 (orca-notice.test.sh の 2 の item 2 と同じ形) に当てる
        (state / "notice-seen.json").write_text(json.dumps({"since": ms(9000), "seen": {}}))
        reply(390, CHAT(5), "返事 2"); item(2, "done", 400, CHAT(2), comment="閉じた時の一言 2", closed_by_chat=CHAT(5))
        start(); N = notes()
        check("Origin 違い・無しは 403", bool(N) and seen(N[2], "http://evil.example") == 403 and seen(N[2], None) == 403 and 2 in notes()) # 403 の後も未読のまま (元は orca-notice の次の『書けない時は 500 で、未読のまま残る』が拾っていた)
        # 9 画面の場面 (orca-notice.test.sh の 9 と同じ)
        def say(ago, sid, repo, body, terminal=None, prompt="見本の依頼"): # 端末の会話の返事
            t = dt.datetime.fromtimestamp(time.time() - ago).astimezone(); name = f"{t.strftime('%Y%m%dT%H%M%S000')}-{sid}.md"
            (hist / name).write_text(body); (hist / (name[:-3] + ".json")).write_text(json.dumps({"session_id": sid, "ts": t.isoformat(timespec="seconds"), "name": name, "cwd": f"/work/{repo}", "terminal": terminal, "prompt": prompt}))
        ANDROID = "Mozilla/5.0 (Android 16; Mobile; rv:140.0) Gecko/140.0 Firefox/140.0"
        CLOSED = """(() => { const v = (q) => [...document.querySelectorAll(q)].filter((e) => e.checkVisibility()), h = (q) => document.querySelector(q).getBoundingClientRect().height, cs = getComputedStyle(document.querySelector('#chat'));
          return { notes: v('#tstat .note').length, perms: v('#tstat .trow.perm').length, tstat: document.querySelector('#tstat').checkVisibility(), gap: Math.round(h('#chat') - h('#dock') - parseFloat(cs.paddingTop) - parseFloat(cs.paddingBottom) - parseFloat(cs.borderTopWidth)), wait: +(document.querySelector('#dwait').textContent.match(/待ち\\s*(\\d+)/)?.[1] ?? 0), closed: document.body.classList.contains('chat-closed') }; })()"""
        def openp(): # スマホ 1 列で下の欄が閉じていたら、帯の送り先を押して開く (知らせの行は開いている間だけ出る)
            if g.evaluate("document.documentElement.classList.contains('mob') && !document.documentElement.classList.contains('split') && document.body.classList.contains('chat-closed')"): g.locator("#chead").click(timeout=2000); g.wait_for_timeout(300)
        def scene(pin=True):
            """作り物の場面: 開いている会話 2 つ + 閉じた usher の会話、Manager の判断待ち 1・完了 1"""
            global NOW
            NOW = time.time()
            if proc: proc.terminate(); proc.wait()
            for f in hist.glob("*"): f.unlink()
            (state / "notice-seen.json").write_text(json.dumps({"since": ms(9000), "seen": {}}))
            fix.update(items=[], events={}, terminals=[{"handle": h, "connected": True, "writable": True, "title": "✳ claude"} for h in ("term_a", "term_b")])
            say(1500, "cccccccc", "usher", "1\\. 閉じた usher の会話です。", "term_gone"); say(1200, "aaaaaaaa", "sample-app", "1\\. 固定する会話の返事です。\n\nⅰ 項目", "term_a")
            say(300, "bbbbbbbb", "sample-site", "1\\. ひとつ前の返事です。", "term_b"); say(240, "bbbbbbbb", "sample-site", "1\\. 表示中の返事です。\n\n2\\. 二つ目の段です。", "term_b")
            reply(590, CHAT(21), "判断待ちの返事の本文\n\nⅰ 項目\n\n| 案 | 内容 |\n|---|---|\n| A | 青 |"); item(21, "needs_you", 600, CHAT(21), question="色はどちらにしますか", title="sample-app: design settings color を 2 案から決める")
            reply(390, CHAT(22), "完了の返事の本文"); item(22, "done", 400, CHAT(22), title="sample-site: 並びを直す")
            start()
        with sync_playwright() as pw:
            b = pw.chromium.launch()
            # 画面の部品 (orca-notice.test.sh では 3 幅の for の中)
            def until(js, sec=8): # 画面は 2 秒ごとに読む
                try: g.wait_for_function(js, timeout=sec * 1000); return True
                except Exception: return False
            def tap(k): # k 番の item の行を押す (スマホ 1 列は下の欄を開いてから。畳んだ知らせは開いてから)
                openp()
                if g.evaluate("document.querySelector('#tstat [data-more]')?.textContent.startsWith('▼') ?? false"): g.locator("[data-more]").click(timeout=2000); until("document.querySelector('#tstat [data-more]')?.textContent.startsWith('▲')", 5)
                try: g.locator(f'[data-note="botitem-{UID(k)}"]').click(timeout=2000); g.wait_for_timeout(500); return True
                except Exception: return False
            has = lambda t: f"document.querySelector('#reply').innerText.includes({json.dumps(t)})"
            # y = 許可。知らせを開いている間は、別の会話の許可待ちを許可しない (ボタンは押せる)
            def perm_file(pid): (state / "perm").mkdir(exist_ok=True); (state / "perm/term_b.json").write_text(json.dumps({"id": pid, "tool": "Bash", "detail": "見本", "ts": dt.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": "term_b"}))
            for pin in ("term_a", None):
                at = f"送り先の固定{'あり' if pin else 'なし'}: "; scene(); perm_file("perm1")
                c = b.new_context(viewport={"width": 1280, "height": 800}); g = c.new_page(); ap = []
                if pin: c.add_init_script(f"localStorage.setItem('rmx.chat.pin', JSON.stringify({{'': '{pin}'}}))")
                g.route("**/approve", lambda r: (ap.append(r.request.post_data), r.fulfill(status=200, body="{}"))); g.goto(url + (f"/?s={pin}" if pin else ""))  # 選んだ会話は ?s= がある間だけ残る
                try:
                    g.wait_for_selector("[data-approve]", timeout=12000); g.wait_for_selector("[data-more]", timeout=12000)
                    tap(21); until(has("色はどちらにしますか")); g.wait_for_timeout(2500); g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(400); n1 = len(ap)
                    g.locator("[data-approve]").click(); g.wait_for_timeout(400); n2 = len(ap)
                    perm_file("perm2") # 次の許可待ちが来た形: 押した id は 2 回目を送らない (rmv-b5d) ので、y が効くかは別の id で見る
                    tap(21); g.wait_for_timeout(2500); g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(400)
                    check(at + "知らせを開いている間は y で許可せず、行のボタンと、閉じた後の y は効く", (n1, n2, len(ap)) == (0, 1, 2), (n1, n2, len(ap)))
                except Exception as e: check(at + "y", False, repr(e))
                c.close(); (state / "perm/term_b.json").unlink()
            # 許可を押した後の出し方 (rmv-b5d、問い 4-B): すぐ行ごと薄くし、応答の前に描き直しても同じ許可を送り直さない。409 は理由を出して元に戻す
            scene(); perm_file("perm3"); c = b.new_context(viewport={"width": 1280, "height": 800}); g = c.new_page(); ap, held = [], []
            g.route("**/approve", lambda r: (ap.append(1), held.append(r))); g.goto(url)
            ROW = "(() => { const b = document.querySelector('[data-approve]'), r = b?.closest('.trow'); return b && [b.textContent, b.disabled, r.classList.contains('sent'), +getComputedStyle(r).opacity < 1]; })()"
            try:
                g.wait_for_selector("[data-approve]", timeout=12000); g.locator("[data-approve]").click(); until(f"((r) => r?.[0] === '許可中…' && r[3])({ROW})", 0.3); s1 = g.evaluate(ROW) # 押した直後の描き直しを見る: 上限を 2 秒ごとの読み直しより短くする
                g.locator("#tstat .trow.perm span").click(); g.wait_for_timeout(300) # 状態行を押すと #tstat を描き直す (応答はまだ返していない)
                g.locator("[data-approve]").click(force=True); g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(400); s2, n = g.evaluate(ROW), len(ap)
                held[0].fulfill(status=200, body="{}"); g.wait_for_timeout(400); s3 = g.evaluate(ROW)
                check("許可を押すとすぐ行が薄くなり『許可中…』、応答を待つ間に描き直し・タップ・y をしても送るのは 1 回、200 の後は『許可済み』で押せない", s1 == ["許可中…", True, True, True] and s2 == s1 and n == 1 and s3 == ["許可済み", True, True, True] and len(ap) == 1, (s1, s2, n, s3, len(ap)))
                g.unroute("**/approve"); ng = []; g.route("**/approve", lambda r: (ng.append(1), r.fulfill(status=409, body="端末で先に答えてあります"))); perm_file("perm4")
                g.wait_for_selector("[data-approve][data-id='perm4']", timeout=8000); g.locator("[data-approve]").click(); until(f"cmsg.textContent.includes('先に答えて') && (({ROW})?.[0]) === '許可y'", 0.4); s4 = g.evaluate(ROW); msg = g.evaluate("cmsg.textContent") # 同じ (断られた直後の描き直し)
                g.locator("[data-approve]").click(timeout=2000); g.wait_for_timeout(400)
                check("許可を断られた時 (409) は理由が出て、行は元の濃さの『許可』に戻り、押し直せる", s4 == ["許可y", False, False, False] and msg == "端末で先に答えてあります" and len(ng) == 2, (s4, msg, len(ng)))
            except Exception as e: check("許可を押した後の出し方", False, repr(e))
            c.close(); (state / "perm/term_b.json").unlink()
            # Orca の作業役の許可待ち (perm.orca、item 263): 『許可』ボタンを出さず『Bot許可』の札と作業フォルダの名前を出す。y を押しても /approve は飛ばない。印は /history の応答に足して作る
            def orca_hist(r):
                try: res = r.fetch(); rows = res.json()
                except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
                for e in rows:
                    if e.get("perm") and e["session"] == "term_b": e["perm"].update(orca=True, worker="lookdown")
                    if e["session"] == "term_b" and "can" in e: e["can"]["send"] = False # サーバーは作業役 (structworker_) の行の can.send を false にする
                r.fulfill(response=res, json=rows)
            scene(); perm_file("perm6"); c = b.new_context(viewport={"width": 1280, "height": 800}); g = c.new_page(); ap = []
            g.route("**/history", orca_hist); g.route("**/approve", lambda r: (ap.append(1), r.fulfill(status=200, body="{}"))); g.goto(url)
            try:
                g.wait_for_selector("#tstat .trow.orca", timeout=12000); g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(400)
                d = g.evaluate("(() => { const r = document.querySelector('#tstat .trow.orca'); return [document.querySelectorAll('[data-approve]').length, r.querySelector('em')?.textContent, r.querySelector('span').textContent]; })()")
                check("作業役の許可待ちは『許可』ボタンを出さず『Bot許可』の札と作業フォルダの名前を出し、y を押しても /approve を送らない", d == [0, "Bot許可", "作業役 lookdown · Bash 許可待ち · 見本"] and ap == [], (d, ap))
                g.locator("#tstat .trow.orca span").click(); g.wait_for_timeout(400) # 行を押して送り先にする
                o = g.evaluate("[csend.disabled, ctext.disabled, document.querySelector('#cattach').disabled, [...document.querySelectorAll('#cact .q, #cact .cpick')].every((e) => e.disabled)]")
                check("作業役の行を送り先にしても送信欄・送信・貼り付け・A/B/C などのボタンは押せない", o == [True, True, True, True], o)
            except Exception as e: check("作業役の許可待ち", False, repr(e))
            c.close(); (state / "perm/term_b.json").unlink()
            # 作業役 (term_b を作業役に見せる) と term_a の許可待ちが 1 つずつある時、作業役の行を選んで y を押しても term_a を許可しない (item 276)。/approve は作り物にせず server まで通す
            scene(); perm_file("perm7"); (state / "perm/term_a.json").write_text(json.dumps({"id": "perm8", "tool": "Bash", "detail": "別の端末", "ts": dt.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": "term_a"}))
            (tmp / "sends").unlink(missing_ok=True); c = b.new_context(viewport={"width": 1280, "height": 800}); g = c.new_page(); ap = []
            g.route("**/history", orca_hist); g.on("request", lambda r: r.url.endswith("/approve") and ap.append(r.post_data)); g.goto(url)
            try:
                g.wait_for_selector("#tstat .trow.orca", timeout=12000); g.wait_for_selector("[data-approve='term_a']", timeout=12000)
                g.locator("#tstat .trow.orca span").click(); g.wait_for_timeout(400); to = g.evaluate("chatTo()?.session")
                g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(1500)
                sends = (tmp / "sends").read_text().splitlines() if (tmp / "sends").exists() else []
                check("作業役と別の端末の許可待ちがある時、作業役の行を選んで y を押しても /approve を送らず、端末にも打たない", to == "term_b" and ap == [] and sends == [], (to, ap, sends))
            except Exception as e: check("作業役の行を選んだ y", False, repr(e))
            g.unroute_all(behavior="ignoreErrors"); c.close(); (state / "perm/term_b.json").unlink(); (state / "perm/term_a.json").unlink() # 送りかけの /history (orca_hist の r.fetch) が閉じた後に例外を出して試験全体を止めないように
            # 行を押さない順番: 作業役の返事を開いてから許可待ちが来る。開いた時の行は perm を持たないので、今の一覧を引き直して見る (item 276 直し 1)
            # ?s=term_b で開く形 (その会話が選んだ会話になる) と、追従したまま (一番新しい返事が作業役) の形の 2 つ
            for path, how in (("/?s=term_b", "?s= で開いた"), ("/", "追従したまま")):
                scene(); (tmp / "sends").unlink(missing_ok=True); c = b.new_context(viewport={"width": 1280, "height": 800}); g = c.new_page(); ap = []
                g.route("**/history", orca_hist); g.on("request", lambda r: r.url.endswith("/approve") and ap.append(r.post_data)); g.goto(url + path)
                try:
                    until(has("表示中の返事")); perm_file("perm9"); (state / "perm/term_a.json").write_text(json.dumps({"id": "perm10", "tool": "Bash", "detail": "別の端末", "ts": dt.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": "term_a"}))
                    g.wait_for_selector("#tstat .trow.orca", timeout=12000); g.wait_for_selector("[data-approve='term_a']", timeout=12000)
                    to = g.evaluate("[chatPin(), chatTo()?.session]"); g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(1500)
                    sends = (tmp / "sends").read_text().splitlines() if (tmp / "sends").exists() else []
                    check(f"{how}作業役の返事に許可待ちが来た時 (行は押さない)、y を押しても別の端末の許可待ちを送らない", to == ["term_b" if "?s=" in path else "", "term_b"] and ap == [] and sends == [], (to, ap, sends))
                except Exception as e: check(f"{how}作業役の返事での y", False, repr(e))
                g.unroute_all(behavior="ignoreErrors"); c.close(); (state / "perm/term_b.json").unlink(missing_ok=True); (state / "perm/term_a.json").unlink(missing_ok=True)
            # スマホ 1 列で下の欄を閉じている時: 許可待ちの行は残し、知らせの行だけ出さない
            scene(); perm_file("perm5"); c = b.new_context(viewport={"width": 360, "height": 780}, user_agent=ANDROID, has_touch=True, is_mobile=True); g = c.new_page(); g.goto(url)
            try:
                g.wait_for_selector("[data-approve]", timeout=12000); g.wait_for_selector("[data-more]", state="attached", timeout=12000); g.wait_for_timeout(300); d = g.evaluate(CLOSED)
                if shots: g.screenshot(path=f"{shots}/4-closed-perm.png")
                check("スマホ 1 列で閉じている時、許可待ちの行は帯の上に残り、知らせの行は出ない", d["closed"] and d["perms"] == 1 and d["notes"] == 0 and d["tstat"], d)
                openp(); d = g.evaluate(CLOSED)
                check("スマホ 1 列で開くと、許可待ちの行と知らせの行が両方出る", d["perms"] == 1 and d["notes"] == 1, d)
            except Exception as e: check("スマホ 1 列で閉じている時の許可待ちの行", False, repr(e))
            c.close(); (state / "perm/term_b.json").unlink()
            b.close()
    except Exception as e:
        check(f"途中で止まらない", False, repr(e))
    finally:
        proc and proc.terminate()
print(f"{n} 項目 / FAIL {fail}")
sys.exit(1 if fail else 0)
PY
