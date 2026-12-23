#!/usr/bin/env bash
# 窓口役の Bot へ、最後の動きから 1 時間を超えた会話に送る時は、新しい会話を開いてそこに送る (item 546)。
# 例 1: 冷えた会話の返事の行・仮の行から送ると --chat new。開いた会話を覚え、次の送信はそこへ続ける (仮の行は 409 にしない)
# 例 2: 1 時間以内 (55 分まで) は今までどおり同じ会話へ
# 例 3: 返事の行 (赤ペン) から新しい会話へ移す時は、文の後ろに元の返事の置き場の案内を 1 行足す
# 例 4: 新しい会話を開けない (Orca が終了コード 1) 時・一覧が読めない時は、今までどおり同じ会話へ。時間切れ (届いたか不明) は送り直さない
# 例 5: 窓口役でない Bot の行は今のまま (一覧も読まない)
# Orca は stub。RMV_SERVER で旧版を指定すると対照試験になる
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history" "$TMP/bots/front"
# stub: bot chats は $TEST_TMP/chats-<id> (fail = 終了コード 1)。orchestration send は argv と本文を sent.jsonl に残す。
# --chat new は newfail があれば終了コード 1、newslow があれば 10 秒待つ。それ以外は会話を 1 つ一覧に足し、inbox に宛先を残して messageId を返す
cat > "$TMP/orca" <<STUB
#!$(command -v python3)
STUB
cat >> "$TMP/orca" <<'STUB'
import json, os, sys, time
from pathlib import Path
d = Path(os.environ["TEST_TMP"]); argv = sys.argv[1:]
if argv[:2] == ["bot", "chats"]:
    with (d / "chats.log").open("a") as f: f.write(argv[3] + "\n")
    f = d / f"chats-{argv[3]}"
    if not f.exists() or f.read_text() == "fail": sys.exit(1)
    print(f.read_text()); sys.exit(0)
if argv[:2] == ["orchestration", "inbox"]:
    print(json.dumps({"ok": True, "result": {"messages": json.loads((d / "inbox.json").read_text()) if (d / "inbox.json").exists() else []}})); sys.exit(0)
if argv[:2] == ["orchestration", "send"]:
    body = sys.stdin.read()
    with (d / "sent.jsonl").open("a") as f: f.write(json.dumps({"argv": argv, "stdin": body}) + "\n")
    chat = argv[argv.index("--chat") + 1] if "--chat" in argv else None
    if chat == "new":
        if (d / "newfail").exists(): sys.exit("新しい会話を開けません")
        if (d / "newslow").exists(): time.sleep(10)
        bot = argv[argv.index("--to") + 1][4:]
        n = len(list(d.glob("opened-*"))) + 1
        cid = f"{n:08x}-0000-4000-8000-0000000000ee"
        (d / f"opened-{n}").write_text(cid)
        f = d / f"chats-{bot}"
        data = json.loads(f.read_text())
        data["result"]["chats"].append({"id": cid, "title": "rmv: 新しい会話", "lastActivityAt": int(time.time() * 1000), "closed": False})
        f.write_text(json.dumps(data))
        inbox = json.loads((d / "inbox.json").read_text()) if (d / "inbox.json").exists() else []
        inbox.insert(0, {"id": f"msg_{n}", "from_handle": "rmv", "to_handle": f"orca_session_id:{cid}"})
        (d / "inbox.json").write_text(json.dumps(inbox))
        print(json.dumps({"ok": True, "result": {"messageId": f"msg_{n}"}})); sys.exit(0)
print("{}")
STUB
chmod +x "$TMP/orca"
USHER=a0000000-0000-4000-8000-00000000000a
MANAGER=b0000000-0000-4000-8000-00000000000b
FRONT=f0000000-0000-4000-8000-00000000000f
echo "{\"id\":\"$FRONT\",\"name\":\"Front\"}" > "$TMP/bots/front/bot.json"
TEST_TMP="$TMP" HOME="$TMP" CODEX_HOME="$TMP/codex" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_MAIN_BOTS="Usher,Front" RMV_ORCA_BOTS_DIR="$TMP/bots" RMV_NOTICE_TTL_MS=200 RMV_CODEX_QUEUE_TIMEOUT_MS=2000 \
  RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
  RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$SERVER" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

python3 - "$BASE" "$TMP" "$USHER" "$MANAGER" "$FRONT" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import json, sys, time
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
base, tmp, usher, manager, front = sys.argv[1], Path(sys.argv[2]), *sys.argv[3:]
hist = tmp / "state" / "history"
SIGN = "(rmv から送っています。返事は手紙 (orchestration reply) でなく、この会話の最後の発話に書いてください。rmv はそれを読みます)"
MIN = 60_000
def now(): return int(time.time() * 1000)
def chat(n): return f"c0000000-0000-4000-8000-00000000000{n}"
def row(stem, bot, name, cid, title):
    (hist / f"{stem}.json").write_text(json.dumps({"cwd": "/x", "ts": "2026-12-13T09:00:00+09:00", "terminal": None, "session_title": title,
        "orca_bot": {"id": bot, "name": name, "chat": cid, "home": "/x"}}))
    (hist / f"{stem}.md").write_text(f"{name} の返事")
    return f"{stem}.md"
def listed(bot, *chats):
    (tmp / f"chats-{bot}").write_text(json.dumps({"ok": True, "result": {"chats": [{"id": c, "title": "会話", "lastActivityAt": at, "closed": False} for c, at in chats]}}))
def send(name, text="A", images=()):
    req = Request(base + "/send", json.dumps({"name": name, "text": text, "images": list(images), "focus": False}).encode(), {"content-type": "application/json", "origin": base})
    try:
        with urlopen(req, timeout=40) as r: return r.status, r.read().decode()
    except HTTPError as e: return e.code, e.read().decode()
def sent():
    f = tmp / "sent.jsonl"
    return [json.loads(l) for l in f.read_text().splitlines()] if f.exists() else []
def to(rec): return rec["argv"][rec["argv"].index("--chat") + 1]
def note(name, title): return f"(この文は Usher の会話『{title}』の返事への返事です。その会話は最後の動きから時間が空いたので、新しい会話に送りました。元の返事: {hist}/{name})"
def opened(n): return (tmp / f"opened-{n}").read_text()
def audit(): return json.loads((tmp / "state" / "send.jsonl").read_text().splitlines()[-1])

# 例 2: 1 時間以内は同じ会話へ (55 分を境にする。54 分は続ける)
r1 = row("20261213T090000000-u1-bot", usher, "Usher", chat(1), "会話 1")
for ago in (10, 54):
    listed(usher, (chat(1), now() - ago * MIN))
    st, body = send(r1)
    assert st == 200, (st, body)
    assert to(sent()[-1]) == chat(1) and "--json" not in sent()[-1]["argv"] and sent()[-1]["stdin"] == SIGN, sent()[-1]
print("ok   例 2: 最後の動きから 10 分・54 分の会話へは今までどおり同じ会話に送る", flush=True)

# 例 1: 冷えた会話の返事の行 (Botチップの開く行) から送ると、新しい会話を開いてそこへ送る。次の送信は開いた会話へ続ける
listed(usher, (chat(1), now() - 56 * MIN))
st, body = send(r1)
assert st == 200 and "home" not in json.loads(body), (st, body)
rec = sent()[-1]
assert rec["argv"][:12] == ["orchestration", "send", "--to", f"bot:{usher}", "--chat", "new", "--type", "handoff", "--from", "rmv", "--json", "--subject=A"], rec
assert rec["stdin"] == f"A\n{note(r1, '会話 1')}\n{SIGN}", rec["stdin"]
assert {k: audit().get(k) for k in ("name", "chat", "newChat")} == {"name": r1, "chat": chat(1), "newChat": True}, audit()
n = len(sent())
st, body = send(r1, "続き")
assert st == 200 and len(sent()) == n + 1 and to(sent()[-1]) == opened(1), sent()[-1]
print("ok   例 1: 最後の動きから 56 分の会話の返事の行から送ると --chat new で新しい会話に送り、次の送信は開いた会話へ続ける (2 本目を開かない)", flush=True)

# 例 3: 赤ペン (複数行・添付つき) を冷えた会話の返事に付けて送ると、新しい会話に届き、文の後ろに元の返事の置き場の案内が 1 行付く
r3 = row("20261213T090100000-u3-bot", usher, "Usher", chat(3), "会話 3")
listed(usher, (chat(3), now() - 3 * 60 * MIN))
pen = "-先頭の指摘\n\n2 行目の指摘"
png = tmp / "state" / "paste" / "123-abcdef12.png"; png.parent.mkdir(exist_ok=True); png.touch()
st, body = send(r3, pen, [str(png)])
assert st == 200, (st, body)
assert to(sent()[-1]) == "new" and sent()[-1]["stdin"] == f"{pen}\n{note(r3, '会話 3')}\n{png}\n{SIGN}", sent()[-1]
print("ok   例 3: 赤ペンは新しい会話へ、元の文・案内の 1 行 (元の返事の置き場)・添付・結びの順で送る", flush=True)

# 例 4: 新しい会話を開けない時は、案内なしで同じ会話へ送る。一覧が読めない時も同じ会話へ。時間切れは送り直さない
r4 = row("20261213T090200000-u4-bot", usher, "Usher", chat(4), "会話 4")
listed(usher, (chat(4), now() - 2 * 60 * MIN))
(tmp / "newfail").touch()
n = len(sent())
st, body = send(r4)
assert st == 200, (st, body)
assert [to(r) for r in sent()[n:]] == ["new", chat(4)] and sent()[-1]["stdin"] == SIGN, sent()[n:]
(tmp / "newfail").unlink()
(tmp / f"chats-{usher}").write_text("fail")
st, body = send(r4)
assert st == 200 and to(sent()[-1]) == chat(4) and sent()[-1]["stdin"] == SIGN, sent()[-1]
listed(usher, (chat(4), now() - 2 * 60 * MIN))
(tmp / "newslow").touch()
n = len(sent())
st, body = send(r4)
assert st == 504 and len(sent()) == n + 1 and to(sent()[-1]) == "new", (st, sent()[n:])
(tmp / "newslow").unlink()
print("ok   例 4: 新しい会話を開けない (終了コード 1)・一覧が読めない時は同じ会話へ送る。時間切れ (届いたか不明) は送り直さず 504", flush=True)

# 例 5: 窓口役でない Bot の行は、冷えていても今のまま同じ会話へ。一覧も読まない
r5 = row("20261213T090300000-m5-bot", manager, "Manager", chat(5), "作業")
listed(manager, (chat(5), now() - 5 * 60 * MIN))
st, body = send(r5)
assert st == 200 and to(sent()[-1]) == chat(5), sent()[-1]
assert manager not in (tmp / "chats.log").read_text().split(), "窓口役でない Bot の一覧を読んだ"
print("ok   例 5: 窓口役でない Bot の行は冷えていても同じ会話へ送り、一覧を読まない", flush=True)

# 5-e: 題の無い Codex の記録も、題を引けない時は窓口役の既存の送り先判定を通る。
codex_sid = "e0000000-0000-4000-8000-00000000000e"
codex = row(f"20261213T090400000-{codex_sid}-{'1' * 32}-bot", usher, "Usher", chat(7), None)
meta = hist / codex.replace(".md", ".json")
value = json.loads(meta.read_text())
value.pop("session_title")
meta.write_text(json.dumps({**value, "session_id": codex_sid}))
listed(usher, (chat(7), now() - 56 * MIN))
n = len(sent())
st, body = send(codex)
assert st == 200 and "home" not in json.loads(body) and [to(r) for r in sent()[n:]] == ["new"], (st, body, sent()[n:])
assert sent()[-1]["stdin"] == f"A\n{note(codex, 'undefined')}\n{SIGN}", sent()[-1]
print("ok   5-e: 題を引けない Codex の 56 分経った会話からは、新しい会話へ 1 回送る", flush=True)

# 例 1 (仮の行): 返事の記録が 0 件の窓口役の仮の行から、冷えた一番新しい会話へ送ると新しい会話へ (元の返事が無いので案内なし)。
# 画面がまだ前の会話を指したまま (名前が前の会話のまま) もう一度送っても 409 にせず、開いた会話へ続ける
listed(front, (chat(6), now() - 2 * 60 * MIN))
slot = f"mainbot-{front}.{chat(6)}.md"
for _ in range(100):
    if any(e.get("name") == slot for e in json.load(urlopen(base + "/history"))): break
    time.sleep(0.1)
else: raise AssertionError("仮の行が出ない")
st, body = send(slot, "試し")
assert st == 200 and to(sent()[-1]) == "new" and sent()[-1]["stdin"] == SIGN, (st, body, sent()[-1])
k = len(list(tmp.glob("opened-*")))
st, body = send(slot, "もう一度")
assert st == 200 and to(sent()[-1]) == opened(k), (st, body, sent()[-1])
print("ok   例 1 (仮の行): 冷えた一番新しい会話へは新しい会話を開いて送り、前の会話を指した画面からの次の送信も 409 にせず開いた会話へ送る", flush=True)
PY
