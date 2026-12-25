// フォルダの一覧: GET /worktrees の元と POST /new の許可リスト
import { paneFolders } from "./place-herdr.ts";
import { worktreeList } from "./place-orca.ts";
import { rexFolderList } from "./place-rex.ts";

// Orca が取れない時は null。Orca が取れない時だけ herdr の pane の cwd、herdr も取れない時は Rex で前面が Claude の block の cwd で代える: 今開いてあるフォルダだけを許可リストに入れる
// by = 一覧を作った部品の名前 (POST /new はその部品に起こす。parts.ts placeStarter)。empty = 空の時に一覧を開かずに出す文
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
// 順は herdr の workspace の番号順 (user が herdr で並べた順。rmv は持たない)。どの workspace にも当たらない path は後ろ
// x-rmv-fixed = 先頭の何件がこの固定順か (残りは画面が最近の返事の順に並べる)。herdr が取れない時は Orca の順のまま全件を固定にする
export async function worktrees(): Promise<Response> {
  const { paths, empty } = await folders();
  if (!paths) return new Response("orca worktree list failed", { status: 502 });
  if (!paths.length && empty) return new Response(empty, { status: 502 }); // 画面は本文を送信欄の下に出す
  const order = await paneFolders.order(paths);
  const hit = order ? paths.filter((p) => order.has(p)).sort((a, b) => order.get(a)! - order.get(b)!) : paths; // sort は安定: 同じ workspace の中は元の順
  const body = order ? [...hit, ...paths.filter((p) => !order.has(p))] : paths;
  return Response.json(body, { headers: { "cache-control": "no-store", "x-rmv-fixed": String(hit.length) } });
}
