#!/usr/bin/env bash
# 稼働リストの許可ボタン・Bot許可ボタン・回答ボタンを押している間に一覧が替わっても、別の許可・回答を送らない (rmv-m5zr)。
# 押し始めた物・離した所・click の的・最新の一覧の 4 つがそろった時だけ、1 回の押下で 1 回送る。指とマウスの両方で押す。キーは打たない。
# 画面から出る GET 以外は全部ページの手前で受けて記録する (試験用の rmv にも届かない)。orca / herdr / rex などの道具は全部 /usr/bin/false。本物の state・端末は触らない。
# 2 本指や押し直しの後に click が来る順は Chromium では自然に出ないので、その場面だけ detail 1 の click を作って投げる。自然な押下とは別に数える。
# 実行: bash test/press-approve.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
#   N=10 で場面ごとの回数、ONLY=<正規表現> で場面の名前を絞る、REC=<ファイル> に 1 回 1 行の記録 (押した物・離した所・送った本文) を残す
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
mkdir -p "$TMP/state/history" "$TMP/home"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
[ "$PORT" != 4310 ] || exit 1
BASE="http://127.0.0.1:$PORT"
F=/usr/bin/false
env -i PATH="$PATH" HOME="$TMP/home" TMPDIR="$TMP" LANG=ja_JP.UTF-8 RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" \
  RMV_ORCA_BIN=$F RMV_HERDR_BIN=$F RMV_REX_BIN=$F RMV_CODEX_BIN=$F RMV_PS_BIN=$F RMV_LSOF_BIN=$F RMV_OPEN_BIN=$F RMV_PBCOPY_BIN=$F RMV_PBPASTE_BIN=$F RMV_OSASCRIPT_BIN=$F \
  RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_ORCA_BOTS_DIR="$TMP/bots" \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$A/test/cdn" "${N:-1}" "${ONLY:-}" "${REC:-$TMP/rec.jsonl}" <<'PY'
import json, re, sys, time
import atexit
from playwright.sync_api import sync_playwright
base, cdn, N, only, rec = sys.argv[1], sys.argv[2], int(sys.argv[3]), re.compile(sys.argv[4]), open(sys.argv[5], "w")
MARKED = "marked@14.1.2/lib/marked.umd.js"
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
YN, NY, PLAN = ["許可する", "許可しない"], ["許可しない", "許可する"], ["Yes, and use auto mode", "Yes, manually approve edits"]
HOLD = 420  # 指は約 0.5 秒で長押しになる。超えた回は数えず、やり直す

# ---- 作り物の一覧
def conv(k, ts=0, **x):
    return dict(name=f"20261220T10{30 - ts:02d}00{k}-{k}.md", session=f"p{k}", repo=f"repo-{k}", cwd=f"/x/{k}", ts=f"2026-12-20T10:{30 - ts:02d}:00+09:00", title="", head=f"会話 {k}", live=True, terminal=f"t{k}") | x
def P(k, kind="approve", pid=None, choices=None, **approval):  # 許可待ち・回答待ちの行
    p = dict(id=pid or f"id-{k}", tool="Bash", detail=f"cmd {pid or k}")
    if kind == "bot": p.update(orca=True, worker=f"w-{k}", approval=dict(approvalId=p["id"], dispatchId=f"d-{k}", tool="Bash", detail=f"cmd {k}", more=0) | approval)
    if kind == "ask": p.update(tool="AskUserQuestion", ask=dict(kind="question", q=f"実行しますか {k}", choices=choices or YN))
    if kind == "plan": p.update(tool="ExitPlanMode", detail="", ask=dict(kind="plan", choices=choices or PLAN))
    return conv(k, perm=p)
def note(k, kind="ask"): return dict(name=f"botitem-{k}.md", session=f"botitem-{k}", bot="Bot", repo="", cwd="", ts="2026-12-20T10:00:00+09:00", head=f"件名 {k}", live=False, notice=dict(kind=kind, number=1, seen=False, session=None))
BOTPERM = dict(name="botperm-z", session="bot-z", bot="Bot", repo="", cwd="", ts="2026-12-20T10:00:00+09:00", head="", live=False, perm=dict(id="id-z", tool="Bash", detail="cmd z"))
def btn(k, n=2): return f"#tstat button:is([data-approve='p{k}'], [data-worker-approve='p{k}'], [data-answer='p{k}'][data-n='{n}'])"
def post(r, n=2):  # その行のボタンを押した時に出るはずの POST
    s, p = r["session"], r["perm"]
    if "ask" in p: return ["answer", dict(session=s, id=p["id"], n=n, choices=p["ask"]["choices"])]
    if "approval" in p: return ["approve-worker", dict(session=s, dispatchId=p["approval"]["dispatchId"], approvalId=p["approval"]["approvalId"])]
    return ["approve", dict(session=s, id=p["id"])]
KINDS = ("approve", "bot", "plan")
def kinds(n): return [KINDS[n // 4 % 3]] * 3 if n % 4 == 3 else [KINDS[(i + n) % 4 % 3] for i in range(3)]  # A・B・C のボタンの種類。混ぜる回と、3 つとも同じ回

# ---- 画面
INIT = """window.T = { swallow: false, eaten: 0, real: 0, landed: 0, down: null };
T.tag = (e) => { const r = e?.closest?.("[data-s]"); return r ? `${r.closest("#tstat") ? "稼働" : r.closest("#cchips") ? "送信先" : "他"} ${r.dataset.s}` : "外"; }; // 記録に出す的は data-s だけ
addEventListener("touchend", () => { T.lift = performance.now(); }, { capture: true, passive: true }); // 指を離した時刻 (hop の記録)
addEventListener("pointerdown", (ev) => { const b = ev.target.closest?.("#tstat button"); T.down = b && (b.dataset.approval ?? b.dataset.id); T.hop = { gap: T.lift == null ? null : performance.now() - T.lift, pc: !!document.querySelector("#tstat [data-s='pc']"), at: T.tag(ev.target), clicks: [] }; }, true); // 押した時に画面に出ていた許可・質問の id。hop の記録: 前に指を離してからの ms・稼働リストの行 pc・的
{ const f = fetch, last = {}; T.fetching = 0; window.fetch = (...a) => (T.fetching++, f(...a).finally(() => T.fetching--)); T.steady = (s, idle) => { const r = JSON.stringify(document.querySelector(s).getBoundingClientRect()), same = r === last[s] && !(idle && T.fetching); last[s] = r; return same; }; } // 決まった待ちの代わり: 外形が 2 フレーム続けて同じ (idle なら取り途中の fetch も 0)
const cut = AbortSignal.timeout.bind(AbortSignal); AbortSignal.timeout = (ms) => cut(ms >= 30000 ? 300 : ms); // 結果不明の時間切れを 30 秒待たない
addEventListener("click", (ev) => {
  if (!ev.isTrusted) { if (ev.detail && ev.target.closest?.("#tstat button")) T.landed++; return; }
  T.real++; T.hop?.clicks.push(T.tag(ev.target)); if (T.swallow) { T.eaten++; ev.stopImmediatePropagation(); ev.preventDefault(); } // A の自然な click を止めておく
}, true);"""  # 画面の部品より先に登録する (後から足すと、守りの後ろに並ぶ)
class Page:
    marks = None  # 区切りの時刻 (外へずらす場面) と hop の記録。外へずらす場面は 押し始め t0 からの ms、Python の time.time()
    def ms(self, t=None): return round(((time.time() if t is None else t) - self.t0) * 1000, 1)
    def mark(self, k, t):
        if self.marks is not None: self.marks.setdefault(k, []).append([self.ms(t), self.ms()])  # route が受けた時刻と返し終えた時刻
    def __init__(self, touch, w, rows, chips=False):
        kw = dict(viewport={"width": w, "height": 900 if w == 412 else 1000}, user_agent=UA, is_mobile=True, has_touch=True) if touch else dict(viewport={"width": w, "height": 900})
        self.ctx = browser.new_context(locale="ja-JP", service_workers="block", **kw); self.ctx.add_init_script(INIT)
        self.pg = pg = self.ctx.new_page(); self.touch, self.rows, self.posts, self.errors, self.fail, self.hung, self.phases, self.t0, self.held, self.redo = touch, rows, [], [], [], [], None, None, 0, False
        pg.on("pageerror", lambda e: self.errors.append(str(e))); pg.route("**/*", self.guard); pg.goto(base)
        pg.wait_for_function("all.length > 0 || botNotes.length > 0"); pg.wait_for_function("!!document.querySelector('#tstat').firstChild || !tstatList.length"); pg.wait_for_function("T.steady('#tstat', true)", polling="raf")
        if chips and pg.evaluate("document.body.classList.contains('chat-closed')"): pg.locator("#ctoggle").click(); pg.wait_for_function("T.steady('#cchips')", polling="raf")
        self.cdp = self.ctx.new_cdp_session(pg) if touch else None
    def guard(self, r):
        q = r.request
        if q.method not in ("GET", "HEAD"):
            self.posts.append([q.url.rsplit("/", 1)[1], q.post_data_json]); how = self.fail.pop(0) if self.fail else ""
            if how == "hang": return self.hung.append(r)  # 返事をしない = 画面の側が時間切れにする
            if how == "drop": return r.abort()
            return r.fulfill(status=409, body="許可待ちはもう無い") if how else r.fulfill(json={"ok": True})
        if not q.url.startswith(base): return r.fulfill(path=f"{cdn}/{MARKED}") if q.url.endswith(MARKED) else r.abort()
        t = time.time()
        if q.url.endswith("/history"): r.fulfill(json=self.rows, headers={"x-rmv-live": "ok"}); return self.mark("history", t)
        m = re.search(r"/history/.*-(\w+)\.md$", q.url)
        if not m: return r.continue_()
        r.fulfill(body=f"会話 {m[1]} の返事。\n\n終了: OK", content_type="text/plain; charset=utf-8"); self.mark("本文", t)
    def close(self):
        for r in self.hung:
            try: r.abort()
            except Exception: pass
        self.ctx.close()
    def js(self, s, a=None): return self.pg.evaluate(s, a)
    def wait(self, ms): self.pg.wait_for_timeout(ms)
    def sent(self): return [p for p in self.posts if p[0] in ("approve", "approve-worker", "answer", "send", "seen")]
    def where(self): return self.js("[chatPin(), SESS, livesOpen, noteMore]")
    def change(self, rows=None, msg=False):  # 一覧を差し替えて、2 秒ごとの見回りと同じ取り直しをすぐ起こす。届いたかを返す (届かずに緑、を防ぐ)
        if msg: self.js("document.getElementById('cnote').textContent = '許可待ちはもう無い'")
        if rows is None: return True
        now = "JSON.stringify([all, botPerms, botNotes])"; was = self.js(now); self.rows = rows; self.js("poll()"); return self.js(now) != was
    def latest(self): return self.js("(() => { const h = tstat.innerHTML; tstatHtml = null; renderChat(); return h === tstat.innerHTML; })()")  # 今出ている稼働リストが最新の一覧と同じか
    def at(self, sel, fx=.5, fy=.5):
        l = self.pg.locator(sel).first; l.wait_for(state="visible", timeout=3000); l.scroll_into_view_if_needed(); r = l.bounding_box(); return [r["x"] + r["width"] * fx, r["y"] + r["height"] * fy]
    def under(self, x, y): return self.js("([x, y]) => { const e = document.elementFromPoint(x, y)?.closest('button, .trow, .chip'); return e ? `${e.closest('.trow, .chip')?.dataset.s ?? ''} ${e.tagName === 'BUTTON' && !e.matches('.chip') ? e.innerText : '行'}` : '外'; }", [x, y])
    def fingers(self, kind, *pts, r=1): self.cdp.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [dict(x=x, y=y, id=i, radiusX=r, radiusY=r) for x, y, i in pts]})
    def down(self, xy, r=1):
        self.xy = xy
        if not self.touch: self.pg.mouse.move(*xy)
        self.t0 = time.time()
        if self.touch: self.fingers("touchStart", (*xy, 1), r=r)
        else: self.pg.mouse.down()
    def move(self, x, y):
        self.xy = [x, y]; self.fingers("touchMove", (x, y, 1)) if self.touch else self.pg.mouse.move(x, y)
    def up(self):
        self.held = max(self.held, (time.time() - self.t0) * 1000); self.fingers("touchEnd") if self.touch else self.pg.mouse.up()
    def tap(self, sel, n=.5): self.down(self.at(sel, fy=n)); self.up()
    def eat(self, sel):  # A を普通に押して離し、出た click を止めておく
        self.js("T.swallow = true"); self.tap(sel); self.wait(20); n = self.js("T.eaten"); self.js("T.swallow = false"); return n == 1
    def throw(self, *ks):  # 遅れて来た click を作って、その会話のボタンに投げる。着いた数を返す
        was = self.js("T.landed")
        for k in ks: self.js("(s) => document.querySelector(s)?.dispatchEvent(new PointerEvent('click', { detail: 1, bubbles: true, cancelable: true, pointerType: 'touch' }))", btn(k))
        return self.js("T.landed") - was

# ---- 数える
fail, total, seen = 0, dict(natural=0, made=0, thrown=0, sent=0, wrong=0, gone=0, missing=0, redo=0), {}
log, cnt = {}, {}  # 時間の記録: 場面ごとに全試行の [n, k, held, redo, 秒] (丸めない)。k が 1 以上 = やり直しが出た。cnt = 場面ごとの [送った件数, 期待した件数] (数だけ)
atexit.register(lambda: print("時間の記録 " + json.dumps({"場面": log, "件数": cnt, "やり直し": total["redo"], "N": N, "ONLY": only.pattern}, ensure_ascii=False), flush=True))
def extra(xs, ys):  # xs のうち ys に無い分 (同じ物が 2 回なら 2 回目を数える)
    ys = list(ys); return [x for x in xs if not (x in ys and (ys.remove(x) or True))]
def alive(g): return {r["perm"]["id"] for r in g.rows if "perm" in r and not {"answered", "personOnly"} & r["perm"].get("approval", {}).keys()}  # 最新の一覧で押せる許可・質問の id
def case(ex, name, touch, w, run, made=False, key=None):  # run(n) → (Page, 期待する POST, そのほかの条件 {名前: 真偽})。made = click を作って投げる場面
    global fail
    how = "指" if touch else "マウス"; label = f"例 {ex} {name} ({how} {w})"
    if not only.search(label): return
    good, bad, got = 0, None, []
    for n in range(N):
        for k in range(8):
            t = time.time()
            g, want, more = run(n); late = g.redo or touch and g.held > HOLD
            log.setdefault(label, []).append([n, k, g.held, g.redo, time.time() - t] + ([g.marks] if g.marks else []))
            if not late or k == 7: break
            total["redo"] += 1; g.close()
        sent = g.sent(); ph = g.phases or [(sent, want)]; over, miss = [x for s, w in ph for x in extra(s, w)], sum(len(extra(w, s)) for s, w in ph); ids = alive(g); gone = sum((x[1].get("approvalId") or x[1].get("id") or "") not in ids for x in over if x[0] != "seen"); wrong = len(over) - gone; thrown = g.js("T.landed")
        more = {**more, "狙った押し方ができた": not late, "画面のエラーなし": not g.errors}; ok = sent == want and all(more.values())
        total["made" if made else "natural"] += 1; total["thrown"] += thrown; total["sent"] += len(sent); total["wrong"] += wrong; total["gone"] += gone; total["missing"] += miss; cnt.setdefault(label, []).append([len(sent), len(want)])
        rec.write(json.dumps(dict(case=label, n=n + 1, made=made, pressed=g.pressed, released=g.released, held=round(g.held), real=g.js("T.real"), thrown=thrown, want=want, sent=sent, wrong=wrong, gone=gone, missing=miss, ok=ok, failed=[k for k, v in more.items() if not v], errors=g.errors, marks=g.marks), ensure_ascii=False) + "\n"); rec.flush()
        good += ok; got.append(json.dumps(sent, ensure_ascii=False)); bad = bad or (None if ok else dict(sent=sent, want=want, failed=[k for k, v in more.items() if not v], errors=g.errors[:1])); g.close()
    seen.setdefault(key or f"{name}", {})[how] = sorted(set(got)); fail += good != N
    print(f"{'ok  ' if good == N else 'FAIL'} {label}: {good}/{N}" + (f" {json.dumps(bad, ensure_ascii=False)}" if bad else ""), flush=True)

def press(touch, w, before, after, sel, want, fy=.5, msg=False, after_press=None, moved=None, check=None, ready=None, r=1):  # 自然な押下 1 回: 押す → 一覧が替わる → 離す
    g = Page(touch, w, before)
    if ready: ready(g); g.wait(150)
    was = g.where(); xy = sel(g) if callable(sel) else g.at(sel, fy=fy); g.pressed = g.under(*xy)
    g.down(xy, r); ok = g.change(after, msg) if after != before else True; g.wait(30)
    if moved: g.move(xy[0] + moved[0], xy[1] + moved[1]); g.wait(20)
    g.released = g.under(*g.xy); g.up(); g.wait(600 if touch else 200)
    more = {"一覧が届いた": ok, "離した後は最新の一覧": g.latest()}
    more |= check(g, was) if check else {"送り先・表示は前のまま": g.where() == was}
    return g, want, more
def both(ex, name, sizes, *a, **k):  # 指とマウスで同じ場面
    for touch, w in zip((True, False), sizes):
        if w: case(ex, name, touch, w, lambda n: press(touch, w, *a, **k), key=f"{name} {sizes}")
S, L = (412, 800), (884, 1700)  # 幅 (指, マウス)。412 = 閉じたスマホ、884 = 開いた Fold
JA = dict(approve="許可ボタン", bot="Bot許可ボタン", plan="回答ボタン")

with sync_playwright() as p:
    browser = p.chromium.launch(); print("browser", browser.version, flush=True); began = time.time()

    # 例 1・2・3: 3 種類のボタン。b を押している
    for k in KINDS:
        a, b, c = P("a", k), P("b", k), P("c", k); abc = [a, b, c]
        both(1, f"{JA[k]}: 割り込みなし", L, abc, abc, btn("b"), [post(b)]); both(1, f"{JA[k]}: 割り込みなし", S, abc, abc, btn("b"), [post(b)])
        both(2, f"{JA[k]}: 上に 1 行増える", L, [a, b], [c, a, b], btn("b"), [post(b)]); both(2, f"{JA[k]}: 下に 1 行増える", S, [a, b], [a, b, c], btn("b"), [post(b)])
        both(3, f"{JA[k]}: 押した行が消える", L, abc, [a, c], btn("b"), []); both(3, f"{JA[k]}: 押した行が消える", S, abc, [a, c], btn("b"), [])
    both(2, "許可ボタン: 下に Bot許可ボタンが来る", L, [P("a", "bot"), P("b")], [P("c"), P("a", "bot"), P("b")], btn("b"), [post(P("b"))])
    both(2, "許可ボタン: 下に質問の行が来る", L, [P("a", "ask"), P("b")], [P("c"), P("a", "ask"), P("b")], btn("b"), [post(P("b"))])
    for sizes in (S, L): both(2, "許可ボタン: ほかの会話だけが増える", sizes, [P("a"), P("b"), conv("x", 1)], [P("a"), P("b"), conv("w"), conv("v"), conv("x", 1)], btn("b"), [post(P("b"))])
    edge = lambda g: (lambda t: [t[0], t[1] - 5])(g.at(btn("b"), fy=1))  # ボタンの下の端から 5px
    for touch, w in ((True, 412), (False, 800), (False, 1700)): case(2, "許可ボタンの下の端: 知らせの字でボタンが動く", touch, w, lambda n: press(touch, w, [P("b"), P("a")], None, edge, [], msg=True))
    def first(g):  # 最初の許可ボタンが出る所を先に調べ、出ていない一覧に戻してから押す
        g.change([P("c"), conv("x", 1), conv("y", 2)]); g.wait(250); xy = g.at("#tstat button"); g.change([conv("x", 1), conv("y", 2)]); g.wait(250); return xy
    for sizes in (S, L): both(2, "ボタンの無い所を押している間に最初の許可が出る", sizes, [conv("x", 1), conv("y", 2)], [P("c"), conv("x", 1), conv("y", 2)], first, [], check=lambda g, was: {"許可ボタンは出た": g.js("!!document.querySelector('#tstat button')")})
    both(3, "許可ボタン: 同じ会話で次の許可に替わる", L, [P("b", pid="id-b")], [P("b", pid="id-b2")], btn("b"), [])
    both(3, "Bot許可ボタン: 『許可済み』に変わる", L, [P("a", "bot"), P("b", "bot")], [P("a", "bot"), P("b", "bot", answered=True)], btn("b"), [])
    both(3, "Bot許可ボタン: 『人しか押せない』に変わる", L, [P("a", "bot"), P("b", "bot")], [P("a", "bot"), P("b", "bot", personOnly=True)], btn("b"), [])
    picked = lambda s: lambda g, was: {"押した行の会話だけが選ばれる": g.where() == [s, s, *was[2:]]}
    both(3, "許可待ちの行の字: その許可だけが片付く", L, [P("a"), P("b")], [P("a"), conv("b")], "#tstat .trow[data-s='pb'] > span", [], check=picked("pb"))

    # 例 4: 拒否に当たる選択肢。b の『許可しない』(2 番) を押す。すぐ上の a は 2 番が『許可する』
    a, b, c = P("a", "ask", choices=NY), P("b", "ask", choices=YN), P("c", "ask", choices=YN)
    both(4, "拒否の選択肢: 割り込みなし", L, [a, b], [a, b], btn("b"), [post(b)])
    both(4, "拒否の選択肢: 上に 1 行増える", L, [a, b], [c, a, b], btn("b"), [post(b)])
    both(4, "拒否の選択肢: 押した行が消える", L, [P("a", "ask"), b, P("c", "ask", choices=NY)], [P("a", "ask"), P("c", "ask", choices=NY)], btn("b"), [])
    both(4, "拒否の選択肢: 選択肢の並びが替わる", L, [P("b", "plan", choices=YN)], [P("b", "plan", choices=NY)], btn("b"), [])

    # 例 5: ボタンでない行と、押していない時
    span = lambda s: f"#tstat {s} > span"; opened = lambda g: g.pg.locator("#tstat .lmore").click()
    both(5, "許可待ちの行の字: 上に 1 行増える", L, [P("a"), P("b")], [P("c"), P("a"), P("b")], span(".trow[data-s='pb']"), [], check=picked("pb"))
    both(5, "会話の行: 上に 1 行増える", (None, 1700), [conv("a", 1), conv("b", 2)], [conv("c"), conv("a", 1), conv("b", 2)], span(".lives .trow[data-s='pb']"), [], ready=opened, check=picked("pb"))
    both(5, "Bot通知欄の行: 上に 1 行増える", L, [conv("x", 1), note("a"), note("b")], [conv("x", 1), note("c"), note("a"), note("b")], span("[data-note='botitem-b']"), [["seen", {"name": "botitem-b.md"}]], check=lambda g, was: {"押した知らせだけが開く": g.js("SESS") == "botitem-b"})
    for what, rows in (("増える", lambda t: ([P("a"), *t], [P("c"), P("a"), *t])), ("消える", lambda t: ([P("a"), P("b"), *t], [P("b"), *t]))):
        x = [conv("x", 1), conv("y", 2)]
        both(5, f"『会話 N 件』の行: 上の行が{what}", (None, 1700), *rows(x), span(".lmore"), [], check=lambda g, was: {"会話の行の開閉だけが替わる": g.where() == [*was[:2], not was[2], was[3]]})
        both(5, f"『▼ Bot の知らせ N 件』の行: 上の行が{what}", L, *rows([*x, note("a", "done"), note("b", "done")]), span("[data-more]"), [], check=lambda g, was: {"知らせの開閉だけが替わる": g.where() == [*was[:3], not was[3]]})
        both(5, f"ボタンの無い Bot許可待ちの行: 上の行が{what}", L, *rows([BOTPERM, *x]), span(".bot-perm"), [])
    def idle(touch, w):
        g = Page(touch, w, [P("a"), P("b")]); g.pressed = g.released = "なし"; was = g.where(); ok = g.change([P("c"), P("b")]); return g, [], {"一覧が届いた": ok, "すぐ新しくなる": g.latest() and g.js("!!document.querySelector(\"#tstat [data-s='pc']\")"), "送り先・表示は前のまま": g.where() == was}
    for touch, w in ((True, 884), (False, 1700)): case(5, "何も押していない時の更新", touch, w, lambda n: idle(touch, w))

    # 例 5: ボタンの縁の普通のタップと、外へずらして離した時
    for k in KINDS:
        rows = [P("a", k), P("b", k)]; left = lambda d: lambda g: (lambda t: [t[0] + d, t[1]])(g.at(btn("b", 1 if k == "plan" else 2), fx=0)); want = [post(rows[1], 1 if k == "plan" else 2)]
        for d in (2, 5): case(5, f"{JA[k]}: 縁の外 {d}px を押す", True, 412, lambda n: press(True, 412, rows, rows, left(-d), want, r=12))
        case(5, f"{JA[k]}: 縁の内側から同じ行の中へ 8px ずらす", True, 412, lambda n: press(True, 412, rows, rows, left(4), want, moved=(-8, 0)))
    def away(touch, w):  # 外へずらして離す。保留した一覧は 0.9 秒以内に出る
        g = Page(touch, w, [P("a"), P("b")]); was = g.where(); xy = g.at(btn("b")); g.pressed = g.under(*xy); g.down(xy); g.marks = dict(押した=[g.ms()]); g.rows = [P("c"), P("a"), P("b")]  # 押している間の往復を 1 回に: 差し替え・届いたか・描き直していないか (CI の macOS で 420ms を超えた)
        get = "const now = () => JSON.stringify([all, botPerms, botNotes]); const was = now(), t = Date.now(), seen = () => [now() !== was, !document.querySelector(\"#tstat [data-s='pc']\"), t, Date.now()]"
        if touch: g.js(f"() => {{ {get}; T.p = poll().then(seen); }}")  # 指: 取り直しを待たずにずらし始める。取り直しが終わった時点の 2 つの値はページで控える
        else: ok, still, *tp = g.js(f"async () => {{ {get}; await poll(); return seen(); }}")
        g.marks["ずらし"] = [g.ms()]
        for d in (20, 80, 200): g.move(xy[0] - d, xy[1] + (d if touch else -d))  # touchMove は応答を待って返る
        g.marks["ずらし"].append(g.ms())
        if touch: ok, still, *tp, still2 = g.js("async () => [...await T.p, !document.querySelector(\"#tstat [data-s='pc']\")]"); g.marks["描き直さない"] = [still, still2]; still = still and still2  # 取り直しの時点と離す直前の両方
        g.marks["取り直し"] = [g.ms(x / 1000) for x in tp]  # ページの Date.now()
        if touch: g.marks["離す直前"] = [g.ms()]; g.up(); g.released = g.under(*g.xy)  # 指は離した後 400ms 描き直さない (ui/list.js:329)。記録だけの値なので離した後に取る
        else: g.released = g.under(*g.xy); g.marks["離す直前"] = [g.ms()]; g.up()
        try: g.pg.wait_for_function("document.querySelector(\"#tstat [data-s='pc']\")", timeout=900); fresh = True
        except Exception: fresh = False
        return g, [], {"一覧が届いた": ok, "押している間は描き直さない": still, "0.9 秒以内に最新の一覧": fresh and g.latest(), "送り先・表示は前のまま": g.where() == was}
    for touch, w in ((True, 884), (False, 1700)): case(5, "許可ボタン: 外へずらして離す", touch, w, lambda n: away(touch, w))

    # 例 5: click を作って投げる場面。どれも最後に、次の 1 本指 (マウス) の押下が押した物に 1 回だけ届くのを見る
    def end(g, rows, n, want, more, hit, next="c"):  # 重なった分の送信を控えてから、次の普通の押下を 1 回
        g.wait(60); got = g.sent(); g.wait(100 if n % 2 else 600); r = {x["session"][1:]: x for x in rows}[next]; k = len(g.posts); g.tap(btn(next)); g.wait(150); g.phases = [(got, want), (g.posts[k:], [post(r)])]
        return g, [*want, post(r)], {**more, "作った click が着いた": hit > 0, "次の押下までの送信が期待どおり": got == want, "次の押下は押した物に 1 回": g.posts[k:] == [post(r)]}
    CH = {"変化なし": {}, "ボタンがずれる": dict(msg=True), "行が増える": "add", "行が消える": "gone"}
    def overlap(n, how, ch):
        w = 412 if ch == "ボタンがずれる" else 884; ks = kinds(n); rows = [P(x, k) for x, k in zip("abc", ks)]; new = {"add": [P("x"), *rows], "gone": rows[1:]}.get(CH[ch]) if isinstance(CH[ch], str) else None
        g = Page(True, w, rows); A, B, C = (g.at(btn(x)) for x in "abc"); a, b, c = (*A, 1), (*B, 2), (*C, 3); when = ("離す途中", "離した直後", "0.3 秒後")[(n - 1) % 3] if n else "全部"; hit = 0  # 1 回目は 3 つの時に全部、2 回目からは 1 つずつ投げる
        def throw(t): return g.throw("a", "b", "c") if when in (t, "全部") else 0
        g.pressed = f"{g.under(*A)} + " + ("" if how == "1 本の取り消し" else g.under(*B)); g.released = how; g.t0 = time.time(); g.fingers("touchStart", a)
        if how != "1 本の取り消し": g.fingers("touchStart", a, b)
        ok = g.change(new, isinstance(CH[ch], dict) and CH[ch].get("msg", False))
        if how == "3 本目で C": g.fingers("touchEnd", b); hit += throw("離す途中"); g.fingers("touchStart", b, c); g.fingers("touchEnd", b)
        elif how.startswith("A") or how.startswith("B"): g.fingers("touchEnd", b if how.startswith("A") else a); hit += throw("離す途中")
        if "取り消し" in how: hit += throw("離す途中"); g.held = (time.time() - g.t0) * 1000; g.fingers("touchCancel")
        else: g.held = (time.time() - g.t0) * 1000; g.fingers("touchEnd")
        hit += throw("離した直後"); g.wait(300); hit += throw("0.3 秒後")
        return end(g, rows, n, [], {"一覧が届いた": ok}, hit)
    for how in ("A から離す", "B から離す", "3 本目で C", "1 本の取り消し", "2 本の取り消し"):
        for ch in CH: case(5, f"指が重なる・取り消し: {how}・{ch}", True, 412 if ch == "ボタンがずれる" else 884, lambda n: overlap(n, how, ch), made=True)

    def late(n, touch, w, when):  # A を離す → B を押す → B の位置に A の click
        ks = kinds(n); rows = [P(x, k) for x, k in zip("abc", ks)]; g = Page(touch, w, rows); ate = g.eat(btn("a")); hit, ok, want = 0, True, []
        if when == "B を押す前": hit += g.throw("b"); want = [post(rows[1])]
        B, C = g.at(btn("b")), g.at(btn("c")); out = [B[0], B[1] + 200] if touch else [300, 500]; g.pressed = g.under(*B)
        if when == "B の下の縁から隣の行へ 13px":  # 13px 下が隣の行になる、ボタンの中の一番上の点
            e = g.at(btn("b"), fy=1); B = next(([e[0], e[1] - d] for d in range(12, 0, -1) if g.under(e[0], e[1] - d).startswith("pb ") and g.under(e[0], e[1] - d + 13).startswith("pc ")), None) or e; g.pressed = g.under(*B)
        g.held = 0; g.down(B)
        if when.startswith("B を押している間"):
            if "増える" in when: ok = g.change([P("x"), *rows])
            if "消える" in when: ok = g.change([rows[0], rows[2]])
            hit += g.throw("b"); g.wait(20); want = [] if "消える" in when or "外へ" in when else [post(rows[1])]
        if "外" in when: g.move(B[0], B[1] + 8); g.move(*out); g.wait(20)
        if when == "B を外へずらした後": hit += g.throw("b")
        if "隣の行" in when: g.move(*([B[0], B[1] + 13] if touch else C)); g.wait(20)
        g.released = g.under(*g.xy); g.up()
        if when.endswith("離した 0.3 秒後"): g.wait(300)
        if when == "B を B の上で離した後": want = [post(rows[1])]
        if "離した" in when or "隣の行" in when: hit += g.throw("b")
        return end(g, rows, n, want, {"一覧が届いた": ok, "A の click を止めておけた": ate}, hit)
    for when in ("B を押す前", "B を押している間 (そのまま離す)", "B を B の上で離した後", "B を押している間 (行が増える)", "B を押している間 (B が消える)", "B を押している間 (外へずらす)", "B を外へずらした後", "B を外で離した直後", "B を外で離した 0.3 秒後", "B の下の縁から隣の行へ 13px"):
        case(5, f"前の押下の click が遅れて来る: {when}", True, 884, lambda n: late(n, True, 884, when), made=True)
    for when in ("B を外で離した直後", "B を隣の行で離した後"): case(5, f"前の押下の click が遅れて来る: {when}", False, 1700, lambda n: late(n, False, 1700, when), made=True, key=f"マウス {when}")

    def failed(n, touch, w, k, how):  # B の送信が失敗してボタンが戻った後に A の click が来ても送らず、押し直すと 1 回送る
        rows = [P(x, k) for x in "abc"]; g = Page(touch, w, rows); ate = g.eat(btn("a")); g.fail = [how]; B = g.at(btn("b")); g.pressed = g.released = g.under(*B); g.held = 0; g.down(B); g.wait(20); g.up(); g.wait(50)
        g.pg.wait_for_function("(s) => { const e = document.querySelector(s); return e && !e.disabled; }", arg=btn("b"), timeout=3000); one = len(g.sent()); hit = g.throw("b")
        return end(g, rows, n, [post(rows[1])], {"A の click を止めておけた": ate, "失敗は 1 回": one == 1}, hit, next="b")
    for k in KINDS:
        for how, ja in (("409", "409"), ("drop", "通信が切れる") if k == "approve" else ("hang", "時間切れ")):  # 許可ボタンの送信には時間切れが無い
            for touch, w in ((True, 884), (False, 1700)): case(5, f"{JA[k]}: 送信が失敗 ({ja}) した後に前の押下の click が来る", touch, w, lambda n: failed(n, touch, w, k, how), made=True)

    # 境目: 稼働リストと送信先リスト
    def two(n, order):  # 2 つのリストを 2 本の指で押し、その間に許可が 1 件増える
        rows = [P("a"), P("b"), conv("x", 1), conv("y", 2)]; g = Page(True, 884, rows, chips=True); was = g.where(); A, B = (*g.at(btn("b")), 1), (*g.at("#cchips .chip[data-s='py']"), 2); g.pressed = f"{g.under(*A[:2])} + {g.under(*B[:2])}"; g.released = order
        g.t0 = time.time(); g.fingers("touchStart", A); g.fingers("touchStart", A, B); ok = g.change([P("c"), *rows]); still = not g.js("!!document.querySelector(\"#tstat [data-s='pc']\")")
        g.fingers("touchEnd", B if order.startswith("稼働") else A); g.wait(30); g.held = (time.time() - g.t0) * 1000; g.fingers("touchEnd"); g.wait(900)
        return g, [], {"一覧が届いた": ok, "押している間は描き直さない": still, "両方離した後は最新の一覧": g.latest() and g.js("!!document.querySelector(\"#tstat [data-s='pc']\")"), "送り先・表示は前のまま": g.where() == was}
    for order in ("稼働リストから離す", "送信先リストから離す"): case("境目", f"2 つのリストの保留が重なる: {order}", True, 884, lambda n: two(n, order))
    def hop(n):  # 許可ボタンから外へずらして離し、保留が解ける前 (0.4 秒) に送信先リストの行を押す
        rows = [P("a"), P("b"), conv("x", 1), conv("y", 2)]; g = Page(True, 884, rows, chips=True); xy = g.at(btn("b")); g.down(xy); ok = g.change([P("c"), *rows])
        for d in (20, 80, 200): g.move(xy[0] - d, xy[1] + d); g.wait(10)
        to = g.at("#cchips .chip[data-s='py']"); g.pressed = g.under(*to)  # 押す所は 1 回目を離す前に測る。離した後の往復を 0.4 秒の保留の中に入れない (CI の macOS で 428ms かかり、解除の後に押した)
        g.up(); t = time.time(); g.wait(200); first_held = g.held; g.held = 0; g.down(to); g.wait(max(0, 550 - (time.time() - t) * 1000)); span = (time.time() - t) * 1000; g.released = g.under(*to); g.up(); g.wait(700)
        more = {"一覧が届いた": ok, "0.4 秒の予約が押している間に来た": span > 450, "押した会話が選ばれる": (s := g.js("[chatPin(), SESS]")) == ["py", "py"], "最新の一覧": g.latest() and g.js("!!document.querySelector(\"#tstat [data-s='pc']\")")}
        h = g.js("T.hop"); g.marks = {"1 回目の held (ms)": [first_held], "離して押すまで": [None if h["gap"] is None else round(h["gap"], 1)], "押した時に pc": [h["pc"]]}  # 1 回目の held は Python の time.time() で測る。離して押すまではページの時計で 1 回目の touchend から 2 回目の pointerdown までを測る (ともに ms)。T.hop は評価の後に読む。
        if g.sent() or g.errors or not all(more.values()): g.marks |= {"押した先": [h["at"]], "click": h["clicks"], "選択": s}  # 落ちた回だけ: 2 回目の的・その後の click の的・最終の [chatPin(), SESS]
        return g, [], more
    case("境目", "許可ボタンを離した直後に送信先リストの行を押す", True, 884, hop)
    def back(n, touch, w, k, gap, rows):  # 逆順: 送信先リストの行を押して外へずらし、一覧が替わり、離す。その保留 (指は 0.4 秒、マウスは次の描き直しまで) の間に許可ボタンを押す
        x = [conv("x", 1), conv("y", 2)]; g = Page(touch, w, [P("a", k), P("b", k), *x], chips=True); was = g.where(); stay = rows[-1] == P("b", k); old, to = g.at(btn("b")), g.at("#cchips .chip[data-s='py']"); g.down(to); g.wait(20)
        for xy in ([to[0] - 30, to[1]], [to[0] - 60, to[1]]) if touch else ([300, 500],): g.move(*xy); g.wait(8)
        drawn = "[...tstat.querySelectorAll('button')].map((b) => b.dataset.approval ?? b.dataset.id)"; was_drawn = g.js(drawn); ok = g.change([*rows, *x]); still = g.js(drawn) == was_drawn; g.up(); g.wait(gap if touch or not stay else max(gap, 50)); left = g.where() == was
        now = g.js("(s) => { const r = document.querySelector(s)?.getBoundingClientRect(); return r && [r.x + r.width / 2, r.y + r.height / 2]; }", btn("b")) or old
        g.pressed = g.under(*now); g.held = 0; g.down(now); g.wait(15); g.released = g.under(*now); g.up(); g.wait(600); shown = g.js("T.down")
        g.redo = shown != "id-b" and (stay or touch and gap < 400)  # b を押す前に描き直しが来た回は数えず、やり直す
        return g, [post(r) for r in rows if r["perm"]["id"] == shown], {"一覧が届いた": ok, "送信先リストを押している間は稼働リストを描き直さない": still, "離した後は最新の一覧": g.latest(), "取りやめた会話は選ばれない": left}
    for k in KINDS:
        for what, rows in (("消える", [P("a", k)]), ("次の許可に替わる", [P("a", k), P("b", k, pid="id-b2")]), ("上に 1 行増える", [P("c", k), P("a", k), P("b", k)])):
            for gap in (0, 250, 700) if N > 1 else (0,):
                for touch, w in ((True, 884), (False, 1700)): name = f"送信先リストを離した {gap / 1000:g} 秒後に{JA[k]}を押す: {what}"; case("境目", name, touch, w, lambda n: back(n, touch, w, k, gap, rows), key=name + ("" if "増える" in what else str(touch)))  # 消えた・替わった時は、押した時に見えている物が指 (保留中) とマウスで違う
    browser.close()

pairs = {k: v for k, v in seen.items() if len(v) == 2}; differ = [k for k, v in pairs.items() if v["指"] != v["マウス"]]
if not only.pattern: print(f"{'FAIL' if differ else 'ok  '} 例 5 指とマウスで送った先と回数が同じ: {len(pairs) - len(differ)}/{len(pairs)} 場面 {differ or ''}"); fail += bool(differ)
runs = total["natural"] + total["made"]
if not runs or total["made"] and not total["thrown"]: print("FAIL 調べた押下か、着いた作り物の click が 0 件"); fail += 1
print(f"押下 {runs} 回 (自然な click {total['natural']}・作った click を投げた場面 {total['made']}、着いた click {total['thrown']}) / 送信 {total['sent']} / 誤送 {total['wrong']} / 消えた対象への送信 {total['gone']} / 届くはずで届かない {total['missing']} / やり直し {total['redo']} / {time.time() - began:.0f} 秒")
print(f"FAIL {fail} 件" if fail else "all ok")
sys.exit(1 if fail else 0)
PY
