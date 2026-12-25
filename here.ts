// 相手 (Orca の端末・herdr・Rex・Orca の作業役・Bot・Codex・汎用の相手) に聞いた答えを、記録 1 件ごとの『今いる場所』(table.ts の Here) にする。
// 聞くのは askPeers と heldOf だけ。場所 (herdr・Rex・Orca の端末) には parts.ts の場所の部品の口 (ask・held) で、今の一覧と同じキャッシュで聞く。hereOf は答えだけを見る (聞かない。口 alive・group)。
// 相手を足す時は hereOf に枝を 1 つ足す (table.ts は変えない)。場所を足す時は parts.ts の PLACE_PARTS に 1 行足す
import { MAIN_BOTS, type Perm, isWorkerHandle, labelOf, sessionKey } from "./core.ts";
import type { PermRec, Rec, State } from "./events.ts";
import { type Answers, PEER_AGENTS, peerOfBy, placeAsk, placeGroup, placeHeld, placeSeen, PLACE_PARTS } from "./parts.ts";
import { type Here, type TableInput, askOpen, permOpen } from "./table.ts";

export type { Answers } from "./parts.ts"; // 試験 (table.test.ts) の読み口
type IsSide = Answers["isSide"];

export function hereOf(rec: Rec & { sub?: unknown }, kind: "reply" | "ask", a: Answers): Here {
  const { conv, place: { key, ref } } = rec, cwd = rec.place.cwd ?? "", ask = kind === "ask";
  // 端末は、返事は記録から、仮の行は鍵 (ファイル名) から読む
  const handle = ask ? (key.startsWith("term_") || isWorkerHandle(key) ? key.split("__")[0] : null) : ref.terminal || null;
  // 生死・題名・状態・根のフォルダは場所の部品の答え (一覧の前の場所の答えが勝つ。parts.ts の placeSeen)。placed = herdr の pane か Rex の block の記録
  const shown = placeSeen({ ref, handle, sid: conv.session, agent: peerOfBy(conv.by).agent }, a);
  const root = shown.root || cwd;
  const bot = conv.who?.name ?? null;
  const main = bot !== null && (MAIN_BOTS.has(bot.toLowerCase()) || (conv.by === "orca-bot" && MAIN_BOTS.has(conv.who!.id.toLowerCase())));
  const hidden = main ? null : bot, named = ask ? hidden : bot; // 窓口役の Bot の仮の行は、名前を付けずにメインへ出す
  const gone = !!shown.gone, alive = shown.alive!;
  return {
    live: named === null && (ask || conv.by !== "codex") && !gone && alive,
    root, repo: named, label: shown.label !== undefined ? shown.label : labelOf(ref), title: shown.title!, status: shown.status!, lastOutputAt: shown.lastOutputAt!, // ! = 最後の受け手 Orca の端末が必ず埋める
    sendable: (!ask && bot !== null) || handle !== null || !!shown.placed,
    group: hidden ?? (named === null ? placeGroup(ref, key, rec.sub, a) : null),
    spot: key.includes("__") ? key.slice(key.indexOf("__")) : null, // `<handle>__<pane>[__<名前>]` の pane から後ろ
    side: a.isSide({ ...ref, session_id: conv.session }),
    // 仮の行: cwd の無い古い記録・鍵と中身の合わない記録 (pane の取り違え)・socket の消えた名前付き herdr session からは作らない
    rowable: !!cwd && /^[\w-]+$/.test(key) && !gone && (ref.terminal || shown.placed ? sessionKey({ ...ref, session_id: conv.session }) === key : !key.includes("__")),
    permExtra: a.approvals.has(key) ? { orca: true, worker: root.split("/").filter(Boolean).pop() ?? "", approval: a.approvals.get(key) } : a.asks.has(key) ? { ask: a.asks.get(key) } : null,
    // 返事の行は全部同じ項目を持ち、相手に固有の印 (汎用の gen・Codex の codex・Bot の botChat と botId) はその相手の部品が埋める
    extra: { ...(shown.shut && { shut: shown.shut }), ...(ask ? { bot: hidden, botChat: null } : { gen: false, codex: false, bot, botChat: null, botId: null, ...peerOfBy(conv.by).marks?.(conv) }) },
  };
}

// 許可待ちを相手が今も待っているか。null = 分からない (table.ts の permOpen が 30 分で切る)。30 分以内に聞くのは Rex だけ: Esc で断ると hook が走らず記録が残る (場所の部品の held)
export const heldOf = (p: PermRec, now: number): Promise<boolean | null> => placeHeld(p, now);

// 相手に聞いて、会話の表の入力にする。botPerms は Bot の許可待ち (表を通さず、一覧の出口で行にする)
export async function askPeers(s: State, side: Promise<IsSide>, now: number): Promise<{ input: TableInput; botPerms: Map<string, Perm>; live: "ok" | "unknown" }> {
  // 場所の答えは a に集める (どの欄を誰が埋めるかは各部品の ask)。最初の問いは全部の場所を同時に
  const a: Answers = { terms: null, claude: null, herdr: new Map(), gone: new Set(), rex: new Map(), workers: new Set(), approvals: new Map(), asks: new Map(), isSide: () => false, kinds: PEER_AGENTS };
  [, a.isSide] = await Promise.all([Promise.all(PLACE_PARTS.map((p) => p.ask?.(a, null))), side]);
  const perms: TableInput["perms"] = new Map(), botPerms = new Map<string, Perm>();
  for (const [key, p] of s.perms) {
    if (p.conv.by !== "orca-bot") perms.set(key, { ...p, held: await heldOf(p, now) });
    else if (p.conv.id) botPerms.set(key, { id: p.id, tool: p.tool, detail: p.detail, ts: p.ts!, session_id: p.conv.session, cwd: p.place.cwd, ...p.place.ref, orca_bot: { name: p.conv.who!.name, chat: p.conv.id } });
  }
  const open = new Set([...perms].filter(([, p]) => permOpen(p, p.held, now)).map(([key]) => key));
  // 行になりうる記録だけ聞く (期限切れの依頼の相手には聞かない)。開いている許可待ちも渡す (Orca の作業役の許可ボタン)
  const rows: (Rec & { sub?: unknown })[] = [...s.replies, ...[...s.asks].filter(([key, r]) => open.has(key) || askOpen(r, 0, now)).map(([, r]) => r)];
  await placeAsk(a, rows, [...open].map((key) => [key, perms.get(key)!] as [string, PermRec]));
  return {
    input: { now, perms, bgs: s.bgs, replies: s.replies.map((r) => ({ ...r, here: hereOf(r, "reply", a) })), asks: new Map([...s.asks].map(([key, r]) => [key, { ...r, here: hereOf(r, "ask", a) }])) },
    botPerms, live: [...a.herdr.values()].some(Boolean) || a.terms ? "ok" : "unknown",
  };
}
