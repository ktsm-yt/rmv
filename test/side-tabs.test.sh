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
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); [ -s "$HS.err" ] && tail -n 5 "$HS.err" | sed "s/^/  偽 herdr の記録 $(perl -MTime::HiRes=time -e 'printf "%.3f", time'): /"; fi; }
P=11111111-1111-4111-8111-111111111111 # 本筋の会話
Q=22222222-2222-4222-8222-222222222222 # 2 本目の本筋 (別の workspace)

# 偽の herdr: 状態は $HS (panes: pane_id → {tab, ws, agent, term})。pane run の cmd に FAIL があれば失敗、HOLD があれば Claude にならない (shell のまま)、SLOW があれば 2 秒かかる
export HS="$TMP/herdr.json" HLOG="$TMP/herdr.log"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"},"wT:p1":{"tab":"wT:t1","ws":"wT","agent":"claude"}}}' > "$HS"
cat > "$TMP/herdr" <<'STUB'
#!/usr/bin/env python3
import fcntl, json, os, sys, time
a = sys.argv[1:]; hs = os.environ["HS"]
# 状態のファイルは server が並べて呼ぶ stub と試験の hsedit が読み書きする。同じ鍵 ($HS.lock) を取って順に通し、書く時は書き終えた物と置き換える
# (鍵なしでは、書きかけの空のファイルを読んで落ちる・読んでから書き戻すまでにほかが書いた変更を消す、が起きて試験がたまに落ちた。2026-12-06 rmv-lkl)
lk = open(hs + ".lock", "w"); fcntl.flock(lk, fcntl.LOCK_EX)
# 外れた時に原因を分ける記録 ($HS.err): 状態のファイルが読めなかった (空・書きかけ) / 読んでから書き戻すまでに、ほかが書き換えていた (その変更を上書きで消す)
def note(m): open(hs + ".err", "a").write(f"{time.time():.3f} pid {os.getpid()} {' '.join(a[:2])}: {m}\n")
m0 = os.stat(hs).st_mtime_ns; raw = open(hs).read()
try: s = json.loads(raw)
except ValueError: note(f"読めなかった (長さ {len(raw)})"); raise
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
        fcntl.flock(lk, fcntl.LOCK_UN); time.sleep(2); fcntl.flock(lk, fcntl.LOCK_EX); m0 = os.stat(hs).st_mtime_ns; s = json.load(open(hs)); P = s["panes"]
    if "HOLD" not in a[3]: P[a[2]]["agent"] = "claude"
    out = {"result": {}}
elif k == "tab close":
    if os.path.exists(hs + ".closefail"): print("close failed", file=sys.stderr); sys.exit(1)
    for pid in [x for x, p in P.items() if p["tab"] == a[2]]: del P[pid]
    out = {"result": {}}
elif k == "pane send-text":
    if a[3] == "/exit" and a[2] in P: P[a[2]]["agent"] = None
    elif a[2] in P: P[a[2]]["buf"] = P[a[2]].get("buf", "") + a[3]  # 入力欄に溜める
    out = {"result": {}}
elif k == "pane send-keys":
    if os.path.exists(hs + ".failenter"): os.remove(hs + ".failenter"); print("enter failed", file=sys.stderr); sys.exit(1)  # 次の Enter を 1 回だけ落とす
    if a[2] in P and P[a[2]].get("buf"): P[a[2]].setdefault("sent", []).append(P[a[2]].pop("buf"))  # Enter で欄を 1 通として送る
    out = {"result": {}}
elif k == "pane read" and os.path.exists(hs + ".read"):  # 入力欄を画面として読ませる場面だけ (罫線 2 本の間に ❯ と欄の字)
    print("─────\n❯ " + P.get(a[2], {}).get("buf", "") + "\n─────")
elif k == "agent list": out = {"result": {"agents": [{"pane_id": x, "agent": "claude", "agent_status": "idle", "terminal_title": "", "tab_id": p["tab"]} for x, p in P.items() if p["agent"] == "claude"]}}
elif k == "tab list": out = {"result": {"tabs": [{"workspace_id": p["ws"], "tab_id": p["tab"], "number": int(p["tab"].split(":t")[1])} for p in P.values()]}}
elif k == "pane list": out = {"result": {"panes": [{"pane_id": x, "label": None} for x in P]}}
else: out = {"result": {}}
if os.stat(hs).st_mtime_ns != m0: note("読んだ後に書き換わっていた (その変更を上書きする)")
open(hs + ".tmp", "w").write(json.dumps(s)); os.replace(hs + ".tmp", hs)
if out is not None: print(json.dumps(out))
sys.exit(code)
STUB
chmod +x "$TMP/herdr"
# 試験から $HS を書き換える: hsedit '<s を書き換える python の文。引数は a[0]・a[1]>' [引数…]。偽 herdr と同じ鍵を取り、書き終えた物と置き換える
hsedit() { python3 -c 'import fcntl,json,os,sys; lk=open(sys.argv[1]+".lock","w"); fcntl.flock(lk,fcntl.LOCK_EX); s=json.load(open(sys.argv[1])); a=sys.argv[3:]; exec(sys.argv[2]); open(sys.argv[1]+".tmp","w").write(json.dumps(s)); os.replace(sys.argv[1]+".tmp",sys.argv[1])' "$HS" "$@"; }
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
hsedit 's["panes"]["wS:p6"]["status"]="blocked"' 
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
hsedit 's["panes"][a[0]]["term"]="term-user"' "$BP"
sleep 1.1
rec 20261129-100300-user "$U" "$BP" "$BT"
check "GET /side: 端末が替わった pane → gone" "$(side $MAIN '[(b["state"], b["sid"]) for b in d["branches"]]')" "[('gone', None)]"
check "端末が替わった pane の会話を枝の sid にしない (一覧に出る)" "$(grep -c "$U" "$STATE/side-sids.txt") $(lst | grep -c 100300-user)" "0 1"
N0="$(wc -l < "$HLOG")"
check "POST /side/send: 端末が替わった pane には送らない" "$(post /side/send "{\"parent\":\"$P\",\"n\":1,\"text\":\"x\"}")" 409
check "POST /side/close: 端末が替わった pane の枝" "$(post /side/close "{\"parent\":\"$P\",\"n\":1}")" 200
check "close: 端末が替わった pane には何も送らず閉じない" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'send-text|send-keys|tab close') $(python3 -c 'import json,sys; print(sys.argv[2] in json.load(open(sys.argv[1]))["panes"])' "$HS" "$BP")" "0 True"
# 枝の中で前からある会話 (R) を /resume した: R を枝の sid にせず (side-sids.txt に足さない)、× の後も一覧に出る
R=d0000000-0000-4000-8000-000000000001
rec 20261129-100400-resumed "$R" wT:p9 wT:t9
post /side/open "{\"name\":\"$MAIN\"}" > /dev/null; side $MAIN 'd["branches"][0]["state"]' > /dev/null
read -r BP BT < <(python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[sys.argv[2]][0]; print(b["pane"], b["tab"])' "$STATE/side.json" "$P")
sleep 1.1
rec 20261129-100410-fork "e0000000-0000-4000-8000-000000000001" "$BP" "$BT"
side $MAIN 'd["branches"][0]["sid"]' > /dev/null
sleep 1.1
rec 20261129-100420-resumed "$R" "$BP" "$BT"
check "GET /side: 枝の中で /resume → gone と理由" "$(side $MAIN '[(b["state"], b["why"]) for b in d["branches"]]')" "[('gone', 'pane で別の会話が開かれた')]"
check "/resume した会話を枝の sid にしない (一覧に前の記録と枝の pane の記録)" "$(grep -c "$R" "$STATE/side-sids.txt") $(lst | grep -o -E '1004[02]0-resumed' | wc -l | tr -d ' ')" "0 2"
post /side/close "{\"parent\":\"$P\",\"n\":1}" > /dev/null
check "× の後も /resume した会話は一覧に出る" "$(lst | grep -o -E '1004[02]0-resumed' | wc -l | tr -d ' ')" 2
# × を押さずに残した止まった枝 (gone、lost なし) の pane 番号を、herdr の起こし直しでほかの会話 (V) が使う: × の前から一覧に出る
V=f0000000-0000-4000-8000-000000000001
post /side/open "{\"name\":\"$MAIN\"}" > /dev/null; side $MAIN 'd["branches"][0]["state"]' > /dev/null
read -r BP BT < <(python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[sys.argv[2]][0]; print(b["pane"], b["tab"])' "$STATE/side.json" "$P")
sleep 1.1
rec 20261129-100500-fork "e0000000-0000-4000-8000-000000000002" "$BP" "$BT"
side $MAIN 'd["branches"][0]["sid"]' > /dev/null
hsedit 's["panes"][a[0]]["agent"]=None' "$BP"
check "GET /side: Claude が終わった枝 → gone (lost なし)" "$(side $MAIN '[(b["state"], b["why"], b.get("lost")) for b in d["branches"]]')" "[('gone', 'Claude が終わった', None)]"
hsedit 's["panes"][a[0]].update(agent="claude", term="term-reused")' "$BP"
sleep 1.1
rec 20261129-100510-reused "$V" "$BP" "$BT"
side $MAIN 'd["branches"][0]["state"]' > /dev/null
check "× の前: 止まった枝の pane 番号を使う会話は一覧に出て、止まった枝の返事は隠れたまま" "$(lst | grep -c 100510-reused) $(lst | grep -c 100500-fork) $(grep -c "$V" "$STATE/side-sids.txt")" "1 0 0"
N0="$(wc -l < "$HLOG")"
post /side/close "{\"parent\":\"$P\",\"n\":1}" > /dev/null
check "close: 番号を使い回された止まった枝には何も送らず閉じない" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c -E 'send-text|send-keys|tab close') $(side $MAIN 'len(d["all"])')" "0 0"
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
setpane() { hsedit 's["panes"][a[0]].update(agent="claude", status=a[1])' "$1" "$2"; }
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
# Enter だけ落ちた文を『もう一度送る』: 欄に残った本文に Enter だけ送り、本文は 1 回だけ届く
setpane "$AP" working; post /side/ask "{\"name\":\"$MAIN\",\"text\":\"Enter 落ちの問い\"}" > /dev/null
touch "$HS.failenter"; setpane "$AP" idle
for _ in $(seq 30); do [ "$(side $MAIN '[q["state"] for b in d["branches"] for q in b["queue"]]')" = "['sending']" ] && break; sleep 0.2; done
QID="$(side $MAIN '[q["id"] for b in d["branches"] for q in b["queue"]][0]')"
check "ask: Enter だけ落ちた文は送らず止まり、本文は欄に残る" "$(side $MAIN '[q["state"] for b in d["branches"] for q in b["queue"]]') $(python3 -c 'import json,sys; print(repr(json.load(open(sys.argv[1]))["panes"][sys.argv[2]].get("buf")))' "$HS" "$AP")" "['sending'] 'Enter 落ちの問い'"
touch "$HS.read"  # 欄が読めて本文と同じ時だけ Enter だけ送る
check "POST /side/queue: retry は 200" "$(post /side/queue "{\"parent\":\"$P\",\"n\":1,\"id\":\"$QID\",\"act\":\"retry\"}")" 200
for _ in $(seq 30); do [ "$(side $MAIN '[len(b["queue"]) for b in d["branches"]]')" = "[0]" ] && break; sleep 0.2; done
check "retry: 本文を打ち直さず Enter だけ送り、届いた 1 通に本文は 1 回だけ" "$(sent "$AP" 'Enter 落ちの問い') $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["panes"][sys.argv[2]].get("sent", [])[-1:])' "$HS" "$AP")" "1 ['Enter 落ちの問い']"
rm "$HS.read"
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

# ---- 画面: タブの列『メイン | 💬 時刻 × | ＋』と、カードの 💬 (playwright の Chromium)。新しい state で起動し直す ----
STATE="$TMP/state2"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
: > "$HLOG"
# 本筋の返事 6 つ (10:00〜10:05)。サイドは返事ごとに分かれる。一番新しい 10:05 は表 1 つと 30 段
python3 - "$STATE" "$P" <<'PY'
import json, sys
st, P = sys.argv[1:3]
for i in range(6):
    name = f"20261129-10{i:02d}00-main{i}"
    json.dump({"cwd": "/tmp/proj", "session_id": P, "ts": f"2026-11-29T10:{i:02d}:00+09:00", "terminal": None, "herdr_pane": "wS:p1", "herdr_tab": "wS:t1", "prompt": "依頼 " + name}, open(f"{st}/history/{name}.json", "w"))
    body = ("| 案 | 内容 | 理由 |\n|---|---|---|\n| A | 濃い見出し | 暗い背景で読める |\n| B | 薄い見出し | 明るい背景向け |\n\n" + "".join(f"{k}\\. 段落 {k} の本文。\n\n" for k in range(1, 31))) if i == 5 else f"1\\. 返事 {i} の本文。\n"
    open(f"{st}/history/{name}.md", "w").write(body)
PY
start
uv run --with playwright python - "$BASE" "$STATE" "$HS" "$HLOG" "$P" "${SHOTS:-}" <<'PYEOF'
import fcntl, json, os, re, sys, time, datetime
from playwright.sync_api import sync_playwright
base, state, hs, hlog, P, shots = sys.argv[1:7]
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
    if not cond and os.path.exists(hs + ".err"): print("".join(f"  偽 herdr の記録 {time.time():.3f}: {x}" for x in open(hs + ".err").readlines()[-5:]), end="")
TABS = "[...document.querySelectorAll('#stabs button')].map(b => b.textContent).join('|')"
CUR = "document.querySelector('#stabs .cur')?.dataset.n"
ON = "document.getElementById('side').classList.contains('on')"
SW = "(() => { const m = document.querySelector('main'), cs = getComputedStyle(m), z = parseFloat(document.documentElement.style.zoom) || 1; return m.getBoundingClientRect().width / z * m.clientWidth / m.offsetWidth - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight) - parseFloat(cs.getPropertyValue('--measure')) + 20; })()"  # 余白 = 重ねた時の #side の幅 (ui/redpen.js の renderSide と同じ計算)
SWAP = "document.documentElement.classList.contains('sswap')"
UA = "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"  # Galaxy Z Fold
ROWB = "【サイドで聞く】10:05 の返事の 表 B\n「B | 薄い見出し | 明るい背景向け」\n"
def log(): return open(hlog).read()
def hsedit(f):  # bash の hsedit と同じ: 偽 herdr と同じ鍵を取って $HS を書き換え、書き終えた物と置き換える
    with open(hs + ".lock", "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX); st = json.load(open(hs)); f(st)
        open(hs + ".tmp", "w").write(json.dumps(st)); os.replace(hs + ".tmp", hs)
def waitlog(s, t=8):  # 偽の herdr に s が届くまで待つ (枝の起動待ちはサーバーが 0.5 秒ごとに見る)
    end = time.time() + t
    while time.time() < end:
        if s in log(): return True
        time.sleep(0.2)
    return False
def branches(): return json.load(open(f"{state}/side.json")).get(P, [])
def reply(name, sid, pane, body, prompt):  # 枝の返事の記録 (hook の代わり)
    ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
    json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
    open(f"{state}/history/{name}.md", "w").write(body)
def card(pg, anchor): return pg.locator(".pin").filter(has=pg.locator(f'b[title="{anchor}"]'))
def pin(pg, anchor, comment="", mob=False):  # 行に赤ペン → ひとこと
    pg.locator(f'#reply [data-anchor="{anchor}"]').first.click(); pg.wait_for_timeout(300)
    if mob: pg.locator(f'#reply [data-anchor="{anchor}"] .addc').click(); pg.wait_for_timeout(300)
    if comment: card(pg, anchor).locator("textarea").fill(comment); pg.wait_for_timeout(100)
def ask(pg, anchor):  # カードの 💬 → サイドのタブへ切り替わるまで
    card(pg, anchor).locator(".ps").click()
    pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('💬')", timeout=8000)
def go(pg, text):  # ◀ で前の返事へ
    pg.evaluate("document.getElementById('prev').click()")
    pg.wait_for_function(f"document.querySelector('#reply')?.innerText.includes('{text}')", timeout=8000); pg.wait_for_timeout(600)
def rects(pg, ids): return pg.evaluate("ids => JSON.stringify(ids.map((id) => { const r = document.getElementById(id).getBoundingClientRect(); return [id, Math.round(r.x), Math.round(r.y), Math.round(r.width), Math.round(r.height)]; }))", ids)
def stable(pg, ids, label):  # メイン ⇄ 💬 を押す前後で、タブの列・帯・札 (・スマホの下の帯) が動かない
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300); r0 = rects(pg, ids)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(400); r1 = rects(pg, ids)
    check(label, r0 == r1 and pg.evaluate("document.body.classList.contains('side-open')") and not pg.locator("#reply").is_visible(), (r0, r1))
with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo")
    pg = ctx.new_page()
    pg.goto(base)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000)
    pg.wait_for_function(ON, timeout=5000)
    delta = 1700 - pg.evaluate(SW)
    def width(w):
        pg.set_viewport_size({"width": int(w + delta), "height": 800}); pg.wait_for_timeout(250)
        return round(pg.evaluate(SW), 1)
    check("余白 360px: タブの列が出る (メイン | ＋)、余白に重ねる形", width(360) == 360 and pg.evaluate(ON) and not pg.evaluate(SWAP) and pg.evaluate(TABS) == "メイン|＋", (pg.evaluate(SW), pg.evaluate(TABS)))
    if shots: pg.screenshot(path=f"{shots}/w360.png")
    check("余白 359px: タブの列は出て、返事の場所と入れ替える形 (item 257)", width(359) == 359 and pg.evaluate(ON) and pg.evaluate(SWAP) and pg.locator("#stabs").is_visible(), pg.evaluate(SW))
    width(160); pg.locator('#reply [data-anchor="3"]').click(); pg.wait_for_timeout(300)
    check("余白 160px: カードは段の横 (今と同じ)", pg.evaluate("document.querySelectorAll('#margin .pin').length") == 1)
    check("余白が足りない幅でもカードの 💬 を出す", pg.locator("#margin .pin .ps").is_visible())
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
        ow = int(pg.evaluate(SW) // 1)  # 判定は w < 360 なので切り捨てで 359 / 360 を見る
        if ow in (359, 360) and ow not in seen:
            seen[ow] = not pg.evaluate(SWAP)
            # 時刻は t0 (viewport を変えた直後) からの ms。t0 より前に届いた通知は負のまま残す
            rows[ow] = {"vw": vw, "ow": ow, "on": seen[ow], **pg.evaluate("""t0 => ({ rectz: document.getElementById('side').getBoundingClientRect().width / (parseFloat(document.documentElement.style.zoom) || 1), dpr: devicePixelRatio,
              log: __sideLog.map(([t, ...r]) => [Math.round((t - t0) * 10) / 10, ...r]) })""", t0)}
        if len(seen) == 2: break
    ok = seen == {359: False, 360: True}
    if not ok and len(seen) == 2: pg.wait_for_timeout(500); rows[360]["on560"] = not pg.evaluate(SWAP)  # 待てば出るか (再計算の遅れ) / 待っても出ないか (丸めの食い違い)
    elif not ok: rows["missing"] = [k for k in (359, 360) if k not in seen]; rows["on560"] = "取っていない"
    check("ズーム 1.5 倍: 余白 359px で入れ替え 360px で重ねる", ok, json.dumps(rows, ensure_ascii=False))
    pg.evaluate("setPageZoom(1)"); pg.wait_for_timeout(250)
    width(560)
    check("メインの札にカードの枚数", pg.evaluate(TABS) == "メイン1|＋", pg.evaluate(TABS))
    pg.locator('#margin .pin button[data-x]').click(); pg.wait_for_timeout(200)
    # herdr が止まっている: メインだけ
    open(hs + ".down", "w").close(); pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_timeout(500)
    check("herdr が止まっている時は『メイン』だけ", pg.evaluate(TABS) == "メイン", pg.evaluate(TABS))
    if shots: pg.screenshot(path=f"{shots}/herdr-down.png")
    os.remove(hs + ".down"); pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS} === 'メイン|＋'", timeout=5000)
    # 条件 1・7 (広い幅): 表の行に赤ペン → ひとこと → 💬 の 2 手。サイドが無いので起こし、立ち上がったら押し直しなしで行の全文とひとことが届く
    pin(pg, "表 B", "暗い背景だと読めない？")
    if shots: pg.screenshot(path=f"{shots}/ask-wide-0.png")
    ask(pg, "表 B")
    check("💬: サイドのタブが増えて開く。左端は『メイン』、札は返事の時刻", pg.evaluate(TABS) == "メイン1|💬 10:05×|＋", pg.evaluate(TABS))
    check("欄の見出しは『💬 10:05 10:05 の返事について』", pg.evaluate("document.querySelector('#spanel .sh').textContent") == "💬 10:0510:05 の返事について", pg.evaluate("document.querySelector('#spanel .sh').textContent"))
    check("欄の見出しにボタンは無い", pg.evaluate("document.querySelectorAll('#spanel .sh button').length") == 0)
    check("サイドを見ている間は余白のカードを隠す", pg.evaluate("getComputedStyle(document.getElementById('margin')).visibility") == "hidden")
    check("💬 (広い幅): 1 行目に返事の時刻と行、2 行目に行の全文、3 行目にひとことが枝に届く", waitlog("send-text wS:p2 " + ROWB + "暗い背景だと読めない？\n"), log()[-400:])
    check("💬: 枝は聞いた返事の行を持つ", [x.get("reply") for x in branches()] == ["20261129-100500-main5.md"], branches())
    check("💬: 聞いた文は自分の吹き出しで出る", pg.evaluate("[...document.querySelectorAll('#spanel .q')].some(q => q.textContent.startsWith('【サイドで聞く】10:05'))"))
    check("💬 の後もカードは本筋の下書きに残る (メイン 1)", pg.evaluate("document.querySelectorAll('#margin .pin').length") == 1 and pg.evaluate(TABS).startswith("メイン1|"), pg.evaluate(TABS))
    if shots: pg.screenshot(path=f"{shots}/ask-wide-1.png")
    # 条件 3: 同じ返事の別のカードから 💬 → 同じサイド。サイドを見ている間に赤ペンを付けるとメインに戻る (今と同じ)
    pin(pg, "5", "段 5 は？")
    check("サイドを見ている間に赤ペン → メインのタブ", pg.evaluate("document.querySelector('#stabs .cur')?.textContent") == "メイン2", pg.evaluate("document.querySelector('#stabs .cur')?.textContent"))
    ask(pg, "5")
    check("同じ返事の別のカードの 💬 は同じサイド (枝 1 本・タブの数は同じ)", len(branches()) == 1 and pg.evaluate(TABS) == "メイン2|💬 10:05×|＋" and waitlog("send-text wS:p2 【サイドで聞く】10:05 の返事の 5\n"), (branches(), pg.evaluate(TABS)))
    # 条件 5: 💬 の後も本筋へ送れる
    pg.locator("#send").click()
    check("💬 の後も赤ペンを本筋へ送れる (2 枚とも)", waitlog("send-text wS:p1 【赤ペン】(10:05 の返事へ)") and "表 B「B | 薄い見出し" in log() and "→ 段 5 は？" in log())
    # サイドの欄から送る。送信欄に書きかけがある状態で、サイドの欄に本物のキーで打って ⌘+Enter → 枝にだけ送り、本筋には何も送らない
    RECTS = "JSON.stringify(['chat', 'proj', 'cmedia'].map((id) => { const r = document.getElementById(id).getBoundingClientRect(); return [r.x, r.y, r.width, r.height]; }))"
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    rects0 = pg.evaluate(RECTS)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドに切り替えても送信欄・プロジェクト列・右下のギャラリーの位置は同じ", pg.evaluate(RECTS) == rects0, (rects0, pg.evaluate(RECTS)))
    n0 = log().count(" wS:p1 ")  # 本筋の pane への send-text・send-keys の数 (上で赤ペンを送った分を含む)
    pg.locator("#ctext").fill("書きかけ")
    pg.locator("#spanel textarea").click(); pg.keyboard.type("1 herdr の tab って何?"); pg.keyboard.press("Meta+Enter")
    check("サイドの欄から枝の pane に送る", waitlog("pane send-text wS:p2 1 herdr の tab って何?"))
    check("サイドの欄の数字キー・⌘+Enter は本筋に何も送らない", log().count(" wS:p1 ") == n0, log().splitlines()[-5:])
    pg.locator("#csend").click()
    check("サイドを開いたまま、送信欄から本筋へ送れる", waitlog("send-text wS:p1 書きかけ"))
    try: pg.wait_for_function("[...document.querySelectorAll('#spanel .q.wait')].pop()?.textContent === '1 herdr の tab って何?'", timeout=3000)
    except Exception: pass
    check("送った文は自分の吹き出しで出る", pg.evaluate("[...document.querySelectorAll('#spanel .q.wait')].pop()?.textContent") == "1 herdr の tab って何?", pg.evaluate("[...document.querySelectorAll('#spanel .q')].map(q => q.className + ':' + q.textContent.slice(0, 20))"))
    B = "b0000000-0000-4000-8000-0000000000aa"
    reply("20261129-110100-side", B, "wS:p2", "tab は同じ作業場所の中の別の画面。", "1 herdr の tab って何?")
    pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('別の画面')", timeout=6000)
    check("枝の返事がサイドの欄に出る", True)
    check("枝の返事は本文 (本筋) に出ない", "別の画面" not in pg.evaluate("document.getElementById('reply').innerText"))
    check("返事が来たら送った文の吹き出しは記録の 1 つだけ", pg.evaluate("[...document.querySelectorAll('#spanel .q')].filter(q => q.textContent === '1 herdr の tab って何?').map(q => q.className).join()") == "q")
    # 枝の許可待ちは右の欄の許可待ちの行に出る
    json.dump({"id": "pm9", "tool": "Bash", "detail": "touch x", "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "herdr_pane": "wS:p2"}, open(f"{state}/perm/herdr__wS-p2.json", "w"))
    pg.wait_for_function("document.body.innerText.includes('touch x')", timeout=6000)
    check("枝の許可待ちが画面に出る", True)
    os.remove(f"{state}/perm/herdr__wS-p2.json")
    if shots: pg.screenshot(path=f"{shots}/side1.png")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(200)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("サイドのタブを押し直すと同じ枝", "別の画面" in pg.evaluate("document.querySelector('#spanel .sm').innerText"))
    # 条件 8: サイドの返事は本筋と同じ整形 (表・番号の段・ⅰ・『決めること』の札)。余白 360px でも表は .tbl の中で横に送り、欄ははみ出さない
    reply("20261129-110200-side", B, "wS:p2", "| 案 | 内容 | 手軽さ | 効果 | 戻せる | 恒久 | Tier | 理由 |\n|---|---|---|---|---|---|---|---|\n| A | 濃い見出し | ■■■■□ | ■■■■■ | ○ | ○ | S | 暗い背景で読める |\n\n1\\. 見出しの地を濃くする。\n\nⅰ 手間は少ない\n\n**決めること**\nⅰ 見出しの色: A / B (推奨)\n", "表で比べて")
    pg.wait_for_function("document.querySelector('#spanel .sm .tbl')", timeout=6000)
    width(360); pg.wait_for_timeout(300)
    fit = pg.evaluate("(() => { const t = document.querySelector('#spanel .tbl'), sp = document.getElementById('spanel'); return [t.scrollWidth > t.clientWidth, sp.scrollWidth <= sp.clientWidth, !!document.querySelector('#spanel .a .blk .num'), [...document.querySelectorAll('#spanel .a .choice')].map((c) => !c.disabled && getComputedStyle(c).pointerEvents !== 'none'), [...document.querySelectorAll('#spanel .a .addc')].map((c) => getComputedStyle(c).display)]; })()")
    check("サイドの返事は本筋と同じ整形 (表・番号の段・札)、余白 360px で表だけ横に送り欄ははみ出さない。札は押せて『＋ ひとこと』は出ない (rmv-pka)", fit[0] and fit[1] and fit[2] and len(fit[3]) == 2 and all(fit[3]) and fit[4] == ["none"], fit)
    if shots: pg.screenshot(path=f"{shots}/side-format-360.png")
    width(560)
    # Hand off Main (item 258): 欄が空なら押せない。押すと枝を起こした本筋の返事の行へ /send で『欄の文 + 最後の返事の全文』が届き、メインのタブへ移る
    HB = "#spanel .sho button"
    pg.locator("#spanel textarea").fill("")
    check("Hand off Main: 欄が空なら押せない", pg.locator(HB).is_disabled() and pg.locator(HB).text_content() == "Hand off Main")
    sends = []
    pg.on("request", lambda r: sends.append(json.loads(r.post_data)) if r.url.endswith("/send") and r.method == "POST" else None)
    pg.locator("#spanel textarea").fill("Aでメインに戻して")
    pg.locator(HB).click()
    check("Hand off Main: 本筋の pane に頭の行・欄の文・最後の返事の全文の引用が届く", waitlog("send-text wS:p1 【サイドから】(10:05 の返事のサイド)\nAでメインに戻して\nサイドの最後の返事 (") and "「| 案 | 内容 |" in log() and "見出しの色: A / B (推奨)」" in log(), log()[-400:])
    check("Hand off Main: /send の送り先は枝の reply の行・focus は false", [(x.get("name"), x.get("focus")) for x in sends] == [("20261129-100500-main5.md", False)], sends)
    pg.wait_for_function(f"{CUR} === '0'", timeout=5000)
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    check("Hand off Main: 送れたらメインのタブへ移り、サイドは残り、欄は空", pg.evaluate(TABS).count("💬") == 1 and pg.locator("#spanel textarea").input_value() == "", pg.evaluate(TABS))
    # 条件 10・4: 次の返事 (10:04) のカードをひとこと空で 💬 → 新しいサイド。送らず、サイドの欄に引用が入り、そこで送ると届く
    go(pg, "返事 4")
    k0 = log().count("【サイドで聞く】10:04")
    pin(pg, "1"); ask(pg, "1")
    check("次の返事の 💬 は新しいサイド。札はその返事の時刻で、時刻の順に並ぶ", re.fullmatch(r"メイン1\|💬 10:04×\|💬 10:05×\|＋", pg.evaluate(TABS)) is not None and len(branches()) == 2, pg.evaluate(TABS))
    pg.wait_for_timeout(1200)
    sv = pg.locator("#spanel textarea").input_value()
    check("ひとことが空の 💬 は送らない", log().count("【サイドで聞く】10:04") == k0)
    chip = pg.evaluate("(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText; })()")
    check("ひとことが空の 💬 は欄を空にして焦点を置き、欄の上に引用の札を出す", sv == "" and chip.startswith("10:04 の返事の 1 「") and pg.evaluate("document.activeElement === document.querySelector('#spanel textarea')"), (sv, chip))
    if shots: pg.screenshot(path=f"{shots}/quote.png")
    pg.keyboard.type("ここ詳しく"); pg.locator("#spanel .si button").click()
    check("札を付けたまま送ると、頭に引用 2 行が付いて届く", waitlog("send-text wS:p3 【サイドで聞く】10:04 の返事の 1\n「") and "」\nここ詳しく" in log())
    pg.wait_for_timeout(800)
    check("送ったら札は消える", pg.evaluate("document.querySelector('#spanel .sq').hidden"))
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    ask(pg, "1"); pg.wait_for_timeout(800)  # カードは残る: メインへ戻って同じカードの 💬 をもう一度
    pg.locator("#spanel .sq button").click()
    pg.keyboard.type("札なし"); pg.locator("#spanel .si button").click()
    check("× で札を外して送ると、引用は付かない", waitlog("send-text wS:p3 札なし"))  # 引用が付けば文の頭は【サイドで聞く】になる
    # rmv-60u 案 B: 字が空でも札があれば引用 2 行だけを送る。字も札も無ければ送らない
    sides = []
    pg.on("request", lambda r: sides.append(json.loads(r.post_data)["text"]) if r.url.endswith("/side/send") and r.method == "POST" else None)
    pg.wait_for_timeout(800); k0 = log().count("send-text wS:p3")
    pg.locator("#spanel textarea").fill(""); pg.locator("#spanel .si button").click(); pg.wait_for_timeout(800)
    check("字も札も無い時は送らない", sides == [] and log().count("send-text wS:p3") == k0, (sides, k0))
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    ask(pg, "1"); pg.wait_for_timeout(800)
    pg.locator("#spanel .si button").click()
    t0 = time.time()
    while log().count("send-text wS:p3") == k0 and time.time() - t0 < 8: time.sleep(0.2)
    pg.wait_for_timeout(800)  # 2 回目が来ないのも見る。打った文の次の行は偽 herdr の次の呼び出し (引用の後に何も続かない)
    check("字が空・札ありで送ると、引用 2 行だけが 1 回届く", len(sides) == 1 and re.fullmatch(r"【サイドで聞く】10:04 の返事の 1\n「[^\n]+」", sides[0]) is not None and log().count("send-text wS:p3") == k0 + 1 and re.search("send-text wS:p3 " + re.escape(sides[0]) + r"\n([a-z]+ |$)", log()) is not None, (sides, log().count("send-text wS:p3") - k0))
    # rmv-2kz 案 A: 札と欄の書きかけは同じタブの読み直しで戻る (💬 のタブを押すと出る)。送った後に読み直すと札は戻らない
    def reload4():  # 読み直すと一番新しい返事・メインのタブに戻るので、10:04 の返事へ移って 10:04 の枝のタブを押す
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_timeout(1500)
        if "返事 4" not in pg.evaluate("document.querySelector('#reply').innerText"): go(pg, "返事 4")
        n4 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100400"))
        pg.locator(f"#stabs button[data-n='{n4}']").click(); pg.wait_for_timeout(800)
        return pg.evaluate("[(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText; })(), document.querySelector('#spanel textarea').value]")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    ask(pg, "1"); pg.wait_for_timeout(800); pg.keyboard.type("読み直す前の書きかけ")
    got = reload4()
    check("読み直した後に 💬 のタブを押すと、札と欄の書きかけが戻る", got[0].startswith("10:04 の返事の 1 「") and got[1] == "読み直す前の書きかけ", got)
    pg.locator("#spanel .si button").click()
    check("戻った札と書きかけで送ると、引用 2 行と字が届く", waitlog("」\n読み直す前の書きかけ"))
    pg.wait_for_timeout(800)
    got = reload4()
    check("送った後に読み直すと、札も書きかけも戻らない", got == ["", ""], got)
    # ＋ で 10:03・10:02・10:01 のサイド → 5 本
    for i in (3, 2, 1):
        go(pg, f"返事 {i}"); pg.locator("#stabs .add").click()
        pg.wait_for_function(f"document.querySelector('#stabs .cur')?.textContent.startsWith('💬 10:0{i}')", timeout=6000)
    check("＋: 表示中の返事のサイドを開く (5 本)", len(branches()) == 5, branches())
    pg.locator("#stabs .add").click(); pg.wait_for_timeout(800)
    check("＋: サイドがある返事では増やさずそこへ移る", len(branches()) == 5 and pg.evaluate("document.querySelector('#stabs .cur')?.textContent").startswith("💬 10:01"))
    # 条件 9: 6 本目は案内
    go(pg, "返事 0")
    check("上限 5 本: ＋ が押せない", pg.evaluate("document.querySelector('#stabs .add').disabled"))
    check("上限 5 本: 理由と枝の一覧 (× 付き) が出る", pg.evaluate("document.querySelectorAll('#snote button[data-p]').length") == 5 and "5 本まで" in pg.evaluate("document.getElementById('snote').innerText"))
    pin(pg, "1", "6 本目"); card(pg, "1").locator(".ps").dispatch_event("click"); pg.wait_for_timeout(800)  # 余白のカードは上限の一覧の下になるので、押す動きだけ送る
    check("上限 5 本: 💬 は理由を出し、カードは残る", "5 本まで" in pg.evaluate("document.getElementById('snote').innerText") and card(pg, "1").count() == 1 and len(branches()) == 5 and "6 本目" not in log())
    if shots: pg.screenshot(path=f"{shots}/side5.png")
    width(360); pg.locator("#stabs .sl button").first.click(); pg.wait_for_timeout(400)
    t = pg.evaluate(TABS).split("|")
    check("余白 360px で 5 本: 選んでいない札は時刻だけ、メインと ＋ は両端", t[0].startswith("メイン") and t[-1] == "＋" and t[1] == "💬 10:01×" and t[2:-1] == ["10:02×", "10:03×", "10:04×", "10:05×"], t)
    check("余白 360px で 5 本: ＋ は列の中に見える", pg.evaluate("(() => { const s = document.getElementById('stabs').getBoundingClientRect(), a = document.querySelector('#stabs .add').getBoundingClientRect(); return a.right <= s.right + 1 && a.left >= s.left; })()"))
    if shots: pg.screenshot(path=f"{shots}/side5-360.png")
    width(560)
    # × で 10:03 の枝を止める (確かめなし)
    n3 = next(x["n"] for x in branches() if x["reply"] == "20261129-100300-main3.md")
    pg.locator(f"#stabs button[data-n='{n3}'] .x").click()
    pg.wait_for_function(f"!{TABS}.includes('10:03')", timeout=5000)
    check("× : 確かめずにその枝だけ止まる (tab を閉じる)", "tab close wS:t4" in log() and len(branches()) == 4, pg.evaluate(TABS))
    check("× の後は ＋ がまた使える", not pg.evaluate("document.querySelector('#stabs .add').disabled"))
    # 起動し直した後: 時刻の順に戻り、メインが開いている
    pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:01')", timeout=5000)
    check("読み込み直すとタブが時刻の順に戻り、メインが開いている", re.fullmatch(r"メイン\d*\|💬 10:01×\|💬 10:02×\|💬 10:04×\|💬 10:05×\|＋", pg.evaluate(TABS)) is not None and pg.evaluate(CUR) == "0", pg.evaluate(TABS))
    # 勝手に止まった枝 (Claude が終わった): サイドを開いている間の読み直しで『止まった』と出て、× は何も送らず、rmv が作った tab を閉じる
    n1 = next(x["n"] for x in branches() if x["reply"] == "20261129-100100-main1.md")
    pg.locator(f"#stabs button[data-n='{n1}']").click(); pg.wait_for_timeout(300)
    hsedit(lambda st: st["panes"]["wS:p6"].update(agent=None))
    pg.wait_for_function("document.getElementById('spanel').innerText.includes('止まった')", timeout=6000)
    check("勝手に止まった枝は『止まった』と出る", True)
    a0 = len(log().splitlines())
    pg.locator(f"#stabs button[data-n='{n1}'] .x").click(); pg.wait_for_function(f"!{TABS}.includes('10:01')", timeout=5000)
    acts = log().splitlines()[a0:]
    check("止まった枝の × は何も送らず、rmv が作った tab を閉じる", not [l for l in acts if "send-text" in l or "send-keys" in l] and "tab close wS:t6" in acts and len(branches()) == 3, acts)
    # 条件 6: 広い ⇄ 狭いで、選んでいたサイドと下書き・本筋のピンが残る。狭い幅ではタブの列が帯の下に出て返事と入れ替わる
    pg.reload(); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000)
    pin(pg, "7")
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(300)
    pg.locator("#spanel textarea").fill("幅を変えても残る下書き")
    keep = lambda: (pg.evaluate(CUR), pg.locator("#spanel textarea").input_value(), pg.evaluate(TABS).split("|")[0])
    k1 = keep()
    if shots: pg.screenshot(path=f"{shots}/keep-wide-0.png")
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)
    k2 = keep()
    check("狭い幅 (640): タブの列が出て、サイドが返事と入れ替わる", pg.evaluate(ON) and pg.locator("#stabs").is_visible() and pg.locator("#spanel").is_visible() and not pg.locator("#reply").is_visible())
    if shots: pg.screenshot(path=f"{shots}/keep-narrow.png")
    pg.locator("#spanel textarea").scroll_into_view_if_needed(); pg.mouse.move(320, 400); pg.mouse.wheel(0, -60); pg.wait_for_timeout(400)  # サイドの欄が画面の下の方にある時 (前は赤ペンの欄が下半分を隠した)
    ov = pg.evaluate("() => { const t = document.querySelector('#tray').getBoundingClientRect(), s = document.querySelector('#spanel textarea').getBoundingClientRect(); return [t.top < s.bottom && s.top < t.bottom, getComputedStyle(document.querySelector('#tray')).position, Math.round(t.top), Math.round(s.bottom)]; }")
    check("狭い幅: サイドを見ている間、赤ペンの欄は下に貼り付かず、サイドの欄と重ならない", ov[:2] == [False, "static"], ov)
    width(560); k3 = keep()
    check("広い → 狭い → 広いで、選んでいたサイド・欄の字・メインの札の数が同じ", k1 == k2 == k3 and k1[0] == "1" and k1[2] == "メイン1", (k1, k2, k3))
    if shots: pg.screenshot(path=f"{shots}/keep-wide-1.png")
    # 狭い幅 (PC 640): 位置が動かない・💬 が届く
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)
    stable(pg, ["stabs", "bar", "chips"], "狭い幅: メイン ⇄ 💬 でタブの列・帯・札が動かない")
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    check("狭い幅: メインに戻ると赤ペンの欄はまた下に貼り付く", pg.evaluate("getComputedStyle(document.querySelector('#tray')).position") == "sticky" and pg.locator("#tray").is_visible())
    pin(pg, "表 B", "狭い幅から"); ask(pg, "表 B")
    check("💬 (狭い幅 640): 行の全文とひとことが届く", waitlog("send-text wS:p2 " + ROWB + "狭い幅から\n"))
    if shots: pg.screenshot(path=f"{shots}/ask-narrow.png")
    # ---- サイドの返事への赤ペン (rmv-pka): 行・『決めること』の札を押すと欄の上に青い札。『送信』でその枝、『Hand off Main』で本筋へ。P1〜P13 は計画 (item 269) の試験の番号 ----
    pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(500)
    STA, SB, SPIN = "#spanel .si textarea", "#spanel .si button", "#spanel .sp .spin"
    chips = lambda: pg.evaluate("[...document.querySelectorAll('#spanel .sp .spin')].map((n) => [n.querySelector('b').title, n.querySelector('.pk').textContent, n.querySelector('textarea').value])")
    SON = "[...document.querySelectorAll('#spanel .a .choice.on')].map((c) => c.dataset.c).join()"
    PINNED = "[...document.querySelectorAll('#spanel .a .pinned')].map((r) => r.dataset.anchor).join()"
    ACT = "(() => { const a = document.activeElement; return a?.closest('.spin') ? 'spin' : a?.matches('#spanel .si textarea') ? 'sta' : a?.tagName ?? ''; })()"
    def tab(n): pg.locator(f"#stabs button[data-n='{n}']").click(); pg.wait_for_timeout(400)
    TA = pg.locator("#spanel .sm > .a", has=pg.locator(".tbl"))  # 表・番号の段・『決めること』のある枝の返事 (上の条件 8 で足した物)
    def row(a, ans=None): return (ans or TA).locator(f'[data-anchor="{a}"]').first
    CH = lambda c: TA.locator(f'.choice[data-c="{c}"]')
    def unpin_all():  # 札の × を全部押す (次の段を札なしで始める)
        while pg.locator(SPIN).count(): pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(150)
    def sent_p(pane): return log().count(f" {pane} ")  # その pane への send-text・send-keys の数
    def blk(label, f):  # 1 つの段が例外で止まっても次の段を回す (直す前の版で FAIL を数えるため)
        try: f()
        except Exception as e: check(label, False, repr(e)[:300])
    def reply_at(name, sid, pane, body, prompt, ts):  # 時刻を決めて枝の返事を記録する (同じ秒の返事 2 つ)
        json.dump({"cwd": "/tmp/proj", "session_id": sid, "ts": ts, "herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t"), "prompt": prompt}, open(f"{state}/history/{name}.json", "w"))
        open(f"{state}/history/{name}.md", "w").write(body)
    tab(1); pg.wait_for_function("document.querySelector('#spanel .sm .tbl')", timeout=6000)
    class _At:  # 表の返事の札の時刻 (同じ分の返事が増えると秒まで出る。札の字は押した時の時刻)
        def __format__(self, spec): return TA.get_attribute("data-at")
    AT = _At()
    class _Lb:
        def __format__(self, spec): return f"{AT} の返事の 決めること-ⅰ「ⅰ 見出しの色: A / B (推奨)」"
    LB = _Lb()
    if shots: pg.screenshot(path=f"{shots}/pin-wide-0.png")
    def p1():  # P1: 行を押す → 札 → ひとこと → 送信。枝の pane にだけ届き、本筋の pane と本筋の下書きの数は変わらない
        m0, a0, s0 = pg.evaluate(TABS).split("|")[0], sent_p("wS:p1"), log().count("send-text wS:p2 ")
        row("表 A").click(); pg.wait_for_timeout(300)
        check("P1 サイドの行を押すと欄の上に青い札 (頭に返事の時刻と行)、焦点は札のひとこと欄", chips() == [[f"{AT} の返事の 表 A", "", ""]] and pg.evaluate(ACT) == "spin" and pg.evaluate(PINNED) == "表 A", (chips(), pg.evaluate(ACT), pg.evaluate(PINNED)))
        check("P1 タブにその枝の青い札の数", pg.locator("#stabs button[data-n='1'] small.bn").text_content() == "1")
        pg.keyboard.type("暗くて読めない")
        if shots: pg.screenshot(path=f"{shots}/pin-wide-1.png")
        pg.locator(SB).click()
        check("P1 送信: 札の行『時刻 の返事の 表 A「行」→ ひとこと』がその枝の pane に届く", waitlog(f"send-text wS:p2 {AT} の返事の 表 A「") and "」→ 暗くて読めない" in log(), log()[-300:])
        pg.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000)
        check("P1 本筋の pane には何も届かず、本筋の下書きの数も同じ。送れた札は消える", sent_p("wS:p1") == a0 and pg.evaluate(TABS).split("|")[0] == m0 and log().count("send-text wS:p2 ") == s0 + 1 and pg.evaluate(PINNED) == "", (sent_p("wS:p1") - a0, pg.evaluate(TABS), log().count("send-text wS:p2 ") - s0))
    blk("P1", p1)
    def p2():  # P2: 欄が空でも札だけで送れる
        n0 = len(sides)
        row("1").click(); pg.wait_for_timeout(300); pg.locator(SB).click()
        check("P2 欄が空でも札だけで送れる", waitlog(f"send-text wS:p2 {AT} の返事の 1「"), log()[-200:])
        pg.wait_for_timeout(500)
        check("P2 /side/send は 1 回で、文は札の行 1 行だけ", len(sides) == n0 + 1 and re.fullmatch(rf"{re.escape(f'{AT}')} の返事の 1「見出しの地を濃くする。[^\n]*」", sides[-1]) is not None, sides[n0:])
    blk("P2", p2)
    def p3():  # P3: 押し直し・× ・画像・同じ秒の返事
        row("表 A").click(); pg.wait_for_timeout(200); row("表 A").click(); pg.wait_for_timeout(200)
        check("P3 ひとことの無い札の行をもう一度押すと札が外れる", chips() == [] and pg.evaluate(PINNED) == "", chips())
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("残す"); pg.locator(STA).click(); row("表 A").click(); pg.wait_for_timeout(200)
        check("P3 ひとことのある札の行をもう一度押すと、外さず札の欄に焦点", chips() == [[f"{AT} の返事の 表 A", "", "残す"]] and pg.evaluate(ACT) == "spin", (chips(), pg.evaluate(ACT)))
        pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(200)
        check("P3 札の × は字があっても外し、焦点はサイドの欄へ", chips() == [] and pg.evaluate(ACT) == "sta", (chips(), pg.evaluate(ACT)))
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000); tab(1)
        check("P3 外した札は読み直しても戻らない", chips() == [] and pg.locator("#stabs button[data-n='1'] small.bn").count() == 0, chips())
        img = f"{state}/pic.png"; open(img, "wb").write(__import__("base64").b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="))
        ts = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        reply_at("20261129-110300-side", B, "wS:p2", f"絵を貼る\n{img}\n", "絵は？", ts)
        reply_at("20261129-110301-side", B, "wS:p2", "1\\. 同じ秒の返事の段\n", "同じ秒 1", ts)
        reply_at("20261129-110302-side", B, "wS:p2", "1\\. 同じ秒の返事の段\n", "同じ秒 2", ts)
        pg.wait_for_function("document.querySelectorAll('#spanel .sm > .a').length >= 5 && document.querySelector('#spanel .sm .media img')", timeout=6000)
        pg.locator("#spanel .sm .media img").first.dispatch_event("click"); pg.wait_for_timeout(300)
        check("P3 サイドの返事の画像を押しても札はできない", chips() == [], chips())
        A2, A3 = pg.locator("#spanel .sm > .a").nth(-2), pg.locator("#spanel .sm > .a").nth(-1)
        row("1", A2).click(); pg.wait_for_timeout(200); row("1", A3).click(); pg.wait_for_timeout(200)
        at2 = A2.get_attribute("data-at")
        check("P3 同じ秒の返事 2 つの同じ番号の行は別の札 (時刻は秒まで)", len(chips()) == 2 and chips()[0][0] == chips()[1][0] == f"{at2} の返事の 1" and at2.count(":") == 2 and pg.evaluate("document.querySelectorAll('#spanel .a .pinned').length") == 2, (chips(), at2))
        unpin_all()
    blk("P3", p3)
    def p10_13():  # P10〜P13: 『決めること』の札 (d495770 の札の試験を青い札の形に替えた物)
        pg.locator(STA).fill("先に書いた字"); pg.evaluate("document.activeElement.blur()")
        if shots: pg.screenshot(path=f"{shots}/chip-wide-0.png")
        s0 = sent_p("wS:p2")
        CH("B").click(); pg.wait_for_timeout(200)
        check("P10 札を押すと欄の上に青い札『時刻 の返事の 決めること-ⅰ → B』、欄の字はそのまま", chips() == [[f"{AT} の返事の 決めること-ⅰ", "→ B", ""]] and pg.locator(STA).input_value() == "先に書いた字" and pg.evaluate(SON) == "B", (chips(), pg.locator(STA).input_value(), pg.evaluate(SON)))
        check("P10 札を押しただけでは送らず、焦点は欄にも札にも移らない", sent_p("wS:p2") == s0 and pg.evaluate(ACT) not in ("spin", "sta", "TEXTAREA"), pg.evaluate(ACT))
        if shots: pg.screenshot(path=f"{shots}/chip-wide-1.png")
        CH("A").click(); pg.wait_for_timeout(200)
        check("P13 同じ問いで別の札を押すと置き換え (札は 1 つ)", chips() == [[f"{AT} の返事の 決めること-ⅰ", "→ A", ""]] and pg.evaluate(SON) == "A", (chips(), pg.evaluate(SON)))
        CH("A").click(); pg.wait_for_timeout(200)
        check("P13 同じ札をもう一度押すと外れる (ひとことが無ければ札ごと)", chips() == [] and pg.evaluate(SON) == "", (chips(), pg.evaluate(SON)))
        CH("B").click(); pg.wait_for_timeout(200); pg.locator(SPIN).first.locator("textarea").fill("理由も"); CH("B").click(); pg.wait_for_timeout(200)
        check("P13 ひとことがあれば、同じ札で選びだけ外れて札は残る", chips() == [[f"{AT} の返事の 決めること-ⅰ", "", "理由も"]] and pg.evaluate(SON) == "", (chips(), pg.evaluate(SON)))
        CH("B").click(); pg.wait_for_timeout(200); pg.locator(SPIN).first.locator("button").click(); pg.wait_for_timeout(200)
        check("P13 青い札の × で札の印も行の印も外れる", chips() == [] and pg.evaluate(SON) == "" and pg.evaluate(PINNED) == "", (chips(), pg.evaluate(SON), pg.evaluate(PINNED)))
        CH("B").click(); pg.wait_for_timeout(200)
        n4 = next(x["n"] for x in branches() if x["reply"].startswith("20261129-100200"))
        tab(n4); other = (pg.locator(SPIN).count(), pg.locator(STA).input_value()); tab(1)
        check("P12 札を押した枝から別の枝へ移ると青い札は出ず、戻ると出る", other == (0, "") and chips() == [[f"{AT} の返事の 決めること-ⅰ", "→ B", ""]] and pg.evaluate(SON) == "B", (other, chips()))
        a0 = sent_p("wS:p1"); pg.locator(SB).click()
        check("P11 送信: 札の行 → 欄の字の順でその枝の pane に届く", waitlog(f"send-text wS:p2 {LB}→ B\n先に書いた字"), log()[-300:])
        pg.wait_for_function("document.querySelector('#spanel .sp').hidden", timeout=5000)
        check("P11 本筋の pane には届かず、送れた札と印と欄の字が消える", sent_p("wS:p1") == a0 and pg.evaluate(SON) == "" and pg.locator(STA).input_value() == "", (sent_p("wS:p1") - a0, pg.evaluate(SON)))
    blk("P10〜P13", p10_13)
    def p14():  # P14: 青い札のひとこと欄とサイドの欄は、字の量で縦に伸びる (欄の中を送らずに全部読める)。札 1 枚なら、書きすぎても送る箱は欄 1 つだけ (札の列は送らない)
        F = f"{SPIN} textarea"
        box = lambda sel: pg.evaluate("(s) => { const t = document.querySelector(s); return [t.clientHeight, t.scrollHeight]; }", sel)
        unpin_all(); row("表 A").click(); pg.wait_for_timeout(300)
        h0 = box(F)[0]
        pg.locator(F).fill("\n".join(f"{i} 行目" for i in range(1, 7))); pg.wait_for_timeout(200)
        (ch, sh), (pc, ps) = box(F), box("#spanel .sp")
        check("P14 ひとこと欄は 6 行書くと 6 行ぶんに伸び、欄の中も札の列も送らずに全部読める", ch >= h0 * 4 and sh <= ch + 1 and ps <= pc + 1, (h0, ch, sh, pc, ps))
        pg.locator(F).fill("折り返すだけの長い 1 行。" * 20); pg.wait_for_timeout(200)
        ch, sh = box(F)
        check("P14 改行の無い長い 1 行も、折り返した行数ぶんに伸びる", ch >= h0 * 2 and sh <= ch + 1, (h0, ch, sh))
        s0 = box(STA)[0]
        pg.locator(STA).fill("\n".join(f"{i} 行目" for i in range(1, 9))); pg.wait_for_timeout(200)
        (ch, sh), sm, bb = box(STA), box("#spanel .sm")[0], pg.locator(SB).bounding_box()
        check("P14 サイドの欄も 8 行書くと 8 行ぶんに伸び、返事の箱と『送信』は画面の中に残る", ch > s0 and sh <= ch + 1 and sm >= 100 and bb["y"] + bb["height"] <= 800, (s0, ch, sh, sm, bb))
        if shots: pg.screenshot(path=f"{shots}/grow-wide.png")
        pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(500)  # 狭い幅: サイドが返事と入れ替わり、枠の高さは中身で決まる
        (ch, sh), (c2, s2) = box(F), box(STA)
        check("P14 狭い幅 (640) でも、ひとこと欄とサイドの欄は欄の中を送らずに全部読める", ch >= h0 * 2 and sh <= ch + 1 and c2 > s0 and s2 <= c2 + 1, (h0, ch, sh, s0, c2, s2))
        if shots: pg.locator("#spanel .si").scroll_into_view_if_needed(); pg.screenshot(path=f"{shots}/grow-narrow.png")
        pg.set_viewport_size({"width": 1700, "height": 800}); pg.wait_for_timeout(500)
        pg.locator(F).fill("\n".join(f"{i} 行目" for i in range(1, 61))); pg.wait_for_timeout(200)
        (ch, sh), (pc, ps) = box(F), box("#spanel .sp")
        check("P14 札 1 枚に書きすぎた時、送る箱はひとこと欄だけ (札の列は送らない)", sh > ch and ps <= pc + 1, (ch, sh, pc, ps))
        pg.locator(STA).fill(""); unpin_all()
    blk("P14", p14)
    def p6():  # P6: サイドの中の ⌘+Enter は、本筋に下書きがあっても本筋の『送信』を押さない
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        if not pg.evaluate("document.querySelectorAll('#margin .pin').length"): pin(pg, "7", "本筋の下書き")
        m0 = pg.evaluate(TABS).split("|")[0]; tab(1)
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        pg.locator(SB).focus(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1000)  # 札が無くても見られる所を先に (直す前の版はここで本筋の『送信』を押す)
        check("P6 『送信』に焦点の ⌘+Enter は、本筋に下書きがあっても本筋の『送信』を押さない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0, (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0, pg.evaluate(TABS)))
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("x")
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        for sel in (SB, "#spanel .sho button", f"{SPIN} button"):
            pg.locator(sel).first.focus(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(300)
        for mod in ("metaKey", "ctrlKey"):
            pg.locator(f"{SPIN} textarea").first.evaluate(f"(f) => f.dispatchEvent(new KeyboardEvent('keydown', {{ key: 'Enter', {mod}: true, isComposing: true, bubbles: true, cancelable: true }}))")
        pg.wait_for_timeout(1000)
        check("P6 送信・Hand off Main・札の × に焦点の ⌘+Enter、札の欄で変換中の ⌘/Ctrl+Enter は、どの pane にも送らない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0 and chips()[0][2] == "x", (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0, pg.evaluate(TABS), chips()))
        unpin_all(); pg.locator(STA).click(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(1000)
        check("P6 空のサイドの欄の ⌘+Enter は、どの pane にも送らない", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and pg.evaluate(TABS).split("|")[0] == m0, (sent_p("wS:p1") - a0, sent_p("wS:p2") - s0))
    blk("P6", p6)
    def p7():  # P7: 送るのが遅い間に書き換えた札は残り、同じ札を二重に送らない
        # /side/send は試験が放すまで止める (時間で待たない)。呼ばれた数も数える
        pg.evaluate("(() => { const f = window.__f = window.fetch; window.__n = 0; window.fetch = (u, o) => String(u).includes('/side/send') ? (window.__n++, new Promise((r) => { window.__rel = r; }).then(() => f(u, o))) : f(u, o); })()")
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("元の字"); CH("B").click(); pg.wait_for_timeout(200)
        n0, s0 = len(sides), log().count("send-text wS:p2 ")
        pg.locator(SB).click(); pg.wait_for_function("window.__n === 1", timeout=5000)
        pg.locator(SPIN).first.locator("textarea").fill("書き換えた字")
        pg.locator(SPIN).nth(1).locator("button").click(); pg.wait_for_timeout(100); CH("B").click(); pg.wait_for_timeout(100)  # 外して同じ行・同じ字で作り直す
        dis = pg.locator(SB).is_disabled()
        pg.locator(STA).click(); pg.keyboard.press("Meta+Enter"); pg.wait_for_timeout(300)
        calls = pg.evaluate("window.__n"); pg.evaluate("window.__rel()")
        pg.wait_for_function("!document.querySelector('#spanel .si button').disabled", timeout=5000); pg.wait_for_timeout(800)
        check("P7 送っている間は『送信』が押せず、⌘+Enter でも二重に送らない (1 通)", dis and calls == 1 and len(sides) == n0 + 1 and log().count("send-text wS:p2 ") == s0 + 1 and "」→ 元の字\n" in sides[-1] + "\n", (dis, sides[n0:], log().count("send-text wS:p2 ") - s0))
        check("P7 書き換えた札と作り直した札は残る", chips() == [[f"{AT} の返事の 表 A", "", "書き換えた字"], [f"{AT} の返事の 決めること-ⅰ", "→ B", ""]], chips())
        pg.evaluate("window.fetch = window.__f")
        unpin_all()
    blk("P7", p7)
    def p8():  # P8: 新しい返事で描き直しても、書きかけの札の字・焦点・カーソル・変換が切れない
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("書きかけの札")
        f = pg.locator(f"{SPIN} textarea").first
        f.evaluate("(f) => { f.dataset.mark = '1'; f.setSelectionRange(3, 3); }")
        reply("20261129-110400-side", B, "wS:p2", "1\\. 描き直しの返事 1\n", "描き直し 1")
        pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('描き直しの返事 1')", timeout=6000); pg.wait_for_timeout(300)
        got = pg.evaluate("(() => { const a = document.activeElement; return [a?.dataset.mark ?? '', a?.value ?? '', a?.selectionStart]; })()")
        check("P8 返事が届いて描き直しても、札の欄の焦点・字・カーソルが残る", got == ["1", "書きかけの札", 3], got)
        cdp = ctx.new_cdp_session(pg)
        f.evaluate("(f) => f.setSelectionRange(f.value.length, f.value.length)")
        cdp.send("Input.imeSetComposition", {"text": "へんかん", "selectionStart": 4, "selectionEnd": 4})
        reply("20261129-110500-side", B, "wS:p2", "1\\. 描き直しの返事 2\n", "描き直し 2")
        pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('描き直しの返事 2')", timeout=6000); pg.wait_for_timeout(300)
        cdp.send("Input.insertText", {"text": "変換"}); pg.wait_for_timeout(200)
        got = pg.evaluate("(() => { const a = document.activeElement; return [a?.dataset.mark ?? '', a?.value ?? '']; })()")
        check("P8 変換中に返事が届いて描き直しても、変換を確定した字が同じ札の欄に入る", got == ["1", "書きかけの札変換"], got)
        cdp.detach()
    blk("P8", p8)
    def p9():  # P9: 読み直しても札が残り、読み直した直後もタブに青い数
        pg.reload(); pg.wait_for_function(ON, timeout=5000); pg.wait_for_function(f"{TABS}.includes('10:05')", timeout=5000); pg.wait_for_timeout(500)
        check("P9 読み直した直後 (メインのタブ) もサイドのタブに青い札の数", pg.evaluate(CUR) == "0" and pg.locator("#stabs button[data-n='1'] small.bn").text_content() == "1", pg.evaluate(TABS))
        tab(1)
        check("P9 読み直した後もサイドのタブで札と書きかけの字が戻る", chips() == [[f"{AT} の返事の 表 A", "", "書きかけの札変換"]] and pg.evaluate(PINNED) == "表 A", chips())
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300); tab(1)
        check("P9 メインのタブから戻っても札が出る", len(chips()) == 1, chips())
        unpin_all()
    blk("P9", p9)
    def p4():  # P4: × で閉じた枝の札は捨てる・古い made で送ると 409 で札が残る
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("古い made")
        def stale(route):
            d = json.loads(route.request.post_data); d["made"] = "2000-01-01T00:00:00.000Z"; route.continue_(post_data=json.dumps(d))
        pg.route("**/side/send", stale)
        a0, s0 = sent_p("wS:p1"), sent_p("wS:p2")
        pg.locator(SB).click(); pg.wait_for_function("document.querySelector('#spanel .sw').textContent.includes('開き直された')", timeout=5000); pg.wait_for_timeout(300)
        check("P4 閉じて開き直された枝 (made が違う) には送らず 409、どの pane にも届かず札が残る", sent_p("wS:p1") == a0 and sent_p("wS:p2") == s0 and chips() == [[f"{AT} の返事の 表 A", "", "古い made"]], (sent_p("wS:p2") - s0, chips()))
        pg.unroute("**/side/send"); unpin_all()
        b4 = next(x for x in branches() if x["reply"].startswith("20261129-100400"))
        reply("20261129-110600-side4", b4["sid"] or "b0000000-0000-4000-8000-0000000000cc", b4["pane"], "1\\. 10:04 の枝の返事\n", "問い")
        tab(b4["n"]); pg.wait_for_function("document.querySelector('#spanel .sm').innerText.includes('10:04 の枝の返事')", timeout=6000)
        row("1", pg.locator("#spanel .sm > .a").last).click(); pg.wait_for_timeout(200); pg.keyboard.type("捨てる札")
        check("P4 別の枝にも札を置ける (タブに 1)", pg.locator(f"#stabs button[data-n='{b4['n']}'] small.bn").text_content() == "1")
        pg.locator(f"#stabs button[data-n='{b4['n']}'] .x").click(); pg.wait_for_function(f"!{TABS}.includes('10:04')", timeout=5000)
        keys = pg.evaluate("Object.keys(JSON.parse(sessionStorage.getItem('rmx.side.pins') || '{}'))")
        check("P4 × で閉じた枝の札は捨てる (sessionStorage にも残らない)", not [k for k in keys if f":{b4['n']}@" in k], keys)
        for _ in range(6):
            if "返事 4" in pg.evaluate("document.querySelector('#reply').innerText"): break
            pg.evaluate("document.getElementById('prev').click()"); pg.wait_for_timeout(700)
        pg.locator("#stabs .add").click(); pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('💬 10:04')", timeout=8000); pg.wait_for_timeout(500)
        nb = next(x for x in branches() if x["reply"].startswith("20261129-100400"))
        check("P4 同じ番号で開き直した枝に前の札は出ない", nb["n"] == b4["n"] and nb["made"] != b4["made"] and pg.locator(SPIN).count() == 0 and pg.locator(f"#stabs button[data-n='{nb['n']}'] small.bn").count() == 0, (nb, chips()))
        for _ in range(6):
            if "返事 5" in pg.evaluate("document.querySelector('#reply').innerText"): break
            pg.evaluate("document.getElementById('next').click()"); pg.wait_for_timeout(700)
    blk("P4", p4)
    def p5():  # P5: Hand off Main で青い札 (行・札) と 💬 の引用の札が本筋へ届き、送れた札は消える
        pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
        if card(pg, "6").count() == 0: pin(pg, "6")
        ask(pg, "6"); pg.wait_for_timeout(800)  # ひとことの無い 💬 = サイドの欄の上に引用の札
        q = pg.evaluate("(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : getComputedStyle(c).borderLeftColor; })()")
        check("P5 💬 の引用の札の左の線は青 (--link)", q == pg.evaluate("getComputedStyle(document.querySelector('#spanel .si button')).backgroundColor") and q != "", q)
        pg.locator(STA).fill("")
        CH("B").click(); pg.wait_for_timeout(200)
        check("P5 欄が空でも札があれば Hand off Main を押せる", not pg.locator("#spanel .sho button").is_disabled())
        row("表 A").click(); pg.wait_for_timeout(200); pg.keyboard.type("本筋にも")
        if shots: pg.screenshot(path=f"{shots}/handoff-wide-0.png")
        pg.locator("#spanel .sho button").click()
        want = f"send-text wS:p1 【サイドから】(10:05 の返事のサイド)\n{LB}→ B\n{AT} の返事の 表 A「"
        check("P5 Hand off Main: 頭の行 → 青い札の行 → 引用の札 2 行 → 最後の返事の順で本筋の pane に届く", waitlog(want) and re.search(r"」→ 本筋にも\n【サイドで聞く】10:05 の返事の 6\n「[^\n]+」\nサイドの最後の返事 \(", log()) is not None, log()[-500:])
        pg.wait_for_function(f"{CUR} === '0'", timeout=5000); tab(1)
        check("P5 送れた札と引用の札は消える", chips() == [] and pg.evaluate("document.querySelector('#spanel .sq').hidden") and pg.evaluate(SON) == "", chips())
    blk("P5", p5)
    pg.set_viewport_size({"width": 640, "height": 800}); pg.wait_for_timeout(400)
    ctx.close()
    # スマホ 1 列 (Android の Fold、360): タブの列が出る・位置が動かない・💬 が届く
    m = b.new_context(viewport={"width": 360, "height": 780}, user_agent=UA, is_mobile=True, has_touch=True, color_scheme="dark", timezone_id="Asia/Tokyo").new_page()
    m.goto(base); m.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 30')", timeout=10000); m.wait_for_timeout(2500)
    check("スマホ: タブの列が出る (メイン | 💬 | ＋)", m.evaluate(ON) and m.locator("#stabs").is_visible() and m.evaluate(TABS).startswith("メイン") and m.evaluate(TABS).endswith("＋"), m.evaluate(TABS))
    stable(m, ["stabs", "bar", "chips", "dock"], "スマホ: メイン ⇄ 💬 でタブの列・帯・札・下の帯が動かない")
    m.locator("#stabs button[data-n='0']").click(); m.wait_for_timeout(300)
    pin(m, "表 B", "スマホから", mob=True); ask(m, "表 B")
    check("💬 (スマホ): 行とひとことが届く", waitlog("send-text wS:p2 【サイドで聞く】10:05 の返事の 表 B\n「") and "\nスマホから\n" in log())
    if shots: m.screenshot(path=f"{shots}/ask-mob.png")
    b.close()
print("FAIL" if fail else "ALL OK")
sys.exit(1 if fail else 0)
PYEOF
[ $? = 0 ] || FAIL=$((FAIL + 1))
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
[ "$FAIL" = 0 ] && rm -rf "$TMP" || { echo "log: $TMP/server.log"; tail -20 "$TMP/server.log"; }
[ "$FAIL" = 0 ]
