// 部品の一覧と口の型。相手 (Claude・Codex・Orca の Bot・汎用の相手) ごとに違う所は peer-*.ts の部品に置き、本体 (server.ts・here.ts) はこの一覧から引く。
// 相手を足す時は peer-*.ts を 1 つ作り、PEER_PARTS に 1 行足す (並びは下の注釈)。
// 場所 (herdr の pane・Rex の block・Orca の端末) ごとに違う所は place-*.ts の部品に置き、PLACE_PARTS に 1 行足す (並びは下の注釈)。
// 部品のファイル (peer-*.ts・place-*.ts) はここから値を import しない (型だけ)。ここは本体 (server.ts・here.ts・terminal.ts) だけが読む
import type { Ask, Perm, SendTarget, Term } from "./core.ts";
import type { PermRec, Rec } from "./events.ts";
import type { Run, Target } from "./terminal.ts";
import { claude } from "./peer-claude.ts";
import { codex } from "./peer-codex.ts";
import { generic } from "./peer-generic.ts";
import { herdrAgent } from "./peer-herdr-agent.ts";
import { orcaBot } from "./peer-orca-bot.ts";
import { herdr, type herdrAgents } from "./place-herdr.ts";
import { rex } from "./place-rex.ts";
import { orca, type WorkerApproval } from "./place-orca.ts";

// /history の行のうち、どの相手かを見分ける印と can を決めるのに読む所 (行はほかにも項目を持つ)
export type Row = { live?: boolean; gen?: boolean; name: string; codex?: boolean; codexPane?: boolean; agy?: boolean; paneOnly?: boolean; kind?: unknown; sid?: string | null; bot?: string | null; terminal?: boolean; session?: string; closed?: boolean };
export type Can = { can: Record<"send" | "keys" | "images" | "media" | "model" | "commands" | "alive", boolean>; peer: unknown; delivery: string | null };
export type SendOpt = { exact?: boolean; check?: (t: SendTarget) => Promise<Response | null>; extendCodexTimeout?: () => void };
// /send が受けた 1 通。meta = 送り先の記録 (記録の無い行 = Codex の pane・窓口役の Bot の仮の行は null)
export type Sending = { req: Request; name: string; meta: Record<string, any> | null; body: any; text: string; images: unknown[]; reset: boolean; opt: SendOpt };
type Conv = { id: string; who: { id: string; name: string } | null };
// /history の記録の行 (返事の行に変える前。botChat・botId・sub を持つ)。相手の rows・state が読む所だけ
export type HistItem = { name: string; ts: string | null; end?: unknown; sub: string | null; agent: unknown; bot: string | null; botChat: string | null; botId?: string | null; codex?: boolean; sid?: string | null; agy?: boolean; session?: string; live?: boolean };
// rows に渡す記録の読み込み。at = 知らせを頼んだ会話の sid → それが今いる pane の鍵 (server.ts history の sidAt)。botPerms = here.ts の Bot の許可待ち
export type HistInput = { items: HistItem[]; at: Map<string, string>; botPerms: Map<string, Perm> };
// 記録の外から相手が出す /history の行 (repo で絞る)
export type ListRow = Row & { repo: string; [k: string]: unknown };

export interface Peer {
  by: string; // 出来事の conv.by (events.ts)
  agent?: string; // herdr の agent の種類 (Claude は "claude")。場所の部品 herdr の guard・approve・alive (ask の絞り) に渡る
  owns(row: Row): boolean; // /history の行がこの相手か (行の印で見る)
  can(row: Row): Can; // 行でできる事・相手の表示名・送り方
  marks?(conv: Conv): Record<string, unknown>; // here.ts hereOf が返事の行に足す印 (Here の extra)
  deliver?(s: Sending): Promise<Response>; // 場所 (端末) を通らずに自分で送る相手だけ
  check?(t: SendTarget, sid: string, perm: (session: string) => Promise<unknown>, draft: (t: SendTarget) => Promise<boolean | null>): Promise<Response | null>; // 外からの合図・モデル切り替えを打つ直前の確かめ (draft = 入力欄に書きかけがあるか。本体の terminal.ts の inputDraft)
  ownsName?(name: string): boolean; // GET /history/<名前> の本文をこの相手が持つ名前か (記録の無い行: Codex の pane・知らせ・窓口役の仮の行)
  sendsName?(name: string): boolean; // /send で記録を読む前に、この相手の deliver へ渡す名前か (知らせは今どおり送らない)
  now?(name: string): Promise<Response>; // GET /now を ownsName の名前で答える (Codex の pane の行。今の model・effort と候補)
  switch?(req: Request, name: string, cmd: string, value: string, liveThread: unknown): Promise<Response>; // POST /switch を ownsName の名前で打つ (値の検査も相手が持つ。Claude は server.ts の SWITCH)
  body?(name: string, req: Request): Promise<Response | null>; // ownsName の名前の本文。null = この相手は答えない (下の振り分けへ落とす)
  route?(req: Request, path: string): Promise<Response | null>; // 相手が持つ口 (/send より前に聞く)。null = この相手の口でない
  state?(items: HistItem[]): Map<string, Record<string, unknown>>; // 返事の行 (name) に足す相手の状態
  rows?(h: Promise<HistInput>, opt: { notices: boolean }): Promise<ListRow[]>; // 記録の外から出す行 (h を待たずに始めてよい)
  waiting?(ttl: number): Promise<Set<string>>; // 許可・質問の答えを待っている会話の sid (/sessions の deliverable)
}

// 並びが優先: 行に印が 2 つ付く時は前の相手 (汎用の相手の行は bot も持つ)。Claude は最後で、どれにも当たらない行と一覧に無い by を受ける。
// この並びが /history の行の並びにもなる (返事の行の後に、ここの順で各相手の rows: Codex の pane → Bot の許可待ち・窓口役の仮の行 → herdr のほかの agent の pane → 知らせ)。ownsName・sendsName・route もこの順で最初に答えた相手
export const PEER_PARTS: Peer[] = [generic, codex, orcaBot, herdrAgent, claude];
export const PEER_AGENTS: ReadonlySet<string> = new Set(PEER_PARTS.flatMap((p) => (p.agent ? [p.agent] : [])));
export const peerOfRow = (row: Row): Peer => PEER_PARTS.find((p) => p.owns(row))!;
export const peerOfBy = (by: string): Peer => PEER_PARTS.find((p) => p.by === by) ?? claude;
export const peerOfName = (name: string): Peer | undefined => PEER_PARTS.find((p) => p.ownsName?.(name));
export const senderOfName = (name: string): Peer | undefined => PEER_PARTS.find((p) => p.sendsName?.(name));
// 全部の相手の rows を同時に始め、h と一緒に待つ (h が落ちた時も rows の reject を受ける)。返すのは [h の値, 一覧の並びの行]
export async function peerRows<T>(h: Promise<T>, input: Promise<HistInput>, opt: { notices: boolean }): Promise<[T, ListRow[]]> {
  input.catch(() => {}); // 落ちた理由は h から出る。rows の無い一覧でも input の reject を拾い残さない
  const [v, ...rows] = await Promise.all([h, ...PEER_PARTS.map((p) => p.rows?.(input, opt) ?? [])]);
  return [v, rows.flat()];
}
export async function peerRoute(req: Request, path: string): Promise<Response | null> {
  for (const p of PEER_PARTS) { const r = await p.route?.(req, path); if (r) return r; }
  return null;
}
export async function peerWaiting(ttl: number): Promise<Set<string>> {
  return new Set((await Promise.all(PEER_PARTS.map((p) => p.waiting?.(ttl)))).flatMap((s) => [...(s ?? [])]));
}

// ---- 場所の部品
type IsSide = (r: Record<string, unknown> | null) => boolean; // server.ts の sideMarks の答え
// here.ts askPeers が場所に聞いた答え。どの欄をどの場所が埋めるかは各部品の ask (hereOf は聞かずにこれだけを見る)
export type Answers = {
  terms: Term[] | null; claude: Set<string> | null; // Orca の端末と、その中の Claude。null = 取れない
  herdr: Map<string, Awaited<ReturnType<typeof herdrAgents>>>; // socket ("" = 既定) → pane の一覧
  gone: Set<string>; // socket の消えた名前付き herdr session
  shutPanes?: Map<string, { at: number; closed: Set<string> }>; // socket ("" = 既定) → もう無い pane と、一覧を取った時刻。取れない socket は入れない
  handles?: { at: number; open: Set<string> } | null; // Orca に今ある端末 (書けない端末も) と、一覧を取った時刻。null = 取れない
  rexGone?: Map<string, number>; // もう無い Rex の block → 聞いた時刻
  rex: Map<string, boolean>; // block → 生きているか
  workers: ReadonlySet<string>; // Orca の作業役の端末
  approvals: Map<string, WorkerApproval | null>; // 作業役の許可待ちの鍵 → Orca のBot許可ボタン
  asks: Map<string, Ask>; // Rex の質問・計画の承認の許可待ちの鍵 → 回答ボタンの中身 (計画の承認の選択肢は画面から読んだ物)
  isSide: IsSide;
  kinds: ReadonlySet<string>; // herdr の答えに数える agent の種類 (PEER_AGENTS)
};
// ask に渡す行が決まった後の問い。rows = 前の場所の group に当たらなかった行 (今の here.ts の絞り)、perms = 開いている許可待ち (鍵つき)
export type AskInput = { rows: (Rec & { sub?: unknown })[]; perms: [string, PermRec][] };
// 1 行の見え方。答えない欄は書かない (一覧の前の場所の答えが勝つ。placeSeen)。placed = この記録はこの場所のもの (herdr の pane・Rex の block)。shut = 端末ごと閉じたと分かっている (中の Claude だけが終わった・一覧が取れない時は 0)。値は、そう分かった一覧を取った時刻 (ms)
export type Seen = { alive?: boolean; title?: string | null; status?: string | null; lastOutputAt?: number | null; label?: string | null; root?: string; gone?: boolean; placed?: boolean; shut?: number };
type Ref = Record<string, any>;
export interface Place {
  via: string; // 打った結果の名前 ("herdr exit 1: …") と POST /new の mode
  owns(ref: Ref): boolean; // 記録 (meta・perm) がこの場所か
  targets(t: Target): boolean; // 打つ先がこの場所か (terminal.ts の Target)
  type(t: Target, s: string): Promise<Run>; // 打つ (今の typeInto の 1 枝)
  screen(t: Target, what: "draft" | "images"): Promise<string | null>; // draft = 入力欄の書きかけの字 / images = [Image #N] を数える画面の字。null = 読めない
  guard(meta: Ref, opt: { exact: boolean; agent: string | undefined }): Promise<Response | SendTarget>; // 送る直前の守りと打つ先 (今の send の 1 枝)。agent = 送る相手の部品の agent
  approve(perm: Perm, key: string, agent: string | undefined): Promise<Response>; // 許可の 1 打。key・agent は本体が相手の部品から渡す (Claude は "1"・"claude")
  ask?(a: Answers, input: AskInput | null): Promise<void>; // 聞いて a を埋める。null = 許可待ちを見る前の最初の問い (ほかの場所と同時)
  alive(spot: { ref: Ref; handle: string | null; agent?: string; sid?: string | null }, a: Answers): Seen | null; // 答えだけを見る (聞かない)。agent = 記録の相手の部品の agent (herdr はその種類の agent が居る時だけ生きている)
  group?(ref: Ref, key: string, sub: unknown, a: Answers): string | null; // メインでなく Agent 側に出す印
  held?(p: PermRec, now: number, kinds: ReadonlySet<string>): Promise<boolean | null | undefined>; // 許可待ちを今も待っているか (here.ts heldOf)。undefined = この場所の許可待ちでない
  focus?(handle: string): Promise<void>; // 送った後に Orca の端末へ戻す (Orca の端末だけ)
  start?(cwd: string, near: unknown): Promise<string>; // まっさらな会話を起こす (herdr と Rex)。near = 画面の送り先の会話の鍵
  startsFor?(near: unknown): boolean; // 送り先の会話がこの場所の物か (Rex: rex_<UUID>)。placeStarter が見る
  ready?(meta: Ref, key: string, sid: string | null): Promise<boolean>; // /sessions の送れるか (Rex だけ)
  recheck?(meta: Ref): Promise<Response | null>; // /ext/deliver が送る前にキャッシュ無しで取り直す (Orca の端末だけ)
  route?(req: Request, path: string): Promise<Response> | null; // 場所が持つ口 (Orca の作業役の許可 /approve-worker)
  side?: SidePort; // サイドチャットを起こせる場所だけ (herdr の tab・Rex の block)
}

// ---- サイドの口 (herdr の tab・Rex の block でサイドチャットの Claude を動かす所。server.ts のサイドの節が通す)
// サイドチャット 1 本の記録 (state/side.json の 1 本、server.ts の Branch) のうち、場所の部品が読み書きする欄。rex = Rex のサイドチャット (pane・tab は空)
export type SideBranch = { n: number; made: string; pane: string; socket: string | null; tab: string; term?: string; sid: string | null; rex?: { server: string | null; session: string | null; block: string | null } };
// 本体に頼む事。mark = 一覧から外す印を side-sids.txt に足す / save = side.json を書く (列 withSide の中で呼ぶ口だけが持つ)
export type SideCtx = { mark(xs: string[]): Promise<void>; save(): Promise<void> };
// now に渡す本体の処理 (server.ts の learnSid・learnOwn・booted・branchRecords と起動を待つ長さ)
export type SideNowCtx = SideCtx & { learnSid(seen?: string): Promise<void>; learnOwn(sid: unknown): Promise<void>; booted(): boolean; others(): Promise<boolean>; late(): boolean };
// サイドチャットの今: gone = 居ない (理由付き。mine = 場所は rmv の作ったまま)
export type SideNow = "claude" | "shell" | "unknown" | { gone: string; mine: boolean };
// 場所に聞いたサイドチャットの様子。idle = 入力待ち。sid・draft は Rex だけ (draft の無い答えは入力欄を読まない場所)
export type SideLook = { s: "claude" | "shell" | "unknown" | "gone"; idle?: boolean; sid?: string; draft?: string | null };
export interface SidePort {
  key: string; // GET /side の答えの欄の名前 (画面が読む。"herdr" | "rex")
  label: string; // 『〜に聞けない』の名前
  flushOnly?: true; // 打つのは照らし合わせの flushQueue だけ (/side/send もいつも列に積む。立ち上がったと分かった回にも打たない)
  leftover?: true; // 場所が居なくなっても止める口を通す (空になった専用の session が残りうる)
  owns(b: SideBranch): boolean;
  home(meta: Ref): ({ sock: string | null } & Ref) | null; // 元の会話の記録がこの場所か。返すのは起こす時に渡す場所 (sock = サイドチャットの socket に書く値)
  seed(home: Ref): Pick<SideBranch, "rex">; // 新しいサイドチャットに足す場所の欄 (socket は home の sock)
  down(home: Ref): Promise<string | null>; // 起こせない理由 (null = 起こせる)。GET /side の答えの欄にもなる
  pre?(home: Ref, sid: string): Promise<{ cwd: string } | { why: string }>; // 列に入る前の確かめ (Rex: 元の会話の Claude と作業フォルダ)
  start(b: SideBranch, home: Ref, pre: { cwd: string } | null, cmd: string, all: SideBranch[], ctx: SideCtx): Promise<void>; // 起こす。場所が分かったらすぐ b に書いて ctx.save
  markOf?(b: SideBranch): string | null | undefined; // サイドチャットの印 (side-sids.txt。Rex の block)
  recMark?(r: Ref): string | null | undefined; // 記録の印 (同上)
  from(b: SideBranch, r: Ref, t?: number): boolean; // 記録がこのサイドチャットの場所から来たか。t = 記録の時刻 (herdr は起こす 1 秒前より後だけ。省くと時刻を見ない)
  warm?(b: SideBranch): Promise<unknown>; // 列に入る前に聞いておく (Rex。固まると 2 秒かかる)
  now(b: SideBranch, ctx: SideNowCtx): Promise<SideNow>; // 今も同じサイドチャットが居るか (会話 ID も覚える)
  look(b: SideBranch, fresh: boolean): Promise<SideLook>; // 様子だけ。fresh でない時は Rex が warm の答えを使う
  target(b: SideBranch): Target; // 打つ先 (terminal.ts の submit・inputText に渡す)
  stop(b: SideBranch, exit: boolean, mark: SideCtx["mark"]): Promise<void>; // 止めて場所を閉じる。exit = 入力待ちなら /exit を打ってよい。閉じられなければ投げる
  claude(b: SideBranch, fresh: boolean): Promise<{ pid: number; sid: unknown; idle: boolean; since: number } | null>; // サイドチャットの Claude の pid の記録。idle は status が "idle" の時だけ。since = その様子になった時刻
  calm?(b: SideBranch): Promise<boolean>; // 自動で止める直前に場所でも見る (herdr: 入力待ちで tab に pane が 1 つ)
  vacate(b: SideBranch, s: "shell" | "gone"): Promise<boolean | null>; // 自動で止めた後の閉じ方: true = 閉じる / false = 閉じずに済ます / null = 次の回に
  parentSeen(sid: string, up?: number): Promise<{ s: "here"; pid: number } | { s: "gone" | "unknown" }>; // 元の会話が居るか (peer-claude.ts)
  elsewhere(): Promise<boolean | null>; // 別の置き場で動く Claude があるか (peer-claude.ts)
  pidAlive(pid: number): boolean; // (peer-claude.ts)
}
// 並びが優先: herdr → Rex → Orca の端末。記録は herdr_pane があれば herdr、Rex の block (Orca の端末も pane も無い時だけ。core.ts rexOf) なら Rex、ほかは全部 Orca の端末 (最後の受け手)。
// 作業役の印 (group) も herdr の印を先に見て、無ければ Orca の作業役の一覧 (docs/rebuild/rules.md の会話の表)
export const PLACE_PARTS: Place[] = [herdr, rex, orca];
export const placeOf = (ref: Ref): Place => PLACE_PARTS.find((p) => p.owns(ref))!;
export const placeAt = (t: Target): Place => PLACE_PARTS.find((p) => p.targets(t))!;
export const placeSeen = (spot: { ref: Ref; handle: string | null; agent?: string; sid?: string | null }, a: Answers): Seen => Object.assign({}, ...PLACE_PARTS.map((p) => p.alive(spot, a)).reverse());
export function placeGroup(ref: Ref, key: string, sub: unknown, a: Answers): string | null {
  for (const p of PLACE_PARTS) { const g = p.group?.(ref, key, sub, a); if (g != null) return g; }
  return null;
}
export async function placeHeld(perm: PermRec, now: number): Promise<boolean | null> {
  const kinds = new Set([peerOfBy(perm.conv.by).agent ?? "claude"]); // その許可待ちの相手の種類だけ (Claude の許可待ちを agy の blocked で残さない。agent の無い相手は前どおり claude)
  for (const p of PLACE_PARTS) { const v = await p.held?.(perm, now, kinds); if (v !== undefined) return v; }
  return null;
}
// 行が決まった後の問いは一覧の順に 1 つずつ。次の場所には、前の場所の group に当たった行を渡さない
export async function placeAsk(a: Answers, rows: AskInput["rows"], perms: AskInput["perms"]): Promise<void> {
  for (const p of PLACE_PARTS) {
    await p.ask?.(a, { rows, perms });
    rows = rows.filter((r) => p.group?.(r.place.ref, r.place.key, r.sub, a) == null);
  }
}
export const placeFocus = (handle: string) => PLACE_PARTS.find((p) => p.focus)?.focus!(handle);
// 新しい会話を起こす場所: 送り先 (near) がその場所の会話ならそこ (Rex)、フォルダの一覧をその場所から作ったならそこ (by。herdr も Orca も止まっていて Rex だけの時)、ほかは一覧で最初に起こせる場所 (herdr)
export const placeStarter = (near: unknown, by: string | null): Place =>
  PLACE_PARTS.find((p) => p.start && (p.startsFor?.(near) || p.via === by)) ?? PLACE_PARTS.find((p) => p.start)!;
export async function placeRoute(req: Request, path: string): Promise<Response | null> {
  for (const p of PLACE_PARTS) { const r = await p.route?.(req, path); if (r) return r; }
  return null;
}
export const SIDE_PARTS: SidePort[] = PLACE_PARTS.flatMap((p) => (p.side ? [p.side] : []));
export const sideOf = (b: SideBranch): SidePort => SIDE_PARTS.find((p) => p.owns(b))!;
export function sideHome(meta: Ref): { side: SidePort; at: { sock: string | null } & Ref } | null {
  if (meta.agent_kind === herdrAgent.by) return null; // agy の会話からはサイドチャットを起こさない (agy の pane に Claude を起こさない)
  for (const side of SIDE_PARTS) { const at = side.home(meta); if (at) return { side, at }; }
  return null;
}
