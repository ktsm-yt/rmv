#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# スマホの戻るで行メモが外れなかった時だけ、state/dbg.jsonl に 1 行残す記録 (ui/nav.js の backSend・backArrived、server.ts の dbg) の試験。原因が分かったら記録ごと外す一時の物。
# 本物の state・herdr・Orca は見ない。server は自分で 2 つ起こす: 記録を入れた物 (RMV_BACK_LOG=1) と既定の物。行数は毎回、前との差をちょうどで見る。
# 実行: bash test/back-log.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意で、無ければ SKIP と数える)
#   RMV_DIR=<dir> で server.ts と ui/ の置き場を差し替える (わざと壊した写しに当てると FAIL)
#   ONLY=<字> で名前にその字を含む場面だけ回す / ENGINES=chromium で種類を絞る
# 実機の戻るジェスチャー・閉じたタブの本物の復元は通していない (復元は、古い値を置いた形で代える)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }
PX="$(port)" # 遅い /history を作る中継の口
PIDS=()
trap 'kill "${PIDS[@]}" 2>/dev/null' EXIT

entry() { # entry <state> <時刻 HHMM> <repo> <session> : 本文は stdin。字はどれも架空の目印
  local md="$1/history/20261113T${2}00000-$4.md"
  cat > "$md"
  printf '{"cwd":"/tmp/rmv-fixture/%s","session_id":"%s","ts":"2026-11-13T%s:%s:00+09:00","name":"%s","terminal":"term_%s","prompt":"ZZTITLE 試験"}\n' "$3" "$4" "${2:0:2}" "${2:2:2}" "$(basename "$md")" "${4:0:1}" > "${md%.md}.json"
}
serve() { # serve <on|off> : state を作って起こす。口は $P
  local st="$TMP/$1" on=()
  mkdir -p "$st/history" "$st/perm"
  for who in "0330 beta bbbbbbbb" "0400 alpha aaaaaaaa"; do
    # shellcheck disable=SC2086
    entry "$st" $who <<'MD'
1\. ZZBODY 段落その 1 です。

2\. 段落その 2 です。

3\. 段落その 3 です。

**決めること**
ⅰ 色はどうするか: 赤 / 青 (推奨)
話題: ZZTITLE
終了: NG (返事待ち: 決めること 1 つ)
MD
  done
  cp "$st"/history/*aaaaaaaa.md "$st/latest.html"; cp "$st"/history/*aaaaaaaa.json "$st/latest.json"
  P="$(port)"; [ "$1" = on ] && on=(RMV_BACK_LOG=1)
  env -u RMV_BACK_LOG ${on[@]+"${on[@]}"} RMV_STATE_DIR="$st" RMV_PORT="$P" RMV_ORIGINS="http://localhost:$PX" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/$1.log" 2>&1 &
  PIDS+=($!)
  for _ in $(seq 1 50); do curl -sf "http://127.0.0.1:$P/history" >/dev/null 2>&1 && break; sleep 0.1; done
  kill -0 "$!" 2>/dev/null || { echo "FAIL server ($1) が起きない"; tail -5 "$TMP/$1.log"; exit 1; }
}
serve on; ON=$P
serve off; OFF=$P

cat > "$TMP/t.py" <<'PY'
import json, os, re, sys, threading, time, urllib.error, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from playwright.sync_api import sync_playwright
SRC, TMP, ON, OFF, PX = sys.argv[1], sys.argv[2], *[int(x) for x in sys.argv[3:6]]
B, O = f"http://127.0.0.1:{ON}", f"http://127.0.0.1:{OFF}"
ONLY, ENGINES = os.environ.get("ONLY", ""), os.environ.get("ENGINES", "firefox,firefox-no-navigation-api,chromium").split(",")
VER = re.search(r"^## (v\S+)", open(f"{SRC}/CHANGELOG.md").read(), re.M)[1]
KEYS = {"trace", "ver", "br", "w", "h", "cols", "cls", "pins", "from", "to", "kbd", "focus", "why"}
total = failed = skipped = 0
def check(label, ok, got=""):
    global total, failed
    total += 1; failed += not ok
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {got})"), flush=True)
def rows(which="on"):
    try: return [json.loads(l) for l in open(f"{TMP}/{which}/dbg.jsonl")]
    except FileNotFoundError: return []

# ---- server だけの確かめ
def req(url, body=None, origin=None):
    r = urllib.request.Request(url, data=None if body is None else json.dumps(body).encode(), headers={"user-agent": "Mozilla/5.0 ZZUA", **({"origin": origin} if origin else {})})
    try: r = urllib.request.urlopen(r)
    except urllib.error.HTTPError as e: r = e
    return r.status, r.headers
GOOD = {"trace": "back", "ver": VER, "br": "firefox", "w": 360, "h": 720, "cols": 1, "cls": ["mob", "xs"], "pins": 1, "from": 1, "to": 1, "kbd": False, "focus": True, "why": ["comment"]}
def server_tests():
    def post(body, base=B, which="on"):
        n = len(rows(which)); s, _ = req(base + "/dbg", body, base); return s, rows(which)[n:]
    check("server: 記録を入れると /history に版のヘッダが付く", req(B + "/history")[1].get("x-rmv-back-log") == VER, req(B + "/history")[1].get("x-rmv-back-log"))
    check("server: 既定では付かない", req(O + "/history")[1].get("x-rmv-back-log") is None)
    s, r = post(GOOD)
    check("server: 正しい行 → 204 で +1、中身は ts と v だけ (UA は付かない)", s == 204 and len(r) == 1 and set(r[0]) == {"ts", "v"} and r[0]["v"] == GOOD, (s, r))
    s, r = post({**GOOD, "to": None, "ver": "unknown"})
    check("server: to が null・版が unknown → 204 で +1", s == 204 and len(r) == 1, (s, r))
    bad = {"余分な key に本文": {**GOOD, "text": "ZZBODY"}, "key が足りない": {k: v for k, v in GOOD.items() if k != "kbd"}, "知らない class": {**GOOD, "cls": ["ZZBODY"]}, "同じ class が 2 つ": {**GOOD, "cls": ["mob", "mob"]},
           "知らない理由": {**GOOD, "why": ["left"]}, "理由が空": {**GOOD, "why": []}, "理由が字": {**GOOD, "why": "comment"}, "知らないブラウザ": {**GOOD, "br": "Mozilla/5.0"}, "版に字": {**GOOD, "ver": VER + " ZZBODY"},
           "from が null": {**GOOD, "from": None}, "pins が 0": {**GOOD, "pins": 0}, "cols が 3": {**GOOD, "cols": 3}, "幅が小数": {**GOOD, "w": 360.5}, "kbd が字": {**GOOD, "kbd": "ZZBODY"}}
    for k, v in bad.items():
        s, r = post(v); check(f"server: {k} → 400 で +0", s == 400 and not r, (s, r))
    s, r = post({"trace": "other", "w": 1})
    check("server: back でない /dbg は今までどおり UA 付きで +1", s == 204 and len(r) == 1 and set(r[0]) == {"ts", "ua", "v"}, (s, r))
    s, r = post(GOOD, O, "off"); check("server: 既定では back → 204 で +0", s == 204 and not r, (s, r))
    s, r = post({"trace": "other"}, O, "off"); check("server: 既定でも back でない /dbg は +1", s == 204 and len(r) == 1, (s, r))
    names = lambda f, n: re.findall(r'"([\w-]+)"', re.search(n + r" = \[(.*?)\]", open(f"{SRC}/{f}").read(), re.S)[1])
    ui = names("ui/mode.js", "HTML_CLASSES") + names("ui/mode.js", "BODY_CLASSES")
    check(f"server の class の名前 {len(ui)} 個が ui/mode.js と同じ", len(ui) > 0 and names("server.ts", "BACK_CLASSES") == ui, (ui, names("server.ts", "BACK_CLASSES")))

# ---- 別サイト (X) と、/history だけを遅らせる中継 (SLOW 秒)
SLOW = [0]
class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def out(s, status, body, headers):
        try:
            s.send_response(status)
            for k, v in headers: s.send_header(k, v)
            s.send_header("content-length", str(len(body))); s.end_headers(); s.wfile.write(body)
        except OSError: pass
    def log_message(s, *a): pass
class Other(H):
    def do_GET(s): s.out(200, b"<title>x</title><p>other site", [("content-type", "text/html")])
class Proxy(H):
    def go(s, body=None):
        if s.path == "/history": time.sleep(SLOW[0])
        h = {k: v for k, v in s.headers.items() if k.lower() not in ("host", "connection", "accept-encoding")}
        try: r = urllib.request.urlopen(urllib.request.Request(B + s.path, data=body, headers={**h, "Host": f"localhost:{PX}"}, method=s.command))
        except urllib.error.HTTPError as e: r = e
        s.out(r.status, r.read(), [(k, v) for k, v in r.headers.items() if k.lower() not in ("transfer-encoding", "content-length", "connection", "date")])
    def do_GET(s): s.go()
    def do_POST(s): s.go(s.rfile.read(int(s.headers.get("content-length", 0))))
class Srv(ThreadingHTTPServer): daemon_threads = True
def listen(port, h):
    s = Srv(("127.0.0.1", port), h); threading.Thread(target=s.serve_forever, daemon=True).start(); return s.server_port
X = f"http://localhost:{listen(0, Other)}/"; listen(PX, Proxy); SLOWB = f"http://localhost:{PX}"

# ---- 画面の操作
# 送った中身と rmx.back に置いた中身を、画面の側でも控える (既定の server では行数だけだと送信の有無が分からない)
SPY = r"""(() => {
  const note = (k, s) => { try { localStorage.setItem(k, JSON.stringify([...JSON.parse(localStorage.getItem(k) ?? "[]"), s])); } catch {} };
  const beacon = navigator.sendBeacon.bind(navigator); navigator.sendBeacon = (u, d) => { if (u === "/dbg") note("t.sent", d); return beacon(u, d); };
  const set = Storage.prototype.setItem; Storage.prototype.setItem = function (k, v) { if (k === "rmx.back") note("t.kept", v); return set.call(this, k, v); };
})()"""
FF = "Mozilla/5.0 (Android 17; Mobile; rv:162.0) Gecko/162.0 Firefox/162.0"
CR = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/161.0.0.0 Mobile Safari/537.36"
MM = "document.querySelector('#reply').insertAdjacentHTML('afterbegin', '<pre class=\"mermaid\" id=\"mmt\"><svg viewBox=\"0 0 200 100\" width=\"200\" height=\"100\"><rect width=\"200\" height=\"100\" fill=\"#ddd\"/></svg></pre>')"
IMG = f"{TMP}/pin.png"
import base64; open(IMG, "wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
class S: # 1 つの場面 = 新しい context 1 つ
    def __init__(s, b, ua, w=360, h=860, base=B, which="on", pc=False, init=""):
        s.c = b.new_context(viewport={"width": w, "height": h}, **({} if pc else {"user_agent": ua, "has_touch": True}))
        s.c.add_init_script(SPY); s.c.add_init_script(init) if init else None
        s.pg = s.c.new_page(); s.pg.set_default_timeout(6000); s.base, s.which, s.n0, s.errs = base, which, len(rows(which)), []
        s.pg.route("**/worktrees", lambda r: r.fulfill(status=200, body='["/tmp/rmv-fixture/alpha"]', content_type="application/json")) # ＋ の一覧
        s.pg.on("pageerror", lambda e: s.errs.append(str(e)[:120]))
    def known(s): s.pg.wait_for_function("typeof backOn === 'string'") # /history の最初の応答を反映した
    def ready(s): s.known(); s.pg.wait_for_selector("#reply .blk[data-pin] .num"); s.pg.wait_for_timeout(250)
    def go(s, u, wait=True):
        s.pg.goto(u)
        if wait and not u.startswith(X): s.ready()
    def home(s, prev=None): s.go(prev or s.base + "/?s=term_b"); s.go(s.base + "/") # 前のページ (既定は rmv の別の会話) → rmv
    def hop(s, d): s.pg.evaluate(f"setTimeout(() => history.go({d}), 0)"); s.pg.wait_for_timeout(900)
    def click(s, sel): s.pg.locator(sel).first.click(); s.pg.wait_for_timeout(250)
    def pin(s, i=1, text=""):
        s.click(f"#reply .blk[data-pin] >> nth={i} >> .num")
        if text: s.pg.locator(".pin textarea").last.fill(text)
        s.pg.evaluate("document.activeElement?.blur()")
    def photo(s):
        with s.pg.expect_file_chooser() as fc: s.pg.locator(".pin .pa").last.click()
        fc.value.set_files(IMG); s.pg.wait_for_function("drafts.get(curName()).imgs.length > 0")
    def fold_pick(s): s.click("#reply .choice"); s.click("#dpen") # 2 列で選択肢だけの行メモを付け、まとめ送信枠を畳む
    def pins(s): return s.pg.evaluate("drafts.get(curName())?.pins.size ?? 0")
    def got(s, want):
        end = time.time() + 5
        while len(rows(s.which)) - s.n0 < want and time.time() < end: s.pg.wait_for_timeout(100)
        s.pg.wait_for_timeout(500); return [r["v"] for r in rows(s.which)[s.n0:]]
    def seen(s, k): return s.pg.evaluate(f"JSON.parse(localStorage.getItem('t.{k}') ?? '[]')")
CASES = []
def case(name, want, **opt): # want = 増える行数。関数は場面を動かし、追加で見る事があれば [(名前, 合否, 実際)] を返す関数を返す
    def reg(f): CASES.append((name, want, opt, f)); return f
    return reg
def row(**want): return lambda s, got: [("行の値", bool(got) and all(got[0].get(k) == v for k, v in want.items()), got)]
W2 = {"w": 820, "h": 900}

@case("1a 行メモが外れないようにして戻る", 1)
def _(s):
    s.home(); s.pin(); s.pg.evaluate("drafts.get(curName()).pins.delete = () => false"); s.hop(-1)
    return lambda s, got: row(br=s.br, ver=VER, w=360, h=860, cols=1, pins=1, to=0, why=["unknown"], **{"from": 1})(s, got) + [("値の項目がちょうど同じ", set(got[0]) == KEYS, got[0])]
@case("1b 印を飛ばして前の rmv へ戻る", 1)
def _(s): s.home(); s.pin(); s.pin(2); s.hop(-3); return row(br=s.br, ver=VER, w=360, pins=2, to=None, why=["unknown"], **{"from": 2})
@case("1b 同じ + 着いた後に更新しても増えない", 1)
def _(s): s.home(); s.pin(); s.hop(-2); s.ready(); s.pg.reload(); s.ready(); return row(to=None, why=["unknown"])
@case("1b 進む先が残っていても、履歴の項目の id で戻ると分かる (id の無いブラウザは不明なので +0)", None)
def _(s):
    s.home(); s.pin(); s.pin(2); s.hop(-1); at = s.pg.evaluate("[backTop, backN()]"); assert at == [False, 1] and s.pins() == 1, at
    s.hop(-2); assert "term_b" in s.pg.url, s.pg.url
@case("1c 別サイトへ戻り、進むで帰る", 0)
def _(s): s.home(X); s.pin(); s.hop(-2); assert s.pg.url == X, s.pg.url; s.hop(2); s.ready()
@case("1d 820×900 で選択肢だけの行メモを畳んで戻る (前が rmv)", 1, **W2)
def _(s): s.home(); s.fold_pick(); s.hop(-1); assert "term_b" in s.pg.url, s.pg.url; s.ready(); return row(cols=2, w=820, pins=1, to=None, why=["pick"])
@case("1g 同じで、前が別サイト", 1, **W2)
def _(s): s.home(X); s.fold_pick(); s.hop(-1); assert s.pg.url == X, s.pg.url; return row(cols=2, to=None, why=["pick"])
@case("1f 前のページが無く、余りの印 2 つから 2 回戻る", 2, **W2)
def _(s):
    s.pg.evaluate(f"location.replace('{B}/')"); s.pg.wait_for_timeout(500); s.ready(); assert s.pg.evaluate("history.length") == 1, "前のページがある"
    s.pg.evaluate("history.pushState({ rmv: 1 }, ''), history.pushState({ rmv: 2 }, '')"); s.fold_pick()
    at = s.pg.evaluate("[backN(), backDepth()]"); assert at == [2, 0], at
    s.hop(-1); assert len(s.got(1)) == 1, s.got(1); s.hop(-1)
    return lambda s, got: [("rmv に残り、2 行とも to は null", s.pg.url == B + "/" and s.pins() == 1 and [(r["from"], r["to"], r["why"]) for r in got] == [(2, None, ["pick"]), (1, None, ["pick"])], (s.pg.url, got))]
@case("1e 行メモありで更新", 0)
def _(s): s.home(); s.pin(); s.pg.reload(); s.ready()
@case("1e 行メモありでアドレス入力", 0)
def _(s): s.home(); s.pin(); s.go(B + "/?s=term_b")
@case("1e 行メモありで同じタブのリンク", 0)
def _(s): s.home(); s.pin(); s.pg.evaluate("const a = document.createElement('a'); a.href = '/?s=term_b'; document.body.append(a); a.click()"); s.pg.wait_for_timeout(900); s.ready()
@case("1h 別サイトを挟んで 2 回戻る", 0)
def _(s): s.go(B + "/?s=term_b"); s.go(X); s.go(B + "/"); s.pin(); s.hop(-2); assert s.pg.url == X, s.pg.url; s.hop(-1); s.ready()
STALE = "addEventListener('pagehide', () => sessionStorage.setItem('rmx.back', JSON.stringify({ t: Date.now() - %d, top: true, idx: null, v: { ver: '" + VER + "', br: 'other', w: 360, h: 860, cols: 1, cls: [], pins: 1, from: 1, kbd: false, focus: false } })))"
@case("1h 着いた文書より古い時刻の値 (タブの復元の形)", 0)
def _(s): s.home(); s.pg.evaluate(STALE % 60000); s.hop(-1); s.ready()
@case("1h 対照: 同じ値で時刻だけ今", 1)
def _(s): s.home(); s.pg.evaluate(STALE % 0); s.hop(-1); s.ready(); return row(br="other")
@case("1i 余りの印がある所から進む", 0)
def _(s): s.go(B + "/"); s.pg.evaluate("history.pushState({ rmv: 1 }, '')"); s.go(B + "/?s=term_b"); s.hop(-1); s.ready(); s.pin(); s.hop(1); assert "term_b" in s.pg.url, s.pg.url; s.ready()
@case("1i 別サイトをまたいで 2 つ進む (履歴の番号は振り直される)", 0)
def _(s):
    s.go(B + "/?s=term_b"); s.go(B + "/"); s.pg.evaluate("history.pushState({ rmv: 1 }, '')"); s.go(X); s.go(B + "/?s=term_b"); s.hop(-2); s.ready(); assert "term_b" not in s.pg.url, s.pg.url
    s.pin(); at = s.pg.evaluate("[backTop, backN()]"); assert at == [False, 1], at
    s.hop(2); assert "term_b" in s.pg.url, s.pg.url; s.ready(); return lambda s, got: [("値は置いて離れた", len(s.seen("kept")) == 1, s.seen("kept"))]
@case("2 戻って行メモが外れる", 0)
def _(s): s.home(); s.pin(); s.hop(-1); return lambda s, got: [("行メモは 0、ページはそのまま", s.pins() == 0 and s.pg.url == B + "/", s.pg.url)]
@case("2 2 列で、まとめ送信枠の行メモが 1 つ外れる", 0, **W2)
def _(s): s.home(); s.pin(); s.pin(2); s.hop(-1); return lambda s, got: [("行メモは 1", s.pins() == 1, s.pins())]
@case("2 行メモ 0 で前の rmv へ戻る", 0)
def _(s): s.home(); s.hop(-1); assert "term_b" in s.pg.url, s.pg.url; s.ready()
@case("2 行メモ 0 で ☰ を閉じる戻る", 0)
def _(s): s.home(); s.click("#ptoggle"); s.hop(-1)
@case("2 同じページの中で進む (☰ を閉じた戻るの 1 行から増えない)", 1)
def _(s): s.home(); s.pin(1, "ZZMEMO"); s.click("#ptoggle"); s.hop(-1); assert len(s.got(1)) == 1, s.got(1); s.hop(1); assert s.pg.evaluate("backN()") == 2; return row(why=["layer"])
@case("2 PC の UA: 行メモありの戻る・更新", 0, w=1280, h=800, pc=True)
def _(s): s.home(); s.pin(); s.pg.reload(); s.ready(); s.pin(); s.hop(-1); return lambda s, got: [("送信も値も 0", not s.seen("sent") and not s.seen("kept"), (s.seen("sent"), s.seen("kept")))]
@case("3 字", 1)
def _(s): s.home(); s.pin(1, "ZZMEMO"); s.hop(-1); return row(why=["comment"], to=0)
@case("3 写真", 1)
def _(s): s.home(); s.pin(); s.photo(); s.hop(-1); return row(why=["photo"])
@case("3 字と写真", 1)
def _(s): s.home(); s.pin(1, "ZZMEMO"); s.photo(); s.hop(-1); return row(why=["comment", "photo"])
@case("3 選択肢", 1)
def _(s): s.home(); s.click("#reply .choice"); s.hop(-1); return row(why=["pick"])
@case("3 字のある行メモより新しい空の行メモが外れる", 0)
def _(s): s.home(); s.pin(1, "ZZMEMO"); s.pin(2); s.hop(-1); return lambda s, got: [("行メモは 1", s.pins() == 1, s.pins())]
def layer(name, opens, **opt):
    @case(f"3 先に閉じる: {name}", 1, **opt)
    def _(s):
        s.home(); s.pin(); opens(s); s.pg.evaluate("document.activeElement?.blur()"); s.hop(-1)
        return lambda s, got: row(why=["layer"], pins=1)(s, got) + [("行メモは残る", s.pins() == 1, s.pins())]
def zoom(s): s.pg.evaluate(MM); s.click("#mmt svg")
def plus(s): s.click("#ptoggle"); s.click("#newbtn")
layer("☰", lambda s: s.click("#ptoggle")); layer("＋", plus); layer("図の拡大", zoom); layer("まとめ送信枠 (1 列)", lambda s: s.click("#dpen")); layer("右パネル (1 列)", lambda s: s.click("#ctoggle")); layer("☰ (2 列)", lambda s: s.click("#ptoggle"), **W2)
@case("4 字を入れて全部の道を通っても、行・送信・置いた値に入らない", 2)
def _(s):
    s.home(); s.pg.evaluate("document.body.classList.add('zz-intruder'); document.documentElement.classList.add('zz-intruder')"); s.pin(1, "ZZMEMO"); s.hop(-1); s.hop(-2); s.ready()
    def more(s, got):
        kept, sent = s.seen("kept"), s.seen("sent"); t = "\n".join(kept + sent) + json.dumps(got)
        v = json.loads(kept[0]) if kept else {}
        return [("置いた値の項目がちょうど同じ", len(kept) == 1 and set(v) == {"t", "top", "idx", "v"} and set(v["v"]) == KEYS - {"trace", "to", "why"}, kept), ("送信は 2 回", len(sent) == 2, sent),
                ("idx は履歴の項目の id (無いブラウザは null) で、送信と行に入らない", v.get("idx") is None if not s.nav else isinstance(v.get("idx"), str) and len(v["idx"]) > 8 and v["idx"] not in "".join(sent) + json.dumps(got), kept),
                ("目印の字・UA・URL が 0 件", not re.search(r"ZZ|zz-|Mozilla|bbbbbbbb|aaaaaaaa|term_|http|alpha|beta", t), t), ("使い終わったら消えている", s.pg.evaluate("sessionStorage.getItem('rmx.back')") is None, ""), ("既知の class は入る", bool(got) and "mob" in got[0]["cls"], got)]
    return more
SIDE = {"rmx.side.quotes": '[["zz:1@1",{"text":"ZZQ","label":"ZZL"}]]', "rmx.side.drafts": '[["zz:1@1","ZZD"]]', "rmx.side.pins": "[]"}
@case("4 サイドチャットの保存は変わらない", 1)
def _(s):
    s.home(); s.pg.evaluate("(v) => { for (const k in v) sessionStorage.setItem(k, v[k]); }", SIDE); s.pin(); s.hop(-2); s.ready()
    return lambda s, got: [("3 つとも同じ値", s.pg.evaluate("(ks) => Object.fromEntries(ks.map((k) => [k, sessionStorage.getItem(k)]))", list(SIDE)) == SIDE, "")]
def off(name, f, **opt):
    @case(f"4 既定の server: {name}", 0, base=O, which="off", **opt)
    def _(s):
        s.home(); s.pg.evaluate("sessionStorage.setItem('rmx.back', 'ZZOLD'); localStorage.removeItem('t.kept')"); f(s)
        return lambda s, got: [("送信 0・置いた値 0・残っていた値は消える", not s.seen("sent") and not s.seen("kept") and s.pg.evaluate("sessionStorage.getItem('rmx.back')") is None, (s.seen("sent"), s.seen("kept")))]
off("前の rmv へ戻る", lambda s: (s.pin(), s.hop(-2), s.ready()))
off("字のある行メモで戻り、更新", lambda s: (s.pin(1, "ZZMEMO"), s.hop(-1), s.pg.reload(), s.ready()))
off("選択肢を畳んで戻る", lambda s: (s.fold_pick(), s.hop(-1), s.ready()), **W2)

# /history の応答を差し替える: log = 版の字 / None (切)、page = 部品の版
def answer(route, log="keep", page=None):
    try: r = route.fetch()
    except Exception: return
    h = {k: v for k, v in r.headers.items() if log == "keep" or k != "x-rmv-back-log"}
    if log not in ("keep", None): h["x-rmv-back-log"] = log
    if page: h["x-rmv-page"] = page
    route.fulfill(response=r, headers=h)
HIST = re.compile(r"/history$")
@case("版: 記録が入る前に部品が新しくなった画面", 1)
def _(s):
    now = [None, "111"]; s.pg.route(HIST, lambda r: answer(r, *now)); s.home(); s.pin(1, "ZZMEMO")
    now[:] = ["v9.9.9", "222"]; s.pg.wait_for_function("!!backOn"); s.hop(-1); return row(ver="unknown")
@case("版: 決まった後に部品と版が新しくなっても変えない", 1)
def _(s):
    now = ["v8.8.8", "111"]; s.pg.route(HIST, lambda r: answer(r, *now)); s.home(); s.pin(1, "ZZMEMO")
    now[:] = ["v9.9.9", "222"]; s.pg.wait_for_function("backOn === 'v9.9.9'"); s.hop(-1); return row(ver="v8.8.8")
@case("止める: 『切』の後に届いた古い『入』では送らない", 0)
def _(s):
    s.home(); s.pin(1, "ZZMEMO"); held = []; s.pg.route(HIST, lambda r: held.append(r) if not held else answer(r, None))
    s.pg.wait_for_function("backOn === ''"); assert held; answer(held[0]); s.pg.wait_for_timeout(400); s.hop(-1)
    return lambda s, got: [("送信 0", not s.seen("sent"), s.seen("sent"))]
@case("止める: /history に失敗している間は送らず、戻れば送る", 1)
def _(s):
    s.home(); s.pin(1, "ZZMEMO"); s.pg.route(HIST, lambda r: r.abort()); s.pg.wait_for_function("backOn === null"); s.hop(-1)
    sent = len(s.seen("sent")); s.pg.unroute(HIST); s.pg.wait_for_function("!!backOn"); s.click("#ptoggle"); s.hop(-1); return lambda s, got: row(why=["layer"])(s, got) + [("失敗中の送信 0", sent == 0, sent)]
@case("止める: 『切』と分かった後に通信が失敗しても、値を置かない", 0)
def _(s):
    s.home(); s.pin(1, "ZZMEMO"); s.pg.route(HIST, lambda r: answer(r, None)); s.pg.wait_for_function("backOn === ''"); s.pg.unroute(HIST); s.pg.route(HIST, lambda r: r.abort()); s.pg.wait_for_function("backOn === null")
    s.pg.evaluate("sessionStorage.setItem('rmx.back', 'ZZOLD'); localStorage.removeItem('t.kept')"); s.hop(-2); s.pg.unroute(HIST); s.ready()
    return lambda s, got: [("置いた値 0・残っていた値は消える", not s.seen("kept") and s.pg.evaluate("sessionStorage.getItem('rmx.back')") is None, s.seen("kept"))]
@case("止める: 一度も『入』を確かめていない画面は、値を置かない", 0)
def _(s):
    s.go(B + "/?s=term_b"); s.pg.route(HIST, lambda r: r.abort()); s.go(B + "/", wait=False); s.pg.wait_for_function("backSeen > 0 && backOn === null")
    s.pg.evaluate("drafts.set(curName(), { pins: new Map([[0, { comment: '' }]]), imgs: [] })"); n = s.pins(); s.hop(-1); s.pg.unroute(HIST); s.ready()
    return lambda s, got: [("行メモ 1 で離れ、置いた値 0", n == 1 and not s.seen("kept"), (n, s.seen("kept")))]
@case("止める: 失敗の後に、前の回の『切』と『入』が順に遅れて届いたら、値を置かない", 0)
def _(s):
    s.home(); s.pin(); held = []; s.pg.route(HIST, lambda r: held.append(r) if len(held) < 2 else r.abort()); s.pg.wait_for_function("backOn === null")
    answer(held[0], None); s.pg.wait_for_timeout(300); answer(held[1]); s.pg.wait_for_timeout(300); s.pg.evaluate("localStorage.removeItem('t.kept')"); s.hop(-2); s.pg.unroute(HIST); s.ready()
    return lambda s, got: [("置いた値 0", not s.seen("kept"), s.seen("kept"))]
@case("止める: 失敗中に 2 列の選択肢を畳んで戻ると、着いた側で unknown として拾わない", 0, **W2)
def _(s):
    s.home(); s.fold_pick(); s.pg.route(HIST, lambda r: r.abort()); s.pg.wait_for_function("backOn === null"); s.hop(-1); assert "term_b" in s.pg.url, s.pg.url; s.pg.unroute(HIST); s.ready()
    return lambda s, got: [("置いた値 0", not s.seen("kept"), s.seen("kept"))]
@case("順番: 離れる前も着いた直後も /history が 502 (切ではなく失敗)", 1)
def _(s):
    s.home(); s.pin(); s.pg.route(HIST, lambda r: r.fulfill(status=502, body="")); s.pg.wait_for_function("!backOn"); s.hop(-2); s.pg.wait_for_function("backSeen > 0 && !backOn"); s.pg.unroute(HIST); s.ready(); return row(to=None, why=["unknown"])
def arrive(name, want, setup, finish):
    @case(f"順番: {name}", want)
    def _(s): s.home(); s.pin(); setup(s); s.hop(-2); finish(s)
def late_load(s): # 着いた側の load (= pageshow) を、応答を反映した後まで待たせる
    s.img = []; s.pg.route("**/zz-slow.png", lambda r: s.img.append(r)); s.c.add_init_script("addEventListener('DOMContentLoaded', () => { const i = new Image(); i.src = '/zz-slow.png'; document.body.append(i); })")
def late_load_end(s): s.known(); assert s.pg.evaluate("document.readyState") == "interactive" and s.img, "load が先に来た"; s.img[0].abort(); s.pg.wait_for_function("document.readyState === 'complete'")
arrive("最初の応答が pageshow より先", 1, late_load, late_load_end)
def late_hist(s): s.held = []; s.pg.route(HIST, lambda r: s.held.append(r) if s.held is not None else answer(r))
def release(s, log="keep"): s.pg.wait_for_function("document.readyState === 'complete' && backHeld"); r = s.held[-1]; s.held = None; answer(r, log); s.pg.wait_for_function("backSeen > 0")
def late_hist_end(s): release(s); s.known()
arrive("最初の応答が pageshow より後", 1, late_hist, late_hist_end)
def fail_hist(s): s.n = 0; s.pg.route(HIST, lambda r: r.abort())
def fail_hist_end(s): s.pg.wait_for_function("backSeen > 0 && backOn === null && backHeld"); s.pg.unroute(HIST); s.known()
arrive("最初の取得に失敗し、次で取れた", 1, fail_hist, fail_hist_end)
def cut_end(s): release(s, None); s.pg.wait_for_function("!!backOn") # 切の応答で捨て、後で入になっても送らない
arrive("切の応答なら捨てる", 0, late_hist, cut_end)
@case("順番: 着いた側でも、失敗の後に遅れて届いた『切』なら捨てる", 0)
def _(s):
    s.home(); s.pin(); held = [[]]; s.pg.route(HIST, lambda r: held[0].append(r) if held[0] is not None else r.abort()); s.hop(-2); s.pg.wait_for_function("backHeld && backAsked === 1")
    first, held[0] = held[0][-1], None; s.pg.wait_for_function("backSeen > 1 && backOn === null && backHeld"); answer(first, None); s.pg.wait_for_timeout(300); s.pg.unroute(HIST); s.pg.wait_for_function("!!backOn")
@case("順番: /history の取得中に離れる", 1, base=SLOWB)
def _(s):
    s.home(); s.pg.wait_for_timeout(300); s.pin(); SLOW[0] = 3
    try: s.pg.wait_for_timeout(2300); s.pg.evaluate("setTimeout(() => history.go(-2), 0)"); s.pg.wait_for_timeout(800)
    finally: SLOW[0] = 0
    s.ready(); return row(to=None)
BROKEN = {"壊れた JSON": "{", "null": "null", "字": '"ZZBODY"', "項目が足りない": '{"t":1}', "余分な項目": None, "v が字": None, "v に余分な項目": None, "idx が番号 (旧形式)": None, "idx が知らない id": None}
for k in BROKEN:
    @case(f"壊れた値: {k}", 0)
    def _(s, k=k):
        s.home(); s.pin()
        s.pg.evaluate("""([k, raw]) => addEventListener('pagehide', () => { const o = JSON.parse(sessionStorage.getItem('rmx.back'));
          if (k === '余分な項目') o.zz = 'ZZBODY'; if (k === 'v が字') o.v = 'ZZBODY'; if (k === 'v に余分な項目') o.v.zz = 'ZZBODY'; if (k === 'idx が番号 (旧形式)') o.idx = 9; if (k === 'idx が知らない id') o.idx = 'ZZBODY', o.top = false;
          sessionStorage.setItem('rmx.back', raw ?? JSON.stringify(o)); })""", [k, BROKEN[k]])
        s.hop(-2); s.ready(); s.pin()
        return lambda s, got: [("画面は使え、値は消えている", s.pins() == 1 and not s.errs and s.pg.evaluate("sessionStorage.getItem('rmx.back')") is None, s.errs)]
for k, js in {"書けない": "setItem", "読めない": "getItem", "消せない": "removeItem", "消したつもりで残る": ""}.items():
    over = f"(() => {{ const f = Storage.prototype.{js or 'removeItem'}; Storage.prototype.{js or 'removeItem'} = function (k, ...a) {{ if (k === 'rmx.back') {'throw new Error(0)' if js else 'return'}; return f.call(this, k, ...a); }}; }})()"
    @case(f"壊れた値: rmx.back を{k}", 0, init=over)
    def _(s): s.home(); s.pin(); s.hop(-2); s.ready(); s.pin(); return lambda s, got: [("画面は使える", s.pins() == 1 and not s.errs, s.errs)]

server_tests()
with sync_playwright() as p:
    kinds = {"firefox": (FF, lambda: p.firefox.launch()), "firefox-no-navigation-api": (FF, lambda: p.firefox.launch(firefox_user_prefs={"dom.navigation.webidl.enabled": False})), "chromium": (CR, lambda: p.chromium.launch())}
    for kind in ENGINES:
        ua, mk = kinds[kind]
        try: b = mk()
        except Exception as e: skipped += 1; print(f"SKIP {kind} ({str(e).splitlines()[0][:80]})"); continue
        api = None
        for name, want, opt, f in CASES:
            if ONLY not in name: continue
            s = S(b, ua, **opt); s.br, s.nav = kind.split("-")[0], "no-navigation" not in kind; err = more = None
            try: more = f(s); api = api or s.pg.evaluate("typeof navigation")
            except Exception as e: err = f"{type(e).__name__}: {e}".splitlines()[0][:200]
            if want is None: want = 0 if "no-navigation" in kind else 1
            got = s.got(want); t = f"{kind}: {name} → +{want}"
            check(t, err is None and len(got) == want, (err, got))
            if more and err is None and len(got) == want:
                for label, ok, g in more(s, got): check(f"{t}: {label}", ok, g)
            s.c.close()
        print(f"     {kind} {b.version} typeof navigation = {api}"); b.close()
        if not ONLY: check(f"{kind}: Navigation API の有無が狙いどおり", api == ("undefined" if "no-navigation" in kind else "object"), api)
hits = [r for w in ("on", "off") for r in rows(w) if r["v"].get("trace") == "back" and re.search(r"ZZ|zz-|Mozilla|http", json.dumps(r))]
check("記録のファイル全体でも、目印の字・UA・URL の入った back の行が 0 件", not hits, hits)
print(f"scanned {total} checks, {failed} failed, {skipped} skipped")
sys.exit(1 if failed or not total else 0)
PY
uv run --with playwright python "$TMP/t.py" "$RMV_DIR" "$TMP" "$ON" "$OFF" "$PX"
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/on.log" "$TMP/off.log"; }
exit $rc
