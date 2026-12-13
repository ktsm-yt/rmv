// フォルダの一覧 (本体): GET /worktrees の元と POST /new の許可リスト。
// 読むのは 3 つだけ: Orca の worktree の一覧 (place-orca.ts の worktreeList)、herdr の pane のフォルダ (place-herdr.ts の paneFolders: 今開いている pane の cwd と workspace の番号順)、
// Rex で動いている Claude のフォルダ (place-rex.ts の rexFolders。Orca も herdr も取れない時だけ)
import { paneFolders } from "./place-herdr.ts";
import { worktreeList } from "./place-orca.ts";
import { rexFolderList } from "./place-rex.ts";

// orca の worktree path 一覧。取れない時は null。60 秒 memo (terminal list と同じ方式)
// Orca が取れない (無い) 時だけ herdr の pane の cwd 一覧で代える: 今 herdr に開いてあるフォルダだけを許可リストに入れる (Orca がある環境の一覧は変えない)。
// herdr も取れない時は Rex で前面が Claude の block の cwd で代える (by = 一覧を作った部品の名前。POST /new はこの時その部品に起こす。parts.ts placeStarter。empty = 空の時に一覧を開かずに出す文)
const WT_TTL = Number(process.env.RMV_WT_TTL_MS ?? 60000); // env はテストでキャッシュを切る用
type Folders = { paths: string[] | null; by: string | null; empty?: string };
let wtCache: (Folders & { at: number }) | null = null;
export async function folders(): Promise<Folders> {
  if (wtCache && Date.now() - wtCache.at < WT_TTL) return wtCache;
  let paths = await worktreeList(), by: string | null = null, empty: string | undefined;
  if (!paths) paths = await paneFolders.list();
  if (!paths) { const rex = await rexFolderList(); if (rex) ({ paths, by, empty } = rex); }
  wtCache = { at: Date.now(), paths, by, empty };
  return wtCache;
}
// 一覧の順は herdr の workspace の番号順 (順の正本は user が herdr で並べた順。rmv は持たない)。どの workspace にも当たらない path は後ろ。
// x-rmv-fixed = 先頭の何件がこの固定順か (残りは画面が最近の返事の順に並べる)。herdr が取れない (Orca だけ) 時は Orca の順のまま全件を固定にする
export async function worktrees(): Promise<Response> {
  const { paths, empty } = await folders();
  if (!paths) return new Response("orca worktree list failed", { status: 502 });
  if (!paths.length && empty) return new Response(empty, { status: 502 }); // 一覧を開かずに理由を出す (画面は本文を送信欄の下に出す)
  const order = await paneFolders.order(paths);
  const hit = order ? paths.filter((p) => order.has(p)).sort((a, b) => order.get(a)! - order.get(b)!) : paths; // sort は安定: 同じ workspace の中は元の順
  const body = order ? [...hit, ...paths.filter((p) => !order.has(p))] : paths;
  return Response.json(body, { headers: { "cache-control": "no-store", "x-rmv-fixed": String(hit.length) } });
}
