#!/usr/bin/env bash
# 作業役の行の『Bot許可』を画面から押して通す (item 281)。Orca と ps は stub、state は一時領域。ID と名前は試験用の作り物だけ。
# ⅰ 設定 OFF の断り → 元の濃さと『Bot許可』に戻り、行の下に ON の案内 / ⅱ 通る → 『許可済み』/ ⅲ 人しか押せない許可はボタンなし / ⅳ y では押さない
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$A" <<'PY'
import datetime as dt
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
server = os.environ.get("RMV_SERVER", root / "server.ts")
handle, dispatch, run = "structworker_t281", "ctx_t281", "run_t281"
aid1, aid2 = "orca:claude-prompt%3Aaaaa%3Abbbb", "orca:claude-prompt%3Aaaaa%3Acccc"
now = lambda: dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

with tempfile.TemporaryDirectory(prefix="rmv-worker-approve-") as tmp:
    tmp = Path(tmp)
    state = tmp / "state"
    for d in ("perm", "prompt"):
        (state / d).mkdir(parents=True)
    ts = now()
    (state / "perm" / f"{handle}.json").write_text(json.dumps({"id": "p281", "tool": "Bash", "detail": "git push origin t281", "ts": ts, "terminal": handle}))
    (state / "prompt" / f"{handle}.json").write_text(json.dumps({"prompt": "段 1", "ts": ts, "cwd": "/w/demo/sample-app", "session_id": "sw1", "terminal": handle}))
    # 偽の orca: notes.json (知らせ) から inbox を作る。approve は approve-mode が ok なら答えの知らせを足して通し、off なら設定 OFF の断り。どちらも delay 秒待つ
    (tmp / "notes.json").write_text(json.dumps([{"type": "escalation", "id": aid1, "seq": 10}]))
    (tmp / "approve-mode").write_text("off")
    stub = tmp / "orca"
    stub.write_text(f"#!{sys.executable}\n" + f"H, D, R = {handle!r}, {dispatch!r}, {run!r}\n" + '''
import json, sys, time
from pathlib import Path
d = Path(__file__).parent
argv = sys.argv[1:]
with (d / "calls").open("a") as f:
    f.write(" ".join(argv) + "\\n")
ok = lambda r: print(json.dumps({"ok": True, "result": r}))
def approval(n):
    a = {"approvalId": n["id"], "state": "open" if n["type"] == "escalation" else "answered", "worker": {"handle": H, "dispatchId": D},
         "summary": {"tool": "Bash", "detail": json.dumps({"command": "git push origin t281"})},
         "allowedActions": ["allow", "deny"] if n["type"] == "escalation" else []}
    if n.get("person"): a["personOnly"] = True
    if n["type"] == "status": a["outcome"] = {"by": "coordinator", "decision": "allow"}
    return a
if argv[:2] == ["terminal", "list"]:
    ok({"terminals": []})
elif argv[:2] == ["orchestration", "worker-list"]:
    ok({"workers": [{"dispatchId": D, "runId": R, "dispatchStatus": "dispatched", "agentTerminalHandle": H, "resource": {"terminalHandle": H, "ownershipState": "owned"}}]})
elif argv[:2] == ["orchestration", "inbox"]:
    notes = json.loads((d / "notes.json").read_text())
    ok({"messages": [{"type": n["type"], "sequence": n["seq"], "created_at": n.get("at", "2020-01-01T00:00:00Z"), "payload": json.dumps({"approval": approval(n)})} for n in sorted(notes, key=lambda n: -n["seq"])]})
elif argv[:2] == ["orchestration", "approve"]:
    time.sleep(float((d / "delay").read_text()) if (d / "delay").exists() else 0)
    if (d / "approve-mode").read_text() == "ok":
        notes = json.loads((d / "notes.json").read_text())
        notes.append({"type": "status", "id": argv[argv.index("--prompt") + 1], "seq": 99, "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())})
        (d / "notes.json").write_text(json.dumps(notes))
        ok({"allowed": "Allow"})
    else:
        print(json.dumps({"ok": False, "error": {"code": "approval_requires_person", "message": "Only a person can allow x, from Orca or the worker itself."}}))
        sys.exit(1)
else:
    ok({})
''', encoding="utf-8")
    stub.chmod(0o700)
    ps = tmp / "ps" # 作業役の Claude が動いている形 (Orca の子の絶対パスの claude、env の handle が structworker_)
    ps.write_text("#!/bin/sh\n" + f'if [ "$1" = -axo ]; then echo "  201 /x/claude --output-format stream-json"; else echo "/x/claude --output-format stream-json ORCA_TERMINAL_HANDLE={handle} HOME=/x"; fi\n')
    ps.chmod(0o700)
    approves = lambda: sum(1 for l in (tmp / "calls").read_text().splitlines() if l.startswith("orchestration approve")) if (tmp / "calls").exists() else 0

    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    env = {"PATH": os.environ["PATH"], "HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_PORT": str(port), "RMV_ORCA_BIN": str(stub), "RMV_PS_BIN": str(ps),
           "RMV_HERDR_BIN": "/usr/bin/false", "RMV_OSASCRIPT_BIN": "/usr/bin/true", "RMV_SESSIONS_DIR": str(tmp / "sessions"), "RMV_LIVE_TTL_MS": "0", "RMV_WT_TTL_MS": "0"}
    with (tmp / "server.log").open("w+") as log, subprocess.Popen(["bun", "run", server], stdout=log, stderr=log, env=env) as proc:
        try:
            for _ in range(100):
                try:
                    rows = json.load(urlopen(url + "/history", timeout=9))
                    break
                except OSError:
                    if proc.poll() is not None:
                        raise
                    time.sleep(0.05)
            else:
                raise AssertionError("server 起動待ちが時間切れ")
            row = next(e for e in rows if e["session"] == handle)
            assert row["live"] and row["perm"]["approval"]["approvalId"] == aid1, row
            subprocess.run(["uv", "run", "--with", "playwright", "python", "-", url, str(tmp), aid1, aid2], check=True, text=True, input='''
import json, sys, time
from pathlib import Path
from playwright.sync_api import sync_playwright, expect
url, tmp, aid1, aid2 = sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4]
approves = lambda: sum(1 for l in (tmp / "calls").read_text().splitlines() if l.startswith("orchestration approve")) if (tmp / "calls").exists() else 0
with sync_playwright() as p:
    browser = p.chromium.launch()
    # ⅳ PC の幅で y を押しても approve を呼ばない (Bot許可 は data-approve を持たない)
    pc = browser.new_context(viewport={"width": 1280, "height": 800})
    g = pc.new_page()
    g.goto(url, wait_until="domcontentloaded")
    expect(g.locator("#tstat [data-worker-approve]")).to_have_text("Bot許可")
    g.evaluate("document.activeElement.blur()"); g.keyboard.press("y"); g.wait_for_timeout(600)
    assert approves() == 0, approves()
    print("ok   ⅳ y では Bot許可 を押さない (approve 0 回)", flush=True)
    pc.close()
    # スマホ (Android の Firefox の UA、幅 412、タッチ) で tap する。元の訴えは『スマホから押しても反応しない』
    ua = "Mozilla/5.0 (Android 14; Mobile; rv:133.0) Gecko/133.0 Firefox/133.0"
    m = browser.new_context(viewport={"width": 412, "height": 915}, user_agent=ua, has_touch=True, is_mobile=True)
    g = m.new_page()
    errors = []; g.on("pageerror", lambda e: errors.append(str(e)))
    g.goto(url, wait_until="domcontentloaded")
    row, btn = g.locator("#tstat .trow.orca"), g.locator("#tstat [data-worker-approve]")
    expect(btn).to_have_text("Bot許可")
    # ⅰ 設定 OFF の断り: 押した直後は薄く『許可中…』 → 元の濃さと『Bot許可』に戻り、行の下に ON の案内、もう一度押せる
    (tmp / "delay").write_text("1.2")
    btn.tap()
    expect(btn).to_have_text("許可中…", timeout=1000); expect(btn).to_be_disabled(); expect(row).to_have_class("trow perm orca sent")
    expect(btn).to_have_text("Bot許可", timeout=8000); expect(btn).to_be_enabled(); expect(row).to_have_class("trow perm orca")
    expect(g.locator("#tstat .werr")).to_contain_text("を ON にすると rmv から押せる")
    g.wait_for_timeout(2500) # 2 秒ごとの描き直しでも断りの 1 行が消えない
    expect(g.locator("#tstat .werr")).to_contain_text("を ON にすると rmv から押せる")
    assert approves() == 1, approves()
    print("ok   ⅰ 設定 OFF の断り: 薄く『許可中…』→ 元に戻り、行の下に ON の案内。押せる", flush=True)
    # ⅱ 通る: 『許可済み』。次の一覧 (答えた印) でも『許可済み』のまま薄い。断りの 1 行は消える
    (tmp / "approve-mode").write_text("ok")
    btn.tap()
    expect(btn).to_have_text("許可済み", timeout=8000); expect(btn).to_be_disabled()
    expect(g.locator("#tstat .werr")).to_have_count(0)
    g.wait_for_timeout(2500)
    expect(row.locator("button")).to_have_text("許可済み"); expect(row).to_have_class("trow perm orca sent")
    assert approves() == 2, approves()
    print("ok   ⅱ 通る: 『許可済み』のまま薄い (次の一覧でも)", flush=True)
    # ⅲ 人しか押せない許可はボタンにしない
    (tmp / "notes.json").write_text(json.dumps([{"type": "escalation", "id": aid2, "seq": 20, "person": True}]))
    expect(row.locator("small")).to_have_text("人しか押せない · PC の Orca で", timeout=8000)
    expect(row.locator("button")).to_have_count(0); expect(row.locator("em")).to_have_text("Bot許可")
    print("ok   ⅲ 人しか押せない許可はボタンなし", flush=True)
    assert not errors, errors
    browser.close()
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
