#!/usr/bin/env bash
# herdr の pane の Antigravity (agy) とほかの agent を送信先リストに出す (item 544 の例 2・例 3)。
# 例 2: hooks/agy-stop.py の記録 (agent_kind agy・herdr_pane) は『Antigravity · <pane> · <状態>』と返事の頭の 1 行。押すと返事が左に出て、文字と赤ペンは端末に打つ (画像・クイックボタンは 400)
# 例 3: 返事の記録の無い agent の pane (opencode、返事の前の agy) は『<名前> · <pane> · <状態>』の行。押すと『返事は保存されていません』と画面の字。送れない
# 本物の herdr には打たない: herdr は stub で、pane の一覧を $TMP/panes.json から返し、送った字 (send-text・send-keys) を $TMP/typed に足すだけ。state は一時領域。
# 実行: bash test/herdr-agy-rows.test.sh   (bun・python3・uv が要る)。RMV_DIR=<path> で rmv を差し替えられる (壊した写しに当てる negative control 用)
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
    python3 -c 'import json,os,sys; from pathlib import Path; root=Path(os.environ["TEST_TMP"]); panes=json.loads((root/"panes.json").read_text())["result"]["panes"]; p=next((p for p in panes if p["pane_id"]==sys.argv[1]),None); print(json.dumps({"result":{"pane":p}} if p else {"error":{"code":"pane_not_found"}})); sys.exit(0 if p else 1)' "$3" ;;
  'agent list')
    python3 -c 'import json,os; from pathlib import Path; panes=json.loads((Path(os.environ["TEST_TMP"])/"panes.json").read_text())["result"]["panes"]; print(json.dumps({"result":{"agents":[dict(pane_id=p["pane_id"],agent=p["agent"],agent_status=p["agent_status"],terminal_title=p.get("terminal_title",""),tab_id="w1:t1") for p in panes if p.get("agent")]}}))' ;;
  'agent read') printf '%s\n' "opencode の画面 $3" '```' '中の囲み' '```' '' '' ;;
  'pane send-text'|'pane send-keys')
    shift
    printf '%s\n' "$*" >> "$TEST_TMP/typed"
    if [ "$1" = send-text ] && [ "$2" = w1:p1 ] && [ -f "$TEST_TMP/next-lock" ]; then
      mv "$TEST_TMP/next-lock" "$TEST_TMP/lsof-1001"
    fi ;;
  'pane process-info')
    python3 -c 'import json,sys; pane=sys.argv[1]; print(json.dumps(dict(result=dict(process_info=dict(pane_id=pane,foreground_processes=[dict(pid=1000+int(pane[-1]), argv=["/opt/bin/agy"])])))))' "$4" ;;
  'pane read') exit 1 ;;
  'tab list') echo '{"result":{"tabs":[]}}' ;;
  *) printf '%s\n' "$*" >> "$TEST_TMP/unexpected"; exit 1 ;;
esac
STUB
cat > "$TMP/lsof" <<'STUB'
#!/bin/sh
cat "$TEST_TMP/lsof-$4"
STUB
chmod +x "$TMP/herdr" "$TMP/lsof"
mkdir -p "$TMP/state/history" "$TMP/state/paste"
echo '{"result":{"panes":[]}}' > "$TMP/panes.json"
TEST_TMP="$TMP" RMV_LSOF_BIN="$TMP/lsof" RMV_AGY_PRESENCE_DIR="$TMP/presence" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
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
G1 = "11111111-2222-4333-8444-555555555555"   # agy の会話 (pane w1:p1)
G3 = "33333333-2222-4333-8444-555555555555"   # agy の会話 (pane w1:p3、返事の前は状態だけの行)
G6 = "66666666-2222-4333-8444-555555555555"   # agy の会話 (pane w1:p6、今は Claude が居る)
C5 = "55555555-2222-4333-8444-555555555555"   # Claude の会話 (pane w1:p5)

def record(name, sid, text, ts, pane, kind="agy", **kw):
    meta = dict(dict(session_id=sid, cwd="/x/Lab", ts=ts, terminal=None, herdr_pane=pane, herdr_socket=None, herdr_label=None), **kw)
    if kind:
        meta["agent_kind"] = kind
    (history / f"{name}.json").write_text(json.dumps(meta))
    (history / f"{name}.md").write_text(text)

def pane(pid, term, agent, status="done", label=None):
    return dict(agent=agent, pane_id=pid, terminal_id=term, label=label, cwd="/x/Lab", agent_status=status)

def set_active(pane, *sids):
    pid = 1000 + int(pane["pane_id"][-1])
    path = tmp / f"lsof-{pid}"
    path.write_text(f"p{pid}\n" + "".join(f"f42\nn{tmp}/presence/{sid}.lock\n" for sid in sids))

def panes(*rows):
    path = tmp / "panes.json"
    pending = path.with_suffix(".tmp")
    pending.write_text(json.dumps({"result": {"panes": list(rows)}}))
    pending.replace(path)

def typed():
    t = tmp / "typed"
    return t.read_text().splitlines() if t.exists() else []

def rows():
    return {e["name"]: e for e in page.request.get(f"{base}/history").json()}

def post(path="/send", **body):
    return page.request.post(f"{base}{path}", headers={"Origin": base}, data=body)

AGY = "20261214T100000000000-" + G1 + "-a.md"
record(AGY[:-3], G1, "agy の返事です\n\n二つ目の段落", "2026-12-14T10:00:00+09:00", "w1:p1", step_index=3)
record("20261214T090000000000-" + C5 + "-c", C5, "Claude の返事", "2026-12-14T09:00:00+09:00", "w1:p5", kind=None)
record("20261214T080000000000-" + G6 + "-g", G6, "前の agy の返事", "2026-12-14T08:00:00+09:00", "w1:p6", step_index=1)
record("20261214T070000000000-old-claude", "77777777-2222-4333-8444-555555555555", "古い Claude の返事", "2026-12-14T07:00:00+09:00", "w1:p3", kind=None)
p1, p2, p3 = pane("w1:p1", "term_a", "agy"), pane("w1:p2", "term_b", "opencode", "idle"), pane("w1:p3", "term_c", "agy", "idle")
p5, p6 = pane("w1:p5", "term_e", "claude", "idle"), pane("w1:p6", "term_f", "claude", "idle")
panes(p1, p2, p3, p5, p6)
set_active(p1, G1)
OC, P3 = "agent-pane-w1-p2-term_b", "agent-pane-w1-p3-term_c"

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1440, "height": 900}, timezone_id="Asia/Tokyo")
    page.add_init_script("localStorage.setItem('rmx.chat.open', '1')")

    # /history の行と can
    r = rows()
    a = r[AGY]
    assert (a["agy"], a["peer"], a["delivery"], a["live"], a["pane"], a["can"]["send"], a["can"]["images"], a["can"]["keys"]) == (True, "Antigravity", "terminal", True, "w1:p1", True, False, False), a
    o = r[OC + ".md"]
    assert (o["paneOnly"], o["peer"], o["delivery"], o["can"]["send"], o["status"], o["repo"], o["label"]) == (True, "Opencode", None, False, "idle", "Lab", "w1:p2"), o
    # 2-3b: 返事の前の agy の pane は状態だけの行 (古い Claude の記録がある pane でも)。Claude の pane は状態だけの行にしない
    assert r[P3 + ".md"]["peer"] == "Antigravity", r[P3 + ".md"]
    assert not any(n.startswith("agent-pane-w1-p5-") or n.startswith("agent-pane-w1-p6-") or n.startswith("agent-pane-w1-p1-") for n in r), list(r)
    # 記録の相手と今 pane に居る agent の種類が違う行は終了扱い (Claude の pane で agy・agy の pane で Claude)
    assert r["20261214T080000000000-" + G6 + "-g.md"]["live"] is False
    assert r["20261214T090000000000-" + C5 + "-c.md"]["live"] is True
    panes(p1, p2, p3, pane("w1:p5", "term_e", "agy", "idle"), p6)
    assert rows()["20261214T090000000000-" + C5 + "-c.md"]["live"] is False
    # 30 分を過ぎた Claude の許可待ちは、pane の Claude が blocked なら残り、同じ pane の agy が blocked でも残さない (許可待ちの相手の種類だけ見る)
    perm = tmp / "state" / "perm" / "herdr__w1-p5.json"
    perm.parent.mkdir(exist_ok=True)
    perm.write_text(json.dumps(dict(id="p1", tool="Bash", detail="ls", ts=(datetime.now(timezone.utc) - timedelta(hours=1)).isoformat(timespec="seconds"), session_id=C5, cwd="/x/Lab", terminal=None, herdr_pane="w1:p5", herdr_socket=None)))
    panes(p1, p2, p3, pane("w1:p5", "term_e", "claude", "blocked"), p6)
    assert rows()["20261214T090000000000-" + C5 + "-c.md"]["perm"], "Claude が blocked なら許可待ちは残る"
    panes(p1, p2, p3, pane("w1:p5", "term_e", "agy", "blocked"), p6)
    assert not rows()["20261214T090000000000-" + C5 + "-c.md"]["perm"], "agy の blocked で Claude の許可待ちを残さない"
    perm.unlink(missing_ok=True)
    panes(p1, p2, p3, p5, p6)

    # 例 3 の本文: 『返事は保存されていません』と画面の字 (中の ``` より長い囲み)。terminal が違う・Claude の pane の名前は 409
    body = page.request.get(f"{base}/history/{OC}.md")
    assert body.status == 200 and body.text().startswith("返事は保存されていません\n\n````text\nopencode の画面 w1:p2\n```\n中の囲み\n```\n````"), body.text()
    assert page.request.get(f"{base}/history/agent-pane-w1-p2-term_zz.md").status == 409
    assert page.request.get(f"{base}/history/agent-pane-w1-p5-term_e.md").status == 409
    # 2-5: 状態だけの行へは送れない (記録が無いので 404)。何も打たない
    assert post(name=OC + ".md", text="x").status == 404

    # 2-3c: agy の行へ画像つき・クイックボタン (reset) は 400 で何も打たない。/switch も打たない。文字だけは打つ
    img = tmp / "state" / "paste" / "1-0123abcd.png"
    img.write_bytes(b"\x89PNG")
    assert post(name=AGY, text="画像つき", images=[str(img)]).status == 400
    assert post(name=AGY, text="2", reset=True).status == 400
    assert post("/switch", name=AGY, cmd="model", value="opus").status in (400, 409)
    assert typed() == [], typed()
    assert post(name=AGY, text="文字だけ").status == 200
    assert typed() == ["send-text w1:p1 文字だけ", "send-keys w1:p1 enter"], typed()

    page.goto(base)
    # 2-3: 送信先リストに『Antigravity · w1:p1 · 完了』と返事の頭の 1 行
    agy_row = page.locator(f'#cchips button[data-s="herdr__w1-p1"]')
    expect(agy_row).to_have_count(1)
    expect(agy_row).to_contain_text("Antigravity · w1:p1 · 完了")
    expect(agy_row).to_contain_text("agy の返事です")
    # 2-5: 『Opencode · w1:p2 · 待機中』の行
    oc_row = page.locator(f'#cchips button[data-s="{OC}"]')
    expect(oc_row).to_contain_text("Opencode · w1:p2 · 待機中")
    expect(page.locator(f'#cchips button[data-s="{P3}"]')).to_contain_text("Antigravity · w1:p3 · 待機中")
    page.screenshot(path=str(tmp / "chips.png"))

    # 2-3: 押すと返事が左に出て、段落の赤ペンは端末に打つ
    agy_row.click()
    reply = page.locator("#reply")
    expect(reply).to_contain_text("agy の返事です")
    expect(page.locator("#stamp")).to_contain_text("Antigravity: ")
    expect(page.locator("#cto")).to_contain_text("Antigravity · ")
    expect(reply.locator("footer.reply-session")).to_have_count(0)   # claude --resume は出さない
    reply.locator("[data-pin]").first.click()
    page.wait_for_function("document.activeElement?.matches('#tray textarea, #margin textarea') && document.activeElement.id !== 'free'")
    page.locator("#free").fill("赤ペンです")
    page.locator("#send").click()
    expect(page.locator("#sent")).not_to_be_empty()
    t = typed()
    assert t[-1] == "send-keys w1:p1 enter" and "赤ペンです" in "\n".join(t[2:]), t

    # 例 3: 押すと『返事は保存されていません』と画面の字。送れない
    oc_row.click()
    expect(reply).to_contain_text("返事は保存されていません")
    expect(reply).to_contain_text("opencode の画面 w1:p2")
    expect(page.locator("#cwhy")).to_have_text("返事が保存されていないので送れません")
    expect(page.locator("#csend")).to_be_disabled()
    expect(page.locator("#send")).to_be_disabled()
    expect(page.locator("#stamp")).to_contain_text("Opencode: ")
    page.screenshot(path=str(tmp / "pane-only.png"))

    # 2-3b: 同じ pane 番号でも名前つき socket の agy の記録では替わらない。既定の socket の記録ができたら返事の行 1 行に替わる
    record("20261214T110000000000-" + G3 + "-s", G3, "別の socket の返事", "2026-12-14T11:00:00+09:00", "w1:p3", herdr_socket=str(tmp / "sessions" / "lab" / "herdr.sock"), step_index=2)
    assert P3 + ".md" in rows()
    set_active(p3, G3)
    record("20261214T110100000000-" + G3 + "-d", G3, "p3 の返事", "2026-12-14T11:01:00+09:00", "w1:p3", step_index=4)
    r = rows()
    assert P3 + ".md" not in r and r["20261214T110100000000-" + G3 + "-d.md"]["live"] is True, list(r)
    expect(page.locator(f'#cchips button[data-s="{P3}"]')).to_have_count(0, timeout=8000)
    expect(page.locator('#cchips button[data-s="herdr__w1-p3"]')).to_contain_text("p3 の返事")

    # 同じ pane・端末・agent のまま次の会話が始まる。返事がまだ無くても古い送信は止まる
    set_active(p1, G6)
    before = typed()
    stale = post(name=AGY, text="前の会話宛て")
    assert (stale.status, typed()) == (409, before), (stale.status, stale.text(), typed())
    r = rows()
    assert r[AGY]["live"] is False and r[AGY]["can"]["send"] is False, r[AGY]
    assert r["agent-pane-w1-p1-term_a.md"]["paneOnly"] is True

    # 何の会話か取れない、または lock が 2 つある時も送れない
    for candidates in ((), (G1, G6)):
        set_active(p1, *candidates)
        assert post(name=AGY, text="会話を確認できない時").status == 409
        assert typed() == before
        assert rows()[AGY]["live"] is False

    # 本文を打った直後に会話が替わったら、新しい会話で Enter を打たない
    set_active(p1, G1)
    (tmp / "next-lock").write_text(f"p1001\nf42\nn{tmp}/presence/{G6}.lock\n")
    stale = post(name=AGY, text="入力中の切替")
    assert (stale.status, typed()) == (409, before + ["send-text w1:p1 入力中の切替"]), (stale.status, stale.text(), typed())

    # /sessions (外部ツールの送り先) に agy の会話は出さない
    assert not any(s["session"].startswith("herdr__w1-p1") or s["session"].startswith("herdr__w1-p3") for s in page.request.get(f"{base}/sessions").json())
    assert not (tmp / "unexpected").exists(), (tmp / "unexpected").read_text()
    browser.close()
print("PASS: herdr agy replies are one row sending text only; other agent panes are status rows with the screen text")
PY
