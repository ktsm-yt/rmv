#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# 窓口役の Bot (RMV_MAIN_BOTS) の一番新しい返事が『終了: NG (返事待ち…)』で、rmv から返していない時だけ、送信先リストのその Bot の紫の行に電球アイコンを出す (item 296)。
# 出すのは紫の行の時刻の後ろだけ (スマホの行は 2 行目の頭)。右パネルの見出し・スマホ下部バー・ほかの行には出さない (2026-12-08 user「Usher Botの赤枠のあたりにだけ💡がつけばいい」。v0.38.0〜0.38.3 は見出しに出していた)。
# server の判定 (/history の owed・state/bot-replied.json) と、PC・narrow・スマホ・Fold の各配置で見える / 見えない・周りが動かない事を見る。
# 本物の state・~/.orca/bots・Orca は見ない (RMV_STATE_DIR と RMV_ORCA_BOTS_DIR を一時領域へ、orca / ps は stub)。
#   RMV_DIR=<dir> で server.ts + ui の置き場を差し替えられる (v0.38.3 に当てると『紫の行に点く』『見出しに無い』が FAIL = negative control)
#   SHOTS=<dir> で、点いた時の絵を配置ごとに <dir> へ残す
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
trap 'rm -r "$TMP"' EXIT
mkdir -p "$TMP/state/history" "$TMP/bots/usher" "$TMP/bots/manager"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
# stub: orchestration send は $TEST_TMP/mode で振る舞いを変える (ok / fail = 終了コード 1 / kill = signal で止まる = 届いたか不明 / hold = $TEST_TMP/go ができるまで待つ。途中で終わった試験に取り残されないよう、一時領域が消えるか 40 秒で抜ける)
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "orchestration send" ]; then
  cat >/dev/null
  case "$(cat "$TEST_TMP/mode" 2>/dev/null)" in
    fail) exit 1 ;;
    kill) kill -9 $$ ;;
    hold) touch "$TEST_TMP/holding"; n=0; while [ ! -e "$TEST_TMP/go" ] && [ -d "$TEST_TMP" ] && [ $n -lt 800 ]; do n=$((n + 1)); sleep 0.05; done ;;
  esac
  printf '%s\n' "$*" >> "$TEST_TMP/sent"; echo '{}'; exit 0
fi
if [ "$1 $2" = "terminal list" ]; then
  echo '{"result":{"terminals":[{"handle":"term_a","worktreePath":"/x/demo","connected":true,"writable":true}]}}'; exit 0
fi
if [ "$1 $2" = "bot chats" ]; then echo '{"ok":true,"result":{"chats":[]}}'; exit 0; fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then echo "101 claude"; else echo "claude ORCA_TERMINAL_HANDLE=term_a"; fi
STUB
chmod +x "$TMP/orca" "$TMP/ps"
USHER=a0000000-0000-4000-8000-00000000000a
MANAGER=d0000000-0000-4000-8000-00000000000d
printf '{"id":"%s","name":"Usher"}' "$USHER" > "$TMP/bots/usher/bot.json"
printf '{"id":"%s","name":"Manager"}' "$MANAGER" > "$TMP/bots/manager/bot.json"
# server はこの Python が子として起動し、起動し直しも終わりの回収も Python がする (番号を控えて止めない)。ここの env は server へそのまま渡る
TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_MAIN_BOTS="Usher" RMV_NOTICE_BOT="" RMV_ORCA_BOTS_DIR="$TMP/bots" \
  RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
  RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" \
  uv run --with playwright python - "$BASE" "$TMP" "$USHER" "$MANAGER" "$RMV_DIR" <<'PY'
import atexit, json, os, re, signal, subprocess, sys, time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
base, tmp, usher, manager, rmv = sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
H = tmp / "state" / "history"
fails = []
def check(name, ok, detail=""):
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f"  {str(detail)[:300]}"), flush=True)
    if not ok: fails.append(name)
    if sig: sys.exit(128 + sig[0])
kids, ends, sig = [], [], []  # 起動した server / 回収した server の終わり方 / 届いた中断の信号
def start():  # 待ち受けに成功した server だけが出す 1 行 (server.ts の末尾) を待つ。応答の有無で見ると、同じ port を先に取った別の process と取り違える
    log = tmp / "server.log"
    with log.open("a") as f:
        kids.append(subprocess.Popen(["bun", f"{rmv}/server.ts"], stdin=subprocess.DEVNULL, stdout=f, stderr=f))
    end = time.monotonic() + 30
    while time.monotonic() < end and not sig and kids[-1].poll() is None:
        if log.read_text(errors="replace").count(f"rmx-a: {base}\n") == len(kids): return
        time.sleep(0.1)
    sys.exit("試験用の server が起動しない\n" + log.read_text(errors="replace"))
def stop():  # まだ回収していない自分の子だけを止めて、終わるのを受け取る。受け取り済みの子には Popen が信号を送らない
    for p in kids[len(ends):]:
        how = "止める前に落ちていた" if p.poll() is not None else "止めた"
        p.terminate()
        try: p.wait(5)
        except subprocess.TimeoutExpired: how = "TERM で終わらず KILL した"; p.kill(); p.wait(5)
        ends.append(how)
        print(f"試験用の server {p.pid} を回収: {how} (終了値 {p.returncode})", flush=True)
signal.signal(signal.SIGCHLD, signal.SIG_DFL)  # 無視を継いでいると、子の番号が回収の前に使い回されうる
for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):  # 控えるだけ。次の check で抜ける (起動や回収の途中で割り込まない)
    if signal.getsignal(s) != signal.SIG_IGN: signal.signal(s, lambda n, _: sig.append(n))
atexit.register(stop)  # 検査の失敗・例外・起動失敗・中断の時の回収
start()
NG, OK, WORK = "\n\n話題: 見回り\n終了: NG (返事待ち: 決めること 1 つ)\n", "\n\n話題: 見回り\n終了: OK\n", "\n\n話題: 見回り\n終了: NG (結果待ち: Manager の作業 稼働中)\n"
CHAT1, CHAT2 = "c1000000-0000-4000-8000-000000000001", "c2000000-0000-4000-8000-000000000002"
n = [0]
def put(stem, meta, body):
    (H / f"{stem}.json").write_text(json.dumps(meta)); (H / f"{stem}.md").write_text(body)
def bot(who, bid, chat, body, hh, mm, sec=0):
    n[0] += 1
    stem = f"20261207T{hh:02d}{mm:02d}{sec:02d}{n[0]:03d}-{chat[:8]}-bot"
    put(stem, {"cwd": f"/x/{who.lower()}", "session_id": chat, "ts": f"2026-12-07T{hh:02d}:{mm:02d}:{sec:02d}+09:00", "terminal": None,
               "orca_bot": {"id": bid, "name": who, "chat": chat, "home": f"/x/{who.lower()}"}}, body)
    return stem + ".md"
def hist():
    return json.load(urlopen(base + "/history", timeout=40))
def owed():
    return sorted(e["name"] for e in hist() if e.get("owed"))
def send(name, text="A"):
    req = Request(base + "/send", json.dumps({"name": name, "text": text, "focus": False}).encode(), {"content-type": "application/json", "origin": base})
    try:
        with urlopen(req, timeout=40) as r: return r.status
    except HTTPError as e: return e.code
def mode(m): (tmp / "mode").write_text(m)

# ---- 段 1: server の判定 ----
# 窓口役でない Bot (Manager) の NG / 汎用の口の相手 (名前は Usher と同じ) の NG / 端末の会話の NG / Orca の作業役の NG は点かない
bot("Manager", manager, "e0000000-0000-4000-8000-00000000000e", "1\\. Manager の判断待ちです。" + NG, 19, 50)
put("20261207T195100000-peer-bot", {"ts": "2026-12-07T19:51:00+09:00", "peer": {"name": "Usher", "chat": "p1"}}, "汎用の口の返事" + NG)
put("20261207T195200000-aaaaaaaa", {"cwd": "/x/demo", "session_id": "aaaaaaaa-0000-4000-8000-000000000000", "ts": "2026-12-07T19:52:00+09:00", "terminal": "term_a"}, "1\\. 端末の返事です。" + NG)
put("20261207T195300000-bbbbbbbb", {"cwd": "/x/demo", "session_id": "bbbbbbbb-0000-4000-8000-000000000000", "ts": "2026-12-07T19:53:00+09:00", "terminal": "structworker_1"}, "作業役の返事" + NG)
check("窓口役でない Bot (Manager)・汎用の口の相手 (名前は Usher)・端末の会話・Orca の作業役の NG では点かない", owed() == [], owed())
old = bot("Usher", usher, CHAT2, "1\\. 前の会話の返事。" + OK, 19, 40)
first = bot("Usher", usher, CHAT1, "1\\. 見回りの提案を 3 つまとめました。どれを進めるか選んでください。\n\n2\\. 二つ目の段です。" + NG, 20, 3)
check("点く: 窓口役 (Usher) の一番新しい返事が『終了: NG (返事待ち…)』", owed() == [first], owed())
newer_ok = bot("Usher", usher, CHAT2, "1\\. 別の会話で片付けました。" + OK, 20, 5)
check("消える: その Bot の新しい返事が別の会話で『終了: OK』", owed() == [], owed())
work = bot("Usher", usher, CHAT1, "1\\. Manager に渡しました。" + WORK, 20, 6)
check("点かない: 一番新しい返事が『結果待ち』だけ", owed() == [], owed())
ng2 = bot("Usher", usher, CHAT1, "1\\. 見回りの提案を 3 つまとめました。どれを進めるか選んでください。\n\n2\\. 二つ目の段です。" + NG, 20, 8)
check("点く: 次の NG の返事でまた点く", owed() == [ng2], owed())
for m, want in (("fail", 502), ("kill", 504)):
    mode(m)
    st = send(ng2)
    check(f"点いたまま: 送信が {want} ({'終了コード 1' if m == 'fail' else '届いたか不明 = signal で止まる'}) の時", st == want and owed() == [ng2], (st, owed()))
check("bot-replied.json は送れなかった間は作られない", not (tmp / "state" / "bot-replied.json").exists())
# 送っている間に新しい NG が届く → 送れた後も点いたまま (送信を受けた時点の返事までを返した扱い)
mode("hold")
p = subprocess.Popen([sys.executable, "-c", f"import json,urllib.request as u;r=u.Request('{base}/send',json.dumps({{'name':'{ng2}','text':'A','focus':False}}).encode(),{{'content-type':'application/json','origin':'{base}'}});print(u.urlopen(r,timeout=40).status)"], stdout=subprocess.PIPE, text=True)
for _ in range(200):
    if (tmp / "holding").exists(): break
    time.sleep(0.05)
ng3 = bot("Usher", usher, CHAT1, "1\\. 送っている間に来た次の求めです。" + NG, 20, 9)
(tmp / "go").touch()
out = p.communicate(timeout=40)[0].strip()
check("点いたまま: 送っている間に新しい NG の返事が届いた時は、送れた後も点く (新しい方)", out == "200" and owed() == [ng3], (out, owed()))
saved = json.loads((tmp / "state" / "bot-replied.json").read_text()) if (tmp / "state" / "bot-replied.json").exists() else {}
check("bot-replied.json に、送信を受けた時点の一番新しい返事の name が入る", saved == {usher: ng2}, saved)
mode("ok"); (tmp / "go").unlink(); (tmp / "holding").unlink()
st = send(old)  # 古い行へ返しても、その Bot の一番新しい返事まで返した扱い
check("消える: その Bot の返事の行へ rmv から送って ok (古い行へ返しても)", st == 200 and owed() == [], (st, owed()))
before = owed(); time.sleep(0.3)
check("NO_REPLY の回 (返事の記録が増えない): 消えたまま", owed() == before == [], owed())
# 起動し直しても消えたまま (state/bot-replied.json に残る)
stop(); start()
check("起動し直しても消えたまま (返した記録はファイルに残る)", owed() == [], owed())
ng4 = bot("Usher", usher, CHAT1, "1\\. 見回りの提案を 3 つまとめました。どれを進めるか選んでください。\n\n2\\. 二つ目の段です。" + NG, 20, 12)
check("点く: 返した後の新しい NG の返事でまた点く", owed() == [ng4], owed())
time.sleep(0.3)
check("NO_REPLY の回 (返事の記録が増えない): 点いたまま", owed() == [ng4], owed())

# ---- 段 2: 画面 ----
from playwright.sync_api import sync_playwright
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
SHOTS = os.environ.get("SHOTS")
strip = {"on": False}  # True の間は /history の owed を落として返す (点いていない時の形を同じ画面で撮る)
def hist_route(route):
    try: r = route.fetch(); items = r.json()
    except Exception: return
    if strip["on"]: items = [{k: v for k, v in e.items() if k != "owed"} for e in items]
    route.fulfill(response=r, body=json.dumps(items))
# stray = 紫の行の 💡 のほかに、見えている 💡 の字の数 (見出し・下の帯・上の札・ほかの行)
GEO = """() => { const R = (e) => { if (!e || !e.checkVisibility()) return null; const b = e.getBoundingClientRect(); return { l: b.left, t: b.top, r: b.right, b: b.bottom, w: b.width, h: b.height }; };
  const row = document.querySelector('#cchips .chip.mbot'), em = row?.querySelector('em.owed') ?? null, g = R(em);
  const hit = g ? document.elementFromPoint(g.l + g.w / 2, g.t + g.h / 2) : null;
  let stray = 0; const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let n = w.nextNode(); n; n = w.nextNode()) if (n.nodeValue.includes('💡') && n.parentElement !== em && n.parentElement.checkVisibility()) stray++;
  const cl = (c, e = document.documentElement) => e.classList.contains(c);
  return { row: R(row), rowText: row?.textContent ?? '', bulb: g, seen: !!hit && hit === em, icon: R(row?.querySelector('i')), time: R(row?.querySelector('time')), span: R(row?.querySelector('span')),
    others: [...document.querySelectorAll('#cchips .chip:not(.mbot)')].map(R), nbulb: document.querySelectorAll('em.owed').length, stray, cbulb: !!document.querySelector('#cbulb'),
    toggle: R(document.querySelector('#ctoggle')), cto: R(document.querySelector('#cto')), cctx: R(document.querySelector('#cctx')), chead: R(document.querySelector('#chead')), chat: R(document.querySelector('#chat')), dock: R(document.querySelector('#dock')),
    closed: cl('chat-closed', document.body), listOpen: !cl('proj-closed', document.body), wide: cl('wide'), narrow: cl('narrow'), mob: cl('mob'), split: cl('split') }; }"""
def near(a, b, *ks): return (a is None and b is None) or (a is not None and b is not None and all(abs(a[k] - b[k]) <= 1 for k in ks))  # 両方無い (Fold の 2 列は三角を出さない) は同じ
def same_rows(a, b): return len(a) == len(b) and all(near(x, y, "l", "t", "w", "h") for x, y in zip(a, b))
with sync_playwright() as pw:
    br = pw.chromium.launch()
    def page(w, h, open_=True, mobile=False, pin=None):
        c = br.new_context(viewport={"width": w, "height": h}, timezone_id="Asia/Tokyo", color_scheme="dark", device_scale_factor=2,
                           **({"user_agent": ANDROID, "has_touch": True, "is_mobile": True} if mobile else {}))
        c.add_init_script(f"localStorage.setItem('rmx.chat.open', '{1 if open_ else 0}');" + (f"localStorage.setItem('rmx.chat.pin', JSON.stringify({{'': '{pin}'}}));" if pin else ""))
        pg = c.new_page()
        pg.route(re.compile(r"/history$"), hist_route)
        pg.goto(base + (f"/?s={pin}" if pin else ""))  # 選んだ会話は ?s= がある間だけ残る
        pg.wait_for_function("document.querySelector('#cto')?.textContent && document.querySelectorAll('#cchips .chip').length > 0", timeout=10000)
        pg.evaluate("document.fonts.ready"); pg.wait_for_timeout(400)
        return pg
    def flip(pg, on):  # 次の 2 秒ごとの読み直しで点く / 消える (畳んで見えない間も行は描かれるので、有る・無しで待つ)
        strip["on"] = not on
        try: pg.wait_for_function("(on) => !!document.querySelector('#cchips em.owed') === on", arg=on, timeout=5000)
        except Exception: pass  # 旧版 (紫の行に 💡 が無い) は下の check で落とす
        pg.wait_for_timeout(200)
        return pg.evaluate(GEO)
    def shot(pg, name):
        if SHOTS: os.makedirs(SHOTS, exist_ok=True); pg.screenshot(path=f"{SHOTS}/{name}.png")
    # 紫の行が見えている配置: (名前, 幅, 高さ, スマホ, 確かめる状態, 絵の名前)
    opened = [("PC 広い幅・開いた", 1440, 900, False, lambda g: g["wide"] and not g["closed"], "pc-wide"),
              ("PC 広い幅・開いた・狭め", 1280, 760, False, lambda g: g["wide"] and not g["closed"], "pc-1280"),
              ("PC 中くらいの幅・開いた", 800, 900, False, lambda g: not g["wide"] and not g["narrow"] and not g["closed"], "pc-mid"),
              ("narrow・開いた", 600, 900, False, lambda g: g["narrow"] and not g["mob"] and not g["closed"], "narrow"),
              ("スマホ 1 列・送り先の一覧を開いた", 390, 860, True, lambda g: g["mob"] and not g["split"] and g["listOpen"], "mobile"),
              ("開いた Fold の 2 列", 820, 900, True, lambda g: g["mob"] and g["split"] and not g["closed"], "fold")]
    for name, w, h, mobile, state, tag in opened:
        one = mobile and w < 700
        pg = page(w, h, not one, mobile, pin="term_a")  # 送り先は端末の会話 (Bot を送り先にしていない時も点く)
        if one: pg.locator("#ptoggle").first.tap(); pg.wait_for_timeout(400)  # 下の帯を押して送り先の一覧まで開く
        g0 = flip(pg, False)
        check(f"{name}: 目当ての状態になり、紫の行が見えている", state(g0) and g0["row"] is not None, {k: g0[k] for k in ("wide", "narrow", "mob", "split", "closed", "listOpen", "row")})
        check(f"{name}: 点いていない時は 💡 がどこにも無い", g0["nbulb"] == 0 and g0["stray"] == 0, (g0["nbulb"], g0["stray"]))
        g1 = flip(pg, True)
        shot(pg, tag)
        check(f"{name}: 点くと紫の行に 💡 が見える (字の中心で引くと 💡)", g1["seen"], g1["bulb"])
        b, t, sp, ic, rw = g1["bulb"], g1["time"], g1["span"], g1["icon"], g1["row"]
        inrow = bool(b and rw and b["l"] >= rw["l"] - 0.5 and b["r"] <= rw["r"] + 0.5 and b["t"] >= rw["t"] - 0.5 and b["b"] <= rw["b"] + 0.5)
        if mobile:  # スマホの行: 1 行目 = 🤖 名前 時刻、2 行目 = 💡 出だし (💡 は 🤖 の下、出だしの左)
            place = bool(inrow and ic and sp and b["t"] >= ic["b"] - 1 and b["r"] <= sp["l"] + 0.5 and abs((b["t"] + b["b"]) - (sp["t"] + sp["b"])) <= 6)
            check(f"{name}: 💡 は 2 行目の頭 (🤖 の下・出だしの左)", place, (ic, b, sp))
        else:  # PC の行: 🤖 時刻 💡 出だし
            place = bool(inrow and t and sp and (t["r"] <= b["l"] + 0.5 if mobile else sp["r"] <= t["l"] + 0.5) and b["r"] <= sp["l"] + 0.5 and abs((b["t"] + b["b"]) - (t["t"] + t["b"])) <= 6)
            check(f"{name}: 💡 は出だしの前、時刻は PC で右端 (同じ行)", place, (t, b, sp))
        check(f"{name}: 💡 は紫の行の 1 つだけ (見出し・下の帯・上の札・端末の NG の行・Manager の行に無い)", g1["nbulb"] == 1 and g1["stray"] == 0 and not g1["cbulb"], (g1["nbulb"], g1["stray"], g1["cbulb"]))
        check(f"{name}: 紫の行の出だしは今までと同じ字", "見回りの提案" in g1["rowText"] and g1["rowText"].replace("💡", "") == g0["rowText"], (g0["rowText"], g1["rowText"]))
        check(f"{name}: 点く前と後で、紫の行の位置と高さ・🤖 と時刻の位置・ほかの行・見出し・欄の高さが 1px 以内",
              near(g0["row"], g1["row"], "l", "t", "w", "h") and near(g0["icon"], g1["icon"], "l", "t") and near(g0["time"], g1["time"], "l", "t") and same_rows(g0["others"], g1["others"])
              and near(g0["toggle"], g1["toggle"], "l", "t") and near(g0["cto"], g1["cto"], "l", "w") and near(g0["cctx"], g1["cctx"], "l", "w") and near(g0["chead"], g1["chead"], "t", "h") and near(g0["chat"], g1["chat"], "h"),
              {k: (g0[k], g1[k]) for k in ("row", "icon", "time", "toggle", "cto", "cctx", "chead", "chat")})
        if (w, mobile) == (1440, False):
            # 💡 を押すと紫の行を押したのと同じ: 送り先がその Bot の一番新しい会話になり、選んだ行でも 💡 は見える
            try: pg.locator("#cchips .chip.mbot em.owed").click(timeout=3000); pg.wait_for_timeout(800)
            except Exception: pass  # 旧版 (紫の行に 💡 が無い) は下の check で落とす
            r = pg.evaluate("({ pin: JSON.parse(localStorage.getItem('rmx.chat.pin') || '{}')[''], cto: document.querySelector('#cto').textContent, on: !!document.querySelector('#cchips .chip.mbot.on') })")
            g2 = pg.evaluate(GEO)
            check("PC 広い幅: 💡 を押すと送り先が Usher の一番新しい会話になり、選んだ行でも 💡 が見えて見出しには出ない", bool(r["pin"]) and r["pin"] != "term_a" and "Usher" in r["cto"] and r["on"] and g2["seen"] and g2["stray"] == 0 and "💡" not in r["cto"], (r, g2["seen"], g2["stray"]))
            shot(pg, tag + "-picked")
        pg.context.close()
    # 紫の行が見えない配置 (送信欄を畳んでいる): 点いていても 💡 はどこにも出さず、点く前と後で見出し・下の帯が変わらない
    closed = [("PC 広い幅・畳んだ (32px の列)", 1440, 900, False, lambda g: g["wide"] and g["closed"], "pc-wide-closed"),
              ("PC 中くらいの幅・畳んだ", 800, 900, False, lambda g: not g["wide"] and not g["narrow"] and g["closed"], "pc-mid-closed"),
              ("narrow・畳んだ", 600, 900, False, lambda g: g["narrow"] and not g["mob"] and g["closed"], "narrow-closed"),
              ("スマホ 1 列・畳んだ帯", 390, 860, True, lambda g: g["mob"] and not g["split"] and g["closed"], "mobile-closed")]
    for name, w, h, mobile, state, tag in closed:
        pg = page(w, h, False, mobile, pin="term_a")
        g0 = flip(pg, False); g1 = flip(pg, True)
        shot(pg, tag)
        check(f"{name}: 目当ての状態になった", state(g1), {k: g1[k] for k in ("wide", "narrow", "mob", "split", "closed")})
        check(f"{name}: 点いていても 💡 は見えない (紫の行が畳まれている。見出し・下の帯にも出さない)", g1["bulb"] is None and g1["stray"] == 0 and not g1["cbulb"], (g1["bulb"], g1["stray"], g1["cbulb"]))
        check(f"{name}: 点く前と後で、三角・名前・見出し・下の帯の位置と大きさが 1px 以内",
              near(g0["toggle"], g1["toggle"], "l", "t", "w", "h") and near(g0["cto"], g1["cto"], "l", "t", "w", "h") and near(g0["chead"], g1["chead"], "l", "t", "w", "h") and near(g0["dock"], g1["dock"], "l", "t", "w", "h") and near(g0["chat"], g1["chat"], "w", "h"),
              {k: (g0[k], g1[k]) for k in ("toggle", "cto", "chead", "dock", "chat")})
        pg.context.close()
    KIDS = """() => { const r = document.querySelector('#cchips .chip.mbot'), t = r.querySelector('time').getBoundingClientRect();
      return { kids: [...r.children].map((e) => e.tagName + (e.tagName === 'B' ? ' ' + e.textContent : '')), rightmost: [...r.children].every((e) => e.tagName === 'TIME' || e.getBoundingClientRect().right <= t.left + 0.5),
        bulbAfterName: !r.querySelector('b') || r.querySelector('b').getBoundingClientRect().right <= r.querySelector('em.owed').getBoundingClientRect().left } }"""
    want = ["I", "B Usher Bot", "TIME", "EM", "SPAN"]
    pg = page(1440, 900, True, False, pin="term_a"); flip(pg, True); k = pg.evaluate(KIDS); shot(pg, "bot-order")
    check("Bot の行の子の並び", k["kids"] == want, k["kids"])
    check("Bot の行の時刻は右端・電球アイコンは名前の後ろ", k["rightmost"] and k["bulbAfterName"], k)
    pg.context.close()
    br.close()
stop()
check("試験用の server 2 個を、どちらも自分で止めて回収した", ends == ["止めた"] * 2, ends)
if fails:
    print(f"\n落ちた試験 {len(fails)} 件:\n" + "\n".join(fails)); sys.exit(1)
print("all ok")
PY
