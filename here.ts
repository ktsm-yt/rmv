// 相手 (Orca の端末・herdr・Rex・Orca の作業役・Bot・Codex・汎用の相手) に聞いた答えを、記録 1 件ごとの『今いる場所』(table.ts の Here) にする。
// 聞くのは askPeers と heldOf だけ。つなぎ役 (peer-*.ts) の今の関数を、今の一覧と同じキャッシュで呼ぶ。hereOf は答えだけを見る (聞かない)。
// 相手を足す時は hereOf に枝を 1 つ足す (table.ts は変えない)
import { existsSync } from "node:fs";
import { LIVE_TTL, PERM_TTL, type Perm, REX_ANSWERS, type RexRef, type Term, herdrSessionName, isWorkerHandle, labelOf, rexOf, sessionKey } from "./core.ts";
import type { PermRec, Rec, State } from "./events.ts";
import { herdrAgents, herdrPaneOf, herdrSockOf, paneView, subType } from "./peer-herdr.ts";
import { MAIN_BOTS } from "./peer-orca-bot.ts";
import { claudeTerminals } from "./peer-claude.ts";
import { type WorkerApproval, liveTerminals, loadWorkers, workerApproval, workerApprovals, workerAsked, workers } from "./peer-orca-term.ts";
import { rexAlive, rexNow } from "./peer-rex.ts";
import { peerOfBy } from "./parts.ts";
import { type Here, type TableInput, askOpen, permOpen } from "./table.ts";

type IsSide = (r: Record<string, unknown> | null) => boolean; // server.ts の sideMarks の答え
export type Answers = {
  terms: Term[] | null; claude: Set<string> | null; // null = 取れない
  herdr: Map<string, Awaited<ReturnType<typeof herdrAgents>>>; // socket ("" = 既定) → pane の一覧
  gone: Set<string>; // socket の消えた名前付き herdr session
  rex: Map<string, boolean>; // block → 生きているか
  workers: ReadonlySet<string>; // Orca の作業役の端末
  approvals: Map<string, WorkerApproval | null>; // 作業役の許可待ちの鍵 → Orca のBot許可ボタン
  isSide: IsSide;
};
const rexKey = (r: RexRef) => `${r.server ?? ""}|${r.block}`;
// 作業役の端末かを Orca に聞く行 (herdr の pane・Bot・subagent は外す)
const mayWork = (key: string) => /^(term|structworker)_/.test(key) && !key.includes("__");

export function hereOf(rec: Rec & { sub?: unknown }, kind: "reply" | "ask", a: Answers): Here {
  const { conv, place: { key, ref } } = rec, cwd = rec.place.cwd ?? "", ask = kind === "ask";
  // 端末は、返事は記録から、仮の行は鍵 (ファイル名) から読む
  const handle = ask ? (key.startsWith("term_") || isWorkerHandle(key) ? key.split("__")[0] : null) : ref.terminal || null;
  const pane = herdrPaneOf(ref), sock = herdrSockOf(ref), rex = rexOf(ref);
  const term = handle ? a.terms?.find((t) => t.handle === handle) : undefined;
  const shown = paneView(pane, a.herdr.get(sock ?? "") ?? null, term);
  const root = term?.worktreePath || cwd; // Orca の worktreePath は会話の中で cd しても動かない
  const bot = conv.who?.name ?? null;
  const main = bot !== null && (MAIN_BOTS.has(bot.toLowerCase()) || (conv.by === "orca-bot" && MAIN_BOTS.has(conv.who!.id.toLowerCase())));
  const hidden = main ? null : bot, named = ask ? hidden : bot; // 窓口役の Bot の仮の行は、名前を付けずにメインへ出す
  const gone = sock !== null && a.gone.has(sock);
  const alive = rex ? a.rex.get(rexKey(rex)) ?? true
    : shown.herdr ? shown.alive
    : pane !== null && !handle ? shown.alive
    : a.terms ? handle !== null && !!term && (!a.claude || a.claude.has(handle)) || (isWorkerHandle(handle) && !!a.claude?.has(handle))
    : a.claude ? handle !== null && a.claude.has(handle) : true;
  return {
    live: named === null && (ask || conv.by !== "codex") && !gone && alive,
    root, repo: named, label: shown.label !== undefined ? shown.label : labelOf(ref), title: shown.title, status: shown.status, lastOutputAt: shown.lastOutputAt,
    sendable: (!ask && bot !== null) || handle !== null || pane !== null || rex !== null,
    group: hidden ?? (named === null ? subType(ref) ?? (!rec.sub && mayWork(key) && a.workers.has(key) ? "worker" : null) : null),
    spot: key.includes("__") ? key.slice(key.indexOf("__")) : null, // `<handle>__<pane>[__<名前>]` の pane から後ろ
    side: a.isSide({ ...ref, session_id: conv.session }),
    // 仮の行: cwd の無い古い記録・鍵と中身の合わない記録 (pane の取り違え)・socket の消えた名前付き herdr session からは作らない
    rowable: !!cwd && /^[\w-]+$/.test(key) && !gone && (ref.terminal || pane || rex ? sessionKey({ ...ref, session_id: conv.session }) === key : !key.includes("__")),
    permExtra: a.approvals.has(key) ? { orca: true, worker: root.split("/").filter(Boolean).pop() ?? "", approval: a.approvals.get(key) } : null,
    // 返事の行は全部同じ項目を持ち、相手に固有の印 (汎用の gen・Codex の codex・Bot の botChat と botId) はその相手の部品が埋める
    extra: ask ? { bot: hidden, botChat: null } : { gen: false, codex: false, bot, botChat: null, botId: null, ...peerOfBy(conv.by).marks?.(conv) },
  };
}

// 許可待ちを相手が今も待っているか。null = 分からない (table.ts の permOpen が 30 分で切る)。30 分以内に聞くのは Rex だけ: Esc で断ると hook が走らず記録が残る
export async function heldOf(p: PermRec, now: number): Promise<boolean | null> {
  const { ref } = p.place, fresh = now - Date.parse(p.ts ?? "") < PERM_TTL, rex = rexOf(ref);
  if (rex) {
    if (REX_ANSWERS.has(p.tool)) return false;
    const fg = await rexNow(rex, fresh ? 0 : LIVE_TTL);
    return fg === "unknown" ? null : fg !== null && fg !== "gone" && fg.sessionId === p.conv.session && fg.waiting === "permission prompt";
  }
  if (fresh) return null;
  if (isWorkerHandle(ref.terminal)) return (await claudeTerminals(LIVE_TTL))?.has(ref.terminal) || null;
  return (herdrPaneOf(ref) && (await herdrAgents(herdrSockOf(ref), LIVE_TTL))?.get(ref.herdr_pane!)?.status === "blocked") || null;
}

// 相手に聞いて、会話の表の入力にする。botPerms は Bot の許可待ち (表を通さず、一覧の出口で行にする)
export async function askPeers(s: State, side: Promise<IsSide>, now: number): Promise<{ input: TableInput; botPerms: Map<string, Perm>; live: "ok" | "unknown" }> {
  const [terms, claude, agents, isSide] = await Promise.all([liveTerminals(LIVE_TTL), claudeTerminals(LIVE_TTL), herdrAgents(null, LIVE_TTL), side]);
  const perms: TableInput["perms"] = new Map(), botPerms = new Map<string, Perm>();
  for (const [key, p] of s.perms) {
    if (p.conv.by !== "orca-bot") perms.set(key, { ...p, held: await heldOf(p, now) });
    else if (p.conv.id) botPerms.set(key, { id: p.id, tool: p.tool, detail: p.detail, ts: p.ts!, session_id: p.conv.session, cwd: p.place.cwd, ...p.place.ref, orca_bot: { name: p.conv.who!.name, chat: p.conv.id } });
  }
  const open = new Set([...perms].filter(([, p]) => permOpen(p, p.held, now)).map(([key]) => key));
  const asked = [...open].flatMap((key) => { const p = perms.get(key)!, h = p.place.ref.terminal; return isWorkerHandle(h) ? [{ key, id: p.id, terminal: h, ts: p.ts ?? "" }] : []; });
  await workerApprovals(LIVE_TTL, asked);
  // 行になりうる記録だけ聞く (期限切れの依頼の相手には聞かない)
  const rows: (Rec & { sub?: unknown })[] = [...s.replies, ...[...s.asks].filter(([key, r]) => open.has(key) || askOpen(r, 0, now)).map(([, r]) => r)];
  const socks = new Set(rows.map((r) => herdrSockOf(r.place.ref)).filter((x) => x !== null));
  const rexes = new Map(rows.flatMap((r) => { const x = rexOf(r.place.ref); return x ? [[rexKey(x), x] as const] : []; }));
  const a: Answers = {
    terms, claude, isSide,
    herdr: new Map([["", agents] as const, ...(await Promise.all([...socks].map(async (sock) => [sock, await herdrAgents(sock, LIVE_TTL)] as const)))]),
    gone: new Set([...socks].filter((sock) => herdrSessionName(sock) && !existsSync(sock))),
    rex: new Map(await Promise.all([...rexes].map(async ([k, r]) => [k, await rexAlive(r)] as const))),
    workers, approvals: new Map(asked.map((p) => [p.key, workerApproval(p.terminal, p.ts)])),
  };
  // 初めて見る端末がある時だけ Orca の答えを待つ (待たないと、作業役の会話が一瞬メインに出る)。以後は裏で取り直す
  const own = new Set(rows.filter((r) => mayWork(r.place.key) && !r.conv.who && !r.sub && subType(r.place.ref) === null).map((r) => r.place.key));
  const unseen = [...own].some((h) => !workers.has(h) && !workerAsked.has(h));
  if (own.size) {
    const p = loadWorkers(unseen ? 0 : LIVE_TTL);
    if (unseen) { await p; for (const h of own) workerAsked.add(h); }
  }
  return {
    input: { now, perms, bgs: s.bgs, replies: s.replies.map((r) => ({ ...r, here: hereOf(r, "reply", a) })), asks: new Map([...s.asks].map(([key, r]) => [key, { ...r, here: hereOf(r, "ask", a) }])) },
    botPerms, live: [...a.herdr.values()].some(Boolean) || terms ? "ok" : "unknown",
  };
}
