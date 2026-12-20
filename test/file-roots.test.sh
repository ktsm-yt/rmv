#!/usr/bin/env bash
# 名前・パスを受けて中身を返す口が、返事に出ていないファイルと置き場の外のファイルを返さない事 (rmv-b4u)。
# 本物の state・HOME・herdr・Orca は見ない (repo を一時 dir に写し、state・HOME・transcript も一時 dir。orca / herdr / ps は差し替え)。
#   (1) /file: 返事・返事待ちの依頼・latest.html・画像ギャラリー (/media) に出たパスは 200。出ていないパスは 404
#   (2) /file: 起動し直した後も、画像ギャラリーに出たパスを /media を取り直さずに出せる
#   (3) 置き場の外のファイル・置き場の一覧に無い名前は返さない (/file・/history/<name>・返事待ちの記録・ui/・一覧)
#   (4) /skills: 一覧の会話の cwd の skill だけを出す
#   (5) /file?thumb=1 (画像ギャラリーの縮小版、item 299): 初めは待たずに原寸を返して裏で短い辺 400px の png を作り、作り終えた後は縮小版を返す。2 回目は sips を呼ばない。守りは原寸と同じ (作る時も作り済みを返す時も)。
#       縮めない画像 (400px 以下・gif・1 億画素超) と、sips の失敗・時間切れの画像は原寸を返し、失敗・時間切れの画像は次の要求でまた試す。sips は偽物 (呼び出しを記録して本物に渡す) に差し替える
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
# (5) 縮小版を作る本物の画像 (1x1 の png を sips で引き伸ばす)。huge・slow・flaky は偽の sips が縦横の測定で巨大・時間切れ・1 回だけ失敗にする
python3 -c 'import base64,sys; open(sys.argv[1],"wb").write(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))' "$TMP/one.png"
mkdir -p "$H/th"
if command -v sips > /dev/null; then
sips -z 600 800 "$TMP/one.png" --out "$H/th/wide.png" >/dev/null; sips -s format jpeg -z 1000 500 "$TMP/one.png" --out "$H/th/tall.jpg" >/dev/null
sips -z 200 200 "$TMP/one.png" --out "$H/th/small.png" >/dev/null; sips -s format gif -z 600 800 "$TMP/one.png" --out "$H/th/anim.gif" >/dev/null
for f in huge slow flaky next gone; do cp "$H/th/wide.png" "$H/th/$f.png"; done
fi
MARK="$TMP/mark"; mkdir -p "$MARK"; SIPSLOG="$TMP/sips.log"; : > "$SIPSLOG"
cat > "$TMP/sips" <<EOF
#!/bin/bash
echo "\$*" >> "$SIPSLOG"
case "\$*" in
  -g*huge.png) printf '%s\n  pixelWidth: 20000\n  pixelHeight: 20000\n' "\${@: -1}"; exit 0 ;;
  -g*slow.png) [ -e "$MARK/slow" ] && { rm "$MARK/slow"; exec /bin/sleep 30; } ;;
  -g*flaky.png) [ -e "$MARK/flaky" ] && { rm "$MARK/flaky"; exit 1; } ;;
esac
exec /usr/bin/sips "\$@"
EOF
chmod +x "$TMP/sips"
SID=11111111-2222-4333-8444-555555555555
N=20261201T000000000000-aaaaaaaa
printf '返事の絵 %s。\nリンク [メモ](%s) と ![図](%s)\n別の %s と %s と %s\n' "$H/pics/shown.png" "$H/pics/linked.txt" "$H/pics/fig.svg" "$H/pics/pic.png" "$H/pics/hosts.png" "$H/pics/alias.png" > "$STATE/history/$N.md"
printf '{"cwd":"%s","ts":"2026-12-01T00:00:00+00:00","session_id":"%s","terminal":null}' "$TMP/repo-a" "$SID" > "$STATE/history/$N.json"
N2=20261201T000100000000-bbbbbbbb
printf '一覧の絵\n%s\n' "$H/th/wide.png" "$H/th/tall.jpg" "$H/th/small.png" "$H/th/anim.gif" "$H/th/huge.png" "$H/th/slow.png" "$H/th/flaky.png" "$H/th/next.png" > "$STATE/history/$N2.md"
printf '{"cwd":"%s","ts":"2026-12-01T00:01:00+00:00","session_id":"%s","terminal":null}' "$TMP/repo-a" "$SID" > "$STATE/history/$N2.json"
N3=20261201T000200000000-cccccccc
printf '後で消す返事 %s\n' "$H/th/gone.png" > "$STATE/history/$N3.md"
printf '{"cwd":"%s","ts":"2026-12-01T00:02:00+00:00","session_id":"%s","terminal":null}' "$TMP/repo-a" "$SID" > "$STATE/history/$N3.json"
# 返事待ちの依頼は hook (python) が書くので日本語は \uXXXX になる
python3 -c 'import json, sys; json.dump({"prompt": "依頼 " + sys.argv[1], "ts": "2026-12-01T00:00:00+00:00", "cwd": sys.argv[2]}, open(sys.argv[3], "w"))' "$H/pics/ask.png" "$TMP/repo-a" "$STATE/prompt/term_x.json"
printf '<p>%s</p>\n' "$H/pics/frag.html" > "$STATE/latest.html"
printf '{"type":"user","timestamp":"2026-12-01T00:00:00Z","message":{"content":"%s"}}\n' "$H/pics/tr.png" > "$PJ/p/$SID.jsonl"
ln -s "$OUT/secret.md" "$STATE/history/link.md"
ln -s "$OUT/p.json" "$STATE/prompt/linkp.json"
# /skills: 一覧の会話の cwd (repo-a) と、一覧に無い cwd (repo-b)
for r in repo-a repo-b; do mkdir -p "$TMP/$r/.claude/skills/s-$r"; printf -- '---\ndescription: desc-%s\n---\n' "$r" > "$TMP/$r/.claude/skills/s-$r/SKILL.md"; git -C "$TMP/$r" init -q; done

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
B="http://127.0.0.1:$PORT"
SV=""
start() {
  HOME="$H" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORIGINS= RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 \
    RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$PJ" RMV_OPEN_BIN=/usr/bin/false RMV_THUMB_SIPS="$TMP/sips" bun "$R/server.ts" >>"$TMP/server.log" 2>&1 &
  SV=$!
  for _ in $(seq 1 100); do curl -sf "$B/history" >/dev/null 2>&1 && return; sleep 0.1; done
  echo "server が起動しない"; cat "$TMP/server.log"; exit 1
}
stop() { [ -n "$SV" ] && { kill "$SV" 2>/dev/null; wait "$SV" 2>/dev/null; }; SV=""; } # 起動していない時と、止めた後の 2 回目は何も止めない
trap stop EXIT
file() { code "$B/file?p=$(enc "$1")"; }
thumb() { code "$B/file?p=$(enc "$1")&thumb=1"; }
# thumb=1 の応答の形: png は縦横 (IHDR)、それ以外は content-type
shape() { local g; g="$(mktemp "$TMP/got.XXXX")"; curl -s "$B/file?p=$(enc "$1")&thumb=1" -o "$g" -w '%{content_type}' > "$g.ct"; python3 -c 'import struct, sys; b = open(sys.argv[1], "rb").read(); print("%dx%d" % struct.unpack(">II", b[16:24]) if b[:4] == b"\x89PNG" else open(sys.argv[2]).read())' "$g" "$g.ct"; }
calls() { grep -c -- "$1.*$2" "$SIPSLOG"; } # calls <-g|--resample> <名前>: 偽の sips が呼ばれた回数
# 裏で作り終えるのを待つ (最大 15 秒): until_shape <パス> <待つ形> / until_calls <-g|--resample> <名前> <回数>
until_shape() { local w; for _ in $(seq 1 75); do w="$(shape "$1")"; [ "$w" = "$2" ] && break; sleep 0.2; done; echo "$w"; }
until_calls() { for _ in $(seq 1 75); do [ "$(calls "$1" "$2")" = "$3" ] && break; sleep 0.2; done; calls "$1" "$2"; }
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

# (3) 置き場の外・一覧に無い名前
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

finish() { stop; trap - EXIT; find "$TMP" -depth -delete; echo "$CASES 件中 FAIL $FAIL"; [ "$FAIL" = 0 ]; }
command -v sips > /dev/null || { echo "skip (5) 縮小版 (sips が無い。sips の無い OS で原寸を返す事は wsl.test.sh)"; finish; exit; }

# (5) /file?thumb=1。縮小版は裏で作るので、初めて頼んだ時は原寸が返り、作り終えた後に頼むと縮小版が返る
T0=$SECONDS
check "(5) 縮小版がまだ無い: 待たずに原寸" "$(shape "$H/th/wide.png") $(( SECONDS - T0 < 5 ))" "800x600 1"
check "(5) 横長の png: 作り終えたら短い辺 400 の縮小版" "$(until_shape "$H/th/wide.png" 533x400)" 533x400
shape "$H/th/tall.jpg" >/dev/null
check "(5) 縦長の jpg: 短い辺 400 の png" "$(until_shape "$H/th/tall.jpg" 400x800)" 400x800
check "(5) 作り済みを 2 回目に頼む: sips を呼ばない" "$(shape "$H/th/wide.png") $(calls -g wide.png)/$(calls --resample wide.png)" "533x400 1/1"
check "(5) thumb なしは原寸" "$(curl -s "$B/file?p=$(enc "$H/th/wide.png")" | python3 -c 'import sys; b = sys.stdin.buffer.read(); print(int.from_bytes(b[16:20], "big"))')" 800
check "(5) 400px 以下は原寸" "$(shape "$H/th/small.png") $(until_calls -g small.png 1)" "200x200 1"
check "(5) 400px 以下を 2 回目に頼む: 縦横を測り直さない" "$(shape "$H/th/small.png") $(calls -g small.png)" "200x200 1"
check "(5) gif は縮めず原寸の gif" "$(shape "$H/th/anim.gif") $(calls '' anim.gif)" "image/gif 0"
check "(5) 1 億画素超は原寸" "$(shape "$H/th/huge.png") $(until_calls -g huge.png 1)" "800x600 1"
check "(5) 1 億画素超は 2 回目も原寸・縮める sips を呼ばない" "$(shape "$H/th/huge.png") $(calls -g huge.png) $(calls --resample huge.png)" "800x600 1 0"
touch "$MARK/flaky"
check "(5) 縦横の測定に 1 回失敗した画像も、次の要求でまた試して縮小版" "$(shape "$H/th/flaky.png") $(until_shape "$H/th/flaky.png" 533x400) $(calls -g flaky.png)" "800x600 533x400 2"
touch "$MARK/slow"
T0=$SECONDS
check "(5) 時間切れになる画像も待たずに原寸" "$(shape "$H/th/slow.png") $(shape "$H/th/next.png") $(( SECONDS - T0 < 5 ))" "800x600 800x600 1"
check "(5) 時間切れの画像の後ろに並んだ別の画像は縮小版になる" "$(until_shape "$H/th/next.png" 533x400) $(( SECONDS - T0 >= 9 ))" "533x400 1"
check "(5) 時間切れの画像は次の要求でまた試し縮小版" "$(shape "$H/th/slow.png") $(until_shape "$H/th/slow.png" 533x400) $(calls -g slow.png)" "800x600 533x400 2"
check "(5) 守り: 返事に出ていないパスは thumb でも 404" "$(thumb "$H/th/nowhere.png")" 404
check "(5) 守り: 置き場の外は thumb でも 403" "$(thumb /etc/x.png)" 403
check "(5) 守り: symlink の先が置き場の外なら thumb でも 404" "$(thumb "$H/pics/hosts.png")" 404
shape "$H/th/gone.png" >/dev/null
check "(5) 一覧に出た gone.png: 縮小版を作る" "$(until_shape "$H/th/gone.png" 533x400)" 533x400
stop
rm "$STATE/history/$N3.md" "$STATE/history/$N3.json"
start
check "(5) 起動し直した後も作り済みを返す" "$(shape "$H/th/wide.png") $(calls -g wide.png)" "533x400 1"
check "(5) 守り: 返事から消えたパスは、縮小版が残っていても 404" "$(thumb "$H/th/gone.png") $(ls "$STATE/thumb" | grep -c .)" "404 6"

finish
