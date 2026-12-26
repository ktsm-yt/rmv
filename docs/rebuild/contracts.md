# 土台の型 3 枚 (段 0 の下書き)

基点: 444395d (2026-12-01 の main)。場所は行番号でなく `ファイル 名前` で指す (名前は今のコードにある物)。行番号が残るのは c-1 の表だけで、基点の時点の行。

作り替え (方向 B) の土台になる型を 3 枚、TypeScript の型で下書きする。**(b) と (c) は下書きで、決めていない。** 名前・形・分け方は user と決める。(a) の a-2〜a-4 は動くコード (events.ts と hooks/) に入れた形に合わせてある。

- (a) 出来事の型: hook とつなぎ役が今 `state/` に書いている物を、出来事の列として書き直した形
- (b) 一覧の行の型: 今の `/history` の 1 行の全部の項目と、行をまとめる鍵の決まり
- (c) つなぎ役の口の型: server.ts が peer-*.ts から読み込む名前 54 個を『見つける / 状態 / 届ける / できること』に仕分けた表と、口の下書き

index.html は他の作業で行が動くので、関数名を添える。

---

## (a) 出来事の型

### a-1. 今の姿: 誰が state/ に何を書くか

`<key>` = 行のまとめ目印 (hooks/stop-to-fragment.py の `session_key` = core.ts の `sessionKey`。(b) の b-3)。`<ts>` = ローカル時刻 `YYYYMMDDTHHMMSS` + ミリ秒 3 桁。

| 書き手 (起きる時) | 書くファイル | 項目 | いつ書く / いつ消す・上書き |
|---|---|---|---|
| stop-to-fragment.py (Claude の Stop) | `history/<ts>-<sid 先頭 8>.md` (本文) + 同名 `.json` | cwd, session_id, ts, name, terminal, herdr_pane, herdr_socket, herdr_label, herdr_tab, session_title (取れた時), prompt (依頼文のファイルがあり待機中でない時) | 本体の返事のたび (stop-to-fragment.py `main` の中の `meta`)。ただし Orca の端末か herdr の pane に居る時だけ (どちらも無く Bot でもなければ何も書かない、stop-to-fragment.py `main` の中の `terminal is None and not herdr_pane`)。prune で 200 件を超えた古い順に消す (stop-to-fragment.py `prune`) |
| 同上 | `latest.html` (本文) / `latest.json` (上と同じ meta) | 同上 | 本体の返事のたびに上書き (stop-to-fragment.py `main` の中の `latest.html`・`latest.json`) |
| 同上 | `bg/<key>.json` | tasks [{id, type, description}], ts, session_id | Stop のたび。running の物が無ければ消す。24 時間より古いファイルは消す (stop-to-fragment.py `bg_state`) |
| 同上 | `prompt/<key>.json` を消す | — | 本体の返事を保存する時に読んで meta.prompt に移し、消す (stop-to-fragment.py `main` の中の `pf`) |
| stop-to-fragment.py (SubagentStop) | `history/<ts>-<sid 先頭 8>.md` + `.json` | 本体と同じ meta から session_title・prompt を除き、agent {type, id} を足す。session_id は親の会話の物。cwd は一時 worktree を親の repo に寄せる。本文は 4000 字まで | agent_type のある SubagentStop のたび (stop-to-fragment.py `main` の中の `sub`)。latest.* と bg は触らない |
| stop-to-fragment.py (Bot の Stop) | `history/<ts>-<sid 先頭 8>-bot.md` + `.json` | 本体と同じ meta + orca_bot {id, name, chat, home}。cwd は Bot の置き場に置き換える。terminal・herdr_* は null | Orca の Bot の会話 (端末も pane も無く、Bot の置き場が 1 つに決まる) の返事のたび (stop-to-fragment.py `main` の中の `bot`)。prune は Bot 100 件 + Bot ごと 5 件 (stop-to-fragment.py `prune` の中の `KEEP_BOTS`・`KEEP_PER_BOT`)。最後の行が `NO_REPLY` なら記録せず依頼文のファイルだけ消す (stop-to-fragment.py `main` の中の `NO_REPLY`) |
| prompt-state.py (UserPromptSubmit) | `prompt/<key>.json` | prompt, ts, session_id, cwd, terminal, herdr_pane, herdr_socket, herdr_label, herdr_tab, orca_bot (端末も pane も無い Bot の時だけ) | 依頼のたびに上書き (prompt-state.py `main`)。自動の通知と対話でない会話は書かない。返事の保存で消える |
| session-wait.py (SessionStart) | `prompt/<key>.json` | prompt (""), waiting (true), ts, session_id, cwd, terminal, herdr_pane, herdr_socket | `source=startup` の時だけ (Rex の block は /clear も) (session-wait.py `main`)。端末も pane も無ければ書かない。依頼で上書き・返事で消える。24 時間を過ぎた待機中は起動のたびに消す (session-wait.py `prune`) |
| perm-state.py (PermissionRequest) | `perm/<key>.json` | id (8 桁), tool, detail (120 字), ts, session_id, cwd, terminal, herdr_pane, herdr_socket, agent_id, rex_block・rex_server (Rex の時だけ), ask (Rex の質問・計画の承認の時だけ。`{kind: "question", q, choices}` か `{kind: "plan"}`。choices は回答ボタンで答えられる形の時だけ label の並び、ほかは null), orca_bot (端末も pane も無い Bot の時だけ) | 許可ダイアログのたび (perm-state.py `main` の中の `rec`)。対話でない会話は書かない |
| perm-state.py (PostToolUse / Stop / UserPromptSubmit ほか) | `perm/<key>.json` を消す | — | UserPromptSubmit は無条件に消す。ほかは記録の agent_id と同じ時だけ消す (perm-state.py `main`)。stop-to-fragment.py も SubagentStop で消す (記録の agent_id が終わったサブエージェントと同じ時だけ。本体と別のサブエージェントの記録は残す、stop-to-fragment.py `drop_agent_perm`) |
| codex-stop.py (Codex の Stop) | `history/<ts(マイクロ秒)>-<thread>-<乱数>.md` + `.json`。Orca の Bot の会話は末尾が `-bot.md` | cwd, session_id (= thread), ts, name, terminal (null), herdr_pane (null), herdr_socket (null), herdr_label (null), herdr_tab (null), agent_kind ("codex")。Bot の会話は agent_kind の代わりに orca_bot {id, name, chat, home} を持ち、cwd は Bot の置き場 | 対話の会話 (rollout の 1 行目で確かめる。Orca の Bot が companion で呼んだ会話は除く) の返事のたび (codex-stop.py `main`)。prune は Claude と同じ。Bot の会話は最後の行が `NO_REPLY` なら記録せず、出来事 reply-none だけを残す (codex-stop.py `main`) |
| peer-generic.ts `peerReply` (POST /peer/<名前>/reply) | `history/<ts>-peer.<名前>.<id>-bot.md` + `.json` | ts, peer {name, chat, id} | 合言葉の合う返事のたび (peer-generic.ts `peerReply`)。同じ id の記録が今あれば書かない。prune は呼ばない |
| peer-orca-bot.ts | `notice-seen.json` / `send.jsonl` | {since, seen {uid: 鍵}} / 送った記録 | Bot の返事は書かない (書くのは stop-to-fragment.py と codex-stop.py)。知らせを開いた時 (peer-orca-bot.ts `noticeSeenPost`) と送った時 (peer-orca-bot.ts `botSend`) |
| server.ts (POST /send) | `bot-replied.json` | {<窓口役の bot id (小文字)>: 返した時のその Bot の一番新しい返事の name} | 窓口役の Bot の返事の行へ送って ok の時だけ (server.ts `send` の中の `markReplied`)。前の値より古い name では上書きしない。読むのは `/history` の `owed` (💡、server.ts `history` の中の `owed`) |

`state/` に書くが出来事の型の外に置く物 (server とつなぎ役の作業記録): `send.jsonl`・`perm-orphan.jsonl`・`paste/`・`side.json`・`side-sids.txt`・`orca-workers.json`・`notice-seen.json`・`bot-replied.json`・`pane-read.jsonl`・`dbg.jsonl`・`body-stall.jsonl`・`config.last-good.json`。`ctx/<sid>.json` は statusline が書く (rmv の外)。

### a-2. 出来事の型

動くコードに入れた形。型の正本は events.ts の `RmvEvent`、Python 側の書き手は hooks/stop-to-fragment.py の `event`。

```ts
type RmvEvent = {
  v: 1;
  at: string;       // 起きた時刻 (ミリ秒まで、時差つき)。秒で切ると今のファイルの ts と同じ
  wrote: number;    // この行を書いた時刻 (epoch のミリ秒)。今のファイルを書き終えた後に取る
  conv: {           // 会話 (第一の単位)
    by: string;                 // "claude" | "codex" | "orca-bot" | "peer"。増えてよい
    id: string;                 // Claude の session_id / Codex の thread / Bot と汎用の相手の chat
    session: string | null;     // 記録の session_id。汎用の相手は null
    who: { id: string; name: string } | null;  // 名前のある相手 (Bot・汎用の相手)。Claude・Codex は null
  };
  place: {          // その時いた場所。会話の鍵ではなく属性
    key: string;                // 今の行のまとめ目印 (session_key)。汎用の相手は peer.<名前>.<chat>
    cwd: string | null;
    ref: Record<string, string | null>; // 相手に固有の宛先。名前は今のファイルの項目と同じ
                                // (terminal・herdr_pane・herdr_socket・herdr_label・herdr_tab・rex_block・rex_server)
  };
} & (
  | { kind: "start" }                        // 起動した (source=startup だけ。Rex の block は /clear も)
  | { kind: "prompt"; text: string }
  | { kind: "reply"; record: string;         // history の名前 (… .md)。本文はここを読む
      prompt: string | null;                 // その返事を引き出した依頼文 (今の meta.prompt)
      title: string | null;                  // 会話の題名 (今の session_title)
      sub: { type: string; id: string | null } | null }  // subagent の返事
  | { kind: "reply-none" }                   // Bot が NO_REPLY で終えた
  | { kind: "bg"; tasks: { id: string | null; type: string; description: string }[] }  // 空 = 全部終わった
  | { kind: "perm-ask"; id: string; tool: string; detail: string; agentId: string | null; ask?: Ask | null } // ask = Rex の質問・計画の承認だけ (core.ts の Ask)
  | { kind: "perm-clear"; id: string | null; by: string }   // id = 消した許可待ちの id。by = hook の名前
);
```

置き場と書き方:

- `state/events/<書いた日 YYYY-MM-DD>.jsonl` に 1 出来事 1 行。新しく作る時の権限は 0600 (依頼文が入る)。7 日より古い日のファイルは、その日の最初の 1 行を書いた書き手が消す
- 改行 + JSON + 改行を 1 回の write で足す。途中で切れた行があっても、壊れるのはその 1 行だけ
- 書くのは今のファイルを書いた・消した後だけ。何も変えなかった回は書かない。書けなくても何も出さず、今のファイルと hook の動きは変えない。だから出来事は欠けうる (欠けた分は今のファイルから読む)
- perm-clear の会話と場所は、消した許可待ちの記録の物 (記録が読めない時だけ、消した hook が受けた物)

### a-3. 今の項目 → 型の対応

| 今の項目 (ファイル) | 型のどこ |
|---|---|
| `.md` の本文 (history) | 入れない。reply.record の名前で引く |
| session_id (Claude) | conv = { by: "claude", id, session } |
| session_id (Codex) + agent_kind "codex" (Bot でない時。Bot は orca_bot の行と同じ) | conv = { by: "codex", id, session } |
| orca_bot.chat / orca_bot.id・name / session_id | conv = { by: "orca-bot", id } / who / session |
| peer.chat / peer.name | conv = { by: "peer", id } / who (id も name も相手の名前) |
| ts | at |
| `<key>` (prompt・perm・bg のファイル名、記録から作る行のまとめ目印) | place.key |
| cwd | place.cwd |
| terminal・herdr_pane・herdr_socket・herdr_label・herdr_tab・rex_block・rex_server | place.ref の同じ名前 |
| name | reply.record |
| session_title | reply.title |
| agent {type, id} | reply.sub |
| prompt (history の .json) | reply.prompt |
| prompt (prompt/<key>.json) | prompt.text |
| waiting: true (prompt/<key>.json) | kind "start" |
| 依頼文のファイルを消す (返事の保存時) | 書かない。reply が来た事で『返事待ちでない』と分かる |
| Bot の NO_REPLY | kind "reply-none" |
| id / tool / detail / agent_id / ask (perm/<key>.json) | perm-ask の id / tool / detail / agentId / ask |
| perm/<key>.json を消す | perm-clear (id で perm-ask と結ぶ) |
| tasks (bg/<key>.json) / ファイルを消す | bg.tasks / bg.tasks = [] |

### a-4. 今の項目で型に入らない物

| 項目 | 今の使い道 | 入れない理由 |
|---|---|---|
| `.md` の本文 | 返事の表示 | 外の道具が読むので history に書き続ける。2 重に持たない |
| peer.id | 同じ id の返事を 1 回だけ受ける | 今どおり history のファイル名で弾く |
| orca_bot.home | Bot の返事の cwd | reply の place.cwd に同じ値が入る |
| latest.html / latest.json | `/fragment` (履歴の前の画面) | 最新の reply の写し |
| prune (200 / 100 / Bot ごと 5) | 置き場の上限 | 記録の持ち方の決まりで、出来事ではない |
| perm-notify (外への知らせ) | 許可待ちを外へ送る | 出来事を受けて動く側の仕事 |

### a-5. 迷った所 (user に聞く候補)

a-2 の形で決まった物: 列にして、今のファイルも並べて残す / Bot の会話の ID は chat (行のまとめは今の session_key のまま) / subagent の返事は親の会話の中の出来事 / 同じ秒の順は at のミリ秒。ほかは決まっていない。

- prompt・perm・bg は今『場所ごとの今の様子』(上書き・消す) で、出来事の列ではない。列にするか、今の様子のまま別に持つか
- 起動は `source=startup` だけ記録している (Rex の block は /clear も)。それ以外の `/clear`・`/resume`・`claude --resume` は出来事にならず、server が pid ごとの記録を読んで見分けている。hook で拾うか
- Bot の行は今 session_id でまとめている。送る時と知らせは orca_bot.chat を使う。chat と session_id が 1 対 1 かはこの worktree からは確かめられない。鍵を chat にしてよいか
- subagent の返事は親の会話の session_id を持つ。別の会話にするか、親の会話の中の出来事にするか
- ts は秒まで。同じ秒の出来事の順をどう決めるか (今はファイル名のミリ秒)
- Orca・herdr・Rex のどれの中でもない Claude は、返事を記録しない (stop-to-fragment.py `main` の中の `if not rex_block`) のに、依頼文と許可待ちは書く (prompt-state.py・perm-state.py は場所を問わない)。その依頼文のファイルは返事で消えず、30 分の間は返事待ちの仮の行 (送れない行) として出うる。外の Claude を出来事に入れるか
- 汎用の相手の返事は prune を呼ばない (次に hook が走った時に消える)。持ち方を揃えるか
- 返事は今 `.md` と `.json` の 2 つで、書く順が書き手で違う (Claude は .md が先、Codex・Bot・汎用の相手は .json が先)。1 つの出来事にまとめるか

---

## (b) 一覧の行の型

### b-1. 今の /history の行の全部の項目

行の種類: **R** = 返事の行 (Claude・subagent・Bot・Codex・汎用の相手) / **A** = 返事待ちの仮の行 (`asking-<session>.md`) / **C** = Codex の pane の行 / **P** = Bot の許可待ちの行 (`botperm-`) / **M** = 窓口役の Bot の仮の行 (`mainbot-`) / **N** = Bot の知らせの行 (`botitem-`、header `x-rmv-notices` の時だけ)。

| 項目 | 型 | 意味 | どこで付くか | 出る行 | 画面が使うか |
|---|---|---|---|---|---|
| name | string | 行の名前。`/history/<name>` の鍵 | table.ts `buildTable` の返事の行 (記録の名前)・仮の行 / peer-codex.ts `rows` / peer-orca-bot.ts `permRows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows` | 全部 | 使う (showIdx ほか) |
| session | string | 行のまとめ鍵 (b-3) | table.ts `buildTable` の返事の行・仮の行 / peer-codex.ts `rows` / peer-orca-bot.ts `permRows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows`。table.ts `buildTable` の中の `liveAt` で付け替え | 全部 | 使う (scope・inSess ほか) |
| codex | boolean | Codex の会話の行 | here.ts `hereOf` (agent_kind) / peer-codex.ts `rows` (true) | R C | 使う (show・canOf ほか) |
| codexPane | true | Codex の pane の行 | peer-codex.ts `rows` | C | 使う (scope・show ほか) |
| replyTurn | string \| null | pane の最後の返事の印 | peer-codex.ts `rows` (`completedCodexReply`) | C | 使う (showIdx) |
| bot | string \| null | Bot・汎用の相手の名前 | here.ts `hereOf` / peer-orca-bot.ts `permRows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows` | 全部 (C は無し) | 使う (isMainBot・agentTag) |
| prompt | string \| null | その返事を引き出した依頼文 | table.ts `buildTable` の返事の行 (meta.prompt)・仮の行 (null) | R A | 使う (renderPrompt) |
| ts | string \| null | 時刻 | table.ts `buildTable` の返事の行・仮の行 / peer-codex.ts `rows` (null) / peer-orca-bot.ts `permRows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows` | 全部 | 使う |
| cwd | string | 記録の cwd | table.ts `buildTable` の返事の行・仮の行 | R A | 使う (show の再開コマンド・/skills) |
| label | string \| null | herdr の pane の名前 (今の名前 → 記録の名前) | here.ts `hereOf` (place-herdr.ts `paneView`・core.ts `labelOf`) / peer-codex.ts `rows` | R A C | 使う (帯・札) |
| pos | number | herdr の pane の位置の通し番号 (小さいほど左上。R-208) | server.ts `history` の出口 (place-herdr.ts `herdrPos`) | R A C (header `x-rmv-order: pane` の要求の live の herdr の pane の行だけ) | 使う (並び順トグル) |
| repo | string | プロジェクト列の名前 (Bot は Bot の名前、ほかは root の最後) | table.ts `buildTable` の返事の行・仮の行 / peer-codex.ts `rows` / peer-orca-bot.ts `permRows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows` | 全部 | 使う (inRepo ほか) |
| head | string | 本文の先頭 40 字 (知らせは題名、C は pane の名前) | events.ts `readState` / table.ts `buildTable` の仮の行 ("") / peer-codex.ts `rows` / peer-orca-bot.ts `permRows` ("") / peer-orca-bot.ts `mainBotSlots` ("") / peer-orca-bot.ts `noticeRows` | 全部 | 使う (状態行・札) |
| end | "ok" \| "ng" \| "work" \| null | 締めの『終了: OK / NG』の読み | events.ts `readState` (core.ts `endOf`) | R | 使う (stOf) |
| topic | string | 末尾の『話題:』か会話の題名 (200 字) | events.ts `readState` (core.ts `splitTopic`) | R | 使う (fitTopic) |
| askFrom | string \| null | 依頼文の無い返事の、同じ会話の 1 つ前の依頼の行の name | table.ts `buildTable` の中の `askedIn` | R | 使う (renderPrompt) |
| next | string \| null | 最新の返事の後に打った依頼 (返事待ち) | table.ts `buildTable` の中の `fresh` | R | 使う (renderPrompt) |
| sid | string \| null | 会話の ID (session_id / thread) | table.ts `buildTable` の返事の行 / peer-codex.ts `rows` | R C | 使う (show・scope・送り先) |
| askSid | string \| null | 返事待ちの会話の ID (session_id) | server.ts `history` の中の `replies` | A | 使う (convId・showIdx) |
| side | boolean | サイドの枝の記録 | here.ts `hereOf` (server.ts `sideMarks`) | R A | 使う (poll で分ける) |
| terminal | boolean | 送り先を持つ (Bot の返事は常に true) | here.ts `hereOf` (`sendable`) / peer-codex.ts `rows` (false) / peer-orca-bot.ts `permRows` (false) / peer-orca-bot.ts `mainBotSlots` (true) / peer-orca-bot.ts `noticeRows` (false) | 全部 | 使う (送信欄・canOf の代わり) |
| live | boolean | 稼働中 | here.ts `hereOf` / peer-codex.ts `rows` (true) / peer-orca-bot.ts `permRows` (false) / peer-orca-bot.ts `mainBotSlots` (false) / peer-orca-bot.ts `noticeRows` (false)。table.ts `buildTable` の中の `nowRoot`・`curSid`・`spotNow` で false、table.ts `buildTable` の中の `liveAt` で true | 全部 | 使う (札・状態行・プロジェクト列) |
| perm | {id, tool, detail, ts, orca?, worker?, approval?} \| null | 許可待ち。後ろの 3 つは Orca の作業役 (structworker_) の時だけ: orca = true・worker = 作業フォルダの名前・approval = Orca の札の中身 {dispatchId, approvalId, tool, detail, personOnly, more} か、もう答えた {answered: true} か、札がまだ無い・読めない null (here.ts `hereOf` の `permExtra`・place-orca.ts `workerApproval`) | table.ts `buildTable` の中の `permRow` / table.ts `buildTable` の中の `liveAt` / peer-orca-bot.ts `permRows` / 他は null | 全部 | 使う (状態行・許可ボタン) |
| agent | {type, id} \| null | subagent の返事 (記録の agent) か、Agent 側の行 (`{type: sub, id: session}`) | table.ts `buildTable` の返事の行 (meta.agent) / server.ts `history` の中の `replies` (sub から) / peer-codex.ts `rows` / peer-orca-bot.ts `mainBotSlots` / peer-orca-bot.ts `noticeRows` | R A C M N | 使う (inMode・agentTag) |
| title | string \| null | 端末・pane の題名 (先頭の記号で作業中・入力待ち) | here.ts `hereOf` (place-herdr.ts `paneView`) / peer-codex.ts `rows` (pane id) | R A C | 使う (stOf) |
| status | string \| null | herdr の agent_status (working / blocked / idle / done) | here.ts `hereOf` (place-herdr.ts `paneView`) / peer-codex.ts `rows` | R A C | 使う (stOf・Codex の pane) |
| lastOutputAt | number \| null | Orca の端末の最後の出力 (herdr の pane は null) | here.ts `hereOf` (place-herdr.ts `paneView`) | R A | 使う (stOf・状態行) |
| bg | {type, description}[] \| null | 裏で走っている物 | table.ts `buildTable` の中の `bgRow` | R A | 使う (stOf・状態行) |
| asking | {prompt, ts, waiting?} \| null | 返事待ちの依頼 (waiting = 起動直後の待機中) | server.ts `history` の中の `replies` (table.ts `askOpen`) / peer-codex.ts `rows` (null) / peer-orca-bot.ts `mainBotSlots` (null) / peer-orca-bot.ts `noticeRows` (null) | R A C M N | 使う (状態行・askText) |
| owed | true (無い時は項目ごと無し) | 窓口役の Bot が返事を求めている印 (その Bot の一番新しい返事の締めが『終了: NG (返事待ち…)』で、rmv からまだ返していない) | server.ts `history` の中の `owed` | R (窓口役の Bot の一番新しい返事だけ) | 使う (送り先の一覧の 💡) |
| mainbotSlot | true | 窓口役の Bot の仮の行 | peer-orca-bot.ts `mainBotSlots` | M | 使う (scope・renderProjects) |
| notice | {kind, number, seen, session, lead, asks} | Bot の判断待ち・完了の知らせ (session = 頼んだ会話が今いる行。lead・asks = 知らせカードの中身の頭と、問いごとの文と推奨) | peer-orca-bot.ts `noticeRows` | N | 使う (shownNotes ほか) |
| can | {send, keys, images, media, model, commands, alive} | 行でできること | server.ts `history` の中の `withPeer` (parts.ts `peerOfRow` が選ぶ部品: peer-generic.ts `generic` / peer-codex.ts `codexPeer` / peer-orca-bot.ts `botPeer` / peer-claude.ts `claude`) | 全部 | 使う (canOf) |
| peer | string | 相手の表示名 | 同上 | 全部 | **使わない** |
| delivery | string \| null | 送り方 (terminal / queue / letter / command / null) | 同上 | 全部 | **使わない** |

出口で落とす項目 (行には出ないが一覧の処理が使う): `gen` (汎用の相手の印、here.ts `hereOf` → server.ts `history` の中の `withPeer` で落とす)・`root` (repo と生死のまとめの基準、here.ts `hereOf` → server.ts `history` の中の `replies`)・`sub` (Agent 側の名前、here.ts `hereOf` の `group` → server.ts `history` の中の `replies` で agent に)・`botChat` (知らせの返事を探す、here.ts `hereOf` → server.ts `history` の中の `replies`)・`botId` (窓口役の仮の行を消す、here.ts `hereOf` → server.ts `history` の中の `replies`)。`/sessions`・`/ext/deliver`・`/switch`・サイドは出口の前の items を使う。

行の外の header: `x-rmv-live` (ok / unknown)・`x-rmv-page` (画面の版 = index.html と ui/ 直下の部品の更新時刻の最大)・`x-rmv-back-log` (`RMV_BACK_LOG=1` の時だけ。戻るの記録を送ってよい印と版)。画面が行に足す項目: `livePane` (index.html の `scope`。Codex の pane の行から会話の返事の行へ付け、`/send` に渡す)。

### b-2. 一覧の行の型 (下書き)

```ts
// 下書き。今の項目をそのまま写し、種類ごとに分けた形。決めていない。
// kind は今は無い項目 (下書きで足した)。今の画面は name の頭 (asking- / botperm- / botitem- / mainbot- / codex-pane-) と印 (codexPane・mainbotSlot・notice) で分けている。

type Can = { send: boolean; keys: boolean; images: boolean; media: boolean; model: boolean; commands: boolean; alive: boolean };
type Approval = { dispatchId: string; approvalId: string; tool: string; detail: string; personOnly: boolean; more: number } | { answered: true };
type RowPerm = { id: string; tool: string; detail: string; ts: string;
  orca?: true; worker?: string; approval?: Approval | null };   // この 3 つは Orca の作業役の許可待ちの時だけ

type RowBase = {
  name: string;                 // 本文を引く名前
  session: string;              // 今のまとめ鍵 (b-3)。作り替えでは会話の鍵に替える候補
  repo: string;
  head: string;
  ts: string | null;
  live: boolean;
  terminal: boolean;            // 送り先を持つ (can.send と重なる。古い画面のために残す)
  perm: RowPerm | null;
  bot?: string | null;
  can: Can;
  peer: string;                 // 画面は使っていない
  delivery: "terminal" | "queue" | "letter" | "command" | null; // 画面は使っていない
};

/** 会話の行 (今の R と A。A は返事がまだ無い会話) */
type ConversationRow = RowBase & {
  kind: "reply" | "asking";
  sid?: string | null;          // A には無い
  askSid?: string | null;       // /history では A の会話の ID をここに出す
  cwd: string;
  label: string | null;         // 今いる場所の名前
  prompt: string | null;
  end?: "ok" | "ng" | "work" | null;
  topic?: string;
  askFrom?: string | null;
  next?: string | null;
  codex?: boolean;
  side: boolean;
  agent: { type: string; id: string | null } | null;
  title: string | null;
  status: string | null;
  lastOutputAt: number | null;
  bg: { type: string; description: string }[] | null;
  asking: { prompt: string; ts: string; waiting?: true } | null;
  owed?: true;                  // 窓口役の Bot の一番新しい返事だけ。無い時は項目ごと無し
};

type CodexPaneRow = RowBase & { kind: "codex-pane"; codexPane: true; codex: true; sid: string | null; replyTurn: string | null; label: string; title: string; status: string; agent: null; asking: null };
type BotPermRow = RowBase & { kind: "bot-perm"; bot: string; perm: RowPerm };
type MainBotSlotRow = RowBase & { kind: "mainbot-slot"; mainbotSlot: true; bot: string; agent: null; asking: null };
type NoticeRow = RowBase & { kind: "notice"; bot: string; agent: null; asking: null;
  notice: { kind: "ask" | "done" | "canceled"; number: number; seen: boolean; session: string | null; lead: string; asks: { q: string; picks: string[] }[] } };

type HistoryRow = ConversationRow | CodexPaneRow | BotPermRow | MainBotSlotRow | NoticeRow;
```

### b-3. 今の鍵の決まり (行の session)

| 行 | session の形 | 決める所 | sessionKey を通るか |
|---|---|---|---|
| herdr の pane の返事 (Orca あり) | `<端末 handle>__<pane>` (`:` は `-`)。名前付き herdr session は `__<名前>` を足す | core.ts `sessionKey` (= stop-to-fragment.py `session_key`) | 通る |
| herdr の pane の返事 (Orca 無し) | `herdr__<pane>[__<名前>]` | 同上 | 通る |
| Orca の端末の返事 (pane 無し) | 端末 handle | 同上 | 通る |
| Rex の block の返事 (Orca の端末も herdr の pane も無い) | `rex_<block の UUID>` | 同上 (core.ts `rexOf`) | 通る |
| 端末も pane も Rex の block も無い返事 (Bot・Codex) | session_id | 同上 | 通る |
| 返事待ちの仮の行 | prompt/ のファイル名 (hook の `session_key`)。記録から `sessionKey` で作り直して合わなければ出さない | here.ts `hereOf` の `rowable` | 照らし合わせだけ |
| 汎用の相手 | `peer.<名前>.<chat>` | events.ts `recOfFile` | 通らない |
| Codex の pane | `codex-pane-<w>-<p>-<端末 id>` | peer-codex.ts `rows` | 通らない |
| Bot の許可待ち | perm/ のファイル名 (hook の `session_key` = Bot は session_id)。頭に `botperm-` が付くのは name だけ (`botperm-<perm/ のファイル名>.md`) | peer-orca-bot.ts `permRows` | TS の sessionKey は通らない |
| 窓口役の Bot の仮の行 | `mainbot-<Bot の id>`。name は後ろに会話の鍵が付く (`mainbot-<Bot の id>.<会話の ID・home・unknown>.md`) | peer-orca-bot.ts `mainBotSlots` | 通らない |
| Bot の知らせ | `botitem-<item の uid>`。name は後ろに知らせの鍵が付く (peer-orca-bot.ts `noticeName`) | peer-orca-bot.ts `noticeRows` | 通らない |

Orca の作業役 (handle が `structworker_`) は Orca の端末の行と同じ形で、sessionKey を通る。

生死などの補正 (1 行目は行を作る所、ほかは一覧を作った後。鍵は session と session_id を行き来する):

| 補正 | 何を見るか | 何を直すか | 場所 |
|---|---|---|---|
| 生死を持たない相手・消えた場所 | Bot・汎用の相手・Codex の記録か、名前付き herdr session の socket が消えているか | live=false (窓口役の Bot の仮の行は普通の生死で見る。socket の消えた仮の行は作らない) | here.ts `hereOf` の中の `gone`・`hidden` |
| 1 端末で順に別の repo を開いた | session ごとに最新の本体の返事の root | 違う root の行を live=false | table.ts `buildTable` の中の `nowRoot` |
| 同じ pane で次の会話を開いた | session ごとの今の session_id (prompt/ の session_id が最新の返事より新しければそれ、無ければ最新の返事の sid) | 違う sid の行を live=false | table.ts `buildTable` の中の `curSid` |
| 返事待ちの依頼を付ける | 同上が最新の返事の sid と同じ時だけ | next・asking | table.ts `buildTable` の中の `fresh`・`asking`, server.ts `history` の中の `replies` |
| 依頼文の無い返事 | **session_id** (session でない) | askFrom | table.ts `buildTable` の中の `askedIn` |
| 同じ pane が別の端末 handle で記録された | session の `__` から後ろ (pane の部分) | 最新の session 以外を live=false | table.ts `buildTable` の中の `spotNow` |
| 別の pane で再開した (`claude --resume`) | 稼働中でない返事の **session_id** が今どこかの pane で稼働中か (herdr の pane 同士だけ) | session をそこへ付け替え、live=true、perm も付け替え | table.ts `buildTable` の中の `liveAt` |
| Orca の作業役の端末 | Orca の worker-list の記録 | sub = "worker" (出口で agent に) | here.ts `hereOf` の `group` |
| 知らせの頼んだ会話 | session_id → 今いる live の行の session | notice.session | server.ts `history` の中の `sidAt` |

鍵の式の食い違い: hook の `session_key` は端末 handle の記号を捨てる (stop-to-fragment.py `session_key` の中の `key`)。core.ts の `sessionKey` は handle をそのまま使う (core.ts `sessionKey` の中の `handle`)。handle が `[A-Za-z0-9_-]` だけの間は結果が同じ。

Orca・herdr・Rex のどれの中でもない Claude の返事は今は記録されない (a-1) ので、session_id を鍵にした Claude の返事の行は、古い記録と返事待ちの仮の行にだけ現れる。

### b-4. 迷った所 (user に聞く候補)

- 今の session は『場所』(端末・pane) の鍵で、session_id で直す補正が 3 か所ある (次の会話・別 pane の再開・1 つ前の依頼)。会話の鍵にした時、補正のうちどれが要らなくなり、どれが『今いる場所』の決まりとして残るか
- 返事待ちの仮の行 (A) には `sid` が無く、`/history` では会話の ID を `askSid` として出す。返事の行と同じく `sid` として出すか
- `terminal` と `can.send`、`codex` / `bot` と `peer` / `delivery` は意味が重なる。画面は `peer`・`delivery` を使っていない。残すか (docs/dev-notes.md は古い画面と他の道具のために `codex` `codexPane` `bot` `terminal` を消さないと書いている)
- `agent` が 2 つの意味 (subagent の返事 / Agent 側の pane・作業役) を持つ。分けるか
- 窓口役でない Bot の行は `bot` と `agent` の両方を持ち、画面はその組で『Bot』タブに分ける。種類を 1 つの項目にするか
- 知らせ (N)・Bot の許可待ち (P) は会話の行と同じ配列で返り、画面が name の頭で分ける。別の口にするか

---

## (c) つなぎ役の口の型

### c-1. server.ts が peer-*.ts から読み込む名前 (54)

今の数と行き先は付録の表 (この表は基点の写しとして残す)。

仕分けの決まり:
- 見つける = 今ある会話・相手の場所を並べる (一覧の行のもとを作る)
- 状態 = 1 つの会話・場所の今の様子 (生きているか・作業中・許可待ち・入力待ち)
- 届ける = 送る・送り先を決める / 追う・送る直前の確かめ・送った後の後始末
- できること = 行の can・peer・delivery を作る
- どれにも入らない = 上のどれでもない (括弧に小分け)

『server.ts で使う所』は注釈の中の名前を除いた行。

この表と、表の下の 2 つの数は、基点 444395d の時点の写し。『server.ts で使う所』の数字もその commit の行。今の server.ts が読み込む名前は 59 で、表との差は次の 15。仕分け直しと数え直しはフェーズ 3 で行う。
- 表に無い 10: `rexAlive`・`rexAsks`・`rexCheck`・`rexNow`・`rexSend` (peer-rex.ts)、`approveWorker`・`workerApproval`・`workerApprovals` (peer-orca-term.ts)、`botRowSend`・`isBotUuid` (peer-orca-bot.ts)
- もう読み込んでいない 5: `herdrFirstTabs`・`ConfirmedCodexPane`・`confirmedCodexPanes`・`currentCodexPane`・`botSend`

| # | 名前 | 元ファイル | 種類 | 仕分け | 何をする | server.ts で使う所 |
|---|---|---|---|---|---|---|
| 1 | checkHerdrPane | peer-herdr.ts | 関数 | 届ける | pane が在り Claude が居るかを確かめ、送れなければ理由の Response | 555, 559, 745 |
| 2 | herdrAgents | peer-herdr.ts | 関数 | 状態 | herdr の agent list と pane list を pane → {title, status, tab, label} にする (socket ごとに覚える) | 30, 40, 45, 722 |
| 3 | herdrFirstTabs | peer-herdr.ts | 関数 | どれにも入らない (振り分け) | workspace ごとの最初の tab (メインかの判定) | 42 |
| 4 | herdrPaneOf | peer-herdr.ts | 関数 | どれにも入らない (記録の読み方) | 記録の herdr_pane を読む | 30, 77, 130, 551, 559, 560, 567, 626, 924, 978, 988 |
| 5 | herdrSockOf | peer-herdr.ts | 関数 | どれにも入らない (記録の読み方) | 記録の herdr_socket を読む (絶対パスだけ) | 30, 78, 86, 134, 136, 147, 552, 559, 560, 745, 747, 917, 993 |
| 6 | movedPane | peer-herdr.ts | 関数 | 届ける | 同じ session_id の会話が移った先の pane を記録から探す | 557 |
| 7 | newInHerdr | peer-herdr.ts | 関数 | どれにも入らない (起こす) | 新しい Claude を herdr の pane で起動する | 331 |
| 8 | paneView | peer-herdr.ts | 関数 | 状態 | pane 付きの行の見え方 (alive・title・status・tab・label) | 81, 136 |
| 9 | sidePane | peer-herdr.ts | 関数 | どれにも入らない (サイド) | 枝の pane の今 (claude / shell / gone / unknown) | 941 |
| 10 | sideStart | peer-herdr.ts | 関数 | どれにも入らない (サイド) | 枝を裏の tab に起こす | 1030 |
| 11 | sideStop | peer-herdr.ts | 関数 | どれにも入らない (サイド) | 枝を止めて tab を閉じる | 959, 966, 1073 |
| 12 | subType | peer-herdr.ts | 関数 | どれにも入らない (振り分け) | Agent 側に出す名前 (pane 名・最初の tab 以外)、メインなら null | 86, 147 |
| 13 | ccSessionsDir | peer-orca-term.ts | 関数 | 届ける | Claude の pid ごとの記録の置き場 (送る直前の確かめに使う) | 699, 707 |
| 14 | claudeProcs | peer-orca-term.ts | 関数 | 届ける | 対話 Claude の pid と環境変数 (送る直前の確かめに使う) | 691 |
| 15 | claudeTerminals | peer-orca-term.ts | 関数 | 状態 | 対話 Claude の居る Orca 端末 handle の集合 (herdr の pane の Claude は除く) | 40, 628 |
| 16 | envOf | peer-orca-term.ts | 関数 | どれにも入らない (道具) | ps の環境変数の文字列から 1 つ読む | 694, 695 |
| 17 | focusTerminal | peer-orca-term.ts | 関数 | 届ける | 送った後に Orca のタブを前に出す | 588 |
| 18 | liveTerminals | peer-orca-term.ts | 関数 | 見つける | Orca の書ける端末の一覧 | 40, 628 |
| 19 | loadWorkers | peer-orca-term.ts | 関数 | どれにも入らない (振り分け) | Orca の作業役の端末を取り直す | 192 |
| 20 | resolveTerminal | peer-orca-term.ts | 関数 | 届ける | 記録の端末が死んでいれば同じフォルダの Claude の端末に替える | 563 |
| 21 | waitingSids | peer-orca-term.ts | 関数 | 状態 | pid ごとの記録が waiting (許可・質問の答え待ち) の会話 ID | 249 |
| 22 | workerAsked | peer-orca-term.ts | 定数 | どれにも入らない (振り分け) | 一度 Orca に聞いた端末 (中身が変わる Set) | 190, 193 |
| 23 | workers | peer-orca-term.ts | 定数 | どれにも入らない (振り分け) | 作業役の端末 handle (中身が変わる Set) | 190, 195 |
| 24 | worktreePaths | peer-orca-term.ts | 関数 | どれにも入らない (起こす) | 新しい会話を起こしてよいフォルダの一覧 | 328 |
| 25 | worktrees | peer-orca-term.ts | 関数 | どれにも入らない (起こす) | GET /worktrees の応答 (herdr の workspace 順) | 1144 |
| 26 | ConfirmedCodexPane | peer-codex.ts | 型 | 見つける | 会話 ID を 1 つに確かめられた Codex の pane | 641 |
| 27 | cachedCodexPaneThread | peer-codex.ts | 関数 | 見つける | pane の Codex の会話 ID (LIVE_TTL 覚える) | 219 |
| 28 | codexPaneBackends | peer-codex.ts | 定数 | どれにも入らない (設定) | 行の名前 → 専用 App Server (中身は起動時に決まる Map) | 218, 505, 527 |
| 29 | codexPaneFromName | peer-codex.ts | 関数 | どれにも入らない (行の名前の読み方) | `codex-pane-…` の名前から pane と端末 id | 501, 529, 642, 1155 |
| 30 | codexPaneHistory | peer-codex.ts | 関数 | どれにも入らない (本文) | Codex の pane の行の本文 (最後の返事か状態の 1 行) | 1156 |
| 31 | codexQueue | peer-codex.ts | 関数 | 届ける | `codex queue` で会話のキューに積む | 509, 534, 652 |
| 32 | codexThreadChanged | peer-codex.ts | 関数 | 届ける | 会話が変わった時の断り (409) | 506, 530 |
| 33 | completedCodexReply | peer-codex.ts | 関数 | どれにも入らない (返事の入口) | 設定した rollout から最後の返事を読む | 220 |
| 34 | codexPeer | peer-codex.ts | 関数 | できること | Codex の行の can・peer・delivery | 233 |
| 35 | confirmedCodexPanes | peer-codex.ts | 関数 | 見つける | 外部ツールに見せる Codex の会話 (pane) | 261, 608 |
| 36 | currentCodexPane | peer-codex.ts | 関数 | 状態 | pane の今 (同じ端末 id か・status) | 646 |
| 37 | liveCodexPanes | peer-codex.ts | 関数 | 見つける | herdr の pane のうち Codex の物 | 203 |
| 38 | liveCodexThread | peer-codex.ts | 関数 | 届ける | 送る直前に pane の会話 ID を確かめ直す | 506, 530, 644 |
| 39 | sendCodexPane | peer-codex.ts | 関数 | 届ける | 会話 ID の分からない Codex の pane に 1 行打つ | 511 |
| 40 | peerReply | peer-generic.ts | 関数 | どれにも入らない (返事の入口) | 汎用の相手の返事を受けて記録に書く | 1129 |
| 41 | peerSend | peer-generic.ts | 関数 | 届ける | 汎用の相手の送るコマンドに本文を渡す | 542 |
| 42 | MAIN_BOTS | peer-orca-bot.ts | 定数 | どれにも入らない (振り分け) | 窓口役 (メインに出す) Bot の名前・id | 85, 146 |
| 43 | blockedBotChats | peer-orca-bot.ts | 関数 | 状態 | Orca で blocked の Bot の会話 | 204 |
| 44 | botPeer | peer-orca-bot.ts | 関数 | できること | Bot の行の can・peer・delivery | 233 |
| 45 | botSend | peer-orca-bot.ts | 関数 | 届ける | Bot の会話へ手紙で送る | 549 |
| 46 | isMainBotSlot | peer-orca-bot.ts | 関数 | どれにも入らない (行の名前の読み方) | 窓口役の仮の行の名前か | 513, 1159 |
| 47 | mainBotSlotBody | peer-orca-bot.ts | 関数 | どれにも入らない (本文) | 窓口役の仮の行の本文 | 1159 |
| 48 | mainBotSlotSend | peer-orca-bot.ts | 関数 | 届ける | 窓口役の仮の行から一番新しい会話を引き直して送る | 517 |
| 49 | mainBotSlots | peer-orca-bot.ts | 関数 | 見つける | 返事の記録が無い窓口役の Bot の仮の行 | 234 |
| 50 | noticeBody | peer-orca-bot.ts | 関数 | どれにも入らない (知らせ) | 知らせの本文 | 1158 |
| 51 | noticeName | peer-orca-bot.ts | 関数 | どれにも入らない (知らせ) | 知らせの行の名前 | 1157 |
| 52 | noticeRows | peer-orca-bot.ts | 関数 | どれにも入らない (知らせ) | 知らせの行を作る (古ければ裏で取り直す) | 234 |
| 53 | noticeSeenPost | peer-orca-bot.ts | 関数 | どれにも入らない (知らせ) | POST /notice/seen (開いた印) | 1133 |
| 54 | notices | peer-orca-bot.ts | 定数 | どれにも入らない (知らせ) | 今持っている知らせ (`export let` の配列) | 1157 |

数: 関数 48 / 定数 5 (MAIN_BOTS・workers・workerAsked・codexPaneBackends・notices。不変の設定値は MAIN_BOTS だけで、残り 4 つは中身が変わる入れ物) / 型 1 (ConfirmedCodexPane)。

仕分けの数: 見つける 6 / 状態 6 / 届ける 13 / できること 2 / どれにも入らない 27 (振り分け 6・記録と行の名前の読み方 4・起こす 3・サイド 3・知らせ 5・本文 2・返事の入口 2・設定 1・道具 1)。

### c-2. 表の外: peer-*.ts の外にある相手ごとの処理

| 場所 | 名前 | 相手 | 何をする |
|---|---|---|---|
| (フェーズ 3 PR 2 で place-herdr.ts に移った) | `herdrRun` | herdr | herdr CLI を socket を指して起こす。サイドの herdr の生死は place-herdr.ts `herdr.side` の `down` (フェーズ 3 PR 3) |
| (フェーズ 3 PR 2 で place-herdr.ts に移った) | `herdrSend` | herdr | pane に本文・キーを送る。place-herdr.ts `herdr` の `approve` (許可の 1 打) |
| terminal.ts | `typeInto` / `submit` / `attachImages` / `inputDraft` / `failure` | herdr と Rex と Orca の端末 | 場所 (herdr の pane・Rex の block・Orca の端末) へ打つ (中で分ける)。server.ts `send` (送る)・server.ts `extCheck` (書きかけ)・server.ts `sideDeliver` (サイドへ送る) |
| (フェーズ 3 PR 2 で place-orca.ts に移った) | `ORCA` | Orca | Orca CLI の名前。place-orca.ts `orca` の `approve` (許可の 1 打を Orca の端末へ) |
| terminal.ts | `CLIP_CLASS` | Claude の端末 | クリップボードに載せられる画像の型。server.ts `asText` |
| core.ts | `sessionKey` / `paneKey` / `herdrSessionName` | herdr と Orca | 行のまとめ鍵 (herdr の pane・名前付き session を鍵に入れる) |
| core.ts | `labelOf` | herdr | 記録の herdr_label |
| core.ts | `type Perm` / `type SendTarget` | herdr と Orca | herdr_pane・herdr_socket・terminal・orca_bot を持つ |
| (フェーズ 3 PR 1 で peer-claude.ts `claude`・peer-generic.ts `generic` に移った) | `claudePeer` / `genericPeer` | Claude・汎用の相手 | できること |
| here.ts | `heldOf` | herdr | herdr の pane が blocked の間は期限を過ぎた許可待ちも残す |
| here.ts | `askPeers` の中の `gone` | herdr | 名前付き herdr session の socket が無ければ live にしない・行を出さない |
| table.ts | `buildTable` の中の `spotNow`・`liveAt` | herdr | session の `__` (pane 付き) を見て生死を直す・寄せる |
| server.ts | `send` | 全部の相手 | 自分で送る相手は相手の部品の `deliver` に渡す。ほかは打つ先を parts.ts `placeOf` の `guard` が決め、terminal.ts が打つ |
| server.ts | `extCheck` | herdr と Orca | Claude のプロセスの環境変数 (HERDR_PANE_ID・HERDR_SOCKET_PATH・ORCA_TERMINAL_HANDLE) で端末を見分け、herdr の blocked を見る |
| server.ts | `approve` | herdr と Orca と Rex | 許可の 1 打を parts.ts `placeOf` の `approve` に渡す |
| server.ts | `extDeliver` | herdr と Orca と Rex | 応答の via を session の頭の `rex_` と `__` で決める |
| (フェーズ 3 PR 3 で parts.ts のサイドの口 `SidePort` に移った) | サイド (`sideGet` ほか、`SIDE` から下) | herdr と Rex | 枝は herdr の tab か Rex の block (`b.rex`)。起こす・見る・打つ・閉じるは place-herdr.ts `herdr.side`・place-rex.ts `rex.side` が持ち、server.ts は parts.ts `sideOf`・`sideHome` で口を引く |
| hooks/stop-to-fragment.py | `terminal_ids` / `pane_info` / `session_key` | herdr と Orca | 環境変数から端末と pane を読み、herdr CLI で pane の名前と tab を引く |
| hooks/perm-state.py | `notify` | herdr | herdr CLI で pane の名前を引いて、外へ知らせるか決める |

place-*.ts・peer-*.ts どうしの読み込み (値だけ): peer-claude.ts → place-herdr.ts (`herdrAgents`)、place-herdr.ts → peer-claude.ts (`ccSessionsDir`・`claudeElsewhere`・`parentSeen`・`pidAlive`。サイドの口の中でだけ読む)、place-rex.ts → place-herdr.ts (`herdrSockOf`) と peer-claude.ts (同じ 4 つ)、place-orca.ts → peer-claude.ts (`claudeTerminals`)、peer-codex.ts → place-herdr.ts (`herdrRun`・`readHerdrPanes`)、peer-orca-bot.ts → place-orca.ts (`ORCA`)、peer-generic.ts → peer-orca-bot.ts (`NOTICE_BOT`)。Codex の pane は herdr に頼っている。

herdr 0.9.5 の変化の知らせ (`events.subscribe`) を受けられるかは未確認 (試していない)。今の rmv は herdr を毎回 CLI で聞き、LIVE_TTL (既定 5 秒) 覚える。

### c-3. 口の型 (下書き)

```ts
// 下書き。名前・分け方は決めていない。今の 54 個のうち『どれにも入らない』27 個は口の外に置いた。

/** つなぎ役 1 つ = 相手 1 種 (herdr の pane / Orca の端末 / Codex / Orca の Bot / 汎用の相手) */
interface Peer {
  /** 相手の名前 (今の peer の値: "Claude Code" / "Codex" / "Orca Bot" / 汎用の相手の名前) */
  readonly name: string;

  /** 見つける: 今ある会話と、その今いる場所。取れない時は null (今は fail open で全部 live) */
  discover(): Promise<FoundConversation[] | null>;

  /** 状態: 1 つの会話の今の様子 */
  state(c: ConversationId): Promise<PeerState>;

  /** 届ける: 本文 (と画像・キー) を送る。送る直前の確かめ (今の会話か・許可待ちか・書きかけ) もここ */
  deliver(c: ConversationId, msg: Outgoing, opt: { exact: boolean; signal: AbortSignal }): Promise<Delivered>;

  /** できること: 今の can・delivery */
  can(c: ConversationId): Can & { delivery: "terminal" | "queue" | "letter" | "command" | null };
}

type FoundConversation = { conversation: ConversationId; place: Place; label: string | null };

type PeerState = {
  alive: boolean | null;                       // null = 答えられない (今の can.alive が偽の相手)
  activity: "working" | "waiting" | "idle" | "done" | null; // 今の status・題名の記号・lastOutputAt から
  blocked: "permission" | "input" | null;      // 許可・質問の答え待ち
  lastOutputAt: number | null;
  currentConversation: ConversationId | null;  // その場所で今開いている会話 (pid ごとの記録・App Server から)
};

type Outgoing = { text: string; images: string[]; reset: boolean };
type Delivered = { ok: true; via: string } | { ok: false; status: number; reason: string };
```

### c-4. 迷った所 (user に聞く候補)

- 今の peer-*.ts は『場所』(herdr の pane・Orca の端末) と『相手』(Codex・Orca の Bot・汎用の相手) が混ざっている。Claude は herdr と Orca の両方に居て、Codex の pane は herdr に居る。つなぎ役の 1 つを場所で切るか、相手で切るか
- 『どれにも入らない』が 27 個で半分。振り分け (メイン / Agent / Bot)・サイド・新しい会話を起こす・知らせ・本文は、口を足すか (例: start()・body())、口の外に置くか
- 返事の入口 (`peerReply`・`completedCodexReply`) は出来事を作る側。つなぎ役に置くか、(a) の出来事の書き手に置くか
- 送る直前の確かめ (`extCheck`) は今 server.ts にあり、Claude 用。各つなぎ役の deliver に入れるか
- `movedPane` は記録 (history・prompt) を読んで送り先を追う。会話を鍵にすれば会話の表が『今いる場所』を答えられる。つなぎ役から外すか
- herdr を必須にしない時、Codex の pane とフォルダの一覧 (Orca が無い時) をどうするか

## 付録: 部品のファイルから名前で読む 73 個の行き先

見た commit: 4522f88 (origin/main、#165 の後)。数え方: server.ts・here.ts・terminal.ts の `import { … } from "./peer-*.ts"` を名前で数え、重複を 1 つにした (server.ts だけなら 62)。『使う所』は注釈を除いた行。

| # | 名前 | 今のファイル | 行き先 | どの部品 | 使う所 | 移る PR | 移った後のファイル |
|---|---|---|---|---|---|---|---|
| 1 | `WorkerApproval` | peer-orca-term.ts | 場所 | Orca の端末 | here:20 | 2 | place-orca.ts |
| 2 | `approveWorker` | peer-orca-term.ts | 場所 | Orca の端末 | server:799 | 2 | place-orca.ts |
| 3 | `focusTerminal` | peer-orca-term.ts | 場所 | Orca の端末 | server:627 | 2 | place-orca.ts |
| 4 | `liveTerminals` | peer-orca-term.ts | 場所 | Orca の端末 | server:666 here:74 | 2 | place-orca.ts |
| 5 | `resolveTerminal` | peer-orca-term.ts | 場所 | Orca の端末 | server:599 | 2 | place-orca.ts |
| 6 | `workerApproval` | peer-orca-term.ts | 場所 | Orca の端末 | here:92 | 2 | place-orca.ts |
| 7 | `workerApprovals` | peer-orca-term.ts | 場所 | Orca の端末 | here:82 | 2 | place-orca.ts |
| 8 | `rexAlive` | peer-rex.ts | 場所 | Rex | here:91 | 2 (改名) | place-rex.ts |
| 9 | `rexAsks` | peer-rex.ts | 場所 | Rex | server:768 | 2 (改名) | place-rex.ts |
| 10 | `rexCheck` | peer-rex.ts | 場所 | Rex | server:596 | 2 (改名) | place-rex.ts |
| 11 | `rexDraft` | peer-rex.ts | 場所 | Rex | terminal:123 | 2 (改名) | place-rex.ts |
| 12 | `rexNow` | peer-rex.ts | 場所 | Rex | server:154 server:1055 here:64 | 2 (改名) | place-rex.ts |
| 13 | `rexScreen` | peer-rex.ts | 場所 | Rex | terminal:54 terminal:123 | 2 (改名) | place-rex.ts |
| 14 | `rexSend` | peer-rex.ts | 場所 | Rex | server:771 terminal:44 | 2 (改名) | place-rex.ts |
| 15 | `checkHerdrPane` | peer-herdr.ts | 場所 | herdr | server:588 server:592 server:776 | 2 (改名) | place-herdr.ts |
| 16 | `herdrAgents` | peer-herdr.ts | 場所 | herdr | server:748 here:16 here:69 here:74 here:89 | 2 (改名) | place-herdr.ts |
| 17 | `herdrPaneOf` | peer-herdr.ts | 場所 | herdr | server:583 server:592 server:593 server:603 server:664 server:990 server:1303 server:1313 here:31 here:69 | 2 (改名) | place-herdr.ts |
| 18 | `herdrSockOf` | peer-herdr.ts | 場所 | herdr | server:584 server:592 server:593 server:776 server:778 server:982 server:1318 here:31 here:69 here:85 | 2 (改名) | place-herdr.ts |
| 19 | `movedPane` | peer-herdr.ts | 場所 | herdr | server:590 | 2 (改名) | place-herdr.ts |
| 20 | `paneView` | peer-herdr.ts | 場所 | herdr | here:33 | 2 (改名) | place-herdr.ts |
| 21 | `ccSessionsDir` | peer-orca-term.ts | 相手 | Claude | server:725 server:733 server:1026 server:1530 server:1545 server:1593 | 1 | peer-claude.ts |
| 22 | `claudeProcs` | peer-orca-term.ts | 相手 | Claude | server:717 | 1 | peer-claude.ts |
| 23 | `claudeTerminals` | peer-orca-term.ts | 相手 | Claude | server:666 here:68 here:74 | 1 | peer-claude.ts |
| 24 | `envOf` | peer-orca-term.ts | 相手 | Claude | server:720 server:721 | 1 | peer-claude.ts |
| 25 | `waitingSids` | peer-orca-term.ts | 相手 | Claude | server:148 | 1 | peer-claude.ts |
| 26 | `cachedCodexPaneThread` | peer-codex.ts | 相手 | Codex | server:118 | 1 | peer-codex.ts (そのまま) |
| 27 | `codexPeer` | peer-codex.ts | 相手 | Codex | server:132 | 1 | peer-codex.ts (そのまま) |
| 28 | `codexQueue` | peer-codex.ts | 相手 | Codex | server:534 server:561 | 1 | peer-codex.ts (そのまま) |
| 29 | `codexThreadChanged` | peer-codex.ts | 相手 | Codex | server:531 server:557 | 1 | peer-codex.ts (そのまま) |
| 30 | `liveCodexPanes` | peer-codex.ts | 相手 | Codex | server:95 | 1 | peer-codex.ts (そのまま) |
| 31 | `liveCodexThread` | peer-codex.ts | 相手 | Codex | server:531 server:557 | 1 | peer-codex.ts (そのまま) |
| 32 | `sendCodexPane` | peer-codex.ts | 相手 | Codex | server:536 | 1 | peer-codex.ts (そのまま) |
| 33 | `blockedBotChats` | peer-orca-bot.ts | 相手 | Orca の Bot | server:96 | 1 | peer-orca-bot.ts (そのまま) |
| 34 | `botPeer` | peer-orca-bot.ts | 相手 | Orca の Bot | server:132 | 1 | peer-orca-bot.ts (そのまま) |
| 35 | `botRowSend` | peer-orca-bot.ts | 相手 | Orca の Bot | server:579 | 1 | peer-orca-bot.ts (そのまま) |
| 36 | `mainBotSlotSend` | peer-orca-bot.ts | 相手 | Orca の Bot | server:542 | 1 | peer-orca-bot.ts (そのまま) |
| 37 | `mainBotSlots` | peer-orca-bot.ts | 相手 | Orca の Bot | server:133 | 1 | peer-orca-bot.ts (そのまま) |
| 38 | `peerSend` | peer-generic.ts | 相手 | 汎用 | server:569 | 1 | peer-generic.ts (そのまま) |
| 39 | `newInHerdr` | peer-herdr.ts | 起こす | herdr (+ フォルダの一覧は本体) | server:331 | 2 (改名) | place-herdr.ts |
| 40 | `worktreePaths` | peer-orca-term.ts | 起こす | herdr (+ フォルダの一覧は本体) | server:328 | 2 | folders.ts (本体、新) |
| 41 | `worktrees` | peer-orca-term.ts | 起こす | herdr (+ フォルダの一覧は本体) | server:1725 | 2 | folders.ts (本体、新) |
| 42 | `claudeElsewhere` | peer-orca-term.ts | サイド | Claude の確かめ | server:1548 | 1 | peer-claude.ts |
| 43 | `parentSeen` | peer-orca-term.ts | サイド | Claude の確かめ | server:1548 server:1599 | 1 | peer-claude.ts |
| 44 | `pidAlive` | peer-orca-term.ts | サイド | Claude の確かめ | server:1572 server:1579 server:1598 | 1 | peer-claude.ts |
| 45 | `rexSideCwd` | peer-rex.ts | サイド | Rex | server:1371 | 2 (改名)・3 (口) | place-rex.ts |
| 46 | `rexSideFind` | peer-rex.ts | サイド | Rex | server:1033 server:1055 | 2 (改名)・3 (口) | place-rex.ts |
| 47 | `rexSideNow` | peer-rex.ts | サイド | Rex | server:1038 server:1112 server:1529 server:1572 server:1580 | 2 (改名)・3 (口) | place-rex.ts |
| 48 | `rexSideStart` | peer-rex.ts | サイド | Rex | server:1393 | 2 (改名)・3 (口) | place-rex.ts |
| 49 | `rexSideStop` | peer-rex.ts | サイド | Rex | server:1067 | 2 (改名)・3 (口) | place-rex.ts |
| 50 | `paneIsIdleShell` | peer-herdr.ts | サイド | herdr | server:1582 | 2 (改名)・3 (口) | place-herdr.ts |
| 51 | `sidePane` | peer-herdr.ts | サイド | herdr | server:1022 server:1112 server:1413 server:1542 server:1572 server:1580 | 2 (改名)・3 (口) | place-herdr.ts |
| 52 | `sideRecord` | peer-herdr.ts | サイド | herdr | server:1026 server:1530 | 2 (改名)・3 (口) | place-herdr.ts |
| 53 | `sideStart` | peer-herdr.ts | サイド | herdr | server:1394 | 2 (改名)・3 (口) | place-herdr.ts |
| 54 | `sideStop` | peer-herdr.ts | サイド | herdr | server:1064 | 2 (改名)・3 (口) | place-herdr.ts |
| 55 | `tabAlone` | peer-herdr.ts | サイド | herdr | server:1543 server:1582 | 2 (改名)・3 (口) | place-herdr.ts |
| 56 | `codexPaneFromName` | peer-codex.ts | 本体 | 名前の読み方 | server:526 server:556 server:1736 | 1b | peer-codex.ts (口 ownsName) |
| 57 | `isBotUuid` | peer-orca-bot.ts | 本体 | 名前の読み方 | server:68 server:577 | 1b | peer-orca-bot.ts (口 state) |
| 58 | `isMainBotSlot` | peer-orca-bot.ts | 本体 | 名前の読み方 | server:538 server:1740 | 1b | peer-orca-bot.ts (口 ownsName) |
| 59 | `MAIN_BOTS` | peer-orca-bot.ts | 本体 | 振り分け | server:577 here:36 | 1b | core.ts (本体、定義ごと。10-5 の 1) |
| 60 | `loadWorkers` | peer-orca-term.ts | 本体 | 振り分け | here:98 | 2 | place-orca.ts (口 ask の中) |
| 61 | `subType` | peer-herdr.ts | 本体 | 振り分け | here:48 here:95 | 2 (改名) | place-herdr.ts (口 group) |
| 62 | `workerAsked` | peer-orca-term.ts | 本体 | 振り分け | here:96 here:99 | 2 | place-orca.ts (口 ask の中) |
| 63 | `workers` | peer-orca-term.ts | 本体 | 振り分け | here:92 here:96 (here:19 は型の欄名、here:48 は a.workers) | 2 | place-orca.ts (口 group) |
| 64 | `codexPaneHistory` | peer-codex.ts | 本体 | 本文 | server:1737 | 1b | peer-codex.ts (口 body) |
| 65 | `mainBotSlotBody` | peer-orca-bot.ts | 本体 | 本文 | server:1740 | 1b | peer-orca-bot.ts (口 body) |
| 66 | `noticeBody` | peer-orca-bot.ts | 本体 | 知らせ | server:1739 | 1b | peer-orca-bot.ts (口 body) |
| 67 | `noticeName` | peer-orca-bot.ts | 本体 | 知らせ | server:1738 | 1b | peer-orca-bot.ts (口 ownsName) |
| 68 | `noticeRows` | peer-orca-bot.ts | 本体 | 知らせ | server:133 | 1b | peer-orca-bot.ts (口 rows) |
| 69 | `noticeSeenPost` | peer-orca-bot.ts | 本体 | 知らせ | server:1710 | 1b | peer-orca-bot.ts (口 route) |
| 70 | `notices` | peer-orca-bot.ts | 本体 | 知らせ | server:1738 | 1b | peer-orca-bot.ts (口 ownsName・body) |
| 71 | `codexPaneBackends` | peer-codex.ts | 本体 | 設定 | server:117 server:530 server:554 | 1b | peer-codex.ts (口に出さない) |
| 72 | `completedCodexReply` | peer-codex.ts | 本体 | 返事の入口 | server:119 | 1b | peer-codex.ts (口に出さない) |
| 73 | `peerReply` | peer-generic.ts | 本体 | 返事の入口 | server:1706 | 1b | peer-generic.ts (口 route) |

数: 場所 20 / 相手 18 / 起こす 3 / サイド 14 / 本体 18 / 計 73


18 個 (行き先が『本体』の行) は 2026-12-12 の user の答えで部品へ移す (フェーズ 3 の計画の 10 節)。移った後のファイル別: peer-codex.ts 11・peer-orca-bot.ts 13・peer-generic.ts 2・peer-claude.ts 8・place-herdr.ts 14・place-orca.ts 10・place-rex.ts 12・本体 core.ts 1・本体 folders.ts 2
