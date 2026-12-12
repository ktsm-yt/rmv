// 部品の一覧と口の型。相手 (Claude・Codex・Orca の Bot・汎用の相手) ごとに違う所は peer-*.ts の部品に置き、本体 (server.ts・here.ts) はこの一覧から引く。
// 相手を足す時は peer-*.ts を 1 つ作り、PEER_PARTS に 1 行足す (並びは下の注釈)。
// ponytail: 場所の部品 (herdr・Orca の端末・Rex の生死・送る・書きかけ) の口はまだ無い。使う所と一緒に足す (docs/rebuild/contracts.md の付録の表)
import type { SendTarget } from "./core.ts";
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

export interface Peer {
  by: string; // 出来事の conv.by (events.ts)
  owns(row: Row): boolean; // /history の行がこの相手か (行の印で見る)
  can(row: Row): Can; // 行でできる事・相手の表示名・送り方
  marks?(conv: Conv): Record<string, unknown>; // here.ts hereOf が返事の行に足す印 (Here の extra)
  deliver?(s: Sending): Promise<Response>; // 場所 (端末) を通らずに自分で送る相手だけ
  check?(t: SendTarget, sid: string, perm: (session: string) => Promise<unknown>): Promise<Response | null>; // 外からの合図・モデル切り替えを打つ直前の確かめ
}

// 並びが優先: 行に印が 2 つ付く時は前の相手 (汎用の相手の行は bot も持つ)。Claude は最後で、どれにも当たらない行と一覧に無い by を受ける
export const PEER_PARTS: Peer[] = [generic, codex, orcaBot, claude];
export const peerOfRow = (row: Row): Peer => PEER_PARTS.find((p) => p.owns(row))!;
export const peerOfBy = (by: string): Peer => PEER_PARTS.find((p) => p.by === by) ?? claude;
