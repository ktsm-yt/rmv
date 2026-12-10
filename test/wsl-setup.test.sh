#!/usr/bin/env bash
# WSL の自動起動 (systemd/install.sh) とデスクトップのアイコン (windows/make-shortcut.sh・start.sh) の確認。
# systemctl・powershell.exe・explorer.exe・herdr は stub で、本物の service・Windows・ブラウザには触れない (Mac でも流れる)。
# unit の書き方は、systemd-analyze がある所 (CI の Linux) だけ本物で確かめる。実行: bash test/wsl-setup.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
R="$TMP/r m v"; H="$TMP/home"; BIN="$TMP/bin"; mkdir -p "$R" "$H/.local/bin" "$BIN"
cp -R "$A/systemd" "$A/windows" "$R/"
FAIL=0; CASES=0
check() { CASES=$((CASES + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (want $3, got $2)"; FAIL=$((FAIL + 1)); fi; }

# ---- systemd/install.sh。$TMP/off がある間は systemd が動いていない
printf '#!/bin/sh\n[ -e "%s/off" ] && exit 1\necho "$*" >> "%s/systemctl.log"\n' "$TMP" "$TMP" > "$BIN/systemctl"; chmod +x "$BIN/systemctl"
UNIT="$H/.config/systemd/user/harness-rmv.service"
install() { HOME="$H" PATH="$BIN:$PATH" bash "$R/systemd/install.sh" > "$TMP/out" 2>&1; echo $?; }
touch "$TMP/off"
check "systemd が動いていない: 失敗で終わり、直し方を出し、何も置かない" "$(install) $(grep -c 'systemd=true\|wsl --shutdown' "$TMP/out") $([ -e "$UNIT" ] && echo placed || echo none)" "1 2 none"
rm "$TMP/off"
check "入れる: 0 で終わる" "$(install)" 0
check "雛形の __ が残らず、repo と HOME の場所が入る" "$(grep -c __ "$UNIT") $(grep -cxF "WorkingDirectory=$R" "$UNIT") $(grep -cxF "ExecStart=/usr/bin/env bun run \"$R/server.ts\"" "$UNIT") $(grep -cF "PATH=$H/.bun/bin:$H/.local/bin:" "$UNIT")" "0 1 1 1"
echo old >> "$UNIT"; : > "$TMP/systemctl.log"
check "もう一度実行: 置き直して起動し直す" "$(install) $(grep -cx old "$UNIT") $(tr '\n' ',' < "$TMP/systemctl.log")" "0 0 --user show-environment,--user daemon-reload,--user enable harness-rmv.service,--user restart harness-rmv.service,"
if command -v systemd-analyze > /dev/null; then
  systemd-analyze --user verify "$UNIT" > "$TMP/verify" 2>&1; cat "$TMP/verify"
  check "本物の systemd-analyze が unit に何も言わない" "$(grep -c 'harness-rmv' "$TMP/verify")" 0
else
  echo "skip systemd-analyze で unit を確かめる (systemd-analyze が無い)"
fi

# ---- windows/make-shortcut.sh。偽の powershell.exe は届いた env と文を書き出す
printf '#!/bin/sh\nprintf "%%s\\n" "$RMV_LNK_ARGS" "$WSLENV" > "%s/ps.env"\nfor a in "$@"; do last=$a; done; printf "%%s" "$last" > "%s/ps.cmd"\n' "$TMP" "$TMP" > "$BIN/powershell"; chmod +x "$BIN/powershell"
shortcut() { env -u WSL_DISTRO_NAME RMV_POWERSHELL_BIN="$BIN/powershell" "$@" bash "$R/windows/make-shortcut.sh" > "$TMP/out" 2>&1; echo $?; }
check "WSL の外: 失敗で終わり、powershell を呼ばない" "$(shortcut env) $([ -e "$TMP/ps.cmd" ] && echo called || echo none)" "1 none"
check "アイコンの引数: 空白入りの distro 名と場所を 1 つずつ囲む" "$(shortcut env WSL_DISTRO_NAME="My Ubuntu's 24" WSLENV=FOO/p) $(cat "$TMP/ps.env")" "0 -d \"My Ubuntu's 24\" -e bash \"$R/windows/start.sh\"
FOO/p:RMV_LNK_ARGS"
check "PowerShell の文に distro の名前と \" が混ざらない (引数は env で届く)" "$(grep -c "My Ubuntu\|\"" "$TMP/ps.cmd") $(grep -c "GetFolderPath('Desktop')" "$TMP/ps.cmd")" "0 1"

# ---- windows/start.sh。port と explorer.exe の場所だけ差し替えた写しを、HOME の .profile が PATH を足すログインシェルで動かす
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
sed -e "s|4310|$PORT|g" -e "s|/mnt/c/Windows/explorer.exe|\"$BIN/explorer\"|" "$R/windows/start.sh" > "$TMP/start.sh"
printf '#!/bin/sh\necho "$* $(cat "%s/port" 2>/dev/null)" > "%s/opened"\n' "$TMP" "$TMP" > "$BIN/explorer"
printf '#!/bin/sh\necho "herdr $PWD" > "%s/herdr"\n' "$TMP" > "$H/.local/bin/herdr"; chmod +x "$BIN/explorer" "$H/.local/bin/herdr"
echo 'PATH="$HOME/.local/bin:$PATH"' > "$H/.profile"
HOME="$H" SHELL=/bin/bash PATH=/usr/bin:/bin /bin/bash "$TMP/start.sh" > /dev/null 2>&1 < /dev/null
check "start.sh: ~/.profile が足す PATH の herdr を HOME で起動する" "$(cat "$TMP/herdr" 2>/dev/null)" "herdr $H"
check "start.sh: rmv が答えるまでブラウザを開かない" "$([ -e "$TMP/opened" ] && echo opened || echo waiting)" waiting
python3 -c 'import socket,sys,time
s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1",int(sys.argv[1]))); open(sys.argv[2],"w").write("up"); s.listen(); time.sleep(5)' "$PORT" "$TMP/port" &
for _ in $(seq 50); do [ -s "$TMP/opened" ] && break; sleep 0.1; done
check "start.sh: rmv が答えたら http://localhost:<port> を開く" "$(cat "$TMP/opened" 2>/dev/null)" "http://localhost:$PORT up"
wait

find "$TMP" -depth -delete
echo "$CASES 件中 FAIL $FAIL"
[ "$FAIL" = 0 ]
