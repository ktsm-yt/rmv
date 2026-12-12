// 部品の一覧と口の型。相手 (Claude・Codex・Orca の Bot・汎用の相手) ごとに違う所は peer-*.ts の部品に置き、本体 (server.ts・here.ts) はこの一覧から引く。
// 相手を足す時は peer-*.ts を 1 つ作り、PEER_PARTS に 1 行足す (並びは下の注釈)。
// ponytail: 場所の部品 (herdr・Orca の端末・Rex の生死・送る・書きかけ) の口はまだ無い。使う所と一緒に足す (docs/rebuild/contracts.md の付録の表)
import type { Perm, SendTarget } from "./core.ts";
import { claude } from "./peer-claude.ts";
import { codex } from "./peer-codex.ts";
import { generic } from "./peer-generic.ts";
import { orcaBot } from "./peer-orca-bot.ts";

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
  owns(row: Row): boolean; // /history の行がこの相手か (行の印で見る)
  can(row: Row): Can; // 行でできる事・相手の表示名・送り方
  marks?(conv: Conv): Record<string, unknown>; // here.ts hereOf が返事の行に足す印 (Here の extra)
  deliver?(s: Sending): Promise<Response>; // 場所 (端末) を通らずに自分で送る相手だけ
  check?(t: SendTarget, sid: string, perm: (session: string) => Promise<unknown>): Promise<Response | null>; // 外からの合図・モデル切り替えを打つ直前の確かめ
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
