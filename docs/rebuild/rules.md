# rmv の規則の一覧 (段 0)

基点: 444395d (2026-12-01 の main)。場所は行番号でなく `ファイル 名前` で指す (名前は今のコードにある物)。行番号が残るのは `docs/dev-notes.md:N` のような md の行と、『気づき: 何度も直っている所』の表の『N 行』だけで、どちらも基点の時点の行。

『こういう入力の時、こう出す』を 1 規則 1 行で並べる。今のコードがしている事をそのまま書き、直した方がよい所は『気づき』の列か末尾の『気づき』の節に置く。

- 出どころ: 名前 (関数名・定数名・class 名・id) で指せる所は `ファイル 名前` で、行番号は書かない (行は他の作業で動くため)。名前の無い所は、近くの名前と『〜する所』か、注釈の文言を『』で書く。試験は、見出しか確かめている文言を『』で書く。基点の index.html にあった名前は、今それがある ui/ のファイルで指す。`docs/dev-notes.md:N` は開発メモの決まり。
- 層: 会話の表 / 画面 / つなぎ役 / 送信 / 返事の読み取り / その他 の 6 つ。
- 試験: 今その規則を確かめている試験のファイル名。無ければ『なし』。

## 1. 会話の表 (どの会話か・行のまとめ・生死・待ち)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-001 | 返事の記録をまとめる目印 (行の session) は、herdr の pane があれば `<端末 handle>__<pane>` (名前付き herdr session ならさらに `__<名前>`)、Orca 無しで pane だけなら handle の代わりに `herdr`、pane が無ければ端末 handle、それも無ければ session_id にする | core.ts `sessionKey` / core.ts `paneKey` / docs/dev-notes.md:7 | 会話の表 | akapen.test.sh | hook 側 (stop-to-fragment.py の session_key) と同じ式を 2 か所に持つ。片方だけ直すと食い違う |
| R-002 | 行の repo (プロジェクト列・`?repo=`・生死のまとめの鍵) は、端末が生きていれば Orca の worktreePath の名前、無ければ cwd の名前にする。cwd 自体は元のまま残す | here.ts `hereOf` (`root`) / docs/dev-notes.md:23 | 会話の表 | akapen.test.sh | なし |
| R-003 | 端末の生死 (live) は、(a) 今走っている対話 Claude の端末 (ps の環境変数。daemon・bg-pty-host・bg-spare・`-p`・`--print` は除く) かつ (b) Orca の端末一覧 (connected かつ writable) にある、で決める。どちらも 5 秒のキャッシュ | peer-claude.ts `claudeTerminals` / here.ts `hereOf` (`alive`) / docs/dev-notes.md:24 | 会話の表 | akapen.test.sh | なし |
| R-004 | Orca の端末一覧が取れない時は全部の行を live にし、header `x-rmv-live: unknown` を付ける (fail open)。ps だけ失敗した時は (b) だけで決め、header は `ok` | here.ts `askPeers` (`liveTerminals(LIVE_TTL)`)・`hereOf` (`alive`) / docs/dev-notes.md:25 | 会話の表 | akapen.test.sh | なし |
| R-005 | herdr の pane の中の Claude は、ps による端末の生死の数に入れない (pane の生死は herdr の agent list で決める)。同じ端末で直に起動して終わった Claude の記録が live に残らないようにする | peer-claude.ts `claudeTerminals` | 会話の表 | stale-handle.test.sh | なし |
| R-006 | 1 つの端末で順に別の repo を開いた時は、端末ごとに一番新しい本体の返事の repo だけを live に残し、それより前の repo の行は live にしない | table.ts `buildTable` (nowRoot) / docs/dev-notes.md:24 | 会話の表 | akapen.test.sh | なし |
| R-007 | 同じ pane で Claude を閉じて次を開いた時は、端末ごとの今のセッション (返事より新しい依頼・起動の記録があればその session_id、無ければ最新の返事の session_id) と違う session_id の行を live にしない | table.ts `buildTable` (curSid) | 会話の表 | akapen.test.sh | なし |
| R-008 | 同じ herdr の pane が別々の Orca 端末 handle で記録されている時は、pane ごとに一番新しい記録の session だけを live に残す | table.ts `buildTable` (spotNow) | 会話の表 | stale-handle.test.sh | なし |
| R-009 | 会話を別の pane で再開した時 (resume)、live でない前の返事は、同じ session_id が今動いている pane の行に寄せて live にする。両方の pane で live なら寄せない。herdr の pane 同士だけ寄せる | table.ts `buildTable` (liveAt) | 会話の表 | akapen.test.sh | Orca だけの端末は寄せない (送り先が移らないため) と注釈にある |
| R-010 | 名前付き herdr session の socket が消えた時は、その返事の行を一覧に残すが live にしない。socket が在って一覧だけ取れない時と、既定の session は fail open で live | here.ts `hereOf` (`gone`) | 会話の表 | named-gone.test.sh | なし |
| R-011 | 返事がまだ 1 件も無いセッションは、依頼・起動の記録 (state/prompt、cwd 付き) だけを根拠に仮の行 `asking-<session>.md` を足す。`/history/<その名前>` は依頼文を返す | table.ts `buildTable` / docs/dev-notes.md:7 | 会話の表 | akapen.test.sh | なし |
| R-012 | 仮の行は、cwd の無い古い形式の記録・ファイル名と中身の端末や pane が合わない記録・socket の消えた名前付き herdr session の待機中からは作らない | here.ts `hereOf` (`rowable`) | 会話の表 | akapen.test.sh | socket が消えた待機中の除外を直接見る試験は無い (named-gone は返事の行を見る) |
| R-013 | 起動した直後でまだ依頼が無いセッションは『待機中』の仮の行 (`asking.waiting`) にし、24 時間を過ぎた待機中は出さない | core.ts `WAIT_TTL` / table.ts `askOpen` | 会話の表 | akapen.test.sh | なし |
| R-014 | 返事より後に打たれた依頼 (返事待ち) は、その端末の行全部に `asking` として付ける。30 分を過ぎた依頼・返事より古い依頼は付けない | table.ts `askOpen` / core.ts `PERM_TTL` | 会話の表 | akapen.test.sh | なし |
| R-015 | 一覧は仮の行も含めて時刻の新しい順に並べる。仮の行を先頭に固定しない | table.ts `buildTable` | 会話の表 | akapen.test.sh | なし |
| R-016 | 許可待ち (state/perm) は 30 分で無視する。ただし herdr の pane が blocked の間は 30 分を過ぎても出し、依頼の仮の行が期限切れでも許可待ちのために行を作る。herdr の一覧が取れない時は 30 分で切る。Rex の会話は、その block の Claude が今その会話で許可を待っている間だけ出し (30 分の前でも後でも)、rex が答えない時は 30 分で切る。Rex の質問と計画の承認も、その Claude の待ちが質問 (`input needed`)・計画の承認 (`permission prompt`) の間だけ出し、行に回答ボタンの中身 (`perm.ask`) を付ける | core.ts `PERM_TTL` / here.ts `heldOf` / place-rex.ts `rex.held`・`rex.ask` / table.ts `permOpen` | 会話の表 | perm-row-ttl.test.sh / rex-send.test.sh / rex-ask.test.sh / table.test.ts | なし |
| R-017 | 有効な許可待ちがあるのに載せる live の行が無い時は、許可待ち 1 件につき 1 回だけ `state/perm-orphan.jsonl` に残す | table.ts `buildTable` (orphans) / server.ts `historyItems` | 会話の表 | perm-row-ttl.test.sh | なし |
| R-018 | herdr の pane 名が設定の workerLabels にある返事は sub (作業役) にし、メインに出さず Agent 側に出す。どの tab に居るかでは決めない (印の無い pane はメイン) | place-herdr.ts `subType` / place-herdr.ts `WORKER_LABELS` | 会話の表 | hide-foyer.test.sh | なし |
| R-019 | Orca の作業役 (worker-list で owned / released の端末) の会話は返事の行も仮の行も `sub: "worker"` にして Agent 側に出す。見た端末は state/orca-workers.json に貯め、Orca が落ちても Agent 側に残す。手がかりが取れない間に初めて見た端末はメイン | docs/dev-notes.md:18 / place-orca.ts `loadWorkers` | 会話の表 | orca-worker.test.sh | なし |
| R-020 | 窓口役の Bot (RMV_MAIN_BOTS) の返事はメイン、それ以外の Bot の返事と返事待ちは Agent 側 (`bot` と `agent` の両方を付ける。live にしない) | here.ts `hereOf` (`main`・`hidden`) / docs/dev-notes.md:17 | 会話の表 | orca-bot.test.sh | なし |
| R-021 | 窓口役の Bot で返事の記録が 0 件の物には、`/history` の出口でだけ仮の行 `mainbot-<id>.<会話>.md` を足す (会話 = 閉じていない一番新しい会話、0 件なら `home`、読めていなければ `unknown`)。`/sessions`・`/ext/deliver` には出さない | docs/dev-notes.md:20 | 会話の表 | mainbot-slot.test.sh | なし |
| R-022 | Bot の判断待ち・完了の知らせは、header `x-rmv-notices` の付いた `/history` にだけ行 `botitem-…` で足す。人が閉じた物・途中経過は出さず、閉じた物は返事が載るまで (最長 2 分) 出さない。取れない間は前の行のまま | docs/dev-notes.md:19 | 会話の表 | orca-notice.test.sh | なし |
| R-023 | Bot の許可待ちは、Orca がその会話を blocked と答えた時だけ行 `botperm-…` にする (31 分を過ぎていても出す)。blocked でない・失敗・時間切れなら出さない。同時の取得でも Orca には 1 回だけ聞く | peer-orca-bot.ts `permRows` | 会話の表 | bot-perm.test.sh | なし |
| R-024 | Codex の返事の記録 (agent_kind codex) は端末を持たないので live にせず、外部ツール向けの一覧 (`/sessions`) にも出さない | here.ts `hereOf` | 会話の表 | codex-queue.test.sh | なし |
| R-025 | 返事の記録が無くても、herdr の pane 一覧から Codex の pane を行にして状態 (working / blocked 等) を出す | peer-codex.ts `codexPaneFromName` (行の名前 `codex-pane-<pane>-<端末>.md`) | 会話の表 | herdr-codex-panes.test.sh | なし |
| R-026 | 裏で走っている作業 (Stop の background_tasks の running) がある会話の行には `bg` を載せる。別の session_id の取り残しは載せない | table.ts `buildTable` (`bgRow`) / docs/dev-notes.md:26 | 会話の表 | bg-wait.test.sh | なし |
| R-027 | 依頼文の無い返事 (自動の通知で始まった返事) には、同じ session_id の 1 つ前の依頼がある返事の名前を `askFrom` で付ける。subagent と同じ pane の次の会話には付けない | table.ts `buildTable` (askedIn) | 会話の表 | topic-band.test.sh | なし |
| R-028 | 枝 (本筋の会話を枝分けしたサイド) の会話 (枝の記録の session_id か、生きている枝の pane の記録。Rex の枝は block の ID でも見分ける) には印 `side` を付け、本筋・作業役の一覧と `/sessions` に出さない。× で閉じた後の返事も出さない。枝の許可待ちは行に残す | server.ts `sideMarks` | 会話の表 | side-tabs.test.sh | なし |
| R-029 | 汎用の口の相手の返事は Bot と同じ形の行 (session = `peer.<名前>.<会話>`、端末あり・生死なし) にする | events.ts `recOfFile` / here.ts `hereOf` | 会話の表 | generic-peer.test.sh | なし |
| R-030 | `/history` の全部の行の出口で、相手ごとの能力 `can` (send / keys / images / media / model / commands / alive)・`peer`・`delivery` を付ける。`can` の無い行は画面が種類から同じ値を作る。Codex の返事の行の alive は `closed` の時に真 (`/exit` で閉じた行、最後の返事から 24 時間以上たった会話、アーカイブ済みの会話) (R-207) | docs/dev-notes.md:9 / ui/list.js `canOf` | 会話の表 | generic-peer.test.sh / bot-perm.test.sh | なし |
| R-031 | `/sessions` は live な本体の返事を session ごとに最新 1 件 (subagent の返事は飛ばす) で、決まった 11 個のキーだけ返す。依頼文・root・sub は出さず、ACAO も付けない | docs/dev-notes.md:8 | 会話の表 | akapen.test.sh | なし |
| R-032 | `/sessions` の `deliverable` は、端末あり・live・許可待ちでない・blocked でない・pid ごとの記録が waiting でない時だけ真。表示用なので記録が読めない時は真に倒す。Rex の会話は、block の Claude の今の会話がその行の会話で、何も待っていない時だけ真にし、読めない時は偽 | docs/dev-notes.md:8 / peer-claude.ts `waitingSids` / server.ts `sessions` | 会話の表 | ext-deliver.test.sh / rex-send.test.sh | なし |
| R-034 | Low-Load の返事の締め `終了: OK / NG (…)` は末尾 300 字の最後の 1 つを見る。OK は ok。NG は、括弧に作業待ちの語があり、人の番の語が無く、末尾 1500 字に `**決めること**` `**残タスク**` の段も無い時だけ work (作業待ち)、それ以外は ng (返事が要る) | core.ts `endOf` / docs/dev-notes.md:26 | 会話の表 | end-wait.test.sh | 迷う物は人の番の側に倒す (注釈) |
| R-035 | 端末の状態 1 語は、作業中でない (入力待ち・静か) 時だけ締めで分け、返事が要る → 裏で待ち → 作業待ち → 閉じてよい の順で決める。決めること待ちのまま裏で見張りを回している会話は『返事が要る』 | ui/chat.js `stOf` / test/end-wait.test.sh の冒頭『決めること待ちと、ただの作業待ちが同じで分かりづらい』 / docs/dev-notes.md:26 | 会話の表 | end-wait.test.sh | なし |
| R-036 | 作業中かどうかは、herdr の agent_status があればそれを正にし、無ければ題名の記号、記号も無ければ最後の出力が 15 秒以内かで見る | ui/chat.js `stOf` | 会話の表 | rule-gaps.test.sh | なし |
| R-037 | 裏で走っている物がある会話は、作業中でなければ入力待ち・静かより先に『裏で待ち』にする (返事が要るよりは後) | ui/chat.js `stOf` | 会話の表 | end-wait.test.sh | なし |

## 2. 画面

### 2-1. 印・一覧・追従 (PC とスマホ共通)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-040 | 状態の印は絵で出す: 作業中 = 1 秒 12 コマで回るリング、人の番 = 黄の点、静か = 薄い丸。なめらかな回転にせずコマ送りにし、印がいくつあっても同じ瞬間に描き直すよう回転の時計をそろえる | ui/base.css `#cchips .chip i`・`#tstat i` / ui/chat.js `syncSpin` | 画面 | bg-blink.test.sh | 描き直しの回数 (10 秒 約 130 回) は注釈の実測で、作業中の回転だけを測る試験は無い |
| R-041 | 裏で待ちの印は青のリングを 1 秒 12 コマで明滅させる (作業中の回転と同じ刻み・同じ瞬間)。黄 = 人の番、青 = 待つだけ。ページが隠れている間は明滅を止める | ui/base.css `i.bg`・`@keyframes tblink` / ui/chat.js `onVis` / test/bg-blink.test.sh の冒頭『裏で待ち (i.bg、黄のリング) の明滅の試験』 / test/bg-blink.test.sh『明滅は 1 秒 10 コマ以上で刻む』 | 画面 | bg-blink.test.sh | 試験の頭の注釈は『黄のリング』のまま (コードは青)。気づき K-03 |
| R-042 | 送り先 chip の各行は 時刻 + 最新の返事の冒頭 にし、時刻の左に下の一覧と同じ丸を出し、時刻の色も状態で変える (作業中 = 明るく太字 / 黄 = 返事が要る / 緑 = 閉じてよい / 灰 = 静か・終了)。窓口役の Bot は丸の代わりに 🤖 | ui/chat.js `renderChat` (`dot`) / docs/dev-notes.md:33 | 画面 | end-wait.test.sh | なし |
| R-043 | 送信先リストは、PC もスマホも稼働中の端末の会話を全部出す (入りきらない分は送信先リストの中で送る)。稼働中でない行 (生死を判定できない会話・『終了したものも表示』の行・窓口役でない Bot) は、稼働中の会話と合わせて 5 枠までの余りにだけ入り、稼働中の端末の chip を押し出さない。送り先に選んだ会話は枠の中なら枠を使い、枠の外の時だけ 1 行足して出す (枠の中の行を選んでも行の数は変わらない)。`closed` の付いた Codex の返事の行は終わった行と同じで、選んでいても無視する (R-207)。窓口役の Bot は会話がいくつあっても Bot ごとに 1 個 (一番新しい会話) | ui/chat.js `renderChat` / docs/dev-notes.md:33 | 画面 | bot-chips.test.sh / bot-pin-row.test.sh / chip-cap.test.sh | なし |
| R-044 | 窓口役の Bot の札は塗りつぶしの紫 + 🤖 にし、同じ名前の repo の札と見分ける。選んでいる時は紫のまま外に黒の輪 | ui/reply.css `.chip.mbot` | 画面 | なし (目で見る: 同じ名前の repo の札と見分けられるかが規則の目的で、色の値を写す試験は CSS を写すだけになる) | なし |
| R-045 | 狭い幅の進行状況は送信の下に出す。会話の行は広い幅と同じく『▼ 会話 N 件』に畳み、開くと全件を並べる (R-046)。依頼文は既定で畳む (行を押すと開く) | index.html `#tstat` / ui/base.css `#tstat .trow` | 画面 | end-wait.test.sh | なし |
| R-046 | Bot の知らせは普段 1 行に畳み、押すと開き、もう一度押すと畳む。スマホの 1 列は全部を畳み、下の欄を閉じている間と赤ペン中は、その行も出さない (許可待ちの行は残す。未読の数は帯の『待ち N』)。PC は上から 許可待ち → 生きている会話の行 → 知らせ の順に並べる (スマホは会話の行を出さない)。PC では幅に関係なく会話の行も『▼ 会話 N 件』の 1 行に畳み (右に返事待ちの数)、押すと全件を開く。開閉は覚え (幅で分けない)、既定は畳む。PC と 2 列は判断待ちを 3 件まで畳まずに畳んだ行の上へ出し、畳む物が無ければ畳んだ行は出さない。畳んだ側に入った判断待ちの数を畳んだ行に出し、開いた時は知らせ全体を画面の高さの 30% までにして残りを中で送る (送った位置は描き直しても保ち、一番上の知らせが替わった時だけ先頭へ戻す)。PC でマウスを知らせの行に乗せると、行が光って時刻の所が『開く →』(開いている行は『戻る』) に替わり、少し後に中身のカード (状態と時刻・件名・中身の頭・問いごとの文とその推奨・『開く』) が右パネルの左 (幅 900 未満は右パネルの下。空きが低すぎる窓では出さない) に出る。推奨は Orca の印がある物だけ。乗せただけでは見た事にならない。スマホ・許可待ちの行・会話の行には付けない | ui/chat.js `noteRows` `cardMove` / peer-orca-bot.ts `noticeCard` / ui/base.css `#tstat .note.more` `#ncard` / ui/mobile.css `#tstat .note` | 画面 | orca-notice.test.sh / mobile-dock.test.sh / chip-cap.test.sh | なし |
| R-047 | 上の帯 (stamp) は herdr の pane 名があれば先頭に出す (Codex の pane・知らせの行は別の並び) | ui/render.js `show` (`#stamp`) / docs/dev-notes.md:8 (`label`) | 画面 | なし (見送り: 試験が重い / 上限、12-05) | akapen.test.sh は `/history` に label が載る所までで、帯に出る所は見ていない |
| R-048 | 話題が帯に入りきらない時は、帯のすぐ下の行 (`#topic`) に全文を出す。話題が無い時は行も空きも作らない | index.html `#topic` | 画面 | topic-band.test.sh | なし |
| R-049 | 依頼文の無い返事には、同じ会話の 1 つ前の依頼を薄く出す。同じ pane の次の会話では出さない | ui/render.js `show` / table.ts `buildTable` (`askedIn`) | 画面 | topic-band.test.sh | なし |
| R-050 | 表示は 3 つのモードに分け混ぜない: メイン = 本体の返事 / `bots` = 窓口役でない Bot / `agents` = subagent と作業役。一覧・← →・追従・chip・送り先・プロジェクト列はモードの行だけを見る。モードは URL `?mode=` に残し localStorage には持たない (知らない値はメイン) | ui/list.js `MODE`・`inMode` / docs/dev-notes.md:17 | 画面 | orca-bot.test.sh / hide-foyer.test.sh | なし |
| R-051 | 窓口役の Bot の仮の行は『最新』・← →・プロジェクト列に混ぜない | docs/dev-notes.md:20 | 画面 | mainbot-slot.test.sh | なし |
| R-052 | 本文を下へスクロールして読んでいる途中・入力中・赤ペンの書きかけがある間は、新着で表示中の返事を差し替えない。一番上に戻ったら追従を再開する | ui/nav.js `typing`・`busy` / ui/nav.js `poll` (`keep`) / test/viewer-scroll.test.sh の冒頭『同じ訴えを 3 回受け』 (fa1d783 → 5ea9b0d → e84e97b。対照は 5ea9b0d~1) | 画面 | viewer-scroll.test.sh | 同じ訴えを 3 回受け、経路ごとに直した (出どころの commit) |
| R-053 | 読んでいる途中・入力中でも、表示中と同じセッションの新着には切り替える | ui/nav.js `poll` (`sameSess`) | 画面 | viewer-scroll.test.sh | なし |
| R-054 | 配っている index.html か ui/ の部品が新しくなったら画面を読み直す。中身 (ピン・ひとこと・写真) のある赤ペンの下書きか、保存していないクイックボタンの設定がある間は読み直さず、その版を覚えずにおいて、送り終えた・外した・保存した・やめた後の次の確かめで読み直す。読み直してよいかは `readyToReload` だけが決め、Float の自動の読み直しも同じ所に聞く。スマホは下書きが読み直しの後も残るので、今の一覧にある返事・会話の物だけを数える (消えた返事の下書きで読み直しが止まり続けないように) | ui/nav.js `poll` (`x-rmv-page`) / ui/chat.js `reloadHolds`・`readyToReload` / float/Sources/AppDelegate.swift | 画面 | rule-gaps.test.sh / ui-parts.test.sh / mobile-draft-keep.test.sh / reload-fields.test.sh (字を打てる欄の全部) | なし |
| R-055 | 選択中の chip が見えるよう、chip の帯だけを横に動かす (本文を縦に動かさない) | ui/nav.js `renderChips` | 画面 | rule-gaps.test.sh | なし |
| R-056 | 送り先の chip を押すと、表示もそのセッションに切り替える (上の chip を押したのと同じ)。本文が最新に戻る時 (フォルダの行・サイドバータブ・`?s=` の無い URL での開き直し・閉じたスマホの会話チップの『最新』) は、送り先の固定も外す (『追従』の行は v0.34.0 で無くした) | ui/chat.js `pickChip`・`dropPinOnLatest` / ui/nav.js `reselect`・`poll` / docs/dev-notes.md:33 | 画面 | mobile-dock.test.sh / codex-chat.test.sh / dest-highlight.test.sh | なし |
| R-057 | 送り先の固定は repo ごとに覚える (`rmx.chat.pin`)。開いた時に `?s=` があれば、覚えた物でなくその会話に固定する。本文が最新を追う間 (`?s=` なし) は覚えない (R-056)。固定先の端末の行が全部 live でなければ固定を無視して追従に戻す。Codex の行と、今のモードの Bot の行の固定は残す | ui/chat.js `chatPin`・`pinFromUrl` | 画面 | akapen.test.sh / dest-highlight.test.sh | akapen.test.sh は index.html に処理があるかの文字列検査 |
| R-058 | チャット欄は送った文の履歴を持たない。送信は `focus: false` で、端末タブへ切り替えず画面に留まる | ui/chat.js `chat`・`ctext`・`csend` / docs/dev-notes.md:11 | 画面 | akapen.test.sh | なし |
| R-059 | チャット欄の入力は文字量で上へ伸びる (最小 10 行・最大 60vh)。掴んで伸ばす角は出さず、maxlength も付けない | index.html `#ctext` / docs/dev-notes.md:32 | 画面 | akapen.test.sh | なし |
| R-060 | 赤ペン欄と余白のひとこと欄は、中身の行数 (改行も折り返しも) に合わせて下へ伸び、横のスクロールバーを出さない | ui/reply.css `#tray textarea, #margin textarea` | 画面 | rule-gaps.test.sh | なし |
| R-061 | チャット欄で Esc を押すと欄から焦点を外し、打った文字は残す | ui/chat.js `ctext` の keydown / test/chat-esc.test.sh の冒頭『Esc を押したら欄を抜け、打った文字は残ること』 | 画面 | chat-esc.test.sh | なし |
| R-062 | ＋ 新規の一覧でフォルダを押したら、/new の応答 (Claude の起動完了まで数秒) を待たずに一覧と列を閉じる。成否は送信欄の下に出す | ui/nav.js `openNew` / test/new-close.test.sh の冒頭『を待たずに一覧と列が閉じること』 | 画面 | new-close.test.sh | なし |
| R-063 | ＋ 新規の一覧は herdr の workspace の番号順で固定し、選択中の行も先頭に移さない。同じフォルダが 2 つにあれば若い番号、どこにも当たらない path は後ろで最近の返事の順。herdr が取れなければ Orca の順 | ui/nav.js `openNew` (並び) / test/new-order.test.sh の冒頭『herdr の workspace の番号順で固定し』 | 画面 | new-order.test.sh | なし |
| R-064 | 未読の赤点は、その repo を最後に選んだ時より新しい本体の返事があれば付ける (`rmx.seen`、初回は全部既読)。列を畳んでいても ☰ を赤くする | ui/nav.js `lastSeen` / docs/dev-notes.md:28 | 画面 | rule-gaps.test.sh | なし |
| R-065 | 終了した物は既定で隠す (live な行が 1 つも無い repo・live でないセッションの chip と送り先)。選択中の repo・セッション・固定中の送り先は残す。列の末尾のトグルでまとめて出す (`rmx.proj.dead`) | docs/dev-notes.md:24 / docs/dev-notes.md:25 | 画面 | mobile-dock.test.sh | なし |
| R-066 | repo の色は repo 名の hash から決め、列と chip では名前の前の ●、送り先の行では左の線に出す | ui/list.js `repoColor` / docs/dev-notes.md:27 | 画面 | なし (見送り: 試験が重い / 上限、12-05) | なし |
| R-067 | ← → は履歴の前 / 次。最新に戻ると自動追従に戻る | docs/dev-notes.md:31 | 画面 | rule-gaps.test.sh | choice-chips.test.sh が ← → を通りがかりに使うだけで、行き来そのものは見ていない |
| R-068 | 画像の一覧と返事の本文の画像は ← → で前後へ送り、端で止める (回らない) | ui/list.js `zoomGallery`・`zoomSet` | 画面 | rule-gaps.test.sh / pic-groups.test.sh | なし |
| R-069 | 全画面の図は 2 本指のスクロール (上下左右) とマウスのホイールで移動する | ui/list.js `zoomBy` 周り (wheel) | 画面 | なし (見送り: 試験が重い / 上限、12-05) | なし |
| R-070 | 返事中の絶対パスの画像・動画・音声はその場に出し、押すと新しいタブ。http(s) のリンクも新しいタブ | docs/dev-notes.md:36 | 画面 | rule-gaps.test.sh / path-links.test.sh | path-links.test.sh はパスのリンク (R-120) だけで、その場の画像・動画・音声と http(s) のリンクは見ていない |
| R-105 | 作業役・subagent・窓口役でない Bot の返事には Agentラベルを付ける: 種類が worker なら『Agent: 』、他の subagent は『🤖 <種類名>: 』、Bot は『🤖 <名前>: 』。サイドバーの行の冒頭・ヘッダーエリアの左端・送信先リストの行に付け、会話チップには付けない | ui/list.js `agentTag` / docs/dev-notes.md:21 | 画面 | rule-gaps.test.sh / orca-bot.test.sh | Agentラベルの文字は基点 444395d で『🤖 worker:』から『Agent:』に替えたばかり。rule-gaps.test.sh が『Agent: 』と『🤖 Explore: 』、orca-bot.test.sh が『🤖 Reviewer:』と『🤖 Explore:』の文字を見ている |
| R-106 | 未読の赤点は本体の返事だけで数え、表示中の repo の分だけ数える。subagent の返事では付けない | ui/nav.js `lastSeen` / docs/dev-notes.md:21 / docs/dev-notes.md:24 | 画面 | rule-gaps.test.sh | なし |
| R-107 | セッション chip は返事の上に 1 行、選んでいる repo のセッションだけ出す。『最新』= 最後に返事したセッションを追い、他の chip = そのセッションに固定 (← → と追従もその中だけ) し、送り先も移す (Botチップも同じ)。選んだ物は URL `?s=<key>` (key = 端末 handle か session_id) に残す | ui/list.js `SESS` / ui/nav.js `renderChips` / docs/dev-notes.md:30 | 画面 | bot-perm.test.sh | bot-perm.test.sh は知らせの行を押しても `?s=` が付かない事だけを見る。固定と追従は試験なし |
| R-108 | プロジェクト列は repo ごとに最後に返事した順で『repo 名・最新の HH:MM・冒頭 30 字』を出す。repo を押すと絞り、URL `?repo=` に残す。照合は完全一致で大文字小文字を無視 | ui/list.js `inRepo` / docs/dev-notes.md:23 | 画面 | akapen.test.sh | akapen.test.sh は server の `?repo=` (worktreePath 基準) を見る。画面の並びは試験なし |

### 2-2. PC の幅・列

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-071 | PC のサイドバーの開閉を保存するのは幅 900px 以上だけ。狭い幅では重ねて開く | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | narrow-hover.test.sh | なし |
| R-072 | サイドバータブにマウスを重ねても開かない。押すと開閉する | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | narrow-hover.test.sh | なし |
| R-210 | サイドバーのフォルダの行を押している間は描き直さない。絞りや 2 回押しによる開閉の直前にその行が無ければ、絞り・選択中の会話・URL・開閉を変えない | ui/nav.js `freshFolder` | 画面 | press-lost.test.sh | なし |
| R-073 | 幅は Ctrl + の拡大率で割って測り、並び (3 列か狭い幅か) を拡大後の幅で決める | ui/mode.js `pageWidth` / test/narrow-hover.test.sh『Ctrl + で拡大した時は拡大後の幅で並びを決める』 | 画面 | narrow-hover.test.sh | なし |
| R-074 | html の zoom を変えた時は `--z` に入れ、100dvh を割り戻して本文が枠より高くならないようにする | ui/mode.js `setPageZoom` / test/narrow-hover.test.sh『割り戻さないと本文が枠より高くなり』 | 画面 | narrow-hover.test.sh | なし |
| R-075 | 余白の赤ペンカードの位置は、測った見た目の px を拡大率で割ってから書く (拡大 0.9 / 1.2 でも行の高さに来る) | ui/redpen.js `layoutMargin` / test/margin-zoom.test.sh の冒頭『X軸がずれるんだよなぁ』 | 画面 | margin-zoom.test.sh | なし |
| R-076 | 余白が 160px 以上ならカードは段の横、未満なら下の赤ペン欄。余白 360px 以上で枝のタブの列を出す | ui/redpen.js `layoutMargin` (160) / ui/mode.js `SIDE_MIN` (360) | 画面 | side-tabs.test.sh | なし |
| R-077 | ⇆ で列を左に置く (`rmx.side` = left)。並びを反転し、重ねて開く向き・寄せる向きを変数で入れ替える | ui/base.css `html.proj-left` / docs/dev-notes.md:23 | 画面 | narrow-hover.test.sh | なし |
| R-078 | 開閉の印は三角にする。広い幅の右の列は ▶ で畳む / ◀ で戻す、上の帯は ▲ ▼ | index.html `#ctoggle` / docs/dev-notes.md:34 | 画面 | rule-gaps-widths.test.sh | なし |
| R-079 | PC の右パネルは幅 900px 以上で右側、未満で本文エリアの上。スマホは 720px 以上で 2 列 | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | なし (見送り: 試験が重い / 上限、12-05) | narrow-hover.test.sh は広い幅の並び (返事・送信欄・列) だけで、900px の切り替えと開閉の記憶は見ていない |
| R-080 | PC の幅 600〜899px では送信先リストとパネル入力欄を左右に並べる | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | なし (見送り: 試験が重い / 上限、12-05) | なし |
| R-081 | 幅 600px 未満の PC では送信先リストとパネル入力欄を縦に並べる | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | なし (見送り: 試験が重い / 上限、12-05) | なし |
| R-082 | PC は幅によらずまとめ送信枠に添付ボタンを表示する。スマホ下部バーには置かない | ui/mode.js・ui/nav.js・ui/look-new.css | 画面 | rule-gaps-widths.test.sh / mobile-dock.test.sh | pin-attach.test.sh はカードの 📎 を見るが、赤ペン欄の 📎 (`#fattach`) の出し分けは見ていない |

### 2-3. スマホ (mobile UA)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-085 | スマホかどうかは UA で決めて `html.mob` を付け、PC の細い幅 (`html.narrow`、サイドパネルと共用) とは分ける。スマホだけの直しは `html.mob` に載せ、PC の UA では何も変えない | ui/mobile.css `html.mob` / ui/mode.js `isMobileUA` / test/mobile-dock.test.sh の冒頭『スマホ (mobile UA) の画面の試験』 / docs/dev-notes.md:35 | 画面 | mobile-dock.test.sh | なし |
| R-086 | viewport-fit=cover と body 下端の safe-area の余白は使わない (下にツールバーのあるブラウザが余白を返して帯の下が空いた) | index.html の meta viewport の上の注釈 (`viewport-fit=cover`) | 画面 | rule-gaps.test.ts | なし |
| R-087 | スマホで押せる物 (button・select・chip) は 44px 角以上。ただし定型キーは小さくし、1 列は 1 行に並べて高さ 32px・幅は字に合わせ (入らなければ 2 行目へ折り返す)、2 列は 3 列の格子のまま高さ 36px (入力中は 44px) | ui/mobile.css `html.mob:not(.split) #cact .q`・`html.mob.split:not(.kbd) #cact .q`・`html.mob :is(button, select, .chip)` / test/mobile-dock.test.sh `small` | 画面 | mobile-dock.test.sh | なし |
| R-088 | スマホでは起動時にスマホ下部バー (`#dock`) を右パネル (`#chat`) の先頭に作り、送り先の名前・＋・ハンバーガーメニューを入れる。まとめ送信枠 (`#tray`) は右パネルの末尾。2 列では ＋ をサイドバーへ移す | ui/dock.js `buildDock`・`placeNav` / ui/mobile-actions.css `#dock` | 画面 | mobile-dock.test.sh『起動時の表示』『スマホ下部バー』 | なし |
| R-089 | スマホのチャット欄は毎回畳んで始める (返事を先に見せる。2 列の時は出したまま)。PC は細い幅でも覚えた開閉 | ui/mode.js `screenStep` (`chat-init`) | 画面 | mobile-dock.test.sh | なし |
| R-090 | 1 列でスマホ下部バーの送り先の名前 (`#cto`) を押すとパネル入力欄が開く。画像ギャラリーは『画像』で開く | ui/chat.js `#chead` の onclick / ui/mode.js `screenStep` の `composer` | 画面 | mobile-dock.test.sh『パネル入力欄だけを開く』『画像ボタンで開く』 | なし |
| R-091 | スマホの 1 列表示では、右パネルを開いても閉じても、送り先とパネル展開トグル (`#chead`) はスマホ下部バー (`#dock`) の同じ位置に同じ幅で残る | ui/dock.js `buildDock` / ui/mobile-actions.css `html:root.mob:not(.split) body #chat > #dock`・`html:root.mob:not(.split) body #chat #dock > #chead:has(#cto):has(#ctoggle)` | 画面 | mobile-dock.test.sh | なし |
| R-092 | ◀ ▶ はまとめ送信枠を開いてもヘッダートップ (`#bar`) の中。2 列ではヘッダートップごと `#foldbar` に移し、サイドバーを開いていても ◀ ▶ は見えて押せる | index.html `#prev`・`#next` / ui/dock.js `placeNav` / ui/mobile-actions.css・ui/look-new.css `#bar` | 画面 | mobile-dock.test.sh『◀ ▶ で返事を行き来して描き直しても、段の下の欄の書きかけは残る』 | なし |
| R-094 | スマホのモデル・エフォートは略さずに出し、`[1m]` の印と Codex の先頭の `gpt-` だけ出さない。送る値は元のまま。最下段は 1 行で、入らない長い名前はモデルの側だけ … にする | ui/chat.js `pickLabel` / ui/look-new.css `#cbar .cpick` | 画面 | mobile-pick-labels.test.sh | なし |
| R-095 | ☰ の一覧を開いている間は ☰ をその場で一覧より手前に出し、＋ はその左に出す。一覧を閉じている間は ＋ を出さない | ui/mobile.css `#dock > #newbtn` / ui/dock.js `buildDock` | 画面 | mobile-dock.test.sh | なし |
| R-096 | ピンチは返事の字の大きさ (`--rf`) を変え、ページの拡大は止める。全画面の図・画像は自前のピンチ | ui/mobile.css `html.mob body` の `touch-action`・`--rf` / test/mobile-dock.test.sh『2 本指で広げる = 返事の字だけが大きくなる』 | 画面 | mobile-dock.test.sh | なし |
| R-097 | 下の帯は見えている高さの下端に置く。ピンチの倍率で縮んだ分は掛け戻す。入力欄を使っていない時の一瞬の縮みでは動かさず、アドレスバー等で縮んだ時は待たずに動かす | ui/mode.js `rmvBoot` (`fit`) / test/mobile-dock.test.sh『ピンチで 2 倍に拡大』『見えている高さが一瞬 4 割に縮んでも』『見えている高さが縮んだら』 | 画面 | mobile-dock.test.sh | なし |
| R-098 | キーボードが出た (`html.kbd` = 欄に焦点があり、見えている高さがその幅の最大より 120px 以上低い) 時は、書いている欄を見える所へ送る。段の下のひとこと欄は刺した段を欄の上に残し、まとめ送信枠は『送信』まで見せる。両方入らない時は欄を優先 | ui/mode.js `screenStep` (`case "vv"` の `kbd`) / ui/mode.js `rmvBoot` (`fit` の `requestAnimationFrame`) | 画面 | mobile-dock.test.sh | なし |
| R-099 | 1 列で段の番号を押すと、ひとこと欄を段の本文の末尾に『ひとこと + 📎』の 1 行で出し、下は普段の帯のまま。帯に『赤N』、送信は一番下の全体の 1 つだけ | ui/mobile.css `html.mob:not(.split) #reply .pin` / ui/redpen.js `pinNode` / test/mobile-dock.test.sh『段の本文の末尾にひとこと欄と 📎 が出て焦点が入る』『案 A (2026-11-27 user 採用)』 | 画面 | mobile-dock.test.sh | ui/mobile.css の注釈は『ひとこと + 📎 + 送信』と書くが、試験 test/mobile-dock.test.sh『段の本文の末尾にひとこと欄と 📎 が出て焦点が入る』は段の欄に送信は無いと見ている。気づき K-04 |
| R-100 | スマホ下部バーの鉛筆 (`#dpen`) でまとめ送信枠を畳み、同じ鉛筆で開き直せる。送信中に畳んで失敗しても行メモと写真は残る | ui/chat.js `#dpen` の onclick / ui/redpen.js `refresh`・`renderTray` | 画面 | mobile-dock.test.sh『送信中に鉛筆で畳み、失敗後も畳んだまま行メモが2件残る』『鉛筆で開くと失敗の理由が読め、行メモと写真が残る』 | なし |
| R-101 | 幅 720 以上 (`MOB_SPLIT_MIN`) は左に返事・右に `#chat` の 2 列。右の列の入力中は数の行と一覧を隠して入力欄を伸ばす。赤ペン中は送信欄の場所を赤ペン欄に入れ替え (送信欄と積まない)、一覧は上に残す。足りない時は行メモの列を先に縮めて一覧を 3 行分残す。許可待ちや写真も重なって行メモが 1 件も入らない時は、一覧を 3 行より縮めて行メモ 1 件を見せる (行メモと写真は中で送る)。写真が無く、行メモ 1 件と一覧 1 行の両方が入らない低さでは一覧を隠す。入力中は一覧を出さない | ui/mobile.css `html.mob.split` / ui/mobile-actions.css `html:root.mob.split:not(.kbd) body.pen #chat` / docs/dev-notes.md:35 | 画面 | mobile-dock.test.sh / fold-note-list.test.sh | なし |
| R-102 | ブラウザの戻る (ジェスチャー) = Esc。開いた物の数だけ履歴に印を積み、戻る 1 回で上から 1 つ閉じる。何も開いていなければ前のページ。PC では積まない | ui/nav.js `backDepth`・`backSync` / test/mobile-dock.test.sh『スマホの戻る操作 = Esc』 | 画面 | mobile-dock.test.sh | なし |
| R-103 | 案表は列の役割の class と `data-th` を付けて CSS でカードにし、罫線図は字を縮めて幅に収める (9px でも収まらない行は元の大きさで横スクロール) | docs/dev-notes.md:35 (`cardify` / `fitPre`) | 画面 | mobile-dock.test.sh | なし |
| R-104 | 下の帯の『待ち』は人の番 (返事が要る・許可待ち) だけ数える | docs/dev-notes.md:26 | 画面 | end-wait.test.sh / bot-perm.test.sh | なし |
| R-208 | 送信先リストは既定で新しい順。サイドバー末尾の『送信先の並びを固定』(並び順トグル、端末ごとに `rmx.chat.order`) を入れると、herdr の pane の位置の順 (workspace の番号 → tab list の順 → 上の行から → 行の中は左から。行の先頭と同じ y で始まる pane のうち一番低い物の高さの半分より上で始まる pane は同じ行にまとめる) に並べ、位置の無い行 (Orca の端末・終わった会話) はその後ろに新しい順で置く。↑↓ も同じ順に移る。位置は `/history` を header `x-rmv-order: pane` で呼んだ時だけ読み、一部の pane が読めない回は前に全部読めた位置を使い、log は同じ失敗が続く間は最初の 1 回だけ出す (zoom 中も herdr は分割の位置を返すので、そのまま使う) | ui/nav.js `paneOrder`・`#porder` / ui/chat.js `renderChat` (`listed`) / server.ts `history` (`paneOfSession`) / place-herdr.ts `herdrPos` | 画面 | pane-order.test.sh / prefs.test.sh | なし |
| R-209 | スマホの書きかけ (行メモ・選んだ選択肢・全体メモ・パネル入力欄の字・写真) は sessionStorage (`rmx.notes`・`rmx.chat.drafts`・`rmx.chat.imgs`) にも持ち、同じタブなら読み直し・外へ出た後に戻す。行メモと写真は書いた返事だけ、字とパネルの写真は書いた会話だけ (会話 ID の無い記録は 1 件ずつ別) に出す。返事の前の依頼の行は次の依頼でも同じ名前なので、行メモと写真を保存せず、開いたまま依頼が替わったら本文を描き直して外す。送る直前にも一覧を取り直し、依頼が替わった・終わった・確かめられない時は送らず、パネルに理由を出す。送信が成功したら送った分だけを抜き、待つ間に足した分を残す。ひとりでに送り直さない。書き込めない時はその表の保存を消す。PC もパネルの字と写真は書いた会話だけに出し、送信先リストに出ている行を選んでも入力欄に戻らない間 (端末の会話が替わった・窓口役の Bot の返事が別の会話で届いた・行がリストに無い) は、送信先リストの末尾の行から出す。末尾の『書きかけ』の行の × はその行の字と写真だけを消し、『送れず』『未確認』の行の × は知らせだけを消して『書きかけ』の行にする。続けて押した 2 回目では書きかけを消さない。PC で依頼の行に付けた行メモは、同じ会話の次の依頼では残り、返事が届くか端末の会話が替わったら、送る文と同じ形の字と写真にして元の会話の書きかけへ移す (次の会話へも、ひとりでにも送らない。打っている間は、別の窓へ移っても欄を残し、欄を離れるか、本文エリアを押した時に移す。写真を選び始めてから付け終わるまで・まとめ送信枠か余白の行メモを押している間・その行メモか同じ会話へのパネル入力欄の文を送っている間は、終わるのを待って移す。待つ間に本文エリアを押したら、前の行メモは次の依頼の行メモと別に持って画面から外し、終わってから移す) (試験は mobile-plane-send.test.sh)。PC はメモリだけで、読み直すと消える | ui/redpen.js `SessionMap`・`unsent`・`dropOldAsk`・`keepOldNotes`・`sendNotes` / ui/chat.js `chatDraftKey`・`panelImgs` / ui/list.js `askOf` | 画面 | mobile-draft-keep.test.sh | 依頼に番号が無いので、開いたまま同じ会話・同じ秒・同じ文の依頼に替わった時は見分けられない。送る直前の確かめから端末へ届くまでに替わった時も止められない。行メモを次の依頼へ持ち越さない決まりの例外として、次の 2 つを残す (どちらもひとりでには送らない): ① まだ返事の無い同じ会話で、同じ秒に同じ文の依頼が続いた時は、その間に付けた行メモ・選択・写真が次の依頼に残る場合がある (秒をまたぐ 1 秒未満は含まない)。② herdr・Orca の端末で `/clear` だけをして次の依頼を打つ前は、開いたままのスマホから前の行メモを手で送れる (実物の端末に届く所までは未確認) |

## 3. 返事の読み取り (返事の段落・箇条・選択肢の拾い)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-110 | 返事は markdown 断片として受け、Low-Load の型 (`N.` 段 / `ⅰ` 項目 / 🔴🟡🟢 / 表 / mermaid / `検証:` `DECIDE:`) を CSS で毎回同じ位置に写す | ui/render.js `renderLowLoad` / docs/dev-notes.md:5 | 返事の読み取り | para-pins.test.sh | なし |
| R-111 | 赤ペンのピンは、段・空行で区切った段落・`ⅰ` 項目・英字の項目・表の行ごとに付ける。表の下の『A:』等の段は番号段落とは別のピン。番号段落の続きの行 (空行なし) とコードブロックは段落のピンにしない | ui/redpen.js `decorate` / test/para-pins.test.sh の冒頭『こういう段落で赤ペンマークできないの直したいな』 / docs/dev-notes.md:10 | 返事の読み取り | para-pins.test.sh / akapen.test.sh | なし |
| R-112 | ピンを付けても段落の位置と高さを変えない (名前札は 1 行目の頭に入る)。赤ペンの引用は段落の文をつないだ先頭 | ui/redpen.js `applyMarks` (札の置き場 `host`) | 返事の読み取り | para-pins.test.sh | なし |
| R-113 | 返事の末尾にセッション ID を出し、押すと `cd '<cwd>' && claude --resume <ID>` (cwd は引用符で守る) をコピーする。押しても赤ペンのピンは付けない | ui/render.js `show` (`copyWithFeedback`) | 返事の読み取り | para-pins.test.sh | なし |
| R-114 | 案表 (A〜E) は行をピンにして選ぶ。『これにする』と『採用:』は廃止し、前の版の書きかけに残った choices は読み飛ばす | test/akapen.test.sh『案表の『これにする』(採用) は廃止』 / docs/dev-notes.md:10 | 返事の読み取り | akapen.test.sh | なし |
| R-115 | 『決めること』の ⅰ〜 の行は、最後の『: 』(半角コロン + 半角空白) より後ろを前後に空白のある『 / 』で切り、2 つ以上に分かれ空の選択肢が無い時だけ押せる選択肢ボタンにする。末尾の『 (推奨)』は推奨の印にして選択肢ボタンの字から外す。時刻の『:』・空白の無い『/』・パスでは切らない。選択肢ボタンを押し始めた返事と離した時の返事が違えば、選択も行メモも付けない | ui/render.js `splitChoices` / test/choice-chips.test.sh の冒頭『選択肢を押して選べる選択肢ボタンの試験』 | 返事の読み取り | choice-split.test.ts / choice-chips.test.sh / press-lost.test.sh | なし |
| R-116 | 札は『決めること』の行だけに出し、『残タスク』・番号段落の ⅰ・英字の項目には出さない。切った片をつなぐと元の行に戻る (読み上げ・引用の字は今と同じ) | ui/render.js `splitChoices` / `choicesHTML` | 返事の読み取り | choice-chips.test.sh / choice-split.test.ts | なし |
| R-117 | 札を押すとその行をピンにし、ひとことの頭に札の字を入れる。別の札で入れ替え、同じ札をもう一度で札の字だけ消す (字も写真も無ければピンを外す)。押してもひとこと欄に焦点を入れない | ui/redpen.js `pickChoice` | 返事の読み取り | choice-chips.test.sh | なし |
| R-118 | 返事の末尾の `話題: …` の行は、コードブロックの外で空行を除いた末尾 6 行の中から後ろの 1 行だけを本文から外し、話題として持つ。保存した返事は生のまま。本文・読み上げ・一覧の抜粋・知らせの本文・`/fragment` に出さない | core.ts `splitTopic` (`TOPIC_TAIL`) | 返事の読み取り | topic-line.test.sh / topic-band.test.sh | なし |
| R-119 | 話題の行が無い・空の時は、hook が保存した題名 (自動の題名、手で付けた題名が先) を話題に使う | events.ts `readState` (`topic`) | 返事の読み取り | topic-band.test.sh | なし |
| R-120 | 本文の行の中の絶対パスはリンクにして名前 (basename) だけを見せ、押すと開く。相対パス・`~/` はリンクにしない。コードブロックの中のパスはそのまま。空白を含む名前のパス 1 行もリンク | ui/render.js `linkPaths` | 返事の読み取り | path-links.test.sh | なし |
| R-121 | 読み上げは本文を句点・改行で区切り、1 つ目 40 字・2 つ目 60 字・以後 80 字までのかたまりにして送る。つなぐと元の字に戻り、絵文字の片割れで切らない | ui/list.js `speakChunks` | 返事の読み取り | speak-chunks.test.ts | なし |

## 4. つなぎ役 (相手を見つける・状態を読む)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-130 | Orca の端末へ送る時、記録した handle が端末一覧に無ければ、同じ cwd の Claude の端末 (書ける物のうち最後の出力が一番新しい物) に差し替える。素の shell は候補にしない。ps が取れなければ差し替えず 409。端末一覧が取れない・JSON でない時は記録の handle へそのまま送る | place-orca.ts `resolveTerminal` | つなぎ役 | akapen.test.sh | 外部ツールからの合図 (`exact`) は差し替えない (R-158) |
| R-131 | herdr の pane へ送る前に pane を確かめ、閉じている・Claude が居ない時は 409 で、Orca には落とさない | place-herdr.ts `checkHerdrPane` | つなぎ役 | akapen.test.sh | なし |
| R-132 | 会話が別の pane に移っていたら (resume)、同じ session_id の記録がある pane のうち、その pane の最新の記録も同じ会話の物の一番新しい pane へ送る。元の pane の最新の記録が別の会話なら元の pane へは送らない。移った先にも送れなければ元の理由で止める | place-herdr.ts `movedPane` / server.ts `send` | つなぎ役 | akapen.test.sh | 送信のたびに history と prompt の json を全部読む (注釈の ponytail) |
| R-133 | 名前付き herdr session の記録は、送信・許可・生死のどれも名前付きの socket にだけ聞く (既定の socket には 0 回)。同じ pane id でも既定と名前付きは別の行 | core.ts `sessionKey` / core.ts `herdrSessionName` | つなぎ役 | akapen.test.sh | なし |
| R-134 | herdr の pane の題名と状態は herdr の pane から取り (共有の Orca 端末の題名・出力時刻は載せない)、pane 名は今の pane list の名前 (取れなければ記録した名前) | here.ts `hereOf` (`paneView`) / docs/dev-notes.md:8 | つなぎ役 | akapen.test.sh / hide-foyer.test.sh | なし |
| R-135 | 新規の Claude は、送り先が Rex の会話なら (一覧を Rex から作った時も) Rex の同じ session の新しい window に起こし、ほかは herdr の pane で起動する。pane は 同じ cwd で agent の居ない素の shell の pane → 同じ cwd の pane (near → focused → 先頭) を下に分割 → 無ければフォルダ名の workspace を新設、の順に選ぶ。別フォルダの pane は分割しない | place-herdr.ts `NEW_CMD` の下の注釈『別フォルダの pane を分割すると』 / place-herdr.ts `newInHerdr` / place-rex.ts `rexStart` / docs/dev-notes.md:44 | つなぎ役 | akapen.test.sh / rex-send.test.sh | なし |
| R-136 | 新規の起動に失敗したら、新設した workspace・分割した pane だけ閉じ (再利用した pane は閉じない)、Orca に落とさず 500 で理由を返す。herdr が止まっていても 500 | place-herdr.ts `newInHerdr` / docs/dev-notes.md:44 | つなぎ役 | akapen.test.sh | なし |
| R-137 | 新規の cwd は `/worktrees` (Orca の worktree 一覧、取れなければ herdr の pane の cwd、それも取れなければ Rex で前面が Claude の block の cwd) と完全一致する時だけ受け、他は 403 | folders.ts `folders` / docs/dev-notes.md:44 | つなぎ役 | akapen.test.sh / rex-send.test.sh | なし |
| R-138 | 送り先のモデル・エフォートは transcript の末尾 512KB の最後の `/model` `/effort` と返事の実 model から取り、無ければ settings (`settings.local.json` → `settings.json` → 利用者全体の設定)。起動時の `--model` も返事の実 model として settings より先 | server.ts `now` / test/akapen.test.sh『now: --model fable 起動 + settings opus → fable』 / docs/dev-notes.md:43 | つなぎ役 | akapen.test.sh | なし |
| R-139 | 文脈の使用量は最後の本体の返事の usage の入力の合計 (input + cache の 2 つ。output は入れない。usage.iterations がある行は type が message の最後の 1 つ)。最後の本体の返事より後に圧縮の境界の行があれば、その行の圧縮後の量を使い、割合も圧縮後の量 ÷ 窓にする (次の返事が来たらその usage に戻る)。割合は state/ctx の used_percentage (Claude Code の下の行の ctx % と同じ値) を使い、無ければ auto-compact の窓 (settings の modelSettings.<会話の model>.autoCompactWindow、無ければ同じファイルの autoCompactWindow、どれも無ければ 40 万。環境変数と起動時の --autocompact は読まない) と記録の窓の大きさ (state/ctx の size → statusline の記録の context_window_size) の小さい方で割る。欄は最後の返事の時点の値。欄の色は割合でなく使用量で決める: 30 万以上で黄、50 万以上で赤 (量が増えて読み取りが落ちてくる目安。自動の圧縮の線とは別) | server.ts `now` / ui/chat.js `showCtx` (`CTX_WARN_TOKENS` / `CTX_CRIT_TOKENS`) / docs/dev-notes.md:43 | つなぎ役 | akapen.test.sh / ctx-color.test.ts | 2026-12-08 に model 名からの推定 (`[1m]` なら 100 万、それ以外 20 万) をやめた。開発メモも同じ決め方に直した (K-05 は解消)。同じ日 (v0.40.2) に色を割合 (30%・50%) から使用量に替えた。同じ日 (v0.40.4) に /autocompact が保存する model ごとの窓を読むようにした。同じ日 (v0.40.5) に圧縮の後は圧縮後の量を出すようにした |
| R-140 | Orca の作業役は、Bot・subagent・既に Agent 側の行を除いて Orca の端末の行がある時だけ worker-list に聞き (5 秒ごと・裏で)、初めて見る端末がある時だけ最大 2 秒待つ。herdr だけの環境では聞かない | place-orca.ts `loadWorkers` / docs/dev-notes.md:18 | つなぎ役 | orca-worker.test.sh | なし |
| R-141 | Bot の知らせは、その Bot の返事が記録に 1 件以上あるか一度 Orca を読めた時だけ聞き、15 秒より古ければ `/history` を待たせずに裏で取り直す | peer-orca-bot.ts `noticeRows` / docs/dev-notes.md:19 | つなぎ役 | orca-notice.test.sh | なし |
| R-142 | Codex の pane は、専用の App Server で pane と会話 ID を確かめ、確かめられない時は送り先にしない | peer-codex.ts `liveCodexThread` | つなぎ役 | herdr-codex-panes.test.sh | なし |
| R-143 | Orca の CLI で状態を読む・Bot へ送る時は、子の環境から ORCA_* を外し cwd `/` で呼ぶ (知らせ・作業役の一覧・Bot への送信)。ORCA_* があると呼んだ会話の Bot に絞られるため | peer-orca-bot.ts `orcaItem` / peer-orca-bot.ts `requesterOf` | つなぎ役 | orca-worker.test.sh / orca-notice.test.sh / orca-bot.test.sh | なし |
| R-122 | Claude Code の入力欄は、最後の 2 本の罫線の間だけを見て、`❯` の後ろに字があれば書きかけとする。長い書きかけで上が切れ『↑ N more』が出た欄も入力欄として読む。色つきの画面では薄字 (入力例) を書きかけにしない。Antigravity では色つきの画面を使い、同じ長さの灰色の罫線 2 本の間で、青い `>` に続く色のない字を読む。欄が見つからない画面は「分からない」 | screen.ts `draftOnScreen` / screen.ts `dropDim` / screen.ts `agyDraftOnScreen` / test/screen.test.ts『2026-11-20 実機の 20 行』 | つなぎ役 | screen.test.ts | 送信の前 (Enter の確かめ・外部の合図の書きかけ判定) に使う |
| R-123 | Codex の画面の入力欄も同じく読み、状態表示が無い・確認画面は「分からない」 | screen.ts `codexDraftOnScreen` | つなぎ役 | screen.test.ts | なし |

## 5. 送信 (端末・相手へ届ける)

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-150 | `/send` などの書く口は、Origin が `http://127.0.0.1:<port>`・`http://localhost:<port>`・RMV_ORIGINS の物でなければ 403 (Origin 無しも)。Host が許した物でなければ 403 (DNS rebinding) | core.ts `ORIGINS` / server.ts `send` / docs/dev-notes.md:10 | 送信 | akapen.test.sh | なし |
| R-151 | 本文は 1〜10 万字 (画像だけなら本文なしも可)。超えたら送らず 400。依頼の記録も同じ 10 万字まで残す | server.ts `send` / hooks/prompt-state.py `PROMPT_MAX` / docs/dev-notes.md:32 | 送信 | akapen.test.sh | なし |
| R-152 | 端末へは 本文 → Enter → 端末タブへ切り替え の順で打つ (`--enter` は使わない)。Enter は入力欄に本文が見えてから送り (最大 2 秒、読めない画面は 150ms 待って送る)、送った後も欄に残っていれば 1 回だけ送り直して `enterRetry` を残す | terminal.ts `submit` / terminal.ts `ENTER_WAIT_MS` / server.ts `send` (`enterRetry`) / docs/dev-notes.md:10 | 送信 | enter-confirm.test.sh / akapen.test.sh | なし |
| R-153 | `focus: false` (チャット欄) と、Mac 本体のブラウザでない要求 (Host が 127.0.0.1 / localhost でない、または x-forwarded-* がある) では端末タブへ切り替えない。切り替えの失敗は log だけ | server.ts `send` / core.ts `isLocalRequest` / docs/dev-notes.md:11 | 送信 | akapen.test.sh | なし |
| R-154 | `reset: true` (数字キー) の時は、本文の前に Ctrl+U + Backspace を 1 回送って入力欄を空にする。チャット欄・赤ペンでは消さない | server.ts `send` / place-herdr.ts `HERDR_KEYS` | 送信 | akapen.test.sh | なし |
| R-155 | 送るたびに、どの行からどの pane / 端末へ送ったかを `state/send.jsonl` に 1 行残す (切り詰めない) | server.ts `send` | 送信 | enter-confirm.test.sh | 1 送信 約 300 バイトで年に数十 MB と注釈にある |
| R-156 | 画像は 1 枚ずつクリップボードに載せて Ctrl+V を送り、入力欄の `[Image #N]` が増えるのを待ってから本文を打つ。画面に出なければ 502 で本文も送らない。動画・PDF・大きい画像はクリップボードに載せず、パスを本文の末尾に 1 行ずつ足す。文字のクリップボードは送った後に元へ戻す。写真つきの送信は 1 件ずつ順に貼り、待つ間に端末の会話が替わったと分かれば 409 で打たない (読めない時は送る)。クリップボードの命令は 10 秒返らなければ止める | terminal.ts `attachImages`・`CLIP_TIMEOUT_MS` / server.ts `send` (`clips`・`files`) / docs/dev-notes.md:12 | 送信 | akapen.test.sh / photo-queue.test.sh | なし |
| R-157 | `/paste` は png・jpeg・gif・mp4・mov・webm・pdf を 1 B〜120 MB で受けて `state/paste/` に置く (webp と文字は 415)。長い辺が 2000px を超える画像は 2000px に縮める | server.ts `PASTE_EXT` / server.ts `PASTE_MAX` / server.ts `MAX_EDGE` | 送信 | akapen.test.sh / pin-attach.test.sh | 開発メモは png / jpeg / gif・20 MB のまま。気づき K-01 |
| R-158 | 段落ピンのひとことに付けた写真は `images` に入れず、本文のそのピンの行の直下に `  📎 <絶対パス>` の行で送る。全体のひとことの写真は `images` に入れる | ui/redpen.js `message` / test/pin-attach.test.sh の冒頭『段落ピンのひとことに写真を添付する試験』 / docs/dev-notes.md:10 / test/pin-attach.test.sh の冒頭『旧版で FAIL を見る』 (対照は 436f508) | 送信 | pin-attach.test.sh / mobile-dock.test.sh | なし |
| R-159 | 許可 (`/approve`) は、id が今の許可待ちと合う時だけ `1` を 1 回送り、Enter は送らない。id が違う・30 分を過ぎた時は 409 で何も送らない。許可待ちの記録は消さない (PostToolUse の hook が消す)。Rex の会話は、今の会話・許可待ち・画面に出ている中身が記録と同じ時だけ送り、合わない・読めない時は 409 で何も送らない。Rex の質問・計画の承認の記録には 409 で何も送らない (回答ボタンで答える、R-206) | server.ts `approve` / server.ts `APPROVE_KEY` / place-rex.ts `rexAsks`・`rex.approve` | 送信 | akapen.test.sh / rex-send.test.sh / rex-ask.test.sh | なし |
| R-206 | 回答ボタン (`POST /answer`、本文 `{session, id, n, choices}`) は、Origin が ORIGINS の外なら 403、形の外は 400。記録の id と会話・質問の問いと選択肢 (計画の承認は画面から読んだ選択肢)・Rex の今の会話と待ち・画面のダイアログの問いと選択肢が全部同じで、カーソルが自由に書く行に無い時だけ、番号 n を 1 字送り、Enter は送らない (記録は消さない)。違う時は 409『Rex 側の質問が変わりました。Rex の画面で回答してください』、rex か画面が読めない時は 409『unverified: Rex の画面が読めない。Rex の画面で回答してください』で、何も送らない | place-rex.ts `rexAnswer`・`rex.route`, screen.ts `rexAskOnScreen` | 送信 | rex-ask.test.sh / rex-ask-ui.test.sh | なし |
| R-160 | 送り先を Bot にしていても、y キーで端末の許可待ちを許可できる | ui/list.js の keydown の `KeyY` | 送信 | bot-chips.test.sh / akapen.test.sh | なし |
| R-161 | herdr の pane の行へは pane 宛てに 存在確認 → 本文 → 入力欄を読む → Enter と送り、Orca には本文を渡さない (Orca のタブを前に出す切り替えだけ)。herdr の送信失敗は 502 で Orca に落とさない | server.ts `send` / place-herdr.ts `herdrSend` | 送信 | akapen.test.sh | なし |
| R-162 | 外部ツールの合図 (`POST /ext/deliver`) は、Origin が RMV_EXT_ORIGINS に無ければ本文を読む前に 403 (未設定なら全部 403)。本文は `{sid, ticket}` だけで、ticket は `^\d{8}-\d{6}-\d{6}$`。違えば 400 | server.ts `extDeliver` / core.ts `EXT_ORIGINS` / docs/dev-notes.md:8 | 送信 | ext-deliver.test.sh | なし |
| R-163 | 合図の宛先の会話が今の会話でない (後から別の会話・`/clear`・`/resume`) 時は 409 `stale`、pid ごとの記録で確かめられない時は 409 `unverified` (fail closed)、許可待ち・blocked・waiting の時は 409 `permission pending`、入力欄に書きかけがある時は 409 `draft`、欄が読めない時は 409 `unverified`。どれも端末に何も打たない。Rex の会話も同じ語で断る (会話と待ちは `rexCheck`、書きかけは `extCheck`) | server.ts `extCheck` / place-rex.ts `rexCheck` | 送信 | ext-deliver.test.sh / rex-send.test.sh | なし |
| R-164 | 合図は `/send` に `focus: false, reset: false` で渡して端末の解決ごと使い回すが、同じ cwd の別の Claude 端末への差し替えはさせない (`exact`)。閉じた端末の会話は 409 | server.ts `extDeliver` / place-orca.ts `resolveTerminal` | 送信 | ext-deliver.test.sh | なし |
| R-166 | Codex の返事の行への送信は `codex queue --thread <記録の会話 UUID> --message=<本文>` に積み、端末には打たない。会話 ID が UUID でない時 409、画像付き・reset 付きは 400 (画面は Codex の行のクイックボタンに reset を付けない)、モデル切り替え・外部の合図は 409、Codex の側で archived の会話は 409『この Codex の会話は終わっています。/exit で行を閉じられます』、ほかの失敗は 502 で再送しない | peer-codex.ts `codexQueue` / ui/chat.js `sendText` | 送信 | codex-queue.test.sh / codex-chat.test.sh / codex-close.test.sh | なし |
| R-207 | Codex の返事の行への `/exit` (ボタン・打った字。前後の空白は無視) は Codex に何も送らず、記録の session_id で引いたその会話の一番新しい返事の name を `state/codex-closed.json` に書き (1 本ずつ・別名に書いて置き換えてからメモリへ。書けなければ 500 で閉じない)、200 `via: closed` を返す。その name 以下の返事の行は `can.alive` が真 (終わった行) になり、新しい返事が来ると戻る。また、同じ session_id の Codex の返事のうち、読めた最新の `ts` から 24 時間以上たつと、印を書かずにその会話の返事の全行を `closed` にする。新しい返事で時間の判定は解除される。herdr のペインの行には適用しない。アーカイブ済みの会話は優先して `closed` と `archived` を付ける。画像付きの `/exit` は 400・会話 ID が UUID でない時 409・合わない livePane は 409 で、どれも印を書かない。herdr の pane の行への `/exit` は 400 で閉じない。画面のクイックボタンは Codex の行では `/` で始まらない字と返事の行の `/exit` だけ押せる。pane で動く会話の行 (選んだまま pane にまとめた返事の行も) では `/exit` をボタンも打った字も送らない | peer-codex.ts `closeCodexRow` / peer-codex.ts `closedOf` / ui/chat.js `quickOn` | 送信 | codex-close.test.sh / codex-chat.test.sh / herdr-codex-one-row.test.sh / codex-bot-idle.test.sh | なし |
| R-167 | Codex の pane (herdr) への送信は、コマンドを除く 16,000 字以内の 1 行だけ。pane が作業中・入れ替わり・書きかけ・欄が読めない・同じ pane へ送信中の時は 409、名前での当てずっぽうはしない (404) | peer-codex.ts `sendCodexPane` | 送信 | herdr-codex-panes.test.sh | なし |
| R-168 | Bot の行への送信は Orca の Bot 宛てに本文と添付パスを標準入力で渡し、`--from rmv` を付け ORCA_* を渡さない。終了コード 1 は 502、30 秒の時間切れは 504 で、再送しない | peer-orca-bot.ts `botSend` | 送信 | orca-bot.test.sh | なし |
| R-169 | 窓口役の Bot の仮の行への送信は、その場で会話を引き直し、見せた宛先と違えば 409 (見せた会話から rmv が新しい会話へ移し、移した先が一番新しい間は送る。R-205)、Orca が答えなければ 502 で送らない。`home` は `--chat` なしで送る | peer-orca-bot.ts `mainBotSlotSend` / docs/dev-notes.md:20 | 送信 | mainbot-slot.test.sh / bot-cold-chat.test.sh | なし |
| R-205 | 窓口役の Bot の返事の行と仮の行からの送信は、送り先の会話の `lastActivityAt` から 55 分を超えていれば (キャッシュが切れる 1 時間の安全側) `--chat new` で新しい会話を開いて送る。返事の行から移す時は文の後ろに元の返事の置き場の案内を 1 行足す。開いた会話は送信の messageId を inbox の宛先で引いて起動中だけ覚え、同じ元からの次の送信はそこへ続ける (元の会話が 55 分以内に戻っていれば元へ送る。返事の行から開いた会話へ回す時も案内を付ける)。一覧が読めない・会話が一覧に無い・Look around の返事を Home へ回す時は今までどおり。新しい会話を開けない (終了コード 0 以外) 時は案内なしで元の会話へ送り、時間切れ (504) は送り直さない。題の無い Codex Bot の記録は、Codex の会話一覧に同じ会話 ID と題 Look around の行が 1 つでもあれば Home への送り先判定に使う。窓口役でない Bot の行は Look around 以外では一覧を読まない。仮の行の本文も、55 分を超えている時は『新しい会話に届きます』と書く | peer-orca-bot.ts `coldSend` / peer-orca-bot.ts `openedChat` / peer-orca-bot.ts `botRowSend` / peer-orca-bot.ts `mainBotSlotBody` | 送信 | bot-cold-chat.test.sh / mainbot-slot.test.sh / orca-bot.test.sh | 開いた会話の覚えは起動し直すと消え、1 本余分に開くことがある |
| R-170 | 汎用の口の相手は、合言葉が合う時だけ `POST /peer/<名前>/reply` で返事を受け (同じ id の再送は増やさない、上限超えは 413)、その行への送信は設定のコマンドに argv と標準入力で渡す。時間切れは 504、設定から外した相手は 409。合言葉はログ・履歴に出さない | peer-generic.ts `peerReply` / peer-generic.ts `peerSend` | 送信 | generic-peer.test.sh | なし |
| R-171 | 送信欄のモデル・エフォートのプルダウンは `/send` でなく `/switch` に送る。Claude Code の会話は端末へ `/model <値>` `/effort <値>` + Enter を打ち、herdr の pane で動く Codex の行は `/model <値> --reasoning=<今のエフォート>`、エフォートだけ変える時は `/model --reasoning=<値>` を 1 行打つ | server.ts `switchTo` / peer-codex.ts `codexSwitch` | 送信 | akapen.test.sh / codex-switch.test.sh | なし |
| R-172 | サイドチャットは herdr と Rex を合わせて上限 15 本まで。数えるのは Claude が動いているか残りうるサイドチャット (起動中・動いている・閉じている途中・起動に失敗) で、止まったサイドチャット (rmv が自動で止めた物も。R-204) は数えない (端末で /clear・/resume して別の会話に替わったサイドチャットは、Claude が動いたままなので × まで数える。人が端末でサイドチャットの pane を別の tab へ移した時と、Claude を終えた後に同じ tab で起こし直した時は、Claude が残っていても数えない)。上限に届いている時は、断る前に全部のサイドチャットを照らし直す。断る文は server の定数 1 つ (`SIDE_FULL`) で、画面はそれをそのまま出す。画面の注意書きと一覧 (数えているサイドチャットだけ) は、＋ かサイドボタンを上限で断られた時だけ出し (サイドボタンで断られて画面の中に見えない時は、その 1 回だけ本文エリアを先頭へ戻す)、もう一度 ＋ (Rex の会話では閉じずに開くのを試す)・『閉じる』・別の返事へ移る・空きができる、のどれかで消す。`claude --resume <親> --fork-session` を、親が herdr の会話なら親の pane の workspace に作る tab で、Rex の会話ならサイドチャット専用の session `rmv-side` に作るタブで開く (見ている画面は替えない。Rex が止まっていれば理由を返し、herdr には開かない)。Rex のサイドチャットに打つのは、入力待ちで、会話がサイドチャットのもので、入力欄が読める時だけ (それ以外は列に残す)。起動中・別の親の番号・pane の中が別の会話・端末が替わったサイドチャットには送らない。閉じる時は live なら `/exit` を打って tab を閉じ (herdr で打つのは入力待ちの時だけで、作業中なら打たずに tab を閉じる。Rex は入力待ちで欄が空の時だけ打ち、block を閉じて、空になった `rmv-side` も消す)、許可待ち・失敗・別の会話のサイドチャットには何も打たない。Hand off Main の後に自動で閉じる時 (R-203) も同じ処理を通る。使っていないサイドチャットを自動で止める時 (R-204) は別の処理で、Claude が居なくなったのを見てから場所を閉じる | server.ts `sideAsk` / server.ts `counted` / server.ts `sideSend` / server.ts `sideClose` / server.ts `closeBranch` / ui/redpen.js `sideRefused` | 送信 | side-tabs.test.sh / side-tabs-server.test.sh | なし |
| R-173 | 終了した Orca 端末の行 (端末なし) への送信は 409 で、Orca を呼ばない。Orca が失敗したら 502 で切り替えも呼ばない | server.ts `send` | 送信 | akapen.test.sh | なし |
| R-174 | 返事中のファイル (`/file`) は root (利用者のホーム・一時領域) の下の画像・動画・音声・html・pdf・txt・json だけ出し、他は 403。画面に出した文に出ていないパスは 404。html はスクリプトだけ許すサンドボックスで返す | server.ts `file`・`inReplies` / docs/dev-notes.md:8 | 送信 | akapen.test.sh / file-roots.test.sh | なし |
| R-175 | 返事中のパスを開く (`POST /open`) は、reveal なら root の下を拡張子不問で Finder に出す。reveal 無しは、実行されうるテキスト (実行ビット・`#!`・実行の拡張子) をエディタで開くだけにし、書類の拡張子と NUL の無いテキストは既定のアプリで開く。NUL を含む物・ディレクトリ・root の外は 403 | server.ts `open` / server.ts `DEFAULT_APP_EXT` | 送信 | akapen.test.sh | 開発メモの一覧 (`.csv` `.md` を含む書類の拡張子だけ) と違う。気づき K-02 |
| R-176 | 赤ペンの写真は、ピンと全体で合わせて 10 枚まで。11 枚目は断る | ui/chat.js `NOTE_IMGS_MAX` / docs/dev-notes.md:10 | 送信 | pin-attach.test.sh | なし |
| R-177 | 入力欄で Cmd+Enter (Ctrl+Enter) を押すと送信する。変換中は送らない。サイドの中の Cmd+Enter (Ctrl+Enter) は、焦点が欄でもボタンでも、変換中でも、送る物が無くても外へ流さず本筋の『送信』を押さない。サイドへ送るのは焦点がサイドの欄か青い札のひとこと欄で、変換中でない時だけ。サイドの『送信』のボタン・送れなかった『Hand off Main』・『＋』・カードの 💬 (ひとことあり) の直後は 1 回だけ止めて知らせる (R-202)。押しっぱなしの繰り返しでは本筋の『送信』を押さない | ui/list.js の keydown の `ev.key === "Enter"` / ui/redpen.js `spanel` の keydown / docs/dev-notes.md:32 | 送信 | codex-chat.test.sh / side-tabs.test.sh | なし |
| R-178 | Orca・herdr の外で出た返事 (端末も Bot も Codex も無い行) は送れないとし、送信の説明に『この返事は Orca / herdr の外で出たので送れません。』と出す。server も端末の無い行への送信は 409 | ui/redpen.js `renderTray` (`send.title`) / docs/dev-notes.md:32 | 送信 | akapen.test.sh / look-frame-check.py `send_status` | なし |
| R-201 | サイドの欄の『Hand off Main』は、青い札の行・💬 の引用の札の 2 行・欄の文 (『送信』と同じ並び) とサイドの最後の返事の全文 (切らない) を、枝を起こした本筋の返事の行 (`reply`。その行が記録から落ちていれば、同じ元の会話の一番新しい返事の行 = GET /side の `to`) へ `/send` (`focus: false`) で送り、送れたらメインのタブへ移る (サイドは、元の会話に読まれてから閉じる。R-203)。送れた青い札と引用の札は消す。欄が空でもサイドに返事が 1 つあれば押せ、その時は頭の行と最後の返事だけを空行なしで送る。返事がまだ無い枝で欄の文・引用の札・青い札のどれも無ければ押せない。欄の全体が『handoff main』だけ (空白・ハイフン・中黒・大文字小文字を無視し、『ハンドオフメイン』も含む。後ろに文が続く形は含まない) で『送信』か Cmd+Enter (Ctrl+Enter) を押すと、語は送らず欄が空で『Hand off Main』を押したのと同じにし、押せない枝ならどこにも送らず欄の字を残して理由を出す。送れなければ移らず欄の文を残して理由を出し、ボタンで押した時は直後の Cmd+Enter を 1 回だけ止める (R-202) | ui/redpen.js `sideHandoff` / ui/redpen.js `sideHandWord` / ui/redpen.js `SIDE_HANDOFF` | 送信 | side-tabs.test.sh | なし |
| R-202 | サイドの返事の行 (本筋と同じ錨) と『決めること』の札 (絵の組の頭の写しを含む) は、押すとその枝の欄の上に青い札を積む。札は『時刻 の返事の 錨「行の頭 30 字」→ 選んだ札 ひとこと』の 1 行で送り、『送信』ではその枝へ (札の行 → 引用の札 → 欄の字)、『Hand off Main』では本筋へ届く。札は枝 (`親:番号@made`) ごとに sessionStorage `rmx.side.pins` に持ち、読み直しで戻り、タブの × で閉じた枝・一覧から消えた枝の札は捨てる。同じ行をもう一度押すと、ひとことも選んだ札も無ければ外し、あれば札の欄に焦点。同じ問いの別の札は置き換え、同じ札は選びだけ外す。札を押しても欄の字と焦点は変わらない。焦点のある札の欄が消えた時 (送れた・空で Esc) と、字か選んだ札のある札の欄で Esc を押した時 (札は残す) は、焦点をサイドの欄へ移す (body に落とすと次の Cmd+Enter が本筋の『送信』を押す)。送っている間に別の所へ移した焦点は動かさない。『送信』のボタンで送った時は、↑↓・←→・y がすぐ効くように焦点をどの欄にも移さない。代わりに、ほかのキー (修飾キーだけは除く) かクリックが来るまでの Cmd+Enter は、本筋に送れる下書きがあれば 1 回だけ止めてサイドの知らせの行に出し、もう一度押すと送る (送っている間・送れなかった時も同じ)。『Hand off Main』のボタン (送れた後は除く)・『＋』・カードの 💬 (ひとことあり) の後も、焦点を動かさずに同じ止め方をする (返事を待つ間・断られた時も同じ)。この 3 つの知らせは、サイドの知らせの行・タブの列の下・本筋の『送信』の横の順で、画面の中に見える最初の所に出す。サイドのタブを見ていてどこも見えない時だけ、ページを先頭へ戻してタブの列の下に出す。送っている間に書き換えた札は残す。同じ分に別の返事があれば時刻は秒まで出す。画像を押しても札はできない。『＋ ひとこと』は出さない。`/side/send` には枝の made を付け、閉じて同じ番号で開き直された枝には送らない (409、札は残る) | ui/redpen.js `sidePinRow` / ui/redpen.js `sidePickChoice` / ui/redpen.js `sideSend` / ui/redpen.js `sideHold` / ui/redpen.js `pinLine` / server.ts `sideSend` | 画面 | side-tabs.test.sh | なし |
| R-203 | Hand off Main で送った文が元の会話に読まれたら、そのサイドチャットを自動で閉じる。server が端末に打った文そのものの値と打つ前の時刻を `side.json` の `hand` に控え、2 秒ごとに元の会話の記録 (`<sid>.jsonl`) の控えた所より後ろを見る。読まれたと数えるのは、時刻が控えより後で、空白と `pasted_content` のタグを除いて文が同じ、`type: user` の文だけの行か `queued_command` (`commandMode: prompt`) の行だけ。`enqueue`・`remove`・`dequeue`・`popAll` は数えない。2 回以上送った時は全部が読まれるまで、送る文が列に残る時は空になるまで閉じない。待つ間はサイドチャットタブを点線の枠と『待ち』にし、時間切れは無い (× はいつでも押せる)。画面を閉じていても、rmv を起動し直しても続く。取りやめるのは、待つ間にそのサイドチャットへ新しい文を送った時 (『送信』・文つきのサイドボタン・『もう一度送る』) と、サイドチャットの端末で人が直に文を送った時と、2 回目の Hand off Main が送れなかった時と、書きかけ・引用行・青行メモがある時・見ているサイドチャットの中 (欄でもボタンでも。サイドチャットタブは含まない) に焦点がある時で、もう一度 Hand off Main で送れればまた待つ。Hand off Main を送る間に書き足した時は、送れた時に見ている会話がどれでも取りやめる (この知らせが届くように、打ち終えてから約 2 秒は閉じない)。端末で直に送った文は、閉じる直前にサイドチャット自身の記録 (`<sid>.jsonl`) の、最後の Hand off Main より後の行で見分け、自動の知らせ・圧縮の要約・rmv が queue から打った文・それより前に待ちに入っていた文は数えない (待ちの文は、どの待ちの文とも違う `type: user` の行が来たら忘れ、その後の同じ文は新しい文に数える)。最後の Hand off Main より後の控えが `state/prompt` にあるのに記録の行がまだ無い間 (行は hook が終わってから載る) は、決めずに待つ。ボタンの焦点も数えるのは、焦点を持ったまま閉じると続けた Cmd+Enter が元の会話の下書きを送るため。送れなかった文・入力欄に残った文・記録のファイルが見つからない時・サイドチャットの端末で人が別の会話を開いている時・動いているサイドチャットの端末の入力欄に書きかけがあるか欄が読めない時は閉じない | server.ts `handMark` / server.ts `handRows` / server.ts `handRead` / server.ts `handWaiting` / server.ts `handTyped` / server.ts `waitHand` / server.ts `closeBranch` / server.ts `sideKeep` / ui/redpen.js `sideKeep` / ui/redpen.js `sideHandoff` | 送信 | side-tabs-server.test.sh / side-tabs.test.sh | なし |
| R-204 | 消し忘れたサイドチャットを server が自動で止め、上限の枠 (R-172) を 1 つ空ける。止めるのは 2 つだけ: 6 時間触っていない物 (`SIDE_IDLE_MS`) と、元の会話が居なくなった物 (終わった・/clear や /resume で別の会話に替わった)。『触った』は、サイドチャットタブを押した・サイドチャットの中を押した・字を打った (`POST /side/used`、1 本につき 1 分に 1 回まで)・＋ とサイドボタン・文を送った時と、Claude の様子が変わった時。出したまま置いてあるだけは数えない。1 分ごとに見て、10 回続けてそう見えた物だけを止める (rmv を起こし直した時・Mac が眠っていた時・見回りに失敗した時は 0 から数え直す)。元の会話が居るかは Claude Code の pid の記録だけで決め、前に 1 度見えた物が居なくなった時だけ数える (rmv の記録や herdr・Rex の一覧では決めない。別の置き場で動く Claude が 1 つでもあれば決めない)。止める直前に全部を読み直し、次のどれかなら止めない: 入力待ちでない (作業中・許可待ち・裏のコマンドが動いている・知らない様子) / 送る文が溜まっている / 端末の入力欄に書きかけがある / 起こして 30 秒以内に見えた会話と今の会話が違う (控えの無い、この版より前に開いた物も) / herdr の tab に pane が 2 つ以上ある / Hand off Main の文が読まれるのを待っている (6 時間の方だけ) / どれか 1 つでも読めない。止め方は、やりとりの新しい 10 件を `state/side-kept/` に写し、`/exit` を打ち、Claude が居なくなったのを見てから場所を閉じる。`/exit` が効かなければ動いているままにし、場所も閉じない。止めた物は『止まった』が付いて理由が読め、やりとりも Hand off Main も使え、サイド入力欄の書きかけ・引用行・青行メモは残る。サイドチャットタブと写しが消えるのは × を押した時 (と Hand off Main が読まれた時) だけ。画面を開いていなくても止める。開いている画面は、動いているサイドチャットがある間 60 秒に 1 回読み直す | server.ts `sideWatch` / server.ts `sideLook` / server.ts `stopWhy` / server.ts `autoStop` / server.ts `autoClose` / server.ts `keepTalk` / server.ts `learnOwn` / server.ts `sideUsed` / peer-claude.ts `parentSeen` / peer-claude.ts `claudeElsewhere` / place-herdr.ts `sideRecord` / ui/redpen.js `sideUsed` | 送信 | side-tabs-server.test.sh / side-tabs.test.sh | なし |

## 6. その他

### 6-1. 記録 (hook が書く物)

hook の記録は 6 つの層のどれにも入りきらないので、ここに置く (段 2 の『出来事の記録』の前身)。

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-180 | Stop の hook は、最後の返事を `state/latest.html`・`state/latest.json`・`state/history/<ts>-<sid8>.md` (+ `.json`) に書く。meta は `cwd` `session_id` `ts` `terminal` (Orca 外なら null)、herdr 配下なら `herdr_pane` `herdr_socket` `herdr_label` `herdr_tab` も | hooks/stop-to-fragment.py `main` / docs/dev-notes.md:7 | その他 | akapen.test.sh / hide-foyer.test.sh | なし |
| R-181 | Orca の端末も herdr の pane も無い返事は記録しない (Bot・Codex を除く) | hooks/stop-to-fragment.py `main` | その他 | akapen.test.sh | なし |
| R-182 | 対話でないセッション (entrypoint が sdk-cli、親が `claude -p` / `--print`) の返事・依頼・許可待ちは記録しない。entrypoint が無い・知らない値なら記録する (fail open)。bg の対話セッションは sdk-cli を継いでいても記録する | hooks/stop-to-fragment.py `is_interactive` / hooks/stop-to-fragment.py `parent_claude_args` | その他 | akapen.test.sh | なし |
| R-183 | background セッションの記録は、bg 側の jobId と同じ parkedJobId を持つ対話プロセスの端末 handle と pane に付け替える。相手が居ない・終了済み・claude でない・記録が読めない時は自分の環境の値のまま | hooks/stop-to-fragment.py `terminal_ids` / docs/dev-notes.md:7 | その他 | akapen.test.sh | Claude Code の非公開の形式に頼る (開発メモ) |
| R-184 | 履歴は Bot 以外を直近 200 件、Bot を直近 100 件残し、100 件の外でも Bot ごと (汎用の口の相手ごと) に新しい 5 件を残す。見分けの無い記録はその 5 件に数えない | hooks/stop-to-fragment.py `KEEP` / hooks/stop-to-fragment.py `prune` / docs/dev-notes.md:7 | その他 | orca-bot.test.sh / akapen.test.sh | なし |
| R-185 | SubagentStop の返事は history にだけ書き (latest は本体の返事のまま)、meta に `agent: {type, id}` を足し、本文は先頭 4000 字 + (以下略)。agent_type が空の物は書かない。一時 worktree の cwd は親の repo に寄せる | hooks/stop-to-fragment.py `AGENT_MAX` / hooks/stop-to-fragment.py `main` (返事を親の repo に寄せる所の `harness-)?worktrees`) / docs/dev-notes.md:16 | その他 | akapen.test.sh | なし |
| R-186 | 依頼の hook は依頼文を `state/prompt/<session>.json` に 10 万字まで書き、返事に載せたら消す。自動の通知 (task-notification・system-reminder・SYSTEM NOTIFICATION・agent-message) は記録せず、貼り付けの目印タグは外す | hooks/prompt-state.py `PROMPT_MAX` / hooks/prompt-state.py `AUTO_MARKERS` / hooks/prompt-state.py `main` (`pasted_content` のタグを外す所) | その他 | akapen.test.sh | なし |
| R-187 | 起動 (startup) の hook は待機中 (依頼が空・cwd と端末付き) を置き、resume・clear・compact・非対話・Orca 外では置かない。古い待機中は起動時に掃除する | hooks/session-wait.py `main` / hooks/session-wait.py `prune` | その他 | akapen.test.sh | なし |
| R-188 | 許可の hook は PermissionRequest で `state/perm/<session>.json` に tool・detail・id (8 桁 hex) を書き、待っていた本人の PostToolUse・UserPromptSubmit で消す。並走する別の subagent の PostToolUse・本体の Stop では消さない | hooks/perm-state.py `main` | その他 | akapen.test.sh | なし |
| R-189 | 許可待ちの知らせは、`state/perm-notify` (1 行目 = コマンド) がある時だけ、設定の permNotifyLabels にある名前 (herdr は pane 名、Rex は session 名かタブ名) の画面の許可待ちの文面をそのコマンドに渡す。permNotifyLabels を書いていなければ herdr の pane と Rex の block の許可待ち全部。Rex の名前が取れない時は、一覧があれば送らず、無ければ block で送る。Orca の端末の許可待ちは送らない。送り終わりは待たない | hooks/perm-state.py `notify_labels` / hooks/perm-state.py `notify`・`rex_names` | その他 | perm-notify.test.sh | herdr の試験は『permNotifyLabels を書いていない時は全部』を見ていない (Rex は見ている) |
| R-190 | Stop の background_tasks に running がある時だけ `state/bg/<key>.json` に running の物を置き、全部終わると消す | hooks/stop-to-fragment.py `bg_state` | その他 | bg-wait.test.sh | なし |
| R-191 | 返事の記録に会話の題名 (手で付けた題名が先、空にしたら自動の題名、改行は空白、絵文字の片割れは落とす) を残す。subagent と Codex の記録には付けない | hooks/stop-to-fragment.py `session_title` | その他 | topic-band.test.sh | なし |
| R-192 | Bot の返事は Bot の条件を満たす時だけ `-bot.md` で記録し (cd 後も宛先を残す)、返事が `NO_REPLY` なら記録せず依頼文を消す。Bot の依頼の記録にも返事と同じ Bot の印を書く | hooks/stop-to-fragment.py `orca_bot` / hooks/stop-to-fragment.py `main` (`NO_REPLY`) | その他 | orca-bot.test.sh | なし |
| R-193 | Codex の hook は対話の返事だけを (Orca の Bot が companion で呼んだ会話は除く)、端末なし・session_id = 会話 UUID で記録し、Claude の latest は変えない。通常は `agent_kind: codex`。Orca の Bot 自身の返事は末尾 `-bot.md` で `orca_bot` を付け、`agent_kind` と `session_title` は付けない。Bot の返事の最後の空でない行が `NO_REPLY` なら `reply-none` の出来事だけを残す。同時刻・同じ UUID の先頭でも失わない | hooks/codex-stop.py `interactive` / hooks/codex-stop.py `main` | その他 | codex-queue.test.sh / codex-bot-idle.test.sh | なし |

### 6-2. server の動かし方・ほかの口

| ID | 規則 | 出どころ | 層 | 試験 | 気づき |
|---|---|---|---|---|---|
| R-195 | 常駐の server は、読み込んだコードが main の commit で変わったら自分で終わり (常駐の仕組みが起こし直す)、新しい中身で起きる。README だけの変更・commit 前の書きかけ・別の枝では起き直さない。更新時刻が未来のファイルがあっても繰り返さない | server.ts `watch` | その他 | self-restart.test.sh | なし |
| R-196 | 終わると決めた後の書く要求は 503 `restarting` を返し、処理中の送信は最後まで返してから終わる | server.ts `countPosts` (`leaving`) | その他 | self-restart.test.sh | なし |
| R-197 | 常駐の入れ直しは、旧い job を退役させてから新しい job を登録し直す | launchd/install.sh の `LEGACY_LABEL` の `launchctl bootout` / docs/dev-notes.md:38 | その他 | launchd-install.test.sh | なし |
| R-198 | 読み上げ (`POST /speak`) は Origin を見て、キーが無ければ 503、ローカルの VOICEVOX なら query → synthesis で WAV を返す (つながらなければ 502)。知らない provider は 500 で外に送らない | server.ts `speak` | その他 | akapen.test.sh | なし |
| R-199 | 会話の画像一覧 (`GET /media`) は、その会話の transcript に出る画像・PDF の絶対パスと貼った画像を新しい順・重複なし・実在の物だけ最大 60 件返す | server.ts `media` / docs/dev-notes.md:13 | その他 | akapen.test.sh | なし |
| R-200 | 依存は無し。CDN の版を固定する (marked・mermaid・dompurify) | index.html の `marked@14.1.2` / ui/mermaid.mjs の `mermaid@11.4.1` / docs/dev-notes.md:46 | その他 | rule-gaps.test.ts | 開発メモは marked と mermaid だけを挙げ、dompurify を書いていない。気づき K-06 |

## 規則にしなかった注釈

| 注釈 | 理由 |
|---|---|
| CHANGELOG.md:16 | 版の数字の上げ方 (画面の欄・機能のまとまりが増減する時は真ん中、キーやボタン 1 つ程度と変更・修正は末尾) は出す時の決まりで、コードの入力と出力の規則ではない。作り替えでも版の付け方として残す |

## 規則にしなかった開発メモの行

| 行 | 理由 |
|---|---|
| docs/dev-notes.md:14 / docs/dev-notes.md:41 / docs/dev-notes.md:42 | 試験・確認の流し方 (コマンド) で、入力と出力の規則ではない |
| docs/dev-notes.md:15 / docs/dev-notes.md:22 / docs/dev-notes.md:37 / docs/dev-notes.md:39 / docs/dev-notes.md:40 | hook の配線・手での起動・常駐の load / unload / 再起動の手順。常駐の入れ直しだけ R-197 にした |
| docs/dev-notes.md:6 / docs/dev-notes.md:45 | 空行 |

## 規則に結ばない試験

なし (41 本とも、どれかの規則の『試験』の列に載せた)。

## 気づき

| ID | 気づき | 関係する規則 |
|---|---|---|
| K-01 | 開発メモの `/paste` は『png / jpeg / gif、20 MB まで』のまま。コードは mp4・mov・webm・pdf も受け、上限は 120 MB (クリップボードに載せる上限が別に 20 MB)。コードに合わせて規則を書いた | R-157 |
| K-02 | 開発メモの `/open` は『-R 無しは `.code-workspace` `.xlsx` … `.csv` `.md` だけ』と書くが、コードは書類の拡張子 (code-workspace xmind xlsx docx pptx) と NUL の無いテキスト全部を既定のアプリで開き、実行されうるテキストはエディタで開く。コードに合わせた | R-175 |
| K-03 | test/bg-blink.test.sh の頭の注釈は裏で待ちを『黄のリング』と書くが、コードと開発メモは青のリング (2026-11-26 に色を変えた)。試験の中身は色を見ていない | R-041 |
| K-04 | 1 列のひとこと欄は、注釈 (ui/mobile.css の『ひとこと + 📎 + 送信』) と試験の注釈 (test/mobile-dock.test.sh『案 A (2026-11-27 user 採用)』) が『ひとこと + 📎 + 送信』、試験の確かめ (test/mobile-dock.test.sh『段の本文の末尾にひとこと欄と 📎 が出て焦点が入る』) が『送信は無い、送信は一番下の全体だけ』。今の確かめとコード (ui/redpen.js `pinNode` の欄・📎・× だけ) は後者 | R-099 |
| K-05 | 開発メモの `/now` の文脈の上限は『`[1m]` なら 100 万、それ以外は 20 万の推定』だけ。コードと試験は state/ctx の size と statusline の記録を先に見る。2026-12-08 に決め方を直した時に開発メモも合わせた (解消) | R-139 |
| K-06 | 開発メモは CDN の固定を marked と mermaid だけ挙げるが、コードは dompurify も CDN で固定して読む | R-200 |
| K-07 | 行の目印の式 (session_key / sessionKey) と設定の型の確かめ (config_ok / parseConfig) が、hook (Python) と server (TypeScript) に 2 つずつある。どちらも注釈で『片方だけ直さない』と縛っている。段 2 の記録の形を決める時に 1 か所にできる | R-001 / R-189 |
| K-08 | 生死 (live) は table.ts `buildTable` の中で、作る時の判定のあと R-006 → R-007 → R-008 → R-009 の順に何度も上書きされる。順に依存していて、1 本の関数にする時はこの順を試験で固定したい | R-006〜R-010 |
| K-09 | 締めの読み取り (`endOf`) は server、状態 1 語の決め方 (`stOf`) は画面にある。同じ『待ち』の規則が server と画面に分かれており、`/sessions` を読む外部ツールは画面と同じ状態を受け取れない | R-034〜R-037 |
| K-10 | 画面の規則のいくつかは、akapen.test.sh の『index.html にその処理がある』という文字列の検査でしか見ていない (待機中の表示・読み上げボタン・y キー・終了した端末の固定外し・案表の採用の廃止 など)。動きは確かめていない | R-057 / R-114 / R-160 |
| K-11 | 試験の無い規則は 7 個 (R-044・R-047・R-066・R-069・R-079・R-080・R-081)。いずれも画面の層で、試験の欄が『なし』で始まる | 各行 |
| K-12 | 外部ツール向けの口 (`/sessions`・`/ext/deliver`) と画面向けの口 (`/history`) で、出す行・出さない行 (知らせ・窓口役の仮の行・枝・Codex の記録・作業役) の決まりが行ごとに散っている | R-021 / R-022 / R-024 / R-028 / R-031 |

## fix の commit 120 件の仕分け

材料: 題が `fix` で始まる commit 120 件 (2026-09-29〜2026-11-30)。題・本文・触ったファイルと関数で仕分けた。1 件に 1 分類・1 層 (主な方)。

### 1. 手分けの表

| 分類 | 略 | 件数 | 前の概数 | 例 |
|---|---|---|---|---|
| 画面が別の幅・拡大率・ブラウザ・状態で崩れた | 崩れ | 21 | 約 25 | 7bb2d6b, 6203894, 6ba0cc4 |
| どの会話か・生死・一覧の行の取り違え | 取り違え | 26 | 約 29 | 0312120, 042e5a2, e009351 |
| 返事の段落や箇条書きの拾い漏れ | 拾い漏れ | 6 | 約 5 | 88edd21, c6b4e68, 08673b7 |
| 位置や大きさの詰め直し | 詰め直し | 21 | 約 24 | a5420d5, cd33d67, b068efa |
| 端末への送信 | 端末送信 | 14 | 約 11 | 9e4ff9a, e6668ff, affb248 |
| その他 | その他 | 32 | 約 26 | 3366f5d, c66cbde, 221e56f |
| 計 | | 120 | | |

分け方の決め (迷った時の倒し方):
- 崩れ: 特定の条件 (拡大率・ブラウザの PC 版サイト表示・閉じた Fold・キーボード・サイドパネル・入力中や読んでいる途中) で起きた物。普段の状態での置き直しは詰め直し
- 狭い幅の物は、壊れていた (全幅にならない・キーが折れる) なら崩れ、並べ替えなら詰め直し
- 拾い漏れには、段落・箇条書きに加えて、返事の中の表 (5fe5dc6) と空白入りのパス (6db5c86) も入れた
- 兄弟の組は同じ分類にそろえた: 新着とスクロール 4 件 → 崩れ / 作業中の印の回り方 4 件 → その他 / モデル・context の表示 5 件 → その他 / ＋ 新規と分割 4 件 → その他
- 送り先を取り違えて送った物 (f1ca399, e6668ff) は端末送信に入れた。一覧の上の生死の取り違えは取り違え

層の決め:
- 会話の表 = hook の記録と、server が一覧 (history) を作る所 (生死・メイン / ワーカーの振り分け・許可待ちの載せ方)
- 画面 = index.html の並び・見た目・操作・状態の印
- つなぎ役 = 端末 (herdr・Orca・Bot) を見つける・状態を読む (モデル・context 上限を含む)・新しい pane を開く
- 送信 = 本文・画像・合図を端末へ届ける (send、ext の受け口、貼り付け)
- 返事の読み取り = 画面が返事の Markdown を段落・箇条書き・表・パスに分けて拾う所
- その他 = 常駐・launchd・Float・アイコン・読み上げ・ファイルを開く
- 層は当時の役で付けた。当時 server.ts にあった herdr の送信・新規 pane は、今は place-herdr.ts にある

分類 × 層:

| 分類 | 会話の表 | 画面 | つなぎ役 | 送信 | 返事の読み取り | その他 | 計 |
|---|---|---|---|---|---|---|---|
| 崩れ |  | 21 |  |  |  |  | 21 |
| 取り違え | 21 | 3 | 2 |  |  |  | 26 |
| 拾い漏れ |  |  |  |  | 6 |  | 6 |
| 詰め直し |  | 21 |  |  |  |  | 21 |
| 端末送信 |  |  |  | 14 |  |  | 14 |
| その他 | 1 | 8 | 8 | 2 |  | 13 | 32 |
| 計 | 22 | 53 | 10 | 16 | 6 | 13 | 120 |

### 2. 全 120 件

| hash | 日付 | 分類 | 層 | 一言 (何が壊れていたか) |
|---|---|---|---|---|
| b3c9d1f | 2026-11-30 | その他 | つなぎ役 | ＋ 新規の一覧に同じフォルダが 2 行 |
| cf43c64 | 2026-11-30 | 取り違え | 会話の表 | 返事 0 件の Bot の札が出ない・間引きで消える |
| 019d048 | 2026-11-26 | 取り違え | 会話の表 | 決めること待ちと作業待ちが同じ印 |
| f54a37e | 2026-11-24 | その他 | その他 | merge 後も常駐 server が古いコードのまま |
| c24082d | 2026-11-24 | 取り違え | 会話の表 | Orca の作業役の会話がメイン側に混ざる |
| 6db5c86 | 2026-11-23 | 拾い漏れ | 返事の読み取り | 空白を含む絶対パスがリンクにならない |
| 4c59e45 | 2026-11-20 | 端末送信 | 送信 | 長い本文で入力欄の上が切れ Enter を確かめず送る |
| 945aaa9 | 2026-11-20 | 取り違え | 会話の表 | 30 分を過ぎた許可待ちが状態一覧から消える |
| c6b4e68 | 2026-11-20 | 拾い漏れ | 返事の読み取り | 空行区切りの段落に赤ペンを付けられない |
| 9e4ff9a | 2026-11-19 | 端末送信 | 送信 | 本文の取り込み前に Enter が届き入力欄に残る |
| f8ece95 | 2026-11-18 | 拾い漏れ | 返事の読み取り | 英字の箇条書きを一項目ずつ選べない |
| a4da93d | 2026-11-16 | 取り違え | 会話の表 | 止めた名前付き session の返事が稼働中のまま |
| 3412044 | 2026-11-16 | その他 | 画面 | 裏のタブで作業中の印が明滅し続ける |
| 7bb2d6b | 2026-11-15 | 崩れ | 画面 | 拡大率 100% 以外で赤ペンカードが行とずれる |
| 14d384a | 2026-11-15 | 詰め直し | 画面 | スマホ送信欄のモデル・エフォートの位置と大きさ |
| de88310 | 2026-11-15 | 崩れ | 画面 | アドレスバーの出入りに下の帯が遅れる |
| 483b8f0 | 2026-11-15 | 崩れ | 画面 | 拡大されたままの画面をピンチで縮められない |
| 667ebde | 2026-11-15 | 崩れ | 画面 | 図を描く途中の入れ物が下の帯を押し上げる |
| 70d4873 | 2026-11-15 | 崩れ | 画面 | PC 版サイト表示で ← → がちらつき拡大される |
| 6203894 | 2026-11-15 | 崩れ | 画面 | ピンチ拡大で下の帯が画面の途中に浮く |
| 5b4633c | 2026-11-15 | 崩れ | 画面 | PC 版サイト表示で字が小さい・📎 が動く |
| 2d6f35b | 2026-11-15 | 崩れ | 画面 | 閉じた Fold を一部ブラウザで開くと 2 列 |
| fffd28e | 2026-11-14 | その他 | 画面 | 作業中の印が遅く、書き直しで巻き戻る |
| e5b9aed | 2026-11-14 | その他 | 画面 | 送信欄で Esc を押しても欄を抜けない |
| 5ae8221 | 2026-11-13 | その他 | 画面 | 作業中の印が止まり動いているか分からない |
| 3366f5d | 2026-11-13 | その他 | 画面 | 印の回転が画面を毎秒 60 回描き直す |
| 628f867 | 2026-11-13 | 詰め直し | 画面 | スマホのモデル略称の [1m] が幅を取る |
| dacd1a2 | 2026-11-13 | 詰め直し | 画面 | スマホ 1 列の最下段が 1 行に収まらない |
| a5420d5 | 2026-11-13 | 詰め直し | 画面 | 帯と送信欄で同じ部品の位置がずれる |
| bb44f4d | 2026-11-13 | 詰め直し | 画面 | 帯の送り先と送信欄の送り先の幅・位置が違う |
| 8b3e489 | 2026-11-13 | 詰め直し | 画面 | 一覧を開くと ☰ の位置が変わる |
| 3df14b0 | 2026-11-13 | 詰め直し | 画面 | ▼ の位置・戻るボタンの幅・帯の下の空き |
| 52f091a | 2026-11-13 | 崩れ | 画面 | PC 版サイト表示の閉じた Fold が 2 列 |
| cd33d67 | 2026-11-13 | 詰め直し | 画面 | ◀ ▶ の位置が帯と赤ペン欄で違う |
| 9ec69f1 | 2026-11-13 | 崩れ | 画面 | 細長い画面が 2 列・キーボードで送信が隠れる |
| e93051e | 2026-11-13 | 詰め直し | 画面 | 送り先一覧で依頼文と経過時間が落ちた |
| de6a4f6 | 2026-11-13 | 崩れ | 画面 | スマホ 2 列で行を押すと一覧が崩れる |
| 45ec763 | 2026-11-13 | 取り違え | 画面 | 『待機中』の式が 2 か所に分かれた |
| 0fc26f8 | 2026-11-11 | その他 | 画面 | ＋ 新規でフォルダを押しても一覧が閉じない |
| a993327 | 2026-10-31 | 崩れ | 画面 | 拡大中に外側にもスクロールが出る |
| 6ba0cc4 | 2026-10-31 | 崩れ | 画面 | 自前の拡大で並びが元の幅のまま判定される |
| 7a4d0dc | 2026-10-30 | 崩れ | 画面 | サイドパネルで返事に乗るたび一覧が開く |
| 37fcc36 | 2026-10-30 | その他 | 送信 | ext の受け口が CORS に答えず本文が捨てられる |
| cce38dc | 2026-10-29 | 端末送信 | 送信 | 薄字の入力例を書きかけと数えて断る |
| 6df4685 | 2026-10-28 | その他 | つなぎ役 | project の設定のモデルを読まず表示が違う |
| ff7ee3a | 2026-10-28 | その他 | その他 | アイコンの四隅が白く浮く |
| 4d88624 | 2026-10-25 | 端末送信 | 送信 | 宛先の入力欄の書きかけに合図を打ち込む |
| 82a31a2 | 2026-10-25 | 端末送信 | 送信 | 動画と 20 MB 超の画像を添付できない |
| 3f6058e | 2026-10-25 | 取り違え | 会話の表 | 消えた名前付き session の待機中が残る |
| 2255bc8 | 2026-10-25 | 詰め直し | 画面 | 開閉の三角で帯が 2 行に見える |
| 10ec399 | 2026-10-25 | 詰め直し | 画面 | 鉛筆では送信欄を畳めると分からない |
| 6326ec7 | 2026-10-25 | 崩れ | 画面 | 狭い幅で帯を横切ると一覧が開く |
| cd33620 | 2026-10-23 | 取り違え | 会話の表 | 作業役の pane が一覧と送り先に混ざる |
| 3e3e698 | 2026-10-22 | その他 | 画面 | 上書きした画像が古いまま出る |
| 3509809 | 2026-10-22 | 崩れ | 画面 | 入力中に同じ会話の新着へ切り替わらない |
| f1ca399 | 2026-10-22 | 端末送信 | 送信 | 元の pane で開いた別の会話へ赤ペンが届く |
| c66cbde | 2026-10-21 | その他 | つなぎ役 | context 上限を 200k と取り違え色が逆転 |
| d9e2e28 | 2026-10-20 | 取り違え | 会話の表 | 古い端末 handle・終わった Claude が稼働中 |
| e84e97b | 2026-10-18 | 崩れ | 画面 | 新着で本文のスクロール位置が動く |
| 5ea9b0d | 2026-10-18 | 崩れ | 画面 | 読んでいる途中に新着で返事が替わる |
| 042e5a2 | 2026-10-17 | 取り違え | 会話の表 | tab 1 以外の会話の返事がメインに出る |
| b136715 | 2026-10-16 | その他 | その他 | Float の窓の位置が戻らない・拡大で埋まらない |
| b794827 | 2026-10-16 | 取り違え | 会話の表 | foyer の画面の返事がメインに混ざる |
| fa1d783 | 2026-10-16 | 崩れ | 画面 | 入力中に新着で返事が替わり一番上へ戻る |
| 5b0dfec | 2026-10-16 | 詰め直し | 画面 | 右の列の入力欄に横のバーが出る |
| 8091718 | 2026-10-16 | 詰め直し | 画面 | 自前のスクロールバーが出しっぱなし |
| 4c74856 | 2026-10-15 | 取り違え | つなぎ役 | 題名の記号が落ちると作業中が『静か』に見える |
| 8b76443 | 2026-10-15 | 取り違え | 画面 | 別 repo を選ぶと許可待ちが状態一覧に出ない |
| d3850ca | 2026-10-15 | 取り違え | 会話の表 | 返事待ちの行に許可待ちが載らない |
| e78ae1a | 2026-10-15 | その他 | その他 | 常駐サービスの名前が古いまま |
| fbcdf69 | 2026-10-15 | その他 | その他 | Float の拡大の保存先が外に出ている |
| e6668ff | 2026-10-14 | 端末送信 | 送信 | 別 pane に移った会話へ送れない |
| 096ec68 | 2026-10-14 | 取り違え | 会話の表 | Orca を閉じた後も古い会話が稼働中 |
| 0312120 | 2026-10-13 | 取り違え | 会話の表 | 同じ pane の前の会話が稼働中のまま |
| 1eecfcd | 2026-10-13 | その他 | その他 | 読み上げの出だしと区切りの間が長い |
| 7c0fa19 | 2026-10-13 | 取り違え | 会話の表 | 待機中が最新に居座る・内部の裏作業を記録 |
| da6f28c | 2026-10-13 | 取り違え | つなぎ役 | 名前付き herdr で別の Claude に当たる |
| 5fe5dc6 | 2026-10-13 | 拾い漏れ | 返事の読み取り | 複数の案表の『これにする』が混ざる |
| 1e7b059 | 2026-10-13 | その他 | つなぎ役 | 空いた herdr pane を使わず分割する |
| 221e56f | 2026-10-13 | その他 | つなぎ役 | 新しい pane が別フォルダの所に開く |
| 8aae874 | 2026-10-13 | 取り違え | 会話の表 | 共有の端末が閉じると herdr の会話が死ぬ |
| affb248 | 2026-10-13 | 端末送信 | 送信 | herdr へ複数行が 1 行ずつ送られる |
| ea4bffe | 2026-10-13 | 端末送信 | 送信 | herdr へ送る本文の頭に -- が混ざる |
| b1a9d41 | 2026-10-12 | 取り違え | 会話の表 | 返事ゼロの新しい会話が一覧から消える |
| f84d41d | 2026-10-10 | 端末送信 | 送信 | 長い辺 2000px 超の画像が端末に届かない |
| e009351 | 2026-10-10 | 取り違え | 会話の表 | サブエージェント並走で許可ボタンが消える |
| 307368d | 2026-10-06 | 端末送信 | 送信 | 終わった端末に送り先が固定される |
| d393ded | 2026-10-09 | 崩れ | 画面 | スマホ幅でクイックキーが折れて離れる |
| 3ad6649 | 2026-10-08 | 詰め直し | 画面 | ひとこと欄の 2 行目が隠れる |
| 6a1430f | 2026-10-08 | 詰め直し | 画面 | ひとこと欄の行間が空きすぎる |
| 53e8053 | 2026-10-08 | その他 | 会話の表 | 返事の上の依頼文が 4000 字で切れる |
| 8287da7 | 2026-10-08 | 端末送信 | 送信 | チャット欄が 4000 字で黙って切る |
| f02eac9 | 2026-10-06 | その他 | つなぎ役 | 返事の実のモデルより設定の既定を出す |
| 6c887d9 | 2026-10-05 | その他 | その他 | server のメモリが際限なく膨らむ |
| 08673b7 | 2026-10-04 | 拾い漏れ | 返事の読み取り | 行頭 A: の段がピンの対象にならない |
| e793c65 | 2026-10-04 | 端末送信 | 送信 | 数字キーが書きかけの入力欄に混ざる |
| c330ee0 | 2026-10-04 | 取り違え | 会話の表 | 裏の会話が閉じた端末に結びつく |
| 26a02e4 | 2026-10-04 | その他 | 画面 | context 使用量の色の閾値 |
| 1977d70 | 2026-10-04 | その他 | つなぎ役 | 新しい端末が下に分割されない |
| e4b913c | 2026-10-04 | その他 | つなぎ役 | context 上限を model 名だけで推定 |
| 11761f4 | 2026-10-04 | その他 | 送信 | /model・/effort が書きかけに混ざる |
| ec92678 | 2026-10-03 | 取り違え | 画面 | 消えた repo の絞り込みが残り一覧が空 |
| bf05dd8 | 2026-10-03 | 詰め直し | 画面 | 列が広がると ＋ の十字が動く |
| b068efa | 2026-10-03 | 詰め直し | 画面 | 列を開くと ☰ と ＋ が動く |
| f2c2da3 | 2026-10-03 | 詰め直し | 画面 | ＋ の位置が ☰ とそろわない |
| cc49d59 | 2026-10-03 | 取り違え | 会話の表 | cd するとプロジェクト列がずれる |
| 4f08268 | 2026-10-03 | その他 | その他 | テキストを開くアプリの選び方 |
| d26ad92 | 2026-10-03 | その他 | その他 | ファイルを開く拡張子の一覧が 2 か所 |
| 730d392 | 2026-10-03 | 詰め直し | 画面 | 狭い画面で作業中の端末の置き場所 |
| fd1ae51 | 2026-10-03 | 詰め直し | 画面 | 狭い画面でボタンと送信の並び |
| 71dfabe | 2026-10-03 | 詰め直し | 画面 | 狭い画面の送信欄の形 |
| fc7d86d | 2026-10-03 | 崩れ | 画面 | 狭い画面で送信欄が全幅にならない |
| ea66833 | 2026-09-30 | 取り違え | 会話の表 | 雑音判定で裏の会話を落とし -p を混ぜる |
| be7aaab | 2026-09-30 | その他 | その他 | Caps Lock ON で Shift+R が効かない |
| ffecef6 | 2026-09-30 | 端末送信 | 送信 | 貼った画像の待ちが 3 秒で打ち切られる |
| 7c6c398 | 2026-09-30 | その他 | その他 | 読み上げの無料枠がすぐ尽きる |
| edc8bf6 | 2026-09-30 | その他 | その他 | 読み上げの声が出るまで長い |
| 5cbe528 | 2026-09-30 | その他 | その他 | 読み上げの声が変な声になる |
| 88edd21 | 2026-09-29 | 拾い漏れ | 返事の読み取り | 1\. と書いた段落を拾わない |
| 91f6c0e | 2026-09-29 | 取り違え | 会話の表 | 前の repo が稼働中として残る |
### 3. 気づき: 何度も直っている所

数え方: 『触れた fix』は、差分の塊が入った関数 (差分の見出しの関数名) で数えた。#2 だけは足された試験のファイル (test/mobile-dock.test.sh) で数えた。index.html の CSS だけの変更は関数名が付かないので数に入らない。『うちこの話』は、その中で行の話に当たる物だけを数え直した数。

| # | 所 (444395d の場所) | 触れた fix | うちこの話 | 主な commit | B の形で消えそうな段 |
|---|---|---|---|---|---|
| 1 | server.ts `history` (202 行) と `historyItems` (39 行): 返事の行の生死、メイン / ワーカーの振り分け、許可待ちの載せ方。生死の一部は今 peer-herdr.ts `paneView` (32 行)・peer-orca-term.ts `liveTerminals` (83 行) | 20 | 20 | 0312120, 096ec68, d9e2e28, 042e5a2, b794827, c24082d, d3850ca, 945aaa9 | 段 2: 会話の ID を鍵にした会話の表と、入力が同じなら出力が同じ 1 本の関数 + 試験で持つ規則。pane を属性にすれば「同じ pane の前の会話」型の取り違えが消える |
| 2 | index.html のスマホの下の帯と送信欄: `if (isMobileUA && window.visualViewport)` (695 行)・`placeNav` (754 行)・`applyWidth` と `MOB_SPLIT_MIN` (649〜650 行)。2026-11-13〜15 の 3 日に集中 | 20 | 20 | 52f091a, 9ec69f1, 2d6f35b, 6203894, a5420d5, bb44f4d, cd33d67 | 段 1: 画面の型 (幅・スマホ・PC 版サイト表示・赤ペン中・キーボード・拡大) を 1 か所で決める。2 列の境目 (600 → 720) と判定の条件が 3 回替わっている |
| 3 | 送る所: server.ts `send` (488 行)・terminal.ts `herdrSend` (28 行)・`inputDraft` (108 行)・screen.ts `draftOnScreen` (5 行)・peer-herdr.ts `checkHerdrPane` (212 行)・`movedPane` (230 行)。Enter の届き方・書きかけの判定・移った pane への回し方 | 16 | 13 | 9e4ff9a, 4c59e45, cce38dc, affb248, ea4bffe, e6668ff, f1ca399 | 段 3: つなぎ役の『届ける』の口に寄せ、端末ごとの癖 (bracketed paste・`--`・薄字の入力例) をつなぎ役の中に閉じる。移った pane への回し方は段 2 の会話の表 (会話 → 今いる場所) で消える |
| 4 | index.html の状態の印: `renderChat` (2052 行)・`stOf` (2132 行)・`renderTstat` (2195 行)。待機中の式・許可待ちの順・決めること待ちの印・作業中の印の回り方 | 10 | 5 | 019d048, 45ec763, 8b76443, 4c74856, fffd28e | 段 2 で状態を会話の表が 1 回決め、段 1 で印を 1 部品にする。式が 2 か所に分かれた (45ec763) 型が消える |
| 5 | index.html の返事の拾い: `renderLowLoad` (898 行)・`decorate` (1530 行)・`applyMarks` (1592 行)。段落・箇条書き・表・行頭 A: の拾い方 | 6 | 6 | 88edd21, 08673b7, c6b4e68, f8ece95, 5fe5dc6 | B の形のどの段にも当たらない。段 1 で部品に分けても、返事の書き方の規則が増えるたびに直す所は残る |

- 行は重なる: 45ec763・a5420d5・dacd1a2・e93051e は #2 と #4 の『触れた fix』の両方に入る (#4 の残り 5 件 = 11761f4・a5420d5・cf43c64・dacd1a2・e93051e は、印でなく並びや表示の直しで `renderChat` に触れた物)。f1ca399 は #1 と #3 の両方
- #3 の『触れた fix』から外した 3 件: 6df4685 (モデル表示)・7c6c398 (読み上げ)・cf43c64 (Bot の札)
