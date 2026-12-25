#!/usr/bin/env bash
# tools/land.sh の確かめ。GitHub の代わりに手元の bare repo、gh の代わりに偽の gh を使い、外には何も送らない。
# 実行: bash test/land.test.sh [写しの置き場]   置き場は新しい名前で渡す (写しは消さずに残る)。既定は mktemp
#   FULL=1 で、小さい見本でなく、この repo の origin/main の履歴とタグを丸ごと写して流す
#   REAL_HOOK=1 で、本物の pre-push (viewer-scroll 込み) を通す 1 場面だけを流す
set -euo pipefail
A="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="${1:-$(mktemp -d)/land}"
[ ! -e "$ROOT" ] || {
  echo "FAIL $ROOT は既にある"; exit 1
}
mkdir -p "$ROOT/bin"
ROOT=$(cd "$ROOT" && pwd)
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR RMV_DIR
export LC_ALL=C GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 UV_OFFLINE=1
unset RMV_MINOR_OK CI_CASE
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
n=0
bad=0
ok() {
  n=$((n + 1))
  if [ "$2" = "$3" ]; then echo "ok   $1: $2"; else
    bad=$((bad + 1))
    echo "FAIL $1: got[$2] want[$3]"
  fi
}
cat >"$ROOT/bin/gh" <<'G'
#!/usr/bin/env bash
# 偽の gh: pr view / release view / api。$FAKE_ORIGIN の refs/pull/<n>/head を見る。PR の CI (pr checks など) は答えず 9 で落ちる
o=$FAKE_ORIGIN
if [ "$1" = api ]; then
  [ -z "${MOVE_HEAD:-}" ] || git -C "$o" update-ref refs/pull/901/head "$MOVE_HEAD"
  exec python3 "$FAKE_CI" "$2"
fi
case "$1 $2" in
  "pr view") h=$(git -C "$o" rev-parse "refs/pull/$3/head"); case "$*" in
      *"-q .title"*) git -C "$o" config "pr.$3.title" ;;
      *) [ ! -f "$TMPDIR/pr-head" ] || h=$(cat "$TMPDIR/pr-head")
        s=OPEN; git -C "$o" merge-base --is-ancestor "$h" main && s=MERGED; echo "$s false main $h" ;; esac ;;
  "release view") git -C "$o" rev-parse -q --verify "refs/tags/$3" >/dev/null && echo "fake://$3" ;;
  *) echo "fake gh: $*" >&2; exit 9 ;;
esac
G
chmod +x "$ROOT/bin/gh"
export PATH="$ROOT/bin:$PATH"

export FAKE_CI="$ROOT/bin/ci.py"
cat >"$FAKE_CI" <<'PY'
# main の回: linux 11・12 (push)、ci 21 (schedule)・22 (workflow_dispatch)・23 (schedule)。大きい番号ほど新しく、回の id は番号の 100 倍
# CI_CASE は空白区切りで『<回>.<組>[.<試行>]=<結果>』か、応答の壊し方の名前。書いていない組は成功
import json
import os
import re
import sys

case = os.getenv("CI_CASE", "").split()
flag = os.environ["TMPDIR"] + "/red-during-test"
if os.path.exists(flag):
    case.append("12.2=failure")
RUNS = {11: ("linux", "push"), 12: ("linux", "push"), 21: ("ci", "schedule"), 22: ("ci", "workflow_dispatch"), 23: ("ci", "schedule")}
set_ = {}
for c in case:
    if m := re.fullmatch(r"(\d+)\.(\d)(?:\.(\d))?=(\w+)", c):
        set_[int(m[1]), int(m[2]), int(m[3] or 1)] = m[4]

def job(run, i, attempt, total):
    # 流し直した試行に書いていない組は、前の試行の結果が写る
    state = next((set_[run, i, a] for a in range(attempt, 0, -1) if (run, i, a) in set_), "success")
    active = state in ("queued", "in_progress")
    idle = state in ("queued", "unassigned")
    return dict(name=f"{'linux' if RUNS[run][0] == 'linux' else 'test'} {i}/{total}", run_attempt=attempt,
                status=state if active else "completed",
                conclusion=None if active else {"unassigned": "cancelled", "cut": "cancelled"}.get(state, state),
                steps=[] if idle else [dict(conclusion="success")], runner_name="" if idle else "runner")

if "api" in case:
    sys.exit("gh: HTTP 502")
if "html" in case:
    print("<html>"); sys.exit()
base = "repos/ktsm-yt/rmv/actions/"
if m := re.fullmatch(base + r"workflows/(linux|ci)\.yml/runs\?branch=main&event=(\w+)&per_page=100", sys.argv[1]):
    runs = [dict(id=n * 100, run_number=n, event=e, head_branch="main") for n, (w, e) in sorted(RUNS.items(), reverse=True) if (w, e) == (m[1], m[2])]
    if "no-runs" in case:
        runs = []
    if "branch" in case:
        runs[0]["head_branch"] = "fix/a"
    data = dict(total_count=len(runs), workflow_runs=runs)
elif m := re.fullmatch(base + r"runs/(\d+)00/jobs\?filter=all&per_page=100", sys.argv[1]):
    run = int(m[1])
    total = 3 if RUNS[run][0] == "linux" else 4
    last = max([a for r, _, a in set_ if r == run], default=1)
    jobs = [job(run, i, a, total) for a in range(1, last + 1) for i in range(1, total + 1)]
    if "missing" in case:
        jobs.pop(0)
    if "field" in case:
        del jobs[0]["conclusion"]
    data = dict(total_count=len(jobs) + ("partial" in case), jobs=jobs)
else:
    sys.exit("想定しない口: " + sys.argv[1])
print(json.dumps(data))
PY

# 種: main に land.sh と、時間のかかる画面の試験の代わり (SCROLL_RED で赤にできる) を置く
if [ -n "${FULL:-}${REAL_HOOK:-}" ]; then
  git clone -q --bare --single-branch -b main "$A" "$ROOT/seed.git"
  git -C "$ROOT/seed.git" update-ref refs/heads/main "$(git -C "$A" rev-parse origin/main)"
  git -C "$ROOT/seed.git" symbolic-ref HEAD refs/heads/main
  git clone -q "$ROOT/seed.git" "$ROOT/seedwork"
  cd "$ROOT/seedwork"
else
  git init -q --bare -b main "$ROOT/seed.git"
  git clone -q "$ROOT/seed.git" "$ROOT/seedwork" 2>/dev/null
  cd "$ROOT/seedwork"
  git symbolic-ref HEAD refs/heads/main
  mkdir -p .githooks .github/workflows ui test
  cp "$A/.githooks/pre-push" .githooks/
  cp "$A/.github/workflows/release.yml" .github/workflows/
  cp "$A/CHANGELOG.md" .
  echo >ui/chat.js
  echo >ui/nav.js
  git add -- .
  git commit -qm "見本"
  git tag "$(awk '/^## v/ {print $2; exit}' CHANGELOG.md)"
fi
# fresh が写す送信先で、push 後の自動整理と次の clone が一時 pack を巡って競合するのを避ける。
git -C "$ROOT/seed.git" config receive.autogc false
# 本体に試験用の抜け道を作らず、写しの送信先だけをローカルに差し替える。
mkdir -p tools
sed 's|^url=https://github.com/ktsm-yt/rmv.git$|url=$FAKE_ORIGIN|' "$A/tools/land.sh" >tools/land.sh
[ "${REAL_HOOK:-}" = 1 ] || printf '#!/bin/sh\n[ ! -e "$SCROLL_RED" ]\n' >test/viewer-scroll.test.sh
git add -- .
git commit -qm "chore: land.sh" --allow-empty
git push -q origin HEAD:main --tags
git fetch -q origin
branch() { # <枝> <PR 番号> <題> <変えるファイル> <メモの中身> [拡張子]: 同じ main から枝を切る
  git checkout -q -b "$1" origin/main
  echo "// $1" >>"$4"
  mkdir -p changes
  printf '%s\n' "$5" >"changes/$(tr / - <<<"$1").${6:-md}"
  [ "$1" != fix/link ] || ln -sf ../dummy.txt changes/fix-link.md
  [ "$1" != fix/sub ] || (mkdir -p changes/sub && mv changes/fix-sub.md changes/sub/)
  git add -- .
  git commit -qm "$3"
  git push -q origin "HEAD:refs/pull/$2/head"
  git -C "$ROOT/seed.git" config "pr.$2.title" "$3"
}
branch fix/a 901 "fix: A を直す" ui/chat.js $'### 修正\n- A を直した (落ちていた)。'
branch fix/c 903 "fix: C を直す (A と同じ行)" ui/chat.js $'### 修正\n- C を直した (落ちていた)。'
branch fix/b 902 "fix: B を直す" ui/nav.js $'### 変更\n- B を替えた。\n\n### 修正\n- B を直した (古かった)。'
git checkout -q -b fix/d origin/main
echo "// d" >>ui/nav.js
git commit -qam "fix: D (変更メモ無し)"
git push -q origin HEAD:refs/pull/904/head
git -C "$ROOT/seed.git" config pr.904.title "fix: D"
git checkout -q -b fix/e origin/main
mkdir -p changes
echo "- E" >changes/fix-e.md
printf '#!/bin/sh\nexit 0\n' >.githooks/pre-push
git add -- .
git commit -qm "fix: E (見張りを外す)"
git push -q origin HEAD:refs/pull/905/head
git -C "$ROOT/seed.git" config pr.905.title "fix: E"
branch fix/text 906 "fix: 拡張子違い" ui/nav.js "- F" txt
branch fix/empty 907 "fix: 空白だけ" ui/nav.js $' \t\n'
branch fix/heading 908 "fix: 節の混入" ui/nav.js $'### 修正\n- H\n## 別の節'
branch fix/link 909 "fix: メモがリンク" dummy.txt ""
branch fix/sub 912 "fix: 下位フォルダのメモ" ui/nav.js "- sub"
for s in A:910 B:911; do
  git checkout -q -b "old/${s%:*}" origin/main # 対照: 今までの方式 (先頭に節を足す)
  awk -v s="${s%:*}" '!d && /^## v/ {print "## v0.56.22 (2026-12-22)\n\n### 修正\n- 旧方式 " s "\n"; d=1} 1' CHANGELOG.md >c && mv c CHANGELOG.md
  git commit -qam "fix: 旧 ${s%:*}"
  git push -q origin "HEAD:refs/pull/${s#*:}/head"
  git -C "$ROOT/seed.git" config "pr.${s#*:}.title" "旧"
done
fresh() {
  cp -R "$ROOT/seed.git" "$ROOT/$1.git"
  git clone -q "$ROOT/$1.git" "$ROOT/$1"
  cd "$ROOT/$1"
  export FAKE_ORIGIN="$ROOT/$1.git" TMPDIR="$ROOT/$1-tmp"
  mkdir -p "$TMPDIR"
}
head_of() { git -C "$FAKE_ORIGIN" rev-parse "refs/pull/$1/head"; }
land() { bash tools/land.sh "$1" "$(head_of "$1")" "${@:2}"; }
# shellcheck disable=SC2086
land_with() { bash tools/land.sh $1 901 "$(head_of 901)" patch; } # <PR 番号の前の引数>
snap() { git -C "$FAKE_ORIGIN" for-each-ref --format='%(refname) %(objectname)' refs/heads refs/tags | shasum; }
cur=$(git show origin/main:CHANGELOG.md | awk '/^## v/ && !d {print $2; d=1}')
IFS=. read -r x y z <<<"${cur#v}"
v1=v$x.$y.$((z + 1))
v2=v$x.$y.$((z + 2))
vm=v$x.$((y + 1)).0
day=$(TZ=Asia/Tokyo date +%F)
notes() {
  # release.yml の awk と同じ行であることを確認し、本文内の空行も比較する。
  grep -Fq 'awk -v t="$TAG" '\''/^## /{p = ($2 == t); next} p'\'' CHANGELOG.md > notes.md' .github/workflows/release.yml || exit 1
  git -C "$FAKE_ORIGIN" show "$1:CHANGELOG.md" | awk -v t="$1" '/^## /{p = ($2 == t); next} p'
}
check_body() {
  local tag=$1 pr=$2 note
  note=$(git -C "$FAKE_ORIGIN" ls-tree -r --name-only "refs/pull/$pr/head" changes)
  git -C "$FAKE_ORIGIN" show "refs/pull/$pr/head:$note" >"$TMPDIR/$tag.md"
  notes "$tag" >"$TMPDIR/$tag.notes"
  ok "$order: $tag の本文" "$(cat "$TMPDIR/$tag.notes")" $'\n'"$(cat "$TMPDIR/$tag.md")"
}
reject() {
  local reason=$1 rc=0
  shift
  "$@" >"$TMPDIR/deny.log.$n" 2>&1 || rc=$?
  cat "$TMPDIR/deny.log.$n"
  grep -Fq "$reason" "$TMPDIR/deny.log.$n" || {
    echo "FAIL 想定した拒否ではない: $reason ($rc)"; exit 1
  }
  ok "拒否 ($reason)" "$rc" 1
}
order() {
  local order="$1 $2"
  fresh "order-${order/ /-}"
  h1=$(head_of 901) h2=$(head_of 902)
  for p in "$@"; do
    land "$p" patch
    ok "$order: #$p が 0 で終わる" $? 0
  done
  ok "$order: 見出し" "$(git -C "$FAKE_ORIGIN" show main:CHANGELOG.md | awk '/^## v/ && ++n<=3' | tr '\n' ',')" "## $v2 ($day),## $v1 ($day),$(git show origin/main:CHANGELOG.md | awk '/^## v/ && ++n==1'),"
  ok "$order: 枝の先頭は不変" "$(head_of 901) $(head_of 902)" "$h1 $h2"
  ok "$order: main とタグの親は元の main と各 PR" \
    "$(git -C "$FAKE_ORIGIN" rev-parse main main^1 main^2 main^1^1 main^1^2)" \
    "$(git -C "$FAKE_ORIGIN" rev-parse "$v2" "$v1" "refs/pull/$2/head" "$(git rev-parse origin/main)" "refs/pull/$1/head")"
  ok "$order: main に残った変更メモ" "$(git -C "$FAKE_ORIGIN" ls-tree -r --name-only main changes | wc -l | tr -d ' ')" 0
  check_body "$v1" "$1"
  check_body "$v2" "$2"
  ok "$order: 過去の版は不変" "$(git -C "$FAKE_ORIGIN" show main:CHANGELOG.md | sed -n "/^## $cur /,\$p" | shasum)" "$(git -C "$FAKE_ORIGIN" show "$cur:CHANGELOG.md" | sed -n "/^## $cur /,\$p" | shasum)"
  git -C "$FAKE_ORIGIN" log --first-parent --format='%h %D %s' -3 main
}
old() {
  fresh old
  git fetch -q origin refs/pull/910/head:a refs/pull/911/head:b
  git -c merge.ff=true merge -q --squash a >/dev/null
  git commit -qm a
  if git -c merge.ff=true merge --squash b >conflict.log 2>&1; then exit 1; fi
  grep -F 'CONFLICT (content): Merge conflict in CHANGELOG.md' conflict.log
  ok "対照: 旧方式の 2 本目は競合" "$(git diff --name-only --diff-filter=U)" CHANGELOG.md
}
ci_checks() {
  local want args text case before
  export CI_CASE
  fresh ci
  before=$(snap)
  # <終了値>|<CI_CASE>|<--ci の前の引数>|<出るはずの行の一部>
  while IFS='|' read -r want case args text; do
    CI_CASE=$case
    local rc=0
    # shellcheck disable=SC2086
    bash tools/land.sh $args --ci >"$TMPDIR/ci.log" 2>&1 || rc=$?
    ok "--ci [$case] $args" "$rc $(grep -Fc -- "$text" "$TMPDIR/ci.log")" "$want 1"
    [ "$rc" = "$want" ] || cat "$TMPDIR/ci.log"
    if [ "$want" != 0 ]; then
      # shellcheck disable=SC2086
      reject "main の CI が緑と読めない" land_with "$args"
    fi
  done <<'CASES'
0|||7 組: 緑 7・赤 0・名指しの赤 0・見ていない 0
1|12.2=failure||赤 linux 2/3 failure 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1200
1|12.2=cut||赤 linux 2/3 cancelled
1|12.2=timed_out||赤 linux 2/3 timed_out
0|12.2=in_progress||緑 linux 2/3 success 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1100
0|12.2=unassigned||緑 linux 2/3 success 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1100
0|12.2=queued||緑 linux 2/3 success 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1100
1|12.2=in_progress 11.2=failure||赤 linux 2/3 failure 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1100
1|12.2=unassigned 11.2=cut||赤 linux 2/3 cancelled 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1100
0|11.2=failure||CI は緑
0|12.2=failure 12.2.2=success||緑 linux 2/3 success 試行 2
1|12.2=failure 12.2.2=in_progress||赤 linux 2/3 failure 試行 1
1|12.2=failure 12.2.2=unassigned||赤 linux 2/3 failure 試行 1
1|12.2=failure 12.2.2=failure||赤 linux 2/3 failure 試行 2
1|12.2=failure 11.2=failure 11.2.2=success||赤 linux 2/3 failure 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/1200
1|23.3=failure||赤 test 3/4 failure 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/2300
1|23.3=cut||赤 test 3/4 cancelled
0|23.3=unassigned||緑 test 3/4 success 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/2200
1|23.3=unassigned 22.3=failure||赤 test 3/4 failure 試行 1 https://github.com/ktsm-yt/rmv/actions/runs/2200
0|22.3=failure||CI は緑
0|23.3=unassigned 22.3=unassigned 21.3=unassigned||見ていない test 3/4
0|12.2=failure|--fixes 1200|名指しの赤 linux 2/3 failure
1|12.2=failure|--fixes 1100|赤 1・名指しの赤 0
1|12.2=failure 23.3=failure|--fixes 1200|赤 1・名指しの赤 1
0|12.2=failure 23.3=failure|--fixes 1200 --fixes 2300|CI は名指しの赤だけ
2|api||CI を読めない (gh: HTTP 502)
2|html||CI を読めない
2|no-runs||linux の回が 1 つも無い
2|branch||linux.yml の回の対象が違う
2|missing||linux の組が不足
2|partial||組の取得が不完全
2|field||CI を読めない
CASES
  CI_CASE=
  want=0
  bash tools/land.sh --fixes x --ci >/dev/null 2>&1 || want=$?
  ok "引数の間違いは赤 (1) と分かれる" "$want" 2
  # 1 回目は緑、引数の試験の間に main が赤になる
  echo 'touch "$TMPDIR/red-during-test"' >"$TMPDIR/turn-red.sh"
  reject "main の CI が緑と読めない" land 901 patch "$TMPDIR/turn-red.sh"
  ok "2 回目の判定まで進んでいた" "$(grep -c 'land: CI は' "$TMPDIR/deny.log.$((n - 1))")" 2
  rm "$TMPDIR/red-during-test"
  ok "ここまで main とタグは不変" "$(snap)" "$before"
  CI_CASE="12.1=in_progress 12.2=failure 23.3=unassigned"
  land_with "--fixes 1200"
  ok "赤の回を名指しした PR は入る" "$(git -C "$FAKE_ORIGIN" rev-parse main)" "$(git -C "$FAKE_ORIGIN" rev-parse "$v1")"
  unset CI_CASE
}
origin_checks() {
  fresh origin-checks
  s=$(snap)
  seed=$(git -C "$ROOT/seed.git" show-ref)
  git config remote.origin.url "$ROOT/seed.git"
  reject "origin の取得先と送信先" land 901 patch
  git config remote.origin.url "$FAKE_ORIGIN"
  git config --add remote.origin.pushurl "$FAKE_ORIGIN"
  git config --add remote.origin.pushurl "$ROOT/seed.git"
  reject "origin の取得先と送信先" land 901 patch
  git config --unset-all remote.origin.pushurl
  echo 'git remote set-url --push origin "$ROOT/seed.git"' >"$TMPDIR/redirect.sh"
  reject "origin の取得先と送信先" land 901 patch "$TMPDIR/redirect.sh"
  [ "$(git -C "$ROOT/seed.git" show-ref)" = "$seed" ] || exit 1
  [ "$(snap)" = "$s" ] || exit 1
}
guards() {
  fresh guards
  s=$(snap)
  reject "CHANGELOG.md を触っている" land 910 patch
  reject "変更メモが 1 枚ではない" land 904 patch
  reject ".githooks/pre-push を触っている" land 905 patch
  reject "pre-push: 真ん中を上げる版" land 901 minor
  CI_CASE=12.2=failure reject "main の CI が緑と読めない" land 901 patch
  reject "確かめた 0000000 と違う" bash tools/land.sh 901 0000000 patch
  h=$(head_of 901)
  MOVE_HEAD=$(head_of 902) reject "CI を見た後に" land 901 patch
  git -C "$FAKE_ORIGIN" update-ref refs/pull/901/head "$h"
  printf 'exit 1\n' >"$TMPDIR/red.sh"
  reject "合わせた木で" land 901 patch "$TMPDIR/red.sh"
  touch "$TMPDIR/r"
  SCROLL_RED="$TMPDIR/r" reject "pre-push: test/viewer-scroll.test.sh" land 901 patch
  ok "ここまで remote は不変" "$(snap)" "$s"
  printf 'git clone -q "$FAKE_ORIGIN" "$TMPDIR/other" && cd "$TMPDIR/other" && git commit -q --allow-empty -m "test: 先に入った物" && git push -q origin HEAD:main\n' >"$TMPDIR/race.sh"
  reject "送れなかった" land 901 patch "$TMPDIR/race.sh"
  ok "その時タグも出ていない" "$(git -C "$FAKE_ORIGIN" tag -l "$v1")" ""
  echo 'git tag -a extra -m extra && git config push.followTags true && git config remote.origin.mirror true && git commit -q --allow-empty -m "試験が足した commit"' >"$TMPDIR/move.sh"
  land 901 patch "$TMPDIR/move.sh"
  ok "打ち直しで余分なタグを送らずに入る" "$(git -C "$FAKE_ORIGIN" tag -l "$v1" extra)" "$v1"
  ok "試験が HEAD を動かしても、main とタグは同じ commit" "$(git -C "$FAKE_ORIGIN" rev-parse main)" "$(git -C "$FAKE_ORIGIN" rev-parse "$v1^{commit}")"
  reject "main 宛ての開いた PR ではない" land 901 patch
  s=$(snap)
  reject "最新の main と競合" land 903 patch
  ok "その時も remote は不変" "$(snap)" "$s"
  RMV_MINOR_OK=1 land 902 minor
  ok "minor は印ありで通る" "$? $(git -C "$FAKE_ORIGIN" tag -l "$vm")" "0 $vm"

}
reject_unchanged() {
  local refs="$TMPDIR/refs.$n"
  git -C "$FAKE_ORIGIN" show-ref >"$refs.before"
  reject "$@"
  git -C "$FAKE_ORIGIN" show-ref >"$refs.after"
  diff -u "$refs.before" "$refs.after"
}
release_guards() {
  fresh release-guards
  # この1件だけ、本物の merge が済んだ直後に統合相手を差し替える。
  printf '%s\n' '#!/bin/sh' 'set -e' '"$REAL_GIT" "$@"' \
    'if [ "$1" = merge ]; then "$REAL_GIT" rev-parse HEAD >.git/MERGE_HEAD; fi' >"$TMPDIR/git"
  chmod +x "$TMPDIR/git"
  REAL_GIT=$(command -v git) PATH="$TMPDIR:$PATH" reject_unchanged "確認した PR の merge になっていない" land 901 patch
  reject_unchanged "changes/ 直下の通常の .md ファイルが必要" land 906 patch
  reject_unchanged "changes/ 直下の通常の .md ファイルが必要" land 909 patch
  reject_unchanged "changes/ 直下の通常の .md ファイルが必要" land 912 patch
  reject_unchanged "changes/fix-empty.md が空" land 907 patch
  reject_unchanged "changes/fix-heading.md に『## 』の行がある" land 908 patch
  git -C "$FAKE_ORIGIN" tag "$v2" main
  reject_unchanged "CHANGELOG の先頭 ($cur) と最後のタグ ($v2) が違う" land 901 patch

  fresh after-tests
  echo 'git config core.hooksPath disabled' >"$TMPDIR/hooks.sh"
  reject_unchanged "pre-push が無効" land 901 patch "$TMPDIR/hooks.sh"
  printf '%s\n' 'git config core.fileMode false' 'chmod -x .githooks/pre-push' >"$TMPDIR/no-exec.sh"
  reject_unchanged "pre-push が無効" land 901 patch "$TMPDIR/no-exec.sh"
  echo 'echo x >>ui/nav.js' >"$TMPDIR/edit.sh"
  reject_unchanged "試験中に送る木と作業内容がずれた" land 901 patch "$TMPDIR/edit.sh"
  echo "git update-ref refs/tags/$v1 HEAD^" >"$TMPDIR/tag.sh"
  reject_unchanged "試験中にタグが動いた" land 901 patch "$TMPDIR/tag.sh"
  # 送信先の参照は動かさず、試験後の gh の返答だけを変える。
  printf 'echo %s >"$TMPDIR/pr-head"\n' "$(head_of 902)" >"$TMPDIR/head.sh"
  reject_unchanged "試験中に PR の先頭が動いた" land 901 patch "$TMPDIR/head.sh"
}
left() {
  fresh left
  git fetch -q origin refs/pull/903/head
  git -c merge.ff=true merge -q --squash FETCH_HEAD >/dev/null
  git commit -qm "fix: C を手で入れた"
  git push -q origin HEAD:main
  reject "changes/fix-c.md" land 902 patch
  s=$(snap)
  reject "changes/fix-c.md" land 904 patch
  [ "$(snap)" = "$s" ] || exit 1
  git rm -q changes/fix-c.md
  awk -v h="## $v1 ($day)" '!d && /^## v/ {print h "\n\n### 修正\n- C を直した (落ちていた)。\n"; d=1} 1' CHANGELOG.md >c && mv c CHANGELOG.md
  git commit -qam "docs: $v1 の節を足す"
  git tag "$v1"
  git config core.hooksPath .githooks
  git push -q --atomic origin HEAD:main "$v1"
  land 902 patch
  ok "手で版を足した後は続きの番号で入る" "$? $(git -C "$FAKE_ORIGIN" tag -l "$v2")" "0 $v2"

}
real() {
  fresh real
  land 901 patch
  ok "本物の pre-push (viewer-scroll 込み) を通って入る" "$? $(git -C "$FAKE_ORIGIN" tag -l "$v1")" "0 $v1"

}

if [ "${REAL_HOOK:-}" = 1 ]; then
  real
else
  order 901 902
  order 902 901
  old
  guards
  release_guards
  left
fi
echo "合計 $n 件、落ちた $bad 件"
[ "$n" -gt 0 ] && [ "$bad" = 0 ] || exit 1
if [ "${REAL_HOOK:-}" != 1 ]; then
  n=0
  ci_checks
  origin_checks
  echo "送信先の追加確認 $n 件、落ちた $bad 件"
  [ "$bad" = 0 ]
fi
