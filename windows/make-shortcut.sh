#!/usr/bin/env bash
# Windows のデスクトップに rmv のアイコンを作る。WSL の中で実行する。再実行すると上書きする。
# 押すと、今の distro の中で windows/start.sh が動く (ブラウザで rmv を開き、herdr を起動する)。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
POWERSHELL="${RMV_POWERSHELL_BIN:-/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}" # env はテストの差し替え口
: "${WSL_DISTRO_NAME:?WSL の中で実行してください (WSL_DISTRO_NAME が無い)}"
# アイコンに書く引数は env (WSLENV に名前を足すと Windows 側に届く) で渡し、PowerShell の文には埋めない: distro の名前に空白や引用符があっても文が壊れない
export RMV_LNK_ARGS="-d \"$WSL_DISTRO_NAME\" -e bash \"$DIR/start.sh\""
export WSLENV="${WSLENV:+$WSLENV:}RMV_LNK_ARGS"
# デスクトップの場所は Windows に聞く: OneDrive がデスクトップを別の場所へ移していることがある
"$POWERSHELL" -NoProfile -NonInteractive -Command "$(cat <<'PS'
$ErrorActionPreference = 'Stop'
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut([IO.Path]::Combine([Environment]::GetFolderPath('Desktop'), 'rmv.lnk'))
$lnk.TargetPath = [IO.Path]::Combine($env:SystemRoot, 'System32\wsl.exe')
$lnk.Arguments = $env:RMV_LNK_ARGS
$lnk.Save()
PS
)"
echo "デスクトップに rmv のアイコンを作りました"
