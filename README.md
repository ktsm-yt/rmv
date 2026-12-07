# rmv (Red Marker Viewer)

<img src="docs/rmv-icon.png" alt="RMV" width="112">

Claude Code の返事を「見て分かる」形に描き、赤ペンでそのセッションの端末へ返すビューアです。
Claude Code を [herdr](https://herdr.dev) (端末版、`brew install herdr`) の pane の中で動かすと、赤ペンも許可ボタンもその pane に直接届きます。
[Orca](https://github.com/stablyai/orca) の端末の中で動かしても、両方届きます。
Rex の中では赤ペンは届きますが、許可ボタンは使えません (詳しくは [外部ツールとつなぐ](#外部ツールとつなぐ))。
herdr・Orca・Rex のどれの中でもない素の端末で動いた会話は、一覧に出ません。
（Chrome 等でも見れますが、vimium 等ショートカットの競合注意）

専用透過ブラウザ [RMV Float](float/README.md) (macOS ネイティブ) も同梱しています。
Tailscale で中継すれば、スマホからも同じ画面で返事を読み、赤ペンを返せます ([スマホなど別の端末から開く](docs/config.md#スマホなど別の端末から開く))。

![rmv のデモ](docs/demo.gif)

[高画質の動画 (mp4)](docs/demo.mp4)

<img src="docs/mobile-redpen.png" alt="スマホで段をタップして赤ペンを付けたところ" width="300">

## なぜ作ったか

ターミナルの Claude Code では、返事に出てくる画像がその場で見られません。
mermaid の図も、コードのまま表示されます。
Orca には実験的なチャット表示がありますが、不安定です。
そこで、返事だけを描くページを横に置いたり、ショトカで表出させることにしました。

「赤ペン」は、まさおさんの [akapen](https://github.com/AI-Driven-R-D-Dept/akapen) へのリスペクトです。
akapen は、作る前に 1 案を人に見せて、赤 (回答・訂正) をもらってから作る skill です。
rmv では、その赤を入れる体験を毎回の返事に持ち込んでいます。

## 僕の使い方

Orca のフローティングブラウザに rmv を開いておきます。
herdr だけの時は、ブラウザのタブか窓に `http://127.0.0.1:4310` を開いておき、herdr の pane で Claude を起動します (`cmd+J` は Orca の時だけ)。
キーは入力欄の外で押します。

| 操作 | 何が起きるか |
| --- | --- |
| `cmd+J` (Orca) | フローティングブラウザが開き、最新の返事が見える |
| `←` `→` | 返事の履歴をさかのぼる / 新しい方へ戻る |
| `↑` `↓` | セッションを切り替える |
| `1`〜`5` | そのセッションへ即返答 (1 = A / 2 = B / 3 = C / 4 = 全て推奨 / 5 = 続き)。4 のボタンの字は『全推奨』 |
| `6`〜`0` | よく使うコマンドを送る (既定は 6 = /compact / 7 = /exit) |
| `y` | 許可待ちの「許可」ボタンを押す |
| 段落をクリック | 赤ペンのピンが立つ。ひとこと書いて送ると、そのセッションへ打ち込まれる |
| `⌘Enter` | 赤ペンやチャット欄に書いたものを送る |
| `Esc` | 赤ペンのピンを新しいものから 1 つ外す |
| `r` | 表示中の返事を読み上げる。もう一度押すと止まる |
| `Shift+R` | 読み上げを一時停止する。もう一度押すと続きから読む |
| `Ctrl+N` | 新規セッションのフォルダ一覧を開く (入力欄の中でも効く)。`↑` `↓` で選んで `Enter` で起動、`Esc` か もう一度 `Ctrl+N` で閉じる |
| `Ctrl+` `+` / `-` / `0` | 画面を拡大 / 縮小 / 元に戻す。拡大率は次に開いた時も残る (Chrome のサイドパネルでは `⌘+` がタブ側の拡大になるため) |
| ギャラリーのカードを押す | 全画面で開く。`←` `→` で前後へ、`Esc` で閉じる |

選択肢の表 (A / B / C) が出たら、`3`〜`5` を 1 回押すだけで返事ができます。
長い指摘は、段落ごとに赤ペンを付けてまとめて送ります。
`6`〜`0` には、自分のよく使うコマンドを置けます ([キーの割り当て](docs/config.md#キーの割り当て))。

![赤ペンで段落に指摘を付けたところ](docs/redpen.png)

### 画面の各部

右端の細い帯はプロジェクトの一覧で、上の ☰ ＋ にマウスを乗せると重ねて開きます。☰ で列として開いたままにでき、⇆ で左右を入れ替えられます。
複数の repo で Claude を並走させていても、返事が来た順に並びます。
＋ を押すと、選んだフォルダで新しい Claude Code を起動できます。

![プロジェクト一覧を開いたところ](docs/projects.png)

右のチャット欄からは、自由文をセッションへ送れます。
`/` を打つと skill とコマンドの候補が出ます。
クリップボードの画像は `⌘V` で貼れます。
送り先のモデル・エフォートと context の使用量も、ここに出ます。
送信ボタンの左のプルダウンで、送り先のモデル・エフォートを切り替えられます。
入力欄に書きかけがある時と、許可待ちの時は切り替えず、理由を出します。

<img src="docs/skills.png" alt="チャット欄で / を打って skill の候補を出したところ" width="360">

Orca の Bot の判断待ちと完了は、許可待ちの行と同じ所に 1 行ずつ出ます。
頼んだ会話を閉じていても気づけ、押すと問いと返事が開きます ([Bot の判断待ちと完了を出す](docs/config.md#bot-の判断待ちと完了を出す))。

右下のギャラリーには、セッションで使った画像・PDF と、返事に出てきた mermaid 図が新しい順に並びます。

## Low-Load 出力スタイルと組み合わせる

出力スタイルは、Claude Code の返事の書き方 (順番・箇条書き・締めの行など) を決める設定です。
同梱の出力スタイル [Low-Load](output-styles/low-load.md) を入れると、rmv はその書式を毎回同じ位置に描くので、返事の見え方がそろいます。

| 返事の書式 | rmv での見え方 |
| --- | --- |
| `1\.` `2\.` の段落番号 | 左の丸番号。段ごとにカードになる |
| `ⅰ` `ⅱ` の箇条書き | 字下げした項目 |
| 🔴 🟡 🟢 | 段の左の色帯 (🔴 は赤帯)。段の頭の丸は見せず帯だけで示す (帯と違う色の丸・項目や表の中の丸は見せる) |
| 1 列目が `A`〜`E` の表 | 表 (スマホは 1 案 2 行のカード。1 行目に記号・題・理由・Tier、2 行目に手軽さ・効果などの値)。行を押してピン留めし、ひとことで選ぶ (スマホのカードは押すと選んだ印だけ付き、欄は右下の『＋』で開く) |
| `**決めること**` (後ろに括弧の説明が続いてもよい) の『問い: 選択肢 / 選択肢』の行 | 選択肢が押せる札 |
| mermaid | 図として描画 (押すと全画面) |
| `検証:` `DECIDE:` の行 | 下端の小さな注記 |
| 最後の `終了: OK` / `終了: NG (返事待ち: …)` / `終了: NG (結果待ち: …)` の行 | 一覧の会話の印。閉じてよい / 返事が要る / 作業待ち に分かれる |
| 末尾の `話題:` の行 | 上の帯の時刻の隣 (入りきらない時は帯のすぐ下)。本文と読み上げには出ない |
| 画像・動画の絶対パス | その場に表示 |

札の区切りの決まり (同梱の low-load.md の『返事の締め』にある 1 行。自分の出力スタイルを使う時は、この 1 行を足すと札になる):

『決めること』の ⅰ〜 の行で選ばせる時は『問い: 選択肢 / 選択肢 (推奨)』と書く。rmv は最後の『: 』より後ろを前後に空白のある『 / 』で切り、2 つ以上に分かれた行だけを押せる札にする。選択肢の中に『: 』と『 / 』を書かず、最後の選択肢の後ろに文を続けず、推奨は選択肢の末尾の『 (推奨)』だけで示す。

選択肢の絵の組の決まり (同梱の low-load.md の『書き方』9 にある): 『1-A: 何の画面か』の行の次の行にパスだけを書くと (絵の無い案は『1-B: 絵なし』)、rmv は同じ番号の案を 1 つの組にして横に並べる。同じ問いの絵の行は間に文を挟まずに続けて書き (空行はよい)、推奨は『決めること』の選択肢の頭に同じ記号を書いて示す (『1-A 一覧を畳む (推奨)』)。選択肢が全部その番号で始まる『決めること』の行がちょうど 1 つある問いは、組の頭に問いの題と同じ札も出る。

札を押すと、札に選んだ印が付いてその行がピンになります。ひとことの欄は開かず、入力欄に焦点も移しません。そのまま送ると、選択肢の字が送る文に入ります。同じ行の別の札で入れ替え、同じ札をもう一度押すと外れます。字を足したい時は、選んだ行の『＋ ひとこと』を押すと空の欄が開き、送る文では選択肢の字の後ろに足した字が付きます (何も足さずにもう一度押すと欄だけ畳み、選択は残ります)。札と札の間の隙間を押しても何も起きません。スマホの幅では、札は 1 行 1 つの一覧になり、左の丸印 (○ / ●) で選んだかを示し、行の幅いっぱいが押せます。『＋ ひとこと』は選んだ行の右端に出ます。

![Low-Load の返事を描いたところ。段の丸番号と、案の表](docs/reply.png)

シーケンス図も、ターミナルでは出ない図としてそのまま描けます。

![mermaid のシーケンス図を描いたところ](docs/sequence.png)

1 行に画像のパスを複数書くと、横に並べて表示します。
スクショの前後比較や、画面ごとに 1 枚ずつ並べる時に便利です。

![返事に出てきたスライド 7 枚を 2 列に並べたところ](docs/images.png)

出力スタイルの入れ方:

```bash
mkdir -p ~/.claude/output-styles
cp output-styles/low-load.md ~/.claude/output-styles/
```

Claude Code の `/config` で Output style に `Low-Load` を選びます。
書式を AI 任せにせず固定の型に寄せているので、ページの見た目が毎回ぶれません。

## 仕組み

```mermaid
flowchart LR
  claude[herdr の pane の Claude Code] -- Stop hook --> state[state/ に返事を保存]
  state --> server[server.ts]
  server --> page[ブラウザの index.html]
  page -- 赤ペン / 数字キー --> server
  server -- herdr pane send-text --> claude
```

送り先は、Claude が動いている場所で決まります: herdr の pane (`herdr pane send-text`) / Orca の端末 (`orca terminal send`) / Rex の block。

AI には HTML を書かせません。
返事の markdown をそのまま保存し、決まった型のページが 2 秒ごとに取り込んで描きます。

## セットアップ

Claude Code に「https://github.com/ktsm-yt/rmv を入れて使えるようにして」と頼むと、Claude がこの README を読んで手順 1・2 を済ませます (herdr が無ければその導入も)。

必要なもの: macOS / [Bun](https://bun.sh) / python3 (macOS の Command Line Tools に入っている。無ければ `xcode-select --install`) / Claude Code / [herdr](https://herdr.dev) の端末版 (`brew install herdr`)

- Claude Code は herdr の pane の中で起動します。herdr の外 (素の端末) で動いた会話は、一覧に出ません。Orca の端末か Rex の中なら、herdr が無くても一覧に出て送れます。
- herdr は `brew install herdr` で入る端末版だけで動きます。herdr.dev の先頭にある app 版 (`hc`、`brew install --cask herdr-app`) では動きません (rmv が使う `herdr` コマンドと pane の印が入らないため)。入っているかは `command -v herdr` で見られます。

1. clone して、常駐させます (launchd に登録し、ログイン時に自動で起動します。ログは `~/Library/Logs/harness-rmv.log`)。

   ```bash
   git clone https://github.com/ktsm-yt/rmv.git ~/rmv
   cd ~/rmv && bash launchd/install.sh
   ```

   macOS の『バックグラウンドでのアクティビティ』の通知 (「"harness-rmv" はバックグラウンドで実行できます」) が出ますが、正常です。
   2 回目以降に `install.sh` を流すと入れ直しになります (同じ名前の登録を止めてから入れ直す)。
   常駐させずに試すだけなら、代わりに `cd ~/rmv && bun run server.ts` で前で起動します (端末を閉じると止まります)。

2. Claude Code の `~/.claude/settings.json` の `hooks` に、次の hook を足します。
   パスは clone した場所に合わせてください。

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
         { "matcher": "startup", "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/session-wait.py", "timeout": 5 }] }
       ]
     }
   }
   ```

   既に `Stop` などの同じ名前の配列がある時は、上書きせず、その配列に並べて足してください (別の `Stop` を書くと上書きになります)。
   それぞれの役目: `Stop` = 返事の保存と許可待ちの印の片付け / `SubagentStop` = 上部の「Agent」タブで subagent の報告を読む (任意) / `PermissionRequest`・`PostToolUse`・`PostToolUseFailure` = 許可ボタン / `UserPromptSubmit` = 依頼文を返事の上に出す / `SessionStart` = 起動した直後のセッションを「待機中」と出す。
   細かい挙動は [docs/config.md](docs/config.md) にあります。

3. ブラウザで `http://127.0.0.1:4310` を開きます (Orca があればフローティングブラウザでも)。

4. `herdr` を起動し、その pane の中で `claude` を起動して 1 回話すと、一覧に返事が出ます。
   herdr の初回は、連携 (agent integrations) の設定の画面が出ます。claude の連携は入れても入れなくても一覧に出るので、Enter で入れても esc で閉じてもかまいません。

常駐中に rmv の `.ts` か `launchd/harness-rmv` が手元の main で新しくなると、処理中の送信を待ってから (最長 60 秒) 自分で起動し直します。
commit していない新しい `.ts` を直下に置いた時も、置く・書き換える・消すたびに 1 回起動し直します。

スマホから開く、読み上げの声などの任意の機能は、[docs/config.md](docs/config.md) に入れ方があります。

窓口役としてメインに出す Bot、判断待ちを出す Bot、Agent に回す pane 名、数字キーなどの設定は `state/config.json` の 1 枚に書けます ([設定 1 枚](docs/config.md#設定-1-枚-stateconfigjson))。
何も書かなければ、Bot の返事は全部『Bot』タブに出て、判断待ちと完了の行は出ません。

## rmp とつなぐ

兄弟の [rmp (Red Marker Page)](https://github.com/ktsm-yt/rmp) は、見ているページや PDF に赤を入れて Claude Code へ送る Chrome 拡張です。
rmv が『返事に赤を入れる』側、rmp が『ページに赤を入れる』側で、2 つを組むと、赤を入れる → 直る → 返事を見る → また赤を入れる、がブラウザの 1 画面で回ります。

- rmp のサイドパネルに rmv が出ます。いま動いている全部のセッションが並ぶので、ページから離れずにどの agent の返事も読めて、注釈の宛先も選べます。
- rmp で送った注釈は、rmv が宛先のセッションの端末に `/rmp <ticket>` を打ち込んで、その場で会話へ届きます (『今すぐ』)。

![ページに赤を入れながら、サイドパネルの rmv で返事を読んでいるところ](docs/rmp-sidepanel.png)

つなぐには、rmv の `state/env` に rmp の origin を 1 行書いて rmv を起動し直します (仕組みは次の節)。

```sh
RMV_EXT_ORIGINS=chrome-extension://kgdkanfbaiakfcncpfdllehhenoplheg
```

## 外部ツールとつなぐ

### herdr / Orca / Rex と組む

- **herdr**: Orca 無しで herdr だけの時も、Orca の端末の中で herdr を使っている時も、herdr の pane で動く Claude が一覧に出て、赤ペン・許可ボタン・新規セッションがその pane に直接届きます。pane が閉じていたり Claude が居なければ、別の pane には送らずエラーにします (`brew install herdr` の端末版の `herdr` コマンドが必要。app 版 (`hc`) では動きません。PATH に無い場所なら `RMV_HERDR_BIN=<パス>` を、hook 用に Claude Code の環境 (`~/.claude/settings.json` の `env` か、claude を起動するシェル) と、常駐の server 用に `state/env` の 2 か所へ書きます。hook 側が無いと返事に pane 名が付かず、server 側が無いと pane へ送れません)。
- **Orca**: フローティングブラウザに rmv を開き、`cmd+J` で出し入れします。赤ペンと許可ボタンは Orca の端末へ届きます。Orca の作業役 (Orca の Bot が渡した Worker) の許可待ちは、Orca の設定『Let coordinators approve worker permission prompts』を ON にすると、行の『Bot許可』ボタンで通せます。
- **Rex**: Rex (端末アプリ) の中で動く Claude も一覧に出て、赤ペン・札・入力欄から送れます。許可ボタン・モデルの切り替え・外部ツールからの送りは Rex の会話では使えません。
- 細かい挙動 (pane ごとの一覧・題名・生死の取り方) は [docs/config.md](docs/config.md) にあります。

### 一覧を読む

別のツールから、今動いている Claude のセッションの一覧を読めます (読み取りだけ)。

```bash
curl -s http://127.0.0.1:4310/sessions
```

- 1 セッション 1 行で、最新の返事のセッション ID・端末・フォルダ・herdr の pane 名・冒頭 40 字・状態・時刻と、その端末へ送れるかどうか (許可のダイアログや質問への答えを待っている間は送れない扱い) を返します。
- 「Agent」側に出る会話 (`workerLabels` に書いた pane 名の画面・Orca の Claude の作業役) は載せません。herdr のどの tab に居るかでは外しません。
- 依頼文は返しません。
- 応答ヘッダの `x-rmv-live` が `unknown` の時は、Orca と herdr の一覧が取れず、生死を確かめられていません。
- 他の口と同じく、Host が `127.0.0.1:4310` / `localhost:4310` (と `RMV_ORIGINS`) 以外なら 403 です。
  CORS のヘッダは付けないので、Web ページからは読めません。

### 端末へ合図を送る (opt-in)

外部ツールから、上の一覧で選んだセッションの端末へ、受付番号の付いたスラッシュコマンド 1 行と Enter を打ち込めます。
既定では閉じています。使う時は、許可するツールの origin を `RMV_EXT_ORIGINS` に書きます (複数はカンマ区切り)。

```bash
# launchd で常駐させている時は state/env に書く
RMV_EXT_ORIGINS=chrome-extension://<拡張の ID>
```

書いたら rmv を起動し直します (`launchctl kickstart -k gui/$(id -u)/com.ktsm.harness-rmv`)。

- 許可した origin からの `POST /ext/deliver` だけを受けます。本文は `{"sid": "<セッション ID>", "ticket": "<YYYYMMDD-HHMMSS-NNNNNN>"}` だけで、打ち込む文字は rmv が ticket から組み立てます。ツールから文字は受け取りません。
- 送り先の端末で今動いている会話が、そのセッションでなければ 409 (本文が `stale` で始まる) を返して打ち込みません。同じ端末で別の会話を開き直した時も、`/clear` や `/resume` で会話を切り替えた直後 (まだ何も依頼していない間) も同じです。今の会話は、端末の Claude のプロセスごとの記録 (`~/.claude/sessions/<pid>.json`、Claude Code の非公開の形式) で確かめます。
- 送り先の Claude が許可のダイアログや質問への答えを待っている間は、409 (本文が `permission pending` で始まる) を返して打ち込みません。打つと先頭の数字がダイアログの選択肢として選ばれるためです。上の一覧の `deliverable` も、その間は `false` です。
- 送り先の端末の入力欄に書きかけ (上キーで呼び出した履歴を含む) がある時は、409 (本文が `draft` で始まる) を返して打ち込みません。続けて打つと、書きかけと合図が 1 つの依頼として送られるためです。入力欄は端末の画面 (herdr は見えている画面、Orca は描画された画面) の最後の 2 本の罫線の間で読みます。
- 端末で今動いている会話や入力欄を確かめられない時 (Claude のプロセスや記録が見つからない、`ps` が失敗する、画面に入力欄が見つからない) は、409 (本文が `unverified` で始まる) を返して打ち込みません。
- 端末が閉じている、またはその端末の Claude が終わっている時も 409 で、同じフォルダの別の端末へは差し替えません。「Agent」側の会話も 409 です。端末への送信が失敗した時は 502 です。成功すると `{"ok": true, "via": "orca" | "herdr"}` を返します。
- ツールが応答を待たずに接続を切った時は、打ち込む前に止めます (ツールが手で貼る道に回った後で、同じ合図が 2 回届かないように)。
- 端末タブへの切り替えはしません。
- `RMV_EXT_ORIGINS` は `RMV_ORIGINS` とは別物です。ここで許可した origin でも、赤ペンの送信やファイルを開くなどの他の口は使えません。未設定なら `/ext/` の口はすべて 403 です。

## 注意

- server は `127.0.0.1` だけで待ち受けます。
  認証は無いので、LAN に公開しないでください。
- 返事に出てきた画像・動画・PDF を表示するため、ホーム配下と一時ディレクトリのファイルを読みます。
- 返事の履歴は `state/` に直近 200 件まで残ります。

テスト:

```bash
bash test/akapen.test.sh
```

## ライセンス

MIT
