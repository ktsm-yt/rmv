#!/usr/bin/env bash
# キー 2 つ (item 490): g = 画像ギャラリーの一番新しい絵か図を全画面で開く / ⇧⌘Enter (Ctrl+Shift+Enter) = 行メモのサイドボタンを押すのと同じ。⇧ 付きは何も送らない (送信は ⌘Enter だけ)
# 例 1〜6 は依頼の『振る舞いの例』の番号。偽の herdr は test/side-tabs.test.sh と同じ物 (サイドチャットを本当に起こして送る)
# 実行: bash test/keys-g-side.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版の checkout> で旧版に当てる (negative control)。SHOTS=<dir> で前と後の絵を撮る
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
export CLAUDE_CODE_ENTRYPOINT=cli
unset ORCA_TERMINAL_HANDLE HERDR_SESSION HERDR_SOCKET_PATH
TMP="$(mktemp -d)"
export RMV_SESSIONS_DIR="$TMP/no-sessions" RMV_PROJECTS_DIR="$TMP/projects"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
P=11111111-1111-4111-8111-111111111111 # 元の会話

# 偽の herdr: 状態は $HS (panes: pane_id → {tab, ws, agent, term})。pane run の cmd に FAIL があれば失敗、HOLD があれば Claude にならない (shell のまま)、SLOW があれば 2 秒かかる
export HS="$TMP/herdr.json" HLOG="$TMP/herdr.log"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"},"wT:p1":{"tab":"wT:t1","ws":"wT","agent":"claude"}}}' > "$HS"
cat > "$TMP/herdr" <<'STUB'
#!/usr/bin/env python3
import fcntl, json, os, sys, time
a = sys.argv[1:]; hs = os.environ["HS"]
# 状態のファイルは server が並べて呼ぶ stub と試験の hsedit が読み書きする。同じ鍵 ($HS.lock) を取って順に通し、書く時は書き終えた物と置き換える
# (鍵なしでは、書きかけの空のファイルを読んで落ちる・読んでから書き戻すまでにほかが書いた変更を消す、が起きて試験がたまに落ちた。2026-12-06 rmv-lkl)
lk = open(hs + ".lock", "w"); fcntl.flock(lk, fcntl.LOCK_EX)
# 外れた時に原因を分ける記録 ($HS.err): 状態のファイルが読めなかった (空・書きかけ) / 読んでから書き戻すまでに、ほかが書き換えていた (その変更を上書きで消す)
def note(m): open(hs + ".err", "a").write(f"{time.time():.3f} pid {os.getpid()} {' '.join(a[:2])}: {m}\n")
m0 = os.stat(hs).st_mtime_ns; raw = open(hs).read()
try: s = json.loads(raw)
except ValueError: note(f"読めなかった (長さ {len(raw)})"); raise
open(os.environ["HLOG"], "a").write(" ".join(a) + "\n")
P = s["panes"]; out = None; code = 0
k = " ".join(a[:2])
if k == "status server":
    down = os.environ.get("STUB_DOWN") == "1" or os.path.exists(hs + ".down")
    out = None if down else {"running": True}; code = 1 if down else 0
elif k == "pane get":
    p = P.get(a[2])
    if p: out = {"result": {"pane": {"pane_id": a[2], "tab_id": p["tab"], "workspace_id": p["ws"], "cwd": "/tmp", "agent": p["agent"], "agent_status": p.get("status", "idle"), "terminal_id": p.get("term")}}}
    else: print('{"error":{"code":"pane_not_found"}}'); sys.exit(1)
elif k == "pane process-info" and "shell" in P.get(a[-1], {}):  # 自動で止める場面の pane だけ (Claude の pid と shell の pid を持つ)
    p = P[a[-1]]; out = {"result": {"process_info": {"shell_pid": p["shell"], "foreground_processes": [{"pid": p["pid"] if p["agent"] else p["shell"]}]}}}
elif k == "tab get": out = {"result": {"tab": {"tab_id": a[2], "pane_count": sum(p["tab"] == a[2] for p in P.values())}}}
elif k == "tab create":
    ws = a[a.index("--workspace") + 1]; n = s["next"]; s["next"] += 1
    P[f"{ws}:p{n}"] = {"tab": f"{ws}:t{n}", "ws": ws, "agent": None, "term": f"term{n}"}
    out = {"result": {"tab": {"tab_id": f"{ws}:t{n}"}, "root_pane": {"pane_id": f"{ws}:p{n}", "terminal_id": f"term{n}"}}}
elif k == "pane run":
    if "FAIL" in a[3]: print("run failed", file=sys.stderr); sys.exit(1)
    if "SLOW" in a[3]:
        fcntl.flock(lk, fcntl.LOCK_UN); time.sleep(2); fcntl.flock(lk, fcntl.LOCK_EX); m0 = os.stat(hs).st_mtime_ns; s = json.load(open(hs)); P = s["panes"]
    if "HOLD" not in a[3]: P[a[2]]["agent"] = "claude"
    out = {"result": {}}
elif k == "tab close":
    if os.path.exists(hs + ".closefail"): print("close failed", file=sys.stderr); sys.exit(1)
    for pid in [x for x, p in P.items() if p["tab"] == a[2]]: del P[pid]
    out = {"result": {}}
elif k == "pane send-text":
    if a[3] == "/exit" and a[2] in P:
        P[a[2]]["agent"] = None
        if P[a[2]].get("pid"): os.kill(P[a[2]]["pid"], 9)
    elif a[2] in P: P[a[2]]["buf"] = P[a[2]].get("buf", "") + a[3]  # 入力欄に溜める
    out = {"result": {}}
elif k == "pane send-keys":
    if os.path.exists(hs + ".failenter"): os.remove(hs + ".failenter"); print("enter failed", file=sys.stderr); sys.exit(1)  # 次の Enter を 1 回だけ落とす
    if a[2] in P and P[a[2]].get("buf"): P[a[2]].setdefault("sent", []).append(P[a[2]].pop("buf"))  # Enter で欄を 1 通として送る
    out = {"result": {}}
elif k == "pane read" and os.path.exists(hs + ".read"):  # 入力欄を画面として読ませる場面だけ (罫線 2 本の間に ❯ と欄の字)
    print("─────\n❯ " + P.get(a[2], {}).get("buf", "") + "\n─────")
elif k == "agent list": out = {"result": {"agents": [{"pane_id": x, "agent": "claude", "agent_status": "idle", "terminal_title": "", "tab_id": p["tab"]} for x, p in P.items() if p["agent"] == "claude"]}}
elif k == "tab list": out = {"result": {"tabs": [{"workspace_id": p["ws"], "tab_id": p["tab"], "number": int(p["tab"].split(":t")[1])} for p in P.values()]}}
elif k == "pane list": out = {"result": {"panes": [{"pane_id": x, "label": None} for x in P]}}
else: out = {"result": {}}
if os.stat(hs).st_mtime_ns != m0: note("読んだ後に書き換わっていた (その変更を上書きする)")
open(hs + ".tmp", "w").write(json.dumps(s)); os.replace(hs + ".tmp", hs)
if out is not None: print(json.dumps(out))
sys.exit(code)
STUB
chmod +x "$TMP/herdr"


STATE="$TMP/state"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
: > "$HLOG"
# 元の会話の返事 1 つ (段落 1〜6) と、その会話で出た絵 2 枚、PDF、動画 (画像ギャラリーは新しい順で動画・PDF・B・A)
python3 - "$STATE" "$P" "$TMP" <<'PY'
import json, os, struct, sys, zlib
st, P, tmp = sys.argv[1:4]
name = "20261212-100000-main0"
json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": "2026-12-12T10:00:00+09:00", "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "依頼"}, open(f"{st}/history/{name}.json", "w"))
open(f"{st}/history/{name}.md", "w").write("".join(f"{k}\\. 段落 {k} の本文。\n\n" for k in range(1, 7)))
def png(rgb):  # 1 色の 8x8 の PNG (A = 青・B = 橙。全画面で開いた絵がどちらか、撮った絵で見分ける)
    raw = b"".join(b"\0" + bytes(rgb) * 8 for _ in range(8))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 8, 8, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
for f, rgb in (("imgA.png", (40, 90, 220)), ("imgB.png", (240, 140, 30))): open(f"{tmp}/{f}", "wb").write(png(rgb))
open(f"{tmp}/doc.pdf", "wb").write(b"%PDF-1.4\n%%EOF\n")
open(f"{tmp}/clip.webm", "wb").write(b"webm")
os.makedirs(f"{tmp}/projects/p", exist_ok=True)
open(f"{tmp}/projects/p/{P}.jsonl", "w").write("".join(json.dumps({"timestamp": f"2026-12-12T01:00:{s}Z", "text": f"{tmp}/{f}"}) + "\n" for s, f in (("10", "imgA.png"), ("20", "imgB.png"), ("30", "doc.pdf"), ("40", "clip.webm"), ("50", "removed.webm"))))
PY
RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 bun run "$RMV_DIR/server.ts" > "$TMP/server.log" 2>&1 &
SPID=$!
trap 'kill $SPID 2>/dev/null; wait $SPID 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 50); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "$HLOG" "${SHOTS:-}" <<'PYEOF'
import json, re, sys, time
from urllib.parse import quote
from playwright.sync_api import sync_playwright
base, tmp, hlog, shots = sys.argv[1:5]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
ZOOM = "document.getElementById('mmzoom').hidden ? null : (document.querySelector('#mmzoom svg image')?.getAttribute('href') ?? 'svg')"  # 全画面で開いている絵 (閉じていれば None)
PINS = "[...(drafts.get(curName())?.pins ?? new Map())].map(([, p]) => p.anchor + ':' + p.comment)"  # 元の会話の下書きの行メモ (段落の名前:赤メモ。Esc が外す順 = 古い順)
FOCUS = "(() => { const a = document.activeElement; return a && a !== document.body ? (a.id || a.closest('.pin') && 'pin' || a.closest('#spanel') && 'side' || a.tagName) : null; })()"
STA = "#spanel .si textarea"
def until(pg, js, arg=None, t=5000):  # js が真になるまで。ならなければ止めずに進み、この後の確かめに任せる
    try: pg.wait_for_function(js, arg=arg, timeout=t)
    except Exception: pass
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo")
    asks, sends, ssends = [], [], []  # POST /side/ask の文 (無ければ None) / 元の会話への /send / /side/send
    def req(r):
        if r.method != "POST": return
        if r.url.endswith("/side/ask"): asks.append((r.post_data_json or {}).get("text"))
        elif r.url.endswith("/side/send"): ssends.append(r.post_data_json.get("text"))
        elif r.url.endswith("/send"): sends.append(r.post_data_json.get("text"))
    pg.on("request", req)
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 6')", timeout=10000)
    pg.wait_for_function("document.querySelectorAll('#cmedia .mt').length >= 3", timeout=10000)
    pg.click("#phead [data-view=images]")
    tiles = pg.locator("#cmedia .mt")
    attrs = tiles.first.evaluate("a => [a.textContent, a.getAttribute('href'), a.getAttribute('target')]")
    src = "/file?p=" + quote(tmp + "/clip.webm", safe="")
    video_first = tiles.count() == 4 and attrs == ["▶clip.webm", src + "&player=1", "_blank"]
    check("画像ギャラリーは実在する動画を新しい順で先頭に出す", video_first, attrs)
    if video_first:
        with pg.expect_popup() as popup:
            tiles.first.click()
        player = popup.value
        video = player.locator("video[controls]")
        check("動画を押すと別タブで再生操作が出る", video.get_attribute("src") == src)
        player.close()
    pg.wait_for_function("document.getElementById('side').classList.contains('on') && !!sideData", timeout=10000)
    blur = lambda: pg.evaluate("document.activeElement?.blur()")
    def card(a): return pg.locator(".pin").filter(has=pg.locator(f'b[title="{a}"]'))
    def pin(a, comment=""):  # 段落に赤ペン → 赤メモに字
        pg.locator(f'#reply [data-anchor="{a}"]').first.click(); until(pg, "(a) => document.activeElement?.matches('.pin textarea') && document.activeElement.closest('.pin').querySelector('b')?.title === a", a)  # 赤メモに焦点が入るまで
        if comment: card(a).locator("textarea").fill(comment); pg.wait_for_timeout(100)
    def main_tab(): pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(400)
    def clear(): pg.evaluate("drafts.get(curName())?.pins.clear(); refresh()"); pg.evaluate("document.getElementById('free').value = ''; document.getElementById('free').dispatchEvent(new Event('input', { bubbles: true }))"); pg.wait_for_timeout(200)
    def counts(): pg.wait_for_timeout(700); return (len(asks), len(sends), len(ssends))
    def shot(name, sel):
        if shots: pg.locator(sel).screenshot(path=f"{shots}/{name}.png") if sel else pg.screenshot(path=f"{shots}/{name}.png")

    # ---- 例 1: 欄の外の g で一番新しい絵 (B) が全画面で開く。← → と Esc は今のまま。日本語入力 on (key = Process) でも効く。修飾キー付きでは開かない ----
    blur(); shot("ex1-before", None)
    pg.keyboard.press("g"); until(pg, f"!!({ZOOM})"); z = pg.evaluate(ZOOM)
    check("例 1: 欄の外で g → 画像ギャラリーの一番新しい絵 (B) を原寸で全画面に開く", bool(z) and z.endswith("imgB.png"), z)
    shot("ex1-after", None)
    pg.keyboard.press("ArrowRight"); until(pg, f"(z) => ({ZOOM}) !== z", z); z2 = pg.evaluate(ZOOM)
    pg.keyboard.press("Escape"); until(pg, f"({ZOOM}) === null")
    check("例 1: → で前の絵 (A)、Esc で閉じる (今のまま)", bool(z2) and z2.endswith("imgA.png") and pg.evaluate(ZOOM) is None, [z2, pg.evaluate(ZOOM)])
    pg.evaluate("document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Process', code: 'KeyG', bubbles: true, cancelable: true }))"); until(pg, f"!!({ZOOM})"); z = pg.evaluate(ZOOM)
    check("例 1: 日本語入力が on (key が Process) でも g で開く", bool(z) and z.endswith("imgB.png"), z)
    pg.keyboard.press("Escape"); until(pg, f"({ZOOM}) === null")
    opened = []
    for k in ("Shift+g", "Control+g", "Alt+g", "Meta+g"):
        pg.keyboard.press(k); pg.wait_for_timeout(250); opened += [k] if pg.evaluate(ZOOM) else []
        pg.keyboard.press("Escape") if pg.evaluate(ZOOM) else None
    check("例 1: 修飾キー付きの g (Shift / Ctrl / Alt / Cmd) では開かない", opened == [], opened)

    # ---- 例 2: 欄の中の g は字として入り、開かない。画像ギャラリーが PDF だけ・0 件の時は何も起きない ----
    typed, opened = {}, []
    def type_g(label, loc):  # 欄で g を打つ。全画面が開いたら控えて閉じる (開いたままだと次の欄を押せない)
        loc.click(); pg.keyboard.press("g"); pg.wait_for_timeout(300)
        if pg.evaluate(ZOOM): opened.append(label); pg.evaluate("closeZoom()")
        typed[label] = loc.input_value()
    pin("1"); type_g("赤メモ", card("1").locator("textarea")); type_g("全体メモ欄", pg.locator("#free")); type_g("パネル入力欄", pg.locator("#ctext"))
    check("例 2: 赤メモ・全体メモ欄・パネル入力欄で打った g は字として入り、全画面は開かない (サイド入力欄は例 4)", typed == {"赤メモ": "g", "全体メモ欄": "g", "パネル入力欄": "g"} and opened == [], [typed, opened])
    pg.locator("#ctext").fill(""); clear()
    pdf_only = pg.evaluate("cmedia.querySelector('a.mt.pdf').outerHTML")
    for label, html in (("PDF だけ", pdf_only), ("0 件", "")):
        pg.evaluate("(h) => { cmedia.innerHTML = h; }", html); blur(); pg.keyboard.press("g"); pg.wait_for_timeout(300)
        check(f"例 2: 画像ギャラリーが{label}の時は g で何も起きない", pg.evaluate(ZOOM) is None, pg.evaluate(ZOOM))

    # ---- 例 3: 字のある赤メモで ⇧⌘Enter → その行メモだけがサイドチャットへ送られて消える。もう 1 つと全体メモ欄は残り、元の会話へは何も送らない。焦点はどの欄にも無い ----
    pin("1", "聞きたい字"); pin("2", "残す字"); pg.locator("#free").fill("全体の字"); card("1").locator("textarea").click()
    shot("ex3-before", None)
    n0 = counts(); pg.keyboard.press("Meta+Shift+Enter")
    try: pg.wait_for_function(f"{PINS}.length === 1", timeout=8000)
    except Exception: pass
    pg.wait_for_timeout(500); shot("ex3-after", None)
    a = asks[n0[0]:]
    check("例 3: 押した行メモだけをサイドチャットへ送る (/side/ask に赤メモの字)", len(a) == 1 and "聞きたい字" in (a[0] or "") and "残す字" not in (a[0] or ""), a)
    check("例 3: 送った行メモは消え、もう 1 つの行メモと全体メモ欄は残る", pg.evaluate(PINS) == ["2:残す字"] and pg.locator("#free").input_value() == "全体の字", [pg.evaluate(PINS), pg.locator("#free").input_value()])
    check("例 3: 元の会話へは何も送らない (/send 0 回)", len(sends) == n0[1], sends[n0[1]:])
    check("例 3: 焦点はどの欄にも無い (↑↓ ですぐ会話を移れる)", pg.evaluate(FOCUS) is None, pg.evaluate(FOCUS))
    side_got = lambda: [c for c in re.split(r"\n(?=(?:pane|agent|status|tab) )", open(hlog).read()) if c.startswith("pane send-text ") and not c.startswith("pane send-text wS:p1 ") and "聞きたい字" in c]  # 偽の herdr の呼び出し 1 回ずつ (送った文は複数行)。元の会話の端末 (wS:p1) でない所へ打った物
    end = time.time() + 10
    while time.time() < end and not side_got(): time.sleep(0.2)
    check("例 3: 元の会話でない端末 (サイドチャット) に赤メモの字が届く", bool(side_got()), open(hlog).read()[-300:])

    # ---- 例 4: 空の赤メモで ⇧⌘Enter → サイドチャットに引用行が出て、焦点はサイド入力欄。その間 g は字として入る ----
    main_tab(); clear(); pin("3"); card("3").locator("textarea").click()
    n0 = counts(); pg.keyboard.press("Meta+Shift+Enter")
    try: pg.wait_for_function("!document.querySelector('#spanel .sq').hidden", timeout=8000)
    except Exception: pass
    pg.wait_for_timeout(500)
    check("例 4: 空の赤メモ → サイドチャットに引用行が出て、焦点がサイド入力欄に入る (サイドボタンと同じ)", pg.evaluate("!document.querySelector('#spanel .sq').hidden && document.activeElement === document.querySelector('#spanel .si textarea')") and "段落 3" in pg.locator("#spanel .sq").inner_text(), [pg.evaluate(FOCUS), pg.locator("#spanel .sq").inner_text()])
    check("例 4: 引用行に移った行メモは消え、元の会話へは何も送らない", pg.evaluate(PINS) == [] and len(sends) == n0[1], [pg.evaluate(PINS), sends[n0[1]:]])
    pg.keyboard.press("g"); pg.wait_for_timeout(300); z = pg.evaluate(ZOOM); pg.evaluate("closeZoom()")
    check("例 2・4: サイド入力欄で打った g は字として入り、全画面は開かない", pg.locator(STA).input_value() == "g" and z is None, [pg.locator(STA).input_value(), z])

    # ---- 例 5: パネル入力欄・サイド入力欄・全体メモ欄の ⇧⌘Enter は何も送らない (元の会話の行メモもサイドチャットへ送らない)。送信は ⌘Enter だけ。サイドボタンが出ていない行メモも何も起きない ----
    pg.locator(STA).fill("サイドの字"); pg.locator(STA).click()
    n0 = counts(); pg.keyboard.press("Meta+Shift+Enter"); pg.keyboard.press("Control+Shift+Enter")
    check("例 5: サイド入力欄の ⇧⌘Enter・Ctrl+Shift+Enter は何も送らない", counts() == n0 and pg.locator(STA).input_value() == "サイドの字", [counts(), n0])
    pg.keyboard.press("Meta+Enter")
    check("例 5: サイド入力欄の ⌘Enter は今のまま送る", counts()[2] == n0[2] + 1, counts())
    main_tab(); clear(); pin("4", "残る行メモ")
    for sel, label in (("#ctext", "パネル入力欄"), ("#free", "全体メモ欄")):
        pg.locator(sel).fill(label + "の字"); pg.locator(sel).click()
        n0 = counts(); pg.keyboard.press("Meta+Shift+Enter"); pg.keyboard.press("Control+Shift+Enter")
        check(f"例 5: {label}の ⇧⌘Enter・Ctrl+Shift+Enter は何も送らない (元の会話の行メモもサイドチャットへ送らない)", counts() == n0 and pg.evaluate(PINS) == ["4:残る行メモ"] and pg.locator(sel).input_value() == label + "の字", [counts(), n0, pg.evaluate(PINS)])
    pg.locator("#free").fill(""); pg.locator("#ctext").click(); n0 = counts(); pg.keyboard.press("Meta+Enter")
    check("例 5: パネル入力欄の ⌘Enter は今のまま送る", counts()[1] == n0[1] + 1 and sends[-1] == "パネル入力欄の字", sends[n0[1]:])
    # サイドボタンが出ていない: サイドチャットを開けない (GET /side の canOpen を false にして読み直す)
    pg.route("**/side?**", lambda r: r.fulfill(json={**r.fetch().json(), "canOpen": False, "branches": []}))
    pg.evaluate("sideLoad()"); pg.wait_for_timeout(800)
    hidden = pg.evaluate("[...document.querySelectorAll('.pin .ps')].every((b) => b.hidden)")
    card("4").locator("textarea").click(); n0 = counts(); pg.keyboard.press("Meta+Shift+Enter"); blur(); pg.keyboard.press("Meta+Shift+Enter")
    check("例 5: サイドボタンが出ていない行メモでは、赤メモの中でも欄の外でも何も起きない (元の会話へも送らない)", hidden and counts() == n0 and pg.evaluate(PINS) == ["4:残る行メモ"], [hidden, counts(), n0, pg.evaluate(PINS)])
    pg.unroute("**/side?**"); pg.evaluate("sideLoad()"); pg.wait_for_timeout(800)

    # ---- 例 6: どの欄にも焦点が無い ⇧⌘Enter → 一番新しい行メモ (Esc が外す順) を送る。押しっぱなしでは次を送らない。行メモが無ければ何も起きない ----
    pin("5", "新しい行メモ"); blur()
    n0 = counts(); pg.keyboard.press("Meta+Shift+Enter")
    try: pg.wait_for_function(f"{PINS}.length === 1", timeout=8000)
    except Exception: pass
    a = asks[n0[0]:]
    check("例 6: 欄の外の ⇧⌘Enter → 一番新しい行メモだけをサイドチャットへ送り、古い方は残る", len(a) == 1 and "新しい行メモ" in (a[0] or "") and pg.evaluate(PINS) == ["4:残る行メモ"] and len(sends) == n0[1], [a, pg.evaluate(PINS)])
    main_tab(); blur(); n0 = counts()
    pg.evaluate("document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', metaKey: true, shiftKey: true, repeat: true, bubbles: true, cancelable: true }))")
    check("例 6: 押しっぱなし (repeat) では次の行メモを送らない", counts() == n0 and pg.evaluate(PINS) == ["4:残る行メモ"], [counts(), n0])
    clear(); blur(); n0 = counts(); pg.keyboard.press("Meta+Shift+Enter")
    check("例 6: 行メモが 1 つも無い時は何も起きない", counts() == n0, [counts(), n0])
    b.close()
print("PASS" if fail == 0 else f"{fail} FAIL")
sys.exit(1 if fail else 0)
PYEOF
