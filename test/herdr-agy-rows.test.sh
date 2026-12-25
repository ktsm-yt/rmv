#!/usr/bin/env bash
# herdr の pane の Antigravity (agy) とほかの agent を送信先リストに出す (item 544 の例 2・例 3)。
# 例 2: hooks/agy-stop.py の記録 (agent_kind agy・herdr_pane) は『Antigravity · <pane> · <状態>』と返事の頭の 1 行。押すと返事が左に出て、文字と赤ペンは端末に打つ (画像・クイックボタンは 400)
# 例 3: 返事の記録の無い agent の pane (opencode、返事の前の agy) は『<名前> · <pane> · <状態>』の行。押すと『返事は保存されていません』と画面の字。送れない
# 例 6・13: 偽の herdr と lsof で送信と照合を試す。打鍵・入力欄・届いた文を一時領域で別々に見る。
# 実行: bash test/herdr-agy-rows.test.sh   (bun・python3・uv が要る)。RMV_DIR=<path> で rmv を差し替えられる (壊した写しに当てる negative control 用)
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
cat > "$TMP/herdr" <<'STUB'
#!/bin/sh
case "$1 $2" in
  'pane list') cat "$TEST_TMP/panes.json" ;;
  'pane get')
    python3 -c 'import json,os,sys; from pathlib import Path; root=Path(os.environ["TEST_TMP"]); panes=json.loads((root/"panes.json").read_text())["result"]["panes"]; p=next((p for p in panes if p["pane_id"]==sys.argv[1]),None); print(json.dumps({"result":{"pane":p}} if p else {"error":{"code":"pane_not_found"}})); sys.exit(0 if p else 1)' "$3" ;;
  'agent list')
    python3 -c 'import json,os; from pathlib import Path; panes=json.loads((Path(os.environ["TEST_TMP"])/"panes.json").read_text())["result"]["panes"]; print(json.dumps({"result":{"agents":[dict(pane_id=p["pane_id"],agent=p["agent"],agent_status=p["agent_status"],terminal_title=p.get("terminal_title",""),tab_id="w1:t1") for p in panes if p.get("agent")]}}))' ;;
  'agent read')
    if [ -f "$TEST_TMP/screen" ]; then cat "$TEST_TMP/screen"
    else printf '%s\n' "opencode の画面 $3" '```' '中の囲み' '```' '' ''; fi ;;
  'pane send-text'|'pane send-keys')
    shift
    printf '%s\n' "$*" >> "$TEST_TMP/typed"
    python3 - "$@" <<'PY'
import json, os, sys, time
from pathlib import Path
root = Path(os.environ["TEST_TMP"])
cmd, pane, text = sys.argv[1:]
box = root / ("box-" + pane)
def read(path):
    return path.read_text() if path.exists() else ""
mode = read(root / "scene")
if mode == "pause-text" and cmd == "send-text":
    (root / "paused").touch()
    for _ in range(1000):
        if not (root / "paused").exists(): break
        time.sleep(.01)
    else: sys.exit(1)
if cmd == "send-text":
    if mode == "before": box.write_text("人の追記" + read(box))
    box.write_text(read(box) + text)
    if mode == "after": box.write_text(read(box) + "人の追記")
    if mode == "change": (root / "next-lock").replace(root / "lsof-1001")
    if mode == "cut": (root / "cut").touch()
    if mode == "pause-check": (root / "pause-check").touch()
    if mode in ("fail", "twice"): (root / "mode").write_text(mode)
    if mode.startswith("slow-") or mode == "late-check": (root / "typed-at").write_text(str(time.monotonic()))
else:
    assert text == "enter", ("T7 Enter 以外", text)
    if (root / "talked").exists() and mode == "slow-grow":
        elapsed = time.monotonic() - float(read(root / "typed-at"))
        assert elapsed >= len(read(box)) / 10, ("T15 全文が入る前に Enter", elapsed)
    skip = root / "skip"
    n = int(read(skip) or 0)
    if n:
        skip.write_text(str(n - 1))
        if mode == "add": box.write_text(read(box) + "人の追記")
        if mode == "stop": (root / "mode").write_text("fail")
    else:
        sid = (root / "lsof-1001").read_text().splitlines()[-1].split("/")[-1].split(".")[0]
        with (root / "delivered").open("a") as f:
            print(json.dumps([sid, read(box)]), file=f)
        box.write_text("次の書きかけ" if mode == "next" else "")
if mode == "error-" + cmd:
    sys.exit(read(box))
PY
    ;;
  'pane process-info')
    if [ -f "$TEST_TMP/typed-at" ] && [ "$(cat "$TEST_TMP/scene")" = late-check ]; then
      python3 -c 'import sys,time; time.sleep(max(0, float(sys.argv[1]) + 30.3 - time.monotonic()))' "$(cat "$TEST_TMP/typed-at")"
    fi
    if [ -f "$TEST_TMP/pause-check" ]; then
      mv "$TEST_TMP/pause-check" "$TEST_TMP/paused"
      for i in $(seq 1 1000); do [ -f "$TEST_TMP/paused" ] || break; sleep .01; done
    fi
    python3 -c 'import json,sys; pane=sys.argv[1]; print(json.dumps(dict(result=dict(process_info=dict(pane_id=pane,foreground_processes=[dict(pid=1000+int(pane[-1]),argv=["/opt/bin/agy"])])))))' "$4" ;;
  'pane read')
    [ ! -f "$TEST_TMP/blind" ] || exit 1
    python3 - "$3" <<'PY'
import os, sys, time, unicodedata
from pathlib import Path
root = Path(os.environ["TEST_TMP"])
box = root / ("box-" + sys.argv[1])
text = box.read_text() if box.exists() else ""
mode = (root / "scene").read_text() if (root / "scene").exists() else ""
if text and mode.startswith("slow-"):
    elapsed = time.monotonic() - float((root / "typed-at").read_text())
    count = int(elapsed * 10)
    if mode == "slow-stop": count = min(count, 18)
    if mode == "slow-mix" and count > 18 and "人の追記" not in text:
        text = text[:18] + "人の追記" + text[18:]
        box.write_text(text)
    if mode == "slow-change" and count > 18 and (root / "next-lock").exists():
        (root / "next-lock").replace(root / "lsof-1001")
    text = text[:count]

WIDTH = 206
def grey(s):
    return "\x1b[0m\x1b[38;5;8m" + s + "\x1b[0m"
rule = grey("─" * WIDTH)
lines = []
for line in text.split("\n"):
    start = width = 0
    for i, ch in enumerate(line):
        size = 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1
        if width + size > WIDTH - 3:
            lines.append(line[start:i])
            start, width = i, 0
        width += size
    lines.append(line[start:])
if len(lines) > 34 or (root / "cut").exists():
    hidden = max(1, len(lines) - 33)
    lines = [grey(f"↑ {hidden} more lines"), *lines[hidden:]]
elif not text and mode in ("hint", "boot-hint") and not (root / "talked").exists():
    lines = [grey("Auto mode: edits & safe commands auto-approved (shift+tab to cycle)")]
prompt = "\x1b[0m\x1b[38;5;12m>\x1b[0m "
if (root / "talked").exists():
    prompt = "\x1b[0m\x1b[38;5;12m> \x1b[0m" if text else "\x1b[0m\x1b[38;5;12m>\x1b[0m"
elif not text and mode == "boot-empty":
    prompt = "\x1b[0m\x1b[38;5;12m>\x1b[0m"
elif not text and mode == "boot-hint":
    prompt = "\x1b[0m\x1b[38;5;12m> "
lines[0] = prompt + lines[0]
print("\r\n".join([rule, lines[0], *("  " + s for s in lines[1:]), rule, "  status", ""]))
PY
    ;;
  'tab list') echo '{"result":{"tabs":[]}}' ;;
  *) printf '%s\n' "$*" >> "$TEST_TMP/unexpected"; exit 1 ;;
esac
STUB
cat > "$TMP/lsof" <<'STUB'
#!/bin/sh
cd "$TEST_TMP" || exit 1
echo "$4" >> calls
case "$(cat mode 2>/dev/null)" in
  fail) exit 1 ;;
  twice) echo once > mode; exit 1 ;;
  once) echo ok > mode; exit 1 ;;
  hang) exec sleep 6 ;;
  hold) sleep 6 & ;;
esac
cat "lsof-$4"
STUB
chmod +x "$TMP/herdr" "$TMP/lsof"
mkdir -p "$TMP/state/history" "$TMP/state/paste" "$TMP/presence"
echo '{"result":{"panes":[]}}' > "$TMP/panes.json"
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$TMP"' EXIT

uv run --with playwright python - "$RMV_DIR" "$TMP" <<'PY'
import atexit, json, os, socket, subprocess, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

root, tmp = Path(sys.argv[1]), Path(sys.argv[2]).resolve()
server = None

def stop():
    if server and server.poll() is None:
        server.terminate()
        server.wait(timeout=10)

atexit.register(stop)

def start(ttl=0, presence=tmp / "presence", enter_wait=1200):
    global server, base
    stop()
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    env = dict(os.environ, HOME=str(tmp), TEST_TMP=str(tmp), RMV_PORT=str(port), RMV_LIVE_TTL_MS=str(ttl),
               RMV_ENTER_WAIT_MS=str(enter_wait), RMV_STATE_DIR=str(tmp / "state"), RMV_AGY_PRESENCE_DIR=str(presence),
               RMV_LSOF_BIN=str(tmp / "lsof"), RMV_HERDR_BIN=str(tmp / "herdr"), RMV_TTS_PROVIDER="off",
               RMV_PROJECTS_DIR=str(tmp / "projects"), RMV_SESSIONS_DIR=str(tmp / "sessions"),
               RMV_CC_SETTINGS=str(tmp / "claude-settings.json"), RMV_ORCA_BOTS_DIR=str(tmp / "bots"),
               CODEX_HOME=str(tmp / "codex"), RMV_GHOSTEX_STATUS_DIR=str(tmp / "ghostex"))
    for name in ("ORCA", "REX", "CODEX", "PS", "OSASCRIPT", "PBPASTE", "PBCOPY", "OPEN"):
        env[f"RMV_{name}_BIN"] = "/usr/bin/false"
    with (tmp / "server.log").open("ab") as log:
        server = subprocess.Popen(["bun", root / "server.ts"], env=env, stdout=log, stderr=log)
    print("server", server.pid, base, "ttl", ttl, flush=True)
    for _ in range(200):
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=1): return
        except OSError:
            if server.poll() is not None: break
            time.sleep(.05)
    raise RuntimeError("server が起動しない")

start()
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

    # 例 4: 同じ字が 2 か所。前に字が増えても選んだ後ろの方を保つ。
    def screen(status, text):
        (tmp / "screen").write_text(text)
        panes(p1, dict(p2, agent_status=status), p3, p5, p6)
        expect(reply).to_contain_text(text, timeout=8000)

    def select_last(word):
        reply.locator("pre").evaluate("""(pre, word) => {
            const node = (pre.querySelector("code") || pre).firstChild;
            const i = node.data.lastIndexOf(word);
            getSelection().setBaseAndExtent(node, i, node, i + word.length);
        }""", word)
        assert page.evaluate("String(getSelection())") == word

    screen("working", "先頭の見本 と 後ろの見本")
    select_last("見本")
    screen("idle", "追記 先頭の見本 と 後ろの見本")
    selected = page.evaluate("""() => {
        const s = getSelection();
        return [String(s), s.anchorNode.textContent.slice(0, s.anchorOffset).slice(-3)];
    }""")
    assert selected == ["見本", "後ろの"], selected
    screen("working", "選んだ字は消えた")
    assert page.evaluate("String(getSelection())") == ""
    # 同じ本文の別の行には引き継がない。マウスで選択を解除せずに移る。
    select_last("消えた")
    page.locator(f'#cchips button[data-s="{P3}"]').press("Enter")
    expect(page.locator("#stamp")).to_contain_text("Antigravity: ")
    expect(reply).to_contain_text("選んだ字は消えた")
    assert page.evaluate("String(getSelection())") == ""
    # Codex の状態だけの行も同じ。保存済みの返事は描き直しで選択を戻さない。
    def select_word(word):
        reply.evaluate("""(el, word) => {
            const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
            for (let n; n = w.nextNode();) { const i = n.data.indexOf(word); if (i >= 0) return getSelection().setBaseAndExtent(n, i, n, i + word.length); }
        }""", word)
        assert page.evaluate("String(getSelection())") == word
    panes(p1, p2, p3, p5, p6, cx := dict(p2, pane_id="w1:p9", agent="codex", terminal_id="term_9", agent_status="working"))
    page.locator('#cchips button[data-s="codex-pane-w1-p9-term_9"]').click()
    expect(reply).to_have_text("Codex · 作業中")
    select_word("Codex")
    panes(p1, p2, p3, p5, p6, dict(cx, agent_status="idle"))
    expect(reply).to_have_text("Codex · 待機中", timeout=8000)
    assert page.evaluate("String(getSelection())") == "Codex"
    agy_row.click()
    expect(reply).to_contain_text("agy の返事です")
    select_word("返事")
    page.evaluate("show('agy の返事です', cur)")
    assert page.evaluate("String(getSelection())") == ""
    panes(p1, p2, p3, p5, p6)
    print("PASS: pane selection moved with the text, cleared on removal and row change", flush=True)

    # 2-3b: 同じ pane 番号でも名前つき socket の agy の記録では替わらない。既定の socket の記録ができたら返事の行 1 行に替わる
    named = "20261214T110000000000-" + G3 + "-s"
    record(named, G3, "別の socket の返事", "2026-12-14T11:00:00+09:00", "w1:p3", herdr_socket=str(tmp / "sessions" / "lab" / "herdr.sock"), step_index=2)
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

    # /sessions (外部ツールの送り先) に agy の会話は出さない
    assert not any(s["session"].startswith("herdr__w1-p1") or s["session"].startswith("herdr__w1-p3") for s in page.request.get(f"{base}/sessions").json())

    # 背景の送信先リストの読み直しを止め、照合の回数と失敗の順を決める。
    page.goto("about:blank")
    # ここからは既定の socket の 1 pane だけ。別の socket にも同じ pane が出ると照合が 2 回になる。
    for suffix in (".md", ".json"):
        (history / (named + suffix)).unlink()
    panes(p1)
    set_active(p1, G1)
    G2 = "22222222-2222-4333-8444-555555555555"
    B = "20261214T095900000000-" + G2 + "-b.md"
    record(B[:-3], G2, "交代先の返事", "2026-12-14T09:59:00+09:00", "w1:p1", step_index=2)
    box, scene, mode = tmp / "box-w1:p1", tmp / "scene", tmp / "mode"
    delivered, calls = tmp / "delivered", tmp / "calls"
    blind, cut = tmp / "blind", tmp / "cut"
    msg = "送る本文"
    left = []

    def setup(action="", draft="", skip=0):
        box.write_text(draft)
        delivered.write_text("")
        scene.write_text(action)
        mode.write_text("ok")
        (tmp / "skip").write_text(str(skip))
        blind.unlink(missing_ok=True)
        cut.unlink(missing_ok=True)

    def keys():
        return "".join("T" if line.startswith("send-text ") else "E" if line.startswith("send-keys ") else "" for line in typed())

    def sent():
        return [json.loads(line) for line in delivered.read_text().splitlines()]

    def refuse(label, text=msg, reason="文が残っているので", name=AGY):
        before = (typed(), box.read_text(), sent())
        r = post(name=name, text=text)
        assert r.status == 409 and reason in r.text(), (label, r.status, r.text())
        assert (typed(), box.read_text(), sent()) == before, (label, typed(), box.read_text(), sent())

    def leave(label, action="fail", text=msg, reason="会話を確認できません", kind="unread", presses="T", draft=None, skip=0):
        setup(action, skip=skip)
        before = keys()
        r = post(name=AGY, text=text)
        assert r.status == (502 if kind in ("type", "enter") else 409) and reason in r.text(), (label, r.status, r.text())
        assert r.headers.get("x-rmv-unconfirmed") == ("1" if reason == "届いたか分かりません" else None), (label, r.headers)  # 画面で『未確認』にする断り
        assert text not in r.text() and "人の追記" not in r.text(), (label, r.text())
        if presses == "T" and kind != "type":
            assert "Enter は押していません" in r.text() and "入力欄に残っています" in r.text(), (label, r.text())
        assert (keys(), box.read_text(), sent()) == (before + presses, draft if draft is not None else text, []), (label, keys(), box.read_text(), sent())
        left.append(kind)
        mode.write_text("ok")
        scene.write_text("")

    def send_once(label, text=msg, presses="TE", draft=""):
        before = keys()
        r = post(name=AGY, text=text)
        assert r.status == 200, (label, r.status, r.text())
        assert (keys(), sent(), box.read_text()) == (before + presses, [[G1, text]], draft), (label, keys(), sent(), box.read_text())

    leave("T1 本文の後で照合できない")
    send_once("T1 同じ文", presses="E")
    print("T1 ok")

    (tmp / "next-lock").write_text(f"p1001\nf42\nn{tmp}/presence/{G2}.lock\n")
    leave("T2 本文の直後に交代", "change", reason="別の会話", kind="changed")
    refuse("T2 B から同じ文", name=B)
    refuse("T2 B から違う文", "別の本文", name=B)
    refuse("T2 A から同じ文", reason="別の会話")
    set_active(p1, G1)
    send_once("T2 A に戻る", presses="E")
    print("T2 ok")

    # 3 回目の照合へ届くまでに 0.37〜0.40 秒 (Mac Studio で 20 回)、Mac の CI では推定 0.5〜0.9 秒 (15 job の T14f の遅れの比から) かかる。
    # 負荷で 0.7 秒ほど止まる回もあり (Studio で偽の herdr に 1 回 0.14 秒の遅れを足して 6 本同時、75 回の最大)、1200 では足りない。ここだけ合計 1.6 秒の約 6 倍の 10 秒にする (通る時は待ち切らない)。
    start(enter_wait=10000)
    setup("twice")
    count = len(calls.read_text().splitlines())
    t0 = time.monotonic()
    send_once("T3 照合が 2 回だけ失敗")
    elapsed = time.monotonic() - t0
    assert len(calls.read_text().splitlines()) - count == 5, ("T3 照合し直す", calls.read_text())
    print("T3 ok", round(elapsed, 2))
    box.write_text(msg)
    refuse("T3 届いた後に人が同じ文")
    start()

    unread = "入力欄を読めないので"
    for draft in (msg, "人の書きかけ"):
        setup(draft=draft)
        refuse("T4 初回 " + draft)
    blind.touch()
    refuse("T4 初回 読めない", reason=unread)
    for draft in ("上の書きかけ\n" + msg, "上の書きかけ\n\n"):
        setup(draft=draft)
        cut.touch()
        refuse("T4 初回 上が切れた欄 " + repr(draft), reason=unread)
    multi = "送る 本\n文"
    leave("T4 複数行が残る", text=multi)
    refuse("T4 文を変更", "別の本文")
    refuse("T4 空白だけ違う", "送る本\n文")
    refuse("T4 改行だけ違う", "送る 本文")
    blind.touch()
    refuse("T4 残った後に読めない", multi, unread)
    blind.unlink()
    cut.touch()
    refuse("T4 残った後に上が切れる", multi, unread)
    cut.unlink()
    send_once("T4 全部見えた", multi, "E")
    box.write_text(multi)
    refuse("T4 届いた後に人が同じ文", multi)
    leave("T4 打ち足しの前")
    box.write_text(msg + "人の追記")
    refuse("T4 人が打ち足した")
    box.write_text("")
    send_once("T4 端末で消した後", "別の本文")
    print("T4 ok")

    leave("T5 起こし直す前")
    start()
    refuse("T5 起こし直して同じ文")
    blind.touch()
    refuse("T5 起こし直して読めない", reason=unread)
    setup()
    send_once("T5 端末で消した後")
    print("T5 ok")

    def first():
        req = urllib.request.Request(base + "/send", json.dumps(dict(name=AGY, text=msg)).encode(),
                                     {"Content-Type": "application/json", "Origin": base})
        try:
            with urllib.request.urlopen(req, timeout=20) as r: return r.status
        except urllib.error.HTTPError as e:
            raise AssertionError("T6 1 通目", e.code, e.read().decode()) from e

    for action in ("pause-check", "pause-text"):
        setup(action)
        before = keys()
        paused = tmp / "paused"
        with ThreadPoolExecutor(1) as pool:
            one = pool.submit(first)
            try:
                end = time.monotonic() + 10
                while not paused.exists() and not one.done() and time.monotonic() < end: time.sleep(.01)
                assert paused.exists(), ("T6 1 通目の途中", action)
                refuse("T6 2 通目 " + action, "別の本文", "送信中です")
            finally:
                paused.unlink(missing_ok=True)
            assert one.result() == 200 and keys() == before + "TE" and sent() == [[G1, msg]], ("T6 1 通目", action, keys(), sent())
        setup()
        send_once("T6 次の送信")
    print("T6 ok")

    unsure = "届いたか分かりません"
    setup(skip=1)
    send_once("T7 Enter が 1 回効かない", presses="TEE")
    leave("T7 Enter が 2 回効かない", "", reason=unsure, kind="after", presses="TEE", skip=2)
    send_once("T7 2 回効かなかった後", presses="E")
    leave("T7 2 回目の前に照合できない", "stop", reason=unsure, presses="TE", skip=1)
    send_once("T7 照合できなかった後", presses="E")
    for cmd, kind, presses in (("send-text", "type", "T"), ("send-keys", "enter", "TE")):
        leave("T7 herdr の失敗 " + cmd, "error-" + cmd, reason=unsure, kind=kind, presses=presses, skip=1)
    print("T7 ok")

    for action, draft in (("before", "人の追記" + msg), ("after", msg + "人の追記")):
        leave("T7b Enter の前 " + action, action, reason="確かめられません", kind="box", draft=draft)
    leave("T7b 効かなかった後", "add", reason=unsure, kind="after", presses="TE", draft=msg + "人の追記", skip=1)
    leave("T7b 上が切れる", "cut", "長い本文\n" * 20 + "末尾", "確かめられません", "box")
    print("T7b ok")
    setup("next")
    send_once("T7c 次の書きかけ", draft="次の書きかけ")
    print("T7c ok")

    # T9 画面の待ちで落ちても、どちらの操作か分かるようにする。
    for panel in (True, False):
        label = "T9 パネル入力欄" if panel else "T9 まとめ送信枠"
        try:
            setup("cut")
            page.goto(base)
            agy_row.click()
            expect(reply).to_contain_text("agy の返事です")
            field = page.locator("#ctext" if panel else "#free")
            button = page.locator("#csend" if panel else "#send")
            reason = page.locator("#cmsg" if panel else "#akmsg")
            if not panel:
                reply.locator("[data-pin]").first.click()
                note = page.locator("#margin .pin textarea:visible, #tray .pin textarea:visible")
                note.fill("行の指摘")
            field.fill("画面の下書き")
            before = keys()
            button.click()
            expect(reason).to_contain_text("Enter は押していません", timeout=15000)
            expect(reason).to_be_visible()
            expect(field).to_have_value("画面の下書き")
            if not panel: expect(note).to_have_value("行の指摘")
            text = box.read_text()
            assert "画面の下書き" in text and (panel or "行の指摘" in text), (label, text)
            assert keys() == before + "T" and not sent(), (label, keys(), sent())
            left.append("box")
            cut.unlink()
            button.click()
            expect(field).to_have_value("", timeout=15000)
            assert keys() == before + "TE" and sent() == [[G1, text]] and not box.read_text(), (label, keys(), sent())
            print(label, "ok")
        except Exception as e:
            raise AssertionError(label) from e
    page.goto("about:blank")

    setup()
    link = tmp / "link"
    link.symlink_to(tmp / "presence", target_is_directory=True)
    start(presence=link)
    send_once("T10 リンク越し")
    print("T10 ok")
    for action in ("hang", "hold"):
        setup()
        mode.write_text(action)
        calls.write_text("")
        t0 = time.monotonic()
        r = page.request.get(base + "/history", timeout=10000)
        elapsed = time.monotonic() - t0
        assert r.status == 200 and elapsed < 3, ("T11 /history", action, r.status, elapsed)
        assert calls.read_text().splitlines() == ["1001"], ("T11 一覧の照合", action, calls.read_text())
        refuse("T11 送信 " + action, reason="会話を確認できません")
        assert calls.read_text().splitlines() == ["1001", "1001"], ("T11 送信の照合", action, calls.read_text())
        print("T11", action, "ok", round(elapsed, 2))

    setup()
    start(ttl=2000)
    calls.write_text("")
    t0 = time.monotonic()
    for _ in range(5):
        assert rows()[AGY]["live"], ("T12 送信先リスト", calls.read_text())
    assert time.monotonic() - t0 < 2 and calls.read_text().splitlines() == ["1001"], ("T12 一覧 5 回", calls.read_text())
    set_active(p1, G2)
    refuse("T12 交代後の送信", reason="別の会話")
    assert calls.read_text().splitlines() == ["1001", "1001"], ("T12 送信の照合", calls.read_text())
    print("T12 ok")
    set_active(p1, G1)

    hint = "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"
    cases = {
        "罫線だけの行": "区切りの前\n───\n区切りの後",
        "見出し": "見出しの前\n─── 見出し ───\n見出しの後",
        "幅いっぱい": "幅の確認\n" + "─" * 206 + "\n折り返した後",
        "先頭の罫線": "───\n先頭の次",
        "行メモと本文": "【赤ペン】\n1「引用した段落」→ ここを直して\n\n続きの本文\n\n最後の段落",
        "絵文字": "果物の例🍎と🍊",
        "30 行": "\n".join(f"収まる行{i}" for i in range(30)),
        "案内": "案内がある時の本文",
    }
    for label, text in cases.items():
        setup("hint" if label == "案内" else "")
        send_once("T13 " + label, text)
    for action in ("boot-empty", "boot-hint"):
        setup(action)
        send_once("T13 " + action)
    setup("boot-hint", draft=hint)
    refuse("T13 起動直後の案内と同じ書きかけ", msg)
    setup("hint", draft=hint)
    refuse("T13 案内と同じ書きかけ", msg)
    long_text = "\n".join(f"収まらない行{i}" for i in range(80))
    mismatch = "確かめられません"
    leave("T13 80 行", "", long_text, mismatch, "box")
    print("T13 ok")

    # T14 1 秒に 10 字ずつ見せる。時刻は送信の受付時でなく、偽の herdr が本文を打った時から測る。
    typed_at = tmp / "typed-at"
    def elapsed_since_type():
        return time.monotonic() - float(typed_at.read_text())

    slow = "少しずつ入る文" + "あいうえお" * 6
    setup("slow-grow")
    send_once("T14a 増え続けてそろう", slow)
    elapsed = elapsed_since_type()
    assert len(slow) / 10 <= elapsed < len(slow) / 10 + 5, ("T14a 全文が入るまで", elapsed)
    print("T14a ok", round(elapsed, 2))

    leave("T14b 18 字で止まる", "slow-stop", slow, mismatch, "box")
    elapsed = elapsed_since_type()
    assert 2.8 <= elapsed < 10, ("T14b 停止後の待ち", elapsed)
    print("T14b ok", round(elapsed, 2))

    limit_text = "上限まで増える文" + "かきくけこ" * 70
    other = "待っている間の別の文"
    setup("slow-limit")
    typed_at.unlink()
    before = keys()
    def send_long(text, label):
        req = urllib.request.Request(base + "/send", json.dumps(dict(name=AGY, text=text)).encode(),
                                     {"Content-Type": "application/json", "Origin": base})
        try:
            with urllib.request.urlopen(req, timeout=40) as r:
                raise AssertionError(label + " 上限で止まらない", r.status, keys()[len(before):])
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode(), elapsed_since_type()

    with ThreadPoolExecutor(1) as pool:
        one = pool.submit(send_long, limit_text, "T14c")
        end = time.monotonic() + 10
        while not one.done() and time.monotonic() < end and (not typed_at.exists() or elapsed_since_type() < 2):
            time.sleep(.05)
        assert typed_at.exists() and not one.done(), "T14c 待ちに入らない"
        t0 = time.monotonic()
        assert rows()[AGY]["live"] and time.monotonic() - t0 < 3, "T14c /history"
        t0 = time.monotonic()
        refuse("T14c 別の文", other, "送信中です")
        assert time.monotonic() - t0 < 3 and not one.done(), "T14c 別の文への応答が遅い"
        status, reason, elapsed = one.result()
    assert status == 409 and mismatch in reason and "Enter は押していません" in reason, ("T14c 拒否", status, reason)
    assert 30 <= elapsed < 35, ("T14c 30 秒の上限", elapsed)
    assert (keys(), box.read_text(), sent()) == (before + "T", limit_text, []), ("T14c 打鍵", keys(), sent())
    left.append("box")
    print("T14c ok", round(elapsed, 2))

    leave("T14d 人の字が混ざる", "slow-mix", slow, mismatch, "box", draft=slow[:18] + "人の追記" + slow[18:])
    elapsed = elapsed_since_type()
    assert 2.7 <= elapsed < 10, ("T14d 混ざった後の待ち", elapsed)
    print("T14d ok", round(elapsed, 2))

    (tmp / "next-lock").write_text(f"p1001\nf42\nn{tmp}/presence/{G2}.lock\n")
    leave("T14e 途中で会話が交代", "slow-change", slow, "別の会話", "changed")
    print("T14e ok")

    set_active(p1, G1)
    typed_at.unlink()
    setup("late-check")
    late_text = "最後の会話照合で期限を過ぎる文"
    before = keys()
    count = len(calls.read_text().splitlines())
    status, reason, elapsed = send_long(late_text, "T14f")
    assert status == 409 and "Antigravity の入力欄が送る文と同じか確かめられません。Enter は押していません" in reason, ("T14f 拒否", status, reason)
    assert 30 <= elapsed < 35, ("T14f 30 秒の上限", elapsed)
    assert (keys(), box.read_text(), sent()) == (before + "T", late_text, []), ("T14f 打鍵", keys(), sent())
    # 送信受付の 1 回に加え、本文の前と Enter の前に 1 回ずつ照合する。
    checks = calls.read_text().splitlines()[count:]
    assert checks == ["1001"] * (1 + 2), ("T14f 会話照合", checks)
    left.append("box")
    scene.write_text("")
    send_once("T14f 同じ文", late_text, presses="E")
    print("T14f ok", round(elapsed, 2))

    talked = tmp / "talked"
    talked.touch()
    for label, text in cases.items():
        setup()
        send_once("T15 " + label, text)
    talked_draft = "会話の後の書きかけ"
    for draft in (hint, talked_draft):
        setup(draft=draft)
        refuse("T15 " + draft)
    leave("T15 80 行", "", long_text, mismatch, "box")
    setup("slow-grow")
    send_once("T15 増え続けてそろう", slow)
    elapsed = elapsed_since_type()
    assert len(slow) / 10 <= elapsed < len(slow) / 10 + 5, ("T15 全文が入るまで", elapsed)
    talked.unlink()
    print("T15 ok", round(elapsed, 2))
    stop()

    records = [json.loads(line) for line in (tmp / "state/send.jsonl").read_text().splitlines()]
    remains = [r for r in records if "leftInBox" in r]
    assert [r["leftInBox"] for r in remains] == left, ("T8 残った回数と理由", left, remains)
    assert all(set(r) == {"ts", "name", "pane", "handle", "leftInBox"} for r in remains), ("T8 記録の項目", remains)
    secrets = [msg, "別の本文", "送る 本", "送る本", "長い本文", "人の追記", "次の書きかけ", "人の書きかけ",
               "上の書きかけ", "画面の下書き", "行の指摘", "文字だけ", "赤ペンです",
               *cases.values(), hint, talked_draft, long_text, slow, limit_text, other, late_text, "少しずつ入る文", "上限まで増える文"]
    secrets.extend(line for text in [*cases.values(), long_text] for line in text.splitlines() if line)
    files = [f for f in (tmp / "state").rglob("*") if f.is_file() and not (f.parent == history and f.suffix == ".md")]
    print("T8 state", len(files), "files + server.log, leftInBox", len(remains))
    assert files, ("T8 探したファイル数", len(files))
    for f in [*files, tmp / "server.log"]:
        data = f.read_bytes()
        assert not any(s.encode() in data for s in secrets), ("T8 本文か書きかけが残った", f)
    print("T8 ok")
    assert not (tmp / "unexpected").exists(), (tmp / "unexpected").read_text()
    browser.close()
print("PASS: herdr agy replies are one row sending text only; other agent panes are status rows with the screen text")
PY
