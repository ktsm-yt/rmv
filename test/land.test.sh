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
unset RMV_MINOR_OK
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
# 偽の gh: pr view / pr checks / release view / api。$FAKE_ORIGIN の refs/pull/<n>/head を見る
o=$FAKE_ORIGIN
# checks と API は同じ試行履歴から作る。従来の pr checks の終了値と先頭移動も残す。
if [ "$1" = api ] || [ "$1 $2" = "pr checks" ]; then
  if [ "$2" = checks ]; then
    git -C "$o" rev-parse "refs/pull/$3/head" >"$TMPDIR/ci-head"
  fi
  CI_SHA=$(cat "$TMPDIR/ci-head") python3 "$FAKE_CI" "$@" || exit 1
  [ "$1" != api ] || exit 0
fi
case "$1 $2" in
  "pr view") h=$(git -C "$o" rev-parse "refs/pull/$3/head"); case "$*" in
      *"-q .title"*) git -C "$o" config "pr.$3.title" ;;
      *) [ ! -f "$TMPDIR/pr-head" ] || h=$(cat "$TMPDIR/pr-head")
        s=OPEN; git -C "$o" merge-base --is-ancestor "$h" main && s=MERGED; echo "$s false main $h" ;; esac ;;
  "pr checks") [ -z "${MOVE_HEAD:-}" ] || git -C "$o" update-ref "refs/pull/$3/head" "$MOVE_HEAD"
    [ "$(git -C "$o" config "pr.$3.ci")" != red ] ;;
  "release view") git -C "$o" rev-parse -q --verify "refs/tags/$3" >/dev/null && echo "fake://$3" ;;
  *) echo "fake gh: $*" >&2; exit 9 ;;
esac
G
chmod +x "$ROOT/bin/gh"
export PATH="$ROOT/bin:$PATH"

export FAKE_CI="$ROOT/bin/ci.py"
cat >"$FAKE_CI" <<'PY'
import datetime
import json
import os
import sys
import urllib.parse

mode = os.getenv("CI_CASE", "green")
if os.path.exists(os.environ["TMPDIR"] + "/red-during-test"):
    mode = "red"
path, _, query = sys.argv[2].partition("?")
params = urllib.parse.parse_qs(query)
base = "repos/ktsm-yt/rmv/"
url = "https://github.com/ktsm-yt/rmv/actions/runs/"
last = 2 if mode.startswith("retry") else 1
now = datetime.datetime.now(datetime.timezone.utc)
created = now - datetime.timedelta(minutes=19 if mode == "early" else 21)
sha = params.get("head_sha", [os.getenv("CI_SHA")])[0]

def run(name, number, attempt):
    return dict(name=name, id=number, event="pull_request", head_sha=sha, run_attempt=attempt,
                path=f".github/workflows/{name}.yml", created_at=created.strftime("%Y-%m-%dT%H:%M:%SZ"),
                run_started_at=now.strftime("%Y-%m-%dT%H:%M:%SZ"))

def job(i, attempt):
    state = "success"
    if i == 2:
        if attempt < last:
            state = "failure" if mode.startswith("retry-red") else "cancelled"
        elif mode not in ("green", "retry-red-green"):
            state = {"red": "failure", "timeout": "timed_out", "running": "in_progress",
                     "unassigned": "cancelled", "wrong-note": "cancelled"}.get(mode, "queued")
    active = state in ("queued", "in_progress")
    return dict(name=f"test {i}/3", id=10*attempt+i, head_sha=sha, run_id=1, run_attempt=attempt,
                status=state if active else "completed", conclusion=None if active else state,
                steps=[] if state in ("queued", "cancelled") else [dict(conclusion="success")],
                runner_name="" if state in ("queued", "cancelled") else "Mac")

jobs = [job(i, a) for a in range(1, last+1) for i in range(1, 4)]
if mode == "running-red":
    jobs[1].update(status="in_progress", conclusion=None, steps=[dict(conclusion="failure"), dict(conclusion=None)])
if mode in ("cut", "had-runner"):
    jobs[1].update(status="completed", conclusion="cancelled", steps=[dict(conclusion="cancelled")] if mode == "cut" else [],
                   runner_name="Mac" if mode == "had-runner" else "")
if mode == "other-sha":
    jobs[1]["head_sha"] = "0" * 40
if path == "checks":
    data = [dict(name=f"linux {i}/2", workflow="linux", link=url+f"2/job/{i}", state="SUCCESS") for i in (1, 2)]
    if mode in ("linux-red", "linux-wait"):
        data[0]["state"] = "FAILURE" if mode == "linux-red" else "QUEUED"
    if mode == "linux-missing":
        data.pop()
    if mode == "other":
        data.append(dict(name="lint", workflow="lint", state="FAILURE"))
    if mode not in ("docs", "no-ci"):
        for j in jobs[-3:]:
            data.append(dict(name=j["name"], workflow="ci", link=url+f"1/job/{j['id']}",
                             state=(j["conclusion"] or j["status"]).upper()))
    if mode == "stale-link":
        data[0]["link"] = url + "9/job/1"
    if mode == "stale-result":
        data[3]["state"] = "SUCCESS"
elif path == base+"actions/runs" and params["event"] == ["pull_request"]:
    runs = [run("linux", 2, 1)]
    if mode not in ("docs", "no-ci"):
        runs.append(run("ci", 1, last))
    if mode == "ambiguous":
        runs.append(run("ci", 3, 1))
    if mode == "run-sha":
        runs[1]["head_sha"] = "0" * 40
    data = dict(total_count=len(runs) + (mode == "partial"), workflow_runs=runs)
elif path == base+"actions/runs/1/jobs" and params["filter"] == ["all"]:
    if mode == "api":
        sys.exit(1)
    if mode == "missing":
        jobs.pop()
    data = dict(total_count=len(jobs), jobs=jobs)
elif path == base+"pulls/901/files":
    data = [dict(filename="ui/chat.js" if mode == "no-ci" else "docs/a.md"), dict(filename="changes/fix-a.md")]
elif path == base+"check-runs/12/annotations":
    data = [dict(message="cancelled" if mode == "wrong-note" else "The job was not acquired by Runner")]
else:
    sys.exit(1)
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
  local mode before reason
  export CI_CASE
  for mode in docs unassigned queued running retry-wait retry-red-green; do
    fresh "ci-$mode"
    CI_CASE=$mode
    land 901 patch >"$TMPDIR/result"
    cat "$TMPDIR/result"
    ok "$mode main とタグ" "$(git -C "$FAKE_ORIGIN" rev-parse main)" "$(git -C "$FAKE_ORIGIN" rev-parse "$v1")"
    if [ "$mode" != docs ] && [ "$mode" != retry-red-green ]; then
      ok "$mode 未確認組" "$(grep -Fc 'Mac 未確認 test 2/3' "$TMPDIR/result")" 2
    fi
  done
  fresh ci-deny
  before=$(snap)
  echo 'touch "$TMPDIR/red-during-test"' >"$TMPDIR/turn-red.sh"
  while read -r mode reason; do
    CI_CASE=$mode
    echo "CI: $mode"
    if [ "$mode" = queued ]; then
      reject "$reason" land 901 patch "$TMPDIR/turn-red.sh"
      [ -f "$TMPDIR/red-during-test" ]
    else
      reject "$reason" land 901 patch
    fi
    ok "$mode main とタグは不変" "$(snap)" "$before"
  done <<'CASES'
red 試行 1 は failure
retry-red-wait 試行 1 は failure
timeout 試行 1 は timed_out
linux-red linux 1/2 が未成功
linux-wait linux 1/2 が未成功
linux-missing linux の組が不足
other lint が未成功
early 20分未満
api 取得失敗
missing 試行履歴が不完全
wrong-note 未割当を確認できない
ambiguous ci の回を特定できない
running-red 試行 1 は in_progress
cut 試行 1 は cancelled
no-ci docs 以外の変更があるのに
had-runner 試行 1 は cancelled
other-sha test 2/3 の対象が違う
stale-link linux の check が別の回
stale-result 最新結果が不一致
run-sha ci の対象が違う
partial 取得が不完全
queued 試行 1 は failure
CASES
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
  git -C "$FAKE_ORIGIN" config pr.901.ci red
  reject "CI が全部緑ではない" land 901 patch
  git -C "$FAKE_ORIGIN" config pr.901.ci green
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
