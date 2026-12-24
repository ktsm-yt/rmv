#!/usr/bin/env bash
# 写真つき送信の列 (クリップボードは 1 つなので 1 件ずつ貼る): 待つ間に端末の会話が替わったら打たない / 返らない命令 1 件が後の送信を止め続けない。
# 端末・osascript・pbcopy・pbpaste・ps は偽物。本物の端末とクリップボードには触らない。写真をクリップボードに載せるのは Mac だけなので、どの OS で流しても Mac の道にする。
# 実行: bash test/photo-queue.test.sh   (bun と python3 が要る)。RMV_DIR=<path> で試す版を差し替えられる
set -eu
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}" exec python3 - <<'PY'
import json, os, signal, socket, subprocess, sys, tempfile, threading, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(tempfile.mkdtemp())
FAKE = r'''#!/usr/bin/env python3
import json, os, re, subprocess, sys, time
from pathlib import Path
a, d, me = sys.argv[1:], Path(os.environ["HOME"]), Path(sys.argv[0]).name
PIDS = {"101": "term_alpha", "102": "term_beta"}
def once(name):  # 最初の 1 回だけ
    try: (d / name).rename(d / (name + ".used")); return True
    except FileNotFoundError: return False
def hang(name):  # 返らない命令。孫も出力の口を開けたままにする
    if once("hang-" + name): (d / "paused").touch(); subprocess.run(["sleep", "20"])
out = lambda **kw: print(json.dumps(dict(result=kw)))
if me == "ps":
    print("\n".join(p + " claude" for p in PIDS) if a[0] == "-axo" else "claude ORCA_TERMINAL_HANDLE=" + PIDS.get(a[-1], ""))
elif me == "pbpaste": hang("paste"); print((d / "clip").read_text(), end="")
elif me == "pbcopy": hang("copy"); (d / "clip").write_text(sys.stdin.read())
elif me == "osascript" and a[1] == "clipboard info": hang("info"); print("utf8" if (d / "clip").read_text() == "元の字" else "PNGf")
elif me == "osascript":
    hang("set")
    (d / "clip").write_text(re.search('POSIX file "([^"]+)"', a[1])[1])
    if once("hold"):
        (d / "paused").touch()
        while not (d / "resume").exists(): time.sleep(.02)
elif a[:2] == ["terminal", "list"]:
    out(terminals=[dict(handle=h, connected=True, writable=True, worktreePath="/x/" + h) for h in PIDS.values()])
elif a[:2] == ["orchestration", "worker-list"]: out(workers=[])
else:
    h = a[a.index("--terminal") + 1]; box = d / ("box-" + h)
    text = box.read_text() if box.exists() else ""
    if a[1] == "read":
        shown = re.sub(r"<[^>]*>", "[Image #1]", text)
        out(terminal=dict(draft=shown, source="screen", tail=["────", "❯ " + shown, "────"]))
    else:
        key = a[a.index("--text") + 1]
        if key == "\r":
            if text: (d / "sent").open("a").write(json.dumps([h, text]) + "\n")
            box.write_text("")
        else: box.write_text(text + ("<" + Path((d / "clip").read_text()).name + ">" if key == "\x16" else key))
        out(ok=True)
'''
A, B = "1700000000001-0000000a.png", "1700000000002-0000000b.png"

def run(hang=None, change=None):
    """1 件目 (alpha) の途中で 2 件目 (beta) を送る。→ 1 件目の結果, 2 件目の結果, 端末に届いた物, クリップボード"""
    d = Path(tempfile.mkdtemp(dir=ROOT)); state = d / "state"
    for x in ("state/history", "state/paste", "state/prompt", "sessions", "bin", "none"): (d / x).mkdir(parents=True)
    for x in ("orca", "osascript", "pbcopy", "pbpaste", "ps"):
        (d / "bin" / x).write_text(FAKE); (d / "bin" / x).chmod(0o755)
    (d / "clip").write_text("元の字")
    (d / ("hang-" + hang if hang else "hold")).touch()
    record = lambda pid, sid: (d / f"sessions/{pid}.json").write_text(json.dumps(dict(pid=pid, sessionId=sid, kind="interactive", status="idle")))
    names = {}
    for i, (pid, name) in enumerate(((101, "alpha"), (102, "beta"))):
        t = datetime.now().astimezone() - timedelta(minutes=3 - i)
        names[name] = t.strftime("%Y%m%dT%H%M%S000-") + name + ".md"
        (state / "history" / names[name]).write_text("返事")
        (state / "history" / names[name]).with_suffix(".json").write_text(json.dumps(dict(
            name=names[name], terminal="term_" + name, session_id="s-" + name, cwd="/x/term_" + name, ts=t.isoformat(timespec="seconds"))))
        record(pid, "s-" + name)
    for x in (A, B): (state / "paste" / x).write_bytes(b"png")
    with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    env = {k: v for k, v in os.environ.items() if not k.startswith(("RMV_", "HERDR_", "ORCA_"))}
    env.update(HOME=str(d), CODEX_HOME=str(d / "none"), RMV_STATE_DIR=str(state), RMV_PORT=str(port), RMV_LIVE_TTL_MS="0", RMV_ENTER_WAIT_MS="300",
               RMV_CLIP_TIMEOUT_MS="700" if hang else "10000", RMV_SESSIONS_DIR=str(d / "sessions"), RMV_PROJECTS_DIR=str(d / "none"), RMV_ORCA_BOTS_DIR=str(d / "none"), RMV_CC_SETTINGS=str(d / "none.json"),
               RMV_PLATFORM="darwin", RMV_HERDR_BIN="/usr/bin/false", RMV_CODEX_BIN="/usr/bin/false", RMV_REX_BIN="/usr/bin/false",
               **{f"RMV_{k}_BIN": str(d / "bin" / k.lower()) for k in ("ORCA", "OSASCRIPT", "PBCOPY", "PBPASTE", "PS")})
    server = subprocess.Popen(["bun", os.environ["RMV_DIR"] + "/server.ts"], env=env, stdout=(d / "log").open("w"), stderr=subprocess.STDOUT)
    def send(name, text, photo):
        req = urllib.request.Request(base + "/send", json.dumps(dict(name=names[name], text=text, images=[str(state / "paste" / photo)], focus=False)).encode(),
                                     {"content-type": "application/json", "origin": base})
        try:
            with urllib.request.urlopen(req, timeout=10) as r: return r.status, "", ""
        except urllib.error.HTTPError as e: return e.code, e.headers.get("X-Rmv-Moved") or "", e.read().decode()
        except Exception as e: return 0, "", type(e).__name__
    def until(ok, what):
        end = time.time() + 15
        while not ok():
            assert time.time() < end, what
            time.sleep(.03)
    def up():
        with socket.socket() as s: return s.connect_ex(("127.0.0.1", port)) == 0
    try:
        until(up, "server が起きない")
        with ThreadPoolExecutor(2) as pool:
            first = pool.submit(send, "alpha", "一", A)
            until((d / "paused").exists, "1 件目が貼る所まで来ない")
            second = pool.submit(send, "beta", "二", B)
            if not hang:
                time.sleep(1)  # 2 件目が列に入るのを待つ
                if change == "moved": record(102, "s-next")
                if change == "unreadable": (d / "sessions/102.json").write_text("{")
                (d / "resume").touch()
            got = first.result(), second.result()
        sent = [json.loads(x) for x in (d / "sent").read_text().splitlines()] if (d / "sent").exists() else []
        left = [x.name for x in d.glob("box-*") if x.read_text()]
        return *got, sorted(sent), (d / "clip").read_text(), left
    finally:
        (d / "resume").touch()
        server.send_signal(signal.SIGTERM); server.wait(timeout=10)

to_a, to_b = ["term_alpha", f"<{A}>一"], ["term_beta", f"<{B}>二"]
MOVED = (409, "1", "元の会話への送信を止めました。 端末の会話が替わりました。")
def moved(a, b, sent, clip, left): return a[0] == 200 and b == MOVED and sent == [to_a] and clip == "元の字" and not left
def both(a, b, sent, clip, left): return a[0] == b[0] == 200 and sent == [to_a, to_b] and clip == "元の字" and not left
def stuck(a, b, sent, clip, left): return a[0] == 502 and "返らない" in a[2] and b[0] == 200 and sent == [to_b] and clip == "元の字" and not left
def passed(a, b, sent, clip, left): return a[0] == b[0] == 200 and sent == [to_a, to_b] and not left  # 退避・復元の命令が返らない時は、写真は両方届く (元の字は戻せない)
CASES = [
    ("待つ間に会話が替わった 2 件目は打たず 409、1 件目は届く", moved, dict(change="moved")),
    ("会話が替わらない同時の 2 件は、それぞれの会話に自分の写真と字が届く", both, {}),
    ("待つ間に会話の記録を読めなくなった 2 件目は、今までどおり送る", both, dict(change="unreadable")),
    ("写真を載せる命令が返らない: 1 件目は理由つきで止まり、2 件目は届き、クリップボードが戻る", stuck, dict(hang="set")),
    ("クリップボードの種類を見る命令が返らなくても 2 件とも届く", passed, dict(hang="info")),
    ("クリップボードの字を控える命令が返らなくても 2 件とも届く", passed, dict(hang="paste")),
    ("クリップボードを戻す命令が返らなくても 2 件とも届く", passed, dict(hang="copy")),
]
def case(c):
    label, ok, kw = c
    try: got = run(**kw)
    except Exception as e: return False, label, repr(e)
    return ok(*got), label, got
with ThreadPoolExecutor(4) as pool: results = list(pool.map(case, CASES))
for ok, label, got in results: print("ok  " if ok else "FAIL", label, "" if ok else got)
bad = sum(not r[0] for r in results)
print(f"checked {len(results)} cases ({bad} failed)")
sys.exit(1 if bad or not results else 0)
PY
