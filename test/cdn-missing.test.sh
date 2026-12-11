#!/usr/bin/env bash
# CDN の部品 (mermaid・marked・dompurify) が届かない時も、返事と会話チップが出て、例外が出ず、返事の中の生 HTML の onerror が走らないこと (rmv-7u6)。
# 直す前は、mermaid が届かないと ui/render.js が頭で止まり、返事も会話チップも出なかった。dompurify だけが届かなくても、生 HTML を含む返事は 0 字だった。
# 届かない形は 4 つ: mermaid だけ / marked だけ / dompurify だけ / 3 つとも。CDN が『応答しない』間 (読み込みを待ち続ける) はこの試験の外。
# 実行: bash test/cdn-missing.test.sh   (bun / uv / playwright の chromium が要る。止めない部品は本物の CDN から読む)。RMV_DIR=<旧版> で FAIL = negative control
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
H="$TMP/state/history"
mkdir -p "$H"
# 同じ会話の返事 2 件 (書く側 hooks/stop-to-fragment.py の名前の形)。新しい方に表・図・生 HTML を入れる
printf '前の返事\n\n```mermaid\nflowchart LR\n  P --> Q\n```\n\n終了: OK\n' > "$H/20261206T100000000-sess0001.md"
printf '%s\n' '1\. 返事の本文です。' '' '| 案 | 内容 |' '|---|---|' '| A | <b>表</b><img src=y onerror="window.__y=1"> |' '' \
  '```mermaid' 'flowchart LR' '  A --> B' '```' '' '生の行 <b>太字</b><img src=x onerror="window.__x=1">' '' 'ⅰ 項目' '終了: OK' > "$H/20261206T100500000-sess0001.md"
for n in 20261206T100000000 20261206T100500000; do
  printf '{"cwd":"/x/repo","ts":"%s","session_id":"sess0001-aaaa","terminal":null,"herdr_pane":null}\n' "$(echo $n | sed -E 's/(....)(..)(..)T(..)(..)(..).*/\1-\2-\3T\4:\5:\6+09:00/')" > "$H/$n-sess0001.json"
done
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_REX_BIN=/usr/bin/false RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" <<'PY'
import sys
from playwright.sync_api import sync_playwright
base = sys.argv[1]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
MODES = {"mermaid": ["mermaid"], "marked": ["marked"], "dompurify": ["dompurify"], "3 つとも": ["mermaid", "marked", "dompurify"]}
with sync_playwright() as p:
    b = p.chromium.launch()
    for name, block in MODES.items():
        pg = b.new_page(viewport={"width": 1280, "height": 800})
        errs = []
        pg.on("pageerror", lambda e: errs.append(str(e).split("\n")[0]))
        pg.route("https://cdn.jsdelivr.net/**", lambda r, _req=None, blk=block: r.abort() if any(k in r.request.url for k in blk) else r.continue_())
        pg.goto(base)
        try: pg.wait_for_function("document.getElementById('reply').innerText.trim().length > 0 && document.querySelectorAll('#chips > *').length > 0", timeout=10000)
        except Exception: pass
        pg.wait_for_timeout(1000)  # 後から出る例外を拾う
        r = pg.evaluate("""() => ({ reply: document.getElementById('reply').innerText.trim().length, chips: document.querySelectorAll('#chips > *').length,
          x: window.__x ?? null, y: window.__y ?? null, onerror: document.querySelectorAll('#reply [onerror]').length })""")
        check(f"{name} が届かない: 返事が出る", r["reply"] > 0, r["reply"])
        check(f"{name} が届かない: 上の札が出る", r["chips"] > 0, r["chips"])
        check(f"{name} が届かない: 例外が出ない", not errs, errs)
        check(f"{name} が届かない: 生 HTML の onerror が走らない", r["x"] is None and r["y"] is None and r["onerror"] == 0, r)
        pg.close()
    b.close()
print("PASS" if fail == 0 else f"{fail} FAIL")
sys.exit(1 if fail else 0)
PY
