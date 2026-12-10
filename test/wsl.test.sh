#!/usr/bin/env bash
# Mac の外 (WSL と、ただの Linux) の道の確認。Mac の道の確認は akapen.test.sh。
# どの OS で流しても同じ道を見る: RMV_PLATFORM で wsl / linux / darwin の rmv を 1 つずつ起こす。explorer.exe・メモ帳・wslpath・orca・osascript は stub で、本物の端末・Windows・クリップボードには触れない。
#   (1) WSL の /open: Windows が実行しうる型が explorer.exe (既定アプリ) に渡らない。メモ帳が閉じられるのを待たない
#   (2) ただの Linux の /open は理由を付けて 501
#   (3) 貼った画像: 縮めず、クリップボードに載せず、パスを本文の末尾に足して送る。画像ギャラリー (/media) に出る。縮小版は原寸で代える
#   (4) /mnt/c/Users/ を開けるのは WSL だけ
# 実行: bash test/wsl.test.sh   (bun / curl / python3 が要る)。RMV_SERVER=<path> で server.ts を差し替えられる (直す前の版に当てる対照用)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
SERVER="${RMV_SERVER:-$A/server.ts}"
# TMPDIR の無い Linux では $HOME の下に置く: /home の下のパスが /media と /file に出る事も一緒に見る
D="${TMPDIR:-$HOME}"; TMP="$(mktemp -d "${D%/}/rmv-wsl.XXXXXX")"
H="$TMP/home"; F="$H/files"; mkdir -p "$F" "$TMP/bin" "$TMP/projects/p"
FAIL=0; CASES=0
check() { CASES=$((CASES + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }

# explorer.exe は開けても exit 1 (本物と同じ)。$TMP/boom があれば理由を書いて落ちる。メモ帳は $TMP/hold があれば 20 秒閉じない
cat > "$TMP/bin/wslpath" <<'EOF'
#!/usr/bin/env bash
printf '%s%s\n' '\\wsl.localhost\U' "${2//\//\\}"
EOF
cat > "$TMP/explorer" <<EOF
#!/usr/bin/env bash
[ -e "$TMP/boom" ] && echo "interop boom" >&2
{ printf '%s|' "\$@"; echo; } >> "$TMP/explorer.log"; exit 1
EOF
cat > "$TMP/notepad" <<EOF
#!/usr/bin/env bash
{ printf '%s|' "\$@"; echo; } >> "$TMP/notepad.log"; [ -e "$TMP/hold" ] && exec sleep 20; exit 0
EOF
printf '#!/usr/bin/env bash\necho "$*" >> "%s/osa.log"\n' "$TMP" > "$TMP/osascript"
cat > "$TMP/orca" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2" = "terminal list" ] && { echo '{"ok":true,"result":{"terminals":[{"handle":"term_a","worktreePath":"/x","lastOutputAt":1,"connected":true,"writable":true}]}}'; exit 0; }
[ "\$1 \$2" = "terminal send" ] && { printf '%s\n' "\$6" >> "$TMP/typed"; echo '{"ok":true}'; exit 0; }
exit 1
EOF
chmod +x "$TMP/bin/wslpath" "$TMP/explorer" "$TMP/notepad" "$TMP/osascript" "$TMP/orca"

PIDS=()
cleanup() { [ ${#PIDS[@]} -gt 0 ] && kill "${PIDS[@]}" 2>/dev/null; }
trap cleanup EXIT
# serve <platform>: その道の rmv を起こし、BASE と STATE をそこへ向ける。STATE は HOME の下 (本物の置き場と同じ。/file と /media は HOME の外を返さない)
serve() {
  STATE="$H/state-$1"; mkdir -p "$STATE/history"
  local port; port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
  BASE="http://127.0.0.1:$port"
  PATH="$TMP/bin:$PATH" HOME="$H" RMV_PLATFORM="$1" RMV_STATE_DIR="$STATE" RMV_PORT="$port" RMV_ORIGINS= RMV_ENTER_WAIT_MS=100 RMV_LIVE_TTL_MS=0 RMV_OPEN_BIN="$TMP/explorer" RMV_EDITOR_APP="$TMP/notepad" \
    RMV_THUMB_SIPS="$TMP/no-sips" RMV_ORCA_BIN="$TMP/orca" RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_OSASCRIPT_BIN="$TMP/osascript" RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
    RMV_PROJECTS_DIR="$TMP/projects" RMV_CC_SETTINGS="$TMP/none.json" RMV_SESSIONS_DIR="$TMP/none" bun run "$SERVER" > "$TMP/server-$1.log" 2>&1 &
  PIDS+=($!)
  for _ in $(seq 100); do curl -sf -o /dev/null "$BASE/history" && return; sleep 0.1; done
  echo "server ($1) が起動しない"; cat "$TMP/server-$1.log"; exit 1
}
# 応答の status。本文は $TMP/body
post() { curl -s -m 10 -o "$TMP/body" -w '%{http_code}' -X POST -H "Origin: $BASE" -H 'content-type: application/json' --data "$2" "$BASE$1"; }
opn() { post /open "$(python3 -c 'import json,sys; print(json.dumps({"p": sys.argv[1], "reveal": len(sys.argv) > 2}))' "$@")"; }
get() { curl -s -o "$TMP/body" -w '%{http_code}' -G --data-urlencode "p=$2" "$BASE$1"; }
win() { printf '%s%s' '\\wsl.localhost\U' "${1//\//\\}"; } # stub の wslpath が返す形
logs() { cat "$TMP/explorer.log" 2>/dev/null; echo "--"; cat "$TMP/notepad.log" 2>/dev/null; }
clear_logs() { : > "$TMP/explorer.log"; : > "$TMP/notepad.log"; }

# ---- (1) WSL の /open
serve wsl
clear_logs
DANGER="bat cmd ps1 psm1 psd1 ps1xml vbs vbe js jse wsf wsh hta msi msp mst reg scr com pif exe lnk url cpl jar inf gadget application appref-ms msc scf chm py pyw rb pl ahk sh settingcontent-ms library-ms search-ms diagcab website rdp xll docm xlsm iqy slk html svg ts"
n=0; bad=""
for e in $DANGER BAT Js 'bat.' 'bat ' 'md.lnk' 'md.'; do
  n=$((n + 1)); echo 'echo hi' > "$F/t.$e"; c="$(opn "$F/t.$e")"
  [ "$c" = 200 ] && grep -qxF "$(win "$F/t.$e")|" "$TMP/notepad.log" || bad="$bad $e($c)"
done
check "(1) 実行されうる型のテキスト $n 種: メモ帳で開く" "$bad" ""
echo 'all: ' > "$F/Makefile"; printf '#!/bin/sh\n' > "$F/shebang.md"
check "(1) 拡張子なし・#! 始まりの .md: メモ帳で開く" "$(opn "$F/Makefile") $(opn "$F/shebang.md") $(tail -n2 "$TMP/notepad.log" | tr -d '\n')" "200 200 $(win "$F/Makefile")|$(win "$F/shebang.md")|"
printf 'MZ\0\0' > "$F/b.bin"; before="$(logs)"; bad=""
for e in $DANGER bin; do printf 'MZ\0\0' > "$F/b.$e"; c="$(opn "$F/b.$e")"; [ "$c" = 403 ] || bad="$bad $e($c)"; done
check "(1) 同じ型のバイナリと .bin: 403 で何も呼ばない" "$bad$([ "$(logs)" = "$before" ] || echo called)" ""
check "(1) ここまで explorer.exe に渡した物" "$(cat "$TMP/explorer.log")" ""

echo '# hi' > "$F/n.md"; printf 'PK\0\0' > "$F/x y.docx"; chmod 777 "$F/x y.docx"
check "(1) .md: explorer.exe に Windows のパスだけ渡す。exit 1 でも 200" "$(opn "$F/n.md") $(cat "$TMP/explorer.log")" "200 $(win "$F/n.md")|"
check "(1) 実行ビットの付いた .docx (/mnt/c の見え方): explorer.exe で開く" "$(opn "$F/x y.docx") $(tail -n1 "$TMP/explorer.log")" "200 $(win "$F/x y.docx")|"
check "(1) フォルダで見せる: /select, を付ける。バイナリでも 200" "$(opn "$F/b.exe" reveal) $(tail -n1 "$TMP/explorer.log")" "200 /select,|$(win "$F/b.exe")|"
echo x > "$F/a,b.md"; echo x > "$F/a,b.bat"; before="$(cat "$TMP/explorer.log")"
check "(1) 名前に , : explorer.exe には渡さず 403 (開く・フォルダで見せる)。メモ帳には渡す" "$(opn "$F/a,b.md") $(opn "$F/a,b.md" reveal) $(opn "$F/a,b.bat") $([ "$(cat "$TMP/explorer.log")" = "$before" ] && echo untouched)" "403 403 200 untouched"
touch "$TMP/hold"; t0=$SECONDS
check "(1) メモ帳が閉じられるのを待たずに返す" "$(opn "$F/t.bat") $((SECONDS - t0 < 8))" "200 1"; rm "$TMP/hold"
touch "$TMP/boom"; check "(1) 理由を書いて落ちた時は 500 と理由" "$(opn "$F/n.md") $(cat "$TMP/body")" "500 interop boom"; rm "$TMP/boom"
before="$(logs)"
check "(1) 別 Origin は 403・無いファイルは 404 で何も呼ばない" "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Origin: https://evil.example' --data "{\"p\":\"$F/n.md\"}" "$BASE/open") $(opn "$F/none.md") $([ "$(logs)" = "$before" ] && echo untouched)" "403 404 untouched"
check "(4) WSL: /mnt/c/Users/ は置き場の中 (無いので 404)、/mnt/c/Windows/ は外 (403)" "$(get /file /mnt/c/Users/u/a.png) $(opn /mnt/c/Users/u/none.md) $(get /file /mnt/c/Windows/a.png) $(opn /mnt/c/Windows/win.ini)" "404 404 403 403"
check "(1) 画面に、/home と /mnt もリンクにする印を付ける" "$(curl -s "$BASE/" | grep -c '<html data-linux ')" 1

# ---- (2)(3) ただの Linux
serve linux
before="$(logs)"
check "(2) /open: 501 と理由で何も呼ばない" "$(opn "$F/n.md") $(grep -c 'Mac と WSL だけ' "$TMP/body") $(opn "$F/n.md" reveal) $([ "$(logs)" = "$before" ] && echo untouched)" "501 1 501 untouched"
check "(4) ただの Linux: /mnt/c/Users/ は 403" "$(get /file /mnt/c/Users/u/a.png)" 403
SID=11111111-2222-4333-8444-555555555555; N=20261210T000000000000-aaaaaaaa
printf '{"cwd":"/x","ts":"2026-12-10T00:00:00+00:00","session_id":"%s","terminal":"term_a"}' "$SID" > "$STATE/history/$N.json"
echo 返事 > "$STATE/history/$N.md"
python3 -c 'import sys,zlib,struct
w,h=3000,900; c=lambda t,d: struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d))
sys.stdout.buffer.write(b"\x89PNG\r\n\x1a\n"+c(b"IHDR",struct.pack(">IIBBBBB",w,h,8,0,0,0,0))+c(b"IDAT",zlib.compress((b"\0"+b"\x80"*w)*h))+c(b"IEND",b""))' > "$TMP/big.png"
check "(3) 3000px の png を貼る: 200" "$(curl -s -o "$TMP/body" -w '%{http_code}' -X POST -H "Origin: $BASE" -H 'content-type: image/png' --data-binary "@$TMP/big.png" "$BASE/paste")" 200
PIC="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["path"])' "$TMP/body")"
check "(3) 縮めずそのまま置く" "$(cmp -s "$PIC" "$TMP/big.png" && echo same || echo diff)" same
: > "$TMP/typed"
check "(3) 画像と本文を送る: 200" "$(post /send "{\"name\":\"$N.md\",\"text\":\"これ見て\",\"images\":[\"$PIC\"],\"focus\":false}")" 200
check "(3) 打つのは本文 + 画像のパス + Enter だけ (Ctrl+V も osascript も無い)" "$(tr '\r\026' 'RV' < "$TMP/typed" | tr '\n' '|') $([ -e "$TMP/osa.log" ] && echo osa || echo no-osa)" "これ見て|$PIC|R| no-osa"
check "(3) 画像だけでも送れる" "$(: > "$TMP/typed"; post /send "{\"name\":\"$N.md\",\"text\":\"\",\"images\":[\"$PIC\"],\"focus\":false}") $(head -1 "$TMP/typed")" "200 $PIC"
# 本文のパスは Claude の会話の記録 (transcript) に残るので、控え (state/paste/<session_id>.txt) が無くても画像ギャラリーに出る
python3 -c 'import json,sys; print(json.dumps({"type":"user","timestamp":"2026-12-10T00:00:00Z","message":{"content":"これ見て\n"+sys.argv[1]}}, ensure_ascii=False))' "$PIC" > "$TMP/projects/p/$SID.jsonl"
check "(3) 右下の一覧に、送った画像が 1 つだけ出る" "$(curl -s "$BASE/media?name=$N.md" | python3 -c 'import json,sys; print(*[x["p"] for x in json.load(sys.stdin)])') $([ -e "$STATE/paste/$SID.txt" ] && echo 控えあり || echo 控えなし)" "$PIC 控えなし"
for _ in 1 2 3; do curl -s -o "$TMP/thumb" -G --data-urlencode "p=$PIC" "$BASE/file?thumb=1"; sleep 0.2; done
check "(3) 縮小版を頼む (sips が無い): 何度でも原寸を返し、ログに何も足さない" "$(cmp -s "$TMP/thumb" "$TMP/big.png" && echo same || echo diff) $(grep -ci 'thumb\|sips' "$TMP/server-linux.log")" "same 0"

# ---- Mac では今までどおり
serve darwin
check "(4) Mac: /mnt/c/Users/ は 403、画面に印を付けない" "$(get /file /mnt/c/Users/u/a.png) $(curl -s "$BASE/" | cmp -s - "$A/index.html" && echo same)" "403 same"

cleanup; trap - EXIT
find "$TMP" -depth -delete
echo "$CASES 件中 FAIL $FAIL"
[ "$FAIL" = 0 ]
