#!/usr/bin/env bash
# 窓口役の Bot の返事の記録が 0 件でも、/history に仮の行 (mainbot-<id>.<会話>.md) が出てBotチップになり、押すと Orca のその Bot の一番新しい会話に送る (item 182)。
# 送る時に会話を引き直し、見せた宛先と違う時・Orca が答えない時は送らない。Orca は stub。RMV_SERVER で旧版を指定すると対照試験になる
# 規則 (docs/rebuild/rules.md): R-021 窓口役の Bot の仮の行
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history" "$TMP/bots/front" "$TMP/bots/back" "$TMP/bots/side" "$TMP/bots/broken"
# stub: bot chats は $TEST_TMP/chats-<id> を返す (fail = 終了コード 1、okfalse = ok:false)。orchestration send は引数を $TEST_TMP/sent に 1 行で残す
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "bot chats" ]; then
  f="$TEST_TMP/chats-$4"
  case "$(cat "$f" 2>/dev/null)" in fail) exit 1 ;; okfalse) echo '{"ok":false}'; exit 0 ;; esac
  cat "$f"; exit 0
fi
if [ "$1 $2" = "terminal list" ]; then
  echo '{"result":{"terminals":[{"handle":"term_a","worktreePath":"/x/demo","connected":true,"writable":true}]}}'; exit 0
fi
if [ "$1 $2" = "orchestration send" ]; then cat >/dev/null; printf '%s\n' "$*" >> "$TEST_TMP/sent"; echo '{}'; exit 0; fi
if [ "$1 $2" = "terminal send" ]; then printf '%s\n' "$*" >> "$TEST_TMP/terminal"; fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then echo "101 claude"; else echo "claude ORCA_TERMINAL_HANDLE=term_a"; fi
STUB
chmod +x "$TMP/orca" "$TMP/ps"
FRONT=f0000000-0000-4000-8000-00000000000f
BACK=b0000000-0000-4000-8000-00000000000b
SIDE=50000000-0000-4000-8000-000000000005
python3 - "$TMP" "$FRONT" "$BACK" "$SIDE" <<'PY'
import json, sys
from pathlib import Path
tmp, front, back, side = Path(sys.argv[1]), *sys.argv[2:]
for d, bid, name in (("front", front, "Front"), ("back", back, "Back"), ("side", side, "Side")):
    (tmp / "bots" / d / "bot.json").write_text(json.dumps({"id": bid, "name": name}))
(tmp / "bots" / "broken" / "bot.json").write_text("{壊れた")
h = tmp / "state" / "history"
def put(stem, meta, body):
    (h / f"{stem}.json").write_text(json.dumps(meta)); (h / f"{stem}.md").write_text(body)
put("20261122T090000000-aaaaaaaa", {"cwd": "/x/demo", "session_id": "aaaaaaaa-0000-4000-8000-000000000000", "ts": "2026-11-22T09:00:00+09:00", "terminal": "term_a"}, "端末の返事")
# Front と同じ名前の汎用の口の相手の返事 (仮の行は id で照合するので消えない)
put("20261122T090100000-peer-bot", {"ts": "2026-11-22T09:01:00+09:00", "peer": {"name": "Front", "chat": "c1"}}, "汎用の口の返事")
# Side は本物の返事が 1 件ある (仮の行は出ない)。chat: null の記録へは送らない
put("20261122T090200000-side-bot", {"cwd": "/x/side", "ts": "2026-11-22T09:02:00+09:00", "terminal": None,
    "orca_bot": {"id": side, "name": "Side", "chat": None, "home": "/x/side"}}, "Side の返事")
PY
CA=ca000000-0000-4000-8000-00000000000a CB=cb000000-0000-4000-8000-00000000000b CX=cc000000-0000-4000-8000-00000000000c CO=cd000000-0000-4000-8000-00000000000d
chats() { # 並び順を崩し、closed の会話を一番新しくして混ぜる (時刻は今に近い値: 1 時間を超えた会話には新しい会話を開いて送る。bot-cold-chat.test.sh)
  printf '{"ok":true,"result":{"chats":[{"id":"%s","title":"古い会話","lastActivityAt":1000,"lastSaid":"","closed":false},{"id":"%s","title":"閉じた会話","lastActivityAt":9000000000000,"lastSaid":"","closed":true},{"id":"%s","title":"%s","lastActivityAt":%s,"lastSaid":"最後の発話","closed":false}]}}' "$CX" "$CO" "$1" "$2" "$3"
}
chats "$CA" "会話 A" "$(($(date +%s) * 1000))" > "$TMP/chats-$FRONT"
echo fail > "$TMP/chats-$BACK"
TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_MAIN_BOTS="Front,$(echo "$BACK" | tr a-f A-F),Side,Ghost" RMV_ORCA_BOTS_DIR="$TMP/bots" RMV_NOTICE_TTL_MS=200 \
  RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
  RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$SERVER" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "$FRONT" "$BACK" "$SIDE" "$CA" "$CB" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import json, sys, time, subprocess
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen
base, tmp, front, back, side, ca, cb = sys.argv[1], Path(sys.argv[2]), *sys.argv[3:]
sent = tmp / "sent"
def hist():
    return json.load(urlopen(base + "/history"))
def slots():
    return [e for e in hist() if e.get("mainbotSlot")]
def wait_name(prefix, key):
    for _ in range(100):
        hit = [e for e in slots() if e["session"] == prefix]
        if hit and hit[0]["name"] == f"{prefix}.{key}.md":
            return hit[0]
        time.sleep(0.1)
    raise AssertionError(f"{prefix} の名前が {key} にならない: {slots()}")
def get(path):
    try:
        with urlopen(base + path) as r: return r.status, r.read().decode()
    except HTTPError as e: return e.code, e.read().decode()
def send(name, text="試し"):
    req = Request(base + "/send", json.dumps({"name": name, "text": text, "focus": False}).encode(), {"content-type": "application/json", "origin": base})
    try:
        with urlopen(req, timeout=40) as r: return r.status, r.read().decode()
    except HTTPError as e:
        marks.append(e.headers.get("X-Rmv-Unconfirmed"))
        return e.code, e.read().decode()
marks = []
def sends():
    return sent.read_text().splitlines() if sent.exists() else []
def chats(cid, title, at):
    other = [{"id": "cc000000-0000-4000-8000-00000000000c", "title": "古い会話", "lastActivityAt": 1000, "closed": False},
             {"id": "cd000000-0000-4000-8000-00000000000d", "title": "閉じた会話", "lastActivityAt": 9_000_000_000_000, "closed": True}]
    return json.dumps({"ok": True, "result": {"chats": other + [{"id": cid, "title": title, "lastActivityAt": at, "lastSaid": "", "closed": False}]}})
fchats = tmp / f"chats-{front}"

f = wait_name(f"mainbot-{front}", ca)
assert f["bot"] == "Front" and f["agent"] is None and f["can"]["send"] and f["delivery"] == "letter", f
b = wait_name(f"mainbot-{back}", "unknown")
assert b["bot"] == "Back" and b["ts"] is None, b
assert {e["bot"] for e in slots()} == {"Front", "Back"}, slots()
print("ok   返事 0 件の窓口役に仮の行が 1 つ。id を大文字で書いても出る。bot.json の無い名前・壊れた bot.json・返事のある Bot には出ない。同じ名前の汎用の口の返事では消えない", flush=True)

st, body = get(f"/history/{f['name']}")
assert st == 200 and "会話『会話 A』に届きます" in body and "最後の発話" in body, (st, body)
st, body = get(f"/history/{b['name']}")
assert st == 200 and "読めていません" in body, (st, body)
assert get(f"/history/mainbot-{'e' * 8}-0000-4000-8000-000000000000.unknown.md")[0] == 404
assert get(f"/media?name={f['name']}")[0] < 500 and get(f"/now?name={f['name']}")[0] < 500
print("ok   GET /history の仮の行は会話の題を返す。窓口役でない id は 404。/media と /now は 500 にならない", flush=True)

st, body = send(f["name"])
assert st == 200, (st, body)
assert sends()[-1].startswith(f"orchestration send --to bot:{front} --chat {ca} --type handoff"), sends()
print("ok   送ると --to bot:<id> --chat <閉じていない一番新しい会話>", flush=True)

fchats.write_text(chats(cb, "会話 B", int(time.time() * 1000)))
n = len(sends())
st, body = send(f["name"])
assert st == 409 and "変わった" in body and len(sends()) == n, (st, body)
wait_name(f"mainbot-{front}", cb)
print("ok   一番新しい会話が替わった後に前の宛先で送ると 409 で送らない。次の一覧で宛先が替わる", flush=True)

cc = "ce000000-0000-4000-8000-00000000000e"
fchats.write_text(chats(cc, "会話 C", int(time.time() * 1000) - 56 * 60_000))
st, body = get(f"/history/{wait_name(f'mainbot-{front}', cc)['name']}")
assert st == 200 and "Front の新しい会話に届きます" in body and "会話『会話 C』に届きます" not in body, (st, body)
print("ok   一番新しい会話が 55 分を超えて空いている時、仮の行の文は『新しい会話に届きます』", flush=True)

for empty in ('{"ok":true,"result":{"chats":[]}}', json.dumps({"ok": True, "result": {"chats": [{"id": ca, "title": "x", "lastActivityAt": 1, "closed": True}]}})):
    fchats.write_text(empty)
    h = wait_name(f"mainbot-{front}", "home")
    assert "Home Chat" in get(f"/history/{h['name']}")[1]
    st, body = send(h["name"])
    assert st == 200 and "--chat" not in sends()[-1] and sends()[-1].startswith(f"orchestration send --to bot:{front} --type handoff"), (st, sends())
print("ok   開いた会話 0 件 (空・全部 closed) は名前が home で、--chat を付けずに送る", flush=True)

for bad in ("fail", "okfalse"):
    fchats.write_text(bad)
    n = len(sends())
    st, body = send(f"mainbot-{front}.home.md")
    assert st == 502 and "送っていません" in body and len(sends()) == n, (st, body)
    st, body = send(b["name"])
    assert st == 502 and len(sends()) == n, (st, body)
    assert marks[-2:] == ["0", "0"], marks  # 送っていないと言い切れるので、画面は赤い『送れず』にする
    time.sleep(0.5)
    assert sorted(e["name"] for e in slots()) == sorted([f"mainbot-{front}.home.md", b["name"]]), slots()
print("ok   Orca が答えない (終了コード 1・ok:false) と 502 で送らない。一覧の仮の行は前の値のまま出る", flush=True)

sidename = next(e["name"] for e in hist() if e.get("bot") == "Side")
n = len(sends())
assert send(sidename)[0] == 409 and len(sends()) == n
print("ok   記録の chat が null の Bot の返事へは今どおり 409 で送らない", flush=True)

fchats.write_text(chats(ca, "会話 A", int(time.time() * 1000)))  # 一番新しい返事より新しい時刻 (『最新』に混ざれば本文が出る)
# 画面は札を Bot の名前で 1 つにまとめる (今どおり)。同じ名前の汎用の口の返事を外してから見る
for ext in ("md", "json"): (tmp / "state" / "history" / f"20261122T090100000-peer-bot.{ext}").unlink()
wait_name(f"mainbot-{front}", ca)
from playwright.sync_api import expect, sync_playwright
with sync_playwright() as p:
    br = p.chromium.launch()
    page = br.new_page(viewport={"width": 1440, "height": 900})
    page.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page.goto(base)
    chip = page.locator(f'#cchips .mbot[data-s="mainbot-{front}"]')
    expect(chip).to_have_count(1)
    expect(page.locator('#plist [data-r="Back"]')).to_have_count(0)
    expect(page.locator("body")).not_to_contain_text("返事の記録がありません")
    print("ok   画面: 上の並びに Front の札。左の列に仮の行の列が出ない。『最新』は仮の行を出さない", flush=True)
    n = len(sends())
    chip.click()
    expect(page.locator("body")).to_contain_text("会話『会話 A』に届きます")
    page.locator("#ctext").fill("画面から")
    page.locator("#csend").click()
    for _ in range(50):
        if len(sends()) > n: break
        time.sleep(0.1)
    assert sends()[-1].startswith(f"orchestration send --to bot:{front} --chat {ca}"), sends()
    print("ok   画面: 札を押して送ると Front の一番新しい会話へ送る", flush=True)
    page2 = br.new_page(viewport={"width": 1440, "height": 900})
    page2.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.pin', JSON.stringify({'': 'term_a'}))")
    page2.goto(base + "?s=term_a")
    page2.locator(f'#chips .mbot[data-s="mainbot-{front}"]').evaluate("e => e.click()")  # Botチップは送り先も替える
    expect(page2.locator("body")).to_contain_text("会話『会話 A』に届きます")
    n = len(sends())
    page2.locator("#ctext").fill("Botチップから")
    page2.locator("#csend").click()
    term = tmp / "terminal"
    for _ in range(50):
        if len(sends()) > n: break
        time.sleep(0.1)
    assert sends()[-1].startswith(f"orchestration send --to bot:{front} --chat {ca}") and not (term.exists() and "term_a" in term.read_text()), (sends(), term.read_text() if term.exists() else "")
    print("ok   画面: 別の送り先を選んでいても、Botチップを押した後は Front へ送る", flush=True)
PY
