#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# 実際のパネル入力欄から /send を通す。Codex と Orca には試験用の実行ファイルだけを使う。
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history"
cat > "$TMP/codex" <<'STUB'
#!/bin/sh
printf '%s %s\n' "$3" "$4" >> "$TEST_TMP/queue"
case "$4" in
  *reject*) echo "rejected" >&2; exit 1 ;;
  *archived*) printf 'Error: failed to queue session message: thread/queue/add failed: session %s is archived. Run `codex unarchive %s` to unarchive it first. (code -32600)\n' "$3" "$3" >&2; exit 1 ;;
  *slow*) sleep 2 ;;
esac
echo "queued"
STUB
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$2" = list ]; then
  echo '{"result":{"terminals":[{"handle":"term_a","worktreePath":"/x/demo","connected":true,"writable":true}]}}'
  exit 0
fi
printf '%s\n' "$*" >> "$TEST_TMP/terminal"
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then echo "101 claude"; else echo "claude ORCA_TERMINAL_HANDLE=term_a"; fi
STUB
chmod +x "$TMP/codex" "$TMP/orca" "$TMP/ps"
echo '{"8":"push"}' > "$TMP/state/keys.json" # 6 /compact・7 /exit (既定) に、字の 8 push を足す (item 555 例 5)
TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_CODEX_BIN="$TMP/codex" RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" <<'PY'
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path
import sys
from playwright.sync_api import expect, sync_playwright

base, tmp = sys.argv[1], Path(sys.argv[2])
sid_a = "01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c"
sid_b = "01a1edc0-bb13-7693-b3c6-e47822af640c"
sid_c = "02345678-aaaa-bbbb-cccc-dddddddddddd"
start = datetime.now(timezone.utc) - timedelta(minutes=5)
def write_reply(n, sid, body, codex=True):
    stem = f"20261118T10000{n}000-{sid[:8]}"
    history = tmp / "state" / "history"
    meta = dict(cwd="/x/demo", session_id=sid, ts=(start + timedelta(seconds=n)).isoformat(),
                terminal=None if codex else "term_a", agent_kind="codex" if codex else "claude")
    (history / f"{stem}.json").write_text(json.dumps(meta))
    (history / f"{stem}.md").write_text(body)
    return stem + ".md"

name_b = write_reply(1, sid_b, "Codex B")
write_reply(2, sid_c, "Claude", codex=False)
write_reply(3, sid_a, "Codex A")
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1440, "height": 900})
    page.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page.goto(base)
    text, send, status = (page.locator(f"#{id}") for id in ("ctext", "csend", "cmsg"))
    label = page.locator("#cto")
    head = page.locator("#chead")
    PAINT = "rgb(27, 41, 65)"  # 送り先を選んでいる間の見出しの塗り (送り先ハイライト)
    reply = page.locator("#reply")
    top_a = page.locator(f'#chips [data-s="{sid_a}"]')
    top_b = page.locator(f'#chips [data-s="{sid_b}"]')
    top_claude = page.locator('#chips [data-s="term_a"]')
    pin_b = page.locator(f'#cchips [data-s="{sid_b}"]')
    expect(reply).to_contain_text("Codex A")
    expect(label).to_contain_text("Codex")
    expect(head).not_to_have_css("background-color", PAINT)
    expect(pin_b).to_be_visible()  # live:false の Codex も右の送り先に出る
    expect(text).to_be_enabled()
    for selector in ("#cattach", '#cact [data-k="6"]', '#cact [data-cmd="model"]'):
        expect(page.locator(selector)).to_be_disabled()
    for selector in ('#cact [data-k="1"]', '#cact [data-k="7"]', '#cact [data-k="8"]'):  # 字のボタンと /exit は Codex の返事の行でも押せる (item 555)
        expect(page.locator(selector)).to_be_enabled()
    text.fill("/co")
    expect(page.locator("#sug")).to_be_hidden()
    requests = []
    page.on("request", lambda request: requests.append(request.url))
    text.evaluate("""el => {
        const files = new DataTransfer();
        files.items.add(new File(['x'], 'check.png', { type: 'image/png' }));
        el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: files, bubbles: true, cancelable: true }));
        el.dispatchEvent(new DragEvent('drop', { dataTransfer: files, bubbles: true, cancelable: true }));
    }""")
    assert not any(url.endswith("/paste") for url in requests)

    text.fill("follow A")
    with page.expect_response(lambda r: r.url.endswith("/send")) as response:
        text.press("Control+Enter")
    assert response.value.ok
    expect(status.locator(".queue-accepted")).to_have_text("キューに登録")
    expect(text).to_have_value("")
    assert (tmp / "queue").read_text().splitlines() == [f"{sid_a} --message=follow A"]

    text.fill("Aの下書き")
    pin_b.click()
    expect(label).to_contain_text("Codex")
    expect(head).to_have_css("background-color", PAINT)
    expect(reply).to_contain_text("Codex B")
    expect(text).to_have_value("")
    text.fill("pinned B")
    top_a.evaluate("e => e.click()")  # 上の会話チップは、送信先リストの行と同じく送り先も移す
    expect(reply).to_contain_text("Codex A")
    expect(text).to_have_value("Aの下書き")
    pin_b.click()
    expect(reply).to_contain_text("Codex B")
    expect(text).to_have_value("pinned B")
    send.click()
    expect(status.locator(".queue-accepted")).to_have_text("キューに登録")
    assert (tmp / "queue").read_text().splitlines()[-1] == f"{sid_b} --message=pinned B"
    page.locator('#chips [data-s=""]').evaluate("e => e.click()")  # 上の『最新』で送り先の固定も外れる (『追従』の行は無くした、rmv-crd)
    expect(page.locator("#cchips")).not_to_contain_text("追従")
    expect(head).not_to_have_css("background-color", PAINT)
    expect(reply).to_contain_text("Codex A")
    expect(text).to_have_value("Aの下書き")

    text.fill("reject")
    send.click()
    expect(status).to_contain_text("rejected")
    expect(text).to_have_value("reject")
    top_b.evaluate("e => e.click()")
    expect(reply).to_contain_text("Codex B")
    text.fill("Bの下書き")
    top_a.evaluate("e => e.click()")
    expect(reply).to_contain_text("Codex A")
    text.fill("slow A")
    send.click()
    expect(send).to_be_disabled()
    top_b.evaluate("e => e.click()")
    expect(reply).to_contain_text("Codex B")
    expect(text).to_be_enabled()
    expect(text).to_have_value("Bの下書き")
    expect(status).not_to_contain_text("キューに登録")
    top_a.evaluate("e => e.click()")
    expect(reply).to_contain_text("Codex A")
    expect(text).to_have_value("")

    held = []
    def hold(route):
        held.append(route)
    # 同じ会話の新着を待つ間は入力欄のフォーカスを保つ。
    name_next = "20261118T100004000-01a1edc0.md"
    page.route(f"**/history/{name_next}", hold)
    text.fill("変換中の下書き")
    text.focus()
    assert write_reply(4, sid_a, "Aの新着") == name_next
    page.wait_for_function("document.querySelector('#pos').textContent === '2 / 2'")
    expect(text).to_be_focused()
    expect(text).to_be_enabled()
    assert held
    for route in held[:]:
        route.continue_()
    page.unroute(f"**/history/{name_next}", hold)
    expect(reply).to_contain_text("Aの新着")
    expect(text).to_have_value("変換中の下書き")

    # 読み込み中に別セッションへ移る時は、送り先も字もすぐ移った先の会話になる。遅い応答は無視する。
    held.clear()
    page.route(f"**/history/{name_b}", hold)
    top_b.evaluate("e => e.click()")
    expect(text).to_have_value("Bの下書き")
    top_a.evaluate("e => e.click()")
    expect(reply).to_contain_text("Aの新着")
    assert held
    with page.expect_response(lambda r: r.url.endswith(f"/history/{name_b}")) as response:
        for route in held[:]:
            route.continue_()
    response.value.finished()
    page.unroute(f"**/history/{name_b}", hold)
    expect(reply).to_contain_text("Aの新着")
    assert len((tmp / "queue").read_text().splitlines()) == 4

    top_claude.evaluate("e => e.click()")
    expect(reply).to_contain_text("Claude")
    expect(label).not_to_contain_text("Codex")
    expect(page.locator("#cattach")).to_be_enabled()
    expect(page.locator('#cact [data-k="6"]')).to_be_enabled()
    expect(text).to_have_value("")
    text.fill("Claude text")
    with page.expect_response(lambda r: r.url.endswith("/send")) as response:
        send.click()
    assert response.value.ok
    expect(text).to_have_value("")
    assert "Claude text" in (tmp / "terminal").read_text()
    assert len((tmp / "queue").read_text().splitlines()) == 4
    page.locator("#cfile").set_input_files(
        {"name": "fixture.pdf", "mimeType": "application/pdf", "buffer": b"%PDF-1.4"})
    expect(page.locator("#cimgs")).to_contain_text("fixture.pdf")
    top_a.evaluate("e => e.click()")
    expect(reply).to_contain_text("Aの新着")
    expect(page.locator("#cimgs")).to_be_hidden()
    top_claude.evaluate("e => e.click()")
    expect(page.locator("#cimgs")).to_be_visible()
    expect(page.locator("#cimgs")).to_contain_text("fixture.pdf")
    # 生きている会話の 📌 は一覧を何度取り直しても残る (item 284)
    page.evaluate("localStorage.setItem('rmx.chat.pin', JSON.stringify({ '': 'term_a' }))")
    page.goto(base + "/?s=term_a")
    page.wait_for_timeout(5000)
    assert "term_a" in (page.evaluate("localStorage.getItem('rmx.chat.pin')") or "")
    # 一覧から消えた会話の 📌: 一覧が取れていれば (x-rmv-live: ok) ひとりでに外れ、送れる形に戻る (item 284)
    # 📌 を押すと表示も ?s= で同じ会話に絞るので、?s= 付きで開いた形で確かめる (?s= も外れ、表示中の返事へ送れる)
    page.evaluate("localStorage.setItem('rmx.chat.pin', JSON.stringify({ '': 'gone-session' }))")
    page.goto(base + "/?s=gone-session")
    page.wait_for_function("!(localStorage.getItem('rmx.chat.pin') || '').includes('gone-session')", timeout=10000)
    ghost = page.locator('#cchips [data-s=""]')
    expect(ghost).to_have_count(0)
    page.wait_for_function("!new URL(location.href).searchParams.get('s')", timeout=5000)
    expect(reply).not_to_be_empty()
    expect(page.locator("#cwhy")).to_have_text("")
    expect(page.locator("#csend")).to_be_enabled()
    # 生死が取れない時 (x-rmv-live: unknown) は外さない。『選んだ会話（返事なし）』の行を押すと外れる
    def unknown(route):
        try: r = route.fetch()
        except Exception as e: print("捨てた /history:", f"{type(e).__name__}: {e}".splitlines()[0], flush=True); return  # 閉じた画面の 2 秒ごとの読み直しが途中だった時。次の操作に例外を持ち越さない
        route.fulfill(response=r, headers={**r.headers, "x-rmv-live": "unknown"})
    page.route("**/history", unknown)
    page.evaluate("localStorage.setItem('rmx.chat.pin', JSON.stringify({ '': 'gone-session' }))")
    page.goto(base + "/?s=gone-session")
    expect(ghost).to_have_text("選んだ会話（返事なし）")
    page.wait_for_timeout(5000)
    assert "gone-session" in (page.evaluate("localStorage.getItem('rmx.chat.pin')") or "")
    ghost.click()
    expect(ghost).to_have_count(0)
    assert "gone-session" not in (page.evaluate("localStorage.getItem('rmx.chat.pin')") or "")

    # ---- item 555: Codex の返事の行の字のクイックボタンと /exit。1 つの server に PC とスマホの 2 つの画面をつなぐ (上の page の route は付いてこない)
    sid_d, sid_e, sid_f = "0d0d0d0d-1111-7222-8333-444455556666", "0e0e0e0e-1111-7222-8333-444455556666", "0f0f0f0f-1111-7222-8333-444455556666"
    write_reply(5, sid_d, "Codex D"); write_reply(6, sid_e, "Codex E")
    queue = lambda: (tmp / "queue").read_text().splitlines()
    ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
    pcx = browser.new_context(viewport={"width": 1440, "height": 900}); pcx.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    pc = pcx.new_page(); pc.goto(base)
    mob = browser.new_context(viewport={"width": 412, "height": 915}, user_agent=ANDROID, has_touch=True, is_mobile=True, device_scale_factor=2).new_page(); mob.goto(base)
    row = lambda pg, sid: pg.locator(f'#cchips [data-s="{sid}"]')
    expect(row(pc, sid_d)).to_have_count(1); expect(row(mob, sid_d)).to_have_count(1)
    row(pc, sid_d).click()  # 📌 D
    expect(pc.locator("#cto")).to_contain_text("Codex")
    expect(pc.locator("#chead")).to_have_css("background-color", PAINT)
    expect(pc.locator("#reply")).to_contain_text("Codex D")
    key = lambda k: pc.locator(f'#cact [data-k="{k}"]')
    def press(k, by_key=False):
        with pc.expect_response(lambda r: r.url.endswith("/send")) as r:
            if by_key: pc.evaluate("document.activeElement?.blur()"); pc.keyboard.press(k)
            else: key(k).click()
        return r.value
    # 例 5: / で始まらない字 (A・push) は押せて、パネル入力欄で打ったのと同じにキューへ (reset を付けない)。数字キーでも同じ。/compact は薄い
    expect(key("1")).to_be_enabled(); expect(key("8")).to_be_enabled(); expect(key("6")).to_be_disabled()
    q0 = len(queue())
    r = press("1")
    assert r.ok and r.request.post_data_json["reset"] is False, r.request.post_data_json
    assert queue()[q0:] == [f"{sid_d} --message=A"], queue()[q0:]
    expect(pc.locator("#cmsg .queue-accepted")).to_have_text("キューに登録")
    r = press("1", by_key=True)
    assert r.ok and r.request.post_data_json["reset"] is False and queue()[-1] == f"{sid_d} --message=A", r.request.post_data_json
    r = press("8")
    assert r.ok and queue()[-1] == f"{sid_d} --message=push", queue()[-1]
    # /compact は Codex の行の can.model が真でも薄い (pane の行の model は真。6〜0 の出し分けは can.model を見ない)
    def model_on(route):
        res = route.fetch(); rows = res.json()
        for e in rows:
            if e.get("codex"): e["can"]["model"] = True
        route.fulfill(response=res, json=rows)
    pc.route("**/history", model_on)
    pc.wait_for_function(f"all.some((e) => e.session === '{sid_d}' && e.can.model)", timeout=8000)
    pc.evaluate("renderChat()")
    expect(key("6")).to_be_disabled(); expect(key("1")).to_be_enabled()
    pc.unroute("**/history", model_on)
    # 例 1: /exit のボタン → 行が送信先リストから消える (📌 にしていた PC でも、スマホでも)。Codex には何も送らない。記録は消さない
    q1, files = len(queue()), len(list((tmp / "state" / "history").iterdir()))
    r = press("7")
    assert r.ok and r.json()["via"] == "closed", r.text()
    expect(pc.locator("#cmsg .queue-accepted")).to_have_text("行を閉じました")
    expect(row(pc, sid_d)).to_have_count(0)
    expect(row(mob, sid_d)).to_have_count(0, timeout=8000)
    assert len(queue()) == q1 and len(list((tmp / "state" / "history").iterdir())) == files
    # 例 1: パネル入力欄に /exit と打って送っても同じ
    row(pc, sid_e).click()
    expect(pc.locator("#reply")).to_contain_text("Codex E")
    text_pc = pc.locator("#ctext")
    text_pc.fill("/exit")
    with pc.expect_response(lambda r: r.url.endswith("/send")) as r:
        text_pc.press("Control+Enter")
    assert r.value.ok and r.value.request.post_data_json["reset"] is False
    expect(row(pc, sid_e)).to_have_count(0); expect(row(mob, sid_e)).to_have_count(0, timeout=8000)
    assert len(queue()) == q1
    # 例 3: 『終了したものも表示』を押している間は閉じた行も出る。もう一度押すと消える
    pc.locator("#pdead").evaluate("el => el.click()")
    expect(row(pc, sid_d)).to_have_count(1); expect(row(pc, sid_e)).to_have_count(1)
    pc.locator("#pdead").evaluate("el => el.click()")
    expect(row(pc, sid_d)).to_have_count(0); expect(row(pc, sid_e)).to_have_count(0)
    # 例 2: 閉じた会話に新しい返事が届くと行が戻る (PC もスマホも)
    write_reply(7, sid_d, "D の新着")
    expect(row(pc, sid_d)).to_have_count(1, timeout=8000); expect(row(mob, sid_d)).to_have_count(1, timeout=8000)
    expect(row(pc, sid_e)).to_have_count(0)
    # 例 4: Codex の側で終わった (archived の) 会話に送ると、長い英語の代わりに例の文
    write_reply(8, sid_f, "Codex F")
    row(pc, sid_f).click()
    expect(pc.locator("#reply")).to_contain_text("Codex F")
    text_pc.fill("archived 続き")
    pc.locator("#csend").click()
    expect(pc.locator("#cmsg")).to_have_text("この Codex の会話は終わっています。/exit で行を閉じられます")
    # Claude Code の行のクイックボタンは今までどおり reset 付き
    pc.locator('#chips [data-s=""]').evaluate("e => e.click()")
    pc.locator('#chips [data-s="term_a"]').evaluate("e => e.click()")
    expect(pc.locator("#reply")).to_contain_text("Claude")
    expect(key("6")).to_be_enabled()
    r = press("1")
    assert r.request.post_data_json["reset"] is True, r.request.post_data_json
    browser.close()
print("PASS: Codex follow and pin, drafts, failure, pending send, history and Claude")
PY
