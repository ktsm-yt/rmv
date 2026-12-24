#!/usr/bin/env bash
# 赤ペン送信の確認: hook が terminal を記録するか / server の POST /send の許可・拒否。
# 本物の rmv/state と orca は触らない (RMV_STATE_DIR と RMV_ORCA_BIN を一時領域へ向ける)。
# 実行: bash rmv/test/akapen.test.sh   (bun と python3 が要る)
#   RMV_HOOK=<path> で hook を差し替えられる (旧実装に当てる negative control 用)
#   RMV_SERVER=<path> で server を差し替えられる (同上)
# 規則 (docs/rebuild/rules.md): R-031 /sessions の行とキー
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
HOOK="${RMV_HOOK:-$A/hooks/stop-to-fragment.py}"
SERVER="${RMV_SERVER:-$A/server.ts}"
PERMHOOK="${RMV_PERM_HOOK:-$A/hooks/perm-state.py}"
# hook は claude -p (entrypoint sdk-*) の返事を捨てる。親が -p でも結果が変わらないよう対話側に固定する
export CLAUDE_CODE_ENTRYPOINT=cli
# hook は Orca 外 (handle なし) の返事を記録しない。Orca の外から実行しても通るよう既定は handle あり (なしを試す箇所は env -u)
export ORCA_TERMINAL_HANDLE=term_env
# herdr 配下から実行しても結果が変わらないよう herdr の env は外す (herdr を試す箇所だけ明示で付ける)
unset HERDR_ENV HERDR_PANE_ID HERDR_SOCKET_PATH HERDR_SESSION
# hook は RMV_HERDR_BIN が無いと本物の herdr に pane の名前を聞く。herdr の入った Mac では本物の pane の名前が記録に混ざる (CI には herdr が無い)。server は起動の行で stub を渡す
export RMV_HERDR_BIN=/usr/bin/false
# ここで見るのは Mac の道 (画像はクリップボード経由、/open は open)。Linux で流しても同じ道を見るよう固定する。Linux・WSL の道は wsl.test.sh
export RMV_PLATFORM=darwin
echo "Mac の道の試験 (RMV_PLATFORM=darwin、流している OS は $(uname))"
command -v sips > /dev/null || export RMV_THUMB_SIPS=/usr/bin/false
TMP="$(mktemp -d)"
# hook は Claude Code の sessions/ を読んで bg session の端末を取り直す。本物の ~/.claude/sessions を読まないよう空の場所に向ける
export RMV_SESSIONS_DIR="$TMP/no-sessions"
STATE="$TMP/state"
STUB="$TMP/orca-stub"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
N=0
FAIL=0

ok() { N=$((N + 1)); echo "ok   $1"; }
ng() { N=$((N + 1)); FAIL=$((FAIL + 1)); echo "FAIL $1"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else ng "$1 (want $3, got $2)"; fi; }
# 画面の字 = / と、/ が名指す /ui/ の部品をつないだ物 (CSS と script は ui/ の部品にある)
page() { local h; h="$(curl -s "$BASE/")"; printf '%s\n' "$h"; for p in $(printf '%s' "$h" | grep -oE '"/ui/[a-z0-9-]+\.(css|js|mjs)"' | tr -d '"'); do curl -s "$BASE$p"; done; }
field() { python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print("null" if v is None else v)' "$1" "$2"; }

# --- hook ---
FIX="$A/test/fixture-lowload.jsonl"
ORCA_TERMINAL_HANDLE=term_test RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
WITH="$(field "$STATE/latest.json" name)"
check "hook: ORCA_TERMINAL_HANDLE あり → latest.json.terminal" "$(field "$STATE/latest.json" terminal)" term_test
check "hook: history/<name>.json にも terminal" "$(field "$STATE/history/${WITH%.md}.json" terminal)" term_test
# Orca 外 (ORCA_TERMINAL_HANDLE なし) の返事は記録しない: history / latest.* が増えも変わりもしない
BEFORE_LS="$(ls "$STATE/history" | sort | tr '\n' ' ')"; BEFORE_LATEST="$(cat "$STATE/latest.json")"
env -u ORCA_TERMINAL_HANDLE RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
check "hook: ORCA_TERMINAL_HANDLE なし → history に新しいファイルを足さない" "$(ls "$STATE/history" | sort | tr '\n' ' ')" "$BEFORE_LS"
check "hook: ORCA_TERMINAL_HANDLE なし → latest.json も変えない" "$(cat "$STATE/latest.json")" "$BEFORE_LATEST"
# 以降の server 試験は「terminal なし entry」(過去に記録済みの履歴) を前提にするので、hook を通さず手で置く
WITHOUT="${WITH%.md}-noterm.md"
cp "$STATE/history/$WITH" "$STATE/history/$WITHOUT"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["terminal"]=None; d["name"]=sys.argv[3]; json.dump(d,open(sys.argv[2],"w"),ensure_ascii=False)' "$STATE/history/${WITH%.md}.json" "$STATE/history/${WITHOUT%.md}.json" "$WITHOUT"
cp "$STATE/history/$WITHOUT" "$STATE/latest.html"; cp "$STATE/history/${WITHOUT%.md}.json" "$STATE/latest.json"
check "hook: 手置きの terminal なし entry (server 試験の前提)" "$(field "$STATE/latest.json" terminal)" null
# SubagentStop: 同じ script を subagent の返事にも使う。history にだけ agent 付きで書き、latest.* (本体の返事) は触らない
SUBFIX="$A/test/fixture-subagent.jsonl"
BEFORE="$(cat "$STATE/latest.html")"
ORCA_TERMINAL_HANDLE=term_test RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$SUBFIX"
SUB="$(ls "$STATE/history" | grep '\.md$' | sort | tail -1)"
check "hook(SubagentStop): history json に agent.type / id" "$(python3 -c 'import json,sys; a=json.load(open(sys.argv[1])).get("agent") or {}; print(a.get("type"), a.get("id"))' "$STATE/history/${SUB%.md}.json")" "claude-code-harness:worker a1"
check "hook(SubagentStop): latest.html は更新しない (本体の返事のまま)" "$([ "$(cat "$STATE/latest.html")" = "$BEFORE" ] && echo same || echo changed)" same
check "hook(SubagentStop): latest.json も本体の返事のまま" "$(field "$STATE/latest.json" name)" "$WITHOUT"
N0="$(ls "$STATE/history" | wc -l | tr -d ' ')"
sed 's/"agent_type": *"[^"]*"/"agent_type": ""/' "$SUBFIX" | ORCA_TERMINAL_HANDLE=term_test RMV_STATE_DIR="$STATE" python3 "$HOOK"
check "hook(SubagentStop): agent_type 空 (Claude Code 内部の裏作業) は history に書かない" "$(ls "$STATE/history" | wc -l | tr -d ' ')" "$N0"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["cwd"]="/Users/i/Dev/harness-rmx/.harness-worktrees/5ca9f4fc"; print(json.dumps(d))' "$SUBFIX" > "$TMP/sub-wt.json"
RMV_STATE_DIR="$TMP/sub-wt" python3 "$HOOK" < "$TMP/sub-wt.json"
check "hook(SubagentStop): 一時 worktree の cwd は親 repo に寄せる" "$(field "$TMP/sub-wt/history/$(ls "$TMP/sub-wt/history" | grep '\.json$')" cwd)" "/Users/i/Dev/harness-rmx"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["last_assistant_message"]="x"*5000; print(json.dumps(d))' "$SUBFIX" > "$TMP/sub-long.json"
RMV_STATE_DIR="$TMP/sub-long" python3 "$HOOK" < "$TMP/sub-long.json"
check "hook(SubagentStop): 4000 字超は先頭 4000 字 + (以下略)" "$(python3 -c 'import sys,glob; t=open(glob.glob(sys.argv[1]+"/history/*.md")[0]).read(); print(t.startswith("x"*4000) and not t.startswith("x"*4001), t.endswith("(以下略)"))' "$TMP/sub-long")" "True True"
# 履歴は 200 件残す (サイドバーから静かな repo が落ちないため、hooks/stop-to-fragment.py の KEEP)。古い 205 件を置いて 1 回書く
KS="$TMP/keep"
mkdir -p "$KS/history"
for i in $(seq 0 204); do n="$(printf '19990101T000000%03d-dummy' "$i")"; : > "$KS/history/$n.md"; echo '{}' > "$KS/history/$n.json"; done
RMV_STATE_DIR="$KS" python3 "$HOOK" < "$FIX"
check "hook: 履歴は 200 件まで残す" "$(ls "$KS/history" | grep -c '\.md$')" 200
check "hook: 残るのは新しい側 (最古の dummy は消える)" "$([ -e "$KS/history/19990101T000000000-dummy.md" ] && echo kept || echo gone)" gone
check "hook: 今回の entry は残る" "$([ -e "$KS/history/$(field "$KS/latest.json" name)" ] && echo kept || echo gone)" kept
# 対話 session だけ記録する (他の hook / script が起動した claude -p は CLAUDE_CODE_ENTRYPOINT=sdk-cli)
# rec <ラベル> <env 引数...> → 新しい state に 1 回書き、history の .md 件数を返す
rec() { local d="$TMP/ep-$1"; env "${@:2}" RMV_STATE_DIR="$d" python3 "$HOOK" < "$FIX"; ls "$d/history" 2>/dev/null | grep -c '\.md$'; }
check "hook: entrypoint=cli (対話) → 記録" "$(rec cli CLAUDE_CODE_ENTRYPOINT=cli)" 1
check "hook: entrypoint=sdk-cli (claude -p) → 何も書かない" "$(rec sdk CLAUDE_CODE_ENTRYPOINT=sdk-cli)" 0
check "hook: entrypoint=sdk-cli → latest.json も書かない" "$([ -e "$TMP/ep-sdk/latest.json" ] && echo written || echo none)" none
check "hook: entrypoint 欠落 (判定不能) → 記録 (fail open)" "$(rec unset -u CLAUDE_CODE_ENTRYPOINT)" 1
check "hook: entrypoint が未知の値 (IDE 等) → 記録" "$(rec other CLAUDE_CODE_ENTRYPOINT=claude-vscode)" 1
# 親が claude なら argv を env より優先する (harness-rmx.9)。/bin/sh を claude という名前で親に立てる
# (cp だと署名検査で kill され「捨てる」側が素通しで緑になる。symlink は動く。末尾の "; :" は sh が python に exec して親から外れるのを防ぐ)
mkdir -p "$TMP/bin" && ln -s /bin/sh "$TMP/bin/claude"
check "hook: 偽 claude が起動できる (起動できないと捨てる側の検査が空振りする)" "$("$TMP/bin/claude" -c 'echo up')" up
# under <ラベル> <entrypoint> <親 claude の argv...> → 親 claude の下で 1 回書き、history の .md 件数を返す
under() { local d="$TMP/pa-$1"; CLAUDE_CODE_ENTRYPOINT="$2" H="$HOOK" F="$FIX" RMV_STATE_DIR="$d" "$TMP/bin/claude" -c 'python3 "$H" < "$F"; :' "${@:3}"; ls "$d/history" 2>/dev/null | grep -c '\.md$'; }
check "hook: bg 対話 session (親 claude bg-spare) は sdk-cli を継承していても記録" "$(under bg sdk-cli bg-spare --bg-spare x.sock)" 1
check "hook: 親が claude -p なら entrypoint=claude-vscode でも捨てる" "$(under vscode-p claude-vscode x -p)" 0
check "hook: 親が --print --sdk-url (remote-control の子) なら捨てる" "$(under rc cli x --print --sdk-url ws://h)" 0
check "hook: 親が -p 無しの対話 claude なら記録" "$(under tui cli x --permission-mode auto)" 1

# --- perm-state hook: 許可待ちの間だけ state/perm/<key>.json ---
# pev <state dir> <event> <tool> <tool_input json> <env 引数...> → hook を 1 回実行 (PEV_AGENT=<id> で agent_id を足す)
pev() { local d="$1" ev="$2" tool="$3" ti="$4"; shift 4; printf '{"hook_event_name":"%s","session_id":"sess-1","cwd":"/x","tool_name":"%s","tool_input":%s%s}' "$ev" "$tool" "$ti" "${PEV_AGENT:+,\"agent_id\":\"$PEV_AGENT\"}" | env "$@" RMV_STATE_DIR="$d" python3 "$PERMHOOK"; }
PS1="$TMP/perm1"
pev "$PS1" PermissionRequest Bash '{"command":"rm -rf\n  /tmp/x"}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: PermissionRequest → perm/term_x.json に tool / detail (改行は空白に畳む)" "$(field "$PS1/perm/term_x.json" tool) $(field "$PS1/perm/term_x.json" detail)" "Bash rm -rf /tmp/x"
check "perm hook: terminal と id (8 桁 hex)" "$(field "$PS1/perm/term_x.json" terminal) $(field "$PS1/perm/term_x.json" id | grep -Ec '^[0-9a-f]{8}$')" "term_x 1"
pev "$PS1" PostToolUse Bash '{}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: PostToolUse → ファイルが消える" "$([ -e "$PS1/perm/term_x.json" ] && echo kept || echo gone)" gone
PSA="$TMP/perm-agent"; ex() { [ -e "$PSA/perm/term_x.json" ] && echo kept || echo gone; }
PEV_AGENT=a1 pev "$PSA" PermissionRequest Bash '{"command":"ls"}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
PEV_AGENT=a2 pev "$PSA" PostToolUse Bash '{}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: 並走する別サブエージェントの PostToolUse では消えない" "$(ex)" kept
pev "$PSA" Stop Bash '{}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: サブエージェントの待ち中に本体の Stop が来ても消えない" "$(ex)" kept
PEV_AGENT=a1 pev "$PSA" PostToolUse Bash '{}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: 待っていた本人の PostToolUse で消える" "$(ex)" gone
PEV_AGENT=a1 pev "$PSA" PermissionRequest Bash '{"command":"ls"}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
pev "$PSA" UserPromptSubmit Bash '{}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: UserPromptSubmit は誰の待ちでも消す" "$(ex)" gone
pev "$TMP/perm2" PermissionRequest Bash '{"command":"ls"}' ORCA_TERMINAL_HANDLE=term_x CLAUDE_CODE_ENTRYPOINT=sdk-cli
check "perm hook: entrypoint=sdk-cli の PermissionRequest → 書かない" "$([ -e "$TMP/perm2/perm/term_x.json" ] && echo written || echo none)" none
pev "$TMP/perm3" PermissionRequest Edit '{"file_path":"/x/a.ts"}' -u ORCA_TERMINAL_HANDLE CLAUDE_CODE_ENTRYPOINT=cli
check "perm hook: 端末 handle 無しは session_id が key、detail は file_path、terminal は null" "$(field "$TMP/perm3/perm/sess-1.json" detail) $(field "$TMP/perm3/perm/sess-1.json" terminal)" "/x/a.ts null"
# 親が claude -p の下 (偽 claude): entrypoint が cli でも書かない
printf '{"hook_event_name":"PermissionRequest","session_id":"s","tool_name":"Bash","tool_input":{"command":"ls"}}' > "$TMP/perm-in.json"
CLAUDE_CODE_ENTRYPOINT=cli ORCA_TERMINAL_HANDLE=term_x H="$PERMHOOK" F="$TMP/perm-in.json" RMV_STATE_DIR="$TMP/perm4" "$TMP/bin/claude" -c 'python3 "$H" < "$F"; :' x -p
check "perm hook: 親が claude -p なら書かない" "$([ -e "$TMP/perm4/perm/term_x.json" ] && echo written || echo none)" none
CLAUDE_CODE_ENTRYPOINT=sdk-cli ORCA_TERMINAL_HANDLE=term_x H="$PERMHOOK" F="$TMP/perm-in.json" RMV_STATE_DIR="$TMP/perm5" "$TMP/bin/claude" -c 'python3 "$H" < "$F"; :' x --permission-mode auto
check "perm hook: 親が -p 無しの対話 claude なら書く (判定は stop-to-fragment の is_interactive)" "$([ -e "$TMP/perm5/perm/term_x.json" ] && echo written || echo none)" written

# --- prompt-state hook: 送った依頼文 → state/prompt/<key>.json → 返事の meta.prompt ---
PROMPTHOOK="${RMV_PROMPT_HOOK:-$A/hooks/prompt-state.py}"
# upr <state dir> <prompt> <env 引数...> → UserPromptSubmit を 1 回実行 (prompt は python で JSON 化)
# session_id は fixture の返事と同じにする (別 session_id の依頼は「次のセッションの依頼」として前の返事に付かない)
upr() { local d="$1" p="$2"; shift 2; python3 -c 'import json,sys,os; print(json.dumps({"hook_event_name":"UserPromptSubmit","session_id":os.environ.get("UPR_SID","abcd1234-ef56-7890-aaaa-bbbbccccdddd"),"prompt":sys.argv[1],"cwd":os.getcwd()}))' "$p" | env "$@" RMV_STATE_DIR="$d" python3 "$PROMPTHOOK"; }
pfile() { [ -e "$1" ] && echo written || echo none; }
upr "$TMP/pr1" $'長い依頼\n二行目' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: 通常の prompt → prompt/term_p.json に本文 (改行は保つ)" "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["prompt"].replace("\n","|"))' "$TMP/pr1/prompt/term_p.json")" "長い依頼|二行目"
ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$TMP/pr1" python3 "$HOOK" < "$FIX"
PRN="$(field "$TMP/pr1/latest.json" name)"
check "prompt hook: 返事の meta.prompt に依頼文が載る" "$(field "$TMP/pr1/history/${PRN%.md}.json" prompt | tr '\n' '|')" "長い依頼|二行目|"
check "prompt hook: 返事に載せたら prompt ファイルは消える (次の自動 turn に古い依頼を付けない)" "$(pfile "$TMP/pr1/prompt/term_p.json")" none
ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$TMP/pr1" python3 "$HOOK" < "$FIX"
PRN2="$(field "$TMP/pr1/latest.json" name)"
check "prompt hook: 依頼の無い返事 (自動通知が起こした turn) は meta.prompt なし" "$(field "$TMP/pr1/history/${PRN2%.md}.json" prompt)" null
upr "$TMP/pr2" 'ok <task-notification><x/></task-notification>' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
upr "$TMP/pr3" '<system-reminder>x</system-reminder>' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
upr "$TMP/pr4" '[SYSTEM NOTIFICATION - x]' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: task-notification / system-reminder / SYSTEM NOTIFICATION の prompt は記録しない" "$(pfile "$TMP/pr2/prompt/term_p.json") $(pfile "$TMP/pr3/prompt/term_p.json") $(pfile "$TMP/pr4/prompt/term_p.json")" "none none none"
upr "$TMP/pr8" '<agent-message from="x">[Subagent hand-back] y</agent-message>' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: agent-message (subagent の hand-back) の prompt は記録しない" "$(pfile "$TMP/pr8/prompt/term_p.json")" none
upr "$TMP/pr5" 'x' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=sdk-cli
check "prompt hook: entrypoint=sdk-cli (claude -p) の prompt は記録しない" "$(pfile "$TMP/pr5/prompt/term_p.json")" none
upr "$TMP/pr6" 'x' -u ORCA_TERMINAL_HANDLE CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: 端末 handle 無しは session_id が key" "$(pfile "$TMP/pr6/prompt/abcd1234-ef56-7890-aaaa-bbbbccccdddd.json")" written
upr "$TMP/pr7" $'<pasted_content id="a1">\n貼った本文\n</pasted_content id="a1">' ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: 貼り付けの目印タグ (pasted_content) は外す" "$(field "$TMP/pr7/prompt/term_p.json" prompt)" "貼った本文"
upr "$TMP/pr9" "$(python3 -c 'print("a" * 100001)')" ORCA_TERMINAL_HANDLE=term_p CLAUDE_CODE_ENTRYPOINT=cli
check "prompt hook: 依頼文は 10 万字まで残す (4000 字で切れていた、2026-10-08)" "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["prompt"]))' "$TMP/pr9/prompt/term_p.json")" 100000

# --- session-wait hook (SessionStart): 起動直後の依頼なし session を state/prompt/<key>.json に「待機中」で置く ---
WAITHOOK="${RMV_WAIT_HOOK:-$A/hooks/session-wait.py}"
# swt <state dir> <source> <env 引数...> → SessionStart を 1 回実行 (stdout は何も出さないことも確かめる)
swt() { local d="$1" s="$2"; shift 2; printf '{"hook_event_name":"SessionStart","session_id":"sess-1","source":"%s","cwd":"%s"}' "$s" "$PWD" | env "$@" RMV_STATE_DIR="$d" python3 "$WAITHOOK"; }
swt "$TMP/sw1" startup ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli > "$TMP/sw1.out"
check "session-wait hook: startup → prompt/term_w.json に待機中 (prompt 空・cwd・terminal 付き)" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["waiting"], repr(d["prompt"]), d["cwd"] == sys.argv[2], d["terminal"])' "$TMP/sw1/prompt/term_w.json" "$PWD")" "True '' True term_w"
check "session-wait hook: stdout は空" "$(wc -c < "$TMP/sw1.out" | tr -d ' ')" 0
swt "$TMP/sw2" resume ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
swt "$TMP/sw2" clear ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
swt "$TMP/sw2" compact ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
check "session-wait hook: resume / clear / compact では置かない" "$(pfile "$TMP/sw2/prompt/term_w.json")" none
swt "$TMP/sw3" startup ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=sdk-cli
check "session-wait hook: 非対話 (entrypoint=sdk-cli) は置かない" "$(pfile "$TMP/sw3/prompt/term_w.json")" none
swt "$TMP/sw4" startup -u ORCA_TERMINAL_HANDLE CLAUDE_CODE_ENTRYPOINT=cli
check "session-wait hook: Orca 外 (端末 handle なし) は置かない" "$(ls "$TMP/sw4/prompt" 2>/dev/null | wc -l | tr -d ' ')" 0
swt "$TMP/sw5" startup HERDR_ENV=1 HERDR_PANE_ID=w5:p1 ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
check "session-wait hook: herdr 配下の key は prompt-state と同じ <handle>__<pane>" "$(ls "$TMP/sw5/prompt")" "term_w__w5-p1.json"
upr "$TMP/sw1" '最初の依頼' ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
check "session-wait hook: 依頼を送ると同じファイルが依頼で上書きされ、待機中が消える" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("waiting"), d["prompt"])' "$TMP/sw1/prompt/term_w.json")" "None 最初の依頼"
swt "$TMP/sw6" startup ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$TMP/sw6" python3 "$HOOK" < "$FIX"
SWN="$(field "$TMP/sw6/latest.json" name)"
check "session-wait hook: 依頼無しで返事が来ると待機中のファイルは消え、meta.prompt は載らない" "$(pfile "$TMP/sw6/prompt/term_w.json") $(field "$TMP/sw6/history/${SWN%.md}.json" prompt)" "none null"
mkdir -p "$TMP/sw7/prompt"
echo '{"prompt":"","waiting":true,"ts":"2020-01-01T00:00:00+09:00","cwd":"/x","terminal":"term_old"}' > "$TMP/sw7/prompt/term_old.json"
touch -t 202001010000 "$TMP/sw7/prompt/term_old.json"
echo '{"prompt":"取り残しの依頼","ts":"2020-01-01T00:00:00+09:00","cwd":"/x","terminal":"term_oldp"}' > "$TMP/sw7/prompt/term_oldp.json"
touch -t 202001010000 "$TMP/sw7/prompt/term_oldp.json"
swt "$TMP/sw7" startup ORCA_TERMINAL_HANDLE=term_w CLAUDE_CODE_ENTRYPOINT=cli
check "session-wait hook: 古い待機中は起動時に掃除する (溜めない)。依頼ファイルには触れない" "$(pfile "$TMP/sw7/prompt/term_old.json") $(pfile "$TMP/sw7/prompt/term_oldp.json") $(pfile "$TMP/sw7/prompt/term_w.json")" "none written written"

# --- bg session (daemon の fork): env の ORCA_TERMINAL_HANDLE は daemon を起こした端末。job を映している対話プロセスの env から取り直す ---
# sessions/<pid>.json の fixture (2.1.288 の形) と ps stub (-Eww -o command= -p <pid> → $TMP/bgps-<pid>、無ければ exit 1 = 終了済み)
BGPS="$TMP/bg-ps-stub"
printf '#!/usr/bin/env bash\ncat "%s/bgps-$5" 2>/dev/null || exit 1\n' "$TMP" > "$BGPS"
chmod +x "$BGPS"
printf 'claude --resume TERM=xterm ORCA_TERMINAL_HANDLE=term_pane HOME=/x\n' > "$TMP/bgps-4242"
SID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["session_id"])' "$FIX")"
BG='{"pid":9001,"sessionId":"'"$SID"'","kind":"bg","jobId":"abcd1234"}'
PANE='{"pid":4242,"sessionId":"bb948076","kind":"interactive","parkedJobId":"abcd1234"}'
# sess <ラベル> <json...> → sessions dir に 1 本ずつ置いてそのパスを返す
sess() { local d="$TMP/sess-$1" i=0; shift; mkdir -p "$d"; for j in "$@"; do i=$((i + 1)); printf '%s' "$j" > "$d/$i.json"; done; echo "$d"; }
# bgrun <ラベル> <sessions dir> → 依頼 → 許可待ち → 返事 を 1 巡させ、prompt / perm の key と latest / history の terminal、返事に載った依頼文を返す
bgrun() {
  local d="$TMP/bg-$1" e=(ORCA_TERMINAL_HANDLE=term_daemon RMV_SESSIONS_DIR="$2" RMV_PS_BIN="$BGPS" RMV_STATE_DIR="$TMP/bg-$1") pk n
  printf '{"hook_event_name":"UserPromptSubmit","session_id":"%s","prompt":"bg の依頼"}' "$SID" | env "${e[@]}" python3 "$PROMPTHOOK"
  printf '{"hook_event_name":"PermissionRequest","session_id":"%s","tool_name":"Bash","tool_input":{"command":"ls"}}' "$SID" | env "${e[@]}" python3 "$PERMHOOK"
  pk="$(ls "$d/prompt" 2>/dev/null)"
  env "${e[@]}" python3 "$HOOK" < "$FIX"
  n="$(field "$d/latest.json" name)"
  echo "prompt=$pk perm=$(ls "$d/perm" 2>/dev/null) latest=$(field "$d/latest.json" terminal) hist=$(field "$d/history/${n%.md}.json" terminal) asked=$(field "$d/history/${n%.md}.json" prompt)"
}
DAEMON="prompt=term_daemon.json perm=term_daemon.json latest=term_daemon hist=term_daemon asked=bg の依頼"
check "bg: 映している対話プロセスの端末で記録 (prompt / perm の key、latest / history の terminal)" "$(bgrun pair "$(sess pair "$BG" "$PANE" '{}')")" "prompt=term_pane.json perm=term_pane.json latest=term_pane hist=term_pane asked=bg の依頼"
check "bg: 対話 session だけなら env の端末のまま (修正前と同じ)" "$(bgrun tui "$(sess tui '{"pid":4242,"sessionId":"'"$SID"'","kind":"interactive"}')")" "$DAEMON"
check "bg: parkedJobId の相手がいなければ env の端末" "$(bgrun nopeer "$(sess nopeer "$BG")")" "$DAEMON"
check "bg: 相手の pid が終了済み (ps が exit 1) なら env の端末" "$(bgrun dead "$(sess dead "$BG" '{"pid":4243,"kind":"interactive","parkedJobId":"abcd1234"}')")" "$DAEMON"
printf 'zsh -l TERM=xterm ORCA_TERMINAL_HANDLE=term_shell HOME=/x\n' > "$TMP/bgps-4244"
check "bg: 相手の pid が claude でない (pid の再利用) なら env の端末" "$(bgrun reused "$(sess reused "$BG" '{"pid":4244,"kind":"interactive","parkedJobId":"abcd1234"}')")" "$DAEMON"
check "bg: sessions dir が無ければ env の端末" "$(bgrun nodir "$TMP/sess-none")" "$DAEMON"
check "bg: bg 側の JSON が壊れていれば env の端末" "$(bgrun broken "$(sess broken "${BG%\}}" "$PANE")")" "$DAEMON"

# --- server ---
# stub: argv を 1 行 1 個で書き出す + 呼び出しごとに "<サブコマンド 2 語> <handle>" を $TMP/calls へ追記。$TMP/fail があれば stderr に書いて exit 1
#   $TMP/failout があれば stderr 空・stdout に error JSON で exit 1 (本物の terminal_not_writable の形)
#   terminal list は calls に書かず $TMP/lists に 1 行足し、$TMP/list.json を返す (無ければ exit 1 = list 失敗)
cat > "$STUB" <<EOF
#!/usr/bin/env bash
if [ "\$1" = worktree ]; then cat "$TMP/wt.json" 2>/dev/null || exit 1; exit 0; fi
if [ "\$1 \$2" = "terminal split" ]; then printf '%s\n' "\$@" > "$TMP/newargv"; echo '{"ok":true,"result":{"terminal":{"handle":"term_split"}}}'; exit 0; fi
if [ "\$1 \$2" = "terminal create" ]; then printf '%s\n' "\$@" > "$TMP/newargv"; echo '{"ok":true,"result":{"terminal":{"handle":"term_new"}}}'; exit 0; fi
if [ "\$1 \$2" = "orchestration worker-list" ]; then echo '{"ok":true,"result":{"workers":[]}}'; exit 0; fi
if [ "\$2" = list ]; then echo list >> "$TMP/lists"; cat "$TMP/list.json" 2>/dev/null || exit 1; exit 0; fi
# read: 下書き欄の [Image #N] = これまでに届いた Ctrl+V の数 ($TMP/noimg があれば増やさない = 貼れなかった)
if [ "\$2" = read ]; then n=\$(cat "$TMP/ctrlv" 2>/dev/null | wc -l | tr -d ' '); d=""; for ((i = 1; i <= n; i++)); do d="\$d[Image #\$i] "; done; printf '{"ok":true,"result":{"terminal":{"draft":"%s"}}}' "\$d"; exit 0; fi
[ "\$2" = send ] && [ "\$6" = \$'\x16' ] && [ ! -e "$TMP/noimg" ] && echo v >> "$TMP/ctrlv"
echo "\$1 \$2 \$4" >> "$TMP/calls"
[ "\$2" = send ] && printf '%s\n' "\$@" >> "$TMP/argv"
if [ -e "$TMP/fail" ]; then echo "stub boom" >&2; exit 1; fi
if [ -e "$TMP/failout" ]; then echo '{"ok":false,"error":{"code":"terminal_not_writable"}}'; exit 1; fi
echo '{"ok":true}'
EOF
chmod +x "$STUB"
# list.json: term <handle> <worktreePath> <lastOutputAt> [connected] [writable] を list に並べて書く
CWD="$(python3 -c 'import json,sys; print(next(json.loads(l)["cwd"] for l in open(sys.argv[1]) if "\"cwd\"" in l))' "$FIX")"
term() { printf '{"handle":"%s","worktreePath":"%s","lastOutputAt":%s,"connected":%s,"writable":%s}' "$1" "$2" "$3" "${4:-true}" "${5:-true}"; }
list() { local IFS=,; printf '{"ok":true,"result":{"terminals":[%s]}}' "$*" > "$TMP/list.json"; }
list "$(term term_test "$CWD" 1)"
# ps stub: -axo → $TMP/ps-list (無ければ exit 1 = ps 失敗)、-Eww -o command= -p <pid> → $TMP/ps-env-<pid> (無ければ exit 1 = 終了済み)
PSSTUB="$TMP/ps-stub"
cat > "$PSSTUB" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -axo ]; then cat "$TMP/ps-list" 2>/dev/null || exit 1; exit 0; fi
cat "$TMP/ps-env-\$5" 2>/dev/null || exit 1
EOF
chmod +x "$PSSTUB"

OSASTUB="$TMP/osa-stub"
# clipboard info は $TMP/clipinfo を返す (osa には記録しない)。pbpaste / pbcopy は $TMP/clip を読み書きし、pbcopy が呼ばれたら $TMP/pbcopied を作る
printf '#!/usr/bin/env bash\n[ "$2" = "clipboard info" ] && { cat "%s/clipinfo" 2>/dev/null; exit 0; }\nprintf "%%s\\n" "$2" >> "%s/osa"\n' "$TMP" "$TMP" > "$OSASTUB"
chmod +x "$OSASTUB"
printf '#!/usr/bin/env bash\ncat "%s/clip"\n' "$TMP" > "$TMP/pbpaste-stub"
printf '#!/usr/bin/env bash\ncat > "%s/clip"; : > "%s/pbcopied"\n' "$TMP" "$TMP" > "$TMP/pbcopy-stub"
chmod +x "$TMP/pbpaste-stub" "$TMP/pbcopy-stub"
# herdr stub: 1 回の呼び出しを "<サブコマンド> <pane> <残り>" の 1 行で $TMP/hcalls に追記。$TMP/hgone があれば pane_not_found で exit 1、$TMP/hshell があれば Claude の居ない pane (agent 無し。中身に pane id が書いてあればその pane だけ)、
#   $TMP/hfail があれば send 系だけ exit 1。pane read は ctrl+v の数だけ [Image #N] を画面に出す ($TMP/hnoimg があれば出さない)
HERDRSTUB="$TMP/herdr-stub"
cat > "$HERDRSTUB" <<EOF
#!/usr/bin/env bash
# agent list は一覧用の読み取り: $TMP/hagents の中身を返す (無ければ失敗 = herdr の list が取れない)。hcalls には記録しない
# 名前付き session (HERDR_SOCKET_PATH が .../sessions/solo/herdr.sock) の list は $TMP/hagents.solo (session ごとに別の一覧)
sfx=; case "\${HERDR_SOCKET_PATH:-}" in */sessions/solo/*) sfx=.solo;; esac
if [ "\$1 \$2" = "agent list" ]; then cat "$TMP/hagents\$sfx" 2>/dev/null || exit 1; exit 0; fi
# pane list も同じ読み取り: $TMP/hpanes の中身 (cwd 付きの pane 一覧、/new の分割元選びに使う)
if [ "\$1 \$2" = "pane list" ]; then cat "$TMP/hpanes" 2>/dev/null || exit 1; exit 0; fi
# pane process-info --pane <id>: id が $TMP/hidle に書かれていれば前面は shell 自身だけ (空き pane)、無ければ vim が前面 (既定 = 使えない pane)。hcalls には記録しない
if [ "\$1 \$2" = "pane process-info" ]; then
  if grep -qx "\$4" "$TMP/hidle" 2>/dev/null; then echo '{"result":{"process_info":{"shell_pid":10,"foreground_processes":[{"pid":10,"name":"zsh"}]}}}'; else echo '{"result":{"process_info":{"shell_pid":10,"foreground_processes":[{"pid":77,"name":"vim"}]}}}'; fi; exit 0
fi
# status server: $TMP/hrunning があれば動作中 (無ければ停止中)。pane split は新 pane w9:p9 を返す (どちらも hcalls に記録する)
if [ "\$1" = status ]; then echo "status" >> "$TMP/hcalls"; [ -e "$TMP/hrunning" ] && echo '{"status":"running","running":true}' || echo '{"status":"stopped","running":false}'; exit 0; fi
echo "\$2 \$3 \${*:4}" >> "$TMP/hcalls"
# どの session (socket) に向けた呼びかを 1 行ずつ hsocks に記録する (hcalls と同じ行順。socket 無しは default)
echo "\${HERDR_SOCKET_PATH:-default}" >> "$TMP/hsocks"
if [ "\$2" = split ]; then echo '{"result":{"pane":{"pane_id":"w9:p9"},"type":"pane_info"}}'; exit 0; fi
if [ "\$1 \$2" = "workspace create" ]; then echo '{"result":{"workspace":{"workspace_id":"w8"},"root_pane":{"pane_id":"w8:p1"}}}'; exit 0; fi
[ -e "$TMP/hgone" ] && { echo '{"error":{"code":"pane_not_found","message":"pane not found"}}'; exit 1; }
if [ "\$2" = get ]; then if [ -e "$TMP/hshell" ] && { [ ! -s "$TMP/hshell" ] || grep -qx "\$3" "$TMP/hshell"; }; then echo '{"result":{"pane":{"pane_id":"x"}}}'; else echo '{"result":{"pane":{"pane_id":"x","agent":"claude"}}}'; fi; exit 0; fi
if [ "\$2" = read ]; then n=\$(grep -c '^send-keys .*ctrl+v' "$TMP/hcalls"); [ -e "$TMP/hnoimg" ] && n=0; for ((i = 1; i <= n; i++)); do echo "> [Image #\$i]"; done; exit 0; fi
[ -e "$TMP/hfail" ] && { echo "herdr boom" >&2; exit 1; }
echo '{"result":{"type":"ok"}}'
EOF
chmod +x "$HERDRSTUB"
GEMINI_API_KEY= RMV_TTS_KEYCHAIN_SERVICE="rmv-test-nonexistent-$$" RMV_PROJECTS_DIR="$TMP/projects" RMV_CC_SETTINGS="$TMP/cc-settings.json" RMV_GHOSTEX_STATUS_DIR="$TMP/ghostex" RMV_MONO_FONT="$TMP/mono.ttf" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN="$STUB" RMV_HERDR_BIN="$HERDRSTUB" RMV_OSASCRIPT_BIN="$OSASTUB" RMV_PBPASTE_BIN="$TMP/pbpaste-stub" RMV_PBCOPY_BIN="$TMP/pbcopy-stub" RMV_PS_BIN="$PSSTUB" RMV_OPEN_BIN="$TMP/open-stub" RMV_LIVE_TTL_MS=0 RMV_WT_TTL_MS=0 RMV_ORIGINS="https://mac.tailtest.ts.net" bun run "$SERVER" > "$TMP/server.log" 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null' EXIT
for _ in $(seq 50); do curl -s -o /dev/null "$BASE/history" && break; sleep 0.1; done

# post <origin|-> <json> → "status body" を $TMP/body に本文、stdout に status
post() {
  local o=()
  [ "$1" != "-" ] && o=(-H "Origin: $1")
  curl -s -o "$TMP/body" -w '%{http_code}' -X POST "${o[@]}" -H 'content-type: application/json' --data "$2" "$BASE/send"
}
GOOD="$BASE"
calls() { cat "$TMP/calls" 2>/dev/null | tr '\n' ','; }
body() { printf '{"name":"%s","text":"%s"}' "$1" "$2"; }

check "/history: terminal あり entry は true" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['terminal'] for e in json.load(sys.stdin) if e['name']=='$WITH'][0])")" True
check "/history: terminal なし entry は false" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['terminal'] for e in json.load(sys.stdin) if e['name']=='$WITHOUT'][0])")" False
agent() { curl -s "$BASE/history" | python3 -c "import json,sys; a=[e.get('agent', 'missing') for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0]; print(a if a in (None, 'missing') else a['type'])" "$1"; }
check "/history: subagent entry は agent.type、本体は null" "$(agent "$SUB") $(agent "$WITH")" "claude-code-harness:worker None"
sess() { curl -s "$BASE/history" | python3 -c "import json,sys; print([e.get('session') for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0])" "$1"; }
check "/history: session = terminal handle (terminal あり)" "$(sess "$WITH")" term_test
check "/history: session = session_id (terminal なし)" "$(sess "$WITHOUT")" abcd1234-ef56-7890-aaaa-bbbbccccdddd
# live = terminal handle が今の orca terminal list にある (サイドバーで終了した repo を隠す)。RMV_LIVE_TTL_MS=0 でキャッシュを切っている
# lives → "<WITH の live> <WITHOUT の live> <x-rmv-live>"
lives() { curl -s -D "$TMP/hhead" -o "$TMP/hist" "$BASE/history"; python3 -c "import json,sys; d={e['name']:e.get('live') for e in json.load(open(sys.argv[1]))}; print(d['$WITH'], d['$WITHOUT'], end=' ')" "$TMP/hist"; grep -i '^x-rmv-live:' "$TMP/hhead" | cut -d: -f2 | tr -d ' \r'; echo; }
check "/history: list に handle あり → live true、terminal なし → false、header ok" "$(lives)" "True False ok"
list "$(term term_other "$CWD" 1)"
check "/history: handle が list に無い (端末を閉じた) → live false" "$(lives)" "False False ok"
rm -f "$TMP/list.json"
check "/history: list 失敗 → 全 entry live true (fail open)、header unknown" "$(lives)" "True True unknown"
list "$(term term_test "$CWD" 1)"
# title / lastOutputAt: handle が一致する terminal の値が entry に乗る (待ち状態表示用)。list 失敗時は null
tl() { curl -s "$BASE/history" | python3 -c "import json,sys; e=[e for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0]; print(e.get('title'), e.get('lastOutputAt'))" "$1"; }
list '{"handle":"term_test","worktreePath":"'"$CWD"'","lastOutputAt":1234,"connected":true,"writable":true,"title":"✳ waiting"}'
check "/history: title / lastOutputAt が terminal から乗る" "$(tl "$WITH")" "✳ waiting 1234"
check "/history: terminal なし entry は title / lastOutputAt null" "$(tl "$WITHOUT")" "None None"
# 端末が生きていれば repo は Orca の worktreePath 基準 (セッション内で cd しても動かない)。cwd が食い違う返事も同じ repo・同じく live
# 端末が死んでいれば従来どおり cwd 基準
NEWER=29991231T000000000-newrepo
: > "$STATE/history/$NEWER.md"; echo '{"cwd":"/tmp/other-repo","terminal":"term_test"}' > "$STATE/history/$NEWER.json"
nl() { curl -s "$BASE/history" | python3 -c "import json,sys; d={e['name']:e['live'] for e in json.load(sys.stdin)}; print(d['$WITH'], d['$NEWER.md'])"; }
check "/history: 同じ端末で cwd が食い違う返事 → どちらも live (repo は端末の worktreePath 基準)" "$(nl)" "True True"
rp() { curl -s "$BASE/history${2:-}" | python3 -c "import json,sys; d={e['name']:e['repo'] for e in json.load(sys.stdin)}; print(d.get(sys.argv[1], ''))" "$1"; }
WTBASE="$(basename "$CWD")"
check "/history: 端末が生きていれば repo = worktreePath の basename (cwd は other-repo でも)" "$(rp "$NEWER.md")" "$WTBASE"
check "/history: ?repo= 絞り込みも worktreePath 基準" "$(rp "$NEWER.md" "?repo=$WTBASE")" "$WTBASE"
check "/history: ?repo=other-repo では出ない (cwd 基準の repo ではない)" "$(rp "$NEWER.md" "?repo=other-repo")" ""
check "/history: cwd フィールドは元のまま" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['cwd'] for e in json.load(sys.stdin) if e['name']=='$NEWER.md'][0])")" "/tmp/other-repo"
list "$(term term_gone /elsewhere/x 1)"
check "/history: 端末が list に無ければ repo = cwd の basename" "$(rp "$NEWER.md")" "other-repo"
list "$(term term_test "$CWD" 1)"
rm -f "$STATE/history/$NEWER".*
check "/history: 新しい別 repo が消えれば元の repo は live に戻る" "$(lives)" "True False ok"
rm -f "$TMP/list.json"
check "/history: list 失敗 → title / lastOutputAt null" "$(tl "$WITH")" "None None"
list "$(term term_test "$CWD" 1)"
# live は (a) 走っている対話 Claude の ORCA_TERMINAL_HANDLE にもある時だけ (Claude を終了した端末は終了扱い)。ps stub で (a) を作る
printf '  101 claude --resume\n  102 claude daemon\n  103 claude -p hi\n  104 /bin/zsh\n' > "$TMP/ps-list"
printf 'claude --resume TERM=xterm ORCA_TERMINAL_HANDLE=term_test HOME=/x\n' > "$TMP/ps-env-101"
check "/history: handle が (a) Claude 端末 と (b) orca list の両方にある → live true" "$(lives)" "True False ok"
printf 'claude --resume ORCA_TERMINAL_HANDLE=term_other\n' > "$TMP/ps-env-101"
printf 'claude daemon ORCA_TERMINAL_HANDLE=term_test\n' > "$TMP/ps-env-102"
printf 'claude -p hi ORCA_TERMINAL_HANDLE=term_test\n' > "$TMP/ps-env-103"
check "/history: (b) にあるが (a) に無い (Claude 終了済み、daemon / -p は数えない) → live false" "$(lives)" "False False ok"
# (b) の list が取れない (Orca 停止中) 時は (a) の ps だけで判定する (Orca を閉じても Orca 端末の古い会話を稼働中にしない)
rm -f "$TMP/list.json"
check "/history: list 失敗でも (a) に無い → live false (Orca 停止中の古い会話)" "$(lives)" "False False unknown"
printf 'claude --resume ORCA_TERMINAL_HANDLE=term_test\n' > "$TMP/ps-env-101"
check "/history: list 失敗でも (a) にある → live true" "$(lives)" "True False unknown"
list "$(term term_test "$CWD" 1)"
printf 'claude --resume ORCA_TERMINAL_HANDLE=term_other\n' > "$TMP/ps-env-101"
rm -f "$TMP/ps-list"
check "/history: ps 失敗 → (b) だけで判定 (fail open)、header ok" "$(lives)" "True False ok"

# --- /sessions: 外部ツール向けのセッション一覧 (読み取り専用)。/history と同じ items から、稼働中の本体の返事を session ごとに最新 1 件 ---
# WITH に pane 名と依頼文を手で載せる (herdr の stub を通すと pane 名が sub 判定に絡むので、label は手置きで確かめる)。終わったら戻す
cp "$STATE/history/${WITH%.md}.json" "$TMP/with-meta.bak"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["herdr_label"]="ラベルS"; d["prompt"]="秘密の依頼S"; json.dump(d,open(sys.argv[1],"w"),ensure_ascii=False)' "$STATE/history/${WITH%.md}.json"
sessions() { curl -s -D "$TMP/shead" -o "$TMP/sess.json" "$BASE/sessions"; }
sessions
check "/sessions: 200 で配列、各要素は 11 キーちょうど" "$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d)>0, {" ".join(sorted(e)) for e in d})' "$TMP/sess.json")" "True {'cwd deliverable head label live name session sid status title ts'}"
srow() { python3 -c 'import json,sys; r=[e for e in json.load(open(sys.argv[1])) if e["session"]==sys.argv[2]]; print(len(r), *(r[0].get(k) for k in sys.argv[3:])) if r else print(0)' "$TMP/sess.json" "$@"; }
check "/sessions: 端末 term_test は 1 行、最新の本体の返事 (subagent の返事は採らない)・label・sid・deliverable" "$(srow term_test name label sid live deliverable)" "1 $WITH ラベルS abcd1234-ef56-7890-aaaa-bbbbccccdddd True True"
check "/sessions: 稼働中でない entry (terminal なし) は出ない" "$(srow abcd1234-ef56-7890-aaaa-bbbbccccdddd)" 0
check "/sessions: 依頼文 (prompt) は本文のどこにも出ない、root / sub / perm / bg も無い (一覧は空でない)" "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$TMP/sess.json" 2>/dev/null) $(grep -c '秘密の依頼S\|"prompt"\|"root"\|"sub"\|"perm"\|"bg"' "$TMP/sess.json")" "1 0"
check "/sessions: 対照 /history には同じ依頼文が出ている" "$(curl -s "$BASE/history" | grep -c '秘密の依頼S')" 1
check "/sessions: x-rmv-live は /history と同じ (ok)、ACAO は付けない" "$(grep -i '^x-rmv-live:' "$TMP/shead" | cut -d: -f2 | tr -d ' \r') $(grep -ic '^access-control-allow-origin' "$TMP/shead")" "ok 0"
check "/history: 返事に pane 名 (label) が載る (viewer の札に出す)" "$(curl -s "$BASE/history" | python3 -c 'import json,sys; print(sorted({e.get("label") for e in json.load(sys.stdin) if e.get("session")=="term_test" and not e.get("agent")} - {None}))')" "['ラベルS']"
check "/sessions: 127.0.0.1 以外の Host (DNS rebinding) → 403" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: rebind:$PORT" "$BASE/sessions")" 403
check "/sessions: RMV_ORIGINS と違う ts.net の host → 403" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: other.tailtest.ts.net" "$BASE/sessions")" 403
# /ext/*: RMV_EXT_ORIGINS 未設定 (この server) なら、どの origin からも 403。RMV_ORIGINS / 自分の origin でも開かない (詳しくは test/ext-deliver.test.sh)
extd() { curl -s -o /dev/null -w '%{http_code}' -X POST "$@" -H 'content-type: application/json' --data '{"sid":"abcd1234-ef56-7890-aaaa-bbbbccccdddd","ticket":"20261023-120000-123456"}' "$BASE/ext/deliver"; }
: > "$TMP/calls"; : > "$TMP/hcalls"
check "/ext/deliver: RMV_EXT_ORIGINS 未設定 → 外の origin・自分の origin・RMV_ORIGINS・Origin 無しのどれも 403" "$(extd -H 'Origin: chrome-extension://abcdefghijklmnopabcdefghijklmnop') $(extd -H "Origin: $BASE") $(extd -H 'Origin: https://mac.tailtest.ts.net') $(extd)" "403 403 403 403"
check "/ext/deliver: 403 の時は端末に何も打たない" "$(cat "$TMP/calls" "$TMP/hcalls" | wc -l | tr -d ' ')" 0
rm -f "$TMP/list.json"
printf '  101 claude --resume\n' > "$TMP/ps-list"; printf 'claude --resume ORCA_TERMINAL_HANDLE=term_test\n' > "$TMP/ps-env-101"
sessions
check "/sessions: Orca の list が取れない時は x-rmv-live unknown (呼ぶ側は live を信じない)" "$(grep -i '^x-rmv-live:' "$TMP/shead" | cut -d: -f2 | tr -d ' \r')" unknown
rm -f "$TMP/ps-list"
list "$(term term_test "$CWD" 1)"
cp "$TMP/with-meta.bak" "$STATE/history/${WITH%.md}.json"

check "send: 正しい Origin → 200" "$(post "$GOOD" "$(body "$WITH" '【赤ペン】\n2「型」→ OK')")" 200
check "send: 本文 → Enter → switch の順 (--enter は 8 秒待つので使わない)" "$(calls)" "terminal send term_test,terminal send term_test,terminal switch term_test,"
check "send: 200 の本文は orca の JSON" "$(cat "$TMP/body")" '{"ok":true}'
ARGV="$(tr '\n' ' ' < "$TMP/argv")"
case "$ARGV" in
  "terminal send --terminal term_test --text 【赤ペン】 2「型」→ OK --json terminal send --terminal term_test --text $(printf '\r') --json ") ok "send: stub argv = 本文 (--enter 無し) の後に \\r" ;;
  *) ng "send: stub argv が想定外: $ARGV" ;;
esac
check "send: localhost Origin も 200" "$(post "http://localhost:$PORT" "$(body "$WITH" x)")" 200
# model / effort のプルダウン (v0.20.0 で戻した。打つのは /switch、確認の試験は test/ext-deliver.test.sh)。送信と同じ最下段 (#copt の後ろの #cbar)
rm -f "$TMP/argv"
check "page: プルダウンは送信と同じ最下段 (#copt の後ろに #cbar)" "$(curl -s "$BASE/" | grep -c '<div id="copt"></div><div id="cbar"><select class="cpick" data-cmd="model"')" 1
check "page: プルダウンは /send でなく /switch に送る" "$(page | grep -c 'fetch("/switch"')" 1
printf '{"models": ["sonnet[1m]", "opus[1m]"]}' > "$STATE/keys.json"
check "keys: models が /keys で返り、ページ側 (renderKeys) が候補の置き換えに読む" "$(curl -s "$BASE/keys" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)["models"]))') $(page | grep -c 'Array.isArray(m.models)')" "sonnet[1m],opus[1m] 1"
rm -f "$STATE/keys.json"
check "keys: keys.json 無し → {}" "$(curl -s "$BASE/keys")" "{}"
check "page: context 使用量は送信欄の見出しの右" "$(curl -s "$BASE/" | grep -c '<span id="cto"></span><span id="cctx"></span></div>')" 1
check "send: 別 Origin → 403" "$(post "https://evil.example" "$(body "$WITH" x)")" 403
check "send: 別ポートの 127.0.0.1 → 403" "$(post "http://127.0.0.1:1" "$(body "$WITH" x)")" 403
check "send: Origin なし → 403" "$(post - "$(body "$WITH" x)")" 403
check "send: name に / → 400" "$(post "$GOOD" "$(body "../x.md" x)")" 400
check "send: 空 text → 400" "$(post "$GOOD" "$(body "$WITH" '  ')")" 400
check "send: 4001 字 → 200 (上限は 10 万字。4000 字で切れていた、2026-10-08)" "$(post "$GOOD" "$(body "$WITH" "$(python3 -c 'print("a" * 4001)')")")" 200
check "send: 100001 字 → 400" "$(post "$GOOD" "$(body "$WITH" "$(python3 -c 'print("a" * 100001)')")")" 400
check "page: チャット欄に maxlength が無い (貼った長文を黙って切らない)" "$(curl -s "$BASE/" | grep -c 'id="ctext"[^>]*maxlength')" 0
check "send: 未知の name → 404" "$(post "$GOOD" "$(body "20000101T000000000-nosess.md" x)")" 404
: > "$TMP/calls"
check "send: terminal なし entry → 409" "$(post "$GOOD" "$(body "$WITHOUT" x)")" 409
check "send: 409 では orca を呼ばない (switch も無し)" "$(calls)" ""
touch "$TMP/fail"
check "send: orca 非 0 終了 → 502" "$(post "$GOOD" "$(body "$WITH" x)")" 502
check "send: 502 では switch を呼ばない (send 1 回だけ)" "$(calls)" "terminal send term_test,"
case "$(cat "$TMP/body")" in *"stub boom"*) ok "send: 502 に stderr を含む" ;; *) ng "send: 502 本文に stderr が無い: $(cat "$TMP/body")" ;; esac
rm -f "$TMP/fail"
# パネル入力欄は focus:false で送る (viewer に留まる) → switch を呼ばない。赤ペン (focus 省略) は従来通り switch する
: > "$TMP/calls"
check "send: focus:false → 200、send だけで switch しない" "$(post "$GOOD" "{\"name\":\"$WITH\",\"text\":\"x\",\"focus\":false}") $(calls)" "200 terminal send term_test,terminal send term_test,"
: > "$TMP/calls"
check "send: focus 省略 → switch まで呼ぶ" "$(post "$GOOD" "$(body "$WITH" x)") $(calls)" "200 terminal send term_test,terminal send term_test,terminal switch term_test,"
# スマホ (Host が tailnet、または中継の x-forwarded-*) から送った時は focus を省略しても switch しない。上の「focus 省略」は Host 127.0.0.1 の curl
TSO="https://mac.tailtest.ts.net"
postfrom() { curl -s -o /dev/null -w '%{http_code}' -X POST -H 'content-type: application/json' "$@" --data "$(body "$WITH" x)" "$BASE/send"; }
: > "$TMP/calls"
check "send: Host が tailnet (focus 省略) → send だけで switch しない" "$(postfrom -H "Origin: $TSO" -H 'Host: mac.tailtest.ts.net') $(calls)" "200 terminal send term_test,terminal send term_test,"
: > "$TMP/calls"
check "send: Host は 127.0.0.1 でも x-forwarded-for があれば switch しない" "$(postfrom -H "Origin: $GOOD" -H 'X-Forwarded-For: 100.64.0.2') $(calls)" "200 terminal send term_test,terminal send term_test,"
# クイックボタンは reset:true: 先に Ctrl+U + Backspace で端末の入力欄を空にしてから本文 → Enter。省略時は送らない
: > "$TMP/calls"; : > "$TMP/argv"
check "send: reset:true → 入力欄を空にする送信が本文の前に 1 回増える" "$(post "$GOOD" "{\"name\":\"$WITH\",\"text\":\"/exit\",\"focus\":false,\"reset\":true}") $(calls)" "200 terminal send term_test,terminal send term_test,terminal send term_test,"
check "send: reset の 1 回目は Ctrl+U + Backspace、2 回目が本文" "$(grep -c $'^\x15\x7f$' "$TMP/argv") $(grep -n -x -e $'\x15\x7f' -e /exit "$TMP/argv" | cut -d: -f2 | tr '\n' ' ')" "1 "$'\x15\x7f'" /exit "
: > "$TMP/argv"
post "$GOOD" "$(body "$WITH" x)" > /dev/null
check "send: reset 省略 (チャット欄・赤ペン) → 入力欄は消さない" "$(grep -c $'\x15' "$TMP/argv")" 0

# --- 送り先の解決 (記録した端末 pane が閉じられた時) ---
# sendc <name> → "<status> <calls>" (calls は毎回空から)
sendc() { : > "$TMP/calls"; local st; st="$(post "$GOOD" "$(body "$1" x)")"; echo "$st $(calls)"; }
lists() { cat "$TMP/lists" 2>/dev/null | wc -l | tr -d ' '; }
# 代わりの候補は対話 Claude の端末だけ (ps で環境変数に ORCA_TERMINAL_HANDLE を持つ claude)
printf '  201 claude\n  202 claude\n  203 claude\n' > "$TMP/ps-list"
printf 'claude ORCA_TERMINAL_HANDLE=term_live\n' > "$TMP/ps-env-201"
printf 'claude ORCA_TERMINAL_HANDLE=term_old\n' > "$TMP/ps-env-202"
printf 'claude ORCA_TERMINAL_HANDLE=term_new\n' > "$TMP/ps-env-203"
list "$(term term_live "$CWD" 5)" "$(term term_other /Users/i/Dev/elsewhere 99)"
check "resolve: 記録 handle が list に無い → 同じ cwd の term_live へ send と switch" "$(sendc "$WITH")" "200 terminal send term_live,terminal send term_live,terminal switch term_live,"
list "$(term term_old "$CWD" 5)" "$(term term_new "$CWD" 9)" "$(term term_dead "$CWD" 50 true false)"
check "resolve: 同じ cwd が複数 → 書ける中で lastOutputAt 最大" "$(sendc "$WITH")" "200 terminal send term_new,terminal send term_new,terminal switch term_new,"
list "$(term term_sh "$CWD" 99)" "$(term term_live "$CWD" 5)"
check "resolve: 同じ cwd でも Claude でない端末 (素のシェル) は候補から外す" "$(sendc "$WITH")" "200 terminal send term_live,terminal send term_live,terminal switch term_live,"
mv "$TMP/ps-list" "$TMP/ps-list.bak"
check "resolve: ps が取れない → 代わりを探さず 409" "$(sendc "$WITH")" "409 "
mv "$TMP/ps-list.bak" "$TMP/ps-list"
list "$(term term_test "$CWD" 1 false true)" "$(term term_other /Users/i/Dev/elsewhere 99)"
check "resolve: 記録 handle も同じ cwd も書けない → 409、orca send/switch を呼ばない" "$(sendc "$WITH")" "409 "
case "$(cat "$TMP/body")" in *"terminal closed"*"$CWD"*) ok "resolve: 409 本文に terminal closed と cwd" ;; *) ng "resolve: 409 本文が想定外: $(cat "$TMP/body")" ;; esac
rm -f "$TMP/list.json" "$TMP/lists"
check "resolve: list 失敗 → 記録 handle へそのまま送る (fail open、list は 1 回試す)" "$(sendc "$WITH") $(lists)" "200 terminal send term_test,terminal send term_test,terminal switch term_test, 1"
echo 'not json' > "$TMP/list.json"
check "resolve: list が JSON でない → 記録 handle へ送る (fail open)" "$(sendc "$WITH") $(lists)" "200 terminal send term_test,terminal send term_test,terminal switch term_test, 2"
list "$(term term_test "$CWD" 1)"
touch "$TMP/failout"
check "send: stderr 空の orca 失敗 → 502" "$(post "$GOOD" "$(body "$WITH" x)")" 502
case "$(cat "$TMP/body")" in *"orca exit 1: "*terminal_not_writable*) ok "send: stderr が空なら 502 本文に stdout (error code)" ;; *) ng "send: 502 本文に stdout が無い: $(cat "$TMP/body")" ;; esac

# --- GET /file (返事中の絶対パスを viewer で開く) ---
# 一時 dir は mktemp -d = /var/folders/… (許可 root)。旧 server には /file が無いので 200 側は 404 で赤くなる
F="$TMP/files"
mkdir -p "$F"
printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==' | base64 -d > "$F/x.png"
echo '<p>hi</p>' > "$F/x.html"
echo 'export {}' > "$F/x.ts"
# fget <p (生、URL エンコードは curl に任せる)> → status。ヘッダは $TMP/fhead
fget() { curl -s -o /dev/null -D "$TMP/fhead" -w '%{http_code}' -G --data-urlencode "p=$1" "$BASE/file"; }
# /file は返事に出たパスだけ返す。この節の間だけ、3 つのパスを出した返事を置く (後の試験の一覧に混ぜないよう節の終わりで消す)
FREPLY="$STATE/history/20261205T000000000000-f11ef11e.md"
printf '%s\n%s\n%s\n' "$F/x.png" "$F/x.html" "$F/x.svg" > "$FREPLY"
hdr() { grep -i "^$1:" "$TMP/fhead" | head -1 | cut -d: -f2- | tr -d '\r' | sed 's/^ //'; }
check "file: png → 200" "$(fget "$F/x.png")" 200
case "$(hdr content-type)" in image/png*) ok "file: png の content-type は image/png" ;; *) ng "file: png の content-type が想定外: $(hdr content-type)" ;; esac
check "file: html → 200" "$(fget "$F/x.html")" 200
case "$(hdr content-security-policy)" in *sandbox*) ok "file: html に CSP sandbox" ;; *) ng "file: html の CSP に sandbox が無い: $(hdr content-security-policy)" ;; esac
echo '<svg xmlns="http://www.w3.org/2000/svg"/>' > "$F/x.svg"
check "file: svg → 200" "$(fget "$F/x.svg")" 200
case "$(hdr content-security-policy)" in *sandbox*) ok "file: svg にも CSP sandbox (中の script から /send を叩かせない)" ;; *) ng "file: svg の CSP に sandbox が無い: $(hdr content-security-policy)" ;; esac
check "file: 許可外の拡張子 (.ts) → 403" "$(fget "$F/x.ts")" 403
echo '# hi' > "$F/x.md"
check "file: .md は配信しない (既定アプリで開く型) → 403" "$(fget "$F/x.md")" 403
check "file: root 外 (/etc/hosts) → 403" "$(fget /etc/hosts)" 403
check "file: .. で root 外へ出る → 403" "$(fget "$F/../../../../../../etc/hosts")" 403
check "file: 存在しない png → 404" "$(fget "$F/none.png")" 404
check "file: p 無し → 400" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/file")" 400
rm -f "$FREPLY"
check "font: /font/mono はファイルが無ければ 404" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/font/mono")" 404
printf 'ttf-bytes' > "$TMP/mono.ttf"
check "font: /font/mono はファイルがあれば 200 + font/ttf + 長い cache + 中身" "$(curl -s -D "$TMP/fh" -o "$TMP/fb" -w '%{http_code}' "$BASE/font/mono") $(grep -ic '^content-type: font/ttf' "$TMP/fh") $(grep -ic '^cache-control:.*max-age=2592000' "$TMP/fh") $(cat "$TMP/fb")" "200 1 1 ttf-bytes"
check "host: 127.0.0.1 以外の Host (DNS rebinding) → 403" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: rebind:$PORT" "$BASE/history")" 403

# --- /paste: パネル入力欄の画像貼り付け ---
printf '\x89PNG\r\n\x1a\nfake' > "$TMP/p.png"
pst() { local o=(); [ "$1" != "-" ] && o=(-H "Origin: $1"); curl -s -o "$TMP/body" -w '%{http_code}' -X POST "${o[@]}" -H "content-type: $2" --data-binary "@$3" "$BASE/paste"; }
check "paste: 正しい Origin + png → 200" "$(pst "$GOOD" image/png "$TMP/p.png")" 200
PP="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")"
case "$PP" in "$STATE"/paste/*.png) ok "paste: state/paste/ 配下の png パスを返す" ;; *) ng "paste: 返ったパスが想定外: $PP" ;; esac
check "paste: 保存した中身が貼った画像と同じ" "$(cmp -s "$PP" "$TMP/p.png" && echo same || echo diff)" same
check "paste: 別 Origin → 403" "$(pst "https://evil.example" image/png "$TMP/p.png")" 403
check "paste: Origin 無し → 403" "$(pst - image/png "$TMP/p.png")" 403
check "paste: RMV_ORIGINS の origin (中継越し) → 200" "$(pst "https://mac.tailtest.ts.net" image/png "$TMP/p.png")" 200
check "host: RMV_ORIGINS の host (中継が Host を残す) → 200" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: mac.tailtest.ts.net" "$BASE/history")" 200
check "host: RMV_ORIGINS と違う ts.net の host → 403" "$(curl -s -o /dev/null -w '%{http_code}' -H "Host: other.tailtest.ts.net" "$BASE/history")" 403
check "paste: 画像以外 (text/plain) → 415" "$(pst "$GOOD" text/plain "$TMP/p.png")" 415
: > "$TMP/empty.png"
check "paste: 空 → 413" "$(pst "$GOOD" image/png "$TMP/empty.png")" 413
check "paste: webp (クリップボードに載せられない型) → 415" "$(pst "$GOOD" image/webp "$TMP/p.png")" 415
check "paste: mp4 → 200 で .mp4 のパスを返す" "$(pst "$GOOD" video/mp4 "$TMP/p.png") $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"].rsplit(".",1)[-1])' "$TMP/body")" "200 mp4"
PV="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")"
check "paste: pdf → 200 で .pdf のパスを返す" "$(pst "$GOOD" application/pdf "$TMP/p.png") $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"].rsplit(".",1)[-1])' "$TMP/body")" "200 pdf"
PD="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")"
# 本物の png (灰色一色) を作る。長い辺 2000px 超は 2000px に縮み、それ以下は手を付けない (sips -Z は小さい画像を拡大するので)
mkpng() { python3 -c 'import sys,zlib,struct
w,h=int(sys.argv[1]),int(sys.argv[2]); c=lambda t,d: struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d))
sys.stdout.buffer.write(b"\x89PNG\r\n\x1a\n"+c(b"IHDR",struct.pack(">IIBBBBB",w,h,8,0,0,0,0))+c(b"IDAT",zlib.compress((b"\0"+b"\x80"*w)*h))+c(b"IEND",b""))' "$1" "$2" > "$3"; }
edge() { sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/{printf "%s ", $2}'; }
mkpng 3000 20 "$TMP/big.png"; pst "$GOOD" image/png "$TMP/big.png" > /dev/null
if command -v sips > /dev/null; then check "paste: 長い辺 3000px → 2000px に縮める" "$(edge "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")")" "2000 13 "
else echo "skip paste: 長い辺 3000px → 2000px に縮める (sips が無い)"; fi
mkpng 300 20 "$TMP/small.png"; pst "$GOOD" image/png "$TMP/small.png" > /dev/null
check "paste: 長い辺 2000px 以下は中身を変えない" "$(cmp -s "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")" "$TMP/small.png" && echo same || echo diff)" same

# --- /open: 返事中のパスを既定アプリ (open) で開く / ⌥ で Finder に表示 (open -R) ---
# 実物の open を呼ぶとテストでアプリが立ち上がるので、引数を 1 行ずつ追記する stub に向ける (RMV_OPEN_BIN、server 起動行で指定)
OPENLOG="$TMP/open.log"
OPENSTUB="$TMP/open-stub"
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\n' "$OPENLOG" > "$OPENSTUB"
chmod +x "$OPENSTUB"
: > "$OPENLOG"
echo '{}' > "$F/a.code-workspace"
echo 'echo hi' > "$F/run.sh"
echo '# hi' > "$F/n.md"
opn() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "Origin: $1" -H 'content-type: application/json' --data "$2" "$BASE/open"; }
opno() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H 'content-type: application/json' --data "$1" "$BASE/open"; }
lines() { wc -l < "$OPENLOG" | tr -d ' '; }
check "open: .code-workspace → 200" "$(opn "$GOOD" "{\"p\":\"$F/a.code-workspace\"}")" 200
check "open: -R 無しで path だけ渡す" "$(tail -n1 "$OPENLOG")" "$F/a.code-workspace"
check "open: .md → 200" "$(opn "$GOOD" "{\"p\":\"$F/n.md\"}")" 200
check "open: .md は既定アプリ (path だけ)" "$(tail -n1 "$OPENLOG")" "$F/n.md"
check "open: reveal:true → 200" "$(opn "$GOOD" "{\"p\":\"$F/a.code-workspace\",\"reveal\":true}")" 200
check "open: reveal は -R 付き" "$(tail -n1 "$OPENLOG")" "-R $F/a.code-workspace"
check "open: .sh (テキスト) を reveal 無し → 200 (エディタで開くだけで実行しない)" "$(opn "$GOOD" "{\"p\":\"$F/run.sh\"}")" 200
check "open: テキストは open -a <エディタ> path" "$(tail -n1 "$OPENLOG")" "-a Visual Studio Code $F/run.sh"
echo 'const a = <div/>;' > "$F/c.tsx"
check "open: .tsx (一覧に無いテキスト) → 200" "$(opn "$GOOD" "{\"p\":\"$F/c.tsx\"}")" 200
check "open: .tsx は素の open path (-a 無し、Mac の既定アプリ)" "$(tail -n1 "$OPENLOG")" "$F/c.tsx"
printf '#!/bin/sh\necho hi\n' > "$F/noext"
check "open: 拡張子なしで #! 始まり → 200" "$(opn "$GOOD" "{\"p\":\"$F/noext\"}")" 200
check "open: #! 始まりはエディタ" "$(tail -n1 "$OPENLOG")" "-a Visual Studio Code $F/noext"
echo 'plain' > "$F/x.txt"; chmod +x "$F/x.txt"
check "open: 実行ビット付きのテキスト .txt → 200" "$(opn "$GOOD" "{\"p\":\"$F/x.txt\"}")" 200
check "open: 実行ビット付きはエディタ" "$(tail -n1 "$OPENLOG")" "-a Visual Studio Code $F/x.txt"
printf 'abc\0def' > "$F/bin.sh"
L1="$(lines)"
check "open: NUL 入りの .sh (実行されうるバイナリ) → 403" "$(opn "$GOOD" "{\"p\":\"$F/bin.sh\"}")" 403
check "open: 上の 403 では open を呼ばない" "$(lines)" "$L1"
printf 'PK\0\0binary' > "$F/x.xlsx"
check "open: .xlsx → 200" "$(opn "$GOOD" "{\"p\":\"$F/x.xlsx\"}")" 200
check "open: .xlsx は既定アプリ (path だけ)" "$(tail -n1 "$OPENLOG")" "$F/x.xlsx"
printf 'abc\0def' > "$F/b.bin"
L0="$(lines)"
check "open: NUL を含むバイナリ (.bin) → 403" "$(opn "$GOOD" "{\"p\":\"$F/b.bin\"}")" 403
mkdir -p "$F/d.app"
check "open: ディレクトリ → 403" "$(opn "$GOOD" "{\"p\":\"$F/d.app\"}")" 403
check "open: 403 では open を呼ばない" "$(lines)" "$L0"
check "open: バイナリでも reveal:true → 200" "$(opn "$GOOD" "{\"p\":\"$F/b.bin\",\"reveal\":true}")" 200
check "open: reveal は -R 付き" "$(tail -n1 "$OPENLOG")" "-R $F/b.bin"
L0="$(lines)"
check "open: 別 Origin → 403" "$(opn "https://evil.example" "{\"p\":\"$F/a.code-workspace\"}")" 403
check "open: Origin 無し → 403" "$(opno "{\"p\":\"$F/a.code-workspace\"}")" 403
check "open: .. を含む → 403" "$(opn "$GOOD" "{\"p\":\"$F/../files/a.code-workspace\"}")" 403
check "open: root 外 (/etc/hosts) → 403" "$(opn "$GOOD" '{"p":"/etc/hosts","reveal":true}')" 403
check "open: root 外のテキスト (/etc/hosts) reveal 無し → 403" "$(opn "$GOOD" '{"p":"/etc/hosts"}')" 403
check "open: 存在しないパス → 404" "$(opn "$GOOD" "{\"p\":\"$F/none.xlsx\"}")" 404
check "open: 拒否・失敗した要求では open を呼ばない" "$(lines)" "$L0"
check "open: GET は作らない (→ 404)" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/open?p=$F/a.code-workspace")" 404
printf '#!/usr/bin/env bash\necho boom >&2; exit 1\n' > "$OPENSTUB"
check "open: open が異常終了 → 500" "$(opn "$GOOD" "{\"p\":\"$F/a.code-workspace\"}")" 500
check "open: 500 に stderr を返す" "$(cat "$TMP/body")" boom
check "page: index.html に拡張子一覧 OPEN_EXT が残っていない (判定は server だけ)" "$(cat "$A/index.html" "$A"/ui/* | grep -c 'OPEN_EXT')" 0
check "page: open 型リンクの描画 (data-open) がある" "$(cat "$A/index.html" "$A"/ui/* | grep -c 'data-open=')" 1

# --- /worktrees と /new: orca worktree list (無ければ herdr の cwd) に載る cwd だけ新規セッションを起動。起動先は herdr のみ ---
WTA="$TMP/wt-a"; WTB="$TMP/wt-b"
printf '{"ok":true,"result":{"worktrees":[{"path":"%s"},{"path":"%s"}]}}' "$WTA" "$WTB" > "$TMP/wt.json"
check "worktrees: orca の path 一覧を返す" "$(curl -s "$BASE/worktrees" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)))')" "$WTA,$WTB"
rm -f "$TMP/newargv"
nw() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST ${1:+-H "Origin: $1"} -H 'content-type: application/json' --data "$2" "$BASE/new"; }
check "new: 一覧に載る cwd でも herdr が止まっていれば 500 (Orca には落ちない)" "$(nw "$GOOD" "{\"cwd\":\"$WTA\"}")" 500
check "new: 500 の本文に理由" "$(cat "$TMP/body")" "herdr server が動いていない"
check "new: 500 では orca terminal create を呼ばない" "$([ -e "$TMP/newargv" ] && echo called || echo none)" none
rm -f "$TMP/newargv"
rm -f "$TMP/newargv"
check "new: 一覧に無い cwd → 403" "$(nw "$GOOD" '{"cwd":"/Users/i/elsewhere"}')" 403
check "new: Origin 無し → 403" "$(nw "" "{\"cwd\":\"$WTA\"}")" 403
check "new: 別 Origin → 403" "$(nw "bad-origin" "{\"cwd\":\"$WTA\"}")" 403
check "new: 403 では terminal create を呼ばない" "$([ -e "$TMP/newargv" ] && echo called || echo none)" none
check "new: cwd 無し → 400" "$(nw "$GOOD" '{}')" 400
check "page: ＋ 新規ボタン (#newbtn) と一覧 (#newpop) がある" "$(curl -s "$BASE/" | grep -c 'id="newbtn"\|id="newpop"')" 2
list "$(term term_test "$CWD" 1)"

# --- /send + images: クリップボード経由で端末に貼ってから本文 ---
simg() { printf '{"name":"%s","text":"%s","images":%s,"focus":false}' "$WITH" "$1" "$2"; }
rm -f "$TMP/calls" "$TMP/argv" "$TMP/osa" "$TMP/ctrlv" "$TMP/fail" "$TMP/failout"
check "send+images: 画像 1 枚 + 本文 → 200" "$(post "$GOOD" "$(simg 'これ見て' "[\"$PP\"]")")" 200
case "$(cat "$TMP/osa" 2>/dev/null)" in *"POSIX file \"$PP\""*"«class PNGf»"*) ok "send+images: osascript が貼った png をクリップボードへ" ;; *) ng "send+images: osascript の引数が想定外: $(cat "$TMP/osa" 2>/dev/null)" ;; esac
check "send+images: Ctrl+V → 本文 → Enter の順" "$(sed -n '6p;13p;20p' "$TMP/argv" | tr '\026\r' 'VR' | tr '\n' ',')" "V,これ見て,R,"
# 貼る前のクリップボードの文字は貼り終えたら戻る。文字以外が入っていた時は戻さない (pbcopy を呼ばない)
rm -f "$TMP/ctrlv" "$TMP/pbcopied"; printf 'before\n日本語' > "$TMP/clip"; echo '{{«class utf8», 12}, {string, 12}}' > "$TMP/clipinfo"
post "$GOOD" "$(simg '' "[\"$PP\"]")" > /dev/null
check "send+images: 文字のクリップボードは送った後に元へ戻る" "$(cat "$TMP/clip")" "$(printf 'before\n日本語')"
rm -f "$TMP/ctrlv" "$TMP/pbcopied"; printf 'PNGBYTES' > "$TMP/clip"; echo '{{«class PNGf», 99}}' > "$TMP/clipinfo"
post "$GOOD" "$(simg '' "[\"$PP\"]")" > /dev/null
check "send+images: 画像のクリップボードは戻さない (pbcopy を呼ばない)" "$([ -e "$TMP/pbcopied" ] && echo called || echo untouched)" untouched
rm -f "$TMP/clipinfo" "$TMP/ctrlv"
rm -f "$TMP/ctrlv"
check "send+images: 本文なしで画像だけ → 200" "$(post "$GOOD" "$(simg '' "[\"$PP\"]")")" 200
check "send+images: paste/ の外のパス → 400" "$(post "$GOOD" "$(simg x '["/etc/hosts"]')")" 400
check "send+images: paste/ 内でも /paste が付けた名前でない → 400" "$(post "$GOOD" "$(simg x "[\"$STATE/paste/../latest.json\"]")")" 400
check "send+images: 画像も本文も無し → 400" "$(post "$GOOD" "$(simg '' '[]')")" 400
rm -f "$TMP/osa" "$TMP/argv"
check "send+images: 動画 → 200" "$(post "$GOOD" "$(simg '動画見て' "[\"$PV\"]")")" 200
check "send+images: 動画はクリップボードに載せず、パスを本文の次の行に足す" "$([ -e "$TMP/osa" ] && echo osa || echo no-osa) $(grep -c "^動画見て$" "$TMP/argv") $(grep -c "^$PV$" "$TMP/argv")" "no-osa 1 1"
rm -f "$TMP/osa" "$TMP/argv"
check "send+images: PDF もクリップボードに載せず、パスを本文の次の行に足す" "$(post "$GOOD" "$(simg 'PDF見て' "[\"$PD\"]")") $([ -e "$TMP/osa" ] && echo osa || echo no-osa) $(grep -c "^$PD$" "$TMP/argv")" "200 no-osa 1"
touch "$TMP/noimg"
check "send+images: 端末に画像が入らない → 502 (本文は送らない)" "$(post "$GOOD" "$(simg 'これ見て' "[\"$PP\"]")")" 502
rm -f "$TMP/noimg"

# --- /media: その返事のセッションで使った画像・動画・PDF ---
SID="$(field "$STATE/history/${WITH%.md}.json" session_id)"
mkdir -p "$TMP/projects/-x-repo" "$TMP/m"
printf 'png' > "$TMP/m/a.png"; printf 'pdf' > "$TMP/m/b.pdf"; printf 'jpg' > "$TMP/m/c.jpg"
# 出た順: a.png → b.pdf → 無いファイル → 許可外 (/etc) → c.jpg → a.png (2 度目)。JSON の \n 直前でも切れること。行ごとの "timestamp" が t になる
ts() { printf '"timestamp":"2026-01-01T00:00:%02d+09:00",' "$1"; }
printf '%s\n' "{$(ts 1)\"text\":\"[Image: source: $TMP/m/a.png]\"}" "{$(ts 2)\"file_path\":\"$TMP/m/b.pdf\"}" "{$(ts 3)\"t\":\"$TMP/m/none.png\"}" "{$(ts 4)\"t\":\"/etc/x.png\"}" "{$(ts 5)\"t\":\"see $TMP/m/c.jpg\\\\nnext\"}" "{$(ts 6)\"t\":\"$TMP/m/a.png\"}" > "$TMP/projects/-x-repo/$SID.jsonl"
mget() { curl -s "$BASE/media?name=$1" | python3 -c 'import json,sys; print(",".join(o["p"].rsplit("/",1)[-1] for o in json.load(sys.stdin)))'; }
check "media: 新しく出た順・重複なし・実在のみ・許可外なし (チャット欄から貼った画像も含む)" "$(mget "$WITH")" "$(basename "$PP"),a.png,c.jpg,b.pdf"
check "media: 各要素の t は数値で、新しい順に厳密減少 (貼った画像は basename の時刻、transcript は行の timestamp)" "$(curl -s "$BASE/media?name=$WITH" | python3 -c 'import json,sys; t=[o["t"] for o in json.load(sys.stdin)]; print(all(isinstance(x,(int,float)) for x in t) and t[0]>t[1]>t[2]>t[3]>0)')" True
for ext in mp4 mov webm; do printf '%s' "$ext" > "$TMP/m/clip.$ext"; done
printf '%s\n' "{$(ts 7)\"t\":\"$TMP/m/clip.mp4\"}" "{$(ts 8)\"t\":\"$TMP/m/clip.mov\"}" "{$(ts 9)\"t\":\"$TMP/m/clip.webm\"}" "{$(ts 10)\"t\":\"$TMP/m/removed.webm\"}" >> "$TMP/projects/-x-repo/$SID.jsonl"
check "media: 実在する動画を新しい順に返す" "$(mget "$WITH")" "$(basename "$PP"),clip.webm,clip.mov,clip.mp4,a.png,c.jpg,b.pdf"
check "media: 一覧に出た動画は /file から動画の形式で取得できる" "$(curl -sG -w ' %{http_code} %{content_type}' --data-urlencode "p=$TMP/m/clip.webm" "$BASE/file")" "webm 200 video/webm"
check "media: 消えた動画の再生ページは 404" "$(curl -sG -o /dev/null -w '%{http_code}' --data-urlencode "p=$TMP/m/removed.webm" "$BASE/file?player=1")" 404
check "media: 不正な name → 400" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/media?name=../x.md")" 400
printf 'x' > "$STATE/history/20000101T000000000-nosuch00.md"; printf '{"session_id":"nosuch00"}' > "$STATE/history/20000101T000000000-nosuch00.json"
check "media: transcript の無い session → 空" "$(mget 20000101T000000000-nosuch00.md)" ""

# --- /now: そのセッションの今の model / effort (settings は $TMP/cc-settings.json で差し替え。最初は無い) ---
nowq() { curl -s "$BASE/now?name=$1" | python3 -c 'import json,sys; o=json.load(sys.stdin); print(o["model"],o["effort"])'; }
asst() { printf '{"type":"assistant","effort":"%s","message":{"model":"%s"}}\n' "$1" "$2"; }
cmd() { printf '{"type":"user","message":{"role":"user","content":"<command-name>/%s</command-name>\\n  <command-message>%s</command-message>\\n  <command-args>%s</command-args>"}}\n' "$1" "$1" "$2"; }
{ asst medium claude-sonnet-5-5; cmd model 'opus[1m]'; asst high claude-opus-5-5; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now: 最後の /model の引数と最後の assistant の effort" "$(nowq "$WITH")" "opus[1m] high"
{ asst medium claude-opus-5-5; cmd effort max; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now: /effort が assistant 行より後ろならそちら。/model 無し・settings 無しは message.model を別名に寄せる" "$(nowq "$WITH")" "opus max"
printf '{"model":"sonnet[1m]"}' > "$TMP/cc-settings.json"
check "now: /model 無しでも返事の実 model が settings より優先 (settings は新規セッションの既定でしかない)" "$(nowq "$WITH")" "opus max"
{ asst medium claude-fable-5-1; } > "$TMP/projects/-x-repo/$SID.jsonl"; printf '{"model":"opus"}' > "$TMP/cc-settings.json"
check "now: --model fable 起動 + settings opus → fable (2026-10-06 実害)" "$(nowq "$WITH")" "fable medium"
printf '{"model":"fable[1m]"}' > "$TMP/cc-settings.json"
check "now: 別名が同じなら settings の [1m] 付きを採る" "$(nowq "$WITH")" "fable[1m] medium"
printf '{"model":"sonnet[1m]"}' > "$TMP/cc-settings.json"
{ cmd model 'haiku'; head -c 600000 /dev/zero | tr '\0' x; printf '\n'; asst low claude-opus-5-5; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now: 末尾 512KB より前の /model は見ない (返事の実 model に落ちる)・effort は読める" "$(nowq "$WITH")" "opus low"
{ cmd model 'haiku'; head -c 600000 /dev/zero | tr '\0' x; printf '\n'; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now: 末尾 512KB に /model も返事も無ければ settings" "$(nowq "$WITH")" "sonnet[1m] None"
# project 側 settings (<cwd>/.claude/settings.local.json → settings.json) が global より先 (2026-10-28 起動直後に Usher が fable なのに opus と出た)
PROJ="$TMP/proj"; mkdir -p "$PROJ/.claude"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["cwd"]=sys.argv[3]; d["name"]="20000101T000000000-projcwd0.md"; print(json.dumps(d))' "$STATE/history/${WITH%.md}.json" x "$PROJ" > "$STATE/history/20000101T000000000-projcwd0.json"
printf '{"model":"fable"}' > "$PROJ/.claude/settings.json"
check "now: 返事が無く project settings が fable、global が sonnet[1m] → fable" "$(nowq 20000101T000000000-projcwd0.md)" "fable None"
printf '{"model":"haiku"}' > "$PROJ/.claude/settings.local.json"
check "now: settings.local.json が project settings より先" "$(nowq 20000101T000000000-projcwd0.md)" "haiku None"
printf '{}' > "$PROJ/.claude/settings.local.json"; printf '{}' > "$PROJ/.claude/settings.json"
check "now: project 側に model が無ければ global" "$(nowq 20000101T000000000-projcwd0.md)" "sonnet[1m] None"
rm -f "$TMP/cc-settings.json"
check "now: transcript も settings も無い → null null" "$(nowq 20000101T000000000-nosuch00.md)" "None None"
# ctx: 最後の本体 assistant 行の usage の入力の合計 (output と sidechain は入れない)。limit は auto-compact の窓 (settings、無ければ 40 万) と記録の窓の小さい方、pct は state/ctx の used_percentage か used / limit
usg() { printf '{"type":"assistant","isSidechain":%s,"message":{"model":"claude-opus-5-5","usage":{"input_tokens":%s,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":%s}}}\n' "$1" "$2" "$3" "$4" "$5"; }
ctxq() { curl -s "$BASE/now?name=$1" | python3 -c 'import json,sys; c=json.load(sys.stdin)["ctx"]; print(c and (c["used"],c["limit"],round(c["pct"])))'; }
{ usg false 1 1 1 1; usg false 2 2632 264890 321; usg true 9 9 9 9; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now ctx: 最後の本体 assistant の入力の合計 (output・sidechain 行は入れない)・記録も settings の窓も無い会話は 40 万で割る (2026-12-08 Bot が 200k 扱いで 114% と出た)" "$(ctxq "$WITH")" "(267524, 400000, 67)"
{ cmd model 'opus[1m]'; usg false 2 2632 264890 321; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now ctx: model が [1m] でも 40 万で割る (Claude Code の ctx % と同じ基準)" "$(ctxq "$WITH")" "(267524, 400000, 67)"
{ cmd model 'opus'; usg false 2 2632 264890 321; } > "$TMP/projects/-x-repo/$SID.jsonl"
mkdir -p "$STATE/ctx"; printf '{"size":200000}' > "$STATE/ctx/$SID.json"
check "now ctx: state/ctx の size が 40 万より小さければそれで割る" "$(ctxq "$WITH")" "(267524, 200000, 134)"
printf '{"autoCompactWindow":300000}' > "$TMP/cc-settings.json"; rm -f "$STATE/ctx/$SID.json"
check "now ctx: settings の autoCompactWindow があればその窓で割る (Orca の Bot は 300000)" "$(ctxq "$WITH")" "(267524, 300000, 89)"
# /autocompact は modelSettings.<model>.autoCompactWindow に保存する。隣の claude-opus-5 (前方一致なら当たる) は引かない
MS='"modelSettings":{"claude-opus-5":{"autoCompactWindow":200000},"claude-opus-5-5":{"autoCompactWindow":1000000}}'
usg false 0 0 500000 0 > "$TMP/projects/-x-repo/$SID.jsonl"
printf '{%s}' "$MS" > "$TMP/cc-settings.json"
check "now ctx: modelSettings に会話の model の窓 (1M) があればその窓で割る (/autocompact 1M の人が 125% と出た)" "$(ctxq "$WITH")" "(500000, 1000000, 50)"
printf '{"autoCompactWindow":300000,%s}' "$MS" > "$TMP/cc-settings.json"
check "now ctx: 同じファイルに top-level の autoCompactWindow もあれば model ごとの値が先" "$(ctxq "$WITH")" "(500000, 1000000, 50)"
{ cmd model 'opus'; usg false 2 2632 264890 321; } > "$TMP/projects/-x-repo/$SID.jsonl"
rm -f "$TMP/cc-settings.json"
printf '{"size":1000000,"used_percentage":57}' > "$STATE/ctx/$SID.json"
check "now ctx: state/ctx の used_percentage があればその % (statusline の ctx N% と同じ値)" "$(ctxq "$WITH")" "(267524, 400000, 57)"
rm -f "$STATE/ctx/$SID.json"
mkdir -p "$TMP/ghostex"; printf '{"payload":{"context_window":{"context_window_size":200000,"used_percentage":99}}}' > "$TMP/ghostex/$SID.json"
check "now ctx: state/ctx が無くても Ghostex の statusline 記録の context_window_size を使う (% は 1M 基準の古い値なので使わない)" "$(ctxq "$WITH")" "(267524, 200000, 134)"
rm -f "$TMP/ghostex/$SID.json"
# advisor を呼んだ手: iterations が [message, advisor_message, message] で top-level は合計 (2026-12-08 実物の形)
printf '%s\n' '{"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":4,"cache_creation_input_tokens":5503,"cache_read_input_tokens":555367,"output_tokens":1227,"iterations":[{"type":"message","input_tokens":2,"cache_creation_input_tokens":3869,"cache_read_input_tokens":275749,"output_tokens":74},{"type":"advisor_message","input_tokens":281419,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":10644},{"type":"message","input_tokens":2,"cache_creation_input_tokens":1634,"cache_read_input_tokens":279618,"output_tokens":1153}]}}}' > "$TMP/projects/-x-repo/$SID.jsonl"
check "now ctx: usage.iterations がある行は type message の最後の 1 つ (advisor を呼ぶと top-level が 2 回分の合計になる)" "$(ctxq "$WITH")" "(281254, 400000, 70)"
# 圧縮の後: 境界の行の postTokens を使う。後ろに写る圧縮前の返事 (top-level 0・iterations に圧縮前の量、時刻は境界より古い) は使わない (2026-12-08 実物の並び。/compact の後も 189k・47% のまま出た)
ts() { printf '{"type":"assistant","timestamp":"%s","message":{"model":"claude-fable-5-2","usage":{"input_tokens":0,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":0,"iterations":[{"type":"message","input_tokens":2,"cache_creation_input_tokens":%s,"cache_read_input_tokens":%s,"output_tokens":9}]}}}\n' "$1" "$2" "$3"; }
cb() { printf '{"type":"system","subtype":"compact_boundary","timestamp":"%s","compactMetadata":{"trigger":"manual","preTokens":189851,"postTokens":%s}}\n' "$1" "$2"; }
{ ts 2026-12-08T05:35:20.345Z 2869 186042; cb 2026-12-08T05:37:07.243Z 30684; ts 2026-12-08T05:35:20.345Z 2869 186042; } > "$TMP/projects/-x-repo/$SID.jsonl"
printf '{"size":1000000,"used_percentage":47}' > "$STATE/ctx/$SID.json"
check "now ctx: 圧縮の後・次の返事の前は postTokens (後ろに写った圧縮前の返事と、記録に残った圧縮前の % は使わない)" "$(ctxq "$WITH")" "(30684, 400000, 8)"
ts 2026-12-08T05:40:00.000Z 1000 40000 >> "$TMP/projects/-x-repo/$SID.jsonl"
check "now ctx: 圧縮の後に新しい返事が来たらその usage と記録の % に戻る" "$(ctxq "$WITH")" "(41002, 400000, 47)"
rm -f "$STATE/ctx/$SID.json"
{ cmd model 'opus'; } > "$TMP/projects/-x-repo/$SID.jsonl"
check "now ctx: usage 行が無ければ null" "$(ctxq "$WITH")" "None"
check "now: 不正な name → 400" "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/now?name=../x.md")" 400

# --- /speak: Gemini の読み上げ (本物の Gemini は呼ばない。server はキー無し = GEMINI_API_KEY 空 + 存在しないキーチェーン service で起動) ---
spk() { local o=(); [ "$1" != "-" ] && o=(-H "Origin: $1"); curl -s -o "$TMP/body" -w '%{http_code}' -X POST "${o[@]}" -H 'content-type: application/json' --data '{"text":"こんにちは"}' "$BASE/speak"; }
check "speak: 別 Origin → 403" "$(spk "https://evil.example")" 403
check "speak: Origin なし → 403" "$(spk -)" 403
check "speak: キーが env にもキーチェーンにも無い → 503" "$(spk "$GOOD")" 503

# VOICEVOX ENGINE を模した最小サーバー。query の引数、synthesis の body、WAV の通過を確認する。
VVPORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
python3 - "$VVPORT" "$TMP/voicevox.jsonl" <<'PY' &
import json, socketserver, struct, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
log = sys.argv[2]
class Handler(BaseHTTPRequestHandler):
  def do_POST(self):
    body = self.rfile.read(int(self.headers.get("content-length", 0)))
    with open(log, "a") as f: f.write(json.dumps({"path": self.path, "body": body.decode()}) + "\n")
    if self.path.startswith("/audio_query?"):
      self.send_response(200); self.send_header("content-type", "application/json"); self.end_headers(); self.wfile.write(b'{"accent_phrases":[]}')
    elif self.path == "/synthesis?speaker=3" and body == b'{"accent_phrases":[]}':
      wav = b"RIFF" + struct.pack("<I", 36) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 24000, 48000, 2, 16) + b"data" + struct.pack("<I", 0)
      self.send_response(200); self.send_header("content-type", "audio/wav"); self.end_headers(); self.wfile.write(wav)
    else: self.send_error(400)
  def log_message(self, *_): pass
# server_bind の名前の逆引き (getfqdn) を飛ばす: macOS の runner では 30 秒以上かかり、待ち受ける前に /speak が来て 502 になっていた
class Server(HTTPServer):
  def server_bind(self):
    socketserver.TCPServer.server_bind(self)
    self.server_name, self.server_port = self.server_address[:2]
Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
PY
VV=$!
for _ in $(seq 50); do python3 -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 0.2)' "$VVPORT" 2>/dev/null && break; sleep 0.1; done
VP="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
RMV_TTS_PROVIDER=voicevox RMV_VOICEVOX_URL="http://127.0.0.1:$VVPORT" RMV_PROJECTS_DIR="$TMP/projects" RMV_CC_SETTINGS="$TMP/cc-settings.json" RMV_MONO_FONT="$TMP/mono.ttf" RMV_STATE_DIR="$STATE" RMV_PORT="$VP" RMV_ORCA_BIN="$STUB" RMV_HERDR_BIN="$HERDRSTUB" RMV_OSASCRIPT_BIN="$OSASTUB" RMV_PBPASTE_BIN="$TMP/pbpaste-stub" RMV_PBCOPY_BIN="$TMP/pbcopy-stub" RMV_PS_BIN="$PSSTUB" RMV_OPEN_BIN="$TMP/open-stub" RMV_LIVE_TTL_MS=0 RMV_WT_TTL_MS=0 bun run "$SERVER" > "$TMP/voicevox-server.log" 2>&1 &
VSRV=$!
for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$VP/history" && break; sleep 0.1; done
VBASE="http://127.0.0.1:$VP"
spkv() { curl -s -D "$TMP/voicevox.headers" -o "$TMP/voicevox.wav" -w '%{http_code}' -X POST -H "Origin: $VBASE" -H 'content-type: application/json' --data "${1:-{\"text\":\"ずんだもんなのだ\"}}" "$VBASE/speak"; }
check "speak: VOICEVOX でも別 Origin → 403" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Origin: https://evil.example' -H 'content-type: application/json' --data '{"text":"こんにちは"}' "$VBASE/speak")" 403
check "speak: VOICEVOX でも空 text → 400" "$(spkv '{"text":""}')" 400
check "speak: VOICEVOX → 200" "$(spkv)" 200
check "speak: VOICEVOX → WAV" "$(head -c 4 "$TMP/voicevox.wav") $(grep -ic '^content-type: audio/wav' "$TMP/voicevox.headers")" "RIFF 1"
check "speak: VOICEVOX の query と synthesis の形" "$(python3 - "$TMP/voicevox.jsonl" <<'PY'
import json, sys
r = [json.loads(x) for x in open(sys.argv[1])]
print(len(r), r[0]["path"] == "/audio_query?text=%E3%81%9A%E3%82%93%E3%81%A0%E3%82%82%E3%82%93%E3%81%AA%E3%81%AE%E3%81%A0&speaker=3", r[1]["path"], r[1]["body"])
PY
)" "2 True /synthesis?speaker=3 {\"accent_phrases\":[]}"
kill "$VV" 2>/dev/null
wait "$VV" 2>/dev/null || true
check "speak: VOICEVOX 接続不能 → 502" "$(spkv)" 502
kill "$VSRV" 2>/dev/null

UP="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
RMV_TTS_PROVIDER=unknown RMV_PROJECTS_DIR="$TMP/projects" RMV_CC_SETTINGS="$TMP/cc-settings.json" RMV_MONO_FONT="$TMP/mono.ttf" RMV_STATE_DIR="$STATE" RMV_PORT="$UP" RMV_ORCA_BIN="$STUB" RMV_HERDR_BIN="$HERDRSTUB" RMV_OSASCRIPT_BIN="$OSASTUB" RMV_PBPASTE_BIN="$TMP/pbpaste-stub" RMV_PBCOPY_BIN="$TMP/pbcopy-stub" RMV_PS_BIN="$PSSTUB" RMV_OPEN_BIN="$TMP/open-stub" RMV_LIVE_TTL_MS=0 RMV_WT_TTL_MS=0 bun run "$SERVER" > "$TMP/unknown-tts-server.log" 2>&1 &
USRV=$!
for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$UP/history" && break; sleep 0.1; done
UBASE="http://127.0.0.1:$UP"
check "speak: 未知 provider は Gemini に送らず 500" "$(curl -s -o "$TMP/unknown-tts-body" -w '%{http_code}' -X POST -H "Origin: $UBASE" -H 'content-type: application/json' --data '{"text":"こんにちは"}' "$UBASE/speak") $(cat "$TMP/unknown-tts-body")" "500 unknown TTS provider: unknown"
kill "$USRV" 2>/dev/null

# --- 許可待ち: /history の perm と POST /approve ---
pev "$STATE" PermissionRequest Bash '{"command":"npm test"}' ORCA_TERMINAL_HANDLE=term_test CLAUDE_CODE_ENTRYPOINT=cli
PID="$(field "$STATE/perm/term_test.json" id)"
permof() { curl -s "$BASE/history" | python3 -c "import json,sys; p=[e['perm'] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0]; print(None if p is None else (p['id'], p['tool'], p['detail']))" "$1"; }
check "/history: 許可待ちの端末の entry に perm が付く" "$(permof "$WITH")" "('$PID', 'Bash', 'npm test')"
check "/history: 許可待ちの無い entry は perm null" "$(permof "$WITHOUT")" None
apost() { local o=(); [ "$1" != "-" ] && o=(-H "Origin: $1"); curl -s -o "$TMP/body" -w '%{http_code}' -X POST "${o[@]}" -H 'content-type: application/json' --data "$2" "$BASE/approve"; }
rm -f "$TMP/calls" "$TMP/argv"
check "approve: Origin なし → 403" "$(apost - "{\"session\":\"term_test\",\"id\":\"$PID\"}")" 403
check "approve: session に不正な文字 → 400" "$(apost "$GOOD" "{\"session\":\"../x\",\"id\":\"$PID\"}")" 400
check "approve: id 不一致 (端末で先に答えて別のダイアログが出た) → 409" "$(apost "$GOOD" '{"session":"term_test","id":"deadbeef"}')" 409
check "approve: 403 / 400 / 409 では orca を呼ばない" "$(calls)" ""
check "approve: 正しい id → 200" "$(apost "$GOOD" "{\"session\":\"term_test\",\"id\":\"$PID\"}")" 200
check "approve: orca send は 1 回だけ (switch も無し)" "$(calls)" "terminal send term_test,"
check "approve: 送るのは 1 だけで Enter は送らない" "$(tr '\n' ' ' < "$TMP/argv")" "terminal send --terminal term_test --text 1 --json "
check "approve: perm ファイルは消さない (PostToolUse の hook が消す)" "$([ -e "$STATE/perm/term_test.json" ] && echo kept || echo gone)" kept
touch "$TMP/fail"
check "approve: orca 失敗 → 502" "$(apost "$GOOD" "{\"session\":\"term_test\",\"id\":\"$PID\"}")" 502
rm -f "$TMP/fail"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["ts"]="2020-01-01T00:00:00+09:00"; json.dump(d,open(p,"w"))' "$STATE/perm/term_test.json"
check "/history: 30 分より古い perm は null" "$(permof "$WITH")" None
rm -f "$TMP/calls"
check "approve: 30 分より古い perm → 409" "$(apost "$GOOD" "{\"session\":\"term_test\",\"id\":\"$PID\"}")" 409
check "approve: TTL 切れでは orca を呼ばない" "$(calls)" ""
rm -f "$STATE/perm/term_test.json"

# --- herdr 配下: 記録した pane に herdr CLI で直接届く (orca の端末は herdr 全体で共有され、送ると focus 中の別 pane に入る) ---
HDIR="$TMP/herdr-state"
HERDR_ENV=1 HERDR_PANE_ID=w3:p2 ORCA_TERMINAL_HANDLE=term_hd RMV_STATE_DIR="$HDIR" python3 "$HOOK" < "$FIX"
HN="$(field "$HDIR/latest.json" name)"
check "herdr hook: HERDR_ENV=1 + HERDR_PANE_ID → meta に herdr_pane (terminal も残る)" "$(field "$HDIR/latest.json" herdr_pane) $(field "$HDIR/latest.json" terminal)" "w3:p2 term_hd"
HERDR_PANE_ID=w3:p2 ORCA_TERMINAL_HANDLE=term_hd RMV_STATE_DIR="$TMP/herdr-noenv" python3 "$HOOK" < "$FIX"
check "herdr hook: HERDR_ENV が無ければ herdr_pane は null (従来どおり)" "$(field "$TMP/herdr-noenv/latest.json" herdr_pane)" null
# herdr が /opt/homebrew/bin に無く PATH にだけある時 (Intel Mac の brew は /usr/local/bin) も pane 名が取れる
HPATH="$TMP/herdr-path"; mkdir -p "$HPATH"
printf '#!/bin/sh\necho %s\n' "'{\"result\":{\"pane\":{\"label\":\"PATHの画面\",\"tab_id\":\"w3:t1\"}}}'" > "$HPATH/herdr"; chmod +x "$HPATH/herdr"
env -u RMV_HERDR_BIN PATH="$HPATH:/usr/bin:/bin" HERDR_ENV=1 HERDR_PANE_ID=w3:p2 ORCA_TERMINAL_HANDLE=term_hd RMV_STATE_DIR="$TMP/herdr-path-state" "$(command -v python3)" "$HOOK" < "$FIX"
check "herdr hook: RMV_HERDR_BIN なしで PATH の herdr から pane 名を取る" "$(field "$TMP/herdr-path-state/latest.json" herdr_label)" "PATHの画面"
printf '{"hook_event_name":"PermissionRequest","session_id":"sess-1","tool_name":"Bash","tool_input":{"command":"ls"}}' | HERDR_ENV=1 HERDR_PANE_ID=w3:p2 ORCA_TERMINAL_HANDLE=term_hd CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$HDIR" python3 "$PERMHOOK"
check "herdr hook(perm): perm にも herdr_pane" "$(field "$HDIR/perm/term_hd__w3-p2.json" herdr_pane)" w3:p2
# bg session: pane も映している対話プロセスの env から取る (daemon の env の pane は別の Claude のもの)
HSESS="$TMP/sess-herdr"; mkdir -p "$HSESS"; printf '%s' "$BG" > "$HSESS/1.json"; printf '%s' "$PANE" > "$HSESS/2.json"  # (sess() はこの時点で別物に差し替わっている)
printf 'claude --resume HERDR_ENV=1 HERDR_PANE_ID=w9:p9 ORCA_TERMINAL_HANDLE=term_pane HOME=/x\n' > "$TMP/bgps-4242"
HERDR_ENV=1 HERDR_PANE_ID=w1:daemon ORCA_TERMINAL_HANDLE=term_daemon RMV_SESSIONS_DIR="$HSESS" RMV_PS_BIN="$BGPS" RMV_STATE_DIR="$TMP/bg-herdr" python3 "$HOOK" < "$FIX"
check "herdr hook(bg): 映している対話プロセスの pane (daemon の w1:daemon ではない)" "$(field "$TMP/bg-herdr/latest.json" herdr_pane)" w9:p9
printf 'claude --resume ORCA_TERMINAL_HANDLE=term_pane HOME=/x\n' > "$TMP/bgps-4242"
HERDR_ENV=1 HERDR_PANE_ID=w1:daemon ORCA_TERMINAL_HANDLE=term_daemon RMV_SESSIONS_DIR="$HSESS" RMV_PS_BIN="$BGPS" RMV_STATE_DIR="$TMP/bg-herdr2" python3 "$HOOK" < "$FIX"
check "herdr hook(bg): 対話プロセスが herdr 配下でなければ pane は null (daemon の pane を使わない)" "$(field "$TMP/bg-herdr2/latest.json" herdr_pane)" null

# 以降は server の history / perm に herdr_pane 付きを置いて試す
HNAME="29990101T000000000-herdr.md"
cp "$HDIR/history/$HN" "$STATE/history/$HNAME"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[3]; json.dump(d,open(sys.argv[2],"w"),ensure_ascii=False)' "$HDIR/history/${HN%.md}.json" "$STATE/history/${HNAME%.md}.json" "$HNAME"
rm -f "$TMP/calls" "$TMP/argv" "$TMP/hcalls"
check "herdr send: herdr_pane 付き entry → 200" "$(post "$GOOD" "$(body "$HNAME" '赤ペン本文')")" 200
check "herdr send: herdr に pane 宛てで 存在確認 → 本文 → 入力欄を読む → Enter" "$(tr '\n' ',' < "$TMP/hcalls")" "get w3:p2 ,send-text w3:p2 赤ペン本文,read w3:p2 --source visible --format ansi,send-keys w3:p2 enter,"
check "herdr send: orca は本文を受け取らない (Orca のタブを前に出す switch だけ)" "$(calls)$([ -e "$TMP/argv" ] && echo sent)" "terminal switch term_hd,"
rm -f "$TMP/calls" "$TMP/hcalls"
check "herdr send: focus=false → switch も呼ばない" "$(post "$GOOD" "{\"name\":\"$HNAME\",\"text\":\"x\",\"focus\":false}")$(calls)" "200"
rm -f "$TMP/hcalls"
post "$GOOD" "{\"name\":\"$HNAME\",\"text\":\"1\",\"reset\":true,\"focus\":false}" > /dev/null
check "herdr send: reset → ctrl+u backspace を先に送る" "$(grep -v '^get ' "$TMP/hcalls" | tr '\n' ',')" "send-keys w3:p2 ctrl+u backspace,send-text w3:p2 1,read w3:p2 --source visible --format ansi,send-keys w3:p2 enter,"
# 画像: ctrl+v で貼り、pane read の [Image #N] が増えるのを待つ
mkdir -p "$STATE/paste"; printf '\x89PNG' > "$STATE/paste/1700000000000-deadbeef.png"
rm -f "$TMP/hcalls" "$TMP/calls"
check "herdr send: 画像 → 200" "$(post "$GOOD" "{\"name\":\"$HNAME\",\"images\":[\"$STATE/paste/1700000000000-deadbeef.png\"],\"text\":\"画像\",\"focus\":false}")" 200
check "herdr send: 画像は ctrl+v で貼り pane read で数える (read は貼る前と貼った後の 2 回、本文の後に入力欄を読む 1 回)" "$(grep -c '^send-keys .*ctrl+v' "$TMP/hcalls") $(grep -c '^read ' "$TMP/hcalls")" "1 3"
check "herdr send(画像): orca は呼ばない" "$(calls)" ""
touch "$TMP/hnoimg"; rm -f "$TMP/hcalls"
check "herdr send: 画像が画面に出ない → 502 で本文は送らない" "$(post "$GOOD" "{\"name\":\"$HNAME\",\"images\":[\"$STATE/paste/1700000000000-deadbeef.png\"],\"text\":\"画像\",\"focus\":false}") $(grep -c 'send-text' "$TMP/hcalls")" "502 0"
rm -f "$TMP/hnoimg" "$TMP/calls"
# 誤送信防止: pane が無い / Claude が居ない / herdr 失敗では何も送らず、orca にも fallback しない
touch "$TMP/hgone"; rm -f "$TMP/hcalls"
check "herdr send: pane が閉じている → 409、何も送らず orca にも fallback しない" "$(post "$GOOD" "$(body "$HNAME" x)") $(grep -c 'send-' "$TMP/hcalls") [$(calls)]" "409 0 []"
rm -f "$TMP/hgone"; touch "$TMP/hshell"; rm -f "$TMP/hcalls"
check "herdr send: pane に Claude が居ない (素のシェル) → 409、何も送らない" "$(post "$GOOD" "$(body "$HNAME" x)") $(grep -c 'send-' "$TMP/hcalls") [$(calls)]" "409 0 []"
# 会話を別の pane で再開した (claude --resume): 古い記録の pane に Claude が居なければ、同じ会話の最新の記録の pane へ送る
HSID="$(field "$STATE/history/${HNAME%.md}.json" session_id)"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d.update(herdr_pane="w3:p7", ts="2999-01-02T00:00:00+09:00", name="x"); json.dump(d,open(sys.argv[2],"w"))' "$STATE/history/${HNAME%.md}.json" "$STATE/history/29990102T000000000-moved.json"
echo w3:p2 > "$TMP/hshell"; rm -f "$TMP/hcalls"
check "herdr send: 会話が別 pane に移った → 移った先へ送る" "$(post "$GOOD" "$(body "$HNAME" x)") $(tr '\n' ',' < "$TMP/hcalls")" "200 get w3:p2 ,get w3:p7 ,send-text w3:p7 x,read w3:p7 --source visible --format ansi,send-keys w3:p7 enter,"
# 移った先の pane で後から別の会話が開かれた (起動の記録が別 session_id) → 送らない
mkdir -p "$STATE/prompt"
printf '{"prompt":"","waiting":true,"ts":"2999-01-03T00:00:00+09:00","session_id":"other","cwd":"/x","terminal":"term_hd","herdr_pane":"w3:p7"}' > "$STATE/prompt/term_hd__w3-p7.json"
rm -f "$TMP/hcalls"
check "herdr send: 移った先で別の会話が開かれている → 409、何も送らない" "$(post "$GOOD" "$(body "$HNAME" x)") $(grep -c 'send-' "$TMP/hcalls")" "409 0"
rm -f "$STATE/prompt/term_hd__w3-p7.json"; echo w3:p2 > "$TMP/hshell"; echo w3:p7 >> "$TMP/hshell"; rm -f "$TMP/hcalls"
check "herdr send: 移った先にも Claude が居ない → 409、何も送らない" "$(post "$GOOD" "$(body "$HNAME" x)") $(grep -c 'send-' "$TMP/hcalls")" "409 0"
rm -f "$STATE/history/29990102T000000000-moved.json" "$TMP/calls"
rm -f "$TMP/hshell"; touch "$TMP/hfail"
check "herdr send: herdr の送信失敗 → 502、orca にも fallback しない" "$(post "$GOOD" "$(body "$HNAME" x)") [$(calls)]" "502 []"
rm -f "$TMP/hfail"
# herdr_pane の無い entry は従来どおり orca (回帰)
rm -f "$TMP/calls" "$TMP/argv" "$TMP/hcalls"
check "herdr 回帰: herdr_pane の無い entry → orca に届き herdr は呼ばれない" "$(post "$GOOD" "$(body "$WITH" x)") $(calls) $([ -e "$TMP/hcalls" ] && echo herdr-called || echo herdr-none)" "200 terminal send term_test,terminal send term_test,terminal switch term_test, herdr-none"
# approve
HPID="$(field "$HDIR/perm/term_hd__w3-p2.json" id)"
cp "$HDIR/perm/term_hd__w3-p2.json" "$STATE/perm/term_hd__w3-p2.json"
rm -f "$TMP/calls" "$TMP/hcalls"
check "herdr approve: 正しい id → 200" "$(apost "$GOOD" "{\"session\":\"term_hd__w3-p2\",\"id\":\"$HPID\"}")" 200
check "herdr approve: 1 だけを pane へ (Enter 無し)、orca は呼ばない" "$(tr '\n' ',' < "$TMP/hcalls")[$(calls)]" "get w3:p2 ,send-text w3:p2 1,[]"
touch "$TMP/hgone"
check "herdr approve: pane が閉じている → 409、orca へ fallback しない" "$(apost "$GOOD" "{\"session\":\"term_hd__w3-p2\",\"id\":\"$HPID\"}") [$(calls)]" "409 []"
rm -f "$TMP/hgone"; touch "$TMP/hfail"
check "herdr approve: herdr の送信失敗 → 502" "$(apost "$GOOD" "{\"session\":\"term_hd__w3-p2\",\"id\":\"$HPID\"}")" 502
rm -f "$TMP/hfail" "$STATE/perm/term_hd__w3-p2.json" "$STATE/history/$HNAME" "$STATE/history/${HNAME%.md}.json"

# --- herdr: 同じ Orca 端末の別 pane は別 session (まとめ目印・許可待ち・依頼文を pane 単位に) ---
hist() { curl -s "$BASE/history"; }
askof() { hist | python3 -c "import json,sys; a=[e['asking'] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0]; print(None if a is None else a['prompt'])" "$1"; }
rm -f "$TMP/ps-list"  # ps が取れない = (b) の orca の端末一覧だけで live 判定
sessof() { hist | python3 -c "import json,sys; print(','.join(sorted(e['session'] for e in json.load(sys.stdin) if e['name'] in sys.argv[1:])))" "$@"; }
fld() { hist | python3 -c "import json,sys; print([e[sys.argv[2]] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0])" "$1" "$2"; }
pp() { env HERDR_ENV=1 HERDR_PANE_ID="$1" ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli "${@:2}"; }
list "$(term term_test "$CWD" 1)" "$(term term_pp "$CWD" 5)"
# 依頼文: key は pane ごと。返事ゼロの仮 entry も pane ごとに出て、それぞれ自分の依頼を持つ
upr "$STATE" '依頼A' HERDR_ENV=1 HERDR_PANE_ID=w5:p1 ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
upr "$STATE" '依頼B' HERDR_ENV=1 HERDR_PANE_ID=w5:p2 ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
check "herdr prompt hook: 依頼文の key は pane ごと (同じ端末でも別ファイル)" "$(ls "$STATE/prompt" | grep '^term_pp' | tr '\n' ' ')" "term_pp__w5-p1.json term_pp__w5-p2.json "
check "herdr asking: 返事ゼロの仮 entry は pane ごとに別 session で出る" "$(sessof asking-term_pp__w5-p1.md asking-term_pp__w5-p2.md)" "term_pp__w5-p1,term_pp__w5-p2"
check "herdr asking: 仮 entry はそれぞれ自分の依頼 (pane をまたいで混ざらない)" "$(askof asking-term_pp__w5-p1.md) $(askof asking-term_pp__w5-p2.md)" "依頼A 依頼B"
check "herdr asking: 仮 entry の本文 (/history/asking-…) も pane ごと" "$(curl -s "$BASE/history/asking-term_pp__w5-p2.md" | tail -1)" "依頼B"
rm -f "$STATE/prompt/term_pp__w5-p1.json" "$STATE/prompt/term_pp__w5-p2.json"
# 返事: 同じ端末・別 pane の 2 entry
PPA="29990101T000000001-ppa.md"; PPB="29990101T000000002-ppb.md"
ppentry() { # <pane> <dst name>: hook が書いた返事を、名前を付け替えて server の history に置く
  local d="$TMP/pp-${2%.md}" n
  pp "$1" RMV_STATE_DIR="$d" python3 "$HOOK" < "$FIX"
  n="$(field "$d/latest.json" name)"
  cp "$d/history/$n" "$STATE/history/$2"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[3]; json.dump(d,open(sys.argv[2],"w"),ensure_ascii=False)' "$d/history/${n%.md}.json" "$STATE/history/${2%.md}.json" "$2"
}
ppentry w5:p1 "$PPA"; ppentry w5:p2 "$PPB"
setsid() { python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["session_id"]=sys.argv[2]; json.dump(d,open(p,"w"),ensure_ascii=False)' "$STATE/history/${1%.md}.json" "$2"; } # 見本は全部同じ session_id なので、別の会話にする entry だけ付け直す
setsid "$PPA" sess-ppa; setsid "$PPB" sess-ppb
check "herdr session: 同じ terminal・別 pane の 2 entry は別 session" "$(sessof "$PPA" "$PPB")" "term_pp__w5-p1,term_pp__w5-p2"
check "herdr session: pane 無し entry は従来どおり terminal のまま (回帰)" "$(sessof "$WITH")" "term_test"
# asking: 返事の後に A だけ依頼を出す → A の entry にだけ付く
UPR_SID=sess-ppa upr "$STATE" '依頼A2' HERDR_ENV=1 HERDR_PANE_ID=w5:p1 ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
check "herdr asking: pane A の依頼は A の entry にだけ付き、B には付かない" "$(askof "$PPA") $(askof "$PPB")" "依頼A2 None"
# 返事が届くと、その pane の依頼だけが meta.prompt に載り消える (別 pane の依頼は触らない)
upr "$STATE" '依頼B2' HERDR_ENV=1 HERDR_PANE_ID=w5:p2 ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
pp w5:p2 RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
BREPLY="$(field "$STATE/latest.json" name)"
check "herdr asking: B の返事は B の依頼を載せ、A の依頼ファイルは残る" "$(field "$STATE/history/${BREPLY%.md}.json" prompt) $(pfile "$STATE/prompt/term_pp__w5-p2.json") $(pfile "$STATE/prompt/term_pp__w5-p1.json")" "依頼B2 none written"
rm -f "$STATE/prompt/term_pp__w5-p1.json" "$STATE/history/$BREPLY" "$STATE/history/${BREPLY%.md}.json"
# 許可待ち: 同じ端末の 2 pane が同時でも両方出る
printf '{"hook_event_name":"PermissionRequest","session_id":"sess-a","tool_name":"Bash","tool_input":{"command":"cmd-A"}}' | pp w5:p1 RMV_STATE_DIR="$STATE" python3 "$PERMHOOK"
printf '{"hook_event_name":"PermissionRequest","session_id":"sess-b","tool_name":"Bash","tool_input":{"command":"cmd-B"}}' | pp w5:p2 RMV_STATE_DIR="$STATE" python3 "$PERMHOOK"
check "herdr perm hook: 許可待ちの key も pane ごと" "$(ls "$STATE/perm" | grep '^term_pp' | tr '\n' ' ')" "term_pp__w5-p1.json term_pp__w5-p2.json "
PIDA="$(field "$STATE/perm/term_pp__w5-p1.json" id)"; PIDB="$(field "$STATE/perm/term_pp__w5-p2.json" id)"
check "herdr perm: 2 pane 同時の許可待ちが両方 /history に出る (それぞれ自分の detail)" "$(permof "$PPA") $(permof "$PPB")" "('$PIDA', 'Bash', 'cmd-A') ('$PIDB', 'Bash', 'cmd-B')"
rm -f "$TMP/calls" "$TMP/hcalls"
check "herdr approve: A の id は A の session で通る" "$(apost "$GOOD" "{\"session\":\"term_pp__w5-p1\",\"id\":\"$PIDA\"}")" 200
check "herdr approve: A の許可は w5:p1 にだけ届く (B の pane には送らない)" "$(tr '\n' ',' < "$TMP/hcalls")[$(calls)]" "get w5:p1 ,send-text w5:p1 1,[]"
rm -f "$TMP/hcalls"
check "herdr approve: B の id は B の session で通る" "$(apost "$GOOD" "{\"session\":\"term_pp__w5-p2\",\"id\":\"$PIDB\"}")" 200
check "herdr approve: B の許可は w5:p2 にだけ届く" "$(tr '\n' ',' < "$TMP/hcalls")" "get w5:p2 ,send-text w5:p2 1,"
rm -f "$TMP/hcalls"
check "herdr approve: 他 pane の id を使うと 409 で何も送らない" "$(apost "$GOOD" "{\"session\":\"term_pp__w5-p1\",\"id\":\"$PIDB\"}") $(cat "$TMP/hcalls" 2>/dev/null | grep -c 'send-')" "409 0"
check "herdr approve: pane を含まない session (端末だけ) では pane 付き perm に届かない → 409" "$(apost "$GOOD" "{\"session\":\"term_pp\",\"id\":\"$PIDA\"}") $(cat "$TMP/hcalls" 2>/dev/null | grep -c 'send-')" "409 0"
# 食い違った perm (ファイル名の pane と中身の pane が違う) には送らない
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["herdr_pane"]="w5:p9"; json.dump(d,open(p,"w"))' "$STATE/perm/term_pp__w5-p1.json"
check "herdr approve: ファイル名と中身の pane が食い違う perm → 409、何も送らない" "$(apost "$GOOD" "{\"session\":\"term_pp__w5-p1\",\"id\":\"$PIDA\"}") $(cat "$TMP/hcalls" 2>/dev/null | grep -c 'send-')" "409 0"
# 別 pane のイベントでは消えない (消す規則は pane 単位の key でも保たれる)
printf '{"hook_event_name":"PostToolUse","session_id":"sess-b","tool_name":"Bash"}' | pp w5:p2 RMV_STATE_DIR="$STATE" python3 "$PERMHOOK"
check "herdr perm hook: pane B の PostToolUse は B の perm だけ消し、A の perm は残る" "$(pfile "$STATE/perm/term_pp__w5-p2.json") $(pfile "$STATE/perm/term_pp__w5-p1.json")" "none written"
rm -f "$STATE/perm/term_pp__w5-p1.json"
# 題名・live: herdr の pane から取る
agentlist() { printf '{"result":{"agents":[%s],"type":"agent_list"}}' "$(IFS=,; echo "$*")" > "$TMP/hagents"; }
ag() { printf '{"agent":"claude","pane_id":"%s","terminal_title":"%s"}' "$1" "$2"; }
agentlist "$(ag w5:p1 '◑ 作業A')" "$(ag w5:p2 '✳ 待ちB')"
check "herdr title: pane 付き entry の題名は herdr の pane から (Orca の共有端末の題名ではない)" "$(fld "$PPA" title) $(fld "$PPB" title)" "◑ 作業A ✳ 待ちB"
check "herdr title: herdr に出力時刻は無いので共有端末の lastOutputAt は載せない" "$(fld "$PPA" lastOutputAt)" None
check "herdr live: herdr に居る pane は live" "$(fld "$PPA" live) $(fld "$PPB" live)" "True True"
# pane 名 (会話チップに出す): herdr の pane list の今の名前を返事の記録より優先する。名前を消した pane は記録に古い名前があっても null。pane list が取れない時は記録の名前
cp "$STATE/history/${PPB%.md}.json" "$TMP/ppb-meta.bak"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["herdr_label"]="古い名前"; json.dump(d,open(p,"w"),ensure_ascii=False)' "$STATE/history/${PPB%.md}.json"
printf '{"result":{"panes":[{"pane_id":"w5:p1","label":"名前A"},{"pane_id":"w5:p2"}]}}' > "$TMP/hpanes"
check "herdr label: pane list の今の名前を出す (付け直した名前・消した名前は記録より優先)" "$(fld "$PPA" label) $(fld "$PPB" label)" "名前A None"
rm -f "$TMP/hpanes"
check "herdr label: pane list が取れない時は返事の時に記録した名前" "$(fld "$PPA" label) $(fld "$PPB" label)" "None 古い名前"
cp "$TMP/ppb-meta.bak" "$STATE/history/${PPB%.md}.json"
agentlist "$(ag w5:p1 '◑ 作業A')"
check "herdr live: herdr に居なくなった pane は live=false (同じ端末の別 pane は live のまま)" "$(fld "$PPA" live) $(fld "$PPB" live)" "True False"
# 会話を別の pane で再開した (claude --resume): B の会話 (sess-ppb) を p1 で再開 → p2 時代の返事も p1 の行に寄り稼働中になる
PPR="29990101T000000005-ppr.md"
cp "$STATE/history/$PPA" "$STATE/history/$PPR"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[2]; d["session_id"]="sess-ppb"; d["ts"]="2999-01-01T00:00:05+09:00"; json.dump(d,open(sys.argv[3],"w"),ensure_ascii=False)' "$STATE/history/${PPA%.md}.json" "$PPR" "$STATE/history/${PPR%.md}.json"
check "resume: 別 pane で再開した会話の前の返事は、今の pane の行に寄り稼働中" "$(sessof "$PPB") $(fld "$PPB" live) $(sessof "$PPR")" "term_pp__w5-p1 True term_pp__w5-p1"
check "resume: 同じ pane の別の会話 (A) は寄らず稼働中でない" "$(sessof "$PPA") $(fld "$PPA" live)" "term_pp__w5-p1 False"
# 再開した後、元の pane (p2) で別の会話 (sess-c2) が開かれた: 行は p1 にまとまり、そこから送ると p2 の別の会話でなく p1 へ届く
agentlist "$(ag w5:p1 '◑ 作業A')" "$(ag w5:p2 '✳ 別の会話')"
mkdir -p "$STATE/prompt"
printf '{"prompt":"","waiting":true,"ts":"2999-01-01T00:00:06+09:00","session_id":"sess-c2","cwd":"/x","terminal":"term_pp","herdr_pane":"w5:p2"}' > "$STATE/prompt/term_pp__w5-p2.json"
rm -f "$TMP/hcalls" "$TMP/hshell" "$TMP/hgone"
check "resume: 元の pane で別の会話が開かれても、前の返事は今の pane の行" "$(sessof "$PPB") $(fld "$PPB" live)" "term_pp__w5-p1 True"
check "resume send: 前の返事から送ると今の pane (p1) へ届き、p2 の別の会話には送らない" "$(post "$GOOD" "$(body "$PPB" x)") $(grep 'send-' "$TMP/hcalls" | tr '\n' ',')" "200 send-text w5:p1 x,send-keys w5:p1 enter,"
rm -f "$STATE/history/$PPR" "$STATE/history/${PPR%.md}.json"; rm -f "$TMP/hcalls"
check "resume send: 移った先が無く元の pane で別の会話が開かれている → 409、何も送らない" "$(post "$GOOD" "$(body "$PPB" x)") $(grep -c 'send-' "$TMP/hcalls")" "409 0"
rm -f "$STATE/prompt/term_pp__w5-p2.json" "$TMP/hcalls"
cp "$STATE/history/$PPA" "$STATE/history/$PPR"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[2]; d["session_id"]="sess-ppb"; d["ts"]="2999-01-01T00:00:05+09:00"; json.dump(d,open(sys.argv[3],"w"),ensure_ascii=False)' "$STATE/history/${PPA%.md}.json" "$PPR" "$STATE/history/${PPR%.md}.json"
agentlist "$(ag w5:p1 '◑ 作業A')" "$(ag w5:p2 '✳ 待ちB')"
check "resume: 元の pane も稼働中 (同じ会話を 2 pane で開いた) なら寄せない" "$(sessof "$PPB") $(fld "$PPB" live)" "term_pp__w5-p2 True"
agentlist "$(ag w5:p1 '◑ 作業A')"
rm -f "$STATE/history/$PPR" "$STATE/history/${PPR%.md}.json"
# /exit → 同じ pane で次の Claude: pane は生きているので前のセッションの返事まで live になっていた (2026-10-13)。今のセッション (最新の返事 / state/prompt の session_id) だけ live
PPC="29990101T000000003-ppc.md"
cp "$STATE/history/$PPA" "$STATE/history/$PPC"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[2]; d["session_id"]="sess-c"; d["ts"]="2999-01-01T00:00:03+09:00"; json.dump(d,open(sys.argv[3],"w"),ensure_ascii=False)' "$STATE/history/${PPA%.md}.json" "$PPC" "$STATE/history/${PPC%.md}.json"
check "herdr live: 同じ pane で次のセッションが返事したら、前のセッションの返事は live=false" "$(fld "$PPA" live) $(fld "$PPC" live)" "False True"
upr "$STATE" '三つ目の依頼' HERDR_ENV=1 HERDR_PANE_ID=w5:p1 ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["session_id"]="sess-d"; d["ts"]="2999-01-01T00:00:04+09:00"; json.dump(d,open(p,"w"),ensure_ascii=False)' "$STATE/prompt/term_pp__w5-p1.json"
check "herdr live: 同じ pane で次のセッションが起動・依頼したら (返事前)、前の返事は全部 live=false で依頼は仮 entry に出る" "$(fld "$PPA" live) $(fld "$PPC" live) $(askof "$PPC") $(askof asking-term_pp__w5-p1.md) $(fld asking-term_pp__w5-p1.md live)" "False False None 三つ目の依頼 True"
rm -f "$STATE/prompt/term_pp__w5-p1.json" "$STATE/history/$PPC" "$STATE/history/${PPC%.md}.json"
list "$(term term_test "$CWD" 1)"  # herdr を起動した Orca 端末 (term_pp) を閉じた状態
check "herdr live: 共有の Orca 端末が Orca から消えても、herdr に居る pane は live" "$(fld "$PPA" live) $(fld "$PPB" live)" "True False"
list "$(term term_test "$CWD" 1)" "$(term term_pp "$CWD" 5)"
rm -f "$TMP/hagents"
check "herdr title: herdr の list が取れない時は従来どおり Orca の値・live" "$(fld "$PPA" live) $(fld "$PPA" lastOutputAt)" "True 5"
rm -f "$STATE/history/$PPA" "$STATE/history/${PPA%.md}.json" "$STATE/history/$PPB" "$STATE/history/${PPB%.md}.json"
list "$(term term_test "$CWD" 1)"

# --- herdr: 名前付き session (herdr --session solo) は socket が別で pane id が既定 session と重なる ---
# 名前付き session の socket は在る物を置く (socket が消えた名前付き session の返事は live にしない)
SOLO="$TMP/sessions/solo/herdr.sock"; mkdir -p "${SOLO%/*}"; : > "$SOLO"; DFLT=/Users/i/.config/herdr/herdr.sock
list "$(term term_test "$CWD" 1)" "$(term term_pp "$CWD" 5)"
PPD="29990101T000000011-ppd.md"; PPS="29990101T000000012-pps.md"
ppentry2() { # <socket> <dst name>: 同じ pane id w5:p1 の返事を、socket だけ変えて server の history に置く
  local d="$TMP/pp-${2%.md}" n
  pp w5:p1 HERDR_SOCKET_PATH="$1" RMV_STATE_DIR="$d" python3 "$HOOK" < "$FIX"
  n="$(field "$d/latest.json" name)"
  cp "$d/history/$n" "$STATE/history/$2"
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["name"]=sys.argv[3]; json.dump(d,open(sys.argv[2],"w"),ensure_ascii=False)' "$d/history/${n%.md}.json" "$STATE/history/${2%.md}.json" "$2"
}
ppentry2 "$DFLT" "$PPD"; ppentry2 "$SOLO" "$PPS"; setsid "$PPD" sess-ppd; setsid "$PPS" sess-pps
check "named session hook: meta に herdr_socket を記録する (既定 / 名前付き)" "$(field "$TMP/pp-${PPD%.md}/latest.json" herdr_socket) $(field "$TMP/pp-${PPS%.md}/latest.json" herdr_socket)" "$DFLT $SOLO"
check "named session: 同じ pane id (w5:p1) でも既定と名前付きは別 session、既定の key は従来のまま" "$(sessof "$PPD" "$PPS")" "term_pp__w5-p1,term_pp__w5-p1__solo"
UPR_SID=sess-pps upr "$STATE" '依頼S' HERDR_ENV=1 HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOLO" ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli
check "named session: 依頼文の state key も session 名つき (既定の w5:p1 の依頼と混ざらない)" "$(ls "$STATE/prompt" | grep '^term_pp__w5-p1' | tr '\n' ' ')" "term_pp__w5-p1__solo.json "
check "named session: 依頼は名前付きの entry にだけ付く" "$(askof "$PPD") $(askof "$PPS")" "None 依頼S"
rm -f "$STATE/prompt/term_pp__w5-p1__solo.json"
# 送信: 名前付き session の pane への送信は名前付きの socket にだけ向く (既定 session の w5:p1 には届かない)
rm -f "$TMP/hcalls" "$TMP/hsocks" "$TMP/calls" "$TMP/argv"
check "named session send: 200" "$(post "$GOOD" "$(body "$PPS" 赤S)")" 200
check "named session send: 全ての herdr 呼び出しが名前付き socket 宛て (既定 socket には 0 回)" "$(sort -u "$TMP/hsocks" | tr '\n' ' ') default=$(grep -c '^default$' "$TMP/hsocks")" "$SOLO  default=0"
rm -f "$TMP/hcalls" "$TMP/hsocks"
check "default session send: 既定 session の entry は socket を切り替えずに届く" "$(post "$GOOD" "$(body "$PPD" 赤D)") $(sort -u "$TMP/hsocks" | tr '\n' ' ')" "200 $DFLT "
# 許可: 名前付き session の perm は名前付きの key で、approve も名前付き socket にだけ
printf '{"hook_event_name":"PermissionRequest","session_id":"sess-1","tool_name":"Bash","tool_input":{"command":"ls"}}' | HERDR_ENV=1 HERDR_PANE_ID=w5:p1 HERDR_SOCKET_PATH="$SOLO" ORCA_TERMINAL_HANDLE=term_pp CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$STATE" python3 "$PERMHOOK"
SPID="$(field "$STATE/perm/term_pp__w5-p1__solo.json" id)"
rm -f "$TMP/hcalls" "$TMP/hsocks" "$TMP/calls"
check "named session approve: 200 で名前付き socket にだけ 1 を送る" "$(apost "$GOOD" "{\"session\":\"term_pp__w5-p1__solo\",\"id\":\"$SPID\"}") $(sort -u "$TMP/hsocks" | tr '\n' ' ') $(tr '\n' ',' < "$TMP/hcalls")" "200 $SOLO  get w5:p1 ,send-text w5:p1 1,"
rm -f "$STATE/perm/term_pp__w5-p1__solo.json"
# 生死: socket ごとの agent list で決める (pane id が同じでも別 session の生死を取り違えない)
agentlist "$(ag w5:p1 '◑ 既定側')"; printf '{"result":{"agents":[],"type":"agent_list"}}' > "$TMP/hagents.solo"
check "named session live: 既定にだけ居る w5:p1 → 既定 entry は live、名前付き entry は live=false" "$(fld "$PPD" live) $(fld "$PPS" live)" "True False"
printf '{"result":{"agents":[%s],"type":"agent_list"}}' "$(ag w5:p1 '✳ 名前付き側')" > "$TMP/hagents.solo"
agentlist
check "named session live: 名前付きにだけ居る w5:p1 → 名前付き entry は live で題名は名前付き側、既定 entry は live=false" "$(fld "$PPD" live) $(fld "$PPS" live) $(fld "$PPS" title)" "False True ✳ 名前付き側"
rm -f "$TMP/hagents" "$TMP/hagents.solo" "$STATE/history/$PPD" "$STATE/history/${PPD%.md}.json" "$STATE/history/$PPS" "$STATE/history/${PPS%.md}.json"

# --- 依頼文: /history の prompt (返事の上) と asking (返事待ちの状態行) ---
check "/history: 依頼が無ければ asking null" "$(askof "$WITH")" None
upr "$STATE" '状態行に出す依頼' ORCA_TERMINAL_HANDLE=term_test CLAUDE_CODE_ENTRYPOINT=cli
check "/history: 返事前の依頼は、その端末の entry に asking で付く" "$(askof "$WITH")" "状態行に出す依頼"
ORCA_TERMINAL_HANDLE=term_test RMV_STATE_DIR="$STATE" python3 "$HOOK" < "$FIX"
NEWN="$(field "$STATE/latest.json" name)"
check "/history: 返事が届くと asking は消える" "$(askof "$WITH")" None
check "/history: 返事の entry に prompt が付く" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['prompt'] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0])" "$NEWN")" "状態行に出す依頼"
check "/history: 依頼の無い返事の prompt は null" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['prompt'] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0])" "$WITH")" None
upr "$STATE" '古い取り残し' ORCA_TERMINAL_HANDLE=term_test CLAUDE_CODE_ENTRYPOINT=cli
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["ts"]="2020-01-01T00:00:00+09:00"; json.dump(d,open(p,"w"))' "$STATE/prompt/term_test.json"
check "/history: 返事より古い (取り残された) 依頼は asking にしない" "$(askof "$WITH")" None
rm -f "$STATE/prompt/term_test.json"
# 返事が 1 件も無い新セッション (起動直後の初回依頼) も、prompt の cwd を根拠に仮 entry (asking-<session>.md) で一覧に出す
upr "$STATE" '初回の依頼' ORCA_TERMINAL_HANDLE=term_fresh CLAUDE_CODE_ENTRYPOINT=cli
check "/history: 返事ゼロの新セッションは asking-<session>.md で一覧に出る" "$(askof asking-term_fresh.md)" "初回の依頼"
check "/history: 仮 entry の repo は prompt の cwd から" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print([e['repo'] for e in json.load(sys.stdin) if e['name']=='asking-term_fresh.md'][0])")" "$(basename "$PWD")"
check "/history/asking-…: 本文は依頼文" "$(curl -s "$BASE/history/asking-term_fresh.md" | tail -1)" "初回の依頼"
mkdir -p "$TMP/proj2/.claude"; printf '{"model":"fable"}' > "$TMP/proj2/.claude/settings.json"; printf '{"model":"opus"}' > "$TMP/cc-settings.json"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["cwd"]=sys.argv[2]; d["session_id"]="99999999-0000-0000-0000-000000000now"; json.dump(d,open(sys.argv[3],"w"))' "$STATE/prompt/term_fresh.json" "$TMP/proj2" "$STATE/prompt/term_now.json"
check "now: 返事ゼロの仮 entry も prompt の cwd 側 settings を読む (2026-10-28 起動直後の Usher が opus と出た)" "$(nowq asking-term_now.md)" "fable None"
rm -f "$STATE/prompt/term_now.json" "$TMP/cc-settings.json"
list "$(term term_test "$CWD" 1)" "$(term term_fresh "$CWD" 1)"
check "/sessions: 返事ゼロの仮 entry も、端末が生きていれば依頼時の session_id で出る" "$(curl -s "$BASE/sessions" | python3 -c 'import json,sys; r=[e for e in json.load(sys.stdin) if e["session"]=="term_fresh"]; print(len(r), r[0]["name"], r[0]["sid"]==json.load(open(sys.argv[1]))["session_id"], r[0]["head"]) if r else print(0)' "$STATE/prompt/term_fresh.json")" "1 asking-term_fresh.md True "
list "$(term term_test "$CWD" 1)"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d.pop("cwd",None); json.dump(d,open(p,"w"))' "$STATE/prompt/term_fresh.json"
check "/history: cwd の無い古い形式の prompt は仮 entry にしない (対照)" "$(curl -s "$BASE/history" | python3 -c "import json,sys; print(sum(1 for e in json.load(sys.stdin) if e['name']=='asking-term_fresh.md'))")" 0
rm -f "$STATE/prompt/term_fresh.json"
# 待機中 (session-wait hook): 起動直後で依頼も返事も無い session を『待機中』で一覧に出し、その行へ最初の依頼を送れる
list "$(term term_wait "$CWD" 1)"
swt "$STATE" startup ORCA_TERMINAL_HANDLE=term_wait CLAUDE_CODE_ENTRYPOINT=cli
waitof() { curl -s "$BASE/history" | python3 -c "import json,sys; r=[e for e in json.load(sys.stdin) if e['name']=='asking-term_wait.md']; print(r[0]['asking'].get('waiting') if r else 'absent', r[0]['live'] if r else '-')"; }
check "/history: 待機中の session は仮 entry に asking.waiting=true で出る (live)" "$(waitof)" "True True"
check "/history/asking-…: 待機中の本文は依頼文でなく待機中の説明" "$(curl -s "$BASE/history/asking-term_wait.md")" "(待機中: 最初の依頼を待っています)"
check "page: 待機中の行を『待機中』と書く処理が index.html にある" "$(page | grep -c 'e.asking.waiting ? "待機中"')" 1
rm -f "$TMP/calls" "$TMP/argv"
check "/send: 待機中の仮 entry (asking-…) に最初の依頼が届く" "$(post "$GOOD" "$(body asking-term_wait.md 最初の依頼)") $(grep -c '^最初の依頼$' "$TMP/argv")" "200 1"
list "$(term term_other "$CWD" 1)"
check "/history: 端末が居なくなった待機中は live false (一覧から消える)" "$(waitof)" "True False"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); import datetime as dt; d["ts"]=(dt.datetime.now().astimezone()-dt.timedelta(seconds=90)).isoformat(timespec="seconds"); json.dump(d,open(p,"w"))' "$STATE/prompt/term_wait.json"
check "/history: 古い待機中は時刻順に並び、先頭 (追従の表示) に居座らない" "$(hist | python3 -c "import json,sys; es=json.load(sys.stdin); print(es[0]['name']!='asking-term_wait.md' and any(e['name']=='asking-term_wait.md' for e in es))")" "True"
list "$(term term_wait "$CWD" 1)"
upr "$STATE" '最初の依頼' ORCA_TERMINAL_HANDLE=term_wait CLAUDE_CODE_ENTRYPOINT=cli
check "/history: 依頼を送ると待機中ではなくなる (依頼の仮 entry になる)" "$(waitof)" "None True"
rm -f "$STATE/prompt/term_wait.json"
python3 - "$STATE/prompt/term_wait.json" <<'PY'
import json, sys
json.dump({"prompt": "", "waiting": True, "ts": "2020-01-01T00:00:00+09:00", "cwd": "/x", "terminal": "term_wait"}, open(sys.argv[1], "w"))
PY
check "/history: 24 時間を過ぎた待機中は出ない (取り残しを溜めない)" "$(waitof)" "absent -"
rm -f "$STATE/prompt/term_wait.json"

# --- index.html: 読み上げボタンが本文ペインの操作列に描画される ---
check "page: 読み上げボタン (#speak) が index.html にある" "$(curl -s "$BASE/" | grep -c '<button id="speak"')" 1
check "page: 返事の上に依頼文 (details#ask) の描画がある" "$(curl -s "$BASE/" | grep -c '<details id="ask"')" 1
check "page: 状態行に許可ボタン (data-approve) の描画がある" "$(page | grep -c 'data-approve="')" 1
check "page: y キー (KeyY) で許可ボタンを押す処理がある" "$(page | grep -c 'ev.code === "KeyY"')" 1
check "page: チャット欄とひとこと欄にドラッグした画像を添付する処理がある" "$(page | grep -cE '^(ctext|document\.getElementById\("free"\))\.addEventListener\("drop", \(ev\) => (add(Chat)?Images\(droppedImages\(ev\)|attachNote\(\{ n: curName\(\), d: draftOf\(curName\(\)\) \}, droppedImages\(ev\)\))')" 2

# --- index.html: 表の下の "A:" 〜 "D:" の段が、直前の番号段落 "3." に吸収されずそれぞれ独立した行メモ (section.blk) になる ---
# renderLowLoad だけ index.html から切り出し、marked 等は素通しの stub で評価する (ブラウザ不要)
cat > "$TMP/pins.md" <<'MD'
3\. 案の一覧です。

| 案 | 内容 | 手軽さ | 効果 | 恒久 | Tier | 理由 |
|---|---|---|---|---|---|---|
| A | Artifact を禁止 | ■■■■■ | ■■■□□ | ○ | S | 下の A |
| B | cloud 用を撤去 | ■■■■□ | ■■□□□ | ○ | A | 下の B |

A: 共有の経路は Cloudflare Pages です。

B: 起動 script 3 本
を撤去します。

C: 三つ目。

D：全角コロンの四つ目。

4\. 次の一手は ...
ⅰ ローマ数字
a. 英字
B) 英字
- **(c)** 英字
  d：英字
z\. 英字
API の説明
A.txt の説明
MD
cat > "$TMP/pins.ts" <<'TS'
import { readFileSync } from "node:fs";
const html = readFileSync(process.argv[2], "utf8");
const a = html.indexOf("const ROMAN"), b = html.indexOf("async function show(");
const marked = { parse: (x: string) => x, parseInline: (x: string) => x };
const linkPaths = (t: string) => ({ md: t, media: [] as string[] });
const esc = (x: string) => x, cut = (x: string, n: number) => x.slice(0, n), mediaHTML = () => "", RAWPATH = /$^/g;
const renderLowLoad: (md: string) => string = new Function("marked", "linkPaths", "esc", "cut", "mediaHTML", "RAWPATH", html.slice(a, b) + "\nreturn renderLowLoad;")(marked, linkPaths, esc, cut, mediaHTML, RAWPATH);
const out = renderLowLoad(readFileSync(process.argv[3], "utf8"));
console.log([...out.matchAll(/<div class="num">([^<]*)<\/div>/g)].map((m) => m[1]).join(","));
console.log([...out.matchAll(/data-item="([^"]+)"/g)].map((m) => m[1]).join(","));
TS
pin_layout="$(bun run "$TMP/pins.ts" "$A/ui/render.js" "$TMP/pins.md" 2>&1)"
check "page: 表の下の A:〜D: 段が番号段落とは別のピンになる (3,A,B,C,D,4)" "$(printf '%s\n' "$pin_layout" | head -n 1)" "3,A,B,C,D,4"
check "page: ローマ数字と英字の箇条書きを項目ごとのピンにする" "$(printf '%s\n' "$pin_layout" | sed -n '2p')" "ⅰ,a,B,c,d,z"

# 送り先の固定: 終了した端末 (entry が全部 live=false) への固定は無視して追従 ("")、生きている端末・履歴に無い鍵はそのまま
cat > "$TMP/chatpin.ts" <<'TS'
import { readFileSync } from "node:fs";
const fn = readFileSync(process.argv[2], "utf8").match(/^const chatPin = (?:.*\{\r?\n[\s\S]*?^\};|.*)$/m)![0];
const all = [{ session: "dead", live: false }, { session: "alive", live: true },
  { session: "alive", live: false }, { session: "codex", live: false, codex: true }];
const pin = (p: string) => new Function("chatPins", "REPO", "all", fn + "\nreturn chatPin();")({ r: p }, "R", all);
console.log(["dead", "alive", "gone", "codex"].map(pin).join(","));
TS
check "page: 終了した端末への送り先固定は外れ、稼働中と Codex の固定は残る" "$(bun run "$TMP/chatpin.ts" "$A/ui/chat.js" 2>&1)" ",alive,gone,codex"

# 案表の『これにする』(採用) は廃止 (2026-11-22 user: 表の行を行メモを付けて赤ペンで選ぶ)。前の版の書きかけに choices が残っていても読み飛ばし、送る文に「採用:」を出さない
cat > "$TMP/picks.ts" <<'TS'
import { readFileSync } from "node:fs";
const html = readFileSync(process.argv[2], "utf8");
const src = html.match(/^function message\([^)]*\) \{[\s\S]*?^\}$/m)![0];
const pinLine = html.match(/^const pinLine = .*$/m)![0]; // message が使う 1 行の形 (サイドの青い札と共用、rmv-pka)
const message = new Function("let cur = null;\n" + pinLine + "\n" + src + "\nreturn message;")();
const old = { pins: new Map([["3", { anchor: "表 B", quote: "B | 入れ方を書き直す", comment: "これで" }]]), choices: new Map([[0, { label: "1", letter: "A" }]]), free: "", imgs: [] };
console.log(message(old).replace(/\n/g, " / "));
TS
check "page: 案表の採用は送らず、古い書きかけの choices は読み飛ばす" "$(bun run "$TMP/picks.ts" "$A/ui/redpen.js" 2>&1)" "【赤ペン】 / 表 B「B | 入れ方を書き直す」→ これで"

# --- /new は herdr が動いていれば、選んだ cwd と同じフォルダの pane を下に分割 (near → focused → 先頭)。同じフォルダの pane が無ければ workspace を新設。止まっていれば理由付きの 500 (Orca には落ちない、2026-10-13) ---
mkpanes() { printf '{"result":{"panes":[%s]}}' "$1" > "$TMP/hpanes"; }
hp() { printf '{"pane_id":"%s","cwd":"%s","focused":%s,"agent":%s}' "$1" "$2" "$3" "${4:-null}"; }
OTHER="/Users/i/elsewhere-other"
mkpanes "$(hp w3:p1 "$WTA" false '"claude"'),$(hp w3:pB "$WTA" true '"claude"'),$(hp w1:p1 "$OTHER" true)"
hnew() { rm -f "$TMP/hcalls" "$TMP/newargv"; echo "$(nw "$GOOD" "$1") $(sed -E 's/^(start) rmv-[0-9a-z]+/\1 rmv-N/' "$TMP/hcalls" 2>/dev/null | tr '\n' ',') $([ -e "$TMP/newargv" ] && echo orca-called || echo orca-none)"; }
touch "$TMP/hrunning"
check "new(herdr): near の pane (w3:p1) が同じフォルダ → それを下に分割し claude を起動、orca は呼ばない" "$(hnew "{\"cwd\":\"$WTA\",\"near\":\"term_x__w3-p1\"}")" "200 status,split w3:p1 --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
check "new(herdr): 戻りは新 pane と mode herdr" "$(cat "$TMP/body")" '{"handle":"w9:p9","mode":"herdr"}'
check "new(herdr): near 無し → 同じフォルダの focused の pane (w3:pB)" "$(hnew "{\"cwd\":\"$WTA\"}")" "200 status,split w3:pB --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
check "new(herdr): near が別フォルダ (w1:p1) → 同じフォルダの pane (w3:pB) を分割、別フォルダの pane は分割しない" "$(hnew "{\"cwd\":\"$WTA\",\"near\":\"term_x__w1-p1\"}")" "200 status,split w3:pB --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
mkpanes "$(hp w3:p1 "$WTA" false),$(hp w3:p2 "$WTA" false),$(hp w1:p1 "$OTHER" true)"
check "new(herdr): 同じフォルダの pane に near も focused も無い → 先頭 (素の shell の pane も対象)" "$(hnew "{\"cwd\":\"$WTA\"}")" "200 status,split w3:p1 --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
mkpanes "$(hp w1:p1 "$OTHER" true)"
check "new(herdr): 同じフォルダの pane が無い → workspace を新設 (フォルダ名の label) してその root pane で claude を起動" "$(hnew "{\"cwd\":\"$WTA\",\"near\":\"term_x__w1-p1\"}")" "200 status,create --cwd $WTA --label $(basename "$WTA") --focus,start rmv-N --kind claude --pane w8:p1, orca-none"
check "new(herdr): workspace 新設時の戻りは root pane と mode herdr" "$(cat "$TMP/body")" '{"handle":"w8:p1","mode":"herdr"}'
# 空き pane の再利用: agent が居ず前面が shell 自身だけの pane があれば分割せずそこで起動 (hidle に書いた pane が空き shell、書かない pane は vim が前面)
mkpanes "$(hp w3:p1 "$WTA" false '"claude"'),$(hp w3:p2 "$WTA" false),$(hp w3:p3 "$WTA" true)"
printf 'w3:p1\nw3:p2\nw3:p3\n' > "$TMP/hidle"
check "new(herdr): 空き shell の pane (w3:p3 focused) があれば分割せず agent start (agent の居る w3:p1 は対象外)" "$(hnew "{\"cwd\":\"$WTA\"}")" "200 status,start rmv-N --kind claude --pane w3:p3, orca-none"
check "new(herdr): 再利用の戻りはその pane と mode herdr" "$(cat "$TMP/body")" '{"handle":"w3:p3","mode":"herdr"}'
check "new(herdr): 空き pane が複数なら near を優先" "$(hnew "{\"cwd\":\"$WTA\",\"near\":\"term_x__w3-p2\"}")" "200 status,start rmv-N --kind claude --pane w3:p2, orca-none"
printf 'w3:p1\n' > "$TMP/hidle"
check "new(herdr): agent の居る pane (w3:p1) しか空きに見えない → 従来どおり分割" "$(hnew "{\"cwd\":\"$WTA\"}")" "200 status,split w3:p3 --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
rm -f "$TMP/hidle"
check "new(herdr): 前面が shell でない (vim 等) pane には打たず分割" "$(hnew "{\"cwd\":\"$WTA\"}")" "200 status,split w3:p3 --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9, orca-none"
mkpanes "$(hp w3:p3 "$WTA" true)"
printf 'w3:p3\n' > "$TMP/hidle"
touch "$TMP/hfail"
check "new(herdr): 再利用した pane で起動が失敗 → pane は閉じず 500、Orca には落ちない" "$(hnew "{\"cwd\":\"$WTA\"}")" "500 status,start rmv-N --kind claude --pane w3:p3, orca-none"
rm -f "$TMP/hidle"
mkpanes "$(hp w1:p1 "$OTHER" true)"
touch "$TMP/hfail"
check "new(herdr): workspace 新設後に起動が失敗 → その workspace を閉じて 500" "$(hnew "{\"cwd\":\"$WTA\"}")" "500 status,create --cwd $WTA --label $(basename "$WTA") --focus,start rmv-N --kind claude --pane w8:p1,close w8 , orca-none"
mkpanes "$(hp w3:p1 "$WTA" true)"
check "new(herdr): 既存 pane を分割した後に起動が失敗 → その pane だけ閉じて 500" "$(hnew "{\"cwd\":\"$WTA\"}")" "500 status,split w3:p1 --direction down --cwd $WTA --focus,start rmv-N --kind claude --pane w9:p9,close w9:p9 , orca-none"
rm -f "$TMP/hfail"
check "new(herdr): 許可リスト外の cwd → 403 で herdr を呼ばない" "$(hnew '{"cwd":"/Users/i/elsewhere"}')" "403  orca-none"
rm -f "$TMP/hrunning"
check "new(herdr): herdr server 停止 → 500、Orca には落ちない (split も create も呼ばない)" "$(hnew "{\"cwd\":\"$WTA\",\"near\":\"term_x__w3-pB\"}")" "500 status, orca-none"
check "new(herdr): 500 の本文に理由 (画面の cmsg に出る)" "$(cat "$TMP/body")" "herdr server が動いていない"

# --- herdr だけ (Orca 無し): ORCA_TERMINAL_HANDLE が無くても HERDR_ENV=1 + HERDR_PANE_ID があれば記録・一覧・送信・許可・新規が通る。Orca は呼ばない (RMV_ORCA_BIN = false) ---
HO="$TMP/herdr-only"
HOENV=(-u ORCA_TERMINAL_HANDLE HERDR_ENV=1 CLAUDE_CODE_ENTRYPOINT=cli)
upr "$HO" '依頼H1' "${HOENV[@]}" HERDR_PANE_ID=w7:p1
env "${HOENV[@]}" HERDR_PANE_ID=w7:p1 RMV_STATE_DIR="$HO" python3 "$HOOK" < "$FIX"
HON="$(field "$HO/latest.json" name)"
check "herdr だけ hook: Orca 無しでも pane があれば記録 (terminal は null、herdr_pane は pane)" "$(field "$HO/latest.json" terminal) $(field "$HO/latest.json" herdr_pane)" "null w7:p1"
check "herdr だけ hook: 依頼文は herdr__<pane> の key で返事に載り、ファイルは消える" "$(field "$HO/history/${HON%.md}.json" prompt) $(pfile "$HO/prompt/herdr__w7-p1.json")" "依頼H1 none"
upr "$HO" '依頼H2' "${HOENV[@]}" HERDR_PANE_ID=w7:p2
check "herdr だけ prompt hook: key は herdr__<pane> (session_id の key にしない)" "$(ls "$HO/prompt")" "herdr__w7-p2.json"
swt "$HO" startup "${HOENV[@]}" HERDR_PANE_ID=w7:p3
check "herdr だけ session-wait hook: 待機中を herdr__<pane> に置く" "$(ls "$HO/prompt" | tr '\n' ' ')" "herdr__w7-p2.json herdr__w7-p3.json "
pev "$HO" PermissionRequest Bash '{"command":"ls"}' "${HOENV[@]}" HERDR_PANE_ID=w7:p1
check "herdr だけ perm hook: 許可待ちを herdr__<pane> に置く (terminal は null)" "$(field "$HO/perm/herdr__w7-p1.json" terminal) $(field "$HO/perm/herdr__w7-p1.json" herdr_pane)" "null w7:p1"
env -u ORCA_TERMINAL_HANDLE -u HERDR_ENV -u HERDR_PANE_ID CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$TMP/neither" python3 "$HOOK" < "$FIX"
check "herdr だけ hook: Orca も herdr も無ければ従来どおり記録しない" "$(ls "$TMP/neither/history" 2>/dev/null | wc -l | tr -d ' ')" 0
# bg session: 映している対話プロセスが herdr だけ (ORCA_TERMINAL_HANDLE 無し) なら、その pane を handle なしで使う
printf 'claude --resume HERDR_ENV=1 HERDR_PANE_ID=w9:p8 HOME=/x\n' > "$TMP/bgps-4242"
env -u ORCA_TERMINAL_HANDLE HERDR_ENV=1 HERDR_PANE_ID=w1:daemon RMV_SESSIONS_DIR="$HSESS" RMV_PS_BIN="$BGPS" RMV_STATE_DIR="$TMP/bg-herdr3" python3 "$HOOK" < "$FIX"
check "herdr だけ hook(bg): 映している対話プロセスの pane (daemon の w1:daemon ではない)" "$(field "$TMP/bg-herdr3/latest.json" herdr_pane) $(field "$TMP/bg-herdr3/latest.json" terminal)" "w9:p8 null"

PORT3="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
B3="http://127.0.0.1:$PORT3"
RMV_STATE_DIR="$HO" RMV_PORT="$PORT3" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN="$HERDRSTUB" RMV_WT_TTL_MS=0 RMV_LIVE_TTL_MS=0 RMV_OSASCRIPT_BIN="$OSASTUB" bun run "$SERVER" > "$TMP/server3.log" 2>&1 &
SRV3=$!
trap 'kill $SRV $SRV3 2>/dev/null' EXIT
for _ in $(seq 50); do curl -s -o /dev/null "$B3/history" && break; sleep 0.1; done
h3() { curl -s -D "$TMP/h3head" "$B3/history"; }
f3() { h3 | python3 -c "import json,sys; print([e[sys.argv[2]] for e in json.load(sys.stdin) if e['name']==sys.argv[1]][0])" "$1" "$2"; }
p3() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "Origin: $B3" -H 'content-type: application/json' --data "$2" "$B3/$1"; }
AKQ="asking-herdr__w7-p2.md"
agentlist "$(ag w7:p1 '◑ 作業H')" "$(ag w7:p2 '✳ 待ちH')"
check "herdr だけ /history: 返事の session / terminal / title / live" "$(f3 "$HON" session) $(f3 "$HON" terminal) $(f3 "$HON" title) $(f3 "$HON" live)" "herdr__w7-p1 True ◑ 作業H True"
check "herdr だけ /history: 生死判定が取れているので x-rmv-live は ok (Orca の list は取れない)" "$(grep -i '^x-rmv-live:' "$TMP/h3head" | cut -d: -f2 | tr -d ' \r')" ok
check "herdr だけ /history: 返事ゼロの仮 entry も出る (依頼文と pane 付き)" "$(f3 "$AKQ" session) $(f3 "$AKQ" terminal) $(f3 "$AKQ" live)" "herdr__w7-p2 True True"
agentlist "$(ag w7:p2 '✳ 待ちH')"
check "herdr だけ /history: herdr から居なくなった pane は live=false" "$(f3 "$HON" live)" "False"
rm -f "$TMP/hagents"
check "herdr だけ /history: herdr の list が取れない時は live (fail open)" "$(f3 "$HON" live)" "True"
rm -f "$TMP/calls" "$TMP/hcalls"
check "herdr だけ send: terminal が無くても herdr_pane があれば 200" "$(p3 send "$(body "$HON" '赤ペンH')")" 200
check "herdr だけ send: herdr に pane 宛てで 存在確認 → 本文 → Enter、Orca の switch は呼ばない" "$(tr '\n' ',' < "$TMP/hcalls")[$(calls)]" "get w7:p1 ,send-text w7:p1 赤ペンH,read w7:p1 --source visible --format ansi,send-keys w7:p1 enter,[]"
check "herdr だけ send: 返事ゼロの仮 entry にも届く" "$(p3 send "$(body "$AKQ" 初回H)")" 200
HOPID="$(field "$HO/perm/herdr__w7-p1.json" id)"
rm -f "$TMP/hcalls"
check "herdr だけ approve: 正しい id → 200 で 1 だけを pane へ" "$(p3 approve "{\"session\":\"herdr__w7-p1\",\"id\":\"$HOPID\"}") $(tr '\n' ',' < "$TMP/hcalls")" "200 get w7:p1 ,send-text w7:p1 1,"
# 新規: Orca の worktree list が取れない時は herdr の pane の cwd が許可リスト
mkpanes "$(hp w7:p1 "$WTA" true '"claude"'),$(hp w7:p2 "$WTA" false),$(hp w7:p3 "$OTHER" false)"
touch "$TMP/hrunning"
check "herdr だけ worktrees: Orca が取れない時は herdr の pane の cwd (重複なし)" "$(curl -s "$B3/worktrees" | python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)))')" "$WTA,$OTHER"
rm -f "$TMP/hcalls"
check "herdr だけ new: herdr に開いてある cwd → 200、pane を分割して herdr で起動" "$(p3 new "{\"cwd\":\"$WTA\"}") $(cat "$TMP/body")" '200 {"handle":"w9:p9","mode":"herdr"}'
rm -f "$TMP/hcalls"
check "herdr だけ new: herdr に無い cwd → 403、herdr を呼ばない" "$(p3 new '{"cwd":"/Users/i/elsewhere"}') [$(cat "$TMP/hcalls" 2>/dev/null)]" "403 []"

# --- item 263: Orca の作業役 (structworker_) の許可待ちを行に出す。/approve は何も打たない。試験の rmv は空いている port (固定の番号だと、同時に流した別の回の server に当たる)、orca と ps は偽物 ---
WS="$TMP/worker-state"; WD="$TMP/worker"; mkdir -p "$WS/prompt" "$WD"
WORCA="$WD/orca"; WPS="$WD/ps"
# 偽の orca: 引数と env の ORCA_ の数を orca-calls に書く。worker-list・inbox・approve は $WD の wl.json・inbox.json・approve.json を返す (無ければ空)。
# fail-<コマンド> があれば exit 1、slow-<コマンド> があれば眠って時間切れを起こす (exec なので server が kill すると残らない)。item 281
cat > "$WORCA" <<'ORCA'
#!/usr/bin/env bash
D="$(dirname "$0")"
echo "$* | ORCA_=$(env | grep -c '^ORCA_')" >> "$D/orca-calls"
[ "$1 $2" = "terminal list" ] && { cat "$D/terms" 2>/dev/null || echo '{"ok":true,"result":{"terminals":[]}}'; exit 0; }
[ "$1" = orchestration ] || { echo '{"ok":true}'; exit 0; }
[ -f "$D/fail-$2" ] && exit 1
[ -f "$D/slow-$2" ] && exec sleep 30
case "$2" in
  worker-list) cat "$D/wl.json" 2>/dev/null || echo '{"ok":true,"result":{"workers":[]}}' ;;
  inbox) cat "$D/inbox.json" 2>/dev/null || echo '{"ok":true,"result":{"messages":[],"count":0}}' ;;
  approve) cat "$D/approve.json"; grep -q '"ok":true' "$D/approve.json" ;;
  *) echo '{"ok":true}' ;;
esac
ORCA
printf '#!/usr/bin/env bash\nif [ "$1" = -axo ]; then cat "%s/ps-list" 2>/dev/null || exit 1; exit 0; fi\ncat "%s/ps-env-$5" 2>/dev/null || exit 1\n' "$WD" "$WD" > "$WPS"
chmod +x "$WORCA" "$WPS"
WH=structworker_t263
wlive() { printf '  201 /Users/i/.local/bin/claude --output-format stream-json --verbose --permission-prompt-tool=stdio\n' > "$WD/ps-list"; printf '/Users/i/.local/bin/claude --output-format stream-json --verbose --permission-prompt-tool=stdio ORCA_TERMINAL_HANDLE=%s HOME=/x\n' "$WH" > "$WD/ps-env-201"; } # 本物の作業役の形 (Orca の orca-provider-exec の子、絶対パスの claude)
wdead() { printf '  9 /bin/zsh\n' > "$WD/ps-list"; }
pev "$WS" PermissionRequest Bash '{"command":"git push"}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli
WPID="$(field "$WS/perm/$WH.json" id)"
printf '{"prompt":"段 1","ts":"%s","cwd":"/w/rmv/lookdown","session_id":"sw1","terminal":"%s"}' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$WH" > "$WS/prompt/$WH.json"
wlive
PORTW="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BW="http://127.0.0.1:$PORTW"
RMV_STATE_DIR="$WS" RMV_PORT="$PORTW" RMV_ORCA_BIN="$WORCA" RMV_PS_BIN="$WPS" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN="$OSASTUB" RMV_LIVE_TTL_MS=0 RMV_ORCA_WAIT_MS=1000 RMV_WT_TTL_MS=0 RMV_ORIGINS="$BW" bun run "$SERVER" > "$TMP/server-worker.log" 2>&1 &
SRVW=$!
trap 'kill $SRV $SRV3 $SRVW 2>/dev/null' EXIT
for _ in $(seq 50); do curl -s -o /dev/null "$BW/history" && break; sleep 0.1; done
wrow() { curl -s "$BW/history" | python3 -c "import json,sys; r=[e for e in json.load(sys.stdin) if e['session']==sys.argv[1]]; p=r[0]['perm'] if r else None; print(None if not r else (r[0]['live'], p and (p['tool'], p['detail'], p.get('orca'), p.get('worker'))))" "$WH"; }
worphan() { cat "$WS/perm-orphan.jsonl" 2>/dev/null | wc -l | tr -d ' '; }
check "worker: 作業役の許可待ちが行に載る (Orca で押す印・作業フォルダの名前)" "$(wrow)" "(True, ('Bash', 'git push', True, 'lookdown'))"
check "worker: perm-orphan.jsonl に行が増えない" "$(worphan)" "0"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["ts"]="2020-01-01T00:00:00+09:00"; json.dump(d,open(p,"w"))' "$WS/perm/$WH.json"
check "worker: 記録から 30 分を過ぎても作業役が生きていれば出し続ける" "$(wrow)" "(True, ('Bash', 'git push', True, 'lookdown'))"
: > "$WD/orca-calls"
check "worker: /approve は 409 で『Orca で押して』を返す" "$(curl -s -o "$TMP/wbody" -w '%{http_code}' -X POST -H "Origin: $BW" -H 'content-type: application/json' --data "{\"session\":\"$WH\",\"id\":\"$WPID\"}" "$BW/approve") $(grep -c 'Orca で押して' "$TMP/wbody")" "409 1"
check "worker: /approve で偽の orca に terminal send が呼ばれない" "$(grep -c 'terminal send' "$WD/orca-calls")" "0"
# 同じフォルダに Orca の Claude 端末 (term_) が居る形: /send が resolveTerminal でそちらへ落ちず、作業役にも打たない。行の can.send も false
printf '{"ok":true,"result":{"terminals":[{"handle":"term_w263","worktreePath":"/w/rmv/lookdown","lastOutputAt":1,"connected":true,"writable":true}]}}' > "$WD/terms"
printf '  202 claude\n' >> "$WD/ps-list"; printf 'claude ORCA_TERMINAL_HANDLE=term_w263 HOME=/x\n' > "$WD/ps-env-202"
check "worker: /send は 409 で偽の orca に terminal send が 0 回 (同じフォルダの term_ にも届かない)、行の can.send は false" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Origin: $BW" -H 'content-type: application/json' --data "{\"name\":\"asking-$WH.md\",\"text\":\"x\"}" "$BW/send") $(grep -c 'terminal send' "$WD/orca-calls") $(curl -s "$BW/history" | python3 -c "import json,sys; print([e['can']['send'] for e in json.load(sys.stdin) if e['session']==sys.argv[1]])" "$WH")" "409 0 [False]"
rm -f "$WD/terms"
wdead
check "worker: 作業役が居ない時は 30 分を過ぎた記録を出さない (行は稼働中でなく perm なし)" "$(wrow)" "(False, None)"
# --- item 276: サブエージェントの許可を Orca で Deny すると PostToolUse 等が来ず、本体の Stop (agent_id 違い) でも記録が消えない。SubagentStop (stop-to-fragment.py) で消す ---
wlive
sstop() { printf '{"hook_event_name":"SubagentStop","session_id":"sess-1","cwd":"/x","agent_id":"%s","agent_type":"general-purpose","last_assistant_message":"済み"}' "$1" | ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli RMV_STATE_DIR="$WS" python3 "$HOOK"; }
wrec() { [ -f "$WS/perm/$WH.json" ] && field "$WS/perm/$WH.json" agent_id || echo 無し; }
wperms() { curl -s "$BW/history" | python3 -c "import json,sys; print(sum(1 for e in json.load(sys.stdin) if e['session']==sys.argv[1] and e['perm']))" "$WH"; } # 作業役の行のうち許可待ちが付いた数 (SubagentStop が返事の行を足すので、先頭の行だけでなく全部を見る)
PEV_AGENT=sub-a pev "$WS" PermissionRequest Bash '{"command":"git push"}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli
pev "$WS" Stop Bash '{}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli
check "worker: サブエージェントの許可待ちは本体の Stop では消えない (前提)" "$(wrec)" "sub-a"
sstop sub-a
check "worker: そのサブエージェントの SubagentStop で記録が消え、作業役のどの行にも札が出ない" "$(wrec) $(wperms)" "無し 0"
PEV_AGENT=sub-b pev "$WS" PermissionRequest Bash '{"command":"git push"}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli
sstop sub-c
check "worker: 別のサブエージェントの SubagentStop では消さない" "$(wrec)" "sub-b"
rm -f "$WS/perm/$WH.json"
pev "$WS" PermissionRequest Bash '{"command":"git push"}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli
sstop sub-c
check "worker: 本体 (agent_id なし) の許可待ちはサブエージェントの SubagentStop で消さない" "$(wrec)" "null"
# --- item 281: 作業役の許可を rmv から通す (POST /approve-worker)。札は Orca の知らせ (inbox の escalation) から作り、押すと取り直して照らしてから orca orchestration approve を 1 回打つ ---
# 偽の orca の答えは試験用の作り物の ID だけ (ctx_t281・run_t281・orca:claude-prompt%3Aaaaa%3A…)
WA1='orca:claude-prompt%3Aaaaa%3Abbbb'; WA2='orca:claude-prompt%3Aaaaa%3Acccc'
# wl <dispatchId>:<dispatchStatus>… = この作業役の worker-list の行 (同じ handle の前の dispatch の行が残る形も作れる)
wl() { python3 -c 'import json,sys; print(json.dumps({"ok":True,"result":{"workers":[{"dispatchId":d.split(":")[0],"runId":"run_t281","dispatchStatus":d.split(":")[1],"workerState":"ready","agentTerminalHandle":sys.argv[1]} for d in sys.argv[2:]]}}))' "$WH" "$@" > "$WD/wl.json"; }
# ib <知らせ>… = Run の受け箱 (新しい順で返す)。e,<approvalId>,<sequence>[,person|noallow|other] = 許可待ちの知らせ / s,<approvalId>,<sequence>,<allow|deny>[,<created_at>] = 答えの知らせ / m,<sequence> = payload の無いメール
ib() { python3 -c '
import json, sys, time
h, msgs = sys.argv[1], []
for spec in sys.argv[2:]:
    k, *o = spec.split(",")
    if k == "m":
        msgs.append({"type": "status", "subject": "Allowed: Bash", "sequence": int(o[0]), "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "payload": None}); continue
    flag = o[3] if k == "s" and len(o) > 3 else o[2] if k == "e" and len(o) > 2 else ""
    a = {"v": 1, "approvalId": o[0], "state": "open" if k == "e" else "answered", "worker": {"handle": "structworker_other" if flag == "other" else h, "dispatchId": "ctx_t281", "taskId": "task_t281"},
         "summary": {"title": "Allow Bash?", "tool": "Bash", "detail": json.dumps({"command": "git push origin t281", "description": "push"}), "reason": None},
         "allowedActions": ["deny"] if flag == "noallow" else [] if k == "s" else ["allow", "deny"]}
    if flag == "person": a["personOnly"] = True
    if k == "s": a["outcome"] = {"by": "coordinator", "decision": o[2], "reason": "x", "reasonDelivered": False}
    at = flag if k == "s" and flag else time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    msgs.append({"type": "escalation" if k == "e" else "status", "subject": "x", "sequence": int(o[1]), "created_at": at, "to_handle": "run:run_t281",
                 "payload": json.dumps({"taskId": "task_t281", "dispatchId": "ctx_t281", "handle": h, "approval": a})})
msgs.sort(key=lambda m: -m["sequence"])
print(json.dumps({"ok": True, "result": {"messages": msgs, "count": len(msgs)}}))' "$WH" "$@" > "$WD/inbox.json"; }
wnew() { pev "$WS" PermissionRequest Bash '{"command":"git push origin t281"}' ORCA_TERMINAL_HANDLE=$WH CLAUDE_CODE_ENTRYPOINT=cli; } # 新しい許可待ちの記録 (id が変わるので /history が知らせを読み直すのを待つ)
wap() { curl -s "$BW/history" | python3 -c "import json,sys; r=[e for e in json.load(sys.stdin) if e['session']==sys.argv[1] and e['perm']]; a=r[0]['perm'].get('approval') if r else 'no-row'; print(tuple(a.get(k) for k in ('dispatchId','approvalId','tool','detail','personOnly','more','answered')) if isinstance(a,dict) else a)" "$WH"; }
wpost() { curl -s -o "$TMP/wbody" -w '%{http_code}' -X POST -H "Origin: ${3:-$BW}" -H 'content-type: application/json' --data "{\"session\":\"$WH\",\"dispatchId\":\"$1\",\"approvalId\":\"$2\"}" "$BW/approve-worker"; }
wapn() { grep -c 'orchestration approve' "$WD/orca-calls"; }
OKAP='{"ok":true,"result":{"approvalId":"x","allowed":"Allow","reason":"queued"}}'
wlive; wl ctx_t200:done ctx_t281:dispatched; ib "e,$WA1,10" m,11; echo "$OKAP" > "$WD/approve.json"; wnew
check "t1 worker: 知らせがあり allow がある時、行の perm.approval に dispatchId・approvalId と Orca の中身が載る" "$(wap)" "('ctx_t281', '$WA1', 'Bash', 'git push origin t281', False, 0, None)"
: > "$WD/orca-calls"
check "t2 worker: 押すと 200、approve を 1 回、札の ID と run: の差出人で、env の ORCA_ は 0" "$(wpost ctx_t281 "$WA1") $(wapn) [$(grep 'orchestration approve' "$WD/orca-calls")]" "200 1 [orchestration approve --dispatch ctx_t281 --prompt $WA1 --reason Allowed by the user from rmv. --from run:run_t281 --json | ORCA_=0]"
: > "$WD/orca-calls"
check "t3 worker: dispatchId が食い違うと 409、approve 0 回" "$(wpost ctx_t999 "$WA1") $(grep -c '仕事が変わった' "$TMP/wbody") $(wapn)" "409 1 0"
check "t4 worker: 知らせの無い approvalId は 409、approve 0 回" "$(wpost ctx_t281 "$WA2") $(grep -c 'この許可が無い' "$TMP/wbody") $(wapn)" "409 1 0"
ib "e,$WA1,10" "s,$WA1,12,allow"
check "t5 worker: 答えの知らせがあると 409、approve 0 回" "$(wpost ctx_t281 "$WA1") $(grep -c 'もう答えが出ている' "$TMP/wbody") $(wapn)" "409 1 0"
ib "e,$WA1,10"
touch "$WD/fail-worker-list"; W6A="$(wpost ctx_t281 "$WA1")"; rm "$WD/fail-worker-list"
touch "$WD/fail-inbox"; W6B="$(wpost ctx_t281 "$WA1")"; rm "$WD/fail-inbox"
check "t6 worker: worker-list か inbox が失敗すると 503、approve 0 回" "$W6A $W6B $(wapn)" "503 503 0"
touch "$WD/slow-inbox"; W7="$(wpost ctx_t281 "$WA1")"; rm "$WD/slow-inbox"
check "t7 worker: inbox が時間切れなら 503、approve 0 回" "$W7 $(wapn)" "503 0"
ib "e,$WA1,10,person"; wnew
check "t8 worker: personOnly の知らせは行に personOnly が付き、押すと 409 で PC の Orca の案内、approve 0 回" "$(wap) $(wpost ctx_t281 "$WA1") $(grep -c 'PC の Orca で' "$TMP/wbody") $(wapn)" "('ctx_t281', '$WA1', 'Bash', 'git push origin t281', True, 0, None) 409 1 0"
ib "e,$WA1,10"
echo '{"ok":false,"error":{"code":"approval_requires_person","message":"Only a person can allow x, from Orca or the worker itself."}}' > "$WD/approve.json"
check "t9 worker: Orca の設定が OFF の断りは 409 と ON の案内" "$(wpost ctx_t281 "$WA1") $(grep -c 'を ON にすると rmv から押せる' "$TMP/wbody")" "409 1"
echo '{"ok":false,"error":{"code":"approval_requires_person","message":"The worker'"'"'s agent lets only a person approve x, so it stays with the user."}}' > "$WD/approve.json"
check "t10 worker: 人しか押せない断り (文の頭が違う) は 409 と PC の Orca の案内 (ON は勧めない)" "$(wpost ctx_t281 "$WA1") $(grep -c 'PC の Orca で' "$TMP/wbody") $(grep -c ' ON ' "$TMP/wbody")" "409 1 0"
echo "$OKAP" > "$WD/approve.json"; touch "$WD/slow-approve"
check "t11 worker: approve が時間切れなら 504" "$(wpost ctx_t281 "$WA1") $(grep -c '返事が来ない' "$TMP/wbody")" "504 1"
rm "$WD/slow-approve"; : > "$WD/orca-calls"
check "t12 worker: Origin が外なら 403、orca を 1 回も呼ばない" "$(wpost ctx_t281 "$WA1" https://evil.example) $(wc -l < "$WD/orca-calls" | tr -d ' ')" "403 0"
ib "e,$WA1,10" "e,$WA2,9"; wnew
check "t14 worker: 開いた許可が 2 件なら sequence の小さい方を札にし、more は 1" "$(wap)" "('ctx_t281', '$WA2', 'Bash', 'git push origin t281', False, 1, None)"
ib "e,$WA1,10,other"; : > "$WD/orca-calls"
check "t15 worker: 別の作業役の知らせ (handle が違う) なら 409、approve 0 回" "$(wpost ctx_t281 "$WA1") $(wapn)" "409 0"
ib "s,$WA1,12,allow,$(python3 -c 'import time; print(time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 2)))')"; wnew # 答えの時刻は 2 秒先にする (今の時刻だと、wnew が記録を作るまでに秒をまたいだ時に記録より前の答えになって落ちる)
check "t16 worker: 答えた後 (allow の答えと記録がある) は行の approval が answered" "$(wap)" "(None, None, None, None, None, None, True)"
ib "s,$WA1,12,allow,2020-01-01T00:00:00Z"; wnew
check "t16 worker: 記録より前の答え (前の許可の allow) は数えない" "$(wap)" "None"
ib "s,$WA1,12,deny"; wnew
check "t17 worker: Deny の後は answered を付けない" "$(wap)" "None"
rm -f "$WS/perm/$WH.json"; : > "$WD/orca-calls"; curl -s -o /dev/null "$BW/history"
check "t13 worker: 作業役の許可待ちの記録が無ければ /history で inbox を呼ばない" "$(grep -c 'orchestration inbox' "$WD/orca-calls")" "0"

echo "checked $N cases ($FAIL failed)"
[ "$FAIL" -eq 0 ]
