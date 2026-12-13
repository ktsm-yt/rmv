#!/usr/bin/env bash
# R-016 回答ボタンを画面から押す。rex・ps・orca・herdr は偽物、state は一時領域、画面は test/rex-ask-screens の写し。
# ⅰ 質問の行に問いと回答ボタン 3 つ (許可ボタンなし) / ⅱ 質問の行を送り先にして y → /approve を呼ばない / ⅲ 画面が別の質問 → 行の下に例 4 の文、ボタンは戻る
# ⅳ 押す → 『送信中…』→『送信済み』で `2` だけ / ⅴ 選択肢を出せない質問 → 例 3 の文でボタンなし / ⅵ 計画の承認 → ボタン 2 つで問いの字が残る
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$A" <<'PY'
import json
import os
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.request import urlopen

root = Path(sys.argv[1])
server = os.environ.get("RMV_SERVER", str(root / "server.ts"))
hooks = Path(os.environ.get("RMV_HOOKS", str(root / "hooks")))
screens = root / "test" / "rex-ask-screens"
UUID_A, UUID_B = "01a2aaaa-0000-7000-8000-00000000000a", "01a2bbbb-0000-7000-8000-00000000000b"
REX_SOCK = "unix:///tmp/rex-test/server.sock"
SID_A, SID_B = "aaaaaaaa-1111-4111-8111-111111111111", "bbbbbbbb-2222-4222-8222-222222222222"

with tempfile.TemporaryDirectory(prefix="rmv-rex-ask-ui-") as tmp:
    tmp = Path(tmp)
    state, sessions, blocks = tmp / "state", tmp / "sessions", tmp / "blocks"
    for d in (state / "history", state / "prompt", state / "perm", sessions, blocks, tmp / "psp", tmp / "screens"):
        d.mkdir(parents=True)
    # 偽 rex: block の process は blocks/<block>.json、capture は screens/<block>、send は rex.log に残す
    (tmp / "rex").write_text(f"#!{sys.executable}\n" + r'''
import json, sys
from pathlib import Path
d = Path(__file__).parent
argv = sys.argv[1:]
stdin = sys.stdin.read() if "send" in argv and "send-key" not in argv else None
with open(d / "rex.log", "a") as f:
    f.write(json.dumps({"args": argv, "stdin": stdin}, ensure_ascii=False) + "\n")
block = argv[argv.index("-b") + 1] if "-b" in argv else ""
fb, fs = d / "blocks" / (block + ".json"), d / "screens" / block
if not fb.exists(): sys.exit(3)
if "process" in argv: print(fb.read_text())
elif "capture" in argv: print(fs.read_text() if fs.exists() else "")
''')
    (tmp / "ps").write_text(f"#!{sys.executable}\n" + r'''
import sys
from pathlib import Path
f = Path(__file__).parent / "psp" / sys.argv[-1]
if sys.argv[1:2] == ["-axo"] or not f.exists(): sys.exit(1)
print(f.read_text())
''')
    for n in ("orca", "herdr"):
        (tmp / n).write_text("#!/bin/sh\nexit 1\n")
    for n in ("rex", "ps", "orca", "herdr"):
        (tmp / n).chmod(0o755)
    base = {k: v for k, v in os.environ.items() if not k.startswith(("ORCA_", "HERDR_", "REX_", "RMV_", "RMX_", "CLAUDE_"))}
    base.update({"HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_SESSIONS_DIR": str(sessions), "RMV_ORCA_BOTS_DIR": str(tmp / "bots"),
                 "RMV_HERDR_BIN": str(tmp / "herdr"), "RMV_ORCA_BIN": str(tmp / "orca"), "RMV_PS_BIN": str(tmp / "ps"), "RMV_REX_BIN": str(tmp / "rex"), "RMV_OSASCRIPT_BIN": "/usr/bin/true"})

    def hook(name, data, uuid, sid, repo):
        subprocess.run([sys.executable, str(hooks / name)], input=json.dumps({"session_id": sid, "cwd": f"/x/{repo}", "transcript_path": str(tmp / f"{sid}.jsonl"), **data}), text=True,
                       env={**base, "REX_BLOCK": f"block:{uuid}", "REX_SERVER": REX_SOCK, "TERM_PROGRAM": "rex"}, check=True)

    def claude_in(uuid, pid, sid, waiting_for):
        (blocks / f"block:{uuid}.json").write_text(json.dumps({"foreground": {"pid": pid, "name": "2.1.346"}}))
        (tmp / "psp" / str(pid)).write_text("claude")
        (sessions / f"{pid}.json").write_text(json.dumps({"pid": pid, "sessionId": sid, "status": "waiting", "waitingFor": waiting_for}))

    def question(**kw):
        return {"questions": [{"question": "好きな色は？", "header": "色", "options": [{"label": l} for l in ("赤", "青", "緑")], "multiSelect": False, **kw}]}

    # 会話 A (repo-ask) は質問で止まっている。会話 B (repo-bash) は Bash の許可待ちで、許可ボタンが 1 つだけ出る (y が押しうる相手)
    for uuid, sid, repo in ((UUID_A, SID_A, "repo-ask"), (UUID_B, SID_B, "repo-bash")):
        hook("stop-to-fragment.py", {"hook_event_name": "Stop", "last_assistant_message": "返事"}, uuid, sid, repo)
    hook("perm-state.py", {"hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion", "tool_input": question()}, UUID_A, SID_A, "repo-ask")
    hook("perm-state.py", {"hook_event_name": "PermissionRequest", "tool_name": "Bash", "tool_input": {"command": "touch a.txt"}}, UUID_B, SID_B, "repo-bash")
    claude_in(UUID_A, 4242, SID_A, "input needed")
    claude_in(UUID_B, 4343, SID_B, "permission prompt")
    ask_screen = (screens / "ask.vt").read_text()
    (tmp / "screens" / f"block:{UUID_A}").write_text(ask_screen.replace("好きな色は？", "好きな果物は？"))  # ⅲ のため最初は別の質問の画面

    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    with (tmp / "server.log").open("w+") as log, subprocess.Popen(["bun", "run", server], stdout=log, stderr=log, env={**base, "RMV_PORT": str(port), "RMV_LIVE_TTL_MS": "0", "RMV_WT_TTL_MS": "0"}) as proc:
        try:
            for _ in range(100):
                try:
                    urlopen(url + "/history", timeout=9); break
                except OSError:
                    if proc.poll() is not None:
                        raise
                    time.sleep(0.05)
            subprocess.run(["uv", "run", "--with", "playwright", "python", "-", url, str(tmp), ask_screen, str(screens)], check=True, text=True, input=r'''
import json, sys
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
url, tmp, ask_screen = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
A = "block:01a2aaaa-0000-7000-8000-00000000000a"
CHANGED = "Rex 側の質問が変わりました。Rex の画面で回答してください"
cases = 0
def ok(name):
    global cases
    cases += 1
    print("ok   " + name, flush=True)
def typed():
    p = tmp / "rex.log"
    return [c["stdin"] for c in map(json.loads, p.read_text().splitlines()) if c["stdin"] is not None] if p.exists() else []
with sync_playwright() as p:
    browser = p.chromium.launch()
    g = browser.new_context(viewport={"width": 1280, "height": 800}).new_page()
    errors, approves, answers = [], [], []
    g.on("pageerror", lambda e: errors.append(str(e)))
    g.on("request", lambda r: approves.append(r.url) if r.url.endswith("/approve") else answers.append(r.post_data) if r.url.endswith("/answer") else None)
    g.goto(url, wait_until="domcontentloaded")
    row = g.locator("#tstat .trow.ask")
    expect(row.locator("span")).to_have_text("repo-ask · 好きな色は？", timeout=8000)
    expect(row.locator("button")).to_have_text(["赤", "青", "緑"])
    expect(row.locator("[data-approve]")).to_have_count(0)
    expect(g.locator("#tstat [data-approve]")).to_have_count(1)
    ok("ⅰ 質問の行に問いと回答ボタン 3 つ (左から 赤・青・緑)。許可ボタンは会話 B の 1 つだけ")
    row.locator("span").click()  # 質問の行を送り先にする
    g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(600)
    assert approves == [] and typed() == [], (approves, typed())
    ok("ⅱ 質問の行を送り先にして y を押しても /approve を呼ばない (ほかの会話の許可ボタンが 1 つだけでも)")
    blue = row.locator("button[data-n='2']")
    blue.click()
    expect(g.locator("#tstat .werr")).to_have_text(CHANGED, timeout=8000)
    expect(blue).to_have_text("青"); expect(blue).to_be_enabled(); expect(row).not_to_have_class("trow perm ask sent")
    g.wait_for_timeout(2500)  # 2 秒ごとの描き直しでも断りの 1 行は残る
    expect(g.locator("#tstat .werr")).to_have_text(CHANGED)
    assert typed() == [] and json.loads(answers[-1]) == {"session": "rex_01a2aaaa-0000-7000-8000-00000000000a", "id": json.loads(answers[-1])["id"], "n": 2, "choices": ["赤", "青", "緑"]}, (typed(), answers)
    ok("ⅲ 画面が別の質問の時に押す → 何も打たず、行の下に例 4 の文。ボタンは押せる形に戻る")
    (tmp / "screens" / A).write_text(ask_screen)
    blue.click()
    expect(blue).to_have_text("青 · 送信済み", timeout=8000); expect(blue).to_be_disabled(); expect(row.locator("button[data-n='1']")).to_be_disabled()
    expect(g.locator("#tstat .werr")).to_have_count(0)
    assert typed() == ["2"], typed()
    ok("ⅳ 同じ質問の画面で押す → `2` だけを打ち、ボタンは『送信済み』で押せない。断りの行は消える")
    rec = json.loads((tmp / "state" / "perm" / "rex_01a2aaaa-0000-7000-8000-00000000000a.json").read_text())
    rec.update(id="p-multi", ask={"kind": "question", "q": "好きな色は？", "choices": None})
    (tmp / "state" / "perm" / "rex_01a2aaaa-0000-7000-8000-00000000000a.json").write_text(json.dumps(rec, ensure_ascii=False))
    expect(row.locator("span")).to_have_text("repo-ask · 回答待ちの質問があります。Rex の画面で回答してください", timeout=8000)
    expect(row.locator("button")).to_have_count(0)
    ok("ⅴ 選択肢を出せない質問 (2 問・複数選べる等) は例 3 の文でボタンなし")
    rec.update(id="p-plan", tool="ExitPlanMode", ask={"kind": "plan"})
    (tmp / "state" / "perm" / "rex_01a2aaaa-0000-7000-8000-00000000000a.json").write_text(json.dumps(rec, ensure_ascii=False))
    (tmp / "sessions" / "4242.json").write_text(json.dumps({"pid": 4242, "sessionId": "aaaaaaaa-1111-4111-8111-111111111111", "status": "waiting", "waitingFor": "permission prompt"}))
    (tmp / "screens" / A).write_text((Path(sys.argv[4]) / "plan.vt").read_text())
    expect(row.locator("span")).to_have_text("repo-ask · 計画の承認", timeout=8000)
    expect(row.locator("button")).to_have_count(2)
    w = row.locator("span").evaluate("e => e.getBoundingClientRect().width")
    assert w > 60, w
    ok("ⅵ 計画の承認は回答ボタン 2 つ。狭い列で選択肢が長くても問いの字は潰れない (ボタンが次の行へ回る)")
    assert not errors, errors
    browser.close()
print(f"checked {cases} cases (0 failed)")
''')
        except BaseException:
            log.seek(0)
            print(log.read(), file=sys.stderr)
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)
PY
