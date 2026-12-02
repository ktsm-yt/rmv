#!/usr/bin/env bash
# サイド (本筋の返事 1 つについて聞く枝の会話) の server 側: GET /side・POST /side/open・/side/ask・/side/send・/side/close。
# 偽の herdr (状態を JSON に持つ) で、上限・番号・同じ返事の ＋ / 💬 は同じ枝・起動を待って送る・(親, 番号) の突き合わせ・Origin・止まった枝の × で pane に触らない・起動し直した後の照らし合わせ・
# 枝の行が一覧 (/history の本筋・ワーカー)・/sessions に出ず、許可待ちの行には出ることを見る。RMV_SERVER で旧実装に当てる negative control 用
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
export CLAUDE_CODE_ENTRYPOINT=cli
unset ORCA_TERMINAL_HANDLE HERDR_SESSION HERDR_SOCKET_PATH
TMP="$(mktemp -d)"
export RMV_SESSIONS_DIR="$TMP/no-sessions"
STATE="$TMP/state"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
FAIL=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }
P=11111111-1111-4111-8111-111111111111 # 本筋の会話
Q=22222222-2222-4222-8222-222222222222 # 2 本目の本筋 (別の workspace)

# 偽の herdr: 状態は $HS (panes: pane_id → {tab, ws, agent, term})。pane run の cmd に FAIL があれば失敗、HOLD があれば Claude にならない (shell のまま)、SLOW があれば 2 秒かかる
export HS="$TMP/herdr.json" HLOG="$TMP/herdr.log"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"},"wT:p1":{"tab":"wT:t1","ws":"wT","agent":"claude"}}}' > "$HS"
cat > "$TMP/herdr" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
a = sys.argv[1:]; hs = os.environ["HS"]; s = json.load(open(hs))
open(os.environ["HLOG"], "a").write(" ".join(a) + "\n")
P = s["panes"]; out = None; code = 0
k = " ".join(a[:2])
if k == "status server":
    down = os.environ.get("STUB_DOWN") == "1" or os.path.exists(hs + ".down")
    out = None if down else {"running": True}; code = 1 if down else 0
elif k == "pane get":
    p = P.get(a[2])
    if p: out = {"result": {"pane": {"pane_id": a[2], "tab_id": p["tab"], "workspace_id": p["ws"], "cwd": "/tmp", "agent": p["agent"], "agent_status": p.get("status", "idle"), "terminal_id": p.get("term")}}}
    else: print('{"error":{"code":"pane_not_found"}}'); sys.exit(1)
elif k == "tab create":
    ws = a[a.index("--workspace") + 1]; n = s["next"]; s["next"] += 1
    P[f"{ws}:p{n}"] = {"tab": f"{ws}:t{n}", "ws": ws, "agent": None, "term": f"term{n}"}
    out = {"result": {"tab": {"tab_id": f"{ws}:t{n}"}, "root_pane": {"pane_id": f"{ws}:p{n}", "terminal_id": f"term{n}"}}}
elif k == "pane run":
    if "FAIL" in a[3]: print("run failed", file=sys.stderr); sys.exit(1)
    if "SLOW" in a[3]:
        import time; time.sleep(2); s = json.load(open(hs)); P = s["panes"]
    if "HOLD" not in a[3]: P[a[2]]["agent"] = "claude"
    out = {"result": {}}
elif k == "tab close":
    if os.path.exists(hs + ".closefail"): print("close failed", file=sys.stderr); sys.exit(1)
    for pid in [x for x, p in P.items() if p["tab"] == a[2]]: del P[pid]
    out = {"result": {}}
elif k == "pane send-text":
    if a[3] == "/exit" and a[2] in P: P[a[2]]["agent"] = None
    out = {"result": {}}
elif k == "agent list": out = {"result": {"agents": [{"pane_id": x, "agent": "claude", "agent_status": "idle", "terminal_title": "", "tab_id": p["tab"]} for x, p in P.items() if p["agent"] == "claude"]}}
elif k == "tab list": out = {"result": {"tabs": [{"workspace_id": p["ws"], "tab_id": p["tab"], "number": int(p["tab"].split(":t")[1])} for p in P.values()]}}
elif k == "pane list": out = {"result": {"panes": [{"pane_id": x, "label": None} for x in P]}}
else: out = {"result": {}}
json.dump(s, open(hs, "w"))
if out is not None: print(json.dumps(out))
sys.exit(code)
STUB
chmod +x "$TMP/herdr"
# 記録を 1 件書く (hook の代わり): rec <名前> <session_id> <pane> <tab> [prompt にするか]
rec() {
  python3 - "$STATE" "$@" <<'PY'
import json, sys, datetime
st, name, sid, pane, tab = sys.argv[1:6]
ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
m = {"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "terminal": None, "herdr_pane": pane, "herdr_tab": tab, "prompt": "依頼 " + name}
if len(sys.argv) > 6:
    json.dump(m, open(f"{st}/prompt/herdr__{pane.replace(':','-')}.json", "w"))
else:
    json.dump(m, open(f"{st}/history/{name}.json", "w")); open(f"{st}/history/{name}.md", "w").write(f"返事 {name}\n")
PY
}
rec 20261129-100000-main "$P" wS:p1 wS:t1
rec 20261129-100001-other "$Q" wT:p1 wT:t1
for i in 2 3 4 5; do rec 20261129-10000$i-main$i "$P" wS:p1 wS:t1; done # 同じ会話の次の返事 (返事ごとに枝が分かれる)
MAIN=20261129-100000-main.md MAIN2=20261129-100002-main2.md

start() {
  RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_EXT_ORIGINS=chrome-extension://sidetest RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 bun run "$SERVER" >> "$TMP/server.log" 2>&1 &
  SPID=$!
  for _ in $(seq 50); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done
}
post() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "origin: $BASE" -H 'content-type: application/json' --data "$2" "$BASE$1"; }
side() { curl -s "$BASE/side?name=$1" | python3 -c "import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$2"; }
start

check "GET /side: herdr が動いている・新しく開ける・上限 5・枝 0" "$(side $MAIN '(d["herdr"], d["canOpen"], d["limit"], len(d["branches"]), d["parent"])')" "(True, True, 5, 0, '$P')"
check "POST /side/open: Origin が違えば 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'origin: http://evil' --data "{\"name\":\"$MAIN\"}" "$BASE/side/open")" 403
check "POST /side/open: 1 本目" "$(post /side/open "{\"name\":\"$MAIN\"}")" 200
check "open: 番号 1・起動中" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["n"], d["state"])' "$TMP/body")" "1 starting"
check "open: 親の pane の workspace に --no-focus で tab を作り、{session} に親の id を入れて打つ" "$(grep -c "tab create --workspace wS --cwd /tmp --label rmv-side-1 --no-focus" "$HLOG") $(grep -c "pane run wS:p2 fakeclaude --resume $P --fork-session" "$HLOG")" "1 1"
check "GET /side: 照らして live になる" "$(side $MAIN 'd["branches"][0]["state"]')" live
# 枝が最初の依頼を受けた (返事の前): asking の行も一覧に出ない
rec x "$(echo b0000000-0000-4000-8000-000000000001)" wS:p2 wS:t2 prompt
B1=b0000000-0000-4000-8000-000000000001
lst() { curl -s "$BASE/history" | python3 -c 'import json,sys; print(" ".join(sorted(e["name"] for e in json.load(sys.stdin) if not e.get("side"))))'; }
check "/history: 返事の前の枝 (asking の行) は印が付く" "$(lst | grep -c 'asking-herdr__wS-p2')" 0
sleep 1.1
rec 20261129-100100-side "$B1" wS:p2 wS:t2
check "/history: 枝の返事は印が付く (本筋・ワーカーに出ない)" "$(lst | grep -c 100100-side)" 0
check "/history: 本筋の返事は印なし" "$(lst | grep -c 100000-main)" 1
check "/sessions: 枝は出ない" "$(curl -s "$BASE/sessions" | grep -c "$B1")" 0
check "/ext/deliver: 枝の会話には外部ツールから打たない" "$(curl -s -w ' %{http_code}' -X POST -H 'origin: chrome-extension://sidetest' -H 'content-type: application/json' --data "{\"sid\":\"$B1\",\"ticket\":\"20261129-100100-000001\"}" "$BASE/ext/deliver" | grep -o 'サイドの枝.* 409') $(grep -c 'send-text wS:p2 /rmp' "$HLOG")" "サイドの枝なので外部ツールからは打たない 409 0"
check "GET /side: 枝の sid が分かり、返事が msgs に入る" "$(side $MAIN '(d["branches"][0]["sid"], d["branches"][0]["msgs"][-1]["body"].strip())')" "('$B1', '返事 20261129-100100-side')"
# 許可待ちは枝の行にも出る
python3 -c 'import json,sys,datetime; json.dump({"id":"pm1","tool":"Bash","detail":"ls","ts":datetime.datetime.now().astimezone().isoformat(timespec="seconds"),"herdr_pane":"wS:p2"},open(sys.argv[1],"w"))' "$STATE/perm/herdr__wS-p2.json"
check "/history: 枝の許可待ちは行に残る (画面が許可の帯に出す)" "$(curl -s "$BASE/history" | python3 -c 'import json,sys; print([bool(e.get("perm")) for e in json.load(sys.stdin) if e.get("side") and e.get("sid")=="'"$B1"'"][0])')" True
rm "$STATE/perm/herdr__wS-p2.json"
check "POST /side/send: 枝へ送る" "$(post /side/send "{\"parent\":\"$P\",\"n\":1,\"text\":\"枝への問い\"}")" 200
check "send: 枝の pane に打つ" "$(grep -c 'pane send-text wS:p2 枝への問い' "$HLOG")" 1
check "POST /side/send: 無い番号は 409" "$(post /side/send "{\"parent\":\"$P\",\"n\":9,\"text\":\"x\"}")" 409
check "POST /side/send: 別の親の番号では送らない" "$(post /side/send "{\"parent\":\"$Q\",\"n\":1,\"text\":\"x\"}")" 409
check "POST /side/send: Origin が違えば 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'origin: http://evil' --data "{\"parent\":\"$P\",\"n\":1,\"text\":\"x\"}" "$BASE/side/send")" 403
# 2 本目は起動中 (HOLD: Claude が立ち上がらない) にして、二重の ＋ を断る
echo '{"sideCommand":"fakeclaude HOLD {session}"}' > "$STATE/config.json"
kill $SPID; wait $SPID 2>/dev/null; start
check "起動し直した後も 1 本目は live" "$(side $MAIN '[b["state"] for b in d["branches"]]')" "['live']"
check "POST /side/open: 同じ返事の ＋ は今の枝 (番号 1、増えない)" "$(post /side/open "{\"name\":\"$MAIN\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["n"])' "$TMP/body") $(grep -c -- '--label rmv-side-' "$HLOG")" "200 1 1"
check "POST /side/open: 次の返事からは 2 本目 (番号 2)" "$(post /side/open "{\"name\":\"$MAIN2\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["n"])' "$TMP/body")" "200 2"
check "open: 2 本目の herdr の tab 名は rmv-side-2" "$(grep -c -- '--label rmv-side-2 --no-focus' "$HLOG")" 1
check "POST /side/open: 起動中でも同じ返事の ＋ は同じ枝 (断らない)" "$(post /side/open "{\"name\":\"$MAIN2\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["n"])' "$TMP/body") $(grep -c -- '--label rmv-side-' "$HLOG")" "200 2 2"
check "POST /side/send: 起動中 (Claude がまだ) は打たずに queue に積む" "$(post /side/send "{\"parent\":\"$P\",\"n\":2,\"text\":\"x\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["queued"])' "$TMP/body") $(grep -c 'send-text wS:p3' "$HLOG")" "200 True 0"
check "POST /side/close: 起動中の枝も止める" "$(post /side/close "{\"parent\":\"$P\",\"n\":2}")" 200
check "close: tab を閉じる" "$(grep -c 'tab close wS:t3' "$HLOG")" 1
echo '{"sideCommand":"fakeclaude FAIL {session}"}' > "$STATE/config.json"
kill $SPID; wait $SPID 2>/dev/null; start
check "POST /side/open: 起動に失敗したら failed と理由" "$(post /side/open "{\"name\":\"$MAIN2\"}"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["state"], "run failed" in d["why"])' "$TMP/body")" "200 2 failed True"
check "失敗した tab は閉じる" "$(grep -c 'tab close wS:t4' "$HLOG")" 1
echo '{}' > "$STATE/config.json"
kill $SPID; wait $SPID 2>/dev/null; start
check "POST /side/open: 別の会話から 1 本 (合わせて 3 本)" "$(post /side/open '{"name":"20261129-100001-other.md"}')" 200
check "GET /side: all に全部の会話の枝 3 本" "$(side $MAIN 'len(d["all"])')" 3
check "既定の sideCommand は claude --resume <親> --fork-session" "$(grep -c "pane run wT:p5 claude --resume $Q --fork-session" "$HLOG")" 1
N0="$(wc -l < "$HLOG")"
check "POST /side/close: failed の枝は記録だけ消す" "$(post /side/close "{\"parent\":\"$P\",\"n\":2}")" 200
check "close: failed の × は herdr に触らない" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'tab close|send-text')" 0
# 1 本目の pane で別の会話が開かれた (枝の中で /clear・/resume など。端末は rmv が作った tab のまま) → gone。× は何も送らず、その tab を閉じる
sleep 1.1
rec 20261129-100200-another "c0000000-0000-4000-8000-000000000001" wS:p2 wS:t2
check "GET /side: pane に別の会話 → gone と理由" "$(side $MAIN '[(b["state"], b["why"]) for b in d["branches"]]')" "[('gone', 'pane で別の会話が開かれた')]"
check "POST /side/send: gone の枝には送らない" "$(post /side/send "{\"parent\":\"$P\",\"n\":1,\"text\":\"x\"}")" 409
N0="$(wc -l < "$HLOG")"
check "POST /side/close: gone の枝" "$(post /side/close "{\"parent\":\"$P\",\"n\":1}")" 200
check "close: gone の × は何も送らず、rmv が作った tab を閉じる" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'send-text|send-keys') $(tail -n +$((N0 + 1)) "$HLOG" | grep -c 'tab close wS:t2')" "0 1"
check "/history: × の後も枝の返事は一覧に出ない (/clear の後の sid も。side-sids)" "$(lst | grep -c -E '100100-side|100200-another')" 0
# 許可待ちの枝の × : /exit も Enter も打たずに tab を閉じる (Enter が許可のダイアログの『はい』を押さないように)
check "POST /side/open: 本筋からもう 1 本" "$(post /side/open "{\"name\":\"$MAIN\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["n"])' "$TMP/body")" "200 1"
side $MAIN 'd["branches"][0]["state"]' > /dev/null
python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); s["panes"]["wS:p6"]["status"]="blocked"; json.dump(s,open(sys.argv[1],"w"))' "$HS"
N0="$(wc -l < "$HLOG")"
# × の途中で tab を閉じられなかった: 502 で stopping のまま残り、閉じられるようになった後の GET /side で片付く
touch "$HS.closefail"
check "POST /side/close: tab を閉じられない時は 502" "$(post /side/close "{\"parent\":\"$P\",\"n\":1}")" 502
check "GET /side: 閉じられない間は stopping のまま残る" "$(side $MAIN '[b["state"] for b in d["branches"]]')" "['stopping']"
rm "$HS.closefail"
check "GET /side: 次の照らし合わせで片付く" "$(side $MAIN 'len(d["branches"])')" 0
check "close: 許可待ちには /exit も Enter も打たず tab を閉じる (3 回目で閉じた)" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'send-text|send-keys') $(tail -n +$((N0 + 1)) "$HLOG" | grep -c 'tab close wS:t6')" "0 3"
# live の枝の × : /exit を打ってから tab を閉じる
check "POST /side/close: live の枝" "$(post /side/close '{"parent":"'"$Q"'","n":1}')" 200
check "close: /exit を打ち tab を閉じる" "$(grep -c 'pane send-text wT:p5 /exit' "$HLOG") $(grep -c 'tab close wT:t5' "$HLOG")" "1 1"
check "GET /side: 全部消えた" "$(side $MAIN 'len(d["all"])')" 0
# herdr を起こし直して番号が使い回された: 枝の記録と同じ pane・tab 番号に別の端末 (user が新しく開いた会話)。枝として扱わない
U=99999999-9999-4999-8999-999999999999
post /side/open "{\"name\":\"$MAIN\"}" > /dev/null; side $MAIN 'd["branches"][0]["state"]' > /dev/null
read -r BP BT < <(python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[sys.argv[2]][0]; print(b["pane"], b["tab"])' "$STATE/side.json" "$P")
python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); s["panes"][sys.argv[2]]["term"]="term-user"; json.dump(s,open(sys.argv[1],"w"))' "$HS" "$BP"
sleep 1.1
rec 20261129-100300-user "$U" "$BP" "$BT"
check "GET /side: 端末が替わった pane → gone" "$(side $MAIN '[(b["state"], b["sid"]) for b in d["branches"]]')" "[('gone', None)]"
check "端末が替わった pane の会話を枝の sid にしない (一覧に出る)" "$(grep -c "$U" "$STATE/side-sids.txt") $(lst | grep -c 100300-user)" "0 1"
N0="$(wc -l < "$HLOG")"
check "POST /side/send: 端末が替わった pane には送らない" "$(post /side/send "{\"parent\":\"$P\",\"n\":1,\"text\":\"x\"}")" 409
check "POST /side/close: 端末が替わった pane の枝" "$(post /side/close "{\"parent\":\"$P\",\"n\":1}")" 200
check "close: 端末が替わった pane には何も送らず閉じない" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'send-text|send-keys|tab close') $(python3 -c 'import json,sys; print(sys.argv[2] in json.load(open(sys.argv[1]))["panes"])' "$HS" "$BP")" "0 True"
# 起動の途中 (tab を作った後、記録を書き戻す前) で rmv が落ちた: 起き直した後もその tab が記録にあり、× で閉じられる
echo '{"sideCommand":"fakeclaude SLOW {session}"}' > "$STATE/config.json"
kill $SPID; wait $SPID 2>/dev/null; start
post /side/open "{\"name\":\"$MAIN\"}" > /dev/null &
sleep 1; kill -9 $SPID; wait $SPID 2>/dev/null; sleep 1.5
echo '{}' > "$STATE/config.json"
start
read -r BP BT < <(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["next"] - 1)' "$HS" | sed 's/.*/wS:p& wS:t&/')
check "起き直した後: 落ちる前に作った tab が記録にある" "$(side $MAIN '[(b["state"] in ("starting", "live"), b.get("why")) for b in d["branches"]]')" "[(True, None)]"
N0="$(wc -l < "$HLOG")"
check "POST /side/close: 落ちる前に作った枝" "$(post /side/close "{\"parent\":\"$P\",\"n\":1}")" 200
check "close: 落ちる前に作った tab を閉じる" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c "tab close $BT")" 1
# 本筋でない行 (枝の行) を親にして ＋ はできない
check "POST /side/open: 枝の行からは開かない" "$(post /side/open '{"name":"20261129-100100-side.md"}')" 409
# ---- 💬 (POST /side/ask): 起動を待って送る・同じ返事は同じ枝・次の返事は新しい枝・上限 5 ----
echo '{"sideCommand":"fakeclaude HOLD --resume {session} --fork-session"}' > "$STATE/config.json"
kill $SPID; wait $SPID 2>/dev/null; start
paneof() { python3 -c 'import json,sys; print([b["pane"] for b in json.load(open(sys.argv[1]))[sys.argv[2]] if b["n"] == int(sys.argv[3])][0])' "$STATE/side.json" "$P" "$1"; }
sent() { grep -c "pane send-text $1 $2" "$HLOG"; }
setpane() { python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); s["panes"][sys.argv[2]].update(agent="claude", status=sys.argv[3]); json.dump(s,open(sys.argv[1],"w"))' "$HS" "$1" "$2"; }
ASK1='【サイドで聞く】10:00 の返事の 表 B
「B | 薄い見出し | ■■■■■ | ○ | 明るい背景向け」
これどうなん？'
check "POST /side/ask: サイドが無い時は起こして queue に積む" "$(post /side/ask "$(python3 -c 'import json,sys; print(json.dumps({"name": sys.argv[1], "text": sys.argv[2]}))' "$MAIN" "$ASK1")"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["state"], d["queued"])' "$TMP/body")" "200 1 starting True"
AP="$(paneof 1)"
setpane "$AP" working; sleep 1.2
check "ask: Claude が立ち上がっても入力待ちでない間は打たない" "$(grep -c "send-text $AP" "$HLOG")" 0
setpane "$AP" idle
for _ in $(seq 30); do [ "$(grep -c "send-text $AP" "$HLOG")" -gt 0 ] && break; sleep 0.2; done
check "ask: 入力待ちになったら押し直しなしで 1 回だけ届く (画面が読み直さなくても)" "$(grep -c "send-text $AP 【サイドで聞く】10:00 の返事の 表 B" "$HLOG")" 1
check "ask: 行の全文とひとことがそのまま届く" "$(python3 -c 'import sys; print(sys.argv[2] in open(sys.argv[1]).read())' "$HLOG" "$ASK1")" True
side $MAIN 'd' > /dev/null & R1=$!; side $MAIN 'd' > /dev/null & R2=$!; wait $R1 $R2
check "ask: 2 つの画面が同時に読み直しても 1 回のまま・queue は空" "$(grep -c "send-text $AP 【サイドで聞く】" "$HLOG") $(side $MAIN '[len(b["queue"]) for b in d["branches"]]')" "1 [0]"
check "POST /side/ask: 同じ返事の別のカードは同じ枝に続く (枝は 1 本)" "$(post /side/ask "{\"name\":\"$MAIN\",\"text\":\"2 つ目の問い\"}"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["queued"])' "$TMP/body") $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))[sys.argv[2]]))' "$STATE/side.json" "$P") $(sent "$AP" '2 つ目の問い')" "200 1 False 1 1"
check "POST /side/ask: 次の返事のカードは新しい枝" "$(post /side/ask "{\"name\":\"$MAIN2\",\"text\":\"次の返事への問い\"}"; python3 -c 'import json,sys; print("", json.load(open(sys.argv[1]))["n"])' "$TMP/body")" "200 2"
T2="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["ts"])' "$STATE/history/20261129-100002-main2.json")"
check "ask: 新しい枝は聞いている返事の行と時刻を持ち、その後に起きた" "$(side $MAIN '[(b["reply"], b["replyTs"], __import__("datetime").datetime.fromisoformat(b["made"].replace("Z", "+00:00")) >= __import__("datetime").datetime.fromisoformat(b["replyTs"])) for b in d["branches"] if b["n"] == 2]')" "[('$MAIN2', '$T2', True)]"
check "ask: 新しい枝はその返事の会話 (sid) を fork する" "$(grep -c "pane run $(paneof 2) fakeclaude HOLD --resume $P --fork-session" "$HLOG")" 1
post /side/open '{"name":"20261129-100001-other.md"}' > /dev/null
for i in 3 4; do post /side/open "{\"name\":\"20261129-10000$i-main$i.md\"}" > /dev/null; done
check "POST /side/ask: 5 本までは開ける" "$(side $MAIN 'len(d["all"])')" 5
check "POST /side/ask: 6 本目は上限の案内 (止まった枝も数える)" "$(post /side/ask '{"name":"20261129-100005-main5.md","text":"x"}') $(grep -c '5 本まで' "$TMP/body")" "409 1"
check "GET /side: 上限の一覧に聞いている返事の時刻" "$(side $MAIN 'all(x["ts"] for x in d["all"])')" True

# herdr が動いていない
kill $SPID; wait $SPID 2>/dev/null
STUB_DOWN=1 start
check "GET /side: herdr が動いていなければ herdr=false" "$(side $MAIN 'd["herdr"]')" False
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null

# ---- 画面: 余白の上のタブ (playwright の Chromium)。新しい state で起動し直す ----
STATE="$TMP/state2"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
: > "$HLOG"
rec 20261129-110000-main "$P" wS:p1 wS:t1
{ for i in $(seq 1 30); do printf '%s\\. 段落 %s の本文。\n\n' "$i" "$i"; done; } > "$STATE/history/20261129-110000-main.md"
start
uv run --with playwright python - "$BASE" "$STATE" "$HS" "$HLOG" "$P" "${SHOTS:-}" <<'PYEOF'
import json, os, sys, datetime
from playwright.sync_api import sync_playwright
base, state, hs, hlog, P, shots = sys.argv[1:7]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent).join('|')"
ON = "document.getElementById('side').classList.contains('on')"
SW = "document.getElementById('side').getBoundingClientRect().width"
def reply(name, sid, pane, body, prompt):  # 枝の返事の記録 (hook の代わり)
    ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
    open(f"{state}/history/{name}.md", "w").write(body)
with sync_playwright() as p:
    b = p.chromium.launch()
    pg = b.new_page(viewport={"width": 1700, "height": 800}, color_scheme="dark")
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000)
    pg.wait_for_function(ON, timeout=5000)
    delta = 1700 - pg.evaluate(SW)
    def width(w):
        pg.set_viewport_size({"width": int(w + delta), "height": 800}); pg.wait_for_timeout(250)
        return round(pg.evaluate(SW), 1)
    check("余白 360px: タブの列が出る (RM | ＋)", width(360) == 360 and pg.evaluate(ON) and pg.evaluate(TABS) == "RM|＋", (pg.evaluate(SW), pg.evaluate(TABS)))
    if shots: pg.screenshot(path=f"{shots}/w360.png")
    check("余白 359px: タブもサイドも出ない", width(359) == 359 and not pg.evaluate(ON) and not pg.locator("#stabs").is_visible(), pg.evaluate(SW))
    if shots: pg.screenshot(path=f"{shots}/w359.png")
    width(160); pg.locator('#reply [data-anchor="3"]').click(); pg.wait_for_timeout(300)
    check("余白 160px: カードは段の横 (今と同じ)", pg.evaluate("document.querySelectorAll('#margin .pin').length") == 1)
    if shots: pg.screenshot(path=f"{shots}/w160.png")
    width(159); pg.wait_for_timeout(200)
    check("余白 159px: カードは下の赤ペン欄 (今と同じ)", pg.evaluate("document.querySelectorAll('#pins .pin').length") == 1)
    if shots: pg.screenshot(path=f"{shots}/w159.png")
    # ズームを掛けた後の余白 (レイアウトの幅 offsetWidth) で 360px を見る。1.5 倍で 359/360 の境目を探して確かめる
    pg.evaluate("setPageZoom(1.5)"); pg.wait_for_timeout(250)
    # 外れた時に原因を分ける記録 (CI でたまに {359: False, 360: False}、2026-12-01。原因は resize の未着で、下の for の待ちで直した): #side の class が変わった通知 [時刻, 幅, 小数の幅, offsetWidth, on, html の class] と resize イベント [時刻, 'resize', 幅]
    pg.evaluate("""(() => { const el = document.getElementById('side'), html = document.documentElement; window.__sideLog = [];
      new MutationObserver(() => __sideLog.push([performance.now(), innerWidth, el.getBoundingClientRect().width / (parseFloat(html.style.zoom) || 1), el.offsetWidth, el.classList.contains('on'), html.className])).observe(el, { attributes: true, attributeFilter: ['class'] });
      addEventListener('resize', () => __sideLog.push([performance.now(), 'resize', innerWidth])); })()""")
    seen = {}; rows = {}
    for vw in range(2250, 2450):  # 1.5 倍では余白のレイアウト幅が viewport 1px で約 0.67px ずつ増える
        pg.evaluate("__sideLog.length = 0")
        pg.set_viewport_size({"width": vw, "height": 800}); t0 = pg.evaluate("performance.now()")
        # #side.on は画面の resize の受け手 (ui/redpen.js の renderSide) が付け直す。60ms 決め打ちでは CI で resize が未着のまま読んでいた (2026-12-01 rmv-utg: 360px の行で log が空 / 78.7ms に着)。
        # 試験の受け手は画面の後に足したので、この幅の resize が記録に出た時点で画面の受け手は済んでいる
        pg.wait_for_function("vw => __sideLog.some(e => e[1] === 'resize' && e[2] === vw)", arg=vw, timeout=5000)
        ow = pg.evaluate("document.getElementById('side').offsetWidth")
        if ow in (359, 360) and ow not in seen:
            seen[ow] = pg.evaluate(ON)
            # 時刻は t0 (viewport を変えた直後) からの ms。t0 より前に届いた通知は負のまま残す
            rows[ow] = {"vw": vw, "ow": ow, "on": seen[ow], **pg.evaluate("""t0 => ({ rectz: document.getElementById('side').getBoundingClientRect().width / (parseFloat(document.documentElement.style.zoom) || 1), dpr: devicePixelRatio,
              log: __sideLog.map(([t, ...r]) => [Math.round((t - t0) * 10) / 10, ...r]) })""", t0)}
        if len(seen) == 2: break
    ok = seen == {359: False, 360: True}
    if not ok and len(seen) == 2: pg.wait_for_timeout(500); rows[360]["on560"] = pg.evaluate(ON)  # 待てば出るか (再計算の遅れ) / 待っても出ないか (丸めの食い違い)
    elif not ok: rows["missing"] = [k for k in (359, 360) if k not in seen]; rows["on560"] = "取っていない"
    check("ズーム 1.5 倍: 余白 359px で出ず 360px で出る", ok, json.dumps(rows, ensure_ascii=False))
    pg.evaluate("setPageZoom(1)"); pg.wait_for_timeout(250)
    width(560)
    check("RM の札にカードの枚数", pg.evaluate(TABS) == "RM1|＋", pg.evaluate(TABS))
    pg.locator('#margin .pin button[data-x]').click(); pg.wait_for_timeout(200)
    # herdr が止まっている: RM だけ
    open(hs + ".down", "w").close(); pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_timeout(500)
    check("herdr が止まっている時は『RM』だけ", pg.evaluate(TABS) == "RM", pg.evaluate(TABS))
    if shots: pg.screenshot(path=f"{shots}/herdr-down.png")
    os.remove(hs + ".down"); pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS} === 'RM|＋'", timeout=5000)
    # ＋ で 1 本目
    pg.locator("#stabs .add").click()
    pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('サイド')", timeout=5000)
    check("＋: 『サイド』が増えて開く (絵文字なし)", pg.evaluate(TABS) == "RM|サイド×|＋", pg.evaluate(TABS))
    check("欄の見出しは『サイド 本筋の今から枝分け』", pg.evaluate("document.querySelector('#spanel .sh').textContent") == "サイド本筋の今から枝分け", pg.evaluate("document.querySelector('#spanel .sh').textContent"))
    check("欄の見出しにボタンは無い", pg.evaluate("document.querySelectorAll('#spanel .sh button').length") == 0)
    check("サイドを見ている間は余白のカードを隠す", pg.evaluate("getComputedStyle(document.getElementById('margin')).visibility") == "hidden")
    # 赤ペンを付けると RM に切り替わる (枝は残す)
    pg.locator('#reply [data-anchor="5"]').click(); pg.wait_for_timeout(300)
    check("サイドを見ている間に赤ペン → RM のタブ", pg.evaluate("document.querySelector('#stabs .cur')?.textContent") == "RM1", pg.evaluate("document.querySelector('#stabs .cur')?.textContent"))
    check("枝は side.json に残る", len(json.load(open(f"{state}/side.json"))[P]) == 1)
    # 返事の前から送れる。赤ペン 1 枚・送信欄に書きかけがある状態で、サイドの欄に本物のキーで打って ⌘+Enter → 枝にだけ送り、本筋には何も送らない
    RECTS = "JSON.stringify(['chat', 'proj', 'cmedia'].map((id) => { const r = document.getElementById(id).getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }))"
    rects = pg.evaluate(RECTS)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドに切り替えても送信欄・プロジェクト列・右下のギャラリーの位置は同じ", pg.evaluate(RECTS) == rects, (rects, pg.evaluate(RECTS)))
    pg.locator("#ctext").fill("書きかけ")
    pg.locator("#spanel textarea").click(); pg.keyboard.type("1 herdr の tab って何?"); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(800)
    log = open(hlog).read()
    check("サイドの欄から枝の pane に送る", "pane send-text wS:p2 1 herdr の tab って何?" in log)
    check("サイドの欄の数字キー・⌘+Enter は本筋に何も送らない", "send-text wS:p1" not in log and "send-keys wS:p1" not in log)
    pg.locator("#csend").click(); pg.wait_for_timeout(800)
    check("サイドを開いたまま、送信欄から本筋へ送れる", "send-text wS:p1 書きかけ" in open(hlog).read())
    check("送った文は自分の吹き出しで出る", pg.evaluate("document.querySelector('#spanel .q.wait')?.textContent") == "1 herdr の tab って何?")
    B = "b0000000-0000-4000-8000-0000000000aa"
    reply("20261129-110100-side", B, "wS:p2", "tab は同じ作業場所の中の別の画面。", "1 herdr の tab って何?")
    pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('別の画面')", timeout=6000)
    check("枝の返事がサイドの欄に出る", True)
    check("枝の返事は本文 (本筋) に出ない", "別の画面" not in pg.evaluate("document.getElementById('reply').innerText"))
    check("返事が来たら送った文の吹き出しは記録の 1 つだけ", pg.evaluate("document.querySelectorAll('#spanel .q').length") == 1 and pg.evaluate("document.querySelectorAll('#spanel .q.wait').length") == 0)
    # 枝の許可待ちは右の欄の許可待ちの行に出る
    json.dump({"id": "pm9", "tool": "Bash", "detail": "touch x", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "herdr_pane": "wS:p2"}, open(f"{state}/perm/herdr__wS-p2.json", "w"))
    pg.wait_for_function("document.body.innerText.includes('touch x')", timeout=6000)
    check("枝の許可待ちが画面に出る", True)
    os.remove(f"{state}/perm/herdr__wS-p2.json")
    if shots: pg.screenshot(path=f"{shots}/side1.png")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(200)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドのタブを押し直すと同じ枝", "別の画面" in pg.evaluate("document.querySelector('#spanel .sm').innerText"))
    # ＋ で 2 本目・3 本目 → 上限
    for n in (2, 3):
        pg.locator("#stabs .add").click(); pg.wait_for_function(f"document.querySelector('#stabs .cur')?.dataset.n === '{n}'", timeout=5000)
    check("2 本目は『サイド 2』", "サイド 2×" in pg.evaluate(TABS), pg.evaluate(TABS))
    check("上限 3 本: ＋ が押せない", pg.evaluate("document.querySelector('#stabs .add').disabled"))
    check("上限 3 本: 理由と枝の一覧 (× 付き) が出る", pg.evaluate("document.querySelectorAll('#snote button[data-p]').length") == 3 and "3 本まで" in pg.evaluate("document.getElementById('snote').innerText"))
    if shots: pg.screenshot(path=f"{shots}/side3.png")
    width(360); pg.wait_for_timeout(300)
    check("余白 360px で 3 本: 開いていないサイドの札が番号だけ", pg.evaluate(TABS) == "RM1|1×|2×|サイド 3×|＋", pg.evaluate(TABS))
    check("余白 360px で 3 本: 全部の札と ＋ が見える", pg.evaluate("(() => { const s = document.getElementById('stabs'); return s.scrollWidth <= s.clientWidth; })()"))
    if shots: pg.screenshot(path=f"{shots}/side3-360.png")
    width(560)
    # × で 2 本目を止める (確かめなし)
    pg.locator("#stabs button[data-n='2'] .x").click()
    pg.wait_for_function(f"!{TABS}.includes('サイド 2')", timeout=5000)
    check("× : 確かめずにその枝だけ止まる (tab を閉じる)", "tab close wS:t3" in open(hlog).read() and pg.evaluate(TABS) == "RM1|サイド×|サイド 3×|＋", pg.evaluate(TABS))
    check("× の後は ＋ がまた使える", not pg.evaluate("document.querySelector('#stabs .add').disabled"))
    # 起動し直した後: 番号順に戻り、RM が開いている
    pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('サイド 3')", timeout=5000)
    check("読み込み直すとタブが番号順に戻り、RM が開いている", pg.evaluate(TABS) == "RM|サイド×|サイド 3×|＋" and pg.evaluate("document.querySelector('#stabs .cur').dataset.n") == "0", pg.evaluate(TABS))
    # 勝手に止まった枝 (Claude が終わった): サイドを開いている間の読み直しで『止まった』と出て、× は何も送らず、rmv が作った tab を閉じる
    pg.locator("#stabs button[data-n='3']").click(); pg.wait_for_timeout(300)
    st = json.load(open(hs)); st["panes"]["wS:p4"]["agent"] = None; json.dump(st, open(hs, "w"))
    pg.wait_for_function("document.getElementById('spanel').innerText.includes('止まった')", timeout=6000)
    check("勝手に止まった枝は『止まった』と出る", True)
    n0 = len(open(hlog).read().splitlines())
    pg.locator("#stabs button[data-n='3'] .x").click(); pg.wait_for_function(f"!{TABS}.includes('サイド 3')", timeout=5000)
    acts = open(hlog).read().splitlines()[n0:]
    check("止まった枝の × は何も送らず、rmv が作った tab を閉じる", not [l for l in acts if "send-text" in l or "send-keys" in l] and "tab close wS:t4" in acts and len(json.load(open(f"{state}/side.json"))[P]) == 1, acts)
    pg.close()
    m = b.new_page(viewport={"width": 1700, "height": 800}, user_agent="Mozilla/5.0 (Linux; Android 14) Mobile")
    m.goto(base); m.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000); m.wait_for_timeout(2500)
    check("スマホ: タブもサイドも出ない", not m.evaluate(ON) and not m.locator("#stabs").is_visible())
    b.close()
print("FAIL" if fail else "ALL OK")
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
[ "$FAIL" = 0 ] && rm -rf "$TMP" || { echo "log: $TMP/server.log"; tail -20 "$TMP/server.log"; }
[ "$FAIL" = 0 ]
