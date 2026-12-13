#!/usr/bin/env bash
# perm-state.py の notify: foyer の画面の許可待ちだけ state/perm-notify のコマンドへ文面を渡す
# 後半: Rex の block の会話 (rex_block あり・herdr の pane なし) の許可待ちも、session 名かタブ名で絞って送る
set -euo pipefail
HOOK=${HOOK:-$(cd "$(dirname "$0")/.." && pwd)/hooks/perm-state.py}
T=$(mktemp -d)
mkdir -p "$T/state"
echo '{"permNotifyLabels":["foyer"]}' > "$T/state/config.json" # 知らせる pane 名は設定から (書かなければ全部)
fail=0

run() { # $1 = herdr が返す label
  cat >"$T/herdr" <<EOF
#!/bin/sh
echo '{"result":{"pane":{"label":"$1"}}}'
EOF
  chmod +x "$T/herdr"
  rm -f "$T/out"
  echo '{"hook_event_name":"PermissionRequest","session_id":"s1","cwd":"/x/sot-flow/.worktrees/feat","tool_name":"Bash","tool_input":{"command":"git push"}}' |
    RMV_STATE_DIR="$T/state" RMV_HERDR_BIN="$T/herdr" HERDR_ENV=1 HERDR_PANE_ID=wZ:p9 CLAUDE_CODE_ENTRYPOINT=cli python3 "$HOOK"
  sleep 1
}
check() { if eval "$2"; then echo "ok: $1"; else echo "NG: $1"; fail=1; fi; }

run foyer
check "設定が無ければ送らない" '[ ! -e "$T/out" ]'

echo "cat > $T/out" >"$T/state/perm-notify"
run foyer
check "foyer の画面は送る" 'grep -q "許可待ち: sot-flow · Bash · git push" "$T/out" && grep -q "wZ:p9" "$T/out"'
run ""
check "foyer 以外の画面は送らない" '[ ! -e "$T/out" ]'

# ---- Rex の block の会話 ----
# Orca・herdr の env を外す (この試験を Orca や herdr の中で流しても rex_ids が None にならないように)
BLOCK=block:11111111-2222-3333-4444-555555555555
mkdir -p "$T/sessions"
cat >"$T/rex" <<EOF
#!/bin/sh
echo "\$*" >> "$T/rexargs"
[ -e "$T/rexdown" ] && { echo "Error: no Rex server is running" >&2; exit 4; }
case "\$*" in
  *"block inspect"*) echo '{"session_id":"session:s1","block":{"block_id":"$BLOCK","label":"shell","window_id":"window:w2"}}' ;;
  *"window ls"*) echo '{"session_id":"session:s1","label":"work","windows":[{"window_id":"window:w1","label":"other"},{"window_id":"window:w2","label":"tab1"}]}' ;;
esac
EOF
chmod +x "$T/rex"
echo "echo call >> $T/calls; cat >> $T/out" >"$T/state/perm-notify"
rrun() { # $1 = REX_BLOCK (空なら Rex の外 = Orca の端末と同じ、場所の無い会話)
  rm -f "$T/out" "$T/calls" "$T/rexargs"
  echo '{"hook_event_name":"PermissionRequest","session_id":"s2","cwd":"/x/sot-flow/.worktrees/feat","tool_name":"Bash","tool_input":{"command":"git push"}}' |
    env -u ORCA_TERMINAL_HANDLE -u ORCA_STRUCTURED_SESSION -u ORCA_AGENT_SESSION_ID -u HERDR_ENV -u HERDR_PANE_ID -u HERDR_SOCKET_PATH -u REX_SERVER \
      REX_BLOCK="$1" RMV_STATE_DIR="$T/state" RMV_REX_BIN="$T/rex" RMV_SESSIONS_DIR="$T/sessions" CLAUDE_CODE_ENTRYPOINT=cli python3 "$HOOK"
  sleep 1
}
calls() { [ -e "$T/calls" ] && wc -l <"$T/calls" | tr -d ' ' || echo 0; }

rm -f "$T/state/config.json" # 一覧を書いていない = Rex の許可待ちを全部送る
rrun "$BLOCK"
check "Rex: 一覧なしなら 1 回送る" '[ "$(calls)" = 1 ]'
check "Rex: 文面に repo・ツール・中身と Rex の session 名・タブ名" 'grep -q "許可待ち: sot-flow · Bash · git push" "$T/out" && grep -q "rmv か Rex の画面 work / tab1 で許可してください" "$T/out"'
check "Rex: rex は --autostart=false で block を名指しして呼ぶ" 'grep -q -- "--autostart=false.*block inspect $BLOCK" "$T/rexargs"'

echo '{"permNotifyLabels":["foyer"]}' > "$T/state/config.json"
rrun "$BLOCK"
check "Rex: 名前が一覧に無い会話は送らない" '[ "$(calls)" = 0 ]'
echo '{"permNotifyLabels":["tab1"]}' > "$T/state/config.json"
rrun "$BLOCK"
check "Rex: タブ名が一覧にあれば送る" '[ "$(calls)" = 1 ]'
echo '{"permNotifyLabels":["work"]}' > "$T/state/config.json"
rrun "$BLOCK"
check "Rex: session 名が一覧にあれば送る" '[ "$(calls)" = 1 ]'

touch "$T/rexdown" # Rex の server が答えない
rrun "$BLOCK"
check "Rex: 一覧ありで名前が取れなければ送らない" '[ "$(calls)" = 0 ]'
rm -f "$T/state/config.json"
rrun "$BLOCK"
check "Rex: 一覧なしで名前が取れなければ block で送る" '[ "$(calls)" = 1 ] && grep -q "Rex の画面 $BLOCK で" "$T/out"'
rm -f "$T/rexdown"

rrun ""
check "pane も block も無い会話 (Orca の端末) は今も送らない" '[ "$(calls)" = 0 ]'

rm -rf "$T"
exit $fail
