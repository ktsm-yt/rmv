#!/usr/bin/env bash
# クイックボタン『続き』を押している間に新着が来て送り先の表示が替わっても、押し始めた会話へ送る (rmv-ejn0)。
# 押し始めた会話が一覧から消えた・同じ端末で別の会話に替わった時はどこにも送らない。ボタンの外で離したら送らない。数字キーは今の送り先のまま。
# 指とマウスの両方で押す。キーは打たない (数字キーはページの中で KeyboardEvent を作って投げる)。
# 画面から出る GET 以外は全部ページの手前で受けて記録する (試験用の rmv にも届かない)。orca / herdr / rex などの道具は全部 /usr/bin/false。本物の state・端末は触らない。
# 2 本指の後の click は Chromium では自然に出ないので、その場面だけ detail 1 の click を作って投げる。
# 実行: bash test/press-quick.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
#   N=5 で場面ごとの回数、ONLY=<正規表現> で場面の名前を絞る、REC=<ファイル> に 1 回 1 行の記録を残す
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
import atexit, json, os, re, sys, time
from statistics import median
from playwright.sync_api import sync_playwright
base, cdn, N, only, rec = sys.argv[1], sys.argv[2], int(sys.argv[3]), re.compile(sys.argv[4]), open(sys.argv[5], "w")
MARKED = "marked@14.1.2/lib/marked.umd.js"
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"
HOLD = 420  # 指は約 0.5 秒で長押しになる。超えた回は数えず、やり直す
Q, NEXT = "#cact > .q[data-t='続き']", "#cact > .q[data-t='全て推奨']"

def conv(k, ts=0, **x):
    return dict(name=f"20261220T10{30 - ts:02d}00{k}-{k}.md", session=f"p{k}", repo=f"repo-{k}", cwd=f"/x/{k}", ts=f"2026-12-20T10:{30 - ts:02d}:00+09:00", title="", head=f"会話 {k}", live=True, terminal=f"t{k}") | x
a, b, c = conv("a", 2), conv("b", 1, sid="s1"), conv("c", 0)
b2 = conv("b", 0, sid="s2", name="20261220T103000b2-b.md")  # 同じ端末 (session pb) で別の会話 (sid) に替わった行
b1 = conv("b", 0, sid="s1", name="20261220T103000b1-b.md")  # 同じ会話 (sid) の新しい行
b3 = conv("b", 0, sid="s3", name="20261220T103000b3-b.md")  # ◀ で前の会話 (s1) を表示している間に、端末が次の会話 (s2 → s3) に替わった行
b4 = conv("b", -1, sid="s2", name="20261220T103100b4-b.md")  # 押す前から端末の今の会話だった s2 の新しい返事 (会話は替わらない)
BA, CBA = [b, a], [c, b, a]

INIT = """window.T = { down: [], landed: 0, touches: 0, rel: {} };
addEventListener("pointerdown", (ev) => T.down.push(ev.target.closest?.(".q")?.dataset.t ?? (ev.target.closest?.("#cact") ? "#cact" : "外")), true);
addEventListener("touchstart", (ev) => { T.touches = Math.max(T.touches, ev.touches.length); }, true);
addEventListener("click", (ev) => { if (!ev.isTrusted && ev.detail && ev.target.closest?.(".q")) T.landed++; }, true);"""  # 画面の部品より先に登録する
# 指は離した時も押し始めたボタンが target になる。判定にはその瞬間の座標の下の要素を使う。
INIT += """
for (const type of ["touchstart", "touchmove", "touchend", "pointerdown", "pointermove", "pointerup"]) {
  addEventListener(type, ev => {
    if (type.startsWith("pointer") && ev.pointerType !== "mouse") return;
    const p = ev.changedTouches ? ev.changedTouches[0] : ev;
    const tag = e => e && [e.tagName, e.id, e.getAttribute("class"), e.closest(".q")?.dataset.t];
    const row = {wall: Date.now(), now: performance.now(), ts: ev.timeStamp, buttons: ev.buttons,
      xy: p && [p.clientX, p.clientY], target: tag(ev.target)};
    (T.rel[type] ??= []).push(row);
    if (!p || (type !== "touchend" && type !== "pointerup")) return;
    const hit = document.elementFromPoint(...row.xy);
    const q = document.querySelector(SEL_Q), next = document.querySelector(SEL_NEXT);
    const rect = e => {
      if (!e) return null;
      const r = e.getBoundingClientRect();
      return [r.left, r.top, r.right, r.bottom];
    };
    Object.assign(row, {hit: tag(hit), q: rect(q), next: rect(next),
      inQ: q?.contains(hit), onNext: q !== next && hit?.closest(".q") === next});
  }, {capture: true, passive: true});
}
""".replace("SEL_Q", json.dumps(Q)).replace("SEL_NEXT", json.dumps(NEXT))

BARE = """
T.skipped = [];
{
  const listen = EventTarget.prototype.addEventListener;
  EventTarget.prototype.addEventListener = function(type, ...args) {
    if ((this == null || this === window || this === document) && /^(touch|pointer|mouse)/.test(type)) {
      T.skipped.push(type);
      return;
    }
    return listen.call(this, type, ...args);
  };
}
"""

def release_error(events, touch, rel):
    down, up = ("touchstart", "touchend") if touch else ("pointerdown", "pointerup")
    for name in (down, up):
        rows = (events or {}).get(name, [])
        if len(rows) != 1: return f"{name} {len(rows)} 回"
        if not rows[0].get("xy"): return f"{name} 座標なし"
    x0, y0 = events[down][0]["xy"]
    end = events[up][0]
    x, y = end["xy"]
    if not end.get("hit"): return "要素なし"
    q, nxt = end.get("q"), end.get("next")
    if not q or not nxt: return "矩形なし"
    def inside(r): return r[0] <= x < r[2] and r[1] <= y < r[3]
    if rel == "next":
        if not (inside(nxt) and end["onNext"]): return "隣のボタンを外れた"
    elif inside(q) or end["inQ"]: return "続きの内側"
    elif rel == "edge":
        if not (q[0] <= x < q[2] and abs(y - (q[1] - 6)) <= 1): return "上の縁から 6px 外ではない"
    elif abs(x - x0) > 1 or abs(y - (y0 - 80)) > 1: return "押した点の真上 80px ではない"

class Page:
    def __init__(self, touch, w, rows, pin=None, init=INIT):
        self.marks, self.next_ms, self.two_next_ms = {}, None, None
        kw = dict(viewport={"width": w, "height": 900 if w <= 412 else 1000}, user_agent=UA, is_mobile=True, has_touch=True) if touch else dict(viewport={"width": w, "height": 900})
        self.ctx = browser.new_context(locale="ja-JP", service_workers="block", **kw); self.ctx.add_init_script(init)
        self.pg = pg = self.ctx.new_page(); self.touch, self.rows, self.posts, self.errors, self.held, self.t0 = touch, rows, [], [], 0, None
        pg.on("pageerror", lambda e: self.errors.append(str(e))); pg.route("**/*", self.guard); pg.goto(base)
        pg.wait_for_function("all.length > 0"); pg.wait_for_timeout(300)
        if pg.evaluate("document.body.classList.contains('chat-closed')"): pg.locator("#ctoggle").click(); pg.wait_for_timeout(300)
        if pin: pg.evaluate("(s) => pickChip(s)", pin); pg.wait_for_timeout(300)
        self.cdp = self.ctx.new_cdp_session(pg) if touch else None; self.js("T.down = []; T.rel = {}")  # 送信欄を開いた押下は数えない
    def guard(self, r):
        q = r.request
        if q.method not in ("GET", "HEAD"):
            try: j = q.post_data_json
            except Exception: j = None
            self.posts.append([q.url.rsplit("/", 1)[1], j]); return r.fulfill(json={"ok": True})
        if not q.url.startswith(base): return r.fulfill(path=f"{cdn}/{MARKED}") if q.url.endswith(MARKED) else r.abort()
        if q.url.endswith("/history"): return r.fulfill(json=self.rows, headers={"x-rmv-live": "ok"})
        m = re.search(r"/history/.*-(\w+)\.md$", q.url)
        return r.fulfill(body=f"会話 {m[1]} の返事。\n\n終了: OK", content_type="text/plain; charset=utf-8") if m else r.continue_()
    def js(self, s, x=None): return self.pg.evaluate(s, x)
    def wait(self, ms): self.pg.wait_for_timeout(ms)
    def sent(self): return [p[1].get("name") for p in self.posts if p[0] == "send"]
    def to(self): return self.js("chatTo()?.name ?? null")
    def label(self): return self.js("document.getElementById('cto').dataset.chatName ?? ''")
    def change(self, rows):  # 一覧を差し替えて、2 秒ごとの見回りと同じ取り直しをすぐ起こす。届いたかを返す (届かずに緑、を防ぐ)
        was = self.js("JSON.stringify(all)"); self.mark("前一覧")
        self.rows = rows; self.js("poll()"); self.mark("poll")
        self.wait(60); self.mark("60ms 待ち")
        now = self.js("JSON.stringify(all)"); self.mark("後一覧")
        return now != was
    def timing(self, label, kind, n=0, k=0):
        # 離した後に保存済みの記録だけを読む。移動とフレームはページの時計で比べる。
        start = time.perf_counter()
        try:
            data = self.js("""async touch => {
              const e = T.rel;
              const down = (touch ? e.touchstart : e.pointerdown)[0].now;
              const end = (touch ? e.touchend : e.pointerup)[0].now;
              const move = (touch ? e.touchmove : e.pointermove)?.find(m => m.now >= down && (touch || m.buttons === 1));
              const history = performance.getEntriesByName(location.origin + "/history", "resource")
                .filter(r => r.startTime <= end && r.responseEnd >= down)
                .map(r => [r.startTime, r.responseStart, r.responseEnd]);
              const result = {down, move: move?.now ?? null, end, history};
              const type = "long-animation-frame";
              if (!globalThis.PerformanceObserver?.supportedEntryTypes?.includes(type))
                return {...result, status: "unsupported"};
              const entries = [];
              const observer = new PerformanceObserver(list => entries.push(...list.getEntries()));
              observer.observe({type, buffered: true});
              await new Promise(resolve => setTimeout(resolve, 100));
              entries.push(...observer.takeRecords());
              observer.disconnect();
              const frames = entries.filter(f => f.duration > 50 && f.startTime < end && f.startTime + f.duration > down)
                .map(f => ({
                  start: f.startTime, duration: f.duration, render: f.renderStart, layout: f.styleAndLayoutStart,
                  scripts: f.scripts.map(s => ({
                    start: s.startTime, duration: s.duration, pos: s.sourceCharPosition,
                    name: ["poll", "renderChips", "renderChat", "renderProjects", "show"].includes(s.sourceFunctionName)
                      ? s.sourceFunctionName : "other"
                  }))
                }));
              return {...result, status: frames.length ? "ok" : "empty", frames};
            }""", self.touch)
        except Exception:
            data = dict(status="error")
        data["read_ms"] = (time.perf_counter() - start) * 1000
        # 対照の途中で CI の時間枠が切れても、取得済みの押下は残す。
        print("押下時間 " + json.dumps(dict(case=label, kind=kind, n=n, k=k, held=self.held,
              marks=self.marks, **data), ensure_ascii=False, separators=(",", ":")), flush=True)
    def at(self, sel, fy=.5):
        l = self.pg.locator(sel).first; l.wait_for(state="visible", timeout=3000); l.scroll_into_view_if_needed(); r = l.bounding_box(); return [r["x"] + r["width"] / 2, r["y"] + r["height"] * fy], r
    def fingers(self, kind, *pts): self.cdp.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [dict(x=x, y=y, id=i, radiusX=1, radiusY=1) for x, y, i in pts]})
    def mark(self, key):
        self.marks.setdefault(key, []).append((time.time() - self.t0) * 1000)
    def down(self, xy):
        if not self.touch: self.pg.mouse.move(*xy)
        self.t0 = time.time(); self.fingers("touchStart", (*xy, 1)) if self.touch else self.pg.mouse.down()
        self.mark("押した")
    def move(self, x, y):
        self.mark("移動前")
        self.fingers("touchMove", (x, y, 1)) if self.touch else self.pg.mouse.move(x, y)
        self.mark("移動")
    def up(self):
        self.held = (time.time() - self.t0) * 1000
        self.marks["離す直前"] = [self.held]
        self.fingers("touchEnd") if self.touch else self.pg.mouse.up()
    def close(self): self.ctx.close()

log = {}  # 各試行の [n, k, held (ms), 捨てたか, 所要 (秒), 押し始めからの時刻 (ms), 位置と結果]
controls, comparisons = {}, {}
atexit.register(lambda: print("時間の記録 " + json.dumps({"場面": log, "対照": controls, "やり直し": total["redo"], "N": N, "ONLY": only.pattern}, ensure_ascii=False, separators=(",", ":")), flush=True))
fail, total = 0, dict(runs=0, sent=0, redo=0)
mac_ci = os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("RUNNER_OS") == "macOS" and sys.platform == "darwin"
ordinary = N == 1 and not only.pattern
pending, unchecked = {}, {}

def can_defer(trials):
    return len(trials) == 8 and all(
        held > HOLD and info["sent"] == [] and info["release_ok"] and info["errors"] == []
        and all(info["more"].values()) and move_sum(marks) is not None
        for _, _, held, _, _, marks, info in trials)

def case(ex, name, touch, w, run):  # run() → (Page, 期待する送り先の name の列, 前提 {名前: 真偽})
    global fail
    label = f"例 {ex} {name} ({'指' if touch else 'マウス'} {w})"
    if not only.search(label): return
    good, bad = 0, None
    missed = []
    for n in range(N):
        for k in range(8):
            t = time.time()
            g, want, more = run(); late = touch and g.held > HOLD
            seconds = time.time() - t
            if ex == 4: g.timing(label, "body", n, k)
            events = g.js("T.rel ?? null")  # 離した後の 1 回で読む。捨てる試行も判定する
            reason = release_error(events, touch, g.rel) if ex == 4 else None
            if reason: missed.append(dict(n=n, k=k, reason=reason, events=events))
            info = dict(kept=not late or k == 7, release_ok=not reason if ex == 4 else None,
                        t0_ms=g.t0 * 1000, next_ms=g.next_ms, two_next_ms=g.two_next_ms,
                        reason=reason, events=events, planned=g.planned, sent=g.sent(), more=more.copy(), errors=g.errors)
            log.setdefault(label, []).append([n, k, g.held, late and k < 7, seconds, g.marks, info])
            if not late or k == 7: break
            total["redo"] += 1; g.close()
        if ex == 4: more["離した点が狙いどおり (捨てた試行も)"] = not missed
        sent = g.sent(); more = {**more, "狙った押し方ができた": not late, "画面のエラーなし": not g.errors}; ok = sent == want and all(more.values())
        total["runs"] += 1; total["sent"] += len(sent)
        rec.write(json.dumps(dict(case=label, n=n + 1, held=round(g.held), down=g.js("T.down"), want=want, sent=sent, ok=ok, failed=[k for k, v in more.items() if not v], errors=g.errors), ensure_ascii=False) + "\n"); rec.flush()
        good += ok; bad = bad or (None if ok else dict(sent=sent, want=want, failed=[k for k, v in more.items() if not v], errors=g.errors[:1])); g.close()
        if ex == 4: comparisons[label] = (touch, w, g.rel, g.rows is CBA)
    if missed: bad["離した点の不一致"] = missed
    if (mac_ci and ordinary and ex == 4 and touch and w in (412, 884) and bad
            and bad["failed"] == ["狙った押し方ができた"] and can_defer(log[label])):
        pending[label] = bad
        print(f"保留 {label}: 8 回とも {HOLD}ms 超、時刻のほかは正常 (対照の後に決める)", flush=True)
        return
    fail += good != N
    print(f"{'ok  ' if good == N else 'FAIL'} {label}: {good}/{N}" + (f" {json.dumps(bad, ensure_ascii=False)}" if bad else ""), flush=True)

def press(touch, w, before, during, want, to=None, rel=None, pin=None, key=False, prev=False, control=None, bare=False):
    """『続き』を押す → (during があれば) 一覧が替わる → (rel があれば) 外へずらす → 離す。
    to = 押している間に chatTo() が返すはずの name (None = 押し始めのまま、"*" = 見ない)。rel = 'out' 上 80px / 'edge' 上の縁から 6px 外 / 'next' 隣のクイックボタン。prev = 押す前に ◀ で 1 つ前の返事 (b) を表示する"""
    g = Page(touch, w, before, pin, INIT + BARE if bare else INIT); more = {}
    if prev: g.pg.locator("#prev").click(); g.wait(600); g.js("T.down = []; T.rel = {}"); more["押す前に ◀ で b を表示 (端末の一番新しい行は別)"] = g.to() == b["name"] and g.js("all[0].name") != b["name"]
    neighbor = None
    if rel == "next":  # スクロールしても押す点が古くならないよう、Q はこの後で測る
        t = time.time()
        neighbor = g.at(NEXT)[0]
        g.next_ms = (time.time() - t) * 1000
    xy, r = g.at(Q); start = g.to(); lbl0 = g.label()
    if control is not None:
        control["start"] = start
        control["before"] = g.js("""([sel, xy]) => {
          const q = document.querySelector(sel), r = q.getBoundingClientRect();
          const actions = el => {
            const values = [];
            for (; el; el = el.parentElement) {
              const a = getComputedStyle(el).touchAction;
              if (a !== "auto") values.push(a);
            }
            return values;
          };
          const original = actions(q);
          const div = T.control = document.createElement("div");
          Object.assign(div.style, {position: "fixed", zIndex: "2147483647",
            left: r.left+"px", top: r.top+"px", width: r.width+"px", height: r.height+"px"});
          q.parentElement.append(div);
          return {original, actions: actions(div), hit: document.elementFromPoint(...xy) === div,
            rect: r.toJSON(), q: q.getBoundingClientRect().toJSON(), div: div.getBoundingClientRect().toJSON(),
            scroll: [window.scrollY, mainEl.scrollTop]};
        }""", [Q, xy])
    g.down(xy); g.wait(20); g.mark("20ms 待ち")
    more["押下が『続き』に届いた"] = g.js("T.down") == ["続き"]
    g.mark("押下の確認")
    if during:
        g.mark("差し替え前")
        more["一覧が届いた"] = g.change(during)
        g.mark("差し替え後")
    if to != "*":
        more["押している間の送り先が期待どおり"] = g.to() == (to or start)
        g.mark("送り先")
    lbl1 = g.label(); g.mark("表示")
    end = {"out": [xy[0], xy[1] - 80], "edge": [xy[0], r["y"] - 6], "next": neighbor}.get(rel, xy)
    for i in range(1, 6) if rel else (): g.move(xy[0] + (end[0] - xy[0]) * i / 5, xy[1] + (end[1] - xy[1]) * i / 5)
    g.up(); g.wait(700 if touch else 300)
    if during == CBA and not pin: more["送り先の表示が押している間に新着へ替わる (今と同じ)"] = "repo-b" in lbl0 and "repo-c" in lbl1
    if key:  # 外で離した控えが残った後に新着 c → 数字キー 5。今の送り先 c に 1 回
        more["一覧が届いた"] = g.change(CBA); g.wait(300)
        g.js("() => document.body.dispatchEvent(new KeyboardEvent('keydown', { key: '5', code: 'Digit5', bubbles: true, cancelable: true }))"); g.wait(500)
    g.rel, g.planned = rel, [xy, end]
    return g, want, more

def two(w, inside):  # 1 本目で『続き』を押し、2 本目を #cact の中 (隣のクイックボタン) / 外 (本文の上) に置いてから、detail 1 の click を『続き』に投げる
    g = Page(True, w, BA); xy = g.at(Q)[0]
    if inside:
        t = time.time()
        other = g.at(NEXT)[0]
        g.two_next_ms = (time.time() - t) * 1000
    else: other = [xy[0], 120]
    g.t0 = time.time(); g.fingers("touchStart", (*xy, 1)); g.fingers("touchStart", (*xy, 1), (*other, 2)); g.wait(20)
    where = g.js("([x, y]) => !!document.elementFromPoint(x, y)?.closest('#cact')", other)
    g.js("(s) => document.querySelector(s).dispatchEvent(new PointerEvent('click', { detail: 1, bubbles: true, cancelable: true, pointerType: 'touch' }))", Q)
    g.fingers("touchEnd", (*other, 2)); g.held = (time.time() - g.t0) * 1000; g.fingers("touchEnd"); g.wait(700)
    g.marks["離す直前"] = [g.held]
    g.rel, g.planned = None, [xy, other]
    return g, [], {"1 本目が『続き』に届いた": g.js("T.down")[0] == "続き", "指が 2 本になった": g.js("T.touches") == 2, f"2 本目は #cact の{'中' if inside else '外'}": where == inside, "作った click が着いた": g.js("T.landed") == 1}

def move_sum(marks):
    starts, ends = marks.get("移動前", []), marks.get("移動", [])
    if len(starts) == len(ends) == 5:
        return sum(end - start for start, end in zip(starts, ends))

def control_checks(d, touch, rel, bare):
    before, events = d["before"], d["events"]
    moved = bool(events.get("touchmove"))
    if not touch:  # T.rel はマウスの pointer だけを記録する
        moved = any(m["buttons"] == 1 and down["now"] <= m["now"] <= up["now"]
                    for down in events.get("pointerdown", []) for up in events.get("pointerup", [])
                    for m in events.get("pointermove", []))
    checks = dict(hit=before["hit"], connected=d["connected"], moved=moved, sent=d["sent"] == [],
                  rect=all(abs(before["div"][k] - r[k]) < .5 for r in (before["rect"], before["q"])
                           for k in ("left", "top", "right", "bottom")),
                  scroll=before["scroll"] == d["scroll"], to=d["more"]["押している間の送り先が期待どおり"],
                  moves=move_sum(d["marks"]) is not None, release=release_error(events, touch, rel) is None,
                  errors=d["errors"] == [] and "error" not in d and "close_error" not in d)
    if touch: checks["actions"] = before["original"] == before["actions"]
    if bare: checks["skipped"] = "touchmove" in d["skipped"]
    return checks

def compare(label):
    d = controls.get(label)
    if not d: return "対照が無い"
    if not d["valid"]: return f"対照不成立 {d.get('error') or d.get('close_error') or d.get('checks')}"
    trials = log[label]
    held = [row[2] for row in trials]
    times = [move_sum(row[5]) for row in trials]
    body, reference = median(times), move_sum(d["marks"])
    if body <= 210.2: return "本体 S が 210.2ms 以下"
    if reference <= 210.2 or d["held"] <= HOLD: return "対照 S が 210.2ms 以下または held が 420ms 以下"
    ratio = body / reference
    if ratio > 1.66: return "対照が速い (比 > 1.66)"
    if ratio < 1/1.66: return "対照が遅い (比 < 1/1.66)"
    unchecked[label] = (f"{label} | {len(trials)} | {min(held):.3f}〜{max(held):.3f} | "
                        f"{body:.3f} ({min(times):.3f}〜{max(times):.3f}) | "
                        f"{reference:.3f} | {ratio:.5f} | {d['held']:.3f}")

with sync_playwright() as p:
    browser = p.chromium.launch(); print("browser", browser.version, flush=True); began = time.time()
    for touch, w in ((True, 412), (True, 884), (False, 800), (False, 1700)):
        P = lambda *x, **k: (lambda: press(touch, w, *x, **k))
        case(1, "新着で表示が替わる", touch, w, P(BA, CBA, [b["name"]], to=c["name"]))
        case(2, "固定先 a: 新着が来る", touch, w, P(BA, CBA, [a["name"]], pin="pa"))
        case(3, "押した会話が一覧から消える", touch, w, P(BA, [c, a], [], to=c["name"]))
        case(3, "同じ端末で別の会話に替わる (ex3-conv)", touch, w, P(BA, [c, b2, b, a], [], to=c["name"]))
        case(3, "同じ会話の新しい行が来る (表示が追従)", touch, w, P(BA, [b1, b, a], [b1["name"]], to=b1["name"]))
        case(4, "上 80px で離す", touch, w, P(BA, None, [], rel="out"))
        case(4, "上の縁から 6px 外で離す", touch, w, P(BA, None, [], rel="edge"))
        case(4, "隣のクイックボタンで離す", touch, w, P(BA, None, [], rel="next"))
        case(4, "新着の後に上 80px で離す", touch, w, P(BA, CBA, [], to=c["name"], rel="out"))
        case(5, "外で離した後の数字キー 5", touch, w, P(BA, None, [c["name"]], rel="out", key=True))
        case(5, "対照: 何も替わらない", touch, w, P(BA, None, [b["name"]]))
        OLD = [b2, b, a]  # 端末 pb の一番新しい会話は s2。◀ で前の会話 s1 の返事 b を表示してから押す
        case(5, "◀ で前の会話を表示: 何も替わらない", touch, w, P(OLD, None, [b["name"]], prev=True))
        case(5, "◀ で前の会話を表示 (同じ会話の前の返事): 何も替わらない", touch, w, P([b1, b, a], None, [b["name"]], prev=True))
        case(1, "◀ で前の会話を表示: 別の会話 c の新着", touch, w, P(OLD, [c, *OLD], [b["name"]], to="*", prev=True))
        case(3, "◀ で前の会話を表示: その返事が一覧から消える (表示は残りうる)", touch, w, P(OLD, [b2, a], [], to="*", prev=True))
        case(3, "◀ で前の会話を表示: 端末が別の会話に替わる (前の行は残る)", touch, w, P(OLD, [b3, *OLD], [], to="*", prev=True))
        case(5, "◀ で前の会話を表示: 端末の今の会話 (押す前から s2) に新しい返事", touch, w, P(OLD, [b4, *OLD], [b["name"]], to="*", prev=True))
        if touch:
            for inside in (True, False): case(5, f"2 本目の指が #cact の{'中' if inside else '外'}", touch, w, lambda: two(w, inside))
    # 本体の集計には入れず、同じブラウザで各 1 回だけ比べる。
    diagnostics = {label: args for label, args in comparisons.items()
                   if args[:2] == (True, 884) and (args[2] == "edge" or args[3])}
    for bare, cases in ((False, comparisons), (True, diagnostics)):
        for label, (touch, w, rel, changed) in cases.items():
            control = controls[("診断 受け手なし: " if bare else "") + label] = {}
            during, to = (CBA, c["name"]) if changed else (None, b["name"])
            existing = browser.contexts
            try:
                g, _, more = press(touch, w, BA, during, [], to=to, rel=rel, control=control, bare=bare)
                g.timing(label, "diagnostic" if bare else "control")
                control.update(g.js("""() => ({events: T.rel, skipped: T.skipped, down: T.down, connected: T.control.isConnected,
                  scroll: [window.scrollY, mainEl.scrollTop], to: chatTo()?.name})"""))
                control.update(t0_ms=g.t0 * 1000, marks=g.marks, held=g.held, planned=g.planned,
                               more=more, sent=g.sent(), errors=g.errors)
            except Exception as err:
                control["error"] = str(err)
            finally:
                for ctx in browser.contexts:
                    if ctx in existing: continue
                    try: ctx.close()
                    except Exception as err: control["close_error"] = str(err)
            control["valid"] = False
            if "error" not in control:
                try:
                    control["checks"] = control_checks(control, touch, rel, bare)
                    control["valid"] = all(control["checks"].values())
                except Exception as err: control["error"] = str(err)
    browser.close()

for label, bad in pending.items():
    reason = compare(label)
    if reason:
        fail += 1
        print(f"FAIL {label}: {reason} {json.dumps(bad, ensure_ascii=False)}")

passed = len(log) - len(unchecked) - fail if total["runs"] else 0
if not total["runs"]: print("FAIL 調べた押下が 0 件"); fail += 1
counts = f"場面 {len(log)}: 合格 {passed} / 未確認 {len(unchecked)} / 失敗 {fail}"
if mac_ci and ordinary:
    print("未確認の扱い: 使う (macOS の GitHub Actions)")
    heading = "場面 | 回数 | held 最小〜最大 (ms) | 本体 S 中央値 (最小〜最大、ms) | 対照 S (ms) | 比 | 対照 held (ms)"
    print(f"未確認 {len(unchecked)} 件")
    if unchecked:
        print(heading)
        for row in unchecked.values(): print("未確認 " + row)
        print("::warning title=press-quick 未確認::" + "、".join(unchecked))
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
        print("\n### press-quick の未確認 (macOS の CI だけ)\n", file=summary)
        print("場面 | 合格 | 未確認 | 失敗\n---|---|---|---", file=summary)
        print(f"{len(log)} | {passed} | {len(unchecked)} | {fail}\n", file=summary)
        if unchecked:
            print(heading, "---|---|---|---|---|---|---", *unchecked.values(), sep="\n", file=summary)
        else: print("なし (0 件)", file=summary)
else:
    print("未確認の扱い: 使わない (" + ("N か ONLY" if not ordinary else "macOS の GitHub Actions 以外") + ")")
print(counts)
print(f"押下 {total['runs']} 回 / 送信 {total['sent']} / やり直し {total['redo']} / {time.time() - began:.0f} 秒")
if fail: print(f"FAIL {fail} 件")
elif unchecked: print(f"ok (未確認 {len(unchecked)} 件、macOS の CI だけ)")
else: print("all ok")
sys.exit(1 if fail else 0)
PY
