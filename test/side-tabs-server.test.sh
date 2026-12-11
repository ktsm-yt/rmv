#!/usr/bin/env bash
# サイドチャット (元の会話の返事 1 つについて聞く会話) の server 側: GET /side・POST /side/open・/side/ask・/side/send・/side/close。
# 偽の herdr (状態を JSON に持つ) で、上限・番号・同じ返事の ＋ / サイドボタンは同じサイドチャット・起動を待って送る・(親, 番号) の突き合わせ・Origin・止まったサイドチャットの × で pane に触らない・起動し直した後の照らし合わせ・
# サイドチャットの行が一覧 (/history の元の会話・ワーカー)・/sessions に出ず、許可ボタンの行には出ることを見る。RMV_SERVER で旧実装に当てる negative control 用
# side-tabs.test.sh から server の口だけを分けた (毎回の CI で回す小さい束。画面の試験は side-tabs.test.sh)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
export CLAUDE_CODE_ENTRYPOINT=cli
unset ORCA_TERMINAL_HANDLE HERDR_SESSION HERDR_SOCKET_PATH
TMP="$(mktemp -d)"
export RMV_SESSIONS_DIR="$TMP/no-sessions" RMV_PROJECTS_DIR="$TMP/projects"
STATE="$TMP/state"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
FAIL=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); [ -s "$HS.err" ] && tail -n 5 "$HS.err" | sed "s/^/  偽 herdr の記録 $(perl -MTime::HiRes=time -e 'printf "%.3f", time'): /"; fi; }
P=11111111-1111-4111-8111-111111111111 # 元の会話
Q=22222222-2222-4222-8222-222222222222 # 2 本目の元の会話 (別の workspace)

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
    if s.get("closefail") or os.path.exists(hs + ".closefail"): print("close failed", file=sys.stderr); sys.exit(1)
    for pid in [x for x, p in P.items() if p["tab"] == a[2]]: del P[pid]
    out = {"result": {}}
elif k == "pane send-text":
    if s.pop("slowtype", None):  # 次の 1 回だけ、打つのに 5 秒かかる (待つ間は鍵を放す)
        open(hs + ".tmp", "w").write(json.dumps(s)); os.replace(hs + ".tmp", hs)
        fcntl.flock(lk, fcntl.LOCK_UN); time.sleep(5); fcntl.flock(lk, fcntl.LOCK_EX); m0 = os.stat(hs).st_mtime_ns; s = json.load(open(hs)); P = s["panes"]
    if a[3] == "/exit" and a[2] in P: P[a[2]]["agent"] = None
    elif a[2] in P: P[a[2]]["buf"] = P[a[2]].get("buf", "") + a[3]  # 入力欄に溜める
    out = {"result": {}}
elif k == "pane send-keys":
    if os.path.exists(hs + ".failenter"): os.remove(hs + ".failenter"); print("enter failed", file=sys.stderr); sys.exit(1)  # 次の Enter を 1 回だけ落とす
    if a[2] in P and P[a[2]].get("buf") and not s.get("stuck"): P[a[2]].setdefault("sent", []).append(P[a[2]].pop("buf"))  # Enter で欄を 1 通として送る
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
FULL='サイドが上限の5本で新しく開けなかった。下の×で1つ止めると開ける。'
check "POST /side/ask: 6 本目は上限の案内" "$(post /side/ask '{"name":"20261129-100005-main5.md","text":"x"}') $(cat "$TMP/body")" "409 $FULL"
check "GET /side: 上限の一覧に聞いている返事の時刻" "$(side $MAIN 'all(x["ts"] for x in d["all"])')" True
# 上限に数えるのは Claude が動いている (残りうる) 枝だけ。記録に sid の無い 2 本目を使い、先に枝の中で /clear した形 (止まった扱いでも Claude は動いたまま = 数える)、次に Claude が終わった形 (数えない) を見る
C1=c1000000-0000-4000-8000-000000000001 C2=c2000000-0000-4000-8000-000000000002 CP="$(paneof 2)"
setpane "$CP" idle; sleep 1.1; rec 20261129-100300-c1 "$C1" "$CP" "${CP/:p/:t}"; side $MAIN 'd' > /dev/null; sleep 1.1; rec 20261129-100301-c2 "$C2" "$CP" "${CP/:p/:t}"
check "上限: 枝の中で別の会話が開かれた枝 (Claude は動いたまま) は数える" "$(side $MAIN '([b["state"] for b in d["branches"] if b["n"] == 2], len(d["all"]))') $(post /side/ask '{"name":"20261129-100005-main5.md","text":"x"}')" "(['gone'], 5) 409"
hsedit 's["panes"][a[0]]["agent"]=None' "$AP"
check "上限: 1 本の Claude が終わると、画面が読み直す前でも 6 本目が開く。止まった枝は一覧に入れず、タブには残す" "$(post /side/ask '{"name":"20261129-100005-main5.md","text":"x"}') $(side $MAIN '(len(d["all"]), [b["state"] for b in d["branches"] if b["n"] == 1], 1 in [x["n"] for x in d["all"] if x["parent"] == d["parent"]])')" "200 (5, ['gone'], False)"

# herdr が動いていない
kill $SPID; wait $SPID 2>/dev/null
STUB_DOWN=1 start
check "GET /side: herdr が動いていなければ herdr=false" "$(side $MAIN 'd["herdr"]')" False
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
# ---- Rex の会話の枝: 偽の rex (状態を $RS に持つ。終了コードと JSON の形は rex 1.0.0 で測った物) で、起こす引数・打つ条件・上限・止まっている / 固まっている時・一覧に出さない印を見る ----
RX="$TMP/rx"; export RS="$RX/rex.json" RLOG="$RX/rex.log"
STATE="$RX/state"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt" "$RX/sessions" "$RX/psp"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"; : > "$HLOG"; : > "$RLOG"
RP=33333333-3333-4333-8333-333333333333 # Rex の本筋の会話
RSOCK=unix:///tmp/rmv-side-test/rex.sock
WORK=session:00000000-0000-7000-8000-0000000000a1 USERS=session:00000000-0000-7000-8000-0000000000a2 # user の session (本筋が居る物・枝の専用の session とたまたま同じ名前の物)
PB=block:00000000-0000-7000-8000-0000000000b1 UB=block:00000000-0000-7000-8000-0000000000b2
# 状態: sessions = ID → {label, windows: [{label, block}]} / blocks = block → {pid, buf (入力欄), sent (Enter で送られた文), screen (欄の代わりに見せる画面)}。boot = 起こした Claude の記録の status ("none" = 記録なし、"" = status の無い記録)
# down = server が居ない / hang = 固まっている / newtimeout = 次に作る命令を 1 回、作った後に時間切れで返す
python3 - "$RS" "$RX" "$WORK" "$USERS" "$PB" "$UB" "$RP" <<'PY'
import json, sys
rs, rx, work, users, pb, ub, rp = sys.argv[1:8]
json.dump({"n": 100, "boot": "idle", "sessions": {work: {"label": "work", "windows": [{"label": "main", "block": pb}]}, users: {"label": "rmv-side", "windows": [{"label": "user", "block": ub}]}},
           "blocks": {pb: {"pid": 900, "cwd": "/tmp/rex proj", "buf": "", "sent": []}, ub: {"pid": 901, "cwd": "/tmp", "buf": "", "sent": []}}}, open(rs, "w"))
open(f"{rx}/psp/900", "w").write("claude --model haiku")
json.dump({"pid": 900, "sessionId": rp, "status": "idle"}, open(f"{rx}/sessions/900.json", "w"))
PY
cat > "$RX/rex" <<'STUB'
#!/usr/bin/env python3
import fcntl, json, os, sys, time
from pathlib import Path
argv = sys.argv[1:]; rs = os.environ["RS"]; d = Path(__file__).parent
text = sys.stdin.read() if "send" in argv and "--" not in argv else None
lk = open(rs + ".lock", "w"); fcntl.flock(lk, fcntl.LOCK_EX); s = json.load(open(rs))
with open(os.environ["RLOG"], "a") as f: f.write(json.dumps({"a": argv, "in": text}, ensure_ascii=False) + "\n")
def save(): open(rs + ".tmp", "w").write(json.dumps(s)); os.replace(rs + ".tmp", rs)
def end(code, err=""):
    if err: print("Error: " + err, file=sys.stderr)
    sys.exit(code)
a = list(argv); to = 10.0
if "--autostart=false" not in a: end(99, "autostart")
while a and a[0].startswith("-"):
    x = a.pop(0)
    if x.startswith("--timeout="): to = float(x[10:].rstrip("s"))
    if x == "-S": sock = a.pop(0)
if s.get("down"): end(4, f"no Rex server is running at {sock}")
if s.get("hang"): fcntl.flock(lk, fcntl.LOCK_UN); time.sleep(to); end(4, f"timed out after {to:g}s")
S, B = s["sessions"], s["blocks"]
def opt(k): return a[a.index(k) + 1]
def uid(kind): s["n"] += 1; return f"{kind}:00000000-0000-7000-8000-{s['n']:012d}"
def boot(cwd):  # block を作り、その中で Claude が立ち上がった所まで進める (新しい会話 ID を持つ)
    b = uid("block"); pid = s["n"] + 1000
    B[b] = {"pid": pid, "cwd": cwd, "cmd": a[a.index("--") + 1:], "buf": "", "sent": []}
    (d / "psp" / str(pid)).write_text("claude --resume x")
    if s["boot"] != "none": (d / "sessions" / f"{pid}.json").write_text(json.dumps({"pid": pid, "sessionId": f"b1000000-0000-4000-8000-{pid:012d}", **({"status": s["boot"]} if s["boot"] else {})}))
    return b
def gone(b):
    B.pop(b)
    for x in S.values(): x["windows"] = [w for w in x["windows"] if w["block"] != b]
def made(out):
    if s.pop("newtimeout", None): save(); end(4, f"timed out after {to:g}s")
    save(); print(json.dumps(out)); sys.exit(0)
if a[0] == "new":
    i, b = uid("session"), boot(opt("-c")); S[i] = {"label": a[1], "windows": [{"label": opt("--window"), "block": b}]}
    made({"session_id": i, "initial_windows": [{"window_id": "window:x", "block_ids": [b], "revision": 1}]})
if a[:2] == ["window", "new"]:
    if opt("-s") not in S: end(3, "session not found")
    b = boot(opt("-c")); S[opt("-s")]["windows"].append({"label": a[2], "block": b}); made({"window_id": "window:x", "block_ids": [b]})
if a[0] == "ls": print(json.dumps({"sessions": [{"session_id": i, "label": x["label"]} for i, x in S.items()]})); sys.exit(0)
if a[0] == "kill":
    if a[1] not in S: end(3, "session not found")
    for w in S.pop(a[1])["windows"]: B.pop(w["block"])
    save(); sys.exit(0)
if a[1:2] == ["ls"]:
    if opt("-s") not in S: end(3, "session not found")
    w = S[opt("-s")]["windows"]
    print(json.dumps({"blocks": [{"block_id": x["block"]} for x in w]} if a[0] == "block" else {"windows": [{"label": x["label"], "layers": [{"blocks": [{"block_id": x["block"]}]}]} for x in w]})); sys.exit(0)
if a[:2] == ["block", "close"]:
    if "-b" in a: end(2, "unknown shorthand flag: 'b' in -b")
    if a[2] not in B: end(3, "block not found")
    gone(a[2]); save(); sys.exit(0)
k = opt("-b")
if k not in B: end(3, "block not found")
b = B[k]
if a[:3] == ["block", "call", "process"]: print(json.dumps({"foreground": {"pid": b["pid"], "name": "2.1.336", "cwd": b.get("cwd")}}))
elif a[0] == "capture": print(b.get("screen") or "─────\n❯ " + b["buf"].replace("\n", "\n  ") + "\n─────")
elif a[0] == "send": b["buf"] += text; save()
elif a[:2] == ["send-key", "enter"]:
    t, b["buf"] = b["buf"], ""; b["sent"].append(t)
    if t == "/exit": gone(k)  # 枝の端末は Claude が終わると閉じる
    save()
STUB
cat > "$RX/ps" <<'STUB'
#!/usr/bin/env python3
import sys
from pathlib import Path
f = Path(__file__).parent / "psp" / sys.argv[-1]
if not f.exists(): sys.exit(1)
print(f.read_text())
STUB
chmod +x "$RX/rex" "$RX/ps"
# 試験から偽 rex の状態を書き換える・読む: rsedit '<s を書き換える python の文。引数は a[0]・a[1]>' [引数…] / rs '<式>' [引数…]
rsedit() { python3 -c 'import fcntl,json,os,sys; lk=open(sys.argv[1]+".lock","w"); fcntl.flock(lk,fcntl.LOCK_EX); s=json.load(open(sys.argv[1])); a=sys.argv[3:]; exec(sys.argv[2]); open(sys.argv[1]+".tmp","w").write(json.dumps(s)); os.replace(sys.argv[1]+".tmp",sys.argv[1])' "$RS" "$@"; }
rs() { python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); a=sys.argv[3:]; print(eval(sys.argv[2]))' "$RS" "$@"; }
# 偽 rex が呼ばれた記録を数える: rlog '<a (引数の列)・t (標準入力) の式>' [何行目の後から]
rlog() { python3 -c 'import json,sys; print(sum(bool(eval(sys.argv[2], {"a": x["a"], "t": x["in"], "x": sys.argv[4:]})) for x in map(json.loads, open(sys.argv[1]).read().splitlines()[int(sys.argv[3]):])))' "$RLOG" "$1" "${2:-0}" "${@:3}"; }
rlines() { wc -l < "$RLOG" | tr -d ' '; }
# その Claude の記録の status を書き換える: rstat <block> <status ("" = status の無い記録)>
rstat() { python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))["blocks"][sys.argv[3]]; f=sys.argv[2]+"/sessions/%d.json" % b["pid"]; r=json.load(open(f)); r.pop("status",None); r.update({"status": sys.argv[4]} if sys.argv[4] else {}); open(f,"w").write(json.dumps(r))' "$RS" "$RX" "$1" "$2"; }
# Rex の記録を 1 件書く (hook の代わり): rrec <名前> <session_id> <block> [prompt か perm]
rrec() {
  python3 - "$STATE" "$RSOCK" "$@" <<'PY'
import json, sys, datetime
st, sock, name, sid, block = sys.argv[1:6]
m = {"cwd": "/tmp/proj", "session_id": sid, "ts": datetime.datetime.now().astimezone().isoformat(timespec="seconds"), "terminal": None, "rex_block": block, "rex_server": sock}
key = "rex_" + block.split(":")[1]
if sys.argv[6:] == ["prompt"]: json.dump({**m, "prompt": "依頼 " + name}, open(f"{st}/prompt/{key}.json", "w"))
elif sys.argv[6:] == ["perm"]: json.dump({**m, "id": "pm2", "tool": "Bash", "detail": "ls"}, open(f"{st}/perm/{key}.json", "w"))
else: json.dump({**m, "prompt": "依頼 " + name}, open(f"{st}/history/{name}.json", "w")); open(f"{st}/history/{name}.md", "w").write(f"返事 {name}\n")
PY
}
rstart() {
  RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_EXT_ORIGINS=chrome-extension://sidetest RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN="$RX/ps" RMV_REX_BIN="$RX/rex" RMV_SESSIONS_DIR="$RX/sessions" RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 bun run "$SERVER" >> "$TMP/server.log" 2>&1 &
  SPID=$!
  for _ in $(seq 100); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done
}
rbr() { python3 -c 'import json,sys; b=[b for b in json.load(open(sys.argv[1]))[sys.argv[2]] if b["n"]==int(sys.argv[3])][0]; print(eval(sys.argv[4]))' "$STATE/side.json" "$RP" "$1" "$2"; } # side.json の Rex の枝 <番号> の <式>
body() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$TMP/body" "$1"; }
until_() { for _ in $(seq "$1"); do [ "$(eval "$2")" = "$3" ] && break; sleep 0.2; done; } # <回数 (0.2 秒ごと)> <コマンド> <待つ値>
TYPED='"send" in a or "send-key" in a'
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
for i in 0 1 2 3 4; do rrec 20261210-10000$i-rex$i "$RP" "$PB"; rec 20261210-11000$i-main$i "$P" wS:p1 wS:t1; done
R0=20261210-100000-rex0.md R1=20261210-100001-rex1.md R2=20261210-100002-rex2.md R3=20261210-100003-rex3.md
rstart

# 例 1: ＋・💬 で開き、入力待ちになってから 1 回だけ打ち、返事がそのタブに出る
check "Rex GET /side: Rex の本筋から開ける (herdr は false のまま)" "$(side $R0 '(d["rex"], d["herdr"], d["canOpen"], d["parent"])')" "(True, False, True, '$RP')"
check "Rex GET /side: herdr の本筋は今までどおり (rex は false)" "$(side 20261210-110000-main0.md '(d["rex"], d["herdr"], d["canOpen"])')" "(False, True, True)"
rsedit 's["boot"]="busy"'
Q1='【サイドで聞く】10:00 の返事の 表 B
「B | 薄い見出し」
これどうなん？'
check "Rex 例 1: 聞く文つきで開くと、起動中で文は溜まる" "$(post /side/ask "$(python3 -c 'import json,sys; print(json.dumps({"name": sys.argv[1], "text": sys.argv[2]}))' "$R0" "$Q1")") $(body '(d["n"], d["state"], d["queued"])')" "200 (1, 'starting', True)"
B1="$(rbr 1 'b["rex"]["block"]')" S1="$(rbr 1 'b["rex"]["session"]')"
check "Rex 例 1: 親の server に、親の作業フォルダと会話 ID で、専用の session を作って起こす" "$(rlog 'a[:1]==["--autostart=false"] and a[2:]==["-S",x[0],"new","rmv-side","--window",x[1],"-c","/tmp/rex proj","--interactive","--json","--","/bin/zsh","-c",f"fakeclaude --resume {x[2]} --fork-session"]' 0 "$RSOCK" "rmv-side-1-$(rbr 1 'int(__import__("datetime").datetime.fromisoformat(b["made"].replace("Z","+00:00")).timestamp()*1000+0.5)')" "$RP")" 1
sleep 3
check "Rex 例 1: 立ち上がっても入力待ちでない間は打たない" "$(side $R0 '(d["branches"][0]["state"], len(d["branches"][0]["queue"]))') $(rlog "$TYPED")" "('live', 1) 0"
rstat "$B1" idle
until_ 40 'rs "len(s[\"blocks\"][a[0]][\"sent\"])" "$B1"' 1
side $R0 'd' > /dev/null & R1P=$!; side $R0 'd' > /dev/null; wait $R1P
check "Rex 例 1: 入力待ちになったら 1 回だけ、全文がそのまま届く" "$(rs 's["blocks"][a[0]]["sent"]==[a[1]]' "$B1" "$Q1") $(rlog '"send" in a') $(rlog 'a[-3:]==["enter","-b",x[0]]' 0 "$B1") $(side $R0 'len(d["branches"][0]["queue"])')" "True 1 1 0"
rrec 20261210-100100-rside "$(rbr 1 'b["sid"]')" "$B1"
check "Rex 例 1: 返事が枝のタブ (msgs) に出る" "$(side $R0 'd["branches"][0]["msgs"][-1]["body"].strip()')" "返事 20261210-100100-rside"
check "Rex 例 1: どの呼び出しも rex を起こさず、親の server だけに聞く" "$(rlog 'a[0]!="--autostart=false" or a[a.index("-S")+1]!=x[0]' 0 "$RSOCK") $(grep -c -E 'tab create|pane run|send-text' "$HLOG")" "0 0"

# 例 2: 2 本目は同じ専用の session の裏のタブ。user の session には作らない・閉じない。作る命令の返事が時間切れでも名札で拾う
rsedit 's["boot"]="idle"'
check "Rex 例 2: 2 本目は専用の session に裏のタブとして足す (--focus=false)" "$(post /side/open "{\"name\":\"$R1\"}") $(body 'd["n"]') $(rlog 'a[4:6]==["window","new"] and a[7:10]==["-s",x[0],"--focus=false"]' 0 "$S1") $(rlog '"new" in a')" "200 2 1 2"
rsedit 's["newtimeout"]=1'
check "Rex 例 2: 作る命令が時間切れでも失敗にしない" "$(post /side/open "{\"name\":\"$R2\"}") $(body '(d["n"], d["state"])') $(rbr 3 'b["rex"]["block"]')" "200 (3, 'starting') None"
side $R0 'd' > /dev/null
B3="$(rbr 3 'b["rex"]["block"]')"
check "Rex 例 2: 次に見た時に、名札でその枝を見つける" "$(side $R0 '[b["state"] for b in d["branches"]]') $(rs 'len(s["sessions"][a[0]]["windows"]) == 3 and s["sessions"][a[0]]["windows"][2]["block"] == a[1]' "$S1" "$B3")" "['live', 'live', 'live'] True"
check "Rex 例 2: 拾った枝も × で閉じられる" "$(post /side/close "{\"parent\":\"$RP\",\"n\":3}") $(rs 'a[0] in s["blocks"]' "$B3")" "200 False"
rsedit 's["sessions"][a[0]]["windows"].append({"label":"mine","block":a[1]}); s["blocks"][a[1]]={"pid":902,"buf":"","sent":[]}' "$S1" block:00000000-0000-7000-8000-0000000000b3
post /side/close "{\"parent\":\"$RP\",\"n\":1}" > /dev/null; post /side/close "{\"parent\":\"$RP\",\"n\":2}" > /dev/null
check "Rex 例 2: user が専用の session に足したタブが残る時は、session を消さない" "$(rs '[w["label"] for w in s["sessions"][a[0]]["windows"]]' "$S1") $(rlog '"kill" in a')" "['mine'] 0"
check "Rex × : 入力待ちなら /exit と Enter を打ってから閉じる" "$(rlog 't=="/exit"') $(side $R0 'len(d["all"])')" "3 0"
post /side/open "{\"name\":\"$R0\"}" > /dev/null
S2="$(rbr 1 'b["rex"]["session"]')"
check "Rex 例 2: 枝が 1 本も無くなった後は、新しい専用の session を作る (名前では探さない)" "$([ "$S2" != "$S1" ] && [ "$S2" != "$USERS" ] && echo 新) $(rs 'a[0] in s["sessions"]' "$S2")" "新 True"
post /side/close "{\"parent\":\"$RP\",\"n\":1}" > /dev/null
check "Rex 例 2: 空になった専用の session だけを消す" "$(rs '(a[0] in s["sessions"], [len(s["sessions"][x]["windows"]) for x in a[1:]])' "$S2" "$S1" "$WORK" "$USERS") $(rlog '"kill" in a') $(rlog 'a[4:6]==["kill",x[0]]' 0 "$S2")" "(False, [1, 1, 1]) 1 1"
check "Rex 例 2: 本筋の session を指す命令は 1 つも無く、同じ名前の user の session は一覧を読むだけ" "$(rlog 'x[0] in a' 0 "$WORK") $(rlog 'x[0] in a and a[4:6]!=["window","ls"]' 0 "$USERS")" "0 0"

# 例 3: herdr の分と合わせて 5 本
for i in 0 1 2; do post /side/open "{\"name\":\"20261210-11000$i-main$i.md\"}" > /dev/null; done
for x in $R0 $R1; do post /side/open "{\"name\":\"$x\"}" > /dev/null; done
N0=$(rlines)
check "Rex 例 3: herdr の枝 3 本と Rex の枝 2 本がある時は、理由を返して開かない" "$(side $R2 '(len(d["all"]), d["canOpen"])') $(post /side/open "{\"name\":\"$R2\"}") $(cat "$TMP/body") $(side $R2 'len(d["all"])') $(rlog '"new" in a' "$N0")" "(5, True) 409 $FULL 5 0"

# 例 5: 固まった Rex の枝 2 本があっても、herdr の枝の × は待たない。画面の読み直し (GET /side) が枝の様子を Rex に聞いている最中に押す
# (行の名前を付けずに読む: 付けると一覧を作る方が先に Rex を 2 秒待ち、枝の様子を聞く前に × が終わってしまう)
side $R0 'd' > /dev/null; sleep 5.2; rsedit 's["hang"]=1'
side "" 'd' > /dev/null & GP=$!; sleep 0.5
T0=$(python3 -c 'import time; print(time.time())'); C="$(post /side/close "{\"parent\":\"$P\",\"n\":3}")"
check "Rex 例 5: 固まった Rex の枝があっても、herdr の枝の × は 1.5 秒以内に終わる" "$C $(python3 -c 'import sys,time; d=time.time()-float(sys.argv[1]); print("1.5 秒以内" if d < 1.5 else f"{d:.1f} 秒")' "$T0")" "200 1.5 秒以内"
wait $GP

# 例 4: Rex が答えない・止まっている時は、理由を返して開かない。herdr の方へ代わりに開かない
H0="$(grep -c 'tab create' "$HLOG")" J0="$(shasum < "$STATE/side.json")"
T0=$(python3 -c 'import time; print(time.time())'); C="$(post /side/open "{\"name\":\"$R2\"}") $(cat "$TMP/body")"
check "Rex 例 4: 固まっている時は 5 秒以内に理由を返す" "$C $(python3 -c 'import sys,time; d=time.time()-float(sys.argv[1]); print("5 秒以内" if d < 5 else f"{d:.1f} 秒")' "$T0")" "409 Rex が 2 秒答えないので開けない 5 秒以内"
check "Rex ×: 固まっている間は、Rex に聞けないと返して枝を残す" "$(post /side/close "{\"parent\":\"$RP\",\"n\":1}") $(cat "$TMP/body")" "502 Rex に聞けない"
rsedit 's.pop("hang"); s["down"]=1'
check "Rex 例 4: 止まっている時も ＋ は押せて (canOpen)、理由を返す" "$(side $R2 '(d["rex"], d["canOpen"])') $(post /side/open "{\"name\":\"$R2\"}") $(cat "$TMP/body")" "(True, True) 409 Rex が動いていない。Rex を開いてから ＋ を押す"
check "Rex 例 4: 断った時に枝の記録は増えず、herdr にもタブを作らない" "$([ "$(shasum < "$STATE/side.json")" = "$J0" ] && echo 同じ) $(($(grep -c 'tab create' "$HLOG") - H0))" "同じ 0"
rsedit 's.pop("down")'
for n in 1 2; do post /side/close "{\"parent\":\"$RP\",\"n\":$n}" > /dev/null; post /side/close "{\"parent\":\"$P\",\"n\":$n}" > /dev/null; done

# 一覧: 枝の block から来た依頼・返事は、会話 ID を覚える前・/clear の後・× の後も、本筋の一覧・/sessions・/ext に出ない。許可待ちは行に出る
rsedit 's["boot"]="none"'
post /side/open "{\"name\":\"$R0\"}" > /dev/null
B4="$(rbr 1 'b["rex"]["block"]')" N1=b2000000-0000-4000-8000-000000000001 N2=b2000000-0000-4000-8000-000000000002
rrec ask "$N1" "$B4" prompt
check "Rex 一覧: 会話 ID を覚える前の枝の依頼も、本筋の一覧に出ない" "$(rbr 1 'b["sid"]') $(lst | grep -c "asking-rex_${B4#block:}")" "None 0"
rm "$STATE/prompt/rex_${B4#block:}.json"
rrec 20261210-100200-rside "$N1" "$B4"; rrec 20261210-100201-rclear "$N2" "$B4"
hidden() { echo "$(lst | grep -c -E '100200-rside|100201-rclear') $(curl -s "$BASE/sessions" | grep -c -E "$N1|$N2") $(curl -s -X POST -H 'origin: chrome-extension://sidetest' -H 'content-type: application/json' --data "{\"sid\":\"$N2\",\"ticket\":\"20261210-100201-000001\"}" "$BASE/ext/deliver" | grep -c 'サイドの枝')"; }
check "Rex 一覧: 枝の返事は (/clear の後の会話も) 本筋の一覧・/sessions に出ず、外部ツールからも打たない" "$(hidden)" "0 0 1"
rrec ask "$N1" "$B4" perm
python3 -c 'import json,sys; pid=json.load(open(sys.argv[1]))["blocks"][sys.argv[3]]["pid"]; json.dump({"pid": pid, "sessionId": sys.argv[4], "status": "waiting", "waitingFor": "permission prompt"}, open(f"{sys.argv[2]}/sessions/{pid}.json", "w"))' "$RS" "$RX" "$B4" "$N1"
check "Rex 一覧: 枝の許可待ちは、枝の印が付いた行に出る" "$(curl -s "$BASE/history" | python3 -c 'import json,sys; print({(e.get("side"), bool(e.get("perm"))) for e in json.load(sys.stdin) if e["session"]==sys.argv[1]})' "rex_${B4#block:}")" "{(True, True)}"
rm "$STATE/perm/rex_${B4#block:}.json"
post /side/close "{\"parent\":\"$RP\",\"n\":1}" > /dev/null
check "Rex 一覧: × の後も同じ" "$(side $R0 'len(d["all"])') $(hidden)" "0 0 0 1"
check "Rex 一覧: 本筋の返事は出る" "$(lst | grep -o 'rex[0-9]' | wc -l | tr -d ' ')" 5

# ダイアログ: 枝が入力待ちで入力欄も読める時のほかは、1 通目も 2 通目も何も打たない (Enter がダイアログの答えになる)。× でも打たずに閉じる
DLG='Do you want to proceed?
❯ 1. Yes
  2. No'
dialog() { # <見出し> <起こした時の status> <欄の代わりに見せる画面 ("" = 空の欄)>
  rsedit 's["boot"]=a[0]' "$2"; local n0 b; n0=$(rlines)
  post /side/open "{\"name\":\"$R0\"}" > /dev/null; b="$(rbr 1 'b["rex"]["block"]')"
  [ -z "$3" ] || rsedit 's["blocks"][a[0]]["screen"]=a[1]' "$b" "$3"
  local c1 c2; c1="$(post /side/ask "{\"name\":\"$R0\",\"text\":\"1 通目\"}")"
  side $R0 'd' > /dev/null; side $R0 'd' > /dev/null
  c2="$(post /side/send "{\"parent\":\"$RP\",\"n\":1,\"text\":\"2 通目\"}")"; side $R0 'd' > /dev/null
  local q; q="$(side $R0 '[x["text"] for x in d["branches"][0]["queue"]]')"
  check "Rex ダイアログ ($1): 溜めたまま何も打たず、× でも打たずに閉じる" "$c1 $c2 $q $(post /side/close "{\"parent\":\"$RP\",\"n\":1}") $(rs 'a[0] in s["blocks"]' "$b") $(rlog "$TYPED" "$n0")" "200 200 ['1 通目', '2 通目'] 200 False 0"
}
dialog "信頼の確認: 記録がまだ無い" none "$DLG"
dialog "許可待ち" waiting "$DLG"
dialog "質問: status は答え待ち、欄は読める" waiting ""
dialog "起動の直後: status の無い記録" "" ""
dialog "入力待ちの記録でも欄が読めない: /resume の一覧など" idle "Resume session
❯ 昨日の会話
  一昨日の会話"
check "Rex: 最後の枝を閉じた後に、専用の session は残らない" "$(rs '[x["label"] for x in s["sessions"].values()]')" "['work', 'rmv-side', 'rmv-side']"

# Hand off Main: 元の会話に読まれたのを確かめてから、そのサイドチャットを自動で閉じる (R-203)。
# 元の会話は 1 場面に 1 つ (hopen <番号>)。読まれた行は偽の記録 ($TMP/projects) に足す。画面は開かない = GET /side を 1 回も呼ばず、side.json だけを見る。サイドチャットは同時に 5 本までに収める
mkdir -p "$TMP/projects/-tmp-proj" "$TMP/projects/-tmp-other"
hsid() { printf 'd1000000-0000-4000-8000-%012d' "$1"; }
hj() { python3 -c 'import json,sys; bs=json.load(open(sys.argv[1])).get(sys.argv[2], []); b=bs[0] if bs else None; print(eval(sys.argv[3]))' "$STATE/side.json" "$(hsid "$1")" "$2" 2>&1 | tail -n 1; } # side.json の <番号> の会話の <式> (bs = サイドチャットの並び、b = 1 本目)
left() { for i in "$@"; do hj "$i" 'len(bs)'; done | xargs; } # 残っているサイドチャットの数
gone() { until_ 50 "left $*" "$(for _ in "$@"; do echo 0; done | xargs)"; left "$@"; } # 全部閉じるまで最大 10 秒待つ
row() { # <番号> <種類> <文> [時刻のずれ (秒)] [フォルダ] [別の sid]: 元の会話の記録に 1 行足す
  python3 - "$TMP/projects/${5:--tmp-proj}/${6:-$(hsid "$1")}.jsonl" "$2" "$3" "${4:-0}" <<'PY'
import datetime, json, sys
f, kind, text, off = sys.argv[1:5]
r = {"timestamp": (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=float(off))).isoformat(timespec="milliseconds").replace("+00:00", "Z")}
if kind == "user": r.update(type="user", message={"role": "user", "content": text})
elif kind == "queued": r.update(type="attachment", attachment={"type": "queued_command", "commandMode": "prompt", "prompt": text})
else: r.update(type="queue-operation", operation=kind, content=text)
open(f, "a").write(json.dumps(r, ensure_ascii=False) + "\n")
PY
}
hopen() { # <番号>: 元の会話を 1 つ作り、その返事からサイドチャットを開く
  hsedit 's["panes"][a[0]]={"tab":a[1],"ws":"wH","agent":"claude","term":"th"+a[0]}' "wH:p10$1" "wH:t10$1"
  rec "20261211-10000$1-h$1" "$(hsid "$1")" "wH:p10$1" "wH:t10$1"
  row "$1" user "前の依頼"
  post /side/open "{\"name\":\"20261211-10000$1-h$1.md\"}" > /dev/null
}
handoff() { # <行> <元の会話の sid> <文>: Hand off Main (画面と同じ体)
  post /send "$(python3 -c 'import json,sys; b=json.load(open(sys.argv[1]))[sys.argv[3]][0]; print(json.dumps({"name": sys.argv[2], "text": sys.argv[4], "focus": False, "side": {"parent": sys.argv[3], "n": b["n"], "made": b["made"]}}))' "$STATE/side.json" "$@")"
}
hand() { handoff "20261211-10000$1-h$1.md" "$(hsid "$1")" "$2"; }
hclose() { for i in "$@"; do post /side/close "{\"parent\":\"$(hsid "$i")\",\"n\":1}" > /dev/null; done; }
status() { hsedit 's["panes"][a[0]]["status"]=a[1]' "$(hj "$1" 'b["pane"]')" "$2"; } # サイドチャットの端末の様子
T1='【サイドから】(10:00 の返事のサイド)
試しの文  一行目
  字下げの "二行目" と `code`'
T2='【サイドから】(10:00 の返事のサイド)
2 回目の文'
touch "$HS.read" # 自動で閉じるのは、サイドの入力欄が空と読めた時だけ
for i in 1 2 3 4 5; do hopen $i; done
row 2 user "$T1" 3600 # 控えるより前からある同じ文 (時刻だけは後)
check "Hand off Main: 送った後は待ちになって残り、文は元の会話にそのまま届く" "$(for i in 1 2 3 4 5; do hand $i "$T1"; echo; done | xargs) $(left 1 2 3 4 5) $(hj 1 '[w["ok"] for w in b["hand"]["want"]]') $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["panes"]["wH:p101"]["sent"] == [sys.argv[2]])' "$HS" "$T1")" "200 200 200 200 200 1 1 1 1 1 [True] True"
for k in enqueue remove popAll; do row 2 $k "$T1"; done
row 2 user "$T1" -3600
row 2 user "$T1" 0 -tmp-other "$(hsid 92)"
check "例 4: 待ちの間に『送信』・サイドボタンで新しい文を送れる" "$(post /side/send "{\"parent\":\"$(hsid 3)\",\"n\":1,\"text\":\"追加の問い\"}") $(post /side/ask "{\"name\":\"20261211-100004-h4.md\",\"text\":\"追加の問い\"}")" "200 200"
for i in 3 4; do until_ 50 "hj $i 'len(b.get(\"queue\") or [])'" 0; done # 列の文を打つ Enter が、次の .failenter を先に使わないように。1 を閉じる /exit も同じなので、1 の行はこの後に足す
touch "$HS.failenter"
check "例 4: 取りやめた後の Hand off Main が送れなければ、その文の控えだけが消える" "$(hand 4 "$T2") $(hj 4 '(len(b["hand"]["want"]), "off" in b["hand"])')" "502 (1, True)"
SP1="$(hj 1 'b["tab"]')"
row 1 user "$T1"; row 3 user "$T1"; row 4 user "$T1"
check "例 1・3: 読まれた行が載ったら、画面を開いていなくても端末ごと閉じる" "$(gone 1) $(grep -c "tab close $SP1" "$HLOG")" "0 1"
check "例 2: 待ちの間に × で閉じられる" "$(post /side/close "{\"parent\":\"$(hsid 5)\",\"n\":1}") $(left 5)" "200 0"
sleep 5
check "例 2: 待ちの行・消えた行・取り消しの行・時刻が古い同じ文・別の会話の同じ文・控えより前の同じ文では閉じない" "$(left 2) $(hj 2 'b["state"] != "stopping"')" "1 True"
check "例 4: 『送信』の後は、前の文が読まれても残る" "$(left 3)" 1
check "例 4: サイドボタンの後に Hand off Main が送れなかった時も、前の文が読まれても残る" "$(left 4)" 1
check "例 4: もう一度 Hand off Main すると、また待ちになる" "$(hand 3 "$T2") $(left 3)" "200 1"
row 3 user "$T2"; row 2 queued "<pasted_content id=\"a1\">$T1</pasted_content id=\"a1\">"
check "例 2: 作業の途中で読まれた行 (貼り付けのタグ付き) で閉じる" "$(gone 2)" 0
check "例 4: 2 回目の文も読まれたら閉じる" "$(gone 3)" 0
hclose 4

# 送れない・届かない・起動し直し
for i in 6 7 8 9; do hopen $i; done
touch "$HS.failenter"
check "例 5: 送れなかった時は控えが残らない" "$(hand 6 "$T1") $(hj 6 '"hand" in b')" "502 False"
touch "$HS.read"; hsedit 's["stuck"]=1'
check "閉じる道なし: 入力欄に文が残った (送信は成功と返る)" "$(hand 8 "$T1") $(tail -n 1 "$STATE/send.jsonl" | grep -o '"stuck":true') $(hj 8 '[w["ok"] for w in b["hand"]["want"]]')" '200 "stuck":true [True]'
hsedit 's.pop("stuck")'
check "閉じる道なし: 送った後に元の会話の端末が閉じた" "$(hand 9 "$T1")$(hsedit 'del s["panes"]["wH:p109"]')" 200
hand 7 "$T1" > /dev/null
row 6 user "$T1"
kill $SPID; wait $SPID 2>/dev/null; rstart
row 7 user "$T1"
check "例 3: 待ちの間に rmv を起動し直しても、読まれたら閉じる" "$(gone 7)" 0
sleep 5
check "例 5: 送れなかった文と同じ行が載っても残る" "$(left 6)" 1
check "閉じる道なし: 入力欄に文が残った時・元の会話の端末が閉じた時は残る" "$(left 8 9)" "1 1"
hclose 6 8 9

# 送る文が queue に残る間は閉じない。1 = queue が空になったら閉じる / 3 = その間に 2 回目を送る / 4 = 届いたか分からない文の『もう一度送る』
for i in 1 3 4; do hopen $i; status $i working; post /side/ask "{\"name\":\"20261211-10000$i-h$i.md\",\"text\":\"先に聞いた文\"}" > /dev/null; done
touch "$HS.failenter"; status 4 idle
until_ 30 "hj 4 'b[\"queue\"][0].get(\"why\", \"\")[:9]'" 届いたか分からない
for i in 1 3 4; do hand $i "$T1" > /dev/null; done
check "例 4: 届いたか分からない文を『もう一度送る』" "$(hj 4 'b["queue"][0]["state"]') $(post /side/queue "{\"parent\":\"$(hsid 4)\",\"n\":1,\"id\":\"$(hj 4 'b["queue"][0]["id"]')\",\"act\":\"retry\"}")" "sending 200"
for i in 1 3 4; do row $i user "$T1"; done
sleep 5
check "例 4: 『もう一度送る』の後は、前の文が読まれても残る" "$(left 4)" 1
check "queue に文が残る間は、読まれても残る" "$(left 1 3)" "1 1"
hsedit 's["slowtype"]=1'; hand 3 "$T2" > "$TMP/hand3" & HP=$!
until_ 30 "python3 -c 'import json,sys; print(\"slowtype\" in json.load(open(sys.argv[1])) or len(json.load(open(sys.argv[2]))[sys.argv[3]][0][\"hand\"][\"want\"]))' '$HS' '$STATE/side.json' '$(hsid 3)'" 2
for i in 1 3; do status $i idle; done
sleep 3.5
check "2 回目を打っている途中は、1 回目が読まれて queue が空でも閉じない" "$(cat "$TMP/hand3") $(hj 3 '(len(b.get("queue") or []), [w.get("ok") for w in b["hand"]["want"]])')" " (0, [True, None])"
wait $HP
check "queue が空になると、記録に何も足さなくても閉じる" "$(gone 1)" 0
sleep 5
check "2 回送った時は、1 回目の行だけでは閉じない" "$(cat "$TMP/hand3") $(left 3)" "200 1"
hsedit 's["closefail"]=1'; row 3 user "$T2"
until_ 40 "hj 3 'b[\"state\"]'" stopping
sleep 2.5; C="$(left 3)"; hsedit 's.pop("closefail")'
check "2 行目が載ったら閉じる。閉じ損ねても、記録に何も足さず画面も開かずにやり直す" "$C $(gone 3)" "1 0"
hclose 4

# サイドチャットの端末で直に触った時。1 = 直に送った文 (行が載るのは UserPromptSubmit の hook が終わってから) / 3 = 端末の書きかけ / 4 = 人の新しい文ではない行 (Hand off Main より前に待ちに入っていた文・rmv が queue から打った文・自動の知らせ)
ssid() { printf 'c1000000-0000-4000-8000-%012d' "$1"; }
srec() { rec "side$1" "$(ssid "$1")" "$(hj "$1" 'b["pane"]')" "$(hj "$1" 'b["tab"]')" prompt; } # サイドチャットの hook が依頼の控えを置いた
srow() { row "$1" "$2" "$3" 0 -tmp-proj "$(ssid "$1")"; } # サイドチャット自身の記録に 1 行足す
for i in 1 3 4; do hopen $i; done
srec 4; srow 4 user "依頼 side4"; status 4 working; post /side/ask '{"name":"20261211-100004-h4.md","text":"先に聞いた文"}' > /dev/null; srow 4 enqueue "端末で先に打った文"
for i in 1 3 4; do hand $i "$T1" > /dev/null; done
status 1 working; srec 1; SP3="$(hj 3 'b["pane"]')"; hsedit 's["panes"][a[0]]["buf"]="端末の書きかけ"' "$SP3"
srow 4 user "端末で先に打った文"; srow 4 user "<task-notification>終わった</task-notification>"; status 4 idle; until_ 50 "hj 4 'len(b.get(\"queue\") or [])'" 0; srow 4 user "先に聞いた文"
for i in 1 3 4; do row $i user "$T1"; done
sleep 5
C="$(left 1) $(hj 1 '"off" in b["hand"]')"; srow 1 user "依頼 side1"; status 1 idle; until_ 30 "hj 1 '\"off\" in b[\"hand\"]'" True; sleep 3
check "例 4: 端末で直に送った文があると、行が載る前は待ち、載ったら取りやめて残る" "$C $(left 1) $(hj 1 '"off" in b["hand"]')" "1 False 1 True"
C="$(left 3) $(hj 3 '"off" in b["hand"]') $(grep -c "send-text $SP3 /exit" "$HLOG")"; hsedit 's["panes"][a[0]].pop("buf")' "$SP3"
check "端末の入力欄に書きかけがある間は /exit を打たず待ちのまま残り、欄が空になると閉じる" "$C $(gone 3)" "1 False 0 0"
check "Hand off Main より前に待ちに入っていた文・queue から送った文・自動の知らせの行がサイドチャットの記録に載っても閉じる" "$(gone 4)" 0
hclose 1
# 5 = 前に束ねて読まれた待ちの文と同じ文を、待つ間に直に送る / 6 = Hand off Main より前の依頼の控えが残り、記録の行と文が合わない (人は何もしない)
for i in 5 6; do hopen $i; srec $i; done
srow 5 user "依頼 side5"; srow 5 enqueue "続けて"; srow 5 enqueue "もう一つ"; srow 5 user "続けて
もう一つ"; srow 6 user "<command-message>x</command-message>"
sleep 2.5
for i in 5 6; do hand $i "$T1" > /dev/null; done
srow 5 user "続けて"
for i in 5 6; do row $i user "$T1"; done
check "Hand off Main より前の依頼の控えが残り、記録の行と文が合わなくても、読まれたら閉じる" "$(gone 6)" 0
until_ 30 "hj 5 '\"off\" in b[\"hand\"]'" True
check "例 4: 前に束ねて読まれた待ちの文と同じ文を端末で直に送っても、取りやめて残る" "$(left 5) $(hj 5 '"off" in b["hand"]')" "1 True"
hclose 5

# Rex の元の会話も同じ判定で閉じる
rsedit 's["boot"]="idle"'
post /side/open "{\"name\":\"$R0\"}" > /dev/null; side $R0 'd' > /dev/null
B5="$(rbr 1 'b["rex"]["block"]')"
row 0 user "前の依頼" 0 -tmp-proj "$RP"
check "Rex: Hand off Main で待ちになる (GET /side の hand)" "$(handoff "$R0" "$RP" "$T1") $(side $R0 'd["branches"][0].get("hand")')" "200 True"
row 0 user "$T1" 0 -tmp-proj "$RP"
until_ 50 "rs 'a[0] in s[\"blocks\"]' '$B5'" False
check "Rex: 読まれた行が載ったら閉じる" "$(rs 'a[0] in s["blocks"]' "$B5") $(side $R0 'len(d["branches"])')" "False 0"
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
[ "$FAIL" = 0 ] && rm -rf "$TMP" || { echo "log: $TMP/server.log"; tail -20 "$TMP/server.log"; }
[ "$FAIL" = 0 ]
