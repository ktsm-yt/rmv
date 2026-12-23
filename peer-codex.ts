import { constants as SQLITE, Database } from "bun:sqlite";
import { CODEX_QUEUE_TIMEOUT, EXT_SID, HIST, LIVE_TTL, STATE, TEXT } from "./core.ts";
import { appendFile, open as openFile, readdir, rename, type FileHandle } from "node:fs/promises";
import { constants, existsSync } from "node:fs";
import { basename, isAbsolute } from "node:path";
import { pathToFileURL } from "node:url";
import { codexDraftOnScreen } from "./screen.ts";
import { herdrRun, type HerdrPane, readHerdrPanes } from "./place-herdr.ts";
import type { HistInput, HistItem, ListRow, Peer, Row, Sending } from "./parts.ts";
const CODEX = process.env.RMV_CODEX_BIN || "codex"; // 同上。Codex の会話への赤ペンを `codex queue` で積む (launchd の PATH では /opt/homebrew/bin/codex)
// /history の行の can・peer・delivery (docs/dev-notes.md)。Codex の会話と pane は文字だけを送れる。会話 ID の分からない pane だけ端末へ打ち、ほかはキューに積む
// model = herdr の pane の行だけ (右パネルの model・effort のプルダウン。下の codexNow・codexSwitch)。返事の行 (pane 無し) は切り替えない
// alive = /exit で閉じた返事か、最後の返信から 24 時間以上たった会話か、Codex でアーカイブした会話なら真 (終了扱いにする)
export const codexPeer = (e: { codexPane?: boolean; sid?: string | null; closed?: boolean }) => ({ can: { send: true, keys: false, images: false, media: false, model: !!e.codexPane, commands: false, alive: !!e.closed }, peer: "Codex", delivery: e.codexPane && !e.sid ? "terminal" : "queue" });

// Herdr の pane は端末の ID と組み合わせて選ぶ。Codex の会話 ID は従来どおり履歴のメタデータから取る。
const CODEX_PANE_ID = /^w[\da-z]+:p[\da-z]+$/i;
const PANE_TERMINAL_ID = /^term_[\da-z]+$/i;
type CodexPaneRef = { pane: string; terminal: string };
export function codexPaneFromName(name: string): CodexPaneRef | null {
  const parts = /^codex-pane-(w[\da-z]+)-(p[\da-z]+)-(term_[\da-z]+)\.md$/i.exec(name);
  if (!parts) return null;
  const pane = parts[1] + ":" + parts[2], terminal = parts[3];
  return codexPaneRef(pane, terminal) ? { pane, terminal } : null;
}
type CodexPane = { pane: string; terminal: string; label: string; repo: string; status: string; prefix: string | null };
function codexPaneRef(pane: unknown, terminal: unknown): pane is string {
  return typeof pane === "string" && pane.length <= 64 && CODEX_PANE_ID.test(pane) && !/\s/.test(pane)
    && typeof terminal === "string" && terminal.length <= 100 && PANE_TERMINAL_ID.test(terminal) && !/\s/.test(terminal);
}
// 題名 (~/.codex/config.toml の [tui] terminal_title を "thread-id" で終える設定、docs/config.md) の末尾の欄 = 会話 ID の前方。thread-id は 29 字で切れて末尾に "..." が付く。
// 末尾の欄だけを見る: 設定の無い Codex の会話の題に別の会話の UUID が入っていても結ばない (末尾のフォルダ名が UUID 形の時はまだ結ぶ)
const TITLE_SID = / \| ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{5,12})(?:\.\.\.|…)?\s*$/;
const titlePrefix = (title: unknown) => (typeof title === "string" && title.match(TITLE_SID)?.[1]) || null;
// 前方がちょうど 1 つの会話 (記録の session_id の種類。記録の数ではない) に当たった時だけ、その会話の UUID。0 か 2 以上は結ばない
function boundSid(prefix: string | null, sids: Iterable<unknown>): string | null {
  if (!prefix) return null;
  const hit = new Set([...sids].filter((s): s is string => typeof s === "string" && EXT_SID.test(s) && s.startsWith(prefix)));
  return hit.size === 1 ? [...hit][0] : null;
}
// 送る直前に記録を読み直す (一覧のキャッシュを使わない)。Codex の返事の記録 (hooks/codex-stop.py) の返事の name と session_id
async function codexRecords(): Promise<{ name: string; sid: unknown }[]> {
  const names = (await readdir(HIST).catch(() => [] as string[])).filter((n) => n.endsWith(".json"));
  const metas = await Promise.all(names.map((n) => Bun.file(`${HIST}/${n}`).json().catch(() => null)));
  return names.flatMap((n, i) => { const m = metas[i]; return m?.agent_kind === "codex" && m.orca_bot == null && m.peer == null ? [{ name: n.slice(0, -5) + ".md", sid: m.session_id }] : []; });
}
const codexRecordSids = async () => (await codexRecords()).map((r) => r.sid);
// 専用 App Server・読み取り専用の設定が無い pane だけ、題名で会話を結ぶ (どちらかがある pane は今の動きのまま)
const titleBinds = (name: string) => !codexPaneBackends.has(name) && !codexReplyBindings.has(name);
async function titleThread({ pane, terminal }: CodexPaneRef): Promise<string | null> {
  const p = await currentCodexPane(pane, terminal).catch(() => null);
  return p ? boundSid(p.prefix, await codexRecordSids()) : null;
}
function codexPaneInfo(p: (HerdrPane & { terminal_title?: unknown }) | null | undefined): CodexPane | null {
  if (p?.agent !== "codex" || !codexPaneRef(p.pane_id, p.terminal_id)) return null;
  const label = typeof p.label === "string" ? p.label.trim() : "";
  const cwd = typeof p.cwd === "string" ? p.cwd : "";
  const repo = cwd.split("/").filter(Boolean).at(-1) ?? "";
  return { pane: p.pane_id, terminal: String(p.terminal_id), label: label || p.pane_id, repo, status: typeof p.agent_status === "string" ? p.agent_status : "unknown", prefix: titlePrefix(p.terminal_title) };
}
let codexPaneCache: { at: number; panes: Promise<CodexPane[] | null> } | null = null;
export async function liveCodexPanes(): Promise<CodexPane[]> {
  if (!codexPaneCache || Date.now() - codexPaneCache.at >= LIVE_TTL) {
    const panes = readHerdrPanes().then((panes) => panes?.map(codexPaneInfo).filter((p): p is CodexPane => p !== null) ?? null);
    codexPaneCache = { at: Date.now(), panes };
  }
  return (await codexPaneCache.panes) ?? [];
}
async function currentCodexPane(pane: string, terminal: string): Promise<CodexPane | null> {
  const r = await herdrRun(["pane", "get", pane]);
  const p = r.code === 0 ? codexPaneInfo(JSON.parse(r.out)?.result?.pane) : null;
  return p?.pane === pane && p.terminal === terminal ? p : null;
}
function paneChanged(): Response { return new Response("選んだCodexの端末が見つからないか、入れ替わりました", { status: 409 }); }

type CodexPaneBackend = { url: string; tokenEnv: string };
export const codexPaneBackends = new Map<string, CodexPaneBackend>();
try {
  const registered = new Set<string>();
  for (const [name, backend] of Object.entries(JSON.parse(process.env.RMV_CODEX_PANE_BACKENDS || "{}"))) {
    const { url, tokenEnv } = backend as Partial<CodexPaneBackend>;
    if (!codexPaneFromName(name) || typeof url !== "string" || !/^ws:\/\/127\.0\.0\.1:[1-9]\d{0,4}$/.test(url) ||
        Number(url.split(":").at(-1)) > 65535 || typeof tokenEnv !== "string" || !/^RMV_CODEX_TOKEN_[A-Z0-9_]+$/.test(tokenEnv)) continue;
    if (registered.has(url)) throw new Error("one Codex App Server per pane");
    registered.add(url);
    codexPaneBackends.set(name, { url, tokenEnv });
  }
} catch { codexPaneBackends.clear(); }

// codex の起動引数から `--flag <値>` / `--flag=<値>` の値を取る。並びや他の引数 (-m など) は問わない。2 回以上・値なしは null (どちらを使うか決められない)
function codexArg(argv: string[], flag: string): string | null {
  const values: string[] = [];
  for (let i = 1; i < argv.length; i++) {
    if (argv[i] === "--") break;
    if (argv[i] === flag) { if (typeof argv[i + 1] !== "string") return null; values.push(argv[++i]); }
    else if (argv[i].startsWith(flag + "=")) values.push(argv[i].slice(flag.length + 1));
  }
  return values.length === 1 ? values[0] : null;
}

// 一覧 (/history、画面が 2 秒ごとに取る) 用の会話 ID はペインごとに数秒覚える。毎回 herdr と App Server に問い合わせると、App Server が落ちている間は一覧が最大 1 秒遅れる。
// 送信の直前 (liveCodexThread) は覚えた値を使わず、毎回確かめる。覚える長さは端末の稼働状態と同じ LIVE_TTL
const codexThreadCache = new Map<string, { at: number; key: string; sid: Promise<string | null> }>();
export function cachedCodexPaneThread(name: string, pane: string, backend: CodexPaneBackend): Promise<string | null> {
  const key = `${pane}\0${backend.url}\0${backend.tokenEnv}`, hit = codexThreadCache.get(name);
  if (hit && hit.key === key && Date.now() - hit.at < LIVE_TTL) return hit.sid;
  const sid = codexPaneThread(pane, backend);
  codexThreadCache.set(name, { at: Date.now(), key, sid });
  return sid;
}

// Only dedicated, explicitly configured App Servers are queried. A shared daemon's hook environment belongs to its launch pane.
async function codexPaneThread(pane: string, { url, tokenEnv }: CodexPaneBackend): Promise<string | null> {
  const token = process.env[tokenEnv];
  if (!token) return null;
  try {
    const result = await herdrRun(["pane", "process-info", "--pane", pane]);
    if (result.code !== 0) return null;
    const info = JSON.parse(result.out)?.result?.process_info;
    if (info?.pane_id !== pane || !Array.isArray(info.foreground_processes)) return null;
    const clients = info.foreground_processes.filter(({ argv }: { argv?: string[] }) =>
      Array.isArray(argv) && typeof argv[0] === "string" && basename(argv[0]) === "codex");
    if (clients.length !== 1 || codexArg(clients[0].argv, "--remote") !== url || codexArg(clients[0].argv, "--remote-auth-token-env") !== tokenEnv) return null;
    type BunSocket = new (url: string, options: Bun.WebSocketOptions) => WebSocket;
    const ws = new (WebSocket as typeof WebSocket & BunSocket)(url, { headers: { Authorization: `Bearer ${token}` } });
    return await new Promise<string | null>((resolve) => {
      let sid: string | null = null;
      // 先に resolve する。Bun 1.3.5 (Mac) では ws.close() の中で onclose が同期で走り、close 由来の finish(null) が先に決まって sid が常に null になっていた
      let done = false;
      const finish = (thread: string | null) => { if (done) return; done = true; clearTimeout(timer); resolve(thread); ws.close(); };
      const timer = setTimeout(() => finish(null), 1000);
      const send = (method: string, params?: object, id?: number) => ws.send(JSON.stringify({ method, params, id }));
      ws.onopen = () => send("initialize", { clientInfo: { name: "rmv", version: "1" } }, 1);
      ws.onclose = ws.onerror = () => finish(null);
      ws.onmessage = ({ data }) => {
        if (typeof data !== "string" || data.length > 65536) return finish(null);
        try {
          const response = JSON.parse(data);
          if (response.id === 1 && response.result) {
            send("initialized");
            send("thread/loaded/list", { limit: 2 }, 2);
          } else if (response.id === 2) {
            const { data, nextCursor } = response.result ?? {};
            if (!Array.isArray(data) || data.length !== 1 || nextCursor != null || typeof data[0] !== "string" || !EXT_SID.test(data[0])) return finish(null);
            sid = data[0];
            send("thread/read", { threadId: sid, includeTurns: false }, 3);
          } else if (response.id === 3) {
            const thread = response.result?.thread;
            const trusted = sid && thread?.id === sid && thread.ephemeral === false && thread.parentThreadId == null &&
              ["cli", "vscode"].includes(thread.source) && [null, undefined, "user"].includes(thread.threadSource) &&
              ["idle", "active"].includes(thread.status?.type);
            finish(trusted ? sid : null);
          } else if (response.id === 1) finish(null);
        } catch { finish(null); }
      };
    });
  } catch { return null; }
}
export async function liveCodexThread({ pane, terminal }: CodexPaneRef, backend: CodexPaneBackend): Promise<string | null> {
  return await currentCodexPane(pane, terminal).catch(() => null) ? codexPaneThread(pane, backend) : null;
}

type CompletedReply = { identity: string; text: string };
type CodexReplyBinding = { path: string; sid: string; pending?: Promise<CompletedReply | null>; cached?: {
  version: string; fileId: string; size: number; startCwd?: string; reply: CompletedReply | null;
} };
const codexReplyBindings = new Map<string, CodexReplyBinding>();
try {
  for (const [name, path] of Object.entries(JSON.parse(process.env.RMV_CODEX_PANE_REPLIES || "{}"))) {
    if (!codexPaneFromName(name) || typeof path !== "string" || !isAbsolute(path)) continue;
    const sid = basename(path).match(/^rollout-.+-([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.jsonl$/)?.[1];
    if (sid) codexReplyBindings.set(name, { path, sid });
  }
} catch { /* An absent or invalid binding leaves the pane status-only. */ }

// Read only the bound regular file and only complete, newline-terminated records.
const CODEX_REPLY_WINDOW = 2 * 1024 * 1024;
async function readCodexRollout(binding: CodexReplyBinding): Promise<CompletedReply | null> {
  let file: FileHandle | undefined;
  try {
    const opened = file = await openFile(binding.path, constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW);
    const st = await opened.stat();
    if (!st.isFile()) return null;
    const { size } = st;
    const fileId = `${st.dev}:${st.ino}`;
    const version = `${fileId}:${size}:${st.mtimeMs}:${st.ctimeMs}`;
    const prior = binding.cached;
    if (prior?.version === version) return prior.reply;
    const read = async (position: number, length: number) => {
      const buffer = Buffer.alloc(length);
      const { bytesRead } = await opened.read(buffer, 0, length, position);
      if (bytesRead !== length) throw new Error("rollout changed");
      return buffer.toString("utf8");
    };
    const first = await read(0, Math.min(size, 64 * 1024));
    const newline = first.indexOf("\n");
    if (newline < 0) return null;
    const header = JSON.parse(first.slice(0, newline));
    const meta = header?.payload;
    if (header?.type !== "session_meta" || meta?.id !== binding.sid ||
        (meta.source !== "cli" && meta.source !== "vscode") || (meta.thread_source != null && meta.thread_source !== "user")) return null;

    const start = Math.max(0, size - CODEX_REPLY_WINDOW);
    const lines = (await read(start, size - start)).split("\n");
    lines.pop(); // A writer may still be appending the final record.
    let reply: CompletedReply | null = null;
    for (let i = lines.length - 1; i >= (start ? 1 : 0); i--) {
      try {
        const record = JSON.parse(lines[i]), event = record?.payload;
        if (record?.type !== "event_msg" || event?.type !== "task_complete" || typeof event.turn_id !== "string" ||
            !event.turn_id || event.root_turn_id !== event.turn_id || typeof event.last_agent_message !== "string" ||
            !event.last_agent_message.trim()) continue;
        const text = event.last_agent_message;
        reply = { identity: Bun.hash(event.turn_id + "\0" + text).toString(), text };
        break;
      } catch { /* Invalid records never become replies. */ }
    }
    if (!reply && prior?.fileId === fileId && size > prior.size) reply = prior.reply;
    const startCwd = typeof meta.cwd === "string" && isAbsolute(meta.cwd) ? meta.cwd : undefined;
    binding.cached = { version, fileId, size, reply, startCwd };
    return reply;
  } catch { return null; }
  finally { await file?.close().catch(() => {}); }
}
export function completedCodexReply(name: string): Promise<CompletedReply | null> | null {
  const binding = codexReplyBindings.get(name);
  if (!binding) return null;
  return binding.pending ??= readCodexRollout(binding).finally(() => { binding.pending = undefined; });
}

export async function codexPaneHistory(name: string, { pane, terminal }: { pane: string; terminal: string }): Promise<Response> {
  try {
    const p = await currentCodexPane(pane, terminal);
    if (!p) return paneChanged();
    const reply = codexPaneBackends.has(name) ? null : await completedCodexReply(name);
    if (reply) return new Response(reply.text, { headers: TEXT });
    const messages = new Map([["working", "作業中"], ["idle", "待機中"], ["blocked", "入力待ち"], ["done", "完了"]]);
    return new Response(`Codex · ${messages.get(p.status) ?? "状態不明"}`, { headers: TEXT });
  } catch { return new Response("Codexの状態を確認できません", { status: 502 }); }
}

const codexPaneReady = (status: string) => status === "idle" || status === "done";
const sendingCodexPanes = new Set<string>();
export async function sendCodexPane(req: Request, { pane, terminal }: { pane: string; terminal: string }, text: string): Promise<Response> {
  text = text.replace(/[ \t\r\n]+$/, "");
  if (!text.trim() || text.length > 16_000 || /[\x00-\x1f\x7f-\x9f\u2028\u2029]/.test(text) || /^[!/]/.test(text.trimStart())) {
    return new Response("ペインに送れるのはコマンドを除く16,000字以内の1行のテキストです", { status: 400 });
  }
  if (sendingCodexPanes.has(pane)) return new Response("この端末へ送信中です", { status: 409 });
  sendingCodexPanes.add(pane);
  const unavailable = () => new Response("Codexが入力できる状態になるまで待ってください", { status: 409 });
  try {
    const first = await currentCodexPane(pane, terminal);
    if (!first) return paneChanged();
    if (!codexPaneReady(first.status)) return unavailable();
    const screen = await herdrRun(["pane", "read", pane, "--source", "visible", "--format", "ansi"]);
    const draft = screen.code === 0 ? codexDraftOnScreen(screen.out) : null;
    if (draft !== false) return new Response(draft ? "端末に書きかけがあります" : "Codexの入力欄が空か確認できません", { status: 409 });
    const current = await currentCodexPane(pane, terminal);
    if (!current) return paneChanged();
    if (!codexPaneReady(current.status)) return unavailable();
    if (req.signal.aborted) return new Response("送信は中断されました", { status: 499 });
    // v0.9.5 は第2引数をそのまま本文にする。Herdr が入力と Enter を順に送る。
    const r = await herdrRun(["agent", "prompt", pane, text]);
    if (r.code !== 0) return new Response("送信結果を確認できませんでした。端末を確認してください", { status: 502 });
    return Response.json({ ok: true, via: "herdr" }, { headers: { "cache-control": "no-store" } });
  } catch { return new Response("送信結果を確認できませんでした。端末を確認してください", { status: 502 }); }
  finally { sendingCodexPanes.delete(pane); }
}

// ---- model・effort の切り替え (POST /switch・GET /now の Codex の pane の行)
// 打つのは 1 行のスラッシュコマンド: model は `/model <slug> --reasoning=<今の effort>`、effort は `/model --reasoning=<値>`。どちらも『この会話だけ』で ~/.codex/config.toml は書かない (Codex 0.177.4 で確かめた)。
// `/model <slug>` だけだと effort がその model の既定に戻るので、今の effort を付けて打つ。引数なしの `/model` は一覧を矢印で選ぶ画面になるので打たない
const CODEX_MODEL = /^[a-z0-9][a-z0-9.-]{0,40}$/, CODEX_EFFORT = /^[a-z]{1,16}$/; // 頭が - にならず空白が入らない (1 行に組む前に、画面と一覧から読んだ値もこれで見る)
const CODEX_EFFORTS = ["low", "medium", "high", "xhigh", "max"]; // 一覧が読めない時の effort の候補
type CodexModel = { slug: string; display: string; efforts: string[]; list: boolean; priority: number };
// 候補は Codex 自身の一覧 (${CODEX_HOME:-~/.codex}/models_cache.json)。visibility "list" を priority の順 = 引数なしの /model の一覧と同じ並び
// ponytail: Codex の内部のファイル。形が変わったら候補は今の値だけに減る (切り替えは打てる)
async function codexModels(): Promise<CodexModel[]> {
  const home = process.env.CODEX_HOME || `${process.env.HOME}/.codex`;
  const j = await Bun.file(`${home}/models_cache.json`).json().catch(() => null);
  if (!Array.isArray(j?.models)) return [];
  return j.models.flatMap((m: any) => typeof m?.slug === "string" && typeof m.display_name === "string" && CODEX_MODEL.test(m.slug) ? [{
    slug: m.slug, display: m.display_name, list: m.visibility === "list", priority: Number(m.priority) || 0,
    efforts: (Array.isArray(m.supported_reasoning_levels) ? m.supported_reasoning_levels : []).map((l: any) => l?.effort).filter((x: unknown): x is string => typeof x === "string" && CODEX_EFFORT.test(x)),
  }] : []).sort((a: CodexModel, b: CodexModel) => a.priority - b.priority);
}
const effortsOf = (models: CodexModel[], slug: string | null) => { const e = models.find((m) => m.slug === slug)?.efforts; return e?.length ? e : CODEX_EFFORTS; };
// 画面の下の行 (footer) の先頭の欄『GPT-6.3-Astra high』を {model: slug, effort} にする。footer = 最後の › の行の後の最初の空行の次の行 (screen.ts の codexDraftOnScreen と同じ見つけ方)。
// 表示名 → slug は一覧の display_name に当たる物だけ。effort もその model が受け付ける物だけ (先頭が会話の題などの『語 語』を model・effort と読まない)。
// 一覧が読めない時は GPT- か o<数字> で始まる表示名だけを、小文字にして空白を - にした slug として読む。読めない・式に合わない値は null (打たない)
// ponytail: user の [tui] status_line で model-with-reasoning が先頭に無いと読めない。端末で直接 /model を打った分は行を選び直すまで古い表示
function codexFooter(screen: string, models: CodexModel[]): { model: string; effort: string } | null {
  const plain = screen.split("\n").map((l) => l.replace(/\x1b\[[0-9;:?]*[A-Za-z]/g, "").replace(/\r$/, ""));
  const marker = plain.findLastIndex((l) => /^›(?:\s|$)/.test(l));
  const separator = marker < 0 ? -1 : plain.findIndex((l, i) => i > marker && !l.trim());
  const head = separator < 0 ? "" : (plain[separator + 1] ?? "").trim().split(" · ")[0];
  const m = head.match(/^(.+) (\S+)$/);
  if (!m) return null;
  const hit = models.find((x) => x.display === m[1]);
  const model = hit ? hit.slug : !models.length && /^(gpt-|o\d)/i.test(m[1]) ? m[1].toLowerCase().replace(/\s+/g, "-") : "";
  const effortOk = hit ? effortsOf(models, hit.slug).includes(m[2]) : CODEX_EFFORT.test(m[2]);
  return CODEX_MODEL.test(model) && effortOk ? { model, effort: m[2] } : null;
}
// Codex の断りの行 (『■ Reasoning level … is unavailable …』)。打つ前と比べて、増えたか最後の字が変わったら断られた
const codexRejects = (screen: string) => screen.split("\n").map((l) => l.replace(/\x1b\[[0-9;:?]*[A-Za-z]/g, "").replace(/\r$/, "").trim()).filter((l) => l.startsWith("■ "));
const readPane = async (pane: string) => {
  const r = await herdrRun(["pane", "read", pane, "--source", "visible", "--format", "ansi"]);
  if (r.code !== 0) throw new Error("pane read");
  return r.out;
};
const nowJson = (v: object) => Response.json(v, { headers: { "cache-control": "no-store" } });
export async function codexNow(name: string): Promise<Response> {
  const ref = codexPaneFromName(name)!, models = await codexModels();
  const cur = await currentCodexPane(ref.pane, ref.terminal).then((p) => p && readPane(ref.pane)).then((s) => s ? codexFooter(s, models) : null).catch(() => null);
  const listed = models.filter((m) => m.list).map((m) => m.slug);
  return nowJson({ model: cur?.model ?? null, effort: cur?.effort ?? null, ctx: null, models: listed.length ? listed : cur ? [cur.model] : [], efforts: effortsOf(models, cur?.model ?? null) });
}
const SWITCH_WAIT_MS = Number(process.env.RMV_CODEX_SWITCH_WAIT_MS ?? 3000); // 打った後に footer が変わるのを待つ長さ (env は試験用)
export async function codexSwitch(req: Request, name: string, cmd: string, value: string, liveThread: unknown): Promise<Response> {
  if (!(cmd === "model" ? CODEX_MODEL : CODEX_EFFORT).test(value)) return new Response("bad cmd / value", { status: 400 });
  const ref = codexPaneFromName(name)!, { pane, terminal } = ref;
  const no = (why: string) => new Response(`今は切り替えられません: ${why}`, { status: 409 });
  const unsure = () => new Response("切り替わったか確かめられません。Codex の画面を見てください", { status: 502 });
  // 鍵は sendCodexPane と同じ。持っている間、会話 ID の分からない pane への送信も『送信中』で断る (キューに積む送信は通る。docs/config.md の残る競合)
  if (sendingCodexPanes.has(pane)) return no("この端末へ送信中です");
  sendingCodexPanes.add(pane);
  let typed = false;
  try {
    const models = await codexModels();
    // 1・2: 同じ pane・同じ会話か、Codex の状態。3: 入力欄の書きかけ。打つ直前にもう一度全部見る (4)
    const check = async (): Promise<Response | { screen: string }> => {
      const p = await currentCodexPane(pane, terminal);
      if (!p) return paneChanged();
      if (typeof liveThread === "string") {
        const backend = codexPaneBackends.get(name);
        const thread = backend ? await liveCodexThread(ref, backend) : titleBinds(name) ? await titleThread(ref) : null;
        if (!thread || thread !== liveThread) return codexThreadChanged();
      }
      if (p.status === "working") return no("作業中");
      if (p.status === "blocked") return no("許可待ち");
      if (!codexPaneReady(p.status)) return no("Codex の状態が分かりません");
      const screen = await readPane(pane);
      const draft = codexDraftOnScreen(screen);
      if (draft) return no("入力欄に書きかけがあります");
      if (draft === null) return no("入力欄を確かめられません");
      return { screen };
    };
    const first = await check();
    if (first instanceof Response) return first;
    const last = await check();
    if (last instanceof Response) return last;
    const cur = codexFooter(last.screen, models);
    if (!cur) return no("今の model・effort を画面から読めません");
    if (req.signal.aborted) return new Response("切り替えは中断されました", { status: 499 });
    const want = cmd === "model" ? { model: value, effort: cur.effort } : { model: cur.model, effort: value };
    const before = codexRejects(last.screen);
    typed = true;
    const r = await herdrRun(["agent", "prompt", pane, cmd === "model" ? `/model ${value} --reasoning=${cur.effort}` : `/model --reasoning=${value}`]);
    if (r.code !== 0) return unsure();
    // 6: footer が頼んだ組になれば成功 (古い ■ の行が残っていても)。新しい ■ の行が出たら Codex の断り (Codex は元のまま)。どちらでもなく時間が来たら分からない
    for (const t0 = Date.now(); Date.now() - t0 < SWITCH_WAIT_MS; await Bun.sleep(200)) {
      if (!(await currentCodexPane(pane, terminal))) return unsure();
      const screen = await readPane(pane);
      const now = codexFooter(screen, models);
      if (now?.model === want.model && now.effort === want.effort) return nowJson({ ok: true, ...want, efforts: effortsOf(models, want.model) });
      const rej = codexRejects(screen);
      if (rej.length > before.length || (rej.length && rej.at(-1) !== before.at(-1))) return new Response(rej.at(-1)!.slice(2), { status: 409 });
    }
    return unsure();
  } catch { return typed ? unsure() : new Response("Codex の状態を確かめられません", { status: 502 }); }
  finally { sendingCodexPanes.delete(pane); }
}

// Codex の会話の返事 (hooks/codex-stop.py が agent_kind: "codex" で記録) への赤ペン: 端末には打たず、Codex 自身のキューに積む (`codex queue`)。
// 赤ペンの宛先は返事に保存された UUID。稼働ペインから送る時も App Server が確認した UUID と一致する必要がある。
// 成功 = キューに積めた。Codex が実行中・承認待ちなら Codex 側で順番を待ち、読み込み済みで手が空いた会話なら Codex が次の turn を始める (2026-11-18 隔離 app-server で実測)。
// 画像・クイックボタンの reset・send() の内部呼び出し (/switch と /ext/deliver が渡す exact / check) は Codex に通さない (黙って捨てずに断る)。shell を通さず argv で渡す
export function codexThreadChanged(): Response {
  return new Response("選んだCodexの会話が変わったか確認できません。送り先を選び直してください", { status: 409 });
}
export async function codexQueue(name: string, sid: string, text: string, images: unknown[], reset: boolean, backend?: CodexPaneBackend): Promise<Response> {
  if (images.length) return new Response("codex: 画像は送れない (文字だけ)。画像を外して送る", { status: 400 });
  if (reset) return new Response("codex: 入力欄を空にする送り方は使えない", { status: 400 });
  if (sid.length !== 36 || !EXT_SID.test(sid)) return new Response("codex: 記録の会話 ID が UUID でない", { status: 409 });
  if (!text.trim() || text.includes("\0")) return new Response("codex: text must be non-empty without NUL", { status: 400 });
  await appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, sid, codex: true }) + "\n").catch(() => {});
  try {
    // --message=<text>: 本文が "-" で始まっても flag にしない
    const remote = backend ? ["--remote", backend.url, "--remote-auth-token-env", backend.tokenEnv] : [];
    const p = Bun.spawn([CODEX, "queue", "--thread", sid, `--message=${text}`, ...remote], { stdin: "ignore", stdout: "pipe", stderr: "pipe" });
    // 時間切れは登録済みか判明しない。確認せずに再送すると 2 回積まれうる。
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      const result = await Promise.race([
        Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]),
        new Promise<null>((resolve) => { timer = setTimeout(() => { p.kill(); resolve(null); }, CODEX_QUEUE_TIMEOUT); }),
      ]);
      if (!result || p.signalCode) return new Response("codex queue: 登録できたか不明。Codex のキューを確認してください", { status: 504 });
      const [out, err, code] = result;
      // Codex の側で終わった (archived の) 会話。Codex 0.160.0・0.177.4 の字『… is archived. Run `codex unarchive …』で見分ける (字が変わった Codex では下の長い英語に戻る)
      if (code !== 0 && / is archived\b/.test(err + "\n" + out)) return new Response("この Codex の会話は終わっています。/exit で行を閉じられます", { status: 409 });
      if (code !== 0) return new Response(`codex queue exit ${code}: ${(err.trim() || out.trim()).slice(0, 500)}`, { status: 502 });
      return Response.json({ ok: true, via: "codex-queue", out: out.trim() }, { headers: { "cache-control": "no-store" } });
    } finally { clearTimeout(timer); }
  } catch (e) {
    return new Response(`codex spawn failed: ${e}`, { status: 502 });
  }
}

// /exit で閉じた Codex の返事の行 (item 555)。state/codex-closed.json = { <会話 UUID>: 閉じた時のその会話の一番新しい返事の name }。記録 (state/history) は消さない。
// 新しい返事の name は閉じた時の name より大きい (name はマイクロ秒までの時刻で始まる。hooks/codex-stop.py) ので、新しい返事が来ると印が当たらなくなり行が戻る。
// ponytail: 同じマイクロ秒の返事・時計の巻き戻りでは行が戻らない (電球アイコンの bot-replied.json と同じ前提)
const CODEX_CLOSED = `${STATE}/codex-closed.json`;
const codexClosed: Record<string, string> = await Bun.file(CODEX_CLOSED).json().then((v) => (v && typeof v === "object" && !Array.isArray(v) ? v : {}), () => ({})); // 読めない・形が違う時は空
let closedWrite: Promise<unknown> = Promise.resolve();
// 1 本ずつ書く。別の名前に書いて置き換えてからメモリに入れる (書けなかった時は前のまま。同じ操作をもう一度できる)。前の値より古い name では上書きしない
function closeCodex(sid: string, name: string): Promise<void> {
  const p = closedWrite.catch(() => {}).then(async () => {
    if ((codexClosed[sid] ?? "") >= name) return;
    await Bun.write(CODEX_CLOSED + ".tmp", JSON.stringify({ ...codexClosed, [sid]: name }));
    await rename(CODEX_CLOSED + ".tmp", CODEX_CLOSED);
    codexClosed[sid] = name;
  });
  closedWrite = p;
  return p;
}
// Codex でのアーカイブと解除は /history ごとに読む。DB が無い環境やスキーマが違う版では rmv の /exit だけで判定する。
function archivedCodexSids(items: { sid?: string | null }[]): Set<string> {
  const ids = [...new Set(items.flatMap(({ sid }) => sid ? [sid] : []))];
  if (!ids.length) return new Set();
  const path = `${process.env.CODEX_HOME || `${process.env.HOME}/.codex`}/state_5.sqlite`;
  let db: Database | undefined;
  try {
    // Codex が全部閉じると -wal と -shm が消える。その時に普通の読み取り専用で開くと、macOS では開けず、Linux では Codex のフォルダに 2 つを作ってしまう。書き手がいないので immutable で読む
    db = existsSync(`${path}-wal`)
      ? new Database(path, { readonly: true })
      : new Database(`${pathToFileURL(path).href}?immutable=1`, SQLITE.SQLITE_OPEN_READONLY | SQLITE.SQLITE_OPEN_URI);
    const rows = db.query<{ id: string }, string[]>(`SELECT id FROM threads WHERE archived = 1 AND id IN (${ids.map(() => "?").join(",")})`).all(...ids);
    return new Set(rows.map(({ id }) => id));
  } catch {
    return new Set();
  } finally {
    db?.close();
  }
}

export function codexIdle(times: (string | null)[], now: number): boolean {
  const latest = Math.max(...times.map((ts) => Date.parse(ts ?? "")).filter(Number.isFinite));
  return Number.isFinite(latest) && now - latest >= 24 * 60 * 60 * 1000;
}

function closedOf(items: HistItem[]): Map<string, Record<string, unknown>> {
  const codexItems = items.filter((e) => e.codex);
  const archived = archivedCodexSids(codexItems);
  const times = new Map<string, (string | null)[]>();
  for (const { sid, ts } of codexItems) {
    if (!sid) continue;
    if (!times.has(sid)) times.set(sid, []);
    times.get(sid)!.push(ts);
  }
  const idle = new Set<string>(), now = Date.now();
  for (const [sid, values] of times) if (codexIdle(values, now)) idle.add(sid);
  const state = new Map<string, Record<string, unknown>>();
  for (const { sid, name } of codexItems) {
    if (!sid) continue;
    if (archived.has(sid)) state.set(name, { closed: true, archived: true });
    else if (idle.has(sid) || name <= (codexClosed[sid] ?? "")) state.set(name, { closed: true });
  }
  return state;
}
// 返事の行への /exit: Codex には何も送らず、その会話の一番新しい返事 (画面が見ている返事でなく、記録の session_id で引く) までを閉じる
async function closeCodexRow(name: string, sid: string, images: unknown[]): Promise<Response> {
  if (images.length) return new Response("codex: 画像は送れない (文字だけ)。画像を外して送る", { status: 400 });
  if (sid.length !== 36 || !EXT_SID.test(sid)) return new Response("codex: 記録の会話 ID が UUID でない", { status: 409 });
  const last = (await codexRecords()).filter((r) => r.sid === sid).map((r) => r.name).sort().at(-1);
  if (!last) return new Response("not found", { status: 404 });
  try { await closeCodex(sid, last); } catch { return new Response("行を閉じられませんでした (state に書けない)", { status: 500 }); }
  await appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, sid, codexClose: true }) + "\n").catch(() => {});
  return Response.json({ ok: true, via: "closed" }, { headers: { "cache-control": "no-store" } });
}
const isExit = (text: string) => text.trim() === "/exit";

// 相手の部品: Codex。行は印 codex (返事は here.ts、pane の行は server.ts history) で見分け、送るのは自分で: 会話はキュー (codexQueue)、会話 ID の分からない pane は herdr agent prompt (sendCodexPane)
export const codex = {
  by: "codex",
  owns: (e: Row) => !!e.codex,
  can: codexPeer,
  marks: () => ({ codex: true }),
  state: closedOf,
  ownsName: (name: string) => !!codexPaneFromName(name),
  sendsName: (name: string) => !!codexPaneFromName(name), // 記録の無い Codex の pane の行
  now: codexNow, // ownsName の名前 = pane の行だけ (返事の行は今どおり server.ts の now)
  switch: codexSwitch,
  async body(name: string, req: Request) { // GET だけ答える (ほかの method は今どおり下の振り分けへ)
    const codexPane = codexPaneFromName(name);
    return codexPane && req.method === "GET" ? codexPaneHistory(name, codexPane) : null;
  },
  // 本文のある履歴には混ぜず、viewer の一覧だけに出す (/sessions・/ext/deliver の宛先にはしない)。記録の読み込みを待たずに pane を探す
  async rows(h: Promise<HistInput>): Promise<ListRow[]> {
    const sids = h.then(({ items }) => items.filter((e) => e.codex).map((e) => e.sid), () => []);
    const rows = await Promise.all((await liveCodexPanes()).map(async (p) => {
      const session = `codex-pane-${p.pane.replace(":", "-")}-${p.terminal}`;
      const name = session + ".md";
      const backend = codexPaneBackends.get(name);
      const sid = backend ? await cachedCodexPaneThread(name, p.pane, backend) : titleBinds(name) ? boundSid(p.prefix, await sids) : null;
      const reply = backend ? null : await completedCodexReply(name);
      const startCwd = backend ? undefined : codexReplyBindings.get(name)?.cached?.startCwd;
      return { name, session, codex: true, codexPane: true, startCwd, replyTurn: reply?.identity ?? null, sid, titleSid: !backend && !!sid, repo: p.repo, head: p.label, label: p.label, // titleSid = 題名で結べた (送信先リストで返事の行と 1 行にまとめる)
        title: p.pane, status: p.status, live: true, terminal: false, ts: null, agent: null, perm: null, asking: null };
    }));
    const archived = archivedCodexSids(rows);
    return rows.map((row) => row.sid && archived.has(row.sid)
      ? { ...row, live: false, closed: true, archived: true }
      : row);
  },
  async deliver({ req, name, meta, body, text, images, reset, opt }: Sending) {
    if (!meta) { // 記録の無い pane の行 (codex-pane-…)
      if (isExit(text)) return new Response("herdr の pane で動く Codex は rmv から閉じません", { status: 400 });
      const codexPane = codexPaneFromName(name)!;
      if (opt.exact || opt.check || images.length || reset) return new Response("Codexのペインへは送信欄から1行のテキストを送ってください", { status: 400 });
      if (typeof body?.liveThread === "string") {
        const backend = codexPaneBackends.get(name);
        // 積む先は画面の送った値でなく、今の pane から引き直した UUID (題名の道は記録の UUID)
        const thread = backend ? await liveCodexThread(codexPane, backend) : titleBinds(name) ? await titleThread(codexPane) : null;
        if (!thread || thread !== body.liveThread) return codexThreadChanged();
        if (req.signal.aborted) return new Response("送信は中断されました", { status: 499 });
        opt.extendCodexTimeout?.();
        return codexQueue(name, thread, text, images, reset, backend);
      }
      return sendCodexPane(req, codexPane, text);
    }
    if (opt.exact || opt.check) return new Response("codex: 外部配送・モデル切り替えは Codex の会話に送らない", { status: 409 });
    if (!(await Bun.file(`${HIST}/${name}`).exists())) return new Response("not found", { status: 404 });
    const sid = typeof meta.session_id === "string" ? meta.session_id : "";
    const livePane = typeof body?.livePane === "string" ? body.livePane : "";
    const backend = livePane ? codexPaneBackends.get(livePane) : undefined;
    if (livePane) {
      const target = codexPaneFromName(livePane);
      const thread = !target ? null : backend ? await liveCodexThread(target, backend) : titleBinds(livePane) ? await titleThread(target) : null;
      if (!thread || thread !== sid) return codexThreadChanged();
    }
    if (req.signal.aborted) return new Response("送信は中断されました", { status: 499 });
    if (isExit(text)) return closeCodexRow(name, sid, images);
    opt.extendCodexTimeout?.();
    return codexQueue(name, sid, text, images, reset, backend);
  },
} satisfies Peer;
