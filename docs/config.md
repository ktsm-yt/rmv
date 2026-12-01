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
| `mainBots` | 『メイン』に出す Bot (窓口役) の名前か ID の配列 | `RMV_MAIN_BOTS` (カンマ区切り) | 全部の Bot が『Bot』タブ |
| `noticeBot` | 判断待ちと完了を出す Bot の名前 | `RMV_NOTICE_BOT` | 出さない |
| `workerLabels` | 『Agent』に回す herdr の pane 名の配列 | なし | pane 名では回さない |
| `permNotifyLabels` | 許可待ちを外へ知らせる herdr の pane 名の配列 (`state/perm-notify` を置いた時) | なし | herdr の pane の許可待ちを全部知らせる |
| `keys` | 数字キーの割り当て (下の『キーの割り当て』と同じ形) | なし | `state/keys.json` |
| `editorApp` | スクリプトを開くアプリ | `RMV_EDITOR_APP` | `Visual Studio Code` |
| `newCommand` | ＋ で herdr の pane に起こすコマンド | `RMV_NEW_CMD` | `claude` |
| `sideCommand` | 余白のタブの ＋ で、本筋の会話を枝分けして herdr の裏の tab に起こすコマンド。`{session}` が本筋の会話の ID に置き換わる | なし | `claude --resume {session} --fork-session` |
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

- `↑` `↓` は、チャット欄が空なら欄の中でも使えます。`1`〜`0` は欄の外だけです。
- 赤ペンを送ると、Orca はそのセッションのタブに移ります。
- Orca の端末の中で [herdr](https://herdr.dev) を使っている時は、赤ペンも許可ボタンもそのセッションの pane に直接届きます。pane が閉じていたり Claude が居なければ、別の pane には送らずエラーにします (`herdr` コマンドが必要。場所を変えるなら `RMV_HERDR_BIN`)。 一覧のまとめ・許可待ち・入力中の依頼も herdr の pane ごとに分け、題名と生死も herdr から取ります (同じ Orca 端末の別 pane は別のセッション。herdr に出力時刻は無いので、その行の時刻は出ません)。
- Orca が無く herdr だけで使う時も、herdr の中で動く Claude (`HERDR_ENV=1` と `HERDR_PANE_ID` が入っている) は一覧に出て、赤ペン・許可ボタン・新規セッションが herdr の pane に届きます。新規セッションで選べるフォルダは、Orca の worktree 一覧が取れない時だけ herdr に開いてある pane のフォルダになります。
- `Esc` は、ひとことを書いたピンで止まります。
- `y` は、送り先のセッションの許可待ちを押します。送り先に許可待ちが無い時は、許可待ちが 1 つだけならそれを押します。
- `/` の候補の出どころは、送り先の repo の skill・自分の skill・plugin・組み込みコマンドの 4 つです。`↑` `↓` で選び、`Tab` か `Enter` で入ります。

## チャット欄の表示

送信ボタンの左には、送り先のモデルとエフォートが「opus · high」の形で出ます。
そこはプルダウンで、選ぶと送り先の端末に `/model` か `/effort` を打ち込んで切り替えます。
端末で直接変えた分は、次の返事で反映されます。
モデルが transcript から分からない時は settings の `"model"` を読みます。順は Claude Code と同じで `<送り先の cwd>/.claude/settings.local.json` → `<cwd>/.claude/settings.json` → `~/.claude/settings.json` (最後の場所は環境変数 `RMV_CC_SETTINGS` で変えられます)。

見出しの右には、context の使用量が「268k / 1M」の形で出ます。
30% 以上で黄、50% 以上で赤になります。

## ギャラリー

図も画像も、セッションで出てきた順に混ぜて、新しいものから並べます。
図は直近 30 件の返事から最大 20 枚です。
PDF は押すと新しいタブで開きます。

## 許可ボタンを使う

許可ダイアログで止まった端末を状態行に出し、「許可」ボタンか `y` で通せるようにします。
`~/.claude/settings.json` の `hooks` に `perm-state.py` を足します。

```json
{
  "hooks": {
    "PermissionRequest": [
      { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
    ],
    "PostToolUse": [
      { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/stop-to-fragment.py", "timeout": 5 }, { "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/perm-state.py", "timeout": 5 }] }
    ]
  }
}
```

`Stop` は、README で足した返事保存と同じ配列に並べます。
`PostToolUseFailure` にも同じ行を並べられます。並べない時、許可した道具が失敗すると、許可待ちの印は次の出来事 (次の道具の `PostToolUse` か `Stop`) まで残ります。
別の `Stop` を書くと上書きになります。

## 依頼文を返事の上に出す

`UserPromptSubmit` の配列に `python3 ~/rmv/hooks/prompt-state.py` を並べます。
送った依頼文が、返事の上に 1 行で出ます。
返事が来るまでは、右欄の状態行に「依頼: 冒頭…」と出ます。
裏の作業の通知で始まった返事のように依頼文が無い返事では、同じ会話の 1 つ前の依頼を『1 つ前の依頼』として薄く出します。次に依頼を打つと、その依頼に替わります。
`/clear` や `/exit` の後の会話には持ち越しません。

`SessionStart` に `"matcher": "startup"` で `python3 ~/rmv/hooks/session-wait.py` を並べると、起動した直後のセッションも右欄に「待機中」と出ます。
その行を押せば、スマホからでも最初の依頼を送れます。

## 上の帯に今の話題を出す

返事の末尾の `話題: …` の行 ([Low-Load](../output-styles/low-load.md) が書きます) を、上の帯の時刻の隣に出します。
行が無い返事では、Claude Code が会話に付けた題名 (手で付けた題名が先) を出します。題名は Stop hook が会話記録から読みます。Claude Code の公開された形式ではないので、取れない時は何も出しません。
Codex と subagent の返事には題名を出しません。この機能の前に保存した返事にも題名は出ません。
帯に入りきらない話題は、帯のすぐ下に全文を出します。

## 新しいセッションを起動する

左の列の ☰ の真下にある ＋ を押すと、フォルダの一覧が開きます。一覧の元は Orca の worktree 一覧で、Orca から取れない時は herdr に開いてある pane のフォルダです。
行を押すと、そのフォルダでまっさらな Claude Code が herdr の pane で起動します (そのフォルダの空いた shell の pane があればそこで、無ければ同じフォルダの pane を下に分割し、そのフォルダの pane が無ければ workspace を新しく作ります)。
herdr が止まっている時や、分割・起動に失敗した時は、Orca の端末には落とさず、理由を画面に出します。
一覧は herdr の workspace の番号順に並びます (herdr で並べた順がそのまま一覧の順になります)。
今選んでいるプロジェクトの行は色と『選択中』の印が付くだけで、先頭には移りません。
どの workspace にも無いフォルダは後ろに置き、その中は最近返事があった順です。
herdr が動いておらず Orca だけの時は、Orca が返す順のままです。

- `RMV_NEW_CMD` (config.json の `newCommand`): herdr の pane で走らせるコマンド (既定 `claude`)

## スマホなど別の端末から開く

rmv は Mac の中 (`127.0.0.1`) でしか待ち受けません。
別の端末から開く時は、Tailscale の `tailscale serve` に中継させ、その URL を環境変数 `RMV_ORIGINS` で許可します。

```bash
tailscale serve --bg 4310                # https://<Mac の名前>.<tailnet>.ts.net → 127.0.0.1:4310
RMV_ORIGINS=https://<Mac の名前>.<tailnet>.ts.net bun run server.ts
```

launchd で常駐させている時は、`RMV_ORIGINS=…` の行を `state/env` に書けば起動スクリプトが読みます。
外部ツールに端末へ合図を送らせる `RMV_EXT_ORIGINS` も同じ `state/env` に書けます (README の「外部ツールとつなぐ」)。
届くのは同じ Tailscale につながった端末だけです。
返事の中のファイルを開くボタンは、押した端末には出ず、Mac の画面で開きます。

スマホでは、操作が画面の下端の 1 本 (一覧・送り先・前後・新規) にまとまり、送り先を押すと送信欄が下から開きます。
折りたたみを開いた画面など幅が広い時 (720px 以上) は、左に返事、右に送信欄の 2 列になります。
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

右側の送り先一覧で『Codex』と表示されたHerdrのペインを選ぶと、左に作業中や待機中などの状態が出ます。返信履歴がなくても、待機中で端末の入力欄が空なら右から1行のテキストを送れます。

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

送り先は選んだ時の端末です。端末が入れ替わったら選び直してください。Herdrでは入力欄の確認と送信を一度にできないため、送信ボタンを押した直後に同じ端末で入力を始めると内容が重なることがあります。履歴から会話を選ぶと、会話IDへのキュー送信を使います。

Codexの返事を一覧に出せます。段落に付けた赤ペンも、右の送信欄に書いた依頼も、選んだCodexの会話に届きます。
返事の保存と送信を使う時は、Codexの `~/.codex/hooks.json` の `Stop` に保存用のhookを足します。

```json
{ "hooks": [{ "type": "command", "command": "python3 ~/rmv/hooks/codex-stop.py", "timeout": 10 }] }
```

足した後、Codex が hook の確認を出したら信頼してください。

- 一覧には『Codex:』と付いて出ます。本文に番号や見出しがなくても、段落を押して赤ペンを付けられます。端末の稼働状態は Claude Code 用です。
- 外部ツール (rmp) の宛先一覧には、上の `RMV_CODEX_PANE_BACKENDS` で会話を一つに確かめられたペインだけが『Codex · <ペイン名>』として出ます。rmp で『今すぐ』を選ぶと、rmv は積む直前に会話をもう一度確かめ、「`~/.claude/skills/rmp/SKILL.md` の手順でチケットを読む」という知らせを `codex queue --remote` で積みます。承認待ちの時や会話が変わった時は積まず、rmp は手で渡す道に戻ります。読むには rmp の `inbox/install.sh` で rmp スキルを入れておきます (Codex 側の設定は要りません)。
- Codex の記録が対話セッション (`cli` または `vscode`) を示す返事を載せます。herdr の pane で対話版として動かした委譲 worker も表示されます。
- 赤ペンの送信は端末に打たず、`codex queue --thread <会話の ID> --message=<本文>` で Codex 自身のキューに積みます。送り先の ID は記録から取り、同じフォルダの別の会話に回すことはしません。
- 積めたら『キューに登録』と出ます。登録した赤ペンをいつ処理するかは Codex が決めます。失敗したら下書きが残ります。時間切れや通信の切断があった時は、登録されているか Codex 側で確かめてください。
- 右の送信欄では、表示中の会話へ送るか、一覧からCodexの会話を送り先に固定します。固定は上の『最新』で外します。下書きは会話ごとにブラウザのタブ内に残ります。
- Codexに送れるのは文字だけです。ファイル添付、数字キー、コマンドの補完、モデルの切り替え、許可ボタンはClaude Codeの会話で使えます。
- launchd で常駐させている時、server は `/opt/homebrew/bin/codex` を使います。別の codex を使うなら `state/env` に `RMV_CODEX_BIN=<パス>` を書きます。

## Orca Bot の返事をメインに出す

Claude Code で動く Orca Bot の返事は、既定では全部『Bot』タブに出ます。窓口役の Bot を『メイン』に出すには、`state/config.json` の `mainBots` (または `state/env` の `RMV_MAIN_BOTS` にカンマ区切り) に Bot の名前または ID を書き、rmv を起動し直します。名前は大文字小文字を区別しません。送り先を Bot の返事にすると、数字キー 1〜5 と赤ペンは Orca の同じ会話に届きます。窓口役の Bot は、上の並びの『最新』の隣と送り先の一覧の先頭に、紫の札 (🤖) で Bot ごとに 1 個だけ出ます。プロジェクトで絞っていても出ます。押すと一番新しい会話を開きます。返事の記録が無い窓口役の Bot (`~/.orca/bots` に `bot.json` がある Bot) も札は出て、押して送ると Orca のその Bot の一番新しい会話に届きます (記録がある時は今どおり一番新しい返事の会話)。

Orca の Claude の作業役 (`orca orchestration worker-start` が新しく作った端末の Claude の会話) も『Agent』に出ます (端末のある作業役の許可待ちは、今までどおりメインにも出ます)。Codex の返事は端末を記録しないので、作業役でも今までどおりメインに出ます。

## Bot の判断待ちと完了を出す

Orca の Bot の item が判断待ち (Needs you) か完了・取り下げになると、許可待ちの行と同じ所 (PC は送信欄の下、スマホは下の帯のすぐ上、開いた Fold は右の列の上) に 1 件 1 行で出ます。押すと問いの全文と Bot の返事が開き、もう一度押すと元の表示に戻ります。判断待ちは Orca で item が動くまで残り、完了・取り下げは 1 回開くと消えます。開いている間は、固定した送り先へも送れません。

対象の Bot は `state/config.json` の `noticeBot` (または `state/env` の `RMV_NOTICE_BOT=<Bot の名前>`) に書き、rmv を起動し直します。書かなければ出しません。`RMV_NOTICE_BOT=` と空にすると、config.json に書いてあっても出しません。その Bot の返事が rmv に一度も無い間は、Orca に問い合わせません。一度でも問い合わせられた後は、その Bot の返事が古くなって記録から消えても続けます。

行は、その仕事を頼んだ会話を開いている時だけ出ます。頼んだ会話は、item を作った Bot の会話に最初に届いた依頼の本文の最後の 1 行 `頼んだ会話: <依頼した会話の CLAUDE_CODE_SESSION_ID>` で決まります。次の行は、どの会話を開いていても出ます。

- 頼んだ会話を閉じた件 (同じ pane で次の会話を始めた時と、端末ごと閉じた時)
- 最初の依頼にこの 1 行が無い件
- Orca から依頼を読めなかった件 (読めるようになると、頼んだ会話にだけ出るように戻ります)

開いている会話は、本文に出している返事の会話です。送り先を別の会話に固定していても、固定先の行は出ません。最新の返事を追っている時は、最後に返事した会話です。右の列を畳んだ時の印とスマホの『待ち』の数も、出ている行だけを数えます。

## HTTP で受ける口

Orca の外で動く Bot などの返事を、HTTP で rmv の一覧に載せます。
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
- 返事は Bot の返事と同じく『Bot』タブに出ます (`mainBots` に名前を書けば『メイン』)。行の札と送信の文言は、今は Bot 向けの物のままです。
- 記録は Orca Bot の返事と同じ枠 (直近 100 件) に入ります。相手の返事が多いと、Orca Bot の古い返事が先に消えます。

## コマンドで送る口

『HTTP で受ける口』の相手の行に送信欄か赤ペンで送ると、`send` のコマンドを起こし、本文を標準入力に渡します。

- `send` は配列のまま起こします (shell は通しません)。先頭は絶対パスです。各要素の `{chat}` はその行の `chat` に置き換わります。
- コマンドに渡す環境変数は `PATH` と `HOME` だけです。
- 送れるのは文字だけです (画像・数字キー・モデルの切り替えは使えません)。同じ会話へは 1 本ずつ送ります。
- 30 秒で終わらなければ止めて『届いたか分かりません』と出します。rmv は送り直しません。
- 設定から外した相手の行には送れません。

## 返事に出てきたファイルの扱い

画像・動画・PDF などは、ホーム配下と一時ディレクトリにあればページの中に表示します。
`.md` や `.code-workspace` などは読まずに、Mac の既定アプリで開きます。
スクリプト (`.sh` `.py`、実行ビット付き、`#!` 始まり) は実行させないよう、`RMV_EDITOR_APP` (config.json の `editorApp`、既定 `Visual Studio Code`) で開きます。

## ポート

既定は `4310` です。
環境変数 `RMV_PORT` で変えられます。
