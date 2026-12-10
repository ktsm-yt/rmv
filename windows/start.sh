#!/usr/bin/env bash
# デスクトップの rmv のアイコン (windows/make-shortcut.sh が作る) を押した時に WSL の中で動く。ブラウザで rmv を開き、この窓で herdr を起動する。
cd || exit
# rmv が答えてから開く: WSL が止まっていた時は rmv も今起動した所で、先に開くと接続できない画面になる。30 秒待っても答えなければ、そのまま開く
(
  for _ in $(seq 60); do (: < /dev/tcp/127.0.0.1/4310) 2> /dev/null && break; sleep 0.5; done
  /mnt/c/Windows/explorer.exe http://localhost:4310
) < /dev/null > /dev/null 2>&1 &
# ログインシェルを通す: herdr を置いた ~/.local/bin 等は ~/.profile や ~/.bashrc が PATH に足す (-i が無いと Ubuntu の ~/.bashrc は途中で帰る)
exec "${SHELL:-/bin/bash}" -lic 'exec herdr'
