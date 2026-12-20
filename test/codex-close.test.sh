#!/usr/bin/env bash
# Codex の返事の行を /exit で閉じる (item 555 例 1・2・4) の server 側。本物の Codex には送らない: codex は stub で、呼ばれた argv を $TMP/ccalls に記録するだけ。state は一時領域。
# 実行: bash test/codex-close.test.sh   (bun と python3 が要る)。RMV_SERVER=<path> で server を差し替えられる (壊した写しに当てる negative control 用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
TMP="$(mktemp -d)"
STATE="$TMP/state"; mkdir -p "$STATE/history" "$TMP/codex-home"
DB="$TMP/codex-home/state_5.sqlite"
N=0
FAIL=0
check() { N=$((N + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }
port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])'; }

CA=01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c # Codex の会話 A (返事 2 つ)
CB=01a1edc0-bb13-7693-b3c6-e47822af640c # Codex の会話 B
CC=01a26f7d-0000-7000-8000-00000000000c # Codex の側で archived の会話 C
TS="$(python3 -c 'from datetime import datetime, timedelta, timezone; print((datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat())')"
# put <名前> <sid> → history に Codex の返事 1 件
put() { echo "返事" > "$STATE/history/$1.md"; printf '{"cwd":"/x/a","session_id":"%s","ts":"%s","terminal":null,"herdr_pane":null,"agent_kind":"codex"}' "$2" "$TS" > "$STATE/history/$1.json"; }
# 名前の形は 2 つを混ぜる: 今の hook の形 (<時刻>-<sid>-<乱数>) と、sid の頭 8 字だけの形 (test/codex-chat.test.sh の形)
NA1="20261118T100000000001-$CA-0f0f.md"; put "${NA1%.md}" "$CA"
NA2="20261118T100001000002-01a1edc0.md"; put "${NA2%.md}" "$CA"
NB="20261118T100002000003-$CB-0f0f.md"; put "${NB%.md}" "$CB"
NC="20261118T100003000004-$CC-0f0f.md"; put "${NC%.md}" "$CC"

# codex: argv を 1 行に | 区切りで記録。$TMP/cerr があればその中身を stderr に出して exit 1
cat > "$TMP/codex" <<STUB
#!/usr/bin/env bash
printf '%s|' "\$@" >> "$TMP/ccalls"; echo >> "$TMP/ccalls"
if [ -f "$TMP/cerr" ]; then cat "$TMP/cerr" >&2; exit 1; fi
echo "Queued message q1 for thread \$3."
STUB
chmod +x "$TMP/codex"

P="$(port)"
OWN="http://127.0.0.1:$P"
start() {
  CODEX_HOME="$TMP/codex-home" RMV_LIVE_TTL_MS=0 RMV_STATE_DIR="$STATE" RMV_PORT="$P" RMV_ORIGINS= RMV_CODEX_BIN="$TMP/codex" RMV_ORCA_BIN=/usr/bin/false RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_SESSIONS_DIR="$TMP/sessions" RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false RMV_OPEN_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" bun run "$SERVER" >> "$TMP/server.log" 2>&1 &
  S=$!
  for _ in $(seq 50); do curl -s -o /dev/null "$OWN/history" && break; sleep 0.1; done
}
start
trap 'kill $S 2>/dev/null' EXIT
post() { curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "Origin: $OWN" -H 'content-type: application/json' --data "$2" "$OWN$1"; }
calls() { cat "$TMP/ccalls" 2>/dev/null; }
# row <名前> → /history のその行の "can.alive live"
row() { curl -s "$OWN/history" | python3 -c 'import json,sys; e=[x for x in json.load(sys.stdin) if x["name"]==sys.argv[1]][0]; print(e["can"]["alive"], e["live"])' "$1"; }
archived() { curl -s "$OWN/history" | python3 -c 'import json,sys; print(next(x for x in json.load(sys.stdin) if x["name"]==sys.argv[1]).get("archived", False))' "$1"; }
closed() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], "-"))' "$STATE/codex-closed.json" "$1" 2>/dev/null || echo "-"; }
files() { ls "$STATE/history" | wc -l | tr -d ' '; }
: > "$TMP/ccalls"

check "前: 閉じる前は Codex の返事の行の can.alive が偽 (終了扱いにしない)" "$(row "$NA2")" "False False"
# --- 例 1: 古い返事の行へ /exit → その会話の一番新しい返事まで閉じる。Codex には何も送らない ---
check "例1 断り: 画像付きの /exit は 400 で印を書かない" "$(post /send '{"name":"'"$NA1"'","text":"/exit","images":["'"$STATE"'/paste/1-0123abcd.png"]}') $(closed "$CA")" "400 -"
check "例1 断り: 合わない livePane 付きの /exit は 409 で印を書かない" "$(post /send '{"name":"'"$NA1"'","text":"/exit","livePane":"codex-pane-wF-pA-term_a.md"}') $(closed "$CA")" "409 -"
before="$(files)"
check "例1: 古い方の返事へ /exit → 200・via closed" "$(post /send '{"name":"'"$NA1"'","text":" /exit\n"}') $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["via"])' "$TMP/body")" "200 closed"
check "例1: codex (queue) を呼ばない" "[$(calls)]" "[]"
check "例1: 印は記録の session_id で引いた一番新しい返事 (頭 8 字の名前の記録)" "$(closed "$CA")" "$NA2"
check "例1: 一番新しい行が can.alive 真・live 偽 (終了扱い)" "$(row "$NA2")" "True False"
check "例1: 記録 (state/history) は消さない" "$(files)" "$before"
check "例1: send.jsonl に codexClose の 1 行" "$(grep -c '"codexClose":true' "$STATE/send.jsonl")" 1
check "例1: 別の会話 B の行は閉じない" "$(row "$NB")" "False False"
check "例1: クイックボタンの reset 付きの /exit も同じに閉じる" "$(post /send '{"name":"'"$NB"'","text":"/exit","reset":true}') $(closed "$CB") [$(calls)]" "200 $NB []"
kill $S 2>/dev/null; wait $S 2>/dev/null; start
check "例1: 起動し直しても閉じたまま (state/codex-closed.json から読む)" "$(row "$NA2") $(row "$NB")" "True False True False"

# --- 例 2: 閉じた会話に新しい返事が届くと行が戻る ---
NA3="20261118T100009000009-$CA-0f0f.md"; put "${NA3%.md}" "$CA"
check "例2: 新しい返事の行は can.alive 偽に戻る (印は消さない)" "$(row "$NA3") $(closed "$CA")" "False False $NA2"

# --- Codex 自身のアーカイブと解除を、動いている間に取り直す ---
check "Codex DB なし: 元の判定で一覧を返す" "$(row "$NC")" "False False"
sqlite3 "$DB" "PRAGMA journal_mode=WAL; CREATE TABLE threads(id TEXT PRIMARY KEY, archived INTEGER NOT NULL); INSERT INTO threads VALUES ('$CA', 1), ('$CC', 1);" >/dev/null
check "アーカイブ: 手動で閉じていない会話も終了扱いになり、履歴には残る" "$(row "$NC") $(archived "$NC") $(closed "$CC")" "True False True -"
check "アーカイブ: 手動で閉じた後の新しい返事も終了扱い" "$(row "$NA3") $(archived "$NA3")" "True False True"
# Codex を全部閉じた後の形 (-wal と -shm が無い)。macOS 付属の sqlite3 は 2 つを残すので、書き込みを本体に移してから消す
sqlite3 "$DB" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null; rm -f "$DB-wal" "$DB-shm"
check "アーカイブ: Codex が閉じていて -wal が無くても終了扱いのまま、DB の横にファイルを作らない" "$(row "$NC") $(archived "$NC") $(ls "$TMP/codex-home" | tr '\n' ' ')" "True False True state_5.sqlite "
sqlite3 "$DB" "UPDATE threads SET archived = 0;"
check "解除: 再起動なしで会話が戻る" "$(row "$NC") $(archived "$NC")" "False False False"
check "解除: rmv の /exit の印は保たれる" "$(row "$NA2") $(archived "$NA2") $(closed "$CA")" "True False False $NA2"
sqlite3 "$DB" "DROP TABLE threads;"
check "Codex DB のスキーマ違い: 元の判定で一覧を返す" "$(row "$NC") $(row "$NA2")" "False False True False"

# --- state に書けない時: 500 で閉じず、塞ぎを外してもう一度送ると閉じる ---
mkdir "$STATE/codex-closed.json.tmp"
check "書けない: 500 で行は閉じない" "$(post /send '{"name":"'"$NA3"'","text":"/exit"}') $(row "$NA3") $(closed "$CA")" "500 False False $NA2"
rmdir "$STATE/codex-closed.json.tmp"
check "書けない: 塞ぎを外して送り直すと閉じる" "$(post /send '{"name":"'"$NA3"'","text":"/exit"}') $(row "$NA3") $(closed "$CA")" "200 True False $NA3"

# --- herdr の pane の行の /exit は閉じない ---
check "pane の行: /exit は 400 (rmv から閉じない)" "$(post /send '{"name":"codex-pane-wF-pA-term_a.md","text":"/exit"}') $(grep -c 'rmv から閉じません' "$TMP/body") [$(calls)]" "400 1 []"

# --- 例 4: archived の会話へ文を送ると、長い英語の代わりに例の文 ---
printf 'Error: failed to queue session message: thread/queue/add failed: session %s is archived. Run `codex unarchive %s` to unarchive it first. (code -32600)\n' "$CC" "$CC" > "$TMP/cerr"
check "例4: archived は 409 と例の文" "$(post /send '{"name":"'"$NC"'","text":"続き"}') $(cat "$TMP/body")" "409 この Codex の会話は終わっています。/exit で行を閉じられます"
echo "thread not found" > "$TMP/cerr"
check "例4: ほかの失敗は今の『codex queue exit 1: …』のまま" "$(post /send '{"name":"'"$NC"'","text":"続き"}') $(cat "$TMP/body")" "502 codex queue exit 1: thread not found"
rm -f "$TMP/cerr"

kill $S 2>/dev/null; wait $S 2>/dev/null
rm -rf "$TMP"
echo "checked $N cases ($FAIL failed)"
[ "$FAIL" = 0 ]
