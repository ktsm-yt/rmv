// 出来事の記録 state/events/<日付>.jsonl。hook 5 本 (hooks/stop-to-fragment.py の event) と peerReply が、今のファイルを書いた・消した後に 1 行ずつ足す。型の説明は docs/rebuild/contracts.md の (a)
// 読む側 (readState) は、今のファイルの一覧に出来事を結んで、会話の表の材料 (返事・依頼・許可待ち・裏の作業の記録) を作る。在るか無いかは今のファイルで決め、中身は出来事から読む
import { closeSync, mkdirSync, openSync, readdirSync, readSync, statSync, unlinkSync, writeSync } from "node:fs";
import { readdir, stat } from "node:fs/promises";
import { type Ask, STATE, endOf, sessionKey, splitTopic } from "./core.ts";

type EventBody = {
  at: string; // 起きた時刻 (ミリ秒まで、時差つき)。秒で切ると今のファイルの ts と同じ
  conv: { // 会話 (第一の単位)
    by: string; // "claude" | "codex" | "orca-bot" | "peer"。増えてよい
    id: string; // Claude の session_id / Codex の thread / Bot と汎用の相手の chat
    session: string | null; // 記録の session_id。汎用の相手は null
    who: { id: string; name: string } | null; // 名前のある相手 (Bot・汎用の相手)
  };
  place: { // その時いた場所。会話の鍵ではなく属性
    key: string; // 行のまとめ目印 (session_key)。汎用の相手は peer.<名前>.<chat>
    cwd: string | null;
    ref: Record<string, string | null>; // 相手に固有の宛先。名前は今のファイルの項目と同じ (terminal・herdr_pane・rex_block など)
  };
} & (
  | { kind: "start" }
  | { kind: "prompt"; text: string }
  | { kind: "reply"; record: string; prompt: string | null; title: string | null; sub: { type: string; id: string | null } | null } // 本文は history/<record>
  | { kind: "reply-none" } // Bot が NO_REPLY で終えた
  | { kind: "bg"; tasks: { id: string | null; type: string; description: string }[] } // 空 = 全部終わった
  | { kind: "perm-ask"; id: string; tool: string; detail: string; agentId: string | null; ask?: Ask | null } // ask = Rex の質問・計画の承認だけ (core.ts の Ask)
  | { kind: "perm-clear"; id: string | null; by: string } // id = 消した許可待ちの id、by = hook の名前
);
export type RmvEvent = { v: 1; wrote: number } & EventBody; // wrote = この行を書いた時刻 (epoch のミリ秒)。今のファイルの更新時刻より後になる

const EVENTS = `${STATE}/events`, EVENT_DAYS = 7; // 残す日数は hooks/stop-to-fragment.py と同じ (片方だけ直さない)
const DAY = /^\d{4}-\d{2}-\d{2}\.jsonl$/;
const dayOf = (d: Date) => d.toLocaleDateString("sv-SE"); // 手元の日付の YYYY-MM-DD

// 失敗しても投げない (欠けた分は、読む側が今のファイルから補う)。改行 + JSON + 改行を 1 回の write で足す (hook と同時に書いても混ざらない)
export function appendEvent(e: EventBody): void {
  try {
    const now = new Date();
    // Date.now() はミリ秒に切り捨てるので、直前に書いたファイルの更新時刻 (小数つき) より前になる。1 足して後にする
    const row: RmvEvent = { v: 1, wrote: now.getTime() + 1, ...e };
    mkdirSync(EVENTS, { recursive: true });
    const path = `${EVENTS}/${dayOf(now)}.jsonl`;
    let fd: number, first = true;
    try { fd = openSync(path, "ax", 0o600); } catch { fd = openSync(path, "a", 0o600); first = false; }
    try { writeSync(fd, Buffer.from(`\n${JSON.stringify(row)}\n`)); } finally { closeSync(fd); }
    if (!first) return; // 古い日の掃除は、その日の最初の 1 行を書いた時だけ
    now.setDate(now.getDate() - EVENT_DAYS);
    for (const n of readdirSync(EVENTS)) if (DAY.test(n) && n.slice(0, 10) < dayOf(now)) unlinkSync(`${EVENTS}/${n}`);
  } catch {}
}

// ---- 読む側 ----

export type Rec = { ts: string | null; conv: RmvEvent["conv"]; place: RmvEvent["place"] }; // ts は今のファイルの ts と同じ (秒まで)
export type ReplyRec = Rec & { name: string; prompt: string | null; sub: { type: string; id: string | null } | null; head: string; end: ReturnType<typeof endOf>; topic: string };
export type AskRec = Rec & { text: string; waiting: boolean }; // waiting = 起動した直後で依頼がまだ無い
export type PermRec = Rec & { id: string; tool: string; detail: string; ask?: Ask | null };
export type BgRec = Rec & { tasks: { type: string; description: string }[] };
type Json = Record<string, any>;
type Dir = "history" | "prompt" | "perm" | "bg";
export type State = {
  replies: ReplyRec[]; // 名前の新しい順
  asks: Map<string, AskRec>; perms: Map<string, PermRec>; bgs: Map<string, BgRec>; // 鍵 = ファイル名 (place.key)。順は置き場の一覧の順
  holes: Record<Dir, number>; // 出来事が欠けていて今のファイルから読んだ数 (書いている途中と、記録が始まる前の分は数えない)
  bad: number; // 読めなかった出来事の行
  days: Record<string, number>; // 日 → その日のファイルの大きさ
};

let log = new Map<string, RmvEvent>(); // 今のファイル (<置き場>/<名前>) → それを書いた時の一番新しい出来事
let done: Record<string, number> = {}; // 日のファイル → 読み終えた位置
let bad = 0, since = Infinity; // since = 記録にある一番古い出来事の時刻
// その出来事が書いた今のファイル。消した出来事は null (終わりは『ファイルが無い』で決める)
const fileOf = (e: RmvEvent) =>
  e.kind === "reply" ? `history/${e.record.slice(0, -3)}` : e.kind === "start" || e.kind === "prompt" ? `prompt/${e.place.key}`
  : e.kind === "perm-ask" ? `perm/${e.place.key}` : e.kind === "bg" && e.tasks.length ? `bg/${e.place.key}` : null;

// 出来事のファイルの増えた分だけを読む。縮んだファイルがあれば全部読み直す。途中で await しない (並んだ呼びが同じ行を 2 度読まない)
function readLog(): Record<string, number> {
  let sizes: Record<string, number> = {};
  try { sizes = Object.fromEntries(readdirSync(EVENTS).filter((n) => DAY.test(n)).sort().map((n) => [n, statSync(`${EVENTS}/${n}`).size])); } catch {}
  if (Object.entries(sizes).some(([n, size]) => size < (done[n] ?? 0))) { log = new Map(); done = {}; bad = 0; since = Infinity; }
  for (const [n, size] of Object.entries(sizes)) {
    const from = done[n] ?? 0, buf = Buffer.alloc(size - from);
    if (!buf.length) continue;
    try {
      const fd = openSync(`${EVENTS}/${n}`, "r");
      try { readSync(fd, buf, 0, buf.length, from); } finally { closeSync(fd); }
    } catch { continue; }
    const end = buf.lastIndexOf(10) + 1; // 末尾に改行がまだ無い行は次の回に読む
    done[n] = from + end;
    for (const line of buf.subarray(0, end).toString("utf8").split("\n")) {
      if (!line) continue;
      try {
        const e = JSON.parse(line) as RmvEvent;
        // 知らない版と、時刻・会話・場所・Bot の id か名前の欠けた行は使わない (今のファイルの方を読む)
        if (e.v !== 1 || typeof e.at !== "string" || !e.conv || !e.place?.key || !e.place.ref || (e.conv.by === "orca-bot" && !(typeof e.conv.who?.id === "string" && typeof e.conv.who.name === "string"))) throw new Error("形が違う");
        const to = fileOf(e);
        since = Math.min(since, e.wrote);
        if (to && !(Date.parse(log.get(to)?.at ?? "") > Date.parse(e.at))) log.set(to, e);
      } catch { bad++; }
    }
  }
  return sizes;
}

// 今のファイルの代わりに出来事を使ってよいか。更新時刻が出来事より後なら、書き損ねたか別の版が書いたのでファイルを使う。
// 許可待ちは id も見る: 2 つがほぼ同時に来ると、残ったファイルと一番新しい出来事が別の許可待ちを指す (hooks/perm-state.py は同じ名前の一時ファイルに書く)
export const usable = (e: RmvEvent | undefined, mtime: number, id?: unknown): e is RmvEvent => !!e && mtime <= e.wrote && (e.kind !== "perm-ask" || e.id === id);

const recOfEvent = (e: RmvEvent): Rec => ({ ts: e.at.replace(/\.\d+/, ""), conv: e.conv, place: e.place });
// 今のファイルから出来事と同じ形を作る。key = ファイル名 (history の時は無いので記録から作る)。知っている項目のほかは全部、相手に固有の宛先 (ref) に入れる
export function recOfFile(raw: Json, key?: string): Rec {
  const { ts, name, cwd, session_id, session_title, prompt, waiting, agent, agent_kind, agent_id, orca_bot: bot, peer, id, tool, detail, tasks, ask, ...ref } = raw;
  const session = typeof session_id === "string" && session_id ? session_id : null, text = (v: unknown) => (typeof v === "string" ? v : "");
  const gen = typeof peer?.name === "string" && typeof peer.chat === "string";
  const conv = gen ? { by: "peer", id: peer.chat, session: null, who: { id: peer.name, name: peer.name } }
    : typeof bot?.name === "string" ? { by: "orca-bot", id: text(bot.chat), session, who: { id: text(bot.id), name: bot.name } }
    : { by: text(agent_kind) || "claude", id: session ?? "", session, who: null };
  return { ts: ts ?? null, conv, place: { key: key ?? (gen ? `peer.${peer.name}.${peer.chat}` : sessionKey(raw)), cwd: cwd == null ? null : String(cwd), ref } };
}

const SETTLE = 5000; // 今のファイルを書いてから出来事を書くまでの間を、穴に数えない
export async function readState(): Promise<State> {
  const days = readLog(), known = new Map(log), holes = { history: 0, prompt: 0, perm: 0, bg: 0 }, here = new Set<string>();
  // 今のファイル 1 つを、出来事か、今のファイルの中身にする。無い・読めない時は null
  const take = async (dir: Dir, key: string): Promise<{ e: RmvEvent; raw?: undefined } | { raw: Json; e?: undefined } | null> => {
    here.add(`${dir}/${key}`);
    const path = `${STATE}/${dir}/${key}.json`, e = known.get(`${dir}/${key}`);
    const mtime = (await stat(path).catch(() => null))?.mtimeMs;
    if (mtime === undefined) return null;
    if (e?.kind !== "perm-ask" && usable(e, mtime)) return { e };
    const raw = await Bun.file(path).json().catch(() => null);
    if (!raw || typeof raw !== "object") return null;
    if (usable(e, mtime, raw.id)) return { e };
    if (mtime >= since && Date.now() - mtime > SETTLE) holes[dir]++;
    return { raw };
  };
  const each = async <T>(dir: Dir, make: (t: NonNullable<Awaited<ReturnType<typeof take>>>, key: string) => T | null): Promise<Map<string, T>> => {
    const names = (await readdir(`${STATE}/${dir}`).catch(() => [] as string[])).filter((n) => n.endsWith(".json"));
    const got = await Promise.all(names.map(async (n) => { const key = n.slice(0, -5), t = await take(dir, key); return [key, t && make(t, key)] as const; }));
    return new Map(got.filter((x): x is readonly [string, NonNullable<T>] => !!x[1]));
  };
  const names = (await readdir(`${STATE}/history`, { withFileTypes: true }).catch(() => [])).filter((e) => e.isFile() && e.name.endsWith(".md")).map((e) => e.name).sort().reverse();
  const replies = Promise.all(names.map(async (name): Promise<ReplyRec> => {
    const { e, raw = {} } = (await take("history", name.slice(0, -3))) ?? {}; // .json が無い・読めない返事も、空の項目のまま行にする
    const body = await Bun.file(`${STATE}/history/${name}`).text().catch(() => ""), said = splitTopic(body);
    const r = e?.kind === "reply" ? e : { prompt: typeof raw.prompt === "string" ? raw.prompt : null, title: typeof raw.session_title === "string" ? raw.session_title : null, sub: raw.agent ?? null };
    return { ...(e ? recOfEvent(e) : recOfFile(raw)), name, prompt: r.prompt, sub: r.sub, head: said.body.replace(/\s+/g, " ").trim().slice(0, 40), end: endOf(body), topic: said.topic.slice(0, 200) || (r.title ?? "") };
  }));
  const asks = each<AskRec>("prompt", ({ e, raw }, key) => e ? { ...recOfEvent(e), text: e.kind === "prompt" ? e.text : "", waiting: e.kind === "start" }
    : typeof raw.prompt === "string" ? { ...recOfFile(raw, key), text: raw.prompt, waiting: raw.waiting === true } : null);
  const perms = each<PermRec>("perm", ({ e, raw }, key) => e?.kind === "perm-ask" ? { ...recOfEvent(e), id: e.id, tool: e.tool, detail: e.detail, ...(e.ask && { ask: e.ask }) }
    : raw && typeof raw.id === "string" && (!raw.orca_bot || typeof raw.orca_bot.name === "string") ? { ...recOfFile(raw, key), id: raw.id, tool: raw.tool, detail: raw.detail, ...(raw.ask && { ask: raw.ask }) } : null);
  const bgs = each<BgRec>("bg", ({ e, raw }, key) => {
    const tasks: unknown = e?.kind === "bg" ? e.tasks : raw?.tasks;
    return Array.isArray(tasks) && tasks.length ? { ...(e ? recOfEvent(e) : recOfFile(raw!, key)), tasks: tasks.map((t) => ({ type: String(t.type ?? "shell"), description: String(t.description ?? "") })) } : null;
  });
  const state = await Promise.all([replies, asks, perms, bgs]).then(([replies, asks, perms, bgs]) => ({ replies, asks, perms, bgs, holes, bad, days: Object.fromEntries(Object.entries(days).map(([n, size]) => [n.slice(0, 10), size])) })); // 1 つずつ待つと、待つ前に落ちた読みが受け手の無い失敗になり、server ごと終わる
  for (const [k, e] of known) if (!here.has(k) && log.get(k) === e) log.delete(k); // 今のファイルが消えた出来事は覚えておかない
  return state;
}
