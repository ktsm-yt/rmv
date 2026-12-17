#!/usr/bin/env bash
# docs/rebuild/rules.md で試験が無かった画面の規則のうち、幅で変わる物 (rmv-e0g。どれを足すかは Manager 2026-12-05 が決めた)。
#   R-078 パネル展開トグル: 広い幅の右パネルは ▶ で畳む / ◀ で戻す、上の帯 (900px 未満) は ▲ で畳む / ▼ で開く
#   R-078 幅 700〜899px でも、畳んだパネル展開トグルをマウスで押して右パネルを開き直せる (rmv-6jd)
#   R-082 まとめ送信枠の 📎 (#fattach) は細い幅 (700px 未満) とスマホだけ。広い PC と中の幅には出さない
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。
# 実行: bash test/rule-gaps-widths.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<写し> で別の版に当てられる (壊した写しで赤を見る用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
md="$STATE/history/20261205T100000000-aaaaaaaa.md"
printf '1\\. 幅の試験。\n' > "$md"
printf '{"cwd":"/x/alpha","session_id":"aaaaaaaa","ts":"2026-12-05T10:00:00+09:00","terminal":"term_a","agent_kind":"claude"}\n' > "${md%.md}.json"
cp "$md" "$STATE/latest.html"; cp "${md%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" <<'EOF'
import sys
from playwright.sync_api import sync_playwright
base = sys.argv[1]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"), flush=True)
    fail += 0 if cond else 1
ANDROID = "Mozilla/5.0 (Linux; Android 16; SM-F966N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
MARK = "getComputedStyle(document.getElementById('ctoggle'), '::before').content.replaceAll('\"', '')"
ATTACH = "getComputedStyle(document.getElementById('fattach')).display"
def page(b, w, mobile=False):
    c = b.new_context(color_scheme="dark", viewport={"width": w, "height": 800}, **({"user_agent": ANDROID, "is_mobile": True, "has_touch": True} if mobile else {}))
    pg = c.new_page()
    pg.on("pageerror", lambda e: check(f"ページの例外なし ({w}px)", False, e))
    pg.goto(base + "/?look=old")
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('幅の試験')", timeout=10000)
    pg.wait_for_timeout(300)
    return c, pg
with sync_playwright() as p:
    b = p.chromium.launch()
    for w, want in [(1400, ["▶", "◀", "▶"]), (800, ["▲", "▼", "▲"])]:
        c, pg = page(b, w)
        seq = [pg.evaluate(MARK)]
        for _ in range(2):  # 帯の真ん中の三角は送り先の名前と重なり、座標のクリックが届かない時があるので DOM の click で押す
            pg.evaluate("document.getElementById('ctoggle').click()"); pg.wait_for_timeout(300); seq.append(pg.evaluate(MARK))
        where = "右の列" if w >= 900 else "上の帯"
        check(f"R-078: {w}px ({where}) の開閉の印は 開 {want[0]} → 畳む {want[1]} → 開 {want[2]}", seq == want, seq)
        c.close()
    for w in (899, 800, 720, 700):  # 押せるかを見るので、DOM の click でなく本物の click で畳んで開く
        c, pg = page(b, w)
        seq = []
        for _ in range(2):
            try: pg.locator("#ctoggle").click(timeout=2000)
            except Exception as e: seq.append(next((l.strip() for l in str(e).splitlines() if l.strip().startswith("- element")), str(e).splitlines()[0]))
            pg.wait_for_timeout(300); seq.append("畳" if pg.evaluate("document.body.classList.contains('chat-closed')") else "開")
        check(f"R-078: {w}px でパネル展開トグルをマウスで押すと右パネルを畳み、もう一度押すと開く", seq == ["畳", "開"], seq)
        c.close()
    got = {}
    for w, mobile in [(1700, False), (800, False), (650, False), (360, True)]:
        c, pg = page(b, w, mobile)
        got[f"{w}{' (Android)' if mobile else ''}"] = pg.evaluate(ATTACH)
        c.close()
    check("R-082: 赤ペン欄の 📎 は 650px とスマホだけに出し、1700px と 800px には出さない", got == {"1700": "none", "800": "none", "650": "block", "360 (Android)": "block"}, got)
    b.close()
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
