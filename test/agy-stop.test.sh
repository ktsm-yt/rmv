#!/usr/bin/env bash
# Antigravity (agy) の返事を積む hook (hooks/agy-stop.py) の試験。本物の agy・herdr は使わない: herdr は stub で、pane の agent を $TMP/panes/<pane> から返す。state は一時領域。
# 実行: bash test/agy-stop.test.sh   (python3 が要る)。RMV_AGY_HOOK=<path> で hook を差し替えられる (壊した写しに当てる negative control 用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${RMV_AGY_HOOK:-$A/hooks/agy-stop.py}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
N=0
FAIL=0
check() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }

mkdir -p "$TMP/panes"
cat > "$TMP/herdr" <<EOF
#!/usr/bin/env bash
# pane get <pane> だけ答える。agent は \$TMP/panes/<pane> の中身 (無ければ pane は無い)
if [ "\$1 \$2" = "pane get" ] && [ -f "$TMP/panes/\$3" ]; then
  printf '{"result":{"pane":{"pane_id":"%s","agent":"%s","label":null,"tab_id":"w1:t1"}}}\n' "\$3" "\$(cat "$TMP/panes/\$3")"
  exit 0
fi
echo '{"error":{"code":"pane_not_found"}}'; exit 1
EOF
chmod +x "$TMP/herdr"
echo agy > "$TMP/panes/w1:p1"
echo claude > "$TMP/panes/w1:p2"

CA=11111111-2222-4333-8444-555555555555
CB=66666666-7777-4888-8999-000000000000
# 1.5.30 で見た transcript の形 (1 行 1 JSON)。道具の回は本文の無い PLANNER_RESPONSE (tool_calls) → 道具の結果 → 本文つきの PLANNER_RESPONSE
cat > "$TMP/plain.jsonl" <<'EOF'
{"step_index":0,"type":"USER_INPUT","content":"前の依頼"}
{"step_index":1,"type":"PLANNER_RESPONSE","content":"前の返事"}
{"step_index":2,"type":"USER_INPUT","content":"一行だけ返して"}
{"step_index":3,"type":"PLANNER_RESPONSE","content":"一行の返事です"}
EOF
cat > "$TMP/tool.jsonl" <<'EOF'
{"step_index":2,"type":"USER_INPUT","content":"note.txt を読んで"}
{"step_index":3,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"view_file"}]}
{"step_index":4,"type":"GENERIC","content":"三通目了解"}
{"step_index":5,"type":"PLANNER_RESPONSE","content":"三通目了解"}
{"step_index":6,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"noop"}]}
EOF
cat > "$TMP/noreply.jsonl" <<'EOF'
{"step_index":0,"type":"USER_INPUT","content":"前の依頼"}
{"step_index":1,"type":"PLANNER_RESPONSE","content":"前の返事"}
{"step_index":2,"type":"USER_INPUT","content":"次の依頼"}
{"step_index":3,"type":"PLANNER_RESPONSE","tool_calls":[{"name":"view_file"}]}
EOF

# stop <sid> <transcript> [root] [event] → hook。env は呼ぶ側で HERDR_ENV・HERDR_PANE_ID を付ける
stop() { python3 -c 'import json,sys; print(json.dumps({"conversationId":sys.argv[1],"rootConversationId":sys.argv[3],"transcriptPath":sys.argv[2],"cwd":"/x/a","hookEventName":sys.argv[4],"continuationActive":False,"fullyIdle":True,"terminationReason":"NO_TOOL_CALL"}))' "$1" "$TMP/$2.jsonl" "${3:-$1}" "${4:-Stop}" | RMV_STATE_DIR="$STATE" RMV_HERDR_BIN="$TMP/herdr" python3 "$HOOK"; }
count() { ls "$STATE/history" 2>/dev/null | grep -c '\.json$'; }
inpane() { env HERDR_ENV=1 HERDR_PANE_ID="$1" bash -c "$(declare -f stop); TMP='$TMP' STATE='$STATE' HOOK='$HOOK'; shift; stop \"\$@\"" _ "$@"; }

# 2-2: 書かない回
out="$(env -u HERDR_ENV -u HERDR_PANE_ID bash -c "$(declare -f stop); TMP='$TMP' STATE='$STATE' HOOK='$HOOK'; stop $CA plain")"
check "2-2 herdr の外 (env 無し) は書かず、stdout は decision の 1 行" "$(count) $out" '0 {"decision":""}'
inpane w1:p2 "$CA" plain >/dev/null
check "2-2 Claude Code の pane の中から起こした agy (agy -p) は書かない" "$(count)" 0
inpane w1:p9 "$CA" plain >/dev/null
check "2-2 herdr に無い pane は書かない" "$(count)" 0
inpane w1:p1 "$CA" plain "$CB" >/dev/null
check "2-2 手伝いの会話 (root が違う) は書かない" "$(count)" 0
inpane w1:p1 "$CA" plain "$CA" PreToolUse >/dev/null
inpane w1:p1 not-a-uuid plain >/dev/null
check "2-2 Stop でない・会話 ID が UUID でない回は書かない" "$(count)" 0
inpane w1:p1 "$CA" noreply >/dev/null
out="$(inpane w1:p1 "$CA" missing)"
check "2-2 本文の無い回・transcript が無い回は書かず、stdout は decision の 1 行" "$(count) $out" '0 {"decision":""}'

# 2-1: herdr の pane の agy の返事
out="$(inpane w1:p1 "$CA" plain)"
check "2-1 記録が 1 件でき、stdout は decision の 1 行" "$(count) $out" '1 {"decision":""}'
check "2-1 meta は agent_kind agy・端末なし・herdr_pane・会話 ID" "$(python3 -c 'import json,glob,sys; m=json.load(open(glob.glob(sys.argv[1]+"/history/*.json")[0])); print(m["agent_kind"], m["terminal"], m["herdr_pane"], m["session_id"]==sys.argv[2], m["cwd"], m["step_index"], m["herdr_tab"])' "$STATE" "$CA")" "agy None w1:p1 True /x/a 3 w1:t1"
check "2-1 本文は最後の USER_INPUT より後の PLANNER_RESPONSE" "$(cat "$STATE"/history/*.md)" "一行の返事です"
check "2-1 出来事 (events) に reply が 1 行、鍵は herdr__w1-p1" "$(python3 -c 'import json,sys,glob; ev=[json.loads(l) for f in glob.glob(sys.argv[1]+"/events/*.jsonl") for l in open(f) if l.strip()]; print(len(ev), ev[-1].get("kind"), ev[-1]["place"]["key"], ev[-1]["conv"]["by"])' "$STATE" 2>&1)" "1 reply herdr__w1-p1 agy"

# 2-2b: 同じ会話・同じ step_index は 1 件
inpane w1:p1 "$CA" plain >/dev/null
check "2-2b 同じ会話・同じ step_index で 2 回呼んでも記録は 1 件" "$(count)" 1

# 2-1: 道具の回は道具の途中の空の応答を使わず、本文つきの最後の 1 つ
inpane w1:p1 "$CB" tool >/dev/null
check "2-1 道具の回の本文は道具の後の本文つきの応答" "$(count) $(cat "$STATE"/history/*-"$CB"-*.md)" "2 三通目了解"

echo "$((N - FAIL))/$N passed"
[ "$FAIL" -eq 0 ]
