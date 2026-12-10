#!/usr/bin/env bash
# 会話の表の突き合わせ (server.ts の compareTable): 今の一覧と、出来事の記録から作った表が、全部の行の種類で同じになるか。
# hook と peerReply で書いた記録・出来事の無い手書きの記録 (記録が始まる前の会話) を一時の置き場に置き、RMV_TABLE_COMPARE=1 で起こして差 0 を見る。
# 続けて出来事 1 行の値を書き換えて起こし直し、差が出るのを見る (比べが動いている証拠)。orca・herdr・rex・ps は偽物
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$A" <<'PY'
import datetime as dt, json, os, socket, subprocess, sys, tempfile, time
from pathlib import Path
from urllib.request import urlopen
root = Path(sys.argv[1]); fails = 0; checked = 0
def check(name, got, want):
    global checked, fails; checked += 1; ok = got == want; fails += not ok
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" (want {want}, got {got})"), flush=True)
def uid(n): return f"{n:08d}-1111-4111-8111-111111111111"
def ago(minutes): return (dt.datetime.now().astimezone() - dt.timedelta(minutes=minutes)).isoformat(timespec="seconds")
REX = "block:01a2aaaa-0000-7000-8000-00000000000a"
with tempfile.TemporaryDirectory(prefix="rmv-table-") as tmp:
    tmp = Path(tmp); state = tmp / "state"
    for d in ("history", "prompt", "perm", "bg"): (state / d).mkdir(parents=True)
    def tool(name, out):  # 引数の頭の 2 語 → 返す文字。無い物は exit 1
        (tmp / name).write_text(f"#!{sys.executable}\nimport sys\nout = {out!r}\nk = [k for k in out if k in ' '.join(sys.argv[1:])]\nprint(out[k[0]]) if k else sys.exit(1)\n"); (tmp / name).chmod(0o700)
    pane = lambda n, status: {"pane_id": f"wS:p{n}", "agent": "claude", "agent_status": status, "terminal_title": f"pane {n}", "tab_id": "wS:t1"}
    tool("herdr", {"agent list": json.dumps({"result": {"agents": [pane(1, "working"), pane(2, "blocked"), pane(3, "idle"), pane(4, "idle"), pane(7, "idle"), pane(8, "idle")]}}),
                   "pane list": json.dumps({"result": {"panes": [{"pane_id": "wS:p4", "label": "reviewer"}]}}), "pane get": json.dumps({"result": {"pane": {"label": "reviewer", "tab_id": "wS:t1"}}})})
    term = lambda h: {"handle": h, "connected": True, "writable": True, "worktreePath": "/w/tree", "title": f"title {h}", "lastOutputAt": 5}
    note = lambda t, seq: {"type": t, "sequence": seq}
    tool("orca", {"terminal list": json.dumps({"result": {"terminals": [term("term_a"), term("term_b"), term("term_w")]}}),
                  "worker-list": json.dumps({"ok": True, "result": {"workers": [{"dispatchId": f"ctx_{h}", "agentTerminalHandle": h, "resource": {"terminalHandle": h, "ownershipState": "owned"}} for h in ("term_w", "structworker_a")]}})})
    tool("rex", {"process": json.dumps({"foreground": {"pid": 900}})})
    procs = {800: "term_a", 801: "term_b", 802: "term_w", 803: "structworker_a", 900: ""}
    (tmp / "ps").write_text(f"#!{sys.executable}\nimport sys\nprocs = {procs!r}\na = sys.argv[1:]\ncmd = lambda p: '/x/claude --output-format stream-json' if procs[p].startswith('struct') else 'claude'\n"
        "if '-p' in a:\n    p = int(a[a.index('-p') + 1])\n    print(cmd(p) + (' ORCA_TERMINAL_HANDLE=' + procs[p] if procs[p] else ''))\nelse:\n    print('\\n'.join(f'{p} {cmd(p)}' for p in procs if p != 900))\n"); (tmp / "ps").chmod(0o700)
    (tmp / "sessions").mkdir(); (tmp / "sessions/900.json").write_text(json.dumps({"pid": 900, "sessionId": uid(30), "status": "waiting", "waitingFor": "permission prompt"}))
    (state / "config.json").write_text(json.dumps({"mainBots": ["Desk"], "workerLabels": ["reviewer"], "peers": [{"name": "fake", "tokenEnv": "RMV_PEER_TOKEN_FAKE", "send": ["/usr/bin/true"]}]}))
    base_env = {"PATH": os.environ["PATH"], "HOME": str(tmp), "RMV_STATE_DIR": str(state), "RMV_SESSIONS_DIR": str(tmp / "sessions"), "RMV_ORCA_BOTS_DIR": str(tmp / "bots"),
                "RMV_HERDR_BIN": str(tmp / "herdr"), "RMV_ORCA_BIN": str(tmp / "orca"), "RMV_REX_BIN": str(tmp / "rex"), "RMV_PS_BIN": str(tmp / "ps"), "RMV_PEER_TOKEN_FAKE": "t"}

    # 1. 記録が始まる前の会話: 今のファイルだけを手で書く (出来事は無い)。時刻は古い物から
    def old(n, sid, minutes, text="前の返事", **kw):
        name = (dt.datetime.now() - dt.timedelta(minutes=minutes)).strftime("%Y%m%dT%H%M%S000") + f"-{n:08d}"
        (state / "history" / f"{name}.md").write_text(text)
        if kw.pop("meta", True): (state / "history" / f"{name}.json").write_text(json.dumps({"ts": ago(minutes), "cwd": "/w/old", "session_id": sid, "terminal": None, "herdr_pane": None, "prompt": f"依頼 {n}", "name": f"{name}.md", **kw}))
    def put(kind, key, minutes, **kw): (state / kind / f"{key}.json").write_text(json.dumps({"ts": ago(minutes), "cwd": "/w/old", "terminal": None, "herdr_pane": None, **kw}))
    old(1, uid(1), 300, meta=False)                                              # .json の無い返事
    old(2, uid(2), 290)                                                          # 端末の外
    old(3, uid(3), 280, terminal="term_a"); old(4, uid(4), 270, terminal="term_a")  # 同じ端末の前の会話
    old(5, uid(5), 260, terminal="term_z", herdr_pane="wS:p1")                   # 同じ pane を別の端末から起こし直した前
    old(6, uid(10), 250, herdr_pane="wS:p9", prompt=None)                        # 今は wS:p1 で開いている会話の、前の pane の返事 (寄せる)
    old(7, uid(7), 240, herdr_pane="wS:p1", herdr_socket=str(tmp / "sessions/gone/herdr.sock"))  # 止めた名前付き session
    old(8, uid(8), 230, agent_kind="codex"); old(9, uid(9), 220, session_id=None, peer={"name": "fake", "chat": "c0"})
    old(11, uid(11), 210, orca_bot={"id": uid(91), "name": "Helper", "chat": uid(92)}); old(12, uid(12), 200, orca_bot={"id": uid(93), "name": "Desk", "chat": uid(94)})
    old(13, uid(13), 190, terminal="structworker_a", text="本文\n\n話題: 作業\n終了: OK")
    put("prompt", "structworker_b", 20, terminal="structworker_b", session_id=uid(14), prompt="作業役の依頼")
    put("perm", "structworker_a", 45, terminal="structworker_a", session_id=uid(13), id="p-w", tool="Bash", detail="make")  # 30 分を過ぎても claude が居るので有効
    put("prompt", "herdr__wS-p2", 50, herdr_pane="wS:p2", session_id=uid(15), prompt="長い依頼")                              # 依頼は期限切れ。許可待ちで行が残る
    put("perm", "herdr__wS-p2", 40, herdr_pane="wS:p2", session_id=uid(15), id="p-h", tool="Bash", detail="npm test")
    put("perm", "term_gone", 40, terminal="term_gone", session_id=uid(16), id="p-x", tool="Bash", detail="ls")              # 期限切れ
    put("bg", "term_a", 10, session_id=uid(20), tasks=[{"type": "shell", "description": "待つ"}])
    put("bg", "term_b", 10, session_id=uid(99), tasks=[{"type": "shell"}])                                                   # 別の会話の物
    put("prompt", "herdr__wS-p8", 5, herdr_pane="wS:p3", session_id=uid(17), prompt="鍵と中身が違う")

    # 2. hook と peerReply で書く (今のファイルと出来事の両方が残る)
    def run(cmd, env, stdin=""):
        p = subprocess.run(cmd, input=stdin, text=True, capture_output=True, env={**base_env, **env}, timeout=60)
        if p.returncode: raise SystemExit(f"{cmd[:2]}: {p.stderr}")
    def hook(name, env, sid, **data): run([sys.executable, str(root / "hooks" / f"{name}.py")], env, json.dumps({"session_id": sid, "cwd": "/w/app", "transcript_path": str(data.pop("talk", tmp / "none.jsonl")), **data}))
    def start(env, sid): hook("session-wait", env, sid, source="startup")
    def ask(env, sid, text, **kw): hook("prompt-state", env, sid, prompt=text, **kw)
    def perm(env, sid, cmd): hook("perm-state", env, sid, hook_event_name="PermissionRequest", tool_name="Bash", tool_input={"command": cmd})
    def reply(env, sid, text, tasks=(), **kw): hook("stop-to-fragment", env, sid, hook_event_name="Stop", last_assistant_message=text, background_tasks=list(tasks), **kw)
    def sub(env, sid): hook("stop-to-fragment", env, sid, hook_event_name="SubagentStop", agent_id="ag1", agent_type="Explore", last_assistant_message="調べた")
    H = lambda n: {"HERDR_ENV": "1", "HERDR_PANE_ID": f"wS:p{n}", "ORCA_TERMINAL_HANDLE": "term_h"}
    T = lambda h: {"ORCA_TERMINAL_HANDLE": h}
    R = {"REX_BLOCK": REX}
    def bot(name, n):
        home = tmp / "bots" / name; home.mkdir(parents=True, exist_ok=True); (home / "bot.json").write_text(json.dumps({"id": uid(n), "name": name.capitalize()}))
        talk = tmp / "projects" / "".join(c if c.isascii() and c.isalnum() else "-" for c in str(home)) / "a.jsonl"; talk.parent.mkdir(parents=True, exist_ok=True); talk.write_text("{}\n")
        return {"ORCA_STRUCTURED_SESSION": "1", "ORCA_AGENT_SESSION_ID": uid(n + 1)}, {"talk": talk}
    bg = [{"id": "t1", "type": "shell", "status": "running", "description": "試験を待つ"}]
    ask(H(1), uid(10), "直して"); sub(H(1), uid(10)); reply(H(1), uid(10), "直した\n\n終了: OK", bg); perm(H(1), uid(10), "git push")
    ask(H(4), uid(18), "見て"); reply(H(4), uid(18), "見た"); ask(H(4), uid(18), "もう一度")      # ワーカーの pane。返事の後の依頼 (next)
    start(H(3), uid(19))                                                                       # 起動した直後
    ask(T("term_a"), uid(20), "作って"); reply(T("term_a"), uid(20), "作った", bg)
    ask(T("term_b"), uid(21), "返事のまだ無い依頼"); perm(T("term_b"), uid(21), "rm x")
    ask(T("term_w"), uid(22), "作業"); reply(T("term_w"), uid(22), "済んだ"); ask(T("structworker_a"), uid(13), "続き")
    reply({}, uid(23), "端末の外の返事"); ask({}, uid(24), "端末の外の依頼")
    ask(R, uid(30), "Rex で"); reply(R, uid(30), "Rex の返事"); perm(R, uid(30), "git status")
    for name, n in (("helper", 91), ("desk", 93)):
        env, talk = bot(name, n); ask(env, uid(n + 100), "Bot へ", **talk); reply(env, uid(n + 100), "Bot から", **talk); perm(env, uid(n + 100), "ls"); ask(env, uid(n + 200), "次の会話", **talk)
    rollout = tmp / "rollout.jsonl"; rollout.write_text(json.dumps({"type": "session_meta", "payload": {"id": uid(40), "source": "cli"}}) + "\n")
    hook("codex-stop", {}, uid(40), talk=rollout, hook_event_name="Stop", last_assistant_message="codex の返事")
    run(["bun", "-e", f"import {{ peerReply }} from {json.dumps(str(root / 'peer-generic.ts'))}; const r = await peerReply(new Request('http://x/', {{ method: 'POST', headers: {{ 'x-rmv-token': 't' }}, body: JSON.stringify({{ id: 'r1', chat: 'c1', text: '相手の返事' }}) }}), 'fake'); if (!r.ok) throw r.status;"], {})
    (state / "side-sids.txt").write_text(uid(18) + "\n")

    # 3. 起こして、比べた結果 (state/table-compare.json) を待つ
    def compare(env={"RMV_TABLE_COMPARE": "1"}, want=1):
        with socket.socket() as l: l.bind(("127.0.0.1", 0)); port = l.getsockname()[1]
        p = subprocess.Popen(["bun", "run", str(root / "server.ts")], stdout=subprocess.DEVNULL, stderr=sys.stderr, env={**base_env, "RMV_PORT": str(port), **env}); out = state / "table-compare.json"
        try:
            rows, end = [], time.monotonic() + 30
            while time.monotonic() < end:
                try: rows = json.load(urlopen(f"http://127.0.0.1:{port}/history", timeout=15))
                except OSError: pass
                r = json.loads(out.read_text()) if out.exists() else {}
                if r.get("compared", 0) >= want or (not env and rows): break
                time.sleep(.2)
            return r, rows
        finally: p.terminate(); p.wait(5)
    r, rows = compare({}); time.sleep(.5)
    check("設定が無ければ比べない (記録もできない)", (r, (state / "table-compare.json").exists()), ({}, False))
    r, _ = compare(); raw = (state / "table-compare.json").read_text()
    check("差 0・失敗 0・読めない行 0・穴 0", (r["diffs"], r["failed"], r["badLines"], {k: v["max"] for k, v in r["holes"].items()}), ([], 0, 0, {"history": 0, "prompt": 0, "perm": 0, "bg": 0}))
    want = {"herdr/reply", "herdr/subagent", "herdr/asking", "orca/reply", "orca/asking", "worker/reply", "worker/asking", "rex/reply", "none/reply", "none/asking", "bot/reply", "bot/asking", "main-bot/reply", "codex/reply", "peer/reply", "+perm", "+bg", "+side"}
    check("全部の行の種類を見た", sorted(want - set(r["seen"])), [])
    check("記録に会話の ID・名前・フォルダ名・本文が入らない", [w for w in ("1111", "term_", "wS", "/w/", "Helper", "Desk", "fake", "返事", "依頼", "2026" + "T") if w in raw], [])

    # 4. 対照: 出来事 1 行の題を書き換えて起こし直すと、差が出る
    day = next((state / "events").glob("*.jsonl")); text = day.read_text(); line = next(l for l in text.splitlines() if '"直した' in l or ('"kind": "reply"' in l and uid(10) in l and '"sub": null' in l))
    day.write_text(text.replace(line, json.dumps({**json.loads(line), "prompt": None}, ensure_ascii=False)))
    again, _ = compare(want=r["compared"] + 1)
    check("出来事を壊すと差が出る (起動し直しても数は続き)", ([(d["row"], d["field"], d["old"], d["new"]) for d in again["diffs"] if d["field"] == "prompt"], again["started"] == r["started"]), ([("herdr/reply", "prompt", "string", "null")], True))
    if fails: print(json.dumps({k: again[k] for k in ("seen", "diffs", "held", "failed")}, ensure_ascii=False, indent=1))
print(f"checked {checked} cases ({fails} failed)")
sys.exit(1 if fails else 0)
PY
