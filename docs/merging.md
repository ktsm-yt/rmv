# main に入れる時の CI の読み方と land.sh の使い方

変更メモ (`changes/` の 1 枚) が要る PR、変更メモの有る PR と無い PR の入れ方、破壊的な変更を入れる時期、Version の上げ方は、[CHANGELOG.md](../CHANGELOG.md) の先頭のコメントの決まり 9〜11 にある (変更メモの行の書き方は決まり 1〜8。GitHub の表示には出ないので、ファイルの中身を読む)。ここにあるのは、入れる前の『CI が緑』の読み方と、赤の時にする事と、[tools/land.sh](../tools/land.sh) が見る物・見ない物。

## 『CI が緑』の読み方

- PR では CI が起きない。merge の前に、PR の CI を待たない・読まない。見るのは main の CI で、main への push で起きる linux の回 ([linux.yml](../.github/workflows/linux.yml)) と、夜の全量 ([ci.yml](../.github/workflows/ci.yml) の schedule の回と、手で起こした workflow_dispatch の回) の 2 つ
- `bash tools/land.sh --ci` が、この節の読み方で判定だけをする (読むだけ)。終了値は 0 が緑・1 が赤・2 が読めない。組ごとの結果と、その回の URL を出す。CI の応答が取れない・読めない時は緑と言わない
- 2 つのそれぞれで、一番新しい回にある組の名前 (linux 1/3〜linux 3/3、test 1/4〜test 4/4) ごとに、実行機が付いて終わった一番新しい結果 (流し直しの試行も含む) を 1 つ見る。成功なら緑、それ以外 (試験の失敗・時間切れ) は赤。新しさは、回の作られた順、同じ回の中では試行の順で数える
- 動いている途中の組と、実行機が割り当たらずに終わった組は待たない。その組は 1 つ前の決着した結果で見る。決着した結果がどこにも無い組は『見ていない』と出して通す (さかのぼるのは直近 100 回まで)
- 全部の組に赤が無ければ『CI が緑』
- 割り当たらない組の見分け方: 終わっている (completed) のに、実行機の名前が無く、手順が 0。結論は時間切れと同じ cancelled だが、時間切れの組には実行機の名前と手順がある。割り当たらない組が残っただけでも回の結論は failure になるので、組ごとに見る。`gh api 'repos/ktsm-yt/rmv/actions/runs/<回の番号>/jobs?filter=all' -q '.jobs[] | "\(.name) 試行 \(.run_attempt) \(.status) \(.conclusion) 実行機=\(.runner_name) 手順=\(.steps | length)"'`

## 赤の時

- 赤を見る者: main の linux の回は Manager Bot の見張りが 30 分おきに読む。夜の全量は Manager Bot の毎朝 7 時の見回りが読む
- 落ちた組は、見つけた者が落ちた組だけを 1 回流し直す (`gh run rerun <回の番号> --failed -R ktsm-yt/rmv`。回の番号は、赤の行の URL の最後の数字)。流し直しが緑で終わるまでは赤と数える。もう一度落ちたら、その日のうちに直すか戻す
- 赤を直す PR が main に入るまでは、その赤を直す PR 以外は merge しない
- 赤を直す PR は、直す赤の回を `--fixes <回の番号>` で名指しして入れる (回が 2 つ以上なら `--fixes` を重ねる)。変更メモのある PR は `bash tools/land.sh --fixes <回の番号> <PR 番号> <確かめた commit> <patch|minor>`。変更メモの無い PR は `bash tools/land.sh --fixes <回の番号> --ci` が 0 で終わるのを見てから、決まり 9 のとおりに入れる。名指ししていない赤がほかに残っていれば、どちらも止まる
- 赤を直す PR が main に入った後は、直した後の回が終わるのを待たずに、ほかの PR も同じ赤の回を上と同じ形で名指しして入れてよい (Mac の実行機は割り当たらない事が多く、次の結果がいつ出るか決まらないため。linux の赤も同じ)。直した後の回でまた落ちたら、それは別の回の新しい赤なので、前の名指しでは通らない
- 直した後の赤は、linux なら merge で起きる main の回が緑で終わると消える。夜の全量なら次の全量の回が緑で終わると消えるので、早く消したい時は `gh workflow run ci.yml -R ktsm-yt/rmv --ref main` で起こす

## land.sh の使い方

- 使うのは変更メモのある PR だけ。変更メモの無い PR は、`bash tools/land.sh --ci` が 0 で終わるのを見てから、決まり 9 のとおりに入れる
- `<確かめた commit>` には、中身を確かめた PR の先頭の commit を渡す。その後に先頭が動いていれば land.sh が止まる
- land.sh は、main の CI を、上の読み方で始めと push の直前に判定する。名指ししていない赤か、読めない時は止まる
- 最新の main と合わせた木で流れる試験は、引数で渡した試験と、pre-push の test/viewer-scroll.test.sh だけ。ほかに合わせて見たい試験があれば引数で渡す
- 止まったら、出た行のとおりに直す。手の merge・push・タグや `--no-verify` で迂回しない
