#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# サイドチャットの見張り (server 側、rmv-1m6): 届いたか分からない文の案内の字・終わったサイドチャットへのサイドボタンは 1 回目で gone と書き 2 回目で新しいサイドチャット・
# 見張りは自分のサイドチャットだけを herdr に聞く・動いているサイドチャットは 45 秒を過ぎても入力待ち (idle・done) になったら画面を読み直さずに届く、を見る。
# 偽の herdr は side-tabs.test.sh の写し。RMV_SERVER で旧実装に当てる negative control 用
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
    P[f"{ws}:p{n}"] = {"tab": f"{ws}:t{n}", "ws": ws, "agent": None, "term": f"term{n}", "status": s.get("newstatus", "idle")}  # newstatus: 起こした枝を最初から作業中にする (試験が setpane するまでに入力待ちで届かないように)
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
MAIN=20261129-100000-main.md

start() {
  RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_EXT_ORIGINS=chrome-extension://sidetest RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 bun run "$SERVER" >> "$TMP/server.log" 2>&1 &
  SPID=$!
  for _ in $(seq 50); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done
}
post() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "origin: $BASE" -H 'content-type: application/json' --data "$2" "$BASE$1"; }
# 閉じる操作に、現在の枝の made を添える
close_branch() {
  local body
  body=$(python3 -c 'import json,sys; parent,n=sys.argv[2],int(sys.argv[3]); b=next((b for b in json.load(open(sys.argv[1])).get(parent, []) if b["n"] == n), {}); print(json.dumps(dict(parent=parent,n=n,made=b.get("made"))))' "$STATE/side.json" "$1" "$2") || return
  post /side/close "$body"
}
side() { curl -s "$BASE/side?name=$1" | python3 -c "import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$2"; }
paneof() { python3 -c 'import json,sys; print([b["pane"] for b in json.load(open(sys.argv[1]))[sys.argv[2]] if b["n"] == int(sys.argv[3])][0])' "$STATE/side.json" "$1" "$2"; }
# side.json の直読み (GET /side は全部の枝を照らすので、見張りだけの動きを見る時は使わない)
sidef() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$STATE/side.json" "$1"; }
setpane() { hsedit 's["panes"][a[0]].update(agent="claude", status=a[1])' "$1" "$2"; }
js() { python3 -c 'import json,sys; print(json.dumps({"name": sys.argv[1], "text": sys.argv[2]}))' "$1" "$2"; }
start

# ---- 届いたか分からない文の案内の字 ----
check "案内: 欄に本文と違う文があるか、長い本文が畳まれた時の字" "$(grep -cF '"サイドの入力欄に本文と違う文があるか、長い本文が畳まれて読めないので送っていない。欄に本文が残っているなら枝の端末で Enter して『捨てる』、違う文なら欄を消して『もう一度送る』"' "$SERVER")" 1

# ---- 終わった枝: サイド入力欄から送ると 409 で gone と書く。💬 は終わった枝を使わず、押すたびに新しい枝を起こす ----
check "POST /side/open: 枝 1" "$(post /side/open "{\"name\":\"$MAIN\"}")" 200
check "GET /side: 照らして live" "$(side $MAIN 'd["branches"][0]["state"]')" live
hsedit 's["panes"][a[0]]["agent"] = None' "$(paneof "$P" 1)"  # 枝の Claude が終わった (素のシェルが残る)
check "POST /side/send: 終わった枝へは 409『Claude が終わった』" "$(post /side/send "{\"parent\":\"$P\",\"n\":1,\"text\":\"終わった枝への問い\"}") $(cat "$TMP/body")" "409 Claude が終わった"
check "send: 断る前に side.json に gone と書く (画面の読み直しを待たない)" "$(sidef "[(b['n'], b['state'], b.get('why')) for b in d['$P']]")" "[(1, 'gone', 'Claude が終わった')]"
check "POST /side/ask: 新しい枝を起こして送る" "$(post /side/ask "$(js $MAIN 終わった枝への問い)"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["state"])' "$TMP/body" 2>/dev/null)" "200 2 starting"
close_branch "$P" 1 > /dev/null; close_branch "$P" 2 > /dev/null

# ---- 見張り: 自分の枝だけを見る・動いている枝は時間で止めない。💬 は新しい枝 (起動中) を起こして文を積み、その枝の Claude が入力待ちになったら届ける ----
check "POST /side/open: 親 P の枝" "$(post /side/open "{\"name\":\"$MAIN\"}")" 200
check "POST /side/open: 親 Q の枝" "$(post /side/open '{"name":"20261129-100001-other.md"}')" 200
side $MAIN d > /dev/null  # 照らし合わせて live にする
check "GET /side の後: 2 本とも live" "$(sidef "[(b['n'], b['state']) for p in ('$P', '$Q') for b in d[p]]")" "[(1, 'live'), (1, 'live')]"
BP="$(paneof "$Q" 1)"
T0=$(date +%s); hsedit 's["newstatus"] = "working"'
check "POST /side/ask: 新しい枝 (起動中) に積む" "$(post /side/ask "$(js $MAIN 作業中の枝への問い)"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["queued"])' "$TMP/body")" "200 2 True"
AP="$(paneof "$P" 2)"; setpane "$AP" working
N0="$(wc -l < "$HLOG")"; sleep 4
check "見張り: 4 秒の間に自分の枝の pane を見る" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c "pane get $AP" | awk '{print ($1 > 0)}')" 1
check "見張り: ほかの親の枝の pane には herdr を呼ばない" "$(tail -n +$((N0 + 1)) "$HLOG" | grep -c " $BP")" 0
# 起動の待ち (30 秒 + 15 秒) を過ぎても作業中のまま
while [ $(( $(date +%s) - T0 )) -lt 48 ]; do sleep 1; done
check "見張り: 48 秒たっても作業中の間は打たず、理由も付けない" "$(grep -c "send-text $AP" "$HLOG") $(sidef "[(q['state'], q.get('why')) for b in d['$P'] if b['n'] == 2 for q in b.get('queue', [])]")" "0 [('wait', None)]"
setpane "$AP" idle
for _ in $(seq 40); do [ "$(grep -c "send-text $AP" "$HLOG")" -gt 0 ] && break; sleep 0.2; done
check "見張り: 入力待ちになったら画面を読み直さずに 1 回届く" "$(grep -c "send-text $AP 作業中の枝への問い" "$HLOG")" 1

# herdr は作業を終えた focus されていない pane (枝は裏の tab) を done と返す: done も入力待ちとして届く
check "POST /side/ask: もう 1 本起こして積む" "$(post /side/ask "$(js $MAIN "done の枝への問い")"; python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("", d["n"], d["queued"])' "$TMP/body")" "200 3 True"
AP="$(paneof "$P" 3)"; setpane "$AP" working; hsedit 's.pop("newstatus")'; sleep 1
setpane "$AP" done
for _ in $(seq 40); do [ "$(grep -c "send-text $AP done の枝への問い" "$HLOG")" -gt 0 ] && break; sleep 0.2; done
check "見張り: done (作業を終えた裏の枝) になったら画面を読み直さずに 1 回届く" "$(grep -c "send-text $AP done の枝への問い" "$HLOG")" 1
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
[ "$FAIL" = 0 ] && rm -rf "$TMP" || { echo "log: $TMP/server.log"; tail -20 "$TMP/server.log"; }
[ "$FAIL" = 0 ]
