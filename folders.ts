// フォルダの一覧 (本体): GET /worktrees の元と POST /new の許可リスト。
// 読むのは 2 つだけ: Orca の worktree の一覧 (place-orca.ts の worktreeList) と herdr の pane のフォルダ (place-herdr.ts の paneFolders: 今開いている pane の cwd と workspace の番号順)
import { paneFolders } from "./place-herdr.ts";
import { worktreeList } from "./place-orca.ts";

// orca の worktree path 一覧。取れない時は null。60 秒 memo (terminal list と同じ方式)
// Orca が取れない (無い) 時だけ herdr の pane の cwd 一覧で代える: 今 herdr に開いてあるフォルダだけを許可リストに入れる (Orca がある環境の一覧は変えない)
const WT_TTL = Number(process.env.RMV_WT_TTL_MS ?? 60000); // env はテストでキャッシュを切る用
let wtCache: { at: number; paths: string[] | null } | null = null;
export async function worktreePaths(): Promise<string[] | null> {
  if (wtCache && Date.now() - wtCache.at < WT_TTL) return wtCache.paths;
  let paths = await worktreeList();
  if (!paths) paths = await paneFolders.list();
  wtCache = { at: Date.now(), paths };
  return paths;
}
// 一覧の順は herdr の workspace の番号順 (順の正本は user が herdr で並べた順。rmv は持たない)。どの workspace にも当たらない path は後ろ。
// x-rmv-fixed = 先頭の何件がこの固定順か (残りは画面が最近の返事の順に並べる)。herdr が取れない (Orca だけ) 時は Orca の順のまま全件を固定にする
export async function worktrees(): Promise<Response> {
  const paths = await worktreePaths();
  if (!paths) return new Response("orca worktree list failed", { status: 502 });
  const order = await paneFolders.order(paths);
  const hit = order ? paths.filter((p) => order.has(p)).sort((a, b) => order.get(a)! - order.get(b)!) : paths; // sort は安定: 同じ workspace の中は元の順
  const body = order ? [...hit, ...paths.filter((p) => !order.has(p))] : paths;
  return Response.json(body, { headers: { "cache-control": "no-store", "x-rmv-fixed": String(hit.length) } });
}
