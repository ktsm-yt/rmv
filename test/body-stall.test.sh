#!/usr/bin/env bash
# 本文を出すのに 3 秒より長くかかった時だけ state/body-stall.jsonl に行が残り、速い時は 1 行も残らない事 (ui/stall-log.js、body-stall-log.ts)
# 本文の要求は画面の手前で止めるので、server には『届いていない』(req.s = none) と残る
# 実行: bash test/body-stall.test.sh   (bun / uv / playwright の chromium が要る)。RMV_DIR=<旧版> で FAIL = negative control
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
H="$TMP/state/history"; mkdir -p "$H"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
for i in 1 2 3; do
  n="20261226T10000${i}000-aaaaaaaa"
  printf '1\\. ZZBODY %s\n' "$i" > "$H/$n.md"
  printf '{"cwd":"/x/zzrepo","ts":"2026-12-26T10:00:0%s+09:00","session_id":"zz-sid","herdr_pane":"wS:pa","prompt":"ZZPROMPT"}' "$i" > "$H/$n.json"
done
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP/state/body-stall.jsonl" <<'PY'
import json, sys
from playwright.sync_api import sync_playwright
base, path = sys.argv[1:3]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"), flush=True)
    fail += not cond
def text():
    try: return open(path).read()
    except FileNotFoundError: return ""
rows = lambda: [json.loads(l) for l in text().splitlines()]
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1200, "height": 700})
    shown = lambda n: pg.wait_for_function("(n) => document.getElementById('reply').textContent.includes('ZZBODY ' + n)", arg=str(n), timeout=15000)
    pg.goto(base); shown(3)
    for i in range(10): pg.keyboard.press("ArrowRight" if i % 2 else "ArrowLeft"); shown(3 if i % 2 else 2)
    pg.wait_for_timeout(3500)  # 3 秒の時計が残っていれば鳴る
    check("速い時は 1 行も残らない", rows() == [], rows())
    held = []
    pg.route("**/history/*", lambda r: held.append(r))
    pg.keyboard.press("ArrowLeft"); pg.wait_for_timeout(4000)
    r = rows()
    check("止まっている間に slow が 1 行: 応答の頭待ち・server には届いていない", [(x["e"], x["stage"], x["req"]["s"], x["open"]["body"]) for x in r] == [("slow", "head", "none", 1)], r)
    [h.continue_() for h in held]; pg.unroute("**/history/*"); shown(2); pg.wait_for_timeout(1500)
    r = rows()
    check("出し終えたら end が 1 行: 出した・3 秒より長い", len(r) == 2 and r[1]["e"] == "end" and r[1]["how"] == "shown" and r[1]["ms"] >= 3000 and r[1]["n"] == r[0]["n"], r)
    check("本文・依頼文の字・フォルダ名・会話名が入っていない", not any(w in text() for w in ("ZZ", "zz", "aaaaaaaa", "wS")), text())
    bad = pg.evaluate("(r) => fetch('/stall', { method: 'POST', body: JSON.stringify([r]) }).then((x) => x.status)", {k: r[0][k] for k in r[0] if k not in ("v", "ts", "app", "origin", "req", "srv")} | {"n": 999, "text": "ZZBODY"})
    check("決めた項目に合わない行 → 400 で増えない", bad == 400 and len(rows()) == 2, (bad, len(rows())))
    b.close()
sys.exit(1 if fail else 0)
PY
