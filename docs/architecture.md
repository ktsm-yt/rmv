# rmvのアーキテクチャ

`rmv` (Red Marker Viewer、公開リポジトリ`ktsm-yt/rmv`) は、AIの返事を読んで行メモを返すブラウザの画面です。`rmv`はagentを自分の子プロセスとして抱えず、端末で動いているagentを外から見て操作します。

## 1. rmvはagentを自分で抱えず、端末で動いているagentを外から見る

![herdrを共通層にしたrmvの構成](architecture/herdr-common-layer.svg)

Claude CodeやCodexなどのagentは、ふつう使う人が端末で自分で起動します。`rmv`の「新規セッション」で起こす場合も、`herdr`の`pane`の中に起こし (`place-herdr.ts`の`start`。今は`herdr`だけ対応)、あとは端末のagentとして外から見ます。

返事はagentのStop hookがファイル (`state/history/`) に書き出し、`rmv`のサーバー (`server.ts`) がそれを読んで画面に出します。端末の画面そのものは元のまま残ります。

この仕組みを支えるため、`rmv`は仕事を「場所の部品」と「相手の部品」の2種類に分けています。

- **場所の部品 (`place-*.ts`)**: agentが動いている端末の種類ごとに置きます。今は`place-herdr.ts` (`herdr`の`pane`)、`place-rex.ts` (Rexの`block`)、`place-orca.ts` (Orcaの端末) の3つがあります。受け持つ仕事は、その会話が居るか・今の状態 (`alive`・`ask`)、依頼を送る (`type`・`guard`)、画面の字を読む (`screen`)、許可を1回通す (`approve`) です。
- **相手の部品 (`peer-*.ts`)**: agentの種類ごとに置きます。今は`peer-claude.ts` (Claude Code)、`peer-codex.ts` (Codex)、`peer-generic.ts` (設定で足す汎用の相手)、`peer-orca-bot.ts` (OrcaのBot) の4つがあります。必ず持つのは`by` (出来事の印)、`owns` (送信先リストの行がこの相手か)、`can` (その行でできる事: 送る・キー・画像・モデル切り替えなど) の3つだけです。自分で送る`deliver`、本文を返す`body`、記録の外から行を出す`rows`などは、要る相手だけが持ちます。
- **保存のhook (`hooks/*.py`)**: 返事の本文を取り出して`state/history/`に書く役目は、agentごとの保存hookが担います (`hooks/stop-to-fragment.py`はClaude Code用、`hooks/codex-stop.py`はCodex用)。

本体 (`server.ts`・`here.ts`・`terminal.ts`) は`parts.ts`の一覧`PEER_PARTS`と`PLACE_PARTS`から部品を引きます。部品のファイルは`parts.ts`から値をimportせず、型だけを参照します。

例外として、Codexの`pane`は今、相手の部品`peer-codex.ts`自身が`herdr`を直に呼びます。`herdr pane list`でagentが`codex`の`pane`を探して送信先リストに行を出し (`rows`)、題名の会話IDが返事の記録の1つの会話に当たる`pane`は、その会話のキューに積み (`codex queue`)、送信先リストでは返事の行と1行にまとめます。会話IDの分からない`pane`へは`herdr agent prompt`で送ります (`deliver`)。どちらも`herdr`の、agentの種類を問わない命令です。Claude Codeの「居る・状態」と「送る」は場所の部品が受け持ちます。

`herdr` (端末を分けてagentを動かす道具) 0.9.5が対応するagentの種類は24種類あります (`herdr agent start --help`の`--kind`に並ぶ値: `pi`, `claude`, `codex`, `gemini`, `cursor`, `devin`, `agy`, `cline`, `omp`, `mastracode`, `opencode`, `copilot`, `kimi`, `kiro`, `droid`, `amp`, `grok`, `hermes`, `kilo`, `qodercli`, `qwen`, `letta`, `maki`, `muse`)。`herdr agent --help`には`list` (agentの一覧)・`read` (端末の字を読む)・`prompt` (依頼を送る)・`send-keys`・`wait`などがあり、agentの種類を問わず使えます。

`rmv`が今`herdr`から使っている命令は次のとおりです。

- `herdr agent list`: Claude Codeの`pane`と状態を取る
- `herdr pane list`: `pane`ごとのagentの種類を取る (Codexの`pane`探し)
- `herdr pane read`: 画面の字を読む (入力欄の書きかけを見る)
- `herdr pane send-text` / `send-keys`: Claude Codeへ打つ
- `herdr agent prompt`: Codexの`pane`へ送る

`herdr`を前提にすれば、「居るか・状態」と「送る」を`herdr`が受け持つため、agentを1つ足す手間は「返事を保存するhook 1つ + 相手の部品1つ」で済みます。

実際に2026-12-13 21:23に確かめた結果、`herdr`の`pane`で対話のCodexを起動すると、hookなしで送信先リストに「Codex · `<pane>` · 状態」の行が出ました。`~/.codex/hooks.json`の`Stop`に`hooks/codex-stop.py`を足すと返事が保存され、Agentラベル「Codex:」の付いた返事として表示されました。

相手・場所・hookのコードは合計3,368行です (`peer-*.ts`・`place-*.ts`・`terminal.ts`・`screen.ts`・`here.ts`・`hooks/*.py`の`wc -l`、2026-12-13の`main`)。このうちCodex用の保存hook `hooks/codex-stop.py`は65行、Claude Code用`hooks/stop-to-fragment.py`は517行です。

## 2. 部品を足す手順

部品のファイルは`parts.ts`から値をimportせず型だけを読みます。`parts.ts`の配列を読むのは本体 (`server.ts`・`here.ts`・`terminal.ts`) だけです。

### 相手の部品を足す

1. `peer-*.ts`を1つ作り、`Peer`インターフェースを実装します。必須の口は`by`・`owns`・`can`の3つです。
2. `parts.ts`の`PEER_PARTS`に1行足します。配列の並び順が優先になり、行に印が2つ付く時は前の相手が勝ちます。Claude (`peer-claude.ts`) は最後に置き、どれにも当たらない行と一覧に無い`by`を受けます。今の並びは`[generic, codex, orcaBot, claude]`です。
3. そのagentのStopに当たる仕組みから返事を`state/history/`に書く保存hookを1つ足します (例: `hooks/codex-stop.py`。Codexの設定手順は`docs/config.md`の「Codexの返事を載せて赤ペンを返す」にあります)。

足す相手が`herdr`の上でだけ動くなら、`peer-codex.ts`の`rows`と`deliver`のように相手の部品から`herdr`の`pane`を直に扱う形にできます。この形なら場所の部品を触らずに足せます。

### 場所の部品を足す

1. `place-*.ts`を1つ作り、`Place`インターフェースを実装します。
   - **必ず持つ口**: `via`・`owns`・`targets`・`type`・`screen`・`guard`・`approve`・`alive`
   - **要る場所だけが持つ口**: `ask`・`group`・`held`・`focus` (Orcaの端末だけ)・`start` (`herdr`だけ)・`ready` (Rexだけ)・`recheck` (Orcaの端末だけ)・`route`・`side` (サイドチャットを起こせる場所: `herdr`の`tab`・Rexの`block`)
2. `parts.ts`の`PLACE_PARTS`に1行足します。今の並びは`[herdr, rex, orca]` (`herdr` → Rex → Orcaの端末の順) で、Orcaの端末はどれにも当たらない記録を受ける最後の受け手です。

## 3. agentを自分で起こす作り (T3 Code) との違いと引き換え

![誰がどこを直すかの分担](architecture/who-maintains.svg)

![rmvとT3 Codeの比較](architecture/rmv-vs-t3code.svg)

T3 Code (`pingdotgg/t3code`、commit `95372bc3`、2026-12-13に確認) は、agentを自分のサーバーから起こす作りです。Codex用アダプターはeffectの`ChildProcessSpawner`で子プロセスを起こし、Claude Agent SDK (`@anthropic-ai/claude-agent-sdk`)・codex app-server (`effect-codex-app-server`)・ACP (`packages/provider-acp`) を共通のアダプターの型`ProviderAdapterV2` (`packages/provider-core/src/server/ProviderAdapter.ts`の`class`) に揃えます。会話の巻き戻し (`rollback`)・分岐 (`fork`)・subagentの出来事も型に入っており、見えるのはT3 Codeの画面だけです。

`rmv`は端末の会話をそのまま使えるため、コードが小さく保てます。`pingdotgg/t3code` (commit `95372bc3`、2026-12-13に確認) の規模と変更回数は次のとおりです。

- Claude用アダプター `apps/server/src/orchestration-v2/Adapters/ClaudeAdapterV2.ts`: 1ファイル17,974行
- Codex用アダプター `CodexAdapterV2.ts`: 1ファイル10,936行
- 2026-11-13以降 (直近30日) の変更回数 (GitHubのcommits APIで集計): Claude用153回 (題が`fix`で始まる物124)、Codex用98回 (同80)

なお、T3 Codeは巻き戻し・分岐・subagentの表示まで持ち、作っている人数も違うため、行数の違いだけで同じ仕事量の比較にはなりません。

`rmv`の作りには次の引き換えがあります。

- agentごとに保存のhookを入れる手間が残ります。
- 端末に字を打つ操作や、生きているかを推測する箇所での外れが残ります。
- `herdr`などの場所に預ける形になるため、`herdr`から離れると「居る・状態」と「送る」を自分で作り直すことになります。

agent 1つにつき誰がどこを直し続けるかも異なります。T3 Code型は「起こす」「居る/状態」「送る」「返事を受ける」の4つ全部を自分で直し続けます。`herdr`前提の`rmv`で直すのは「返事を受ける」(hook 1つ) だけで、「起こす」は端末か`herdr` (`herdr agent start`)、「居る/状態」と「送る」は`herdr`の作者が直します。

## 4. 今の対応状況

| 相手 | 相手の部品 | 返事の保存 | 送り方 |
|---|---|---|---|
| Claude Code | `peer-claude.ts` | `hooks/stop-to-fragment.py` (Stop hook) | 端末に打つ (`herdr`の`pane`・Orcaの端末・Rexの`block`) |
| Codex | `peer-codex.ts` | `hooks/codex-stop.py` (`~/.codex/hooks.json`のStop) | 会話IDが分かる会話は`codex queue`に積む (`herdr`の`pane`も、題名の会話IDが返事の記録の1つの会話に当たれば返事の行と1行にまとめ、こちら)。会話IDの分からない`herdr`の`pane`は`herdr agent prompt` (文字だけ) |
| 設定で足す汎用の相手 | `peer-generic.ts` | 相手が`rmv`の`POST /peer/<名前>/reply`に返事を送る | `state/config.json`の`peers`に書いた送るコマンド (文字だけ) |
| OrcaのBot | `peer-orca-bot.ts` | `hooks/stop-to-fragment.py` (Botの返事は`-bot.md`) | OrcaのCLI (`orca orchestration send`) でBotの会話へ送る (Bot通知欄に判断待ち・完了も出る) |
| Antigravity (agy) | `peer-herdr-agent.ts` | `hooks/agy-stop.py` (`~/.gemini/config/hooks.json`のStop。`herdr`の`pane`の中の対話だけ) | 端末に打つ (`herdr`の`pane`。文字だけ) |
| `herdr`のほかのagent (opencodeなど) | `peer-herdr-agent.ts` | 無し (状態と`herdr agent read`の画面の字だけ出す) | 送れない |

Antigravity (`agy`) の部品はまだありません。`herdr`は`agy`を見分けるため、足すなら保存のhook 1つと`peer-*.ts` 1つの形になる見込みです (`agy`に返事を保存するhookの口があるかは未確認)。
