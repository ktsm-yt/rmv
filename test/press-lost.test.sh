#!/usr/bin/env bash
# 押している間に一覧が描き直されても、離した時に『押した時に見えていた物』に効く (rmv-0v9)。
# 送信先リスト・会話チップ・サイドバーの会話の行とフォルダの行・上限の注意書きの ×・サイドチャットの待っている質問のボタン・選択肢ボタンを、マウスと指で押す。
# orca / herdr は使わない。/side の口は画面の手前で作り物を返す。本物の state・端末は触らない。
# 実行: bash rmv/test/press-lost.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
mkdir -p "$TMP/state/history" "$TMP/home"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
HOME="$TMP/home" CODEX_HOME="$TMP/codex" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP/state/history" "$RMV_DIR/test/cdn" <<'PY'
import datetime, json, re, sys, time
from urllib.parse import urljoin
from playwright.sync_api import sync_playwright
base, hist, cdn = sys.argv[1:4]
fail = 0
def check(label, ok, got=None):
    global fail
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {got})"), flush=True)
    fail += 0 if ok else 1
def until(pg, js, arg=None, t=5000):
    try: pg.wait_for_function(js, arg=arg, timeout=t); return True
    except Exception: return False
sid = lambda k: f"{k:08d}-bbbb-4bbb-8bbb-111111111111"
def reply(key):  # その会話 (t1〜t4) に返事が届く。一覧では一番上へ来る
    k = int(key[1:]); t = datetime.datetime.now().astimezone(); n = f"{t:%Y%m%dT%H%M%S}{t.microsecond // 1000:03d}-{sid(k)[:8]}.md"
    open(f"{hist}/{n}", "w").write(f"1\\. 会話 {k} の返事 {t:%H:%M:%S.%f}。\n\n終了: OK")
    json.dump({"session_id": sid(k), "ts": t.isoformat(timespec="milliseconds"), "name": n, "cwd": f"/x/p{k}", "terminal": key}, open(f"{hist}/{n[:-3]}.json", "w"))
    return n
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
def page(b, touch, w=884):  # 指: 会話チップは閉じたスマホ (412)、ほかは開いた Fold (884) に出る
    kw = dict(viewport={"width": w, "height": 900 if w < 800 else 1000}, user_agent=UA, is_mobile=True, has_touch=True) if touch else dict(viewport={"width": 1700, "height": 900})
    return b.new_context(locale="ja-JP", **kw).new_page()
class Press:  # マウスか、指を置いたまま (CDP)。held = 押していたミリ秒
    def __init__(self, pg, touch): self.pg = pg; self.c = pg.context.new_cdp_session(pg) if touch else None
    def send(self, kind, *xy): self.c.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [{"x": xy[0], "y": xy[1]}] if xy else []})
    def down(self, loc, fx=.5):
        r = loc.bounding_box(); self.xy = r["x"] + r["width"] * fx, r["y"] + r["height"] / 2; self.t = time.time()
        if self.c: self.send("touchStart", *self.xy)
        else: self.pg.mouse.move(*self.xy); self.pg.mouse.down()
    def up(self):
        self.held = (time.time() - self.t) * 1000
        if self.c: self.send("touchEnd")
        else: self.pg.mouse.up()
        return self
KEEP = "(s) => { window.kept = [...document.querySelectorAll(s)]; window.keptText = kept.map((e) => e.textContent).join() }"  # 同じ部品が同じ字のまま並んでいる = 描き直していない (送り先の色だけの付け替えは数えない)
SAME = "(s) => { const now = [...document.querySelectorAll(s)]; return now.length === kept.length && now.every((e, i) => e === kept[i]) && now.map((e) => e.textContent).join() === keptText }"
# box / 行 / 鍵の属性 / 選べた事
LIST = {
    "送信先リスト": ("#cchips", "#cchips .chip", "s", "(s) => SESS === s && chatPin() === s && cur?.session === s"),
    "会話チップ": ("#chips", "#chips .chip", "s", "(s) => SESS === s && cur?.session === s"),
    "サイドバーの会話の行": ("#plist", "#plist .tree-session", "session", "(s) => SESS === s && cur?.session === s"),
}
def show(pg, name, touch):  # その一覧を見える所へ出す
    if name == "送信先リスト" and touch and pg.evaluate("document.body.classList.contains('chat-closed')"): pg.locator("#ctoggle").tap()
    if name == "サイドバーの会話の行" and pg.evaluate("document.body.classList.contains('proj-closed')"): pg.locator("#ptoggle").first.tap() if touch else pg.locator('[data-view="main"]').click()
def open_list(b, name, touch):
    pg = page(b, touch, 412 if name == "会話チップ" else 884); pg.goto(base); until(pg, "all.length > 3"); show(pg, name, touch); pg.wait_for_selector(LIST[name][1]); pg.wait_for_timeout(400); return pg
def keys(pg, name): return [x for x in pg.evaluate("([s, k]) => [...document.querySelectorAll(s)].map((e) => e.dataset[k])", [LIST[name][1], LIST[name][2]]) if x]
def arrive(pg, key): n = reply(key); pg.evaluate("poll()"); return until(pg, "(n) => all.some((e) => e.name === n)", n)  # 2 秒ごとの見回りと同じ取り直しを、すぐ起こす
def moved(pg, name, touch):  # 行を押している間に、下の行の会話に返事が届いて一番上へ来る (押した所に別の会話が来る並び)。指は 0.5 秒で長押しになるので、間に合わなかった回はやり直す
    box, row, attr, ok = LIST[name]
    for _ in range(5):
        show(pg, name, touch); ids = keys(pg, name); sess = pg.evaluate("SESS"); want = next(x for x in ids[1:3] if x != sess); other = next(x for x in reversed(ids) if x != want)
        pg.evaluate(KEEP, row); p = Press(pg, touch); p.down(pg.locator(f'{row}[data-{attr}="{want}"]').first)
        got = arrive(pg, other); pg.wait_for_timeout(30); still = pg.evaluate(SAME, row); p.up()
        if not touch or p.held < 420: break
        pg.wait_for_timeout(700)
    good = until(pg, ok, want, 1500); pg.wait_for_timeout(700)
    return dict(want=want, other=other, arrived=got and ids.index(other) > ids.index(want), still=still, good=good, sess=pg.evaluate("SESS"), after=keys(pg, name), held=round(p.held))

NOTE = {"name": "botitem-u0.k.md", "session": "botitem-u0", "bot": "Manager", "repo": "Manager", "head": "見本の知らせ", "ts": "2026-12-20T03:00:00+09:00", "live": False, "terminal": False, "agent": None, "perm": None, "asking": None, "notice": {"kind": "done", "seen": False, "number": 1}}
def grows(b, touch, what, fx):  # 送信先リストの行を押している間に、上の稼働リストへ許可待ち (what = perm) か Bot の知らせ (note) が 1 行増える。fx = 行の中の横の位置 (0.93 は、下がった後に『許可』が来る所)。/approve は画面の手前で受ける
    new = "#tstat .trow.perm" if what == "perm" else "#tstat .notes"
    for n in range(5):
        pg = page(b, touch); st = {"new": None}; sent = []
        def history(r):
            o = r.fetch(); d = o.json()
            if st["new"] and what == "note": d = [NOTE] + d
            for e in d:
                if what == "perm" and e.get("session") == st["new"]: e.update(live=True, perm=dict(id="id1", tool="Bash", detail="echo 見本"))
            r.fulfill(response=o, json=d)
        pg.route(re.compile(r"/history$"), history); pg.route(re.compile(r"/approve$"), lambda r: (sent.append(r.request.post_data_json), r.fulfill(json={"ok": True})))
        pg.goto(base); until(pg, "all.length > 3"); show(pg, "送信先リスト", touch); pg.wait_for_selector("#cchips .chip"); first = pg.locator(f"#cchips .chip[data-s='{keys(pg, '送信先リスト')[2]}']"); first.tap() if touch else first.click(); pg.wait_for_timeout(600); show(pg, "送信先リスト", touch)
        ids = keys(pg, "送信先リスト"); want = ids[0 if fx > .9 else 1]; row = pg.locator(f"#cchips .chip[data-s='{want}']"); was = row.bounding_box()
        p = Press(pg, touch); p.down(row, fx); st["new"] = ids[3]; pg.evaluate("poll()"); got = until(pg, "all.some((e) => e.perm) || botNotes.length > 0", t=2500); pg.wait_for_timeout(30)
        now = row.bounding_box(); still = now == was and not pg.locator(new).count(); p.up()
        if not touch or p.held < 420 or n == 4: break
        pg.unroute_all(behavior="wait")
        pg.context.close()
    good = until(pg, LIST["送信先リスト"][3], want, 1500); fresh = until(pg, "(s) => !!document.querySelector(s)", new, 900); pg.wait_for_timeout(500)
    r = dict(want=want, arrived=got, moved=round(now["y"] - was["y"]), still=still, good=good, fresh=fresh, sess=pg.evaluate("SESS"), approve=sent, held=round(p.held))
    pg.unroute_all(behavior="wait")
    pg.context.close(); return r

P = sid(1)
made = lambda n: f"2026-12-15T10:{n:02d}:30+09:00"
branch = lambda n, q=(): {"n": n, "parent": P, "parentName": "x", "made": made(n), "ts": made(n), "replyTs": made(n), "nth": 1, "reply": "x", "state": "live", "msgs": [], "queue": list(q)}
def side_page(b, touch, state):  # /side の口だけ作り物 (server にも端末にも届かない)。state["ns"] = 開いている番号、state["q"] = 番号ごとの質問
    pg = page(b, touch); posts = []
    def data(r):
        bs = [dict(branch(n, state["q"].get(n, ())), msgs=state.get("msgs", [])) for n in state["ns"]]
        r.fulfill(json={"parent": P, "herdr": True, "rex": False, "canOpen": True, "limit": 15, "branches": bs, "all": bs})
    def post(r):
        path = r.request.url.rsplit("/", 1)[1]; posts.append((path, r.request.post_data_json))
        r.fulfill(status=409, headers={"x-rmv-side-limit": "15"}, body="上限") if path == "open" else r.fulfill(json={"ok": True})
    pg.route(re.compile(r"/side\?"), data); pg.route(re.compile(r"/side/\w+$"), post)
    pg.goto(f"{base}/?s=t1"); pg.wait_for_function("(n) => document.querySelectorAll('#stabs .x').length === n", arg=len(state["ns"]), timeout=20000); return pg, posts
def note(b, touch, after):  # 上限の注意書きの ×: 押している間に、別の画面で 1 番が閉じる (after = その後に開いている番号)
    for _ in range(5):
        st = {"ns": list(range(1, 16)), "q": {}}; pg, posts = side_page(b, touch, st)
        pg.locator("#stabs .add").click(); pg.wait_for_function("document.querySelectorAll('#snote button[data-p]').length === 15"); pg.wait_for_timeout(300)
        p = Press(pg, touch); p.down(pg.locator("#snote button[data-n='2']")); st["ns"] = after; pg.evaluate("sideLoad()"); got = until(pg, "!sideData.all.some((x) => x.n === 1)"); pg.wait_for_timeout(30)
        still = pg.evaluate("!snote.hidden && !!snote.querySelector(\"[data-n='1']\")"); p.up(); pg.wait_for_timeout(700)
        shut = [(j["n"], j["made"]) for k, j in posts if k == "close"]; now = pg.evaluate("snote.hidden ? 'なし' : [...snote.querySelectorAll('[data-p]')].map((e) => +e.dataset.n)"); pg.context.close()
        if not touch or p.held < 420: break
    return got, still, shut, now
def said(b, touch):  # 『サイドを触った直後なので送っていません』がサイドチャットタブの下に出ている時も、タブ・×・＋ は 1 回で効く (離した時に知らせを消して描き直す)
    for sel, pos, want in (("[data-n='2']", {"x": 12, "y": 10}, [2, "used"]), ("[data-n='1'] .x", None, [0, "close"]), (".add", None, [0, "open"])):
        pg, posts = side_page(b, touch, {"ns": [1, 2], "q": {}}); pg.evaluate("sideSay(SIDE_TOUCHED)")
        shown = pg.evaluate("sideHeld?.at === snote"); el = pg.locator("#stabs " + sel); (el.tap if touch else el.click)(position=pos); pg.wait_for_timeout(300)
        got = [pg.evaluate("sideTab"), *(k for k, j in posts)]; pg.context.close()
        check(f"知らせが出ている時のサイドチャットタブ {sel} touch={touch}", shown and got == want, (shown, got))
Q = lambda k: dict(id=f"q{k}", text=f"質問 {k}", state="sending", why="届いたか分からない")
def ask(b, touch, act, change):  # 待っている質問のボタン: 押している間に change(st, pg) が起きる
    for _ in range(5):
        st = {"ns": [1, 2], "q": {1: [Q(1), Q(2)], 2: [Q(2)]}}; pg, posts = side_page(b, touch, st)
        pg.locator("#stabs button[data-n='1']").click(position={"x": 12, "y": 10}); btn = pg.locator(f"#spanel button[data-id='q2'][data-qa='{act}']"); btn.wait_for(); pg.wait_for_timeout(300)
        p = Press(pg, touch); p.down(btn); change(st, pg); pg.wait_for_timeout(30); p.up(); pg.wait_for_timeout(700)
        sent = [(j["n"], j["id"], j["act"]) for k, j in posts if k == "queue"]; shown = pg.evaluate("[...document.querySelectorAll('#spanel [data-qa=retry]')].map((e) => e.dataset.id)"); pg.context.close()
        if not touch or p.held < 420: break
    return sent, shown
def more(st, pg): st["q"][1].append(Q(3)); pg.evaluate("sideLoad()"); until(pg, "sideData.branches[0].queue.length === 3")
def remove_question(st, pg):
    st["q"][1].pop()
    pg.evaluate("sideLoad()")
def swap(st, pg): pg.evaluate("sideTab = 2; renderSide()")  # 押している間に、別のサイドチャットの欄に替わる (質問の番号は同じ q2)

# 例 3・4: 合成した一覧と本文を返し、押下・離す操作は実際のイベントを通す。
def row(k, rank=0, **attrs):
    return dict(dict(name=f"20261220T10{30-rank:02d}00000-{k}.md", session=f"p{k}", sid=f"sid-{k}",
                     repo=k, cwd=f"/x/{k}", ts=f"2026-12-20T10:{30-rank:02d}:00+09:00",
                     title="", head=f"会話 {k}", live=True, terminal=f"t{k}"), **attrs)
def folders(*names): return [row(n, i) for i, n in enumerate(names)]
def choice_body(key, mirror=False):
    cards = "1-A: 絵なし\n\n1-B: 絵なし\n\n" if mirror else ""
    return f"{cards}会話 {key} の返事。\n\n**決めること**\nⅰ 会話 {key} の問い: 1-A 案 {key}1 / 1-B 案 {key}2 (推奨)\n\n終了: NG (返事待ち: 決めること 1 つ)"
def fixture(b, touch, w, rows, body, suffix="", media=False, marked=False, clock=False):
    pg = page(b, touch, w)
    if clock: pg.clock.install()
    state = {"rows": rows, "delay": None, "waiting": []}
    def route(r):
        u = r.request.url
        if r.request.method not in ("GET", "HEAD"): return r.fulfill(json={"ok": True})
        if marked and u.endswith("/marked@14.1.2/lib/marked.umd.js"):
            return r.fulfill(path=cdn + "/marked@14.1.2/lib/marked.umd.js")
        if not u.startswith(base + "/"): return r.abort()
        if u.endswith("/history"): return r.fulfill(json=state["rows"], headers={"x-rmv-live": "ok"})
        if media and "/media?" in u: return r.fulfill(json=[{"p": "/tmp/" + u.split("-")[-1] + ".png", "t": 1}])
        if media and "/file?" in u: return r.fulfill(body='<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"/>', content_type="image/svg+xml")
        if u.endswith("/worktrees"): return r.fulfill(json=["/x/a", *[f"/x/r{i}" for i in range(4)]])
        m = re.search(r"/history/(.*\.md)$", u)
        if m:
            if m[1] == state["delay"]: state["waiting"].append(r); return
            return r.fulfill(body=body(m[1]), content_type="text/plain; charset=utf-8")
        r.continue_()
    pg.route("**/*", route)
    pg.goto(base + "/" + suffix)
    pg.wait_for_function("!!cur")
    return pg, state
def swap_rows(pg, state, rows, ready, t=500):
    state["rows"] = rows
    pg.evaluate("() => { void poll() }")
    return until(pg, ready, t=t)
PINS = "[...drafts].flatMap(([n, d]) => [...d.pins.values()].map(p => [n, p.pick ?? '']))"
B = row("b", 1)
A = row("a", 2)
C = row("c")
def choice_case(b, kind, touch=True, w=884):
    mirror = kind.startswith("mirror")
    pane = kind.startswith("pane")
    stay = kind in ("same", "redraw", "mirror-same", "key", "cancel", "pane-same", "delayed-before")
    first = row("b", 1, name="codex-pane-w1-b.md", session="codex-pane-w1-b",
                codex=True, codexPane=True, replyTurn=None if kind == "pane-status" else "t1",
                status="idle", terminal=False, ts=None, title="w1:p1") if pane else B
    later = (dict(first, replyTurn="t2" if kind == "pane-turn" else first["replyTurn"],
                  status="idle" if kind == "pane-turn" else "working") if pane else
             row("d", session=B["session"], sid=B["sid"]) if kind == "next" else
             row("e", session=B["session"], sid="sid-cleared") if kind == "clear" else C)
    for _ in range(2):
        def body(name):
            if kind == "row" and name == C["name"]:
                return "\n\n".join(f"会話 c の普通の行 {i}。" for i in range(12))
            key = ("c" if state["rows"][0] is later and kind != "pane-same" else "b") if pane else name.split("-")[-1][:-3]
            return choice_body(key, mirror)
        state = {"rows": [first, A]}  # 最初の本文の route でも参照する
        pg, state = fixture(b, touch, w, [first, A], body, f"?s={first['session']}" if pane else "")
        sel = "#reply [data-mirror] .choice" if mirror else "#reply .choice"
        btn = pg.locator(sel).first
        btn.wait_for()
        btn.scroll_into_view_if_needed()
        expect = btn.get_attribute("data-c")
        pg.evaluate("(btn) => window.choiceBefore = btn", btn.element_handle())
        pg.evaluate("window.choiceCancels = 0; addEventListener('pointercancel', () => choiceCancels++, true)")
        ok = pg.evaluate("cur.name") == first["name"]
        pg.evaluate("window.choiceHits = []; addEventListener('pointerdown', e => choiceHits.push(e.target.closest('.choice') === choiceBefore), true)")
        press = Press(pg, touch)
        if kind == "key":
            # Tab で隣から入り、click (detail 0) になる Enter を通す。
            pg.locator("#reply").evaluate("(el) => { el.tabIndex = -1; el.focus() }")
            pg.keyboard.press("Tab")
            ok = ok and pg.evaluate("document.activeElement === choiceBefore")
            pg.keyboard.press("Enter")
        elif kind == "cancel":
            press.down(btn)
            x, y = press.xy
            for d in (15, 30, 60):
                press.send("touchMove", x - d, y)
                pg.wait_for_timeout(20)
            if not pg.evaluate("choiceCancels"):
                press.send("touchCancel")
            else:
                press.send("touchEnd")
            ok = ok and pg.evaluate("choiceHits[0] === true && choiceCancels === 1") and pg.evaluate(PINS) == []
            btn.tap()
        else:
            press.down(btn)
            expected_pick = [[first["name"], expect]]
            if kind == "redraw":
                pg.evaluate("(md) => show(md, cur)", choice_body("b"))
                ok = ok and pg.evaluate("!choiceBefore.isConnected && document.querySelector('#reply .choice')?.dataset.c === choiceBefore.dataset.c")
            elif kind.startswith("delayed"):
                state["delay"] = later["name"]
                requested = swap_rows(pg, state, [later, first, A], f"shownName === {json.dumps(later['name'])}")
                pg.wait_for_timeout(25)
                ok = ok and requested and bool(state["waiting"]) and pg.evaluate("choiceBefore.isConnected")
                if kind == "delayed-before":
                    press.up()
                    ok = ok and pg.evaluate("choiceBefore.isConnected") and pg.evaluate(PINS) == expected_pick
                state["delay"] = None
                for pending in state["waiting"]: pending.fulfill(body=body(later["name"]), content_type="text/plain; charset=utf-8")
                displayed = until(pg, "!choiceBefore.isConnected && cur.name === " + json.dumps(later["name"]) +
                                  " && document.querySelector('#reply .choice')?.dataset.c === '1-A 案 c1'", t=500)
                ok = ok and displayed
            elif kind == "pane-same":
                arrived = swap_rows(pg, state, [later, A], "all[0].status === 'working'")
                ok = ok and arrived and pg.evaluate("choiceBefore.isConnected")
            elif kind not in ("same", "mirror-same"):
                key = "c" if pane else later["name"].split("-")[-1][:-3]
                content = ("document.querySelector('#reply').innerText.includes('会話 c の普通の行')" if kind == "row"
                           else "document.querySelector('#reply .choice')?.dataset.c === " + json.dumps(f"1-A 案 {key}1"))
                arrived = swap_rows(pg, state, [later, first, A] if not pane else [later, A],
                                    "!choiceBefore.isConnected && cur.name === " + json.dumps(later["name"]) + " && " + content)
                ok = ok and arrived
                if kind == "row":
                    ok = ok and pg.evaluate("([x,y]) => !!document.elementFromPoint(x,y)?.closest('#reply [data-pin]:not(:has(.choice))')", list(press.xy))
            if kind != "delayed-before": press.up()
            ok = ok and pg.evaluate("choiceHits[0] === true")
        pg.wait_for_timeout(45)
        picks = pg.evaluate(PINS)
        clear = True
        if kind in ("same", "redraw") and picks:
            btn.tap() if touch else btn.click()
            clear = pg.evaluate(PINS) == []
        got = (ok, picks, clear, getattr(press, "held", 0))
        pg.context.close()
        if not touch or not ok or got[3] <= 420: break
    expected = [[first["name"], expect]] if stay else []
    check(f"730 例 3 {kind} ({'指 ' + str(w) if touch else 'マウス'})",
          ok and picks == expected and clear and (not touch or got[3] <= 420), got)

def press_to_side(b, origin):
    c = row("c", 3)
    memo = "c への書きかけ"
    body = "1\\. " + "次の返事の段落。" * 13 + "\n\n2\\. ほかの段落。\n\n終了: OK"
    choices = "1\\. 前の返事の段落。\n\n**決めること**\nⅰ 問い: 1-A はい / 1-B いいえ / 1-C あとで / 1-D しない / 1-E 別の案 / 1-F もう一つ\n\n終了: NG (返事待ち: 決めること 1 つ)"
    if origin == "普通の行":
        before = "\n\n".join(f"会話 b の普通の行 {i}。" + "字を足して右の端まで届かせる長い行。" * 2 for i in range(14))
    else:
        before = body if origin == "サイドボタン" else choices
    pg, st = fixture(b, True, 412, [c, B], lambda n: body if n == c["name"] else before, "?s=pc")
    pg.route("**/side?name=*", lambda r: r.fulfill(json=dict(parent="sid-c" if "-c.md" in r.request.url else "sid-b",
             herdr=True, rex=False, canOpen=True, limit=5, branches=[], all=[])))
    note = pg.locator("#reply .pin textarea")
    side = pg.locator("#reply .pin [data-ps]:enabled")
    def write_memo(text):
        pg.locator("#reply [data-pin]").first.tap()
        note.fill(text)
        note.blur()
        side.wait_for()
        pg.evaluate("drafts.save()")
    pg.reload()
    write_memo(memo)
    box = side.bounding_box()
    st["rows"] = [B, c]
    pg.goto(base + "/")
    pg.wait_for_function("cur?.session === 'pb'")
    # 会話 b で押し始め、同じ座標に来た会話 c のサイドボタンの上で離す。
    if origin == "サイドボタン":
        write_memo("b への書きかけ")
    xy = [box["x"] + box["width"]/2, box["y"] + box["height"]/2]
    hit = "(e, xy) => e.contains(document.elementFromPoint(...xy))"
    if origin == "選択肢ボタン":
        choice = pg.locator("#reply .choice").last
        choice.wait_for()
        btn = choice.bounding_box()
        def middle(k, size):
            return (max(box[k], btn[k]) + min(box[k] + box[size], btn[k] + btn[size])) / 2
        xy = [middle("x", "width"), middle("y", "height")]
        start = choice.evaluate(hit, xy)
    elif origin == "普通の行":
        start = pg.evaluate("xy => document.elementFromPoint(...xy)?.closest('#reply .ln')?.textContent.includes('会話 b の普通の行')", xy)
    else:
        start = side.evaluate(hit, xy)
    posts = []
    pg.on("request", lambda q: posts.append((q.url, q.post_data)) if q.method == "POST" else None)
    press = Press(pg, True)
    press.t = time.time()
    press.send("touchStart", *xy)
    arrived = swap_rows(pg, st, [c], "cur?.session === 'pc' && !!document.querySelector('#reply .pin [data-ps]:enabled')")
    end = arrived and side.evaluate(hit, xy)
    press.up()
    pg.wait_for_timeout(500)
    kept = note.evaluate_all("els => els.map(e => e.value)")
    label = "" if origin == "選択肢ボタン" else f"{origin}から押し始め、"
    check(f"730 例 3 {label}指の下に別の会話のサイドボタンが来ても送らず行メモを残す",
          start and end and not posts and kept == [memo], (start, end, posts, kept))
    if origin == "選択肢ボタン" and not posts and kept == [memo]:
        side.tap()
        pg.wait_for_timeout(500)
        check("730 例 3 同じ会話でサイドボタンを1回押すと1件だけ送る",
              len(posts) == 1 and posts[0][0] == base + "/side/ask" and json.loads(posts[0][1])["name"] == c["name"]
              and memo in json.loads(posts[0][1])["text"], posts)
    pg.context.close()

FOLDER = "#plist .tree-folder .prow"
# gone-held の失敗時だけ出す。None は短絡で未評価。plistHeld() は描き直しの予約もするので、照合時の値を使う。
def folder_hold_check(pg, expected, released):
    result = pg.evaluate("""expected => {
        const pending = !!pendingFolder;
        const held = pending === expected ? plistHeld() : null;
        return {pendingFolder: pending, held, ok: held === true};
    }""", expected)
    result["ms"] = round((time.monotonic() - released) * 1000, 1)
    return result

def folder_case(b, kind, touch, w):
    sel = f"{FOLDER}[data-r='{'r1' if kind == 'order' else 'r2'}']"
    before = folders("r1", "r2", "r3")
    after = folders("r0", "r1", "r2", "r3") if kind == "new" else folders("r3", "r1", "r2") if kind == "order" else folders("r1", "r3")
    for _ in range(2):
        pg, st = fixture(b, touch, w, before, lambda _: "見本の返事。", "?repo=r1&s=pr1" if "gone" in kind else "")
        show(pg, "サイドバーの会話の行", touch)
        if not touch: pg.locator("#plist [data-cwd='/x/r2']").wait_for(state="attached")
        if w == 412:
            tab = pg.get_by_role("button", name="フォルダ", exact=True).first
            if tab.is_visible(): tab.tap()
        btn = pg.locator(sel)
        btn.wait_for()
        btn.scroll_into_view_if_needed()
        pg.wait_for_timeout(100)
        state = lambda: pg.evaluate("""[REPO, SESS, location.href, {
          closed: document.body.classList.contains('proj-closed'),
          visible: !!document.querySelector('#plist .tree-folder')?.checkVisibility({visibilityProperty: true}),
          collapsed: [...collapsed].sort()
        }]""")
        actual = [state()]
        pg.evaluate(KEEP, FOLDER)
        press = Press(pg, touch)
        # 画面が選ぶのを待つ 300ms と一覧の到着を競わせない。ページの時計を止め、60ms (遅れの無い時の到着) 進めて一覧を替え、替わったのを見てから 800ms 進める。
        frozen = kind in ("gone-late", "gone-held")
        if frozen:
            pg.clock.install()
            pg.clock.pause_at(pg.evaluate("Date.now()") + 10_000)
        press.down(btn)
        late = kind in ("gone-late", "gone-after", "gone-held")
        if late:
            press.up()
            if kind == "gone-held": released = time.monotonic()
            actual.append(state())
        if kind == "gone-held":
            other = Press(pg, False)
            other.down(pg.locator(f"{FOLDER}[data-r=r3]"))
        if frozen: pg.clock.run_for(60)
        arrived = swap_rows(pg, st, after, f"all.map(e => e.repo).join() === {json.dumps(','.join(r['repo'] for r in after))}", 5000 if frozen else 500)
        if kind == "gone-held":
            arrival = dict(ok=arrived, ms=round((time.monotonic() - released) * 1000, 1))
        same = pg.evaluate(SAME, FOLDER)
        if kind == "gone-held":
            during = folder_hold_check(pg, True, released) if arrived and same else None
            arrived = during is not None and during["ok"]
        if not late: press.up()
        if frozen: pg.clock.run_for(800)
        else: pg.wait_for_timeout(800)
        actual.append(state())
        if kind == "gone-held":
            after_wait = folder_hold_check(pg, False, released) if arrived else None
            arrived = after_wait is not None and after_wait["ok"]
            pg.mouse.move(5, 5)
            other.up()
        if frozen: pg.clock.resume()
        pg.evaluate("poll()")
        actual.append(state())
        rendered = pg.locator(FOLDER).evaluate_all("(rows) => rows.map(r => r.dataset.r)")
        pg.context.close()
        if not touch or not arrived or press.held <= 420: break
    expected = "r2" if kind == "new" else "r1"
    if kind in ("new", "order"):
        ok = same and actual[-1][0] == expected and rendered != ["r1", "r2", "r3"]
    elif kind == "gone-after":
        ok = actual[1][0] == "r2" and actual[-1][0] == "" and "r2" not in rendered
    else:
        ok = actual[0][:2] == ["r1", "pr1"] and actual[0][3]["visible"]
        ok = ok and all(s == actual[0] for s in actual) and "r2" not in rendered
    passed = arrived and ok and (not touch or press.held <= 420)
    if kind == "gone-held" and not passed:
        print("gone-held 解放後ms (None=未評価)", dict(arrival=arrival, same=same, during=during, after_wait=after_wait), flush=True)
    check(f"730 例 4 {kind} ({'指 ' + str(w) if touch else 'マウス'})",
          passed, (actual, rendered, arrived, same, press.held))

def folder_controls(b, touch):
    bot = row("worker", 3, name="20261220T102700000-worker-bot.md", bot="Worker",
              agent={"type": "worker", "id": "pworker"}, terminal=False)
    pg, _ = fixture(b, touch, 884, [*folders("r1", "r2", "r3"), bot], lambda _: "見本の返事。")
    show(pg, "サイドバーの会話の行", touch)
    if not touch: pg.locator("#plist [data-cwd='/x/r2']").wait_for(state="attached")
    folder = pg.locator(f"{FOLDER}[data-r='r2']")
    if touch: pg.locator("#plist [data-fold=r2]").tap()
    else: folder.dblclick()
    check("730 例 4-d フォルダの開閉", pg.evaluate("collapsed.has('r2') && REPO === ''"))
    if touch: pg.locator("#plist [data-fold=r2]").tap()
    else: folder.dblclick()
    session = pg.locator("#plist [data-session=pr2]")
    session.tap() if touch else session.click()
    check("730 例 4-d 会話の行", until(pg, "SESS === 'pr2' && cur.session === 'pr2'"))
    if touch:
        show(pg, "サイドバーの会話の行", touch)
        tab = pg.locator("#plist [data-m=bots]")
        tab.tap()
        member = pg.locator("#member-list [data-peer=pworker]")
        check("730 例 4-d Bot の一覧が開く",
              tab.get_attribute("aria-pressed") == "true" and member.is_visible() and member.locator("b").inner_text() == "Worker")
        member.tap()
        ok = until(pg, "MODE === 'bots' && chatPin() === 'pworker' && cur?.session === 'pworker'")
    else:
        pg.locator("[data-view=bot]").click()
        ok = pg.evaluate("MODE === 'bots'")
    check("730 例 4-d サイドバータブ", ok)
    pg.context.close()

def held_target(b, touch, key, sel, gone, w=884):
    a = dict(A, live=False) if key == "dead" else A
    if touch and key == "live":
        a = dict(A, perm=dict(id="id1", tool="Bash", detail="echo 見本"))
        sel += " > span"  # スマホは許可待ちの行の本文を押す
    first = dict(B, prompt="最初の依頼") if key == "summary" else B
    pg, st = fixture(b, touch, w, [first, a], lambda n: "普通の行です。")
    posts = []
    def record(r):
        posts.append((r.request.url.split("/")[-1], r.request.post_data_json))
        r.fulfill(json={"ok": True})
    pg.route(re.compile(r"/(new|switch|send|approve|side/open)$"), record)
    if key == "side":
        pg.route("**/side?name=*", lambda r: r.fulfill(json=dict(parent=B["sid"], herdr=True, canOpen=True, limit=15, branches=[], all=[])))
        pg.evaluate("sideLoad()")
    if key in ("fold", "new", "order", "dead", "tree"):
        show(pg, "サイドバーの会話の行", touch)
    elif key in ("model", "effort", "send", "dest", "live"):
        show(pg, "送信先リスト", touch)
        if key == "live": pg.evaluate("if (!livesOpen) toggleLives()")
        if key == "send": pg.evaluate("ctext.value='test';ctext.dispatchEvent(new Event('input'))")
    btn = pg.locator(sel).first
    btn.wait_for(state="visible", timeout=3000)
    pg.wait_for_timeout(300)
    press = Press(pg, touch)
    press.down(btn)
    st["rows"] = [C, B] if gone and key in ("dest", "live", "fold", "new", "dead", "tree") else [C, a] if gone else [C, B, a]
    if key in ("side", "summary"):
        st["rows"][0] = dict(C, session=B["session"], sid=B["sid"], topic="長い話題" * 30,
                            prompt="別の依頼" if gone else "最初の依頼")
    pg.evaluate("async () => { await poll() }")
    # 入力中は元の返事が残るので、一覧が更新されたことと送り先を別々に見る。
    assert pg.evaluate("all[0].name") == C["name"]
    if key == "send" and not gone: assert pg.evaluate("chatTo()?.session") == "pb"
    else: assert pg.evaluate("curName()") == C["name"]
    if key == "row": assert pg.evaluate("([x, y]) => shownName === curName() && !!document.elementFromPoint(x, y)?.closest('#reply [data-pin]')", list(press.xy))  # 指の下に、替わった先の普通の行が来ている
    press.up()
    if key in ("model", "effort"):
        pg.keyboard.press("Escape")
        btn.select_option(index=1)
    pg.wait_for_timeout(350)
    result = pg.evaluate("[cur?.session, chatPin(), [...collapsed], " + PINS + "]")
    cur, pin, closed, pins = result
    if key == "fold": ok = closed == ([] if gone else ["a"])
    elif key == "side": ok = [j["name"] for u, j in posts if u == "open"] == ([] if gone else [B["name"]])
    elif key == "summary": ok = pg.evaluate("document.querySelector('#ask').open") != gone
    elif key == "dead": ok = pg.evaluate("showDead")
    elif key == "order": ok = pg.evaluate("paneOrder")
    elif key == "new": ok = [j["cwd"] for u,j in posts if u == "new"] == ([] if gone else ["/x/a"])
    elif key in ("dest", "live", "tree"): ok = not posts and ((cur == "pc" and pin != "pa") if gone else pin == "pa")
    elif key == "row": ok = pins == []
    elif key == "prev": ok = cur == ("pc" if gone else "pa")
    elif key == "send": ok = [(u, j["name"]) for u, j in posts] == ([] if gone else [("send", B["name"])])
    else: ok = [(u,j["name"],j["cmd"]) for u,j in posts] == ([] if gone else [("switch", B["name"], key)])
    check(f"押し始め {key} touch={touch} gone={gone}" + (f" 幅 {w}" if w != 884 else ""), ok and (not touch or press.held < 450), (result, posts, press.held))
    pg.context.close()

def gallery_first_reply(b, touch):
    asking = dict(B, name="asking-pb.md")
    pg, st = fixture(b, touch, 884, [asking, A], lambda _: "返事", media=True)
    pg.locator("#mobile-images" if touch else "[data-view=images]").evaluate("b => b.click()")
    image = pg.locator("#cmedia button.mt img").first
    image.wait_for()
    shown = image.get_attribute("data-full")
    # 同じ会話の最初の返事に替わった後、画像の取り直しが済む前に押す。
    pending = []
    url = base + "/media?name=" + B["name"]
    pg.route(url, lambda r: pending.append(r))
    with pg.expect_request(url):
        st["rows"] = [B, A]
        pg.evaluate("poll()")
    assert pg.evaluate("cur.name") == B["name"] and pending
    image.tap() if touch else image.click()
    until(pg, "document.querySelector('#mmzoom:not([hidden]) image')", t=1500)
    opened, href = pg.evaluate("[!document.getElementById('mmzoom').hidden, document.querySelector('#mmzoom image')?.getAttribute('href')]")
    same = shown and href and urljoin(pg.url, shown) == urljoin(pg.url, href)
    check(f"画像ギャラリー 最初の返事の画像を取得中も表示中の画像を開く touch={touch} 表示={opened} data-full={shown} href={href}", opened and same)
    pending[0].fulfill(json=[{"p": "/tmp/new.png", "t": 1}])
    pg.context.close()

def held_panel(b, touch, key, sel, gone):
    peer = dict(A, agent={"type": "worker", "id": "pa"}, bot="Worker", terminal=False)
    a = peer if key == "peer" else A
    gallery = key == "gallery"
    pg, st = fixture(b, touch, 412 if key == "chip" else 884, [B, a], lambda _: "返事", media=gallery, clock=gallery)
    posts = []
    def start(r):
        posts.append(r.request.post_data_json)
        r.fulfill(json={"ok": True})
    pg.route("**/new", start)
    if key == "near": pg.evaluate("openNew()")
    if gallery: pg.evaluate("""document.querySelector('#mobile-images').click()""" if touch else """document.querySelector('[data-view=images]').click()""")
    if key == "chip" and not pg.evaluate("document.body.classList.contains('chat-closed')"): pg.locator("#ctoggle").tap()
    if key == "peer":
        show(pg, "サイドバーの会話の行", touch)
        pg.locator("#plist [data-m=bots]").tap()
    if key == "photo":
        show(pg, "送信先リスト", touch)
        pg.evaluate("""() => {
          window.pics = ['a','b','c'].map(path => ({path, url:URL.createObjectURL(new Blob([path]))}));
          panelImgs.set(panelDraftKey(chatTo()), pics.slice(0,2)); renderImgs();
        }""")
    btn = pg.locator(sel).first
    btn.wait_for(state="visible", timeout=3000)
    pg.wait_for_timeout(300)
    p = Press(pg, touch)
    p.down(btn)
    if key == "photo":
        pg.evaluate("gone => {panelImgs.set(panelDraftKey(chatTo()), gone ? [pics[0], pics[2]] : pics.slice(1)); renderImgs()}", gone)
    else:
        st["rows"] = [C, B] if gone and key in ("chip", "peer") else [C, a] if gone else [C, B, a]
        if gallery:
            # 画像ギャラリーの 250ms 待ちだけ画面の時計で進める。指を置いた実時間は Press で測る。
            with pg.expect_response(base + "/media?name=" + C["name"]) as media:
                pg.evaluate("poll()")
                pg.clock.fast_forward(250)
            media.value.finished()
            held_image = btn.locator("img").get_attribute("alt")
        else:
            pg.evaluate("async () => { await poll() }")
    p.up()
    pg.wait_for_timeout(350)
    if key == "near":
        got = [(x["cwd"], x.get("near")) for x in posts]
        want = [] if gone else [("/x/a", "pb")]
    elif key == "photo":
        got = pg.evaluate("panelImgsOf(chatTo()).map(i=>i.path)")
        want = ["a", "c"] if gone else ["c"]
    elif gallery:
        images = (held_image, btn.locator("img").get_attribute("alt"))
        check(f"画像ギャラリー touch={touch} gone={gone} 押下 {p.held:.1f}ms", images == ("b.md.png", "c.md.png"), images)
        got = pg.locator("#mmzoom image").evaluate_all("els => els.map(i => decodeURIComponent(i.getAttribute('href')).split('/').pop())")
        want = [] if gone else ["b.md.png"]
    else:
        got = pg.evaluate("cur?.session")
        want = "pc" if gone else "pa"
    check(f"押し始め {key} touch={touch} gone={gone}", got == want and (not touch or p.held < 450), (got, want, p.held))
    pg.context.close()

def held_side(b, touch, key, sel, gone, control=False):
    if key == "plus" and gone and not control:
        expected = held_side(b, touch, key, sel, gone, control=True)
    msg = dict(name="first", body=choice_body("b"), ts=made(1))
    st = {"ns":[1], "q":{}, "msgs":[msg]}
    pg, posts = side_page(b, touch, st)
    if key != "tab": pg.locator("#stabs [data-n='1']").click(position={"x":12,"y":10})
    if key == "plus": pg.locator("#spanel .sm .choice").first.click()
    btn = pg.locator(sel).first
    btn.wait_for(state="visible", timeout=3000)
    pg.wait_for_timeout(300)
    p = Press(pg, touch)
    if key == "plus":
        snapshot = """() => ({
          target: [curName(), chatTo()?.name, sideTab, sideShown], pins: [...sidePins],
          fields: [...document.querySelectorAll('#spanel .sp textarea')].filter(e => e.offsetWidth)
            .map(e => [e.parentElement.innerText, e.value]),
          focus: document.activeElement.tagName, messages: sideCur().msgs.map(m => m.name)
        })"""
        before = pg.evaluate(snapshot)
        posts.clear()
    if not control: p.down(btn, .25 if key == "tab" else .5)
    if key == "tab": st["ns"] = [2] if gone else [1,2]
    elif key == "closed": st["ns"] = []
    else: st["msgs"] = ([] if gone else [msg]) + [dict(msg, name="second")]
    pg.evaluate("sideLoad()")
    if key == "closed": assert btn.is_visible() and pg.evaluate("sideTab === 0")
    if not control: p.up()
    pg.wait_for_timeout(300)
    if key == "tab": ok = pg.evaluate("sideTab") == (0 if gone else 1)
    elif key == "closed": ok = not btn.is_visible() and not pg.evaluate(PINS) and not pg.evaluate("sidePins.size")
    elif key == "plus":
        after = pg.evaluate(snapshot)
        # 元の行が消えると押さなくても選択の取り消し用に欄が出る。
        ok = (not before["fields"] and len(after["fields"]) == 1 and before["pins"] == after["pins"]
              and before["target"] == after["target"] and not posts)
        if control:
            pg.context.close()
            assert ok and after["focus"] == "BODY" and after["messages"] == ["second"], (before, after, posts)
            return after
        ok = ok and (after == expected if gone else pg.locator("#spanel .sp textarea:focus").is_visible())
        print("＋ ひとこと", touch, gone, before, after, posts, flush=True)
    else:
        keys = pg.evaluate("[...sidePins.values()].flat().map(p=>p.key.split('#')[0])")
        ok = keys == ([] if gone else ["first"])
    check(f"サイドチャット {key} touch={touch} gone={gone}", ok and (not touch or p.held < 450), (posts, p.held))
    pg.context.close()

def arrow_target(b, touch, direction, gone):
    d = row("d", 3)
    pg, st = fixture(b, touch, 884, [C, B, A, d], lambda _: "返事")
    pg.evaluate("showIdx(1)")
    p = Press(pg, touch)
    p.down(pg.locator("#" + direction))
    target = A if direction == "prev" else C
    st["rows"] = [row("e"), C, B, A, d]
    if gone: st["rows"].remove(target)
    pg.evaluate("poll()")
    assert pg.evaluate("curName()") == B["name"]
    p.up()
    pg.wait_for_timeout(300)
    got = pg.evaluate("curName()")
    check(f"{direction} の行き先 touch={touch} gone={gone}", got == (B if gone else target)["name"], got)
    pg.context.close()

def swipe_target(b, dx, gone, text=False):  # 本文の下の空いた所か本文の字 (text) から左右にスワイプしている間に、新着が届くか、行き先 (gone=True) か見ていた返事 (gone="start") が消える
    start, target = (B, A) if dx > 0 else (A, B)
    before = [B, A, row("d", 3)] if dx > 0 and gone != "start" else [C, B, A, row("d", 3)]
    rows = [e for e in before if e != (start if gone == "start" else target)] if gone else [row("e"), *before]
    for _ in range(5):  # 0.6 秒を超えるとスワイプにならないので、間に合わなかった回はやり直す
        pg, st = fixture(b, True, 412, before, lambda _: "返事の本文です。" * 6)
        if before[0] != start: pg.evaluate("i => { void showIdx(i) }", before.index(start))
        pg.wait_for_function("n => curName() === n && list[idx].name === n", arg=start["name"])
        x, y = 206, pg.locator("#reply .ln").first.bounding_box(timeout=3000)["y"] + 12 if text else 560
        there = pg.evaluate("([x, y, s]) => document.elementFromPoint(x, y).matches(s)", [x, y, ".ln" if text else "main"])
        p = Press(pg, True); p.t = time.time(); p.send("touchStart", x, y); p.send("touchMove", x + dx / 2, y)
        arrived = swap_rows(pg, st, rows, f"all.length === {len(rows)} && shownName === curName()")
        p.send("touchMove", x + dx, y); p.up()
        pg.wait_for_timeout(300)
        got = pg.evaluate("curName()")
        pg.context.close()
        if p.held < 450: break
    check(f"本文の{'字' if text else '下'}から{'右' if dx > 0 else '左'}へスワイプ gone={gone}", there and arrived and p.held < 450 and got == (start if gone is True else target)["name"], (there, arrived, p.held, got))

def previous_twice(b, touch):
    pg, st = fixture(b, touch, 884, [C, B, A], lambda _: "返事")
    st["delay"] = B["name"]
    btn = pg.locator("#prev")
    btn.tap() if touch else btn.click()
    pg.wait_for_function("list[idx]?.session === 'pb'")
    btn.tap() if touch else btn.click()
    check(f"読み込み中に前をもう一度 touch={touch}", until(pg, "cur?.session === 'pa'"))
    for r in st["waiting"]: r.fulfill(body="遅れて届いた返事")
    pg.context.close()

for k in (4, 3, 2, 1): reply(f"t{k}"); time.sleep(0.01)
# 返事を替えると同じ位置に別の返事の同じ部品が来る。開く・写す・読み上げる要求は画面内で受け止める。
REPLY_ACTIONS = {
    "link": ("#reply a[data-open]", "/tmp/b.md", "/open"),
    "picture": ("#reply .media img", "/tmp/b.png", "picture"),
    "diagram": ("#reply pre.mermaid .mmzoom", "```mermaid\nflowchart LR\nA --> B\n```", "diagram"),
    "code": ("#reply .cpbtn", "```\nb\n```", "b"),
    "session": (".reply-session button", "返事 b", "cd /x/b && claude --resume sid-b"),
    "speak": ("#speak", "返事 b", "/speak"),
}
def reply_action(b, touch, key, change):
    sel, md, expected = REPLY_ACTIONS[key]
    pg, state = fixture(b, touch, 884, [B, A], lambda n: md.replace("b", n.split("-")[-1][0]), media=True, marked=True)
    pg.evaluate("""() => {
        window.actions = [];
        navigator.clipboard.writeText = async t => { actions.push(t) };
        const send = window.fetch;
        window.fetch = (u, opts) => {
            if (u === '/open' || u === '/speak') { actions.push(u); return new Promise(() => {}) }
            return send(u, opts);
        };
    }""")
    def target():
        if key == "diagram":  # CDN に頼らず、描画済みの図に本物の ⤢ を付ける
            pg.locator("#reply pre.mermaid").evaluate("""el => {
                el.innerHTML = '<svg width="120" height="60" viewBox="0 0 120 60"><rect width="120" height="60"/></svg>';
                decorateDiagrams(el.parentElement);
            }""")
        if key == "picture": pg.locator(sel).evaluate("im => im.decode()")
        return pg.locator(sel)
    btn = target()
    btn.scroll_into_view_if_needed()
    press = Press(pg, touch)
    if change == "outside":
        btn.evaluate("""el => {
            const cover = document.createElement('button');
            cover.id = 'cover';
            cover.style.cssText = 'position:fixed;z-index:9999;inset:0';
            document.body.append(cover);
        }""")
    press.down(btn)
    if change == "outside":
        pg.locator("#cover").evaluate("el => el.remove()")
    elif change != "same":
        rows = [A] if change == "gone" else [C, B, A]
        assert swap_rows(pg, state, rows, f"cur?.name === '{rows[0]['name']}'")
        btn = target()
    press.up()
    pg.wait_for_timeout(100)
    got = pg.evaluate("""() => [...actions, ...(!document.getElementById('mmzoom').hidden ?
        [document.querySelector('#mmzoom image') ? 'picture' : 'diagram'] : [])]""")
    label = f"本文 {key} touch={touch} {change}"
    check(f"{label} {got}", got == ([expected] if change == "same" else []), got)
    if change == "gone" and not touch and key in ("code", "session", "speak"):
        btn.focus()
        pg.keyboard.press("Enter")
        check(f"{label} の後に Enter", pg.evaluate("actions") == [expected.replace("b", "a")], pg.evaluate("actions"))
    if key == "speak" and change == "same":
        for mark in ("▶", "⏳"):
            press.down(btn); press.up()
            check(f"{label} {mark}", until(pg, "m => document.querySelector('#speak').textContent === m", mark))
        press.down(btn)
        stopped = until(pg, "document.querySelector('#speak').textContent === '🔊'")
        press.up()
        check(f"{label} 長押しで停止", stopped and pg.evaluate("actions") == [expected])
    pg.context.close()

def reply_actions(b):
    for touch in (False, True):
        for key in REPLY_ACTIONS:
            for change in ("same", "add", "gone"):
                reply_action(b, touch, key, change)
    reply_action(b, True, "code", "outside")

def requests_from(pg):
    posts = []
    def record(r):
        posts.append((r.request.url.split("/", 3)[-1], r.request.post_data_json))
        r.fulfill(json={"ok": True})
    pg.route(re.compile(r"/(send|side/send|switch)$"), record)
    return posts

PHOTO = "data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='60' height='60'><rect width='60' height='60'/></svg>"  # 大きさの無い画像だと × が枠の外へ出て、押せない
UNDER = "([x, y, s]) => !!document.elementFromPoint(x, y)?.closest(s)"

def side_target(b, touch, key, change):
    old = row("c", 3)
    pg, st = fixture(b, touch, 884, [B, old], lambda n: "返事 " + n)
    posts = requests_from(pg)
    def side(r):
        x = old if "-c.md" in r.request.url else B
        bs = [dict(branch(1), parent=x["sid"], reply=x["name"], msgs=[dict(name="side-" + x["sid"], ts=made(3), body="1\\. 元の返事。", prompt="問い")])]
        r.fulfill(json=dict(parent=x["sid"], herdr=True, canOpen=True, limit=15, branches=bs, all=bs))
    pg.route(re.compile(r"/side\?"), side)
    for i, x in ((1, old), (0, B)):
        pg.evaluate("i => showIdx(i)", i)
        pg.wait_for_function("s => sideData?.parent === s && document.querySelectorAll('#stabs .x').length === 1", arg=x["sid"])
        pg.evaluate("sideBack = false")
        tab = pg.locator("#stabs button[data-n='1']")
        (tab.tap if touch else tab.click)(position={"x": 12, "y": 10})
        ta = pg.locator("#spanel .si textarea")
        ta.fill(x["sid"] + " の字"); ta.blur()
        if key == "青行メモの ×":
            line = pg.locator("#spanel .sm .a [data-pin]").first
            line.tap() if touch else line.click()
            note = pg.locator("#spanel .sp textarea")
            note.fill(x["sid"] + " の青メモ"); note.blur()
        pg.evaluate("sideQuotes.set(sideShown, {text: sideShown + ' の引用', label: '引用'}); renderSide()")
    pg.evaluate("following = true")
    sel = {"送信": ".si > button", "Hand off Main": ".sho button", "引用の ×": ".sq button", "青行メモの ×": ".spin button"}[key]
    btn = pg.locator("#spanel " + sel).first
    btn.scroll_into_view_if_needed()
    p = Press(pg, touch); p.down(btn)
    if change:
        assert swap_rows(pg, st, [C, B, old], "sideData?.parent === 'sid-c' && sideTab === 1 && sta.value === 'sid-c の字'")
    elif key == "Hand off Main":
        pg.evaluate("sideCur().msgs.push({name:'last',ts:new Date().toISOString(),body:'後から届いた返事',prompt:'問い'}); renderSide()")
    mid = pg.evaluate("[curName(), sideShown, sta.value]")
    under, focused = pg.evaluate(UNDER, [*p.xy, "#spanel .spin button"]), pg.evaluate("document.activeElement === sta")
    p.up(); pg.wait_for_timeout(350)
    left = pg.evaluate("[...sideQuotes.keys()].map(k => k.split(':')[0]).sort()")
    if key == "青行メモの ×":  # 替わった先の青行メモの × が指の下に来ていても、どちらの字も消さず、焦点も動かさない
        notes, after = pg.evaluate("[[...sidePins.values()].flat().map(p => p.comment).sort(), document.activeElement === sta]")
        ok = under and not posts and (notes, after) == ((["sid-b の青メモ", "sid-c の青メモ"], focused) if change else (["sid-c の青メモ"], True))
        left = (under, notes, focused, after)
    elif change or key == "引用の ×":
        ok = not posts and left == (["sid-b", "sid-c"] if change else ["sid-c"])
    else:
        target = ("side/send", B["sid"]) if key == "送信" else ("send", B["name"])
        ok = [(u, j.get("parent") or j.get("name")) for u,j in posts] == [target] and "sid-b の字" in posts[0][1]["text"]
        if key == "Hand off Main": ok = ok and "後から届いた返事" in posts[0][1]["text"]
    check(f"サイド {key} touch={touch} change={change}", ok and mid[0] == (C if change else B)["name"], (mid, posts, left))
    pg.context.close()

def tray_target(b, touch, key, change):
    pg, st = fixture(b, touch, 884, [B, A], lambda n: "返事 " + n)
    photo = key == "写真の ×"
    posts, opened = requests_from(pg), []
    pg.on("filechooser", lambda f: opened.append(True))
    for i, k in ((1, "A"), (0, "B")):
        pg.evaluate("i => showIdx(i)", i)
        pg.wait_for_function("i => curName() === list[i].name && shownName === curName()", arg=i)
        line = pg.locator("#reply [data-pin]").first
        line.tap() if touch else line.click()
        pg.evaluate("t => { [...drafts.get(curName()).pins.values()][0].comment=t; drafts.save(); refresh(); document.activeElement.blur() }", k + " のメモ")
        if photo: pg.evaluate("([path, url]) => { draftOf(curName()).imgs.push({path, url}); refresh() }", [k + " の写真", PHOTO])
    btn = pg.locator("#fimgs button" if photo else "#" + key)
    btn.scroll_into_view_if_needed()
    p = Press(pg, touch); p.down(btn)
    if change: assert swap_rows(pg, st, [A], "curName() === list[0].name && cur.session === 'pa' && hasDraft(curName())")
    under = pg.evaluate(UNDER, [*p.xy, "#fimgs button"])
    p.up(); pg.wait_for_timeout(300)
    to, imgs = pg.evaluate("[fileTo?.n, [...drafts.values()].flatMap(d => d.imgs)]")
    left = sorted(i["path"] for i in imgs)
    ok = not posts and not opened and not to and left == (["A の写真", "B の写真"] if photo else [])
    if photo:
        ok = under and (ok if change else not posts and left == ["A の写真"])
    elif not change:
        if key == "send": ok = [(u,j["name"]) for u,j in posts] == [("send", B["name"])] and "B のメモ" in posts[0][1]["text"]
        else: ok = opened == [True] and to == B["name"] and not posts
    check(f"まとめ送信枠 {key} touch={touch} change={change}", ok, (posts, opened, to, left, under))
    pg.context.close()

def first_reply(b, touch, key, before, after, allowed):
    arrow, clip = key in ("prev", "next"), key == "cattach"
    pg, st = fixture(b, touch, 884, [before, A], lambda n: "(返事待ち)\n\n依頼" if n.startswith("asking-") else "返事 " + n,
                     "" if arrow or clip else "?s=" + before["session"])
    posts, opened = requests_from(pg), []
    pg.on("filechooser", lambda f: opened.append(True))
    pg.evaluate("n => { draftOf(n).free = 'A のメモ' }", A["name"])
    if arrow:
        if key == "next": pg.evaluate("showIdx(1)")
        btn = pg.locator("#" + key)
    else:
        picks = dict(models=["opus", "gpt-a"], efforts=["low", "high"]) if before.get("codexPane") else {}
        pg.route("**/now?*", lambda r: r.fulfill(json=dict(model="opus", effort="high", **picks)))
        pg.evaluate("nowFor = undefined; renderChat()")
        show(pg, "送信先リスト", touch); pg.wait_for_timeout(300)
        btn = pg.locator("#cattach" if clip else f"#cact [data-cmd={key}]")
    if clip:  # 送り先が替わっても 📎 の位置が動かないよう、どの会話にも写真を 1 枚置く
        pg.evaluate("([rows, url]) => { for (const x of rows) panelImgs.set(panelDraftKey(x), [{path: x.name, url}]); renderImgs() }", [[before, after], PHOTO])
        pg.wait_for_timeout(200)
    p = Press(pg, touch); p.down(btn)
    # 別の会話に替わっても、同じ端末の古い返事は履歴に残る。
    st["rows"] = [A] if after == A else [after, before, A] if before == B and not allowed else [after, A]
    pg.evaluate("poll()")
    mid = pg.evaluate("[list[0].name, convId(list[0]), curName()]" if arrow else "[chatTo()?.name, convId(chatTo()), curName()]")
    assert mid[:2] == [after["name"], after["sid"] or ""], mid
    if clip: assert pg.evaluate(UNDER, [*p.xy, "#cattach"])
    p.up()
    if not arrow and not clip:
        pg.keyboard.press("Escape")
        btn.select_option(index=1 if key == "effort" else 2, timeout=2000)
    pg.wait_for_timeout(300)
    got = pg.evaluate("curName()")
    if arrow:
        ok = got == ((A if key == "prev" else after)["name"] if allowed else mid[2])
    elif clip:
        ok = opened == ([True] if allowed else []) and not posts
    else:
        ok = [(u,j["name"],j["cmd"],j.get("liveThread")) for u,j in posts] == ([("switch",after["name"],key,after["sid"] if after.get("codexPane") else None)] if allowed else [])
    check(f'{key} touch={touch} {before["name"]} {before["sid"]} → {after["sid"]} allowed={allowed}', ok, (mid, got, posts, opened))
    pg.context.close()

def cross_target(b, key, fetching=False):  # fetching = 押す前から A の本文を取っている途中 (一覧の行はもう A、表示中はまだ B)。 会話 B の別の部品 (本文など) の上で押し始め、替わった先 A の部品が指の下に来た時。マウスは押し始めと違う部品の上で離すと click が出ないので、指だけ
    clip, tab = key == "パネルの写真の ×", key.startswith("サイドチャットタブ")
    sel = {"選択肢ボタン": "#spanel .choice", "⧉": "#spanel .cpbtn", "もう一度送る": "#spanel [data-qa=retry]", "捨てる": "#spanel [data-qa=drop]",
           "サイドチャットタブ": "#stabs [data-n='2']", "サイドチャットタブの ×": "#stabs [data-n='1'] .x", "パネルの写真の ×": "#cimgs button"}[key]
    for _ in range(5):
        pg, st = fixture(b, True, 884, [B, A], lambda n: "\n\n".join(f"{i}\\. 本文の行。" for i in range(1, 25)), marked=key == "⧉")
        posts = []
        pg.on("request", lambda q: posts.append(q.url.rsplit("/", 1)[1]) if q.method == "POST" else None)
        pg.evaluate("() => { window.copied = []; navigator.clipboard.writeText = async t => { copied.push(t) } }")
        text = "```\ncode\n```" if key == "⧉" else choice_body("a")
        def side(r):
            bs = [dict(branch(n, [Q(1)] if key in ("もう一度送る", "捨てる") else ()), parent=A["sid"], reply=A["name"], msgs=[dict(name="side-a", ts=made(3), body=text, prompt="問い")]) for n in (1, 2)] if "-a.md" in r.request.url else []
            r.fulfill(json=dict(parent=A["sid"] if bs else B["sid"], herdr=True, canOpen=True, limit=15, branches=bs, all=bs))
        pg.route(re.compile(r"/side\?"), side)
        pg.evaluate("showIdx(1)")
        pg.wait_for_function("sideData?.parent === 'sid-a' && sideData.branches.length === 2")
        if clip:
            show(pg, "送信先リスト", True)
            pg.evaluate("url => { panelImgs.set(panelDraftKey(chatTo()), [{path: 'A の写真', url}]); renderImgs() }", PHOTO)
        elif not tab: pg.evaluate("sideBack = false; sideTab = 1; renderSide()")
        btn = pg.locator(sel).first
        btn.wait_for(); pg.wait_for_timeout(200)
        r = btn.bounding_box(); xy = r["x"] + r["width"] / 2, r["y"] + r["height"] / 2
        pg.evaluate("showIdx(0)")
        pg.wait_for_function("curName() === list[0].name && sideData?.parent === 'sid-b'"); pg.wait_for_timeout(200)
        start = pg.evaluate(UNDER, [*xy, sel])
        pg.evaluate("following = true")
        if fetching:
            st["delay"] = A["name"]
            assert swap_rows(pg, st, [A], "list[idx].session === 'pa' && cur.session === 'pb'") and until(pg, "1") and st["waiting"]
        posts.clear()
        p = Press(pg, True); p.t = time.time(); p.send("touchStart", *xy)
        for r in st["waiting"]: r.fulfill(body=choice_body("a"), content_type="text/plain; charset=utf-8")
        st["delay"] = None
        assert swap_rows(pg, st, [A], "cur.session === 'pa' && sideData?.parent === 'sid-a' && sideData.branches.length === 2" + ("" if clip or tab else " && sideTab === 1"))
        under, before = pg.evaluate(UNDER, [*xy, sel]), pg.evaluate("sideTab")
        p.up(); pg.wait_for_timeout(300)
        got = pg.evaluate("[sideTab, sidePins.size, copied.length, [...panelImgs.values()].flat().length]")
        pg.context.close()
        if p.held < 420: break
    check(f"{key}: {'本文を取っている途中に' if fetching else ''}別の部品で押し始め、替わった先の物が指の下に来ても効かない", not start and under and p.held < 450 and not posts and got == [before, 0, 0, 1 if clip else 0], (start, under, p.held, posts, before, got))

def stale_tab(b, touch, scene):  # 一覧の行と表示中の会話が食い違う画面でも、押している間に何も替わらなければ、サイドチャットタブは効く
    pg, st = fixture(b, touch, 884, [row("d", session="pb", sid="sid-b"), B, A], lambda n: "返事")
    bs = [dict(branch(n), parent="sid-b", reply=B["name"]) for n in (1, 2)]
    pg.route(re.compile(r"/side\?"), lambda r: r.fulfill(json=dict(parent="sid-b", herdr=True, canOpen=True, limit=15, branches=bs, all=bs)))
    pg.evaluate("showIdx(1)"); pg.wait_for_function("n => curName() === n && sideData?.branches.length === 2", arg=B["name"])
    if scene.startswith("再開"):  # 別の端末で再開して返事が届くと、server は前の返事の端末も新しい方に書き替える
        st["rows"] = [row("c", session="pb2", sid="sid-b"), row("d", session="pb2", sid="sid-b"), dict(B, session="pb2"), A]
    else:
        st["rows"] = [C, B, A]; pg.evaluate("following = true")
        if scene.endswith("途中"): st["delay"] = C["name"]
        else: pg.route(re.compile(r"/history/.*-c\.md$"), lambda r: r.abort())
    pg.evaluate("() => { void poll() }")
    apart = until(pg, "list[idx].session !== cur.session && cur.session === 'pb'"); pg.wait_for_timeout(100)
    el = pg.locator("#stabs [data-n='2']"); (el.tap if touch else el.click)(position={"x": 12, "y": 10}); pg.wait_for_timeout(300)
    got = pg.evaluate("[curName(), sideTab]"); pg.context.close()
    check(f"{scene}でもサイドチャットタブが効く touch={touch}", apart and got == [B["name"], 2], (apart, got))

def press_changes(b):
    for touch in (False, True): said(b, touch)
    asking = dict(B, name="asking-pb.md", sid=None, askSid="sid-b", asking={"prompt":"依頼","ts":B["ts"]})
    def pane(s):
        return row("b", 1, name="codex-pane-w1-b.md", session="codex-pane-w1-b", codex=True, codexPane=True,
                   replyTurn="t1", status="idle", sid=s, terminal=False, ts=None, title="w1:p1", label="b",
                   can=dict(send=True, keys=False, images=False, media=False, model=True, commands=False))
    for touch in (False, True):
        for change in (False, True):
            for key in ("送信", "Hand off Main", "引用の ×", "青行メモの ×"): side_target(b, touch, key, change)
            for key in ("send", "fattach", "写真の ×"): tray_target(b, touch, key, change)
        for key in ("prev", "next"):
            for same in (True, False): first_reply(b, touch, key, asking, B if same else dict(B, sid="other"), same)
        for key in ("model", "effort"):
            for x,y,ok in ((dict(asking, askSid=None), B, True), (pane(None), pane("sid-b"), True),
                           (pane("sid-b"), pane(None), False), (B, row("e", session="pb", sid="other"), False)):
                first_reply(b, touch, key, x, y, ok)
        noid = dict(asking, askSid=None)
        for x,y,ok in ((B, B, True), (noid, B, True), (asking, B, True), (B, row("d", session="pb", sid="sid-b"), True),
                       (B, C, False), (B, row("e", session="pb", sid="other"), False), (B, A, False)):
            first_reply(b, touch, "cattach", x, y, ok)
    for key in ("選択肢ボタン", "⧉", "もう一度送る", "捨てる", "サイドチャットタブ", "サイドチャットタブの ×", "パネルの写真の ×"): cross_target(b, key)
    for key in ("サイドチャットタブ", "サイドチャットタブの ×"): cross_target(b, key, True)
    for touch in (False, True):
        for scene in ("再開した会話の前の返事", "別の会話の本文を取っている途中", "別の会話の本文が取れなかった後"): stale_tab(b, touch, scene)

with sync_playwright() as p:
    b = p.chromium.launch(); print("browser", b.version, flush=True)
    # 閉じたスマホの幅でだけ、替わった先の行の行メモが開いた (幅 884 と 1700 は直す前から開かない)。直す前の版 (0e95eb3) に当てると後の試験は途中で止まるので、先に流す
    for gone in (False, True): held_target(b, True, "row", "#reply [data-pin]", gone, 412)
    press_changes(b)
    reply_actions(b)
    for touch in (False, True):
        gallery_first_reply(b, touch)
        for key, sel in (("fold", "#plist [data-fold=a]"), ("dest", "#cchips [data-s=pa]"),
                         ("tree", "#plist [data-session=pa]"), ("order", "#porder"), ("dead", "#pdead"),
                         ("side", "#stabs .add"), ("summary", "#ask summary"),
                         ("live", "#tstat [data-s=pa]"), ("row", "#reply [data-pin]"),
                         ("prev", "#prev"), ("model", "#cact [data-cmd=model]"),
                         ("effort", "#cact [data-cmd=effort]"), ("send", "#csend"),
                         ("new", "#plist [data-cwd='/x/a']")):
            if touch and key in ("new", "dead"): continue  # PC だけ
            for gone in (False, True): held_target(b, touch, key, sel, gone)
        previous_twice(b, touch)
        for sel in ("#spanel .sm .choice", "#spanel .a [data-pin]:not(:has(.choice))"):
            held_side(b, touch, "closed", sel, True)
        for gone in (False, True):
            for direction in ("prev", "next"): arrow_target(b, touch, direction, gone)
            if touch:
                for dx in (120, -120):
                    swipe_target(b, dx, gone)
                    if gone: swipe_target(b, dx, gone, True)
                if gone: swipe_target(b, 120, "start")
            for key, sel in (("near", "#newpop [data-cwd='/x/a']"), ("photo", "#cimgs [data-i='1']"),
                             ("gallery", "#cmedia button.mt"), ("chip", "#chips [data-s=pa]"), ("peer", "#member-list [data-peer=pa]")):
                if touch or key not in ("chip", "peer"): held_panel(b, touch, key, sel, gone)
            for key, sel in (("tab", "#stabs [data-n='1']"), ("choice", "#spanel .sm .choice"),
                             ("line", "#spanel .a [data-pin]:not(:has(.choice))"), ("plus", "#spanel .sm .addc.show")):
                held_side(b, touch, key, sel, gone)
    for name in LIST:
        for touch in (False, True):
            if name == "会話チップ" and not touch: continue  # 会話チップは閉じたスマホにだけ出る
            how = "指" if touch else "マウス"; pg = open_list(b, name, touch); r = moved(pg, name, touch)
            check(f"例 {'1' if name == '送信先リスト' else '2'} {name} ({how}): 押している間にほかの会話の返事が届いても、離すと押した会話が選ばれる", r["arrived"] and r["good"], r)
            check(f"例 3 {name} ({how}): 並びが変わっても、同じ位置に来た別の会話は選ばれない", r["arrived"] and r["sess"] == r["want"], r)
            check(f"例 4 {name} ({how}): 押している間は描き直さず、離した後に届いた会話が一番上に出る", r["arrived"] and r["still"] and r["after"][0] == r["other"], r)
            if not touch and name == "送信先リスト":
                if not r["good"]: pg.locator(f'#cchips .chip[data-s="{r["want"]}"]').click()  # 旧版: 効かなかった分を、何も届かない時に押して選ぶ
                ids = keys(pg, name); at = ids.index(pg.evaluate("chatPin()")); to = ids[at + 1] if at + 1 < len(ids) else ids[at - 1]
                pg.keyboard.press("ArrowDown" if at + 1 < len(ids) else "ArrowUp"); check("例 5 離した後も ↑↓ で送り先が 1 つ移る", until(pg, "(s) => chatPin() === s", to), (ids, at, pg.evaluate("chatPin()")))
            if touch: show(pg, name, True); want = next(x for x in keys(pg, name)[1:] if x != pg.evaluate("SESS")); pg.locator(f'{LIST[name][1]}[data-{LIST[name][2]}="{want}"]').first.tap(); check(f"{name}: 1 回の tap で選ばれる", until(pg, LIST[name][3], want, 1500), pg.evaluate("SESS"))
            pg.context.close()

    # 稼働リストは送信先リストの上にある。押している間に行が増えて送信先リストが下がると、指の下に隣の会話や『許可』が来る
    for touch, what, fx, label in ((True, "perm", .5, "許可待ちが増えても"), (True, "perm", .93, "許可待ちが増えても (一番上の行の右端)"), (True, "note", .5, " Bot の知らせが増えても"), (False, "perm", .5, "許可待ちが増えても")):
        how = "指・幅 884" if touch else "マウス"; r = grows(b, touch, what, fx)
        check(f"例 3 送信先リスト ({how}): 押している間に稼働リストへ{label}、離すと押した会話が選ばれ、/approve は 0 件", r["arrived"] and r["good"] and r["sess"] == r["want"] and r["approve"] == [], r)
        check(f"例 4 送信先リスト ({how}): 押している間に稼働リストへ{label}、行は動かず、離した後に稼働リストへ出る", r["arrived"] and r["still"] and r["fresh"], r)

    # 押していない時と、離した後の更新の速さ
    pg = open_list(b, "送信先リスト", False); last = keys(pg, "送信先リスト")[-1]; reply(last)
    check("例 5 押していない時は、2 秒ごとの見回りで届いた会話が一番上に出る", until(pg, "(s) => document.querySelector('#cchips .chip[data-s]:not([data-s=\"\"])').dataset.s === s", last, 4000), keys(pg, "送信先リスト"))
    ids = keys(pg, "送信先リスト"); pin = pg.evaluate("chatPin()"); p1 = Press(pg, False); p1.down(pg.locator(f"#cchips .chip[data-s='{ids[1]}']")); got = arrive(pg, ids[-1]); still = keys(pg, "送信先リスト") == ids
    pg.mouse.move(850, 300); p1.up(); pg.wait_for_timeout(100)
    check("例 4 マウスを行の外へ出して離すと、何も選ばず、すぐ新しくなる", got and still and pg.evaluate("chatPin()") == pin and keys(pg, "送信先リスト")[0] == ids[-1], (got, still, pg.evaluate("chatPin()"), keys(pg, "送信先リスト")))
    ids = keys(pg, "送信先リスト"); pg.locator(f"#cchips .chip[data-s='{ids[1]}']").dispatch_event("pointerdown", {"pointerType": "mouse", "buttons": 1, "bubbles": True}); got = arrive(pg, ids[-1]); still = keys(pg, "送信先リスト") == ids
    pg.mouse.move(800, 310); pg.wait_for_timeout(100)
    check("離した知らせが来なくても、次にマウスを動かすと新しくなる (止まったままにならない)", got and keys(pg, "送信先リスト")[0] == ids[-1], (got, still, keys(pg, "送信先リスト")))
    pg.context.close()

    # 会話チップを指で横に送っている間: 途中で pointercancel が来ても、指を離すまで描き直さない
    pg = open_list(b, "会話チップ", True); ids = keys(pg, "会話チップ"); sess = pg.evaluate("SESS"); pg.evaluate("window.cancelled = 0; addEventListener('pointercancel', () => cancelled++, true)")
    pg.evaluate(KEEP, "#chips .chip"); p1 = Press(pg, True); p1.down(pg.locator("#chips .chip").nth(2)); x, y = p1.xy
    for d in (15, 30, 60): p1.send("touchMove", x - d, y); pg.wait_for_timeout(20)
    got = arrive(pg, ids[-1]); pg.wait_for_timeout(600); still = pg.evaluate(SAME, "#chips .chip"); gone = pg.evaluate("cancelled"); p1.up(); fresh = until(pg, "(s) => [...document.querySelectorAll('#chips .chip')].map((e) => e.dataset.s).find(Boolean) === s", ids[-1], 900)
    check("例 4 会話チップを指で横に送っている間は描き直さず、離して 0.4 秒ほどで新しくなる", got and gone > 0 and still and fresh and pg.evaluate("SESS") == sess, (got, gone, still, fresh, pg.evaluate("SESS"), sess)); pg.context.close()

    for touch in (False, True):
        how = "指" if touch else "マウス"
        got, still, shut, now = note(b, touch, list(range(2, 17)))
        check(f"上限の注意書きの × ({how}): 押している間に一覧の中身が替わっても、押した 2 番だけを閉じる", got and shut == [(2, made(2))], (got, shut))
        check(f"上限の注意書き ({how}): 押している間は描き直さず、離した後に新しくなる", got and still and now != "なし" and 1 not in now and 16 in now, (got, still, now))
        got, still, shut, now = note(b, touch, list(range(2, 16)))
        check(f"上限の注意書きの × ({how}): 押している間に 14 本に減っても、押した 2 番だけを閉じ、離した後に注意書きが消える", got and still and shut == [(2, made(2))] and now == "なし", (got, still, shut, now))
        got, still, shut, now = note(b, touch, list(range(3, 18)))
        check(f"上限の注意書きの × ({how}): 2 番が消えたら閉じない", got and still and not shut and 2 not in now, (got, shut, now))
        sent, shown = ask(b, touch, "drop", remove_question)
        check(f"待っている質問のボタン ({how}): 質問が消えたら送らない", not sent and shown == ["q1"], (sent, shown))
        for act in ("retry", "drop"):
            sent, shown = ask(b, touch, act, more); check(f"待っている質問のボタン {act} ({how}): 押している間に質問が増えても、押した質問に 1 回だけ効き、離した後に増えた質問が出る", sent == [(1, "q2", act)] and "q3" in shown, (sent, shown))
        sent, shown = ask(b, touch, "drop", swap); check(f"待っている質問のボタン ({how}): 押している間に別のサイドチャットに替わったら、離しても何も送らない", sent == [] and shown == ["q2"], (sent, shown))
    pg, posts = side_page(b, True, {"ns": list(range(1, 16)), "q": {1: [Q(1)]}}); pg.locator("#stabs .add").click(); pg.locator("#snote button[data-n='2']").tap(); pg.wait_for_timeout(500)
    check("上限の注意書きの ×: 1 回の tap で効く", [j["n"] for k, j in posts if k == "close"] == [2], posts); pg.context.close()
    pg, posts = side_page(b, True, {"ns": [1], "q": {1: [Q(1)]}}); pg.locator("#stabs button[data-n='1']").tap(position={"x": 12, "y": 10}); pg.locator("#spanel [data-qa='retry']").tap(); pg.wait_for_timeout(500)
    check("待っている質問のボタン: 1 回の tap で効く", [j["id"] for k, j in posts if k == "queue"] == ["q1"], posts); pg.context.close()
    for touch, w in ((True, 884), (True, 412), (False, 1700)):
        choice_case(b, "other", touch, w)
        for kind in ("new", "order"): folder_case(b, kind, touch, w)
    for kind in ("next", "clear", "row", "same", "redraw", "mirror-other", "mirror-same", "key", "pane-turn",
                 "pane-same", "pane-status", "delayed-before", "delayed-after", "cancel"):
        choice_case(b, kind, touch=kind != "key")
    choice_case(b, "same", False)
    for touch in (False, True):
        folder_case(b, "gone", touch, 884)
        folder_controls(b, touch)
    for origin in ("選択肢ボタン", "普通の行", "サイドボタン"):
        press_to_side(b, origin)
    folder_case(b, "gone-held", False, 1700)
    folder_case(b, "gone-late", False, 1700)
    folder_case(b, "gone-after", True, 884)
    b.close()
print(f"FAIL {fail} 件" if fail else "all ok")
sys.exit(1 if fail else 0)
PY
