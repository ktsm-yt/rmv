#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# サイドチャット (元の会話の返事 1 つについて聞く会話) の画面: サイドチャットタブ『メイン | 時刻 × | ＋』と、行メモのサイドボタン・サイド入力欄・Hand off Main・狭い幅とスマホ。
# 偽の herdr (状態を JSON に持つ) に送った文を見る。server の口 (GET /side・POST /side/open・/side/ask・/side/send・/side/close) は side-tabs-server.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
export CLAUDE_CODE_ENTRYPOINT=cli
unset ORCA_TERMINAL_HANDLE HERDR_SESSION HERDR_SOCKET_PATH
TMP="$(mktemp -d)"
export RMV_SESSIONS_DIR="$TMP/no-sessions" RMV_PROJECTS_DIR="$TMP/projects"
FAIL=0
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

start() {
  PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
  BASE="http://127.0.0.1:$PORT"
  RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_EXT_ORIGINS=chrome-extension://sidetest RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 bun run "$SERVER" >> "$TMP/server.log" 2>&1 &
  SPID=$!
  for _ in $(seq 50); do
    if curl -fs -o /dev/null "$BASE/history" && kill -0 "$SPID" 2>/dev/null; then return; fi
    sleep 0.1
  done
  cat "$TMP/server.log" >&2
  kill "$SPID" 2>/dev/null
  exit 1
}

# ---- 画面: タブの列『メイン | 時刻 × | ＋』と、カードの 💬 (playwright の Chromium)。新しい state で起動し直す ----
STATE="$TMP/state2"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
: > "$HLOG"
# 本筋の返事 6 つ (10:00〜10:05)。サイドは返事ごとに分かれる。一番新しい 10:05 は表 1 つと 30 段
python3 - "$STATE" "$P" <<'PY'
import json, sys
st, P = sys.argv[1:3]
for i in range(6):
    name = f"20261129-10{i:02d}00-main{i}"
    json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": f"2026-11-29T10:{i:02d}:00+09:00", "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "依頼 " + name}, open(f"{st}/history/{name}.json", "w"))
    body = ("| 案 | 内容 | 理由 |\n|---|---|---|\n| A | 濃い見出し | 暗い背景で読める |\n| B | 薄い見出し | 明るい背景向け |\n\n" + "".join(f"{k}\\. 段落 {k} の本文。\n\n" for k in range(1, 31))) if i == 5 else f"1\\. 返事 {i} の本文。\n"
    open(f"{st}/history/{name}.md", "w").write(body)
PY
start
uv run --with playwright python - "$BASE" "$STATE" "$HS" "$HLOG" "$P" "${SHOTS:-}" <<'PYEOF'
import fcntl, json, os, re, sys, time, datetime
from playwright.sync_api import sync_playwright
base, state, hs, hlog, P, shots = sys.argv[1:7]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
    if not cond and os.path.exists(hs + ".err"): print("".join(f"  偽 herdr の記録 {time.time():.3f}: {x}" for x in open(hs + ".err").readlines()[-5:]), end="")
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent).join('|')"
CUR = "document.querySelector('#stabs .cur')?.dataset.n"
ON = "document.getElementById('side').classList.contains('on')"
SW = "(() => { const m = document.querySelector('main'), cs = getComputedStyle(m), z = parseFloat(document.documentElement.style.zoom) || 1; return m.getBoundingClientRect().width / z * m.clientWidth / m.offsetWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight) - parseFloat(cs.getPropertyValue('--measure')) + 20; })()"  # 余白 = 重ねた時の #side の幅 (ui/redpen.js の renderSide と同じ計算)
SWAP = "document.documentElement.classList.contains('sswap')"
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"  # Galaxy Z Fold
ROWB = "【サイドで聞く】10:05 の返事の 表 B\n「B | 薄い見出し | 明るい背景向け」\n"
def log(): return open(hlog).read()
def hsedit(f):  # bash の hsedit と同じ: 偽 herdr と同じ鍵を取って $HS を書き換え、書き終えた物と置き換える
    with open(hs + ".lock", "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX); st = json.load(open(hs)); f(st)
        open(hs + ".tmp", "w").write(json.dumps(st)); os.replace(hs + ".tmp", hs)
def waitlog(s, t=8):  # 偽の herdr に s が届くまで待つ (枝の起動待ちはサーバーが 0.5 秒ごとに見る)
    end = time.time() + t
    while time.time() < end:
        if s in log(): return True
        time.sleep(0.2)
    return False
def branches(): return json.load(open(f"{state}/side.json")).get(P, [])
def reply(name, sid, pane, body, prompt):  # 枝の返事の記録 (hook の代わり)
    ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
    open(f"{state}/history/{name}.md", "w").write(body)
def card(pg, anchor): return pg.locator(".pin").filter(has=pg.locator(f'b[title="{anchor}"]'))
def noted(pg, anchor):  # 行メモの赤メモに焦点が入るまで。出ない事もある (スマホの案の行は選んだ印だけ) ので、上限は前の固定の待ちと同じ 300ms
    try: pg.wait_for_function("(a) => document.activeElement?.matches('.pin textarea') && document.activeElement.closest('.pin').querySelector('b')?.title === a", arg=anchor, timeout=300)
    except Exception: pass
def moved(pg, was, ms):  # 返事の字が was から替わり、その返事のサイドの一覧 (GET /side) を読み終えるまで。一覧の端では替わらないので、上限 ms は前の固定の待ちと同じ
    try: pg.wait_for_function("(t) => document.querySelector('#reply').innerText !== t && sideFor === curName()", arg=was, timeout=ms)
    except Exception: pass
def pin(pg, anchor, comment="", mob=False):  # 行に赤ペン → ひとこと
    pg.locator(f'#reply [data-anchor="{anchor}"]').first.click(); noted(pg, anchor)
    if mob: pg.locator(f'#reply [data-anchor="{anchor}"] .addc').click(); noted(pg, anchor)
    if comment: card(pg, anchor).locator("textarea").fill(comment); pg.wait_for_timeout(100)
def ask(pg, anchor):  # カードの 💬 → サイドのタブへ切り替わり、押した行メモが消えるまで
    card(pg, anchor).locator(".ps").click()
    pg.wait_for_function("document.querySelector('#stabs .cur .bubble')", timeout=8000)
    try: pg.wait_for_function("(a) => ![...document.querySelectorAll('.pin b')].some((b) => b.title === a)", arg=anchor, timeout=8000)  # 見回りの GET /side が先に返ると、タブは開いたが行メモがまだ残る一瞬がある
    except Exception: pass  # 残ったままなら、この後の確かめが赤になる
def go(pg, text):  # ◀ で前の返事へ
    pg.evaluate("document.getElementById('prev').click()")
    pg.wait_for_function(f"document.querySelector('#reply')?.innerText.includes('{text}')", timeout=8000); pg.wait_for_timeout(600)
def rects(pg, ids): return pg.evaluate("ids => JSON.stringify(ids.map((id) => { const r = document.getElementById(id).getBoundingClientRect(); return [id, Math.round(r.x), Math.round(r.y), Math.round(r.width), Math.round(r.height)]; }))", ids)
def stable(pg, ids, label):  # メイン ⇄ 💬 を押す前後で、タブの列・帯・札 (・スマホの下の帯) が動かない
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300); r0 = rects(pg, ids)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(400); r1 = rects(pg, ids)
    check(label, r0 == r1 and pg.evaluate("document.body.classList.contains('side-open')") and not pg.locator("#reply").is_visible(), (r0, r1))
with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo")
    pg = ctx.new_page()
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000)
    pg.wait_for_function(ON, timeout=5000)
    try: pg.wait_for_function("document.querySelector('#stabs .add:enabled') && !document.querySelector('#stabs [data-n=\"0\"]')", timeout=5000)  # ＋ は /side の返事が着いてから出る (ON はその前に付く)
    except Exception: pass  # 出なければ下の 360px の行が赤になり、列の字が出る
    delta = 1700 - pg.evaluate(SW)
    def width(w):
        pg.set_viewport_size({"width": int(w + delta), "height": 800}); pg.wait_for_timeout(250)
        return round(pg.evaluate(SW), 1)
    check("余白 360px: サイドチャットを開くボタンが出て、余白に重ねる形", width(360) == 360 and pg.evaluate(ON) and not pg.evaluate(SWAP) and pg.evaluate(TABS) == "＋" and pg.locator("#stabs .add").is_enabled(), (pg.evaluate(SW), pg.evaluate(TABS)))
    if shots: pg.screenshot(path=f"{shots}/w360.png")
    check("余白 359px: タブの列は出て、返事の場所と入れ替える形 (item 257)", width(359) == 359 and pg.evaluate(ON) and pg.evaluate(SWAP) and pg.locator("#stabs").is_visible(), pg.evaluate(SW))
    width(160); pg.locator('#reply [data-anchor="3"]').click(); pg.wait_for_timeout(300)
    check("余白 160px: カードは段の横 (今と同じ)", pg.evaluate("document.querySelectorAll('#margin .pin').length") == 1)
    check("余白が足りない幅でもカードの 💬 を出す", pg.locator("#margin .pin .ps").is_visible())
    if shots: pg.screenshot(path=f"{shots}/w160.png")
    width(159); pg.wait_for_timeout(200)
    check("余白 159px: カードは下の赤ペン欄 (今と同じ)", pg.evaluate("document.querySelectorAll('#pins .pin').length") == 1)
    if shots: pg.screenshot(path=f"{shots}/w159.png")
    # ズームを掛けた後の余白 (レイアウトの幅 offsetWidth) で 360px を見る。1.5 倍で 359/360 の境目を探して確かめる
    pg.evaluate("setPageZoom(1.5)"); pg.wait_for_timeout(250)
    # 外れた時に原因を分ける記録 (CI でたまに {359: False, 360: False}、2026-12-01。原因は resize の未着で、下の for の待ちで直した): #side の class が変わった通知 [時刻, 幅, 小数の幅, offsetWidth, on, html の class] と resize イベント [時刻, 'resize', 幅]
    pg.evaluate("""(() => { const el = document.getElementById('side'), html = document.documentElement; window.__sideLog = [];
      new MutationObserver(() => __sideLog.push([performance.now(), innerWidth, el.getBoundingClientRect().width / (parseFloat(html.style.zoom) || 1), el.offsetWidth, el.classList.contains('on'), html.className])).observe(el, { attributes: true, attributeFilter: ['class'] });
      addEventListener('resize', () => __sideLog.push([performance.now(), 'resize', innerWidth])); })()""")
    seen = {}; rows = {}
    for vw in range(2250, 2450):  # 1.5 倍では余白のレイアウト幅が viewport 1px で約 0.67px ずつ増える
        pg.evaluate("__sideLog.length = 0")
        pg.set_viewport_size({"width": vw, "height": 800}); t0 = pg.evaluate("performance.now()")
        # #side.on は画面の resize の受け手 (ui/redpen.js の renderSide) が付け直す。60ms 決め打ちでは CI で resize が未着のまま読んでいた (2026-12-01 rmv-utg: 360px の行で log が空 / 78.7ms に着)。
        # 試験の受け手は画面の後に足したので、この幅の resize が記録に出た時点で画面の受け手は済んでいる
        pg.wait_for_function("vw => __sideLog.some(e => e[1] === 'resize' && e[2] === vw)", arg=vw, timeout=5000)
        ow = int(pg.evaluate(SW) // 1)  # 判定は w < 360 なので切り捨てで 359 / 360 を見る
        if ow in (359, 360) and ow not in seen:
            seen[ow] = not pg.evaluate(SWAP)
            # 時刻は t0 (viewport を変えた直後) からの ms。t0 より前に届いた通知は負のまま残す
            rows[ow] = {"vw": vw, "ow": ow, "on": seen[ow], **pg.evaluate("""t0 => ({ rectz: document.getElementById('side').getBoundingClientRect().width / (parseFloat(document.documentElement.style.zoom) || 1), dpr: devicePixelRatio,
              log: __sideLog.map(([t, ...r]) => [Math.round((t - t0) * 10) / 10, ...r]) })""", t0)}
        if len(seen) == 2: break
    ok = seen == {359: False, 360: True}
    if not ok and len(seen) == 2: pg.wait_for_timeout(500); rows[360]["on560"] = not pg.evaluate(SWAP)  # 待てば出るか (再計算の遅れ) / 待っても出ないか (丸めの食い違い)
    elif not ok: rows["missing"] = [k for k in (359, 360) if k not in seen]; rows["on560"] = "取っていない"
    check("ズーム 1.5 倍: 余白 359px で入れ替え 360px で重ねる", ok, json.dumps(rows, ensure_ascii=False))
    pg.evaluate("setPageZoom(1)"); pg.wait_for_timeout(250)
    width(560)
    check("サイドチャットが無い時もまとめ送信枠に行メモの枚数が出る", pg.evaluate(TABS) == "＋" and pg.locator("#tray").get_attribute("data-count") == "1", pg.evaluate(TABS))
    pg.locator('#margin .pin button[data-x]').click(); pg.wait_for_timeout(200)
    # herdr が止まっている時は無効の吹き出しを残す
    open(hs + ".down", "w").close(); pg.reload(); pg.wait_for_function(ON, timeout=5000)
    try: pg.wait_for_function("sideData?.herdr === false", timeout=5000)
    except Exception: pass  # 来なければ下の行が赤になり、返事の値と列の字が出る
    got = pg.evaluate(f"[sideData?.herdr, {TABS}]")
    check("herdr が止まっている時はサイドチャットを開くボタンを無効にする", got == [False, "＋"] and pg.locator("#stabs .add").is_disabled(), got)
    if shots: pg.screenshot(path=f"{shots}/herdr-down.png")
    os.remove(hs + ".down"); pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function("document.querySelector('#stabs .add:enabled') && !document.querySelector('#stabs [data-n=\"0\"]')", timeout=5000)
    # 条件 1・7 (広い幅): 表の行に赤ペン → ひとこと → 💬 の 2 手。サイドが無いので起こし、立ち上がったら押し直しなしで行の全文とひとことが届く
    pin(pg, "表 B", "暗い背景だと読めない？")
    if shots: pg.screenshot(path=f"{shots}/ask-wide-0.png")
    ask(pg, "表 B")
    check("💬: サイドのタブが増えて開く。左端は『メイン』、札は返事の時刻", pg.evaluate(TABS) == "メイン|10:05×|＋", pg.evaluate(TABS))
    check("欄の見出しは元の返事の冒頭と時刻", pg.locator("#spanel .sh b").inner_text() and pg.locator("#spanel .sh span").inner_text() == "10:05 の返事", pg.locator("#spanel .sh").inner_text())
    check("欄の見出しにボタンは無い", pg.evaluate("document.querySelectorAll('#spanel .sh button').length") == 0)
    check("サイドを見ている間は余白のカードを隠す", pg.evaluate("getComputedStyle(document.getElementById('margin')).visibility") == "hidden")
    check("💬 (広い幅): 1 行目に返事の時刻と行、2 行目に行の全文、3 行目にひとことが枝に届く", waitlog("send-text wS:p2 " + ROWB + "暗い背景だと読めない？\n"), log()[-400:])
    check("💬: 枝は聞いた返事の行を持つ", [x.get("reply") for x in branches()] == ["20261129-100500-main5.md"], branches())
    try: pg.wait_for_function("(() => { const b = sideData?.branches.find((x) => x.n === sideTab); return !!b && !b.queue?.length; })()", timeout=8000)  # queue が空になってから (queue の中身から描かれて通らない)
    except Exception: pass  # 空にならなければ下の行が赤になる
    check("例 4: 💬: 聞いた文は自分の吹き出しで出る", pg.evaluate("[...document.querySelectorAll('#spanel .q.wait')].some(q => q.textContent.startsWith('【サイドで聞く】10:05'))"), pg.evaluate("[...document.querySelectorAll('#spanel .q')].map(q => q.className + ':' + q.textContent.slice(0, 20))"))
    check("サイドボタンで送れたら行メモは消え、メインの未送信バッジも減る", pg.evaluate("document.querySelectorAll('.pin').length") == 0 and pg.evaluate(TABS).startswith("メイン|"), pg.evaluate(TABS))
    if shots: pg.screenshot(path=f"{shots}/ask-wide-1.png")
    # 例 1: 同じ返事の別の行メモのサイドボタンは、新しいサイドチャット (·2) を開き、1 本目には届かない。⇧⌘Enter でも同じ (·3)。サイドを見ている間に赤ペンを付けるとメインに戻る (今と同じ)
    def pane_n(n): return next((x["pane"] for x in branches() if x["n"] == n), "")
    def shut_n(n):  # サイドチャットタブの × で閉じる
        pg.locator(f"#stabs button[data-n='{n}'] .x").click(); pg.wait_for_function(f"!document.querySelector(\"#stabs button[data-n='{n}']\")", timeout=5000)
    pin(pg, "表 A", "元の会話へ送る"); pin(pg, "5", "段 5 は？")
    check("サイドを見ている間に赤ペン → メインのタブ", pg.evaluate("document.querySelector('#stabs .cur')?.textContent") == "メイン2", pg.evaluate("document.querySelector('#stabs .cur')?.textContent"))
    if shots: pg.screenshot(path=f"{shots}/split-0.png")
    ask(pg, "5")
    got = waitlog(f"send-text {pane_n(2)} 【サイドで聞く】10:05 の返事の 5\n")
    check("例 1: 同じ返事の別の行メモのサイドボタンは新しいサイドチャット (番号 2・『10:05·2』) を開いてそこへ移り、その文は 2 本目にだけ届く", got and len(branches()) == 2 and pg.evaluate(TABS) == "メイン1|10:05×|10:05·2×|＋" and pg.evaluate(CUR) == "2" and "send-text wS:p2 【サイドで聞く】10:05 の返事の 5" not in log(), (branches(), pg.evaluate(TABS), log()[-300:]))
    if shots: pg.screenshot(path=f"{shots}/split-1.png")
    pin(pg, "6", "段 6 は？"); pg.keyboard.press("Shift+Meta+Enter")  # 焦点は行メモの赤メモの中
    try: pg.wait_for_function(f"{TABS}.includes('·3')", timeout=8000)
    except Exception: pass
    got = waitlog(f"send-text {pane_n(3)} 【サイドで聞く】10:05 の返事の 6\n")
    check("例 1: ⇧⌘Enter でも新しいサイドチャット (·3) が開き、その文は 3 本目にだけ届く", got and len(branches()) == 3 and pg.evaluate(TABS) == "メイン1|10:05×|10:05·2×|10:05·3×|＋" and pg.evaluate(CUR) == "3" and log().count("10:05 の返事の 6\n") == 1, (branches(), pg.evaluate(TABS)))
    shut_n(3); shut_n(2)
    # 続けて 2 つ閉じる: 1 つ目が消えて列が変わる間に、2 つ目の × を押し下げている。＋ で 2 本足し、2 本とも閉じて元に戻す
    for k in ("·2", "·3"): pg.locator("#stabs .add").click(); pg.wait_for_function(f"{TABS}.includes('{k}×') && !sideOpening && !sideData.branches.some((b) => b.state === 'starting')", timeout=8000)
    pg.locator("#stabs button[data-n='3'] .x").click()
    r = pg.locator("#stabs button[data-n='2'] .x").bounding_box(); pg.mouse.move(r["x"] + r["width"] / 2, r["y"] + r["height"] / 2); pg.mouse.down()
    try: pg.wait_for_function("!sideData.branches.some((b) => b.n === 3)", timeout=5000)  # 押している間は列に残るので、列でなく読んだ一覧で待つ
    except Exception: pass  # 消えなければ下の行が赤になる
    pg.mouse.up()
    try: pg.wait_for_function(f"{TABS} === 'メイン1|10:05×|＋'", timeout=5000)
    except Exception: pass
    check("× を押している間に隣のサイドチャットタブが消えても、離すと閉じる", pg.evaluate(TABS) == "メイン1|10:05×|＋", pg.evaluate(TABS))
    for n in (3, 2):  # 閉じなかった時も、後の確かめは元の 1 本から始める
        if pg.locator(f"#stabs button[data-n='{n}']").count(): shut_n(n)
    # 条件 5: 💬 の後も本筋へ送れる
    pg.locator("#send").click()
    check("💬 の後も赤ペンを本筋へ送れる (残っている行メモだけ。サイドへ送った 2 枚は入らない)", waitlog("send-text wS:p1 【赤ペン】(10:05 の返事へ)") and "表 A「A | 濃い見出し" in log() and "→ 元の会話へ送る" in log() and "表 B「B | 薄い見出し" not in log() and "→ 段 5 は？" not in log())
    # サイドの欄から送る。送信欄に書きかけがある状態で、サイドの欄に本物のキーで打って ⌘+Enter → 枝にだけ送り、本筋には何も送らない
    RECTS = "JSON.stringify(['chat', 'proj', 'cmedia'].map((id) => { const r = document.getElementById(id).getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }))"
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    rects0 = pg.evaluate(RECTS)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドに切り替えても送信欄・プロジェクト列・右下のギャラリーの位置は同じ", pg.evaluate(RECTS) == rects0, (rects0, pg.evaluate(RECTS)))
    n0 = log().count(" wS:p1 ")  # 本筋の pane への send-text・send-keys の数 (上で赤ペンを送った分を含む)
    pg.locator("#ctext").fill("書きかけ")
    pg.locator("#spanel textarea").click(); pg.keyboard.type("1 herdr の tab って何?"); pg.keyboard.press("Meta+Enter")
    check("サイドの欄から枝の pane に送る", waitlog("pane send-text wS:p2 1 herdr の tab って何?"))
    check("サイドの欄の数字キー・⌘+Enter は本筋に何も送らない", log().count(" wS:p1 ") == n0, log().splitlines()[-5:])
    pg.locator("#csend").click()
    check("サイドを開いたまま、送信欄から本筋へ送れる", waitlog("send-text wS:p1 書きかけ"))
    try: pg.wait_for_function("[...document.querySelectorAll('#spanel .q.wait')].pop()?.textContent === '1 herdr の tab って何?'", timeout=3000)
    except Exception: pass
    check("例 4: 送った文は自分の吹き出しで出る", pg.evaluate("[...document.querySelectorAll('#spanel .q.wait')].pop()?.textContent") == "1 herdr の tab って何?", pg.evaluate("[...document.querySelectorAll('#spanel .q')].map(q => q.className + ':' + q.textContent.slice(0, 20))"))
    B = "b0000000-0000-4000-8000-0000000000aa"
    reply("20261129-110100-side", B, "wS:p2", "tab は同じ作業場所の中の別の画面。", "1 herdr の tab って何?")
    pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('別の画面')", timeout=6000)
    check("枝の返事がサイドの欄に出る", True)
    check("枝の返事は本文 (本筋) に出ない", "別の画面" not in pg.evaluate("document.getElementById('reply').innerText"))
    check("例 2: 返事が来たら送った文の吹き出しは記録の 1 つだけ", pg.evaluate("[...document.querySelectorAll('#spanel .q')].filter(q => q.textContent === '1 herdr の tab って何?').map(q => q.className).join()") == "q")
    # 枝の許可待ちは右の欄の許可待ちの行に出る
    json.dump({"id": "pm9", "tool": "Bash", "detail": "touch x", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "herdr_pane": "wS:p2"}, open(f"{state}/perm/herdr__wS-p2.json", "w"))
    pg.wait_for_function("document.body.innerText.includes('touch x')", timeout=6000)
    check("枝の許可待ちが画面に出る", True)
    os.remove(f"{state}/perm/herdr__wS-p2.json")
    if shots: pg.screenshot(path=f"{shots}/side1.png")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(200)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドのタブを押し直すと同じ枝", "別の画面" in pg.evaluate("document.querySelector('#spanel .sm').innerText"))
    # 条件 8: サイドの返事は本筋と同じ整形 (表・番号の段・ⅰ・『決めること』の札)。余白 360px でも表は .tbl の中で横に送り、欄ははみ出さない
    reply("20261129-110200-side", B, "wS:p2", "| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |\n|---|---|---|---|---|---|---|---|\n| A | 濃い見出し | ■■■■□ | ■■■■■ | ○ | ○ | S | 暗い背景で読める |\n\n1\\. 見出しの地を濃くする。\n\nⅰ 手間は少ない\n\n**決めること**\nⅰ 見出しの色: A / B (推奨)\n", "表で比べて")
    pg.wait_for_function("document.querySelector('#spanel .sm .tbl')", timeout=6000)
    width(360); pg.wait_for_timeout(300)
    fit = pg.evaluate("(() => { const t = document.querySelector('#spanel .tbl'), sp = document.getElementById('spanel'); return [t.scrollWidth > t.clientWidth, sp.scrollWidth <= sp.clientWidth, !!document.querySelector('#spanel .a .blk .num'), [...document.querySelectorAll('#spanel .a .choice')].map((c) => !c.disabled && getComputedStyle(c).pointerEvents !== 'none'), [...document.querySelectorAll('#spanel .a .addc')].map((c) => getComputedStyle(c).display)]; })()")
    check("サイドの返事は本筋と同じ整形 (表・番号の段・札)、余白 360px で表だけ横に送り欄ははみ出さない。札は押せて『＋』で補足を開ける (rmv-pka)", fit[0] and fit[1] and fit[2] and len(fit[3]) == 2 and all(fit[3]) and fit[4] == ["flex"], fit)
    if shots: pg.screenshot(path=f"{shots}/side-format-360.png")
    width(560)
    # Hand off Main (item 258・335): 返事のある枝は欄が空でも押せる。押すと枝を起こした本筋の返事の行へ /send で『頭の行 (+ 欄の文) + 最後の返事の全文』が届き、メインのタブへ移る
    HB, STA0 = "#spanel .sho button", "#spanel .si textarea"
    sends, ssends = [], []  # /send (本筋) と /side/send (サイド) の本文
    pg.on("request", lambda r: sends.append(json.loads(r.post_data)) if r.url.endswith("/send") and not r.url.endswith("/side/send") and r.method == "POST" else None)
    pg.on("request", lambda r: ssends.append(json.loads(r.post_data)["text"]) if r.url.endswith("/side/send") and r.method == "POST" else None)
    def handed(k, t=8):  # /send が k 通になり、メインのタブへ移るまで待つ
        end = time.time() + t
        while len(sends) < k and time.time() < end: pg.wait_for_timeout(100)
        try: pg.wait_for_function(f"{CUR} === '0'", timeout=3000)
        except Exception: return False  # 移らなかった (直す前の版): 例外で止めず FAIL として数える
        return len(sends) == k
    pg.locator(STA0).fill("")
    check("Hand off Main: 返事のある枝は欄・札・引用が空でも押せる", not pg.locator(HB).is_disabled() and pg.locator(HB).text_content() == "Hand off Main")
    s0, l0 = len(ssends), log().count(" wS:p2 ")
    pg.locator(HB).click()
    HEAD = "【サイドから】(10:05 の返事のサイド)\nサイドの最後の返事 ("
    check("Hand off Main: 空で押すと頭の行と最後の返事の全文だけが本筋へ届き、間に空行が無い", handed(1) and sends[0]["text"].startswith(HEAD) and "見出しの色: A / B (推奨)」" in sends[0]["text"] and waitlog("send-text wS:p1 " + HEAD), [x["text"][:80] for x in sends])
    EMPTY = sends[0]["text"] if sends else None  # 空で押した時の本文 (語を打った時もこれと同じになる)
    # 欄に handoff main とだけ打って『送信』・⌘+Enter → ボタンを空で押したのと同じ。語はどこにも入らず、サイドへは送らない
    for i, (w, via) in enumerate([("handoff main", "btn"), ("Hand off Main", "key"), ("handoffmain", "btn"), ("handoff main", "key"), ("Hand off Main", "btn"), ("handoffmain", "key"), ("hand-off main", "btn"), ("ハンドオフ・メイン", "key")]):
        pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
        pg.locator(STA0).click(); pg.keyboard.type(w)
        if via == "btn": pg.locator("#spanel .si > button").click()
        else: pg.keyboard.press("Meta+Enter")
        ok = handed(i + 2)
        pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
        check(f"欄に『{w}』と打って{'『送信』' if via == 'btn' else ' ⌘+Enter'}: 本筋へ空で押したのと同じ本文が届き、サイドへは送らず、欄は空", ok and sends[-1]["text"] == EMPTY and len(ssends) == s0 and log().count(" wS:p2 ") == l0 and pg.locator(STA0).input_value() == "", ([x["text"][:60] for x in sends[1:]], ssends[s0:], pg.locator(STA0).input_value()))
    # 語の後ろに文が続く形はサイドへ送り、本筋へは送らない
    k0 = len(sends)
    pg.locator(STA0).fill("handoff main について教えて"); pg.locator("#spanel .si > button").click()
    check("欄に『handoff main について教えて』: サイドへ届き、本筋へは送らない", waitlog("pane send-text wS:p2 handoff main について教えて") and ssends[s0:] == ["handoff main について教えて"] and len(sends) == k0 and pg.evaluate(CUR) == "1", (ssends[s0:], len(sends) - k0))
    pg.wait_for_timeout(800)
    pg.locator(STA0).fill("Aでメインに戻して")
    pg.locator(HB).click()
    check("Hand off Main: 本筋の pane に頭の行・欄の文・最後の返事の全文の引用が届く", waitlog("send-text wS:p1 【サイドから】(10:05 の返事のサイド)\nAでメインに戻して\nサイドの最後の返事 (") and "「| 案 | 内容 |" in log() and "見出しの色: A / B (推奨)」" in log(), log()[-400:])
    check("Hand off Main: /send の送り先は枝の reply の行・focus は false", handed(k0 + 1) and {(x.get("name"), x.get("focus")) for x in sends} == {("20261129-100500-main5.md", False)}, sends)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("Hand off Main: 送れたらメインのタブへ移り、サイドは残り、欄は空", pg.evaluate(TABS).count("×") == 1 and pg.locator("#spanel textarea").input_value() == "", pg.evaluate(TABS))
    # 条件 10・4: 次の返事 (10:04) のカードをひとこと空で 💬 → 新しいサイド。送らず、サイドの欄に引用が入り、そこで送ると届く
    go(pg, "返事 4")
    k0 = log().count("【サイドで聞く】10:04")
    def p4(): return next(x["pane"] for x in branches() if x["reply"].startswith("20261129-100400"))  # 10:04 のサイドチャット (この節では 1 本だけにしておく)
    def reask4():  # 同じ行のサイドボタンは新しいサイドチャットを開くので、今の 10:04 のサイドチャットを閉じてから押し直す (行メモは引用行に移って消えたので、同じ行に置き直す)
        shut_n(next(x["n"] for x in branches() if x["reply"].startswith("20261129-100400")))
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        pin(pg, "1"); ask(pg, "1"); pg.wait_for_timeout(800)
    pin(pg, "1"); ask(pg, "1")
    check("次の返事の 💬 は新しいサイド。札はその返事の時刻で、時刻の順に並ぶ", re.fullmatch(r"メイン\|10:04×\|10:05×\|＋", pg.evaluate(TABS)) is not None and len(branches()) == 2, pg.evaluate(TABS))
    pg.wait_for_timeout(1200)
    sv = pg.locator("#spanel textarea").input_value()
    check("行メモに何も書かずにサイドボタンを押すと、引用行に移って行メモは消える", pg.evaluate("document.querySelectorAll('.pin').length") == 0, pg.evaluate(TABS))
    check("ひとことが空の 💬 は送らない", log().count("【サイドで聞く】10:04") == k0)
    chip = pg.evaluate("(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText; })()")
    check("ひとことが空の 💬 は欄を空にして焦点を置き、欄の上に引用の札を出す", sv == "" and chip.startswith("10:04 の返事の 1 「") and pg.evaluate("document.activeElement === document.querySelector('#spanel textarea')"), (sv, chip))
    if shots: pg.screenshot(path=f"{shots}/quote.png")
    pg.keyboard.type("ここ詳しく"); pg.locator("#spanel .si > button").click()
    check("札を付けたまま送ると、頭に引用 2 行が付いて届く", waitlog(f"send-text {p4()} 【サイドで聞く】10:04 の返事の 1\n「") and "」\nここ詳しく" in log())
    pg.wait_for_timeout(800)
    check("送ったら札は消える", pg.evaluate("document.querySelector('#spanel .sq').hidden"))
    # 返事がまだ無い枝 (10:04): 欄・札・引用が全部空なら Hand off Main は押せない。欄に handoff main と打って送っても、どこにも送らず欄の字を残して理由を出す
    check("Hand off Main: 返事の無い枝で欄・札・引用が全部空なら押せない", pg.locator(HB).is_disabled())
    k0, s0, l1, l3 = len(sends), len(ssends), log().count(" wS:p1 "), log().count(f" {p4()} ")
    pg.locator(STA0).fill("handoff main"); pg.locator("#spanel .si > button").click(); pg.wait_for_timeout(800)
    check("返事の無い枝で欄に handoff main: どこにも送らず、欄の字を残して理由を出す", len(sends) == k0 and len(ssends) == s0 and log().count(" wS:p1 ") == l1 and log().count(f" {p4()} ") == l3 and pg.locator(STA0).input_value() == "handoff main" and "返事がまだ無い" in pg.locator("#spanel .sw").text_content(), (len(sends) - k0, ssends[s0:], pg.locator(STA0).input_value(), pg.locator("#spanel .sw").text_content()))
    pg.locator(STA0).fill("")
    reask4()
    pg.locator("#spanel .sq button").click()
    pg.keyboard.type("札なし"); pg.locator("#spanel .si > button").click()
    check("× で札を外して送ると、引用は付かない", waitlog(f"send-text {p4()} 札なし"))  # 引用が付けば文の頭は【サイドで聞く】になる
    # rmv-60u 案 B: 字が空でも札があれば引用 2 行だけを送る。字も札も無ければ送らない
    sides = []
    pg.on("request", lambda r: sides.append(json.loads(r.post_data)["text"]) if r.url.endswith("/side/send") and r.method == "POST" else None)
    pg.wait_for_timeout(800); k0 = log().count(f"send-text {p4()}")
    pg.locator("#spanel textarea").fill(""); pg.locator("#spanel .si > button").click(); pg.wait_for_timeout(800)
    check("字も札も無い時は送らない", sides == [] and log().count(f"send-text {p4()}") == k0, (sides, k0))
    reask4(); P4 = p4(); k0 = log().count(f"send-text {P4}")
    pg.locator("#spanel .si > button").click()
    t0 = time.time()
    while log().count(f"send-text {P4}") == k0 and time.time() - t0 < 8: time.sleep(0.2)
    pg.wait_for_timeout(800)  # 2 回目が来ないのも見る。打った文の次の行は偽 herdr の次の呼び出し (引用の後に何も続かない)
    check("字が空・札ありで送ると、引用 2 行だけが 1 回届く", len(sides) == 1 and re.fullmatch(r"【サイドで聞く】10:04 の返事の 1\n「[^\n]+」", sides[0]) is not None and log().count(f"send-text {P4}") == k0 + 1 and re.search(f"send-text {P4} " + re.escape(sides[0]) + r"\n([a-z]+ |$)", log()) is not None, (sides, log().count(f"send-text {P4}") - k0))
    # rmv-2kz 案 A: 札と欄の書きかけは同じタブの読み直しで戻る (💬 のタブを押すと出る)。送った後に読み直すと札は戻らない
    def reload4():  # 読み直すと一番新しい返事・メインのタブに戻るので、10:04 の返事へ移って 10:04 の枝のタブを押す
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_timeout(1500)
        if "返事 4" not in pg.evaluate("document.querySelector('#reply').innerText"): go(pg, "返事 4")
        n4 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100400"))
        pg.locator(f"#stabs button[data-n='{n4}']").click(); pg.wait_for_timeout(800)
        return pg.evaluate("[(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText; })(), document.querySelector('#spanel textarea').value]")
    reask4(); pg.keyboard.type("読み直す前の書きかけ")
    got = reload4()
    check("読み直した後に 💬 のタブを押すと、札と欄の書きかけが戻る", got[0].startswith("10:04 の返事の 1 「") and got[1] == "読み直す前の書きかけ", got)
    pg.locator("#spanel .si > button").click()
    check("戻った札と書きかけで送ると、引用 2 行と字が届く", waitlog("」\n読み直す前の書きかけ"))
    pg.wait_for_timeout(800)
    got = reload4()
    check("送った後に読み直すと、札も書きかけも戻らない", got == ["", ""], got)
    # ＋ で 10:03・10:02・10:01 のサイド → 5 本
    for i in (3, 2, 1):
        go(pg, f"返事 {i}"); pg.locator("#stabs .add").click()
        pg.wait_for_timeout(500)
    check("＋: 表示中の返事のサイドを開く (5 本)", len(branches()) == 5, branches())
    FULL = "サイドが上限の15本で新しく開けなかった。下の×で1つ止めると開ける。"
    def note(want=None):  # 注意書き (文・一覧の数・『閉じる』の数)。出ていなければ None。want = 出る (True)・消える (False) のを 6 秒まで待つ
        for _ in range(60):
            if want is None or pg.evaluate("!document.getElementById('snote').hidden") == want: break
            pg.wait_for_timeout(100)
        return pg.evaluate("(() => { const n = document.getElementById('snote'); return n.hidden ? null : [n.querySelector('.why').textContent, n.querySelectorAll('button[data-p]').length, n.querySelectorAll('button[data-off]').length]; })()")
    plus = lambda: pg.locator("#stabs .add").click()
    def opened(t):  # t の返事のサイドへ切り替わったか (来なければ例外で止めず FAIL として数える)
        try: pg.wait_for_function(f"document.querySelector('#stabs .cur')?.textContent.startsWith('{t}')", timeout=6000)
        except Exception: return False
        return True
    def more(t):  # ＋ でもう 1 本。t = 開いたサイドチャットタブの頭の字
        k = len(branches()); plus(); ok = opened(t)
        for _ in range(30):
            if len(branches()) > k: break
            pg.wait_for_timeout(100)
        return ok and len(branches()) == k + 1
    # 例 3: その返事のサイドチャットがある時の ＋ は、そこへ移らず、空の新しいサイドチャットを開く
    l0 = log().count("send-text")
    if shots: pg.screenshot(path=f"{shots}/plus-0.png")
    ok = more("10:01·2"); nb = max(branches(), key=lambda x: x["made"])
    check("例 3: その返事のサイドチャットがある時の ＋ は、移らずに空の新しいサイドチャット (·2) を開いてそこへ移る", ok and len(branches()) == 6 and nb["reply"] == "20261129-100100-main1.md" and nb.get("nth") == 2 and not nb.get("queue") and log().count("send-text") == l0, (pg.evaluate(TABS), nb, log().count("send-text") - l0))
    if shots: pg.screenshot(path=f"{shots}/plus-1.png")
    # 例 2: 同じ返事から 3 本・別の返事から 1 本 → 時刻 → 何本目の順に『10:01 | 10:01·2 | 10:01·3 | 10:02』。2 本目を閉じても 3 本目は ·3 のまま、開き直すと後ろに ·4
    pg.set_viewport_size({"width": 2600, "height": 800}); pg.wait_for_timeout(400)  # 札が 7 つあり、1700 では選んでいない札が時刻だけになる。例 2 の字で並ぶ幅で見る
    ok = more("10:01·3"); t1 = pg.evaluate(TABS)
    if shots: pg.screenshot(path=f"{shots}/nth-1.png")
    shut_n(nb["n"]); t2 = pg.evaluate(TABS); ok = more("10:01·4") and ok; t3 = pg.evaluate(TABS)
    pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(400)
    check("例 2: 同じ返事から 3 本・別の返事から 1 本開くと『10:01 | 10:01·2 | 10:01·3 | 10:02』と並ぶ。2 本目を閉じても 3 本目は ·3 のまま、開き直すと ·4 が後ろに付く", ok and "|10:01×|10:01·2×|10:01·3×|10:02×|" in t1 and "|10:01×|10:01·3×|10:02×|" in t2 and "|10:01×|10:01·3×|10:01·4×|10:02×|" in t3, (t1, t2, t3))
    # 15 本まで ＋ で開ける (同じ 10:01 の返事から ·5〜·12)
    for k in range(5, 13): ok = more(f"10:01·{k}") and ok
    check("上限: 15 本までは ＋ で開け、注意書きは出ない", ok and len(branches()) == 15 and note() is None, (len(branches()), note(), pg.evaluate(TABS)))
    # 上限 15 本。止まった枝は数えない: 15 本のうち 14 本を止まった枝に書き換えて、枝の無い返事を開く (後で元に戻す)
    def to(i): pg.evaluate(f"showIdx(list.findIndex((e) => e.name === '20261129-10{i:02d}00-main{i}.md'))"); pg.wait_for_function(f"document.querySelector('#reply')?.innerText.includes('返事 {i}')", timeout=8000); pg.wait_for_function("sideFor === curName()", timeout=8000); pg.wait_for_timeout(600)
    def put(text, gone):  # side.json を書き換えて 10:00 の返事へ。前の読み直しの途中の server が古い中身を書き戻すことがあるので、止まった枝の数が 2.5 秒おいて 2 回続けて画面に出るまで書き直す (15 本では読み直し 1 回が長い)
        for _ in range(8):
            open(f"{state}/side.json", "w").write(text); to(1); to(0)
            if pg.evaluate(TABS).count("止まった") != gone: continue
            pg.wait_for_timeout(2500); to(1); to(0)
            if pg.evaluate(TABS).count("止まった") == gone: return
    pg.locator("#stabs button[data-n='0']").click()
    full = open(f"{state}/side.json").read(); st = json.loads(full)
    for x in st[P][1:]: x.update(state="gone", why="Claude が終わった")
    put(json.dumps(st), 14); n0 = note(); plus(); ok = opened("10:00")
    check("上限 例 1: 止まった枝 14 本・動いている枝 1 本なら、注意書きは出ず、＋ で枝が開く。止まった枝のタブは残る", ok and n0 is None and note() is None and len(branches()) == 16 and pg.evaluate(TABS).count("止まった") == 14, (n0, note(), pg.evaluate(TABS)))
    pg.locator("#stabs .cur .x").click(); pg.wait_for_function(f"!{TABS}.includes('10:00')", timeout=5000)
    put(full, 0); pin(pg, "1", "16 本目")
    free = "(() => { const r = document.querySelector('#margin .pin').getBoundingClientRect(); return [0.1, 0.5, 0.9].every((y) => document.elementFromPoint(r.left + r.width / 2, r.top + r.height * y)?.closest('.pin')); })()"  # カードの上・中・下が何にも隠れていない
    check("上限 例 2: 動いている枝が 15 本でも、返事を開いただけでは注意書きを出さず、上の行のカードが読める。＋ は押せる", note() is None and pg.evaluate(free) and not pg.locator("#stabs .add").is_disabled(), (note(), pg.evaluate(free)))
    plus(); n1 = note(True); plus(); n2 = note(False); plus(); n3 = note(True); pg.locator("#snote button[data-off]").click(); n4 = note(False)
    check("上限 例 3: ＋ を押すと開かずに注意書きと 15 本の一覧 (× 付き)。もう一度 ＋ か『閉じる』で消える", n1 == n3 == [FULL, 15, 1] and n2 is n4 is None and len(branches()) == 15, (n1, n2, n3, n4))
    talk = lambda: card(pg, "1").locator(".ps").click()
    talk(); n1 = note(True); left = card(pg, "1").count()
    if shots: pg.screenshot(path=f"{shots}/side15.png")
    pg.locator("#snote button[data-off]").click(); n2 = note(False); talk(); n3 = note(True); to(1); n4 = note(); to(0); n5 = note()
    check("例 6・上限 例 5: 15 本動いている時の 16 本目のサイドボタンは開かず、例 6 の字の注意書きと一覧が出て、行メモは残る。『閉じる』か別の返事へ移ると消える", n1 == n3 == [FULL, 15, 1] and n2 is n4 is n5 is None and left == 1 and len(branches()) == 15 and "16 本目" not in log(), (n1, n2, n3, n4, n5, left))
    # 下の方の行の 💬 を断られた時 (30 段の返事の 25 段目): 注意書きが画面の外に出る幅では、断られた時の 1 回だけ本文を先頭へ戻して見せる
    TOP, body0 = "document.querySelector('main').scrollTop", open(f"{state}/history/20261129-100000-main0.md").read()
    open(f"{state}/history/20261129-100000-main0.md", "w").write(body0 + "\n" + "".join(f"{k}\\. 下の段落 {k} の本文。\n\n" for k in range(2, 31)))
    def low(w, mob=False):  # (注意書きの文と一覧の × 15 個が画面の中に見えるか, 押す前の本文の位置, 断られた後の位置, ひとこと, 画面)
        q = b.new_context(viewport={"width": w, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo", **({"user_agent": UA, "is_mobile": True, "has_touch": True} if mob else {})).new_page()
        q.goto(base); q.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000); q.evaluate("showIdx(list.findIndex((e) => e.name === '20261129-100000-main0.md'))")
        q.wait_for_function("document.querySelector('#reply')?.innerText.includes('下の段落 30') && sideFor === curName()", timeout=8000); q.wait_for_timeout(600)
        pin(q, "25", "下の行"); talk = card(q, "25").locator(".ps"); talk.scroll_into_view_if_needed(); q.wait_for_timeout(300); y0 = q.evaluate(TOP); talk.click()
        q.wait_for_function("!document.getElementById('snote').hidden", timeout=6000); q.wait_for_timeout(500)
        if shots: q.screenshot(path=f"{shots}/note15-{w}.png")
        y1 = q.evaluate(TOP)  # 一覧の中を送る前の本文の位置
        # 文と一覧の枠が画面の中で隠れておらず、一覧の中を送ると × 15 個のどれにも届く
        seen = q.evaluate("(() => { const vis = (e) => { const r = e.getClientRects()[0]; return !!r && r.top >= 0 && r.bottom <= innerHeight && [r.top + 1, (r.top + r.bottom) / 2, r.bottom - 1].every((y) => e.contains(document.elementFromPoint(r.left + r.width / 2, y))); }; const ls = document.querySelector('#snote .ls'); return [vis(document.querySelector('#snote .why')), vis(ls), ...[...ls.querySelectorAll('button[data-p]')].map((x) => { x.scrollIntoView({ block: 'nearest' }); return vis(x); })]; })()")
        return seen == [True] * 17, y0, y1, card(q, "25").locator("textarea").input_value(), q
    def lows():  # 1 幅ずつ開いて閉じる (15 本では GET /side 1 回が重く、注意書きを出した画面を 5 つ並べると 2 秒おきの読み直しが偽の herdr で詰まる)
        got = {}
        for w in (1512, 1440, 1366, 820, 390):
            x = low(w, w == 390); x[4].evaluate("document.querySelector('main').scrollTop = 500"); x[4].wait_for_timeout(5000)
            got[w] = (*x[:4], x[4].evaluate(TOP), x[4].evaluate("!document.getElementById('snote').hidden")); x[4].context.close()
        check("上限: 下の行の 💬 を断られると、幅 1512・1440・1366・820・390 でも注意書きと一覧の枠が画面の中に見え、一覧の中を送ると × 15 個に届く。ひとことは残る", all(x[0] and x[1] > 400 and x[3] == "下の行" for x in got.values()), {w: x[:4] for w, x in got.items()})
        check("上限: その後に自分で下へ送ると、5 秒待っても先頭へ戻されない", all(x[4] == 500 and x[5] for x in got.values()), {w: x[4:] for w, x in got.items()})
        wide = low(1700); check("上限: 注意書きが見えている幅 1700 では、本文の位置が動かない", wide[0] and wide[1] == wide[2] > 400, wide[:4])
        wide[4].context.close()
    try: lows()
    except Exception as e: check("上限: 下の行の 💬", False, str(e)[:300])
    open(f"{state}/history/20261129-100000-main0.md", "w").write(body0)
    width(360); pg.locator("#stabs .sl button").first.click(); pg.wait_for_timeout(400)
    t = pg.evaluate(TABS).split("|")
    check("余白 360px で 15 本: 選んでいない札は時刻だけ (同じ返事の 2 本目からは『10:01·3』)、メインと ＋ は両端", t[0].startswith("メイン") and t[-1] == "＋" and t[1] == "10:01×" and t[2:-1] == [f"10:01·{k}×" for k in range(3, 13)] + ["10:02×", "10:03×", "10:04×", "10:05×"], t)
    check("余白 360px で 15 本: ＋ は列の中に見える", pg.evaluate("(() => { const s = document.getElementById('stabs').getBoundingClientRect(), a = document.querySelector('#stabs .add').getBoundingClientRect(); return a.right <= s.right + 1 && a.left >= s.left; })()"))
    if shots: pg.screenshot(path=f"{shots}/side15-360.png")
    width(560)
    # × で 10:03 の枝を止める (確かめなし)
    n3, t3 = next((x["n"], x["tab"]) for x in branches() if x["reply"] == "20261129-100300-main3.md")
    pg.locator(f"#stabs button[data-n='{n3}'] .x").click()
    pg.wait_for_function(f"!{TABS}.includes('10:03')", timeout=5000)
    check("× : 確かめずにその枝だけ止まる (tab を閉じる)", f"tab close {t3}" in log() and len(branches()) == 14, pg.evaluate(TABS))
    check("× の後は ＋ がまた使える", not pg.evaluate("document.querySelector('#stabs .add').disabled"))
    pg.locator("#stabs button[data-n='0']").click(); plus(); pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('10:00')", timeout=6000)  # 10:00 を足して 15 本に戻し、枝の無い 10:03 で
    to(3); plus(); n1 = note(True); n0 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100000")); pg.locator(f"#snote button[data-n='{n0}']").click()
    n2 = note(False); left = len(branches()); plus(); ok = opened("10:03")
    check("上限 例 4: 一覧の × で 1 本止めると注意書きが消え、＋ で枝が開く", ok and n1 == [FULL, 15, 1] and n2 is note() is None and left == 14 and len(branches()) == 15, (n1, n2, note(), left))
    pg.locator("#stabs button[data-n='0']").click(); to(0); plus(); n1 = note(True); n0 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100300"))
    pg.request.post(f"{base}/side/close", data={"parent": P, "n": n0, "made": next(b["made"] for b in branches() if b["n"] == n0)}, headers={"origin": base}); n2 = note(False)  # 画面の外 (別の端末) から 10:03 の枝を閉じる
    check("上限: メインを見ている間に別の端末で 1 本閉じると、＋ を押さなくても注意書きが消える", n1 == [FULL, 15, 1] and n2 is None and pg.evaluate(CUR) == "0" and len(branches()) == 14, (n1, n2, pg.evaluate(CUR), len(branches())))
    # 起動し直した後: 時刻の順に戻り、メインが開いている
    pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:01')", timeout=5000)
    check("読み込み直すとタブが時刻の順に戻り、メインが開いている", re.fullmatch(r"メイン\d*\|10:01×(\|10:01·\d+×){10}\|10:02×\|10:04×\|10:05×\|＋", pg.evaluate(TABS)) is not None and pg.evaluate(CUR) == "0", pg.evaluate(TABS))
    # 勝手に止まった枝 (Claude が終わった): サイドを開いている間の読み直しで『止まった』と出て、× は何も送らず、rmv が作った tab を閉じる
    n1, p1, t1 = next((x["n"], x["pane"], x["tab"]) for x in branches() if x["reply"] == "20261129-100100-main1.md")
    pg.locator(f"#stabs button[data-n='{n1}']").click(); pg.wait_for_timeout(300)
    hsedit(lambda st: st["panes"][p1].update(agent=None))
    pg.wait_for_function("document.getElementById('spanel').innerText.includes('止まった')", timeout=6000)
    check("勝手に止まった枝は『止まった』と出る", True)
    a0 = len(log().splitlines())
    pg.locator(f"#stabs button[data-n='{n1}'] .x").click(); pg.wait_for_function(f"!document.querySelector(\"#stabs button[data-n='{n1}']\")", timeout=5000)
    acts = log().splitlines()[a0:]
    check("止まった枝の × は何も送らず、rmv が作った tab を閉じる", not [l for l in acts if "send-text" in l or "send-keys" in l] and f"tab close {t1}" in acts and len(branches()) == 13, acts)
    for x in [x for x in branches() if x["reply"] == "20261129-100100-main1.md"]: pg.request.post(f"{base}/side/close", data={"parent": P, "n": x["n"], "made": x["made"]}, headers={"origin": base})  # 10:01 の ·3〜·12 を閉じて、この後の節を 10:02・10:04・10:05 の 3 本で始める
    # 条件 6: 広い ⇄ 狭いで、選んでいたサイドと下書き・本筋のピンが残る。狭い幅ではタブの列が帯の下に出て返事と入れ替わる
    pg.reload(); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000)
    pin(pg, "7")
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    pg.locator("#spanel textarea").fill("幅を変えても残る下書き")
    keep = lambda: (pg.evaluate(CUR), pg.locator("#spanel textarea").input_value(), pg.evaluate(TABS).split("|")[0])
    k1 = keep()
    if shots: pg.screenshot(path=f"{shots}/keep-wide-0.png")
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)
    k2 = keep()
    check("狭い幅 (640): タブの列が出て、サイドが返事と入れ替わる", pg.evaluate(ON) and pg.locator("#stabs").is_visible() and pg.locator("#spanel").is_visible() and not pg.locator("#reply").is_visible())
    if shots: pg.screenshot(path=f"{shots}/keep-narrow.png")
    pg.locator("#spanel textarea").scroll_into_view_if_needed(); pg.mouse.move(320, 400); pg.mouse.wheel(0, -60); pg.wait_for_timeout(400)  # サイドの欄が画面の下の方にある時 (前は赤ペンの欄が下半分を隠した)
    ov = pg.evaluate("() => { const t = document.querySelector('#tray').getBoundingClientRect(), s = document.querySelector('#spanel textarea').getBoundingClientRect(); return [t.top < s.bottom && s.top < t.bottom, getComputedStyle(document.querySelector('#tray')).position, Math.round(t.top), Math.round(s.bottom)]; }")
    check("狭い幅: サイドを見ている間、赤ペンの欄は下に貼り付かず、サイドの欄と重ならない", ov[:2] == [False, "static"], ov)
    width(560); k3 = keep()
    check("広い → 狭い → 広いで、選んでいたサイド・欄の字・メインの札の数が同じ", k1 == k2 == k3 and k1[0] == "1" and k1[2] == "メイン1", (k1, k2, k3))
    if shots: pg.screenshot(path=f"{shots}/keep-wide-1.png")
    # 狭い幅 (PC 640): 位置が動かない・💬 が届く
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)
    stable(pg, ["stabs", "bar", "chips"], "狭い幅: メイン ⇄ 💬 でタブの列・帯・札が動かない")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    check("狭い幅: メインに戻ると赤ペンの欄はまた下に貼り付く", pg.evaluate("getComputedStyle(document.querySelector('#tray')).position") == "sticky" and pg.locator("#tray").is_visible())
    pin(pg, "表 B", "狭い幅から"); ask(pg, "表 B"); nb = max(branches(), key=lambda x: x["made"])
    check("💬 (狭い幅 640): 行の全文とひとことが届く (同じ返事の 2 本目のサイドチャット)", waitlog(f"send-text {nb['pane']} " + ROWB + "狭い幅から\n"), log()[-300:])
    if shots: pg.screenshot(path=f"{shots}/ask-narrow.png")
    shut_n(nb["n"])
    # ---- サイドの返事への赤ペン (rmv-pka): 行・『決めること』の札を押すと欄の上に青い札。『送信』でその枝、『Hand off Main』で本筋へ。P1〜P13 は計画 (item 269) の試験の番号 ----
    pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(500)
    STA, SB, SPIN = "#spanel .si textarea", "#spanel .si > button", "#spanel .sp .spin"
    chips = lambda: pg.evaluate("[...document.querySelectorAll('#spanel .sp .spin')].map((n) => [n.querySelector('b').title, n.querySelector('.pk').textContent, n.querySelector('textarea').value])")
    SON = "[...document.querySelectorAll('#spanel .a .choice.on')].map((c) => c.dataset.c).join()"
    PINNED = "[...document.querySelectorAll('#spanel .a .pinned')].map((r) => r.dataset.anchor).join()"
    ACT = "(() => { const a = document.activeElement; return a?.closest('.spin') ? 'spin' : a?.matches('#spanel .si textarea') ? 'sta' : a?.tagName ?? ''; })()"
    def tab(n): pg.locator(f"#stabs button[data-n='{n}']").click(); pg.wait_for_timeout(400)
    TA = pg.locator("#spanel .sm > .a", has=pg.locator(".tbl"))  # 表・番号の段・『決めること』のある枝の返事 (上の条件 8 で足した物)
    def row(a, ans=None): return (ans or TA).locator(f'[data-anchor="{a}"]').first
    CH = lambda c: TA.locator(f'.choice[data-c="{c}"]')
    def unpin_all():  # 札の × を全部押す (次の段を札なしで始める)
        while pg.locator(SPIN).count(): pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(150)
    def sent_p(pane): return log().count(f" {pane} ")  # その pane への send-text・send-keys の数
    def blk(label, f):  # 1 つの段が例外で止まっても次の段を回す (直す前の版で FAIL を数えるため)
        try: f()
        except Exception as e: check(label, False, repr(e)[:1200])
    def reply_at(name, sid, pane, body, prompt, ts):  # 時刻を決めて枝の返事を記録する (同じ秒の返事 2 つ)
        json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
        open(f"{state}/history/{name}.md", "w").write(body)
    tab(1); pg.wait_for_function("document.querySelector('#spanel .sm .tbl')", timeout=6000)
    class _At:  # 表の返事の札の時刻 (同じ分の返事が増えると秒まで出る。札の字は押した時の時刻)
        def __format__(self, spec): return TA.get_attribute("data-at")
    AT = _At()
    class _Lb:
        def __format__(self, spec): return f"{AT} の返事の 決めること-ⅰ「ⅰ 見出しの色: A / B (推奨)」"
    LB = _Lb()
    if shots: pg.screenshot(path=f"{shots}/pin-wide-0.png")
    def p1():  # P1: 行を押す → 札 → ひとこと → 送信。枝の pane にだけ届き、本筋の pane と本筋の下書きの数は変わらない
        m0, a0, s0 = pg.evaluate(TABS).split("|")[0], sent_p("wS:p1"), log().count("send-text wS:p2 ")
        row("表 A").click(); pg.wait_for_timeout(300)
        check("P1 サイドの行を押すと欄の上に青い札 (頭に返事の時刻と行)、焦点は札のひとこと欄", chips() == [[f"{AT} の返事の 表 A", "", ""]] and pg.evaluate(ACT) == "spin" and pg.evaluate(PINNED) == "表 A", (chips(), pg.evaluate(ACT), pg.evaluate(PINNED)))
        check("P1 タブにその枝の青い札の数", pg.locator("#stabs button[data-n='1'] small.bn").text_content() == "1")
        pg.keyboard.type("暗くて読めない")
        if shots: pg.screenshot(path=f"{shots}/pin-wide-1.png")
        pg.locator(SB).click()
        check("P1 送信: 札の行『時刻 の返事の 表 A「行」→ ひとこと』がその枝の pane に届く", waitlog(f"send-text wS:p2 {AT} の返事の 表 A「") and "」→ 暗くて読めない" in log(), log()[-300:])
        pg.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000)
        check("P1 本筋の pane には何も届かず、本筋の下書きの数も同じ。送れた札は消える", sent_p("wS:p1") == a0 and pg.evaluate(TABS).split("|")[0] == m0 and log().count("send-text wS:p2 ") == s0 + 1 and pg.evaluate(PINNED) == "", (sent_p("wS:p1") - a0, pg.evaluate(TABS), log().count("send-text wS:p2 ") - s0))
    blk("P1", p1)
    def p2():  # P2: 欄が空でも札だけで送れる
        n0 = len(sides)
        row("1").click(); pg.wait_for_timeout(300); pg.locator(SB).click()
        check("P2 欄が空でも札だけで送れる", waitlog(f"send-text wS:p2 {AT} の返事の 1「"), log()[-200:])
        pg.wait_for_timeout(500)
        check("P2 /side/send は 1 回で、文は札の行 1 行だけ", len(sides) == n0 + 1 and re.fullmatch(rf"{re.escape(f'{AT}')} の返事の 1「見出しの地を濃くする。[^\n]*」", sides[-1]) is not None, sides[n0:])
    blk("P2", p2)
    def p3():  # P3: 押し直し・× ・画像・同じ秒の返事
        row("表 A").click(); pg.wait_for_timeout(200); row("表 A").click(); pg.wait_for_timeout(200)
        check("P3 ひとことの無い札の行をもう一度押すと札が外れる", chips() == [] and pg.evaluate(PINNED) == "", chips())
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("残す"); pg.locator(STA).click(); row("表 A").click(); pg.wait_for_timeout(200)
        check("P3 ひとことのある札の行をもう一度押すと、外さず札の欄に焦点", chips() == [[f"{AT} の返事の 表 A", "", "残す"]] and pg.evaluate(ACT) == "spin", (chips(), pg.evaluate(ACT)))
        pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(200)
        check("P3 札の × は字があっても外し、焦点はサイドの欄へ", chips() == [] and pg.evaluate(ACT) == "sta", (chips(), pg.evaluate(ACT)))
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000); tab(1)
        check("P3 外した札は読み直しても戻らない", chips() == [] and pg.locator("#stabs button[data-n='1'] small.bn").count() == 0, chips())
        img = f"{state}/pic.png"; open(img, "wb").write(__import__("base64").b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        reply_at("20261129-110300-side", B, "wS:p2", f"絵を貼る\n{img}\n", "絵は？", ts)
        reply_at("20261129-110301-side", B, "wS:p2", "1\\. 同じ秒の返事の段\n", "同じ秒 1", ts)
        reply_at("20261129-110302-side", B, "wS:p2", "1\\. 同じ秒の返事の段\n", "同じ秒 2", ts)
        pg.wait_for_function("document.querySelectorAll('#spanel .sm > .a').length >= 5 && document.querySelector('#spanel .sm .media img')", timeout=6000)
        pg.locator("#spanel .sm .media img").first.dispatch_event("click"); pg.wait_for_timeout(300)
        check("P3 サイドの返事の画像を押しても札はできない", chips() == [], chips())
        A2, A3 = pg.locator("#spanel .sm > .a").nth(-2), pg.locator("#spanel .sm > .a").nth(-1)
        row("1", A2).click(); pg.wait_for_timeout(200); row("1", A3).click(); pg.wait_for_timeout(200)
        at2 = A2.get_attribute("data-at")
        check("P3 同じ秒の返事 2 つの同じ番号の行は別の札 (時刻は秒まで)", len(chips()) == 2 and chips()[0][0] == chips()[1][0] == f"{at2} の返事の 1" and at2.count(":") == 2 and pg.evaluate("document.querySelectorAll('#spanel .a .pinned').length") == 2, (chips(), at2))
        unpin_all()
    blk("P3", p3)
    def p10_13():  # P10〜P13: 『決めること』の札 (d495770 の札の試験を青い札の形に替えた物)
        pg.locator(STA).fill("先に書いた字"); pg.evaluate("document.activeElement.blur()")
        if shots: pg.screenshot(path=f"{shots}/chip-wide-0.png")
        s0 = sent_p("wS:p2")
        CH("B").click(); pg.wait_for_timeout(200)
        check("P10 選ぶだけでは青メモを開かず、サイド入力欄の字を残す", chips() == [] and pg.locator(STA).input_value() == "先に書いた字" and pg.evaluate(SON) == "B", (chips(), pg.evaluate(SON)))
        check("P10 札を押しただけでは送らず、焦点は欄にも札にも移らない", sent_p("wS:p2") == s0 and pg.evaluate(ACT) not in ("spin", "sta", "TEXTAREA"), pg.evaluate(ACT))
        if shots: pg.screenshot(path=f"{shots}/chip-wide-1.png")
        CH("A").click(); pg.wait_for_timeout(200)
        check("P13 同じ問いで別の答えを選ぶと選択だけを置き換える", chips() == [] and pg.evaluate(SON) == "A", (chips(), pg.evaluate(SON)))
        CH("A").click(); pg.wait_for_timeout(200)
        check("P13 同じ札をもう一度押すと外れる (ひとことが無ければ札ごと)", chips() == [] and pg.evaluate(SON) == "", (chips(), pg.evaluate(SON)))
        CH("B").click(); TA.locator(".addc.show").first.click(); pg.wait_for_timeout(200); pg.locator(SPIN).first.locator("textarea").fill("理由も"); CH("B").click(); TA.locator(".addc.show").first.click(); pg.wait_for_timeout(200)
        check("P13 ひとことがあれば、同じ札で選びだけ外れて札は残る", chips() == [[f"{AT} の返事の 決めること-ⅰ", "", "理由も"]] and pg.evaluate(SON) == "", (chips(), pg.evaluate(SON)))
        CH("B").click(); pg.wait_for_timeout(200); pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(200)
        check("P13 青い札の × で札の印も行の印も外れる", chips() == [] and pg.evaluate(SON) == "" and pg.evaluate(PINNED) == "", (chips(), pg.evaluate(SON), pg.evaluate(PINNED)))
        CH("B").click(); pg.wait_for_timeout(200)
        n4 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100200"))
        tab(n4); other = (pg.locator(SPIN).count(), pg.locator(STA).input_value()); tab(1)
        check("P12 別の枝に選択を持ち込まず、戻ると選択が残る", other == (0, "") and chips() == [] and pg.evaluate(SON) == "B", (other, chips()))
        a0 = sent_p("wS:p1"); pg.locator(SB).click()
        check("P11 送信: 札の行 → 欄の字の順でその枝の pane に届く", waitlog(f"send-text wS:p2 {LB}→ B\n先に書いた字"), log()[-300:])
        pg.wait_for_function(f"({SON}) === ''", timeout=5000)
        check("P11 本筋の pane には届かず、送れた札と印と欄の字が消える", sent_p("wS:p1") == a0 and pg.evaluate(SON) == "" and pg.locator(STA).input_value() == "", (sent_p("wS:p1") - a0, pg.evaluate(SON)))
    blk("P10〜P13", p10_13)
    def p14():  # P14: 青い札のひとこと欄とサイドの欄は、字の量で縦に伸びる (欄の中を送らずに全部読める)。札 1 枚なら、書きすぎても送る箱は欄 1 つだけ (札の列は送らない)
        F = f"{SPIN} textarea"
        box = lambda sel: pg.evaluate("(s) => { const t = document.querySelector(s); return [t.clientHeight, t.scrollHeight]; }", sel)
        unpin_all(); row("表 A").click(); pg.wait_for_timeout(300)
        h0 = box(F)[0]
        pg.locator(F).fill("\n".join(f"{i} 行目" for i in range(1, 7))); pg.wait_for_timeout(200)
        (ch, sh), (pc, ps) = box(F), box("#spanel .sp")
        check("P14 ひとこと欄は 6 行書くと 6 行ぶんに伸び、欄の中も札の列も送らずに全部読める", ch >= h0 * 4 and sh <= ch + 1 and ps <= pc + 1, (h0, ch, sh, pc, ps))
        pg.locator(F).fill("折り返すだけの長い 1 行。" * 20); pg.wait_for_timeout(200)
        ch, sh = box(F)
        check("P14 改行の無い長い 1 行も、折り返した行数ぶんに伸びる", ch >= h0 * 2 and sh <= ch + 1, (h0, ch, sh))
        s0 = box(STA)[0]
        pg.locator(STA).fill("\n".join(f"{i} 行目" for i in range(1, 9))); pg.wait_for_timeout(200)
        (ch, sh), sm, bb = box(STA), box("#spanel .sm")[0], pg.locator(SB).bounding_box()
        check("P14 サイド入力欄は上限まで伸び、返事の箱と『送信』は画面の中に残る", ch > s0 and sh > ch and sm >= 100 and bb["y"] + bb["height"] <= 800, (s0, ch, sh, sm, bb))
        if shots: pg.screenshot(path=f"{shots}/grow-wide.png")
        pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)  # 狭い幅: サイドが返事と入れ替わり、枠の高さは中身で決まる
        (ch, sh), (c2, s2) = box(F), box(STA)
        check("P14 狭い幅 (640) でも、青メモは全文を表示し、サイド入力欄は上限でスクロールできる", ch >= h0 * 2 and sh <= ch + 1 and c2 > s0 and s2 > c2, (h0, ch, sh, s0, c2, s2))
        if shots: pg.locator("#spanel .si").scroll_into_view_if_needed(); pg.screenshot(path=f"{shots}/grow-narrow.png")
        pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(500)
        pg.locator(F).fill("\n".join(f"{i} 行目" for i in range(1, 61))); pg.wait_for_timeout(200)
        (ch, sh), (pc, ps) = box(F), box("#spanel .sp")
        check("P14 札 1 枚に書きすぎた時、送る箱はひとこと欄だけ (札の列は送らない)", sh > ch and ps <= pc + 4, (ch, sh, pc, ps))
        pg.locator(STA).fill(""); unpin_all()
    blk("P14", p14)
    def p6():  # P6: サイドの中の ⌘+Enter は、本筋に下書きがあっても本筋の『送信』を押さない
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        if not pg.evaluate("document.querySelectorAll('#margin .pin').length"): pin(pg, "7", "本筋の下書き")
        m0 = pg.evaluate(TABS).split("|")[0]; tab(1)
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        pg.locator(SB).focus(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1000)  # 札が無くても見られる所を先に (直す前の版はここで本筋の『送信』を押す)
        check("P6 『送信』に焦点の ⌘+Enter は、本筋に下書きがあっても本筋の『送信』を押さない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0, (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0, pg.evaluate(TABS)))
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("x")
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        for sel in (SB, "#spanel .sho button", f"{SPIN} button"):
            pg.locator(sel).first.focus(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(300)
        for mod in ("metaKey", "ctrlKey"):
            pg.locator(f"{SPIN} textarea").first.evaluate(f"(f) => f.dispatchEvent(new KeyboardEvent('keydown', {{ key: 'Enter', {mod}: true, isComposing: true, bubbles: true, cancelable: true }}))")
        pg.wait_for_timeout(1000)
        check("P6 送信・Hand off Main・札の × に焦点の ⌘+Enter、札の欄で変換中の ⌘/Ctrl+Enter は、どの pane にも送らない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0 and chips()[0][2] == "x", (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0, pg.evaluate(TABS), chips()))
        unpin_all(); pg.locator(STA).click(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1000)
        check("P6 空のサイドの欄の ⌘+Enter は、どの pane にも送らない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0, (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0))
    blk("P6", p6)
    HOLD = "(() => { const f = window.__f = window.fetch; window.__n = 0; window.fetch = (u, o) => String(u).includes('/side/send') ? (window.__n++, new Promise((r) => { window.__rel = r; }).then(() => f(u, o))) : f(u, o); })()"  # /side/send は試験が放すまで止める (時間で待たない)。呼ばれた数も数える
    def p6b():  # P6 の続き: 札の欄の焦点を body に落とさない (落ちると次の ⌘+Enter が本筋の下書きを送る)。落とさずサイドの欄へ移す (rmv-cmk)
        def begin(text):  # 本筋に下書きを置き、サイドの行に札を作って字を書く。[本筋のタブの字, 本筋へ送った数, /side/send の数] を返す
            pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
            if not pg.evaluate("document.querySelectorAll('#margin .pin').length"): pin(pg, "7", "本筋の下書き")
            m0 = pg.evaluate(TABS).split("|")[0]; tab(1)
            row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type(text)
            return [m0, sent_p("wS:p1"), len(sides)]
        now = lambda: [pg.evaluate(TABS).split("|")[0], sent_p("wS:p1"), len(sides)]
        gone = lambda: pg.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000)
        m, a, n = begin("道 1"); pg.keyboard.press("Meta+Enter"); ok = waitlog("」→ 道 1"); gone()
        act = pg.evaluate(ACT); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1500)
        check("P6 札の欄で ⌘+Enter して札が消えた後、焦点はサイドの欄。次の ⌘+Enter は本筋にもサイドにも送らない", m != "メイン" and ok and act == "sta" and now() == [m, a, n + 1], (act, [m, a, n + 1], now()))
        m, a, n = begin(""); pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
        act, c = pg.evaluate(ACT), chips(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1500)
        check("P6 空の札の欄で Esc して札が外れた後、焦点はサイドの欄。次の ⌘+Enter は本筋にもサイドにも送らない", m != "メイン" and c == [] and act == "sta" and now() == [m, a, n], (act, c, [m, a, n], now()))
        m, a, n = begin("道 3"); pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
        act, c = pg.evaluate(ACT), chips(); pg.keyboard.press("Meta+Enter"); ok = waitlog("」→ 道 3"); pg.wait_for_timeout(1500)
        check("P6 字のある札の欄で Esc すると札は残り、焦点はサイドの欄。次の ⌘+Enter は札をサイドへ 1 通送り、本筋には送らない", m != "メイン" and c == [[f"{AT} の返事の 表 A", "", "道 3"]] and act == "sta" and ok and now() == [m, a, n + 1], (act, c, ok, [m, a, n + 1], now()))
        unpin_all()
        begin("奪わない"); pg.evaluate(HOLD); pg.keyboard.press("Meta+Enter"); pg.wait_for_function("window.__n === 1", timeout=5000)
        pg.locator("#ctext").click(); here = "document.activeElement?.id"; act = pg.evaluate(here)
        pg.evaluate("window.__rel()"); gone(); pg.wait_for_timeout(300)
        check("P6 送っている間に別の欄へ移した焦点は、札が消えた後もその欄に残る", act == "ctext" and pg.evaluate(here) == "ctext", (act, pg.evaluate(here)))
        pg.evaluate("window.fetch = window.__f")
        # 『送信』のボタンの直後 (ほかのキーかクリックが来るまで) の ⌘+Enter は、本筋へ送らずに 1 回だけ止めて知らせる。焦点は動かさない (rmv-fhn)
        mains = lambda: log().count("【赤ペン】")  # 本筋へ届いた赤ペンの通数
        said = lambda: pg.evaluate("(() => { const e = document.querySelector('#spanel .sw'), r = e.getBoundingClientRect(); return e.textContent === 'サイドの送信の直後なので送っていません。もう一度押すと送ります' && r.height > 0 && r.top >= 0 && r.bottom <= innerHeight; })()")  # 知らせが画面の中に出ている
        def press(): pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1500); return mains() - k, said()  # (k から増えた通数, 知らせ)
        def hold(): pg.evaluate(HOLD); pg.locator(SB).click(); pg.wait_for_function("window.__n === 1 && document.activeElement === document.body", timeout=5000)  # 押せなくなったボタンから焦点が落ちるまで (約 30ms) は、⌘+Enter はサイドの中で止まる
        def free(): pg.evaluate("window.__rel()"); gone(); pg.wait_for_timeout(300); pg.evaluate("window.fetch = window.__f")
        m, a, n = begin("ボタン"); k = mains(); pg.locator(SB).click(); ok = waitlog("」→ ボタン"); gone(); got = press()
        check("P6 『送信』のボタンの直後の ⌘+Enter は、本筋にもサイドにも送らず 1 行で知らせる", m != "メイン" and ok and got == (0, True) and now() == [m, a, n + 1], (got, [m, a, n + 1], now()))
        got = press()
        check("P6 もう一度 ⌘+Enter を押すと本筋へ 1 通送り、知らせは消える", got == (1, False) and now()[0] == "メイン", (got, now()))
        m, a, n = begin("止めている間"); k = mains(); hold(); got = press(); st = now(); free()
        check("P6 『送信』のボタンの返事を待つ間の ⌘+Enter も止めて知らせ、知らせはサイドへ届いた後も残る", m != "メイン" and got == (0, True) and st == [m, a, n] and said(), (got, [m, a, n], st, said()))
        m, _, _ = begin("キーの後"); k = mains(); pg.locator(SB).click(); gone(); pg.keyboard.press("ArrowUp"); got = press()
        check("P6 『送信』のボタンの後にキーを 1 つ押すと、⌘+Enter は 1 回で本筋へ 1 通送る", m != "メイン" and got == (1, False), got)
        m, _, _ = begin("クリックの後"); k = mains(); pg.locator(SB).click(); gone(); pg.locator("#spanel .sh").click(); got = press()
        check("P6 『送信』のボタンの後に 1 回クリックすると、⌘+Enter は 1 回で本筋へ 1 通送る", m != "メイン" and got == (1, False), got)
        m, _, _ = begin("待つ間のクリック"); k = mains(); hold(); pg.locator("#spanel .sh").click(); free(); got = press()
        check("P6 『送信』のボタンの返事を待つ間にクリックしても、⌘+Enter は 1 回で本筋へ 1 通送る", m != "メイン" and got == (1, False), got)
    blk("P6 の続き", p6b)
    def p7():  # P7: 送るのが遅い間に書き換えた札は残り、同じ札を二重に送らない
        pg.evaluate(HOLD)
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("元の字"); CH("B").click(); TA.locator(".addc.show").first.click(); pg.wait_for_timeout(200)
        n0, s0 = len(sides), log().count("send-text wS:p2 ")
        pg.locator(SB).click(); pg.wait_for_function("window.__n === 1", timeout=5000)
        pg.locator(SPIN).first.locator("textarea").fill("書き換えた字")
        pg.locator(SPIN).nth(1).locator("button").click(); pg.wait_for_timeout(100); CH("B").click(); TA.locator(".addc.show").first.click(); pg.wait_for_timeout(100)  # 外して同じ行・同じ字で作り直す
        dis = pg.locator(SB).is_disabled()
        pg.locator(STA).click(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(300)
        calls = pg.evaluate("window.__n"); pg.evaluate("window.__rel()")
        pg.wait_for_function("!document.querySelector('#spanel .si > button').disabled", timeout=5000); pg.wait_for_timeout(800)
        check("P7 送っている間は『送信』が押せず、⌘+Enter でも二重に送らない (1 通)", dis and calls == 1 and len(sides) == n0 + 1 and log().count("send-text wS:p2 ") == s0 + 1 and "」→ 元の字\n" in sides[-1] + "\n", (dis, sides[n0:], log().count("send-text wS:p2 ") - s0))
        check("P7 書き換えた札と作り直した札は残る", chips() == [[f"{AT} の返事の 表 A", "", "書き換えた字"], [f"{AT} の返事の 決めること-ⅰ", "→ B", ""]], chips())
        pg.evaluate("window.fetch = window.__f")
        unpin_all()
    blk("P7", p7)
    def p8():  # P8: 新しい返事で描き直しても、書きかけの札の字・焦点・カーソル・変換が切れない
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("書きかけの札")
        f = pg.locator(f"{SPIN} textarea").first
        f.evaluate("(f) => { f.dataset.mark = '1'; f.setSelectionRange(3, 3); }")
        reply("20261129-110400-side", B, "wS:p2", "1\\. 描き直しの返事 1\n", "描き直し 1")
        pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('描き直しの返事 1')", timeout=6000); pg.wait_for_timeout(300)
        got = pg.evaluate("(() => { const a = document.activeElement; return [a?.dataset.mark ?? '', a?.value ?? '', a?.selectionStart]; })()")
        check("P8 返事が届いて描き直しても、札の欄の焦点・字・カーソルが残る", got == ["1", "書きかけの札", 3], got)
        cdp = ctx.new_cdp_session(pg)
        f.evaluate("(f) => f.setSelectionRange(f.value.length, f.value.length)")
        cdp.send("Input.imeSetComposition", {"text": "へんかん", "selectionStart": 4, "selectionEnd": 4})
        reply("20261129-110500-side", B, "wS:p2", "1\\. 描き直しの返事 2\n", "描き直し 2")
        pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('描き直しの返事 2')", timeout=6000); pg.wait_for_timeout(300)
        cdp.send("Input.insertText", {"text": "変換"}); pg.wait_for_timeout(200)
        got = pg.evaluate("(() => { const a = document.activeElement; return [a?.dataset.mark ?? '', a?.value ?? '']; })()")
        check("P8 変換中に返事が届いて描き直しても、変換を確定した字が同じ札の欄に入る", got == ["1", "書きかけの札変換"], got)
        cdp.detach()
    blk("P8", p8)
    def p9():  # P9: 読み直しても札が残り、読み直した直後もタブに青い数
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000); pg.wait_for_timeout(500)
        check("P9 読み直した直後 (メインのタブ) もサイドのタブに青い札の数", pg.evaluate(CUR) == "0" and pg.locator("#stabs button[data-n='1'] small.bn").text_content() == "1", pg.evaluate(TABS))
        tab(1)
        check("P9 読み直した後もサイドのタブで札と書きかけの字が戻る", chips() == [[f"{AT} の返事の 表 A", "", "書きかけの札変換"]] and pg.evaluate(PINNED) == "表 A", chips())
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300); tab(1)
        check("P9 メインのタブから戻っても札が出る", len(chips()) == 1, chips())
        unpin_all()
    blk("P9", p9)
    def p4():  # P4: × で閉じた枝の札は捨てる・古い made で送ると 409 で札が残る
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("古い made")
        def stale(route):
            d = json.loads(route.request.post_data); d["made"] = "2000-01-01T00:00:00.000Z"; route.continue_(post_data=json.dumps(d))
        pg.route("**/side/send", stale)
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        pg.locator(SB).click(); pg.wait_for_function("document.querySelector('#spanel .sw').textContent.includes('開き直された')", timeout=5000); pg.wait_for_timeout(300)
        check("P4 閉じて開き直された枝 (made が違う) には送らず 409、どの pane にも届かず札が残る", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and chips() == [[f"{AT} の返事の 表 A", "", "古い made"]], (sent_p("wS:p2") - s0, chips()))
        pg.unroute("**/side/send"); unpin_all()
        b4 = next(x for x in branches() if x["reply"].startswith("20261129-100400"))
        reply("20261129-110600-side4", b4["sid"] or "b0000000-0000-4000-8000-0000000000cc", b4["pane"], "1\\. 10:04 の枝の返事\n", "問い")
        tab(b4["n"]); pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('10:04 の枝の返事')", timeout=6000)
        row("1", pg.locator("#spanel .sm > .a").last).click(); pg.wait_for_timeout(200); pg.keyboard.type("捨てる札")
        check("P4 別の枝にも札を置ける (タブに 1)", pg.locator(f"#stabs button[data-n='{b4['n']}'] small.bn").text_content() == "1")
        pins = lambda: [k for k, _ in pg.evaluate("JSON.parse(sessionStorage.getItem('rmx.side.pins') || '[]')")]  # 保存は組の配列 [["<親>:<番号>@<made>", 札], …]
        k4, had = f"{P}:{b4['n']}@{b4['made']}", pins()
        # × の後の /side を放すまで止める (着くと一覧の掃除も同じ札を消すので、× の分だけを見る)
        pg.evaluate("(() => { const f = window.fetch; let shut = false; window.fetch = (u, o) => u === '/side/close' ? f(u, o).then((r) => { shut = true; return r; }) : shut && u.startsWith('/side?') ? new Promise((r) => { window.__go = () => { window.fetch = f; r(); }; }).then(() => f(u, o)) : f(u, o); })()")
        pg.locator(f"#stabs button[data-n='{b4['n']}'] .x").click(); pg.wait_for_function("!!window.__go", timeout=5000)
        check("P4 × で閉じた枝の札は捨てる (sessionStorage にも残らない)", k4 in had and k4 not in pins(), (k4, had, pins()))
        pg.evaluate("window.__go()"); pg.wait_for_function(f"!{TABS}.includes('10:04')", timeout=5000)
        for _ in range(6):
            if "返事 4" in pg.evaluate("document.querySelector('#reply').innerText"): break
            pg.evaluate("document.getElementById('prev').click()"); pg.wait_for_timeout(700)
        pg.locator("#stabs .add").click(); pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('10:04')", timeout=8000); pg.wait_for_timeout(500)
        nb = next(x for x in branches() if x["reply"].startswith("20261129-100400"))
        check("P4 同じ番号で開き直した枝に前の札は出ない", nb["n"] == b4["n"] and nb["made"] != b4["made"] and pg.locator(SPIN).count() == 0 and pg.locator(f"#stabs button[data-n='{nb['n']}'] small.bn").count() == 0, (nb, chips()))
        # 画面の外で閉じた枝 (× を通らない): 2 秒ごとの読み直しの掃除が札を捨てる
        reply("20261129-110700-side4", "b0000000-0000-4000-8000-0000000000dd", nb["pane"], "1\\. 開き直した枝の返事\n", "問い")
        pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('開き直した枝の返事')", timeout=6000)
        row("1", pg.locator("#spanel .sm > .a").last).click(); pg.wait_for_timeout(200); pg.keyboard.type("掃除される札")
        kb, had = f"{P}:{nb['n']}@{nb['made']}", pins()
        ctx.request.post(base + "/side/close", headers={"origin": base}, data={"parent": P, "n": nb["n"], "made": nb["made"]}); pg.wait_for_function(f"!{TABS}.includes('10:04')", timeout=8000)
        check("P4 画面の外で閉じた枝の札も捨てる (sessionStorage にも残らない)", kb in had and kb not in pins(), (kb, had, pins()))
        for _ in range(6):
            if "返事 5" in pg.evaluate("document.querySelector('#reply').innerText"): break
            pg.evaluate("document.getElementById('next').click()"); pg.wait_for_timeout(700)
    blk("P4", p4)
    def p5():  # P5: Hand off Main で青い札 (行・札) と 💬 の引用の札が本筋へ届き、送れた札は消える
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        if card(pg, "6").count() == 0: pin(pg, "6")
        ask(pg, "6"); pg.wait_for_timeout(800)  # ひとことの無い 💬 = 新しいサイドチャット (·2) の欄の上に引用の札
        nb = max(branches(), key=lambda x: x["made"])  # その 2 本目に表の返事を置き、青い札も同じサイドチャットで付ける
        reply("20261129-110250-side", "b0000000-0000-4000-8000-0000000000ab", nb["pane"], open(f"{state}/history/20261129-110200-side.md").read(), "表で比べて")
        pg.wait_for_function("document.querySelector('#spanel .sm .tbl')", timeout=8000)
        q = pg.evaluate("(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : getComputedStyle(c).borderLeftColor; })()")
        check("P5 引用行の枠は --line-raised", q == pg.evaluate("getComputedStyle(document.documentElement).getPropertyValue('--line-raised').trim()") or q == "rgba(255, 255, 255, 0.14)", q)
        pg.locator(STA).fill("")
        CH("B").click(); TA.locator(".addc.show").first.click(); pg.wait_for_timeout(200)
        check("P5 欄が空でも札があれば Hand off Main を押せる", not pg.locator("#spanel .sho button").is_disabled())
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("本筋にも")
        if shots: pg.screenshot(path=f"{shots}/handoff-wide-0.png")
        pg.locator("#spanel .sho button").click()
        want = f"send-text wS:p1 【サイドから】(10:05 の返事のサイド)\n{LB}→ B\n{AT} の返事の 表 A「"
        check("P5 Hand off Main: 頭の行 → 青い札の行 → 引用の札 2 行 → 最後の返事の順で本筋の pane に届く", waitlog(want) and re.search(r"」→ 本筋にも\n【サイドで聞く】10:05 の返事の 6\n「[^\n]+」\nサイドの最後の返事 \(", log()) is not None, log()[-500:])
        pg.wait_for_function(f"{CUR} === '0'", timeout=5000); tab(nb["n"])
        check("P5 送れた札と引用の札は消える", chips() == [] and pg.evaluate("document.querySelector('#spanel .sq').hidden") and pg.evaluate(SON) == "", chips())
        shut_n(nb["n"])
    blk("P5", p5)
    def p6c():  # P6 の続き: 『送信』のボタンの後も、↑↓・←→・y は今までどおりすぐ効く (焦点をどの欄にも入れない)。別の会話を 1 つ足して許可待ちにする
        o, pf = f"{state}/history/20261129-090000-other", f"{state}/perm/herdr__wU-p1.json"
        json.dump({"cwd": "/tmp/other", "session_id": "22222222-2222-4222-8222-222222222222", "ts": "2026-11-29T09:00:00+09:00", "terminal": None, "herdr_pane": "wU:p1", "herdr_tab": "wU:t1", "prompt": "別の会話"}, open(o + ".json", "w")); open(o + ".md", "w").write("1\\. 別の会話の返事\n")
        json.dump({"id": "perm1", "tool": "Bash", "detail": "git push", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "herdr_pane": "wU:p1"}, open(pf, "w"))
        hsedit(lambda st: st["panes"].update({"wU:p1": {"tab": "wU:t1", "ws": "wU", "agent": "claude"}}))
        pg.reload(); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=10000); pg.wait_for_function("document.querySelectorAll('#cchips .chip').length === 2 && !!document.querySelector('#tstat [data-approve]')", timeout=10000); tab(1)
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("すぐ移る"); pg.locator(SB).click()
        pg.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000); pg.wait_for_timeout(300); act = pg.evaluate(ACT)
        pg.keyboard.press("y"); y = waitlog("send-text wU:p1 1", 4)
        n0 = pg.evaluate("curName()"); pg.keyboard.press("ArrowLeft"); pg.wait_for_timeout(700); n1 = pg.evaluate("curName()"); pg.keyboard.press("ArrowRight"); pg.wait_for_timeout(700); n2 = pg.evaluate("curName()")
        to = "document.querySelector('#cchips .chip.on')?.textContent ?? ''"
        c0 = pg.evaluate(to); pg.keyboard.press("ArrowDown"); pg.wait_for_timeout(700); c1 = pg.evaluate(to)
        check("P6 『送信』のボタンの後、焦点はどの入力欄にも無く、y で許可・←→ で前後の返事・↓ で送り先がすぐ動く", act not in ("sta", "spin", "TEXTAREA", "INPUT") and y and n1 != n0 == n2 and c1 != c0, (act, y, n0, n1, n2, c0, c1))
        pg.keyboard.press("ArrowUp"); pg.wait_for_timeout(700)  # 送り先を元の会話 (proj) へ戻して固定する
        for f in (o + ".json", o + ".md", pf): os.path.exists(f) and os.remove(f)
        hsedit(lambda st: st["panes"].pop("wU:p1"))
    blk("P6 の続き (↑↓・←→・y)", p6c)
    def p10():  # P6 の続き: 『Hand off Main』が送れなかった後・『＋』の後・カードの 💬 (ひとことあり) の後も、直後の ⌘+Enter を 1 回だけ止めて知らせる。焦点は動かさない (rmv-93x)。送り先は前の段の ↑ で proj に固定してある
        o = f"{state}/history/20261129-090000-other"
        for y in branches():  # カードの 💬 は押すたびに新しいサイドチャットを開くので、1 本目 (表の返事のある 10:05) だけ残して始める
            if y["n"] != 1: pg.request.post(f"{base}/side/close", data={"parent": P, "n": y["n"], "made": y["made"]}, headers={"origin": base})
        json.dump({"cwd": "/tmp/other", "session_id": "22222222-2222-4222-8222-222222222222", "ts": "2026-11-29T09:00:00+09:00", "terminal": None, "herdr_pane": "wU:p1", "herdr_tab": "wU:t1", "prompt": "別の会話"}, open(o + ".json", "w")); open(o + ".md", "w").write("1\\. 別の会話の返事\n")
        hsedit(lambda st: st["panes"].update({"wU:p1": {"tab": "wU:t1", "ws": "wU", "agent": "claude"}}))
        pg.reload(); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=10000); pg.wait_for_function("document.querySelectorAll('#cchips .chip').length === 2", timeout=10000)
        # 知らせが画面の中に出ている所 (隠れている・画面の外・帯の下は数えない)。出ていなければ空
        said = lambda: pg.evaluate("""[['欄の中', '#spanel .sw'], ['タブの列の下', '#snote'], ['本筋の送信の横', '#akmsg']].filter(([, s]) => { const e = document.querySelector(s), r = e.getBoundingClientRect();
          return e.textContent === 'サイドを触った直後なので送っていません。もう一度押すと送ります' && [r.top + 1, r.bottom - 1].every((y) => e.contains(document.elementFromPoint((r.left + r.right) / 2, y))); }).map(([n]) => n).join()""")
        mains = lambda: log().count("【赤ペン】")
        def press(): k = mains(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1500); return mains() - k, said()  # (本筋へ増えた通数, 知らせの場所)
        def hold(u): pg.evaluate("(s) => { const f = window.__f = window.fetch, rs = []; window.__n = 0; window.__rel = () => rs.splice(0).forEach((r) => r()); window.fetch = (u, o) => String(u).includes(s) ? (window.__n++, new Promise((r) => rs.push(r)).then(() => f(u, o))) : f(u, o); }", u)  # 止めた分は全部放す (見回りの GET も止まる。放さないと、サイドボタンは押した GET を待ったまま押せない)
        def free(): pg.evaluate("window.__rel()"); cur(); pg.evaluate("window.fetch = window.__f")
        def cur(): pg.wait_for_function("document.querySelector('#stabs .cur .bubble')", timeout=8000); pg.wait_for_timeout(500)  # サイドのタブへ切り替わるまで
        def at(text):  # 返事を替えてメインのタブへ
            for _ in range(8):
                was = pg.evaluate("document.querySelector('#reply').innerText")
                if text in was: break
                pg.evaluate(f"document.getElementById('{'next' if text == '段落 30' else 'prev'}').click()"); moved(pg, was, 700)
            pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        def draft(a): card(pg, a).locator("textarea").fill("本筋の下書き") if card(pg, a).count() else pin(pg, a, "本筋の下書き")
        free_act = lambda: pg.evaluate("document.activeElement?.tagName") not in ("TEXTAREA", "INPUT")  # 焦点がどの入力欄にも無い
        def hand(d=True):  # 送れなかった『Hand off Main』
            at("段落 30"); d and draft("7"); tab(1); pg.locator(STA).fill("渡す字"); pg.route("**/send", lambda r: r.fulfill(status=409, body="試験の断り"))
            pg.locator("#spanel .sho button").click(); pg.wait_for_function("document.querySelector('#spanel .sw').textContent === '試験の断り'", timeout=5000); pg.wait_for_timeout(300); pg.unroute("**/send")
        def plus(d=True, wait=False):  # サイドの無い返事で『＋』
            at("返事 3"); d and draft("1"); wait and hold("/side/open"); pg.locator("#stabs .add").click(); pg.wait_for_function("window.__n === 1", timeout=5000) if wait else cur()
        def shut():  # 『＋』で開いた枝を閉じる
            pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.includes('10:03')", timeout=8000)
            n = pg.locator("#stabs .cur").get_attribute("data-n"); pg.locator(f"#stabs button[data-n='{n}'] .x").click(); pg.wait_for_function(f"!{TABS}.includes('10:03')", timeout=8000)
        def talk(a="7", wait=False):  # ひとことを書いたカードの 💬。押した行メモは消えるので、本筋の下書きに行メモ 9 を残しておく
            at("段落 30"); draft("9"); draft(a); wait and hold("/side/ask"); card(pg, a).locator(".ps").click(); pg.wait_for_function("window.__n === 1", timeout=5000) if wait else cur()
        why = lambda: pg.evaluate("document.querySelector('#spanel .sw').textContent")
        shot = lambda n: shots and pg.screenshot(path=f"{shots}/{n}.png")
        pg.set_viewport_size({"width": 1440, "height": 900}); pg.wait_for_timeout(500)
        x, ln = next(x for x in branches() if x["n"] == 1), "20261129-120000-side"
        long = lambda k: reply(ln, x["sid"], x["pane"], "\n\n".join(f"{i}\\. 長い返事の段落 {i}。" + "幅 1440 で二、三行に折り返すくらいの長さの文。" * 4 for i in range(1, k + 1)) + "\n", "長い問い")
        # 返事が中くらい (4 段落) だと、欄が後から開いた時に『送信』の横の字が画面の下へ外れる
        long(4); at("段落 30"); tab(1); pg.wait_for_function("document.querySelector('#spanel .sm').textContent.includes('長い返事の段落 4')", timeout=8000)
        at("段落 30"); draft("9"); draft("20"); hold("/side?"); card(pg, "20").locator(".ps").click(); pg.wait_for_function("sideTab > 0", timeout=5000); got = press()
        free(); left = said(); shot("hold-talk-gap-1440"); two = press()
        check("P6 サイドの番号だけ替わり、中身がまだ届かない一瞬に止めた知らせも (幅 1440)、届いた後に画面の中に残る。もう一度で 1 通送る", got[0] == 0 and left != "" and two == (1, ""), (got, left, two))
        for e in (".json", ".md"): os.remove(f"{state}/history/{ln}{e}")
        pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(500)
        hand(); act = free_act(); got = press(); shot("hold-hand-1700"); two = press()
        check("P6 『Hand off Main』が送れなかった直後の ⌘+Enter は、本筋へ送らず 1 行で知らせる。もう一度で 1 通送り、送れなかった理由の字に戻る", got == (0, "欄の中") and two == (1, "") and why() == "試験の断り", (got, two, why()))
        plus(); act2 = free_act(); got = press(); shot("hold-plus-1700"); two = press(); shut()
        check("P6 『＋』でサイドを開いた直後の ⌘+Enter は、本筋へ送らず 1 行で知らせる。もう一度で 1 通送る", got == (0, "欄の中") and two == (1, ""), (got, two))
        plus(wait=True); got = press(); shot("hold-plus-wait-1700"); free(); left = said(); two = press(); shut()
        check("P6 『＋』の返事を待つ間の ⌘+Enter も止めて知らせ、知らせはサイドが開いた後も残る", got == (0, "タブの列の下") and left != "" and two == (1, ""), (got, left, two))
        talk(); act3 = free_act(); got = press(); shot("hold-talk-1700"); two = press()
        check("P6 カードの 💬 (ひとことあり) の直後の ⌘+Enter は、本筋へ送らず 1 行で知らせる。もう一度で 1 通送る", got == (0, "欄の中") and two == (1, ""), (got, two))
        talk(wait=True); got = press(); free(); left = said(); two = press()
        check("P6 カードの 💬 の返事を待つ間の ⌘+Enter も止めて知らせ、知らせはサイドが開いた後も残る", got == (0, "タブの列の下") and left != "" and two == (1, ""), (got, left, two))
        check("P6 3 つの道の後、焦点はどの入力欄にも無い (『Hand off Main』が送れなかった後・『＋』の後・💬 の後)", act and act2 and act3, (act, act2, act3))
        to = "document.querySelector('#cchips .chip.on')?.textContent ?? ''"
        hand(); c0 = pg.evaluate(to); pg.keyboard.press("ArrowDown"); pg.wait_for_timeout(700); c1 = pg.evaluate(to); pg.keyboard.press("ArrowUp"); pg.wait_for_timeout(700); c2 = pg.evaluate(to); got = press()
        check("P6 『Hand off Main』が送れなかった後、↓↑ ですぐ会話が移り、その後の ⌘+Enter は 1 回で本筋へ 1 通送る", c1 != c0 == c2 and got == (1, ""), (c0, c1, c2, got))
        plus(wait=True); pg.locator("#stamp").click(); free(); got = press(); shut()
        check("P6 『＋』の返事を待つ間にクリックすると、⌘+Enter は 1 回で本筋へ 1 通送る", got == (1, ""), got)
        talk(); pg.locator("#spanel .sh").click(); got = press()
        check("P6 💬 の後に 1 回クリックすると、⌘+Enter は 1 回で本筋へ 1 通送る", got == (1, ""), got)
        hand(False); got = press(); plus(False); two = press(); shut()
        check("P6 本筋に下書きが無い時は、『Hand off Main』が送れなかった後も『＋』の後も知らせを出さない", got == (0, "") and two == (0, ""), (got, two))
        pg.set_viewport_size({"width": 1200, "height": 800}); pg.wait_for_timeout(500)
        talk("20", wait=True); got = press(); shot("hold-talk-wait-1200"); free(); left = said(); shot("hold-talk-after-1200"); two = press()
        check("P6 ページを下へ送ってから押した 💬 の返事を待つ間も (幅 1200)、知らせは画面の中に出て、サイドが開いた後も残る", got == (0, "本筋の送信の横") and left != "" and two == (1, ""), (got, left, two))
        # 幅 1440: サイドは返事と入れ替わるが、ページは 💬 を押した行まで送られたまま。サイドに長い返事があると、欄の中も『送信』の横も画面の下、タブの列の下は画面の上になる
        x, ln = next(x for x in branches() if x["n"] == 1), "20261129-120000-side"
        long = lambda k: reply(ln, x["sid"], x["pane"], "\n\n".join(f"{i}\\. 長い返事の段落 {i}。" + "幅 1440 で二、三行に折り返すくらいの長さの文。" * 4 for i in range(1, k + 1)) + "\n", "長い問い")
        long(8); tab(1)
        pg.set_viewport_size({"width": 1440, "height": 900}); pg.wait_for_function("document.querySelector('#spanel .sm').textContent.includes('長い返事の段落 8')", timeout=8000)
        talk("10"); got = press(); shot("hold-talk-1440"); two = press()
        check("P6 サイドに長い返事がある時の途中の行の 💬 の直後も (幅 1440)、知らせは画面の中に出る。もう一度で 1 通送る", got[0] == 0 and got[1] != "" and two == (1, ""), (got, two))
        talk("10", wait=True); got = press(); free(); left = said(); pg.keyboard.press("a"); gone = said(); two = press()
        check("P6 同じ 💬 の返事を待つ間に止めた知らせも (幅 1440)、サイドが開いた後に画面の中に残る。別のキーで消え、その後は 1 回で 1 通送る", got[0] == 0 and got[1] != "" and left != "" and gone == "" and two == (1, ""), (got, left, gone, two))
        for e in (".json", ".md"): os.remove(f"{state}/history/{ln}{e}")
        pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(300)
        for f in (o + ".json", o + ".md"): os.remove(f)
        hsedit(lambda st: st["panes"].pop("wU:p1"))
    blk("P6 の続き (Hand off Main・＋・💬 の直後)", p10)
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(400)
    ctx.close()
    # スマホ 1 列 (Android の Fold、360): タブの列が出る・位置が動かない・💬 が届く
    m = b.new_context(viewport={"width": 360, "height": 780}, user_agent=UA, is_mobile=True, has_touch=True, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    m.goto(base); m.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000); m.wait_for_timeout(2500)
    check("スマホ: タブの列が出る (メイン | 💬 | ＋)", m.evaluate(ON) and m.locator("#stabs").is_visible() and m.evaluate(TABS).startswith("メイン") and m.evaluate(TABS).endswith("＋"), m.evaluate(TABS))
    stable(m, ["stabs", "bar", "chips", "dock"], "スマホ: メイン ⇄ 💬 でタブの列・帯・札・下の帯が動かない")
    m.locator("#stabs button[data-n='0']").click(); m.wait_for_timeout(300)
    pin(m, "表 B", "スマホから", mob=True); ask(m, "表 B"); nb = max(branches(), key=lambda x: x["made"])
    check("💬 (スマホ): 行とひとことが届く", waitlog(f"send-text {nb['pane']} 【サイドで聞く】10:05 の返事の 表 B\n「") and "\nスマホから\n" in log(), log()[-300:])
    if shots: m.screenshot(path=f"{shots}/ask-mob.png")
    def msend(q, w):  # スマホは『送信』を押しても入力欄に焦点を入れない (入るとキーボードが出る。キーボードそのものはここでは見えない)
        q.locator("#stabs button[data-n='1']").tap(); q.wait_for_timeout(400)
        row = q.locator("#spanel .sm > .a", has=q.locator(".tbl")).locator('[data-anchor="表 A"]').first
        check(f"スマホ ({w}): サイドチャットの表の行に本文エリア用の＋を出さない", row.locator(".addc").count() == 0)
        row.tap()
        q.wait_for_function(f"({ACT}) === 'spin'", timeout=3000)
        a0 = q.evaluate(ACT); q.keyboard.type(f"スマホ {w}"); q.locator(SB).tap(); a1 = q.evaluate(ACT)
        ok = waitlog(f"」→ スマホ {w}"); q.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000); q.wait_for_timeout(300); a2 = q.evaluate(ACT)
        check(f"スマホ ({w}): 札の欄に書いて『送信』を押した直後も、札が消えた後も、焦点は入力欄に無い", a0 == "spin" and ok and not {a1, a2} & {"spin", "sta", "TEXTAREA", "INPUT"}, (a0, a1, ok, a2))
    blk("スマホ (360) の『送信』", lambda: msend(m, 360))
    def mplus():  # スマホは『＋』でサイドを開いても入力欄に焦点を入れない (入るとキーボードが出る)
        for _ in range(8):
            if "返事 3" in m.evaluate("document.querySelector('#reply').innerText"): break
            m.evaluate("document.getElementById('prev').click()"); m.wait_for_timeout(700)
        m.locator("#stabs .add").tap(); m.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('10:03')", timeout=8000); m.wait_for_timeout(500); a = m.evaluate("document.activeElement?.tagName")
        check("スマホ (360): 『＋』でサイドを開いた後も、焦点は入力欄に無い", a not in ("TEXTAREA", "INPUT"), a)
    blk("スマホ (360) の『＋』", mplus)
    def mwide():  # Fold の開いた画面 (2 列)。幅で PC と見分けると、ここで焦点が入る
        q = b.new_context(viewport={"width": 960, "height": 821}, user_agent=UA, is_mobile=True, has_touch=True, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
        q.goto(base); q.wait_for_function(f"{TABS}.includes('10:05')", timeout=10000); q.wait_for_timeout(500)
        msend(q, 960)
    blk("スマホ (960) の『送信』", mwide)
    # ---- 行メモのサイドボタン: 送れた (引用行に移った) 行メモは消え、送れなかった・送った後に変わった行メモは残る。『決めること』のある新しい返事 (10:06) で見る ----
    json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": "2026-11-29T10:06:00+09:00", "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "依頼 6"}, open(f"{state}/history/20261129-100600-main6.json", "w"))
    open(f"{state}/history/20261129-100600-main6.md", "w").write("1\\. 見出しの地を濃くする。\n\n2\\. 余白を広げる。\n\n**決めること**\nⅰ 見出しの色: A / B (推奨)\n")
    png = f"{state}/memo.png"; open(png, "wb").write(__import__("base64").b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
    q = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    asks, mails, held = [], [], []  # /side/ask と /send の本文・止めている通信
    q.on("request", lambda r: r.method == "POST" and r.url.endswith("/side/ask") and asks.append(r.post_data_json.get("text")))
    def mail(r): mails.append(r.request.post_data_json); r.fulfill(json={})  # 元の会話への送信は画面の外へ出さない (写真付きだと Mac の本物のクリップボードを使う)
    q.route(lambda u: u.endswith("/send") and not u.endswith("/side/send"), mail)
    memos = lambda: q.evaluate("[...document.querySelectorAll('.pin')].map((n) => [n.querySelector('b').title, n.querySelector('textarea').value, n.querySelector('.pa').textContent])")
    quote = lambda: q.evaluate("(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText; })()")
    press_side = lambda a: card(q, a).locator(".ps").click()
    onside = lambda: (q.wait_for_function("document.querySelector('#stabs .cur .bubble')", timeout=8000), q.wait_for_timeout(400))
    stop = lambda u: q.route(u, lambda r: held.append(r))
    def go_on(u):  # 止めた通信を通す
        for _ in range(50):
            if held: break
            q.wait_for_timeout(100)
        while held: held.pop().continue_()
        q.unroute(u)
    def clean():  # サイドボタンは押すたびに新しいサイドチャットを開くので、1 本目 (10:05) と一番新しい 10:06 だけ残して上限 15 本に届かないようにする
        six = [x for x in branches() if x["reply"].startswith("20261129-100600")]
        keep = {1} | ({max(six, key=lambda x: x["made"])["n"]} if six else set())
        for y in branches():
            if y["n"] not in keep: q.request.post(f"{base}/side/close", data={"parent": P, "n": y["n"], "made": y["made"]}, headers={"origin": base})
        q.goto(base); q.wait_for_function("document.querySelector('#reply')?.innerText.includes('余白を広げる') && sideFor === curName()", timeout=10000); q.wait_for_timeout(300)
    def photo(a, wait=True):  # 行メモ a に写真を付ける (None = 全体メモ欄。広い幅では 📎 が無いので、選んだ時と同じ道へ直に渡す)
        n = q.evaluate("drafts.get(curName()).imgs.length")
        if a:
            with q.expect_file_chooser(timeout=3000) as fc: card(q, a).locator(".pa").click()
            fc.value.set_files(png)
        else: q.locator("#ffile").set_input_files(png)
        if wait: q.wait_for_function("n => drafts.get(curName()).imgs.length > n", arg=n, timeout=5000)
    def pick(c, memo=False):  # 選択肢ボタン。memo = 『＋ ひとこと』で行メモも出す (選んだだけでは出ない)
        q.locator(f'#reply .choice[data-c="{c}"]').click(); q.wait_for_timeout(300)
        if memo: q.locator('#reply [data-anchor="決めること-ⅰ"] .addc').click(); q.wait_for_timeout(300)
    def m1():
        clean(); pin(q, "1", "この字は？"); photo("1"); pin(q, "2", "残す行メモ"); q.locator("#free").fill("全体の字"); photo(None)
        t0 = q.evaluate(TABS).split("|")[0]; press_side("1"); onside()
        check("サイドボタン 例 1: 赤メモと写真が一緒にサイドチャットへ送られ、行メモと写真が消えて未送信バッジが 1 減る", re.fullmatch(r"【サイドで聞く】10:06 の返事の 1\n「見出しの地を濃くする。」\nこの字は？\n📎 \S+\.png", asks[-1]) is not None and waitlog("この字は？\n📎 ") and t0 == "メイン2" and q.evaluate(TABS).startswith("メイン1|"), (asks[-1], t0, q.evaluate(TABS)))
        left = (memos(), q.locator("#free").input_value(), q.evaluate("drafts.get(curName()).imgs.map((i) => i.pin ?? '全体')"))
        q.locator("#stabs button[data-n='0']").click(); q.locator("#send").click(); q.wait_for_function("!document.querySelector('.pin')", timeout=8000)
        check("サイドボタン 例 4: ほかの行メモ・全体メモ欄の字・行メモに付いていない写真は残り、そのまま元の会話へ送れる (消えた行メモと写真は入らない)", left == ([["2", "残す行メモ", ""]], "全体の字", ["全体"]) and "残す行メモ" in mails[-1]["text"] and "全体の字" in mails[-1]["text"] and "この字は？" not in mails[-1]["text"] and "📎" not in mails[-1]["text"] and len(mails[-1]["images"]) == 1, (left, mails[-1:]))
    blk("サイドボタン 例 1・4", m1)
    def m3():
        clean(); pin(q, "1", "切れる"); q.route("**/side/ask", lambda r: r.abort()); press_side("1"); q.wait_for_timeout(800)
        check("サイドボタン 例 3: 通信が切れて送れなかった時は、行メモを残して理由を出す (上限の 15 本は上の『上限 例 5』)", memos() == [["1", "切れる", ""]] and "送れなかった" in q.locator("#snote").inner_text() and card(q, "1").locator(".ps").is_enabled(), (memos(), q.locator("#snote").text_content()))
        q.unroute("**/side/ask"); n = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100600"))
        q.route("**/side/ask", lambda r: r.fulfill(json={"parent": P, "n": n, "state": "failed", "why": "起動に失敗"})); press_side("1"); onside()
        check("サイドボタン 例 3: サイドチャットの起動に失敗した時も、行メモを残す", memos() == [["1", "切れる", ""]], memos())
        q.unroute("**/side/ask")
    blk("サイドボタン 例 3", m3)
    def m5():
        for label, a, put, tail in (("写真だけ", "1", lambda: (pin(q, "1"), photo("1")), r"\n📎 \S+\.png"), ("選んだ答えだけ", "決めること-ⅰ", lambda: pick("B", memo=True), r"\nB")):
            clean(); put(); press_side(a); onside()
            for _ in range(90):  # 行メモが消えるのは GET /side が返った後の事がある (最大 9 秒。残ったままなら下の check が落ちる)
                if not memos(): break
                q.wait_for_timeout(100)
            check(f"サイドボタン 例 5: 赤メモは空で{label}の行メモは、行の引用とすぐ送られて消える (引用行には移さず、焦点も入れない)", re.fullmatch(r"【サイドで聞く】10:06 の返事の " + a + r"\n「[^\n]+」" + tail, asks[-1] or "") is not None and waitlog(asks[-1]) and memos() == [] and quote() == "" and q.evaluate("document.activeElement === document.body"), (asks[-1], memos(), quote(), q.evaluate("document.activeElement.tagName")))
    blk("サイドボタン 例 5", m5)
    def ma():
        for label, put, change, want in (
                ("赤メモの字", lambda: pin(q, "1", "元の字"), lambda: card(q, "1").locator("textarea").fill("書き換えた字"), [["1", "書き換えた字", ""]]),
                ("写真", lambda: pin(q, "1", "元の字"), lambda: photo("1"), [["1", "元の字", "1"]]),
                ("選んだ答え", lambda: pick("B", memo=True), lambda: pick("A"), [["決めること-ⅰ", "", ""]])):
            clean(); put(); stop("**/side/ask"); press_side(want[0][0]); q.wait_for_timeout(300); change(); go_on("**/side/ask"); onside()
            check(f"サイドボタン: 送っている間に{label}が変わった行メモは残る", memos() == want and waitlog(asks[-1]), (memos(), asks[-1]))
    blk("サイドボタン 送っている間の変更", ma)
    def mb():
        for say in ("写真を待たない", ""):
            clean(); pin(q, "1", say); stop("**/paste"); photo("1", wait=False); press_side("1"); onside(); got = (memos(), asks[-1], quote())
            go_on("**/paste"); q.wait_for_function("drafts.get(curName()).imgs.length === 1", timeout=5000); q.wait_for_timeout(200)
            if say: check("サイドボタン: 写真のアップロードが終わる前に送った行メモは残り、写真は後から付く", got[0] == [["1", say, ""]] and got[1].endswith(say) and got[2] == "" and memos() == [["1", say, "1"]], (got, memos()))
            else: check("サイドボタン: アップロード中の写真だけの行メモは、引用行を出すだけで残る", got[0] == [["1", "", ""]] and got[1] is None and got[2] != "" and memos() == [["1", "", "1"]], (got, memos()))
    blk("サイドボタン アップロード中の写真", mb)
    def mgo():
        clean(); pin(q, "1", "移る前の字"); photo("1"); pin(q, "2", "残す行メモ"); stop("**/side/ask"); press_side("1"); q.wait_for_timeout(300)
        go(q, "段落 30"); pin(q, "7"); card(q, "7").locator("textarea").click(); q.keyboard.type("移った先"); go_on("**/side/ask"); q.wait_for_timeout(1500); q.keyboard.type("の字")
        there = (memos(), q.evaluate(CUR), q.evaluate(TABS).split("|")[0])
        q.evaluate("document.getElementById('next').click()"); q.wait_for_function("document.querySelector('#reply').innerText.includes('余白を広げる')", timeout=8000); q.wait_for_timeout(600)
        back = (memos(), q.evaluate("drafts.get(curName()).imgs.length")); q.locator("#send").click(); q.wait_for_function("!document.querySelector('.pin')", timeout=8000)
        check("サイドボタン: 返事を待つ間に別の返事へ移っても、押した返事の行メモと写真だけが消え、移った先の行メモ・焦点・画面は変わらない", asks[-1].splitlines()[2] == "移る前の字" and there == ([["7", "移った先の字", ""]], "0", "メイン1") and back == ([["2", "残す行メモ", ""]], 0) and "残す行メモ" in mails[-1]["text"] and "移る前の字" not in mails[-1]["text"] and "📎" not in mails[-1]["text"] and mails[-1]["images"] == [], (there, back, mails[-1:]))
    blk("サイドボタン 別の返事へ移った時", mgo)
    def mf():
        clean(); pin(q, "1", "送る"); stop("**/side/ask"); press_side("1"); q.wait_for_timeout(300); q.locator("#ctext").click(); q.keyboard.type("書きかけ")
        cdp = q.context.new_cdp_session(q); cdp.send("Input.imeSetComposition", {"text": "へんかん", "selectionStart": 4, "selectionEnd": 4})
        go_on("**/side/ask"); onside(); cdp.send("Input.insertText", {"text": "変換"}); q.wait_for_timeout(200); cdp.detach()
        check("サイドボタン: 返事を待つ間に別の入力欄へ移した焦点と変換は、行メモが消えた後も残る", memos() == [] and q.evaluate("[document.activeElement.id, document.activeElement.value]") == ["ctext", "書きかけ変換"], (memos(), q.evaluate("[document.activeElement.id, document.activeElement.value]")))
    blk("サイドボタン 待つ間の焦点", mf)
    def mkeep():
        clean(); pin(q, "1", "最後の 1 つ"); stop("**/side/ask"); press_side("1"); q.wait_for_timeout(300); q.locator("#free").click(); q.keyboard.type("全体の"); go_on("**/side/ask"); onside(); q.keyboard.type("字")
        check("サイドボタン: 返事を待つ間に全体メモ欄へ書き始めた時、最後の 1 つの行メモは残す (消すとまとめ送信枠ごと隠れて、書いている字と焦点が無くなる)", [x[0] for x in memos()] == ["1"] and q.evaluate("[document.activeElement.id, document.activeElement.value]") == ["free", "全体の字"], (memos(), q.evaluate("[document.activeElement.id, document.activeElement.value]")))
        clean(); pin(q, "1", "押した行メモ"); pin(q, "2", "ほかの行メモ"); stop("**/side/ask"); press_side("1"); q.wait_for_timeout(300); late = []; hold_mail = lambda r: late.append(r); url = lambda u: u.endswith("/send") and not u.endswith("/side/send")
        q.route(url, hold_mail); q.locator("#send").click(); q.wait_for_timeout(300); go_on("**/side/ask"); onside(); mid = [x[0] for x in memos()]; late.pop().fulfill(json={}); q.unroute(url, hold_mail); q.wait_for_timeout(600)
        check("サイドボタン: 元の会話へ送っている途中は行メモを残し、送り終えたら全部消える (先に消すと、送れたほかの行メモが残る)", mid == ["1", "2"] and memos() == [], (mid, memos()))
    blk("サイドボタン 残す時", mkeep)
    def m2x():  # 例 5: 続けて 2 回押しても 1 本・同じ文は 1 回。2 回目は 1 回目の結果 (新しいサイドチャットタブ・行メモが消える) が画面に出る前に押す
        opens = []; q.on("request", lambda r: r.method == "POST" and r.url.endswith("/side/open") and opens.append(1))
        js = lambda sel: q.evaluate(f"document.querySelector('{sel}')?.click()")  # 押せない間 (disabled) のボタンも、押した事にして試す
        clean(); pin(q, "1", "二度押し"); k, a0 = len(branches()), len(asks); stop("**/side/ask"); press_side("1"); q.wait_for_timeout(100); card(q, "1").locator(".ps").evaluate("b => b.click()"); go_on("**/side/ask"); onside(); sent = waitlog("二度押し\n")
        q.wait_for_timeout(800); check("例 5: 同じ行メモのサイドボタンを続けて 2 回押しても、開くのは 1 本で、同じ文は 1 回だけ届く (送る間)", sent and len(asks) == a0 + 1 and len(branches()) == k + 1 and log().count("二度押し\n") == 1, (len(asks) - a0, len(branches()) - k, log().count("二度押し\n")))
        clean(); pin(q, "1", "鍵で二度"); k, a0 = len(branches()), len(asks); card(q, "1").locator("textarea").focus(); stop("**/side?*"); q.keyboard.press("Shift+Meta+Enter")
        for _ in range(50):
            if len(asks) > a0: break
            q.wait_for_timeout(100)
        q.wait_for_timeout(300); q.keyboard.press("Shift+Meta+Enter"); q.wait_for_timeout(300); mid = len(asks) - a0; go_on("**/side?*"); onside(); q.wait_for_timeout(800)
        check("例 5: ⇧⌘Enter を続けて 2 回押しても 1 本 (送った後、サイドチャットの一覧が返る前の 2 回目)", mid == 1 and len(asks) == a0 + 1 and len(branches()) == k + 1, (mid, len(asks) - a0, len(branches()) - k))
        clean(); k, o0 = len(branches()), len(opens); stop("**/side?*"); js("#stabs .add")
        for _ in range(50):
            if len(opens) > o0: break
            q.wait_for_timeout(100)
        q.wait_for_timeout(300); js("#stabs .add"); q.wait_for_timeout(300); mid = len(opens) - o0; go_on("**/side?*"); onside(); q.wait_for_timeout(800)
        check("例 5: 『＋』を続けて 2 回押しても 1 本 (開いた後、サイドチャットの一覧が返る前の 2 回目)", mid == 1 and len(opens) == o0 + 1 and len(branches()) == k + 1, (mid, len(opens) - o0, len(branches()) - k))
    blk("例 5 (続けて 2 回)", m2x)
    b.close()
print("FAIL" if fail else "ALL OK")
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
# ---- サイドチャットの自分の吹き出し (送ったがまだ返事の記録に出ていない文): 送ったサイドチャットにだけ出て、答えの後に残らない。新しい state で起動し直す ----
export HS="$TMP/herdr-wait.json"  # 前の節の server を止めた後も生き残った偽 herdr は前の $HS へ書く
STATE="$TMP/state-wait"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
: > "$HLOG"
# 本筋の返事 6 つ (10:00〜10:05)。上の画面の節と同じ
python3 - "$STATE" "$P" <<'PY'
import json, sys
st, P = sys.argv[1:3]
for i in range(6):
    name = f"20261129-10{i:02d}00-main{i}"
    json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": f"2026-11-29T10:{i:02d}:00+09:00", "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "依頼 " + name}, open(f"{st}/history/{name}.json", "w"))
    body = ("| 案 | 内容 | 理由 |\n|---|---|---|\n| A | 濃い見出し | 暗い背景で読める |\n| B | 薄い見出し | 明るい背景向け |\n\n" + "".join(f"{k}\\. 段落 {k} の本文。\n\n" for k in range(1, 31))) if i == 5 else f"1\\. 返事 {i} の本文。\n"
    open(f"{st}/history/{name}.md", "w").write(body)
PY
start
uv run --with playwright python - "$BASE" "$STATE" "$HLOG" "${SHOTS:-}" <<'PYEOF'
import json, os, sys, time, datetime
from playwright.sync_api import sync_playwright
base, state, hlog, shots = sys.argv[1:5]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
    if not cond: print("  偽 herdr の記録:", *[x for x in open(hlog) if x.startswith(("tab create", "pane send-text"))], sep="    ")
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent).join('|')"
WAITS = "[...document.querySelectorAll('#spanel .q.wait')].map(q => q.textContent)"
QS = "[...document.querySelectorAll('#spanel .q')].map(q => q.textContent)"
IDLE = "(() => { const b = sideData?.branches.find((x) => x.n === sideTab); return !!b && !b.queue?.length; })()"  # 見ているサイドチャットの queue が空 (吹き出しは送った文の控えから描かれる)
def waitlog(s, t=10):
    end = time.time() + t
    while time.time() < end:
        if s in open(hlog).read(): return True
        time.sleep(0.2)
    return False
def until(pg, js, t=8000):
    try: pg.wait_for_function(js, timeout=t); return True
    except Exception: return False
def reply(name, sid, pane, body, prompt):  # サイドチャットの返事の記録 (hook の代わり)
    ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
    open(f"{state}/history/{name}.md", "w").write(body)
def card(pg, a): return pg.locator(".pin").filter(has=pg.locator(f'b[title="{a}"]'))
def ask(pg, a, c):  # 行に赤ペン → ひとこと → サイドボタン
    pg.locator(f'#reply [data-anchor="{a}"]').first.click(); pg.wait_for_timeout(300)
    card(pg, a).locator("textarea").fill(c); pg.wait_for_timeout(100)
    card(pg, a).locator(".ps").click()
    pg.wait_for_function("document.querySelector('#stabs .cur .bubble')", timeout=8000)
def say(pg, t):  # サイド入力欄から送り、返事を待つ (待つ間は次を送れない)
    pg.locator("#spanel textarea").fill(t); pg.keyboard.press("Meta+Enter"); until(pg, "!sideSending")
def go(pg, btn, text):  # ◀ / ▶ で返事を移る
    pg.evaluate(f"document.getElementById('{btn}').click()")
    pg.wait_for_function(f"document.querySelector('#reply')?.innerText.includes('{text}')", timeout=8000); pg.wait_for_timeout(600)
def tab(pg, n): pg.locator(f"#stabs button[data-n='{n}']").click(); pg.wait_for_timeout(400)
X = "【サイドで聞く】10:05 の返事の 表 B\n「B | 薄い見出し | 明るい背景向け」\n問い X"
Z = "【サイドで聞く】10:04 の返事の 1\n「返事 4 の本文。」\n問い Z"
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000)
    pg.wait_for_function("document.querySelector('#stabs .add:enabled') && !document.querySelector('#stabs [data-n=\"0\"]')", timeout=8000)
    # 10:05 の返事のサイドチャット (pane p2): サイドボタンで問い X、続けてサイド入力欄から問い Y。2 つとも届いてから、記録を 1 つ (依頼は後の Y だけ。2 つが 1 回の返事に入った形)
    ask(pg, "表 B", "問い X"); say(pg, "問い Y")
    sent = waitlog("問い X") and waitlog("send-text wS:p2 問い Y")
    reply("20261129-110100-sideA", "a0000000-0000-4000-8000-0000000000a1", "wS:p2", "答え X と Y。", "問い Y")
    drawn = until(pg, "document.querySelector('#spanel .sm').innerText.includes('答え X と Y')"); pg.wait_for_timeout(2500)  # 2 秒ごとの読み直しを 1 回待つ
    check("例 2: 続けて送った 2 つの問いが 1 回の返事に入っても、答えの後に『まだ答えの来ていない文』は残らない", sent and drawn and pg.evaluate(WAITS) == [], (sent, drawn, pg.evaluate(QS)))
    if shots: pg.screenshot(path=f"{shots}/side-wait-2.png")
    # 答えの前に問い W を送ったまま × で閉じ、10:04 の返事のサイドボタンで次のサイドチャット (pane p3、番号 1 を使い直す) を開いて問い Z
    say(pg, "問い W"); sent = waitlog("send-text wS:p2 問い W")
    pg.locator("#stabs .x[data-x='1']").click(); closed = until(pg, f"!{TABS}.includes('×')")
    go(pg, "prev", "返事 4"); ask(pg, "1", "問い Z")
    idle = waitlog("問い Z") and until(pg, IDLE); pg.wait_for_timeout(500)
    check("例 1: 前のサイドチャットを閉じた後に別の返事のサイドボタンで開いたサイドチャットには、答えの前から問い Z だけが出る (前のサイドチャットの問い X・W は出ない)", sent and closed and idle and pg.evaluate(WAITS) == [Z], (sent, closed, idle, pg.evaluate(QS)))
    reply("20261129-110300-sideB", "b0000000-0000-4000-8000-0000000000b2", "wS:p3", "答え Z。\n\n終了: OK", Z)
    drawn = until(pg, "document.querySelector('#spanel .sm').innerText.includes('答え Z')"); pg.wait_for_timeout(2500)
    check("例 1: 答えの後も、出るのは問い Z と答えだけ", drawn and pg.evaluate(QS) == [Z] and pg.evaluate(WAITS) == [], (drawn, pg.evaluate(QS)))
    if shots: pg.screenshot(path=f"{shots}/side-wait-1.png")
    # 例 4: 古い短い記録『A』が後の文『A で進めて』の頭に当たっても、まだ答えの来ていない前の文を消さない
    say(pg, "A"); waitlog("send-text wS:p3 A")
    reply("20261129-110400-sideB", "b0000000-0000-4000-8000-0000000000b2", "wS:p3", "答え A。", "A")
    drawn = until(pg, "document.querySelector('#spanel .sm').innerText.includes('答え A')")
    say(pg, "問い V"); waitlog("send-text wS:p3 問い V"); say(pg, "A で進めて")
    idle = waitlog("send-text wS:p3 A で進めて") and until(pg, IDLE); pg.wait_for_timeout(2500)
    check("例 4: 答えの来ていない問い V と『A で進めて』は、前の記録『A』があっても自分の吹き出しで出たまま", drawn and idle and pg.evaluate(WAITS) == ["問い V", "A で進めて"], (drawn, idle, pg.evaluate(QS)))
    # 例 4: 『C』『問い U』『C で進めて』を記録『C』が着く前に送る。記録『C』は C で答えた所までを消し、読み直しをもう 1 回しても U と『C で進めて』を消さない (前の V・A で進めて は C より前に送ったので答えられた扱い)
    say(pg, "C"); say(pg, "問い U"); say(pg, "C で進めて"); sent = waitlog("send-text wS:p3 C で進めて")
    reply("20261129-110500-sideB", "b0000000-0000-4000-8000-0000000000b2", "wS:p3", "答え C。", "C")
    drawn = until(pg, "document.querySelector('#spanel .sm').innerText.includes('答え C')"); pg.wait_for_timeout(2500)
    check("例 4: 記録『C』が後から着いても、読み直しの後まで問い U と『C で進めて』は自分の吹き出しで出たまま", sent and drawn and pg.evaluate(WAITS) == ["問い U", "C で進めて"], (sent, drawn, pg.evaluate(QS)))
    # 例 3: 同じ元の会話に 10:04 (番号 1) と 10:05 (番号 2、pane p4) の 2 本。10:05 で送った答えの前の問い S は、10:04 に切り替えると出ず、戻すと出る
    go(pg, "next", "段落 30"); ask(pg, "表 A", "問い S")
    idle = waitlog("問い S") and until(pg, IDLE); pg.wait_for_timeout(500)
    two = pg.evaluate("sideData.branches.map((x) => x.n).join()") == "1,2"
    here = any(t.endswith("問い S") for t in pg.evaluate(WAITS))
    tab(pg, 1); there = pg.evaluate(QS)
    tab(pg, 2); back = any(t.endswith("問い S") for t in pg.evaluate(WAITS))
    check("例 3: サイドチャットが 2 本ある時、片方で送った問いは、サイドチャットタブでもう片方に切り替えると出ず、戻すと出る", two and idle and here and not any("問い S" in t for t in there) and back, (pg.evaluate(TABS), idle, here, there, back))
    b.close()
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
# ---- Rex の会話の ＋: Rex が止まっている時も、サイドチャットが 15 本ある時も押せて、理由の 1 行が出る (herdr の会話の ＋ は上の『上限 例 1〜5』)。偽の rex はいつも『server が居ない』 ----
STATE="$TMP/state3"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
printf '#!/bin/sh\necho "Error: no Rex server is running at /tmp/rmv-side-test/rex.sock" >&2; exit 4\n' > "$TMP/rex"; chmod +x "$TMP/rex"
python3 - "$STATE" <<'PY'
import json, sys
name = "20261210-100000-rex"
json.dump({"cwd": "/tmp/proj", "session_id": "33333333-3333-4333-8333-333333333333", "ts": "2026-12-10T10:00:00+09:00", "terminal": None, "rex_block": "block:00000000-0000-7000-8000-0000000000b1", "rex_server": "unix:///tmp/rmv-side-test/rex.sock", "prompt": "依頼"}, open(f"{sys.argv[1]}/history/{name}.json", "w"))
open(f"{sys.argv[1]}/history/{name}.md", "w").write("1\\. Rex の返事の本文。\n")
PY
RMV_REX_BIN="$TMP/rex" start
uv run --with playwright python - "$BASE" "$STATE" "${SHOTS:-}" <<'PYEOF'
import json, sys
from playwright.sync_api import sync_playwright
base, state, shots = sys.argv[1:4]
fail = 0
def press(label, want, shot):
    global fail
    pg.reload()
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('Rex の返事の本文')", timeout=10000)
    got = "＋ が無いか、押せない"
    try:
        pg.locator("#stabs .add:not([disabled])").click(timeout=5000)
        pg.wait_for_function("document.querySelector('#snote .why')?.innerText", timeout=8000)
        got = pg.locator("#snote .why").inner_text()
        pg.wait_for_timeout(2500)  # 2 秒ごとの読み直しの後も
        if pg.locator("#stabs .add").is_disabled(): got += " (その後 ＋ が押せない)"
    except Exception: pass
    if shots: pg.screenshot(path=f"{shots}/{shot}.png")
    print(("ok   " if got == want else "FAIL ") + label + ("" if got == want else f" (got {got})"))
    fail += got != want
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    pg.goto(base)
    press("Rex の会話: Rex が止まっている時も ＋ を押せて、理由が出る。その後ももう一度押せる", "Rex が動いていない。Rex を開いてから ＋ を押す", "rex-down")
    json.dump({"11111111-1111-4111-8111-111111111111": [{"n": n, "pane": f"wS:p{n + 1}", "tab": f"wS:t{n + 1}", "socket": None, "sid": None, "state": "failed", "made": "2026-12-10T01:00:00.000Z", "why": "起動に失敗"} for n in range(1, 16)]}, open(f"{state}/side.json", "w"))
    press("Rex の会話: 枝が 15 本ある時も ＋ を押せて、理由が出る。その後ももう一度押せる", "サイドが上限の15本で新しく開けなかった。下の×で1つ止めると開ける。", "rex-limit")
    b.close()
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
# ---- 会話を切り替えた時: 2 秒おきの見回りを待たずに読み直す。偽の会話 4 本 (上から 10:05 なし・10:04 あり・10:03 なし・10:02 あり)。見回りを止めた画面で見るので、出た GET /side は切り替えの分だけ ----
export HS="$TMP/herdr4.json"
STATE="$TMP/state4"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
python3 - "$STATE" "$HS" <<'PY'
import json, sys
st, hs = sys.argv[1:3]; panes, side = {}, {}
def rec(name, sid, pane, ts, body): json.dump({"cwd": f"/tmp/{pane[:2]}", "session_id": sid, "ts": ts, "terminal": None, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": "依頼"}, open(f"{st}/history/{name}.json", "w")); open(f"{st}/history/{name}.md", "w").write(body)
for k, m in enumerate((5, 4, 3, 2)):
    sid, w = f"{m}0000000-0000-4000-8000-00000000000{m}", f"w{k}"
    panes[f"{w}:p1"] = {"tab": f"{w}:t1", "ws": w, "agent": "claude"}
    rec(f"20261129-090{m}00-old{m}", sid, f"{w}:p1", f"2026-11-29T09:0{m}:00+09:00", f"1\\. 会話 {m} の古い返事\n")
    rec(f"20261129-100{m}00-conv{m}", sid, f"{w}:p1", f"2026-11-29T10:0{m}:00+09:00", f"1\\. 会話 {m} の返事\n")
    if k % 2:
        b = sid.replace("-0000-4000", "-00bb-4000"); panes[f"{w}:p2"] = {"tab": f"{w}:t2", "ws": w, "agent": "claude", "term": w}
        rec(f"20261129-110{m}00-side{m}", b, f"{w}:p2", f"2026-11-29T11:0{m}:00+09:00", "1\\. サイドの返事\n")
        side[sid] = [{"n": 1, "pane": f"{w}:p2", "tab": f"{w}:t2", "term": w, "socket": None, "sid": b, "state": "live", "made": f"2026-11-29T02:0{m}:00.000Z", "reply": f"20261129-100{m}00-conv{m}.md", "replyTs": f"2026-11-29T10:0{m}:00+09:00"}]
json.dump({"next": 3, "panes": panes}, open(hs, "w")); json.dump(side, open(f"{st}/side.json", "w"))
PY
start
uv run --with playwright python - "$BASE" "$STATE" "$HS" "$TMP/projects" "${SHOTS:-}" <<'PYEOF'
import datetime, json, os, re, sys
from playwright.sync_api import sync_playwright
base, state = sys.argv[1:3]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent + (b.classList.contains('cur') ? '*' : '')).join('|')"
# /history の poll も一覧の復旧時に sideLoad を呼ぶので、サイドチャットの見回りだけを止める。
NOWATCH = "(() => { const f = window.setInterval; window.setInterval = (g, ...a) => g !== window.poll && /sideLoad/.test(g) ? 0 : f(g, ...a); })()"
def remade(parent, n):
    path = f"{state}/side.json"
    with open(path) as f:
        sd = json.load(f)
    branch = next(b for b in sd[parent] if b["n"] == n)
    made = datetime.datetime.fromisoformat(branch["made"].replace("Z", "+00:00"))
    branch["made"] = (made + datetime.timedelta(seconds=1)).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    with open(f"{path}.tmp", "w") as f:
        json.dump(sd, f)
    os.replace(f"{path}.tmp", path)
    return branch["made"]
with sync_playwright() as p:
    b = p.chromium.launch()
    def page(watch=False, video=None, first="会話 5 の返事"):  # first = 開いた時に出ている返事の字 (後の節では新しい返事が先頭に来る)
        pg = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo", **({"record_video_dir": video, "record_video_size": {"width": 1700, "height": 800}} if video else {})).new_page()
        if not watch: pg.add_init_script(NOWATCH)
        pg.gets, pg.held, pg.mode = [], [], "go"  # GET /side の行・止めている返事・今の扱い (go = 通す / hold = 止める / fail = 500)
        def side(r):
            pg.gets.append(r.request.url.split("conv")[-1].split("old")[-1][0])
            pg.held.append(r) if pg.mode == "hold" else r.fulfill(status=500, body="試験の失敗") if pg.mode == "fail" else r.continue_()
        pg.route("**/side?*", side)
        pg.goto(base); pg.wait_for_function(f"document.querySelector('#reply')?.innerText.includes('{first}') && sideFor === curName() && document.querySelectorAll('#cchips .chip').length >= 4", timeout=10000)
        pg.locator("#cchips .chip").first.click(); pg.wait_for_timeout(500)  # 表示中の会話 (一番上の行) を選ぶ
        pg.evaluate(f"(() => {{ const t = () => {TABS}; window.__tabs = [t()]; new MutationObserver(() => {{ if (__tabs.at(-1) !== t()) __tabs.push(t()); }}).observe(document.getElementById('stabs'), {{ subtree: true, childList: true, attributes: true }}); }})()")
        pg.gets.clear(); return pg
    def until(pg, js, t=5000):  # 来なければ例外で止めず False (直す前の版は FAIL として数える)
        try: pg.wait_for_function(js, timeout=t)
        except Exception: return False
        return True
    def move(pg, key, m): pg.keyboard.press(key); return until(pg, f"document.querySelector('#reply').innerText.includes('会話 {m} の返事')")
    pg = page()
    ok = move(pg, "ArrowDown", 4) and until(pg, f"{TABS} === 'メイン*|10:04×|＋'")
    check("切り替え 例 1: サイドチャットのある会話へ移ると、見回りを待たずにその会話のサイドチャットタブが出る (GET /side は 1 回)", ok and pg.gets == ["4"], (pg.evaluate(TABS), pg.gets))
    pg.mode = "hold"; ok = move(pg, "ArrowDown", 3) and until(pg, f"{TABS} === '＋'")
    check("切り替え 例 2: 無い会話へ移ると、GET /side の返事が来る前に前の会話のサイドチャットタブが消える。＋ は残る", ok and len(pg.held) == 1, (pg.evaluate(TABS), pg.gets))
    while pg.held: pg.held.pop().continue_()
    pg.mode = "go"; pg.wait_for_timeout(500); move(pg, "ArrowUp", 4); until(pg, f"{TABS}.includes('10:04')"); move(pg, "ArrowUp", 5); until(pg, "sideFor === curName()")
    # 例 3: 1 つ目 (10:04、サイドチャットあり) の返事を止めたまま 3 つ先へ。放すと、途中の分は捨てて最後の会話だけを読む
    pg.gets.clear(); pg.evaluate("__tabs.length = 1; __tabs[0] = '＋'"); pg.mode = "hold"
    move(pg, "ArrowDown", 4); pg.wait_for_timeout(300); one = len(pg.held); move(pg, "ArrowDown", 3); move(pg, "ArrowDown", 2); pg.wait_for_timeout(300); still = list(pg.gets)
    pg.mode = "go"
    while pg.held: pg.held.pop(0).continue_()
    ok = until(pg, f"{TABS} === 'メイン*|10:02×|＋'"); pg.wait_for_timeout(800); seen = pg.evaluate("__tabs")
    check("切り替え 例 3: ↓ を続けて 3 つ先まで移ると、最後の会話のサイドチャットタブだけが出る (途中の会話の分は出ない・後から上書きしない)", ok and one == 1 and seen == ["＋", "メイン*|10:02×|＋"], (one, seen))
    check("切り替え 例 3: 返事を待つ間は GET /side を重ねず、返ったら最後の会話の分だけを出す", still == ["4"] and pg.gets == ["4", "2"], (still, pg.gets))
    # 例 4: 同じ会話の中で前の返事へ移る・新しい返事が届く。選んだサイドチャットタブ・書きかけ・引用行・青行メモがそのまま残り、一瞬も消えない
    pg.locator('#reply [data-anchor="1"]').first.click(); pg.locator(".pin .ps").first.click(); until(pg, "!document.querySelector('#spanel .sq').hidden")
    P2 = "20000000-0000-4000-8000-000000000002"; nb = max(json.load(open(f"{state}/side.json"))[P2], key=lambda x: x["made"])  # サイドボタンは新しいサイドチャット (·2) を開くので、その pane に返事を置いて青行メモを付ける
    json.dump({"cwd": "/tmp/w3", "session_id": "20000000-00cc-4000-8000-000000000002", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "herdr_pane": nb["pane"], "herdr_tab": nb["tab"], "prompt": "依頼"}, open(f"{state}/history/20261129-115900-side2b.json", "w")); open(f"{state}/history/20261129-115900-side2b.md", "w").write("1\\. 2 本目の返事\n")
    pg.locator(f"#stabs button[data-n='{nb['n']}']").click(); until(pg, "document.querySelector('#spanel .sm .a [data-pin]')", 8000)  # 見回りを止めた画面なので、サイドチャットタブを押して読み直す
    pg.locator("#spanel .sm .a [data-pin]").first.click(); until(pg, "document.activeElement?.matches('#spanel .sp .spin textarea')"); pg.keyboard.type("青メモの字"); pg.locator("#spanel .si textarea").fill("書きかけ"); pg.wait_for_timeout(300)
    KEEP = "(() => { const q = document.querySelector('#spanel .sq'); return [document.getElementById('spanel').hidden, document.querySelector('#spanel .si textarea').value, q.hidden ? '' : q.innerText, [...document.querySelectorAll('#spanel .sp textarea')].map((t) => t.value).join()]; })()"
    pg.evaluate("[...document.querySelectorAll('.pin button[data-x]')].forEach((x) => x.click())"); pg.wait_for_timeout(300)  # 元の会話の行メモを外す (書きかけがあると新しい返事に替わらない)
    k0, t0 = pg.evaluate(KEEP), pg.evaluate(TABS)
    pg.evaluate("__tabs.length = 1"); pg.evaluate(f"__tabs[0] = {TABS}; window.__gone = 0; new MutationObserver(() => {{ if (document.getElementById('spanel').hidden) __gone++; }}).observe(document.getElementById('spanel'), {{ attributes: true }})"); pg.gets.clear()
    pg.evaluate("document.getElementById('prev').click()"); ok = until(pg, "document.querySelector('#reply').innerText.includes('会話 2 の古い返事') && sideFor === curName()"); k1 = pg.evaluate(KEEP)
    pg.evaluate("document.getElementById('next').click()"); ok = until(pg, "document.querySelector('#reply').innerText.includes('会話 2 の返事') && sideFor === curName()") and ok
    json.dump({"cwd": "/tmp/w3", "session_id": "20000000-0000-4000-8000-000000000002", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "herdr_pane": "w3:p1", "herdr_tab": "w3:t1", "prompt": "次の依頼"}, open(f"{state}/history/20261129-120000-conv2.json", "w")); open(f"{state}/history/20261129-120000-conv2.md", "w").write("1\\. 会話 2 の新しい返事\n")
    ok = until(pg, "document.querySelector('#reply').innerText.includes('会話 2 の新しい返事') && sideFor === curName()", 8000) and ok; pg.wait_for_timeout(500); k2 = pg.evaluate(KEEP)
    check("切り替え 例 4: 同じ会話の中で返事を移っても新しい返事が届いても、選んだサイドチャットタブ・書きかけ・引用行・青行メモが残り、一瞬も消えない", ok and k0 == k1 == k2 and k0[:2] == [False, "書きかけ"] and k0[2] and k0[3] == "青メモの字" and re.fullmatch(r"メイン\d*\|10:02×\|10:02·2\d*×\*\|＋", t0) and (lambda s: s[1:] == [s[0].replace("10:02×", "10:02~1×").replace("·2", "·2~1")])(pg.evaluate("__tabs")) and pg.evaluate("__gone") == 0, (ok, k0, k1, k2, pg.evaluate("[__tabs, __gone]")))
    check("切り替え 例 4: 読み直しは返事 1 つに 1 回", pg.gets == ["2"] * 3, pg.gets)
    # 読み直しを挟まず番号が使い直された一覧を読み、古い下書き・引用行・青行メモが混ざらないことを見る
    new_made = remade(P2, nb["n"])
    pg.evaluate("sideLoad()")
    ok = until(pg, f"sideCur()?.made === {json.dumps(new_made)}")
    check("同じ番号のサイドチャットが開き直されたら、書きかけ・引用行・青行メモが出ない", ok and pg.evaluate(KEEP) == [False, "", "", ""], pg.evaluate(KEEP))
    pg.request.post(f"{base}/side/close", data={"parent": P2, "n": nb["n"], "made": new_made}, headers={"origin": base}); pg.context.close()  # ·2 を閉じて、この後の節を 1 本ずつで始める
    for e in ("json", "md"): os.remove(f"{state}/history/20261129-120000-conv2.{e}"); os.remove(f"{state}/history/20261129-115900-side2b.{e}")
    # GET /side の失敗: すぐの読み直しは 1 回だけで繰り返さない。次は 2 秒おきの見回りが拾う
    pg = page(); pg.mode = "fail"; move(pg, "ArrowDown", 4); pg.wait_for_timeout(1500)
    check("切り替え: GET /side が失敗しても、すぐの読み直しは繰り返さない (1 回)", pg.gets == ["4"], pg.gets); pg.context.close()
    pg = page(watch=True); pg.mode = "fail"; move(pg, "ArrowDown", 4); until(pg, "sideFor === curName()"); pg.mode = "go"
    check("切り替え: GET /side が失敗した後は、2 秒おきの見回りが拾ってサイドチャットタブが出る", until(pg, f"{TABS} === 'メイン*|10:04×|＋'", 8000), (pg.evaluate(TABS), pg.gets))
    # × を押している間に、新着で会話が替わる: 離しても、替わった先の同じ番号のサイドチャットを閉じない (↓ で移ると画面の中の click で押している間が終わり、この場面にならない)。閉じる口は手前で受ける (直す前の版でも、後の確かめが使うサイドチャットを残す)
    def newest(m):  # 会話 m に新しい返事を届け、『最新』を見ている画面がその会話へ替わって、サイドの一覧を読み終えるまで
        f = f"{state}/history/20261129-12000{6 - m}-new{m}"; k = 5 - m
        json.dump({"cwd": f"/tmp/w{k}", "session_id": f"{m}0000000-0000-4000-8000-00000000000{m}", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "herdr_pane": f"w{k}:p1", "herdr_tab": f"w{k}:t1", "prompt": "次の依頼"}, open(f + ".json", "w")); open(f + ".md", "w").write(f"1\\. 会話 {m} の新しい返事\n")
        return until(pg, f"document.querySelector('#reply').innerText.includes('会話 {m} の新しい返事') && sideFor === curName() && sideData.parent[0] === '{m}' && sideData.branches.length === 1", 8000)
    shut = []; pg.route("**/side/close", lambda r: (shut.append(r.request.post_data), r.fulfill(json={"ok": True})))
    pg.evaluate("pickChip('')"); ok = newest(4) and until(pg, f"{TABS} === 'メイン*|10:04~1×|＋'")
    r = pg.locator("#stabs button[data-n='1'] .x").bounding_box(); pg.mouse.move(r["x"] + r["width"] / 2, r["y"] + r["height"] / 2); pg.mouse.down()
    ok = newest(2) and ok; pg.mouse.up(); pg.wait_for_timeout(600)
    check("× を押している間に会話が替わると、離しても何も閉じず、列は今の会話の物になる", ok and shut == [] and until(pg, f"{TABS} === 'メイン*|10:02~1×|＋'"), (ok, shut, pg.evaluate(TABS)))
    for e in ("json", "md"): os.remove(f"{state}/history/20261129-120002-new4.{e}"); os.remove(f"{state}/history/20261129-120004-new2.{e}")
    # ---- 元の会話が進んだ数の印: サイドチャットを開いた (made) 後に増えた元の会話の返事の数を、サイドチャットタブに『~3』と出し、Hand off Main の文にも 1 行入れる。10:04 の会話 (サイドチャットは 11:04 に開いた) で見る ----
    AHEAD = "[...document.querySelectorAll('#stabs .ah')].map((x) => x.textContent).join()"
    TITLE = "document.querySelector('#stabs button[data-n=\"1\"]').title"
    def rec(name, ts, body, **more): json.dump({"cwd": "/tmp/w1", "session_id": "40000000-0000-4000-8000-000000000004", "ts": ts, "terminal": None, "herdr_pane": "w1:p1", "herdr_tab": "w1:t1", "prompt": "次の依頼", **more}, open(f"{state}/history/{name}.json", "w")); open(f"{state}/history/{name}.md", "w").write(body)
    pg.context.close(); pg = page(); sends = []; pg.on("request", lambda r: r.url.endswith("/send") and r.method == "POST" and sends.append(r.post_data_json["text"]))
    def hand():  # 10:04 のサイドチャットを開いて Hand off Main。届いた文の全文
        k = len(sends); pg.locator("#stabs button[data-n='1']").click(); pg.locator("#spanel .sho button").click(); until(pg, f"{TABS}.startsWith('メイン*')"); return sends[k:]
    BACK = "サイドの最後の返事 (11:04):\n「1\\. サイドの返事」"
    ok = move(pg, "ArrowDown", 4) and until(pg, f"{TABS} === 'メイン*|10:04×|＋'"); t0 = pg.evaluate(TITLE)
    check("進んだ数: サイドチャットを開いた後に元の会話の返事が増えていなければ、サイドチャットタブは今のまま (時刻は +09:00 と Z を比べる)", ok and t0 == "10:04 の返事「1. 会話 4 の返事」", (pg.evaluate(TABS), t0))
    got = hand(); print("  届いた文 (0 の時):\n" + "\n".join(got))
    check("進んだ数 例 2: 0 の時、Hand off Main の文に進んだ数の行は入らない", got == ["【サイドから】(10:04 の返事のサイド)\n" + BACK], got)
    # 前の返事 (9:04) を開いたまま増やす。表示中の行は替わらないので、GET /side は出ない
    pg.evaluate("document.getElementById('prev').click()"); until(pg, "document.querySelector('#reply').innerText.includes('会話 4 の古い返事') && sideFor === curName()"); pg.wait_for_timeout(300); pg.gets.clear()
    rec("20261129-110500-sub4", "2026-11-29T11:05:00+09:00", "subagent の返事\n", agent={"type": "Explore", "id": "a1"})
    rec("20261129-110501-side4", "2026-11-29T11:05:01+09:00", "1\\. サイドの次の返事\n", session_id="40000000-00bb-4000-8000-000000000004", herdr_pane="w1:p2", herdr_tab="w1:t2")
    rec("20261129-110502-conv5", "2026-11-29T11:05:02+09:00", "1\\. 会話 5 の次の返事\n", cwd="/tmp/w0", session_id="50000000-0000-4000-8000-000000000005", herdr_pane="w0:p1", herdr_tab="w0:t1")
    came = until(pg, "all.some((e) => e.name.includes('110502')) && all.some((e) => e.name.includes('110500')) && sideRows.some((e) => e.name.includes('110501'))"); pg.wait_for_timeout(300)
    check("進んだ数 例 3: subagent・サイドチャット・ほかの会話の返事が増えても、印は何も出ない (未読の印も無い)", came and pg.evaluate(TABS) == "メイン*|10:04×|＋", (came, pg.evaluate(TABS)))
    os.remove(f"{state}/history/20261129-110501-side4.json"); os.remove(f"{state}/history/20261129-110501-side4.md")
    for i in range(3): rec(f"20261129-11060{i}-conv4", f"2026-11-29T11:06:0{i}+09:00", f"1\\. 会話 4 の続き {i}\n")
    ok = until(pg, f"{AHEAD} === '~3'"); got = pg.evaluate(TABS)
    check("進んだ数 例 1: 元の会話の返事が 3 つ増えると、読み直さなくてもサイドチャットタブに『~3』と出る。時刻・×・並びは今のまま", ok and got == "メイン*|10:04~3×|＋" and pg.evaluate("document.querySelector('#reply').innerText.includes('会話 4 の古い返事')") and pg.gets == [], (got, pg.gets))
    check("進んだ数: 重ねた時の説明は今までの字の後ろに『元の会話はこの後 3 返事進んでいる』", pg.evaluate(TITLE) == t0 + " 元の会話はこの後 3 返事進んでいる", pg.evaluate(TITLE))
    got = hand(); print("  届いた文 (3 の時):\n" + "\n".join(got))
    check("進んだ数 例 2: 3 の時、頭の行のすぐ下に『元の会話は返事 3 つぶん進んでいる』の 1 行が入る", got == ["【サイドから】(10:04 の返事のサイド)\n(このサイドを開いた後、元の会話は返事 3 つぶん進んでいる)\n" + BACK], got)
    # 古い返事 (9:04) から開く: それより後の返事は 4 つあるが、開いた時に写した分なので出さない。その後に増えた分は、それぞれのサイドチャットタブが自分の数を出す
    pg.locator("#stabs .add").click(); ok = until(pg, f"{TABS}.includes('09:04')"); pg.wait_for_timeout(500)
    check("進んだ数: 古い返事から開いた直後は、その新しいサイドチャットタブに何も出ない", ok and pg.evaluate(TABS) == "メイン|09:04×*|10:04~3×|＋", pg.evaluate(TABS))
    rec("20261129-110700-conv4", (datetime.datetime.now().astimezone() + datetime.timedelta(seconds=2)).isoformat(timespec="seconds"), "1\\. 会話 4 の続き 3\n")
    check("進んだ数: 次に増えた時は、サイドチャットタブごとに開いた時からの数が出る", until(pg, f"{AHEAD} === '~1,~4'"), pg.evaluate(TABS))
    # 狭い幅: 時刻だけに縮んだサイドチャットタブにも印が残り、印の幅も入りきるかの判定に入る
    pg.locator("#stabs button[data-n='0']").click(); pg.evaluate("window.__w = innerWidth; addEventListener('resize', () => { __w = innerWidth; })")
    for w in range(700, 200, -5):
        pg.set_viewport_size({"width": w, "height": 800}); pg.wait_for_timeout(60)
        sized = until(pg, f"__w === {w}")  # 描画が重いと resize の知らせが遅れる。その前は幅だけが新しく組み方が古いので、知らせを待って測る
        if not sized or pg.evaluate("sideFit.short"): break
    got = pg.evaluate(f"(() => {{ const s = document.querySelector('#stabs .sl'); return [{TABS}, s.scrollWidth <= s.clientWidth]; }})()")
    check("進んだ数: 入りきらずに時刻だけに縮んだサイドチャットタブにも印が残り、縮めば入りきる", sized and got == ["メイン*|09:04~1×|10:04~4×|＋", True], (w, got)); pg.set_viewport_size({"width": 1700, "height": 800})
    # 会話を切り替える: 前の会話の数は残らない
    pg.evaluate("document.activeElement?.blur()"); pg.evaluate("__tabs.length = 0")
    for _ in range(4):
        pg.keyboard.press("ArrowDown"); pg.wait_for_timeout(700)
        if pg.evaluate("document.querySelector('#reply').innerText.includes('会話 2 の返事')"): break
    ok = until(pg, f"{TABS} === 'メイン*|10:02×|＋'"); seen = pg.evaluate("__tabs")
    check("進んだ数: 別の会話へ移ると、前の会話の数は残らない", ok and not any("10:02" in x and "~" in x for x in seen), (pg.evaluate(TABS), seen))
    # ---- Hand off Main で送った文が元の会話に読まれたら、そのサイドチャットを閉じる (R-203)。読まれた行は偽の記録 ($TMP/projects) に足す。文は偽の herdr が受けた物をそのまま使う。2 秒おきの見回りも動かす ----
    pg.context.close(); hs, proj = sys.argv[3:5]; os.makedirs(f"{proj}/-tmp-w"); open(hs + ".read", "w").close()  # 自動で閉じるのは、サイドの入力欄が空と読めた時だけ
    pg = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo").new_page(); sends = []
    pg.on("request", lambda r: r.url.endswith("/send") and r.method == "POST" and sends.append(r.post_data_json["text"]))
    panes = lambda: json.load(open(hs))["panes"]
    def read(m, text): open(f"{proj}/-tmp-w/{m}0000000-0000-4000-8000-00000000000{m}.jsonl", "a").write(json.dumps({"type": "user", "timestamp": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"), "message": {"role": "user", "content": text}}, ensure_ascii=False) + "\n")
    def conv(m):  # 会話 m へ ↑↓ で移る (並びは届いた順で替わるので、数を決め打ちしない)
        pg.evaluate("document.activeElement?.blur()")
        for key in ["ArrowDown"] * 4 + ["ArrowUp"] * 4:
            was = pg.evaluate("document.querySelector('#reply').innerText")
            if f"会話 {m} の" in was: break
            pg.keyboard.press(key)
            try: pg.wait_for_function("(t) => document.querySelector('#reply').innerText !== t && sideFor === curName()", arg=was, timeout=500)  # 返事の字が替わり、その返事のサイドの一覧を読み終えるまで。端では替わらず、一覧を差し止めた場面では読み終えないので、上限は前の固定の待ちと同じ 500ms
            except Exception: pass
        return until(pg, "sideFor === curName()")
    def press(n=1, text=""):  # サイドチャットタブを開いて Hand off Main。『待ち』が付くまで待つ
        pg.locator(f"#stabs button[data-n='{n}']").click()
        if text: pg.locator("#spanel .si textarea").fill(text)
        pg.locator("#spanel .sho button").click(); return until(pg, f"/^メイン\\d*\\*.*待ち/.test({TABS})")
    draft = lambda: (pg.locator('#reply [data-anchor="1"]').first.click(), until(pg, "document.activeElement?.matches('.pin textarea')"), pg.keyboard.type("元の会話の下書き"), pg.wait_for_timeout(300))
    def cmd(): k = len(sends); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(600); return sends[k:]
    read(4, "前の依頼"); read(2, "前の依頼"); pg.goto(base); until(pg, "document.querySelectorAll('#cchips .chip').length >= 4"); pg.locator("#cchips .chip").first.click(); pg.wait_for_timeout(500)
    conv(4); until(pg, f"{AHEAD} === '~1,~4'"); ok = press(); got = pg.evaluate(TABS)
    css = pg.evaluate("[...document.querySelectorAll('#stabs .sl button')].map((b) => getComputedStyle(b).textDecorationLine === 'underline' && getComputedStyle(b).textDecorationStyle)")
    check("自動で閉じる 例 2: 読まれるまでは、押したサイドチャットタブだけに点線の下線と『待ち』が付いて残る。進んだ数の印と並べてどちらも出る", ok and got == "メイン*|09:04~1×|10:04~4待ち×|＋" and css == [False, "dashed"] and pg.evaluate(TITLE).endswith(" 元の会話はこの後 4 返事進んでいる 元の会話に読まれたら閉じる"), (got, css, pg.evaluate(TITLE)))
    rec("20261129-110800-conv4", (datetime.datetime.now().astimezone() + datetime.timedelta(seconds=2)).isoformat(timespec="seconds"), "1\\. 会話 4 の続き 4\n"); more = until(pg, f"{AHEAD} === '~2,~5'")
    pg.evaluate("window.__w = innerWidth; addEventListener('resize', () => { __w = innerWidth; })")
    for w in range(700, 200, -5):
        pg.set_viewport_size({"width": w, "height": 800}); pg.wait_for_timeout(60)
        sized = until(pg, f"__w === {w}")  # 上の『進んだ数』と同じ: resize の知らせを待って測る
        if not sized or pg.evaluate("sideFit.short"): break
    got = pg.evaluate(f"(() => {{ const s = document.querySelector('#stabs .sl'); return [{TABS}, s.scrollWidth <= s.clientWidth]; }})()"); pg.set_viewport_size({"width": 1700, "height": 800})
    check("自動で閉じる 例 2: 時刻だけに縮んだサイドチャットタブにも、進んだ数の印と『待ち』の両方が残り、縮めば入りきる", sized and got == ["メイン*|09:04~2×|10:04~5待ち×|＋", True], (w, got))
    text = panes()["w1:p1"]["sent"][-1]; read(4, text); ok = until(pg, f"{TABS} === 'メイン*|09:04~2×|＋'", 9000)
    check("自動で閉じる 例 1: 元の会話に読まれると、サイドチャットタブが消えてサイドチャットが止まる。待つ間に元の会話の返事が増えて、進んだ数の行の数が替わっていても閉じる", ok and more and "返事 4 つぶん" in text and "w1:p2" not in panes(), (pg.evaluate(TABS), more, text, list(panes())))
    # 書き始めたら取りやめる: 中のボタンを押しただけの時 (焦点を持ったまま閉じると、続けた ⌘+Enter が元の会話の下書きを送る) と、サイド入力欄に書いた時
    conv(2); until(pg, f"{TABS}.includes('10:02')"); draft(); KEPT = "メイン1|10:02×*|＋"
    ok = press(); pg.locator("#stabs button[data-n='1']").click(); pg.locator("#spanel .si > button").click(); ok = until(pg, f"{TABS} === '{KEPT}'") and ok
    read(2, panes()["w3:p1"]["sent"][-1]); pg.wait_for_timeout(5000); got = (pg.evaluate(TABS), cmd())
    check("自動で閉じる: 待ちのサイドチャットを開いて空のまま『送信』を押すと『待ち』が消え、読まれてもタブが残る。続けた ⌘+Enter は元の会話へ何も送らない", ok and got == (KEPT, []), (ok, got))
    ok = press(); pg.locator("#stabs button[data-n='1']").click(); pg.locator("#spanel .si textarea").fill("書き足し"); ok = until(pg, f"{TABS} === '{KEPT}'") and ok
    read(2, panes()["w3:p1"]["sent"][-1]); pg.wait_for_timeout(5000); got = (pg.evaluate(TABS), pg.locator("#spanel .si textarea").input_value())
    check("自動で閉じる: 待ちの間にサイド入力欄へ書き始めると『待ち』が消え、読まれてもタブと字が残る", ok and got == (KEPT, "書き足し"), (ok, got))
    ok = press(); pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300); conv(3); read(2, panes()["w3:p1"]["sent"][-1])  # 『待ち』のサイドチャットを開いたまま離れる (例 7)
    for _ in range(45):
        if "w3:p2" not in panes(): break
        pg.wait_for_timeout(200)
    away = pg.evaluate("document.querySelector('#reply').innerText.includes('会話 3 の')"); shut = "w3:p2" not in panes(); conv(2); pg.wait_for_timeout(500); got = pg.evaluate(TABS)
    check("自動で閉じる 例 3・例 7: 押した後にそのサイドチャットを開いたまま別の会話へ移っても、読まれると閉じる。戻るとそのサイドチャットタブは無く、メインが出る", ok and away and shut and got == "＋" and pg.locator("#tray").get_attribute("data-count") == "1", (ok, away, shut, got))
    # 見ているだけの時: 閉じる前と後の ⌘+Enter が同じ所 (元の会話) へ行く
    pg.locator("#stabs .add").click(); until(pg, "sideData.branches[0]?.state === 'live'", 9000); ok = press(text="まとめ"); pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    was = cmd(); pg.locator("#stabs button[data-n='0']").click(); draft(); pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300); seen = pg.evaluate(TABS)
    read(2, next(x for x in panes()["w3:p1"]["sent"] if "まとめ" in x)); ok = until(pg, f"{TABS} === '＋' && document.querySelector('#tray').dataset.count === '1'", 9000) and ok; now = cmd()
    check("自動で閉じる: 待ちのサイドチャットを見ているだけなら、読まれると閉じてメインへ戻り、⌘+Enter の行き先は閉じる前と同じ", ok and "待ち×*" in seen and len(was) == 1 and was == now and "元の会話の下書き" in was[0], (ok, seen, was, now))
    # 送る間 (画面は /send の返事待ち) に書き足して別の会話へ移った時
    pg.locator("#stabs .add").click(); ok = until(pg, "sideData.branches[0]?.state === 'live'", 9000); held = []
    pg.route("**/send", lambda r: held.append((r, r.fetch()))); ta = pg.locator("#spanel .si textarea"); ta.fill("まとめ 2"); pg.locator("#spanel .sho button").click()
    for _ in range(50):
        if held: break
        pg.wait_for_timeout(100)
    ta.fill("まとめ 2 と書き足し"); conv(3); held[0][0].fulfill(response=held[0][1]); pg.wait_for_timeout(500)
    read(2, next(x for x in panes()["w3:p1"]["sent"] if "まとめ 2" in x)); pg.wait_for_timeout(5000)
    away = pg.evaluate("document.querySelector('#reply').innerText.includes('会話 3 の')"); conv(2); ok = until(pg, f"{TABS}.includes('×')") and ok; got = pg.evaluate(TABS); text = ""
    if "×" in got: pg.locator("#stabs button[data-n='1']").click(); text = ta.input_value()
    check("自動で閉じる: 送る間にサイド入力欄へ書き足して別の会話へ移っても、読まれた後もタブと字が残る", ok and away and "×" in got and "待ち" not in got and text == "まとめ 2 と書き足し", (ok, away, got, text))
    # ---- 戻った時 (例 4・例 7): 会話を離れた時に開いていたサイドチャットは、戻ると開いたまま出る。焦点はサイド入力欄に入れず、↓ でそのまま次の会話へ移れる。10:04 の会話の 09:04 のサイドチャットで見る ----
    shots = sys.argv[5]; pg.context.close(); pg = page(video=shots or None, first="会話")
    P4 = "40000000-0000-4000-8000-000000000004"; n4 = next(x["n"] for x in json.load(open(f"{state}/side.json"))[P4] if x["replyTs"].startswith("2026-11-29T09:04"))
    OPEN4 = f"/^メイン\\d*\\|09:04(~\\d+)?×\\*\\|＋$/.test({TABS})"  # 09:04 のサイドチャットタブが選ばれている
    free = lambda: pg.evaluate("document.activeElement?.tagName") not in ("TEXTAREA", "INPUT")
    def leave(t=True):  # 会話 4 でサイドチャットタブ (t) かメインを開いてから、会話 3 へ移る
        conv(4); until(pg, f"{TABS}.includes('09:04')"); pg.locator(f"#stabs button[data-n='{n4 if t else 0}']").click(); pg.wait_for_timeout(300); pg.evaluate("document.activeElement?.blur()")
        if shots and t: pg.screenshot(path=f"{shots}/back-0.png")
        empty = "メイン*|＋" if pg.viewport_size["width"] == 640 else "＋"
        return conv(3) and until(pg, f"{TABS} === '{empty}'")
    def back():  # 会話 4 へ戻る。(開いたまま出たか, 焦点が入力欄に無いか)
        conv(4); ok = until(pg, OPEN4); return ok, free()
    away = leave(); got = back()
    if shots: pg.screenshot(path=f"{shots}/back-1.png")
    pg.keyboard.press("ArrowDown"); moved = until(pg, "!document.querySelector('#reply').innerText.includes('会話 4 の')")
    check("例 4: 会話 A でサイドチャットを開いたまま会話 B へ移り A へ戻ると、そのサイドチャットが開いたまま出る。焦点はサイド入力欄に無く、↓ でそのまま次の会話へ移れる", away and got == (True, True) and moved, (away, got, moved, pg.evaluate(TABS)))
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(400)
    away = leave(); got = back(); swap = pg.locator("#spanel").is_visible() and not pg.locator("#reply").is_visible()
    if shots: pg.screenshot(path=f"{shots}/back-640.png")
    check("例 4 (狭い幅 640): 戻るとサイドチャットが開いたまま出て (返事と入れ替わる形)、焦点は入力欄に無い", away and got == (True, True) and swap, (away, got, swap, pg.evaluate(TABS)))
    pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(400)
    # 返事が来る前に戻る: 離れた先の GET /side を止めたまま戻っても、戻った会話の分で開いたまま出る
    leave(); conv(4); until(pg, OPEN4); pg.evaluate("document.activeElement?.blur()"); pg.mode = "hold"
    pg.keyboard.press("ArrowDown"); pg.wait_for_timeout(200); pg.keyboard.press("ArrowUp"); pg.wait_for_timeout(300); pg.mode = "go"
    while pg.held: pg.held.pop(0).continue_()
    ok = until(pg, "document.querySelector('#reply').innerText.includes('会話 4 の') && sideFor === curName()") and until(pg, OPEN4)
    check("例 4: 離れた先の GET /side の返事が来る前に戻っても、開いていたサイドチャットが開いたまま出る", ok, pg.evaluate(TABS))
    away = leave(False); conv(4); ok = until(pg, "sideFor === curName()"); pg.wait_for_timeout(300)
    check("例 4: メインを開いたまま離れた会話は、戻るとメインのまま", away and ok and pg.evaluate(f"/^メイン\\d*\\*/.test({TABS})"), pg.evaluate(TABS))
    conv(4); pg.locator("#stabs button[data-n='0']").click(); pg.evaluate("document.activeElement?.blur()"); pg.mode = "fail"; conv(3); pg.mode = "go"; conv(4); ok = until(pg, "sideFor === curName()"); pg.wait_for_timeout(300)
    check("例 4: メインのまま離れて、離れた先の GET /side が失敗しても、戻るとメインのまま", ok and pg.evaluate(f"/^メイン\\d*\\*/.test({TABS})"), pg.evaluate(TABS))
    # 例 7: 離れている間に閉じられ、同じ番号で別のサイドチャットが開かれていたら、戻るとメイン (番号と開いた時刻 made の両方で見る)。開き直しは記録の made を替えて作る
    away = leave(); m = remade(P4, n4); conv(4); ok = until(pg, f"/^メイン\\d*\\*\\|09:04[^|]*\\|＋$/.test({TABS})")
    check("例 7: 離れている間に閉じられ、同じ番号で別のサイドチャットが開かれていても、戻るとメインが出る", away and ok and next(x for x in json.load(open(f"{state}/side.json"))[P4] if x["n"] == n4)["made"] == m, pg.evaluate(TABS))
    # 例 7: 離れている間に別の所で閉じられたら、戻るとメイン (Hand off Main の後の自動の閉じは上の『自動で閉じる 例 3・例 7』)
    away = leave(); pg.request.post(f"{base}/side/close", data={"parent": P4, "n": n4, "made": m}, headers={"origin": base}); conv(4); ok = until(pg, f"{TABS} === '＋'")
    if shots: pg.screenshot(path=f"{shots}/back-closed.png")
    check("例 7: 会話 A を離れている間に、開いていたサイドチャットが閉じられていたら、A へ戻るとメインが出る", away and ok, pg.evaluate(TABS))
    vid = pg.video; pg.context.close()
    if vid: os.replace(vid.path(), f"{shots}/back.webm")
    b.close()
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null

# ---- 消し忘れたサイドチャットを自動で止める (R-204) の画面: 例 1・例 4。止める側の判定は side-tabs-server.test.sh。触らずに置いてよい長さを 1 秒に縮め、Claude の pid の記録を作業中から入力待ちに替えた時に止まるようにする ----
export HS="$TMP/herdr5.json"
STATE="$TMP/state5"; export RMV_SESSIONS_DIR="$TMP/sessions5" RMV_SIDE_IDLE_MS=1000 RMV_SIDE_LOOK_MS=200; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt" "$RMV_SESSIONS_DIR"
# サイドチャット 3 本 (最初の 2 本と、サイドボタンで開く 3 本目) の Claude の代わり (試験の子にすると、終わった後も居るように見える)
P1=$(sleep 900 > /dev/null 2>&1 & echo $!); P2=$(sleep 900 > /dev/null 2>&1 & echo $!); P3=$(sleep 900 > /dev/null 2>&1 & echo $!)
born() { ps -o lstart= -p "$1"; } # <番号>: 起動時刻。途中で /exit で終わった番号を別の process が使っていたら、ここが変わる
B1=$(born "$P1"); B2=$(born "$P2"); B3=$(born "$P3")
printf '%s\n' "$P1" "$P2" "$P3" > "$HS.pids"
: > "$HLOG"; touch "$HS.read"
python3 - "$STATE" "$RMV_SESSIONS_DIR" "$HS" "$P" <<'PY'
import datetime, json, sys
st, ses, hs, P = sys.argv[1:5]; pids = [int(x) for x in open(hs + ".pids")]
ago = lambda h: (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(hours=h)).isoformat(timespec="milliseconds").replace("+00:00", "Z")
def rec(name, sid, pane, body): json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ago(7), "terminal": None, "herdr_pane": f"wS:p{pane}", "herdr_tab": f"wS:t{pane}", "prompt": "依頼 " + name}, open(f"{st}/history/{name}.json", "w")); open(f"{st}/history/{name}.md", "w").write(body)
rec("20261129-100000-main", P, 1, "1\\. 聞かれる段。\n")
panes, bs = {"wS:p1": {"tab": "wS:t1", "ws": "wS", "agent": "claude"}}, []
for n, pid in enumerate(pids[:2], 1):
    sid = f"e1000000-0000-4000-8000-00000000000{n}"; panes[f"wS:p{n + 1}"] = {"tab": f"wS:t{n + 1}", "ws": "wS", "agent": "claude", "term": f"term{n}", "pid": pid, "shell": 2}
    json.dump({"pid": pid, "sessionId": sid, "status": "busy", "statusUpdatedAt": 1}, open(f"{ses}/{pid}.json", "w"))
    rec(f"20261129-10010{n}-side", sid, n + 1, f"1\\. サイドの返事 {n}。\n")
    bs.append({"n": n, "pane": f"wS:p{n + 1}", "socket": None, "tab": f"wS:t{n + 1}", "term": f"term{n}", "sid": sid, "ownSid": sid, "state": "live", "made": ago(7), "reply": "20261129-100000-main.md" if n == 1 else "20261129-090000-old.md", "replyTs": f"2026-11-29T{11 - n:02d}:00:00+09:00"})
json.dump({"next": 9, "panes": panes}, open(hs, "w")); json.dump({P: bs}, open(f"{st}/side.json", "w")); json.dump({}, open(f"{st}/config.json", "w"))
PY
start
uv run --with playwright python - "$BASE" "$STATE" "$RMV_SESSIONS_DIR" "$HS" "$HLOG" "$P" <<'PYEOF'
import datetime, json, os, sys
from playwright.sync_api import sync_playwright
base, state, ses, hs, hlog, P = sys.argv[1:7]; pids = [int(x) for x in open(hs + ".pids")]; fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})")); fail += not cond
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent).join('|')"
KEEP = "(() => { const q = document.querySelector('#spanel .sq'); return [document.querySelector('#spanel .si textarea').value, q.hidden ? '' : q.innerText, [...document.querySelectorAll('#spanel .sp textarea')].map((t) => t.value).join(), document.activeElement === document.querySelector('#spanel .si textarea')]; })()"
branch = lambda n: next((b for b in json.load(open(f"{state}/side.json"))[P] if b["n"] == n), {})
def idle(n): json.dump({"pid": pids[n - 1], "sessionId": branch(n)["sid"], "status": "idle", "statusUpdatedAt": 1}, open(f"{ses}/{pids[n - 1]}.json", "w"))
main = lambda: [x for x in open(hlog).read().splitlines() if x.startswith(("pane send-text wS:p1 ", "pane send-keys wS:p1 "))]
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    def until(js, t=9000):
        try: pg.wait_for_function(js, timeout=t)
        except Exception: return False
        return True
    def wait(f, t=90):  # server の記録が替わるまで待つ
        for _ in range(t):
            if f(): return True
            pg.wait_for_timeout(100)
        return False
    pg.goto(base); ok = until(f"{TABS} === 'メイン|09:00×|10:00×|＋'"); t0 = pg.evaluate(TABS)
    # 例 1: サイドチャットタブを開いていない間に止まる。画面の読み直しは 60 秒に 1 回なので、前に読んだ時刻を戻して待ちを省く
    idle(2); gone = wait(lambda: branch(2)["state"] == "gone"); pg.evaluate("sideReadAt = 0"); ok = until(f"{TABS} === 'メイン|09:00止まった×|10:00×|＋'") and ok
    check("自動で止まる 例 1: サイドチャットを開いていなくても、止まったサイドチャットタブに『止まった』が付き、重ねると理由が読める。動いている方はそのまま", ok and gone and "使っていないので止めた" in pg.evaluate("document.querySelector('#stabs button[data-n=\"2\"]').title"), (t0, gone, pg.evaluate(TABS)))
    # 触ると延びる
    was = branch(1).get("used"); pg.locator("#stabs button[data-n='1']").click(); ok = wait(lambda: branch(1).get("used") != was); u1 = branch(1).get("used")
    pg.evaluate("sideUsedAt.clear()"); pg.wait_for_timeout(300); same = branch(1).get("used") == u1
    pg.locator("#spanel .si textarea").focus(); pg.keyboard.type("a"); typed = wait(lambda: branch(1).get("used") != u1)
    check("自動で止まる 例 1: サイドチャットタブを押す・サイド入力欄に打つと、使った時刻が進む (出しているだけでは進まない)", ok and was is None and same and typed, (was, u1, same, branch(1).get("used")))
    # 例 4: 引用行・青行メモ・サイド入力欄の書きかけがあり、焦点もサイド入力欄にある時に止まる
    # サイドボタンは新しいサイドチャット (3 本目) を開く。その pane を Claude (pid の記録は作業中) にして、30 秒以内にそこから返事を置き、会話 ID を控えさせる
    pg.locator("#stabs button[data-n='0']").click(); pg.locator('#reply [data-anchor="1"]').first.click(); pg.locator(".pin .ps").first.click(); until("!document.querySelector('#spanel .sq').hidden")
    wait(lambda: branch(3).get("pane")); p3, s3 = branch(3)["pane"], "e1000000-0000-4000-8000-000000000003"
    with open(hs + ".lock", "w") as lk:
        __import__("fcntl").flock(lk, 2); st = json.load(open(hs)); st["panes"][p3].update(agent="claude", pid=pids[2], shell=2); open(hs + ".tmp", "w").write(json.dumps(st)); os.replace(hs + ".tmp", hs)
    json.dump({"pid": pids[2], "sessionId": s3, "status": "busy", "statusUpdatedAt": 1}, open(f"{ses}/{pids[2]}.json", "w"))
    json.dump({"cwd": "/tmp/proj", "session_id": s3, "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "herdr_pane": p3, "herdr_tab": branch(3)["tab"], "prompt": "依頼 3"}, open(f"{state}/history/20261129-100103-side.json", "w")); open(f"{state}/history/20261129-100103-side.md", "w").write("1\\. サイドの返事 3。\n\n```\necho copy-me\n```\n")
    wait(lambda: branch(3).get("ownSid") == s3, 150); until("document.querySelector('#spanel .sm .a [data-pin]')")
    # コードブロックの ⧉ (rmv-t1t): 押した時の処理が元の会話の返事にしか無く、サイドチャットでは何も起きなかった。クリップボードは試験の画面で差し替えて、渡った字を見る
    pg.evaluate("window.__cp = null; navigator.clipboard.writeText = async (t) => { window.__cp = t; }"); pg.locator("#spanel .sm .a .cpbtn").first.click(); cp_ok = until("window.__cp !== null && document.querySelector('#spanel .sm .a .cpbtn').textContent === '✓'", 3000)
    check("コピー: サイドチャットの返事のコードブロックの ⧉ を押すと、中の字がコピーされ ✓ が出る", cp_ok and pg.evaluate("window.__cp") == "echo copy-me", (cp_ok, pg.evaluate("window.__cp"), pg.evaluate("document.querySelector('#spanel .sm .a .cpbtn')?.textContent")))
    pg.locator("#spanel .sm .a [data-pin]").first.click(); until("document.activeElement?.matches('#spanel .sp .spin textarea')"); pg.keyboard.type("青メモの字"); pg.locator("#spanel .si textarea").fill("まとめの書きかけ"); pg.wait_for_timeout(300)
    k0 = pg.evaluate(KEEP); idle(3); ok = until("document.querySelector('#stabs .cur .st')?.textContent === '止まった'"); pg.wait_for_timeout(300); k1 = pg.evaluate(KEEP)
    check("自動で止まる 例 4: 止まっても、書きかけ・引用行・青行メモ・サイド入力欄の焦点が残り、中に理由が出る", ok and all(k0) and k0 == k1 and "使っていないので止めた" in pg.evaluate("document.getElementById('spanel').innerText"), (ok, k0, k1))
    n = len(main()); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(800)
    check("自動で止まる 例 4: 止まった後に続けた ⌘+Enter は元の会話へ何も送らず、字が残る", len(main()) == n and pg.evaluate(KEEP)[:3] == k0[:3], (main()[n:], pg.evaluate(KEEP)))
    # 例 1: 記録が切り詰められ、聞いていた返事の行もサイドチャットの返事も一覧から落ちた後
    for f in os.listdir(f"{state}/history"): os.remove(f"{state}/history/{f}")
    json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "次の依頼"}, open(f"{state}/history/20261129-170000-next.json", "w")); open(f"{state}/history/20261129-170000-next.md", "w").write("1\\. 次の返事。\n")
    pg.goto(base); until("document.querySelector('#reply').innerText.includes('次の返事') && sideFor === curName()"); pg.locator("#stabs button[data-n='3']").click()  # 例 4 で止まった 3 本目 (サイドボタンは新しいサイドチャットを開く)
    read = until("document.querySelector('#spanel .sm')?.innerText.includes('サイドの返事 3。')"); pg.locator("#spanel .si textarea").fill("まとめ"); pg.locator("#spanel .sho button").click()
    sent = wait(lambda: len(main()) > n); got = open(hlog).read()
    check("自動で止まる 例 1: 記録から落ちた後もやりとりが読めて、Hand off Main が元の会話の端末へ届く", read and sent and "まとめ" in got and "サイドの返事 3。" in got, (read, main()[n:]))
    # × を押した時だけ消える
    pg.locator("#stabs button[data-n='2']").click(); pg.locator("#spanel .si textarea").fill("消える字"); there = "09:00" in pg.evaluate(TABS); pg.locator("#stabs .x[data-x='2']").click(); ok = until(f"!{TABS}.includes('09:00')") and there
    check("自動で止まる 例 4: × を押すと、サイドチャットタブとやりとりの写しが消える", ok and not branch(2) and len(os.listdir(f"{state}/side-kept")) == 1, (pg.evaluate(TABS), os.listdir(f"{state}/side-kept")))
    b.close()
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
# 上で起こした 3 本のうち、まだ同じ process の物だけを止める
[ -n "$B1" ] && [ "$(born "$P1")" = "$B1" ] && kill -9 "$P1"
[ -n "$B2" ] && [ "$(born "$P2")" = "$B2" ] && kill -9 "$P2"
[ -n "$B3" ] && [ "$(born "$P3")" = "$B3" ] && kill -9 "$P3"
[ "$FAIL" = 0 ] && rm -rf "$TMP" || { echo "log: $TMP/server.log"; tail -20 "$TMP/server.log"; }
[ "$FAIL" = 0 ]
