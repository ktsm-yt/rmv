// 部品の一覧と口の型。相手 (Claude・Codex・Orca の Bot・汎用の相手) ごとに違う所は peer-*.ts の部品に置き、本体 (server.ts・here.ts) はこの一覧から引く。
// 相手を足す時は peer-*.ts を 1 つ作り、PEER_PARTS に 1 行足す (並びは下の注釈)。
// 場所 (herdr の pane・Rex の block・Orca の端末) ごとに違う所は place-*.ts の部品に置き、PLACE_PARTS に 1 行足す (並びは下の注釈)。
// 部品のファイル (peer-*.ts・place-*.ts) はここから値を import しない (型だけ)。ここは本体 (server.ts・here.ts・terminal.ts) だけが読む
import type { Perm, SendTarget, Term } from "./core.ts";
import type { PermRec, Rec } from "./events.ts";
import type { Run, Target } from "./terminal.ts";
import { claude } from "./peer-claude.ts";
import { codex } from "./peer-codex.ts";
import { generic } from "./peer-generic.ts";
import { orcaBot } from "./peer-orca-bot.ts";
import { herdr, type herdrAgents } from "./place-herdr.ts";
import { rex } from "./place-rex.ts";
import { orca, type WorkerApproval } from "./place-orca.ts";

// /history の行のうち、どの相手かを見分ける印と can を決めるのに読む所 (行はほかにも項目を持つ)
export type Row = { gen?: boolean; name: string; codex?: boolean; codexPane?: boolean; sid?: string | null; bot?: string | null; terminal?: boolean; session?: string };
export type Can = { can: Record<"send" | "keys" | "images" | "media" | "model" | "commands" | "alive", boolean>; peer: unknown; delivery: string | null };
export type SendOpt = { exact?: boolean; check?: (t: SendTarget) => Promise<Response | null>; extendCodexTimeout?: () => void };
// /send が受けた 1 通。meta = 送り先の記録 (記録の無い行 = Codex の pane・窓口役の Bot の仮の行は null)
export type Sending = { req: Request; name: string; meta: Record<string, any> | null; body: any; text: string; images: unknown[]; reset: boolean; opt: SendOpt };
type Conv = { id: string; who: { id: string; name: string } | null };
// /history の記録の行 (返事の行に変える前。botChat・botId・sub を持つ)。相手の rows・state が読む所だけ
export type HistItem = { name: string; ts: string | null; end?: unknown; sub: string | null; agent: unknown; bot: string | null; botChat: string | null; botId?: string | null };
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
  body?(name: string, req: Request): Promise<Response | null>; // ownsName の名前の本文。null = この相手は答えない (下の振り分けへ落とす)
  route?(req: Request, path: string): Promise<Response | null>; // 相手が持つ口 (/send より前に聞く)。null = この相手の口でない
  state?(items: HistItem[]): Map<string, Record<string, unknown>>; // 返事の行 (name) に足す相手の状態
  rows?(h: Promise<HistInput>, opt: { notices: boolean }): Promise<ListRow[]>; // 記録の外から出す行 (h を待たずに始めてよい)
  waiting?(ttl: number): Promise<Set<string>>; // 許可・質問の答えを待っている会話の sid (/sessions の deliverable)
}

// 並びが優先: 行に印が 2 つ付く時は前の相手 (汎用の相手の行は bot も持つ)。Claude は最後で、どれにも当たらない行と一覧に無い by を受ける。
// この並びが /history の行の並びにもなる (返事の行の後に、ここの順で各相手の rows: Codex の pane → Bot の許可待ち・窓口役の仮の行・知らせ)。ownsName・sendsName・route もこの順で最初に答えた相手
export const PEER_PARTS: Peer[] = [generic, codex, orcaBot, claude];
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
  rex: Map<string, boolean>; // block → 生きているか
  workers: ReadonlySet<string>; // Orca の作業役の端末
  approvals: Map<string, WorkerApproval | null>; // 作業役の許可待ちの鍵 → Orca のBot許可ボタン
  isSide: IsSide;
  kinds: ReadonlySet<string>; // herdr の答えに数える agent の種類 (PEER_AGENTS)
};
// ask に渡す行が決まった後の問い。rows = 前の場所の group に当たらなかった行 (今の here.ts の絞り)、perms = 開いている許可待ち (鍵つき)
export type AskInput = { rows: (Rec & { sub?: unknown })[]; perms: [string, PermRec][] };
// 1 行の見え方。答えない欄は書かない (一覧の前の場所の答えが勝つ。placeSeen)。placed = この記録はこの場所のもの (herdr の pane・Rex の block)
export type Seen = { alive?: boolean; title?: string | null; status?: string | null; lastOutputAt?: number | null; label?: string | null; root?: string; gone?: boolean; placed?: boolean };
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
  alive(spot: { ref: Ref; handle: string | null }, a: Answers): Seen | null; // 答えだけを見る (聞かない)
  group?(ref: Ref, key: string, sub: unknown, a: Answers): string | null; // メインでなく Agent 側に出す印
  held?(p: PermRec, now: number, kinds: ReadonlySet<string>): Promise<boolean | null | undefined>; // 許可待ちを今も待っているか (here.ts heldOf)。undefined = この場所の許可待ちでない
  focus?(handle: string): Promise<void>; // 送った後に Orca の端末へ戻す (Orca の端末だけ)
  start?(cwd: string, near: unknown): Promise<string>; // まっさらな会話を起こす (herdr だけ)
  ready?(meta: Ref, key: string, sid: string | null): Promise<boolean>; // /sessions の送れるか (Rex だけ)
  recheck?(meta: Ref): Promise<Response | null>; // /ext/deliver が送る前にキャッシュ無しで取り直す (Orca の端末だけ)
  route?(req: Request, path: string): Promise<Response> | null; // 場所が持つ口 (Orca の作業役の許可 /approve-worker)
}
// 並びが優先: herdr → Rex → Orca の端末。記録は herdr_pane があれば herdr、Rex の block (Orca の端末も pane も無い時だけ。core.ts rexOf) なら Rex、ほかは全部 Orca の端末 (最後の受け手)。
// 作業役の印 (group) も herdr の印を先に見て、無ければ Orca の作業役の一覧 (docs/rebuild/rules.md の会話の表)
export const PLACE_PARTS: Place[] = [herdr, rex, orca];
export const placeOf = (ref: Ref): Place => PLACE_PARTS.find((p) => p.owns(ref))!;
export const placeAt = (t: Target): Place => PLACE_PARTS.find((p) => p.targets(t))!;
export const placeSeen = (spot: { ref: Ref; handle: string | null }, a: Answers): Seen => Object.assign({}, ...PLACE_PARTS.map((p) => p.alive(spot, a)).reverse());
export function placeGroup(ref: Ref, key: string, sub: unknown, a: Answers): string | null {
  for (const p of PLACE_PARTS) { const g = p.group?.(ref, key, sub, a); if (g != null) return g; }
  return null;
}
export async function placeHeld(perm: PermRec, now: number): Promise<boolean | null> {
  for (const p of PLACE_PARTS) { const v = await p.held?.(perm, now, PEER_AGENTS); if (v !== undefined) return v; }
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
export const placeStarter = (): Place => PLACE_PARTS.find((p) => p.start)!;
export async function placeRoute(req: Request, path: string): Promise<Response | null> {
  for (const p of PLACE_PARTS) { const r = await p.route?.(req, path); if (r) return r; }
  return null;
}
