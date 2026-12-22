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
import json, re, sys, time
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

INIT = """window.T = { down: [], landed: 0, touches: 0 };
addEventListener("pointerdown", (ev) => T.down.push(ev.target.closest?.(".q")?.dataset.t ?? (ev.target.closest?.("#cact") ? "#cact" : "外")), true);
addEventListener("touchstart", (ev) => { T.touches = Math.max(T.touches, ev.touches.length); }, true);
addEventListener("click", (ev) => { if (!ev.isTrusted && ev.detail && ev.target.closest?.(".q")) T.landed++; }, true);"""  # 画面の部品より先に登録する
class Page:
    def __init__(self, touch, w, rows, pin=None):
        kw = dict(viewport={"width": w, "height": 900 if w <= 412 else 1000}, user_agent=UA, is_mobile=True, has_touch=True) if touch else dict(viewport={"width": w, "height": 900})
        self.ctx = browser.new_context(locale="ja-JP", service_workers="block", **kw); self.ctx.add_init_script(INIT)
        self.pg = pg = self.ctx.new_page(); self.touch, self.rows, self.posts, self.errors, self.held, self.t0 = touch, rows, [], [], 0, None
        pg.on("pageerror", lambda e: self.errors.append(str(e))); pg.route("**/*", self.guard); pg.goto(base)
        pg.wait_for_function("all.length > 0"); pg.wait_for_timeout(300)
        if pg.evaluate("document.body.classList.contains('chat-closed')"): pg.locator("#ctoggle").click(); pg.wait_for_timeout(300)
        if pin: pg.evaluate("(s) => pickChip(s)", pin); pg.wait_for_timeout(300)
        self.cdp = self.ctx.new_cdp_session(pg) if touch else None; self.js("T.down = []")  # 送信欄を開いた押下は数えない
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
        was = self.js("JSON.stringify(all)"); self.rows = rows; self.js("poll()"); self.wait(60); return self.js("JSON.stringify(all)") != was
    def at(self, sel, fy=.5):
        l = self.pg.locator(sel).first; l.wait_for(state="visible", timeout=3000); l.scroll_into_view_if_needed(); r = l.bounding_box(); return [r["x"] + r["width"] / 2, r["y"] + r["height"] * fy], r
    def fingers(self, kind, *pts): self.cdp.send("Input.dispatchTouchEvent", {"type": kind, "touchPoints": [dict(x=x, y=y, id=i, radiusX=1, radiusY=1) for x, y, i in pts]})
    def down(self, xy):
        if not self.touch: self.pg.mouse.move(*xy)
        self.t0 = time.time(); self.fingers("touchStart", (*xy, 1)) if self.touch else self.pg.mouse.down()
    def move(self, x, y): self.fingers("touchMove", (x, y, 1)) if self.touch else self.pg.mouse.move(x, y)
    def up(self): self.held = (time.time() - self.t0) * 1000; self.fingers("touchEnd") if self.touch else self.pg.mouse.up()
    def close(self): self.ctx.close()

fail, total = 0, dict(runs=0, sent=0, redo=0)
def case(ex, name, touch, w, run):  # run() → (Page, 期待する送り先の name の列, 前提 {名前: 真偽})
    global fail
    label = f"例 {ex} {name} ({'指' if touch else 'マウス'} {w})"
    if not only.search(label): return
    good, bad = 0, None
    for n in range(N):
        for k in range(8):
            g, want, more = run(); late = touch and g.held > HOLD
            if not late or k == 7: break
            total["redo"] += 1; g.close()
        sent = g.sent(); more = {**more, "狙った押し方ができた": not late, "画面のエラーなし": not g.errors}; ok = sent == want and all(more.values())
        total["runs"] += 1; total["sent"] += len(sent)
        rec.write(json.dumps(dict(case=label, n=n + 1, held=round(g.held), down=g.js("T.down"), want=want, sent=sent, ok=ok, failed=[k for k, v in more.items() if not v], errors=g.errors), ensure_ascii=False) + "\n"); rec.flush()
        good += ok; bad = bad or (None if ok else dict(sent=sent, want=want, failed=[k for k, v in more.items() if not v], errors=g.errors[:1])); g.close()
    fail += good != N
    print(f"{'ok  ' if good == N else 'FAIL'} {label}: {good}/{N}" + (f" {json.dumps(bad, ensure_ascii=False)}" if bad else ""), flush=True)

def press(touch, w, before, during, want, to=None, rel=None, pin=None, key=False, prev=False):
    """『続き』を押す → (during があれば) 一覧が替わる → (rel があれば) 外へずらす → 離す。
    to = 押している間に chatTo() が返すはずの name (None = 押し始めのまま、"*" = 見ない)。rel = 'out' 上 80px / 'edge' 上の縁から 6px 外 / 'next' 隣のクイックボタン。prev = 押す前に ◀ で 1 つ前の返事 (b) を表示する"""
    g = Page(touch, w, before, pin); more = {}
    if prev: g.pg.locator("#prev").click(); g.wait(600); g.js("T.down = []"); more["押す前に ◀ で b を表示 (端末の一番新しい行は別)"] = g.to() == b["name"] and g.js("all[0].name") != b["name"]
    xy, r = g.at(Q); start = g.to(); lbl0 = g.label()
    g.down(xy); g.wait(20); more["押下が『続き』に届いた"] = g.js("T.down") == ["続き"]
    if during: more["一覧が届いた"] = g.change(during)
    if to != "*": more["押している間の送り先が期待どおり"] = g.to() == (to or start)
    lbl1 = g.label()
    end = {"out": [xy[0], xy[1] - 80], "edge": [xy[0], r["y"] - 6], "next": g.at(NEXT)[0]}.get(rel, xy)
    for i in range(1, 6) if rel else (): g.move(xy[0] + (end[0] - xy[0]) * i / 5, xy[1] + (end[1] - xy[1]) * i / 5)
    g.up(); g.wait(700 if touch else 300)
    if during == CBA and not pin: more["送り先の表示が押している間に新着へ替わる (今と同じ)"] = "repo-b" in lbl0 and "repo-c" in lbl1
    if key:  # 外で離した控えが残った後に新着 c → 数字キー 5。今の送り先 c に 1 回
        more["一覧が届いた"] = g.change(CBA); g.wait(300)
        g.js("() => document.body.dispatchEvent(new KeyboardEvent('keydown', { key: '5', code: 'Digit5', bubbles: true, cancelable: true }))"); g.wait(500)
    return g, want, more

def two(w, inside):  # 1 本目で『続き』を押し、2 本目を #cact の中 (隣のクイックボタン) / 外 (本文の上) に置いてから、detail 1 の click を『続き』に投げる
    g = Page(True, w, BA); xy = g.at(Q)[0]; other = g.at(NEXT)[0] if inside else [xy[0], 120]
    g.t0 = time.time(); g.fingers("touchStart", (*xy, 1)); g.fingers("touchStart", (*xy, 1), (*other, 2)); g.wait(20)
    where = g.js("([x, y]) => !!document.elementFromPoint(x, y)?.closest('#cact')", other)
    g.js("(s) => document.querySelector(s).dispatchEvent(new PointerEvent('click', { detail: 1, bubbles: true, cancelable: true, pointerType: 'touch' }))", Q)
    g.fingers("touchEnd", (*other, 2)); g.held = (time.time() - g.t0) * 1000; g.fingers("touchEnd"); g.wait(700)
    return g, [], {"1 本目が『続き』に届いた": g.js("T.down")[0] == "続き", "指が 2 本になった": g.js("T.touches") == 2, f"2 本目は #cact の{'中' if inside else '外'}": where == inside, "作った click が着いた": g.js("T.landed") == 1}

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
    browser.close()

if not total["runs"]: print("FAIL 調べた押下が 0 件"); fail += 1
print(f"押下 {total['runs']} 回 / 送信 {total['sent']} / やり直し {total['redo']} / {time.time() - began:.0f} 秒")
print(f"FAIL {fail} 件" if fail else "all ok")
sys.exit(1 if fail else 0)
PY
