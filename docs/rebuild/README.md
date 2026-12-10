# rmv 作り替え 段 0: 材料 (10 分で読む 1 枚)

基点: 444395d (2026-12-01 の main)。動くコードは変えていない。この dir の文書だけを足した。

段 0 は、作り替えの方向 B (同じ repo の中で芯を入れ替える) を進めるかを決める材料を作る段。
型と設計はここでは決め切らない。決めてほしい事は末尾の『決めてほしい事』の表にある。

## B の全体図

上の鎖が今、下の鎖が B。枠の太い所が段 1〜3 で入れ替わる部分。

```mermaid
flowchart LR
  N1[hook] --> N2[返事 1 件 = 1 ファイル] --> N3[一覧を聞かれるたびに全件読んで推定] --> N4[1 枚の画面 index.html]
  B1[hook] --> B2[出来事の記録] --> B3[会話の表 規則は試験で持つ] --> B4[変わった時だけ画面へ送る] --> B5[部品に分けた画面]
  P[つなぎ役 見つける 状態 届ける できること] --> B3
  classDef s1 stroke:#3b82f6,stroke-width:3px
  classDef s2 stroke:#22c55e,stroke-width:3px
  classDef s3 stroke:#f59e0b,stroke-width:3px
  class B5 s1
  class B2,B3,B4 s2
  class P s3
```

- 青の枠 = 段 1 (画面を部品に)。緑の枠 = 段 2 (記録と会話の表)。橙の枠 = 段 3 (つなぎ役を揃える)。
- 会話を第一の単位にする。鍵は会話の ID (Claude の session_id / Codex の thread / Bot の chat)。pane・端末は『今いる場所』という属性。

## 5 つの文書の要点

| 文書 | 何が書いてあるか | 要点 |
|---|---|---|
| [rules.md](rules.md) | 規則の一覧 181 個 (1 規則 1 行) と fix の commit 120 件の仕分け | 日付つきの事故の注釈 109 行・試験 41 本を全部どれかの規則に結んだ。試験の無い規則 22。fix の 44% (53 件) が画面の層 |
| [screen-modes.md](screen-modes.md) | 画面の型 (html / body の状態 class 19 個) と組み合わせ | 幅の型は 6 通り。型を決める所が 6 か所以上に散る。試験が見ていない組み合わせがある |
| [external-surface.md](external-surface.md) | 外から使われている面 (HTTP の受け口 29・state/ のファイル・hook の配線・利用者に約束した設定) | 外の相手が state/ のファイルを直に読む。起動し直しの見張りは直下の `*.ts` しか見ない |
| [contracts.md](contracts.md) | 土台の型 3 枚の下書き (出来事 / 一覧の行 / つなぎ役の口) | 一覧の行の項目 32。会話の鍵 (sessionKey) を通らない行が 5 種。つなぎ役の 54 の名前のうち、4 つの口に入らない物が 27 |
| [estimate.md](estimate.md) | 段 1〜3 の大きさと順の推奨 | 3 段で 12〜24 時間・トークン 2.6 億〜6.1 億 (読み直し込み)・PR 7〜8 本。段 1 を先に推す |

### rules.md

- 層ごとの規則の数: 画面 67・会話の表 37・送信 29・その他 20・つなぎ役 16・返事の読み取り 12。
- 何度も直った所は 2 つで、どちらも fix 20 件。一覧を作る所 (`history`・`historyItems`) とスマホの下の帯。
- 同じ式を hook (Python) と server (TypeScript) が 2 つずつ持つ組がある (K-07)。生死は一覧を作る中で順に何度も上書きされる (K-08)。

### screen-modes.md

- 19 個の class を出すコマンドを頭に書いた。その出力と表が一致する。
- 試験が class を直接読む所は 19 か所。PC の狭い幅で列を開いた時など、見ていない組み合わせを 4-3 に並べた。

### external-surface.md

- 外の相手: foyer の runner (state/ の history・perm・perm-notify を読む)、rmp の受信箱と拡張機能 (GET /sessions・POST /ext/deliver・画面を iframe で開く)、利用者の hook 設定 (hook のパスで配線)、statusline (state/ctx に書く)。ほかに、GET /sessions の鍵の形を読む repo 外の利用者と、文書に無い環境変数で server を起こす repo 外の script がある。
- 文書と食い違う所: 開発メモにある `settings.local.example.json` は repo に一度も入っていない。

### contracts.md

- (a) 出来事の型: 書き手 (hook 5 本と汎用の相手。Bot の返事も stop-to-fragment.py が書く) の項目を出来事の列に写した。
- (b) 一覧の行の型: 実物の /history に出た項目 29 と、コードから拾った項目 32 を突き合わせた。
- (c) つなぎ役の口の型: 54 の名前 (関数 48・定数 5・型 1) を 4 つの口と『どれにも入らない』に仕分けた。

### estimate.md

| 段 | 時間 | トークン (込み / 除く) | PR |
|---|---|---|---|
| 段 1 画面を部品に | 3〜6 時間 | 0.6 億〜1.6 億 / 120 万〜300 万 | 2〜3 |
| 段 2 記録と会話の表 | 5〜10 時間 | 1.2 億〜2.5 億 / 200 万〜450 万 | 3 |
| 段 3 つなぎ役を揃える | 3〜6 時間 + herdr の確かめ 1〜2 時間 | 0.8 億〜2 億 / 150 万〜350 万 | 2 |

- 物差しは 11 月の作り直し 3 回 (#35・#44・#46) の実測。
- 段 3 の前提: herdr 0.9.5 の変化の知らせ (events.subscribe) を受けられるかは未確認。

## 文書とコードの食い違い (見つけた物)

作り替えの前に直すか、作り替えの中で消すかを決める材料。文書はコードの方に合わせて書いた。

| 所 | 文書 | コード |
|---|---|---|
| docs/dev-notes.md の `/paste` | png / jpeg / gif、20 MB まで | mp4・mov・webm・pdf も受け、120 MB まで (server.ts `PASTE_EXT`・`PASTE_MAX`) |
| docs/dev-notes.md の `/open` | 既定のアプリで開く拡張子に .csv .md | 書類 5 種と NUL の無いテキスト全部 (server.ts `DEFAULT_APP_EXT`・`EXEC_EXT`・`open`) |
| docs/dev-notes.md・docs/config.md の 2 列の幅 | 600px 以上 | 720 (ui/mode.js `MOB_SPLIT_MIN`) |
| docs/dev-notes.md の hook の配線 | `settings.local.example.json` を写す | そのファイルは repo に無い |
| docs/dev-notes.md の `latest.json` の項目 | 4 項目 | 返事の記録と同じ項目を全部書く |
| hooks/stop-to-fragment.py の冒頭の説明 | Orca の外の Claude も記録する書き方 | Orca と herdr の外の Claude の返事は記録しない |

ほかの食い違いは各文書の『気づき』の節にある (rules.md K-01〜K-06、screen-modes.md 付記、external-surface.md 5 節)。

## 決めてほしい事

| # | 問い | 選択肢 | 推奨 | 理由 |
|---|---|---|---|---|
| 1 | B を進めるか | A: 段 1 から進める / B: 段 0 で止める / C: 段 2 だけ進める | A | 12〜24 時間で 3 段。段ごとに止められる |
| 2 | 段 1 と段 2 のどちらを先にするか | A: 段 1 が先 / B: 段 2 が先 | A | fix の 44% が画面。物差しが近い |
| 3 | 段 1 の間、index.html を触る他の作業を止めるか | A: 半日〜1 日止める / B: 止めずに分け直す | A | 11 月の 1 回目は分け直しで 2 倍かかった |
| 4 | つなぎ役を何で切るか | A: 場所 (herdr・Orca の端末) / B: 相手 (Claude・Codex・Bot) | 決めない | 段 3 の前に試して決める |
| 5 | Orca と herdr の外の Claude を一覧に入れるか | A: 入れる / B: 今どおり返事は記録しない | B | 今の動きのまま。入れるなら段 2 で足す |
| 6 | state/ の今のファイルを、段 2 の切り替えの後も書き続けるか | A: 書き続ける / B: 外の相手に知らせて止める | A | foyer の runner が直に読む |

1 の理由: 段ごとに今の試験 41 本を通したまま進め、段の終わりで止められる。C は会話の取り違え (fix 26 件) だけを先に消す案で、画面の見通しは良くならない。

2 の理由: estimate.md の『段 1 と段 2 のどちらを先にするか』に表と理由がある。画面の 53 件は直した所の数で、段 1 で減ると見込めるのは主に崩れ 21 件 (詰め直し 21 件は減らない見込み)。段 2 を先にすると index.html とぶつからない利点がある。

4 の理由: 今の peer-*.ts は場所と相手が混ざっている (contracts.md c-4)。Claude は herdr と Orca の両方に居て、Codex の pane は herdr に居る。どちらで切るかは段 3 の前に決めればよい。

型の下書きで迷った所 (段 2・段 3 に入る前に決める) は contracts.md の a-5・b-4・c-4 にある。
