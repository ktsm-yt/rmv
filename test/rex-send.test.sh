#!/usr/bin/env bash
# Rex (端末アプリ) の block で動く会話: hook が送り先 (REX_BLOCK・REX_SERVER) を記録し、/send が rex CLI でその block へ打ち込む。
# 同じ block で開き直した別の会話・閉じた block・shell に戻った block へは打たない (409)。目印の無い会話は今と同じ応答。
# 許可 (/approve) は、画面に出ている許可が記録と同じ時だけ `1` を打つ。/switch と /ext/deliver も同じ block へ打つ。
# rex・ps・orca・herdr は偽物。RMV_SERVER / RMV_HOOKS で旧版を指定すると対照試験になる
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$A" <<'PY'
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

root = Path(sys.argv[1])
server = os.environ.get("RMV_SERVER", str(root / "server.ts"))
hooks = Path(os.environ.get("RMV_HOOKS", str(root / "hooks")))
UUID_A, UUID_B = "01a2aaaa-0000-7000-8000-00000000000a", "01a2bbbb-0000-7000-8000-00000000000b"
BLOCK_A, BLOCK_B = f"block:{UUID_A}", f"block:{UUID_B}"
REX_SOCK = "unix:///tmp/rex-test/server.sock"
SID_A, SID_NEW = "aaaaaaaa-1111-4111-8111-111111111111", "cccccccc-3333-4333-8333-333333333333"
SID_PLAIN = "dddddddd-4444-4444-8444-444444444444"
fails, cases = 0, 0


def check(name, ok, detail=""):
    global fails, cases
    cases += 1
    if not ok:
        fails += 1
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" ({detail})"), flush=True)


with tempfile.TemporaryDirectory(prefix="rmv-rex-") as tmp:
    tmp = Path(tmp)
    state, sessions, blocks, draft = tmp / "state", tmp / "sessions", tmp / "blocks", tmp / "draft"
    for d in (state / "history", state / "prompt", state / "perm", sessions, blocks, draft):
        d.mkdir(parents=True)
    rexlog, orcalog, herdrlog = tmp / "rex.log", tmp / "orca.log", tmp / "herdr.log"

    # 偽 rex: 呼ばれた引数と標準入力を rex.log に 1 行ずつ。block の process は blocks/<block>.json (無ければ exit 3)。
    # 入力欄は draft/<block>: send で足し、enter で空 (stuck の印があれば残す)、ctrl+u backspace で空、ctrl+v で [Image #N]。capture はその欄を罫線 2 本で囲んで返す (capture-fail の印で exit 1)。screen があれば capture はその中身 (許可のダイアログ)
    (tmp / "rex").write_text(f"#!{sys.executable}\n" + r'''
import json, sys
from pathlib import Path
d = Path(__file__).parent
argv = sys.argv[1:]
stdin = sys.stdin.read() if "send" in argv and "send-key" not in argv else None
with open(d / "rex.log", "a") as f:
    f.write(json.dumps({"args": argv, "stdin": stdin}, ensure_ascii=False) + "\n")
if (d / "rex-down").exists():
    print("Error: no Rex server is running", file=sys.stderr); sys.exit(1)
top = d / "top.json"  # ＋ の試験だけ: {"sessions": [{"session_id", "label", "blocks": [block…]}]}。ls・block ls・block inspect・window new に答える
if top.exists() and "-b" not in argv:
    ss, rest = json.loads(top.read_text())["sessions"], [a for a in argv if not a.startswith("--")]
    if rest[:1] == ["-S"]:
        rest = rest[2:]
    if rest[:1] == ["ls"]: print(json.dumps({"sessions": [{"session_id": x["session_id"], "label": x["label"]} for x in ss]}))
    elif rest[:2] == ["block", "ls"]:
        x = next((x for x in ss if x["session_id"] == rest[rest.index("-s") + 1]), None)
        if not x: sys.exit(3)
        print(json.dumps({"blocks": [{"block_id": b} for b in x["blocks"]]}))
    elif rest[:2] == ["block", "inspect"]:
        x = next((x for x in ss if rest[2] in x["blocks"]), None)
        if not x: print(f"Error: block {rest[2]} not found", file=sys.stderr); sys.exit(3)
        print(json.dumps({"session_id": x["session_id"], "block": {"block_id": rest[2]}}))
    elif rest[:2] == ["window", "new"]: print(json.dumps({"window_id": "window:01a2eeee-0000-7000-8000-00000000000e", "block_ids": ["block:01a2eeee-0000-7000-8000-00000000000e"]}))
    else: sys.exit(1)
    sys.exit(0)
block = argv[argv.index("-b") + 1] if "-b" in argv else ""
fb, fd = d / "blocks" / (block + ".json"), d / "draft" / block
if not fb.exists():
    print(f"Error: block {block} not found", file=sys.stderr); sys.exit(3)
cur = fd.read_text() if fd.exists() else ""
if "block" in argv and "process" in argv:
    print(fb.read_text()); sys.exit(0)
if "capture" in argv:
    if (d / "capture-fail").exists(): print("Error: capture failed", file=sys.stderr); sys.exit(1)
    if (d / "screen").exists(): print((d / "screen").read_text()); sys.exit(0)
    lines = cur.split("\n")
    print("\x1b[2m前の返事\x1b[0m\n" + "─" * 40 + "\n" + "\n".join(("❯ " if i == 0 else "  ") + l for i, l in enumerate(lines)) + "\n" + "─" * 40 + "\n  ● Haiku · \x1b[2mstatus\x1b[0m")
    sys.exit(0)
if "send-key" in argv:
    keys = argv[argv.index("send-key") + 1:argv.index("-b")]
    if keys == ["enter"] and not (d / "stuck").exists(): cur = ""
    elif keys == ["ctrl+u", "backspace"]: cur = ""
    elif keys == ["ctrl+v"]: cur += f"[Image #{cur.count('[Image') + 1}]"
elif "send" in argv:
    cur += stdin
fd.write_text(cur)
''')
    # 偽 ps: -axo (対話 Claude の一覧) は ps-all の中身。-p <pid> は ps/<pid> の中身 (無ければ exit 1)
    (tmp / "ps").write_text(f"#!{sys.executable}\n" + r'''
import sys
from pathlib import Path
d = Path(__file__).parent
a = sys.argv[1:]
if a[:1] == ["-axo"]:
    p = d / "ps-all"; print(p.read_text() if p.exists() else ""); sys.exit(0)
f = d / "psp" / a[-1]
if not f.exists(): sys.exit(1)
print(f.read_text())
''')
    (tmp / "psp").mkdir()
    # 偽 orca: 同じフォルダ /x/repo に書ける端末 term_x がある (Rex の行の送りが resolveTerminal でここへ逸れないかを見る)。send は orca.log に残す
    (tmp / "orca").write_text(f"#!{sys.executable}\n" + r'''
import json, sys
from pathlib import Path
d = Path(__file__).parent
a = sys.argv[1:]
with open(d / "orca.log", "a") as f: f.write(json.dumps(a) + "\n")
if (d / "orca-down").exists(): sys.exit(1)
if a[:2] == ["terminal", "list"]: print(json.dumps({"result": {"terminals": [{"handle": "term_x", "connected": True, "writable": True, "worktreePath": "/x/repo"}]}}))
elif a[:2] == ["worktree", "list"]: print(json.dumps({"result": {"worktrees": [{"path": "/x/repo"}]}}))
else: print("{}")
''')
    # 偽 herdr: Claude の pane は無い。/new 用に、/x/repo の pane 1 つの分割と agent start だけ答える
    (tmp / "herdr").write_text(f"#!{sys.executable}\n" + r'''
import json, sys
from pathlib import Path
d = Path(__file__).parent
a = sys.argv[1:]
with open(d / "herdr.log", "a") as f: f.write(json.dumps(a) + "\n")
if (d / "herdr-down").exists(): sys.exit(1)
if a[:2] == ["status", "server"]: print(json.dumps({"running": True}))
elif a[:2] == ["pane", "list"]: print(json.dumps({"result": {"panes": [{"pane_id": "w1:p1", "cwd": "/x/repo", "focused": True, "agent": "claude"}]}}))
elif a[:2] == ["pane", "split"]: print(json.dumps({"result": {"pane": {"pane_id": "w1:p2"}}}))
elif a[:2] == ["agent", "list"]: print(json.dumps({"result": {"agents": []}}))
else: print("{}")
''')
    for n in ("rex", "ps", "orca", "herdr"):
        (tmp / n).chmod(0o755)

    def wj(p, v):
        Path(p).write_text(json.dumps(v, ensure_ascii=False))

    def rj(p):
        return json.loads(Path(p).read_text())

    def claude_in(block, pid, sid, command="claude --model haiku", cwd=None):
        wj(blocks / f"{block}.json", {"foreground": {"pid": pid, "name": "2.1.336", **({"cwd": cwd} if cwd else {})}})
        (tmp / "psp" / str(pid)).write_text(command)
        if sid:
            wj(sessions / f"{pid}.json", {"pid": pid, "sessionId": sid})

    # 試験の外の目印 (この試験を Orca の Bot の中や Rex の中で回しても結果を変えない) を全部外す
    base = {k: v for k, v in os.environ.items() if not k.startswith(("ORCA_", "HERDR_", "REX_", "RMV_", "RMX_", "CLAUDE_"))}
    base.update({"HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_SESSIONS_DIR": str(sessions), "RMV_ORCA_BOTS_DIR": str(tmp / "bots"),
                 "RMV_HERDR_BIN": str(tmp / "herdr"), "RMV_ORCA_BIN": str(tmp / "orca"), "RMV_PS_BIN": str(tmp / "ps"), "RMV_REX_BIN": str(tmp / "rex")})
    REX_ENV = {"REX_BLOCK": BLOCK_A, "REX_SERVER": REX_SOCK, "TERM_PROGRAM": "rex"}

    def hook(name, data, extra=None):
        subprocess.run([sys.executable, str(hooks / name)], input=json.dumps(data), text=True, env={**base, **(extra or {})}, check=True)

    # ---- hook の試験 ----
    tp = str(tmp / "projects" / "-x-repo" / f"{SID_A}.jsonl")
    hook("session-wait.py", {"source": "startup", "session_id": SID_A, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)
    w = state / "prompt" / f"rex_{UUID_A}.json"
    check("hook: Rex の起動 (session-wait) を rex_<uuid> の鍵で、block と server 付きで記録する",
          w.exists() and rj(w).get("rex_block") == BLOCK_A and rj(w).get("rex_server") == REX_SOCK and rj(w).get("waiting") is True,
          sorted(p.name for p in (state / "prompt").iterdir()))
    hook("prompt-state.py", {"prompt": "最初の依頼", "session_id": SID_A, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)
    check("hook: Rex の依頼 (prompt-state) も同じ鍵で記録する", w.exists() and rj(w).get("prompt") == "最初の依頼" and rj(w).get("rex_block") == BLOCK_A, w.exists() and rj(w))
    hook("stop-to-fragment.py", {"hook_event_name": "Stop", "session_id": SID_A, "cwd": "/x/repo", "transcript_path": tp, "last_assistant_message": "Rex の返事"}, REX_ENV)
    metas = [rj(p) for p in (state / "history").glob("*.json")]
    m = metas[0] if len(metas) == 1 else {}
    check("hook: Rex の返事 (Stop) を history に rex_block・rex_server 付きで記録し、依頼文を載せて消す",
          m.get("rex_block") == BLOCK_A and m.get("rex_server") == REX_SOCK and m.get("terminal") is None and m.get("prompt") == "最初の依頼" and not w.exists(), metas)
    reply = next((state / "history").glob("*.md")).name

    hook("prompt-state.py", {"prompt": "herdr の依頼", "session_id": "h", "cwd": "/x/repo"}, {**REX_ENV, "HERDR_ENV": "1", "HERDR_PANE_ID": "w9:p1"})
    hp = state / "prompt" / "herdr__w9-p1.json"
    check("hook: Rex の中で動く herdr の pane は今と同じ herdr の鍵 (rex の欄なし)", hp.exists() and "rex_block" not in rj(hp), sorted(p.name for p in (state / "prompt").iterdir()))
    hp.unlink()

    # /clear (source=clear): Rex の block の時だけ、新しい会話を待機中で置く。herdr・Orca と resume・compact は置かない
    hook("session-wait.py", {"source": "clear", "session_id": SID_NEW, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)
    check("hook: Rex の /clear (session-wait の source=clear) は新しい会話を rex_<uuid> の鍵で待機中に置く",
          w.exists() and rj(w).get("waiting") is True and rj(w).get("session_id") == SID_NEW and rj(w).get("rex_block") == BLOCK_A, w.exists() and rj(w))
    w.unlink(missing_ok=True)
    for name, extra in (("herdr の pane", {"HERDR_ENV": "1", "HERDR_PANE_ID": "w9:p1"}), ("Orca の端末", {"ORCA_TERMINAL_HANDLE": "term_x"})):
        hook("session-wait.py", {"source": "clear", "session_id": SID_NEW, "cwd": "/x/repo", "transcript_path": tp}, {**REX_ENV, **extra})
        check(f"hook: {name} の /clear は今までどおり待機中を置かない (Rex の中で動いていても)", not list((state / "prompt").iterdir()), sorted(p.name for p in (state / "prompt").iterdir()))
    for src in ("resume", "compact"):
        hook("session-wait.py", {"source": src, "session_id": SID_NEW, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)
        check(f"hook: Rex でも source={src} は待機中を置かない", not list((state / "prompt").iterdir()), sorted(p.name for p in (state / "prompt").iterdir()))

    bot_home = tmp / "bots" / "manager"
    bot_home.mkdir(parents=True)
    wj(bot_home / "bot.json", {"id": "b07613b6-c790-414d-a5aa-bcac0be2e6d0", "name": "Manager"})
    bot_tp = str(tmp / "projects" / re.sub(r"[^A-Za-z0-9]", "-", str(bot_home)) / "bot.jsonl")
    bot_env = {**REX_ENV, "ORCA_STRUCTURED_SESSION": "1", "ORCA_AGENT_SESSION_ID": "bb9bd976-9668-4632-8f52-1c0b1c662c2c"}
    hook("prompt-state.py", {"prompt": "Bot への依頼", "session_id": "botsid", "cwd": "/x", "transcript_path": bot_tp}, bot_env)
    hook("stop-to-fragment.py", {"hook_event_name": "Stop", "session_id": "botsid", "cwd": "/x", "transcript_path": bot_tp, "last_assistant_message": "Bot の返事"}, bot_env)
    bots = [rj(p) for p in (state / "history").glob("*-bot.json")]
    check("hook: REX_BLOCK を継いだ Orca の Bot は今と同じ Bot の記録 (-bot.md、rex の欄なし、依頼の鍵は session_id)",
          len(bots) == 1 and "rex_block" not in bots[0] and bots[0].get("prompt") == "Bot への依頼" and not (state / "prompt" / f"rex_{UUID_A}.json").exists(),
          [bots, sorted(p.name for p in (state / "prompt").iterdir())])
    for p in (state / "history").glob("*-bot.*"):
        p.unlink()

    wj(sessions / "bg.json", {"sessionId": "bgsid", "kind": "bg"})
    hook("stop-to-fragment.py", {"hook_event_name": "Stop", "session_id": "bgsid", "cwd": "/x/repo", "last_assistant_message": "bg の返事"}, REX_ENV)
    check("hook: Rex の中の claude --bg は今までどおり記録しない", len(list((state / "history").glob("*.json"))) == 1)
    (sessions / "bg.json").unlink()

    hook("stop-to-fragment.py", {"hook_event_name": "Stop", "session_id": SID_PLAIN, "cwd": "/x/repo", "last_assistant_message": "目印なしの返事"})
    hook("prompt-state.py", {"prompt": "目印なしの依頼", "session_id": SID_PLAIN, "cwd": "/x/repo"})
    plain = state / "prompt" / f"{SID_PLAIN}.json"
    check("目印なし: 返事は記録せず、依頼は今と同じ session_id の鍵 (rex の欄なし)",
          len(list((state / "history").glob("*.json"))) == 1 and plain.exists() and "rex_block" not in rj(plain), sorted(p.name for p in (state / "prompt").iterdir()))

    PERM_A = state / "perm" / f"rex_{UUID_A}.json"

    def ask(tool, tool_input, sid=SID_A, extra=None, **data):
        hook("perm-state.py", {"hook_event_name": "PermissionRequest", "tool_name": tool, "tool_input": tool_input, "session_id": sid, "cwd": "/x/repo", "transcript_path": tp, **data}, {**REX_ENV, **(extra or {})})

    for name, script, data in (("PostToolUse", "perm-state.py", {}), ("UserPromptSubmit", "perm-state.py", {}), ("SubagentStop", "stop-to-fragment.py", {"agent_id": "ag1"})):
        ask("Bash", {"command": "touch a.txt"}, **data)
        got = rj(PERM_A) if PERM_A.exists() else {}
        hook(script, {"hook_event_name": name, "session_id": SID_A, "cwd": "/x/repo", "transcript_path": tp, **data}, REX_ENV)
        check(f"hook: Rex の許可待ちを rex_<uuid> の鍵で block・server 付きで書き、{name} で消す",
              got.get("rex_block") == BLOCK_A and got.get("rex_server") == REX_SOCK and got.get("detail") == "touch a.txt" and not PERM_A.exists(), [got, sorted(p.name for p in (state / "perm").iterdir())])
    ask("Bash", {"command": "touch b.txt"}, sid="botsid", extra=bot_env, transcript_path=bot_tp)
    wj(sessions / "bg.json", {"sessionId": "bgsid", "kind": "bg"})
    ask("Bash", {"command": "touch c.txt"}, sid="bgsid")
    (sessions / "bg.json").unlink()
    recs = {p.name: rj(p) for p in (state / "perm").iterdir()}
    check("hook: REX_BLOCK を継いだ Orca の Bot と claude --bg の許可待ちは、rex_ の鍵でも rex の欄付きでも書かない", not any(n.startswith("rex_") or "rex_block" in v for n, v in recs.items()), recs)
    for p in (state / "perm").iterdir():
        p.unlink()

    # ---- server の試験 ----
    claude_in(BLOCK_A, 4242, SID_A)
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    own = f"http://127.0.0.1:{port}"
    srv = subprocess.Popen(["bun", "run", server], env={**base, "RMV_PORT": str(port), "RMV_LIVE_TTL_MS": "0", "RMV_WT_TTL_MS": "0", "RMV_ENTER_WAIT_MS": "300", "RMV_EXT_ORIGINS": "http://ext.test"},
                           stdout=open(tmp / "server.log", "w"), stderr=subprocess.STDOUT)
    try:
        for _ in range(100):
            try:
                urlopen(f"{own}/history", timeout=1); break
            except Exception:
                time.sleep(0.1)

        def post(path, body, origin=own):
            req = Request(f"{own}{path}", data=json.dumps(body).encode(), method="POST", headers={"origin": origin, "content-type": "application/json"})
            try:
                with urlopen(req, timeout=20) as r:
                    return r.status, r.read().decode()
            except HTTPError as e:
                return e.code, e.read().decode()

        def row(name):
            return next((e for e in json.loads(urlopen(f"{own}/history", timeout=10).read()) if e["name"] == name), None)

        def calls():
            return [json.loads(l) for l in rexlog.read_text().splitlines()] if rexlog.exists() else []

        def sends(cs):
            return [c for c in cs if "send" in c["args"] or "send-key" in c["args"]]

        r = row(reply)
        check("a. Rex の行は /history で terminal true・live true、鍵は hook と同じ rex_<uuid>",
              r is not None and r["terminal"] is True and r["live"] is True and r["session"] == f"rex_{UUID_A}" and r["can"]["send"] is True, r)

        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "赤ペンの本文", "focus": False})
        cs = calls()
        sc = sends(cs)
        check("b. /send は rex send (本文は標準入力) → send-key enter の順に打つ", st == 200 and [c["args"][c["args"].index("-b") - 1] if "send-key" in c["args"] else "send" for c in sc] == ["send", "enter"] and sc[0]["stdin"] == "赤ペンの本文", [st, body, sc])
        check("b. rex の呼び出しは全部 -b <block>・--autostart=false・-S <server> 付き",
              cs and all(c["args"][c["args"].index("-b") + 1] == BLOCK_A and "--autostart=false" in c["args"] and c["args"][c["args"].index("-S") + 1] == REX_SOCK for c in cs), cs)
        check("i. 同じフォルダに書ける Orca の端末があっても、Rex の行の送りは Orca に打たない",
              not any(json.loads(l)[:2] == ["terminal", "send"] for l in (orcalog.read_text().splitlines() if orcalog.exists() else [])))

        rexlog.write_text("")
        st, _ = post("/send", {"name": reply, "text": "-h 先頭がハイフン\n二行目\n三行目", "focus": False})
        sc = sends(calls())
        check("g. 先頭が -h の複数行の本文は標準入力にそのまま渡り、引数に出ない",
              st == 200 and sc and sc[0]["stdin"] == "-h 先頭がハイフン\n二行目\n三行目" and not any("-h" in c["args"] for c in sc), sc)

        rexlog.write_text("")
        st, _ = post("/send", {"name": reply, "text": "数字", "focus": False, "reset": True})
        sc = sends(calls())
        check("数字キー (reset) は ctrl+u backspace で欄を空にしてから打つ", st == 200 and sc and sc[0]["args"][sc[0]["args"].index("send-key") + 1:sc[0]["args"].index("-b")] == ["ctrl+u", "backspace"], sc)

        (tmp / "stuck").write_text("")
        rexlog.write_text("")
        st, _ = post("/send", {"name": reply, "text": "Enter が効かない", "focus": False})
        enters = [c for c in calls() if "send-key" in c["args"] and "enter" in c["args"]]
        check("k. 送った後も欄に本文が残る時は Enter を 1 回だけ打ち直す (計 2 回)", st == 200 and len(enters) == 2, [st, len(enters)])
        (tmp / "stuck").unlink(); (draft / BLOCK_A).write_text("")
        (tmp / "capture-fail").write_text("")
        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "読めない", "focus": False})
        check("k. 入力欄が読めない (capture が exit 1) 時は打たずに 409", st == 409 and not sends(calls()), [st, body])
        (tmp / "capture-fail").unlink()

        wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_NEW})
        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "古い会話へ", "focus": False})
        check("c. 同じ block の Claude の今の会話が違う (/clear の後) → 409 で打たない", st == 409 and "別の会話" in body and not sends(calls()), [st, body])
        wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_A})

        for wf in ("permission prompt", None):  # 許可待ち・質問の答え待ち (waitingFor が無い形も)
            wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_A, "status": "waiting", **({"waitingFor": wf} if wf else {})})
            rexlog.write_text("")
            st, body = post("/send", {"name": reply, "text": "1", "focus": False})
            check(f"許可待ち: 同じ会話でも pid の記録が waiting ({wf}) なら 409 で、send も send-key も出ない", st == 409 and "permission pending" in body and not sends(calls()), [st, body, calls()])
        wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_A})

        claude_in(BLOCK_A, 5555, None, "-zsh")
        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "shell へ", "focus": False})
        r = row(reply)
        check("e. block の前面が shell (Claude の記録が無い) → 409 で打たない、live false", st == 409 and not sends(calls()) and r["live"] is False, [st, body, r and r["live"]])
        claude_in(BLOCK_A, 6666, SID_A, "zsh -c claude")
        st, body = post("/send", {"name": reply, "text": "pid の使い回し", "focus": False})
        check("e. 前面の pid に記録があっても、ps の command が claude でなければ打たない", st == 409 and not sends(calls()), [st, body])
        claude_in(BLOCK_A, 4242, SID_A)

        (blocks / f"{BLOCK_A}.json").rename(tmp / "a.bak")
        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "閉じた block へ", "focus": False})
        r = row(reply)
        check("d. block が無い (exit 3) → 409 で打たない、/history の live が false", st == 409 and not sends(calls()) and r["live"] is False, [st, body, r and r["live"]])
        (tmp / "a.bak").rename(blocks / f"{BLOCK_A}.json")

        nosid = "20261204T040000000-nosid000"
        wj(state / "history" / f"{nosid}.json", {"cwd": "/x/repo", "ts": "2026-12-04T04:00:00+09:00", "session_id": "", "terminal": None, "herdr_pane": None, "rex_block": BLOCK_B, "rex_server": None})
        (state / "history" / f"{nosid}.md").write_text("会話 ID の無い返事")
        claude_in(BLOCK_B, 7777, SID_A)
        rexlog.write_text("")
        st, body = post("/send", {"name": f"{nosid}.md", "text": "ID なし", "focus": False})
        check("f. 記録に会話 ID が無い → 409 で打たない", st == 409 and not sends(calls()), [st, body])
        rexlog.write_text("")
        r = row(f"{nosid}.md")
        check("f. rex_server が無い記録は -S を付けずに呼ぶ (生死を聞く呼び出し)", r["live"] is True and calls() and all("-S" not in c["args"] and BLOCK_B in c["args"] for c in calls() if BLOCK_B in c["args"]) and any(BLOCK_B in c["args"] for c in calls()), [r, calls()])

        bad = "20261204T040100000-badserv0"
        wj(state / "history" / f"{bad}.json", {"cwd": "/x/repo", "ts": "2026-12-04T04:01:00+09:00", "session_id": SID_A, "terminal": None, "herdr_pane": None, "rex_block": BLOCK_A, "rex_server": "tcp://evil"})
        (state / "history" / f"{bad}.md").write_text("形の違う server")
        r = row(f"{bad}.md")
        st, body = post("/send", {"name": f"{bad}.md", "text": "x", "focus": False})
        check("rex_server が unix:// でない記録は Rex の行にしない (terminal false・送ると今と同じ 409)", r["terminal"] is False and st == 409 and "entry has no terminal" in body, [r, st, body])

        (tmp / "ps-all").write_text("4242 claude --model haiku\n")
        EXT = {"sid": SID_A, "ticket": "20261205-040000-000000"}

        def ext():
            return post("/ext/deliver", EXT, origin="http://ext.test")

        def switch():
            return post("/switch", {"name": reply, "cmd": "model", "value": "haiku"})

        def deliverable():
            return [x["deliverable"] for x in json.loads(urlopen(f"{own}/sessions", timeout=10).read()) if x["session"] == f"rex_{UUID_A}"]

        def rec(**kw):
            wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_A, **kw})

        def typed():
            return [c["stdin"] if c["stdin"] is not None else c["args"][c["args"].index("send-key") + 1:c["args"].index("-b")] for c in sends(calls())]

        # 許可のダイアログの画面 (2.1.341 の全画面から写した形: 空白の一部が ESC[1C、複数行の Bash の行頭は薄字の │、パスは OSC 8 のリンク)
        # name: 名前を付けた会話は一番下に名前入りの罫線が出る (test/rex-ask-screens/bash-perm.vt の最後の行と同じ形)
        def dialog(title, head, body, yes=" ❯\x1b[1C1. Yes", width=80, name=None):
            (tmp / "screen").write_text("\n".join(["⏺ \x1b[1C前の返事", "  ╌╌╌", "─" * width, "\x1b[1C" + title, *(" " + h for h in head), "", "╌" * 40, *body, "╌" * 40, "",
                "\x1b[1CDo\x1b[1Cyou\x1b[1Cwant\x1b[1Cto\x1b[1Cproceed?", yes, "\x1b[3C2. Yes,\x1b[1Cand\x1b[1Cswitch\x1b[1Cto\x1b[1Cauto\x1b[1Cmode", "  \x1b[1C3. No", "", "\x1b[1Ctab to amend · esc to cancel",
                *([f"\x1b[0m\x1b[38;2;136;136;136m{'─' * (width - len(name) - 4)}\x1b[1C{name}\x1b[1C─\x1b[0m"] if name else [])]))

        def approve(pid=None):
            rexlog.write_text("")
            return post("/approve", {"session": f"rex_{UUID_A}", "id": pid or rj(PERM_A)["id"]})

        WAIT = {"status": "waiting", "waitingFor": "permission prompt"}
        rec()
        check("/sessions の Rex の行は、待ちが無ければ deliverable true", deliverable() == [True], deliverable())
        rexlog.write_text("")
        st, body = ext()
        check("j. /ext/deliver は 200 で via rex、合図と enter を打つ", st == 200 and json.loads(body) == {"ok": True, "via": "rex"} and typed() == ["/rmp 20261205-040000-000000", ["enter"]], [st, body, typed()])
        rexlog.write_text("")
        st, body = switch()
        check("j. /switch は 200 で、コマンドと enter を打つ", st == 200 and typed() == ["/model haiku", ["enter"]], [st, body, typed()])

        ask("Bash", {"command": "touch a.txt"})
        rec(**WAIT)
        dialog("Bash command", ["Create a file"], ["\x1b[1Ctouch a.txt"])
        r = row(reply)
        check("許可待ちの間は行に perm が出る", r["perm"] and r["perm"]["detail"] == "touch a.txt", r)
        st, body = approve()
        check("/approve は 200 で `1` だけを打つ (enter なし、記録は残す)", st == 200 and typed() == ["1"] and PERM_A.exists(), [st, body, typed()])
        st, body = approve("00000000")
        check("/approve: 古い id は 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        old = rj(PERM_A)
        wj(PERM_A, {**old, "ts": "2026-12-04T04:00:00+09:00"})
        check("30 分を過ぎた記録でも、Rex が許可待ちの間は行に perm が出る", row(reply)["perm"] is not None)
        wj(PERM_A, old)
        for name, kw in (("待ちが終わった", {}), ("Bash の許可待ちの記録で、Rex は質問の答え待ち", {"status": "waiting", "waitingFor": "input needed"})):
            rec(**kw)
            r, (st, body) = row(reply), approve()
            check(f"{name}: 行に perm を出さず、/approve は 409 で打たない", r["perm"] is None and st == 409 and not typed(), [r["perm"], st, body])
        # R-016 質問と計画の承認は回答ボタンの行に出る (perm.ask)。/approve (許可ボタン・y) は今どおり 409 で打たない
        rec(status="waiting", waitingFor="input needed")
        ask("AskUserQuestion", {"questions": [{"question": "色は？", "header": "色", "options": [{"label": "赤"}, {"label": "青"}], "multiSelect": False}]})
        r, (st, body) = row(reply), approve()
        check("質問 (AskUserQuestion): 行に perm.ask が出て、/approve は 409 で打たない", (r["perm"] or {}).get("ask", {}).get("choices") == ["赤", "青"] and st == 409 and not typed(), [r["perm"], st, body])
        rec(**WAIT)
        ask("ExitPlanMode", {"plan": "touch a.txt"})
        r, (st, body) = row(reply), approve()
        check("計画の承認 (ExitPlanMode): 行に perm.ask が出て、/approve は 409 で打たない", (r["perm"] or {}).get("ask", {}).get("kind") == "plan" and st == 409 and not typed(), [r["perm"], st, body])

        # 画面の中身との照らし。1 つの画面に、同じ物 (200) と別の物 (409) の記録を当てる
        link = "\x1b]8;id=1;file:///x/out/long.txt\x1b\\/x/out/long.txt\x1b[1C\x1b]8;;\x1b\\·\x1b[1Clines\x1b[1C5-14)"
        bar = " \x1b[0m\x1b[2m│\x1b[0m "
        long = "echo " + "あいうえお " * 30
        shots = [
            ("Bash", ("Bash command · from the general-purpose\x1b[1Cagent", ["Create a file"], ["\x1b[1Ctouch a.txt"]), {"command": "touch a.txt"}, [{"command": "touch a.txt --x"}, {"command": "touch a"}, {"command": "touch b.txt"}]),
            ("Bash", ("Bash command", ["List"], [bar + "ls -a", bar + "echo \x1b[1Cdone  # 注"]), {"command": "ls -a\necho done  # 注"}, [{"command": "ls -a"}]),
            ("Bash", ("Bash command", ["Long"], [bar + long[:60], bar + long[60:]]), {"command": long}, [{"command": "x" + long}]),
            ("Edit", ("Edit file", ["a.txt"], [" 1 -a", " 1 +b"]), {"file_path": "/x/repo/a.txt"}, [{"file_path": "/x/repo/sub/a.txt"}, {"file_path": "/y/a.txt"}]),
            ("Write", ("Create file", ["../out/new.txt"], ["\x1b[1C 1 hello"]), {"file_path": "/x/out/new.txt"}, [{"file_path": "/out/new.txt"}]),
            ("Read", ("Read file", [], [" Read(" + link]), {"file_path": "/x/out/long.txt"}, [{"file_path": "/x/out/long"}, {"file_path": "/out/long.txt"}]),
            ("NotebookEdit", ("Edit notebook", ["/x/repo/n.ipynb", "Replace cell contents for cell c1"], ["  1 -a", "  1 +b"]), {"notebook_path": "/x/repo/n.ipynb"}, [{"notebook_path": "/x/repo/m.ipynb"}]),
            ("WebFetch", ("Fetch", ["Claude wants to fetch content from example.com"], [" url: https://example.com/a", " prompt: 題"]), {"url": "https://example.com/a"}, [{"url": "https://example.com/"}]),
        ]
        for tool, shot, same, others in shots:
            dialog(*shot)
            ask(tool, same)
            st, body = approve()
            check(f"照らし: {tool} の画面と記録が同じ → 200 で `1`", st == 200 and typed() == ["1"], [same, st, body, typed()])
            for o in others:
                ask(tool, o)
                st, body = approve()
                check(f"照らし: {tool} の画面に別の記録 ({str(list(o.values())[0])[:30]}) → 409 で打たない", st == 409 and "画面と違う" in body and not typed(), [st, body, typed()])
        ask("Bash", {"command": "touch a.txt"})
        for name, shot in (("題が別のツール", ("Edit file", ["a.txt"], [" touch a.txt"])), ("1 が `Yes` だけでない", ("Bash command", ["x"], [" touch a.txt"], " ❯ 1. Yes, and use auto mode"))):
            dialog(*shot)
            st, body = approve()
            check(f"照らし: {name} → 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        dialog("Bash command", ["Create a file"], [" touch a.txt"])
        (tmp / "screen").write_text((tmp / "screen").read_text().split("─" * 80)[1])
        st, body = approve()
        check("照らし: ダイアログの頭が画面の上に切れて罫線が無い → 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        # 許可待ちが重なった画面 (2.1.341 から写した題)。画面は先の 1 つ、記録は後の 1 つ (別の worktree の同じ相対パス) なので、中身が合っても押さない。`2 of 2` も、後の 1 つを止めると画面は先の 1 つのまま
        hint = "\x1b[1Cfrom\x1b[1Cthe\x1b[1Cgeneral-purpose\x1b[1Cagent\x1b[23C\x1b[38;2;153;153;153mctrl+x r to report unwanted prompt · "
        for name, title in (("subagent 2 本の `1 of 2`", "Edit file ·" + hint + "1 of 2\x1b[0m"), ("本体が画面・subagent が記録の `1 of 2`", "Edit file\x1b[93C\x1b[38;2;153;153;153m1 of 2\x1b[0m"), ("最後の 1 つ `2 of 2`", "Edit file ·" + hint + "2 of 2\x1b[0m")):
            ask("Edit", {"file_path": "/x/repo/wt-b/a.txt"}, cwd="/x/repo/wt-b")
            dialog(title, ["a.txt"], [" 1 -a", " 1 +b"])
            st, body = approve()
            check(f"照らし: {name} は、中身が記録と合っても 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        # 幅 45 の端末: 題の右に余りが無く、重なっていても数が出ない (実物で確認)
        dialog("Edit file · from the general-purpose agent", ["a.txt"], [" 1 -a", " 1 +b"], width=45)
        st, body = approve()
        check("照らし: 題の右に `N of M` が出る余りが無い狭い端末は、中身が記録と合っても 409 で打たない", st == 409 and "画面と違う" in body and not typed(), [st, body, typed()])
        ask("mcp__x__y", {"q": "touch a.txt"})
        dialog("Bash command", ["x"], [" touch a.txt"])
        st, body = approve()
        check("照らし: 画面の形を見ていないツール (MCP) → 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        # 名前を付けた会話: 一番下の名前入りの罫線をダイアログの上の罫線と取り違えない。画面は Claude Code 2.1.346 の実画面 (Rex 1.0.1、120×50) を写した物
        (tmp / "screen").write_text((root / "test/rex-ask-screens/bash-perm.vt").read_text())
        ask("Bash", {"command": "touch planner-probe.txt"})
        st, body = approve()
        check("例 1. 名前を付けた会話の Bash の許可待ち (実画面) → 200 で `1`", st == 200 and typed() == ["1"], [st, body, typed()])
        ask("Bash", {"command": "touch planner-probe"})
        st, body = approve()
        check("例 3. 名前を付けた会話の実画面に別の記録 → 409 で打たない", st == 409 and "画面と違う" in body and not typed(), [st, body, typed()])
        NAME = "create-hello-txt-file"
        ask("Bash", {"command": "touch a.txt"})
        dialog("Bash command", ["Create a file"], ["\x1b[1Ctouch a.txt"], name=NAME)
        st, body = approve()
        check("例 1. 名前入りの罫線がある画面と記録が同じ → 200 で `1`", st == 200 and typed() == ["1"], [st, body, typed()])
        for name, rec_, shot in (
            ("別の許可に替わった", ("Bash", {"command": "touch b.txt"}, {}), ("Bash command", ["Create a file"], ["\x1b[1Ctouch a.txt"])),
            ("許可が重なっている `1 of 2`", ("Edit", {"file_path": "/x/repo/a.txt"}, {}), ("Edit file\x1b[93C\x1b[38;2;153;153;153m1 of 2\x1b[0m", ["a.txt"], [" 1 -a", " 1 +b"])),
            ("幅が足りない (45)", ("Edit", {"file_path": "/x/repo/a.txt"}, {}), ("Edit file · from the general-purpose agent", ["a.txt"], [" 1 -a", " 1 +b"], " ❯\x1b[1C1. Yes", 45)),
            ("画面の形を見ていないツール (MCP)", ("mcp__x__y", {"q": "touch a.txt"}, {}), ("Bash command", ["x"], [" touch a.txt"])),
        ):
            ask(rec_[0], rec_[1], **rec_[2])
            dialog(*shot, name=NAME)
            st, body = approve()
            check(f"例 3・4. 名前入りの罫線があっても、{name} → 409 で打たない", st == 409 and not typed(), [st, body, typed()])

        # 断る形を 3 つの口で見る: 409 で、send も send-key も出ない
        ask("Bash", {"command": "touch a.txt"})
        dialog("Bash command", ["Create a file"], [" touch a.txt"])
        pid_ = rj(PERM_A)["id"]

        def refused(name, words, paths):
            for pn, call in paths:
                rexlog.write_text("")
                st, body = call()
                check(f"{name}: {pn} は 409 で打たない", st == 409 and (pn == "/approve" or words in body) and not typed(), [st, body, typed()])

        three = (("/approve", lambda: approve(pid_)), ("/switch", switch), ("/ext/deliver", ext))
        wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID_NEW, **WAIT})
        refused("会話 ID が違う (/clear・/resume の後)", "stale", three)
        rec(status="waiting", waitingFor="input needed")
        refused("質問の答え待ち", "permission pending", three)
        check("/sessions: 質問の答え待ちの間は deliverable false", deliverable() == [False], deliverable())
        rec(**WAIT)
        (blocks / f"{BLOCK_A}.json").rename(tmp / "a.bak")
        refused("block が閉じた", "", three)
        (tmp / "a.bak").rename(blocks / f"{BLOCK_A}.json")
        (tmp / "screen").unlink(); PERM_A.unlink(); rec()
        (draft / BLOCK_A).write_text("書きかけ")
        refused("入力欄に書きかけ", "draft", three[1:])
        (draft / BLOCK_A).write_text("")

        # ＋ (新しい会話)。Rex の session: S1 = 送り先の会話 BLOCK_A (Claude、/x/repo) と shell の block / S2 = /x/other の Claude / サイドチャットの session (rmv-side) の Claude
        S1, S2, S3 = (f"session:01a2{c * 4}-0000-7000-8000-00000000000{c}" for c in "123")
        SHELL, OTHER, SIDE = (f"block:01a2{c * 4}-0000-7000-8000-00000000000{c}" for c in "456")
        NEW = "block:01a2eeee-0000-7000-8000-00000000000e"
        wj(tmp / "top.json", {"sessions": [{"session_id": S1, "label": "s1", "blocks": [SHELL, BLOCK_A]}, {"session_id": S3, "label": "rmv-side", "blocks": [SIDE]},
                                           {"session_id": S2, "label": "s2", "blocks": [OTHER]}]})
        wj(blocks / f"{SHELL}.json", {"foreground": {"pid": 77, "name": "zsh", "cwd": "/x/home"}})
        claude_in(BLOCK_A, 4242, SID_A, cwd="/x/repo"); claude_in(OTHER, 4343, SID_PLAIN, cwd="/x/other"); claude_in(SIDE, 4444, SID_NEW, cwd="/x/side")
        herdr_made = lambda: [a for a in map(json.loads, herdrlog.read_text().splitlines()) if a[:2] in (["pane", "split"], ["agent", "start"], ["workspace", "create"], ["pane", "run"])]
        windows = lambda: [c["args"][c["args"].index("window"):] for c in calls() if "window" in c["args"]]
        new_cmd = lambda cwd, sess: ["window", "new", cwd.rsplit("/", 1)[1], "-s", sess, "--focus=false", "-c", cwd, "--interactive", "--json", "--", "/bin/zsh", "-c", "claude"]

        herdrlog.write_text(""); rexlog.write_text("")
        st1, _ = post("/new", {"cwd": "/x/repo"})
        plain_new = herdr_made()
        herdrlog.write_text("")
        st2, _ = post("/new", {"cwd": "/x/repo", "near": "term_x__w1-p1"})
        check("＋ 例 4. 送り先が無い時と herdr の会話の時は、今どおり herdr の pane に起こし、Rex には起こさない",
              st1 == 200 and st2 == 200 and plain_new and len(herdr_made()) == len(plain_new) and not windows(), [st1, st2, plain_new, herdr_made(), windows()])

        herdrlog.write_text(""); rexlog.write_text("")
        st, body = post("/new", {"cwd": "/x/repo", "near": f"rex_{UUID_A}"})
        check("＋ 例 1. 送り先が Rex の会話の時は、その block と同じ session に裏の window で起こし、herdr には起こさない",
              st == 200 and json.loads(body).get("mode") == "rex" and json.loads(body).get("handle") == NEW and windows() == [new_cmd("/x/repo", S1)] and not herdr_made(), [st, body, windows(), herdr_made()])
        check("＋ 例 1. 送り先の記録の Rex server (-S) で起こす", [c["args"][c["args"].index("-S") + 1] for c in calls() if "window" in c["args"]] == [REX_SOCK], calls())
        hook("session-wait.py", {"source": "startup", "session_id": SID_NEW, "cwd": "/x/repo", "transcript_path": tp}, {**REX_ENV, "REX_BLOCK": NEW})
        w_new = row(f"asking-rex_{NEW[6:]}.md")
        check("＋ 例 1. 起きた会話は一覧に待機中で出る", w_new is not None and (w_new.get("asking") or {}).get("waiting") is True, w_new)
        (state / "prompt" / f"rex_{NEW[6:]}.json").unlink(missing_ok=True)

        (tmp / "rex-down").touch(); herdrlog.write_text("")
        st, body = post("/new", {"cwd": "/x/repo", "near": f"rex_{UUID_A}"})
        check("＋ 例 3. Rex が終了している時は『Rex が動いていない。Rex を開いてから ＋ を押す』と出し、herdr には何も起こさない",
              st == 500 and body == "Rex が動いていない。Rex を開いてから ＋ を押す" and not herdr_made(), [st, body, herdr_made()])
        (tmp / "rex-down").unlink()

        def wt():
            try:
                with urlopen(f"{own}/worktrees", timeout=10) as r: return r.status, json.loads(r.read())
            except HTTPError as e:
                return e.code, e.read().decode()
        (tmp / "orca-down").touch(); herdrlog.write_text(""); rexlog.write_text("")
        got = wt(); st, body = post("/new", {"cwd": "/x/repo"})
        check("＋ Orca だけ止まっている時は、Rex に Claude が居ても一覧は herdr の pane のフォルダで、herdr に起こす",
              got[0] == 200 and "/x/repo" in got[1] and "/x/other" not in got[1] and st == 200 and json.loads(body).get("mode") == "herdr" and herdr_made() and not windows(),
              [got, st, body, herdr_made(), windows()])
        (tmp / "herdr-down").touch(); rexlog.write_text("")
        got = wt()
        check("＋ 例 2. herdr も Orca も止まっている時、＋ の一覧は Rex で Claude が動いている block のフォルダ (shell・サイドチャットは入れない)", got == (200, ["/x/repo", "/x/other"]), got)
        st, body = post("/new", {"cwd": "/x/other"})
        check("＋ 例 2. 選ぶと、そのフォルダの Claude の block と同じ session に起こす", st == 200 and windows() == [new_cmd("/x/other", S2)], [st, body, windows()])
        st, _ = post("/new", {"cwd": "/x/home"})
        check("＋ 例 2. 一覧に無いフォルダ (shell の block のフォルダ) には起こさない", st == 403 and len(windows()) == 1, [st, windows()])
        for b in (BLOCK_A, OTHER): wj(blocks / f"{b}.json", {"foreground": {"pid": 77, "name": "zsh", "cwd": "/x/repo"}})
        st, body = wt()
        check("＋ 例 2. Rex に Claude が 1 つも無い時は一覧を開かず理由を出す", st == 502 and body == "Rex で動いている Claude が無い。herdr か Orca を開くか、Rex で Claude を 1 つ起こしてから ＋ を押す", [st, body])
        for f in ("orca-down", "herdr-down", "top.json"): (tmp / f).unlink()
        for b in (SHELL, OTHER, SIDE): (blocks / f"{b}.json").unlink()
        claude_in(BLOCK_A, 4242, SID_A)

        # 例 1・2: Rex で /clear した直後。新しい会話は一覧に待機中で出て送れる。前の会話の返事の行は今どおり stale で断る
        rec(sessionId=SID_NEW)
        hook("session-wait.py", {"source": "clear", "session_id": SID_NEW, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)
        wait_row = row(f"asking-rex_{UUID_A}.md")
        check("例 1. /clear の直後、新しい会話が一覧に待機中で出て、送れる (terminal・live true)",
              wait_row is not None and (wait_row.get("asking") or {}).get("waiting") is True and wait_row["terminal"] is True and wait_row["live"] is True and wait_row["session"] == f"rex_{UUID_A}", wait_row)
        rexlog.write_text("")
        st, body = post("/send", {"name": f"asking-rex_{UUID_A}.md", "text": "最初の依頼", "focus": False})
        check("例 1. 待機中の行から送ると、Rex の block に本文と enter を打つ", st == 200 and typed() == ["最初の依頼", ["enter"]], [st, body, typed()])
        rexlog.write_text("")
        st, body = post("/send", {"name": reply, "text": "前の会話への赤ペン", "focus": False})
        check("例 2. /clear の前の会話の返事の行からは、今どおり『別の会話が開かれている』で断り、打たない", st == 409 and "別の会話" in body and not typed(), [st, body, typed()])
        (state / "prompt" / f"rex_{UUID_A}.json").unlink(missing_ok=True); rec()

        rexlog.write_text("")
        st, body = post("/send", {"name": f"asking-{SID_PLAIN}.md", "text": "目印なしへ", "focus": False})
        check("目印なし: 依頼の仮の行への /send は今と同じ 409 entry has no terminal", st == 409 and "entry has no terminal" in body, [st, body])
        check("目印なし: 偽 rex は 1 回も呼ばれない", calls() == [], calls())
    finally:
        srv.terminate(); srv.wait()
    print(f"checked {cases} cases ({fails} failed)")
    sys.exit(1 if fails else 0)
PY
