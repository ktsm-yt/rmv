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

要る物: bun・uv (playwright は `uv run --with playwright` で入る)・node。
明るい背景で書き出すなら `SCREENS_LIGHT=1`。
狙った状態にならなかった画面 (押すボタンが見つからない等) は `warn:` で出る。ボタンの名前を変えたら `screens.py` の `SCREENS` の表も直す。
