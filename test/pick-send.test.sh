#!/usr/bin/env bash
# スマホ 1 列で、『決めること』の最後の選択肢の段の右端のボタンから送る試験。
# 選ぶ前 = 1 回押すと全部の推奨を送る。選んだ後 = 件数が出て、付けた行メモを送る。
# 書きかけの字がある時は送る前にまとめ送信枠を開く。送れなかった時も開いて理由を見せる。推奨の無い問いが混ざる返事・前の返事・送った後の返事では推奨を送れない。
# 本物の state・Orca には繋がない。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/pick-send.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で静止画も出す)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

entry() { # entry <時刻 HHMMSS> <session> <terminal の JSON> : 本文は stdin
  local md="$STATE/history/20261201T$1000-$2.md"
  cat > "$md"
  printf '{"cwd":"/tmp/rmv-%s","session_id":"%s","ts":"2026-12-01T%s:%s:%s+09:00","name":"%s","terminal":%s,"agent_kind":"claude"}\n' \
    "$2" "$2" "${1:0:2}" "${1:2:2}" "${1:4:2}" "$(basename "$md")" "$3" > "${md%.md}.json"
}
entry 100000 aaaaaaaa '"term_a"' <<'MD'
1\. 前の返事です。

**決めること**
ⅰ 前の問い: はい (推奨) / いいえ
MD
entry 110000 bbbbbbbb '"term_b"' <<'MD'
1\. 推奨の無い問いが混ざる返事です。

**決めること**
ⅰ 色: 濃い (推奨) / 薄い
ⅱ 置き場: 手元 / 共有
MD
entry 111000 cccccccc '"term_c"' <<'MD'
1\. 字で答える問いが混ざる返事です。

**決めること**
ⅰ 色: 濃い (推奨) / 薄い
ⅱ 名前を教えてください
MD
entry 112000 dddddddd null <<'MD'
1\. 送れない返事です。

**決めること**
ⅰ 色: 濃い (推奨) / 薄い
MD
entry 113000 eeeeeeee '"term_e"' <<'MD'
1\. ＋ が下の段に回る返事です。

**決めること**
ⅰ 設定画面の色: 濃い見出し (推奨) / 薄い見出し / 今のまま
MD
entry 120000 aaaaaaaa '"term_a"' <<'MD'
1\. 今の返事です。

**決めること**
ⅰ 設定画面の色: 濃い見出し (推奨) / 薄い見出し / 今のまま
ⅱ 字の大きさ: 大きくする (推奨) / 今のまま
MD

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" "$A/test/cdn" <<'EOF'
import json, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
base, shots, cdn_dir = sys.argv[1:4]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
B = "#reply .picksend"
NOW, OLD = "20261201T120000000-aaaaaaaa.md", "20261201T100000000-aaaaaaaa.md"
def cdn(r):  # index.html が CDN から読む物は手元の写しを返す。図の部品 (mermaid) は見本に図が無いので空の代わり
    f = Path(cdn_dir, r.request.url.split("/npm/")[1]); head = {"access-control-allow-origin": "*"}
    if f.is_file(): return r.fulfill(path=str(f), content_type="text/javascript", headers=head)
    r.fulfill(body="export default { initialize() {}, run: async () => {} }", content_type="text/javascript", headers=head)

with sync_playwright() as p:
    br = p.chromium.launch()
    def page(s="aaaaaaaa", w=360, mob=True):
        """返事 1 つを開いた新しい画面。pg.sent = 送った中身、pg.answer = /send の返し方 (状態, 字)"""
        cx = br.new_context(viewport={"width": w, "height": 760}, timezone_id="Asia/Tokyo", **(dict(user_agent=ANDROID, has_touch=True, is_mobile=True) if mob else {}))
        pg = cx.new_page(); pg.sent = []; pg.answer = (200, "{}"); pg.set_default_timeout(8000)
        pg.on("pageerror", lambda e: check("画面のエラーが無い", False, e))
        def send(r): pg.sent.append(json.loads(r.request.post_data)); r.fulfill(status=pg.answer[0], body=pg.answer[1])
        pg.route("https://cdn.jsdelivr.net/**", cdn); pg.route("**/send", send)
        pg.goto(base + f"/?s=term_{s[0]}" if s != "dddddddd" else base + "/", wait_until="domcontentloaded")
        pg.wait_for_function("typeof curName === 'function' && !!curName() && !!document.querySelector('#reply [data-ch]')")
        return pg
    def show(pg, name):
        pg.evaluate("(n) => showIdx(list.findIndex((e) => e.name === n))", name)
        pg.wait_for_function("n => curName() === n", arg=name)
    look = lambda pg: pg.evaluate("""(b) => { const x = document.querySelector(b); if (!x) return "無し";
      const s = getComputedStyle(x); return s.display === "none" ? "無し" : s.visibility === "hidden" ? "見えない" : x.dataset.count || "推奨"; }""", B)
    pick = lambda pg, t: pg.locator(f'#reply [data-ch] .choice[data-c="{t}"]').tap()
    def settle(pg): pg.wait_for_function("!sendingOneColNotes && !sendingNotes.size"); pg.wait_for_timeout(100)
    def shot(pg, name):
        if shots: pg.locator("#reply .blk").last.scroll_into_view_if_needed(); pg.screenshot(path=f"{shots}/{name}.png")

    pg = page()
    check("1 開いた返事は今の返事", pg.evaluate("curName()") == NOW, pg.evaluate("curName()"))
    check("1 選ぶ前: 推奨を送るボタンが出る", look(pg) == "推奨", look(pg)); shot(pg, "1-before")
    check("1 ボタンは最後の選択肢の段に 1 つだけ", pg.evaluate("b => [document.querySelectorAll(b).length, document.querySelector(b).closest('[data-ch]').dataset.anchor]", B) == [1, "決めること-ⅱ"])
    size = pg.evaluate("b => { const r = document.querySelector(b).getBoundingClientRect(); return [r.width, r.height]; }", B)
    check("1 指で押せる大きさ (44px 以上)", min(size) >= 44, size)
    pg.locator(B).tap(); settle(pg)
    text = pg.sent[0]["text"] if pg.sent else ""
    check("1 1 回押すと 1 通だけ、表示中の返事へ送る", len(pg.sent) == 1 and pg.sent[0]["name"] == NOW, pg.sent)
    check("1 全部の問いの推奨が入る", "→ 濃い見出し" in text and "→ 大きくする" in text and "薄い見出し\n" not in text, text)
    check("1 ボタンの字は引用に混ざらない", "「ⅱ 字の大きさ: 大きくする (推奨) / 今のまま」→ 大きくする" in text, text)
    check("1 送った後は、推奨をもう一度送れる形に戻らない", look(pg) == "見えない", look(pg))
    pick(pg, "薄い見出し")
    check("1 送った後でも、選び直せば送れる", look(pg) == "1", look(pg))

    pg = page()
    pick(pg, "薄い見出し"); check("2 1 つ選ぶと件数 1", look(pg) == "1", look(pg))
    pick(pg, "大きくする"); check("2 2 つ選ぶと件数 2", look(pg) == "2", look(pg)); shot(pg, "2-picked")
    pick(pg, "大きくする"); check("2 選択を外すと件数が減る", look(pg) == "1", look(pg))
    check("2 選ぶだけでは送らない", not pg.sent, pg.sent)
    pg.locator(B).tap(); settle(pg)
    text = pg.sent[0]["text"] if pg.sent else ""
    check("2 選んだ分だけを送る", len(pg.sent) == 1 and "→ 薄い見出し" in text and "字の大きさ" not in text, pg.sent)

    pg = page()
    pick(pg, "薄い見出し"); pick(pg, "薄い見出し")
    check("3 選んで外すと、推奨を送るボタンに戻る", look(pg) == "推奨", look(pg))
    pg.evaluate("writeChatDraft(sharedNoteDraftKey(), '書きかけ')")
    pg.locator(B).tap(); pg.wait_for_timeout(300)
    check("3 書きかけがある時は送らず、まとめ送信枠を開いて見せる", not pg.sent and pg.locator("#free").is_visible() and pg.locator("#free").input_value() == "書きかけ", pg.sent)
    check("3 推奨は選んだ形になっている", look(pg) == "2", look(pg)); shot(pg, "3-draft")
    pg.locator("#send").tap(); settle(pg)
    check("3 続けて送信を押すと、推奨と書きかけが 1 通で届く", len(pg.sent) == 1 and "→ 濃い見出し" in pg.sent[0]["text"] and pg.sent[0]["text"].endswith("書きかけ"), pg.sent)

    pg = page(); pg.answer = (400, "端末が見つかりません")
    pg.locator(B).tap(); settle(pg)
    check("4 送れなかった時は、まとめ送信枠を開いて理由を見せる", pg.locator("#tray").is_visible() and "端末が見つかりません" in pg.locator("#tray").inner_text(), pg.locator("#chat").inner_text())
    check("4 選んだ推奨は残り、件数が出る", look(pg) == "2", look(pg)); shot(pg, "4-failed")
    pg.answer = (200, "{}"); pg.locator(B).tap(); settle(pg)
    check("4 もう一度押すと送り直せる", len(pg.sent) == 2 and pg.sent[0]["text"] == pg.sent[1]["text"] and look(pg) == "見えない", [pg.sent, look(pg)])

    pg = page(); hold = []
    pg.unroute("**/send"); pg.route("**/send", lambda r: hold.append(r))
    pg.locator(B).tap(); pg.wait_for_function("sendingOneColNotes")
    check("5 送信中は押せない", pg.locator(B).is_disabled())
    pg.locator(B).dispatch_event("click"); pg.wait_for_timeout(200)
    check("5 送信中に重ねて送らない", len(hold) == 1, len(hold)); hold[0].fulfill(status=200, body="{}"); settle(pg)

    pg = page("bbbbbbbb")
    check("6 推奨の無い問いが混ざる: 推奨は送れない", look(pg) == "見えない", look(pg))
    pick(pg, "共有"); check("6 選べば送れる", look(pg) == "1", look(pg))
    pg = page("cccccccc"); check("6 字で答える問いが混ざる: 推奨は送れない", look(pg) == "見えない", look(pg))
    pg = page(); show(pg, OLD); check("6 前の返事: 推奨は送れない", look(pg) == "見えない", look(pg))
    pick(pg, "いいえ"); check("6 前の返事でも、選べば送れる", look(pg) == "1", look(pg))
    pg = page("dddddddd"); show(pg, "20261201T112000000-dddddddd.md"); check("6 送れない返事: ボタンを出さない", look(pg) == "無し", look(pg))

    HEIGHT = "b => { const x = document.querySelector(b), blk = x.closest('.blk'), h = blk.offsetHeight; x.style.display = 'none'; const without = blk.offsetHeight; x.style.display = ''; return [h, without]; }"
    for s, name in (("aaaaaaaa", "＋ の右が空く"), ("eeeeeeee", "＋ が下の段に回る")):
        pg = page(s); h = pg.evaluate(HEIGHT, B); check(f"7 {name}返事: 枠の高さが増えない", h[0] == h[1], h); shot(pg, f"7-{s[0]}")
        r = pg.evaluate("b => { const x = document.querySelector(b), r = x.getBoundingClientRect(), p = x.parentElement.getBoundingClientRect(); return p.right - r.right; }", B)
        check(f"7 {name}返事: 右端にそろう", abs(r) < 1, r)

    pg = page(w=820); check("8 開いた Fold (2 列) には出さない", look(pg) == "無し", look(pg))
    pg = page(w=1280, mob=False); check("8 PC には出さない", look(pg) == "無し", look(pg))
    br.close()
print("NG" if fail else "OK", f"{fail} 件失敗")
sys.exit(1 if fail else 0)
EOF
