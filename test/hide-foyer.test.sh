#!/usr/bin/env bash
# sub (herdr の pane 名が設定 workerLabels の "foyer") の返事は Agent 側 (agent.type=foyer) に出し、メイン (agent null) には出さない。
# 印の無い pane (pane 名なし / 依頼N) は herdr のどの tab に居てもメイン (2026-12-01 user: tab の位置で分けるのをやめた)。tab は hook が herdr_tab に記録するが、メインかどうかは決めない。
# hook は herdr_label を記録に残す (記録は消さない: foyer runner が読む)。RMV_HOOK / RMV_SERVER で旧実装に当てる negative control 用
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${RMV_HOOK:-$A/hooks/stop-to-fragment.py}"
SERVER="${RMV_SERVER:-$A/server.ts}"
export CLAUDE_CODE_ENTRYPOINT=cli
unset ORCA_TERMINAL_HANDLE HERDR_SESSION
TMP="$(mktemp -d)"
export RMV_SESSIONS_DIR="$TMP/no-sessions"
STATE="$TMP/state"; mkdir -p "$STATE/history" "$STATE/perm"
echo '{"workerLabels":["foyer"]}' > "$STATE/config.json" # pane 名 foyer をワーカーに回すのは設定から (既定は無し)
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
FAIL=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }
field() { python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print("null" if v is None else v)' "$1" "$2"; }

# herdr stub: pane get → 名前は env HERDR_STUB_LABEL、tab は HERDR_STUB_TAB (既定 wS:t1) / agent list は p1 (tab 1) と p4 (tab 2) / tab list の wY は今日の w3 の形 (一番若い 25 がサイドチャットのタブ rmv-side-1) / pane list は空
cat > "$TMP/herdr" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "pane get") echo "{\"result\":{\"pane\":{\"pane_id\":\"$3\",\"label\":${HERDR_STUB_LABEL:-null},\"tab_id\":\"${HERDR_STUB_TAB:-wS:t1}\"}}}" ;;
  "tab list") echo '{"result":{"tabs":[{"workspace_id":"wS","tab_id":"wS:t1","number":1},{"workspace_id":"wS","tab_id":"wS:t2","number":2},{"workspace_id":"wY","tab_id":"wY:tS","number":25,"label":"rmv-side-1"},{"workspace_id":"wY","tab_id":"wY:tT","number":26,"label":"1"},{"workspace_id":"wY","tab_id":"wY:tV","number":27,"label":"再開"}]}}' ;;
  "agent list") echo '{"result":{"agents":[{"pane_id":"wS:p1","agent":"claude","agent_status":"working","terminal_title":"記号なしの題名","tab_id":"wS:t1"},{"pane_id":"wS:p4","agent":"claude","agent_status":"idle","terminal_title":"古い記録","tab_id":"wS:t2"}]}}' ;;
  *) echo '{"result":{"panes":[]}}' ;;
esac
STUB
chmod +x "$TMP/herdr"

# --- hook: foyer の pane なら herdr_label=foyer、名前なしなら null。どちらも記録は書く ---
FIX="$A/test/fixture-lowload.jsonl"
HERDR_STUB_LABEL='"foyer"' HERDR_ENV=1 HERDR_PANE_ID=wS:p7 RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
SUB="$(field "$STATE/latest.json" name)"
check "hook: foyer pane の記録は書く" "$([ -f "$STATE/history/$SUB" ] && echo yes)" yes
check "hook: herdr_label=foyer" "$(field "$STATE/history/${SUB%.md}.json" herdr_label)" foyer
sleep 1.1
HERDR_ENV=1 HERDR_PANE_ID=wS:p1 RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
LEAD="$(field "$STATE/latest.json" name)"
check "hook: 名前なし pane は herdr_label null" "$(field "$STATE/history/${LEAD%.md}.json" herdr_label)" null
check "hook: tab を herdr_tab に記録" "$(field "$STATE/history/${LEAD%.md}.json" herdr_tab)" wS:t1
sleep 1.1
# tab 2 の pane (名前は user 風の 依頼1、foyer ではない) → 印が無いのでメイン
HERDR_STUB_LABEL='"依頼1"' HERDR_STUB_TAB=wS:t2 HERDR_ENV=1 HERDR_PANE_ID=wS:p3 RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
TAB2="$(field "$STATE/latest.json" name)"
sleep 1.1
# 今日の w3 の形 (2026-12-01): workspace の一番若い tab がサイドのタブ rmv-side-1 で、その後ろの tab (26・27) の印の無い会話 → メイン
HERDR_STUB_LABEL='"1"' HERDR_STUB_TAB=wY:tT HERDR_ENV=1 HERDR_PANE_ID=wY:p1T RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
W3T="$(field "$STATE/latest.json" name)"
sleep 1.1
HERDR_STUB_TAB=wY:tV HERDR_ENV=1 HERDR_PANE_ID=wY:p1V RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
W3V="$(field "$STATE/latest.json" name)"
sleep 1.1
# 古い記録 (herdr_tab なし) の pane wS:p4 は agent list で tab 2 → 印が無いのでメイン
HERDR_ENV=1 HERDR_PANE_ID=wS:p4 RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
OLD="$(field "$STATE/latest.json" name)"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d.pop("herdr_tab", None); json.dump(d, open(p, "w"))' "$STATE/history/${OLD%.md}.json"
sleep 1.1
HERDR_STUB_LABEL='"foyer"' HERDR_ENV=1 HERDR_PANE_ID=wS:p9 RMV_HERDR_BIN="$TMP/herdr" RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
SUBPERM="$(field "$STATE/latest.json" name)"
# wS:p9 の sub は許可待ち中 (session key = herdr__wS-p9)
python3 -c 'import json,sys,datetime; json.dump({"id":"perm1","tool":"Bash","detail":"git push","ts":datetime.datetime.now().astimezone().isoformat(timespec="seconds"),"herdr_pane":"wS:p9"},open(sys.argv[1],"w"))' "$STATE/perm/herdr__wS-p9.json"

# --- server ---
RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 bun run "$SERVER" > "$TMP/server.log" 2>&1 &
SPID=$!
for _ in $(seq 50); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done
names() { curl -s "$BASE/history" | python3 -c 'import json,sys; print(" ".join(sorted(e["name"] for e in json.load(sys.stdin))))'; }
GOT="$(names)"
check "/history: Lead の返事は出る" "$(echo "$GOT" | grep -c "$LEAD")" 1
agentType() { curl -s "$BASE/history" | python3 -c "import json,sys; print([(e.get('agent') or {}).get('type') for e in json.load(sys.stdin) if e['name']=='$1'][0])"; }
check "/history: 許可待ちの sub は出る" "$(echo "$GOT" | grep -c "$SUBPERM")" 1
check "/history: 許可待ちの無い sub も出る" "$(echo "$GOT" | grep -c "$SUB")" 1
check "/history: sub は Agent 側 (agent.type=foyer)" "$(agentType "$SUB")" foyer
check "/history: 許可待ちの sub も Agent 側" "$(agentType "$SUBPERM")" foyer
check "/history: Lead (tab 1) はメイン (agent null)" "$(agentType "$LEAD")" None
check "/history: tab 2 の pane も印 (workerLabels の名前) が無ければメイン" "$(agentType "$TAB2")" None
check "/history: 一番若い tab がサイドのタブでも、後ろの tab 26・27 の会話はメイン (今日の w3 の形)" "$(agentType "$W3T") $(agentType "$W3V")" "None None"
check "/history: herdr_tab の無い古い記録も tab 2 ではメイン" "$(agentType "$OLD")" None
check "/history: 記録は残っている (foyer runner が読む)" "$([ -f "$STATE/history/$SUB" ] && echo yes)" yes
# herdr の agent_status を持ち回る (題名に ◑ が無くても作業中と分かる)
check "/history: herdr の agent_status を status に載せる" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e.get('status') for e in json.load(sys.stdin) if e['name']=='$LEAD'][0])")" working
kill $SPID 2>/dev/null; wait $SPID 2>/dev/null
rm -rf "$TMP"
[ "$FAIL" = 0 ]
