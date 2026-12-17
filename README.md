# rmv (Red Marker Viewer)

<img src="docs/rmv-icon.png" alt="RMV" width="112">

ターミナルで動く Claude Code の返事を、別画面で見やすく表示するビューアです。
返事の途中にコメント（赤ペン）を入れたり、選択肢をクリックで選んだりして、そのまま会話を続けられます。

[herdr](https://herdr.dev)（CLI版）・[Orca](https://github.com/stablyai/orca)・Rex のいずれかの中で動かしている Claude Code に対応しています（Mac 標準のターミナルアプリ等で直接起動した会話は送信先リストに出ません）。

Mac 専用の透過フローティングブラウザ [RMV Float](float/README.md) を同梱しているほか、Tailscale を使えばスマホから同じ画面を見て赤ペンを返すこともできます（[スマホから開く設定](docs/config.md#スマホなど別の端末から開く)）。

![rmv のデモ](docs/demo.gif)

[高画質の動画 (mp4)](docs/demo.mp4)

<img src="docs/mobile-redpen.png" alt="スマホで段をタップして赤ペンを付けたところ" width="300">

## なぜ作ったか

ターミナル上の Claude Code では、返事に出てくる画像をその場で見られず、Mermaid の図も文字（コード）のまま表示されてしまいます。当初Orca にも実験的なチャット表示がありましたが動作が不安定だったため、返事をより見やすく表示する専用の画面を作ることにしました。

進化の早いAgentOSの開発は他所に任せ、人の体験だけを持ち越してロックインから独立して使う、という思想で開発しています。

「赤ペン」というアイデアは、[まさおさん](https://x.com/AI_masaou) の akapen へのリスペクトです。作業前に出した案へ赤（訂正・回答）を入れる体験を、毎回のやり取りに持ち込んでいます。

## 使い方

RMV Float、Orca のフローティングブラウザ、または普段使っているブラウザ（Chrome 等）で `http://127.0.0.1:4310` を開いておきます。（※Chrome で Vimium などのキーボード拡張を入れている場合はショートカットが競合することがあります）

返事の段落をクリックしてコメントを書き、`⌘Enter` で送ると Claude Code へそのまま入力されます。何箇所かにまとめて赤ペンを付けて送ったり、A / B / C などの選択肢を数字キー1つで返答したりできます。

![赤ペンで段落に指摘を付けたところ](docs/redpen.png)

### 画面の見方

- **サイドバー（右端）**: 
  - マウスを乗せると開き、`☰` を押すと開いたままにできます。
  - `＋` からフォルダを選んで新しい Claude Code を起動できます。送り先が Rex の会話の時は Rex に、ほかは herdr の pane に起動します。複数のプロジェクトを同時に動かしていても、返事が来た順に並びます。
  - `⇆` で表示場所を左右入れ替えられます。
- **パネル入力欄**: 
  - 普通のメッセージ送信のほか、ドラッグや `⌘V` でスクショなどの画像を貼り付けたり、`/` を打って skill やコマンドを候補から選べます。
  - 送信ボタン横のメニューで、使うモデルや思考の深さ（effort）も切り替えられます（入力中や許可待ちの時は切り替わりません）。context の使用量もここで確認できます。
  - context の使用量は「189k · 47%」のように出ます。% は自動の圧縮が始まる線までの割合、色は量が増えて読み取りが落ちてくる目安です（黄 300k〜・赤 500k〜）。
- **サイドチャット**: 
  - 返事の右上にある `＋` を押すと、その返事について別枠で質問できます。元の会話には混ざらないので、ちょっとした確認に向いています。
  - 赤ペンの行メモの `💬` を押すと、指した行を引用して質問できます（herdr か Rex の中で動かしている会話で使えます）。
- **画像ギャラリー（右下）**: 会話の中で使った画像・動画（MP4・MOV・WebM）・PDF・Mermaid の図が新しい順に並びます。動画は元ファイルが残っている間、▶ から別のタブで開けます。
- **Bot通知欄**: Orca の Bot が確認を待っている時や完了した時に、画面上に1行でお知らせが出ます（[設定方法](docs/config.md#bot-の判断待ちと完了を出す)）。

![サイドバーを開いたところ](docs/projects.png)

<img src="docs/skills.png" alt="パネル入力欄で / を打って skill の候補を出したところ" width="360">

![サイドチャットで、返事について質問しているところ](docs/side-chat.png)

### よく使うショートカットキー

MacBook のトラックパッドと、Karabiner-Elements などで『修飾キー + hjkl』を矢印キーに、修飾キーの単押しを `Esc` に割り当てたキーバインドで使うことを想定しています。素の矢印キーと `Esc`、マウスでもそのまま使えます。
入力欄の外をクリックした状態で使えます（`⌘Enter` と `Ctrl+N` は入力欄の中でも、`⇧⌘Enter` は赤メモの中でも効きます）。

| キー                             | 動作                                                                                                  |
| :------------------------------- | :---------------------------------------------------------------------------------------------------- |
| `cmd+J` (Orca)                 | フローティングブラウザを開き、最新の返事を表示                                                        |
| `←` `→`                    | 前の返事 / 次の返事へ移動                                                                             |
| `↑` `↓`                    | 会話（セッション）を切り替え                                                                          |
| `1`〜`5`                     | クイック返答（1=A / 2=B / 3=C / 4=全推奨 / 5=続き）                                                   |
| `6`〜`0`                     | よく使うコマンドを送信（初期値: 6=`/compact`, 7=`/exit`。[変更方法](docs/config.md#キーの割り当て)） |
| `y`                            | 許可待ちの操作を「許可」する                                                                          |
| 段落をクリック                   | 赤ペンの行メモを付ける                                                                                  |
| `⌘Enter`                      | 赤ペンやパネル入力欄の内容を送る                                                                        |
| `⇧⌘Enter`                     | 行メモをサイドチャットへ送る（赤メモの中ならその行メモ、欄の外なら一番新しい行メモ。サイドボタンと同じ） |
| `Esc`                          | 赤ペンの行メモを新しいものから1つ消す                                                                   |
| `r` / `Shift+R`              | 返事の読み上げ（開始・停止 / 一時停止・再開）                                                         |
| `Ctrl+N`                       | 新しく始めるフォルダ一覧を開く（`↑` `↓` + `Enter` で起動）                                    |
| `Ctrl` + `+` / `-` / `0` | 画面の拡大・縮小・リセット（倍率を記憶します）                                                        |
| 画像ギャラリーの画像・図               | 全画面表示（`←` `→` で前後へ、`Esc` で閉じる）                                                |
| `g`                            | 画像ギャラリーの一番新しい絵か図を全画面表示                                                          |

## Low-Load 出力スタイルと組み合わせる

「出力スタイル」は、Claude Code の返事の書き方を決める設定です。同梱の [Low-Load](output-styles/low-load.md) を入れておくと、返事の書式が毎回そろって、rmv 上でカードや押せるボタンとしてきれいに表示されます。

```bash
mkdir -p ~/.claude/output-styles
cp output-styles/low-load.md ~/.claude/output-styles/
```

コピー後、Claude Code の `/config` から Output style に `Low-Load` を選んでください。

| 返事の書き方                                                             | rmv での見え方                                                           |
| :----------------------------------------------------------------------- | :----------------------------------------------------------------------- |
| `1\.` `2\.` / `ⅰ` `ⅱ`                                          | 左に丸番号が付いたカード / 字下げされた項目                              |
| `🔴` `🟡` `🟢`                                                     | 段落の左端に付く色の帯                                                   |
| 1列目が `A`〜`E` の表                                                | クリックして選んだり、コメントを付けたりできる表（スマホではカード表示） |
| `**決めること**` の選択肢行                                            | クリックで選べるボタン（`問い: 案A / 案B (推奨)` の書式）              |
| `1-A: 説明` の次の行に画像パス                                         | 同じ番号の画像を横に並べて比較表示                                       |
| `ⅰ 説明` の次の行に画像パス、が2つ以上続く                                    | 横に並べて比較表示（幅に応じて最大3列）                                    |
| mermaid                                                                  | 図として表示（クリックで全画面）                                         |
| 画像・動画の絶対パス                                                     | その場に表示                                                             |
| 1行に複数の画像パス                                                      | 横並び表示（スクショの前後比較などに便利）                               |
| `検証:` `DECIDE:`                                                    | 下部の小さな注記                                                         |
| `終了: OK` / `終了: NG (返事待ち: …)` / `終了: NG (結果待ち: …)` | 状態アイコン（完了 / 返事待ち / 作業待ち）                             |
| 末尾の `話題:`                                                         | ヘッダートップの時刻横に表示（本文や読み上げには出ません）               |

自分の出力スタイルを使っている場合も、同じ書き方をすれば同じように表示されます。ボタンになる行の細かい決まりと、押した時の動きは [docs/config.md](docs/config.md#選択肢ボタンの決まりと動き) にまとめています。

![Low-Load の返事を描いたところ。段の丸番号と、案の表](docs/reply.png)

![mermaid のシーケンス図を描いたところ](docs/sequence.png)

![返事に出てきたスライド 7 枚を 2 列に並べたところ](docs/images.png)

## 仕組み

```mermaid
flowchart LR
  claude[herdr の pane の Claude Code] -- Stop hook --> state[state/ に返事を保存]
  state --> server[server.ts]
  server --> page[ブラウザの index.html]
  page -- 赤ペン / 数字キー --> server
  server -- herdr pane send-text --> claude
```

AI に画面用の HTML を作らせるのではなく、Claude Code の自動実行機能（hook）で保存した返事のテキストを、rmv の画面が2秒ごとに読み込んで表示しています。

図は herdr の例です。赤ペンや数字キーの送り先は、Claude Code が動いている場所（herdr の pane / Orca のターミナル / Rex）に合わせて切り替わります。

場所の部品と相手の部品の分け方、agent を足す手順、ほかの作りとの違いは [docs/architecture.md](docs/architecture.md) にまとめています。

## セットアップ

### 一番かんたんな方法

今使っている Claude Code に次のように頼むと、ダウンロードから設定まで自動で進めてくれます（herdr が入っていなければ、その導入も進めてくれます）。

> `https://github.com/ktsm-yt/rmv` を入れて使えるようにして

終わったら、下の手順3（ブラウザで開いて使ってみる）へ進んでください。

### Windowsで使う

※WindowsのClaude Codeへ：Windowsでの導入を進める時は、[docs/windows.md](docs/windows.md)の手順に進んでください。

rmvはWindowsではWSL（Windowsの中で動くLinux）の中で動きます。PowerShellで直接起動したClaude Codeの会話はrmvに出ません。

#### 入れ方

今使っているWindowsのClaude Codeに、Macと同じく次の一言を頼んでください。LinuxやWSLの知識は要りません。ClaudeがWSLの導入から進めます。

> `https://github.com/ktsm-yt/rmv` を入れて使えるようにして

途中で自分がやることは4つです（WSLを使ったことがあるPCでは1〜3は要りません）。

1. 管理者の許可で「はい」を押す
2. 再起動して同じ文をもう一度頼む（続きから進みます）
3. Linuxのユーザー名とパスワードを決める（パスワードは打っても画面に出ません）
4. WSLの中のClaude Codeにログインする

#### 毎日の始め方

デスクトップにできる「rmv」のアイコンを押すと、ブラウザでrmvが開き、黒い画面でherdrが始まります。その黒い画面に`claude`と打ってください。

#### 知っておくこと

- Windows側のClaude Codeの設定と過去の会話はWSL側に引き継がれません。
- Macとの違い：画像はファイルの場所を文に足してClaudeに渡します。送信のショートカットは`Ctrl+Enter`、画像の貼り付けは`Ctrl+V`です。`Ctrl+N`はブラウザの新しいウィンドウが開くので、新しい会話は右端のサイドバーの`＋`から始めてください。RMV Float（専用の浮く窓）とRexはMac専用です。

### 自分でセットアップする場合

#### 必要なもの

- macOS（Windows は上の[Windowsで使う](#windowsで使う)へ）
- [Bun](https://bun.sh)
- python3
- Claude Code
- [herdr](https://herdr.dev) の CLI 版（`brew install herdr`）
  - ※ herdr の公式サイト先頭にあるアプリ版（`hc` / `brew install --cask herdr-app`）では動きません。CLI 版が入っているかは `command -v herdr` で確かめられます。
  - ※ Orca または Rex の中で使う場合は herdr なしでも動きます。

#### 手順

1. **ダウンロードして自動起動をオンにする**

   ```bash
   git clone https://github.com/ktsm-yt/rmv.git ~/rmv
   cd ~/rmv && bash launchd/install.sh
   ```

   Mac にログインした時にバックグラウンドで自動起動するよう登録されます（ログ: `~/Library/Logs/harness-rmv.log`）。macOS の「バックグラウンドでのアクティビティ」という通知が出ますが、正常な動作なのでそのままで大丈夫です。
   `install.sh` をもう一度実行すると、登録し直しになります。
   常駐させずに手元で試したい場合は、代わりに `bun run server.ts` で起動します。

   ※ プログラム本体（`.ts` や `launchd/harness-rmv`）が更新されると、処理中の送信を待ってから自動で再起動します。
2. **Claude Code の設定ファイルに hook を追加する**

   `~/.claude/settings.json` の `hooks` に以下を追記します（すでに `Stop` などの設定がある場合は、上書きせず `[...]` の中に並べて追加してください。パスは clone した場所に合わせます）。

   ```json
   {
     "hooks": {
       "Stop": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/stop-to-fragment.py", "timeout": 5 }, { "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
       ],
       "SubagentStop": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/stop-to-fragment.py", "timeout": 5 }] }
       ],
       "PermissionRequest": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
       ],
       "PostToolUse": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
       ],
       "PostToolUseFailure": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
       ],
       "UserPromptSubmit": [
         { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }, { "type": "command", "command": "python3 ~/rmv/hooks/prompt-state.py", "timeout": 5 }] }
       ],
       "SessionStart": [
         { "matcher": "startup|clear", "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/session-wait.py", "timeout": 5 }] }
       ]
     }
   }
   ```

   <details>
   <summary>それぞれの役割を見る</summary>

   - `Stop`: 返事の保存と、許可待ち表示のリセット
   - `SubagentStop`: 上部「Agent」サイドバータブでの subagent 報告の表示（任意）
   - `PermissionRequest` / `PostToolUse` / `PostToolUseFailure`: 許可ボタンの表示制御
   - `UserPromptSubmit`: 自分が送った指示を返事の上に表示
   - `SessionStart`: 起動直後の会話 (Rex は /clear の直後も) を「待機中」として表示

   </details>

   **要対応 (v0.41.15 から):** 前から使っている人は、`~/.claude/settings.json` の `SessionStart` の matcher を `startup` から `startup|clear` に直してください。直さない人は今のまま (Rex の画面で /clear した後は、その画面で 1 回打つまで rmv から送ると断られるだけ) です。
3. **ブラウザで開いて使ってみる**

   ブラウザで `http://127.0.0.1:4310` を開きます。
   そのあと `herdr`（または Orca / Rex）の中で `claude` を起動して1回話しかけると、送信先リストに表示されます。

   新しい見た目が標準です。[従来の見た目への切り替え方](docs/config.md#この端末)も確認できます。

   ※ herdr を初めて起動すると、連携（agent integrations）の設定画面が出ます。Claude の連携は入れても入れなくても rmv は動くので、`Enter` で入れても `Esc` で閉じてもかまいません。

読み上げの声・スマホ連携・Bot や Agent の振り分け・ショートカットキー変更などの詳しい設定は `state/config.json` に書きます。書き方は [docs/config.md](docs/config.md) にまとめています。

## 外部ツールとつなぐ

### rmp (Red Marker Page) とつなぐ

Chrome 拡張機能の [rmp](https://github.com/ktsm-yt/rmp) と組み合わせると、見ている Web ページや PDF に赤ペンを入れて Claude へ送り、rmp のサイドパネル上の rmv でそのまま返事を読む、という流れがブラウザ1つで完結します。

![ページに赤を入れながら、サイドパネルの rmv で返事を読んでいるところ](docs/rmp-sidepanel.png)

つなぐには、`state/env` ファイルに以下を1行書いて rmv を再起動します。

```sh
RMV_EXT_ORIGINS=chrome-extension://kgdkanfbaiakfcncpfdllehhenoplheg
```

再起動のコマンドはこちらです。

```bash
launchctl kickstart -k gui/$(id -u)/com.ktsm.harness-rmv
```

### ターミナルアプリごとの対応違い

- **herdr**: 該当する画面（pane）へ直接届けます（閉じていれば誤って別の画面に送らずエラーにします）。`herdr` コマンドが PATH に通っていない場合は、`~/.claude/settings.json` の `env` と `state/env` の両方に `RMV_HERDR_BIN=<herdrのパス>` を書いてください。
- **Orca**: フローティングブラウザ（`cmd+J`）と連携でき、赤ペン・許可ボタンともに使えます。Orca の作業役（Orca の Bot が渡した Worker）の許可待ちは、Orca の設定『Let coordinators approve worker permission prompts』を ON にすると、行の『Bot許可』ボタンで通せます。
- **Rex**: 送信先リスト表示・赤ペン・パネル入力欄からの送信・許可ボタン・モデル切替・サイドチャット（`💬`）・新規セッション（`＋`）・外部ツール連携が使えます（質問と計画の承認は、行に並ぶ回答ボタンで答えます。質問が 2 つ以上・複数選べる質問・自由に書く答えは Rex の画面で答えます）。サイドチャットの会話は、Rex の専用の session `rmv-side` にまとめて起動します。

それぞれの細かい挙動は [docs/config.md](docs/config.md) にあります。

<details>
<summary>開発者向け：外部ツールからAPIで連携する（/sessions・/ext/deliver）</summary>

他のローカルツールやブラウザ拡張から、動いている会話の一覧を取得したり、決まった形のコマンドを送ったりできます。一覧は Web ページからは読めず、コマンドの送信は許可した拡張機能からだけ受け付けます。

- **`GET /sessions`**: 実行中セッションの一覧（セッションID・ターミナル・フォルダ・pane 名・冒頭40字・状態・送信可否など）を返します。Agent 用セッションやプロンプト本文は含まれません。
- **`POST /ext/deliver`**（opt-in）: 初期状態では閉じています。`state/env` の `RMV_EXT_ORIGINS` に許可する拡張機能の origin（拡張機能ごとの識別子）を書いて再起動すると有効になります。`{"sid": "...", "ticket": "YYYYMMDD-HHMMSS-NNNNNN"}` を送ると `/rmp <ticket>` をターミナルへ打ち込みます。
  - 誤送信を防ぐため、対象セッションの不一致（`stale`）、許可待ち中（`permission pending`）、入力欄に書きかけがある（`draft`）、状態未確認（`unverified`）の場合は送信せず `409` を返します。

応答の形やエラーの条件など、仕様の全文は docs/config.md の [外部ツールから一覧を読む](docs/config.md#外部ツールから一覧を読む) と [外部ツールから端末へ合図を送る](docs/config.md#外部ツールから端末へ合図を送る) にあります。

</details>

## 注意・テスト

- `127.0.0.1`（自分の Mac の中だけ）で動いていますが、パスワード認証などはないため、外部ネットワーク（LAN 等）へ公開しないでください。
- 返事に出てきた画像・動画・PDF を表示するため、ホームフォルダ配下と一時フォルダのファイルを読み取ります。
- 返事の履歴は `state/` フォルダに直近200件まで残ります。

```bash
bash test/akapen.test.sh
```

## ライセンス

MIT
