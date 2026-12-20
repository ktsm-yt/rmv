#!/usr/bin/env bash
# 空行で区切った普通の段落にも赤ペンの行バッジを付けられることの試験。
# 2026-11-19 user「こういう段落で赤ペンマークできないの直したいな」: 表の下の "d61: …" の段落 4 つが、直前の番号段落 "2." ごとにしか選べなかった。
# 番号段落・ⅰ の項目・表の行・コードの行バッジの付き方と名前が変わらないことも、行バッジの名前の並び全体で見る。
# 実行: bash rmv/test/para-pins.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で画面を png に残す)
#   旧版で FAIL を見る: mkdir -p /tmp/old && cp *.ts /tmp/old && git show <直す前の commit>:index.html > /tmp/old/index.html && RMV_DIR=/tmp/old bash test/para-pins.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
stem=20261119T120000000-aaaaaaaa
cat > "$STATE/history/$stem.md" <<'MD'
保留の棚卸しです。
冒頭の二行目です。

1\. 一つ目の段です。
空行を挟まない続きの行です。

2\. 保留中の 4 件です。

| 件 | 状態 | 次の一手 |
|---|---|---|
| d61 | 停止 | 閉じる |
| 8c3 | 条件待ち | 待つ |

d61: mailpilot は 10-09 から手が止まっています。
メールのまとめは今 Muse がやっていて、Hermes 側の 30 分ごとのまとめも 11-17 にやめました。
案 A〜D は『どこにメールを集めるか』の選択でしたが、その前提が変わっています。

8c3: 着手の条件は『次にスライドを触る時』なので、まだその時ではありません。
今やるなら、slide-harness の子セッションに foyer で渡します。

duj: 『どこで使えなかったか』をまだ聞いていません。
答えが 1 つあれば着手できます。

xyr: 「でかい話になりそう」と言って後回しにした件です。
着手するか決めるのはあなたなので、それまで保留のままにします。

ⅰ 項目の一つ目
ⅱ 項目の二つ目

```bash
echo code
```

語の無いただの段落です。

A: 案の理由の段です。

**決めること**
ⅰ d61 を閉じるか
MD
printf '{"cwd":"%s","session_id":"test-a","ts":"2026-11-19T12:00:00+09:00","name":"%s.md","terminal":"term_a"}\n' "/tmp/rmv O'Brien" "$stem" > "$STATE/history/$stem.json"
cp "$STATE/history/$stem.md" "$STATE/latest.html"; cp "$STATE/history/$stem.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" "$A/test/cdn" <<'EOF'
import os, sys
from playwright.sync_api import sync_playwright
base, shots, cdn = sys.argv[1:4]
MARKED = "marked@14.1.2/lib/marked.umd.js"  # index.html が CDN から読む物。手元の写し (test/cdn) を返し、CDN が読めない日にも落ちないようにする
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
WANT = ["段落 1", "1", "2", "表 d61", "表 8c3", "2-d61", "2-8c3", "2-duj", "2-xyr", "2-ⅰ", "2-ⅱ", "2-段落6", "A", "決めること", "決めること-ⅰ"]
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1400, "height": 1500}, color_scheme="dark", permissions=["clipboard-read", "clipboard-write"])
    served = []
    pg.route("https://cdn.jsdelivr.net/npm/" + MARKED, lambda r: (served.append(1), r.fulfill(path=f"{cdn}/{MARKED}")))
    pg.goto(base)
    check("marked は手元の写しを返した", len(served) == 1, served)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('決めること')", timeout=10000)
    got = pg.evaluate("[...document.querySelectorAll('#reply [data-anchor]')].map(x => x.dataset.anchor)")
    check("印の名前の並び (冒頭・番号段落・表の行・段落 4 つ・ⅰ・語の無い段落・A:・決めること)", got == WANT, got)
    check("番号段落の続きの行 (空行なし) は段落の印にならない", pg.evaluate("!document.querySelector('[data-anchor=\"1\"] .para')"))
    check("コードブロックは段落の印に入らない", pg.evaluate("!document.querySelector('.para pre, .para .cp')"))
    if shots: pg.screenshot(path=f"{shots}/before-click.png", full_page=True)
    session = pg.locator("#reply > footer.reply-session:last-child button")
    check("返事の末尾にセッション ID が出る", session.count() == 1)
    if session.count() == 1:
        session.click()
        pg.wait_for_function("document.querySelector('.reply-session button').textContent === '✓ コピーしました'")
        copied = pg.evaluate("navigator.clipboard.readText()")
        check("空白・引用符付き cwd と完全な ID がコピーされる", copied == "cd '/tmp/rmv O'\\''Brien' && claude --resume test-a", copied)
        check("セッション ID を押しても赤ペンの印が付かない", pg.locator("#reply .pinned").count() == 0)
    BOX = "[...document.querySelectorAll('#reply .para')].map(x => { const r = x.getBoundingClientRect(); return [Math.round(r.top), Math.round(r.height)] })"
    before = pg.evaluate(BOX)
    for k in ["2-d61", "2-8c3", "2-duj", "2-xyr"]:
        pg.locator(f'#reply [data-anchor="{k}"]').click(); pg.wait_for_timeout(150)
    check("段落 4 つにそれぞれ印が付く", pg.evaluate("[...document.querySelectorAll('#reply .para.pinned')].map(x => x.dataset.anchor).join()") == "2-d61,2-8c3,2-duj,2-xyr")
    check("段落を押しても番号段落 2 には印が付かない", pg.evaluate("!document.querySelector('[data-anchor=\"2\"]').classList.contains('pinned')"))
    check("印を付けても段落の位置と高さが変わらない (名前札は 1 行目の頭に入る)", pg.evaluate(BOX) == before, [before, pg.evaluate(BOX)])
    q = pg.evaluate("[...document.querySelectorAll('#margin .pin .q, #tray .q')].map(x => x.textContent).join('|')")
    check("赤ペンの引用は段落の文 (3 行をつないだ先頭)", "d61: mailpilot は 10-09 から" in q, q)
    if shots: pg.screenshot(path=f"{shots}/after-click.png", full_page=True)
    b.close()
print(f"{'FAIL' if fail else 'ok'}: {fail} failed")
sys.exit(1 if fail else 0)
EOF
