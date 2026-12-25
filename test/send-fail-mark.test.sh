#!/usr/bin/env bash
# POST /send の断りに付ける印 X-Rmv-Unconfirmed: 届いていないと言い切れる 502 は 0 (画面は赤い『送れず』)、Enter を押した後の 502 は印なし (黄の『未確認』)、打つ前の 4xx は印なしか 0 (赤)。
# 端末・osascript・pbcopy・pbpaste・ps は偽物。本物の端末とクリップボードには触らない。
# 実行: bash test/send-fail-mark.test.sh   (bun と python3 が要る)。RMV_DIR=<path> で試す版を差し替えられる
set -eu
RMV_DIR="${RMV_DIR:-$(cd "$(dirname "$0")/.." && pwd)}" exec python3 - <<'PY'
import json, os, signal, socket, subprocess, sys, tempfile, time, urllib.error, urllib.request
from datetime import datetime
from pathlib import Path

d = Path(tempfile.mkdtemp()); state = d / "state"
FAKE = r'''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
a, d, me = sys.argv[1:], Path(os.environ["HOME"]), Path(sys.argv[0]).name
fail = (d / "fail").read_text()
out = lambda **kw: print(json.dumps(dict(result=kw)))
if me == "ps": print("101 claude" if a[0] == "-axo" else "claude ORCA_TERMINAL_HANDLE=term_a")
elif me == "pbpaste": print("元の字", end="")
elif me == "pbcopy": sys.stdin.read()
elif me == "osascript": print("PNGf")
elif a[:2] == ["terminal", "list"]: out(terminals=[] if fail == "closed" else [dict(handle="term_a", connected=True, writable=True, worktreePath="/x/a")])
elif a[:2] == ["orchestration", "worker-list"]: out(workers=[])
else:
    box = d / "box"; text = box.read_text()
    if a[1] == "read": out(terminal=dict(draft=text, source="screen", tail=["────", "❯ " + text, "────"]))
    else:
        key = a[a.index("--text") + 1]
        kind = {"\r": "enter", "\x16": "photo", "\x15\x7f": "clear"}.get(key, "text")
        (d / "keys").open("a").write(kind + " ")
        if kind == fail: sys.exit("試験の失敗")
        box.write_text("" if kind in ("enter", "clear") else text + ("[Image #1]" if kind == "photo" else key)); out(ok=True)
'''
for x in ("state/history", "state/paste", "state/prompt", "sessions", "bin", "none"): (d / x).mkdir(parents=True)
for x in ("orca", "osascript", "pbcopy", "pbpaste", "ps"): (d / "bin" / x).write_text(FAKE); (d / "bin" / x).chmod(0o755)
photo = state / "paste" / "1700000000001-0000000a.png"; photo.write_bytes(b"png")
now = datetime.now().astimezone(); name = now.strftime("%Y%m%dT%H%M%S000-") + "a.md"
(state / "history" / name).write_text("返事")
(state / "history" / name).with_suffix(".json").write_text(json.dumps(dict(name=name, terminal="term_a", session_id="s-a", cwd="/x/a", ts=now.isoformat(timespec="seconds"))))
bare = now.strftime("%Y%m%dT%H%M%S001-") + "b.md"  # 端末の記録が無い行 (打つ先を決める所で断る)
(state / "history" / bare).write_text("返事")
(state / "history" / bare).with_suffix(".json").write_text(json.dumps(dict(name=bare, session_id="s-b", cwd="/x/b", ts=now.isoformat(timespec="seconds"))))
(d / "sessions/101.json").write_text(json.dumps(dict(pid=101, sessionId="s-a", kind="interactive", status="idle")))
(d / "fail").write_text("")
with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
base = f"http://127.0.0.1:{port}"
env = {k: v for k, v in os.environ.items() if not k.startswith(("RMV_", "HERDR_", "ORCA_"))}
env.update(HOME=str(d), CODEX_HOME=str(d / "none"), RMV_STATE_DIR=str(state), RMV_PORT=str(port), RMV_LIVE_TTL_MS="0", RMV_ENTER_WAIT_MS="300", RMV_SESSIONS_DIR=str(d / "sessions"), RMV_PROJECTS_DIR=str(d / "none"),
           RMV_ORCA_BOTS_DIR=str(d / "none"), RMV_CC_SETTINGS=str(d / "none.json"), RMV_PLATFORM="darwin", RMV_HERDR_BIN="/usr/bin/false", RMV_CODEX_BIN="/usr/bin/false", RMV_REX_BIN="/usr/bin/false",
           **{f"RMV_{k}_BIN": str(d / "bin" / k.lower()) for k in ("ORCA", "OSASCRIPT", "PBCOPY", "PBPASTE", "PS")})
server = subprocess.Popen(["bun", os.environ["RMV_DIR"] + "/server.ts"], env=env, stdout=(d / "log").open("w"), stderr=subprocess.STDOUT)
def send(fail, **body):
    (d / "fail").write_text(fail); (d / "box").write_text(""); (d / "keys").write_text("")
    req = urllib.request.Request(base + "/send", json.dumps(dict(dict(name=name, text="本文", focus=False), **body)).encode(), {"content-type": "application/json", "origin": base})
    try:
        with urllib.request.urlopen(req, timeout=20) as r: status, mark = r.status, r.headers.get("X-Rmv-Unconfirmed")
    except urllib.error.HTTPError as e: status, mark = e.code, e.headers.get("X-Rmv-Unconfirmed")
    return status, mark, (d / "keys").read_text().split()
CASES = [
    ("届く", ("",), {}, (200, None, ["text", "enter"])),
    ("本文が打てない → 赤", ("text",), {}, (502, "0", ["text"])),
    ("Enter が失敗 → 届いたか分からない (黄)", ("enter",), {}, (502, None, ["text", "enter"])),
    ("クイックボタンで欄を空にできない → 赤", ("clear",), dict(reset=True), (502, "0", ["clear"])),
    ("写真を貼れない → 赤", ("photo",), dict(images=[str(photo)]), (502, "0", ["photo"])),
    ("写真だけで Enter が失敗 → 黄", ("enter",), dict(images=[str(photo)], text=""), (502, None, ["photo", "enter"])),
    ("端末が閉じている → 赤", ("closed",), {}, (409, None, [])),
    ("打つ先が決まらない → 赤", ("",), dict(name=bare), (409, "0", [])),
    ("行が無い → 赤", ("",), dict(name="20200101T000000000-none.md"), (404, None, [])),
]
bad = 0
try:
    end = time.time() + 15
    while True:
        with socket.socket() as s:
            if s.connect_ex(("127.0.0.1", port)) == 0: break
        assert time.time() < end, "server が起きない"; time.sleep(.05)
    for label, args, body, want in CASES:
        got = send(*args, **body); bad += got != want
        print("ok  " if got == want else "FAIL", label, "" if got == want else f"got {got} want {want}")
finally: server.send_signal(signal.SIGTERM); server.wait(timeout=10)
print(f"checked {len(CASES)} cases ({bad} failed)")
sys.exit(1 if bad else 0)
PY
