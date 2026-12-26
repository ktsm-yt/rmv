// 本文エリアが止まった時の記録 (docs/config.md)。画面 (ui/stall-log.js) が 3 秒より長くかかった回だけ送る行に、その本文の要求が server に届いていたかを足して state/body-stall.jsonl に書く
// 本文・依頼文の字・パス・会話名は受けず、書かない。控えに持つのは、画面が本文の要求に付けた印 (x-rmv-body = 画面ごとの乱数-通し番号) と時刻だけ
import { closeSync, constants as C, fstatSync, openSync, renameSync, writeSync } from "node:fs";
import { ORIGINS, STATE } from "./core.ts";

const FILE = `${STATE}/body-stall.jsonl`, MAX = 1_000_000; // 超える時は .1 へ移して (前の .1 は消える) 書き直す
const RING = 300, SEEN = 1000;
const run = Date.now();
type Read = { id: string; at: number; t0: number; took: number | null }; // at = 届いた時刻、took = 応答を返すまでの ms (まだなら null)
const ring: Read[] = [];
let ringFrom = run; // 控えに全部残っているのは、この時刻より後に届いた分
const open = { lists: 0, bodies: 0, pics: 0 }; // まだ返していない本数。pics = 印の無い本文 (図集め・古い画面・ほかの道具)
const seen = new Set<string>(); // 書いた行。画面は送れたか分からない行を送り直す

// イベントループの遅れ: 1 秒の時計が予定より遅れた ms。詰まりが解けた後に行が届くので、直近 30 回の最大を出す
const lates: number[] = [];
let due = performance.now() + 1000;
setInterval(() => {
  const now = performance.now();
  lates.push(Math.max(0, now - due));
  if (lates.length > 30) lates.shift();
  due = now + 1000;
}, 1000).unref();
const lag = () => Math.round(Math.max(0, performance.now() - due, ...lates));

type Handle<A extends unknown[]> = (req: Request, ...rest: A) => Promise<Response>;
// 一覧と本文の要求に、届いた時刻と返した時刻を控える。応答は変えない
export const watchReads = <A extends unknown[]>(handle: Handle<A>): Handle<A> => async (req, ...rest) => {
  const { pathname } = new URL(req.url), tag = req.headers.get("x-rmv-body");
  const kind = pathname === "/history" ? "lists" : !pathname.startsWith("/history/") ? null : tag && /^[0-9a-f]{8}-\d{1,9}$/.test(tag) ? "bodies" : "pics";
  if (!kind) return handle(req, ...rest);
  const read: Read = { id: tag ?? "", at: Date.now(), t0: performance.now(), took: null };
  if (kind === "bodies" && ring.push(read) > RING) ringFrom = ring.shift()!.at;
  open[kind]++;
  try { return await handle(req, ...rest); } finally { open[kind]--; read.took = Math.round(performance.now() - read.t0); }
};

const isMs = (x: unknown) => Number.isInteger(x) && (x as number) >= 0 && (x as number) < 1e9;
const orNull = (ok: (x: any) => boolean) => (x: any) => x === null || ok(x);
const oneOf = (...xs: unknown[]) => (x: any) => xs.includes(x);
type Shape = Record<string, (x: any) => boolean>;
const fits = (v: any, shape: Shape): boolean => !!v && typeof v === "object" && Object.keys(v).length === Object.keys(shape).length && Object.entries(shape).every(([k, ok]) => Object.hasOwn(v, k) && ok(v[k]));
const COUNTS: Shape = { list: isMs, body: isMs, pics: isMs, other: isMs };
const STEPS: Shape = { text: orNull(isMs), show: orNull(isMs), diagram: orNull(isMs) };
const COMMON: Shape = {
  page: (x) => typeof x === "string" && /^[0-9a-f]{8}$/.test(x), n: isMs,
  at: (x) => Number.isInteger(x) && x > 1e12 && x < 1e13, ms: isMs,
  stage: oneOf("head", "text", "show", "diagram"), steps: (x) => fits(x, STEPS), over: oneOf(true, false),
};
const ROW: Record<string, Shape> = {
  slow: { e: oneOf("slow"), ...COMMON, late: isMs, open: (x) => fits(x, COUNTS), list: orNull(isMs), order: oneOf(true, false), vis: oneOf("visible", "hidden", "prerender"), clk: orNull((x) => Number.isInteger(x) && Math.abs(x) < 1e12) },
  end: { e: oneOf("end"), ...COMMON, how: oneOf("shown", "dropped", "failed", "left"), code: orNull((x) => Number.isInteger(x) && x >= 100 && x < 600), sendWait: orNull(isMs), firstByte: orNull(isMs), proto: orNull(oneOf("http/1.0", "http/1.1", "h2", "h3", "other")) },
};
type Row = { e: string; page: string; n: number; at: number; ms: number };
const isRow = (v: any): v is Row => typeof v?.e === "string" && Object.hasOwn(ROW, v.e) && fits(v, ROW[v.e]);

// その本文の要求は届いているか。wait = 画面が始めてから届くまで (画面と server の時計の差を含む)、took = 届いてから返すまで、age = 届いてからこの行を受けるまで
function reqOf(row: Row) {
  const start = row.at - row.ms, r = ring.findLast((r) => r.id === `${row.page}-${row.n}`);
  if (!r) return { s: start < ringFrom ? "unknown" : "none" }; // unknown = 起動し直した・控えからあふれた
  return { s: r.took === null ? "open" : "done", wait: r.at - start, took: r.took, age: Math.round(performance.now() - r.t0) };
}

function put(text: string): void {
  const line = Buffer.from(text);
  for (const again of [true, false]) {
    const fd = openSync(FILE, C.O_WRONLY | C.O_APPEND | C.O_CREAT | C.O_NOFOLLOW | C.O_NONBLOCK, 0o600);
    try {
      const s = fstatSync(fd);
      if (!s.isFile() || s.nlink !== 1 || s.uid !== process.getuid!() || (s.mode & 0o7777) !== 0o600) throw Error("自分だけが読める普通のファイルでない");
      if (!again || s.size === 0 || s.size + line.length <= MAX) { writeSync(fd, line); return; }
      renameSync(FILE, `${FILE}.1`);
    } finally { closeSync(fd); }
  }
}

// POST /stall [行, …]: 決めた項目と値にちょうど合う行だけ書く。合わない行が混ざっていれば 400
export async function stall(req: Request): Promise<Response> {
  const origin = req.headers.get("origin") ?? "";
  if (!ORIGINS.has(origin)) return new Response("forbidden origin", { status: 403 });
  const text = await req.text();
  if (text.length > 40_000) return new Response("too long", { status: 400 });
  let rows: unknown;
  try { rows = JSON.parse(text); } catch { return new Response("bad json", { status: 400 }); }
  if (!Array.isArray(rows)) return new Response("bad rows", { status: 400 });
  const ua = req.headers.get("user-agent") ?? "";
  const app = /AppleWebKit\//.test(ua) && !/Safari\//.test(ua) ? "float" : "browser"; // Float は印を持たないので、Safari と名乗らない WebKit (WKWebView) を Float とみる
  const good = rows.filter(isRow).filter((r) => !seen.has(`${r.page}-${r.n}-${r.e}`));
  const srv = { run, lag: lag(), ...open };
  try { if (good.length) put(good.map((r) => JSON.stringify({ v: 1, ts: new Date().toISOString(), app, origin, req: reqOf(r), srv, ...r }) + "\n").join("")); }
  catch (e) { console.error(`body-stall.jsonl: 書けない (${e})`); return new Response("cannot write", { status: 500 }); }
  for (const r of good) seen.add(`${r.page}-${r.n}-${r.e}`);
  for (const k of seen) { if (seen.size <= SEEN) break; seen.delete(k); }
  return new Response(null, { status: rows.every(isRow) ? 204 : 400 });
}
