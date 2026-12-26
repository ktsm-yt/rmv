import { CODEX_QUEUE_TIMEOUT, CONFIG, EXT_SID, HIST, LIVE_TTL, MAIN_BOTS, ORIGINS, STATE, TEXT, splitTopic } from "./core.ts";
import { appendFile, readdir, rename } from "node:fs/promises";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { ORCA } from "./place-orca.ts";
import type { HistInput, HistItem, ListRow, Peer, Row, Sending } from "./parts.ts";
// 完了と判断待ちをメインに 1 行出す Bot の名前。環境変数が空でも勝つ (空 = 知らせを出さない)
export const NOTICE_BOT = (process.env.RMV_NOTICE_BOT ?? CONFIG.noticeBot ?? "").trim();
// /history の行の can・peer・delivery (docs/dev-notes.md)。Bot の会話は手紙で送る (モデル・/ コマンドは効かない)。返事前の仮の行は端末へ打つ。許可待ち・知らせの行は送らない
export const botPeer = (e: { name: string; terminal?: boolean }) => ({ can: { send: !!e.terminal, keys: true, images: true, media: true, model: false, commands: false, alive: false }, peer: "Orca Bot", delivery: !e.terminal ? null : e.name.startsWith("asking-") ? "terminal" : "letter" });

// Orca の Bot (NOTICE_BOT) の item が判断待ち (needs_you) か閉じた (done / canceled) 知らせ。Bot の最後の発話では見分けない: 途中経過も『終了: NG』で締める
// /history は待たせない: 今持っている分で答え、古ければ裏で取り直す。取れない間は前の分のまま。判断待ちは item が動いたら消え、閉じた知らせは開いたら消える (state/notice-seen.json)
// ponytail: 判断待ち 100 件・閉じた物は最後に動いた順に 30 件まで。未読の完了がそれより溜まると古い分は出ない (--cursor で続きを読めば増やせる)
type Notice = { uid: string; key: string; kind: "ask" | "done" | "canceled"; number: number; title: string; at: number; chat: string | null; texts: string[]; lead: string; asks: { q: string; picks: string[] }[]; sid: string | null }; // lead・asks = 行に乗せると出るカードの中身の頭と、問いごとの文と推奨 (noticeCard)。texts = 判断待ちは問い、閉じた物は closeNote と閉じた時の一言。sid = 頼んだ会話 (requesterOf)、null = 印なし・未確定
const NOTICE_TTL = Number(process.env.RMV_NOTICE_TTL_MS ?? 15_000); // env は試験用
const NOTICE_WAIT = 120_000; // 返事が載るのを待つ長さ = その turn の返事とみなす長さ (実物は最大 48 秒、別の turn の返事は 230 秒から)
const NOTICE_SEEN = `${STATE}/notice-seen.json`;
const savedSeen = await Bun.file(NOTICE_SEEN).json().catch(() => null);
const noticeSeen: { since: number; seen: Record<string, string> } = {
  since: Number.isFinite(savedSeen?.since) ? savedSeen.since : Date.now(), // これより前に閉じた item は出さない (入れた日に過去の分が並ばない)
  seen: savedSeen?.seen && typeof savedSeen.seen === "object" ? savedSeen.seen : {},
};
let sinceSaved = Number.isFinite(savedSeen?.since);
export let notices: Notice[] = [], noticeAt = 0, noticeBusy = false, noticeFailed = false;
const isTime = (t: unknown): t is number => typeof t === "number" && Math.abs(t) <= 8.64e15; // Date にできる範囲
const noticeDetail = new Map<string, Promise<(Pick<Notice, "at" | "chat"> & { text: string }) | null>>(); // uid + 最後の出来事 → 状態が変わった時刻・会話・閉じた時の一言
async function orcaItem(args: string[]) {
  // ORCA_* があるとその会話の Bot の item に絞られるので外す (botSend と同じ)
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
  const p = Bun.spawn([ORCA, "bot", "item", ...args, "--json"], { cwd: "/", env, stdout: "pipe", stderr: "ignore", timeout: 5000 });
  const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
  const data = code === 0 ? JSON.parse(out) : null;
  if (data?.ok !== true) throw new Error(`orca bot item ${args[0]} exit ${code}`);
  return data.result;
}
async function itemDetail(number: number, status: string) {
  const events = [];
  let after: string | undefined;
  for (let page = 0; page < 20; page++) { // 1 回 50 件
    const r = await orcaItem(["show", String(number), ...(after ? ["--after", after] : [])]);
    events.push(...r.events);
    if (!(after = r.nextCursor)) break;
  }
  if (after) throw new Error(`item ${number}: 出来事が多すぎて最後まで読めない`);
  const i = events.findLastIndex((e) => e?.kind === "status" && e.data?.to === status);
  if (i < 0 || !isTime(events[i].at)) throw new Error(`item ${number}: 状態の出来事が読めない`);
  if (status !== "needs_you" && events[i].actor?.kind === "owner") return null; // 人が自分で閉じた物は知らせない
  const said = events.slice(0, i).findLast((e) => e?.kind === "commented" && e.actor?.kind === "bot");
  return { at: events[i].at, chat: events[i].actor?.chatId ?? null, text: String(said?.data?.text ?? "") };
}
// 頼んだ会話 = item を作った会話宛ての最初の依頼の連絡 (端末 term_… 発の handoff / question) の本文の『頼んだ会話: <session id>』の行。macro-harness の scripts/orca_requester.py と同じ規則。片方だけ直さない
// 読めない・上限ちょうど (最初まで届いていない恐れ) は未確定で覚えず、次に引き直す。未確定は印なしと同じく、どの会話にも出す (判断待ちを見落とす方には倒さない)
const REQ_LIMIT = 1000;
const requesters = new Map<string, Promise<string | null>>(); // 1 つの会話に item が 2 つあっても 1 回だけ引く
const unsure = new Set<string>(); // 未確定の会話。次の取り直しの始めに忘れる
let requesterFailed = false;
function requesterOf(chat: string): Promise<string | null> {
  let hit = requesters.get(chat);
  if (!hit) requesters.set(chat, hit = (async () => {
    try {
      const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
      const p = Bun.spawn([ORCA, "orchestration", "inbox", "--terminal", `orca_session_id:${chat}`, "--limit", String(REQ_LIMIT), "--full", "--json"], { cwd: "/", env, stdout: "pipe", stderr: "ignore", timeout: 5000 });
      const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
      const msgs = code === 0 ? JSON.parse(out)?.result?.messages : null;
      if (!Array.isArray(msgs) || msgs.length >= REQ_LIMIT) throw new Error(`exit ${code}${Array.isArray(msgs) ? ` ${msgs.length} 件` : ""}`);
      const first = msgs.filter((m) => m?.to_handle === `orca_session_id:${chat}` && String(m.from_handle).startsWith("term_") && (m.type === "handoff" || m.type === "question"))
        .sort((a, b) => Date.parse(a.created_at) - Date.parse(b.created_at))[0];
      const marks = new Set([...String(first?.body ?? "").matchAll(/^頼んだ会話: ([0-9a-f-]{36})[ \t]*$/gm)].map((m) => m[1]));
      requesterFailed = false;
      return marks.size === 1 ? [...marks][0] : null; // 印が無い・違う値が 2 つ以上・対象の連絡が 0 通は、確定の印なし
    } catch (e) {
      if (!requesterFailed) console.error("orca orchestration inbox:", String(e).replace(/\s+/g, " "));
      requesterFailed = true;
      unsure.add(chat);
      return null;
    }
  })());
  return hit;
}
// 行に乗せると出るカードの中身。推奨は Orca の印 (replies[].recommended) だけから作り、どの問いの推奨か分かるよう問いごとに組にする
// Orca は問いの文の後ろに『1. 問い』(番号は 2 つ以上の時だけ) と『   - 選択肢 (recommended): 説明』の行を付ける。組と二重になるので、同じ行を中身の頭から外す
const LEAD_MAX = 240;
function noticeCard(texts: string[], decisions: unknown): Pick<Notice, "lead" | "asks"> {
  const str = (v: unknown) => typeof v === "string" ? v.trim() : "";
  const plain = (t: string) => t.replace(/\*\*|`/g, "").replace(/^#+ /gm, "");
  const ds = (Array.isArray(decisions) ? decisions : []).map((d) => ({ q: str(d?.question), replies: (Array.isArray(d?.replies) ? d.replies : []).filter((r: any) => str(r?.label)) as any[] }));
  const line = (r: any) => `   - ${str(r.label)}${r.recommended === true ? " (recommended)" : ""}${str(r.detail) ? `: ${str(r.detail)}` : ""}`;
  const tail = new Set(ds.flatMap((d, i) => [d.q, `${i + 1}. ${d.q}`, ...d.replies.map(line)]).join("\n").split("\n").map((l) => l.trimEnd()));
  const chars = [...plain([...new Set(texts)].join("\n").split("\n").filter((l) => !tail.has(l.trimEnd())).join("\n")).replace(/\n\s*\n/g, "\n").trim()];
  return {
    lead: chars.length > LEAD_MAX ? chars.slice(0, LEAD_MAX).join("").trimEnd() + "…" : chars.join(""),
    asks: ds.map((d) => ({ q: plain(d.q), picks: d.replies.filter((r) => r.recommended === true).map((r) => str(r.label)) })).filter((a) => a.q || a.picks.length),
  };
}
async function loadNotices(): Promise<void> {
  noticeBusy = true;
  for (const c of unsure) requesters.delete(c);
  unsure.clear();
  try {
    const [open, closed] = await Promise.all([
      orcaItem(["list", "--bot", NOTICE_BOT, "--status", "needs_you", "--limit", "100"]),
      orcaItem(["list", "--bot", NOTICE_BOT, "--status", "done,canceled", "--limit", "30"]), // 最後に動いた順
    ]);
    const next = (await Promise.all([...open.items, ...closed.items].map(async (it): Promise<Notice | null> => {
      if (!isBotUuid(it?.uid) || !Number.isInteger(it.number) || typeof it.title !== "string") return null;
      const ask = it.status === "needs_you";
      const key = ask ? String(it.question?.eventId ?? it.lastEventId) : String(it.closedAt); // 問い直し・閉じ直しは新しい知らせ
      if (!/^[\w-]+$/.test(key)) return null; // uid と鍵は名前 (URL) になる
      if (!ask && (!isTime(it.closedAt) || it.closedAt < noticeSeen.since || noticeSeen.seen[it.uid] === key)) return null;
      if (ask && it.snoozedUntil > Date.now()) return null;
      const id = `${it.uid} ${it.lastEventId}`;
      const hit = noticeDetail.get(id) ?? itemDetail(it.number, it.status);
      noticeDetail.set(id, hit);
      // 詳細が取れない時: 判断待ちは問いの文だけで出す。閉じた物は人が閉じたかが分からないので出さず、次の取り直しを待つ
      const d = await hit.catch((e) => {
        noticeDetail.delete(id);
        console.error("orca bot item:", String(e));
        return ask && isTime(it.updatedAt) ? { at: it.updatedAt, chat: null, text: "" } : null;
      });
      const texts = (ask ? [it.question?.text || d?.text] : [it.closeNote, d?.text]).filter(Boolean).map(String);
      const sid = d && isBotUuid(it.chat?.id) ? await requesterOf(it.chat.id) : null; // d.chat (状態を変えた会話) でなく item を作った会話
      return d && { uid: it.uid, key, kind: ask ? "ask" : it.status, number: it.number, title: it.title, at: d.at, chat: d.chat, texts, ...noticeCard(texts, ask ? it.question?.decisions : null), sid };
    }))).filter((n): n is Notice => n !== null);
    notices = next;
    if (!sinceSaved) { await saveSeen(); sinceSaved = true; }
    noticeFailed = false;
  } catch (e) {
    if (!noticeFailed) console.error("orca bot item:", String(e).replace(/\s+/g, " "));
    noticeFailed = true;
  } finally { noticeAt = Date.now(); noticeBusy = false; }
}
let seenWrite: Promise<unknown> = Promise.resolve(); // 1 本ずつ書く (PC とスマホで同時に開いた時)。書きかけで切れても前の分が残るよう、別の名前に書いてから置き換える
function saveSeen(): Promise<void> {
  const p = seenWrite.catch(() => {}).then(async () => { await Bun.write(NOTICE_SEEN + ".tmp", JSON.stringify(noticeSeen)); await rename(NOTICE_SEEN + ".tmp", NOTICE_SEEN); });
  seenWrite = p;
  return p;
}
// その知らせを出した turn の返事 (状態が変わった後、その会話で最初に終わった返事)。NO_REPLY の turn と古い返事は記録に無いので、2 分より後の返事は別の turn とみなして使わない
type NoticeItem = { name: string; bot: string | null; botChat: string | null; ts: string | null };
function noticeReply(n: Notice, items: NoticeItem[]) {
  const late = (e: { ts: string | null }) => Date.parse(e.ts ?? "") + 999 - n.at; // ts は秒まで
  return items.findLast((e) => e.botChat !== null && e.botChat === n.chat && late(e) >= 0 && late(e) < NOTICE_WAIT) ?? null; // items は新しい順
}
let noticeItems: NoticeItem[] = []; // 直近の /history の Bot の返事
// at = 頼んだ会話の session id → 今いる pane の鍵 (live の行がある session だけ)。見つからない行の notice.session は null で、画面はどの会話を開いていても出す
export function noticeRows(items: NoticeItem[], at: Map<string, string> = new Map()) {
  noticeItems = items.filter((e) => e.bot);
  const bot = noticeItems.find((e) => e.bot!.toLowerCase() === NOTICE_BOT.toLowerCase())?.bot ?? (existsSync(NOTICE_SEEN) ? NOTICE_BOT : "");
  if (!bot) return []; // その Bot の返事が無く、一度も Orca を読めていない環境では呼ばない。一度読めたら、返事が一覧の枠から落ちても呼び続ける (答えていない判断待ちの行を消さない)
  if (!noticeBusy && Date.now() - noticeAt >= NOTICE_TTL) void loadNotices();
  // Bot の返事は item が動いた少し後に書かれるので、載るまで 2 分だけ待ってから出す
  return notices.filter((n) => (n.kind === "ask" || noticeSeen.seen[n.uid] !== n.key) && (Date.now() - n.at > NOTICE_WAIT || noticeReply(n, noticeItems))).map((n) => ({
    name: noticeName(n), session: `botitem-${n.uid}`, bot, repo: bot, head: n.title, ts: new Date(n.at).toISOString(), live: false, terminal: false, agent: null, perm: null, asking: null,
    notice: { kind: n.kind, number: n.number, seen: noticeSeen.seen[n.uid] === n.key, session: (n.sid && at.get(n.sid)) ?? null, lead: n.lead, asks: n.asks } }));
}
// 名前に鍵を入れる: 開いたまま問い直されたら、本文も読み直される
export const noticeName = (n: Notice) => `botitem-${n.uid}.${n.key}.md`;
// GET /history/botitem-<uid>.<鍵>.md: 判断待ちは問いの全文、閉じた物は closeNote と閉じた時の一言 (返事にある文は重ねない)。その下に Bot の返事
export async function noticeBody(n: Notice): Promise<string> {
  const reply = noticeReply(n, noticeItems);
  const said = reply ? splitTopic(await Bun.file(`${HIST}/${reply.name}`).text().catch(() => "")).body : "";
  const word = { ask: "🟡 判断待ち", done: "🟢 完了", canceled: "⚪ 取り下げ" }[n.kind];
  const parts = [`**${word}** item ${n.number}: ${n.title}`];
  const dup = (t: string) => n.kind !== "ask" && `\n${said.trim()}\n`.includes(`\n${t.trim()}\n`);
  const texts = [...new Set(n.texts)].filter((t) => !dup(t));
  parts.push(...texts);
  if (said) parts.push((texts.length ? `**${n.kind === "ask" ? "この問いを置いた" : "閉じた"}時の返事**\n\n` : "") + said);
  return parts.filter(Boolean).join("\n\n");
}
// POST /notice/seen {name}: 開いた印。Origin 必須は /send と同じ理由
export async function noticeSeenPost(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const b = await req.json().catch(() => null);
  const n = notices.find((n) => noticeName(n) === b?.name);
  if (!n) return new Response("not found", { status: 404 });
  const before = noticeSeen.seen[n.uid];
  noticeSeen.seen[n.uid] = n.key;
  try { await saveSeen(); } catch (e) {
    if (before === undefined) delete noticeSeen.seen[n.uid]; else noticeSeen.seen[n.uid] = before;
    return new Response(`notice-seen: ${e}`, { status: 500 });
  }
  return Response.json({ ok: true });
}
let blockedBotCache: { at: number; chats: Promise<Set<string> | null> } | undefined;
export function blockedBotChats(): Promise<Set<string> | null> {
  if (blockedBotCache && Date.now() - blockedBotCache.at < LIVE_TTL) return blockedBotCache.chats;
  const chats = (async () => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      const p = Bun.spawn([ORCA, "agent", "list", "--state", "blocked", "--json"], { stdout: "pipe", stderr: "pipe" });
      const result = await Promise.race([
        Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]),
        new Promise<null>((resolve) => { timer = setTimeout(() => { p.kill(); resolve(null); }, 5000); }),
      ]);
      if (!result) throw new Error("timeout");
      const [out, err, code] = result;
      if (code !== 0) throw new Error(`exit ${code}: ${(err.trim() || out.trim()).slice(0, 500)}`);
      const data = JSON.parse(out);
      if (data?.ok !== true || !Array.isArray(data.result?.agents)) throw new Error("invalid response");
      return new Set<string>(data.result.agents.filter((a) => a?.kind === "chat" && a.state === "blocked" && typeof a.orcaSessionId === "string").map((a) => a.orcaSessionId));
    } catch (e) {
      console.error("orca agent list --state blocked:", String(e).replace(/\s+/g, " "));
      return null;
    } finally {
      clearTimeout(timer);
    }
  })();
  const entry = { at: Infinity, chats };
  blockedBotCache = entry;
  return chats.finally(() => { entry.at = Date.now(); });
}

const isMainBot = (b: { id?: unknown; name?: unknown }) => MAIN_BOTS.has(String(b.id ?? "").toLowerCase()) || MAIN_BOTS.has(String(b.name ?? "").toLowerCase());
export function isBotUuid(value: unknown): value is string {
  return typeof value === "string" && value.length === 36 && EXT_SID.test(value.toLowerCase());
}

const BOT_SIGNOFF = "(rmv から送っています。返事は手紙 (orchestration reply) でなく、この会話の最後の発話に書いてください。rmv はそれを読みます)";
// redirect: Look around の返事の行を Home の会話へ回した時 (lookAroundSend)。案内の 1 行を元の文の後に入れ、記録と返りに印を付ける
// newChat: 冷えた会話の代わりに新しい会話を開いて送る (coldSend)。chat は元の会話で、記録にだけ残す。送れたら sent に Orca の返り (--json) を渡す
export async function botSend(name: string, target: { id?: unknown; chat?: unknown }, text: string, images: unknown[], opt: { homeChat?: boolean; newChat?: boolean; sent?: (out: string) => void; redirect?: { from: string; note: string; moved?: boolean } } = {}): Promise<Response> {
  const { id, chat } = target;
  // homeChat: 開いた会話が 0 件の時だけ。--chat を付けずに送り、Orca がその Bot の Home Chat に届ける。記録の行の chat: null は送らない
  if (!isBotUuid(id) || !(opt.homeChat || isBotUuid(chat))) return new Response("Bot の記録の宛先 ID が UUID ではありません", { status: 409 });
  if (text.includes("\0")) return new Response("Bot へ送る文に NUL は使えません", { status: 400 });
  const lines = text.split(/\r\n|\r|\n/);
  const subject = Array.from(lines.find((line) => line.trim()) ?? "画像").slice(0, 80).join("");
  const redirect = opt.redirect;
  const home = redirect && !opt.newChat && !redirect.moved; // moved: coldSend が前に開いた会話へ案内つきで送る時 (Home ではない)
  // Home に回す時は必ず全文: 題名だけの形だと、受けた Bot には案内の 1 行が原文に見える
  const fullBody = redirect || images.length || lines.length > 1 || subject !== text;
  const body = [...(fullBody && text.trim() ? [text] : []), ...(redirect ? [redirect.note] : []), ...images, BOT_SIGNOFF].join("\n");
  // --from rmv: launchd の rmv には送り主の端末が無く、無いと no_active_sender_terminal で断られる
  const args = [ORCA, "orchestration", "send", "--to", `bot:${id}`, ...(opt.homeChat ? [] : ["--chat", opt.newChat ? "new" : chat as string]), "--type", "handoff", "--from", "rmv", ...(opt.newChat ? ["--json"] : []), `--subject=${subject}`, "--body-file", "-"];
  // ORCA_* があると Orca は --from を捨て、その会話を送り主にする (答えの手紙がそこへ行く)
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    const p = Bun.spawn(args, { env, stdin: Buffer.from(body), stdout: "pipe", stderr: "pipe" });
    const log = appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, bot: id, chat, ...(opt.newChat ? { newChat: true } : redirect ? { ...(home ? { home: true } : {}), from: redirect.from } : {}) }) + "\n").catch(() => {});
    const result = await Promise.race([
      Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]),
      new Promise<null>((resolve) => { timer = setTimeout(() => { p.kill(); resolve(null); }, CODEX_QUEUE_TIMEOUT); }),
    ]);
    await log;
    if (!result || p.signalCode) return new Response("Bot に届いたか不明です。Orca のその Bot の会話を確認してから送り直してください", { status: 504 });
    const [out, err, code] = result;
    if (code !== 0) return new Response(`orca orchestration send exit ${code}: ${(err.trim() || out.trim()).slice(0, 500)}`, { status: 502 });
    opt.sent?.(out);
    return Response.json({ ok: true, via: "orca-bot", ...(home ? { home: true } : {}) }, { headers: { "cache-control": "no-store" } });
  } catch (e) {
    return new Response(`orca spawn failed: ${e}`, { status: 502 });
  } finally {
    clearTimeout(timer);
  }
}

// 窓口役の Bot の仮の行 (返事の記録が 1 件も無い時)。行き先は Orca のその Bot の一番新しい開いた会話
// 名前 = mainbot-<id>.<会話 id | home (開いた会話 0 件) | unknown (まだ読めていない)>.md。会話が替わると名前が替わり、開いたままの画面も本文を読み直す
type BotChat = { id: string; title: string; at: number; lastSaid: string };
const BOTS_DIR = process.env.RMV_ORCA_BOTS_DIR || `${homedir()}/.orca/bots`; // hooks/stop-to-fragment.py の orca_bot() と同じ置き場
// bot.json の無い名前 (汎用の口の相手・他の機械の Bot) は返さない
export function mainBotList(): { id: string; name: string }[] {
  if (!MAIN_BOTS.size) return [];
  const out = new Map<string, string>();
  let dirs: string[] = [];
  try { dirs = readdirSync(BOTS_DIR); } catch { return []; }
  for (const d of dirs) {
    try {
      const b = JSON.parse(readFileSync(`${BOTS_DIR}/${d}/bot.json`, "utf8"));
      const id = typeof b?.id === "string" ? b.id.toLowerCase() : "";
      if (!isBotUuid(id) || typeof b.name !== "string" || !b.name.trim()) continue;
      if (MAIN_BOTS.has(b.name.toLowerCase()) || MAIN_BOTS.has(id)) out.set(id, b.name);
    } catch { /* 読めない bot.json は飛ばす */ }
  }
  return [...out].map(([id, name]) => ({ id, name }));
}
const chatCache = new Map<string, { at: number; chat: BotChat | null }>(); // 取得済み (chat = null は開いた会話 0 件)。無ければ未取得
const chatBusy = new Set<string>();
const chatFailed = new Set<string>(); // 続けて失敗しても、ログは Bot ごとに 1 回だけ
// --all なし = 閉じた会話を除く。読めない・形が違う時は throw
async function botChats(id: string): Promise<any[]> {
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
  const p = Bun.spawn([ORCA, "bot", "chats", "--bot", id, "--json"], { cwd: "/", env, stdout: "pipe", stderr: "ignore", timeout: 5000 });
  const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
  const data = code === 0 ? JSON.parse(out) : null;
  if (data?.ok !== true || !Array.isArray(data.result?.chats)) throw new Error(`orca bot chats exit ${code}`);
  return data.result.chats;
}
async function readBotChat(id: string, chats?: any[]): Promise<BotChat | null> {
  let best: BotChat | null = null;
  for (const c of chats ?? await botChats(id)) { // 返す順に頼らず lastActivityAt の一番大きい物
    if (c?.closed || !isBotUuid(c?.id) || !isTime(c.lastActivityAt)) continue;
    if (!best || c.lastActivityAt > best.at) best = { id: c.id, title: String(c.title ?? ""), at: c.lastActivityAt, lastSaid: String(c.lastSaid ?? "") };
  }
  chatCache.set(id, { at: Date.now(), chat: best });
  return best;
}
// 一覧は持っている値で答え、古ければ裏で取り直す (送る時は mainBotSlotSend がその場で読む)
export function latestBotChat(id: string): { chat: BotChat | null } | undefined {
  const hit = chatCache.get(id);
  if (!chatBusy.has(id) && (!hit || Date.now() - hit.at >= NOTICE_TTL)) {
    chatBusy.add(id);
    readBotChat(id).then(() => { chatFailed.delete(id); }, (e) => {
      if (!chatFailed.has(id)) console.error("orca bot chats:", String(e).replace(/\s+/g, " "));
      chatFailed.add(id);
      if (hit) hit.at = Date.now(); // 前の値のまま持つ
    }).finally(() => chatBusy.delete(id));
  }
  return hit;
}
const slotKey = (hit: { chat: BotChat | null } | undefined) => !hit ? "unknown" : hit.chat ? hit.chat.id : "home";
export function mainBotSlots(items: { botId?: string | null }[]) {
  return mainBotList().filter((b) => !items.some((e) => e.botId === b.id)).map((b) => {
    const hit = latestBotChat(b.id);
    return { name: `mainbot-${b.id}.${slotKey(hit)}.md`, session: `mainbot-${b.id}`, bot: b.name, repo: b.name, head: "", ts: hit?.chat ? new Date(hit.chat.at).toISOString() : null,
      live: false, terminal: true, agent: null, perm: null, asking: null, mainbotSlot: true };
  });
}
const slotOf = (name: string) => {
  const m = name.match(/^mainbot-([0-9a-f-]{36})\.([0-9a-f-]{36}|home|unknown)\.md$/);
  const bot = m && mainBotList().find((b) => b.id === m[1]);
  return bot ? { bot, key: m![2] } : null;
};
export const isMainBotSlot = (name: string) => name.startsWith("mainbot-");
// GET /history/mainbot-…: mainBotList に無い id は null (404)
export function mainBotSlotBody(name: string): string | null {
  const s = slotOf(name);
  if (!s) return null;
  const hit = latestBotChat(s.bot.id);
  const head = `(${s.bot.name} の返事の記録がありません。`;
  if (!hit) return head + "Orca から会話を読めていません。送る時にもう一度読みます)";
  if (!hit.chat) return head + `送ると ${s.bot.name} の Home Chat に届きます)`;
  const to = Date.now() - hit.chat.at > COLD_MS ? `${s.bot.name} の新しい会話に届きます。会話『${hit.chat.title}』は最後の動きから時間が空いています)` : `Orca の会話『${hit.chat.title}』に届きます)`;
  return head + `送ると ${to}` + (hit.chat.lastSaid ? `\n\n${hit.chat.lastSaid}` : "");
}
// POST /send の仮の行: 送る時に引き直し、画面に見せた宛先と違えば送らない
export async function mainBotSlotSend(name: string, text: string, images: unknown[], signal: AbortSignal): Promise<Response> {
  const s = slotOf(name);
  if (!s) return new Response("not found", { status: 404 });
  let chats: any[], chat: BotChat | null;
  try { chat = await readBotChat(s.bot.id, chats = await botChats(s.bot.id)); } catch {
    return new Response(`Orca から ${s.bot.name} の会話を読めないので送っていません`, { status: 502, headers: { "X-Rmv-Unconfirmed": "0" } });
  }
  const now = chat ? chat.id : "home";
  // 見せた会話が冷えて rmv が新しい会話へ移した後は、画面がまだ前の会話を指していても、移した先が一番新しい間は送る
  if (s.key !== "unknown" && s.key !== now && movedTo.get(s.key) !== now) return new Response(`${s.bot.name} の一番新しい会話が変わったので送っていません。もう一度送ってください`, { status: 409 });
  if (signal.aborted) return new Response("送信は中断されました", { status: 499 });
  if (!chat) return botSend(name, { id: s.bot.id, chat: null }, text, images, { homeChat: true });
  return coldSend(name, s.bot.id, chat.id, chats, text, images); // 元の返事が無いので案内の 1 行は付けない
}

// 窓口役の Bot の会話は、最後の動きから 1 時間を超えるとキャッシュが切れ、続けて送ると履歴を全部書き直すので、新しい会話を開いて送る
// lastActivityAt は返事を書き終えた時刻で、キャッシュが数え始める最後の呼び出しより少し後なので、新しい会話を開く側に 5 分寄せる
const COLD_MS = 55 * 60_000;
// ponytail: 冷えた元の会話 → rmv が開いた会話。起動中だけ覚える (2 本目を開かない・仮の行で 409 を出さない)。起動し直した後は 1 本余分に開くことがある
const movedTo = new Map<string, string>();
// 前に移した元で、元が温かく戻っていなければ移した先へ読み替え (その時も案内を付ける)、それが一覧にあって冷えていれば新しい会話を開いて送る (note = 案内の 1 行)。一覧に無い会話はそのままそこへ送る
// 新しい会話を開けなかった (502) 時は、開こうとした元の会話へ送る。時間切れ (504 = 届いたか不明) は送り直さない
async function coldSend(name: string, id: string, chat: string, chats: any[], text: string, images: unknown[], note?: string): Promise<Response> {
  const listed = (c: string) => chats.find((x) => !x?.closed && typeof x?.id === "string" && x.id.toLowerCase() === c.toLowerCase());
  const warm = (c: any) => isTime(c?.lastActivityAt) && Date.now() - c.lastActivityAt <= COLD_MS;
  const moved = movedTo.get(chat);
  const to = moved && listed(moved) && !warm(listed(chat)) ? moved : chat;
  const c = listed(to);
  const via = to !== chat && note ? { redirect: { from: chat, note, moved: true } } : {};
  if (!c || !isTime(c.lastActivityAt) || warm(c)) return botSend(name, { id, chat: to }, text, images, via);
  let msg = "";
  const r = await botSend(name, { id, chat: to }, text, images, { newChat: true, sent: (out) => { try { msg = String(JSON.parse(out)?.result?.messageId ?? ""); } catch { /* id が読めなければ覚えない */ } }, ...(note ? { redirect: { from: to, note } } : {}) });
  if (r.status === 502) return botSend(name, { id, chat: to }, text, images, via);
  const opened = r.ok && msg ? await openedChat(msg) : null;
  if (opened) movedTo.set(chat, opened), movedTo.set(to, opened);
  return r;
}
// send の返りには開いた会話の id が無いので、送った連絡 (messageId) の inbox の宛先 (orca_session_id:<会話 id>) から引く。読めなければ null
async function openedChat(msg: string): Promise<string | null> {
  try {
    const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith("ORCA_")));
    const p = Bun.spawn([ORCA, "orchestration", "inbox", "--limit", "50", "--full", "--json"], { cwd: "/", env, stdout: "pipe", stderr: "ignore", timeout: 5000 });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    const m = code === 0 ? JSON.parse(out)?.result?.messages?.find((m: any) => m?.id === msg) : null;
    const chat = String(m?.to_handle ?? "").match(/^orca_session_id:(.+)$/)?.[1];
    return isBotUuid(chat) ? chat : null;
  } catch { return null; }
}

// Orca の Look around の回は読むだけで、そこへ送った依頼は配られない。行の会話の題が Look around・一覧が読めて Home がある・行の会話がその一覧に無い、の 3 つがそろった時だけ Home の会話へ回す
// 1 つでも欠けたら (一覧が読めない時も) 行の会話へ送る。題を先に見るので、普通の行は Orca を余計に呼ばない
export async function lookAroundHome(target: { id?: unknown; chat?: unknown }, title: unknown): Promise<string | null> {
  const { id, chat } = target;
  if (title !== "Look around" || !isBotUuid(id) || !isBotUuid(chat)) return null;
  let chats: any[];
  try { chats = await botChats(id); } catch (e) {
    console.error("orca bot chats:", String(e).replace(/\s+/g, " "));
    return null;
  }
  const home = chats.find((c) => c?.home === true && isBotUuid(c.id));
  if (!home || chats.some((c) => typeof c?.id === "string" && c.id.toLowerCase() === chat.toLowerCase())) return null;
  return home.id;
}
export async function botRowSend(name: string, meta: { orca_bot: { id?: unknown; chat?: unknown; name?: unknown }; session_title?: unknown; session_id?: unknown }, text: string, images: unknown[], signal: AbortSignal): Promise<Response> {
  const bot = meta.orca_bot;
  let title = meta.session_title;
  const sid = meta.session_id;
  // Codex の hook はファイル名に UUID 全体を入れる。Claude の hook は先頭 8 字だけ。
  if (title == null && isBotUuid(sid) && name.includes(`-${sid}-`)) {
    const codexHome = process.env.CODEX_HOME || `${homedir()}/.codex`;
    try {
      const index = await Bun.file(`${codexHome}/session_index.jsonl`).text();
      if (index.split("\n").some((line) => {
        try {
          const entry = JSON.parse(line);
          return entry?.id === sid && entry.thread_name === "Look around";
        } catch { return false; }
      })) title = "Look around";
    } catch (err) {
      if ((err as NodeJS.ErrnoException).code !== "ENOENT") console.error("codex session index:", String(err));
    }
  }
  const home = await lookAroundHome(bot, title);
  if (signal.aborted) return new Response("送信は中断されました", { status: 499 });
  if (!home && isMainBot(bot) && isBotUuid(bot.id) && isBotUuid(bot.chat)) { // 窓口役の返事の行: 会話が冷えていれば新しい会話へ。一覧が読めなければ行の会話へ
    let chats: any[] | null = null;
    try { chats = await botChats(bot.id); } catch (e) { console.error("orca bot chats:", String(e).replace(/\s+/g, " ")); }
    if (signal.aborted) return new Response("送信は中断されました", { status: 499 });
    if (chats) return coldSend(name, bot.id, bot.chat, chats, text, images, `(この文は ${String(bot.name ?? "Bot")} の会話『${meta.session_title}』の返事への返事です。その会話は最後の動きから時間が空いたので、新しい会話に送りました。元の返事: ${HIST}/${name})`);
  }
  if (!home) return botSend(name, bot, text, images);
  const note = `(この文は ${String(bot.name ?? "Bot")} の会話『${title}』の返事への返事です。その会話は読むだけなので Home に送りました。元の返事: ${HIST}/${name})`;
  return botSend(name, { id: bot.id, chat: home }, text, images, { redirect: { from: bot.chat as string, note } });
}

// 電球アイコン (owner に返事を求めている印): Bot ごとの一番新しい返事が end "ng" で、rmv から返していなければ owed を付ける。state/bot-replied.json = { <bot id (小文字)>: 返した時のその Bot の一番新しい返事の name }
// 書くのは /send が ok で返った時だけ (502・504 = 届いていない・届いたか不明では書かない)。Orca で直に返した時は rmv に見えず、Bot の次の返事の締めで決まる
const BOT_REPLIED = `${STATE}/bot-replied.json`;
const botReplied: Record<string, string> = await Bun.file(BOT_REPLIED).json().then(
  (v) => (v && typeof v === "object" && !Array.isArray(v) ? v : (console.error("bot-replied.json: 形が違うので空として扱う"), {})),
  (e) => { if (existsSync(BOT_REPLIED)) console.error("bot-replied.json: 読めないので空として扱う:", String(e)); return {}; }); // 無い (入れた直後) は黙って空
// Orca の Bot 本体の返事だけ (汎用の口の相手・subagent は外す)
const owedKey = (e: { botId?: string | null; sub: string | null; agent: unknown }) => (e.botId && isBotUuid(e.botId) && e.sub === null && !e.agent ? e.botId : null);
// 送信を受けた時点の一番新しい返事の name (送っている間に届いた返事は、これより新しいので電球アイコンが残る)
async function latestBotReply(id: string): Promise<string | null> {
  for (const n of (await readdir(HIST).catch(() => [] as string[])).filter((n) => n.endsWith("-bot.md")).sort().reverse()) {
    const m = await Bun.file(`${HIST}/${n.slice(0, -3)}.json`).json().catch(() => null);
    if (!m?.peer && typeof m?.orca_bot?.id === "string" && m.orca_bot.id.toLowerCase() === id) return n;
  }
  return null;
}
let repliedWrite: Promise<unknown> = Promise.resolve(); // 1 本ずつ書き、別の名前に書いてから置き換える (notice-seen.json と同じ)
function markReplied(id: string, name: string): Promise<void> {
  const p = repliedWrite.catch(() => {}).then(async () => {
    if ((botReplied[id] ?? "") >= name) return;
    botReplied[id] = name;
    await Bun.write(BOT_REPLIED + ".tmp", JSON.stringify(botReplied));
    await rename(BOT_REPLIED + ".tmp", BOT_REPLIED);
  });
  repliedWrite = p;
  return p.catch((e) => console.error("bot-replied.json: 書けなかった (送信は届いている):", String(e)));
}
// items は新しい順。Bot ごとに一番新しい返事だけを見る
function owedOf(items: HistItem[]): Map<string, Record<string, unknown>> {
  const owed = new Map<string, Record<string, unknown>>(), seenBot = new Set<string>();
  for (const e of items) {
    const id = owedKey(e);
    if (!id || seenBot.has(id)) continue;
    seenBot.add(id);
    if (e.end === "ng" && e.name > (botReplied[id] ?? "")) owed.set(e.name, { owed: true });
  }
  return owed;
}
// Bot の許可待ちの行 (botperm-…): Orca がその会話を blocked と答えた物だけ
async function permRows(botPerms: HistInput["botPerms"]): Promise<ListRow[]> {
  const blocked = botPerms.size ? await blockedBotChats() : null;
  const out: ListRow[] = [];
  for (const [session, p] of botPerms) {
    if (!p.orca_bot || !blocked?.has(p.orca_bot.chat)) continue;
    const bot = p.orca_bot.name;
    out.push({ name: `botperm-${session}.md`, session, bot, repo: bot, head: "", ts: p.ts, live: false, terminal: false,
      perm: { id: p.id, tool: p.tool, detail: p.detail, ts: p.ts } });
  }
  return out;
}

// 相手の部品: Orca の Bot。返事の行は手紙 (botRowSend)、窓口役の Bot の仮の行は一番新しい会話へ (mainBotSlotSend)
export const orcaBot = {
  by: "orca-bot",
  owns: (e: Row) => !!e.bot,
  can: botPeer,
  marks: (conv: { id: string; who: { id: string } | null }) => ({ botChat: conv.id || null, botId: conv.who!.id.toLowerCase() || null }),
  async deliver({ req, name, meta, text, images, opt }: Sending) {
    if (opt.exact || opt.check) return new Response("Bot の会話へは外部配送・モデル切り替えを使えません", { status: 409 });
    if (!meta) { // 窓口役の Bot の仮の行 (返事の記録 0 件)
      if (req.signal.aborted) return new Response("送信は中断されました", { status: 499 });
      opt.extendCodexTimeout?.();
      return mainBotSlotSend(name, text, images, req.signal);
    }
    const id = String(meta.orca_bot.id ?? "").toLowerCase();
    const isMain = isBotUuid(id) && isMainBot(meta.orca_bot);
    const last = isMain ? await latestBotReply(id) : null;
    const r = await (async () => {
      if (!(await Bun.file(`${HIST}/${name}`).exists())) return new Response("not found", { status: 404 });
      if (req.signal.aborted) return new Response("送信は中断されました", { status: 499 });
      opt.extendCodexTimeout?.();
      return botRowSend(name, meta as Parameters<typeof botRowSend>[1], text, images, req.signal);
    })();
    if (r.ok && last) await markReplied(id, last);
    return r;
  },
  ownsName: (name: string) => notices.some((n) => noticeName(n) === name) || isMainBotSlot(name),
  sendsName: isMainBotSlot, // 知らせ (botitem-…) は送らない (404)
  async body(name: string) {
    const note = notices.find((n) => noticeName(n) === name);
    if (note) return new Response(await noticeBody(note), { headers: TEXT });
    const b = mainBotSlotBody(name);
    return b === null ? new Response("not found", { status: 404 }) : new Response(b, { headers: TEXT });
  },
  route: async (req: Request, path: string) => (path === "/notice/seen" && req.method === "POST" ? noticeSeenPost(req) : null),
  state: owedOf,
  // 並び: 許可待ち → 窓口役の仮の行 → 知らせ (分けて扱える画面の時だけ。呼ぶと取り直しが走る)
  async rows(h: Promise<HistInput>, opt: { notices: boolean }) {
    const { items, at, botPerms } = await h;
    return [...await permRows(botPerms), ...mainBotSlots(items), ...(opt.notices ? noticeRows(items, at) : [])];
  },
} satisfies Peer;
