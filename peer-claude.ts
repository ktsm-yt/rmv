// 相手の部品: Claude Code (Orca の端末・herdr の pane・Rex の block で動く対話の Claude)。持つのは、プロセスと pid ごとの記録の読み方・できる事・外からの合図の前の確かめ。
// 一覧 (parts.ts) の最後に置き、ほかの相手に当たらない行と、一覧に無い by の記録はこの相手として扱う (今の動きのまま)
import { MAC, type SendTarget, isWorkerHandle, sessionKey } from "./core.ts";
import { readdir, realpath } from "node:fs/promises";
import { homedir } from "node:os";
import { herdrAgents } from "./place-herdr.ts";
import type { Peer, Row } from "./parts.ts";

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
export async function claudeProcs(panelAsk = false): Promise<{ pid: string; env: string }[] | null> {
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
    return [...bare, ...abs.filter((p) => p.env && (panelAsk || isWorkerHandle(envOf(p.env, "ORCA_TERMINAL_HANDLE"))))].flatMap((p) => (p.env ? [{ pid: p.pid, env: p.env }] : []));
  } catch { return null; }
}
export const envOf = (env: string, key: string) => env.match(new RegExp(`(?:^|\\s)${key}=(\\S+)`))?.[1] ?? null;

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

// /ext/deliver が打つ直前の確認 (送り先が決まった後)。打たない時は 409 を返す。本文の頭で理由を分ける (外部ツールが見分ける):
// `stale` = その端末で今動いている会話が sid でない / `permission pending` = 許可待ち・質問のダイアログが出ている / `draft` = 入力欄に書きかけがある / `unverified` = 今の会話か入力欄を確かめられない。
// (1) stale: state/prompt と state/history は起動 (source=startup)・依頼・返事の時にしか書かれない。同じ端末で /clear・Claude 内の /resume・claude --resume をした直後から
//     最初の依頼を打つまでは前の会話のまま残り、historyItems の curSid だけでは見分けられない。そこで端末の Claude の pid ごとの記録 (~/.claude/sessions/<pid>.json、
//     Claude Code の非公開の形式) の sessionId と照らす。Claude Code は会話を切り替えるたびに (clear / resume を含む) この sessionId を書き換える (2.1.309 のバイナリから読んだ)。
//     background セッションは、映している対話側の parkedJobId = bg 側の jobId で同じ会話とみなす (hooks/stop-to-fragment.py の terminal_ids と同じ対応)。
//     fail closed: ps が失敗した・その端末の Claude の pid が見つからない・pid の記録が読めない時は打たない (unverified)。外部ツールは手で貼る道に戻れるので、誤配より打たない方を採る
// (2) permission pending: 許可ダイアログに `/rmp 2026…` が入ると、先頭の数字が選択肢として選ばれる (/approve は "1" 1 打で許可している)。
//     state/perm (hooks/perm-state.py)・herdr の agent_status "blocked"・pid の記録の status "waiting" (許可待ちと質問の入力待ち) のどれかがあれば打たない
// perm = その会話の今の許可待ち (server.ts の readPerm。一覧と同じ heldOf で決めるので、here.ts を読まないよう server から渡す)
// inputDraft = 入力欄に書きかけがあるか (terminal.ts。場所の部品が peer-claude.ts を読むので、terminal.ts を読むと循環する。server から渡す)
async function extCheck(t: SendTarget, sid: string, perm: (session: string) => Promise<unknown>, inputDraft: (t: SendTarget) => Promise<boolean | null>): Promise<Response | null> {
  const unverified = (why: string) => new Response(`unverified: ${why}。打ち込まない`, { status: 409 });
  // (3) draft: 入力欄に書きかけ (履歴の呼び出しを含む) があると、続けて打った合図と Enter で `書きかけ/rmp <ticket>` が 1 つの依頼として送られる (2026-10-25 user 赤ペン)
  const drafted = async () => {
    const draft = await inputDraft(t);
    if (draft === null) return unverified("端末の入力欄を読めず、書きかけがあるか確かめられない");
    return draft ? new Response("draft: 宛先の端末の入力欄に書きかけがあるので打ち込まない (打つと書きかけと合図が 1 つの依頼で送られる)", { status: 409 }) : null;
  };
  // Rex: (1) と (2) は直前の rexCheck が行の会話で確かめた。ここでは行の会話が sid と同じかと、書きかけだけを見る
  if (t.rex) return t.meta.session_id !== sid ? new Response("stale: この端末では別の会話が開かれている", { status: 409 }) : drafted();
  const recs = await claudeSessionRecords(t, sid);
  if (recs instanceof Response) return recs;
  const pending = (what: string) => new Response(`permission pending: 宛先の Claude が${what}を待っているので打ち込まない (打つと数字がダイアログの選択肢になる)`, { status: 409 });
  if (await perm(sessionKey(t.meta))) return pending("許可");
  if (t.pane && (await herdrAgents(t.sock, 0, new Set([claude.agent])))?.get(t.pane)?.status === "blocked") return pending("入力");
  const waiting = recs.find((r) => r.status === "waiting");
  if (waiting) return pending(waiting.waitingFor === "permission prompt" ? "許可" : "入力");
  return drafted();
}

// その場所で今開いている会話の ID。読めない・1 つに決まらない時は null
export async function claudeSidNow(t: SendTarget): Promise<string | null> {
  const found = await claudeRecords(t, true);
  const sids = found instanceof Response ? [] : [...new Set(found.recs.map((r) => String(r.sessionId)))];
  return sids.length === 1 ? sids[0] : null;
}

// その場所で動く Claude の pid ごとの記録と、その置き場。1 つでも読めなければ Response
async function claudeRecords(t: SendTarget, exactSocket: boolean): Promise<{ recs: Record<string, unknown>[]; dirs: Set<string> } | Response> {
  const unverified = (why: string) => new Response(`unverified: ${why}。打ち込まない`, { status: 409 });
  const procs = await claudeProcs(exactSocket);
  if (!procs) return unverified("ps が失敗し、端末で動いている会話を確かめられない");
  const sock = t.sock ?? (exactSocket ? process.env.HERDR_SOCKET_PATH || null : null);
  const here = procs.filter((p) => !exactSocket || (!isWorkerHandle(envOf(p.env, "ORCA_TERMINAL_HANDLE")) && envOf(p.env, "ORCA_STRUCTURED_SESSION") !== "1")).filter((p) => t.pane
    ? envOf(p.env, "HERDR_PANE_ID") === t.pane && ((!exactSocket && !sock) || envOf(p.env, "HERDR_SOCKET_PATH") === sock)
    : !envOf(p.env, "HERDR_PANE_ID") && !!t.handle && envOf(p.env, "ORCA_TERMINAL_HANDLE") === t.handle);
  if (!here.length) return unverified(`${t.pane ? `herdr pane ${t.pane}` : `端末 ${t.handle}`} の Claude のプロセスが見つからない`);
  const recs: Record<string, unknown>[] = [];
  for (const p of here) {
    const r = await Bun.file(`${ccSessionsDir(p.env)}/${p.pid}.json`).json().catch(() => null);
    if (!r || typeof r !== "object" || typeof r.sessionId !== "string" || String(r.pid ?? p.pid) !== p.pid) return unverified(`Claude (pid ${p.pid}) の記録が読めない`);
    recs.push(r);
  }
  return { recs, dirs: new Set(here.map((p) => ccSessionsDir(p.env))) };
}

export async function claudeSessionRecords(t: SendTarget, sid: string, exactSocket = false): Promise<Record<string, unknown>[] | Response> {
  const found = await claudeRecords(t, exactSocket);
  if (found instanceof Response) return found;
  const { recs, dirs } = found;
  let bgJob: string | null | undefined; // sid が background セッションならその jobId (要る時だけ探す)
  const bgJobOf = async () => {
    if (bgJob !== undefined) return bgJob;
    bgJob = null;
    for (const dir of dirs) {
      for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => /^\d+\.json$/.test(n))) {
        const r = await Bun.file(`${dir}/${n}`).json().catch(() => null);
        if (r?.sessionId === sid && r.kind === "bg" && typeof r.jobId === "string" && r.jobId) return (bgJob = r.jobId);
      }
    }
    return bgJob;
  };
  for (const r of recs) {
    if (r.sessionId === sid) continue;
    const job = typeof r.parkedJobId === "string" && r.parkedJobId ? await bgJobOf() : null;
    if (!job || r.parkedJobId !== job) return new Response("stale: この端末では別の会話が開かれている (/clear・/resume の後、まだ依頼が無い)", { status: 409 });
  }
  return recs;
}

// /history の行の can・peer・delivery (docs/dev-notes.md)。Claude Code の会話 (herdr / Orca の端末) は全部の操作が効く。端末の無い会話 (Orca / herdr の外) は送れない
// Orca の作業役 (structworker_) へは rmv から送らない (/send も断る)。送り先にしてもパネル入力欄を開かない (item 263)
export const claude = {
  by: "claude",
  agent: "claude",
  owns: () => true,
  can: (e: Row) => ({ can: { send: !!e.terminal && !isWorkerHandle(e.session), keys: true, images: true, media: true, model: true, commands: true, alive: true }, peer: "Claude Code", delivery: e.terminal ? "terminal" : null }),
  check: extCheck,
  waiting: waitingSids,
} satisfies Peer;
