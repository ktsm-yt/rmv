#!/usr/bin/env bash
# rule-gaps.test.sh から、書きかけを消さない・誤って送らない守りだけを分けた (毎回の CI で回す小さい束)。PC の広い幅 (1700) で見る。
#   R-054 部品が新しくなったら読み直す (下書き中は読み直さない) / 行メモを Esc で全部外した後の Cmd+Enter は送らない (#109)
#   準備 (返事の記録・画像・server の起こし方) は rule-gaps.test.sh と同じ。ほかの規則は rule-gaps.test.sh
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
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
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
    try: r = route.fetch(); h = dict(r.headers); body = r.text()
    except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
    if R["page"] is not None: h["x-rmv-page"] = R["page"]
    if R["dead"]:
        es = json.loads(body)
        for e in (es if isinstance(es, list) else es.get("items", [])):
            e["live"] = e.get("repo") not in R["dead"]
        body = json.dumps(es); h["x-rmv-live"] = "ok"
    h.pop("content-length", None)
    route.fulfill(status=r.status, headers=h, body=body)
def until(pg, js, arg=None, t=5000):  # js が真になるまで。ならなければ止めずに進み、この後の確かめに任せる
    try: pg.wait_for_function(js, arg=arg, timeout=t)
    except Exception: pass
def learned(pg):  # 画面が今の版 (/history の x-rmv-page) を覚えるまで。2 秒おきの読み直しで覚え、先に版を変えると比べる物が無く、読み直しが起きない
    until(pg, "(v) => v ? pageVer === v : !!pageVer", R["page"], 25000)
NOTED = "!!document.activeElement?.matches('.pin textarea')"  # 行を押した後、赤メモに焦点が入った
def reply(pg): return pg.evaluate("document.querySelector('#reply').innerText")
with sync_playwright() as p:
    b = p.chromium.launch()
    c = b.new_context(color_scheme="dark", viewport={"width": 1700, "height": 900})
    pg = c.new_page()
    pg.route("**/history*", hist)
    pg.on("pageerror", lambda e: check("ページの例外なし", False, e))
    pg.goto(base + "/?look=old")
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000)
    pg.wait_for_timeout(500)
    if not pg.locator("#plist .prow").first.is_visible(): pg.locator("#ptoggle").click(); until(pg, "!!document.querySelector('#plist .prow')?.checkVisibility()")  # 広い幅は保存が無ければ列を畳んで始まる

    # R-054: 配る部品が新しくなったら読み直す。赤ペンの下書きがある間は読み直さない
    def reloads(v):
        pg.evaluate("window.__keep = 1"); R["page"] = v
        try: pg.wait_for_function("window.__keep === undefined", timeout=6000); return True
        except Exception: return False
    learned(pg)  # 初めの x-rmv-page を覚えさせる
    check("R-054: 下書きが無ければ、x-rmv-page が変わると画面を読み直す", reloads("test-v2"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000); learned(pg)
    pg.locator('#reply [data-anchor="1"] .head').click(); until(pg, NOTED)
    check("R-054: 下書き (赤ペン 1 つ) がある間は、x-rmv-page が変わっても読み直さない", pg.locator("#reply .pinned").count() == 1 and not reloads("test-v3"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    # rmv-y1t: 数えるのは中身のある下書きだけ。下書きで見送った版は覚えず、外した後の次の確かめで読み直す
    def reloaded():
        try: pg.wait_for_function("window.__keep === undefined", timeout=6000); return True
        except Exception: return False
    def back():  # 読み直さなかった時 (落ちた時) は読み込み直し、前の項の入れ物を次の項に持ち越さない
        if pg.evaluate("window.__keep === 1"): pg.reload()
        pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('絵と動画と音声')", timeout=10000); learned(pg)
    def unpin():
        pg.evaluate("document.activeElement?.blur()"); pg.keyboard.press("Escape"); until(pg, "!document.querySelector('#reply .pinned')")
    pg.evaluate("window.__keep = 1"); unpin()
    check("R-054: 下書きで読み直しを見送った後に赤ペンを Esc で外すと、次の版を待たずに読み直す", reloaded(), pg.evaluate("(() => { try { return [window.__keep, drafts.size, pageVer]; } catch { return '読み直し中'; } })()"))
    back()
    pg.locator('#reply [data-anchor="1"] .head').click(); until(pg, NOTED); unpin()
    check("R-054: 赤ペンを付けて Esc で外した後 (空の入れ物が残る) は、x-rmv-page が変わると読み直す", pg.locator("#reply .pinned").count() == 0 and reloads("test-v4"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    back()
    pg.locator("#reply").dispatch_event("click"); pg.wait_for_timeout(300)  # 段・行の外 (返事の欄そのもの) を押す
    check("R-054: ピンを付けずに返事をクリックしただけの画面は、x-rmv-page が変わると読み直す", pg.locator("#reply .pinned").count() == 0 and reloads("test-v5"), pg.evaluate("(() => { try { return [window.__keep, drafts.size]; } catch { return '読み直し中'; } })()"))
    back()
    sent = []
    def on_send(route): sent.append(route.request.post_data); route.fulfill(status=200, body="ok")
    pg.route("**/send", on_send)
    pg.locator('#reply [data-anchor="1"] .head').click(); until(pg, NOTED); unpin()
    pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(800)
    pg.unroute("**/send")
    check("赤ペンを Esc で全部外した後の Cmd+Enter は送らない (欄が隠れていても #send を押すので、頭の 1 行だけの赤ペンが出ていた)", sent == [], sent)
    c.close()
    b.close()
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
