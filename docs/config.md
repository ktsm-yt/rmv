# 細かい設定と任意の機能

README の続きです。
どれも入れなくても rmv は使えます。

## 設定 1 枚 (state/config.json)

下の設定は `state/config.json` の 1 枚にまとめて書けます。
`state/` は git に入りません。
rmv は起動の時に 1 回読むので、書き換えたら rmv を起動し直します (`permNotifyLabels` だけは許可待ちのたびに読みます)。

```json
{
  "mainBots": ["Front"],
  "noticeBot": "Planner",
  "workerLabels": ["runner"],
  "permNotifyLabels": ["runner"]
}
```

| 項目 | 書く物 | 勝つ環境変数 | 書かない時 |
|---|---|---|---|
| `mainBots` | 『メイン』に出す Bot (窓口役) の名前か ID の配列 | `RMV_MAIN_BOTS` (カンマ区切り) | 全部の Bot が『Bot』サイドバータブ |
| `noticeBot` | 判断待ちと完了を出す Bot の名前 | `RMV_NOTICE_BOT` | 出さない |
| `workerLabels` | 『Agent』に回す herdr の pane 名の配列 | なし | pane 名では回さない |
| `permNotifyLabels` | 許可待ちを外へ知らせる画面の名前の配列 (`state/perm-notify` を置いた時)。herdr は pane 名、Rex は session 名かタブ名 | なし | herdr の pane と Rex の会話の許可待ちを全部知らせる |
| `keys` | 数字キーの割り当て (下の『キーの割り当て』と同じ形) | なし | `state/keys.json` |
| `editorApp` | スクリプトを開くアプリ (WSL では exe のパス。例 `/mnt/c/Windows/System32/notepad.exe`) | `RMV_EDITOR_APP` | `Visual Studio Code` (WSL はメモ帳) |
| `newCommand` | ＋ で herdr の pane か Rex の window に起こすコマンド | `RMV_NEW_CMD` | `claude` |
| `sideCommand` | 余白のサイドチャットタブの ＋ で、元の会話を枝分けして、herdr の裏の tab か Rex の専用の session (`rmv-side`) に起こすコマンド。`{session}` が元の会話の ID に置き換わる。Rex では最後の命令が `claude` の形で書く (`cd … ; claude …` はよい。`claude … ; 何か` のように後ろに続けると、Claude が立ち上がったと分からず 30 秒で失敗になる) | なし | `claude --resume {session} --fork-session` |
| `ttsProvider` `ttsKeychainService` `ttsModel` `ttsVoice` `ttsStyle` `voicevoxUrl` `voicevoxSpeaker` | 読み上げの声 (下の『読み上げの声』) | `RMV_TTS_PROVIDER` `RMV_TTS_KEYCHAIN_SERVICE` `RMV_TTS_MODEL` `RMV_TTS_VOICE` `RMV_TTS_STYLE` `RMV_VOICEVOX_URL` `RMV_VOICEVOX_SPEAKER` | 下の節のとおり |
| `peers` | 汎用の口の相手 (下の『HTTP で受ける口』) | なし | なし |

- 環境変数 (`state/env` を含む) があれば、それが config.json より勝ちます。
- `RMV_MAIN_BOTS` と `RMV_NOTICE_BOT` は空でも勝ちます (`RMV_NOTICE_BOT=` と書くと、config.json に `noticeBot` があっても出しません)。ほかの環境変数は、空なら無いのと同じです。
- config.json に項目があれば、空の値でもそれを使います。
- JSON として読めない時と、型の違う項目が 1 つでもある時は、前に読めた中身 (rmv が書く `state/config.last-good.json`) を使い、ログ (`~/Library/Logs/harness-rmv.log`) に 1 行出します。控えも無ければ、書かない時と同じに動きます。
- 知らない項目は読まずに、ログに 1 行出します。

## キーの割り当て

数字キーとボタンは、`state/config.json` の `keys` か `state/keys.json` に書くと置き換えられます。
config.json に `keys` があればそれだけを使い、`state/keys.json` は読みません (2 つを混ぜません)。
config.json に `keys` が無ければ、今までどおり `state/keys.json` を読みます。

```json
{"6": "/cf down", "7": "/compact", "8": "/exit"}
```

`state/keys.json` はページを開き直すと反映されます。config.json の `keys` は rmv を起動し直すと反映されます。
`""` を書くと、その番号の既定を消します。
`1`〜`5` も同じ書き方で置き換えられます。
`"models": ["sonnet[1m]", "opus[1m]"]` と書くと、モデルのプルダウンの候補がその並びになります (既定は sonnet / opus / haiku / fable)。
`state/` は git に入りません。

キー操作の細かい挙動:

- `↑` `↓` は、パネル入力欄が空ならパネル入力欄の中でも使えます。`1`〜`0` は欄の外だけです。
- 赤ペンを送ると、Orca はそのセッションのタブに移ります。
- Orca の端末の中で [herdr](https://herdr.dev) を使っている時は、赤ペンも許可ボタンもそのセッションの pane に直接届きます。pane が閉じていたり Claude が居なければ、別の pane には送らずエラーにします (`herdr` コマンドが必要。PATH に無い場所なら `RMV_HERDR_BIN=<パス>` を、hook 用に Claude Code の環境 (`~/.claude/settings.json` の `env` か、claude を起動するシェル) と、常駐の server 用に `state/env` の 2 か所へ書きます。hook 側が無いと返事に pane 名が付かず、server 側が無いと pane へ送れません)。 稼働リストのまとめ・許可待ち・入力中の依頼も herdr の pane ごとに分け、題名と生死も herdr から取ります (同じ Orca 端末の別 pane は別のセッション。herdr に出力時刻は無いので、その行の時刻は出ません)。
- Orca が無く herdr だけで使う時も、herdr の中で動く Claude (`HERDR_ENV=1` と `HERDR_PANE_ID` が入っている) は送信先リストに出て、赤ペン・許可ボタン・新規セッションが herdr の pane に届きます。新規セッションで選べるフォルダは、Orca の worktree 一覧が取れない時だけ herdr に開いてある pane のフォルダになります。
- Rex (端末アプリ) の中で動く Claude も送信先リストに出て、赤ペン・選択肢ボタン・パネル入力欄から送れます。同じ Rex の画面で /clear した後は、新しい会話が送信先リストに『待機中』で出て、パネル入力欄から最初の依頼を送れます (README の hook の `SessionStart` の matcher が `startup|clear` の時。`startup` だけの時は、その画面で最初の依頼を打つまで送れません)。/clear の前の会話の返事からは送らずに断ります。/clear の後に /resume で前の会話に戻った時は、その画面で 1 回打つまで戻った会話が終わった扱いになり、一番新しい行は空の会話の『待機中』のままです (送り先を固定したパネル入力欄はそちらに向き、送ると断られます。`claude` を起動してすぐ /resume した時も同じ)。/resume などで別の会話に替えた後は、今までどおり、その画面で最初の依頼を打つまで前の会話の返事からは送らずに断ります。許可待ちの表示と『許可』・モデルとエフォートの切り替え・外部ツールからの送りも使えます。『許可』は、Rex の画面に今出ている許可が rmv に出ている物と同じ時だけ押し、違う時・読めない時は何も押さずに断ります。質問と計画の承認は rmv に出ないので、Rex の画面で答えます。
- Rex で『許可』が通るのは Bash・Edit・Write・Read・NotebookEdit・WebFetch です。MCP などほかのツール・120 字以上のパスや URL・許可の画面が端末の高さに収まらず頭が切れている時 (低い画面での長い差分など)・許可待ちが重なって Rex の題の右端に `1 of 2` などの数が出ている間 (最後の 1 つの `2 of 2` も)・端末の幅が狭くてその数が出る余りが無い時は断るので、Rex の画面で答えてください。
- `Esc` は、ひとことを書いた行メモで止まります。
- `y` は、送り先のセッションの許可待ちを押します。送り先に許可待ちが無い時は、許可待ちが 1 つだけならそれを押します。
- `g` は欄の外だけです。画像ギャラリーの一番新しい絵か図を全画面で開きます (PDF は入りません)。日本語入力が on でも効きます。
- `⇧⌘Enter` (Windows は `Ctrl+Shift+Enter`) は、行メモのサイドボタンを押したのと同じです。赤メモの中ならその行メモ、欄の外なら一番新しい行メモ (`Esc` が消す順) を送ります。パネル入力欄・サイドチャット・全体メモ欄の中と、サイドボタンが出ていない時は何もしません (送信は `⌘Enter` だけです)。
- `/` の候補の出どころは、送り先の repo の skill・自分の skill・plugin・組み込みコマンドの 4 つです。`↑` `↓` で選び、`Tab` か `Enter` で入ります。

## パネル入力欄の表示

送信ボタンの左には、送り先のモデルとエフォートのプルダウンが「opus」「high」のように 2 つ並びます。
モデルを選ぶと `/model`、エフォートを選ぶと `/effort` を送り先の端末に打ち込んで切り替えます。
端末で直接変えた分は、次の返事で反映されます。
モデルが transcript から分からない時は settings の `"model"` を読みます。順は Claude Code と同じで `<送り先の cwd>/.claude/settings.local.json` → `<cwd>/.claude/settings.json` → `~/.claude/settings.json` (最後の場所は環境変数 `RMV_CC_SETTINGS` で変えられます)。

送り先の名前の右 (閉じたスマホでは下) には、context の使用量が「199k · 50%」の形で出ます。
% は自動の圧縮が始まる線までの割合です。
色は割合でなく量で決まり、300k 以上で黄、500k 以上で赤になります。量が増えて読み取りが落ちてくる目安です。

## 画像ギャラリー

図も画像も、セッションで出てきた順に混ぜて、新しいものから並べます。
図は直近 30 件の返事から最大 20 枚です。
PDF は押すと新しいタブで開きます。

## 許可ボタンを使う

許可ダイアログで止まった端末を稼働リストに出し、「許可」ボタンか `y` で通せるようにします。
hook は README の [セットアップ](../README.md#セットアップ) の JSON に入っています (`PermissionRequest`・`PostToolUse`・`PostToolUseFailure`・`Stop`・`UserPromptSubmit` の `perm-state.py`)。
`PostToolUseFailure` を外すと、許可した道具が失敗した時、許可待ちの状態アイコンは次の出来事 (次の道具の `PostToolUse` か `Stop`) まで残ります。

## 依頼文を返事の上に出す

README の hook の `UserPromptSubmit` の `prompt-state.py` が受け持ちます。
送った依頼文が、返事の上に 1 行で出ます。
返事が来るまでは、右パネルの稼働リストに「依頼: 冒頭…」と出ます。
PC では、ふだん会話の行が『▼ 会話 N 件』の 1 行に畳まれているので、押して開くと見えます。
スマホのブラウザでは、画面の幅に関係なく、稼働リストでなく送信先リストの行の 2 行目に出ます。
裏の作業の通知で始まった返事のように依頼文が無い返事では、同じ会話の 1 つ前の依頼を『1 つ前の依頼』として薄く出します。次に依頼を打つと、その依頼に替わります。
`/clear` や `/exit` の後の会話には持ち越しません。

README の hook の `SessionStart` (`"matcher": "startup|clear"`) の `session-wait.py` で、起動した直後のセッションも右パネルに「待機中」と出ます。Rex の画面では `/clear` した直後の新しいセッションも出ます (herdr と Orca の `/clear` では出しません)。
その行を押せば、スマホからでも最初の依頼を送れます。
PC では、「待機中」の行も『▼ 会話 N 件』を押して開くと見えます。

## ヘッダーエリアに今の話題を出す

返事の末尾の `話題: …` の行 ([Low-Load](../output-styles/low-load.md) が書きます) を、ヘッダートップの時刻の隣に出します。
行が無い返事では、Claude Code が会話に付けた題名 (手で付けた題名が先) を出します。題名は Stop hook が会話記録から読みます。Claude Code の公開された形式ではないので、取れない時は何も出しません。
Codex と subagent の返事には題名を出しません。この機能の前に保存した返事にも題名は出ません。
ヘッダートップに入りきらない話題は、ヘッダートップのすぐ下に全文を出します。

## 選択肢ボタンの決まりと動き

README の表にある『クリックで選べるボタン』を、ここでは選択肢ボタンと呼びます。

選択肢ボタンの区切りの決まり (同梱の low-load.md の『返事の締め』にある 1 行。自分の出力スタイルを使う時は、この 1 行を足すと選択肢ボタンになる):

『決めること』の ⅰ〜 の行で選ばせる時は『問い: 選択肢 / 選択肢 (推奨)』と書く。rmv は最後の『: 』より後ろを前後に空白のある『 / 』で切り、2 つ以上に分かれた行だけを押せる選択肢ボタンにする。選択肢の中に『: 』と『 / 』を書かず、最後の選択肢の後ろに文を続けず、推奨は選択肢の末尾の『 (推奨)』だけで示す。

比較カードの決まり (同梱の low-load.md の『書き方』9 にある): 『1-A: 何の画面か』の行の次の行にパスだけを書くと (絵の無い案は『1-B: 絵なし』)、rmv は同じ番号の案を 1 つの組にして横に並べる。同じ問いの絵の行は間に文を挟まずに続けて書き (空行はよい)、推奨は『決めること』の選択肢の頭に同じ記号を書いて示す (『1-A 一覧を畳む (推奨)』)。選択肢が全部その番号で始まる『決めること』の行がちょうど 1 つある問いは、組の頭に問いの題と同じ選択肢ボタンも出る。

返事の絵を横に並べる決まり (同梱の low-load.md の『書き方』9-ⅰ にある): 『ⅰ 何の画面か』の行の次の行にパスだけを書いた物を、空行を入れずに 2 つ以上続けると、rmv は説明を上・絵を下にした報告カードにして、幅に応じて最大 3 列で横に並べる (4 つちょうどの時は 2 列 × 2 段)。間に空行を入れると別の格子になり、1 組ずつなら縦のまま。前後が 3 組以上の時は、組の中は空行なし・組の間に空行を 1 つ入れて組ごとに分ける。パスだけの行が続く時も同じ列の決め方で並ぶ。

選択肢ボタンを押すと、選択肢ボタンに選んだ印が付いてその行に行メモが付きます。赤メモは開かず、入力欄に焦点も移しません。そのまま送ると、選択肢の字が送る文に入ります。同じ行の別の選択肢ボタンで入れ替え、同じ選択肢ボタンをもう一度押すと外れます。字を足したい時は、選んだ行の『＋ ひとこと』を押すと空の赤メモが開き、送る文では選択肢の字の後ろに足した字が付きます (何も足さずにもう一度押すと赤メモだけ畳み、選択は残ります)。選択肢ボタンと選択肢ボタンの間の隙間を押しても何も起きません。スマホの幅では、選択肢ボタンは 1 行 1 つの一覧になり、左の丸印 (○ / ●) で選んだかを示し、行の幅いっぱいが押せます。『＋ ひとこと』は選んだ行の右端に出ます。

## 新しいセッションを起動する

サイドバーの ☰ の真下にある ＋ を押すと、フォルダの一覧が開きます。一覧の元は Orca の worktree 一覧で、Orca から取れない時は herdr に開いてある pane のフォルダ、herdr も止まっている時は Rex で Claude が動いている画面のフォルダです。
Rex で Claude が 1 つも動いていない時は、一覧を開かずに『Rex で動いている Claude が無い。herdr か Orca を開くか、Rex で Claude を 1 つ起こしてから ＋ を押す』と出します。
行を押すと、そのフォルダでまっさらな Claude Code が herdr の pane で起動します (そのフォルダの空いた shell の pane があればそこで、無ければ同じフォルダの pane を下に分割し、そのフォルダの pane が無ければ workspace を新しく作ります)。
herdr が止まっている時や、分割・起動に失敗した時は、Orca の端末には落とさず、理由を画面に出します。
送り先が Rex の会話の時は、herdr でなく Rex に起動します。その会話と同じ Rex の session に新しい window を足し、今見ている Rex の画面は切り替えません。Rex が終了している時は『Rex が動いていない。Rex を開いてから ＋ を押す』と出し、herdr には起動しません (herdr に起こしたい時は、herdr の会話を送り先にしてから ＋ を押します)。
一覧が Rex のフォルダの時 (herdr も Orca も止まっている時) も Rex に起動し、選んだフォルダで Claude が動いている画面と同じ session に新しい window を足します。
一覧は herdr の workspace の番号順に並びます (herdr で並べた順がそのまま一覧の順になります)。
今選んでいるプロジェクトの行は色と『選択中』の印が付くだけで、先頭には移りません。
どの workspace にも無いフォルダは後ろに置き、その中は最近返事があった順です。
herdr が動いておらず Orca だけの時は、Orca が返す順のままです。

- `RMV_NEW_CMD` (config.json の `newCommand`): herdr の pane か Rex の window で走らせるコマンド (既定 `claude`。Rex では `zsh -c` に渡す)

## スマホなど別の端末から開く

rmv は Mac の中 (`127.0.0.1`) でしか待ち受けません。
別の端末から開く時は、Tailscale の `tailscale serve` に中継させ、その URL を環境変数 `RMV_ORIGINS` で許可します。

```bash
tailscale serve --bg 4310                # https://<Mac の名前>.<tailnet>.ts.net → 127.0.0.1:4310
RMV_ORIGINS=https://<Mac の名前>.<tailnet>.ts.net bun run server.ts
```

launchd で常駐させている時は、`RMV_ORIGINS=…` の行を `state/env` に書けば起動スクリプトが読みます (WSL の systemd でも同じ)。
外部ツールに端末へ合図を送らせる `RMV_EXT_ORIGINS` も同じ `state/env` に書けます (README の「外部ツールとつなぐ」)。
届くのは同じ Tailscale につながった端末だけです。
返事の中のファイルを開くボタンは、押した端末には出ず、Mac の画面で開きます。

スマホでは、操作が画面の下端の 1 本 (ハンバーガーメニュー・送り先・前後・新規) にまとまり、送り先を押すとパネル入力欄が下から開きます。
折りたたみを開いた画面など幅が広い時 (720px 以上) は、左に本文エリア、右に右パネルの 2 列になります。
赤ペンは PC と同じで、段をタップしてひとことを添えます。

<img src="mobile-redpen.png" alt="スマホで段をタップして赤ペンを付けたところ" width="360">

画像や図をタップすると全画面になり、左右スワイプか ◀ ▶ で前後の画像に移れます。

<img src="mobile-image-full.png" alt="スマホで画像を全画面にし、◀ ▶ で前後に送れるところ" width="360">

## 読み上げの声

🔊 は既定で Gemini の読み上げモデルで声を作ります。
キーは macOS のキーチェーンに入れます (値は対話で入力するので、シェルの履歴に残りません)。

```bash
security add-generic-password -U -a "$USER" -s rmv-gemini -w
```

環境変数 `GEMINI_API_KEY` に入れても使えます。
キーが無い時や Gemini が失敗した時は、ブラウザ内蔵の声で読みます。
Android の Chrome の内蔵の声は一時停止できません。

無料枠のキーでは、送った文章が Google の製品改善に使われます。
有料か無料かは、キーの属する Google Cloud プロジェクトの支払い設定で決まります。

🔊 ボタンの操作:

- 読み上げ中に押すと一時停止 / 再開、長押しで止まります。
- 速さは隣で 1x〜3x から選びます (既定 2x、選んだ値を覚えます)。
- コード・表・図は読みません。

環境変数:

- `RMV_TTS_MODEL`: 読み上げモデル (既定 `gemini-3.1-flash-tts-preview`。`gemini-3.8-flash-tts` は声が良いが無料枠が 1 日 10 回)
- `RMV_TTS_VOICE`: 声 (既定 `Kore`)
- `RMV_TTS_STYLE`: 話し方の指示 (既定 `落ち着いて、はっきりと`。3.8 のときだけ効く)

ローカルの [VOICEVOX ENGINE](https://github.com/VOICEVOX/voicevox_engine) を使う時は、起動した ENGINE に合わせて次を設定します。Gemini のキーは不要です。

```bash
RMV_TTS_PROVIDER=voicevox
RMV_VOICEVOX_URL=http://127.0.0.1:50021
RMV_VOICEVOX_SPEAKER=3 # ずんだもん / ノーマル
```

`RMV_TTS_PROVIDER` を設定しなければ Gemini のままです。

## Codex の返事を載せて赤ペンを返す (試作・opt-in)

右側の送信先リストで『Codex』と表示されたHerdrのペインを選ぶと、左に作業中や待機中などの状態が出ます。返信履歴がなくても、待機中で端末の入力欄が空なら右から1行のテキストを送れます。

ペインに専用の Codex App Server を割り当てている場合は、起動時の `RMV_CODEX_PANE_BACKENDS` に、`/history` に出るペインの正確なファイル名、ループバックの WebSocket URL、capability token の環境変数名を JSON で渡します。

```sh
export RMV_CODEX_PANE_BACKENDS='{"codex-pane-wF-pC-term_example.md":{"url":"ws://127.0.0.1:54321","tokenEnv":"RMV_CODEX_TOKEN_EXAMPLE"}}'
codex --remote ws://127.0.0.1:54321 --remote-auth-token-env RMV_CODEX_TOKEN_EXAMPLE
```

App Server はペインごとに別のポートで `--ws-auth capability-token` を使います。同じトークンを Codex と RMV の環境に渡します。ペインにいる Codex が起動引数でそのサーバーを選び、対話の会話 ID を一つだけ確認できた時に、Stop フックで保存済みの返事を表示します。返事に付けた赤ペンは同じ App Server の会話 ID へ入ります。`/resume` などで会話が変わったり、複数になったりした時は、確認が取れるまで赤ペンを送れません。新しい会話として確認できたら、その会話の返事に切り替わります。共有の App Server はこの設定に入れないでください。

既存のペインでは読み取り専用の設定も使えます。起動時の `RMV_CODEX_PANE_REPLIES` に、`/history` に出る該当ペインの正確なファイル名と、そのペインで開いたことを確認した会話の rollout の絶対パスを JSON で渡します。

```sh
export RMV_CODEX_PANE_REPLIES='{"codex-pane-wF-pC-term_example.md":"/path/to/rollout-2026-11-19T10-00-00-01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c.jsonl"}'
```

末尾2 MiBから完了返信を探し、作業中は直近の完了返信を表示します。`/resume`などで会話を切り替えた場合は設定を更新してください。読み取り専用の返事から赤ペンを送るには、下の手順で保存された履歴の返事を選びます。

会話IDの分からないペインでは、送り先は選んだ時の端末です。端末が入れ替わったら選び直してください。Herdrでは入力欄の確認と送信を一度にできないため、送信ボタンを押した直後に同じ端末で入力を始めると内容が重なることがあります。履歴から会話を選ぶと、会話IDへのキュー送信を使います。

Codexの返事を送信先リストに出せます。段落に付けた赤ペンも、右のパネル入力欄に書いた依頼も、選んだCodexの会話に届きます。
返事の保存と送信を使う時は、Codexの `~/.codex/hooks.json` の `Stop` に保存用のhookを足します。

```json
{ "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/codex-stop.py", "timeout": 10 }] }
```

足した後、Codex が hook の確認を出したら信頼してください。

Herdrのペインで動くCodexを送信先リストで1行にまとめるには、`~/.codex/config.toml` の `[tui]` に次の1行も足します。足した後に起動したCodexから、端末の題名の後ろに会話IDの前29字が付きます (`/new`・`/resume` の後は新しい会話のIDに変わります)。rmvは題名の最後の欄のその字だけを、返事の記録の会話IDと照らし合わせます (`thread-id` は並びの最後に置きます。会話の題などほかの欄にあるIDは見ません)。

```toml
terminal_title = ["thread-title", "project", "thread-id"]
```

- 題名の会話IDが返事の記録のちょうど1つの会話に当たるペインは、送信先リストに『Codex · <ペイン名> · <状態>』と、その会話の一番新しい返事の時刻と冒頭の1行で出ます。同じ会話の『Codex:』の行は出ません。押すと返事が左に出て、段落の赤ペンも右のパネル入力欄の依頼も、その会話のキューに積みます (`codex queue`。端末に書きかけがあっても積めます)。送る直前に題名を読み直し、会話が変わっていたら送りません。
- 設定しない時・会話の返事がまだ記録に無い時・同じ前29字の会話が2つ以上ある時は、今までどおりペインの行と『Codex:』の行の2行に分かれます。`RMV_CODEX_PANE_BACKENDS` か `RMV_CODEX_PANE_REPLIES` に入れたペインは、その設定の動きのままです。

- 送信先リストには、Agentラベルの『Codex:』が付いて出ます。本文に番号や見出しがなくても、段落を押して赤ペンを付けられます。端末の稼働状態や外部ツール (rmp) の送り先は Claude Code 用です。
- Codex の記録が対話セッション (`cli` または `vscode`) を示す返事を載せます。herdr の pane で対話版として動かした委譲 worker も表示されます。
- 赤ペンの送信は端末に打たず、`codex queue --thread <会話の ID> --message=<本文>` で Codex 自身のキューに積みます。送り先の ID は記録から取り、同じフォルダの別の会話に回すことはしません。
- 積めたら『キューに登録』と出ます。登録した赤ペンをいつ処理するかは Codex が決めます。失敗したら下書きが残ります。時間切れや通信の切断があった時は、登録されているか Codex 側で確かめてください。
- 右パネルでは、表示中の会話へ送るか、送信先リストからCodexの会話を選んで送り先に 📌 を付けます (見出しに 📌 が出て、選んだ行は塗りつぶしになります)。📌 は上の『最新』で外します。📌 の会話の返事が送信先リストから消えると (古い返事の記録が消された等)、📌 はひとりでに外れます。下書きは会話ごとにブラウザのタブ内に残ります。
- Codexに送れるのは文字だけです。ファイル添付、数字キー、コマンドの補完、モデルの切り替え、許可ボタンはClaude Codeの会話で使えます。
- launchd で常駐させている時、server は `/opt/homebrew/bin/codex` を使います。別の codex を使うなら `state/env` に `RMV_CODEX_BIN=<パス>` を書きます。

## Antigravity (agy) の返事を載せる

Herdrのペインで動くAntigravity CLI (`agy`) の返事を送信先リストに出せます。段落に付けた赤ペンも、右のパネル入力欄に書いた依頼も、そのペインの端末に打ちます。
返事を保存するには、`~/.gemini/config/hooks.json` に組を1つ足します (`~/.gemini/settings.json` ではありません)。既にある組はそのまま残します。

```json
{
  "rmv": {
    "Stop": [{ "type": "command", "command": "python3 ~/rmv/hooks/agy-stop.py", "timeout": 10 }]
  }
}
```

- 保存するのはHerdrのペインの中の対話の `agy` だけです。Herdrの外の `agy` と、Claude Codeのペインの中から起こした `agy -p` は保存しません。
- 送信先リストには『Antigravity · <ペイン名> · <状態>』と、一番新しい返事の時刻と冒頭の1行で出ます (ペイン名が無い時はペインの番号)。Agentラベルは『Antigravity:』です。押すと返事が左に出ます。
- 送れるのは文字だけです。ファイル添付、数字キー、クイックボタン、モデルの切り替え、許可ボタンは使えません (画像つき・クイックボタンの送信は断ります)。
- ペインでClaude Codeに替わると、`agy` の返事の行は終了扱いになります (Claude Codeの返事の行も、ペインで `agy` に替わると終了扱いになります)。

Herdrのペインで動く、返事を保存する仕組みの無いagent (opencodeなど。返事を保存する前の `agy` も) は、送信先リストに『<名前> · <ペイン名> · <repo> · <状態>』の行で出ます。押すと『返事は保存されていません』と、`herdr agent read <ペイン> --source recent --lines 30` で読んだ画面の最後の字が左に出ます。返事が無いので赤ペンも送信もできません。

## Orca Bot の返事をメインに出す

Claude Code で動く Orca Bot の返事は、既定では全部『Bot』サイドバータブに出ます。窓口役の Bot を『メイン』に出すには、`state/config.json` の `mainBots` (または `state/env` の `RMV_MAIN_BOTS` にカンマ区切り) に Bot の名前または ID を書き、rmv を起動し直します。名前は大文字小文字を区別しません。送り先を Bot の返事にすると、数字キー 1〜5 と赤ペンは Orca の同じ会話に届きます。窓口役の Bot は、会話チップの並びの『最新』の隣と送信先リストの先頭に、Botチップ (🤖) で Bot ごとに 1 個だけ出ます。プロジェクトで絞っていても出ます。押すと一番新しい会話を開きます。返事の記録が無い窓口役の Bot (`~/.orca/bots` に `bot.json` がある Bot) もBotチップは出て、押して送ると Orca のその Bot の一番新しい会話に届きます (記録がある時は今どおり一番新しい返事の会話)。

Orca の Claude の作業役 (`orca orchestration worker-start` が新しく作った端末の Claude の会話) も『Agent』に出ます (端末のある作業役の許可待ちは、今までどおりメインにも出ます)。Codex の返事は端末を記録しないので、作業役でも今までどおりメインに出ます。

## Bot の判断待ちと完了を出す

Orca の Bot の item が判断待ち (Needs you) か完了・取り下げになると、許可ボタンの行と同じ所 (PC はパネル入力欄の下、スマホはスマホ下部バーのすぐ上、開いた Fold は右パネルの上) に 1 件 1 行で出ます。押すと問いの全文と Bot の返事が開き、もう一度押すと元の表示に戻ります。判断待ちは Orca で item が動くまで残り、完了・取り下げは 1 回開くと消えます。開いている間は、📌 を付けた送り先へも送れません。

対象の Bot は `state/config.json` の `noticeBot` (または `state/env` の `RMV_NOTICE_BOT=<Bot の名前>`) に書き、rmv を起動し直します。書かなければ出しません。`RMV_NOTICE_BOT=` と空にすると、config.json に書いてあっても出しません。その Bot の返事が rmv に一度も無い間は、Orca に問い合わせません。一度でも問い合わせられた後は、その Bot の返事が古くなって記録から消えても続けます。

行は、その仕事を頼んだ会話を開いている時だけ出ます。頼んだ会話は、item を作った Bot の会話に最初に届いた依頼の本文の最後の 1 行 `頼んだ会話: <依頼した会話の CLAUDE_CODE_SESSION_ID>` で決まります。次の行は、どの会話を開いていても出ます。

- 頼んだ会話を閉じた件 (同じ pane で次の会話を始めた時と、端末ごと閉じた時)
- 最初の依頼にこの 1 行が無い件
- Orca から依頼を読めなかった件 (読めるようになると、頼んだ会話にだけ出るように戻ります)

開いている会話は、本文に出している返事の会話です。送り先を別の会話に 📌 で選んでいても、その行は出ません。最新の返事を追っている時は、最後に返事した会話です。パネル展開トグルに付く輪とスマホの『待ち』の数も、出ている行だけを数えます。

## HTTP で受ける口

Orca の外で動く Bot などの返事を、HTTP で rmv の送信先リストに載せます。
相手は `state/config.json` の `peers` に書いた物だけです。

```json
{"peers": [{"name": "mybot", "tokenEnv": "RMV_PEER_TOKEN_MYBOT", "send": ["/usr/local/bin/mybot-send", "--chat", "{chat}"]}]}
```

- `name`: 英小文字・数字・`-` で 32 字まで。知らせの Bot (`noticeBot`) と同じ名前は使えません。
- `tokenEnv`: 合言葉を入れた環境変数の名前 (`RMV_PEER_TOKEN_` で始まる英大文字・数字・`_`)。合言葉そのものは config.json に書かず、`state/env` に書きます。
- `send`: 下の『コマンドで送る口』のコマンド。

```bash
echo "RMV_PEER_TOKEN_MYBOT=$(openssl rand -hex 32)" >> state/env
chmod 600 state/env
```

相手は返事を 1 件ずつ送ります。

```bash
curl -X POST http://127.0.0.1:4310/peer/mybot/reply -H "x-rmv-token: <合言葉>" -H 'content-type: application/json' \
  -d '{"id": "r1", "chat": "c1", "text": "返事の本文 (markdown)"}'
```

- `id`・`chat` は英数字・`_`・`-` (先頭は英数字) で、`id` は 64 字、`chat` は 128 字まで。`text` は 10 万字まで。
- 同じ `id` を送り直しても、行は増えません。
- 合言葉が違う・無い・知らない名前の時は、何も書かずに 403 を返します。
- 中継 (`RMV_ORIGINS`) 越しでも、合言葉が合えば受けます。tailnet の外へ開く (funnel など) なら、回数の制限を足してから使ってください。
- 返事は Bot の返事と同じく『Bot』サイドバータブに出ます (`mainBots` に名前を書けば『メイン』)。行のAgentラベル『🤖 <名前>:』と送信の文言は、今は Bot 向けの物のままです。
- 記録は Orca Bot の返事と同じ枠 (直近 100 件) に入ります。相手の返事が多いと、Orca Bot の古い返事が先に消えます。

## コマンドで送る口

『HTTP で受ける口』の相手の行にパネル入力欄か赤ペンで送ると、`send` のコマンドを起こし、本文を標準入力に渡します。

- `send` は配列のまま起こします (shell は通しません)。先頭は絶対パスです。各要素の `{chat}` はその行の `chat` に置き換わります。
- コマンドに渡す環境変数は `PATH` と `HOME` だけです。
- 送れるのは文字だけです (画像・数字キー・モデルの切り替えは使えません)。同じ会話へは 1 本ずつ送ります。
- 30 秒で終わらなければ止めて『届いたか分かりません』と出します。rmv は送り直しません。
- 設定から外した相手の行には送れません。

## 外部ツールから一覧を読む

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

## 外部ツールから端末へ合図を送る

opt-in の口です。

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
- 送り先の端末の入力欄に書きかけ (上キーで呼び出した履歴を含む) がある時は、409 (本文が `draft` で始まる) を返して打ち込みません。続けて打つと、書きかけと合図が 1 つの依頼として送られるためです。入力欄は端末の画面 (herdr と Rex は見えている画面、Orca は描画された画面) の最後の 2 本の罫線の間で読みます。
- 端末で今動いている会話や入力欄を確かめられない時 (Claude のプロセスや記録が見つからない、`ps` が失敗する、画面に入力欄が見つからない) は、409 (本文が `unverified` で始まる) を返して打ち込みません。
- 端末が閉じている、またはその端末の Claude が終わっている時も 409 で、同じフォルダの別の端末へは差し替えません。「Agent」側の会話も 409 です。端末への送信が失敗した時は 502 です。成功すると `{"ok": true, "via": "orca" | "herdr" | "rex"}` を返します。
- ツールが応答を待たずに接続を切った時は、打ち込む前に止めます (ツールが手で貼る道に回った後で、同じ合図が 2 回届かないように)。
- 端末タブへの切り替えはしません。
- `RMV_EXT_ORIGINS` は `RMV_ORIGINS` とは別物です。ここで許可した origin でも、赤ペンの送信やファイルを開くなどの他の口は使えません。未設定なら `/ext/` の口はすべて 403 です。

## 返事に出てきたファイルの扱い

画像・動画・PDF などは、ホーム配下と一時ディレクトリにあればページの中に表示します。
`.md` や `.code-workspace` などは読まずに、Mac の既定アプリで開きます。
スクリプト (`.sh` `.py`、実行ビット付き、`#!` 始まり) は実行させないよう、`RMV_EDITOR_APP` (config.json の `editorApp`、既定 `Visual Studio Code`) で開きます。
WSL では、Windows のいつものアプリで開くのは `.md` `.txt` `.csv` `.json` と Office・XMind の書類・`.code-workspace` だけで、ほかの文字のファイルは全部 `editorApp` (既定はメモ帳) で開きます。

## ポート

既定は `4310` です。
環境変数 `RMV_PORT` で変えられます。
