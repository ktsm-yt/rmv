# glossary の絵と表

rmv の部品を足す・変える PR で、`docs/glossary.md` の表と `docs/glossary/` の番号つきの絵 34 枚を repo だけで撮り直す道具。見本データで rmv を立て、playwright で画面を撮り、番号の丸を重ねる。画面はこの道具のある木から作るので、worktree で呼べば直した後の画面で撮れる。本物の state・Orca・herdr には触らない (一時の state と偽の物、空いた port で server を立てる)。

```bash
sh tools/glossary/all.sh                                      # 全部撮る (34 枚)
sh tools/glossary/all.sh pc-1                                 # 1 枚撮る
sh tools/glossary/all.sh pc-1 pc-2 pc-4 pc-5 pc-6 pc-17 sp-1 cut-1  # cut-1 を撮り直す
cp tools/glossary/out/num/pc-1.png docs/glossary/             # 変わった絵だけ写す
python3 tools/glossary/build.py                               # 表を作り直す
```

絵の名前は `pc-1`〜`pc-19`・`sp-1`〜`sp-13`・`float-1`・`cut-1`。`cut-1` は `raw/` の絵から切り出すため、`pc-1`・`pc-2`・`pc-4`・`pc-5`・`pc-6`・`pc-17`・`sp-1` の 7 枚に続けて撮る (足りない絵があれば名前を出して止まる)。撮れた時は `pc-1 [1, 2, …]` のように絵の名前と番号が出て、出ない時は失敗になる (`all.sh` は途中の 1 枚が失敗しても次へ進み、終了コードは 0 のまま)。

撮れた絵は番号だけの `tools/glossary/out/num/` (docs に載せる方) と呼び名入りの `out/named/` (確かめる用) に入る。`out/` と `raw/` は git に入れない。`out/num/` の絵と `docs/glossary/` の絵を開いて見比べ、自分の直しで変わった絵だけを `docs/glossary/` へ写す (時刻の字が毎回変わるため、何も直していなくてもファイルの中身は一致しない。全部は写さない)。

`build.py` は `parts.py` と `shots.json` から `docs/glossary.md` を丸ごと書き直し、切れた参照・参照の無い絵・番号と行の数の差を出す。`docs/glossary.md` は手で直さない (次に流すと消える)。

## 部品を変えた時に直す所

| 変えた物 | 直す所 |
|---|---|
| 呼び名・説明・前の呼び名 | `parts.py` の `PARTS` (番号は並び順なので、新しい部品は最後に足す) |
| 部品の id や class | `parts.py` の `sel` |
| 絵の題 | `parts.py` の `TITLE` |
| どの絵にどの番号を出すか・画面の操作 | `shoot.py` の各絵の所 |
| 見本の会話 | `fixture.py` |
| 丸や線の置き方 | `overlay.py` |

`shots.json` は撮ると書き換わるので手で直さない (commit はする)。

要る物: bun・uv (`playwright`・`pillow`・`numpy` は `all.sh` の `uv run --with` で入る。Python は 3.12 以上)・playwright の Chromium (無ければ `uv run --with playwright playwright install chromium`)・Mac (字は Mac の Hiragino で描く。ほかの機械では字の形と幅が変わり、丸の位置もずれる)。
偽の herdr は `test/side-tabs.test.sh` の中の物 (`STUB` という印で囲んだ所) を抜き出して使う。その試験の偽の herdr を変えたら、ここの撮影も 1 度流す。
