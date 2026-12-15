"""UI 刷新 5a の試験データ。合成した履歴と偽の端末で別ポートの rmv を起こす。"""
import datetime as dt
import json
import os
import socket
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import parse_qs, urlparse

TITLE = "新しい設定画面の表示と操作を確認して長い見出しの省略位置を合わせる作業の進行記録"
TOPIC = "窓の高さが低い時も送信に必要な部品がすべて見えるよう確認する"
assert len(TITLE) == 40 and len(TOPIC) == 30, (len(TITLE), len(TOPIC))
MOBILE = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36"
START = "/?look=new&s=term_112"


def seed(tmp, now):
    state = tmp / "state"
    for d in ("history", "perm", "prompt"):
        (state / d).mkdir(parents=True)
    def entry(n, name, when, topic, end):
        repo = "sample-app" if 105 <= n <= 112 else f"sample-{n}"
        sid = f"c{n:07d}-0000-4000-8000-000000000000"
        stamp = when.isoformat(timespec="seconds")
        filename = f"{when:%Y%m%dT%H%M%S}000-{name}.md"
        meta = {"cwd": "/work/" + repo, "session_id": sid, "ts": stamp, "terminal": f"term_{n}",
                "name": filename, "prompt": "窓の高さを変えて送信先とパネル入力欄を見てください"}
        p = state / "history" / filename
        p.write_text(f"1\\. 新しい設定画面の見出しと操作を確認しました。\n\n2\\. 送信先と下書きを確認しました。\n\n話題: {topic}\n終了: {end}\n")
        p.with_suffix(".json").write_text(json.dumps(meta))
        if n in (104, 108, 110):
            perm = {"id": f"p{n}", "tool": "Bash", "detail": "bun test --filter sample", "ts": now.isoformat(),
                    "session_id": sid, "cwd": meta["cwd"], "terminal": meta["terminal"]}
            (state / "perm" / f"term_{n}.json").write_text(json.dumps(perm))
    for n in range(101, 114):
        entry(n, f"c{n:07d}", now - dt.timedelta(seconds=80 - n + 100), TOPIC if n == 112 else "見本の会話", "NG (返事待ち)" if n == 109 else "OK")
    entry(112, "c0000114", now - dt.timedelta(minutes=3), "前の返事", "OK")


def executable(tmp, name, body):
    script = tmp / name
    script.write_text("#!/bin/sh\n" + body)
    script.chmod(0o700)
    return str(script)


@contextmanager
def serve(root):
    with tempfile.TemporaryDirectory(prefix="rmv-frame-") as path:
        tmp = Path(path)
        seed(tmp, dt.datetime.now().astimezone())
        handles = [{"handle": f"term_{n}", "connected": True, "writable": True} for n in range(101, 113)]
        orca_list = json.dumps({"result": {"terminals": handles}})
        tree_list = json.dumps({"result": {"worktrees": [{"path": "/work/sample-app"}, {"path": "/work/sample-tools"}]}})
        orca = executable(tmp, "orca", f"""
case "$1 $2" in
  "terminal list") printf '%s\\n' '{orca_list}' ;;
  "terminal send") printf '%s\\n' "$*" >> "$RMV_STUB_LOG"; printf '%s\\n' '{{}}' ;;
  "worktree list") printf '%s\\n' '{tree_list}' ;;
  *) printf '%s\\n' '{{}}' ;;
esac
""")
        ps = executable(tmp, "ps", """
if [ "$1" = -axo ]; then
  for n in $(seq 101 112); do printf '%s claude\\n' "$n"; done
else
  for n in "$@"; do :; done
  printf 'claude ORCA_TERMINAL_HANDLE=term_%s\\n' "$n"
fi
""")
        herdr = executable(tmp, "herdr", """printf '%s\\n' '{"result":{"panes":[],"agents":[],"tabs":[]}}'\n""")
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        assert port not in (4310, 4311)
        env = {
            "PATH": os.environ["PATH"], "HOME": path, "CODEX_HOME": f"{path}/codex",
            "RMV_STATE_DIR": str(tmp / "state"), "RMV_PORT": str(port),
            "RMV_ORCA_BIN": orca, "RMV_PS_BIN": ps, "RMV_HERDR_BIN": herdr,
            "RMV_STUB_LOG": str(tmp / "terminal"), "RMV_LIVE_TTL_MS": "0", "RMV_ENTER_WAIT_MS": "0",
            "RMV_TTS_PROVIDER": "off", "RMV_NOTICE_BOT": "", "RMV_MAIN_BOTS": "",
            "RMV_PROJECTS_DIR": f"{path}/p", "RMV_SESSIONS_DIR": f"{path}/s",
            "RMV_CC_SETTINGS": f"{path}/settings.json", "RMV_ORCA_BOTS_DIR": f"{path}/bots",
            "RMV_GHOSTEX_STATUS_DIR": f"{path}/ghostex",
            **{f"RMV_{k}_BIN": "/usr/bin/false" for k in ("REX", "CODEX", "OPEN", "OSASCRIPT", "PBCOPY", "PBPASTE")},
        }
        base = f"http://127.0.0.1:{port}"
        with (tmp / "server.log").open("w+") as log:
            server = subprocess.Popen(["bun", str(Path(root).resolve() / "server.ts")], env=env, cwd=tmp, stdout=log, stderr=log)
            try:
                for _ in range(80):
                    if server.poll() is not None:
                        break
                    try:
                        with urllib.request.urlopen(base + "/history", timeout=0.5) as r:
                            if len(json.load(r)) >= 13:
                                break
                    except OSError:
                        pass
                    time.sleep(0.1)
                else:
                    raise RuntimeError("隔離した rmv が応答しません")
                if server.poll() is not None:
                    log.seek(0)
                    raise RuntimeError(log.read())
                yield base, tmp
            finally:
                if server.poll() is None:
                    server.terminate()
                    server.wait(timeout=10)


COLORS = {"latest": "#ba6349", "middle": "#4983a1", "oldest": "#638a54"}
def prepare_context(ctx, base, *, photos=True, sessions=None, notices=1):
    # 実サーバーの履歴に Bot の例だけ加え、写真は決まった内容を返す。押下・送信はブラウザから通常の経路を通す。
    def history(route):
        response = route.fetch()
        rows = response.json()
        if sessions is not None:
            rows = [e for e in rows if e["session"] in sessions]
        sample = rows[0]
        for row in rows:
            if row["session"] == "term_112":
                row["label"] = "Sample 設定画面"
                row["title"] = TITLE
        for session, repo, agent, bot in (("bot_demo", "窓口", None, "Sample"), ("bot_worker", "通知を整理", {"type": "Bot"}, "Worker"), ("agent_worker", "見出しを点検", {"type": "Explore"}, None)):
            rows.append({**sample, "name": session + ".md", "session": session, "repo": repo, "perm": None,
                         "agent": agent, "bot": bot, "botChat": "demo" if bot else None,
                         "can": None, "terminal": None, "live": agent is not None})
        rows.append({**sample, "name": "botitem-demo.md", "session": "botitem-demo", "repo": "知らせ", "bot": "Sample",
                     "perm": None, "can": None, "terminal": None, "live": False,
                     "notice": {"kind": "done", "number": 2, "seen": True, "session": None}})
        demo = rows[-1]
        for i in range(1, notices):
            rows.append({**demo, "name": f"botitem-{i}.md", "session": f"botitem-{i}",
                         "notice": {**demo["notice"], "number": 10 + i}})
        route.fulfill(response=response, json=rows)

    def assets(route):
        url = urlparse(route.request.url)
        if not route.request.url.startswith(base + "/"):
            return route.abort()
        if url.path in ("/history/bot_demo.md", "/history/bot_worker.md", "/history/agent_worker.md"):
            return route.fulfill(content_type="text/plain", body="1\\. 見本の会話です。")
        if url.path == "/media":
            # 順番を崩して返す。画面が時刻順に並べることも見られるようにする。
            photos_list = [{"p": f"/work/{key}.png", "t": i} for key, i in (("middle", 2), ("oldest", 1), ("latest", 3))]
            return route.fulfill(json=photos_list if photos else [])
        if url.path == "/file":
            key = Path(parse_qs(url.query).get("p", [""])[0]).stem
            color = COLORS.get(key, "#777")
            svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="100" height="100" fill="{color}"/><circle cx="70" cy="26" r="12" fill="#f9ddaa"/><path d="M0 88 32 34l24 33 19-20 25 43v10H0Z" fill="#253448"/></svg>'
            return route.fulfill(content_type="image/svg+xml", body=svg)
        return route.continue_()

    ctx.route("**/*", assets)
    ctx.route(base + "/history", history)
