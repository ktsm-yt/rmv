// 会話の表: 記録 (events.ts) と、相手に聞いた答え (here.ts) から、一覧の行を作る計算だけの関数。同じ入力なら同じ出力になる。
// 時計・ファイル・相手のどれも見ない。相手ごとの違いは記録 1 件ごとの Here に入れて渡し、ここには相手の名前を書かない (相手を足しても、このファイルは変えない)
import { PERM_TTL, WAIT_TTL } from "./core.ts";
import type { AskRec, BgRec, PermRec, ReplyRec } from "./events.ts";

// 記録 1 件の『今いる場所』の答え
export type Here = {
  live: boolean; // この場所だけを見た生死
  root: string; // 今の作業フォルダ
  repo: string | null; // 名前のある相手の時だけ、その名前。null なら root の最後
  label: string | null; title: string | null; status: string | null; lastOutputAt: number | null;
  sendable: boolean; // 送り先を持つ (行の terminal)
  group: string | null; // Agent 側に出す名前 (行の sub)
  spot: string | null; // 同じ場所を別の鍵で記録した物をまとめる印。まとめない場所は null
  side: boolean; // サイドチャットの記録
  rowable: boolean; // 仮の行を作ってよい記録か
  permExtra: object | null; // 許可待ちに足す、相手に固有の項目
  extra: object; // 行にそのまま写す、相手に固有の項目 (計算では見ない)
};
export type TableInput = {
  now: number;
  replies: (ReplyRec & { here: Here })[]; // 名前の新しい順
  asks: Map<string, AskRec & { here: Here }>; // 鍵 → 依頼か起動の記録。同じ秒の仮の行はこの順に並ぶ
  perms: Map<string, PermRec & { held: boolean | null }>;
  bgs: Map<string, BgRec>;
};
type Asking = { prompt: string; ts: string; waiting?: true };
type Row = {
  name: string; prompt: string | null; ts: string | null; cwd: string; root: string; label: string | null; repo: string; head: string; end?: ReplyRec["end"]; topic?: string;
  askFrom?: string | null; next?: string | null; sid?: string | null; side: boolean; terminal: boolean; live: boolean; session: string;
  perm: ({ id: string; tool: string; detail: string; ts: string | null } & object) | null; agent: ReplyRec["sub"]; sub: string | null;
  title: string | null; status: string | null; lastOutputAt: number | null; bg: BgRec["tasks"] | null;
};

const time = (ts: string | null | undefined) => Date.parse(ts ?? "") || 0;
// 許可待ちが今も有効か。held = 相手に聞いた『今も待っているか』。分からない (null) 時は 30 分で切る
export const permOpen = (p: { ts: string | null }, held: boolean | null, now: number) => held ?? now - Date.parse(p.ts ?? "") < PERM_TTL;
// まだ返事の来ていない依頼 (起動した直後の待機中も)。期限切れと、最新の返事より古い物は null
export const askOpen = (a: AskRec | undefined, lastReply: number, now: number): Asking | null => {
  const t = Date.parse(a?.ts ?? "");
  return a && now - t < (a.waiting ? WAIT_TTL : PERM_TTL) && !(t < lastReply) ? { prompt: a.text, ts: a.ts!, ...(a.waiting && { waiting: true as const }) } : null;
};

export function buildTable({ now, replies, asks, perms: allPerms, bgs }: TableInput) {
  const perms = new Map([...allPerms].filter(([, p]) => permOpen(p, p.held, now)));
  const permRow = (key: string, here: Here): Row["perm"] => {
    const p = perms.get(key);
    return p ? { id: p.id, tool: p.tool, detail: p.detail, ts: p.ts, ...here.permExtra } : null;
  };
  // 裏で走っている物。別の会話の物 (場所の使い回し) と、期限切れ (消す hook が走らず残った分) は載せない
  const bgRow = (key: string, sid: string | null): Row["bg"] => {
    const b = bgs.get(key);
    return !b || now - Date.parse(b.ts ?? "") > WAIT_TTL || (sid && b.conv.session && b.conv.session !== sid) ? null : b.tasks;
  };
  const spots = new Map<Row, Here>();
  const rowOf = (r: ReplyRec | AskRec, here: Here) => ({ cwd: r.place.cwd ?? "", root: here.root, label: here.label, repo: here.repo ?? here.root.split("/").filter(Boolean).pop() ?? "" });
  const tail = (key: string, sid: string | null, here: Here) => ({ session: key, perm: permRow(key, here), sub: here.group, title: here.title, status: here.status, lastOutputAt: here.lastOutputAt, bg: bgRow(key, sid) });

  const items: Row[] = replies.map((r) => {
    const { here } = r;
    const row: Row = { name: r.name, ...here.extra, prompt: r.prompt, ts: r.ts, ...rowOf(r, here), head: r.head, end: r.end, topic: r.topic, askFrom: null, next: null, sid: r.conv.session, side: here.side, terminal: here.sendable, live: here.live, agent: r.sub, ...tail(r.place.key, r.conv.session, here) };
    spots.set(row, here);
    return row;
  });

  // 1 つの場所で順に別のフォルダを開くと、場所が生きている限り昔のフォルダまで live になる。場所ごとに最新の本体の返事のフォルダだけを残す (subagent は親と同じフォルダなので一緒に残る)
  const nowRoot = new Map<string, string>();
  for (const e of items) if (e.live && !e.agent && !nowRoot.has(e.session)) nowRoot.set(e.session, e.root);
  for (const e of items) if (e.live && nowRoot.has(e.session) && nowRoot.get(e.session) !== e.root) e.live = false;

  // 場所ごとの今の会話 = 最新の返事より新しい依頼・起動の記録があればその会話、無ければ最新の返事の会話。別の会話の行は live にしない
  const lastReply = new Map<string, number>(), replySid = new Map<string, string>(), curSid = new Map<string, string>();
  for (const e of items) if (!e.agent && !lastReply.has(e.session)) { lastReply.set(e.session, time(e.ts)); if (e.sid) replySid.set(e.session, e.sid); }
  const sessions = new Set(items.map((e) => e.session));
  for (const s of sessions) {
    const a = asks.get(s), fresh = a?.conv.session && time(a.ts) > (lastReply.get(s) ?? 0);
    const sid = fresh ? a.conv.session : replySid.get(s);
    if (sid) curSid.set(s, sid);
    if (fresh && !a.waiting && sid === replySid.get(s)) items.find((e) => e.session === s && !e.agent)!.next = a.text; // 最新の返事の後に打たれた依頼
  }
  for (const e of items) if (e.live && e.sid && curSid.has(e.session) && curSid.get(e.session) !== e.sid) e.live = false;
  // 返事待ちの依頼。次の会話の依頼は前の会話の返事に付けず、下の仮の行に出す
  const asking = new Map<string, Asking | null>();
  for (const s of sessions) if (curSid.get(s) === replySid.get(s)) asking.set(s, askOpen(asks.get(s), lastReply.get(s) ?? 0, now));

  // 返事がまだ無い会話の仮の行。依頼が期限を過ぎても、許可待ちが残っていれば作る (載せる行が無いと許可待ちが出ない)
  const askSid = new Map<string, string>();
  for (const [key, r] of asks) {
    if (asking.has(key)) continue;
    const a = askOpen(r, 0, now) ?? (perms.has(key) && r.ts !== null ? { prompt: r.text, ts: r.ts } : null), { here } = r;
    if (!a || !here.rowable) continue;
    asking.set(key, a);
    if (r.conv.session) askSid.set(key, r.conv.session);
    const row: Row = { name: `asking-${key}.md`, side: here.side, ...here.extra, prompt: null, ts: a.ts, ...rowOf(r, here), head: "", terminal: here.sendable, live: here.live, agent: null, ...tail(key, r.conv.session, here) };
    spots.set(row, here);
    items.push(row);
  }
  items.sort((x, y) => time(y.ts) - time(x.ts)); // 仮の行も時刻順 (先頭に固定すると、閉じた場所の待機中が最新に居座る)

  // 依頼文の無い返事に、同じ会話の 1 つ前の依頼がある返事の名前を付ける (場所でなく会話で引く: 同じ場所で次に始めた会話へ持ち越さない)
  const askedIn = new Map<string, string>();
  for (const e of items.toReversed()) {
    if (!e.sid || e.agent) continue;
    if (e.prompt) askedIn.set(e.sid, e.name);
    else e.askFrom = askedIn.get(e.sid) ?? null;
  }

  // 同じ場所が別の鍵で記録されている時は、一番新しい記録の鍵だけを live に残す
  const spotOf = (e: Row) => spots.get(e)!.spot, spotNow = new Map<string, string>();
  for (const e of items) {
    const spot = spotOf(e);
    if (!e.live || spot === null) continue;
    if (!spotNow.has(spot)) spotNow.set(spot, e.session);
    else if (spotNow.get(spot) !== e.session) e.live = false;
  }
  // 会話を別の場所で再開すると、再開前の返事は前の場所の行に残り、同じ会話が 2 行に分かれる。live でない行の会話が今どこかで live なら、その行に寄せる (live 同士は寄せない)。
  // spot のある場所だけ: 送信が移った先へ回らない場所を寄せると、前の場所の別の会話へ送りうる
  const liveAt = new Map<string, Row>();
  for (const e of items) if (e.live && e.sid && spotOf(e) !== null && !liveAt.has(e.sid)) liveAt.set(e.sid, e);
  for (const e of items) {
    const to = !e.live && e.sid && spotOf(e) !== null ? liveAt.get(e.sid) : undefined;
    if (to && to.session !== e.session) Object.assign(e, { session: to.session, live: true, perm: permRow(to.session, spots.get(to)!) });
  }

  // 有効な許可待ちがあるのに、載せる live の行が無い物 (残すのは呼んだ側)
  const orphans = [...perms].flatMap(([session, p]) => {
    const rows = items.filter((e) => e.session === session);
    return rows.some((e) => e.live && e.perm) ? [] : [{ session, perm: p, rows: rows.length, liveRows: rows.filter((e) => e.live).length }];
  });
  return { items, curSid, replySid, asking, askSid, orphans };
}
