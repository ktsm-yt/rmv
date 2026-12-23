#!/usr/bin/env bash
# changes/ の変更メモを持つ PR を 1 つ main に入れる。最新の main との merge・次の版・CHANGELOG の節・タグを 1 commit で作り、1 回の push で送る。
# 実行前に、既存の小修正の条件を全て満たすか、今回の merge に owner の OK があることを確認する。
# minor は常に owner の OK が必要。決まり 11 を確認して RMV_MINOR_OK=1 を付ける。
set -euo pipefail
die() {
  printf 'land: %s\n' "$*" >&2; exit 1
}
usage='使い方: bash tools/land.sh <PR 番号> <確かめた commit (7 字以上)> <patch|minor> [合わせた木で流す試験 …]'
if [ "${1:-}" = --help ]; then
  echo "$usage"; exit 0
fi
[[ $# -ge 3 && $1 =~ ^[1-9][0-9]*$ && $2 =~ ^[0-9a-f]{7,40}$ && $3 =~ ^(patch|minor)$ ]] || die "$usage"
pr=$1 want=$2 bump=$3; shift 3
repo=ktsm-yt/rmv
url=https://github.com/ktsm-yt/rmv.git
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
check_ci() {
  python3 - "$repo" "$pr" "$sha" <<'PY'
import datetime
import json
import re
import subprocess
import sys
import time

repo, pr, sha = sys.argv[1:]

def require(ok, reason):
    if not ok:
        sys.exit("land: " + reason.splitlines()[0])

def gh(*args):
    try:
        return json.loads(subprocess.check_output(["gh", *args], stderr=subprocess.PIPE))
    except (OSError, subprocess.CalledProcessError, ValueError):
        sys.exit("land: CI が全部緑ではない、または取得失敗 " + args[1])

def collection(path, key):
    data = gh("api", f"repos/{repo}/actions/{path}&per_page=100")
    rows = data[key]
    require(isinstance(rows, list) and len(rows) == data["total_count"], key + " の取得が不完全")
    return rows

def matrix(rows, prefix):
    names = [row["name"] for row in rows]
    total = len(names)
    require(total and set(names) == {f"{prefix} {i}/{total}" for i in range(1, total + 1)},
            prefix + " の組が不足または重複")

def check():
    checks = gh("pr", "checks", pr, "-R", repo, "--json", "name,state,workflow,link")
    runs = collection(f"runs?event=pull_request&head_sha={sha}", "workflow_runs")
    linux = [c for c in checks if c["workflow"] == "linux"]
    mac = [c for c in checks if c["workflow"] == "ci"]
    matrix(linux, "linux")
    for c in checks:
        if c["workflow"] != "ci":
            require(c["state"] == "SUCCESS", c["name"] + " が未成功")

    def run_for(name, rows):
        matches = [r for r in runs if r["name"] == name]
        require(len(matches) == 1, name + " の回を特定できない")
        run = matches[0]
        require(run["event"] == "pull_request" and run["head_sha"] == sha and
                run["path"] == f".github/workflows/{name}.yml", name + " の対象が違う")
        base = f"https://github.com/{repo}/actions/runs/{run['id']}/job/"
        require(all(re.fullmatch(re.escape(base) + "[1-9][0-9]*", c["link"]) for c in rows),
                name + " の check が別の回")
        return run

    run_for("linux", linux)
    # docs だけなら ci.yml は起動しない。
    if not mac and not any(r["name"] == "ci" for r in runs):
        files = gh("api", f"repos/{repo}/pulls/{pr}/files?per_page=100")
        require(len(files) < 100 and all(f["filename"].startswith("docs/") or f["filename"].endswith(".md") for f in files), "docs 以外の変更があるのに ci の回が無い")
        return
    matrix(mac, "test")
    run = run_for("ci", mac)
    last = run["run_attempt"]
    jobs = collection(f"runs/{run['id']}/jobs?filter=all", "jobs")
    require(type(last) is int and last > 0 and len(jobs) == last * len(mac)
            and len({j["id"] for j in jobs}) == len(jobs), "Mac の試行履歴が不完全")
    pending = []
    green = all(c["state"] == "SUCCESS" for c in mac)
    for attempt in range(1, last + 1):
        batch = [j for j in jobs if j["run_attempt"] == attempt]
        matrix(batch, "test")
        for j in batch:
            name, status, result = j["name"], j["status"], j["conclusion"]
            require(j["run_id"] == run["id"] and j["head_sha"] == sha, name + " の対象が違う")
            if attempt == last:
                state = result if status == "completed" else status
                require(any(c["name"] == name and c["link"].endswith(f"/job/{j['id']}")
                            and c["state"] == state.upper() for c in mac), name + " の最新結果が不一致")
            if status == "completed" and (result == "success" or green and attempt < last):
                continue
            if status == "completed" and result == "cancelled" and j["steps"] == [] and j["runner_name"] == "":
                notes = gh("api", f"repos/{repo}/check-runs/{j['id']}/annotations?per_page=100")
                require(any("not acquired by Runner" in n["message"] for n in notes), name + " の未割当を確認できない")
            else:
                require(attempt == last and status in ("queued", "waiting", "pending", "in_progress")
                        and result is None and isinstance(j["steps"], list)
                        and all(s["conclusion"] in (None, "success", "skipped") for s in j["steps"]),
                        f"{name} 試行 {attempt} は {result or status}")
            if attempt == last:
                pending.append(name)
    if pending:
        created = datetime.datetime.strptime(run["created_at"], "%Y-%m-%dT%H:%M:%SZ")
        require(time.time() - created.replace(tzinfo=datetime.timezone.utc).timestamp() >= 1200, "ci 開始から20分未満")
        print("land: Mac 未確認 " + ", ".join(pending))

try:
    check()
except (KeyError, TypeError, ValueError, AttributeError):
    sys.exit("land: CI の応答を読み取れない")
PY
}
check_ci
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
check_ci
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
