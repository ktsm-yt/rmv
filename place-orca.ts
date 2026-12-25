// Orca の端末で動く Claude Code の会話の場所の部品 (parts.ts の Place)。herdr の pane も Rex の block も無い記録は全部ここ (最後の受け手)。
// 打つ・画面を読む・送る前の守り (送り先の決定 resolveTerminal)・許可の 1 打・焦点を戻す・生死・作業役の印と許可。中の Claude の確かめは peer-claude.ts の claudeTerminals を読む。
// terminal.ts・parts.ts からは型だけ読む (値を読むと、それらがこれを import するので循環する)
import { LIVE_TTL, ORIGINS, PERM_TTL, type Perm, STATE, type Term, isWorkerHandle } from "./core.ts";
import type { PermRec } from "./events.ts";
import type { Answers, Place } from "./parts.ts";
import { claudeTerminals } from "./peer-claude.ts";
import { draftTextOnScreen } from "./screen.ts";
import type { Run, Target } from "./terminal.ts";

export const ORCA = process.env.RMV_ORCA_BIN || "orca"; // env はテストの stub 差し替え用

// orca の worktree path 一覧 (本体の folders.ts が GET /worktrees と POST /new の許可リストに使う)。取れない時は null
export async function worktreeList(): Promise<string[] | null> {
  try {
    const p = Bun.spawn([ORCA, "worktree", "list", "--json"], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    const list = code === 0 ? JSON.parse(out)?.result?.worktrees : null;
    // 同じ path は 1 つに: Orca は同じフォルダを指す登録が 2 つあると (改名前の名前の別名を足したまま隠した等) 同じ path を 2 回返す (2026-11-30 Usher → Ferment で ＋ 新規に Dev/Ferment が 2 行出た)
    if (Array.isArray(list)) return [...new Set(list.map((w) => w?.path).filter((x): x is string => typeof x === "string" && x.startsWith("/")))];
  } catch {}
  return null;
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
let termCache: { at: number; terms: Term[] | null; handles: Answers["handles"] } | null = null; // handles = 書けない端末も入れた、今ある端末
export async function liveTerminals(maxAge: number): Promise<Term[] | null> {
  if (termCache && Date.now() - termCache.at < maxAge) return termCache.terms;
  let terms: Term[] | null = null, handles: Answers["handles"] = null;
  try {
    const p = Bun.spawn([ORCA, "terminal", "list", "--json"], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    const list = code === 0 ? JSON.parse(out)?.result?.terminals : null;
    if (Array.isArray(list)) [terms, handles] = [list.filter((t) => t?.connected && t?.writable), { at: Date.now(), open: new Set(list.map((t) => t?.handle)) }];
  } catch {}
  termCache = { at: Date.now(), terms, handles };
  return terms;
}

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
  if (r.timeout === true || r.code !== 0) return null;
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
  if (r.timeout === true) return text("Orca の返事が来ない。Orca で通ったか見て", 504);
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

// POST /approve-worker {session, dispatchId, approvalId}: Orca の作業役の許可 1 件を orca orchestration approve で通す (item 281)。
// 通すのはBot許可ボタンに出ている ID そのものだけ。Orca から取り直して照らし (approveWorker)、外れたら何も打たずに断る。端末へキーを打つ道 (/approve) には落とさない。
// 入口の守りは /approve と同じ (ORIGINS の外は本文を読む前に 403、/ext/ には開かない)。Orca の設定『Let coordinators approve worker permission prompts』が OFF なら Orca が断る
async function approveWorkerReq(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const body = await req.json().catch(() => null);
  const [session, dispatchId, approvalId] = [body?.session, body?.dispatchId, body?.approvalId].map((v) => (typeof v === "string" ? v : ""));
  if (!/^structworker_[\w-]+$/.test(session) || !/^[\w-]+$/.test(dispatchId) || !/^[\w:%.-]{1,200}$/.test(approvalId)) return new Response("bad request", { status: 400 });
  return approveWorker(session, dispatchId, approvalId);
}

// ---- 場所の口
// 作業役の端末かを Orca に聞く行 (herdr の pane・Bot・subagent は外す)
const mayWork = (key: string) => /^(term|structworker)_/.test(key) && !key.includes("__");
const JSON_HEAD = { "content-type": "application/json; charset=utf-8" };
async function orcaTerm(args: string[], err: boolean): Promise<Run> {
  const p = Bun.spawn([ORCA, "terminal", ...args], { stdout: "pipe", stderr: err ? "pipe" : "ignore" });
  const [out, e, code] = await Promise.all([new Response(p.stdout).text(), err ? new Response(p.stderr!).text() : "", p.exited]);
  return { out, err: e, code };
}
export const orca: Place = {
  via: "orca",
  owns: () => true,
  targets: () => true,
  type: (t: Target, s) => orcaTerm(["send", "--terminal", t.handle!, "--text", s, "--json"], true),
  async screen(t, what) {
    // 画像: 下書き欄 (draft) の [Image #N] を数える
    if (what === "images") {
      const { out, code } = await orcaTerm(["read", "--terminal", t.handle!, "--json"], false);
      try { return code === 0 ? String(JSON.parse(out)?.result?.terminal?.draft ?? "") : null; } catch { return null; }
    }
    // 書きかけ: 描画された画面 (--screen) を読む。Orca が画面を描けない時 (source が screen でない) は読めない扱い
    if (!t.handle) return null;
    const { out, code } = await orcaTerm(["read", "--terminal", t.handle, "--screen", "--json"], false);
    const term = code === 0 ? JSON.parse(out)?.result?.terminal : null;
    return term?.source === "screen" && Array.isArray(term.tail) ? draftTextOnScreen(term.tail.map(String)) : null;
  },
  async guard(meta, opt) {
    if (typeof meta.terminal !== "string" || !meta.terminal) return new Response("entry has no terminal", { status: 409 });
    return { meta, pane: null, sock: null, handle: await resolveTerminal(meta as { terminal: string }, opt.exact), rex: null };
  },
  async approve(perm: Perm, key) {
    try {
      const { out, err, code } = await orcaTerm(["send", "--terminal", perm.terminal!, "--text", key, "--json"], true);
      if (code !== 0) return new Response(`orca exit ${code}: ${err.trim() || out.trim()}`, { status: 502 });
      return new Response(out || "{}", { headers: JSON_HEAD });
    } catch (e) {
      return new Response(`orca spawn failed: ${e}`, { status: 502 });
    }
  },
  async ask(a, input) {
    if (!input) { [a.terms, a.claude] = await Promise.all([liveTerminals(LIVE_TTL), claudeTerminals(LIVE_TTL)]); a.workers = workers; a.handles = termCache?.handles; return; }
    const asked = input.perms.flatMap(([key, p]) => { const h = p.place.ref.terminal; return isWorkerHandle(h) ? [{ key, id: p.id, terminal: h, ts: p.ts ?? "" }] : []; });
    await workerApprovals(LIVE_TTL, asked);
    for (const p of asked) a.approvals.set(p.key, workerApproval(p.terminal, p.ts));
    // 初めて見る端末がある時だけ Orca の答えを待つ (待たないと、作業役の会話が一瞬メインに出る)。以後は裏で取り直す
    const own = new Set(input.rows.filter((r) => mayWork(r.place.key) && !r.conv.who && !r.sub).map((r) => r.place.key));
    const unseen = [...own].some((h) => !workers.has(h) && !workerAsked.has(h));
    if (own.size) {
      const p = loadWorkers(unseen ? 0 : LIVE_TTL);
      if (unseen) { await p; for (const h of own) workerAsked.add(h); }
    }
  },
  alive({ handle }, a) {
    const term = handle ? a.terms?.find((t) => t.handle === handle) : undefined;
    return {
      alive: a.terms ? handle !== null && !!term && (!a.claude || a.claude.has(handle)) || (isWorkerHandle(handle) && !!a.claude?.has(handle)) : a.claude ? handle !== null && a.claude.has(handle) : true,
      title: term?.title ?? null, status: null, lastOutputAt: term?.lastOutputAt ?? null,
      shut: !!handle && !isWorkerHandle(handle) && a.handles?.open.has(handle) === false ? a.handles.at : 0,
      root: term?.worktreePath, // Orca の worktreePath は会話の中で cd しても動かない (herdr の pane の行も、Orca の端末があればこれ)
    };
  },
  group: (_ref, key, sub, a) => (!sub && mayWork(key) && a.workers.has(key) ? "worker" : null),
  // 30 分を過ぎた作業役の許可待ちだけ、その端末の Claude が居るかで答える
  async held(p: PermRec, now) {
    if (now - Date.parse(p.ts ?? "") < PERM_TTL) return null;
    const h = p.place.ref.terminal;
    return isWorkerHandle(h) ? (await claudeTerminals(LIVE_TTL))?.has(h) || null : null;
  },
  focus: focusTerminal,
  // Orca の端末の行の e.live は LIVE_TTL のキャッシュの値。その間に端末を閉じた・Claude を終えた sid を通さないよう、打つ直前にキャッシュ無しで取り直す。取れない時 (null) は fail open
  async recheck(meta) {
    const h = typeof meta.terminal === "string" ? meta.terminal : "";
    const [terms, claude] = await Promise.all([liveTerminals(0), claudeTerminals(0)]);
    return !h || (terms && !terms.some((t) => t.handle === h)) || (claude && !claude.has(h)) ? new Response("session not live: 端末が閉じた、またはその端末の Claude が終わった", { status: 409 }) : null;
  },
  route: (req, path) => (path === "/approve-worker" && req.method === "POST" ? approveWorkerReq(req) : null),
};
