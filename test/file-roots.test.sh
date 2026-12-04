#!/usr/bin/env bash
# 名前・パスを受けて中身を返す口が、返事に出ていないファイルと置き場の外のファイルを返さない事 (rmv-b4u)。
# 本物の state・HOME・herdr・Orca は見ない (repo を一時 dir に写し、state・HOME・transcript も一時 dir。orca / herdr / ps は差し替え)。
#   (1) /file: 返事・返事待ちの依頼・latest.html・右下の一覧 (/media) に出たパスは 200。出ていないパスは 404
#   (2) /file: 起動し直した後も、右下の一覧に出たパスを /media を取り直さずに出せる
#   (3) 置き場の外のファイル・置き場の一覧に無い名前は返さない (/file・/history/<name>・返事待ちの記録・ui/・一覧)
#   (4) /skills: 一覧の会話の cwd の skill だけを出す
# 実行: bash test/file-roots.test.sh   (bun / curl / python3 / git が要る)。RMV_SERVER=<path> で server.ts を差し替えられる (直す前の版に当てる対照用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
R="$TMP/repo"; STATE="$TMP/state"; H="$TMP/home"; OUT="$TMP/outside"; PJ="$TMP/projects"
mkdir -p "$R/ui" "$STATE/history" "$STATE/prompt" "$H/pics" "$OUT/ui" "$OUT/hist" "$PJ/p"
cp "$A"/*.ts "$A/index.html" "$R/"; cp "$A"/ui/* "$R/ui/"; [ -n "${RMV_SERVER:-}" ] && cp "$RMV_SERVER" "$R/server.ts"
FAIL=0; CASES=0
check() { CASES=$((CASES + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
enc() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"; }

# 返事に出すファイルと出さないファイル (中身はどれも 1 行)
for f in shown.png linked.txt fig.svg ask.png frag.html tr.png hidden.json pic.png; do echo "$f" > "$H/pics/$f"; done
echo hidden > "$OUT/secret.md"; echo '{"prompt":"outside","ts":"t"}' > "$OUT/p.json"; echo part > "$OUT/ui/evil.js"; echo hist > "$OUT/hist/x.md"
ln -s /etc/hosts "$H/pics/hosts.png"
echo "<p>page</p>" > "$H/pics/page.html"; ln -s page.html "$H/pics/alias.png"
SID=11111111-2222-4333-8444-555555555555
N=20261201T000000000000-aaaaaaaa
printf '返事の絵 %s。\nリンク [メモ](%s) と ![図](%s)\n別の %s と %s と %s\n' "$H/pics/shown.png" "$H/pics/linked.txt" "$H/pics/fig.svg" "$H/pics/pic.png" "$H/pics/hosts.png" "$H/pics/alias.png" > "$STATE/history/$N.md"
printf '{"cwd":"%s","ts":"2026-12-01T00:00:00+00:00","session_id":"%s","terminal":null}' "$TMP/repo-a" "$SID" > "$STATE/history/$N.json"
# 返事待ちの依頼は hook (python) が書くので日本語は \uXXXX になる
python3 -c 'import json, sys; json.dump({"prompt": "依頼 " + sys.argv[1], "ts": "2026-12-01T00:00:00+00:00", "cwd": sys.argv[2]}, open(sys.argv[3], "w"))' "$H/pics/ask.png" "$TMP/repo-a" "$STATE/prompt/term_x.json"
printf '<p>%s</p>\n' "$H/pics/frag.html" > "$STATE/latest.html"
printf '{"type":"user","timestamp":"2026-12-01T00:00:00Z","message":{"content":"%s"}}\n' "$H/pics/tr.png" > "$PJ/p/$SID.jsonl"
ln -s "$OUT/secret.md" "$STATE/history/link.md"
ln -s "$OUT/p.json" "$STATE/prompt/linkp.json"
# /skills: 一覧の会話の cwd (repo-a) と、ほかの repo (repo-b)
for r in repo-a repo-b; do mkdir -p "$TMP/$r/.claude/skills/s-$r"; printf -- '---\ndescription: desc-%s\n---\n' "$r" > "$TMP/$r/.claude/skills/s-$r/SKILL.md"; git -C "$TMP/$r" init -q; done

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
B="http://127.0.0.1:$PORT"
SV=""
start() {
  HOME="$H" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORIGINS= RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 \
    RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$PJ" RMV_OPEN_BIN=/usr/bin/false bun "$R/server.ts" >>"$TMP/server.log" 2>&1 &
  SV=$!
  for _ in $(seq 1 100); do curl -sf "$B/history" >/dev/null 2>&1 && return; sleep 0.1; done
  echo "server が起動しない"; cat "$TMP/server.log"; exit 1
}
stop() { kill "$SV" 2>/dev/null; wait "$SV" 2>/dev/null; }
trap stop EXIT
file() { code "$B/file?p=$(enc "$1")"; }
start

# (1) 出たパスは 200、出ていないパスは 404
for f in shown.png linked.txt fig.svg pic.png ask.png frag.html; do check "(1) 返事に出た $f: 200" "$(file "$H/pics/$f")" 200; done
curl -s "$B/media?name=$N.md" > "$TMP/media.json"
check "(1) 右下の一覧に出す transcript の絵: /media に載る" "$(grep -c 'tr.png' "$TMP/media.json")" 1
check "(1) 右下の一覧に出した tr.png: 200" "$(file "$H/pics/tr.png")" 200
check "(1) 型は頼まれた名前で決める" "$(curl -s -o /dev/null -w '%{content_type}' "$B/file?p=$(enc "$H/pics/alias.png")")" image/png
check "(1) 返事に出ていない hidden.json: 404" "$(file "$H/pics/hidden.json")" 404
check "(1) 返事に出たパスの続きの名前: 404" "$(file "$H/pics/pic.png.json")" 404

# (2) 起動し直した後、/media を取り直さずに
stop; start
check "(2) 起動し直した後の tr.png: 200" "$(file "$H/pics/tr.png")" 200
check "(2) 起動し直した後の shown.png: 200" "$(file "$H/pics/shown.png")" 200

# (3) symlink と大文字小文字
check "(3) /file 置き場の外 a: 404" "$(file "$H/pics/hosts.png")" 404
check "(3) /file 返事に出ていない b: 404" "$(file "$H/pics/PIC.png")" 404
check "(3) /history/<name> 置き場の外 a: 404" "$(code "$B/history/link.md")" 404
check "(3) /history/<name> 一覧に無い名前 b: 404" "$(code "$B/history/${N%aaaaaaaa}AAAAAAAA.md")" 404
check "(3) /history/<name> 普通の返事: 200" "$(code "$B/history/$N.md")" 200
check "(3) 返事待ちの記録 置き場の外: 404" "$(code "$B/history/asking-linkp.md")" 404
check "(3) 返事待ちの記録: 200" "$(code "$B/history/asking-term_x.md")" 200
check "(3) 一覧に置き場の外の返事を出さない" "$(curl -s "$B/history" | grep -c 'link.md')" 0
mv "$R/ui" "$R/ui.real"; ln -s "$OUT/ui" "$R/ui"
check "(3) /ui/<name> 置き場の外 c: 404" "$(code "$B/ui/evil.js")" 404
rm "$R/ui"; mv "$R/ui.real" "$R/ui"
mv "$STATE/history" "$STATE/history.real"; ln -s "$OUT/hist" "$STATE/history"
check "(3) /history/<name> 置き場の外 c: 404" "$(code "$B/history/x.md")" 404
rm "$STATE/history"; mv "$STATE/history.real" "$STATE/history"

# (4) /skills
check "(4) 一覧の会話の cwd の skill を出す" "$(curl -s "$B/skills?cwd=$(enc "$TMP/repo-a")" | grep -c 'desc-repo-a')" 1
check "(4) 一覧に無い cwd の skill は出さない" "$(curl -s "$B/skills?cwd=$(enc "$TMP/repo-b")" | grep -c 'desc-repo-b')" 0

stop; trap - EXIT
find "$TMP" -depth -delete
echo "$CASES 件中 FAIL $FAIL"
[ "$FAIL" = 0 ]
