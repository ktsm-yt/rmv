#!/usr/bin/env bash
# R-016 回答ボタン: Rex の会話が質問 (AskUserQuestion) か計画の承認 (ExitPlanMode) で止まった時、/history の行に perm.ask (問いと選択肢) が出て、
# POST /answer が、打つ直前に Rex の画面を読んで同じ質問・選択肢の時だけ番号を 1 字打つ (Enter なし)。違う・読めない時は何も打たない。
# 画面は test/rex-ask-screens の写し (Claude Code 2.1.346)。rex・ps・orca・herdr は偽物。RMV_SERVER / RMV_HOOKS で旧版を指定すると対照試験になる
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
from urllib.error import HTTPError
from urllib.request import Request, urlopen

root = Path(sys.argv[1])
server = os.environ.get("RMV_SERVER", str(root / "server.ts"))
hooks = Path(os.environ.get("RMV_HOOKS", str(root / "hooks")))
screens = root / "test" / "rex-ask-screens"
UUID = "01a2aaaa-0000-7000-8000-00000000000a"
BLOCK, KEY = f"block:{UUID}", f"rex_{UUID}"
REX_SOCK = "unix:///tmp/rex-test/server.sock"
SID = "aaaaaaaa-1111-4111-8111-111111111111"
CHANGED = "Rex 側の質問が変わりました。Rex の画面で回答してください"
UNREAD = "unverified: Rex の画面が読めない。Rex の画面で回答してください"
COLORS, PLAN = ["赤", "青", "緑"], ["Yes, and use auto mode", "Yes, manually approve edits"]
fails, cases = 0, 0


def check(name, ok, detail=""):
    global fails, cases
    cases += 1
    if not ok:
        fails += 1
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" ({detail})"), flush=True)


with tempfile.TemporaryDirectory(prefix="rmv-rex-ask-") as tmp:
    tmp = Path(tmp)
    state, sessions, blocks = tmp / "state", tmp / "sessions", tmp / "blocks"
    for d in (state / "history", state / "prompt", state / "perm", sessions, blocks, tmp / "psp"):
        d.mkdir(parents=True)
    rexlog = tmp / "rex.log"
    # 偽 rex: 呼ばれた引数と標準入力を rex.log に 1 行ずつ。block の process は blocks/<block>.json (無ければ exit 3)、capture は screen の中身 (capture-fail で exit 1)。rex-down で全部 exit 1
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
block = argv[argv.index("-b") + 1] if "-b" in argv else ""
fb = d / "blocks" / (block + ".json")
if not fb.exists():
    print(f"Error: block {block} not found", file=sys.stderr); sys.exit(3)
if "process" in argv:
    print(fb.read_text()); sys.exit(0)
if "capture" in argv:
    if (d / "capture-fail").exists(): print("Error: capture failed", file=sys.stderr); sys.exit(1)
    sw = d / "swap-id"  # 画面を読む間に記録が次の待ちに替わった形: 中身の path の記録の id を替える
    if sw.exists(): p = Path(sw.read_text()); p.write_text(json.dumps({**json.loads(p.read_text()), "id": "next"})); sw.unlink()
    print((d / "screen").read_text() if (d / "screen").exists() else ""); sys.exit(0)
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

    def wj(p, v):
        Path(p).write_text(json.dumps(v, ensure_ascii=False))

    def rj(p):
        return json.loads(Path(p).read_text())

    base = {k: v for k, v in os.environ.items() if not k.startswith(("ORCA_", "HERDR_", "REX_", "RMV_", "RMX_", "CLAUDE_"))}
    base.update({"HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_SESSIONS_DIR": str(sessions), "RMV_ORCA_BOTS_DIR": str(tmp / "bots"),
                 "RMV_HERDR_BIN": str(tmp / "herdr"), "RMV_ORCA_BIN": str(tmp / "orca"), "RMV_PS_BIN": str(tmp / "ps"), "RMV_REX_BIN": str(tmp / "rex")})
    REX_ENV = {"REX_BLOCK": BLOCK, "REX_SERVER": REX_SOCK, "TERM_PROGRAM": "rex"}
    tp = str(tmp / "projects" / "-x-repo" / f"{SID}.jsonl")
    PERM = state / "perm" / f"{KEY}.json"

    def hook(name, data, extra=None):
        subprocess.run([sys.executable, str(hooks / name)], input=json.dumps(data), text=True, env={**base, **(extra or {})}, check=True)

    def ask(tool, tool_input, extra=None):
        hook("perm-state.py", {"hook_event_name": "PermissionRequest", "tool_name": tool, "tool_input": tool_input, "session_id": SID, "cwd": "/x/repo", "transcript_path": tp}, {**REX_ENV, **(extra or {})})

    def done(tool):
        hook("perm-state.py", {"hook_event_name": "PostToolUse", "tool_name": tool, "session_id": SID, "cwd": "/x/repo", "transcript_path": tp}, REX_ENV)

    def question(q="好きな色は？", labels=COLORS, **kw):
        return {"questions": [{"question": q, "header": "色", "options": [{"label": l, "description": l + "の説明"} for l in labels], "multiSelect": False, **kw}]}

    hook("stop-to-fragment.py", {"hook_event_name": "Stop", "session_id": SID, "cwd": "/x/repo", "transcript_path": tp, "last_assistant_message": "Rex の返事"}, REX_ENV)
    reply = next((state / "history").glob("*.md")).name
    wj(blocks / f"{BLOCK}.json", {"foreground": {"pid": 4242, "name": "2.1.346"}})
    (tmp / "psp" / "4242").write_text("claude")

    def rec(**kw):
        wj(sessions / "4242.json", {"pid": 4242, "sessionId": SID, **kw})

    def screen(name, edit=None):
        t = (screens / f"{name}.vt").read_text()
        (tmp / "screen").write_text(edit(t) if edit else t)

    # ---- hook: 記録の ask ----
    ask("AskUserQuestion", question())
    check("hook: Rex の質問の記録に ask (kind question・問い・選択肢の label) を書く", rj(PERM).get("ask") == {"kind": "question", "q": "好きな色は？", "choices": COLORS}, rj(PERM))
    for name, extra in (("herdr の pane", {"HERDR_ENV": "1", "HERDR_PANE_ID": "w9:p1"}), ("Orca の端末", {"ORCA_TERMINAL_HANDLE": "term_x"})):
        before = {p.name for p in (state / "perm").iterdir()}
        ask("AskUserQuestion", question(), extra)
        new = [rj(p) for p in (state / "perm").iterdir() if p.name not in before]
        check(f"例 5. {name} の質問の記録は今どおり (ask を書かない。行は今の許可ボタンのまま)", len(new) == 1 and "ask" not in new[0], new)
        for p in (state / "perm").iterdir():
            if p.name not in before:
                p.unlink()

    # ---- server ----
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    own = f"http://127.0.0.1:{port}"
    srv = subprocess.Popen(["bun", "run", server], env={**base, "RMV_PORT": str(port), "RMV_LIVE_TTL_MS": "0", "RMV_WT_TTL_MS": "0"}, stdout=open(tmp / "server.log", "w"), stderr=subprocess.STDOUT)
    try:
        for _ in range(100):
            try:
                urlopen(f"{own}/history", timeout=1); break
            except Exception:
                time.sleep(0.1)

        def post(path, body, origin=own):
            rexlog.write_text("")
            req = Request(f"{own}{path}", data=json.dumps(body).encode(), method="POST", headers={"origin": origin, "content-type": "application/json"})
            try:
                with urlopen(req, timeout=20) as r:
                    return r.status, r.read().decode()
            except HTTPError as e:
                return e.code, e.read().decode()

        def perm():
            return next((e for e in json.loads(urlopen(f"{own}/history", timeout=10).read()) if e["name"] == reply), {}).get("perm")

        def typed():
            cs = [json.loads(l) for l in rexlog.read_text().splitlines()] if rexlog.exists() else []
            return [c["stdin"] if c["stdin"] is not None else c["args"] for c in cs if "send" in c["args"] or "send-key" in c["args"]]

        def answer(n, choices, pid=None, origin=own, **kw):
            return post("/answer", {"session": KEY, "id": pid or rj(PERM)["id"], "n": n, "choices": choices, **kw}, origin)

        def refused(name, st, body, why=CHANGED):
            check(name + " → 409・何も打たない・断りの文", st == 409 and body == why and not typed(), [st, body, typed()])

        # 例 1
        ask("AskUserQuestion", question())
        rec(status="waiting", waitingFor="input needed")
        screen("ask")
        p = perm()
        check("例 1. 質問で止まった行に perm.ask (問いと選択肢 3 つ) が出る", (p or {}).get("ask") == {"kind": "question", "q": "好きな色は？", "choices": COLORS}, p)
        st, body = answer(2, COLORS)
        check("例 1. 2 番目を押すと 200 で `2` を 1 回だけ打つ (Enter なし)", st == 200 and typed() == ["2"], [st, body, typed()])
        done("AskUserQuestion")
        check("例 1. 答えた後 (PostToolUse) は行から質問が消える", perm() is None, perm())

        # 例 2
        ask("ExitPlanMode", {"plan": "# 計画\n1. hello.txt を作る\n", "planFilePath": "/tmp/demo/plan.md"})
        rec(status="waiting", waitingFor="permission prompt")
        screen("plan")
        p = perm()
        check("例 2. 計画の承認の行に perm.ask (計画の承認・自由に書く行を除いた選択肢 2 つ) が出る", (p or {}).get("ask") == {"kind": "plan", "choices": PLAN}, p)
        st, body = answer(1, PLAN)
        check("例 2. 1 番目を押すと 200 で `1` だけを打つ", st == 200 and typed() == ["1"], [st, body, typed()])
        screen("plan-named-rule")
        check("例 2. 一番下に会話の名前の罫線がある画面でも同じ選択肢", (perm() or {}).get("ask", {}).get("choices") == PLAN, perm())
        (tmp / "capture-fail").write_text("")
        check("例 2. 画面が読めない時は選択肢を出さない (choices null)", (perm() or {}).get("ask") == {"kind": "plan", "choices": None}, perm())
        st, body = answer(1, PLAN)
        refused("例 2. 画面が読めない時に押す", st, body, UNREAD)
        (tmp / "capture-fail").unlink()
        done("ExitPlanMode")

        # 例 3: 2 問・複数選べる・知らない鍵 (preview) → 選択肢を出さない、/answer は 409
        rec(status="waiting", waitingFor="input needed")
        screen("multi")
        two = question()
        two["questions"].append({"question": "季節は？", "header": "季節", "options": [{"label": "春"}, {"label": "秋"}], "multiSelect": False})
        preview = question()
        preview["questions"][0]["options"][0]["preview"] = "x"
        for name, ti in (("質問が 2 つ", two), ("複数選べる", question(multiSelect=True)), ("選択肢に知らない鍵 (preview)", preview)):
            ask("AskUserQuestion", ti)
            p = perm()
            check(f"例 3. {name}: 行に perm.ask は出るが選択肢は無い (choices null)", (p or {}).get("ask", {}).get("kind") == "question" and p["ask"].get("choices") is None, p)
            st, body = answer(1, COLORS)
            refused(f"例 3. {name} で押す", st, body)

        # 例 4: 違う質問に番号を送らない
        ask("AskUserQuestion", question())
        screen("ask")
        old = rj(PERM)["id"]
        done("AskUserQuestion")
        st, body = answer(2, COLORS, pid=old)
        refused("例 4ⓐ 端末で先に答えた (記録が消えた) 後に押す", st, body)
        ask("AskUserQuestion", question())
        rec(status="idle")
        st, body = answer(2, COLORS)
        refused("例 4ⓑ 端末で先に答えた (記録は残り、Rex は入力待ちでない) 後に押す", st, body)
        rec(status="waiting", waitingFor="input needed")
        screen("ask", lambda t: t.replace("好きな色は？", "好きな果物は？"))
        st, body = answer(2, COLORS)
        refused("例 4ⓒ 別の質問に替わった (記録は古いまま、画面が別の問い) 後に押す", st, body)
        screen("ask", lambda t: t.replace("青", "黄"))
        st, body = answer(2, COLORS)
        refused("例 4ⓒ' 画面の選択肢が別 (記録は古いまま) で押す", st, body)
        screen("ask")
        old = rj(PERM)["id"]
        ask("AskUserQuestion", question("好きな色は？", ["白", "黒"]))
        st, body = answer(2, COLORS, pid=old)
        refused("例 4ⓓ 別の質問に替わった (記録の id が新しい) 後に古い行で押す", st, body)
        ask("AskUserQuestion", question())
        st, body = answer(2, ["赤", "青"])
        refused("例 4 行に出していた選択肢が記録と違う", st, body)
        for name in ("ask-free-cursor", "ask-free-typed"):
            screen(name)
            st, body = answer(1, COLORS)
            refused(f"例 4ⓔ 質問の自由に書く行にカーソル ({name})", st, body)
        screen("ask", lambda t: t.replace("❯", " "))
        st, body = answer(2, COLORS)
        refused("例 4ⓔ カーソル (❯) が読めない画面", st, body)
        screen("ask")
        (tmp / "swap-id").write_text(str(PERM))
        st, body = answer(2, COLORS)
        refused("例 4ⓓ' 画面を読む間に記録が次の待ちに替わった", st, body)
        ask("AskUserQuestion", question())
        rec(status="waiting", waitingFor="permission prompt")
        ask("ExitPlanMode", {"plan": "x"})
        screen("plan-free-cursor")
        check("例 4ⓔ' 計画の承認の自由に書く行に字を打っても、行の選択肢は 2 つのまま", (perm() or {}).get("ask", {}).get("choices") == PLAN, perm())
        st, body = answer(1, PLAN)
        refused("例 4ⓔ' 計画の承認の自由に書く行にカーソル", st, body)
        screen("plan", lambda t: "\n".join(l for l in t.split("\n") if "shift+tab" not in l))
        st, body = answer(1, PLAN)
        refused("例 4ⓔ' 計画の承認の最後の番号が自由に書く行と確かめられない画面 (shift+tab の行が無い)", st, body)
        screen("plan")
        st, body = post("/approve", {"session": KEY, "id": rj(PERM)["id"]})
        check("例 4ⓕ 計画の承認の記録に /approve (許可ボタン・y) → 409 で打たない", st == 409 and not typed(), [st, body, typed()])
        rec(status="waiting", waitingFor="input needed")
        ask("AskUserQuestion", question())
        screen("ask")
        st, body = post("/approve", {"session": KEY, "id": rj(PERM)["id"]})
        check("例 4ⓕ 質問の記録に /approve → 409 で打たない", st == 409 and not typed(), [st, body, typed()])

        # 入口と読めない時
        st, body = answer(4, COLORS)
        refused("選択肢の数より大きい番号", st, body)
        st, body = answer(2, COLORS, origin="http://evil.test")
        check("ORIGINS の外からの /answer は 403 で打たない", st == 403 and not typed(), [st, body])
        for name, bad in (("n が 0", {"n": 0}), ("n が文字", {"n": "2"}), ("choices が無い", {"choices": None}), ("session が形の外", {"session": "../x"})):
            st, body = post("/answer", {"session": KEY, "id": rj(PERM)["id"], "n": 2, "choices": COLORS, **bad})
            check(f"/answer の入力が形の外 ({name}) → 400 で打たない", st == 400 and not typed(), [st, body])
        (tmp / "rex-down").write_text("")
        st, body = answer(2, COLORS)
        refused("Rex が答えない時に押す", st, body, UNREAD)
        (tmp / "rex-down").unlink()
        st, body = answer(2, COLORS)
        check("戻すと同じ押しで 200・`2`", st == 200 and typed() == ["2"], [st, body, typed()])
    finally:
        srv.terminate(); srv.wait()
    print(f"checked {cases} cases ({fails} failed)")
    if cases == 0:
        print("FAIL 流した項目が 0")
    sys.exit(1 if fails or not cases else 0)
PY
