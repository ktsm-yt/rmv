#!/usr/bin/env python3
"""Antigravity CLI (agy) の Stop hook: herdr の pane の agy の返事を rmv/state/history に積む。設定は docs/config.md『Antigravity (agy) の返事を載せる』。
agy 1.5.30 が読む hook は ~/.gemini/config/hooks.json (名前つきの組ごとに Stop など)。~/.gemini/settings.json の AfterAgent は Gemini CLI 用で agy は読まない。
Stop の stdin (1.5.30 で実測): {conversationId, rootConversationId, transcriptPath, cwd, hookEventName, continuationActive, fullyIdle, terminationReason, lastUserInput, ...}。
返事の本文は stdin に無い。hook が走った時点で transcript (transcriptPath) の最後の USER_INPUT より後の、本文のある最後の PLANNER_RESPONSE が返事
(道具を使う回は途中の PLANNER_RESPONSE に content が無く、道具の後の最後の 1 つに本文が入る。道具を使う回でも Stop は 1 回、continuationActive=false・fullyIdle=true だった)。
書くのは herdr の pane の対話の agy だけ: env に HERDR_ENV=1 と HERDR_PANE_ID があり、その pane の agent が今 agy の時。
Claude Code の pane の中から起こした agy (agy -p) も pane の env を継いで Stop を走らせる (入力は対話と見分けられない) ので、pane の agent で見分ける。
meta は agent_kind: "agy"・terminal: null・herdr_pane (場所の鍵は herdr__<pane>[__<名前つき socket>])。送る・生死は場所の部品 herdr (place-herdr.ts) に乗る。
同じ返事 (同じ会話の同じ step_index) は 2 回書かない。stdout には {"decision":""} を 1 行だけ出す。exit 0 固定。"""
import importlib.util
import json
import os
import re
import subprocess
import sys
from datetime import datetime
from uuid import uuid4

sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("stop_to_fragment", os.path.join(os.path.dirname(os.path.abspath(__file__)), "stop-to-fragment.py"))
base = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(base)

UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
TAIL = 1024 * 1024  # transcript は末尾だけ読む (長い会話でも全部読まない)。返事の回が 1MB を超えたら最後の USER_INPUT が見えず書かない


def last_reply(path):
    """(step_index, 本文)。最後の USER_INPUT より後の、本文のある最後の PLANNER_RESPONSE。無ければ None"""
    with open(path, "rb") as f:
        f.seek(max(0, os.fstat(f.fileno()).st_size - TAIL))
        lines = f.read().split(b"\n")
    for line in reversed(lines):
        try:
            rec = json.loads(line)
        except ValueError:
            continue  # 途中で切れた先頭の行・空行
        if not isinstance(rec, dict):
            continue
        if rec.get("type") == "USER_INPUT":
            return None
        text = rec.get("content")
        if rec.get("type") == "PLANNER_RESPONSE" and isinstance(text, str) and text.strip():
            return rec.get("step_index"), text
    return None


def pane_agent(pane, sock):
    try:
        env = dict(os.environ, HERDR_SOCKET_PATH=sock) if sock else None
        out = subprocess.run([base.herdr_bin(), "pane", "get", pane], capture_output=True, text=True, timeout=3, env=env).stdout
        return ((json.loads(out).get("result") or {}).get("pane") or {}).get("agent")
    except Exception:
        return None


def written(sid, step):
    """同じ会話の一番新しい agy の記録の step_index が step と同じか"""
    newest = None
    for n in sorted(os.listdir(base.HIST)):  # 先頭の時刻が固定幅なので辞書順 = 時刻順
        if n.endswith(".json") and f"-{sid}-" in n:
            newest = n
    if not newest:
        return False
    try:
        with open(os.path.join(base.HIST, newest), encoding="utf-8") as f:
            meta = json.load(f)
    except (OSError, ValueError):
        return False
    return meta.get("agent_kind") == "agy" and meta.get("step_index") == step


def main():
    try:
        data = json.load(sys.stdin)
        sid = str(data.get("conversationId") or "")
        pane = os.environ.get("HERDR_PANE_ID") if os.environ.get("HERDR_ENV") == "1" else None
        sock = os.environ.get("HERDR_SOCKET_PATH") or None
        if data.get("hookEventName") != "Stop" or not UUID.fullmatch(sid) or data.get("rootConversationId") != sid:
            return  # Stop でない・手伝いの会話
        if not pane or pane_agent(pane, sock) != "agy":
            return  # herdr の外・Claude Code の pane の中から起こした agy
        got = last_reply(data.get("transcriptPath") or "")
        if not got:
            return
        step, text = got
        os.makedirs(base.HIST, exist_ok=True)
        if written(sid, step):
            return
        now = datetime.now().astimezone()
        name = f"{now.strftime('%Y%m%dT%H%M%S%f')}-{sid}-{uuid4().hex}.md"
        info = base.pane_info(pane, sock)
        meta = {"cwd": data.get("cwd") or "", "session_id": sid, "ts": now.isoformat(timespec="seconds"), "name": name,
                "terminal": None, "herdr_pane": pane, "herdr_socket": sock, "herdr_label": info["label"], "herdr_tab": info["tab"],
                "agent_kind": "agy", "step_index": step}
        # /history は .md を列挙するので、公開前に送り先のメタデータを用意する (codex-stop.py と同じ順)
        base.write(os.path.join(base.HIST, name[:-3] + ".json"), json.dumps(meta, ensure_ascii=False))
        base.write(os.path.join(base.HIST, name), text)
        base.prune()
        key = base.session_key(None, pane, sid, sock)
        base.event("reply", now, key, meta, record=name, prompt=None, title=None, sub=None)
    except Exception:
        pass  # hook の失敗で会話を止めない


if __name__ == "__main__":
    main()
    print('{"decision":""}')
    sys.exit(0)
