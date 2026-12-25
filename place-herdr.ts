// herdr の pane で動く Claude Code の会話の場所の部品 (parts.ts の Place)。打つ・画面を読む・送る前の守り・許可の 1 打・生死・作業役の印・起こす・サイド。
// terminal.ts・parts.ts からは型だけ読む (値を読むと、それらがこれを import するので循環する)
import { basename } from "node:path";
import { existsSync } from "node:fs";
import { readdir, realpath } from "node:fs/promises";
import { CONFIG, HIST, LIVE_TTL, PERM_TTL, PROMPT, type Perm, type Term, herdrSessionName, isWorkerHandle, paneKey, sessionKey } from "./core.ts";
import type { PermRec } from "./events.ts";
import type { Place, SideBranch, SidePort } from "./parts.ts";
import { ccSessionsDir, claudeElsewhere, parentSeen, pidAlive } from "./peer-claude.ts"; // サイドの口だけが関数の中で読む (peer-claude.ts もこれを読むので、top-level では使わない)
import { agyDraftOnScreen, draftTextOnScreen, dropDim } from "./screen.ts";
import type { Run, Target } from "./terminal.ts";

const HERDR = process.env.RMV_HERDR_BIN || "herdr"; // env はテストの stub 差し替え用 (herdr 配下の Claude へ pane 単位で送る)
// herdr 配下の Claude は ORCA_TERMINAL_HANDLE を herdr 全体で共有するので、orca へ送ると focus 中の pane (別の Claude かもしれない) に入る。
// hook が記録した herdr_pane があれば herdr CLI で pane に直接送る。orca への fallback はしない (誤送信防止が最優先)
export const HERDR_PANE = /^[A-Za-z0-9][\w:.-]*$/; // 先頭が "-" だと flag に化ける
// sock = その entry の herdr socket (名前付き session はここで切り替わる)。null は呼び出し元の env のまま = 既定 session
export async function herdrRun(args: string[], sock: string | null = null): Promise<Run> {
  const p = Bun.spawn([HERDR, ...args], { stdout: "pipe", stderr: "pipe", ...(sock ? { env: { ...process.env, HERDR_SOCKET_PATH: sock } } : {}) });
  const [out, err, code] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]);
  return { out, err, code };
}
// orca の terminal send に流している制御文字 (Enter / Ctrl+V / 入力欄クリア) は herdr では send-keys のキー名で送る。それ以外は literal text。send-text に `--` は付けない: herdr は `--` も本文として送り、`-h` 始まりの文も flag にせず届く (2026-10-13 実測)。
// 複数行も印を付けず生で送る: Claude の入力欄に複数行のまま入り途中で送信されない。bracketed paste で囲むと『貼り付けた文』扱いになり指示として読まれにくい (2026-10-13 実 Claude で確認)
const HERDR_KEYS: Record<string, string[]> = { "\r": ["enter"], "\x16": ["ctrl+v"], "\x15\x7f": ["ctrl+u", "backspace"] };
export function herdrSend(pane: string, t: string, sock: string | null): Promise<Run> {
  const keys = HERDR_KEYS[t];
  return herdrRun(keys ? ["pane", "send-keys", pane, ...keys] : ["pane", "send-text", pane, t], sock);
}

const WORKER_LABELS = new Set(CONFIG.workerLabels ?? []); // ワーカーに回す pane 名 (state/config.json の workerLabels)。既定は無し
// sub (ワーカー) なら一覧に出す名前 (herdr の pane 名)、メインなら null。sub の返事はメインに出さず「Agent」側に出す (2026-10-16 user)。
// sub = herdr の pane 名が設定の workerLabels にある (例: foyer runner が立てた pane) 時だけ。herdr の tab の位置では決めない: どの tab に居ても印の無い会話はメイン
// (2026-12-01 user が 10-17 の「tab 1 のメイン会話以外はワーカー tab に」を置き換えた。サイドチャットのタブが workspace の一番若い tab になり、ほかの tab の会話が全部 Agent 側に回った)。
// ほかの印は別の所で見る: Orca の作業役は here.ts askPeers で Orca の起動記録 (place-orca.ts の loadWorkers)、subagent は meta.agent、サイドチャットの会話は sideMarks、窓口役でない Bot は orca_bot。
// 記録自体は残す (foyer runner が history を読んで返事にする)。許可待ちの状態行は従来どおりメインにも出る (index.html の perms は全モードから拾う)。
export function subType(meta: { herdr_label?: unknown } | null | undefined): string | null {
  const label = typeof meta?.herdr_label === "string" && meta.herdr_label ? meta.herdr_label : null;
  return label && WORKER_LABELS.has(label) ? label : null;
}
// herdr 配下の pane (hook が記録した herdr_pane)。Orca 無し (terminal 無し) の herdr だけの環境でも pane は持つ
export function herdrPaneOf(meta: { herdr_pane?: unknown }): string | null {
  return typeof meta.herdr_pane === "string" && meta.herdr_pane ? meta.herdr_pane : null;
}
// その entry の herdr socket (hook が記録した HERDR_SOCKET_PATH)。無い (古い entry) ・絶対パスでない時は null = 既定 socket として扱う
export function herdrSockOf(meta: { herdr_socket?: unknown } | null | undefined): string | null {
  return typeof meta?.herdr_socket === "string" && meta.herdr_socket.startsWith("/") ? meta.herdr_socket : null;
}
// pane 付き entry の見え方。title / lastOutputAt は Orca の端末 (herdr 全体で共有) でなく herdr の pane から取る。herdr に居ない pane は alive=false。
// herdr の list が取れない時 (agents null) は従来どおり Orca の値・alive=true。herdr agent list に出力時刻は無いので lastOutputAt は null (共有端末の別 pane の時刻を出さない)
// herdr: true = 生死を herdr だけで決める。pane の ORCA_TERMINAL_HANDLE は herdr server を起動した時の Orca 端末のもので、その端末を閉じると Orca の一覧から消える (herdr の client は別の Orca 端末で動き続ける、2026-10-13 実測)
// status = herdr の agent_status (working / blocked / idle / done)。題名の記号より確か: 裏で foyer の返事を待つ間に題名の ◑ が落ちると『静か』に見えた (2026-10-15)。Orca 端末・取れない時は null
export function paneView(pane: string | null, agents: Map<string, { title: string; status: string | null; tab: string | null; label?: string | null }> | null, orca?: Term): { alive: boolean; herdr: boolean; title: string | null; status: string | null; lastOutputAt: number | null; tab: string | null; label?: string | null } {
  if (pane && agents) { const a = agents.get(pane); return { alive: !!a, herdr: true, title: a?.title ?? null, status: a?.status ?? null, lastOutputAt: null, tab: a?.tab ?? null, label: a ? a.label : undefined }; }
  return { alive: true, herdr: false, title: orca?.title ?? null, status: null, lastOutputAt: orca?.lastOutputAt ?? null, tab: null };
}
// 既定 socket と、記録 (history / prompt) にある名前付き session の socket ごとに pane list を取って合わせる。取れない socket は飛ばし、全部取れなければ null
export async function herdrCwds(): Promise<string[] | null> {
  const cwds = new Set<string>();
  let got = false;
  for (const sock of [null, ...(await recordedSockets())]) {
    const panes = await readHerdrPanes(sock);
    if (!panes) continue;
    got = true;
    for (const p of panes) if (typeof p?.cwd === "string" && p.cwd.startsWith("/")) cwds.add(p.cwd);
  }
  return got ? [...cwds] : null;
}
async function recordedSockets(): Promise<string[]> {
  const socks = new Set<string>();
  for (const dir of [HIST, PROMPT]) {
    for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => n.endsWith(".json"))) {
      const sock = herdrSockOf(await Bun.file(`${dir}/${n}`).json().catch(() => null));
      if (sock) socks.add(sock);
    }
  }
  return [...socks];
}
// near (`<handle>__<paneKey>[__<session 名>]`) の herdr socket。名前付き session の key だけ記録から探す。既定 session や見つからない時は null
async function socketOfSession(near: string): Promise<string | null> {
  if (near.split("__").length < 3 || !/^[\w-]+$/.test(near.replaceAll("__", "-"))) return null;
  for (const [dir, ok] of [[HIST, null], [PROMPT, `${near}.json`]] as const) {
    for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => n.endsWith(".json")).sort().reverse()) {
      if (ok && n !== ok) continue;
      const m = await Bun.file(`${dir}/${n}`).json().catch(() => null);
      if (herdrSockOf(m) && sessionKey(m) === near) return herdrSockOf(m);
    }
  }
  return null;
}
// path → workspace の番号。pane は cwd が一致するか配下にある path のうち一番深い 1 つに当てる (ホームの pane が全部の path に当たらないように)。
// 番号はその path に当たった pane の workspace の最小番号 (同じフォルダが 2 つの workspace にあれば若い方)。
// 対応は label の文字でなく pane の workspace_id で取る。既定 session だけ見る (名前付き session は番号が別に振られるので混ぜない)。取れなければ null
export async function herdrOrder(paths: string[]): Promise<Map<string, number> | null> {
  try {
    const [w, p] = await Promise.all([herdrRun(["workspace", "list"]), herdrRun(["pane", "list"])]);
    const ws = w.code === 0 ? JSON.parse(w.out)?.result?.workspaces : null;
    const panes = p.code === 0 ? JSON.parse(p.out)?.result?.panes : null;
    if (!Array.isArray(ws) || !Array.isArray(panes)) return null;
    const num = new Map(ws.map((x) => [x?.workspace_id, x?.number]));
    const order = new Map<string, number>();
    for (const x of panes) {
      const n = num.get(x?.workspace_id), cwd = x?.cwd;
      if (typeof n !== "number" || typeof cwd !== "string") continue;
      const path = paths.filter((q) => cwd === q || cwd.startsWith(q + "/")).sort((a, b) => b.length - a.length)[0];
      if (path && (order.get(path) ?? Infinity) > n) order.set(path, n);
    }
    return order;
  } catch {
    return null;
  }
}

// POST /new {cwd}: まっさらな Claude Code セッションを herdr の pane で起動する (newInHerdr)。herdr が止まっている・失敗した時は Orca に落とさず理由付きの 500。送り先が Rex の会話の時は place-rex.ts の rexStart
// cwd は folders.ts の folders (orca worktree list、取れなければ herdr の pane の cwd、それも無ければ Rex の Claude の cwd) に載っている path と完全一致する時だけ (任意の dir で任意の command を走らせない)。command は RMV_NEW_CMD (既定 claude)。shell は通さない (Rex は zsh -c で起こす)
export const NEW_CMD = process.env.RMV_NEW_CMD || (CONFIG.newCommand ?? "claude");
// herdr が動いていれば選んだ cwd と同じフォルダの pane を下に分割して NEW_CMD を起動し、その pane id を返す。herdr は「フォルダごとに workspace」で使うので、
// 別フォルダの pane を分割すると新 pane がそのフォルダの画面の中に入り、選んだフォルダで立ち上がったように見えない (2026-10-13 実機)。
// 分割元 = pane list (素の shell も含む) のうち cwd 一致 → near の pane → focused → 先頭。一致する pane が無ければ workspace を新設してその root pane を使う。
// ただし cwd 一致の pane のうち agent が居らず前面が素の shell の pane (paneIsIdleShell) があれば、分割せずその pane で起動する (開くたびに pane が増えない)。複数なら near → focused → 先頭。
// 再利用した pane は user の物なので起動に失敗しても閉じない。動いていない・途中で失敗は理由付きの Error を投げる (下の newInHerdr の注記)。near は `<handle>__<paneKey>` なので paneKey が一致する pane を探す
// 前面が shell 自身だけの pane か: `herdr pane process-info` の foreground_processes が shell_pid の 1 プロセスだけ (dev server / vim / 実行中のコマンドは別 pid)。取れない・読めない時は false (誤って打ち込むより pane が増える方がまし)
// ponytail: プロンプトに打ちかけの文字があるかは見えない。上限 = shell が前面なら空きとみなす
export async function paneIsIdleShell(pane: string, sock: string | null): Promise<boolean> {
  try {
    const r = await herdrRun(["pane", "process-info", "--pane", pane], sock);
    if (r.code !== 0) return false;
    const info = JSON.parse(r.out)?.result?.process_info;
    const fg = info?.foreground_processes;
    return typeof info?.shell_pid === "number" && Array.isArray(fg) && fg.length === 1 && fg[0]?.pid === info.shell_pid;
  } catch { return false; }
}
// 失敗は理由付きの Error で投げる (呼び元が画面に出す)。Orca の端末へは落ちない (2026-10-13: 無言で Orca に落ちて原因が分からなかった)
export async function newInHerdr(cwd: string, near: unknown): Promise<string> {
  let workspace: string | null = null; // この呼びで作った workspace (起動に失敗したら閉じる)
  {
    // near が名前付き session なら、その session の socket で分割する (見つからなければ near の pane は使わず既定 session)
    const nearSock = typeof near === "string" ? await socketOfSession(near) : null;
    if (typeof near === "string" && near.split("__").length >= 3 && !nearSock) near = null;
    const st = await herdrRun(["status", "server", "--json"], nearSock);
    if (st.code !== 0 || JSON.parse(st.out)?.running !== true) throw new Error("herdr server が動いていない");
    const ls = await herdrRun(["pane", "list"], nearSock);
    if (ls.code !== 0) throw new Error(`herdr pane list に失敗: ${ls.err?.trim() || ls.code}`);
    const panes = (JSON.parse(ls.out)?.result?.panes ?? []).filter((p: any) => p?.cwd === cwd && typeof p?.pane_id === "string");
    const nearKey = String(near).split("__")[1];
    const order = (a: any[]) => [...a.filter((p) => nearKey && paneKey(p.pane_id) === nearKey), ...a.filter((p) => p.focused === true), ...a]; // near → focused → 先頭
    let reuse: any = null; // 空き shell の pane (agent キーが無いものだけ前面を確かめる)
    for (const p of order(panes.filter((p: any) => !p.agent))) if (await paneIsIdleShell(p.pane_id, nearSock)) { reuse = p; break; }
    const from = order(panes)[0];
    let pane: unknown;
    if (reuse) {
      pane = reuse.pane_id;
    } else if (from) {
      const sp = await herdrRun(["pane", "split", from.pane_id, "--direction", "down", "--cwd", cwd, "--focus"], nearSock);
      pane = sp.code === 0 ? JSON.parse(sp.out)?.result?.pane?.pane_id : null; // pane split は新 pane を .result.pane に返す (herdr --skill)
    } else {
      const ws = await herdrRun(["workspace", "create", "--cwd", cwd, "--label", cwd.split("/").filter(Boolean).pop() ?? cwd, "--focus"], nearSock);
      const res = ws.code === 0 ? JSON.parse(ws.out)?.result : null;
      pane = res?.root_pane?.pane_id;
      workspace = typeof res?.workspace?.workspace_id === "string" ? res.workspace.workspace_id : null;
    }
    if (typeof pane !== "string" || !HERDR_PANE.test(pane)) { if (workspace) await herdrRun(["workspace", "close", workspace], nearSock); throw new Error(from ? "herdr の pane 分割に失敗" : "herdr の workspace 作成に失敗"); }
    // 既定の claude は agent start (起動完了まで待ち、agent list に名前付きで載る)。他の command は shell にそのまま打つ
    const r = await herdrRun(NEW_CMD === "claude" ? ["agent", "start", `rmv-${Date.now().toString(36)}`, "--kind", "claude", "--pane", pane] : ["pane", "run", pane, NEW_CMD], nearSock);
    if (r.code === 0) {
      if (reuse) { // 再利用した pane を前に出す (best-effort、失敗しても起動は済んでいる)
        for (const a of [["workspace", "focus", reuse.workspace_id], ["tab", "focus", reuse.tab_id]]) if (typeof a[2] === "string") await herdrRun(a, nearSock);
      }
      return pane;
    }
    if (!reuse) await herdrRun(workspace ? ["workspace", "close", workspace] : ["pane", "close", pane], nearSock); // 起動に失敗した空の pane / workspace を残さない (user の既存 pane は閉じない)
    throw new Error(`${NEW_CMD} の起動に失敗: ${r.err?.trim() || r.code}`);
  }
}

// herdr の Claude が居る pane: `herdr agent list` の pane_id → {title: terminal_title (先頭の ◑ / ✳ が作業中 / 入力待ち)}。取れない (herdr 無し / exit 非 0 / JSON 不正) 時は null。memo は liveTerminals と同じ
// socket ごと (null = 既定 session) に memo する: pane id は herdr の session ごとに w1:p1 から振られて重なる。並走する呼びが同じ list を二重に叩かないよう promise を持つ
// kinds = 数える agent の種類 (一覧の相手の Peer の agent。claude と agy)。memo は種類で絞る前の一覧
type PaneAgent = { title: string; status: string | null; tab: string | null; label?: string | null; agySession?: string | null; lock?: Promise<string | null> } & { agent: unknown };
const herdrCache = new Map<string, { at: number; agents: Promise<Map<string, PaneAgent> | null> }>();
const herdrPanes = new Map<string, { at: number; open: Set<string>; closed: Set<string> }>(); // socket → pane list を取った時刻と、今ある pane・もう無い pane。取れなかった回は消す
// 一覧に無い番号を引き直す: 別の workspace へ移した pane は一覧では新しい番号になるが、前の番号でも引ける (herdr 0.9.5)。無いと数えるのは herdr が pane_not_found と答えた時だけ (答えが取れない時は、ある扱い)
// ponytail: 記録に残る閉じた pane の数だけ、一覧を取り直すたび (LIVE_TTL) に herdr を起こす。数十を超えて重くなったら、閉じたと分かった番号を覚える
async function lookGone(pane: string, sock: string | null): Promise<void> {
  const l = herdrPanes.get(sock ?? "");
  if (!l || l.open.has(pane) || l.closed.has(pane)) return;
  const r = await herdrRun(["pane", "get", pane], sock).catch(() => null);
  (r && r.code !== 0 && /pane_not_found/.test(r.out + r.err) ? l.closed : l.open).add(pane);
}
export async function herdrAgents(sock: string | null, maxAge: number, kinds: ReadonlySet<string>): Promise<Map<string, PaneAgent> | null> {
  const all = await herdrAll(sock, maxAge);
  if (!all) return null;
  const current = [...all].filter(([, v]) => kinds.has(v.agent as string));
  return new Map(await Promise.all(current.map(async ([pane, v]) => [pane, v.agent === "agy"
    ? { ...v, agySession: await (v.lock ??= agySession(pane, sock)) } // 一覧と同じ間だけ使い回す。送信時は毎回照合する
    : v] as const)));
}
function herdrAll(sock: string | null, maxAge: number): Promise<Map<string, PaneAgent> | null> {
  const hit = herdrCache.get(sock ?? "");
  if (hit && Date.now() - hit.at < maxAge) return hit.agents;
  const at = Date.now();
  const agents = (async () => {
    try {
      // pane 名は agent list に載らないので pane list から取る (今の名前。返事の後に付け直した名前も会話チップ・ヘッダートップに出る)。取れない時は label を入れず、記録の名前に任せる
      const [r, pl] = await Promise.all([herdrRun(["agent", "list"], sock), herdrRun(["pane", "list"], sock).catch(() => null)]);
      const list = r.code === 0 ? JSON.parse(r.out)?.result?.agents : null;
      let labels: Map<string, string | null> | null = null;
      try {
        const ps = pl?.code === 0 ? JSON.parse(pl.out)?.result?.panes : null;
        if (Array.isArray(ps)) labels = new Map(ps.filter((p) => typeof p?.pane_id === "string").map((p) => [p.pane_id, typeof p.label === "string" && p.label.trim() ? p.label.trim() : null]));
      } catch { labels = null; }
      if (labels) herdrPanes.set(sock ?? "", { at, open: new Set(labels.keys()), closed: new Set() }); else herdrPanes.delete(sock ?? "");
      const withLabel = (m: Map<string, PaneAgent>) => { if (labels) for (const [id, v] of m) if (labels.has(id)) v.label = labels.get(id); return m; };
      return Array.isArray(list) ? withLabel(new Map<string, PaneAgent>(list.filter((a) => typeof a?.pane_id === "string").map((a) => [a.pane_id, { agent: a.agent, title: String(a.terminal_title ?? ""), status: typeof a.agent_status === "string" ? a.agent_status : null, tab: typeof a.tab_id === "string" ? a.tab_id : null }]))) : null;
    } catch { return null; }
  })();
  herdrCache.set(sock ?? "", { at, agents });
  return agents;
}

// 送信先リストの並び順トグル (ui/chat.js) が使う、既定 session の pane → 画面の位置の通し番号 (0 から)。
// 鍵 = (workspace の number, workspace の中で tab list に出た順, 行, rect.x)。pane list の順 (分割の木の順) と tab の number は画面の順と違うので使わない (2026-12-14 実測)。
// layout を読むのは agent の居る pane がある tab だけ。一部でも読めない回は捨て、最後に全部読めた回を丸ごと使う (時点の違う配置を混ぜると並びが崩れる)。log は同じ失敗が続く間は最初の 1 回だけ (読めたらまた出す)。
// zoom 中も rect は分割の配置のまま返る (herdr 0.9.5 を隔離した session で 2026-12-14 に確かめた) ので、zoom は見ない。
// 1 度も読めていなければ空 = どの行にも位置を付けない (今と同じ新しい順)。読み中の要求は同じ読みを待ち (3 秒で打ち切って前の位置)、読んだ後 LIVE_TTL の間は同じ答えを返す
let posLast = new Map<string, number>(), posLastAt: string | null = null, posErr: string | null = null, posAt = 0, posReading: Promise<Map<string, number>> | null = null;
export function herdrPos(): Promise<Map<string, number>> {
  if (posReading) return posReading;
  if (Date.now() - posAt < LIVE_TTL) return Promise.resolve(posLast);
  posReading = Promise.race([readPos(), new Promise<never>((_, no) => setTimeout(() => no(new Error("herdr の読みが 3 秒で終わらない")), 3000))]).then( // ponytail: 固まった herdr の子は残る (固まりが続く間、1 回の読みで最大 3 つ、8 秒ごと)
    (m) => { posLastAt = new Date().toISOString(); posErr = null; return (posLast = m); },
    (e) => {
      const msg = e instanceof Error ? e.message : String(e);
      if (msg !== posErr) console.error(`herdr の pane の位置を読めない: ${msg} (前の位置を使う。最後に全部読めた時刻: ${posLastAt ?? "無し"}。同じ失敗が続く間は出さない)`);
      posErr = msg; return posLast;
    },
  ).finally(() => { posAt = Date.now(); posReading = null; });
  return posReading;
}
async function readPos(): Promise<Map<string, number>> {
  const read = async (args: string[], key: string): Promise<any[]> => {
    const r = await herdrRun(args);
    const v = r.code === 0 ? JSON.parse(r.out)?.result?.[key] : null;
    if (!Array.isArray(v)) throw new Error(`herdr ${args.join(" ")} が読めない: exit ${r.code} ${r.err.trim()}`);
    return v;
  };
  // 3 つとも待ってから並びの順で最初の失敗を投げる (先に落ちた物の文にすると、回ごとに文が変わり log が出続ける)
  const rs = await Promise.allSettled([read(["workspace", "list"], "workspaces"), read(["tab", "list"], "tabs"), read(["pane", "list"], "panes")]);
  for (const r of rs) if (r.status === "rejected") throw r.reason;
  const [ws, tabs, panes] = rs.map((r) => (r as PromiseFulfilledResult<any[]>).value);
  const num = new Map(ws.map((w) => [w?.workspace_id, w?.number]));
  const tabAt = new Map<string, number>(), seen = new Map<string, number>();
  for (const t of tabs) { const n = seen.get(t?.workspace_id) ?? 0; tabAt.set(t?.tab_id, n); seen.set(t?.workspace_id, n + 1); }
  const one = new Map<string, string>(); // tab → その tab の pane 1 つ (layout はその tab の全部の pane を返す)
  for (const p of panes) if (p?.agent && typeof p.tab_id === "string" && HERDR_PANE.test(p.pane_id ?? "") && !one.has(p.tab_id)) one.set(p.tab_id, p.pane_id);
  const keyed: [string, number[]][] = [];
  for (const [tab, pane] of one) {
    const r = await herdrRun(["pane", "layout", "--pane", pane]);
    const l = r.code === 0 ? JSON.parse(r.out)?.result?.layout : null;
    if (!Array.isArray(l?.panes)) throw new Error(`herdr pane layout --pane ${pane} が読めない: exit ${r.code} ${r.err.trim()}`);
    const w = num.get(panes.find((p) => p?.pane_id === pane)?.workspace_id);
    if (typeof w !== "number" || !tabAt.has(tab)) throw new Error(`tab ${tab} の workspace の番号か tab の順が無い`);
    // 行のまとめ: y の順に見て、行の先頭と同じ y で始まる pane のうち一番低い物の高さの半分より上で始まる pane は同じ行にする (左右で上下の仕切りがずれても 1 つの行。本物で左下 y22・右下 y20 になった。左に全高の pane があっても右の 2 段を分ける)。
    // ponytail: ずれがその一番低い pane の高さの半分以上だと別の行になる
    const ps = l.panes.filter((p: any) => typeof p?.pane_id === "string").map((p: any) => ({ id: p.pane_id as string, x: p.rect?.x ?? 0, y: p.rect?.y ?? 0, h: p.rect?.height ?? 0 })).sort((a: any, b: any) => a.y - b.y || a.x - b.x);
    let row = -1, end = -Infinity;
    for (const p of ps) { if (p.y >= end) { row++; end = p.y + Math.min(...ps.filter((q) => q.y === p.y).map((q) => q.h)) / 2; } keyed.push([p.id, [w, tabAt.get(tab)!, row, p.x]]); }
  }
  keyed.sort(([, a], [, b]) => a[0] - b[0] || a[1] - b[1] || a[2] - b[2] || a[3] - b[3]);
  return new Map(keyed.map(([pane], i) => [pane, i]));
}

export type HerdrPane = { agent?: unknown; pane_id?: unknown; terminal_id?: unknown; label?: unknown; cwd?: unknown; agent_status?: unknown };
export async function readHerdrPanes(sock: string | null = null): Promise<HerdrPane[] | null> {
  try {
    const r = await herdrRun(["pane", "list"], sock);
    const panes = r.code === 0 ? JSON.parse(r.out)?.result?.panes : null;
    return Array.isArray(panes) ? panes : null;
  } catch { return null; }
}
// 送れる pane か。pane が無い (閉じた / herdr が別の server) → 409、herdr が呼べない・応答が読めない → 502、
// pane はあるが Claude が居ない (終了して素のシェルが残った: 赤ペンの文がコマンドとして走る) → 409
export async function checkHerdrPane(pane: string, sock: string | null, agent: string | undefined): Promise<Response | null> {
  if (!HERDR_PANE.test(pane)) return new Response("bad herdr pane", { status: 409 });
  try {
    const r = await herdrRun(["pane", "get", pane], sock);
    if (r.code !== 0) return new Response(`herdr pane gone: ${r.out.trim() || r.err.trim()}`, { status: /pane_not_found/.test(r.out + r.err) ? 409 : 502 });
    if (JSON.parse(r.out)?.result?.pane?.agent !== agent) return new Response(`herdr pane ${pane} に ${agent === "agy" ? "Antigravity" : "Claude"} が居ない`, { status: 409 });
    return null;
  } catch (e) {
    return new Response(`herdr spawn failed: ${e}`, { status: 502 });
  }
}

// agy 1.5.30 の対話は選んだ会話の presence lock を開く。/clear では同じ PID で開く lock が替わる。
// 1.6.1 では起動直後は 0 個、初回の発話後に 1 個。/clear で PID は同じまま別の会話 ID の 1 個に替わった。
const LSOF = process.env.RMV_LSOF_BIN || "lsof";
const AGY_PRESENCE = process.env.RMV_AGY_PRESENCE_DIR || process.env.HOME + "/.gemini/antigravity-cli/presence";
const AGY_LOCK = /^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.lock$/;
async function agySession(pane: string, sock: string | null): Promise<string | null> {
  try {
    const r = await herdrRun(["pane", "process-info", "--pane", pane], sock);
    const info = r.code === 0 ? JSON.parse(r.out)?.result?.process_info : null;
    if (info?.pane_id !== pane || !Array.isArray(info.foreground_processes)) return null;
    const agy = info.foreground_processes.filter((p: { pid?: unknown; argv?: unknown }) =>
      Array.isArray(p.argv) && typeof p.argv[0] === "string" && basename(p.argv[0]) === "agy");
    const pid = agy[0]?.pid;
    if (agy.length !== 1 || !Number.isSafeInteger(pid) || pid <= 0) return null;
    const lsof = Bun.spawn([LSOF, "-nP", "-a", "-p", String(pid), "-Fn"], { stdout: "pipe", stderr: "ignore" });
    // 子が出力を開いたまま親だけ終わる時も、1 秒で待つのをやめる。
    const read = Promise.all([new Response(lsof.stdout).text(), lsof.exited]);
    const result = await Promise.race([read, Bun.sleep(1000)]);
    if (!result) {
      lsof.kill("SIGKILL");
      return null;
    }
    const [out, code] = result;
    if (code !== 0) return null;
    const dir = await realpath(AGY_PRESENCE).catch(() => AGY_PRESENCE);
    const prefix = `n${dir}/`;
    const ids = new Set(out.split("\n").flatMap((line) => {
      const sid = line.startsWith(prefix) ? AGY_LOCK.exec(line.slice(prefix.length))?.[1] : undefined;
      return sid ? [sid] : [];
    }));
    return ids.size === 1 ? ids.values().next().value ?? null : null;
  } catch { return null; }
}
async function checkAgy(pane: string, sock: string | null, sid: string | undefined): Promise<Run | null> {
  const now = await agySession(pane, sock);
  if (!now || !sid) return { code: 1, out: "", stale: "unread", err: "Antigravity の会話を確認できません" };
  if (now !== sid) return { code: 1, out: "", stale: "changed", err: "Antigravity が別の会話に切り替わりました" };
  return null;
}

// 会話を別の pane で再開すると (claude --resume)、前の pane で書いた記録は前の pane を向いたまま残る
// (2026-10-14 実害: 3709da0b が wF:p9 → wF:p1 に移り、p9 時代の記録から送ると「Claude が居ない」で止まった)。
// 同じ session_id の記録がある pane のうち、その pane の最新の記録 (返事 / 依頼・起動の記録) も同じ会話のものだけを候補にし、一番新しい記録を返す。
// pane の最新の記録が別の会話 = その後に別の Claude が開かれた pane なので送らない (誤送信防止)。
// left = 元の pane の最新の記録が別の会話 (元の pane に Claude が居ても、そこはもう別の会話)。一覧は再開前の返事を移った先の行に出すので、元の pane へは送らない
// ponytail: herdr pane への送信のたびに history と prompt の json を全部読む (hook が 200 件に切り詰めるので軽い)
export async function movedPane(meta: { session_id?: unknown; herdr_pane?: unknown; herdr_socket?: unknown }): Promise<{ to: Record<string, unknown> | null; left: boolean }> {
  const sid = meta.session_id;
  if (typeof sid !== "string" || !sid) return { to: null, left: false };
  const newest = new Map<string, { t: number; r: Record<string, unknown> }>(); // key = socket と pane
  for (const dir of [HIST, PROMPT]) {
    for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => n.endsWith(".json"))) {
      const r = await Bun.file(`${dir}/${n}`).json().catch(() => null);
      const pane = r && herdrPaneOf(r);
      if (!pane || !HERDR_PANE.test(pane)) continue;
      const k = `${herdrSockOf(r) ?? ""}|${pane}`;
      const t = Date.parse(String(r.ts ?? "")) || 0;
      if (t > (newest.get(k)?.t ?? -1)) newest.set(k, { t, r });
    }
  }
  const from = `${herdrSockOf(meta) ?? ""}|${herdrPaneOf(meta)}`;
  const hits = [...newest].filter(([k, v]) => k !== from && v.r.session_id === sid).sort((a, b) => b[1].t - a[1].t);
  const now = newest.get(from)?.r.session_id;
  return { to: hits[0]?.[1].r ?? null, left: typeof now === "string" && !!now && now !== sid };
}

// フォルダの一覧 (本体の folders.ts) が読む herdr の pane のフォルダ: list = 今開いている pane の cwd (Orca が取れない時の許可リスト)、order = workspace の番号順
export const paneFolders = { list: herdrCwds, order: herdrOrder };

const JSON_HEAD = { "content-type": "application/json; charset=utf-8" };
export const herdr: Place = {
  via: "herdr",
  owns: (ref) => herdrPaneOf(ref) !== null,
  targets: (t: Target) => !!t.pane,
  async type(t, s) {
    // 本文と Enter の間にも会話が替わり得る。打鍵のたび確認して止める。
    if (t.agySession) {
      const bad = await checkAgy(t.pane!, t.sock, t.agySession);
      if (bad) return bad;
      if (t.agyEnterDeadline !== undefined && performance.now() >= t.agyEnterDeadline) {
        return { code: 1, out: "", err: "", late: true };
      }
    }
    return herdrSend(t.pane!, s, t.sock);
  },
  async screen(t, what) {
    // 画像: herdr には draft フィールドが無い: 画面 (visible) 上の [Image #N] を数える。送信済みの分も数えるが attach は増減だけ見るので足りる
    if (what === "images") { const r = await herdrRun(["pane", "read", t.pane!, "--source", "visible"], t.sock).catch(() => null); return r && r.code === 0 ? r.out : null; }
    // 書きかけ: 見えている画面 (色付き、薄字は dropDim で落とす)
    const r = await herdrRun(["pane", "read", t.pane!, "--source", "visible", "--format", "ansi"], t.sock);
    if (r.code !== 0) return null;
    return t.agySession ? agyDraftOnScreen(r.out) : draftTextOnScreen(r.out.split("\n").map(dropDim));
  },
  async guard(meta, { agent }) {
    let pane = herdrPaneOf(meta)!, sock = herdrSockOf(meta);
    const sid = typeof meta.session_id === "string" ? meta.session_id : undefined;
    const check = async (p: string, s: string | null) => {
      const bad = await checkHerdrPane(p, s, agent);
      if (bad || agent !== "agy") return bad;
      const mismatch = await checkAgy(p, s, sid);
      return mismatch ? new Response(mismatch.err, { status: 409 }) : null;
    };
    const bad = await check(pane, sock);
    // 元の pane が閉じた時などは、同じ会話の記録がある移動先も確かめる。
    const m = ((!bad && agent !== "agy") || bad?.status === 409) ? await movedPane(meta) : null;
    const gone = bad ?? (m?.left ? new Response(`herdr pane ${pane} では別の会話が開かれている`, { status: 409 }) : null);
    if (gone) {
      if (!m?.to || await check(herdrPaneOf(m.to)!, herdrSockOf(m.to))) return gone;
      meta = m.to; pane = herdrPaneOf(meta)!; sock = herdrSockOf(meta);
    }
    // orca の端末は焦点を戻す先 (herdr を載せている Orca タブ) としてだけ使う。Orca 無しの herdr だけの entry は handle なし (焦点は動かさない)
    return { meta, pane, sock, handle: meta.terminal || null, rex: null, agySession: agent === "agy" ? sid : undefined };
  },
  async approve(perm: Perm, key, agent) { // pane に直接 (送り方は send と同じ)
    const bad = await checkHerdrPane(perm.herdr_pane!, herdrSockOf(perm), agent);
    if (bad) return bad;
    const { out, err, code } = await herdrSend(perm.herdr_pane!, key, herdrSockOf(perm)).catch((e) => ({ out: "", err: String(e), code: -1 }));
    return code !== 0 ? new Response(`herdr exit ${code}: ${err.trim() || out.trim()}`, { status: 502 }) : new Response(out || "{}", { headers: JSON_HEAD });
  },
  async ask(a, input) {
    if (!input) { a.herdr.set("", await herdrAgents(null, LIVE_TTL, a.kinds)); return; }
    const socks = new Set(input.rows.map((r) => herdrSockOf(r.place.ref)).filter((x) => x !== null));
    for (const [sock, agents] of await Promise.all([...socks].map(async (sock) => [sock, await herdrAgents(sock, LIVE_TTL, a.kinds)] as const))) a.herdr.set(sock, agents);
    const old = new Map(input.rows.map(({ place: { ref } }) => [`${herdrSockOf(ref) ?? ""} ${herdrPaneOf(ref)}`, ref]));
    await Promise.all([...old.values()].map((ref) => { const pane = herdrPaneOf(ref); return pane === null ? null : lookGone(pane, herdrSockOf(ref)); }));
    a.shutPanes = herdrPanes;
    for (const sock of socks) if (herdrSessionName(sock) && !existsSync(sock)) a.gone.add(sock);
  },
  // herdr の list が取れない時 (agents null) は、Orca の端末がある行は Orca の答え (alive・題名) に任せ、無い行は生きている扱い。gone は pane の無い行にも付ける (socket だけで決まる)
  alive({ ref, handle, agent, sid }, a) {
    const pane = herdrPaneOf(ref), sock = herdrSockOf(ref);
    const v: { gone?: boolean; placed?: boolean; shut?: number } = sock !== null && a.gone.has(sock) ? { gone: true } : {}; // socket が無いだけでは閉じたと言わない (herdr の起こし直しでも一時無くなる)
    if (pane === null) return v;
    v.placed = true;
    const l = a.shutPanes?.get(sock ?? "");
    v.shut = l?.closed.has(pane) ? l.at : 0;
    const all = a.herdr.get(sock ?? "") ?? null, now = all?.get(pane)?.agent;
    // 記録の相手 (agent) と今その pane に居る agent の種類が違う (Claude の pane で agy を起こした・その逆) = 居ない扱い
    if (agent === "agy" && (!sid || all?.get(pane)?.agySession !== sid)) return { ...v, alive: false };
    const shown = paneView(pane, agent && now && now !== agent ? new Map() : all);
    if (shown.herdr) return { ...v, alive: shown.alive, title: shown.title, status: shown.status, lastOutputAt: shown.lastOutputAt, label: shown.label };
    return handle ? v : { ...v, alive: true };
  },
  group: (ref) => subType(ref),
  // 30 分を過ぎた許可待ちだけ聞く: herdr の agent_status が blocked か。Orca の作業役の端末 (pane も持つ時) は Orca の端末が答える (今の順: 作業役を herdr より先に見る)
  async held(p: PermRec, now, kinds) {
    const { ref } = p.place;
    if (herdrPaneOf(ref) === null || isWorkerHandle(ref.terminal)) return undefined;
    if (now - Date.parse(p.ts ?? "") < PERM_TTL) return null;
    return (await herdrAgents(herdrSockOf(ref), LIVE_TTL, kinds))?.get(ref.herdr_pane!)?.status === "blocked" || null;
  },
  start: newInHerdr,
};

// サイドチャット (元の会話を枝分けした会話) を herdr の裏の tab に起こす・止める。どこに何本あるか (state/side.json) は server.ts が持ち、ここは herdr を叩くだけ。
// 起こす: 親の pane の workspace に `tab create --no-focus` で tab を作り (今見ている画面は変えない。2026-11-29 隔離した herdr で focused が t1 のままを確かめた)、
// その root pane の shell に cmd を打つ。cwd は親の pane の shell の cwd (claude を起動した所 = --resume が親の会話を探す所)。失敗したら作った tab を閉じて理由を投げる
// tab を作ったらすぐ onTab に pane・tab・端末 (terminal_id) を渡す (記録はその場で書く。打つ途中で rmv が落ちても、起き直した後にその tab を閉じられる)
export async function sideStart(parentPane: string, sock: string | null, cmd: string, label: string, onTab: (t: { pane: string; tab: string; term: string }) => Promise<void>): Promise<void> {
  const st = await herdrRun(["status", "server", "--json"], sock);
  if (st.code !== 0 || JSON.parse(st.out || "{}")?.running !== true) throw new Error("herdr server が動いていない");
  const g = await herdrRun(["pane", "get", parentPane], sock);
  const pp = g.code === 0 ? JSON.parse(g.out)?.result?.pane : null;
  if (typeof pp?.workspace_id !== "string") throw new Error(`本筋の pane ${parentPane} が herdr に無い`);
  const t = await herdrRun(["tab", "create", "--workspace", pp.workspace_id, ...(typeof pp.cwd === "string" && pp.cwd ? ["--cwd", pp.cwd] : []), "--label", label, "--no-focus"], sock);
  const res = (() => { try { return t.code === 0 ? JSON.parse(t.out)?.result : null; } catch { return null; } })();
  const pane = res?.root_pane?.pane_id, tab = res?.tab?.tab_id, term = res?.root_pane?.terminal_id;
  if (typeof pane !== "string" || !HERDR_PANE.test(pane) || typeof tab !== "string") throw new Error(t.code === 0 ? "herdr の tab 作成の返事が読めない (tab が残っているかもしれない)" : `herdr の tab 作成に失敗: ${t.err?.trim() || t.code}`);
  // tab を作った後の失敗は、どれも tab を閉じてから理由を投げる。閉じられたか分からない時はそれも書く
  const close = async (why: string): Promise<never> => { const c = await herdrRun(["tab", "close", tab], sock).catch(() => null); throw new Error(c?.code === 0 ? why : `${why} (tab ${tab} を閉じられたか分からない)`); };
  if (typeof term !== "string" || !term) return close("herdr が tab の端末 (terminal_id) を返さない");
  try { await onTab({ pane, tab, term }); } catch (e) { return close(`記録を書けない: ${e instanceof Error ? e.message : e}`); }
  const r = await herdrRun(["pane", "run", pane, cmd], sock);
  if (r.code !== 0) return close(`枝の起動に失敗: ${r.err?.trim() || r.code}`);
}
// サイドチャットの pane の今: gone = pane が無い・別の tab や端末に替わった (理由付き)、claude = Claude が居る、shell = pane はあるが Claude が居ない、unknown = herdr に聞けない。
// idle = herdr の agent_status が idle か done (入力待ち。作業を終えた focus されていない pane = --no-focus で作るサイドチャットは done と返る見込み。ui/chat.js の codexPaneReady と同じ扱い)。起動を待って送る文 (server.ts の flushQueue) は、claude かつ idle の時だけ打つ (許可・信頼のダイアログに打たない)
// 端末 (terminal_id) も見る: herdr を起こし直すと pane・tab の番号は使い回され、user が新しく開いた会話が同じ番号になる (2026-11-29 本物の herdr 0.9.5 で確認。違うのは terminal_id だけ)
export async function sidePane(pane: string, tab: string, term: string | null, sock: string | null): Promise<{ s: "claude" | "shell" | "unknown"; idle?: boolean } | { s: "gone"; why: string }> {
  try {
    const r = await herdrRun(["pane", "get", pane], sock);
    if (r.code !== 0) return /pane_not_found/.test(r.out + r.err) ? { s: "gone", why: "pane が無い" } : { s: "unknown" };
    const p = JSON.parse(r.out)?.result?.pane;
    if (p?.tab_id !== tab) return { s: "gone", why: "pane が別の tab に替わった" };
    if (!term || p?.terminal_id !== term) return { s: "gone", why: "pane が別の端末に替わった" };
    return { s: p?.agent === "claude" ? "claude" : "shell", idle: p?.agent_status === "idle" || p?.agent_status === "done" };
  } catch { return { s: "unknown" }; }
}
// サイドチャットの pane の Claude の pid の記録 (dir = Claude Code の記録の置き場)。前面の process のうち記録のファイルを持つ物がちょうど 1 つの時だけ (並びの先頭とは限らない)。読めなければ null
export async function sideRecord(pane: string, sock: string | null, dir: string): Promise<{ pid: number; sessionId?: unknown; status?: unknown; statusUpdatedAt?: unknown } | null> {
  try {
    const r = await herdrRun(["pane", "process-info", "--pane", pane], sock);
    const fg = r.code === 0 ? JSON.parse(r.out)?.result?.process_info?.foreground_processes : null;
    if (!Array.isArray(fg)) return null;
    const pids = (await Promise.all(fg.map(async (p) => (Number.isInteger(p?.pid) && (await Bun.file(`${dir}/${p.pid}.json`).exists()) ? [p.pid as number] : [])))).flat();
    if (pids.length !== 1) return null;
    const rec = await Bun.file(`${dir}/${pids[0]}.json`).json();
    return rec && String(rec.pid ?? pids[0]) === String(pids[0]) ? { ...rec, pid: pids[0] } : null;
  } catch { return null; }
}
// その tab の pane が 1 つだけか (人が足した pane を tab ごと閉じない)。読めなければ false
export async function tabAlone(tab: string, sock: string | null): Promise<boolean> {
  try {
    const r = await herdrRun(["tab", "get", tab], sock);
    return r.code === 0 && JSON.parse(r.out)?.result?.tab?.pane_count === 1;
  } catch { return false; }
}
// サイドチャットを止める: Claude が入力待ちなら /exit を打ち、居なくなるのを 5 秒まで待ってから tab を閉じる。閉じられなければ理由を投げる (記録は stopping のまま残り、次に片付ける)
export async function sideStop(pane: string, tab: string, term: string | null, sock: string | null, exit: boolean): Promise<void> {
  // /exit を打つのは入力待ち (herdr の idle) の時だけ。許可待ち・質問のダイアログ (blocked) に Enter を送ると、選ばれている『はい』で許可してしまう。作業中・読めない時も打たずに tab を閉じる
  const g = exit ? await herdrRun(["pane", "get", pane], sock).catch(() => null) : null;
  const blocked = (() => { try { return JSON.parse(g?.out || "{}")?.result?.pane?.agent_status !== "idle"; } catch { return true; } })();
  if (exit && !blocked) {
    await herdrSend(pane, "/exit", sock);
    await herdrSend(pane, "\r", sock);
    for (const until = Date.now() + 5000; Date.now() < until; await Bun.sleep(200)) if ((await sidePane(pane, tab, term, sock)).s !== "claude") break;
  }
  const c = await herdrRun(["tab", "close", tab], sock);
  if (c.code !== 0 && !/not_found/.test(c.out + c.err)) throw new Error(`herdr の tab を閉じられない: ${c.err?.trim() || c.out.trim() || c.code}`);
}

// サイドの口 (parts.ts の SidePort)。herdr の裏の tab のサイドチャット。server.ts の照らし合わせ・送る・× ・自動で止める所はこれを通す
const paneNow = (b: SideBranch) => sidePane(b.pane, b.tab, b.term ?? null, b.socket);
const sameSock = (r: Record<string, unknown>, b: SideBranch) => (herdrSockOf(r) ?? null) === (b.socket ?? null);
herdr.side = {
  key: "herdr",
  label: "herdr",
  owns: (b) => !b.rex,
  home(meta) { const pane = herdrPaneOf(meta); return pane ? { pane, sock: herdrSockOf(meta) } : null; },
  seed: () => ({}),
  async down(h) {
    const st = await herdrRun(["status", "server", "--json"], h.sock).catch(() => null);
    return st?.code !== 0 || JSON.parse(st.out || "{}")?.running !== true ? "herdr server が動いていない" : null;
  },
  // herdr の tab 名はサイドチャットタブと別 (サイドチャットタブの文字は ui/redpen.js の SIDE_LABEL だけが持つ)
  start: (b, h, _pre, cmd, _all, c) => sideStart(h.pane, h.sock, cmd, `rmv-side-${b.n}`, async (t) => { Object.assign(b, t); await c.save(); }),
  from: (b, r, t) => herdrPaneOf(r) === b.pane && sameSock(r, b) && (t === undefined || t >= Date.parse(b.made) - 1000),
  async now(b, c) {
    if (!b.pane) return { gone: "tab を作る前に止まった", mine: false };
    const p = await paneNow(b);
    if (p.s === "gone") return { gone: p.why, mine: false };
    if (p.s === "unknown") return p.s;
    await c.learnSid();
    if (p.s === "claude" && c.booted()) await c.learnOwn((await sideRecord(b.pane, b.socket, ccSessionsDir("")))?.sessionId);
    if (p.s === "claude" && b.sid && (await c.others())) return { gone: "pane で別の会話が開かれた", mine: true };
    return p.s;
  },
  look: (b) => (b.pane ? paneNow(b) : Promise.resolve({ s: "shell" as const })), // pane の無いサイドチャット = tab を作る前 (照らし合わせが gone にするので、送る口のほかでは来ない)
  target: (b) => ({ pane: b.pane, sock: b.socket, handle: null, rex: null }),
  stop: (b, exit) => sideStop(b.pane, b.tab, b.term ?? null, b.socket, exit),
  async claude(b) {
    const p = await sideRecord(b.pane, b.socket, ccSessionsDir(""));
    return p && { pid: p.pid, sid: p.sessionId, idle: p.status === "idle", since: typeof p.statusUpdatedAt === "number" ? p.statusUpdatedAt : NaN };
  },
  async calm(b) { const p = await paneNow(b); return p.s === "claude" && !!p.idle && (await tabAlone(b.tab, b.socket)); },
  // 閉じるのは tab に pane が 1 つで前面が空の shell の時だけ (人が足した pane・動いているコマンドを閉じない)。pane が居ない (gone) なら閉じる物は無い
  async vacate(b, s) { return s === "shell" ? ((await tabAlone(b.tab, b.socket)) && (await paneIsIdleShell(b.pane, b.socket))) || null : false; },
  parentSeen: (sid, up) => parentSeen(ccSessionsDir(""), sid, up),
  elsewhere: () => claudeElsewhere(ccSessionsDir("")),
  pidAlive: (pid) => pidAlive(pid),
} satisfies SidePort;
