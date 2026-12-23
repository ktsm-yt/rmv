#!/usr/bin/env bash
# 試験の写しに出力を仕込み、hook の画面と保存内容を別々に確かめる。
set -eEu
trap 'printf "FAIL pre-push.test.sh:%s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR
cd "$(dirname "$0")/.."
root=$(mktemp -d)
mkdir "$root/.githooks" "$root/test" "$root/logs"
cp .githooks/pre-push "$root/.githooks/"
export TMPDIR="$root/logs"
label="新着が来てもスクロール位置が動かない"
secret="sk-fake Bearer fake-token test@example.invalid /Users/example/private"
{
  echo "[ -z \"\$(ls -A \"\$TMPDIR\")\" ] || exit 99"
  echo 'echo "AKIAFAKE0000Error: fake" >&2'
  printf 'echo "FAIL %s (got %s)"\n' "$label" "$secret"
  printf 'echo "FAIL %s"\necho "playwright._impl._errors.TimeoutError: %s" >&2\n' "$secret" "$secret"
  echo "exit \"\$RESULT\""
  cat test/viewer-scroll.test.sh
} >"$root/test/viewer-scroll.test.sh"
cd "$root"
run() {
  rc=0
  RESULT=$1 sh .githooks/pre-push </dev/null >screen 2>&1 || rc=$?
  [ "$rc" = "$2" ]
}
run 7 1
report=$(sed -n 's/^pre-push: 保存先 //p' screen)
[ -n "$(find "$report" -type f -perm 0600)" ]
printf 'FAIL %s\nTimeoutError\n' "$label" | diff - "$report"
[ "$(grep -cE 'FAIL|sk-fake|fake-token|example.invalid|/Users/|TimeoutError|AKIAFAKE' screen || :)" -eq 0 ]
rm "$report"
run 0 0
[ ! -s screen ]
[ -z "$(ls -A logs)" ]
printf 'echo "%s"; exit 17\n' "$secret" >test/viewer-scroll.test.sh
run 17 1
[ "$(cat logs/*)" = "拾えた行 0 (exit 17)" ]
export TMPDIR="$root/missing"
run 17 1
printf 'exit 0\n' >test/viewer-scroll.test.sh
run 0 0
[ ! -s screen ]
rm logs/* screen test/viewer-scroll.test.sh .githooks/pre-push
cd ..
rmdir "$root/logs" "$root/test" "$root/.githooks" "$root"
echo "ok   pre-push: scanned 5 cases"
