import { MAC, STATE, type Term } from "./core.ts";
import { readdir, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { ORCA } from "./terminal.ts";
import { herdrCwds, herdrOrder } from "./peer-herdr.ts";

// orca の worktree path 一覧 (GET /worktrees の元、POST /new の許可リスト)。取れない時は null。60 秒 memo (terminal list と同じ方式)
// Orca が取れない (無い) 時だけ herdr の pane の cwd 一覧で代える: 今 herdr に開いてあるフォルダだけを許可リストに入れる (Orca がある環境の一覧は変えない)
const WT_TTL = Number(process.env.RMV_WT_TTL_MS ?? 60000); // env はテストでキャッシュを切る用
let wtCache: { at: number; paths: string[] | null } | null = null;
export async function worktreePaths(): Promise<string[] | null> {
  if (wtCache && Date.now() - wtCache.at < WT_TTL) return wtCache.paths;
  let paths: string[] | null = null;
  try {
    const p = Bun.spawn([ORCA, "worktree", "list", "--json"], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    const list = code === 0 ? JSON.parse(out)?.result?.worktrees : null;
    // 同じ path は 1 つに: Orca は同じフォルダを指す登録が 2 つあると (改名前の名前の別名を足したまま隠した等) 同じ path を 2 回返す (2026-11-30 Usher → Ferment で ＋ 新規に Dev/Ferment が 2 行出た)
    if (Array.isArray(list)) paths = [...new Set(list.map((w) => w?.path).filter((x): x is string => typeof x === "string" && x.startsWith("/")))];
  } catch {}
  if (!paths) paths = await herdrCwds();
  wtCache = { at: Date.now(), paths };
  return paths;
}
// 一覧の順は herdr の workspace の番号順 (順の正本は user が herdr で並べた順。rmv は持たない)。どの workspace にも当たらない path は後ろ。
// x-rmv-fixed = 先頭の何件がこの固定順か (残りは画面が最近の返事の順に並べる)。herdr が取れない (Orca だけ) 時は Orca の順のまま全件を固定にする
export async function worktrees(): Promise<Response> {
  const paths = await worktreePaths();
  if (!paths) return new Response("orca worktree list failed", { status: 502 });
  const order = await herdrOrder(paths);
  const hit = order ? paths.filter((p) => order.has(p)).sort((a, b) => order.get(a)! - order.get(b)!) : paths; // sort は安定: 同じ workspace の中は元の順
  const body = order ? [...hit, ...paths.filter((p) => !order.has(p))] : paths;
  return Response.json(body, { headers: { "cache-control": "no-store", "x-rmv-fixed": String(hit.length) } });
}

// 送信後に端末タブへ戻す (キー入力をすぐ端末で続けられるように)。失敗しても送信は成功扱い: log だけ残す。
export async function focusTerminal(handle: string): Promise<void> {
  try {
    const p = Bun.spawn([ORCA, "terminal", "switch", "--terminal", handle, "--json"], { stdout: "ignore", stderr: "pipe" });
    const [err, code] = await Promise.all([new Response(p.stderr).text(), p.exited]);
    if (code !== 0) console.error(`orca terminal switch exit ${code}: ${err.trim()}`);
  } catch (e) {
    console.error(`orca terminal switch spawn failed: ${e}`);
  }
}
// Orca の `orchestration worker-start` が新しく作った端末の handle (作業役)。この端末の会話は Agent 側に出す。
// resource.ownershipState: owned / released = worker-start が作った端末 (開いている / 閉じた後)。external (人が開いた端末に仕事を渡した)・user_owned (人が引き取った)・resource 無し (dispatch だけ) はメインに残す。
// state/orca-workers.json に貯める: Orca が落ちている間・rmv の起動し直し・100 行を超えた分・`orchestration reset` の後も、過去の返事がメインに戻らない
// ponytail: 貯めた handle は消さない (1 件約 50 字、1 日 10 件で年 180KB)。重くなったら state/history と state/prompt に無い handle を落とす
const WORKERS = `${STATE}/orca-workers.json`;
const WORKERS_WAIT = 2000; // 初めて見る端末の時だけ /history が待つ上限
const savedWorkers = await Bun.file(WORKERS).json().catch(() => null);
export const workers = new Set<string>(Array.isArray(savedWorkers) ? savedWorkers.filter((h) => typeof h === "string") : []);
let workersSaved = JSON.stringify([...workers]); // ファイルに書けた中身。書けなかった時は次の取り直しでもう一度書く
export const workerAsked = new Set<string>(); // 一度 Orca に聞いた端末
let workersCall: { at: number; busy: boolean; done: Promise<void> } | null = null;
export function loadWorkers(maxAge: number): Promise<void> {
  if (workersCall && (workersCall.busy || Date.now() - workersCall.at < maxAge)) return workersCall.done;
  const call = { at: Date.now(), busy: true, done: Promise.resolve() };
  call.done = (async () => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      // ORCA_* があると一覧がその端末の Run に絞られる (botSend と同じく外す)。cwd からも端末が推定されるので、どの workspace でもない / で呼ぶ
      const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
      const p = Bun.spawn([ORCA, "orchestration", "worker-list", "--limit", "100", "--full", "--json"], { cwd: "/", env, stdout: "pipe", stderr: "ignore" });
      const result = await Promise.race([
        Promise.all([new Response(p.stdout).text(), p.exited]),
        new Promise<null>((resolve) => { timer = setTimeout(() => { p.kill(); resolve(null); }, WORKERS_WAIT); }),
      ]);
      const rows = result?.[1] === 0 ? JSON.parse(result[0])?.result?.workers : null;
      if (!Array.isArray(rows)) return;
      for (const r of rows.map((w) => w?.resource).reverse()) { // 新しい順に返るので古い順に当て、同じ端末は新しい行を正にする
        if (typeof r?.terminalHandle !== "string") continue;
        if (r.ownershipState === "owned" || r.ownershipState === "released") workers.add(r.terminalHandle);
        else workers.delete(r.terminalHandle);
      }
      const now = JSON.stringify([...workers]);
      if (now !== workersSaved) { await Bun.write(WORKERS, now); workersSaved = now; }
    } catch {} finally { clearTimeout(timer); call.busy = false; }
  })();
  return (workersCall = call).done;
}
let termCache: { at: number; terms: Term[] | null } | null = null;
export async function liveTerminals(maxAge: number): Promise<Term[] | null> {
  if (termCache && Date.now() - termCache.at < maxAge) return termCache.terms;
  let terms: Term[] | null = null;
  try {
    const p = Bun.spawn([ORCA, "terminal", "list", "--json"], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    const list = code === 0 ? JSON.parse(out)?.result?.terminals : null;
    if (Array.isArray(list)) terms = list.filter((t) => t?.connected && t?.writable);
  } catch {}
  termCache = { at: Date.now(), terms };
  return terms;
}

// (a) 今走っている対話 Claude の端末 handle: claude プロセスの環境変数 ORCA_TERMINAL_HANDLE の集合 (2026-09-29 実測、macOS の ps)。
// daemon / bg-pty-host / bg-spare / claude -p は対話でないので除く。ps が失敗したら null (判定不能)。キャッシュは liveTerminals と同じ
const PS = process.env.RMV_PS_BIN || "ps"; // env はテストの stub 差し替え用
const PS_ENV = MAC ? "-Eww" : "eww"; // 環境変数も出す印。Linux の ps に -E は無く、頭に - の無い e がそれ (Mac の e は別の意味)。hooks/stop-to-fragment.py の terminal_ids と同じ (片方だけ直さない)
let claudeCache: { at: number; handles: Set<string> | null; procs: { pid: string; env: string }[] | null } | null = null;
export async function claudeTerminals(maxAge: number): Promise<Set<string> | null> {
  if (claudeCache && Date.now() - claudeCache.at < maxAge) return claudeCache.handles;
  const procs = await claudeProcs();
  // herdr pane の Claude は herdr を起こした Orca 端末の handle を継ぐので数えない (pane の生死は herdr agent list で決める)。
  // 数えると同じ端末で直に起動して終わった Claude の記録が live に残る (2026-10-20 実害: 18:21 の Usher が herdr の 3 pane のせいで稼働中)
  const handles = procs && new Set(procs.filter((p) => !envOf(p.env, "HERDR_PANE_ID")).map((p) => envOf(p.env, "ORCA_TERMINAL_HANDLE")).filter((h): h is string => !!h));
  claudeCache = { at: Date.now(), handles, procs };
  return handles;
}
// 今走っている Claude のうち、pid ごとの記録 (~/.claude/sessions/<pid>.json) が status "waiting" (許可のダイアログ・質問への答え待ち) の会話の sessionId。
// /sessions の deliverable 用。ps は claudeTerminals のキャッシュ (LIVE_TTL) を使い回し、記録のファイルだけ毎回読む (走っている Claude の数だけ)。
// 一覧の表示用なので fail open: ps が失敗した・記録が読めない分は「待っていない」に倒す (打つ直前の extCheck が fail closed で止める)。
// ponytail: background セッションを映している対話側の待ち (parkedJobId 経由) は拾わない。それも打つ直前の extCheck が止める
export async function waitingSids(maxAge: number): Promise<Set<string>> {
  await claudeTerminals(maxAge);
  const out = new Set<string>();
  await Promise.all((claudeCache?.procs ?? []).map(async (p) => {
    const r = await Bun.file(`${ccSessionsDir(p.env)}/${p.pid}.json`).json().catch(() => null);
    if (r && typeof r.sessionId === "string" && String(r.pid ?? p.pid) === p.pid && r.status === "waiting") out.add(r.sessionId);
  }));
  return out;
}
// 今走っている対話 Claude の pid と環境変数 (PS_ENV を付けた ps の 1 行)。ps が失敗したら null。間に終了した pid は落とす
export async function claudeProcs(): Promise<{ pid: string; env: string }[] | null> {
  const run = async (args: string[]) => {
    const p = Bun.spawn([PS, ...args], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    return code === 0 ? out : null;
  };
  try {
    const out = await run(["-axo", "pid=,command="]);
    if (out === null) return null;
    const rows = out.split("\n").map((l) => l.trim().match(/^(\d+)\s+(.*)$/)).filter((m) => m && !/daemon|bg-pty-host|bg-spare| -p |--print/.test(m[2]));
    // Orca の作業役 (worker-start) は `/…/claude --output-format stream-json …` の形で動く。絶対パスの claude は env の handle が structworker_ の物だけ足す (Bot の会話など、ほかの絶対パスの claude は今までどおり数えない。item 263)
    // ponytail: 絶対パスの claude 1 つにつき ps を 1 回足す (Bot の会話が多いと増える)。重くなったら ps -Eww -axo の 1 回で全部の env を読む
    const pick = (re: RegExp) => rows.filter((m) => re.test(m![2])).map((m) => m![1]);
    const read = (pids: string[]) => Promise.all(pids.map(async (pid) => ({ pid, env: await run([PS_ENV, "-o", "command=", "-p", pid]).catch(() => null) })));
    const [bare, abs] = await Promise.all([read(pick(/^claude/)), read(pick(/^\/\S*\/claude(\s|$)/))]);
    return [...bare, ...abs.filter((p) => p.env && envOf(p.env, "ORCA_TERMINAL_HANDLE")?.startsWith("structworker_"))].flatMap((p) => (p.env ? [{ pid: p.pid, env: p.env }] : []));
  } catch { return null; }
}
export const envOf = (env: string, key: string) => env.match(new RegExp(`(?:^|\\s)${key}=(\\S+)`))?.[1] ?? null;

// 送り先の決定: 記録した handle は pane を閉じると死ぬ (orca send が terminal_not_writable で exit 1)。
// 生きていればそれ、死んでいれば同じ cwd で書ける端末のうち最後に出力があったもの、無ければ null。
// list 自体が失敗したら判定不能なので fail open で記録した handle をそのまま返す (従来の挙動)。
// exact = true (/ext/deliver だけが渡す) は代わりを探さない: 同じフォルダの別の Claude は別の会話なので、そこへ合図を打つと他の会話が注釈を受け取る
export async function resolveTerminal(meta: { terminal: string; cwd?: unknown }, exact = false): Promise<string | null> {
  const terms = await liveTerminals(0);
  if (!terms) return meta.terminal;
  if (terms.some((t) => t.handle === meta.terminal)) return meta.terminal;
  if (exact) return null;
  // 代わりは対話 Claude の端末だけ: 素のシェルに赤ペンの文 + Enter が入るとコマンドとして走る。ps が取れない時は代わりを探さない
  const claude = await claudeTerminals(0);
  const same = terms.filter((t) => typeof t.handle === "string" && t.worktreePath === meta.cwd && !!claude?.has(t.handle));
  same.sort((a, b) => (b.lastOutputAt ?? 0) - (a.lastOutputAt ?? 0));
  return same[0]?.handle ?? null;
}
// Claude Code の pid ごとの記録の置き場。その Claude の CLAUDE_CONFIG_DIR に従う。RMV_SESSIONS_DIR はテストの上書き口 (hooks/stop-to-fragment.py と同じ)
export function ccSessionsDir(env: string): string {
  return process.env.RMV_SESSIONS_DIR || `${envOf(env, "CLAUDE_CONFIG_DIR") || process.env.CLAUDE_CONFIG_DIR || `${homedir()}/.claude`}/sessions`;
}
// まだ動いているか。分からない時 (ほかの人の process など) は動いている側に倒す
export const pidAlive = (pid: number) => { try { process.kill(pid, 0); return true; } catch (e) { return (e as NodeJS.ErrnoException).code !== "ESRCH"; } };
// サイドチャットの元の会話 (sid) が居るか。Claude Code の pid ごとの記録だけで決める (herdr・Rex の一覧や rmv の記録は、聞けない・切り詰めた時に『居ない』と見えるので使わない)。up = 前に元の会話を見た pid。
// gone = 動いている記録が全部読めて、どれにも sid が無く、前に見た pid が終わったか別の会話に替わった。1 つでも欠ければ unknown (= 止めない)
export async function parentSeen(dir: string, sid: string, up?: number): Promise<{ s: "here"; pid: number } | { s: "gone" | "unknown" }> {
  const names = await readdir(dir).catch(() => null);
  if (!names) return { s: "unknown" };
  let mine: { parkedJobId?: unknown } | null = null, broken = false, here = 0;
  for (const n of names) {
    const pid = Number(/^(\d+)\.json$/.exec(n)?.[1]);
    if (!pid || !pidAlive(pid)) continue; // 消え残った記録は数えない
    const r = await Bun.file(`${dir}/${n}`).json().catch(() => null);
    if (typeof r?.sessionId !== "string") { broken = true; continue; }
    if (r.sessionId === sid && (!here || pid === up)) here = pid;
    if (pid === up) mine = r;
  }
  if (here) return { s: "here", pid: here };
  if (broken || !up) return { s: "unknown" };
  if (!pidAlive(up)) return { s: "gone" };
  return { s: mine && !mine.parkedJobId ? "gone" : "unknown" }; // Claude は動いているが記録が無い・会話を裏へ回しただけ、は unknown
}
// 別の置き場 (CLAUDE_CONFIG_DIR) で動く Claude が 1 つでもあるか (null = ps が読めない)。そこで元の会話を開き直していても dir には見えないので、true・null の時は『元の会話が居ない』と決めない
export async function claudeElsewhere(dir: string): Promise<boolean | null> {
  try {
    const p = Bun.spawn([PS, PS_ENV, "-axo", "command="], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    if (code !== 0) return null;
    const real = (d: string) => realpath(d).catch(() => d), mine = await real(dir); // ~/.claude が symlink の事があるので実体で比べる
    for (const l of out.split("\n")) if (/^(\S*\/)?claude(\s|$)/.test(l.trimStart()) && (await real(`${envOf(l, "CLAUDE_CONFIG_DIR") ?? `${homedir()}/.claude`}/sessions`)) !== mine) return true;
    return false;
  } catch { return null; }
}

// Orca の作業役の許可を rmv から通す (item 281)。Bot許可ボタンは Orca の知らせ (Run の受け箱の escalation) から作り、hook の記録 (state/perm) からは ID を取らない。
// 読む口は worker-list と inbox の 2 つ。どちらも 1 回 ORCA_WAIT まで待ち、過ぎたら子を kill する。inbox は読むだけで既読の印を付けない (Orca の getInbox は SELECT だけ)
const ORCA_WAIT = Number(process.env.RMV_ORCA_WAIT_MS ?? 5000); // env は試験で時間切れを早く起こす用。approve はこの 2 倍
type OrcaOut = { timeout: true } | { timeout: false; code: number; out: string; err: string };
async function orcaRun(args: string[], wait: number): Promise<OrcaOut> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    // loadWorkers と同じ: ORCA_* があると答えがその端末の Run に絞られるので外し、cwd からも推定されないよう / で呼ぶ
    const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
    const p = Bun.spawn([ORCA, ...args], { cwd: "/", env, stdout: "pipe", stderr: "pipe" });
    const r = await Promise.race([
      Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]),
      new Promise<null>((resolve) => { timer = setTimeout(() => { p.kill(); resolve(null); }, wait); }),
    ]);
    return r ? { timeout: false, out: r[0], err: r[1], code: r[2] } : { timeout: true };
  } catch (e) {
    return { timeout: false, code: -1, out: "", err: String(e) };
  } finally { clearTimeout(timer); }
}
// 読めた JSON の result。読めない (時間切れ・exit 0 以外・壊れた JSON・ok でない) は null
async function orcaRead(args: string[]): Promise<Record<string, unknown> | null> {
  const r = await orcaRun(args, ORCA_WAIT);
  if (r.timeout || r.code !== 0) return null;
  try { const j = JSON.parse(r.out); return j?.ok === true && j.result && typeof j.result === "object" ? j.result : null; } catch { return null; }
}
// 作業役の今の仕事: worker-list で dispatchStatus が dispatched の行がちょうど 1 つの時だけ (同じ handle の前の dispatch の行が残る事がある)
type Dispatch = { dispatchId: string; runId: string };
const dispatchOf = (workers: unknown[], handle: string): Dispatch | null => {
  const rows = workers.filter((w: any) => w?.agentTerminalHandle === handle && w?.dispatchStatus === "dispatched") as any[];
  return rows.length === 1 && typeof rows[0].dispatchId === "string" && typeof rows[0].runId === "string" ? { dispatchId: rows[0].dispatchId, runId: rows[0].runId } : null;
};
const readWorkers = async () => { const r = await orcaRead(["orchestration", "worker-list", "--limit", "100", "--full", "--json"]); return Array.isArray(r?.workers) ? (r.workers as unknown[]) : null; };
// payload は JSON の文字列。null の行 (作業役へ送った『Allowed: …』のメール等) と壊れた行は飛ばす
type Approval = { approvalId: string; state?: string; worker?: { handle?: string; dispatchId?: string }; summary?: { tool?: string; detail?: string }; allowedActions?: unknown; personOnly?: boolean; outcome?: { decision?: string } };
type Note = { type: string; seq: number; at: number; approval: Approval };
const readInbox = async (runId: string): Promise<Note[] | null> => {
  const r = await orcaRead(["orchestration", "inbox", "--run", runId, "--limit", "200", "--full", "--json"]);
  if (!Array.isArray(r?.messages)) return null;
  return (r.messages as any[]).flatMap((m) => {
    try {
      const a = JSON.parse(m?.payload)?.approval;
      return typeof a?.approvalId === "string" ? [{ type: String(m.type), seq: Number(m.sequence) || 0, at: Date.parse(m.created_at) || 0, approval: a }] : [];
    } catch { return []; }
  });
};
const mine = (a: Approval, handle: string, d: Dispatch) => a.worker?.handle === handle && a.worker?.dispatchId === d.dispatchId;
// Bot許可ボタンの行に出す文: hook (hooks/perm-state.py の summarize) と同じ規則で detail (JSON) から 1 つ取り出して 120 字。JSON でなければそのまま
const DETAIL_KEY: Record<string, string> = { Bash: "command", Edit: "file_path", Write: "file_path", Read: "file_path", NotebookEdit: "file_path", WebFetch: "url" };
function summarize(tool: string, detail: string): string {
  let v: unknown = detail;
  try {
    const ti = JSON.parse(detail);
    if (ti && typeof ti === "object") { v = ti[DETAIL_KEY[tool] ?? ""]; if (typeof v !== "string") v = Object.values(ti).find((x) => typeof x === "string") ?? ""; }
  } catch {}
  return String(v).replace(/\s+/g, " ").trim().slice(0, 120);
}
const canAllow = (a: Approval) => a.personOnly !== true && Array.isArray(a.allowedActions) && a.allowedActions.includes("allow");
// 一覧の行に付ける形。open = まだ答えの無い許可 (古い順)、allowedAt = この仕事で allow と答えた時刻 (Orca の created_at、秒まで)
export type WorkerApproval = { dispatchId: string; approvalId: string; tool: string; detail: string; personOnly: boolean; more: number } | { answered: true };
type Seen = { dispatchId: string; open: Approval[]; allowedAt: number[] };
async function readApprovals(handles: string[]): Promise<Map<string, Seen>> {
  const out = new Map<string, Seen>();
  const workers = await readWorkers();
  if (!workers) return out;
  const ds = new Map(handles.flatMap((h) => { const d = dispatchOf(workers, h); return d ? [[h, d] as const] : []; }));
  const inbox = new Map(await Promise.all([...new Set([...ds.values()].map((d) => d.runId))].map(async (r) => [r, await readInbox(r)] as const)));
  for (const [h, d] of ds) {
    const notes = inbox.get(d.runId);
    if (!notes) continue;
    const answered = new Set(notes.filter((n) => n.type === "status").map((n) => n.approval.approvalId));
    const open = notes.filter((n) => n.type === "escalation" && mine(n.approval, h, d) && !answered.has(n.approval.approvalId)).sort((a, b) => a.seq - b.seq).map((n) => n.approval);
    const allowedAt = notes.filter((n) => n.type === "status" && mine(n.approval, h, d) && n.approval.state === "answered" && n.approval.outcome?.decision === "allow").map((n) => n.at);
    out.set(h, { dispatchId: d.dispatchId, open, allowedAt });
  }
  return out;
}
// /history 用。結果は maxAge だけ持ち、同時の呼び出しは 1 本にまとめる (loadWorkers と同じ形)。待つのは初めて見る許可待ち (perm の id) がある時だけ。
// それ以外は手元の結果で返して裏で取り直す (Orca が止まっても一覧が止まるのは初めの 1 回の ORCA_WAIT まで)
let approvalsNow = new Map<string, Seen>();
const approvalAsked = new Set<string>();
let approvalsCall: { at: number; busy: boolean; done: Promise<void> } | null = null;
function loadApprovals(maxAge: number, handles: string[]): Promise<void> {
  if (approvalsCall && (approvalsCall.busy || Date.now() - approvalsCall.at < maxAge)) return approvalsCall.done;
  const call = { at: Date.now(), busy: true, done: Promise.resolve() };
  call.done = readApprovals(handles).then((m) => { approvalsNow = m; }).finally(() => { call.busy = false; });
  return (approvalsCall = call).done;
}
export async function workerApprovals(maxAge: number, perms: { id: string; terminal: string }[]): Promise<void> {
  if (!perms.length) return; // 作業役の許可待ちの記録が無ければ orca を呼ばない
  const unseen = perms.some((p) => !approvalAsked.has(p.id));
  const p = loadApprovals(unseen ? 0 : maxAge, [...new Set(perms.map((x) => x.terminal))]);
  if (unseen) { await p; for (const x of perms) approvalAsked.add(x.id); }
}
// 行の perm.approval。開いた許可があれば古い方をBot許可ボタンに。無くて、記録 (ts) の後に allow と答えていれば answered (tool が終わるまで『許可済み』のまま)。どちらも無ければ null (今の札)
export function workerApproval(handle: string, ts: string): WorkerApproval | null {
  const s = approvalsNow.get(handle);
  if (!s) return null;
  const a = s.open[0];
  if (a) {
    const tool = a.summary?.tool ?? "";
    return { dispatchId: s.dispatchId, approvalId: a.approvalId, tool, detail: summarize(tool, a.summary?.detail ?? ""), personOnly: !canAllow(a), more: s.open.length - 1 };
  }
  const since = Math.floor(Date.parse(ts) / 1000) * 1000; // created_at は秒まで。記録と同じ秒の答えも数える
  return s.allowedAt.some((t) => t >= since) ? { answered: true } : null;
}
// 押された時: キャッシュを使わず取り直して照らし、Bot許可ボタンの 1 件だけを approve する。どれかが外れたら orca approve を打たない
const ON_HINT = "Orca の設定『Let coordinators approve worker permission prompts』を ON にすると rmv から押せる (Orca の設定 → Orchestration)";
const PERSON = "この許可は人しか押せない。PC の Orca で押して";
const text = (body: string, status: number) => new Response(body, { status });
export async function approveWorker(handle: string, dispatchId: string, approvalId: string): Promise<Response> {
  const workers = await readWorkers();
  if (!workers) return text("Orca から読めない", 503);
  const d = dispatchOf(workers, handle);
  if (!d || d.dispatchId !== dispatchId) return text("作業役の仕事が変わった", 409);
  const notes = await readInbox(d.runId);
  if (!notes) return text("Orca から読めない", 503);
  const a = notes.find((n) => n.type === "escalation" && n.approval.approvalId === approvalId && mine(n.approval, handle, d))?.approval;
  if (!a) return text("Orca にこの許可が無い", 409);
  if (notes.some((n) => n.type === "status" && n.approval.approvalId === approvalId)) return text("もう答えが出ている", 409);
  if (!canAllow(a)) return text(PERSON, 409);
  const r = await orcaRun(["orchestration", "approve", "--dispatch", dispatchId, "--prompt", approvalId, "--reason", "Allowed by the user from rmv.", "--from", `run:${d.runId}`, "--json"], ORCA_WAIT * 2);
  // approve が Orca に届いた後に切れた恐れがある。押し直すと照らしの『もう答えが出ている』で止まる
  if (r.timeout) return text("Orca の返事が来ない。Orca で通ったか見て", 504);
  let j: any = null;
  try { j = JSON.parse(r.out); } catch {}
  if (r.code === 0 && j?.ok === true) { approvalsCall = null; return Response.json(j.result ?? {}); } // 次の一覧は取り直す (押せるボタンのまま返さない)
  // 断りは標準出力の {ok:false, error:{code, message}}。設定 OFF と人しか押せない許可は code が同じなので文の頭で分ける (Orca の文が変われば ON を勧めない側に倒れる)
  const code = j?.error?.code, msg = String(j?.error?.message ?? "");
  if (code === "approval_requires_person") return text(msg.startsWith("Only a person can allow") ? ON_HINT : PERSON, 409);
  if (code === "approval_not_open") return text("もう答えが出ている", 409);
  if (code === "dispatch_inactive") return text("作業役がもう動いていない", 409);
  if (code === "approval_refused") return text("Orca が作業役の会話を読めなかった。押し直して", 502);
  return text((msg || r.err.trim() || r.out.trim() || `orca exit ${r.code}`).slice(0, 200), 502);
}
