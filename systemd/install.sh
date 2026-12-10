#!/usr/bin/env bash
# rmv を systemd の user service で常駐させる (WSL の Ubuntu 用)。雛形の __RMV_DIR__ / __HOME__ をこの repo と $HOME で埋めて
# ~/.config/systemd/user/ に置き、起動する。再実行すると入れ直す。
set -euo pipefail
RMV_DIR="$(cd "$(dirname "$0")/.." && pwd)"
UNIT=harness-rmv.service
DEST="$HOME/.config/systemd/user/$UNIT"
if ! systemctl --user show-environment > /dev/null 2>&1; then
  cat >&2 <<'MSG'
systemd が動いていないので、自動起動を入れられません。WSL なら:
  1. /etc/wsl.conf に次の 2 行を足す (sudo が要る)
       [boot]
       systemd=true
  2. Windows の PowerShell で wsl --shutdown を実行し、Ubuntu を開き直す
  3. このスクリプトをもう一度実行する
MSG
  exit 1
fi
mkdir -p "${DEST%/*}"
sed -e "s|__RMV_DIR__|$RMV_DIR|g" -e "s|__HOME__|$HOME|g" "$RMV_DIR/systemd/$UNIT" > "$DEST.new"
mv "$DEST.new" "$DEST"
systemctl --user daemon-reload
systemctl --user enable "$UNIT"
systemctl --user restart "$UNIT"
echo "installed: $DEST (log: journalctl --user -u $UNIT)"
