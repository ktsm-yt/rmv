# 全画面の手直しページ

見本データで rmv を立ち上げ、20 画面 (スマホ 1 列 6・PC 広い 6・ほかの幅 6・返事の全文 2) を暗い背景で書き出し、tenaoshi の手直しのページで開く。
画面はこのコマンドのある repo から作るので、worktree で呼べば直した後の画面で作れる。
本物の state・Orca・herdr には触らない (一時の state と stub、空いた port で server を立てる)。

```bash
TENAOSHI=<tenaoshi.mjs のパス> tools/screens/open.sh [sp,pc,etc,full]
```

| env | 中身 |
|---|---|
| `TENAOSHI` | tenaoshi.mjs のパス。無ければ HTML の書き出しまでで止まる |
| `TENAOSHI_ROOT` | 手直しの記録の置き場。無ければ tenaoshi の既定 |
| `CHROME_BIN` | 焼くのに使う Chrome。無ければ playwright が入れた headless shell を探す |
| `SCREENS_LOOK` | `new` で新しい見た目 (`?look=new`) で書き出す。手直しの記録も `rmv-screens-new-<記録>` に分ける。`old` で `?look=old` を付けて今の見た目。無ければ今の見た目 |
| `RMV_DESIGN_DIR` | 新しい見た目の見本 (design-system) の場所。渡した時だけ `frame.html` の pcA・spB・etcB を `<出力>/design/` に撮る |
| `SCREENS_NOW` | 見本データの時刻とページの時計をこの日時 (ISO) に固定する。前と後を絵で見比べる時は、直前に取った今の時刻を両方に渡す (許可待ちは 30 分で消える) |

要る物: bun・uv (playwright は `uv run --with playwright` で入る)・node。
明るい背景で書き出すなら `SCREENS_LIGHT=1`。
画面ごとに全要素の矩形と角丸と『送信先リスト・稼働リストの行の中か』『稼働リストの会話の行の箱 (#tstat .lives) か』『パネル入力欄の子孫か』『行メモ・余白・まとめ送信枠・畳んだ時に入れ替わる部品か』『サイドバーの子孫か』『会話チップまたは最新か』を `<記録>/<key>-rects.json` に書く (今と新の並びの比べは test/look-screens.test.sh)。広い PC の E では、サイドチャットが余白に入るかを新旧それぞれで確かめるため、余白の幅も `screens.json` の `sideWidth` に記録する。
狙った状態にならなかった画面 (押すボタンが見つからない等) は `warn:` で出る。ボタンの名前を変えたら `screens.py` の `SCREENS` の表も直す。

## 2 つの木の比べ

```bash
git archive <前の commit> | tar -x -C <① の木>   # ① の木は新しい名前の dir に作る
tools/screens/compare.sh <① の木> [出力 dir]
```

① (前) とこの script のある木 (②) を、② の `screens.py` で同じ時刻に書き出して比べる。UI 刷新の各ステップの証拠を 1 回取る道具で、常に回る試験ではない (① は CI に無い)。

| 比べ | 見る事 |
|---|---|
| 対照 | ① を 2 回書き出して差 0。揺れたら止まる |
| 今 | look なし・`?look=old` のそれぞれで、20 画面の絵の画素・矩形・固めた HTML (`<style>` と port を除く) が ① と ② で同じ。送信先リストと稼働リストの innerHTML の全文 (Bot の行・許可待ち・返事待ちのある稼働リストを畳んだ時と開いた時) も同じ |
| 新 | `?look=new` の広い PC 以外の 13 画面 (sp・etc の A〜F、full B) は絵・矩形・HTML の差 0。広い PC 7 画面はサイドバーの中だけ除いて絵・矩形・HTML を比べる |

どの書き出しにも許可待ちの行 (term_b) がある事も見る (server の時計で 30 分過ぎると消える)。全部で 7 回書き出す。比べの中身は `compare.py`。
