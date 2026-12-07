#!/usr/bin/env bash
# docs/rebuild/rules.md で試験が無かった画面の規則を、PC の広い幅 (1700。余白の欄が出る幅) で見る (rmv-e0g。どれを足すかは Manager 2026-12-05 が決めた)。
#   R-036 作業中かの判定 / R-054 部品が新しくなったら読み直す (下書き中は読み直さない) / R-055 選んだ chip へ帯だけ横に動かす
#   R-060 赤ペン欄・余白の欄が中身に合わせて伸びる (横のバーは見ていない) / R-064・R-106 未読の赤点 / R-067 ← → と追従 / R-068 拡大の ← → は端で止まる
#   R-070 パスの画像・動画・音声をその場に出す・リンクは新タブ / R-105 作業役・subagent の札
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。x-rmv-page・x-rmv-live は page.route で /history の応答を書き換えて作る。
# 実行: bash test/rule-gaps.test.sh   (bun / uv / playwright の chromium / pillow が要る)。RMV_DIR=<写し> で別の版に当てられる (壊した写しで赤を見る用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
I="$TMP/img"
mkdir -p "$STATE/history" "$I"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

# 返事の記録を 1 件書く: put <時刻 HHMMSS> <session> <repo> [agent の種類] : 本文は stdin
put() {
  local md="$STATE/history/20261205T$1000-$2.md"
  cat > "$md"
  python3 - "$md" "$2" "$3" "${4:-}" "$1" <<'PY'
import json, sys
md, sid, repo, agent, t = sys.argv[1:]
meta = {"cwd": f"/x/{repo}", "session_id": sid, "ts": f"2026-12-05T{t[:2]}:{t[2:4]}:{t[4:]}+09:00", "terminal": f"term_{sid}", "agent_kind": "claude"}
if agent: meta["agent"] = {"type": agent, "id": sid}
json.dump(meta, open(md[:-3] + ".json", "w"))
PY
}
export -f put; export STATE
for n in $(seq 10 23); do echo "ほかの会話 $n" | put "08${n}00" "chip$n" "repo-with-a-long-name-$n"; done
echo "ベータの返事" | put 081000 beta1 beta
echo "調べた" | put 091000 expl1 beta Explore
echo "作った" | put 092000 work1 delta claude-code-harness:worker
echo "古い返事 一" | put 093000 alpha1 alpha
{ echo "長い返事。"; for n in $(seq 1 80); do echo; echo "$n\\. 段 $n の本文"; done; } | put 080500 chipz repo-with-a-long-name-zz
cat <<MD | put 100000 alpha1 alpha
1\\. 絵と動画と音声。

$I/a.png

$I/b.png

$I/v.mp4

$I/s.m4a

[外のページ](https://example.com/x)
MD
last="$(ls "$STATE/history"/*.md | sort | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "$I" "$STATE" <<'EOF'
import json, subprocess, sys
from urllib.parse import parse_qs, urlsplit
from PIL import Image
from playwright.sync_api import sync_playwright
base, img, state = sys.argv[1:4]
for n, c in [("a", "#1e3a5f"), ("b", "#4a1d5f")]:
    Image.new("RGB", (300, 200), c).save(f"{img}/{n}.png")
for n in ("v.mp4", "s.m4a"):
    open(f"{img}/{n}", "wb").close()
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"), flush=True)
    fail += 0 if cond else 1
def put(t, sid, repo, body, agent=""):
    subprocess.run(["bash", "-c", 'put "$@"', "put", t, sid, repo, agent], input=body, text=True, check=True)
# /history の応答の書き換え: page = x-rmv-page の値 (None なら元のまま)、dead = live を外す repo (x-rmv-live を ok にする)
R = {"page": None, "dead": set()}
def hist(route):
    r = route.fetch(); h = dict(r.headers); body = r.text()
    if R["page"] is not None: h["x-rmv-page"] = R["page"]
    if R["dead"]:
        es = json.loads(body)
        for e in (es if isinstance(es, list) else es.get("items", [])):
            e["live"] = e.get("repo") not in R["dead"]
        body = json.dumps(es); h["x-rmv-live"] = "ok"
    h.pop("content-length", None)
    route.fulfill(status=r.status, headers=h, body=body)
def reply(pg): return pg.evaluate("document.querySelector('#reply').innerText")
with sync_playwright() as p:
    b = p.chromium.launch()
    c = b.new_context(color_scheme="dark", viewport={"width": 1700, "height": 900})
    pg = c.new_page()
    pg.route("**/history*", hist)
    pg.on("pageerror", lambda e: check("ページの例外なし", False, e))
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000)
    pg.wait_for_timeout(500)
    if not pg.locator("#plist .prow").first.is_visible(): pg.locator("#ptoggle").click(); pg.wait_for_timeout(300)  # 広い幅は保存が無ければ列を畳んで始まる

    # R-036: 作業中かは herdr の agent_status → 題名の記号 → 最後の出力が 15 秒以内か、の順で決める
    got = pg.evaluate("""() => { const n = Date.now(); return [
      { status: 'working', title: '✳ x' }, { status: 'idle', title: '◐ x' }, { title: '◐ x' }, { title: '✳ x' },
      { title: 'x', lastOutputAt: n - 5000 }, { title: 'x', lastOutputAt: n - 20000 }, { title: 'x' },
    ].map((e) => stOf(e).st); }""")
    check("R-036: agent_status を正にし (working = 作業中、idle = 入力待ち)、無ければ題名の記号 (◐ 作業中・✳ 入力待ち)、無ければ最後の出力が 15 秒以内か",
          got == ["busy", "wait", "busy", "wait", "busy", "idle", "idle"], got)

    # R-070: 返事の絶対パスの画像・動画・音声はその場に出し、ファイル名のリンクと http(s) のリンクは新しいタブ
    got = pg.evaluate("""() => { const r = document.querySelector('#reply');
      const src = (s) => [...r.querySelectorAll('.media ' + s)].map((x) => new URL(x.getAttribute('src'), location.href).searchParams.get('p'));
      const a = (t) => { const x = [...r.querySelectorAll('a')].find((y) => y.textContent === t); return x && [x.getAttribute('href'), x.target]; };
      return [src('img'), src('video'), src('audio'), a('a.png'), a('外のページ')]; }""")
    check("R-070: 画像 2・動画・音声をその場に出し (/file?p=<パス>)、ファイル名のリンクと http(s) のリンクは target=_blank",
          got[:3] == [[f"{img}/a.png", f"{img}/b.png"], [f"{img}/v.mp4"], [f"{img}/s.m4a"]] and got[3] and parse_qs(urlsplit(got[3][0]).query).get("p") == [f"{img}/a.png"] and got[3][1] == "_blank" and got[4] == ["https://example.com/x", "_blank"], got)

    # R-068: 拡大の ← → は返事の中の画像を前後へ送り、端で止まる
    pg.locator("#reply .media img").first.click(); pg.wait_for_timeout(300)
    seq = [pg.evaluate("zoomAt")]
    for k in ("ArrowLeft", "ArrowRight", "ArrowRight", "ArrowRight"):
        pg.keyboard.press(k); pg.wait_for_timeout(150); seq.append(pg.evaluate("zoomAt"))
    pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    check("R-068: 拡大で ← は先頭で止まり、→ は最後 (2 枚目) で止まる (回らない)", seq == [0, 0, 1, 1, 1], seq)

    # R-054: 配る部品が新しくなったら読み直す。赤ペンの下書きがある間は読み直さない
    def reloads(v):
        pg.evaluate("window.__keep = 1"); R["page"] = v
        try: pg.wait_for_function("window.__keep === undefined", timeout=6000); return True
        except Exception: return False
    pg.wait_for_timeout(2500)  # 初めの x-rmv-page を覚えさせる
    check("R-054: 下書きが無ければ、x-rmv-page が変わると画面を読み直す", reloads("test-v2"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000); pg.wait_for_timeout(2500)
    pg.locator('#reply [data-anchor="1"] .head').click(); pg.wait_for_timeout(300)
    check("R-054: 下書き (赤ペン 1 つ) がある間は、x-rmv-page が変わっても読み直さない", pg.locator("#reply .pinned").count() == 1 and not reloads("test-v3"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    # rmv-y1t: 数えるのは中身のある下書きだけ。下書きで見送った版は覚えず、外した後の次の確かめで読み直す
    def reloaded():
        try: pg.wait_for_function("window.__keep === undefined", timeout=6000); return True
        except Exception: return False
    def back():  # 読み直さなかった時 (落ちた時) は読み込み直し、前の項の入れ物を次の項に持ち越さない
        if pg.evaluate("window.__keep === 1"): pg.reload()
        pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000); pg.wait_for_timeout(2500)
    def unpin():
        pg.evaluate("document.activeElement?.blur()"); pg.keyboard.press("Escape"); pg.wait_for_timeout(300)
    pg.evaluate("window.__keep = 1"); unpin()
    check("R-054: 下書きで読み直しを見送った後に赤ペンを Esc で外すと、次の版を待たずに読み直す", reloaded(), pg.evaluate("(() => { try { return [window.__keep, drafts.size, pageVer]; } catch { return '読み直し中'; } })()"))
    back()
    pg.locator('#reply [data-anchor="1"] .head').click(); pg.wait_for_timeout(300); unpin()
    check("R-054: 赤ペンを付けて Esc で外した後 (空の入れ物が残る) は、x-rmv-page が変わると読み直す", pg.locator("#reply .pinned").count() == 0 and reloads("test-v4"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    back()
    pg.locator("#reply").dispatch_event("click"); pg.wait_for_timeout(300)  # 段・行の外 (返事の欄そのもの) を押す
    check("R-054: ピンを付けずに返事をクリックしただけの画面は、x-rmv-page が変わると読み直す", pg.locator("#reply .pinned").count() == 0 and reloads("test-v5"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    back()
    sent = []
    def on_send(route): sent.append(route.request.post_data); route.fulfill(status=200, body="ok")
    pg.route("**/send", on_send)
    pg.locator('#reply [data-anchor="1"] .head').click(); pg.wait_for_timeout(300); unpin()
    pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(800)
    pg.unroute("**/send")
    check("赤ペンを Esc で全部外した後の Cmd+Enter は送らない (欄が隠れていても #send を押すので、頭の 1 行だけの赤ペンが出ていた)", sent == [], sent)
    pg.locator('#reply [data-anchor="1"] .head').click(); pg.wait_for_timeout(300)  # 下の R-060 は赤ペン 1 つの欄を使う

    # R-060: 赤ペン欄と余白のひとこと欄は中身の行数 (改行も折り返しも) に合わせて伸びる (上で付けた赤ペン 1 つの欄)。横のバーを出さない所は見ていない (overflow-x を外しても scrollWidth が変わらず、見分けられなかった)
    def grow(sel):
        return pg.evaluate("""(sel) => { const t = document.querySelector(sel); if (!t) return null;
          const set = (v) => { t.value = v; t.dispatchEvent(new Event('input', { bubbles: true })); return [t.getBoundingClientRect().height, t.scrollWidth - t.clientWidth]; };
          const one = set('一行'), lines = set('一\\n二\\n三\\n四\\n五'), wrap = set('あ'.repeat(400)); set(''); return [one, lines, wrap]; }""", sel)
    for sel in ("#tray textarea", "#margin .pin textarea"):
        g = grow(sel)
        check(f"R-060: {sel} は改行 5 行と長い 1 行 (折り返し) で 1 行より高くなる", bool(g) and g[1][0] > g[0][0] + 20 and g[2][0] > g[0][0] + 20, g)
    pg.keyboard.press("Escape"); pg.wait_for_timeout(300)

    # R-064・R-106: 未読の赤点
    dot = lambda r: pg.evaluate("(r) => !!document.querySelector(`#plist .prow[data-r='${r}'] .dot`)", r)
    unread = lambda: pg.evaluate("document.getElementById('ptoggle').classList.contains('unread')")
    check("R-064: 初めて開いた時は全部既読 (赤点なし)", pg.locator("#plist .dot").count() == 0 and not unread(), pg.locator("#plist .dot").count())
    put("103000", "expl2", "beta", "また調べた", "Explore"); pg.wait_for_timeout(3500)
    check("R-106: subagent の新しい返事では赤点を付けない", not dot("beta") and not unread(), [dot("beta"), unread()])
    put("104000", "beta1", "beta", "ベータの新しい返事"); pg.wait_for_timeout(3500)
    check("R-064: 選んでいない repo に本体の新しい返事が来ると、その行に赤点、☰ も赤", dot("beta") and unread(), [dot("beta"), unread()])
    pg.locator("#plist .prow[data-r='beta']").click(); pg.wait_for_timeout(1500)
    check("R-064: その repo を選ぶと既読になり、☰ の赤も消える", not dot("beta") and not unread(), [dot("beta"), unread()])
    pg.locator("#plist .prow[data-m='']").first.click(); pg.wait_for_timeout(1500)
    R["dead"] = {"gamma"}
    put("080000", "gamma0", "gamma", "ガンマの古い返事"); pg.wait_for_timeout(3500)
    put("105000", "gamma0", "gamma", "ガンマの新しい返事"); pg.wait_for_timeout(3500)
    check("R-106: 隠れている (終了した) repo の未読は ☰ の赤に数えない", pg.locator("#plist .prow[data-r='gamma']").count() == 0 and not unread(), [pg.locator("#plist .prow[data-r='gamma']").count(), unread()])
    R["dead"] = set()

    # R-067: ← → は履歴の前 / 次。前に居る間は新しい返事に移らず、最新に戻ると追従に戻る
    cur = reply(pg)
    pg.keyboard.press("ArrowLeft"); pg.wait_for_timeout(400)
    older = reply(pg)
    put("105500", "alpha1", "alpha", "新しい返事 四"); pg.wait_for_timeout(3500)
    stay = reply(pg)
    pg.keyboard.press("ArrowRight"); pg.wait_for_timeout(400); r1 = reply(pg)
    pg.keyboard.press("ArrowRight"); pg.wait_for_timeout(400); r2 = reply(pg)
    put("105800", "alpha1", "alpha", "新しい返事 五"); pg.wait_for_timeout(3500)
    check("R-067: ← で前の返事、前に居る間は新着に移らず、→ → で最新へ戻ると次の新着に追従する",
          older != cur and stay == older and r1 == cur and "新しい返事 四" in r2 and "新しい返事 五" in reply(pg), [cur[:20], older[:20], stay[:20], r1[:20], r2[:20], reply(pg)[:20]])

    # R-105: 作業役は『Agent: 』、ほかの subagent は『🤖 <種類>: 』。列・上の帯・送り先の行に付け、セッション chip には付けない
    pg.locator("#plist .prow[data-m='agents']").click(); pg.wait_for_timeout(1500)
    ph = pg.evaluate("[...document.querySelectorAll('#plist .prow[data-r] .ph')].map((x) => x.textContent)")
    pg.locator("#chips .chip", has_text="beta").first.click(); pg.wait_for_timeout(800)
    got = [ph, pg.evaluate("document.getElementById('stamp').textContent"), pg.evaluate("document.getElementById('cchips')?.innerText ?? ''"), pg.evaluate("document.getElementById('chips').innerText")]
    check("R-105: 列は『Agent: 作った』『🤖 Explore: また調べた』、帯と送り先の行にも札、chip には札なし",
          any(x.startswith("🤖 Explore: また調べた") for x in ph) and any(x.startswith("Agent: 作った") for x in ph) and (got[1].startswith("Agent: ") or got[1].startswith("🤖 Explore: "))
          and "Agent: 作った" in got[2] and "Agent:" not in got[3] and "🤖 Explore" not in got[3], got)
    c.close()

    # R-055: 選んだ chip が見えるよう chip の帯だけを横に動かし、本文は縦に動かさない
    c = b.new_context(color_scheme="dark", viewport={"width": 1700, "height": 900})
    pg = c.new_page(); pg.route("**/history*", hist)
    pg.goto(base + "/?s=term_chipz")
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段 80')", timeout=10000); pg.wait_for_timeout(500)
    SCROLL = "(() => { const r = document.querySelector('#reply'); let s = r; while (s && s.scrollHeight <= s.clientHeight + 1) s = s.parentElement; return s; })()"
    pg.evaluate(f"{SCROLL}.scrollTop = 1500"); pg.wait_for_timeout(300)
    y0 = pg.evaluate(f"{SCROLL}.scrollTop")
    put("110000", "chip10", "repo-with-a-long-name-10", "新着で chip を描き直す"); pg.wait_for_timeout(3500)
    got = pg.evaluate("""() => { const box = document.getElementById('chips'), on = box.querySelector('.on'); const b = box.getBoundingClientRect(), o = on?.getBoundingClientRect();
      return [box.scrollWidth > box.clientWidth, box.scrollLeft > 0, !!o && o.left >= b.left - 1 && o.right <= b.right + 1]; }""")
    y1 = pg.evaluate(f"{SCROLL}.scrollTop")
    check("R-055: 帯が溢れる時、選んだ chip が見える所まで帯を横に送り、新着で描き直しても本文の縦の位置は動かない", got == [True, True, True] and y0 >= 1000 and y1 == y0, [got, y0, y1])
    c.close()
    b.close()
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
