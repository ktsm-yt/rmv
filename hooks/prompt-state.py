#!/usr/bin/env python3
"""Claude Code UserPromptSubmit hook: 送った依頼文を state/prompt/<key>.json に置く ({prompt, ts, session_id})。
key = stop-to-fragment.py の session_key (端末 handle、herdr 配下なら handle + pane。無ければ session_id。perm-state.py / stop-to-fragment.py と同じ集合)。
  stop-to-fragment.py が返事を保存する時にこれを読んで meta.prompt に移し、ファイルを消す (返事が来た = 未返答でなくなる)
  server の /history は残っている間を「未返答の依頼」として状態行に出す
記録しないもの: 自動通知 (<task-notification> / <system-reminder> / [SYSTEM NOTIFICATION / <agent-message (subagent の hand-back) を含む prompt。UserPromptSubmit は
  自動イベントでも発火する) と、対話でない session (claude -p 等。判定は stop-to-fragment.py の is_interactive が正本)。
stdout には何も出さない (hook 出力は user 画面に出る)。exit 0 固定。
"""
import importlib.util
import json
import os
for _k, _v in list(os.environ.items()):  # 旧名 RMX_* も読む (v0.19.0 で RMV_ に改名)
    if _k.startswith("RMX_"): os.environ.setdefault("RMV_" + _k[4:], _v)

import re
import sys
from datetime import datetime

HERE = os.path.dirname(os.path.abspath(__file__))
# RMV_STATE_DIR はテストが本物の rmv/state を触らないための上書き口 (perm-state.py と同じ)
STATE = os.environ.get("RMV_STATE_DIR") or os.path.join(os.path.dirname(HERE), "state")
PROMPT = os.path.join(STATE, "prompt")
PROMPT_MAX = 100000  # パネル入力欄の上限 (server.ts の /send) と同じ。4000 字だと長文の依頼が表示の途中で切れた (2026-10-08 user)
AUTO_MARKERS = ("<task-notification>", "<system-reminder>", "[SYSTEM NOTIFICATION", "<agent-message")


def fragment():
    spec = importlib.util.spec_from_file_location("stop_to_fragment", os.path.join(HERE, "stop-to-fragment.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main():
    data = json.load(sys.stdin)
    prompt = data.get("prompt")
    if not isinstance(prompt, str) or not prompt.strip() or any(m in prompt for m in AUTO_MARKERS):
        return
    frag = fragment()
    handle, herdr_pane, herdr_socket = frag.terminal_ids(data.get("session_id"))
    rex_block, rex_server = frag.rex_ids(handle, herdr_pane, data.get("session_id"), data.get("transcript_path"))
    key = frag.session_key(handle, herdr_pane, data.get("session_id"), herdr_socket, rex_block)
    if not key or not frag.is_interactive():
        return
    prompt = re.sub(r"</?pasted_content[^>]*>", "", prompt)  # 貼り付けの目印タグ (id 付き) は表示に要らない
    pane = frag.pane_info(herdr_pane, herdr_socket)
    now = datetime.now().astimezone()
    rec = {"prompt": prompt.strip()[:PROMPT_MAX], "ts": now.isoformat(timespec="seconds"),
           "session_id": data.get("session_id"), "cwd": data.get("cwd"),  # cwd: 返事ゼロの新セッションを server が repo 列に置く用
           "terminal": handle, "herdr_pane": herdr_pane, "herdr_socket": herdr_socket, "herdr_label": pane["label"], "herdr_tab": pane["tab"]}  # 同上: 仮 entry の端末・pane を key から割り戻さず記録から読む
    if rex_block:  # Rex の block の送り先 (Rex の時だけ足す。stop-to-fragment.py の rex_ids)
        rec.update(rex_block=rex_block, rex_server=rex_server)
    if not handle and not herdr_pane:  # Bot の会話: 窓口役でない Bot の仮 entry を server が Agent 側へ回す用 (perm-state.py と同じ見分け)
        bot = frag.orca_bot(data.get("transcript_path"))
        if bot:
            rec["orca_bot"] = bot
    os.makedirs(PROMPT, exist_ok=True)
    path = os.path.join(PROMPT, key + ".json")
    with open(path + ".tmp", "w", encoding="utf-8") as f:
        json.dump(rec, f, ensure_ascii=False)
    os.replace(path + ".tmp", path)
    try:
        frag.event("prompt", now, key, rec, text=rec["prompt"])
    except Exception:
        pass  # 出来事が書けなくても元の動きは変えない


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass  # hook の失敗で会話を止めない
    sys.exit(0)
