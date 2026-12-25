#!/usr/bin/env bash
# changes/ の変更メモを持つ PR を 1 つ main に入れる。最新の main との merge・次の版・CHANGELOG の節・タグを 1 commit で作り、1 回の push で送る。
# 実行前に、既存の小修正の条件を全て満たすか、今回の merge に owner の OK があることを確認する。
# minor は常に owner の OK が必要。決まり 11 を確認して RMV_MINOR_OK=1 を付ける。
set -euo pipefail
die() {
  printf 'land: %s\n' "$*" >&2; exit 1
}
usage='使い方: bash tools/land.sh [--fixes <赤の回の番号>]… <PR 番号> <確かめた commit (7 字以上)> <patch|minor> [合わせた木で流す試験 …]
        bash tools/land.sh [--fixes <赤の回の番号>]… --ci   CI の判定だけを読む (終了値: 0 緑 / 1 赤 / 2 読めない)'
bad_usage() {
  echo "$usage" >&2; exit 2
}
repo=ktsm-yt/rmv
url=https://github.com/ktsm-yt/rmv.git

# main の linux (push) と夜の全量 (ci の schedule と workflow_dispatch) を読む。読み方は docs/merging.md の『CI が緑』
check_ci() {
  python3 - "$repo" "$fixes" <<'PY'
import json
import subprocess
import sys

repo, fixes = sys.argv[1], sys.argv[2].split()

def require(ok, reason):
    if not ok:
        raise ValueError(reason)

def gh(path):
    return json.loads(subprocess.check_output(
        ["gh", "api", f"repos/{repo}/actions/{path}&per_page=100"], stderr=subprocess.PIPE, timeout=60))

def runs_of(workflow, event):
    # ponytail: 見るのは直近 100 回まで。100 回さかのぼっても決着していない組は『見ていない』になる
    runs = gh(f"workflows/{workflow}/runs?branch=main&event={event}")["workflow_runs"]
    require(all(r["event"] == event and r["head_branch"] == "main" for r in runs), workflow + " の回の対象が違う")
    return runs

def jobs_of(run):
    data = gh(f"runs/{run['id']}/jobs?filter=all")
    require(len(data["jobs"]) == data["total_count"], f"回 {run['id']} の組の取得が不完全")
    return data["jobs"]

def settled(job):
    # 割り当たらずに終わった組は、実行機の名前も手順も無い
    return job["status"] == "completed" and bool(job["runner_name"] or job["steps"])

def latest(prefix, runs):
    """一番新しい回にある組ごとに、決着した一番新しい (回, 組)。どこにも無ければ (None, None)"""
    # 終わった時刻でなく回の順で選ぶ。古い回の流し直しが、新しい回の赤を隠さないように
    runs.sort(key=lambda r: r["run_number"], reverse=True)
    require(runs, prefix + " の回が 1 つも無い")
    found = {}
    for run in runs:
        jobs = jobs_of(run)
        if not found:
            names = {j["name"] for j in jobs}
            require(names and names == {f"{prefix} {i}/{len(names)}" for i in range(1, len(names) + 1)},
                    f"回 {run['id']} の {prefix} の組が不足")
            found = dict.fromkeys(sorted(names), (None, None))
        for name in found:
            done = [j for j in jobs if j["name"] == name and settled(j)]
            if done and not found[name][0]:
                found[name] = run, max(done, key=lambda j: j["run_attempt"])
        if all(run for run, _ in found.values()):
            break
    return found

try:
    found = latest("linux", runs_of("linux.yml", "push"))
    found |= latest("test", runs_of("ci.yml", "schedule") + runs_of("ci.yml", "workflow_dispatch"))
    count = dict.fromkeys(("緑", "赤", "名指しの赤", "見ていない"), 0)
    for name, (run, job) in found.items():
        if not run:
            kind, detail = "見ていない", "決着した結果が無い"
        else:
            kind = "緑" if job["conclusion"] == "success" else "名指しの赤" if str(run["id"]) in fixes else "赤"
            detail = f"{job['conclusion']} 試行 {job['run_attempt']} https://github.com/{repo}/actions/runs/{run['id']}"
        count[kind] += 1
        print(f"land: {kind} {name} {detail}")
except Exception as e:
    why = (getattr(e, "stderr", None) or b"").decode(errors="replace").strip() or f"{type(e).__name__}: {e}"
    print("land: CI を読めない (" + why.splitlines()[0] + ")", file=sys.stderr)
    sys.exit(2)
print("land: CI は" + ("赤" if count["赤"] else "名指しの赤だけ" if count["名指しの赤"] else "緑") + f" ({len(found)} 組: " + "・".join(f"{k} {v}" for k, v in count.items()) + ")")
sys.exit(1 if count["赤"] else 0)
PY
}

if [ "${1:-}" = --help ]; then
  echo "$usage"; exit 0
fi
fixes=
while [ "${1:-}" = --fixes ]; do
  [[ ${2:-} =~ ^[1-9][0-9]*$ ]] || bad_usage
  fixes="$fixes $2"; shift 2
done
if [ "$*" = --ci ]; then
  check_ci; exit
fi
[[ $# -ge 3 && $1 =~ ^[1-9][0-9]*$ && $2 =~ ^[0-9a-f]{7,40}$ && $3 =~ ^(patch|minor)$ ]] || bad_usage
pr=$1 want=$2 bump=$3; shift 3
cd "$(dirname "$0")/.."
check_origin() {
  local mode
  for mode in --no-push --push; do
    git remote get-url "$mode" --all origin | awk -v url="$url" 'NR != 1 || $0 != url {bad=1} END {exit (bad || NR != 1)}' ||
      die "origin の取得先と送信先は $url だけにする"
  done
}
check_origin

pr_state() {
  gh pr view "$pr" -R "$repo" --json state,isDraft,baseRefName,headRefOid -q '[.state,.isDraft,.baseRefName,.headRefOid]|join(" ")'
}
read -r state draft base sha < <(pr_state)
[ "$state $draft $base" = "OPEN false main" ] || die "PR #$pr は main 宛ての開いた PR ではない ($state draft=$draft base=$base)"
case $sha in "$want"*) ;; *) die "PR #$pr の先頭は $sha で、確かめた $want と違う" ;; esac
check_ci || die "main の CI が緑と読めないので入れない (docs/merging.md)"
title=$(gh pr view "$pr" -R $repo --json title -q .title)

# 手元の checkout・枝・タグに触らないよう、毎回新しい写しで作る (写しは消さない。TMPDIR の掃除に任せる)
T="$(mktemp -d)/rmv"
git clone -q --reference "$(git rev-parse --path-format=absolute --git-common-dir)" -b main "$url" "$T"
cd "$T"
check_origin
git config core.hooksPath .githooks # clone ごとの設定。無いと pre-push の見張りが黙って外れる
git fetch -q origin "refs/pull/$pr/head"
[ "$(git rev-parse FETCH_HEAD)" = "$sha" ] || die "CI を見た後に PR #$pr の先頭が動いた。確かめ直す"
touched=$(git diff --name-only "origin/main...$sha" -- CHANGELOG.md .githooks)
[ -z "$touched" ] || die "PR #$pr は $touched を触っている。節は changes/ に書く。見張り (.githooks) の変更は、変更メモの無い別の PR に分ける"
left=$(git ls-tree -r --name-only origin/main changes)
[ -z "$left" ] || die "main に変更メモが残っている: ${left}。先に版を付ける"
git merge -q --no-ff --no-commit "$sha" || die "最新の main と競合した。枝の持ち主が直す"

[ "$(git rev-parse MERGE_HEAD)" = "$sha" ] || die "確認した PR の merge になっていない"
note=$(git -c core.quotePath=false ls-files changes)
[ -n "$note" ] && [ "$(wc -l <<<"$note")" -eq 1 ] || die "changes/ の変更メモが 1 枚ではない: ${note:-無し}"
[[ $note =~ ^changes/[^/]+\.md$ && -f $note && ! -L $note ]] || die "changes/ 直下の通常の .md ファイルが必要"
grep -q '[^[:space:]]' "$note" || die "$note が空"
if grep -q '^## ' "$note"; then die "$note に『## 』の行がある (見出しは land.sh が付ける)"; fi
cur=$(awk '/^## v/ {print $2; exit}' CHANGELOG.md)
tag=$(git describe --first-parent --tags --abbrev=0 --match 'v*' origin/main)
[ "$cur" = "$tag" ] || die "main の CHANGELOG の先頭 ($cur) と最後のタグ ($tag) が違う。先にそろえる"
[[ $cur =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || die "版の書式が違う ($cur)"
IFS=. read -r x y z <<<"${cur#v}"
case $bump in
  patch) v=v$x.$y.$((z + 1)) ;;
  minor) v=v$x.$((y + 1)).0 ;;
esac

BODY="$(cat "$note")" awk -v h="## $v ($(TZ=Asia/Tokyo date +%F))" '!done && /^## v/ {print h "\n\n" ENVIRON["BODY"] "\n"; done = 1} 1' CHANGELOG.md >"$T.md"
cp "$T.md" CHANGELOG.md
git --literal-pathspecs restore --source=HEAD --staged --worktree -- "$note"
git add CHANGELOG.md
git commit -qm "${title}（${v}） (#$pr)"
merged=$(git rev-parse HEAD)
git tag "$v" "$merged"
for t in "$@"; do bash "$t" || die "合わせた木で $t が落ちた ($T)"; done
# 試験が HEAD や送信設定を変えても、確かめた木とその版だけを送る。
check_origin
[ "$(git config core.hooksPath)" = .githooks ] && [ -x .githooks/pre-push ] || die "pre-push が無効"
git diff --quiet "$merged" || die "試験中に送る木と作業内容がずれた"
[ "$(git rev-parse "refs/tags/$v^{commit}")" = "$merged" ] || die "試験中にタグが動いた"
[ "$(pr_state)" = "OPEN false main $sha" ] || die "試験中に PR の先頭が動いた"
check_ci || die "main の CI が緑と読めないので入れない (docs/merging.md)"
git -c remote.origin.mirror=false -c http.followRedirects=false push -q --atomic --no-follow-tags --recurse-submodules=no origin \
  "$merged:refs/heads/main" "refs/tags/$v:refs/tags/$v" || die "送れなかった。main とタグは片方だけ入る事は無い。main が先に動いたなら同じ行を打ち直す (通信が切れたなら、先に gh pr view $pr で Merged かを見る)"
echo "land: PR #$pr を $v として main に入れた ($(git rev-parse --short "$merged"))"

for _ in $(seq 36); do
  if gh release view "$v" -R $repo --json url -q .url 2>/dev/null; then
    if ! state=$(pr_state 2>/dev/null) || [[ $state != "MERGED "* ]]; then
      echo "land: main とタグは送信済みです。PR #$pr のマージを確認できません。land.sh を再実行せず、gh pr view $pr -R $repo で確認してください" >&2
    fi
    exit 0
  fi
  sleep 5
done
die "main とタグは入ったが、リリース $v が 3 分たっても無い。gh run list -R $repo -w release.yml で見て、赤なら gh run rerun <run> --failed (land.sh は打ち直さない)"
