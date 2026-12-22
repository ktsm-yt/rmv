// 一時の計測 (RMV_PANE_COUNT=1 の時だけ。docs/config.md)。状態だけの行の本文の取得 1 本ごとの開始・15 秒たっても終わらない・終わりと、
// その行を選んだ画面が開いていて作業中なのに取得が来ない区間を state/pane-read.jsonl に足す。取得は止めない。本文・パス・pane の名前は書かない
import { closeSync, constants as C, fstatSync, lstatSync, openSync, writeSync } from "node:fs";
import { ORIGINS, STATE } from "./core.ts";
import type { ListRow } from "./parts.ts";

const FILE = `${STATE}/pane-read.jsonl`, MAX = 5_000_000;
const WAIT = 15_000; // Bun が黙った接続を切り終える約 14 秒より後
const GAP = 8_000, LOST = 10_000, BEAT = 600_000; // GAP: 区間と数える長さ / LOST: 一覧の取得 (2 秒ごと) がこれだけ途絶えたら、開いているとは見ない
const run = Date.now(), rows = new Map<string, number>();
type Open = { row: number; base: number; last: number; at: number; c: number; said: boolean };
const opens = new Map<string, Open>();
let uncertain = false;
let fd = -1, full = false, size = 0, n = 0, lists = 0, work = 0, beatAt = performance.now();

function stop(why: string): void {
  if (fd >= 0) try { closeSync(fd); } catch {}
  fd = -1;
  console.error(`pane-read.jsonl: ${why}ので、この起動 (run ${run}) では数えない`);
}
function safeFile() {
  const s = fstatSync(fd);
  return s.isFile() && s.nlink === 1 && s.uid === process.getuid!() && (s.mode & 0o7777) === 0o600;
}
// 開始の行が herdr を呼ぶ前に残るよう、その場で書き切る。失敗しても投げない
function put(row: Record<string, unknown>, head = ""): void {
  if (fd < 0) return;
  try {
    const line = Buffer.from(head + JSON.stringify({ v: 1, run, ...row }) + "\n");
    if (!safeFile() || writeSync(fd, line) !== line.length) return stop("安全に書き切れない");
    size += line.length;
  } catch { return stop("書けない"); }
  if (!full && size >= MAX) { full = true; put({ e: "full", at: Date.now() }); } // 始めた分の終わりの行は、この後も書く
}
const rowNo = (name: string) => { if (!rows.has(name)) rows.set(name, rows.size + 1); return rows.get(name)!; };
// 送ってきた画面の URL の ? より後ろ (選んでいる行 s・モード・絞り込み)。比べるだけで書かない
function pageOf(req: Request) {
  try {
    const ref = req.headers.get("referer") ?? "";
    const page = new URL(ref);
    // 中継で Host が変わっても、画面が送った許可済みの URL だけを見る。
    if (!ORIGINS.has(page.origin) || page.pathname !== "/" || !ref.startsWith(page.origin + "/") || page.hash) return null;
    decodeURIComponent(page.search); // URLSearchParams は壊れたエスケープも受け入れる
    if (["s", "mode", "repo"].some(k => page.searchParams.getAll(k).length > 1)) return null;
    return page.searchParams;
  } catch { return null; }
}
// 一覧だけの欠けや絞り込みも、区間なしと区別する。大量に続いても beat ごとに一度。
function unknownList() {
  if (!uncertain) put({ e: "uncertain", at: Date.now() });
  uncertain = true;
}
function leave(name: string, o: Open, why: string): void {
  opens.delete(name);
  if (o.said) put({ e: "gapend", row: o.row, at: o.at, ms: Math.round(o.last - o.base), c: o.c, why });
}

if (process.env.RMV_PANE_COUNT === "1") {
  // core.ts と launchd/harness-rmv は旧名 RMX_* を RMV_* に写す。旧名がある時は、どちらから来たか分からないので数えない
  if (process.env.RMX_PANE_COUNT !== undefined) stop("旧名 RMX_PANE_COUNT がある");
  else try {
    const dir = lstatSync(STATE);
    if (!dir.isDirectory() || dir.uid !== process.getuid!() || (dir.mode & 0o022)) throw Error();
    fd = openSync(FILE, C.O_WRONLY | C.O_APPEND | C.O_CREAT | C.O_NOFOLLOW | C.O_NONBLOCK, 0o600);
    size = fstatSync(fd).size;
    if (!safeFile()) stop("自分だけが読める普通のファイルでない");
    else if (size >= MAX) stop("上限に達している");
  } catch { stop("開けない"); }
  put({ e: "boot", at: run }, "\n");
  if (fd >= 0) setInterval(() => {
    if (fd < 0) return;
    const now = performance.now();
    for (const [name, o] of opens) if (now - o.last > LOST) leave(name, o, "lost");
    if (full || now - beatAt < BEAT) return;
    put({ e: "beat", at: Date.now(), lists, work: Math.round(work) });
    uncertain = false; lists = work = 0; beatAt = now;
  }, 1_000).unref();
}

export function countRead(name: string, req: Request) {
  try { return begin(name, req); } catch { stop("取得を数えられない"); }
}
function begin(name: string, req: Request) {
  if (fd < 0 || full) return null;
  const o = opens.get(name);
  if (o) {
    const now = performance.now(), lost = now - o.last > LOST;
    leave(name, o, lost ? "lost" : "read");
    if (!lost && !full) opens.set(name, { ...o, base: now, c: 0, said: false });
  }
  if (fd < 0 || full) return null;
  const id = { n: ++n, row: rowNo(name) }, t0 = performance.now(), ms = () => Math.round(performance.now() - t0);
  let get: number | null = null, gc: number | null = null, cut: number | null = null;
  req.signal.addEventListener("abort", () => { cut ??= ms(); }, { once: true });
  put({ e: "start", ...id, at: Date.now() });
  if (!full && pageOf(req)?.get("s") !== name.slice(0, -3)) put({ e: "noref", n: id.n }); // この画面の区間は見えない
  const timer = setTimeout(() => put({ e: "wait", ...id, at: Date.now(), ms: ms(), get, gc, cut }), WAIT);
  return {
    got: (code: number) => { get = ms(); gc = code; },
    end: (s: number) => { clearTimeout(timer); put({ e: "end", ...id, at: Date.now(), ms: ms(), get, gc, s, cut }); },
  };
}

// 一覧の取得 1 本。返した関数に、画面へ返す行を渡す。応答は変えない
export function listSeen(req: Request): ((out: ListRow[]) => void) | undefined {
  if (fd < 0 || full) return;
  if (!req.headers.has("x-rmv-notices") || new URL(req.url).searchParams.has("repo")) return; // 画面の 2 秒ごとの取得は Referer と印を持ち、?repo= を付けない
  const q = pageOf(req);
  if (!q) { unknownList(); return; }
  const s = q.get("s") ?? "", repo = q.get("repo")?.toLowerCase();
  const look = (out: ListRow[]) => {
    if (fd < 0 || full) return; // 一覧を作っている間に上限に達した時も、新しい区間を始めない
    lists++;
    if (!s.startsWith("agent-pane-")) return;
    if (["bots", "agents"].includes(q.get("mode") ?? "")) return unknownList();
    const name = s + ".md", now = performance.now(), row = out.find((e) => e.paneOnly && e.session === s);
    if (row && repo && row.repo.toLowerCase() !== repo) return unknownList(); // 絞り込みで本文に出ていない
    let o = opens.get(name);
    if (o && now - o.last > LOST) { leave(name, o, "lost"); o = undefined; }
    if (row?.status !== "working") { if (o) leave(name, o, row ? "status" : "gone"); return; }
    if (!o) { opens.set(name, { row: rowNo(name), base: now, last: now, at: Date.now(), c: 1, said: false }); return; }
    if (o.c && now - o.last < 1000) unknownList(); // 同じ行を複数画面で見ている可能性
    work += now - o.last; o.last = now; o.at = Date.now(); o.c++;
    if (!o.said && now - o.base >= GAP) { o.said = true; put({ e: "gap", row: o.row, at: o.at, ms: Math.round(now - o.base) }); }
  };
  return (out) => { try { look(out); } catch { stop("一覧を数える所で失敗した"); } }; // 全部の行の一覧が通る口なので、失敗しても一覧は返す
}
