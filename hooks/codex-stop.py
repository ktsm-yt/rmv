#!/usr/bin/env python3
"""Codex の Stop hook: 返事を rmv/state/history に積む。設定は docs/config.md。
Codex の Stop の stdin (0.169.1 / app-server 0.169.1 で実測): {session_id, turn_id, transcript_path, cwd, hook_event_name, model, permission_mode, stop_hook_active, last_assistant_message}。
session_id は会話 (thread) の UUID で、`codex queue --thread <UUID>` にそのまま渡せる。
meta は terminal / herdr_pane を持たない (null) ので、server は Orca / herdr への打ち込み・許可・/ext/deliver の送り先にしない。agent_kind = "codex" が赤ペンを codex queue へ回す印。
Orca の Bot 自身の返事は末尾 -bot.md・orca_bot 付き・agent_kind なしで記録する。最後の行が NO_REPLY なら出来事だけ残す。
rollout の session_meta で会話 ID と対話セッションかを確認する。rollout が読めない時も記録しない。
Orca の Bot (ORCA_BOT_TOOLS_TOKEN あり) が Codex plugin の companion で呼んだ会話 (originator が Claude Code・thread_source なし) は記録しない。
stdout には何も出さない。exit 0 固定。"""
import importlib.util
import json
import os
import re
import sys
from datetime import datetime
from uuid import uuid4

sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("stop_to_fragment", os.path.join(os.path.dirname(os.path.abspath(__file__)), "stop-to-fragment.py"))
base = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(base)

UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")


def interactive(transcript_path, sid):
    """rollout の 1 行目 (session_meta) を見て、対話の会話なら payload を返す。読めない・形が違う時は None"""
    try:
        with open(transcript_path, encoding="utf-8") as f:
            record = json.loads(f.readline())
    except (OSError, ValueError, TypeError):
        return None
    if not isinstance(record, dict) or record.get("type") != "session_meta":
        return None
    meta = record.get("payload")
    if (isinstance(meta, dict) and meta.get("id") == sid
            and meta.get("source") in ("cli", "vscode")
            and meta.get("thread_source") in (None, "user")
            and not bot_companion(meta)):
        return meta


def bot_companion(meta):
    """Orca の Bot が companion で呼んだ会話なら True。鍵は有無だけ見て、値は記録にも出力にも出さない (user の Claude Code の companion は鍵が無い)"""
    return (meta.get("originator") == "Claude Code" and meta.get("thread_source") is None
            and bool(os.environ.get("ORCA_BOT_TOOLS_TOKEN", "").strip()))


def codex_bot(session):
    cwd = session.get("cwd")
    if session.get("originator") != "orca_desktop" or not isinstance(cwd, str) or not os.path.isabs(cwd):
        return None
    try:
        if not os.path.isdir(cwd):
            return None
        home = os.path.realpath(cwd)
        return base.bot_at(lambda path: os.path.realpath(path) == home)
    except Exception:
        return None  # 判定できなくても通常の返事は残す


def main():
    try:
        data = json.load(sys.stdin)
        sid = str(data.get("session_id") or "")
        text = data.get("last_assistant_message")
        if data.get("hook_event_name") != "Stop" or not UUID.fullmatch(sid) or not (isinstance(text, str) and text.strip()):
            return
        session = interactive(data.get("transcript_path") or "", sid)
        if not session:
            return
        bot = codex_bot(session)
        now = datetime.now().astimezone()
        name = f"{now.strftime('%Y%m%dT%H%M%S%f')}-{sid}-{uuid4().hex}.md"
        if bot:
            name = name[:-3] + base.BOT_SUFFIX
        meta = {"cwd": bot["home"] if bot else data.get("cwd") or "", "session_id": sid, "ts": now.isoformat(timespec="seconds"), "name": name,
                "terminal": None, "herdr_pane": None, "herdr_socket": None, "herdr_label": None, "herdr_tab": None}
        if bot:
            meta["orca_bot"] = bot
            if base.no_reply(text):
                base.event("reply-none", now, sid, meta)
                return
        else:
            meta["agent_kind"] = "codex"
        os.makedirs(base.HIST, exist_ok=True)
        # /history は .md を列挙するので、公開前に送り先のメタデータを用意する。
        base.write(os.path.join(base.HIST, name[:-3] + ".json"), json.dumps(meta, ensure_ascii=False))
        base.write(os.path.join(base.HIST, name), text)
        base.prune()
        base.event("reply", now, sid, meta, record=name, prompt=None, title=None, sub=None)
    except Exception:
        pass  # hook の失敗で会話を止めない


if __name__ == "__main__":
    main()
    sys.exit(0)
