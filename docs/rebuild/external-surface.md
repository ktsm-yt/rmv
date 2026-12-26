# rmv の外から使われている面 (作り替えで壊してはいけない約束)

基点: 444395d (2026-12-01 の main)。場所は行番号でなく `ファイル 名前` で指す (名前は今のコードにある物)。行番号が残るのは `docs/dev-notes.md:N` のような md の行だけで、基点の時点の行。

作り替え (方向 B) の前に、rmv の外の相手が頼っている形を並べる。直す案はここでは書かず、5. の気づきに残す。

使い手の呼び名:

| 呼び名 | 何か |
|---|---|
| 画面 | rmv の index.html (ブラウザ・Orca のフローティングブラウザ・中継越しのスマホで開く) |
| float | 同梱の macOS の窓アプリ。`http://127.0.0.1:4310/` を WebView で開くだけ (JS の橋渡しは無い。float/Sources に `evaluateJavaScript` `WKUserScript` `messageHandlers` が 0 件) |
| hooks | rmv の hooks/*.py (HTTP は使わず state/ にファイルで書く。hooks/ に `http` `urllib` `4310` は 0 件) |
| rmp の受信箱 | rmp の Python の受信箱。rmv の `GET /sessions` を自分の一覧に重ねる |
| rmp の拡張機能 | rmp のブラウザ拡張。`POST /ext/deliver` で合図を頼み、サイドパネルに rmv の画面を iframe で開く |
| foyer の runner | foyer の herdr 用 runner。state/ のファイルを直に読む |
| repo 外の自動の利用者 | `GET /sessions` を読み、`session` の鍵の形から pane を引く |
| statusline | 利用者の Claude Code の statusline。state/ctx/ に書く |
| 利用者の hook 設定 | Claude Code / Codex の hook 設定。hooks/*.py を出来事ごとに呼ぶ |
| 汎用の口の相手 | config.json の `peers` に書いた、Orca の外の Bot など |

## 1. HTTP の受け口

全部に効く守り:

| 守り | 中身 | 出どころ |
|---|---|---|
| 待ち受け | `127.0.0.1` だけ、port は `RMV_PORT` (既定 4310) | server.ts の `Bun.serve` の `hostname`, core.ts `PORT` |
| Host の照合 | Host が `HOSTS` (= `ORIGINS` の host 部) に無ければ全部の口で 403 `forbidden host` (DNS rebinding 対策) | server.ts の fetch の頭の `HOSTS.has`, core.ts `HOSTS` |
| `ORIGINS` | `http://127.0.0.1:<port>` `http://localhost:<port>` と `RMV_ORIGINS` (カンマ区切り、中継の origin) | core.ts `ORIGINS` |
| `EXT_ORIGINS` | `RMV_EXT_ORIGINS` (カンマ区切り)。`/ext/*` だけに効く。`ORIGINS` にも `HOSTS` にも混ぜない。未設定なら `/ext/*` は全部 403 | core.ts `EXT_ORIGINS` |
| `isLocalRequest` | 守りではない。`/send` で端末タブへ切り替えるか (`focus`) を決めるだけ (Host が 127.0.0.1 / localhost で `x-forwarded-*` が無い) | core.ts `isLocalRequest`, server.ts `send` の中の `focus` |
| 起動し直しの間 | 終了を決めた後の POST は 503 `restarting` | server.ts `leaving`・`countPosts` |
| CORS | `/ext/*` だけ、許可した origin にだけ `access-control-allow-origin` を返す。他の口は付けない (Web ページから応答を読めない) | server.ts `/ext/` の受け口の中の `cors` |

表の行 = fetch の中の `pathname` の比較 1 つずつ (35 行。`/ext/` の前置きと `/ext/deliver` は別の行なので path は 34 種。`/side/open` と `/side/ask` は 1 つの if の中にあるが、比較 1 つずつで 2 行に数える)。30 は段 1 (item 209)、31 は item 281、32・33 は item 229、34 は v0.41.9、35 は v0.41.11 で足した口。出どころは、受け口の道 (server.ts の fetch の中で比べる字) と、そこから呼ぶ関数の名前。method の『指定なし』はコードが method を見ていない口 (どの method でも同じ応答)。POST だけの口に他の method で来ると、下の口に当たらず 404。

受け口の振り分けは server.ts の fetch の中だけ (core.ts・peer-*.ts・terminal.ts・screen.ts に `pathname` `req.url` は 0 件。`Bun.serve` は server.ts に 1 つ)。

守りの『Origin』= `Origin` が `ORIGINS` に無ければ 403 `forbidden origin` (CSRF 対策)。

| # | path | method | 何をする | 使い手 | 守り (Host の他) | 試験 | 出どころ |
|---|---|---|---|---|---|---|---|
| 1 | `/` | 指定なし | index.html を返す (`no-store`) | 画面・float・rmp の拡張機能 (iframe、`?s=<session>` か `?repo=<フォルダ名>` を付ける) | なし | あり | server.ts `/` |
| 2 | `/favicon.png` | 指定なし | アイコン | 画面 | なし | あり | server.ts `/favicon.png` |
| 3 | `/font/mono` | 指定なし | 等幅フォント (`RMV_MONO_FONT`)。無ければ 404 | 画面 (`@font-face`) | なし | あり | server.ts `/font/mono` |
| 4 | `/fragment` | 指定なし | state/latest.html の本文 (末尾の `話題:` を除く)、`last-modified` 付き | 画面 | なし | あり | server.ts `/fragment` |
| 5 | `/history` | 指定なし | 一覧の JSON。`?repo=` で絞る。要求ヘッダ `x-rmv-notices` がある時だけ知らせの行を足す。応答ヘッダ `x-rmv-live` (`ok`/`unknown`)・`x-rmv-page` (画面の版 = index.html と ui/ 直下の部品の更新時刻の最大。在るファイルだけ比べる)。`RMV_BACK_LOG=1` の時だけ `x-rmv-back-log` (CHANGELOG.md の先頭の版) も付ける | 画面 (2 秒ごと) | なし | あり | server.ts `/history`・`history` |
| 6 | `/sessions` | 指定なし | 稼働中の本体の会話を session ごとに 1 行 `{sid, session, name, cwd, label, head, title, status, ts, live, deliverable}`。`prompt` は出さない。応答ヘッダ `x-rmv-live` | rmp の受信箱・rmp の拡張機能 (サイドパネルが `session` を `?s=` に使う)・repo 外の自動の利用者 | なし (CORS なし) | あり | server.ts `/sessions`・`sessions` |
| 7 | `/ext/*` | OPTIONS | 事前確認に 204 (`allow-methods: POST`) | rmp の拡張機能 | Origin が `EXT_ORIGINS` | あり | server.ts `/ext/` の受け口の中の `"OPTIONS"` |
| 8 | `/ext/deliver` | POST | 本文 `{sid, ticket}` だけ。端末へ `/rmp <ticket>` + Enter を打つ。200 `{ok, via}` (`via` = `herdr`/`orca`/`rex`)。他の `/ext/*`・他の method は 404 | rmp の拡張機能 (`{}` を送って 400 が返るかで opt-in を探る) | Origin が `EXT_ORIGINS`。本文のキーは sid・ticket だけ | あり | server.ts `/ext/deliver`・`extDeliver` |
| 9 | `/peer/<name>/reply` | POST | 汎用の口の相手の返事を state/history に書く | 汎用の口の相手 | 合言葉 (`x-rmv-token` = `tokenEnv` の値)。Origin は見ない (中継越しも受ける) | あり | server.ts の fetch の中の `peerReply(req, peer[1])`, peer-generic.ts `peerReply` |
| 10 | `/send` | POST | 本文・画像を送る (端末 / Codex / Bot / 窓口役の仮の行 / 汎用の口の相手) | 画面 (赤ペン・チャット欄・数字キー・サイドの『Hand off Main』。Hand off Main だけは体に `side: {parent, n, made}` を足し、読まれたら閉じるサイドチャットを指す。控えられなくても送る事と応答は変わらない) | Origin。`name` は `NAME`、画像は state/paste/ の名前だけ | あり | server.ts `/send`・`send` |
| 11 | `/notice/seen` | POST | 知らせを開いた印を state/notice-seen.json に残す | 画面 | Origin | あり | server.ts `/notice/seen`, peer-orca-bot.ts `noticeSeenPost` |
| 12 | `/dbg` | POST | 幅の値を state/dbg.jsonl に 1 行 (`#dbg` 付きで開いた時)。`trace` が `back` の物は戻るの記録で、`RMV_BACK_LOG=1` の時だけ、決めた項目と値にちょうど合えば書き (外れたら 400)、無ければ書かずに 204 | 画面 | Origin、4000 字まで | あり (戻るの記録。test/back-log.test.sh) | server.ts `/dbg`・`dbg` |
| 13 | `/switch` | POST | `/model <v>` か `/effort <v>` を打つ (Codex の pane は `/model <v> --reasoning=<今の effort>` か `/model --reasoning=<v>`) | 画面 (送信欄のプルダウン) | Origin、値の正規表現 | あり | server.ts `/switch`・`switchTo` |
| 14 | `/approve` | POST | 許可待ちの端末へ `1` だけ送る (`{session, id}` の id 照合)。Orca の作業役 (`structworker_`) には何も打たず 409 | 画面 (許可ボタン・`y`) | Origin | あり | server.ts `/approve`・`approve` |
| 15 | `/paste` | POST | 貼った画像・動画・PDF を state/paste/ に置き、`{path}` を返す | 画面 | Origin、型 7 種、120 MB まで | あり | server.ts `/paste`・`paste` |
| 16 | `/open` | POST | Mac でファイルを開く / Finder に出す (`{p, reveal}`) | 画面 | Origin、置き場 (`FILE_ROOTS`)、実行されうる物はエディタで開く | あり | server.ts `/open`・`open` |
| 17 | `/new` | POST | herdr の pane か Rex の window で新しい Claude を起こす (`{cwd, near}`) | 画面 (＋) | Origin、cwd は worktree 一覧にある物だけ | あり | server.ts `/new`・`newSession` |
| 18 | `/side` | 指定なし | `?name=` の親のサイドチャットの一覧・上限・`all` (上限に数えているサイドチャットの一覧、全部の会話)・`herdr` (親が herdr の会話で、herdr が動いている)・`rex` (親が Rex の会話)。親が居ない時はどちらも false。サイドチャットの `hand` は、Hand off Main の文が読まれるのを待つ間だけ true。サイドチャットの `to` は Hand off Main の送り先の行 (ふだんは `reply`、その行が記録から落ちていれば元の会話の一番新しい返事)。サイドチャットの `nth` は同じ返事から開いた何本目か (無い記録は 1) | 画面 | `name` は `NAME` | あり | server.ts `/side`・`sideGet` |
| 19 | `/side/open` | POST | サイドチャットを押すたびに 1 本起こす | 画面 | Origin | あり | server.ts `/side/open`・`sideAsk` |
| 20 | `/side/send` | POST | サイドチャットの pane へ送る。体は `{parent, n, made?, text}` で、made がサイドチャットと違えば 409 | 画面 | Origin | あり | server.ts `/side/send`・`sideSend` |
| 21 | `/side/close` | POST | `{parent, n, made}` で指定したサイドチャットを止める。作成時刻が違うか無ければ 409 | 画面 | Origin | あり | server.ts `/side/close`・`sideClose` |
| 22 | `/worktrees` | 指定なし | 新規の候補フォルダ。応答ヘッダ `x-rmv-fixed` | 画面 | なし | あり | server.ts `/worktrees`, folders.ts `worktrees` |
| 23 | `/speak` | POST | 読み上げの WAV (Gemini か VOICEVOX) | 画面 | Origin、4000 字まで | あり | server.ts `/speak`・`speak` |
| 24 | `/media` | 指定なし | `?name=` の会話で使った画像・PDF `[{p, t}]` (60 件まで) | 画面 | `name` は `NAME` | あり | server.ts `/media`・`media` |
| 25 | `/now` | 指定なし | `?name=` の会話の `{model, effort, ctx}` | 画面 | `name` は `NAME` | あり | server.ts `/now`・`now` |
| 26 | `/skills` | 指定なし | `?cwd=` の `/` 補完の候補 | 画面 | なし | なし | server.ts `/skills`・`skills` |
| 27 | `/keys` | 指定なし | 数字キーの上書き (config.json の `keys` があればそれだけ、無ければ state/keys.json、どちらも無ければ `{}`) | 画面 | なし | あり | server.ts `/keys` |
| 28 | `/file` | 指定なし | `?p=<絶対パス>` のファイルを返す。html・htm・svg は `content-security-policy: sandbox allow-scripts`。`?thumb=1` が付いた png・jpg・jpeg・webp は、短い辺 400px の縮小版 (`image/png`) が state/thumb/ にあればそれを返す。まだ無ければ待たずに原寸を返し、裏で 1 つずつ作る。短い辺が 400px 以下・1 億画素超・作れなかった画像は原寸のまま | 画面 (返事の中のリンク。`thumb=1` は右下の一覧)・rmp の受信箱 (`127.0.0.1:4310/file?p=` の URL をファイルとして扱う) | 置き場 (`FILE_ROOTS`、symlink の先も `REAL_ROOTS` で見る) と拡張子 (`FILE_EXT`)、`..` 不可、画面に出した文にそのパスが出ている物だけ (`inReplies`。出ていなければ 404)。`thumb=1` でも同じ | あり | server.ts `/file`・`file`・`inReplies`・`thumbOf`・`makeThumb` |
| 29 | `/history/<name>` | 指定なし (Codex の pane の行だけ GET) | 1 件の本文。`<name>` の形で分かれる: `codex-pane-…` / 知らせ (`botitem-…`) / 窓口役の仮の行 (`mainbot-…`) / `asking-<session>.md` (依頼文) / 普通の .md。要求ヘッダ `x-rmv-body` は記録の突き合わせだけに使い、応答は変わらない (37 の `/stall`) | 画面 | `name` は `NAME` (`^[\w.-]+\.md$`) | あり | server.ts の fetch の中の `NAME.test(m[1])` から下の、形で分ける所 |
| 30 | `/ui/<名前>` | 指定なし | 画面の部品。ui/ 直下で名前が `^[a-z0-9-]+\.(css\|js\|mjs)$` に合い、ui/ の一覧に同じ字の普通のファイルとして在る物だけ返す (`no-store`、.css は `text/css`、.js・.mjs は `text/javascript`)。ほかの名前・無いファイル・ui/ の外・ui/ の中の symlink (先を辿らない)・大文字小文字だけ違う名前は 404 | 画面 | 名前の形 (`/` と `..` を含められない) と ui/ の一覧との完全一致 | あり (test/ui-parts.test.sh) | server.ts `UI_PART`・`listedFile`・`pageVersion` |
| 31 | `/approve-worker` | POST | Orca の作業役の許可 1 件を `orca orchestration approve --dispatch <id> --prompt <approvalId> --from run:<runId>` で通す (`{session, dispatchId, approvalId}`)。打つ前に worker-list と inbox を取り直して照らし、外れたら何も打たない (読めない 503 / 仕事・許可が合わない・答え済み・人しか押せない 409)。Orca の断りは 409・502、時間切れは 504 | 画面 (作業役の行の『Bot許可』ボタン。`y` は効かない) | Origin、session・dispatchId・approvalId の正規表現 | あり | place-orca.ts `route`・`approveWorkerReq`・`approveWorker` |
| 32 | `/side/ask` | POST | 返事 1 つについてサイドチャットで聞く (`{name, text?}`)。押すたびにサイドチャットを 1 本起こす (同じ返事から 2 本目以降は `nth` に何本目かを書く。閉じた後も詰めない)。`text` があれば queue に積み、起動を待って送る (応答の `queued`)。応答の `made` はそのサイドチャットを作った時刻で、画面はサイドチャットで送った文を『番号 + made』で控える (番号は閉じると使い直す)。Rex のサイドチャットへは、入力待ちでもいつも queue に積み、入力待ちで欄が読めるのを確かめてから送る (`/side/send` も同じ)。`/side/open` と同じ関数で、server は 2 つの path を区別しない。違いは画面の呼び方: ＋ は `text` なしで `/side/open`、行メモのサイドボタンは `/side/ask` (赤メモの字・選んだ答え・写真がどれも無ければ `text` なし)。開けない・上限は 409 (上限の時だけヘッダ `x-rmv-side-limit` に上限の数) | 画面 (行メモのサイドボタン) | Origin、`name` は `NAME`、`text` は 1〜100000 字 | あり (test/side-tabs-server.test.sh・test/side-watch.test.sh) | server.ts `/side/ask`・`sideAsk`, ui/redpen.js `askSide` |
| 33 | `/side/queue` | POST | サイドチャットの queue に残った文 1 つをどうするか決める (`{parent, n, id, act}`)。`act` が `retry` = 待ちに戻してもう一度送る / `drop` = 送らずに捨てる。サイドチャットか文が記録に無ければ 409、ほかの `act` は 400 | 画面 (届いたか分からない文の『もう一度送る』『捨てる』) | Origin | `retry` はあり (test/side-tabs-server.test.sh)。`drop` はなし | server.ts `/side/queue`・`sideQueueAct`, ui/redpen.js `data-qa` |
| 34 | `/side/keep` | POST | 待ちのサイドチャットを自動で閉じるのを取りやめる (`{parent, n, made}`)。`side.json` の `hand` に取りやめた時刻を書くだけで、`hand` が無ければ何もしない。サイドチャットが記録に無い・made がサイドチャットと違う時は 409 | 画面 (待ちのサイドチャットに書き始めた時・中に焦点が入った時・Hand off Main を送る間に書き足した時) | Origin | あり (test/side-tabs.test.sh) | server.ts `/side/keep`・`sideKeep`, ui/redpen.js `sideKeep` |
| 35 | `/side/used` | POST | サイドチャットを自動で止めるまでの時間を数え直す (`{parent, n, made}`)。`side.json` の `used` に今の時刻を書くだけ。サイドチャットが記録に無い・made がサイドチャットと違う時は 409 | 画面 (サイドチャットタブを押した時・サイドチャットの中を押した時・字を打った時。1 本につき 1 分に 1 回まで) | Origin | あり (test/side-tabs-server.test.sh) | server.ts `/side/used`・`sideUsed`, ui/redpen.js `sideUsed` |
| 36 | `/answer` | POST | Rex の質問・計画の承認の行の回答ボタン。`{session, id, n, choices}` を、打つ直前に Rex の画面の質問・選択肢と照らし、同じ時だけ番号 `n` を 1 字打つ (Enter なし)。違う 409 (例 4 の文)・読めない 409 (`unverified: …`)・形の外 400 | 画面 (回答ボタン。`y`・数字キーは効かない) | Origin、session・n (1〜8)・choices (1〜8 個の文字列) の形 | あり | place-rex.ts `rex.route`・`rexAnswer` |
| 37 | `/stall` | POST | 本文エリアが止まった時の記録を state/body-stall.jsonl に足す (行の配列。決めた項目と値にちょうど合う行だけ書き、合わない行が混ざれば 400、書けなければ 500)。本文の要求 (`/history/<name>`) に画面が付ける要求ヘッダ `x-rmv-body` (画面ごとの乱数-通し番号) と突き合わせ、届くまでと返すまでの ms と、その間の server の様子 (起動の時刻・イベントループの遅れ・一覧や本文を返すまでの最大の ms) を足す | 画面 (3 秒より長くかかった時だけ) | Origin、4 万字まで | あり (test/body-stall.test.sh) | body-stall-log.ts `stall`・`watchReads` |

`/history` の 1 行の項目。動いている rmv の応答 (1 回の見本、311 行、Codex の行と知らせの行は 0 件) に出た物: `name codex bot prompt ts cwd label repo head end topic askFrom next sid side terminal live session perm agent title status lastOutputAt bg asking can peer delivery`。コードで足される物: Codex の pane の行の `codexPane` `replyTurn` (server.ts `history` の中の `livePanes`)、窓口役の仮の行の `mainbotSlot` (peer-orca-bot.ts `mainBotSlots`)、知らせの行の `notice: {kind, number, seen, session}` (`x-rmv-notices` 付きの時だけ、peer-orca-bot.ts `noticeRows`)。行の名前の形は 6 種 (返事の .md・`asking-…`・`codex-pane-…`・`botperm-<session>.md` (Bot の許可待ち、server.ts `history` の中の `botAlerts`)・`mainbot-…`・`botitem-…`)。dev-notes は『`codex` `codexPane` `bot` `terminal` の欄は消さない (古い画面や他の道具が読む)』と書いている。

`/ext/deliver` の 409 の本文の頭 (rmp の拡張機能がこの語で分ける): `stale` / `permission pending` / `draft` / `unverified` / それ以外 (`session not live` 等)。他に 400・403・404 (`unknown session`)・499 (`aborted`)・502・504。README の『端末へ合図を送る』節が約束している。

## 2. state/ の下のファイル

置き場は `RMV_STATE_DIR`、無ければ `<rmv の置き場>/state` (core.ts `STATE`)。hooks も同じ式で、自分のファイルの 1 つ上の `state` を使う (stop-to-fragment.py `STATE` ほか)。

| 置き場 | 形 | 書く | 読む (中) | 読む (外) | 出どころ |
|---|---|---|---|---|---|
| `history/<name>.md` | 返事の markdown そのまま。名前: 本体 `<YYYYMMDDTHHMMSSmmm>-<sid 先頭 8>.md`、Bot は末尾 `-bot.md`、Codex は `<時刻 μs>-<sid>-<uuid>.md` (Codex で動く Bot は `<時刻 μs>-<sid>-<uuid>-bot.md`)、汎用の口は `<時刻>-peer.<name>.<id>-bot.md` | stop-to-fragment.py (Stop・SubagentStop)・codex-stop.py・`/peer/<name>/reply` | `/history` `/history/<name>` `/media` | foyer の runner (meta の `name` から本文を読む) | stop-to-fragment.py `main` の中の `write(os.path.join(HIST, name), text)`, codex-stop.py `main` の中の `name`, peer-generic.ts `peerReply` |
| `history/<name>.json` | meta。本体 `{cwd, session_id, ts, name, terminal, herdr_pane, herdr_socket, herdr_label, herdr_tab}` + `prompt` `session_title` / subagent は `agent: {type, id}` / Bot は `orca_bot: {id, name, chat, home}` (Codex で動く Bot も同じ。Bot には `agent_kind` は付かない) / Bot 以外の Codex は `agent_kind: "codex"` で terminal 等は null / 汎用の口は `{ts, peer: {name, chat, id}}` だけ | 同上 | 同上 | foyer の runner (`herdr_pane` と `prompt` が一致し、送った後に書かれた物を探す) | stop-to-fragment.py `main` の中の `meta`, codex-stop.py `main` の中の `meta`, peer-generic.ts `peerReply` の中の `put(json` |
| (history の数) | 本体 200 件、Bot (`-bot.md`) は 100 件 + Bot ごとに新しい 5 件 | stop-to-fragment.py の prune | | | stop-to-fragment.py `KEEP`・`KEEP_BOTS`・`KEEP_PER_BOT` |
| `latest.html` | 最後の本体の返事の markdown | stop-to-fragment.py (Stop のみ) | `/fragment` | 見つからない | stop-to-fragment.py `main` の中の `latest.html`, core.ts `FRAGMENT` |
| `latest.json` | 最後の本体の返事の meta (history の .json と同じ) | stop-to-fragment.py (Stop のみ) | 無し (*.ts・index.html とも) | 見つからない | stop-to-fragment.py `main` の中の `latest.json` |
| `perm/<key>.json` | 許可待ちの間だけ `{id, tool, detail, ts, session_id, cwd, terminal, herdr_pane, herdr_socket, agent_id}` (+ Bot は `orca_bot`、Rex は `rex_block`・`rex_server`、Rex の質問・計画の承認は `ask`) | perm-state.py (PermissionRequest で置き、他の出来事で消す)、stop-to-fragment.py (SubagentStop で、記録の `agent_id` が終わったサブエージェントと同じ時だけ消す。本体と別のサブエージェントの記録は残す) | `/history` `/approve` `/answer` `/ext/deliver` | foyer の runner (`herdr_pane` とファイルの更新時刻) | perm-state.py `PERM`・`main`, stop-to-fragment.py `drop_agent_perm`, core.ts `PERM`・`PERM_TTL`・`loadPerm` |
| `perm-notify` | 1 行目 = シェルのコマンド。許可待ちの文面を標準入力に渡す | 利用者 | perm-state.py | foyer の runner (1 行目を同じ送り口に使う) | perm-state.py `notify` |
| `prompt/<key>.json` | 依頼 `{prompt, ts, session_id, …}` / 起動直後 `{prompt: "", waiting: true, ts, session_id, cwd, terminal, herdr_pane, herdr_socket}` | prompt-state.py・session-wait.py (置く)、stop-to-fragment.py (消す) | `/history` (返事待ち・仮の行) `/history/asking-…` `/now` | 見つからない | prompt-state.py `PROMPT`, session-wait.py `PROMPT`, stop-to-fragment.py `main` の中の `pf`, core.ts `PROMPT`・`WAIT_TTL`, events.ts `readState` |
| `bg/<key>.json` | `{tasks: [{id, type, description}], ts, session_id}` | stop-to-fragment.py (Stop の `background_tasks`) | `/history` の `bg` | 見つからない | stop-to-fragment.py `bg_state`, events.ts `readState` |
| `ctx/<sid>.json` | `{size}` (Claude Code の context の窓の大きさ) | statusline (rmv の中に書き手は無い) | `/now` | | server.ts `now` の中の `/ctx/` を読む所 |
| `paste/<ms>-<8 桁>.<ext>` | 貼った画像・動画・PDF | `/paste` | `/send` (`images`)・`/media` | | server.ts `paste`・`send` の中の `PASTED` |
| `paste/<sid>.txt` | 貼った物のパス (1 行 1 つ、増えるだけ) | `/send` | `/media` | | server.ts `send` の中の `clips`、`media` の中の `MEDIA` |
| `side.json` | `{"<親の sid>": [サイドチャット {n, nth, pane, socket, tab, term, sid, state, made, why, lost, alive, reply, replyTs, queue, rex, hand, used, up, ownSid, auto}]}`。`hand` は Hand off Main で送ったサイドチャットだけに在る `{at: {<記録のファイル>: 長さ}, want: [{h: 文の値, t: 打つ前の時刻, ok: 打ち終えた}], off: 取りやめた時刻, own: [その後に queue から打った文の値]}`。`rex` は Rex のサイドチャットだけに在る `{server, session, block}` で、その時 `pane`・`tab` は空。`used` は最後に rmv で触った時刻、`up` は元の会話を最後に見た pid、`ownSid` は起こして 30 秒以内に見えた会話 ID (無いサイドチャットは自動では止めない)、`nth` は同じ返事から開いた何本目か (この版より前に開いた物には無く、1 本目と数える)、`auto` は自動で止めている途中か場所を閉じ残したサイドチャットだけに在る `{why, pid}` | `/side/*`・起動時の照らし合わせ | `/side` `/history` `/sessions` | | server.ts `SIDE`・`readSide`・`writeSide` |
| `side-sids.txt` | サイドチャットの sid を 1 行 1 つ。Rex のサイドチャットは `block:<UUID>` の行も足す (増えるだけ) | server | 一覧からサイドチャットを除く | | server.ts `SIDE_SIDS`・`addSideMarks`・`learnSid`・`sideMarks` |
| `side-kept/<ownSid>.json` | `{msgs: [{name, ts, prompt, body}], replyHead}`。自動で止めたサイドチャットのやりとりの新しい 10 件の写し。サイドチャットタブを消した時に消し、どのサイドチャットの物でもない物は起動時に消す | server (自動で止める直前) | `/side` (止まったサイドチャットだけ。`history/` の方が新しければ使わない) | `history/` を読む | server.ts `SIDE_KEPT`・`keepTalk`・`sideGet`・`sweepKept` |
| `orca-workers.json` | 作業役の端末 handle の配列 (増えるだけ) | server | Agent 側に回す判定 | | place-orca.ts `WORKERS`・`savedWorkers` |
| `notice-seen.json` | `{since, seen: {uid: 鍵}}` | `/notice/seen` | 知らせの行 | | peer-orca-bot.ts `NOTICE_SEEN`・`saveSeen` |
| `bot-replied.json` | `{<bot id>: <返事の name>}` (窓口役の Bot ごとに、rmv から返した時のその Bot の一番新しい返事) | `/send` (窓口役の Bot の返事の行へ送って ok の時) | `/history` の `owed` (送り先の一覧の紫の行の 💡) | 空として扱う (読めない時は console に 1 行) | peer-orca-bot.ts `BOT_REPLIED`・`markReplied`・`owedOf` (server.ts `history` が `state` で当てる)、peer-orca-bot.ts `send` の中の `markReplied` |
| `send.jsonl` | 送信の記録 1 行 1 件 (本文は書かない)。形は送り先で違う (端末 / `enterRetry` / Bot / 汎用 / Codex) | server | 無し (書くだけ) | | server.ts `send` の中の `send.jsonl`・`enterRetry`, peer-orca-bot.ts `botSend`, peer-generic.ts `peerSend`, peer-codex.ts `codexQueue` |
| `perm-orphan.jsonl` | 許可待ちに載せる行が無かった記録 | server | 無し | | core.ts `PERM_ORPHAN`, server.ts `historyItems` の中の `PERM_ORPHAN` |
| `pane-read.jsonl` | 状態だけの行の本文取得と一覧から推定した区間 (既定は切、0600) | server | 無し | | pane-read-log.ts |
| `dbg.jsonl` | `{ts, ua, v}`。戻るの記録は `ua` の無い `{ts, v}` | `/dbg` | 無し | | server.ts `dbg` |
| `body-stall.jsonl`・`body-stall.jsonl.1` | 本文を出すのに 3 秒より長くかかった回の `slow` と `end` の行 (0600、1 MB ごとに `.1` へ移す。値は docs/config.md) | `/stall` | 無し | | body-stall-log.ts |
| `keys.json` | `{"<数字>": "<送る文>", "models": [...]}` | 利用者 | `/keys` | | server.ts `/keys` |
| `config.json` | 設定 1 枚 (docs/config.md) | 利用者 | 起動時に 1 回 (core.ts)・perm-state.py は許可待ちのたび (`permNotifyLabels`) | | core.ts `CONFIG_TYPES`・`parseConfig`・`loadConfig`, perm-state.py `notify_labels` |
| `config.last-good.json` | 前に読めた config.json の控え | server (読めた時) | server・perm-state.py (config.json が読めない時) | | core.ts `loadConfig` の中の `config.last-good.json`, perm-state.py `notify_labels` の中の `config.last-good.json` |
| `env` | `KEY=VALUE` の行 (環境変数) | 利用者 | launchd の起動スクリプトが読み込む (server は直接読まない) | | launchd/harness-rmv の `state/env` を読む所 |
| `thumb/<sha1>-<更新時刻>-<大きさ>.png` | `/file?thumb=1` の縮小版 (短い辺 400px。増えるだけ) | `/file` | `/file` | | server.ts `THUMB`・`thumbOf` |
| `file-seen.txt` | 画面に出した文のうち state に残らない物の控え (起動時に 4MB を超えていたら空にする) | server | `/file` (返事に出たパスかを見る) | | server.ts `SEEN`・`keepShown`・`inReplies` |
| `events/<YYYY-MM-DD>.jsonl` | 出来事の記録。1 行 1 件、足すだけ。形は contracts.md の (a)。依頼文も入るので自分だけが読める権限 (0600)。7 日前の分まで残し、その日の最初の 1 行を書く時に古い日を消す | stop-to-fragment.py・codex-stop.py・prompt-state.py・session-wait.py・perm-state.py・`/peer/<name>/reply` | 会話の表 (`/history` の一覧。出来事が無い分は上の今のファイルから作る) | | stop-to-fragment.py `event`・`EVENT_DAYS`, events.ts `appendEvent`・`readState`, server.ts `historyItems` |

`<key>` (perm・prompt・bg のファイル名) = `/history` の `session` と同じ式: 端末 handle、herdr の pane があれば `<handle>__<pane>` (`:` は `-`)、名前付きの herdr session は末尾に `__<名前>`、どちらも無ければ session_id (core.ts `paneKey`・`herdrSessionName`・`sessionKey`、stop-to-fragment.py の `session_key`)。

## 3. hook の配線

利用者は Claude Code の settings.json の `hooks` に `python3 <clone した場所>/hooks/<名前>.py` を書く (README・docs/config.md、timeout は 5 秒の例)。

| hook | 呼ばれる前提の出来事 (文書の約束) | 書いてある所 | すること |
|---|---|---|---|
| stop-to-fragment.py | `Stop` (必須)・`SubagentStop` (任意) | README『セットアップ』2 | history に返事を積む。Stop だけ latest.* と bg を書き、prompt を消す。SubagentStop だけ、終わったサブエージェントの許可の記録 (perm) を消す (記録の `agent_id` が同じ時だけ、`drop_agent_perm`) |
| perm-state.py | `PermissionRequest`・`PostToolUse`・`PostToolUseFailure`・`Stop`・`UserPromptSubmit` | docs/config.md『許可ボタンを使う』 | PermissionRequest で perm を置き、他の出来事で消す。perm-notify があれば外へ知らせる |
| prompt-state.py | `UserPromptSubmit` | docs/config.md『依頼文を返事の上に出す』 | prompt に依頼文を置く |
| session-wait.py | `SessionStart` (`"matcher": "startup\|clear"`) | docs/config.md『依頼文を返事の上に出す』 | prompt に待機中を置く (コードも `source` が `startup` の時だけ。Rex の block は /clear も) |
| codex-stop.py | Codex の hooks.json の `Stop` (timeout 10) | docs/config.md『Codex の返事を載せて…』 | history に Codex の返事を積む (通常は `agent_kind: "codex"`、Bot は `orca_bot` のみを印にする。Bot の返事の最後の空でない行が `NO_REPLY` なら `reply-none` の出来事だけ) |

- `Stop` は stop-to-fragment.py と perm-state.py を同じ配列に並べる約束 (別の `Stop` を書くと上書き、docs/config.md)。
- hook が使う stdin の項目 (`data.get` を機械的に拾った): 共通 `hook_event_name` `session_id` `cwd` `transcript_path` / stop-to-fragment.py: `last_assistant_message` `background_tasks` `agent_type` `agent_id` `agent_transcript_path` / perm-state.py: `tool_name` `tool_input` `agent_id` / prompt-state.py: `prompt` / session-wait.py: `source` (`hook_event_name` `transcript_path` は使わない) / codex-stop.py: `last_assistant_message`。
- hook が使う環境変数: `ORCA_TERMINAL_HANDLE` `ORCA_AGENT_SESSION_ID` `ORCA_STRUCTURED_SESSION` `HERDR_ENV` `HERDR_PANE_ID` `HERDR_SOCKET_PATH` `CLAUDE_CODE_ENTRYPOINT` `CLAUDE_CONFIG_DIR` (どの端末・pane・Bot の会話か、対話かの見分け、stop-to-fragment.py)、`RMV_STATE_DIR` (全部)、`RMV_HERDR_BIN` (perm-state.py・stop-to-fragment.py)、`RMV_PS_BIN` `RMV_SESSIONS_DIR` `RMV_ORCA_BOTS_DIR` (stop-to-fragment.py)、旧名 `RMX_*` の写し。
- perm-state.py・prompt-state.py・session-wait.py・codex-stop.py は、同じ置き場の `stop-to-fragment.py` をファイル名で読み込んで `session_key` などを使う (perm-state.py `fragment` ほか)。

## 4. public の利用者に約束している面

README.md と docs/config.md に書いてある物だけ。

| 種類 | 約束 | 書いてある所 |
|---|---|---|
| 起動 | `bun run server.ts` で手で起動。`bash launchd/install.sh` で常駐 (ログイン時に起動)。常駐中は `.ts` (フォルダの下も。`test/`・`state/`・`node_modules/`・`.` で始まるフォルダを除く) か `launchd/harness-rmv` が手元の main で新しくなると、処理中の送信を待って (最長 60 秒) 起動し直す | README『セットアップ』 |
| port | 既定 4310、`RMV_PORT` で変える。`127.0.0.1` だけで待ち受け、認証なし | config.md『ポート』、README『注意』 |
| 設定 1 枚 | state/config.json の項目: `mainBots` `noticeBot` `workerLabels` `permNotifyLabels` `keys` `editorApp` `newCommand` `sideCommand` `ttsProvider` `ttsKeychainService` `ttsModel` `ttsVoice` `ttsStyle` `voicevoxUrl` `voicevoxSpeaker` `peers`。読む順 環境変数 → config.json → 既定。読めない時は config.last-good.json | config.md『設定 1 枚』 |
| 環境変数 | `RMV_ORIGINS` `RMV_EXT_ORIGINS` `RMV_PORT` `RMV_MAIN_BOTS` `RMV_NOTICE_BOT` `RMV_EDITOR_APP` `RMV_NEW_CMD` `RMV_HERDR_BIN` `RMV_CC_SETTINGS` `RMV_CODEX_BIN` `RMV_CODEX_PANE_BACKENDS` `RMV_CODEX_PANE_REPLIES` `RMV_PANE_COUNT` `RMV_BACK_LOG` `RMV_TTS_*` `RMV_VOICEVOX_*` `GEMINI_API_KEY`、合言葉の `RMV_PEER_TOKEN_*` | README・config.md |
| ファイル | state/config.json・state/keys.json・state/env (launchd で読む)・state/perm-notify・state/config.last-good.json (rmv が書く)・履歴は state/ に直近 200 件 | config.md、README『注意』 |
| 受け口 | `GET /sessions` (項目・`x-rmv-live`・CORS なし)、`POST /ext/deliver` (本文・409 の頭の語・200 の形・`RMV_EXT_ORIGINS`)、`POST /peer/<name>/reply` (`x-rmv-token`・`id` `chat` `text` の形と上限・同じ id は増えない・403)、画面は `http://127.0.0.1:4310` | README『一覧を読む』『端末へ合図を送る』、config.md『HTTP で受ける口』 |
| 送るコマンド | `peers[].send` を配列のまま起こす、`{chat}` を置き換え、本文は標準入力、環境は `PATH` `HOME` だけ、30 秒で止める | config.md『コマンドで送る口』 |
| hook | 3. の表 | README・config.md |
| 返事の書式 | Low-Load の `話題:`・`終了: OK / NG`・『決めること』の『問い: 選択肢 / 選択肢』・A〜E の表を決まった所に描く | README『Low-Load 出力スタイルと組み合わせる』 |
| 知らせ | 頼んだ会話は、item を作った Bot の会話に最初に届いた依頼の最後の 1 行 `頼んだ会話: <会話の ID>` で決まる | config.md『Bot の判断待ちと完了を出す』 |
| Codex | `RMV_CODEX_PANE_BACKENDS` の JSON の形 (`/history` のファイル名 → `{url, tokenEnv}`)、`RMV_CODEX_PANE_REPLIES` (ファイル名 → rollout のパス) | config.md『Codex の返事を…』 |

文書に無く、コードにだけある環境変数: `RMV_STATE_DIR` `RMV_PROJECTS_DIR` `RMV_SESSIONS_DIR` `RMV_GHOSTEX_STATUS_DIR` `RMV_MONO_FONT` `RMV_LIVE_TTL_MS` `RMV_ORCA_WAIT_MS` `RMV_NOTICE_TTL_MS` `RMV_WT_TTL_MS` `RMV_ENTER_WAIT_MS` `RMV_SIDE_IDLE_MS` `RMV_SIDE_LOOK_MS` `RMV_ORCA_BIN` `RMV_ORCA_BOTS_DIR` `RMV_PS_BIN` `RMV_OPEN_BIN` `RMV_OSASCRIPT_BIN` `RMV_PBCOPY_BIN` `RMV_PBPASTE_BIN` `RMV_THUMB_SIPS` (試験の差し替え口)、`RMV_MAX_FOOTPRINT_MB` `RMV_RESTART_ON_CHANGE` (launchd の起動スクリプトが既定を入れる)、旧名 `RMX_*` の写し (core.ts の頭の `RMX_` を読み替える所)。

`settings.local.example.json` について:
- README.md・docs/config.md には名前が無い (`rg 'settings\.local\.example|example\.json' README.md docs/` の当たりは docs/dev-notes.md:15 の 1 件だけ)。
- ファイルとして git に入ったことが無い (`git log --all --name-only` に `example` を含む名前が 0 件)。名前は dev-notes の文として commit 18f095d (v0.3.0) で入っただけ (`git log --all -S`)。
- 今の配線の約束は README・docs/config.md の JSON の例が正。

### rmv が外へ出す形 (相手が頼っている)

| 出す物 | 形 | 頼っている相手 | 出どころ |
|---|---|---|---|
| 端末への合図 | `/rmp <ticket>` + Enter (ticket は `^\d{8}-\d{6}-\d{6}$`) | rmp (Claude Code の `/rmp`) | server.ts `EXT_TICKET`・`extDeliver` |
| Bot への送信 | `orca orchestration send --to bot:<id> --type handoff --from rmv --subject=<1 行目>`、本文の最後に結びの 1 行 (`BOT_SIGNOFF`) | Orca の Bot | peer-orca-bot.ts `BOT_SIGNOFF`・`botSend` |
| 許可待ちの知らせ | `🔴 許可待ち: <repo> · <tool> · <detail>` + 場所 (herdr の pane、Rex の session 名 / タブ名、取れなければ block の ID) の 1 行を perm-notify のコマンドの標準入力へ | 利用者が置いた送り口 | perm-state.py `notify` の中の `msg` |

rmv が読みに行く外の物 (参考、1 行): orca と herdr の CLI、`ps`、Claude Code の transcript (`RMV_PROJECTS_DIR`)・pid ごとの記録 (`RMV_SESSIONS_DIR`)・settings.json の `model`、statusline の別の置き場 (`RMV_GHOSTEX_STATUS_DIR`)、Orca の Bot の置き場 (`RMV_ORCA_BOTS_DIR`)。

## 5. 気づき

壊れやすい所:
- foyer の runner は state/history の .json の項目 (`herdr_pane` `prompt` `name`)・JSON の書き方 (Python の `json.dumps` の既定の `": "` の空白)・ファイルの更新時刻に頼って返事を探す。項目名・書き方・置き場を変えると、runner が返事を見つけられなくなる。
- foyer の runner と statusline は state/ の置き場を直に知っている (rmv を別の所に clone すると外れる)。state/ctx/ は rmv の中に書き手が無く、約束はコードの注釈にだけある。
- `/sessions` の `session` の鍵の形 (2. の `<key>`、herdr の pane なら末尾が `__<pane>`) から pane を読み取る repo 外の利用者がいる。鍵の形は文書に無く、コードにだけある約束。
- rmp の拡張機能は、`{}` を `POST /ext/deliver` に送って 400 なら opt-in 済み、403 なら未設定と見る。本文を確かめる前に Origin を見る順を変えると壊れる。
- rmp のサイドパネルは `?s=<session>` と `?repo=<フォルダ名>` で画面を開く。画面の URL の引数 (`s` `repo` `mode`、index.html の `params.get`) は文書に無い。
- `x-rmv-live` は README に、`x-rmv-page` `x-rmv-fixed` `x-rmv-notices` `x-rmv-body` はコードにだけある。409 の頭の語は README にある。
- hooks は自分の置き場から state/ を決め、他の hook は `stop-to-fragment.py` をファイル名で読む。hooks/ の名前・置き場を変えると、利用者の hook 設定も書き直しになる。
- 起動し直しの見張りはフォルダの下の `*.ts` も見る (`test/`・`state/`・`node_modules/`・`.` で始まるフォルダを除く) (server.ts `readSources`、rmv-jyk で直した。直す前は直下の `*.ts` と `launchd/harness-rmv` だけで、コードをフォルダに分けると常駐中の自動の起動し直しが黙って効かなくなっていた)。
- 文書に無い差し替え用の環境変数 (`RMV_STATE_DIR` `RMV_PROJECTS_DIR` `RMV_SESSIONS_DIR` `RMV_ORCA_BIN` など) で server.ts を起こす script が rmv の外にもある。名前を変えると外れる。
- `latest.json` は書く物はあるが、rmv の中にも、探した範囲の外にも読む物が無い。
- `/skills` には試験が無い。`/dbg` の試験は戻るの記録と、ほかの行が今までどおり増える事だけ (test/back-log.test.sh)。
- `/sessions` の行の項目と `/ext/deliver` の判定は `historyItems()` を共有している (server.ts `historyItems`)。一覧の作り方を変えると、外の 2 つの口も一緒に変わる。

文書とコードの食い違い (コードが今の動き):
- docs/dev-notes.md:15 の `settings.local.example.json` は無い。配線先も『対象 repo の `.claude/settings.local.json`』で、README の『Claude Code の settings.json』と違う。
- docs/dev-notes.md の `/paste` は『png / jpeg / gif、20 MB まで』。コードは png・jpeg・gif・mp4・mov・webm・pdf の 7 種で 120 MB まで (server.ts `PASTE_EXT`・`PASTE_MAX`)。
- docs/dev-notes.md の `/open` は『`-R` 無しは `.code-workspace` `.xlsx` … `.csv` `.md` だけ』。コードは `code-workspace xmind xlsx docx pptx` と、先頭 8KB に NUL が無いテキスト全部。実行されうる物はエディタで開く (server.ts `DEFAULT_APP_EXT`・`EXEC_EXT`・`open`)。
- docs/dev-notes.md の `latest.json` は `cwd session_id ts terminal`。コードは history の meta と同じ項目を全部書く。
- 食い違いは無くなった: docs/config.md『パネル入力欄の表示』の context の使用量は、今はコードと同じ『199k · 50%』の形で、色は割合でなく量で決まると書いてある (300k 以上で黄、500k 以上で赤。ui/chat.js `showCtx`・`CTX_WARN_TOKENS`・`CTX_CRIT_TOKENS`)。README の説明とも合っている。
- README『注意』は『直近 200 件』。Bot の返事は別枠で 100 件 + Bot ごとに 5 件 (stop-to-fragment.py `KEEP`・`KEEP_BOTS`・`KEEP_PER_BOT`。docs/config.md の『HTTP で受ける口』には 100 件とある)。
- 食い違いは無くなった: perm-state.py の冒頭の説明が消す出来事に挙げる `PostToolUseFailure` は、今は README と docs/config.md『許可ボタンを使う』の配線にもある。外すと、許可した道具が失敗した時、許可待ちの印は次の出来事 (次の道具の `PostToolUse` か `Stop`) まで残る。
