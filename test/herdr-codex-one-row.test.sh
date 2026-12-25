#!/usr/bin/env bash
# herdr の pane の Codex を送信先リストで 1 行にする (item 544 の例 1)。
# pane の題名 (~/.codex/config.toml の [tui] terminal_title を "thread-id" で終える) の末尾の欄の UUID 形の字 = 会話 ID の前方が、
# Codex の返事の記録のちょうど 1 つの会話に当たる時だけ、pane の行の sid をその会話にする。送るとその会話のキューに積む (codex queue)。
# 前方が 0 か 2 以上の会話に当たる・題名に ID が無い・専用 App Server か読み取り専用の設定がある pane は今の 2 行のまま
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
cat > "$TMP/herdr" <<'STUB'
#!/bin/sh
case "$1 $2" in
  'pane list') cat "$TEST_TMP/panes.json" ;;
  'pane get')
    python3 -c 'import json,os,sys; from pathlib import Path; root=Path(os.environ["TEST_TMP"]); panes=json.loads((root/"panes.json").read_text())["result"]["panes"]; p=next((p for p in panes if p["pane_id"]==sys.argv[1]),None); print(json.dumps({"result":{"pane":p}}))' "$3" ;;
  'pane process-info') exit 1 ;;
  'pane read') exit 1 ;; # 行を選ぶと /now が Codex の画面の下の行を読む (読めなければプルダウンは空のまま)
  'agent list') echo '{"result":{"agents":[]}}' ;;
  'tab list') echo '{"result":{"tabs":[]}}' ;;
  *) printf '%s\n' "$*" >> "$TEST_TMP/unexpected"; exit 1 ;;
esac
STUB
cat > "$TMP/codex" <<'STUB'
#!/bin/sh
python3 -c 'import json,os,sys; from pathlib import Path; p=Path(os.environ["TEST_TMP"])/"queue.jsonl"; p.open("a").write(json.dumps(sys.argv[1:])+"\n")' "$@"
echo "Queued message x for thread y."
STUB
chmod +x "$TMP/herdr" "$TMP/codex"
# wF:pR は読み取り専用の設定、wF:pM は専用 App Server の設定がある pane (どちらも今の動きのまま。題名で結ばない)
export RMV_CODEX_PANE_REPLIES="{\"codex-pane-wF-pR-term_r.md\":\"$TMP/rollout-demo-01a26f86-2c1b-7ea3-9e6d-2167e7951038.jsonl\"}"
export RMV_CODEX_PANE_BACKENDS='{"codex-pane-wF-pM-term_m.md":{"url":"ws://127.0.0.1:1","tokenEnv":"RMV_CODEX_TOKEN_TEST"}}'
mkdir -p "$TMP/state/history"
echo '{"result":{"panes":[]}}' > "$TMP/panes.json"
TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_LIVE_TTL_MS=0 RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CODEX_BIN="$TMP/codex" RMV_CODEX_TOKEN_TEST=test-token RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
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
history = tmp / "state" / "history"
A = "01a26f86-2c1b-7ea3-9e6d-2167e7951038"
B = "01a26f86-780f-7183-b7c5-bd2acc140f3e"
C = "01a26f00-0000-7000-8000-000000000001"      # 題名の頭 (会話の題) に出る別の UUID
A2 = A[:29] + "0000000"                          # A と前 29 字が同じ別の会話
D1, D2 = "01a26f90-1111-7222-8333-444455556666", "01a26f90-1111-7222-8333-44445aaabbbb"
PANE = "codex-pane-wF-pA-term_a.md"

def record(name, sid, text, ts):
    (history / f"{name}.json").write_text(json.dumps(dict(agent_kind="codex", session_id=sid, cwd="/x/Usher", ts=ts)))
    (history / f"{name}.md").write_text(text)

def title(head, sid=None):
    return f"{head} | Usher" + (f" | {sid[:29]}..." if sid else "")

def pane(pid, term, label, ttl, **kw):
    return dict(agent="codex", pane_id=pid, terminal_id=term, label=label, cwd="/x/Usher", agent_status="done", terminal_title=ttl, **kw)

def panes(*rows):
    path = tmp / "panes.json"
    pending = path.with_suffix(".tmp")
    pending.write_text(json.dumps({"result": {"panes": list(rows)}}))
    pending.replace(path)

def queued():
    q = tmp / "queue.jsonl"
    return [json.loads(line) for line in q.read_text().splitlines()] if q.exists() else []

latest = datetime.now(timezone(timedelta(hours=9))) - timedelta(minutes=5)
record("20261213T100000000-a-old", A, "A の古い返事", (latest - timedelta(minutes=1)).isoformat())
record("20261213T100100000-a-new", A, "A の新しい返事\n\n二つ目の段落", latest.isoformat())
record("20261213T095000000-b", B, "B の返事", (latest - timedelta(minutes=11)).isoformat())
record("20261213T094000000-c", C, "C の返事", (latest - timedelta(minutes=21)).isoformat())
pa = pane("wF:pA", "term_a", "依頼A", title(C, A))   # 題名の頭は会話 C の UUID。最後の字 (A の前方) を取る
panes(pa)

def post(**body):
    return page.request.post(f"{base}/send", headers={"Origin": base}, data=body)
def sid_of(name):
    return next(e for e in page.request.get(f"{base}/history").json() if e["name"] == name)["sid"]

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1440, "height": 900}, timezone_id="Asia/Tokyo")
    page.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page.goto(base)

    # 1-1: pane の行の sid = 題名の最後の前方に当たる会話 (記録 2 件の A は 1 つの会話に数える)
    row = next(e for e in page.request.get(f"{base}/history").json() if e["name"] == PANE)
    assert (row["sid"], row["delivery"]) == (A, "queue"), row

    # 1-2: 送信先リストに A は 1 行だけ。pane 名・状態・返事の頭が並ぶ
    chips = page.locator("#cchips button")
    a_rows = page.locator('#cchips button:has-text("A の新しい返事")')
    expect(a_rows).to_have_count(1)
    expect(a_rows).to_have_attribute("data-s", PANE.removesuffix(".md"))
    expect(a_rows).to_contain_text("Codex · 依頼A · 完了")
    expect(a_rows).to_contain_text(latest.strftime("%H:%M"))
    expect(page.locator('#cchips button:has-text("B の返事")')).to_have_count(1)
    expect(page.locator('#cchips button:has-text("C の返事")')).to_have_count(1)

    # 1-3: 押すと返事が左に出る。入力欄の 1 行と段落の赤ペンは A のキューに積む (--remote なし)
    a_rows.click()
    expect(page.locator("#cto")).to_contain_text("Codex · 依頼A")
    reply = page.locator("#reply")
    expect(reply).to_contain_text("A の新しい返事")
    page.locator("#ctext").fill("一行だけ")
    page.locator("#csend").click()
    expect(page.locator("#cmsg")).to_contain_text("キューに登録")
    reply.locator("[data-pin]").first.click()
    page.wait_for_function("document.activeElement?.matches('#tray textarea, #margin textarea') && document.activeElement.id !== 'free'")
    page.locator("#free").fill("赤ペン")
    page.locator("#send").click()
    expect(page.locator("#sent")).to_contain_text("キューに登録")
    q = queued()
    assert [(x[:3], x[3].splitlines()[-1]) for x in q] == [(["queue", "--thread", A], "--message=一行だけ"), (["queue", "--thread", A], "赤ペン")], q
    assert all(len(x) == 4 for x in q), q
    # item 555 例 5: まとめた行でも字のクイックボタンは押せて、その会話のキューに積む (reset を付けない)。/exit は薄く、字で打っても 400
    one = page.locator('#cact [data-k="1"]')
    expect(one).to_be_enabled()
    with page.expect_response(lambda r: r.url.endswith("/send")) as sent:
        one.click()
    assert sent.value.ok and sent.value.request.post_data_json["reset"] is False and sent.value.request.post_data_json["liveThread"] == A, sent.value.request.post_data_json
    assert queued()[-1] == ["queue", "--thread", A, "--message=A"], queued()
    expect(page.locator('#copt .q[data-t="/exit"]')).to_be_disabled()
    expect(page.locator('#copt .q[data-t="/compact"]')).to_be_disabled()
    assert post(name=PANE, liveThread=A, text="/exit").status == 400

    # 1-4: 題名の会話が B に変わった後、A 宛ての送信 (pane の行・赤ペン) は 409 で積まない
    panes(dict(pa, terminal_title=title("B の会話", B)))
    assert post(name=PANE, liveThread=A, text="古い A").status == 409
    assert post(name="20261213T100100000-a-new.md", livePane=PANE, text="古い A の赤ペン").status == 409
    assert sid_of(PANE) == B
    # 画面が送った会話 ID が引き直した物と違う時も積まない (題名は A に戻し、B 宛て)
    panes(pa)
    assert post(name=PANE, liveThread=B, text="違う宛先").status == 409
    assert len(queued()) == 3

    # 1-5b: 送る直前に同じ前方の会話が 1 つ増えた → 409。1-5: その間は pane の行と A の返事の行の 2 行に戻る
    record("20261213T100200000-a2", A2, "A2 の返事", (latest - timedelta(minutes=31)).isoformat())
    assert post(name=PANE, liveThread=A, text="紛らわしい").status == 409
    assert sid_of(PANE) is None
    expect(page.locator('#cchips button:has-text("A の新しい返事")')).not_to_have_attribute("data-s", PANE.removesuffix(".md"), timeout=8000)
    expect(page.locator('#cchips button[data-s^="codex-pane-"]')).to_contain_text("Codex · 依頼A · Usher · 完了")
    for f in history.glob("20261213T100200000-a2.*"):
        f.unlink()
    assert sid_of(PANE) == A
    # 1-5: 前方が 2 つの会話に当たる・題名に ID が無い → 結ばない
    record("20261213T090000000-d1", D1, "D1", (latest - timedelta(minutes=61)).isoformat())
    record("20261213T090100000-d2", D2, "D2", (latest - timedelta(minutes=60)).isoformat())
    panes(dict(pa, terminal_title=title("D", D1)))
    assert sid_of(PANE) is None
    panes(dict(pa, terminal_title="ふつうの題 | Usher"))
    assert sid_of(PANE) is None
    assert post(name=PANE, liveThread=A, text="ID なし").status == 409
    # thread-id の設定が無く、会話の題に別の会話の UUID がそのまま入っている → 末尾の欄でないので結ばない
    panes(dict(pa, terminal_title=f"{B} の続きを見て | Usher"))
    assert sid_of(PANE) is None
    assert post(name=PANE, liveThread=B, text="題の中の ID").status == 409

    # pane が Codex でなくなった・消えた → 409
    panes(dict(pa, agent="claude"))
    assert post(name=PANE, liveThread=A, text="別の agent").status == 409
    panes()
    assert post(name=PANE, liveThread=A, text="消えた").status == 409

    # 1-5c の残り: 専用 App Server・読み取り専用の設定がある pane は題名が A でも結ばない (今どおり sid 無し・409)
    panes(pane("wF:pR", "term_r", "読み取り", title("A", A)), pane("wF:pM", "term_m", "専用", title("A", A)))
    assert sid_of("codex-pane-wF-pR-term_r.md") is None
    assert sid_of("codex-pane-wF-pM-term_m.md") is None
    assert post(name="codex-pane-wF-pR-term_r.md", liveThread=A, text="x").status == 409
    assert post(name="codex-pane-wF-pM-term_m.md", liveThread=A, text="x").status == 409
    assert post(name="20261213T100100000-a-new.md", livePane="codex-pane-wF-pR-term_r.md", text="x").status == 409
    assert len(queued()) == 3
    assert not (tmp / "unexpected").exists(), (tmp / "unexpected").read_text()

    # 前から A の返事の行に 📌 が付いていた時は、まとめた pane の行が塗られる (畳んだ返事の行は出ない)
    panes(pa)
    pinned = browser.new_page(viewport={"width": 1440, "height": 900}, timezone_id="Asia/Tokyo")
    pinned.add_init_script(f"localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.pin', JSON.stringify({{'': '{A}'}}))")
    pinned.goto(f"{base}/?s={A}")
    expect(pinned.locator(f'#cchips button[data-s="{PANE.removesuffix(".md")}"]')).to_have_attribute("aria-pressed", "true")
    expect(pinned.locator(f'#cchips button[data-s="{A}"]')).to_have_count(0)
    expect(pinned.locator('#copt .q[data-t="/exit"]')).to_be_disabled() # item 555: 返事の行に 📌 があっても、pane にまとめた行なので /exit は薄い
    pinned.locator("#ctext").fill("/exit"); pinned.locator("#ctext").press("Control+Enter") # 送信欄で打った /exit も送らない
    expect(pinned.locator("#cmsg")).to_have_text("herdr の pane で動く Codex は rmv から閉じません")
    assert not (tmp / "state" / "codex-closed.json").exists() and len(queued()) == 3
    browser.close()
print("PASS: herdr Codex pane joins its reply by the title's thread id; stale, ambiguous and configured panes stay apart")
PY
