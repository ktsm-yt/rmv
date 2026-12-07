#!/usr/bin/env bash
# 窓口役の Bot (RMV_MAIN_BOTS) の一番新しい返事が『終了: NG (返事待ち…)』で、rmv から返していない時だけ、送信欄の見出しに 💡 を出す (item 296)。
# server の判定 (/history の owed・state/bot-replied.json) と、PC・narrow・スマホ・Fold の各配置で見える / 見えない・周りが動かない事を見る。
# 本物の state・~/.orca/bots・Orca は見ない (RMV_STATE_DIR と RMV_ORCA_BOTS_DIR を一時領域へ、orca / ps は stub)。
#   RMV_DIR=<dir> で server.ts + ui の置き場を差し替えられる (main に当てると『点く』側が FAIL = negative control)
#   WIDTHS=1 で 💡 と名前の幅を出す
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
mkdir -p "$TMP/state/history" "$TMP/bots/usher" "$TMP/bots/manager"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
# stub: orchestration send は $TEST_TMP/mode で振る舞いを変える (ok / fail = 終了コード 1 / kill = signal で止まる = 届いたか不明 / hold = $TEST_TMP/go ができるまで待つ)
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "orchestration send" ]; then
  cat >/dev/null
  case "$(cat "$TEST_TMP/mode" 2>/dev/null)" in
    fail) exit 1 ;;
    kill) kill -9 $$ ;;
    hold) touch "$TEST_TMP/holding"; while [ ! -e "$TEST_TMP/go" ]; do sleep 0.05; done ;;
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
start() {
  TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_MAIN_BOTS="Usher" RMV_NOTICE_BOT="" RMV_ORCA_BOTS_DIR="$TMP/bots" \
    RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
    RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >>"$TMP/server.log" 2>&1 &
  SV=$!
  for _ in $(seq 1 100); do curl -sf "$BASE/history" >/dev/null 2>&1 && return 0; sleep 0.1; done
  return 1
}
start || { cat "$TMP/server.log" >&2; exit 1; }
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
export -f start; export TMP PORT BASE RMV_DIR SV

uv run --with playwright python - "$BASE" "$TMP" "$USHER" "$MANAGER" <<'PY'
import json, os, re, signal, subprocess, sys, time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
base, tmp, usher, manager = sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4]
H = tmp / "state" / "history"
fails = []
def check(name, ok, detail=""):
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f"  {str(detail)[:300]}"), flush=True)
    if not ok: fails.append(name)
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
    return json.load(urlopen(base + "/history"))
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
os.kill(int(os.environ["SV"]), signal.SIGTERM); time.sleep(0.5)
r = subprocess.run(["bash", "-c", "start && echo $SV"], capture_output=True, text=True)
os.environ["SV"] = r.stdout.strip().splitlines()[-1] if r.stdout.strip() else ""
(tmp / "sv.pid").write_text(os.environ["SV"])
check("起動し直しても消えたまま (返した記録はファイルに残る)", owed() == [], owed())
ng4 = bot("Usher", usher, CHAT1, "1\\. 見回りの提案を 3 つまとめました。どれを進めるか選んでください。\n\n2\\. 二つ目の段です。" + NG, 20, 12)
check("点く: 返した後の新しい NG の返事でまた点く", owed() == [ng4], owed())
time.sleep(0.3)
check("NO_REPLY の回 (返事の記録が増えない): 点いたまま", owed() == [ng4], owed())

# ---- 段 2: 画面 ----
from playwright.sync_api import sync_playwright
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
strip = {"on": False}  # True の間は /history の owed を落として返す (点いていない時の形を同じ画面で撮る)
def hist_route(route):
    try: r = route.fetch(); items = r.json()
    except Exception: return
    if strip["on"]: items = [{k: v for k, v in e.items() if k != "owed"} for e in items]
    route.fulfill(response=r, body=json.dumps(items))
GEO = """() => { const r = (s) => { const e = document.querySelector(s); if (!e || !e.checkVisibility()) return null; const b = e.getBoundingClientRect(); return { l: b.left, t: b.top, r: b.right, b: b.bottom, w: b.width, h: b.height }; };
  const bulb = document.querySelector('#cbulb'), glyph = bulb?.querySelector('b'), g = glyph && glyph.checkVisibility() ? glyph.getBoundingClientRect() : null;
  const hit = g ? document.elementFromPoint(g.left + g.width / 2, g.top + g.height / 2) : null;
  const cto = document.querySelector('#cto');
  return { bulb: r('#cbulb'), seen: !!(hit && bulb.contains(hit)), toggle: r('#ctoggle'), cto: r('#cto'), ctoScroll: cto?.scrollWidth ?? 0, ctoCut: !!cto && cto.checkVisibility() && (() => { const x = document.createRange(); x.selectNodeContents(cto); const b = cto.getBoundingClientRect(), cs = getComputedStyle(cto); return x.getBoundingClientRect().width > b.width - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight) + 0.01; })(), ctoText: cto?.textContent ?? '', chead: r('#chead'), chat: r('#chat'), dock: r('#dock'),
    time: bulb?.querySelector('time')?.checkVisibility() ? bulb.querySelector('time').textContent : '', span: bulb?.querySelector('span')?.checkVisibility() ? bulb.querySelector('span').textContent : '',
    closed: document.body.classList.contains('chat-closed'), wide: document.documentElement.classList.contains('wide'), narrow: document.documentElement.classList.contains('narrow'),
    mob: document.documentElement.classList.contains('mob'), split: document.documentElement.classList.contains('split'), dsend: document.body.classList.contains('dsend'), wait: document.querySelector('#dwait')?.innerText ?? '' }; }"""
def overlap(a, b): return a and b and a["l"] < b["r"] - 0.5 and b["l"] < a["r"] - 0.5 and a["t"] < b["b"] - 0.5 and b["t"] < a["b"] - 0.5
def near(a, b, k): return (a is None and b is None) or (a is not None and b is not None and abs(a[k] - b[k]) <= 1)  # 両方無い (Fold の 2 列は三角を出さない) は同じ
widths = []
with sync_playwright() as pw:
    br = pw.chromium.launch()
    def page(w, h, open_=True, mobile=False, pin=None):
        c = br.new_context(viewport={"width": w, "height": h}, timezone_id="Asia/Tokyo", color_scheme="dark", device_scale_factor=2,
                           **({"user_agent": ANDROID, "has_touch": True, "is_mobile": True} if mobile else {}))
        c.add_init_script(f"localStorage.setItem('rmx.chat.open', '{1 if open_ else 0}');" + (f"localStorage.setItem('rmx.chat.pin', JSON.stringify({{'': '{pin}'}}));" if pin else ""))
        pg = c.new_page()
        pg.route(re.compile(r"/history$"), hist_route)
        pg.goto(base)
        pg.wait_for_function("document.querySelector('#cto')?.textContent && document.querySelectorAll('#cchips .chip').length > 0", timeout=10000)
        pg.evaluate("document.fonts.ready"); pg.wait_for_timeout(400)
        return pg
    def flip(pg, on):  # 次の 2 秒ごとの読み直しで点く / 消える
        strip["on"] = not on
        try: pg.wait_for_function("(on) => !!document.querySelector('#cbulb')?.checkVisibility() === on", arg=on, timeout=5000)
        except Exception: pass
        pg.wait_for_timeout(200)
        return pg.evaluate(GEO)
    # 配置: (名前, 幅, 高さ, 開く, スマホ, 確かめる状態)
    cases = [("PC 広い幅・開いた", 1440, 900, True, False, lambda g: g["wide"] and not g["closed"]),
             ("PC 広い幅・開いた・狭め", 1280, 760, True, False, lambda g: g["wide"] and not g["closed"]),
             ("PC 広い幅・畳んだ (32px の列)", 1440, 900, False, False, lambda g: g["wide"] and g["closed"]),
             ("PC 中くらいの幅・開いた", 800, 900, True, False, lambda g: not g["wide"] and not g["narrow"] and not g["closed"]),
             ("PC 中くらいの幅・畳んだ", 800, 900, False, False, lambda g: not g["wide"] and not g["narrow"] and g["closed"]),
             ("narrow・開いた", 600, 900, True, False, lambda g: g["narrow"] and not g["mob"] and not g["closed"]),
             ("narrow・畳んだ", 600, 900, False, False, lambda g: g["narrow"] and not g["mob"] and g["closed"]),
             ("スマホ 1 列・畳んだ帯", 390, 860, False, True, lambda g: g["mob"] and not g["split"] and g["closed"]),
             ("開いた Fold の 2 列", 820, 900, True, True, lambda g: g["mob"] and g["split"] and not g["closed"])]
    for name, w, h, open_, mobile, state in cases:
        pg = page(w, h, open_, mobile, pin="term_a")  # 送り先は端末の会話 (Bot でない時も点く)
        g0 = flip(pg, False)
        check(f"{name}: 目当ての状態になった", state(g0), {k: g0[k] for k in ("wide", "narrow", "mob", "split", "closed")})
        check(f"{name}: 点いていない時は見えない", g0["bulb"] is None and not g0["seen"], g0["bulb"])
        g1 = flip(pg, True)
        check(f"{name}: 点くと 💡 が見える (字の中心で引くと 💡 の部品)", g1["seen"], g1["bulb"])
        check(f"{name}: 💡 の部品が開閉の三角と重ならない", g1["bulb"] is not None and not overlap(g1["bulb"], g1["toggle"]), (g1["bulb"], g1["toggle"]))
        # 例外 2 つ: 広い幅で畳んだ列は 💡 が ◀ の下に入る分だけ見出しが下へ伸びる (列の中で下に並ぶ物は無い)。
        # 中くらいの幅で畳んだ帯は、main でも見出しの高さが 0 (▼ が 9px の帯で切れている) なので、💡 の 1 行 (18px) の分だけ帯が伸びる
        grow = g1["chead"]["h"] - g0["chead"]["h"] if g0["chead"] and g1["chead"] else None
        mid_closed = not g1["wide"] and not g1["narrow"] and not g1["mob"] and g1["closed"]
        ok_h = (grow is not None and 0 <= grow <= 30 and near(g0["chat"], g1["chat"], "h")) if (g1["wide"] and g1["closed"]) else (grow is not None and 0 <= grow <= 19) if mid_closed else (near(g0["chead"], g1["chead"], "h") and near(g0["chat"], g1["chat"], "h"))
        check(f"{name}: 点く前と後で、三角・名前の左端が 1px 以内、見出し・欄の高さが " + ("列の中で 💡 の分だけ伸びる (欄の高さは同じ)" if g1["wide"] and g1["closed"] else "💡 の 1 行分 (19px 以内) だけ伸びる" if mid_closed else "1px 以内"),
              near(g0["toggle"], g1["toggle"], "l") and near(g0["toggle"], g1["toggle"], "t") and (g0["cto"] is None or near(g0["cto"], g1["cto"], "l")) and ok_h and (g0["dock"] is None or near(g0["dock"], g1["dock"], "h")),
              {k: (g0[k], g1[k]) for k in ("toggle", "cto", "chead", "chat", "dock")})
        check(f"{name}: 点く前に収まっていた名前は、点いても『…』で切れない", g0["cto"] is None or g0["ctoCut"] or not g1["ctoCut"], (g0["cto"], g1["cto"], g1["ctoScroll"]))
        check(f"{name}: 名前が潰れない", g0["cto"] is None or (g1["cto"] and g1["cto"]["w"] + 1 >= min(g1["ctoScroll"], g0["cto"]["w"])), (g0["cto"], g1["cto"], g1["ctoScroll"]))
        if g1["wide"] and g1["closed"]: want = ("", "")
        elif g1["mob"] and not g1["split"]: want = ("", "見回り")
        else: want = ("20:12", "見回り")
        check(f"{name}: 中身の並び ({'💡 だけ' if want == ('', '') else '💡出だし…' if not want[0] else '時刻 💡 出だし…'}、出だしは頭の『1\\.』を落とす)", g1["time"] == want[0] and (g1["span"].startswith(want[1]) if want[1] else g1["span"] == ""), (g1["time"], g1["span"]))
        b = g1["bulb"]; widths.append(f"{name} ({w}px): 💡の部品 {b and round(b['w'])}px / 名前 {g1['cto'] and round(g1['cto']['w'])}px")
        if (w, mobile) == (1440, False) and open_:
            # 送り先が Usher のその会話で、名前に同じ時刻が入っている時は時刻を省く
            pg.locator(f'#cchips .mbot').first.click(); pg.wait_for_timeout(600)
            g2 = pg.evaluate(GEO)
            check("PC 広い幅: 💡 の返事の会話を送り先にすると、名前に時刻が入っていれば 💡 の時刻を省く", ("20:12" in g2["ctoText"]) == (g2["time"] == "") and g2["seen"], (g2["ctoText"], g2["time"]))
        if (w, mobile) == (600, False) and not open_:
            # 押すと 🤖 の行と同じ: 送り先がその Bot の一番新しい会話になる。見出しの開閉 (narrow は帯全体で開閉) は動かない
            try: pg.locator("#cbulb").click(timeout=3000); pg.wait_for_timeout(800)
            except Exception: pass  # 旧版 (💡 が無い) は下の check で落とす
            r = pg.evaluate("({ pin: JSON.parse(localStorage.getItem('rmx.chat.pin') || '{}')[''], closed: document.body.classList.contains('chat-closed'), s: new URL(location).searchParams.get('s'), cto: document.querySelector('#cto').textContent })")
            check("narrow・畳んだ: 💡 を押すと送り先が Usher の一番新しい会話になり、欄は開かない", bool(r["pin"]) and r["pin"] != "term_a" and r["closed"] and r["s"] == r["pin"] and "Usher" in r["cto"], r)
        pg.context.close()
    # 広い幅・開いた欄で、文脈量が出ている時も、名前の長さに関係なく 💡 と文脈量が見える。名前が短く場所が余れば、名前は切れず出だしの頭も見える。
    # 文脈量と名前は、その場で欄に字を入れて作る (Claude の会話・長い repo 名の state を作らずに、同じ並びを作る)
    LONGJS = """([to, ctx]) => { document.querySelector('#cto').textContent = to; const c = document.querySelector('#cctx'); c.textContent = ctx;
      const b = document.querySelector('#cbulb'); if (!b) return { wide: document.documentElement.classList.contains('wide'), seen: false, head: 0, time: '', bulb: 0 }; // 旧版 (💡 が無い) は落とす
      const g = b.querySelector('b').getBoundingClientRect(), hit = document.elementFromPoint(g.left + g.width / 2, g.top + g.height / 2), sp = b.querySelector('span'), tm = b.querySelector('time');
      const cb = c.checkVisibility() ? c.getBoundingClientRect() : null, hb = document.querySelector('#chead').getBoundingClientRect(), to2 = document.querySelector('#cto');
      return { wide: document.documentElement.classList.contains('wide'), seen: !!hit && b.contains(hit), head: sp.checkVisibility() ? sp.getBoundingClientRect().width : 0, time: tm.checkVisibility() ? tm.textContent : '', bulb: b.getBoundingClientRect().width,
        ctx: !!cb && cb.width > 0 && cb.left >= b.getBoundingClientRect().right - 0.5 && cb.right <= hb.right + 0.5, toCut: to2.scrollWidth > to2.clientWidth }; }"""
    for w in (1440, 1280, 960):
        pg = page(w, 900, True, False, pin="term_a")
        flip(pg, True)
        # 縮む順: ① 出だし (最後は『時刻 💡』だけ) → ② 名前。文脈量は 💡 の後ろに残る (警告の色を見せる)
        for to in ("→ 📌 demo", "→ 📌 dev-harness 20:03", "→ 📌 a-very-long-repository-name-for-probe 20:03"):
            r = pg.evaluate(LONGJS, [to, "85k / 200k"])
            short = to == "→ 📌 demo"
            check(f"広い幅・開いた ({w}px)・文脈量あり・名前『{to[4:20]}…』: 時刻・💡・文脈量が見える" + ("、名前は切れず出だしの頭も見える" if short else ""),
                  r["wide"] and r["seen"] and r["time"] == "20:12" and r["ctx"] and (not short or (not r["toCut"] and r["head"] >= 12)), r)
            widths.append(f"広い幅・開いた ({w}px)・文脈量あり・名前『{to[4:]}』: 💡の部品 {round(r['bulb'])}px / 出だし {round(r['head'])}px")
        pg.context.close()
    # スマホ 1 列: 360px・『待ち N』が出ている・帯に『送信』(赤ペンのピンを畳んだ) が出ている一番狭い状態と、開いた送信欄の最下段
    pg = page(360, 860, False, True, pin="term_a")
    pg.locator("#reply .blk[data-pin] >> nth=0 >> .num").first.tap(timeout=3000); pg.wait_for_timeout(300)  # ピンを 1 つ刺す (赤ペン欄は畳んだまま、帯に『送信』が出る)
    if pg.locator("#pfold").is_visible(): pg.locator("#pfold").tap(); pg.wait_for_timeout(300)
    g0 = flip(pg, False)
    check("スマホ 360px: 『待ち N』と帯の『送信』が出ている", g0["dsend"] and "待ち" in g0["wait"] and g0["closed"], (g0["dsend"], g0["wait"]))
    g1 = flip(pg, True)
    check("スマホ 360px・待ち N・帯に送信: 💡 が見えて、三角と重ならず、帯の高さ・名前の左端が変わらない", g1["seen"] and not overlap(g1["bulb"], g1["toggle"]) and near(g0["dock"], g1["dock"], "h") and near(g0["cto"], g1["cto"], "l") and near(g0["toggle"], g1["toggle"], "l"), {k: (g0[k], g1[k]) for k in ("bulb", "dock", "cto", "toggle")})
    check("スマホ 360px・待ち N・帯に送信: 名前が潰れない", g1["cto"] and g1["cto"]["w"] + 1 >= min(g1["ctoScroll"], g0["cto"]["w"]), (g0["cto"], g1["cto"], g1["ctoScroll"]))
    b = g1["bulb"]; widths.append(f"スマホ 1 列・畳んだ帯 (360px・待ち N・帯に送信): 💡の部品 {b and round(b['w'])}px / 名前 {g1['cto'] and round(g1['cto']['w'])}px (点く前 {round(g0['cto']['w'])}px)")
    pg.locator("#dto:visible, #chead:visible").first.tap(); pg.wait_for_timeout(400)
    g2 = pg.evaluate(GEO)
    check("スマホ 1 列・開いた送信欄の最下段: 💡 が見える", not g2["closed"] and g2["seen"], (g2["closed"], g2["bulb"]))
    pg.context.close()
    br.close()
if os.environ.get("WIDTHS"): print("\n".join(widths))
if fails:
    print(f"\n落ちた試験 {len(fails)} 件:\n" + "\n".join(fails)); sys.exit(1)
print("all ok")
PY
rc=$?
SV="$(cat "$TMP/sv.pid" 2>/dev/null || echo "$SV")"
[ $rc -eq 0 ] || tail -20 "$TMP/server.log" >&2
exit $rc
