#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。PR では残り時間の分だけ回る
# 裏で待ち (i.bg、黄のリング) の明滅の試験 (2026-11-16 user: 待ちタスクの明滅を戻す、重くならないくらいで)。
# 明滅はコマ送り (作業中の回転と同じ 1 秒 12 コマ) にして、毎フレーム描き直さないことを headless の描画回数 (trace の DrawFrame) で見る。
# 実行: bash rmv/test/bg-blink.test.sh   (bun / uv / playwright の chromium が要る)
#   RMV_DIR=<dir> で server.ts + index.html の置き場を差し替えられる (明滅の無い v0.21.15 や 0.5 秒ごとの v0.21.16 に当てると FAIL = negative control)
#   MEASURE=1 で放置 10 秒の描画回数を 明滅なし / 旧 tblink / v0.21.16 / 今の版 を、裏で待ちだけの時と作業中 1 つと一緒の時で出す (試験はしない)
# 試験の中でも旧 tblink (毎フレーム描く) が上限を超えることを確かめる (測り方が壊れていないかの対照)。
# 今の見た目と、UI 刷新の新の見た目 (?look=new。状態アイコンが形になる) の両方で、同じ上限・同じ止まり方を見る (UI 刷新 2)。
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history" "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
for s in aaaaaaaa bbbbbbbb; do
  md="$STATE/history/20261116T0400${s:0:1}0-$s.md"
  printf '1\\. %s の返事です。\n' "$s" > "$md"
  printf '{"cwd":"/tmp/rmv-fixture/%s","session_id":"%s","ts":"2026-11-16T04:00:00+09:00","name":"%s","terminal":"term_%s","prompt":"待つ"}\n' "$s" "$s" "$(basename "$md")" "$s" > "${md%.md}.json"
done
last="$(ls "$STATE/history"/*.md | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"
RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run -q --with playwright python - "$BASE" "${MEASURE:-}" <<'PY'
import json, re, sys
from collections import Counter
from playwright.sync_api import sync_playwright
base, measure = sys.argv[1], sys.argv[2]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
def history(busy): # 全部の端末を『入力待ち + 裏で shell が走っている』= 裏で待ちにする。busy=True なら 1 つ目だけ作業中
    def f(route):
        try: r = route.fetch(); items = r.json()
        except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
        for k, e in enumerate(items):
            e.update(live=True, status="working" if busy and k == 0 else "idle", bg=[{"type": "shell", "status": "running", "description": "sleep 240"}])
            e.pop("title", None); e.pop("lastOutputAt", None); e.pop("end", None)
        route.fulfill(response=r, headers={**r.headers, "x-rmv-live": "ok"}, body=json.dumps(items))
    return f
# 比べる明滅の付け方。None = 今の index.html のまま
ARMS = {"none": "animation: none", "old": "animation: tblink_old 1.6s ease-in-out infinite", "v16": "animation: tblink_old 2s steps(2) infinite"} # v16 = v0.21.16 (0.5 秒ごと 4 コマ)
def page(b, arm=None, busy=False, reduced=False, hidden=False, look=""):
    c = b.new_context(viewport={"width": 420, "height": 1100}, device_scale_factor=2, reduced_motion="reduce" if reduced else "no-preference")
    if hidden: c.add_init_script("Object.defineProperty(document, 'hidden', { configurable: true, get: () => true })")
    pg = c.new_page()
    pg.route(re.compile(r"/history$"), history(busy))
    pg.route("**/new", lambda r: r.abort())
    pg.goto(base + (f"/?look={look}" if look else "")) # look=new: UI 刷新の新の見た目 (状態アイコンの形が替わっても、明滅は base.css の同じ animation のまま)
    pg.wait_for_function("document.querySelectorAll('#tstat i.bg').length >= 1", timeout=10000)
    if arm: pg.add_style_tag(content="@keyframes tblink_old { 50% { opacity: .25; } } #cchips .chip i.bg, #tstat i.bg { " + ARMS[arm] + " !important; }"); pg.evaluate("document.getAnimations().forEach((a) => { a.startTime = 0; })") # 差し込んだ明滅も syncSpin と同じ時計にそろえる
    pg.wait_for_timeout(3000) # 読み込み直後の描画を落ち着かせる
    return pg
def frames(b, pg, sec, rec=None): # sec 秒放置した間に描いたコマ数 (3366f5d と同じ trace の数え方)
    if rec is not None: rec["anim0"] = anims(pg)
    b.start_tracing(page=pg, categories=["devtools.timeline", "disabled-by-default-devtools.timeline.frame"])
    pg.wait_for_timeout(sec * 1000)
    ev = json.loads(b.stop_tracing())["traceEvents"]
    c = Counter(e["name"] for e in ev)
    if rec is not None: # 外れた時に原因を分ける記録: コマの時刻 (最初のコマからの ms)・コマの間隔ごとの数・その間の通信・前後の明滅と回転の時計
        t = sorted(e["ts"] for e in ev if e["name"] == "DrawFrame"); t0 = t[0] if t else 0
        rec.update(draw=[round((x - t0) / 1000) for x in t], gaps=sorted(Counter(round((y - x) / 10000) * 10 for x, y in zip(t, t[1:])).items()),
                   req=[(round((e["ts"] - t0) / 1000), e["args"]["data"].get("url", "").split("/")[-1]) for e in ev if e["name"] == "ResourceSendRequest"], anim1=anims(pg))
    return c["DrawFrame"], c["Paint"]
anims = lambda pg: pg.evaluate("document.getAnimations().map((a) => [a.animationName, a.effect?.target?.className, a.startTime, Math.round(a.currentTime)])")
count = lambda pg, q: pg.evaluate(f"document.querySelectorAll({json.dumps(q)}).length")
bg_anims = lambda pg: pg.evaluate("[...document.querySelectorAll('#tstat i.bg, #cchips i.bg')].flatMap((e) => e.getAnimations()).map((a) => a.animationName)")
with sync_playwright() as p:
    b = p.chromium.launch()
    if measure:
        for busy in (False, True):
            for name, arm in [("明滅なし", "none"), ("旧 tblink (1.6s なめらか)", "old"), ("v0.21.16 (0.5 秒ごと)", "v16"), ("今の版", None)]:
                pg = page(b, arm, busy)
                d, pt = frames(b, pg, 10)
                print(f"{('作業中 1 + ' if busy else '') + name:32} 放置 10 秒: DrawFrame {d:4}  Paint {pt:4}  (裏で待ち {count(pg, 'i.bg')} 個 / 作業中 {count(pg, 'i.busy')} 個)")
                pg.context.close()
        sys.exit(0)
    SEC, LIMIT = 4, 4 * 15 # 4 秒で 60 コマまで (= 1 秒 15 回。今の版は作業中の回転と同じ 1 秒 12 回、旧 tblink は 1 秒約 60 回)
    for look in ("old", "new"): # 今の見た目と新の見た目 (?look=new) の両方で同じ上限を見る
        L = "新: " if look == "new" else "旧: "
        pg = page(b, look=look)
        check(L + "裏で待ちの印がある・作業中の印は無い", count(pg, "i.bg") >= 2 and count(pg, "i.busy") == 0, (count(pg, "i.bg"), count(pg, "i.busy")))
        an = bg_anims(pg)
        check(L + "裏で待ちの印が明滅している", len(an) >= 2 and set(an) == {"tblink"}, an)
        d, _ = frames(b, pg, SEC); print(f"  {L or '今: '}裏で待ちだけ {SEC} 秒の描画 {d} コマ")
        check(L + f"明滅しても {SEC} 秒の描画は {LIMIT} コマ以下", d <= LIMIT, d)
        check(L + f"明滅は 1 秒 10 コマ以上で刻む (なめらかに見える。{SEC} 秒で {d} コマ)", d >= SEC * 10, d) # v0.21.16 の 0.5 秒ごと (1 秒 2 コマ) は粗いと言われた (2026-11-16 user)
        # 隠れたら止め、戻ったら作業中の回転と同じ時計にそろえ直す
        pg.evaluate("Object.defineProperty(document, 'hidden', { configurable: true, get: () => true }); document.dispatchEvent(new Event('visibilitychange'))")
        check(L + "タブが隠れたら明滅を止める", bg_anims(pg) == [], bg_anims(pg))
        pg.evaluate("Object.defineProperty(document, 'hidden', { configurable: true, get: () => false }); document.dispatchEvent(new Event('visibilitychange'))")
        st = pg.evaluate("[...document.querySelectorAll('#tstat i.bg, #cchips i.bg')].flatMap((e) => e.getAnimations()).map((a) => a.startTime)")
        check(L + "タブが戻ったら明滅を戻し、時計をそろえる", len(st) >= 2 and set(st) == {0}, st)
        pg.context.close()
        pg = page(b, hidden=True, look=look)
        check(L + "裏のタブで開いた時も明滅しない", bg_anims(pg) == [], bg_anims(pg))
        pg.context.close()
        pg = page(b, reduced=True, look=look)
        check(L + "動きを減らす設定では明滅しない", bg_anims(pg) == [], bg_anims(pg))
        pg.context.close()
        # 作業中の回転と同じ瞬間に描き直す: 一緒に出ても、明滅なしの時より増えない (コマの境目がずれると 1 秒 12 回ずつ上乗せになる)
        r0, r1 = {}, {}
        pg = page(b, "none", busy=True, look=look); d0, _ = frames(b, pg, SEC, r0); pg.context.close()
        pg = page(b, busy=True, look=look); d1, _ = frames(b, pg, SEC, r1); pg.context.close(); print(f"  {L or '今: '}作業中と一緒 {SEC} 秒: 明滅なし {d0} / この版 {d1} コマ")
        check(L + f"作業中と一緒でも描き直しが増えない ({SEC} 秒: 明滅なし {d0} / 今の版 {d1})", d1 <= max(d0, SEC * 12) + 3, (d0, d1, json.dumps({"明滅なし": r0, "今の版": r1}, ensure_ascii=False))) # SEC * 12 = 4 秒 × 1 秒 12 コマ = 48 (普段の数)。機械がコマを抜かすと比べる元の d0 も減るので、48 より下げない
    pg = page(b, "old")
    d, _ = frames(b, pg, SEC)
    check(f"対照: 旧 tblink は {SEC} 秒で {LIMIT} コマを超える (測り方が効いている)", d > LIMIT, d)
    pg.context.close()
    b.close()
sys.exit(1 if fail else 0)
PY
