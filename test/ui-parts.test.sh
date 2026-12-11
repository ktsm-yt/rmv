#!/usr/bin/env bash
# 画面の部品を配る口 /ui/<名前> の試験 (2026-12-01 item 209 段 1)。この server は中継越しに外からも届くので、部品のほかは何も返さない事を見る。
# 本物の state・herdr・Orca・走っている Claude は見ない (repo を一時 dir に写し、state も一時 dir。orca / herdr / ps は差し替え)。
#   (1) index.html が名指す /ui/ の部品と、一時の写しに置いた見本の部品が 200・no-store・正しい content-type
#   (2) 部品でない物 (.. を含む path・state/・hooks/・*.ts・ほかの形の名前・無い名前) は 404。断られたかを見るため、写しには実物を置く
#   (2b) ui/ の中の symlink (先は ui/ の外) と、大文字小文字だけ違う名前 (Mac は区別しないので ui/Upper.js に当たる) も 404
#   (3) 部品 1 枚の更新時刻だけを進めると /history の x-rmv-page が変わる (開きっぱなしの画面が読み直す印)
#   (4) 最初の描画: #proj が現れた時点で html の幅の class が付いている。index.html が defer / module で読む部品の応答は止めたまま
# 実行: bash test/ui-parts.test.sh   (bun / curl / uv / playwright の chromium が要る)
#   RMV_DIR=<dir> で写す元 (server.ts + index.html) を差し替えられる (旧版に当てると (1) の見本と (3) が FAIL = negative control)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
R="$TMP/repo"; STATE="$TMP/state"
mkdir -p "$R/ui" "$R/state" "$R/hooks" "$STATE/history"
cp "$RMV_DIR"/*.ts "$RMV_DIR/index.html" "$R/"
[ -d "$RMV_DIR/ui" ] && cp "$RMV_DIR"/ui/* "$R/ui/" 2>/dev/null
printf 'body{}\n' > "$R/ui/t-sample.css"; printf '"use strict";\n' > "$R/ui/t-sample.js"; printf 'export {};\n' > "$R/ui/t-sample.mjs"
cp "$R/server.ts" "$R/ui/server.ts"; cp "$R/core.ts" "$R/ui/core.ts"; printf 'x\n' > "$R/ui/Upper.js"; printf 'x\n' > "$R/ui/page.html"
printf 'secret\n' > "$R/state/x"; printf 'secret\n' > "$R/hooks/x"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
FAIL=0; CASES=0
check() { CASES=$((CASES + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$R/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

# (1) 配る物。index.html が名指す部品は PR-1 の時点では 0 件 (index.html はまだ部品を読まない)
named="$(grep -oE '"/ui/[a-z0-9-]+\.(css|js|mjs)"' "$R/index.html" | tr -d '"' | sort -u)"
echo "index.html が名指す部品: $(printf '%s' "$named" | grep -c .) 件"
for p in $named /ui/t-sample.css /ui/t-sample.js /ui/t-sample.mjs; do
  h="$(curl -s -D - -o /dev/null "$BASE$p" | tr -d '\r')"
  case "$p" in *.css) want="text/css; charset=utf-8" ;; *) want="text/javascript; charset=utf-8" ;; esac
  check "$p 200" "$(printf '%s\n' "$h" | head -1 | cut -d' ' -f2)" 200
  check "$p no-store" "$(printf '%s\n' "$h" | sed -n 's/^cache-control: //Ip')" no-store
  check "$p content-type" "$(printf '%s\n' "$h" | sed -n 's/^content-type: //Ip')" "$want"
done

# (2) 返さない物
for p in /ui/../server.ts /ui/%2e%2e/server.ts /ui/..%2fserver.ts /ui/server.ts /ui/core.ts /ui/../state/x /ui/../hooks/x /ui/ /ui/nope.js /ui/../index.html /ui/Upper.js /ui/page.html; do
  check "$p 404" "$(curl -s --path-as-is -o /dev/null -w '%{http_code}' "$BASE$p")" 404
done

# (2b) 名前の形は合うが、ui/ の一覧に同じ字の普通のファイルとして無い物 (rmv-1c7)
ln -s ../server.ts "$R/ui/link.js"; ln -s /etc/hosts "$R/ui/hosts.css"
for p in /ui/link.js /ui/hosts.css /ui/upper.js; do
  check "$p 404" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE$p")" 404
done

# (3) 部品 1 枚だけを index.html より新しくすると版が変わる
ver() { curl -s -D - -o /dev/null "$BASE/history" | tr -d '\r' | sed -n 's/^x-rmv-page: //Ip'; }
v1="$(ver)"
python3 -c 'import os,sys,time; t = time.time() + 3600; os.utime(sys.argv[1], (t, t))' "$R/ui/t-sample.js" # 1 時間後 (date -v は Mac だけ)
v2="$(ver)"
echo "x-rmv-page: $v1 → $v2"
check "部品の更新で x-rmv-page が変わる" "$([ -n "$v1" ] && [ "$v1" != "$v2" ] && echo changed)" changed

# (4) 最初の描画の時点の html の class
uv run --with playwright python - "$BASE" "$R/index.html" <<'PY' || FAIL=$((FAIL + 1))
import re, sys
from playwright.sync_api import sync_playwright
base, index = sys.argv[1], sys.argv[2]
html = open(index, encoding="utf-8").read()
# defer の classic と type=module で読む部品 (止めておく物)。head で同期に読む部品は止めない
held = set()
for tag in re.findall(r"<script\b[^>]*>", html):
    m = re.search(r'src="(/ui/[^"]+)"', tag)
    if m and (re.search(r"\bdefer\b", tag) or 'type="module"' in tag):
        held.add(m.group(1))
print(f"止めた部品: {len(held)} 件 {sorted(held)}")
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
INIT = """
new MutationObserver((_, o) => { if (document.getElementById('proj')) { window.__first = document.documentElement.className; o.disconnect(); } })
  .observe(document, { childList: true, subtree: true });
"""
CASES = [("PC 1280", {"viewport": {"width": 1280, "height": 800}}, {"wide"}),
         ("スマホ 360", {"viewport": {"width": 360, "height": 780}, "user_agent": ANDROID, "is_mobile": True, "has_touch": True}, {"mob", "narrow", "xs"}),
         ("スマホ 820", {"viewport": {"width": 820, "height": 1000}, "user_agent": ANDROID, "is_mobile": True, "has_touch": True}, {"mob", "narrow", "xs", "split"})]
fail = 0
with sync_playwright() as p:
    b = p.chromium.launch()
    for label, opts, want in CASES:
        ctx = b.new_context(**opts)
        ctx.add_init_script(INIT)
        ctx.route(lambda u: any(u.endswith(h) for h in held), lambda route: None)  # 応答しないまま止める
        page = ctx.new_page()
        page.goto(base + "/", wait_until="commit")
        page.wait_for_function("window.__first !== undefined", timeout=10000)
        got = set(page.evaluate("window.__first").split())
        ok = got == want
        fail += 0 if ok else 1
        print(("ok   " if ok else "FAIL ") + f"最初の描画 {label}: html.class = {sorted(got)}" + ("" if ok else f" (want {sorted(want)})"))
        ctx.close()
    b.close()
sys.exit(1 if fail else 0)
PY
CASES=$((CASES + 3))

echo "$CASES 件中 FAIL $FAIL"
[ "$FAIL" = 0 ]
