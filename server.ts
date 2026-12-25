// 実験 A: 固定シェル (index.html) + AI 断片 (state/latest.html, state/history/) を配る最小サーバ。Bun 専用、依存なし。
// ponytail: 127.0.0.1 固定・認証なし。上限 = 単一ユーザのローカル実験。他の端末からは tailscale serve 等の中継 + RMV_ORIGINS で開く (docs/config.md)。他人に見せる段階で認証を足す。
import { appendFile, lstat, mkdir, open as openFile, readdir, realpath, rename, stat, truncate, unlink } from "node:fs/promises";
import { constants, existsSync, realpathSync } from "node:fs";
import { extname, isAbsolute, normalize } from "node:path";
import { homedir } from "node:os";
import { CLIP_CLASS, typeInto, attachImages, submit, submitAgy, inputDraft, inputText, failure } from "./terminal.ts";
import { squash } from "./screen.ts";
import { CODEX_QUEUE_TIMEOUT, CONFIG, DIR, EXT_ORIGINS, EXT_SID, FRAGMENT, HIST, HOSTS, LIVE_TTL, MAC, NAME, ORIGINS, PERM_ORPHAN, PORT, PROMPT, type Perm, STATE, type SendTarget, TEXT, WSL, isLocalRequest, isWorkerHandle, loadPerm, metaOf, rexOf, sessionKey, splitTopic } from "./core.ts";
import { readState, recOfFile } from "./events.ts";
import { askPeers, heldOf } from "./here.ts";
import { herdrPos } from "./place-herdr.ts";
import { claudeSessionRecords, claudeSidNow } from "./peer-claude.ts";
import { rexNow, rexSession } from "./place-rex.ts";
import { buildTable, permOpen } from "./table.ts";
import { listSeen } from "./pane-read-log.ts";
import { type ListRow, type SendOpt, type SideCtx, type SideNow, PEER_PARTS, SIDE_PARTS, peerOfBy, peerOfName, peerOfRow, peerRoute, peerRows, peerWaiting, placeFocus, placeOf, placeRoute, placeStarter, senderOfName, sideHome, sideOf } from "./parts.ts";
import { folders, worktrees } from "./folders.ts";
const SIPS = process.env.RMV_THUMB_SIPS || "/usr/bin/sips"; // 貼った画像と画像ギャラリーの絵の縮小 (macOS 標準)。env はテストの差し替え口 (失敗・時間切れを起こす偽の sips)
const PROJECTS = process.env.RMV_PROJECTS_DIR || `${process.env.HOME}/.claude/projects`; // transcript の置き場 (同上)
const MONO_FONT = process.env.RMV_MONO_FONT || `${process.env.HOME}/Library/Fonts/HackGenConsole-Regular.ttf`; // スマホに配る等幅フォント (罫線図用)。テストの差し替え口
const CC_SETTINGS = process.env.RMV_CC_SETTINGS || `${process.env.HOME}/.claude/settings.json`; // 新しいセッションの既定 model ("model" キー)。テストの差し替え口
const orphanLogged = new Set<string>(); // 記録済みの perm id (/history は数秒ごとに呼ばれるので 1 件 1 回)
// Claude Code の許可ダイアログは 1 = Yes。Enter 無しの 1 打で通り、入力欄に 1 は残らない (2.1.285 の WebFetch ダイアログで実機確認、2026-09-30)
const APPROVE_KEY = "1";
// 許可待ちの記録を返す。無い・壊れている・待ちが終わっている (下) は null。
// 記録の時刻から PERM_TTL までは従来どおり有効。herdr 配下はそれを過ぎても、その pane の Claude が blocked の間は有効にする
// (harness-26f: foyer の長い依頼で 30 分を超えた許可待ちが rmv から消え、82 分放置された)。herdr の list が取れない時と Orca だけの端末は PERM_TTL で切る
async function readPerm(session: string): Promise<Perm | null> {
  return activeTerminalPerm(await loadPerm(session));
}
// 今も待っているかは、一覧 (buildTable) と同じ heldOf・permOpen で決める
async function activeTerminalPerm(p: Perm | null): Promise<Perm | null> {
  if (!p || p.orca_bot) return null;
  const rec = { ...recOfFile(p), id: p.id, tool: p.tool, detail: p.detail }, now = Date.now();
  return permOpen(rec, await heldOf(rec, now), now) ? p : null;
}

// 一覧は新しい順。hook が 200 件に切り詰めるので毎回全件読む。
// repo 指定時は cwd の basename 完全一致 (大文字小文字は無視) だけ返す。
// session = セッション切替の鍵。Orca 端末の handle を優先し、Orca 外なら session_id。
// agent = subagent の返事なら {type, id} (hook が SubagentStop で書く)、本体の返事は null。
// live = その entry の terminal handle が (a) 今走っている対話 Claude の端末 かつ (b) 今の orca の書ける端末 にある (terminal 無しは false)。
// (b) の list が取れない時 (Orca 停止中) は (a) だけで判定し、(a) の ps も失敗した時は全部 true (fail open)。(a) の ps が失敗した時は (b) だけで判定する (2026-10-13: Orca を閉じた後も Orca 端末の古い会話が稼働中のまま残った)
// here.ts の hereOf が行に足す、相手に固有の項目 (Here の extra。table.ts は中を見ない)
type PeerFields = { gen?: boolean; codex?: boolean; agy?: boolean; bot: string | null; botChat: string | null; botId?: string | null };
// 作り方: 記録を読む (events.ts) → 相手に聞く (here.ts) → 計算する (table.ts)
async function historyItems() {
  const { input, botPerms, live } = await askPeers(await readState(), sideMarks(), Date.now());
  const { orphans, ...table } = buildTable(input);
  // 有効な許可待ちがあるのに載せる稼働中の行が無い (= 画面に出ない) 時は、許可待ち 1 件につき 1 回だけ state/perm-orphan.jsonl に残す。
  // 次に出なかった時の原因を拾うため (harness-26f は原因の瞬間の記録が無く、合成の再現でしか確かめられなかった)
  for (const { session, perm: p, rows, liveRows } of orphans) {
    if (orphanLogged.has(p.id)) continue;
    orphanLogged.add(p.id);
    await appendFile(PERM_ORPHAN, JSON.stringify({ ts: new Date().toISOString(), session, perm_id: p.id, perm_ts: p.ts, tool: p.tool, herdr_pane: p.place.ref.herdr_pane ?? null, rows, live_rows: liveRows, prompt: existsSync(`${PROMPT}/${session}.json`) }) + "\n").catch(() => {});
  }
  return { ...table, items: table.items as (typeof table.items[number] & PeerFields)[], botPerms, live };
}
// 行の herdr の pane (既定 session だけ)。場所の鍵 `<handle>__<paneKey>` (名前付き session は 3 つ目の欄が付くので外す) と、Codex の pane・状態だけの行の名前から読む
const paneOfSession = (s: string): string | null => {
  const m = /^[^_]+(?:_[^_]+)*__(w[\da-z]+)-(p[\da-z]+)$/i.exec(s) ?? /^(?:codex|agent)-pane-(w[\da-z]+)-(p[\da-z]+)-term_[\da-z]+$/i.exec(s);
  return m ? `${m[1]}:${m[2]}` : null;
};
// ファイルの置き場は cwd の文字を潰しているので、先頭の記録から読む。
const START_CWD_HEAD = 128 * 1024;
const START_CWD_RETRY = 30_000;
const startCwds = new Map<string, { value: Promise<string | undefined>; retryAt: number }>();
async function readStartCwd(path: string): Promise<string | undefined> {
  const file = await openFile(path, constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW).catch(() => null);
  if (!file) return;
  try {
    const info = await file.stat();
    if (!info.isFile()) return;
    const buf = Buffer.alloc(Math.min(START_CWD_HEAD, info.size));
    const { bytesRead } = await file.read(buf);
    const lines = buf.toString("utf8", 0, bytesRead).split("\n");
    if (bytesRead < info.size) lines.pop(); // 頭だけ読んだ時、最後は途中で切れていることがある
    for (const line of lines) {
      let record;
      try { record = JSON.parse(line); } catch { continue; }
      if (typeof record?.cwd === "string" && isAbsolute(record.cwd)) return record.cwd;
    }
  } catch { /* 読めなければ既存の cwd と repo を使う。 */ }
  finally { await file.close().catch(() => {}); }
}
async function startTranscriptPaths(sids: ReadonlySet<string>) {
  const paths = new Map<string, string>();
  try {
    for await (const path of new Bun.Glob("*/*.jsonl").scan({ cwd: PROJECTS })) {
      const sid = path.slice(path.lastIndexOf("/") + 1, -6);
      if (sids.has(sid) && !paths.has(sid)) paths.set(sid, `${PROJECTS}/${path}`);
      if (paths.size === sids.size) break;
    }
  } catch { /* transcript の置き場が無ければ 0 件。 */ }
  return paths;
}
function rememberStartCwds(sids: (string | null | undefined)[]) {
  const now = Date.now();
  const needed = new Set(sids.filter((sid): sid is string => !!sid && /^[\w-]+$/.test(sid) && (startCwds.get(sid)?.retryAt ?? 0) <= now));
  if (!needed.size) return;
  // 一覧ごとに初めて見る会話をまとめて探し、次の取得では結果を使う。
  const paths = startTranscriptPaths(needed);
  for (const sid of needed) {
    const value = paths.then((found) => {
      const path = found.get(sid);
      return path ? readStartCwd(path) : undefined;
    });
    const entry = { value, retryAt: Infinity };
    startCwds.set(sid, entry);
    // 返事待ちの記録が先に出ることがあるので、読めなかった会話だけ後で確かめる。
    void value.then((cwd) => { if (!cwd) entry.retryAt = Date.now() + START_CWD_RETRY; });
  }
}
async function history(repo: string | null, withNotices: boolean, byPane = false, seen?: (out: ListRow[]) => void): Promise<Response> {
  // 並び順トグルを入れた端末の要求 (byPane) だけ herdr の位置を読み、live の行に pos を付ける。要求ごとの引数で持つ (共有の値に置くと、印の無い要求の行にも付く)
  const pos = byPane ? herdrPos() : null;
  // 記録の読み込みと、相手が記録の外から出す行 (Codex の pane 探しなど) を同時に始める。相手の rows は parts.ts の並びでつなぐ
  const h = historyItems();
  const [{ items, curSid, replySid, asking, askSid, botPerms, live }, more] = await peerRows(h, h.then(({ items, curSid, askSid, botPerms }) => {
    // 知らせの頼んだ会話 (session id) → それが今いる pane の鍵。今の会話 (curSid、返事前の会話は askSid) が同じで、その pane に live の行がある時だけ。
    // curSid は端末ごと閉じた pane にも残るので live を見る (見ないと閉じた会話の行が、もう開けない pane でしか出なくなる)
    const at = new Map<string, string>();
    for (const e of items) {
      const sid = e.live ? curSid.get(e.session) ?? askSid.get(e.session) : undefined;
      if (sid && !at.has(sid)) at.set(sid, e.session); // items は新しい順
    }
    return { items, at, botPerms };
  }), { notices: withNotices });
  // sub は出口でだけ agent にする (上の集計は sub を本体の返事として数える: 端末ごとの最新の返事・今のセッションの判定が pane ごとに要る)
  const state = new Map(PEER_PARTS.flatMap((p) => [...(p.state?.(items) ?? [])])); // 相手が返事の行に足す状態 (Bot の電球アイコンの owed)
  const replies = items.map(({ root, sub, botChat, botId, ...e }) => {
    const pending = e.name.startsWith("asking-");
    return {
      ...e, ...state.get(e.name), agent: sub ? { type: sub, id: e.session } : e.agent,
      ...(pending ? { askSid: askSid.get(e.session) ?? null } : {}),
      asking: (pending || curSid.get(e.session) === replySid.get(e.session) ? asking.get(e.session) : null) ?? null, // 次のセッションの依頼は前のセッションの返事に付けない
    };
  });
  // can・peer・delivery は全部の行にここで付ける (作る所を足しても漏れない)。値は行の印で選んだ相手の部品 (parts.ts) が決める。印 (gen) は落とす
  const withPeer = (row: ListRow) => { const { gen, ...e } = row; return { ...e, ...peerOfRow(row).can(e) }; };
  const startSids = replies.map((e) => e.codex || e.agy || e.gen ? null : e.sid ?? (e.name.startsWith("asking-") ? askSid.get(e.session) : null));
  rememberStartCwds(startSids);
  const withStart = await Promise.all(replies.map(async (e, i) => {
    const sid = startSids[i];
    const startCwd = sid ? await startCwds.get(sid)?.value : undefined;
    return startCwd ? { ...e, startCwd } : e;
  }));
  const out = [...withStart, ...more].map(withPeer);
  if (pos) { const at = await pos; for (const e of out as (typeof out[number] & { pos?: number })[]) { const p = e.live ? paneOfSession(e.session ?? "") : null; if (p && at.has(p)) e.pos = at.get(p); } }
  const want = repo?.toLowerCase();
  seen?.(more); // 状態だけの行は記録の外から来る
  return Response.json(want ? out.filter((e) => e.repo.toLowerCase() === want) : out, { headers: { "cache-control": "no-store", "x-rmv-live": live } });
}

// GET /sessions: 外部ツール (別アプリから送り先の Claude を選ぶ等) 向けの、今動いているセッションの一覧。読み取り専用。
// /history と同じ items から、稼働中 (live) の本体の返事を session ごとに最新 1 件だけ返す。本体 = /history の出口で agent が null のもの:
// subagent の返事 (agent) も、Agent の pane (sub: 設定 workerLabels の pane 名。herdr の tab の位置では外さない) も出さない。/history で「Agent」側に出る pane を外部ツールの送り先に見せない
// 出さない: prompt (依頼文の全文) と root / sub。CORS (ACAO) は付けない。Host の照合は fetch の入口でそのまま効く。
// sid = その返事の session_id。仮 entry (asking-…) は依頼時に hook が記録した session_id、無ければ null。
// deliverable = 端末があって稼働中、かつ許可・質問の答え待ちでない (state/perm も herdr の "blocked" も、pid ごとの記録の status "waiting" も無い)。
// 待っている間に合図を打つと数字がダイアログの選択肢になるので、外部ツールに「今は送れない」と見せる。最後の判定は /ext/deliver が打つ直前にもう一度する (extCheck)
// x-rmv-live は /history と同じ: unknown の時は live (fail open) を信じない
async function sessions(): Promise<Response> {
  const { items, askSid, live } = await historyItems();
  const waiting = await peerWaiting(LIVE_TTL); // historyItems の後: ps のキャッシュが温まってから読む (並べるとキャッシュが冷えている時に ps を 2 回走らせる)
  const seen = new Set<string>();
  const out = [];
  // Rex の行: 場所の部品が送れると答えた時だけ (place-rex.ts の ready)。記録が無い・ほかの場所の記録なら false
  const rexReady = async (e: { name: string; session: string }, sid: string | null) => {
    const meta = await metaOf(e.name);
    return (meta && (await placeOf(meta).ready?.(meta, e.session, sid))) ?? false;
  };
  for (const e of items) { // items は新しい順
    if (!e.live || e.agent !== null || e.side || e.agy || seen.has(e.session)) continue; // サイドチャットと agy の会話 (合図・モデル切り替えを打てない) は外部ツールの送り先に見せない
    seen.add(e.session);
    if (e.sub !== null) continue; // ワーカーかどうかは pane の今の最新の返事で決める (古い返事が pane 名の付く前の記録でも本体に戻さない)
    const sid = e.sid ?? askSid.get(e.session) ?? null;
    out.push({ sid, session: e.session, name: e.name, cwd: e.cwd, label: e.label, head: e.head, title: e.title, status: e.status, ts: e.ts, live: e.live, deliverable: e.terminal && e.live && !e.perm && e.status !== "blocked" && !(sid && waiting.has(sid)) && (!e.session.startsWith("rex_") || await rexReady(e, sid)) });
  }
  return Response.json(out, { headers: { "cache-control": "no-store", "x-rmv-live": live } });
}

// GET /file?p=<絶対パス>: 返事に出た絶対パス (スクショ・動画・生成 html 等) を viewer にそのまま出す口。
// 返すのは、画面に出した文 (返事の本文・返事待ちの依頼・知らせ・Codex の返事・画像ギャラリー) に p がそのまま出ている時だけ。出ていなければ在っても無くても 404。
// symlink は先を辿った本当のパスで root を確かめ直す。
const FILE_ROOTS = [`${process.env.HOME}/`, "/private/tmp/", "/tmp/", "/private/var/folders/", "/var/folders/", ...(WSL ? ["/mnt/c/Users/"] : [])]; // /mnt/c/Users = Windows 側のホーム (そこで作業する人の絵)
const REAL_ROOTS = FILE_ROOTS.map((r) => { try { return realpathSync(r).replace(/\/?$/, "/"); } catch { return r; } });
// state に残らない文 (Codex の pane の返事・知らせ・画像ギャラリー) の控え。起動し直した後も、開いたままの画面の絵・動画・後で押すリンクを出せるように
// ponytail: 控えは足すだけ。起動時に 4MB を超えていたら空にする (上限 = その時に開いていた画面の、state に無い文の絵が 1 度出なくなる)
const SEEN = `${STATE}/file-seen.txt`;
if (((await stat(SEEN).catch(() => null))?.size ?? 0) > 4 * 1024 * 1024) await truncate(SEEN).catch(() => {});
const seenHash = new Set<number | bigint>();
const keepShown = async (text: string) => { const h = Bun.hash(text); if (seenHash.has(h)) return; seenHash.add(h); await appendFile(SEEN, text + "\n").catch(() => seenHash.delete(h)); }; // 書き終えてから応答する (直後の /file が控えを読む)
// 本文に p がそのまま出ているか。前後がパスの続き (語・/・-・拡張子の続き) なら別のパス。markdown の \_ と &amp; は戻してから見る
const unesc = (t: string) => t.replace(/\\(?=[!-/:-@[-`{-~])/g, "").replaceAll("&amp;", "&");
const mentions = (t: string, p: string) => {
  for (let i = t.indexOf(p); i >= 0; i = t.indexOf(p, i + 1)) if (!/[\w/]/.test(t[i - 1] ?? "") && !/^(?:[\w/-]|\.\w)/.test(t.slice(i + p.length, i + p.length + 2))) return true;
  return false;
};
const textCache = new Map<string, { m: number; t: string }>();
const okPaths = new Set<string>(); // ponytail: 一度出た p は覚えたまま (上限 = 返事に出たパスの数)
async function inReplies(p: string): Promise<boolean> {
  if (okPaths.has(p)) return true;
  const files = [FRAGMENT, SEEN];
  for (const [dir, ext] of [[HIST, ".md"], [PROMPT, ".json"]]) for (const e of await readdir(dir, { withFileTypes: true }).catch(() => [])) if (e.isFile() && e.name.endsWith(ext)) files.push(`${dir}/${e.name}`);
  for (const f of files) {
    const m = (await stat(f).catch(() => null))?.mtimeMs;
    if (m === undefined) continue;
    let c = textCache.get(f);
    if (c?.m !== m) {
      const raw = await Bun.file(f).text().catch(() => "");
      // 依頼の記録は JSON (hook の python が日本語を \uXXXX にする)。画面に出るのは prompt の欄だけ
      const t = f.endsWith(".json") ? (() => { try { const v = JSON.parse(raw)?.prompt; return typeof v === "string" ? v : ""; } catch { return ""; } })() : raw;
      textCache.set(f, c = { m, t: unesc(t) });
    }
    if (mentions(c.t, p)) { okPaths.add(p); return true; }
  }
  return false;
}
const FILE_EXT = new Set("png jpg jpeg gif webp svg mp4 mov webm m4a mp3 wav html htm pdf txt json".split(" "));
const FILE_TYPE: Record<string, string> = { svg: "image/svg+xml", txt: TEXT["content-type"], mov: "video/quicktime" };
// thumb=1: 画像ギャラリー用の縮小版 (短い辺 400px の png。スマホの 2 列の枠 約 386 画素でも引き伸ばさない)。原寸を小さい枠に出すと、↑↓ で画像ギャラリーを作り直すたびに WKWebView が画像を展開し直して止まる (item 299)。
// 守りは原寸と同じ (下の file() で全部通った後にだけ作る・返す)。縮小版がまだ無い・縮めない (400px 以下・1 億画素超)・作れなかった物は原寸を返す。
// Linux は sips が無いので、いつも原寸 (spawn の失敗は thumbLine の catch が受ける)。
// 縮小版は作り終えるのを待たずに裏で作る (1 度に 1 つ)。待つと縮小版を待つ画像の取得がブラウザの同じ相手への接続を埋め、返事の本文の取得が最大 3 秒待たされた
// ponytail: 置き場は足すだけで消さない (上限 = 画像ギャラリーに出た画像の数。手元のデータで 102 枚・7.8MB)。溜まったら mtime の古い物から消す口を足す
const THUMB = `${STATE}/thumb`, THUMB_EDGE = 400, THUMB_MAX_PX = 1e8, THUMB_EXT = new Set(["png", "jpg", "jpeg", "webp"]);
const noThumb = new Set<string>(), thumbMaking = new Set<string>();
let thumbLine: Promise<unknown> = Promise.resolve();
async function sipsOut(args: string[], what: string, real: string): Promise<string | null> {
  const p = Bun.spawn([SIPS, ...args], { stdout: "pipe", stderr: "ignore", timeout: 10_000 });
  const code = await p.exited; // 時間切れは Bun が止める (exitCode は null か非 0)
  if (code === 0) return await new Response(p.stdout).text();
  console.error(`thumb: ${what}に失敗 (${p.signalCode ?? `exit ${code}`}) ${real}`);
  return null;
}
async function makeThumb(real: string, key: string, out: string): Promise<string | null> {
  const tmp = `${out}.${process.pid}.tmp`;
  try {
    const g = await sipsOut(["-g", "pixelWidth", "-g", "pixelHeight", real], "縦横を測るの", real);
    const w = Number(g?.match(/pixelWidth: (\d+)/)?.[1]), h = Number(g?.match(/pixelHeight: (\d+)/)?.[1]);
    if (!w || !h) { if (g !== null) console.error(`thumb: 縦横が読めない ${real}`); return null; }
    if (Math.min(w, h) <= THUMB_EDGE || w * h > THUMB_MAX_PX) { noThumb.add(key); return null; }
    await mkdir(THUMB, { recursive: true });
    if ((await sipsOut(["-s", "format", "png", w < h ? "--resampleWidth" : "--resampleHeight", String(THUMB_EDGE), real, "--out", tmp], "縮めるの", real)) === null) return null;
    if (!((await stat(tmp).catch(() => null))?.size)) { console.error(`thumb: 縮小版が空 ${real}`); return null; }
    await rename(tmp, out);
    return out;
  } finally { await unlink(tmp).catch(() => {}); }
}
// 作り済みならそのパス。無ければ裏で作り始めて (作っている途中なら何もせず) null を返す
async function thumbOf(real: string): Promise<string | null> {
  const st = await stat(real).catch(() => null);
  if (!st) return null;
  const key = `${new Bun.CryptoHasher("sha1").update(real).digest("hex")}-${st.mtimeMs}-${st.size}`, out = `${THUMB}/${key}.png`;
  if (await Bun.file(out).exists()) return out;
  if (noThumb.has(key) || thumbMaking.has(key)) return null;
  thumbMaking.add(key);
  thumbLine = thumbLine.then(() => makeThumb(real, key, out)).catch(() => null).finally(() => thumbMaking.delete(key));
  return null;
}
async function file(p: string | null, thumb = false, player = false): Promise<Response> {
  if (!p) return new Response("missing p", { status: 400 });
  const path = normalize(p);
  if (p.split("/").includes("..") || !FILE_ROOTS.some((r) => path.startsWith(r))) return new Response("forbidden path", { status: 403 });
  const ext = extname(path).slice(1).toLowerCase();
  if (!FILE_EXT.has(ext)) return new Response("forbidden type", { status: 403 });
  if (!(await inReplies(p))) return new Response("not found", { status: 404 });
  const real = await realpath(path).catch(() => null);
  if (!real || !REAL_ROOTS.some((r) => real.startsWith(r))) return new Response("not found", { status: 404 });
  const f = Bun.file(real); // 確かめた本当のパスを開く。型と CSP は今までどおり頼まれたパスの名前で決める
  if (!(await f.exists())) return new Response("not found", { status: 404 });
  if (player && /^(mp4|mov|webm)$/.test(ext)) {
    const src = "/file?p=" + encodeURIComponent(p);
    return new Response(`<!doctype html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>動画</title><style>body{margin:0;min-height:100dvh;display:grid;place-items:center;background:#111}video{max-width:100%;max-height:100dvh}</style>
<video controls autoplay playsinline src="${src}"></video></html>`, { headers: {
      "content-type": "text/html; charset=utf-8", "cache-control": "no-store",
      "content-security-policy": "default-src 'none'; media-src 'self'; style-src 'unsafe-inline'",
    } });
  }
  const t = thumb && THUMB_EXT.has(ext) ? await thumbOf(real) : null;
  if (t) return new Response(Bun.file(t), { headers: { "content-type": "image/png", "cache-control": "no-store" } });
  const headers: Record<string, string> = { "content-type": FILE_TYPE[ext] ?? Bun.file(path).type, "cache-control": "no-store" };
  // 生成 html は別 origin 扱いの sandbox で開く: 同一 origin だとそのページの script から POST /send (端末へのキー入力) を叩ける
  if (ext === "html" || ext === "htm" || ext === "svg") headers["content-security-policy"] = "sandbox allow-scripts";
  return new Response(f, { headers });
}

// POST /open {p, reveal?}: 返事中のパスを Mac (WSL なら Windows) で開く (reveal なら Finder に表示)。GET にしない: 任意の web ページから踏めてしまう
// 不変条件: -R 無しの open は、(1) 実行されうるファイル (EXEC_EXT / 実行ビット / "#!" 始まり) のテキストだけ `open -a <エディタ>` (開くだけで実行させない)、
//   (2) それ以外の DEFAULT_APP_EXT の書類か、先頭 8KB に NUL が無いテキストは素の `open` (Mac の既定アプリ)。
//   実行されうるバイナリ・一覧外のバイナリ・ディレクトリは 403: 素の `open` に任せると .app や実行ファイル (.command 等) を起動してしまうための守り。
//   WSL は explorer.exe が素の open、EDITOR_APP (既定はメモ帳) が open -a に当たる。Windows は型だけで実行するかを決めるので、explorer.exe に渡すのは WIN_APP_EXT だけで、ほかのテキストは全部 EDITOR_APP。
//     実行される型を並べて除く形にしない: 入れたソフトの分だけ増え (.py .ahk 等)、`x.bat.` のように末尾の . を Windows が落とす名前もあって、並べ切れない
//   開けるかの判定は server だけが持つ (index.html に拡張子一覧は置かない)。GET /file の FILE_EXT とは別物 (そちらは中身を配信する)
const OPEN = process.env.RMV_OPEN_BIN || (WSL ? "/mnt/c/Windows/explorer.exe" : "open"); // env はテストの stub 差し替え用
const EDITOR_APP = process.env.RMV_EDITOR_APP || (CONFIG.editorApp ?? (WSL ? "/mnt/c/Windows/System32/notepad.exe" : "Visual Studio Code")); // WSL では exe のパス
const DEFAULT_APP_EXT = new Set("code-workspace xmind xlsx docx pptx".split(" "));
const WIN_APP_EXT = new Set([...DEFAULT_APP_EXT, "md", "txt", "csv", "json"]);
const EXEC_EXT = new Set("sh bash zsh fish ksh csh command tool terminal py pyw rb pl applescript scpt workflow".split(" ")); // Mac の既定アプリが実行してしまう型
async function head8k(path: string): Promise<Uint8Array | null> {
  try { return new Uint8Array(await Bun.file(path).slice(0, 8192).arrayBuffer()); } catch { return null; } // 読めないファイルは null
}
// Windows のアプリの終わりは待たない (エディタは窓を閉じるまで終わらないことがある)。explorer.exe は開けても 0 以外で終わるので、すぐに理由を書いて落ちた時だけ失敗にする
async function openWin(path: string, how: "reveal" | "editor" | "app"): Promise<Response> {
  try {
    const w = Bun.spawn(["wslpath", "-w", path], { stdout: "pipe", stderr: "pipe" });
    const [out, werr, wcode] = await Promise.all([new Response(w.stdout).text(), new Response(w.stderr).text(), w.exited]);
    if (wcode !== 0) return new Response(`wslpath exit ${wcode}: ${werr.trim()}`, { status: 500 });
    const win = out.replace(/\r?\n$/, "");
    // explorer.exe は , と " を引数の区切りに読む。名前の続きを別のファイルとして開かせない
    if (how !== "editor" && /[,"]/.test(win)) return new Response('名前に , か " が入ったファイルは Windows のエクスプローラーに渡せない', { status: 403 });
    const p = Bun.spawn(how === "editor" ? [EDITOR_APP, win] : [OPEN, ...(how === "reveal" ? ["/select,"] : []), win], { stdout: "ignore", stderr: "pipe" });
    const done = await Promise.race([Promise.all([new Response(p.stderr).text(), p.exited]), Bun.sleep(1500)]);
    return done && done[1] !== 0 && done[0].trim() ? new Response(done[0].trim(), { status: 500 }) : new Response("ok");
  } catch (e) {
    return new Response(`Windows のアプリを呼べない: ${e}`, { status: 500 });
  }
}
async function open(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  if (!MAC && !WSL) return new Response("この Linux ではファイルを開けない (開けるのは Mac と WSL だけ)", { status: 501 });
  const { p, reveal } = await req.json().catch(() => ({}));
  if (typeof p !== "string" || !p) return new Response("missing p", { status: 400 });
  const path = normalize(p);
  if (p.split("/").includes("..") || !FILE_ROOTS.some((r) => path.startsWith(r))) return new Response("forbidden path", { status: 403 });
  const st = await stat(path).catch(() => null);
  if (!st) return new Response("not found", { status: 404 });
  let how: "reveal" | "editor" | "app";
  if (reveal) how = "reveal";
  else if (!st.isFile()) return new Response("forbidden type", { status: 403 });
  else {
    const head = await head8k(path);
    const text = !!head && !head.includes(0);
    const ext = extname(path).slice(1).toLowerCase();
    // WSL で実行ビットを見ない: /mnt/c のファイルは全部に付いて見え、docx も開けなくなる
    const runnable = (WSL ? !WIN_APP_EXT.has(ext) : EXEC_EXT.has(ext) || (st.mode & 0o111) !== 0) || (head?.[0] === 0x23 && head?.[1] === 0x21);
    if (runnable) { if (!text) return new Response("forbidden type", { status: 403 }); how = "editor"; }
    else if (DEFAULT_APP_EXT.has(ext) || text) how = "app";
    else return new Response("forbidden type", { status: 403 });
  }
  if (WSL) return openWin(path, how);
  const args = { reveal: ["-R", path], editor: ["-a", EDITOR_APP, path], app: [path] }[how];
  const proc = Bun.spawn([OPEN, ...args], { stdout: "ignore", stderr: "pipe" });
  const [err, code] = await Promise.all([new Response(proc.stderr).text(), proc.exited]);
  return code === 0 ? new Response("ok") : new Response(err || `open exited ${code}`, { status: 500 });
}
async function newSession(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const { cwd, near } = await req.json().catch(() => ({}));
  if (typeof cwd !== "string" || !cwd) return new Response("missing cwd", { status: 400 });
  const { paths, by } = await folders();
  if (!paths?.includes(cwd)) return new Response("forbidden cwd", { status: 403 });
  try {
    const at = placeStarter(near, by); // 起こす場所: 送り先が Rex の会話か、一覧を Rex から作った時は Rex (place-rex.ts の start)、ほかは herdr (place-herdr.ts の start)
    return Response.json({ handle: await at.start!(cwd, near), mode: at.via }); // 画面は応答の handle を使わない (ok かどうかだけ見る)
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    console.error(`new session failed: ${msg}`);
    return new Response(msg, { status: 500 });
  }
}

// 赤ペン: 返事を出した Orca 端末へ text を打ち込む。
// GET /media?name=<history の .md>: その返事のセッションで使った画像・動画・PDF を [{p, t}] で (新しく出た順、実在するものだけ最大 60 件)。
// t = そのパスが最後に出た時刻 (epoch ms)。transcript は該当行の "timestamp"、貼った画像は basename の Date.now() 接頭辞。取れなければ 0。
// 画面側が t で mermaid 図と混ぜて並べる
// 出所 = transcript に出てくる絶対パス (端末に貼った画像の source・Read したファイル・返事で示したパス)
//   + パネル入力欄から貼った画像 (クリップボード経由なので transcript にパスが残らない。send が state/paste/<session_id>.txt に書く)
// ponytail: 毎回 transcript を全文なめる。上限 = 数 MB の transcript で数十 ms。重くなったら mtime で memo する。空白を含むパスは途中で切れて拾えない
const MEDIA = /\/(?:Users|private|tmp|var|home|mnt)\/[^\s"'`<>()[\]\\]+?\.(?:png|jpe?g|gif|webp|mp4|mov|webm|pdf)\b/gi;
async function media(name: string | null): Promise<Response> {
  if (!name || !NAME.test(name)) return new Response("bad name", { status: 400 });
  const meta = await metaOf(name); // 仮 entry (asking-…) は state/prompt の記録 (cwd 付き)。起動直後の表示に cwd 側の settings を使う
  const sid = String(meta?.session_id ?? "");
  if (!/^[\w-]+$/.test(sid)) return Response.json([]);
  const texts: string[] = [];
  try {
    for await (const rel of new Bun.Glob(`*/${sid}.jsonl`).scan({ cwd: PROJECTS })) texts.push(await Bun.file(`${PROJECTS}/${rel}`).text());
  } catch {} // projects 置き場が無い = transcript なし
  const found: { p: string; t: number }[] = [];
  for (const text of texts) {
    for (const line of text.split("\n")) {
      const ms = [...line.matchAll(MEDIA)];
      if (!ms.length) continue;
      const t = Date.parse(line.match(/"timestamp":"([^"]+)"/)?.[1] ?? "") || 0;
      for (const m of ms) found.push({ p: m[0], t });
    }
  }
  for (const m of (await Bun.file(`${STATE}/paste/${sid}.txt`).text().catch(() => "")).matchAll(MEDIA)) {
    found.push({ p: m[0], t: Number(m[0].match(/(\d{13})-[0-9a-f]{8}\.\w+$/)?.[1] ?? 0) });
  }
  found.reverse();
  const seen = new Set<string>(), out: { p: string; t: number }[] = [];
  for (const { p, t } of found) {
    if (out.length >= 60) break;
    if (seen.has(p)) continue;
    seen.add(p);
    if (!p.split("/").includes("..") && FILE_ROOTS.some((r) => p.startsWith(r)) && (await Bun.file(p).exists())) out.push({ p, t });
  }
  for (const x of out) okPaths.add(x.p); // 画像ギャラリーの絵を /file で出せるように
  if (out.length) await keepShown(out.map((x) => x.p).join("\n"));
  return Response.json(out, { headers: { "cache-control": "no-store" } });
}

// GET /now?name=<history の .md>: その返事のセッションの今の {model, effort} (取れなければ null)。プルダウンの初期表示用
// model = transcript で後ろにある方: /model の引数 か 本体 assistant の message.model を別名に寄せたもの (別名が同じなら /model の引数を残す)。
// settings の "model" (project → global の順、下の for) は transcript に何も無い時と、同じ別名で [1m] 等の付いた形を補う時だけ (settings は新しいセッションの既定でしかなく、起動時の --model や Orca の選択を反映しない)
// effort = 最後の assistant 行の "effort" と最後の /effort の引数のうち、行が後ろの方
// /model・/effort は type:"user" で message.content が文字列の `<command-name>/model</command-name> … <command-args>X</command-args>` (CC 2.1.288 実機)
// ponytail: transcript は末尾 512KB だけ読む。上限 = その範囲に /model・assistant 行がある間 (無ければ settings か null に落ちる)。/effort の行形は /model と同じと仮定 (実機未確認)
// ctx = {used, limit, pct}: used = 最後の本体 assistant 行 (isSidechain 除く) の usage の input + cache_creation + cache_read (Claude Code の used_percentage と同じく output は入れない。返事 1 つごとの値で、長い turn の間は止まる)。
// usage.iterations がある行 (advisor を呼んだ手) は top-level が 2 回分の合計になるので、type "message" の最後の 1 つを使う (2026-12-08 実物: 合計 560,874 / 最後の message 281,254)
// 圧縮 (type "system"・subtype "compact_boundary") の行に compactMetadata.postTokens があれば、used をその値にする。その行の後ろに写される圧縮前の assistant 行 (top-level の usage は 0、iterations に圧縮前の量) は timestamp が境界より古いので使わない。境界より新しい返事が来たらその usage に戻る (2026-12-08 実物: /compact の後も 189k・47% のまま、実際は約 3.1 万)
// limit = auto-compact の窓 (settings の modelSettings.<model>.autoCompactWindow か autoCompactWindow、無ければ CTX_CEIL) と記録の窓の大きさ (下) の小さい方。pct = state/ctx の used_percentage (Claude Code の下の行の『ctx N%』と同じ値) があればそれ、無ければ used / limit (used が圧縮の値の時は、記録の % が圧縮前のまま残るので used / limit)
// Claude Code の used_percentage は v2.1.336 から『入力 ÷ auto-compact の窓』(それより前は窓全体)。1M の model の既定の窓は 400K (公式 docs の model-config と statusline)
// 窓は settings を model と同じ順で読み、最初に値のあるファイルの modelSettings.<会話の model>.autoCompactWindow (/autocompact が保存する所)、無ければそのファイルの top-level の autoCompactWindow。同じファイルでは model ごとの値が先 (公式 docs の model-config)
// 鍵は版つきの ID (claude-opus-5-5)。本体 2.1.339 の設定の説明『The canonical model name as key also matches its dated, [1m], Bedrock and Vertex spellings』と、user の settings の modelSettings の鍵の形で確かめた (書き込む処理そのものは未読)
// 会話の model は最後の本体 assistant 行の message.model (別名に寄せる前の ID)。末尾の [1m] と日付を落として完全一致で引く (claude-opus-5 と claude-opus-5-5 が並ぶので前方一致にしない)
// 環境変数 CLAUDE_CODE_AUTO_COMPACT_WINDOW と起動時の --autocompact は別のプロセスの値で rmv から見えないので読まない
// ponytail: Bedrock / Vertex の綴りは引かない。値が "auto" (model に合わせた窓) は CTX_CEIL で割る (auto の実の大きさは本体の中で、rmv から見えない)
const CTX_CEIL = 400_000;
const GHOSTEX_STATUS = process.env.RMV_GHOSTEX_STATUS_DIR || `${process.env.HOME}/.local/state/ghostex/agent-hooks/claude-statusline`; // テストの差し替え口
const NOW_TAIL = 512 * 1024;
const MODEL_ALIAS = ["opus", "sonnet", "haiku", "fable"];
async function now(name: string | null): Promise<Response> {
  if (!name || !NAME.test(name)) return new Response("bad name", { status: 400 });
  const peerNow = peerOfName(name)?.now; // 記録の無い行の相手 (Codex の pane の行は画面の下の行から読む)
  if (peerNow) return peerNow(name);
  const meta = await metaOf(name); // 仮 entry (asking-…) は state/prompt の記録 (cwd 付き)。起動直後の表示に cwd 側の settings を使う
  const sid = String(meta?.session_id ?? "");
  let model: string | null = null, effort: string | null = null, used: number | null = null, id: string | null = null;
  let compactAt = "", compacted = false; // 一番後ろの圧縮の時刻・used が圧縮の値か
  if (/^[\w-]+$/.test(sid)) {
    try {
      for await (const rel of new Bun.Glob(`*/${sid}.jsonl`).scan({ cwd: PROJECTS })) {
        const f = Bun.file(`${PROJECTS}/${rel}`);
        const cut = Math.max(0, f.size - NOW_TAIL);
        const lines = (await f.slice(cut).text()).split("\n");
        if (cut > 0) lines.shift(); // 先頭は途中で切れた行
        for (const line of lines) {
          const o = (() => { try { return JSON.parse(line); } catch { return null; } })();
          if (o?.type === "assistant") {
            if (typeof o.message?.model === "string" && o.message.model !== "<synthetic>" && o.isSidechain !== true) {
              id = o.message.model;
              const a = MODEL_ALIAS.find((x) => o.message.model.includes(x)) ?? o.message.model;
              if (!model?.startsWith(a)) model = a;
            }
            if (typeof o.effort === "string") effort = o.effort;
            const u = o.message?.usage;
            if (u && o.isSidechain !== true && !(compactAt && typeof o.timestamp === "string" && o.timestamp < compactAt)) {
              const v = (Array.isArray(u.iterations) ? u.iterations.filter((x: any) => x?.type === "message").at(-1) : null) ?? u;
              const n = (v.input_tokens ?? 0) + (v.cache_creation_input_tokens ?? 0) + (v.cache_read_input_tokens ?? 0);
              if (Number.isFinite(n) && n > 0) { used = n; compacted = false; }
            }
          } else if (o?.type === "system" && o.subtype === "compact_boundary" && Number(o.compactMetadata?.postTokens) > 0) {
            used = Number(o.compactMetadata.postTokens); compacted = true;
            if (typeof o.timestamp === "string") compactAt = o.timestamp;
          } else if (o?.type === "user" && typeof o.message?.content === "string") {
            const m = o.message.content.match(/<command-name>\/(model|effort)<\/command-name>[\s\S]*?<command-args>([^<]*)<\/command-args>/);
            const arg = m?.[2].trim();
            if (m && arg) { if (m[1] === "model") model = arg; else effort = arg; }
          }
        }
      }
    } catch {} // projects 置き場が無い = transcript なし
  }
  // settings は Claude Code と同じ順で最初に "model" のある 1 つ: <cwd>/.claude/settings.local.json → <cwd>/.claude/settings.json → ~/.claude/settings.json
  // (2026-10-28 Usher の project settings が fable、global が opus で、起動直後の返事無しの表示が opus になった)
  const cwd = typeof meta?.cwd === "string" && meta.cwd ? meta.cwd : null;
  // autoCompactWindow も同じ順で最初の 1 つ (Orca の Bot は top-level に 300000 を置いている。2026-12-08)。model ごとの値は上の CTX_CEIL の注釈
  let s: string | null = null, acw = 0;
  const canon = (m: string) => m.replace(/\[1m\]$/i, "").replace(/-\d{8}$/, "");
  const key = canon(id ?? "");
  for (const f of [...(cwd ? [`${cwd}/.claude/settings.local.json`, `${cwd}/.claude/settings.json`] : []), CC_SETTINGS]) {
    const cfg = await Bun.file(f).json().catch(() => null);
    if (!s && typeof cfg?.model === "string" && cfg.model) s = cfg.model;
    if (acw) continue;
    const per = key ? (Object.entries(cfg?.modelSettings ?? {}).find(([k]) => canon(k) === key)?.[1] as any)?.autoCompactWindow : undefined;
    if (per === "auto") { acw = CTX_CEIL; continue; }
    acw = Number(per) > 0 ? Number(per) : Number(cfg?.autoCompactWindow) > 0 ? Number(cfg.autoCompactWindow) : 0;
  }
  if (s && (!model || (MODEL_ALIAS.includes(model) && s.startsWith(model)))) model = s;
  // 窓の大きさは state/ctx/<session_id>.json の {size} (statusline が Claude Code の context_window_size を置く) を優先し、次に Ghostex が statusline の入力を丸ごと置く <sid>.json。
  // 記録が無い会話 (Orca の Bot は statusline を通らない) は auto-compact の窓で割る。Ghostex の used_percentage は 2026-10 の CC の 1M 基準なので使わない
  const rec = await Bun.file(`${STATE}/ctx/${sid}.json`).json().catch(() => null);
  const size = Number(rec?.size) || Number((await Bun.file(`${GHOSTEX_STATUS}/${sid}.json`).json().catch(() => null))?.payload?.context_window?.context_window_size);
  const ceil = acw || CTX_CEIL, limit = size > 0 ? Math.min(size, ceil) : ceil;
  const ctx = used === null ? null : { used, limit, pct: !compacted && typeof rec?.used_percentage === "number" ? rec.used_percentage : used / limit * 100 };
  return Response.json({ model, effort, ctx }, { headers: { "cache-control": "no-store" } });
}

// POST /paste: パネル入力欄に貼った画像を state/paste/ に保存し、絶対パスを返す。端末へは /send が images で貼る。
// Origin 必須は /send と同じ理由 (他サイトからディスクに書かせない)。
// ponytail: 古い画像は消さない。上限 = state/paste/ が貼った分だけ増える。溜まったら日数で消す掃除を足す
// 動画・PDF と CLIP_MAX 超の画像はクリップボードに載せず、/send が保存先のパスを本文に足す (Claude Code は動画を画像にできない。67 MB の gif・15 MB の mp4 が貼れなかった、2026-10-25)
const PASTE_EXT: Record<string, string> = { "image/png": "png", "image/jpeg": "jpg", "image/gif": "gif", "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm", "application/pdf": "pdf" };
const PASTED = /^\d+-[0-9a-f]{8}\.(png|jpg|gif|mp4|mov|webm|pdf)$/; // /paste が付けた名前だけ (任意ファイルをクリップボードに載せさせない)
// ponytail: CLIP_MAX は旧い受付上限をそのまま使った。Claude Code が実際に取り込める上限は未計測。PASTE_MAX は Bun.serve の maxRequestBodySize 既定 (128 MB) の手前
const CLIP_MAX = 20_000_000, PASTE_MAX = 120_000_000;
// Mac の外は全部本文に足す: 端末に画像を載せる道 (osascript) が無い
const asText = (p: string) => !MAC || !CLIP_CLASS[p.split(".").pop()!] || Bun.file(p).size > CLIP_MAX;
async function paste(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const ext = PASTE_EXT[req.headers.get("content-type") ?? ""];
  if (!ext) return new Response("png / jpeg / gif / mp4 / mov / webm / pdf only", { status: 415 });
  const buf = await req.arrayBuffer();
  if (!buf.byteLength || buf.byteLength > PASTE_MAX) return new Response("file must be 1 B..120 MB", { status: 413 });
  const path = `${STATE}/paste/${Date.now()}-${crypto.randomUUID().slice(0, 8)}.${ext}`;
  await Bun.write(path, buf); // 親 dir は Bun.write が作る
  if (MAC && (ext === "png" || ext === "jpg")) await shrink(path); // Mac の外は sips が無く、画像は端末に載せずパスで渡すので縮めない
  return Response.json({ path });
}
// 長い辺が MAX_EDGE を超える画像を縮める。長い辺 2000px 超の貼り付けは 8 枚中 6 枚が端末に届かなかった (2026-10-10 集計、2000px 以下は試験用を除き 27 枚中 4 枚)。
// 送信は [Image #N] が出るまで 10 秒待つので、大きい画像の取り込みが遅いとそこで止まると見ている (未確認)。
// sips -Z は小さい画像を拡大もするので、先に縦横を測って超える時だけ呼ぶ。縮めても PNG のバイト数は減らない (sips の圧縮が弱い。2560x2130 の 1.07 MB → 1.21 MB)
// ponytail: gif は動きが消えるので縮めない。sips が読めない中身はそのまま置く
const MAX_EDGE = 2000;
async function shrink(path: string) {
  const g = Bun.spawn([SIPS, "-g", "pixelWidth", "-g", "pixelHeight", path], { stdout: "pipe", stderr: "ignore" });
  const edge = Math.max(...[...(await new Response(g.stdout).text()).matchAll(/pixel(?:Width|Height): (\d+)/g)].map((m) => +m[1]));
  if (edge > MAX_EDGE) await Bun.spawn([SIPS, "-Z", String(MAX_EDGE), path], { stdout: "ignore", stderr: "ignore" }).exited;
}
// Origin 必須 + 一致: 無いと任意の web ページが fetch POST で端末にキー入力を流し込める (CSRF)。
// opt.exact / opt.check は内部からだけ (/ext/deliver)。HTTP の /send は渡さないので挙動は変わらない。
// /send の本体には手を入れず opt だけ足した: 送り先が決まるのも打ち始めるのも /send の中なので、差し替えの抑止と打つ直前の確認はここからしか差し込めない
// check は送り先が決まった後 (herdr の pane の追跡・Orca の端末の解決の後)、打つ直前に呼ぶ。Response を返したらそれを返して何も打たない
// スマホの戻るで行メモが外れなかった時の記録 (ui/nav.js の backSend)。一時の仕組みで、RMV_BACK_LOG=1 の時だけ受ける (docs/config.md)。
// 行メモの字・本文・題・URL が紛れ込まないよう、決めた項目と値にちょうど合う物だけ書く。class の名前は ui/mode.js の HTML_CLASSES・BODY_CLASSES と同じ (test/back-log.test.sh が比べる)
const BACK_LOG = process.env.RMV_BACK_LOG === "1";
const BACK_CLASSES = ["mob", "proj-left", "wide", "xs", "split", "narrow", "zoomed", "kbd", "hid", "sswap", "proj-closed", "chat-closed", "side-open", "rp-margin", "pen", "dsend", "new-open"];
const BACK_WHY = ["comment", "photo", "pick", "layer", "unknown"];
const isCount = (x: unknown) => Number.isInteger(x) && (x as number) >= 0 && (x as number) < 100_000;
const isSubset = (x: unknown, names: string[]) => Array.isArray(x) && new Set(x).size === x.length && x.every((n) => names.includes(n));
const BACK_ROW: Record<string, (x: any) => boolean> = {
  trace: (x) => x === "back",
  ver: (x) => typeof x === "string" && /^(v\d{1,4}\.\d{1,4}\.\d{1,4}|unknown)$/.test(x),
  br: (x) => ["firefox", "chromium", "other"].includes(x),
  w: isCount, h: isCount,
  cols: (x) => x === 1 || x === 2,
  cls: (x) => isSubset(x, BACK_CLASSES),
  pins: (x) => isCount(x) && x > 0,
  from: isCount, to: (x) => x === null || isCount(x),
  kbd: (x) => typeof x === "boolean", focus: (x) => typeof x === "boolean",
  why: (x) => isSubset(x, BACK_WHY) && x.length > 0,
};
const isBackRow = (v: any) => Object.keys(v).length === Object.keys(BACK_ROW).length && Object.entries(BACK_ROW).every(([k, ok]) => Object.hasOwn(v, k) && ok(v[k]));
// 記録に書く版 = CHANGELOG.md の先頭の見出し (頭の書き方の注記の後、3 KB 目あたり)
const changelogVersion = async () => (await Bun.file(`${DIR}/CHANGELOG.md`).slice(0, 8192).text().catch(() => "")).match(/^## (v\d+\.\d+\.\d+)/m)?.[1] ?? "unknown";
// POST /dbg {…}: 画面を #dbg 付きで開いた時、幅の判定に使う値を state/dbg.jsonl に 1 行足す。
// Soul (Android) は WebView のデバッグ口を開けておらず、外から値を読めないので、画面の側から送らせる (2026-11-14 Fold の閉じた画面で 2 列になる件)
async function dbg(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const t = await req.text();
  let v: any;
  try { v = JSON.parse(t); } catch { return new Response("bad json", { status: 400 }); }
  if (t.length > 4000) return new Response("too long", { status: 400 });
  if (v?.trace === "back") { // 戻るの記録: ua は付けない
    if (BACK_LOG && !isBackRow(v)) return new Response("bad back row", { status: 400 });
    if (BACK_LOG) await appendFile(`${STATE}/dbg.jsonl`, JSON.stringify({ ts: new Date().toISOString(), v }) + "\n");
    return new Response(null, { status: 204 });
  }
  await appendFile(`${STATE}/dbg.jsonl`, JSON.stringify({ ts: new Date().toISOString(), ua: req.headers.get("user-agent"), v }) + "\n");
  return new Response(null, { status: 204 });
}

// POST /keys: 10 枠をまとめて差し替える。models など画面で編集しない項目はディスクの値を残す。
const keysFile = `${STATE}/keys.json`;
async function saveKeys(req: Request) {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  if (CONFIG.keys) return new Response("config.json has keys", { status: 409 });
  const slots = await req.json().catch(() => null);
  const { icons, colors } = await import("./ui/key-options.mjs");
  const line = (v: unknown) => typeof v === "string" && !/[\x00-\x1f\x7f\u0085\u2028\u2029]/.test(v);
  const digits = [..."1234567890"];
  if (!slots || typeof slots !== "object" || Array.isArray(slots) || Object.keys(slots).length !== 10 ||
      !digits.every(k => {
        const a = slots[k];
        return a && typeof a === "object" && !Array.isArray(a) && Object.keys(a).length === 4 &&
          line(a.text) && a.text.length <= 100000 && (a.text.trim() || (!a.text && "67890".includes(k))) &&
          line(a.name) && [...a.name].length <= 3 &&
          typeof a.icon === "string" && (!a.icon || Object.hasOwn(icons, a.icon)) &&
          typeof a.tint === "string" && (!a.tint || Object.hasOwn(colors, a.tint));
      })) return new Response("bad keys", { status: 400 });

  const tmp = `${keysFile}.${crypto.randomUUID()}.tmp`;
  try {
    const data = await Bun.file(keysFile).json().catch(e => {
      if (e.code === "ENOENT") return {};
      throw e;
    });
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("invalid keys.json");
    data.quickButtons = {};
    for (const k of digits) {
      const { text, name, icon, tint } = slots[k];
      data[k] = text;
      if (text && (name || icon || tint)) data.quickButtons[k] = { name, icon, tint };
    }
    await Bun.write(tmp, JSON.stringify(data, null, 2) + "\n");
    await rename(tmp, keysFile);
    return Response.json(data);
  } catch {
    await unlink(tmp).catch(() => {});
    return new Response("cannot save keys", { status: 500 });
  }
}

type AskMeta = Record<string, unknown>;
const isClaudeAskMeta = (meta: AskMeta) => !meta.peer && !meta.orca_bot && (!meta.agent_kind || meta.agent_kind === "claude");
const sameAskPlace = (a: AskMeta, b: AskMeta) =>
  (a.terminal ?? null) === (b.terminal ?? null) && (a.herdr_pane ?? null) === (b.herdr_pane ?? null) &&
  (a.herdr_socket ?? null) === (b.herdr_socket ?? null) && (a.rex_block ?? null) === (b.rex_block ?? null) &&
  (a.rex_server ?? null) === (b.rex_server ?? null);

async function panelAskMeta(name: string): Promise<AskMeta | null> {
  const key = name.slice(7, -3);
  try {
    const ask = await Bun.file(`${PROMPT}/${key}.json`).json();
    return ask && typeof ask === "object" && sessionKey(ask) === key ? ask : null;
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code !== "ENOENT") return null;
  }
  // 最初の返事で依頼の記録が消える。場所の一番新しい本体の返事を、端末の照合とは別に確かめる。
  try {
    for (const file of (await readdir(HIST)).sort().reverse()) {
      if (!/^\d{8}T[\w.-]+\.json$/.test(file)) continue;
      const reply = await Bun.file(`${HIST}/${file}`).json();
      if (!reply || typeof reply !== "object") return null;
      if (reply.agent || sessionKey(reply) !== key) continue;
      const body = await lstat(`${HIST}/${file.slice(0, -5)}.md`);
      return body.isFile() && typeof reply.ts === "string" && Number.isFinite(Date.parse(reply.ts)) ? reply : null;
    }
  } catch { return null; }
  return null;
}

// POST /send の断りに付ける、画面の印の色: "0" = 届いていないと言い切れる (赤い『送れず』) / "1" = 届いたか分からない (黄の『未確認』)。
// 無ければ画面が番号で決める: 4xx は打つ前の断りなので赤、5xx と通信切れは黄 (ui/chat.js の sendUnsure)。番号どおりでない断りにだけ付ける
const notSent = (why: string) => new Response(why, { status: 502, headers: { "X-Rmv-Unconfirmed": "0" } });
async function send(req: Request, opt: SendOpt = {}): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const body = await req.json().catch(() => null);
  const name = typeof body?.name === "string" ? body.name : "";
  let text = typeof body?.text === "string" ? body.text : "";
  // パネル入力欄は false: viewer に留まって続けて打つので端末タブへ切り替えない。Mac の外 (スマホ = tailscale serve 経由) から送った時も切り替えない: Mac の画面を勝手に奪うため。
  // 判定は Host (クライアントの申告は信じない)。中継が Host を 127.0.0.1 に書き換えても x-forwarded-* が残る
  const focus = body?.focus !== false && isLocalRequest(req);
  const reset = body?.reset === true; // クイックボタンだけ true: 端末の入力欄を空にしてから送る
  const images: unknown[] = Array.isArray(body?.images) ? body.images : [];
  if (!NAME.test(name)) return new Response("bad name", { status: 400 });
  const expectedAskSid: unknown = body?.expectedAskSid;
  if (expectedAskSid !== undefined && (typeof expectedAskSid !== "string" || !/^[\w-]+$/.test(expectedAskSid) || !/^asking-.+\.md$/.test(name) || reset || body?.side)) return new Response("bad expectedAskSid", { status: 400 });
  if (images.length > 10 || !images.every((p) => typeof p === "string" && p.startsWith(`${STATE}/paste/`) && PASTED.test(p.slice(STATE.length + 7)))) return new Response("bad images", { status: 400 });
  if ((!text.trim() && !images.length) || text.length > 100000) return new Response("text must be 1..100000 chars", { status: 400 }); // 10 万字 = markdown の長文を貼っても足りる長さ。orca terminal send で 10 万字 (23 万バイト) が欠けずに届くのを確かめた (2026-10-08)
  // 端末を通らずに自分で送る相手 (Codex・Bot・汎用の相手) は、その相手の部品の deliver に渡す。振り分けの順はここ (断りの順と文はそれぞれの deliver)
  const sending = { req, name, meta: null, body, text, images, reset, opt };
  const sender = senderOfName(name); // 記録の無い行 (Codex の pane・窓口役の Bot の仮の行)
  if (sender && !expectedAskSid) return sender.deliver!(sending);
  // asking-<session>.md (返事ゼロの仮 entry、待機中の最初の依頼の送り先) は history に meta が無いので、state/prompt の記録 (terminal・herdr_pane・cwd 付き) を meta に使う
  let meta = expectedAskSid ? await panelAskMeta(name) : await metaOf(name);
  const stopped = (why: string, headers?: Record<string, string>) => new Response(`元の会話への送信を止めました。 ${why}`, {
    status: 409, headers,
  });
  if (expectedAskSid) {
    if (!meta) return stopped("依頼の記録を確かめられません。");
    if (meta.session_id !== expectedAskSid) return stopped("依頼の行の会話が替わりました。");
    if (sender || !isClaudeAskMeta(meta)) return stopped("送り先が Claude Code の依頼の行か確かめられません。");
  }
  if (!meta) return new Response("not found", { status: 404 });
  // Orca の作業役には打たない。resolveTerminal は記録の端末が無いと同じフォルダの別の Orca の端末を選ぶので、その前に断る (item 263)
  if (isWorkerHandle(meta.terminal)) return new Response("Orca の作業役へは rmv から送れない (Orca で送って)", { status: 409 });
  if (meta.agent_kind === "codex") return peerOfBy("codex").deliver!({ ...sending, meta });
  if (meta.peer) return peerOfBy("peer").deliver!({ ...sending, meta }); // 汎用の口の相手 (peer-generic.ts)。文字だけを送るコマンドに渡す
  if (meta.orca_bot && !name.startsWith("asking-")) return peerOfBy("orca-bot").deliver!({ ...sending, meta }); // 窓口役なら送れた時に電球アイコンを消す印も付ける
  // agy は文字だけ: 画像・入力欄を空にするクイックボタン・外からの合図 (/switch・/ext/deliver の exact と check) は打たない
  if (meta.agent_kind === "agy" && (images.length || reset || opt.exact || opt.check)) return new Response("Antigravity へは文字だけ送れます (画像・クイックボタン・外からの合図は不可)", { status: 400 });
  // 打つ先は記録の場所の部品が決める (parts.ts の guard): herdr の pane (閉じていれば同じ会話の移った先)・Rex の block (前面の Claude の今の会話を確かめる)・Orca の端末 (閉じていれば同じフォルダの端末)。断る時は Response
  const exact = opt.exact === true || !!expectedAskSid;
  let aim: SendTarget | Response;
  try {
    aim = await placeOf(meta).guard(meta, { exact, agent: peerOfBy(String(meta.agent_kind || "claude")).agent }); // by は events.ts と同じ (agent_kind か claude)
  } catch (e) {
    if (!expectedAskSid) throw e;
    return stopped("端末の会話を確かめられません。");
  }
  if (aim instanceof Response) {
    if (expectedAskSid) return stopped(await aim.text());
    aim.headers.set("X-Rmv-Unconfirmed", "0"); // 打つ先が決まらず、まだ何も打っていない
    return aim;
  }
  if (expectedAskSid && !sameAskPlace(meta, aim.meta)) return stopped("依頼の行の端末が替わりました。");
  meta = aim.meta;
  const { pane, sock, handle, rex } = aim;
  // 誤送信の調べ用: どの行から、どの pane / 端末へ送ったかを 1 行残す (2026-11-14 user: 新しいセッションへの初回が別のセッションに届いた。記録が無く原因を追えなかった)
  // ponytail: 切り詰めない。上限 = 1 送信 300 バイト程度で、1 日数百回でも年に数十 MB。重くなったら日付で分ける
  const asked = await metaOf(name);
  await appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, sid: asked?.session_id ?? null, recPane: typeof asked?.herdr_pane === "string" && asked.herdr_pane ? asked.herdr_pane : null, recTerm: asked?.terminal ?? null, sid2: meta.session_id ?? null, pane, handle, rex: rex?.block ?? null, exact }) + "\n").catch(() => {});
  if (!pane && !handle && !rex) return expectedAskSid ? stopped("元の端末が見つかりません。") : new Response(`terminal closed: 元の端末は閉じられ、同じフォルダ (${meta.cwd ?? ""}) の端末も無い`, { status: 409 });
  if (opt.check) { const why = await opt.check({ meta, pane, sock, handle: handle || null, rex }); if (why) return why; }
  const target: SendTarget = { ...aim, handle: handle || null };
  let wroteDraft = false, issuedEnter = false;
  const acceptanceUnknown = (why: string) =>
    stopped(`受付を確かめられません。これ以上打ち込んでいません。送り直す前に元の会話を確かめてください。 ${why}`, { "X-Rmv-Unconfirmed": "1" });
  if (expectedAskSid) target.verifyAsk = async (write) => {
    const unverified = "端末の会話を確かめられません。";
    let why = "";
    try {
      const current = await panelAskMeta(name);
      if (!current) why = "依頼の記録を確かめられません。";
      else if (current.session_id !== expectedAskSid || target.meta.session_id !== expectedAskSid) why = "依頼の行の会話が替わりました。";
      else if (!isClaudeAskMeta(current) || !sameAskPlace(target.meta, current)) why = "依頼の行の端末を確かめられません。";
      else {
        const live = target.rex ? await rexSession(target.rex, expectedAskSid, "2s") : await claudeSessionRecords(target, expectedAskSid, true);
        if (live instanceof Response) why = await live.text();
      }
    } catch { why = unverified; }
    if (why) {
      if (issuedEnter) throw acceptanceUnknown(why);
      throw stopped(wroteDraft ? `${why} 先に打ち込んだ字や写真が端末の入力欄に残っている場合があります。` : why);
    }
    if (write === "enter") issuedEnter = true;
    if (write === "draft") wroteDraft = true;
  };
  // 依頼の行でない写真つきの送信: 列で待つ間に端末の会話が替わったら打たない。行の記録とでなく並んだ時の会話と比べ、どちらかが読めない時は今までどおり送る
  else target.beforeWait = async () => {
    const liveSid = async () => {
      const fg = target.rex ? await rexNow(target.rex, 0) : null;
      return target.rex ? (typeof fg === "object" ? fg?.sessionId ?? null : null) : claudeSidNow(target);
    };
    const was = await liveSid().catch(() => null);
    return async () => {
      const now = was && await liveSid().catch(() => null);
      if (now && now !== was) throw stopped("端末の会話が替わりました。", { "X-Rmv-Moved": "1" });
    };
  };
  const clips = (images as string[]).filter((p) => !asText(p)), files = (images as string[]).filter(asText);
  if (files.length) text = [text, ...files].filter((t) => t.trim()).join("\n"); // 動画・大きい画像はパスを本文の末尾に 1 行ずつ
  let hand: HandKey | null = null; // Hand off Main (体に side がある時) の控え
  try {
    if (target.verifyAsk) await target.verifyAsk();
    const why = await attachImages(target, clips);
    if (why) return notSent(why);
    // /media 用: クリップボード経由の画像は transcript にパスが残らないので、セッションごとに控える
    if (clips.length && /^[\w-]+$/.test(String(meta.session_id ?? ""))) await appendFile(`${STATE}/paste/${meta.session_id}.txt`, clips.join("\n") + "\n");
    // クイックボタン (reset) は先に端末の入力欄を空にする: 失敗したコマンドなどが残っていると後ろにつながって効かない (2026-10-04)。
    // Ctrl+U で文字を消し、Backspace で `!` (シェル入力の状態) を外す。空の欄に送っても何も起きない (実測)。複数行の書きかけは今の行しか消えない
    if (reset) {
      const r = await typeInto(target, "\x15\x7f");
      if (r.code !== 0) return notSent(failure(target, r));
    }
    if (body?.side) hand = await handMark(body.side, meta.session_id, text);
    const r = target.agySession ? await submitAgy(target, text) : await submit(target, text);
    if (hand) await handDone(hand, r.code === 0);
    if ("leftInBox" in r && r.leftInBox) await appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, pane, handle, leftInBox: r.leftInBox }) + "\n").catch(() => {});
    if ("retry" in r && r.retry) await appendFile(`${STATE}/send.jsonl`, JSON.stringify({ ts: new Date().toISOString(), name, pane, handle, enterRetry: true, stuck: r.retry.stuck }) + "\n").catch(() => {});
    if ("status" in r && r.status) return new Response(r.err, { status: r.status, headers: "unsure" in r && r.unsure ? { "X-Rmv-Unconfirmed": "1" } : undefined });
    if (r.code !== 0) {
      if (target.verifyAsk) await target.verifyAsk();
      if (issuedEnter) return acceptanceUnknown(failure(target, r));
      if (text && "typed" in r && !r.typed) return notSent(failure(target, r)); // 本文が打てず、Enter を押していない
      return new Response(failure(target, r), { status: 502 });
    }
    // herdr 内で特定 pane を選ぶ CLI は無い (pane focus は方向指定のみ): Orca のタブを前に出すところまで (place-orca.ts の focus)
    if (focus && handle) await placeFocus(handle);
    return new Response(r.out || "{}", { headers: { "content-type": "application/json; charset=utf-8" } });
  } catch (e) {
    if (hand) await handDone(hand, false);
    if (e instanceof Response) return e;
    if (target.verifyAsk) {
      try { await target.verifyAsk(); } catch (why) { if (why instanceof Response) return why; }
    }
    if (issuedEnter) return acceptanceUnknown("Enter の結果を確認できません。");
    return new Response(`orca spawn failed: ${e}`, { status: 502 });
  }
}

// POST /ext/deliver {sid, ticket}: 外部ツールから、Claude のセッションの端末へ合図 `/rmp <ticket>` + Enter を打ち込む (opt-in、RMV_EXT_ORIGINS の origin だけ)。
// 外部ツールが渡すのはセッション ID と ticket だけ。打ち込む文字は ticket から rmv が組み立てる (自由な文字列・送り先の session キーは受け取らない)。
// 送り先: session_id === sid の一番新しい本体の entry → その端末 (session) の今のセッション (curSid) が sid と違えば 409 stale (同じ pane / 端末で開き直した別の会話に打ち込まない)。
// 端末の解決と打ち込みは /send をそのまま呼ぶ (herdr の pane の追跡・Orca の端末の解決・本文と Enter の分け送り)。focus: false 固定 (Mac の画面を勝手に切り替えない)。
// ただし Orca の端末が閉じていた時の「同じフォルダの別の Claude の端末」への差し替えはしない (exact)。差し替え先は別の会話で、stale の保証が崩れる。
// 送り先が決まった後、打つ直前に extCheck で端末の Claude の今の会話 (pid ごとの記録) と許可待ちを確かめる (check)
const EXT_TICKET = /^\d{8}-\d{6}-\d{6}$/;
async function extDeliver(req: Request): Promise<Response> {
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body) || Object.keys(body).some((k) => k !== "sid" && k !== "ticket")) return new Response("body must be {sid, ticket}", { status: 400 });
  const { sid, ticket } = body as { sid?: unknown; ticket?: unknown };
  if (typeof ticket !== "string" || !EXT_TICKET.test(ticket)) return new Response("bad ticket", { status: 400 });
  if (typeof sid !== "string" || !EXT_SID.test(sid)) return new Response("bad sid", { status: 400 });
  const { items, curSid, askSid } = await historyItems();
  // items は新しい順。返事ゼロの仮 entry (asking-…) は依頼時に hook が記録した session_id で引く。subagent の返事は送り先にしない
  const e = items.find((x) => !x.agent && ("sid" in x && x.sid ? x.sid : x.name.startsWith("asking-") ? askSid.get(x.session) : null) === sid);
  // 知らない sid は 404 (/send で記録が無い時の 404 と同じ)。409 (今は打てない) と分けて、外部ツールが「その会話は rmv の記録に無い」と見分けられるようにする
  if (!e) return new Response("unknown session", { status: 404 });
  if (e.side) return new Response("session not live: サイドの枝なので外部ツールからは打たない", { status: 409 });
  // Agent の pane (設定 workerLabels の pane 名。tab の位置では外さない) には打たない。/sessions にも出さない分で、外部ツールが選べるのは本体の会話だけ
  if (e.sub !== null) return new Response("session not live: Agent の pane なので外部ツールからは打たない", { status: 409 });
  const now = curSid.get(e.session) ?? askSid.get(e.session);
  if (now && now !== sid) return new Response("stale: この端末では別の会話が開かれている", { status: 409 });
  if (!e.terminal || !e.live) return new Response("session not live: 端末が閉じている、または稼働中でない", { status: 409 });
  // Orca の端末 (herdr の pane 無し): e.live は LIVE_TTL (既定 5 秒) のキャッシュの値で、viewer の /history や /sessions で温まっている。
  // その間に端末を閉じた・Claude を終えた sid を通さないよう、打つ直前にキャッシュ無しで取り直す (place-orca.ts の recheck)。取れない時 (null) は historyItems と同じく fail open。
  // さらに send には exact を渡し、「同じフォルダの別の Claude の端末」への差し替えをさせない (取り直しと送信の間に閉じても別の会話には打たない)。
  // herdr の pane は send 側が session_id で照合する (movedPane) ので取り直さない。Rex の block も send 側の rexCheck が打つ直前に読み直す
  const meta = await metaOf(e.name);
  if (meta) { const bad = await placeOf(meta).recheck?.(meta); if (bad) return bad; }
  const own = `http://127.0.0.1:${PORT}`;
  const r = await send(new Request(`${own}/send`, { method: "POST", headers: { origin: own, host: `127.0.0.1:${PORT}`, "content-type": "application/json" }, body: JSON.stringify({ name: e.name, text: `/rmp ${ticket}`, focus: false, reset: false }) }), { exact: true, check: async (t) => (await extCheck(t, sid)) ?? aborted(req) });
  if (!r.ok) return r;
  return Response.json({ ok: true, via: e.session.startsWith("rex_") ? "rex" : e.session.includes("__") ? "herdr" : "orca" }, { headers: { "cache-control": "no-store" } });
}

// POST /switch {name, cmd, value, liveThread?}: 右パネルのプルダウンから、その返事の会話の端末へ `/model <value>` / `/effort <value>` + Enter を打つ。
// 打つ直前に /ext/deliver と同じ extCheck (今の会話か・許可待ちか・入力欄に書きかけがあるか) を通す。v0.13.0 でプルダウンを外した理由
// (書きかけの途中に `/model …` が連結された) をここで塞ぐ。端末で別の会話に切り替わっていたら打たない (表示している会話と違う会話のモデルが変わる)
const SWITCH: Record<string, RegExp> = { model: /^[a-z][a-z0-9.-]{0,40}(\[1m\])?$/, effort: /^(low|medium|high|xhigh|max)$/ };
async function switchTo(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const { name, cmd, value, liveThread } = (await req.json().catch(() => null)) ?? {};
  if (typeof cmd !== "string" || !Object.hasOwn(SWITCH, cmd) || typeof value !== "string") return new Response("bad cmd / value", { status: 400 });
  if (typeof name !== "string" || !NAME.test(name)) return new Response("bad name", { status: 400 });
  const peerSwitch = peerOfName(name)?.switch; // Codex の pane の行: 値の式・打つ形・確かめ方は相手の部品 (peer-codex.ts の codexSwitch)
  if (peerSwitch) return peerSwitch(req, name, cmd, value, liveThread);
  if (!SWITCH[cmd].test(value)) return new Response("bad cmd / value", { status: 400 });
  const { items, askSid } = await historyItems();
  const e = items.find((x) => x.name === name);
  if (e?.side) return new Response("サイドの枝には打たない", { status: 409 });
  const sid = !e ? null : "sid" in e && e.sid ? e.sid : e.name.startsWith("asking-") ? askSid.get(e.session) ?? null : null;
  if (!sid) return new Response("unverified: この返事の会話 ID が分からず、端末の今の会話か確かめられない。打ち込まない", { status: 409 });
  const own = `http://127.0.0.1:${PORT}`;
  return send(new Request(`${own}/send`, { method: "POST", headers: { origin: own, host: `127.0.0.1:${PORT}`, "content-type": "application/json" }, body: JSON.stringify({ name, text: `/${cmd} ${value}`, focus: false, reset: false }) }), { exact: true, check: (t) => extCheck(t, sid) });
}

// 呼んだ側が先に切った (外部ツールの待ち時間切れ・タブを閉じた) なら打たない。外部ツールは「打てなかった」と見て手で貼る道に回るので、ここで打つと同じ合図が 2 回届く。
// 確かめるのは打ち始める直前 (extCheck の後) の 1 回だけ。本文を打った後に切られても Enter までは送る (入力欄に合図を残すと、手で貼った分とつながる)
function aborted(req: Request): Response | null {
  return req.signal.aborted ? new Response("aborted: 呼んだ側が先に切ったので打ち込まない", { status: 499 }) : null;
}
// /ext/deliver と /switch が打つ直前の確認 (送り先が決まった後)。中身と理由の分け方 (stale・permission pending・draft・unverified) は Claude の部品 (peer-claude.ts の extCheck)
const extCheck = (t: SendTarget, sid: string) => peerOfBy("claude").check!(t, sid, readPerm, inputDraft);

// POST /approve {session, id}: 許可待ちの端末へ APPROVE_KEY だけ送って許可する。Enter は送らない (次のダイアログを連鎖で許可しないため)。
// id 照合が誤爆防止の要: 端末で先に答えて別のダイアログが出ていれば id が変わっているので送らない。
// perm ファイルは消さない (PostToolUse の hook が消す)
async function approve(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const body = await req.json().catch(() => null);
  const session = typeof body?.session === "string" ? body.session : "";
  if (!/^[\w-]+$/.test(session)) return new Response("bad session", { status: 400 });
  const perm = await readPerm(session);
  if (!perm || perm.id !== body?.id || (!perm.terminal && !perm.herdr_pane && !rexOf(perm))) return new Response("許可待ちはもう無い", { status: 409 });
  // ファイル名 (session) と中身の端末・pane が食い違う perm には送らない (旧 hook が pane を区別せずに書いた分など)
  if (sessionKey(perm) !== session) return new Response("許可待ちの送り先が一致しない", { status: 409 });
  if (isWorkerHandle(perm.terminal)) return new Response("Orca で押して (作業役の許可は rmv から通せない)", { status: 409 });
  // 打ち方と打つ前の照らしは記録の場所の部品 (parts.ts の approve): herdr は pane に直接・Rex は今の会話と画面を照らしてから・ほかは Orca の端末
  return placeOf(perm).approve(perm, APPROVE_KEY, peerOfBy("claude").agent);
}

// POST /speak {text}: 読み上げの声を Gemini またはローカル VOICEVOX で作り、WAV で返す (3.8 は WAV、3.1 / 2.5 は生の PCM が返るので WAV に包む)。
// キーは env GEMINI_API_KEY → 無ければ macOS キーチェーンを毎回引く。キーはログにもレスポンスにも出さない。
// Origin 必須は /send と同じ理由 (他サイトから有料 API を叩かせない)。
// 既定を 3.1 にした理由: 3.8 の無料枠は 1 日 10 回で、1 返事 3〜5 回呼ぶと 2〜3 返事で尽きる (2026-09-30 実測の 429)
const TTS_PROVIDER = process.env.RMV_TTS_PROVIDER || (CONFIG.ttsProvider ?? "gemini");
const TTS_SERVICE = process.env.RMV_TTS_KEYCHAIN_SERVICE || (CONFIG.ttsKeychainService ?? "rmv-gemini");
const TTS_MODEL = process.env.RMV_TTS_MODEL || (CONFIG.ttsModel ?? "gemini-3.1-flash-tts-preview");
const TTS_VOICE = process.env.RMV_TTS_VOICE || (CONFIG.ttsVoice ?? "Kore");
const TTS_STYLE = process.env.RMV_TTS_STYLE || (CONFIG.ttsStyle ?? "落ち着いて、はっきりと");
const VOICEVOX_URL = process.env.RMV_VOICEVOX_URL || (CONFIG.voicevoxUrl ?? "http://127.0.0.1:50021");
const VOICEVOX_SPEAKER = Number(process.env.RMV_VOICEVOX_SPEAKER || (CONFIG.voicevoxSpeaker ?? 3));
async function ttsKey(): Promise<string> {
  if (process.env.GEMINI_API_KEY) return process.env.GEMINI_API_KEY;
  try {
    const p = Bun.spawn(["security", "find-generic-password", "-s", TTS_SERVICE, "-w"], { stdout: "pipe", stderr: "ignore" });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    return code === 0 ? out.trim() : "";
  } catch {
    return "";
  }
}
async function speak(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const body = await req.json().catch(() => null);
  const text = typeof body?.text === "string" ? body.text : "";
  if (!text.trim() || text.length > 4000) return new Response("text must be 1..4000 chars", { status: 400 });
  if (TTS_PROVIDER === "voicevox") return speakVoicevox(text, req.signal);
  if (TTS_PROVIDER !== "gemini") return new Response(`unknown TTS provider: ${TTS_PROVIDER}`, { status: 500 });
  const key = await ttsKey();
  if (!key) return new Response(`no Gemini API key: env GEMINI_API_KEY かキーチェーン (service ${TTS_SERVICE}) に入れる`, { status: 503 });
  let r: Response;
  try {
    r = await fetch("https://generativelanguage.googleapis.com/v1beta/interactions", {
      method: "POST",
      headers: { "x-goog-api-key": key, "content-type": "application/json" },
      body: JSON.stringify({
        model: TTS_MODEL,
        // 話し方の指示 (annotations) は 3.8 だけ受け付ける。3.1 / 2.5 に付けると 400
        // ponytail: モデル名で判定。3.8 以降の新モデルが出たら正規表現を広げる
        input: [{ type: "user_input", content: [{ type: "text", text, ...(/3\.8/.test(TTS_MODEL) ? { annotations: [{ type: "speech_metadata", style: TTS_STYLE }] } : {}) }] }],
        response_format: { type: "audio" },
        generation_config: { speech_config: [{ voice: TTS_VOICE }] },
      }),
      signal: req.signal, // viewer が取得を中断したら Gemini への要求も切る
    });
  } catch (e) {
    return new Response(`gemini fetch failed: ${e}`, { status: 502 });
  }
  if (!r.ok) return new Response(`gemini ${r.status}: ${(await r.text().catch(() => "")).slice(0, 300)}`, { status: r.status });
  const d = await r.json().catch(() => null);
  const audio = (d?.steps ?? []).filter((s: any) => s?.type === "model_output").flatMap((s: any) => s.content ?? []).filter((c: any) => c?.type === "audio").pop();
  if (typeof audio?.data !== "string") return new Response("gemini returned no audio", { status: 502 });
  const raw = Buffer.from(audio.data, "base64");
  const wav = /l16/i.test(audio.mime_type ?? "") ? pcmToWav(raw, audio.sample_rate ?? 24000) : raw;
  return new Response(wav, { headers: { "content-type": "audio/wav", "cache-control": "no-store" } });
}
async function speakVoicevox(text: string, requestSignal: AbortSignal): Promise<Response> {
  if (!Number.isInteger(VOICEVOX_SPEAKER) || VOICEVOX_SPEAKER < 0) return new Response("VOICEVOX speaker must be a non-negative integer", { status: 500 });
  const signal = AbortSignal.any([requestSignal, AbortSignal.timeout(120_000)]);
  const endpoint = (path: string) => new URL(path, VOICEVOX_URL).toString();
  let query: Response;
  try {
    query = await fetch(`${endpoint("/audio_query")}?${new URLSearchParams({ text, speaker: String(VOICEVOX_SPEAKER) })}`, { method: "POST", signal });
  } catch (e) {
    return new Response(`voicevox audio_query failed: ${e}`, { status: 502 });
  }
  if (!query.ok) return new Response(`voicevox audio_query ${query.status}: ${(await query.text().catch(() => "")).slice(0, 300)}`, { status: query.status });
  const audioQuery = await query.json().catch(() => null);
  if (!audioQuery || typeof audioQuery !== "object") return new Response("voicevox audio_query returned no JSON", { status: 502 });
  let synthesis: Response;
  try {
    synthesis = await fetch(`${endpoint("/synthesis")}?speaker=${VOICEVOX_SPEAKER}`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(audioQuery), signal });
  } catch (e) {
    return new Response(`voicevox synthesis failed: ${e}`, { status: 502 });
  }
  if (!synthesis.ok) return new Response(`voicevox synthesis ${synthesis.status}: ${(await synthesis.text().catch(() => "")).slice(0, 300)}`, { status: synthesis.status });
  const wav = await synthesis.arrayBuffer().catch((e) => e);
  if (wav instanceof Error) return new Response(`voicevox synthesis body failed: ${wav}`, { status: 502 });
  return new Response(wav, { headers: { "content-type": "audio/wav", "cache-control": "no-store" } });
}
// 16bit little-endian mono の PCM に 44 byte の WAV ヘッダを付ける
function pcmToWav(pcm: Buffer, rate: number) {
  const h = Buffer.alloc(44);
  h.write("RIFF", 0); h.writeUInt32LE(36 + pcm.length, 4); h.write("WAVE", 8);
  h.write("fmt ", 12); h.writeUInt32LE(16, 16); h.writeUInt16LE(1, 20); h.writeUInt16LE(1, 22);
  h.writeUInt32LE(rate, 24); h.writeUInt32LE(rate * 2, 28); h.writeUInt16LE(2, 32); h.writeUInt16LE(16, 34);
  h.write("data", 36); h.writeUInt32LE(pcm.length, 40);
  return Buffer.concat([h, pcm]);
}

// GET /skills?cwd=<絶対パス>: パネル入力欄の "/" 補完の候補。user / project / plugin の skill と command。60 秒 memo (cwd ごと)。
// ponytail: plugin は cache/<marketplace>/<plugin>/<version>/skills を全版なめて name で重複除去。上限 = 版が複数残っても名前が同じなら 1 件に潰れるだけ。
const skillMemo = new Map<string, { at: number; v: { name: string; desc: string }[] }>();
async function skills(cwd: string | null): Promise<Response> {
  if (cwd && !(await historyItems()).items.some((x) => x.cwd === cwd)) cwd = null; // 一覧にある会話の cwd だけ (ほかのフォルダの skill を読まない)。知らない cwd は cwd なしと同じ
  const hit = skillMemo.get(cwd ?? "");
  if (hit && Date.now() - hit.at < 60_000) return Response.json(hit.v);
  const home = process.env.HOME ?? homedir();
  let top = "";
  if (cwd?.startsWith("/")) {
    const p = Bun.spawn(["git", "-C", cwd, "rev-parse", "--show-toplevel"], { stdout: "pipe", stderr: "ignore" });
    top = (await new Response(p.stdout).text()).trim();
    await p.exited;
  }
  const found = new Map<string, string>();
  const scan = async (pattern: string, base: string, name: (rel: string) => string) => {
    for await (const rel of new Bun.Glob(pattern).scan({ cwd: base, followSymlinks: true, onlyFiles: true })) {
      const n = name(rel);
      if (!n || found.has(n)) continue;
      const head = (await Bun.file(`${base}/${rel}`).text().catch(() => "")).slice(0, 4000);
      found.set(n, (head.match(/^description:\s*[>|][-+]?[ \t]*\n[ \t]+(.*)$/m)?.[1] ?? head.match(/^description:\s*(.*)$/m)?.[1] ?? "").replace(/^["'>|-]\s*/, "").replace(/["']$/, "").slice(0, 120));
    }
  };
  const skillName = (rel: string) => rel.split("/").slice(-2)[0];
  const cmdName = (rel: string) => rel.replace(/\.md$/, "");
  for (const b of [`${home}/.claude/skills`, `${home}/.agents/skills`]) await scan("*/SKILL.md", b, skillName).catch(() => {});
  await scan("*.md", `${home}/.claude/commands`, cmdName).catch(() => {});
  if (top) {
    await scan("*/SKILL.md", `${top}/.claude/skills`, skillName).catch(() => {});
    await scan("*.md", `${top}/.claude/commands`, cmdName).catch(() => {});
  }
  const cache = `${home}/.claude/plugins/cache`;
  await scan("*/*/*/skills/*/SKILL.md", cache, (rel) => { const s = rel.split("/"); return `${s[1]}:${s[4]}`; }).catch(() => {});
  for (const n of ["compact", "exit", "clear", "help", "cost", "context", "resume", "model", "status"]) if (!found.has(n)) found.set(n, "Claude Code 組み込み");
  const v = [...found].map(([name, desc]) => ({ name, desc })).sort((a, b) => (a.name < b.name ? -1 : 1));
  skillMemo.set(cwd ?? "", { at: Date.now(), v });
  return Response.json(v, { headers: { "cache-control": "no-store" } });
}

// ---- サイドチャット: 元の会話の返事 1 つについて聞く会話。返事 1 つから何本でも開ける (画面のサイドチャットタブ『💬 12:13』『💬 12:13 ·2』…。12:13 = 聞いている返事の時刻、·2 = 同じ返事から開いた 2 本目) ----
// 記録 state/side.json = { "<親の session_id>": [サイドチャット, …] }。サイドチャットは親と同じ場所に起こした Claude: herdr の裏の tab (place-herdr.ts の sideStart) か、Rex の専用の session のタブ (place-rex.ts の rexSideStart)。
// 状態: starting (起こした、Claude を待っている) / live / stopping (× の途中) / failed (起動に失敗) / gone (勝手に止まった)。
// サイドチャットの tab は pane・tab・端末 (terminal_id) の 3 つで見分ける。lost = その pane がもう rmv の作った tab でない (無い・番号が使い回された)。
// × は、rmv の作った tab が残っていれば閉じる (/exit を打つのは live のサイドチャットが入力待ちの時だけ。failed・gone には何も送らない)。lost は何も送らず閉じず記録だけ消す。
// サイドチャットの返事は普通の記録 (state/history) に入る。一覧・追従・/sessions・/ext には出さず (side 印)、許可ボタンの行には出る。
// サイドチャットの sid は起動時には分からないので、サイドチャットの pane から来た最初の記録の sid を書く。サイドチャットの pane で生まれた sid (/clear の後の sid も) は state/side-sids.txt にも足し、× の後もその記録を一覧に出さない。
// サイドチャットの外にも記録のある sid (サイドチャットの中で /resume した会話) は足さない (足すと × の後も一覧から消えたままになる)
// Rex のサイドチャット (rex があるサイドチャット。pane・tab は空) は block の ID で見分ける。block の ID は使い回されないので、会話 ID を覚える前・/clear の後・× の後の記録も block だけでサイドチャットと分かる (side-sids.txt に `block:<UUID>` の行も足す)。
// 代償: サイドチャットの中で前からある会話を /resume して続けると、サイドチャットの block で書かれた返事は × の後も一覧に出ない
// ponytail: side-sids.txt は消さずに増える。上限 = サイドチャットの会話 1 つ 37 バイト、Rex のサイドチャットは 1 本 43 バイトも足す
const SIDE = `${STATE}/side.json`, SIDE_SIDS = `${STATE}/side-sids.txt`;
// 全部の会話で合わせたサイドチャットの上限。数えるのは Claude が動いているか、残りうるサイドチャット (counted)。画面はこの値を GET /side の limit で読む。
// 15 本の根拠: ふだんは 1 つの返事に 3〜5 本で、全部で 15 本あれば複数の会話でも困らない天井 (2026-12-13 user)。ふだんは届かない数で、設定では変えない。
// メモリは動いている claude 10 個で平均 153 MB・最大 465 MB (子は数えていない。2026-12-02 実測) から、15 本で平均約 2.3 GB・全部が最大なら約 7 GB。搭載 32 GB。
// 入りきらないサイドチャットタブは、選んでいないサイドチャットタブを時刻だけにして間を横に送る (ui/redpen.js renderSide)
const SIDE_LIMIT = 15;
const SIDE_FULL = `サイドが上限の${SIDE_LIMIT}本で新しく開けなかった。下の×で1つ止めると開ける。`; // 上限で断る時の文。画面 (ui/redpen.js の sideFull) もこの文をそのまま出す
const SIDE_BOOT_MS = 30_000; // 起こしてから Claude が立ち上がるまで待つ長さ
// 消し忘れたサイドチャットを自動で止める (sideWatch) の数 2 つ。env は試験で早める用
const SIDE_IDLE_MS = Number(process.env.RMV_SIDE_IDLE_MS) || 6 * 3600_000; // 触らずに置いてよい長さ
const SIDE_LOOK_MS = Number(process.env.RMV_SIDE_LOOK_MS) || 60_000; // 見る間隔。10 回続けて『止めてよい』と見えた時だけ止める
const SIDE_KEPT = `${STATE}/side-kept`; // 自動で止めたサイドチャットのやりとりの写し (<ownSid>.json)
const SIDE_CMD = CONFIG.sideCommand ?? "claude --resume {session} --fork-session"; // {session} = 親の session_id (UUID の形を確かめてから入れる)
// reply・replyTs = 聞いている元の会話の返事の行 (/history の name) とその時刻。サイドチャットを起こす時に書き、後で変えない (無いサイドチャット = この版より前に起こしたサイドチャット)。サイドボタンの送り先を選ぶのには使わない (押すたびに新しい 1 本)。
// nth = 同じ親で同じ reply から開いた何本目か (1〜)。起こす時に書き、ほかを閉じても変えない (画面の『·2』)。無いサイドチャット = この版より前に起こした物で、1 本目と数える
// alive = 止まった扱い (gone) だが、端末では別の会話の Claude が動いたまま (サイドチャットの中で /clear・/resume した)。× で閉じるまで上限に数える
// queue = 起動を待って送る文。wait = まだ / sending = 打っている途中か、届いたか分からない (自動では送り直さない。画面の『もう一度送る』で wait に戻す)
type Queued = { id: string; text: string; state: "wait" | "sending"; why?: string; typed?: true }; // typed = 本文は打てて Enter だけ落ちた (欄に本文が残っている)
// used = 最後に rmv で触った時刻 (無ければ made) / up = 元の会話を最後に見た pid / ownSid = 起こして 30 秒以内に見えた、このサイドチャットの会話 ID (無い物は自動では止めない。hand.own とは別) / auto = 自動で止めている途中か、場所を閉じ残した: 理由の文と、/exit を打った Claude の pid
type Branch = { n: number; pane: string; socket: string | null; tab: string; term?: string; sid: string | null; state: "starting" | "live" | "stopping" | "failed" | "gone"; made: string; why?: string; lost?: true; alive?: true; reply?: string; replyTs?: string; nth?: number; queue?: Queued[]; rex?: RexBranch; hand?: Hand; used?: string; up?: number; ownSid?: string; auto?: { why: string; pid: number } };
// Hand off Main で送った文の控え。元の会話に読まれたら、そのサイドチャットを自動で閉じる (waitHand)。
// at = 元の会話の記録のファイル → 最初に控えた時の長さ / want = 送った文 1 つずつ (h: handHash、t: 打つより前の時刻、ok: 打ち終えた) / off = 最後に取りやめた時刻 / own = 一番新しい want の後に、rmv が queue からサイドチャットへ打った文の handHash
type Hand = { at: Record<string, number>; want: { h: string; t: string; ok?: true }[]; off?: string; own?: string[] };
type HandKey = { parent: string; n: number; made: string; h: string; t: string };
// Rex のサイドチャットの場所。session・block が null = 起こしている途中か、作る命令の返事が無かった (rexSideFind が名札で探す)
type RexBranch = { server: string | null; session: string | null; block: string | null };
type Side = Record<string, Branch[]>;
const readSide = async (): Promise<Side> => { const s = await Bun.file(SIDE).json().catch(() => null); return s && typeof s === "object" && !Array.isArray(s) ? s : {}; };
async function writeSide(s: Side) {
  for (const k of Object.keys(s)) if (!s[k].length) delete s[k];
  await Bun.write(`${SIDE}.tmp`, JSON.stringify(s, null, 1));
  await rename(`${SIDE}.tmp`, SIDE);
}
// side.json を読む・書くのは 1 つずつ順に (番号を取るのと照らし合わせ・× が重ならない)。＋ とサイドボタンは押すたびに 1 本起こすので、二重押しは画面が止める (ui/redpen.js の askSide と ＋)
let sideQueue: Promise<unknown> = Promise.resolve();
function withSide<T>(fn: (s: Side) => Promise<T>): Promise<T> {
  const run = sideQueue.then(async () => { const s = await readSide(); try { return await fn(s); } finally { await writeSide(s); } });
  sideQueue = run.catch(() => {});
  return run;
}
const sideCtx = (s: Side): SideCtx => ({ mark: addSideMarks, save: () => writeSide(s) }); // 場所の部品が列の中で書く口
// サイドチャットの pane から来た記録 (返事・依頼) を古い順に。outside = サイドチャットの外 (別の pane・別の socket・pane の無い記録・サイドチャットを起こす前・時刻の読めない記録) に記録のある sid
// 照らし合わせ 1 回 (reconcileSide) の間だけ、記録を 1 度読んで全部のサイドチャットで使い回す。サイドチャットごとに全部の記録を読み直すと、本数 × 記録の数だけ読む
let recSnap: Promise<any[]> | null = null, recOn = false; // recOn = reconcileSide の中。止まった・失敗したサイドチャットだけなら記録を読まない (読むのは branchRecords を呼ぶ時だけ)
async function readRecords(): Promise<any[]> {
  const out: any[] = [];
  for (const dir of [HIST, PROMPT]) for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => n.endsWith(".json"))) {
    const r = await Bun.file(`${dir}/${n}`).json().catch(() => null);
    if (r && typeof r.session_id === "string") out.push(r);
  }
  return out;
}
async function branchRecords(b: Branch): Promise<{ recs: { sid: string; t: number }[]; outside: Set<string> }> {
  const recs: { sid: string; t: number }[] = [], outside = new Set<string>();
  for (const r of await (recOn ? (recSnap ??= readRecords()) : readRecords())) {
    const t = Date.parse(String(r.ts ?? "")) || 0;
    if (sideOf(b).from(b, r, t)) recs.push({ sid: r.session_id, t });
    else outside.add(r.session_id);
  }
  return { recs: recs.sort((x, y) => x.t - y.t), outside };
}
// 一覧から外す印を足す (サイドチャットの会話 ID と、Rex のサイドチャットの block)。もう在る物は足さない
async function addSideMarks(xs: string[]) {
  const known = new Set((await Bun.file(SIDE_SIDS).text().catch(() => "")).split("\n"));
  const add = xs.filter((x) => !known.has(x));
  if (add.length) await appendFile(SIDE_SIDS, add.map((x) => x + "\n").join("")).catch(() => {});
}
// 呼ぶのは、その pane が rmv の作った tab (端末が同じ) と確かめた後だけ (branchNow)。使い回された pane の会話をサイドチャットにしない。
// seen = 今その端末で開かれている会話 ID (Rex のサイドチャットだけ。記録を待たずに分かる)
async function learnSid(b: Branch, s: Side, seen?: string) {
  // 親の sid と、サイドチャットの外にも記録のある sid (/resume で開いた前からある会話) はサイドチャットにしない (side-sids.txt は消さないので、入るとその会話が一覧から消えたままになる)
  // ponytail: 前からあるかは rmv の記録だけで見る。state/history と state/prompt のどちらにもサイドチャットの外の記録が残っていない sid は見分けられない
  // (古くて記録が切られた会話を /resume した時など。その時は今までどおり side-sids.txt に入り、× の後も一覧に出ない)。直すなら transcript の作成時刻も見る
  const { recs, outside } = await branchRecords(b);
  const sids = [...new Set([...(seen ? [seen] : []), ...recs.map((r) => r.sid)])].filter((x) => EXT_SID.test(x) && !Object.hasOwn(s, x) && !outside.has(x));
  if (!sids.length) return;
  b.sid ??= sids[0];
  await addSideMarks(sids);
}
// 起こしてから 30 秒以内に見えた会話 ID だけを ownSid に控える (後から見えた ID は、人がその端末で /resume した前からある会話かもしれない)。元の会話と、サイドチャットの外にも記録のある会話は控えない
async function learnOwn(b: Branch, s: Side, sid: unknown) {
  if (typeof sid === "string" && EXT_SID.test(sid) && !Object.hasOwn(s, sid) && !(await branchRecords(b)).outside.has(sid)) b.ownSid = sid;
}
const booted = (b: Branch) => !b.ownSid && Date.now() - Date.parse(b.made) < SIDE_BOOT_MS;
// その場所 (herdr の pane・Rex の block) に今も同じサイドチャットが居るか。gone = 居ない (理由付き)。mine = 場所は rmv の作ったまま (× で閉じてよい)。中身は場所の部品の now
function branchNow(b: Branch, s: Side): Promise<SideNow> {
  return sideOf(b).now(b, {
    ...sideCtx(s),
    learnSid: (seen) => learnSid(b, s, seen),
    learnOwn: (sid) => learnOwn(b, s, sid),
    booted: () => booted(b),
    others: async () => (await branchRecords(b)).recs.some((r) => r.sid !== b.sid), // サイドチャットの場所で別の会話が開かれた
    late: () => Date.now() - Date.parse(b.made) > SIDE_BOOT_MS,
  });
}
// Rex のサイドチャットの様子を、列 (withSide) に入る前に並べて聞いておく (場所の部品の warm)。列の中で聞くと、固まった Rex の 2 秒をサイドチャットの数だけ順に待ち、herdr のサイドチャットの送信と × まで止まる。
// herdr のサイドチャットだけを触る口 (× など) では呼ばない
async function warmSide(want: (b: Branch, parent: string) => boolean) {
  const bs = Object.entries(await readSide()).flatMap(([parent, bs]) => bs.filter((b) => sideOf(b).warm && want(b, parent)));
  await Promise.all(bs.map((b) => sideOf(b).warm!(b)));
}
const watched = (b: Branch) => b.state !== "failed" && b.state !== "gone"; // reconcileBranch が照らすサイドチャット
// 上限に数えるサイドチャット。止まったサイドチャット (gone) は、見張りもプロセスも残らないので数えない (alive だけは Claude が動いたまま)。gone から動いているサイドチャットに戻る道は無い。
// 人が端末で手を動かすと、止まったサイドチャットに Claude が残る形が 2 つあり、どちらも数えない: サイドチャットの pane を別の tab へ移した (lost になる)・Claude を終えた後に同じ tab で起こし直した
// 失敗したサイドチャット (failed) は数える: 起動が 30 秒を過ぎて tab を閉じる時に閉じ損ねると、後から Claude が立ち上がって残りうる (閉じ損ねたかは記録していない)
const counted = (s: Side) => Object.entries(s).flatMap(([parent, bs]) => bs.filter((b) => b.state !== "gone" || b.alive).map((b) => ({ parent, b })));
// サイドチャットを止めて場所を閉じる。exit = Claude が入力待ちなら /exit を打ってよい。閉じられなければ投げる
const stopBranch = (b: Branch, exit: boolean) => sideOf(b).stop(b, exit, addSideMarks);
// 自動で止めた物 (auto) は、遅れて居なくなっても理由をそれにする。人が別の会話を開いていた時 (mine) は使わない。どちらも rmv が閉じる場所はもう無い
const markGone = (b: Branch, now: { gone: string; mine: boolean }) => { Object.assign(b, { state: "gone", why: (!now.mine && b.auto?.why) || now.gone }, now.mine ? { alive: true } : { lost: true }); delete b.auto; };
const ENDED = "Claude が終わった";
// 1 本を herdr か Rex と照らして状態を直す。false = 記録から外す (stopping の片付けが済んだ)
async function reconcileBranch(b: Branch, s: Side): Promise<boolean> {
  if (!watched(b)) return true;
  const now = await branchNow(b, s);
  if (b.state === "stopping") {
    if (typeof now === "object" && !now.mine && !sideOf(b).leftover) return false; // rmv の作った tab はもう無い: 片付け済み (Rex は、空になった専用の session がまだ残っていることがある)
    if (now === "unknown") return true; // 端末を確かめられない間は番号だけで閉じない
    try { await stopBranch(b, now === "claude"); return false; } catch { return true; }
  }
  if (typeof now === "object") markGone(b, now);
  else if (now === "claude") {
    // Rex のサイドチャットは、立ち上がったのが分かった回には打たない (sideCommand に最初の指示文があると、それが始まる前の一瞬が入力待ちに見える)
    const up = sideOf(b).flushOnly && b.state === "starting";
    b.state = "live";
    if (!up) await flushQueue(b, s);
  }
  else if (now === "shell" && b.state === "live") Object.assign(b, { state: "gone", why: b.auto?.why ?? ENDED });
  else if (now === "shell" && Date.now() - Date.parse(b.made) > SIDE_BOOT_MS) {
    Object.assign(b, { state: "failed", why: `${SIDE_BOOT_MS / 1000} 秒で Claude が立ち上がらなかった` });
    await stopBranch(b, false).catch(() => {});
  }
  return true;
}
// 全部のサイドチャットを照らす (起動時・GET /side のたび)
async function reconcileSide(s: Side) {
  recSnap = null; recOn = true;
  try {
    for (const parent of Object.keys(s)) {
      const keep: Branch[] = [];
      for (const b of s[parent]) if (await reconcileBranch(b, s)) keep.push(b);
      s[parent] = keep;
    }
  } finally { recSnap = null; recOn = false; }
}
// 起動を待っていた文を送る。呼ぶのは reconcileSide の中 (= withSide の中、branchNow で同じサイドチャット・同じ会話と確かめた直後) だけ。
// 先頭から 1 つずつ: sending にして書いてから打ち、打てたら外して書く。PC とスマホが同時に読み直しても withSide の順で 1 回だけ打つ。
// 先頭が sending (打っている途中で落ちた・rmv を起こし直した) なら、届いたか分からないので送らず止まる (後ろも追い越さない)
async function flushQueue(b: Branch, s: Side) {
  while (b.queue?.length) {
    const q = b.queue[0];
    if (q.state === "sending") { q.why ??= "届いたか分からない (打っている途中で止まった)"; return; }
    const p = await sideOf(b).look(b, true);
    if ("draft" in p && (p.sid !== b.sid || p.draft === null)) return; // Rex: 別の会話に替わった・入力欄が読めない (ダイアログが出ている)
    if (p.s !== "claude" || !("idle" in p) || !p.idle) return; // 入力待ちでない (許可・質問のダイアログ・作業中): 次の照らし合わせで
    Object.assign(q, { state: "sending", why: undefined });
    if (b.hand) (b.hand.own ??= []).push(handHash(q.text)); // 列の文は取りやめにしない (handTyped が人の文と見分ける)
    await writeSide(s);
    const t = sideOf(b).target(b);
    // 前に本文を打てて Enter だけ落ちた文 (typed) をもう一度送る時は、欄を読んで決める:
    // 本文と同じ → Enter だけ (打ち直すと同じ文が 2 つ並ぶ) / 空 → 打ち直す / 違う文・読めない → 送らずに止め、人に欄を確かめてもらう (Enter だけだと本文が届かず queue から消えた)。
    // 押すたびに読み直すので、人が欄を消せば空と読めて打ち直す。
    // ponytail: 比べるのは見えている欄の字だけ。長い本文で欄の上が切れた時・Claude Code が貼った文を [Pasted text] に畳んだ時は『違う』と読めて止まる。
    // 画面が読めないままの間は送れない (出口は、サイドチャットの端末で欄を消してから捨てて送り直す。文はそれまで queue に残る)
    let enterOnly = false;
    if (q.typed) {
      const d = await inputText(t);
      enterOnly = d === squash(q.text);
      if (!enterOnly && d !== "") {
        q.why = d === null
          ? "サイドの入力欄が読めないので送っていない。読めるようになったらもう一度送る (読めないままなら、枝の端末で欄を消してから捨てて送り直す)"
          : "サイドの入力欄に本文と違う文があるか、長い本文が畳まれて読めないので送っていない。欄に本文が残っているなら枝の端末で Enter して『捨てる』、違う文なら欄を消して『もう一度送る』";
        await writeSide(s);
        return;
      }
    }
    const r = await submit(t, enterOnly ? "" : q.text);
    if (r.code !== 0) { q.typed = enterOnly || r.typed ? true : undefined; q.why = `届いたか分からない: ${failure(t, r)}`; return; }
    b.queue.shift();
    b.used = new Date().toISOString();
    await writeSide(s);
  }
}
// サイドチャットを起こした後・文を積んだ後・起動時: そのサイドチャットだけを照らし合わせ、queue を流す。withSide の列は 1 回ごとに放す (待つ間に × や読み直しを止めない)。
// 起動中は 500ms ごと。起動中のまま時間切れなら、文を残したまま理由を付けて止める (shell のまま 30 秒の failed が先に来たら、それが理由)。
// 動いているサイドチャット (作業中・許可待ち) は時間で止めず、入力待ちになるまで 2 秒ごとに見る (止めると、入力待ちになっても画面を読み直すまで届かなかった)
// ponytail: 見張りはサイドチャットごとに 1 本。サイドチャットは全部で SIDE_LIMIT 本までなので、herdr を呼ぶのは 1 回にサイドチャットの数ぶんまで
const booting = new Set<string>();
function waitBoot(parent: string, n: number) {
  const k = `${parent}:${n}`;
  if (booting.has(k)) return;
  booting.add(k);
  (async () => {
    const t0 = Date.now();
    for (;;) {
      await warmSide((b, p) => p === parent && b.n === n && watched(b)).catch(() => {});
      const st = await withSide(async (s) => {
        const b = s[parent]?.find((x) => x.n === n);
        if (!b) return "done";
        if (!(await reconcileBranch(b, s))) { s[parent] = s[parent].filter((x) => x !== b); return "done"; }
        if (!b.queue?.length || b.queue[0].state === "sending" || !["starting", "live"].includes(b.state)) return "done";
        if (b.state === "live") return "live";
        // 待つ長さはサイドチャットを起こした時からも数える (× の後に同じ番号で起こしたサイドチャットを、前のサイドチャットの見張りが時間切れにしない)
        if (Date.now() < Math.max(t0, Date.parse(b.made)) + SIDE_BOOT_MS + 15_000) return "starting";
        if (b.queue[0].state === "wait") b.queue[0].why ??= "起動後に入力待ちにならなかった";
        return "done";
      }).catch(() => "done");
      if (st === "done") return;
      await Bun.sleep(st === "live" ? 2000 : 500);
    }
  })().finally(() => booting.delete(k));
}
// ---- Hand off Main の後、元の会話に読まれたらサイドチャットを閉じる (R-203) ----
// 読まれた根拠は元の会話の記録に載る 2 種類の行だけ (handRows)。待ちの行が消えた事 (enqueue・remove・dequeue・popAll) は、端末での取り消しと区別できないので根拠にしない。迷ったら閉じない。時間切れは無い
const handHash = (text: string) => new Bun.CryptoHasher("sha256").update(squash(text.replace(/<\/?pasted_content(?: id="[^"]*")?>/g, ""))).digest("hex");
// 待ち = 送った文が全部打ち終わっていて、一番新しい文が取りやめより後。待ちの印・見張り・閉じる直前の 3 か所がこれを使う
const handWaiting = (b: Branch) => !!b.hand?.want.length && b.hand.want.every((w) => w.ok) && b.hand.want.some((w) => Date.parse(w.t) > (Date.parse(b.hand!.off ?? "") || 0));
const sideAt = (s: Side, k: { parent: string; n: number; made: string }) => s[k.parent]?.find((b) => b.n === k.n && b.made === k.made);
// 打つ直前に控える。控えられない時 (サイドチャットが無い・送り先が元の会話でない・記録のファイルが無い・書けない) は null = 今までどおり残るだけで、送る事は止めない
async function handMark(side: Record<string, unknown>, sid: unknown, text: string): Promise<HandKey | null> {
  const { parent, n, made } = side;
  if (typeof parent !== "string" || !EXT_SID.test(parent) || parent !== sid || typeof n !== "number" || typeof made !== "string") return null;
  return withSide(async (s) => {
    const b = sideAt(s, { parent, n, made });
    if (!b) return null;
    const w = { h: handHash(text), t: new Date().toISOString() };
    if (!b.hand) {
      const at: Hand["at"] = {};
      for await (const f of new Bun.Glob(`*/${parent}.jsonl`).scan({ cwd: PROJECTS })) at[f] = Bun.file(`${PROJECTS}/${f}`).size;
      if (!Object.keys(at).length) return null;
      b.hand = { at, want: [] };
    }
    b.hand.want.push(w);
    delete b.hand.own;
    return { parent, n, made, ...w };
  }).catch(() => null);
}
// 打ち終えた: ok を付けて見張る / 送れなかった: その 1 つを外す。前に送った文が残るなら取りやめる (送れなかった文が画面に残っているので、前の文が読まれても閉じない)
const handDone = (k: HandKey, ok: boolean) => withSide(async (s) => {
  const b = sideAt(s, k), w = b?.hand?.want.find((x) => x.h === k.h && x.t === k.t);
  if (!b?.hand || !w) return;
  if (ok) { w.ok = true; waitHand(k); return; }
  b.hand.want = b.hand.want.filter((x) => x !== w);
  if (b.hand.want.length) b.hand.off = new Date().toISOString();
  else delete b.hand;
}).catch(() => {});
// サイドチャットに新しい文を送る・書き始めた: 自動で閉じるのを取りやめる。文を打つ前に書く (送れなくても戻さない)
async function handOff(b: Branch, s: Side) {
  if (!b.hand) return;
  b.hand.off = new Date().toISOString();
  await writeSide(s);
}
// 文だけの中身なら文、ほかの物 (画像・道具の結果) が混じれば null
const rowText = (c: unknown) => (typeof c === "string" ? c : Array.isArray(c) && c.every((x) => x?.type === "text") ? c.map((x) => x.text).join("") : null);
// 最後の Hand off Main より後に、人がサイドチャットの端末で直に文を送ったか (閉じる直前に見る)。見るのはサイドチャット自身の記録: 待ちに入った行 (enqueue) と、読まれた行 (user・queued_command)。
// 除くのは、中身の無い待ちの行 (ほとんどが自動の物。人の文なら、下の控えか後の user の行で分かる)・自動の知らせ・圧縮の要約・道具の結果と、rmv が queue から打った文 (own) と、Hand off Main より前に待ちに入っていて後で読まれた文 (pend)。見分けられない行は人の文に数える (= 閉じない)。記録が無ければまだ誰も送っていない
// null = まだ分からない: 行は UserPromptSubmit の hook が全部終わってから載るので、hook の控え (state/prompt) があるのに行が無い間は決めない
async function handTyped(b: Branch): Promise<boolean | null> {
  if (!b.sid || !b.hand) return false;
  const last = Math.max(...b.hand.want.map((w) => Date.parse(w.t))), own = [...(b.hand.own ?? [])], pend: string[] = [], rows: { h: string; t: number }[] = [];
  const take = (xs: string[], h: string) => { const i = xs.indexOf(h); return i >= 0 && !!xs.splice(i, 1); };
  for await (const f of new Bun.Glob(`*/${b.sid}.jsonl`).scan({ cwd: PROJECTS })) for (const l of (await Bun.file(`${PROJECTS}/${f}`).text()).split("\n")) {
    let r;
    try { r = JSON.parse(l); } catch { continue; }
    const a = r?.attachment, wait = r?.type === "queue-operation", kind = (r?.origin ?? a?.origin)?.kind;
    if (wait && r.operation === "popAll") pend.length = 0; // 待ちの文を端末の欄へ戻した
    const c = wait && r.operation === "enqueue" ? r.content : r?.type === "user" ? r.message?.content : r?.type === "attachment" && a?.type === "queued_command" ? a.prompt : undefined;
    if (c == null || r.isMeta || r.isSidechain || r.isCompactSummary || kind === "task-notification" || (a && a.commandMode !== "prompt") || (Array.isArray(c) && c.some((x) => x?.type === "tool_result"))) continue;
    const text = rowText(c);
    if (kind !== "human" && /^\s*(<task-notification>|<system-reminder>|\[SYSTEM NOTIFICATION|<agent-message|This session is being continued from a previous conversation)/.test(text ?? "")) continue;
    const h = text === null ? "" : handHash(text), t = Date.parse(r.timestamp), old = t <= last;
    rows.push({ h, t });
    if (wait) { if (!old && !take(own, h)) return true; pend.push(h); }
    else if (!take(pend, h)) {
      if (r.type === "user") pend.length = 0; // 待ちの文は 1 行に束ねて読まれることがある。残すと、後で打った同じ文を前の待ちの文と取り違える
      if (!old && !take(own, h)) return true;
    }
  }
  for (const n of (await readdir(PROMPT).catch(() => [] as string[])).filter((n) => n.endsWith(".json"))) {
    const p = await Bun.file(`${PROMPT}/${n}`).json().catch(() => null);
    if (Date.parse(p?.ts) + 1000 < last) continue; // 最後の Hand off Main より前の控え (1 秒 = 控えの時刻は秒まで)。返事の途中で止めると残り、行と文が合わなければずっと決まらない
    if (p?.session_id === b.sid && p.prompt && !rows.some((r) => r.h === handHash(p.prompt) && r.t >= Date.parse(p.ts) - 2000)) return null; // 2 秒 = 控えの時刻は秒までで、hook が遅れて書く分
  }
  return false;
}
// 記録の at より後ろから、人の文として読まれた行だけを { 文の値, 時刻 } に。書きかけの最後の行・時刻の無い行は使わない。
// 同じ時刻・同じ文の行は 1 つに数える (会話を圧縮すると、前の行が古い時刻のまま後ろに写る)
async function handRows(file: string, at: number) {
  const rows = new Map<string, { h: string; t: number }>();
  for (const l of (await Bun.file(`${PROJECTS}/${file}`).slice(at).text()).split("\n")) {
    let r;
    try { r = JSON.parse(l); } catch { continue; }
    const t = Date.parse(r?.timestamp), a = r?.attachment;
    if (!t || r.isSidechain || r.isMeta) continue;
    const text = r.type === "user" ? rowText(r.message?.content) : r.type === "attachment" && a?.type === "queued_command" && a.commandMode === "prompt" ? rowText(a.prompt) : null;
    if (text !== null) { const h = handHash(text); rows.set(`${t} ${h}`, { h, t }); }
  }
  return [...rows.values()];
}
// 控えた文が全部、どれか 1 つのファイルの中で読まれたか。1 行は 1 回分だけに使う (同じ文を 2 回送ったら 2 行要る)。新しい文から順に、合う行のうち一番新しい物を取る
async function handRead(hand: Hand) {
  for (const [file, at] of Object.entries(hand.at)) {
    const rows: Awaited<ReturnType<typeof handRows>> = await handRows(file, at).catch(() => []);
    if (hand.want.toSorted((x, y) => Date.parse(y.t) - Date.parse(x.t)).every((w) => {
      const i = rows.reduce((best, r, j) => (r.h === w.h && r.t >= Date.parse(w.t) && (best < 0 || r.t > rows[best].t) ? j : best), -1);
      return i >= 0 && rows.splice(i, 1);
    })) return true;
  }
  return false;
}
// 待ちのサイドチャットを 2 秒ごとに見て、読まれたら × と同じ closeBranch で閉じる。1 本に 1 つ。サイドチャットが消えるか待ちでなくなれば終わる (終わりは withSide の中で決める: その間に次の Hand off Main が来ても起こし損ねない)
// ponytail: 記録が伸びるたびに、控えた所から後ろを全部読み直す。上限 = 待つ間に元の会話の記録が伸びた分。重くなったら読んだ所までを覚える
const handWatch = new Map<string, number>(); // 見張っているサイドチャット → 最後に打ち終えた時刻
function waitHand(k: { parent: string; n: number; made: string }) {
  const id = `${k.parent}:${k.n}:${k.made}`;
  const on = handWatch.has(id);
  handWatch.set(id, Date.now());
  if (on) return;
  (async () => {
    let seen = "", read = ""; // seen = 前に読んだ時の控えとファイルの長さ / read = 読まれたと分かった控え (閉じ損ねても、記録が伸びるのを待たずにやり直す)
    for (;; await Bun.sleep(2000)) try {
      const b = sideAt(await readSide(), k);
      if (!b || !handWaiting(b)) {
        if (await withSide(async (s) => { const b = sideAt(s, k); return !(b && handWaiting(b)) && handWatch.delete(id); })) return;
        continue;
      }
      const hand = JSON.stringify(b.hand), now = hand + Object.keys(b.hand!.at).map((f) => Bun.file(`${PROJECTS}/${f}`).size);
      if (read !== hand && seen !== now) { seen = now; if (await handRead(b.hand!)) read = hand; }
      if (read !== hand || Date.now() < handWatch.get(id)! + 1900) continue; // 打ち終えてから約 2 秒は閉じない (送る間に書き足した時の /side/keep が、画面から届くのを待つ)
      await warmSide((b, parent) => parent === k.parent && b.n === k.n);
      await withSide(async (s) => {
        const b = sideAt(s, k);
        if (b && JSON.stringify(b.hand) === read && handWaiting(b) && !b.queue?.length) await closeBranch(b, s, k.parent, true);
      });
    } catch (e) { console.error(`サイドチャットの見張りに失敗: ${e}`); }
  })();
}
// /history の行に付ける印: 記録がサイドチャットのものか (分かったサイドチャットの sid = side-sids.txt と記録に残るサイドチャットの sid、または動いているサイドチャットの pane から来た記録)。
// Rex のサイドチャットは block で見分ける (止まったサイドチャットも。block の ID は使い回されない)。pane で見分けるのは starting・live・stopping のサイドチャットだけ。止まったサイドチャット (gone・failed) の pane 番号は、herdr を起こし直すとほかの会話が使う
async function sideMarks(): Promise<(r: Record<string, unknown> | null) => boolean> {
  const bs = Object.values(await readSide()).flat();
  const sids = new Set([...(await Bun.file(SIDE_SIDS).text().catch(() => "")).split("\n"), ...bs.flatMap((b) => [b.sid, sideOf(b).markOf?.(b)])].filter((x): x is string => !!x));
  const live = bs.filter((b) => ["starting", "live", "stopping"].includes(b.state));
  return (r) => !!r && ((typeof r.session_id === "string" && sids.has(r.session_id)) || SIDE_PARTS.some((p) => sids.has(p.recMark?.(r) ?? "")) || live.some((b) => sideOf(b).from(b, r)));
}
// 元の会話の行 (name) → 親 = その行の今の session_id と、その場所 (herdr の pane か Rex の block)。サイドチャットの行・どちらでもない行は null
async function sideParent(name: unknown) {
  if (typeof name !== "string" || !NAME.test(name)) return null;
  const { items, curSid, askSid } = await historyItems();
  const e = items.find((x) => x.name === name && !x.agent);
  if (!e || e.side) return null;
  const sid = curSid.get(e.session) ?? askSid.get(e.session) ?? e.sid;
  const meta = await metaOf(e.name);
  const home = meta ? sideHome(meta) : null; // 元の会話の場所の部品 (side) と、起こす時に渡す場所 (at)
  if (!sid || !EXT_SID.test(sid) || !home) return null;
  const label = (x: { repo: string; topic?: string; head?: string }) => [x.repo, x.topic || x.head].filter(Boolean).join(" · ").slice(0, 24); // 上限の一覧に出す親の会話の名前
  const names = new Map<string, string>();
  for (const x of items) if (x.sid && !x.side && !names.has(x.sid)) names.set(x.sid, label(x));
  return { sid, ...home, live: e.live, row: e, items, names };
}
// サイドチャットのやりとり (新しい 10 件) と、聞いている返事の頭。body が null = 本文が読めない
type Items = Awaited<ReturnType<typeof historyItems>>["items"];
type Talk = { msgs: { name: string; ts: string | null; prompt: string | null; body: string | null }[]; replyHead: string };
async function sideTalk(b: Branch, items: Items): Promise<Talk> {
  const rows = b.sid ? items.filter((x) => x.sid === b.sid && !x.name.startsWith("asking-")).slice(0, 10).reverse() : [];
  // sideCommand に書いた起動の指示文は吹き出しにしない (サイドチャットの最初の依頼として記録に残る)
  const msgs = await Promise.all(rows.map(async (x) => ({ name: x.name, ts: x.ts, prompt: x.prompt && SIDE_CMD.includes(x.prompt) ? null : x.prompt, body: await Bun.file(`${HIST}/${x.name}`).text().then((t) => splitTopic(t).body, () => null) })));
  return { msgs, replyHead: items.find((x) => x.name === b.reply)?.head ?? "" };
}
// GET /side?name=<元の会話の行>: その親のサイドチャット (返事つき)・上限・上限に数えるサイドチャットの一覧 (全部の会話)・親が herdr で動いているか (herdr)・親が Rex の会話か (rex)
async function sideGet(name: string | null): Promise<Response> {
  const p = await sideParent(name);
  const up = p ? await p.side.down(p.at).then((why) => !why, () => false) : false;
  await warmSide(watched);
  return withSide(async (s) => {
    await reconcileSide(s);
    const mine = p ? s[p.sid] ?? [] : [];
    const branches = await Promise.all(mine.map(async (b) => {
      const now = await sideTalk(b, p!.items);
      // 自動で止めたサイドチャットは、記録が切り詰められても読めるように、写しの方が古くなければ写しを出す
      const kept: Talk | null = b.state === "gone" && b.ownSid ? await Bun.file(keptFile(b.ownSid)).json().catch(() => null) : null, last = (t: Talk) => Date.parse(t.msgs.at(-1)?.ts ?? "") || 0;
      const talk = kept && last(kept) >= last(now) ? kept : now, msgs = talk.msgs.map((m) => ({ ...m, body: m.body ?? "" }));
      // to = Hand off Main の送り先の行。聞いていた返事の行が記録から落ちていれば、同じ元の会話の一番新しい返事
      const to = b.reply && !p!.items.some((x) => x.name === b.reply) ? p!.items.find((x) => x.sid === p!.sid && !x.side && !x.agent && !x.name.startsWith("asking-"))?.name : null;
      const queue = (b.queue ?? []).map((q) => ({ id: q.id, text: q.text.slice(0, 2000), state: q.state, why: q.why ?? null }));
      return { n: b.n, nth: b.nth ?? 1, state: b.state, why: b.why ?? null, sid: b.sid, reply: b.reply ?? null, to: to ?? b.reply ?? null, replyTs: b.replyTs ?? null, made: b.made, hand: handWaiting(b) || undefined, replyHead: talk.replyHead || now.replyHead, queue, msgs };
    }));
    const all = counted(s).map(({ parent, b }) => ({ parent, parentName: p?.names.get(parent) ?? parent.slice(0, 8), n: b.n, nth: b.nth ?? 1, state: b.state, made: b.made, ts: b.replyTs ?? b.made }));
    // canOpen = 表示中の行から新しくサイドチャットを起こせる (herdr か Rex の元の会話で、今の会話の確定した返事)。Rex は動いているかを見ない: 押した時に sideAsk が理由を返す
    return Response.json({ parent: p?.sid ?? null, ...{ herdr: false, rex: false, ...(p && { [p.side.key]: up }) }, canOpen: !!p && up && canAsk(p), limit: SIDE_LIMIT, branches: branches.sort((a, b) => a.n - b.n), all }, { headers: { "cache-control": "no-store" } });
  });
}
const sideBody = async (req: Request) => (ORIGINS.has(req.headers.get("origin") ?? "") ? (await req.json().catch(() => null)) ?? {} : null);
const sideText = (body: Record<string, unknown>) => { const t = typeof body.text === "string" ? body.text : ""; return t.trim() && t.length <= 100000 ? t : null; };
// 新しくサイドチャットを起こしてよい行: 今の会話の、ts のある確定した返事 (仮の asking 行は外す)
const canAsk = (p: NonNullable<Awaited<ReturnType<typeof sideParent>>>) => p.live && !!p.row.ts && !p.row.name.startsWith("asking-");
const queueText = (b: Branch, text: string) => (b.queue ??= []).push({ id: crypto.randomUUID().slice(0, 8), text, state: "wait" });
// POST /side/ask {name, text?}: name の返事について聞く。同じ返事のサイドチャットがあっても、押すたびに親 (name の行の今の会話) から新しく 1 本起こす。
// text は queue に積み、起動を待って送る (waitBoot)。返すのは {n, state, queued}。
// POST /side/open {name} (＋) は text の無い /side/ask (空の新しいサイドチャット)。
// 二重押しは server では止めない: 画面が押した 1 回の返事が出るまで次を受けない (ui/redpen.js の askSide の askingPins と ＋ の sideOpening)。
// 新しく開けない行 (/clear の前の返事・確定していない行) は 409。続きはそのサイドチャットタブのサイド入力欄から送る (/side/send)
async function sideAsk(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  const text = body.text === undefined ? "" : sideText(body);
  if (text === null) return new Response("text must be 1..100000 chars", { status: 400 });
  const p = await sideParent(body.name);
  if (!p) return new Response("herdr か Rex で動いている本筋の会話でない", { status: 409 });
  // 上限に届いている時は、断る前に全部のサイドチャットを照らす (最後に照らした後に止まったサイドチャットを数えたまま、空きがあるのに断らない)
  const full = counted(await readSide()).length >= SIDE_LIMIT;
  // Rex には列に入る前に聞いておく (固まっていると 2 秒かかる)
  const [from] = await Promise.all([(canAsk(p) && p.side.pre?.(p.at, p.sid)) || null, full ? warmSide(watched) : null]);
  return withSide(async (s) => {
    if (full) await reconcileSide(s);
    const mine = (s[p.sid] ??= []);
    if (!canAsk(p)) return new Response("herdr か Rex で動いている本筋の会話の返事でない", { status: 409 });
    if (counted(s).length >= SIDE_LIMIT) return new Response(SIDE_FULL, { status: 409, headers: { "x-rmv-side-limit": String(SIDE_LIMIT) } }); // 画面はこのヘッダで、ほかの理由と見分けて一覧を添える
    if (from && "why" in from) return new Response(from.why, { status: 409 }); // 番号を取る前に。herdr へ代わりに開かない
    const down = await p.side.down(p.at);
    if (down) return new Response(down, { status: 409 }); // 番号を取る前に
    let n = 1;
    while (mine.some((x) => x.n === n)) n++;
    // nth = 記録に残る同じ返事のサイドチャット (止まった・失敗した物も × まで数える) の最大 + 1。全部消えた後はまた 1
    const nth = Math.max(0, ...mine.filter((x) => x.reply === p.row.name).map((x) => x.nth ?? 1)) + 1;
    const b: Branch = { n, nth, pane: "", socket: p.at.sock, tab: "", sid: null, state: "starting", made: new Date().toISOString(), reply: p.row.name, replyTs: p.row.ts ?? undefined, ...p.side.seed(p.at) };
    if (text) queueText(b, text);
    mine.push(b);
    await writeSide(s); // 起こす前に番号を取っておく
    // tab を作ったらすぐ pane・tab・端末を書く (Claude を打つ途中で rmv が落ちても、起き直した照らし合わせと × がその tab を見つけて閉じられる)
    const cmd = SIDE_CMD.replaceAll("{session}", p.sid);
    try {
      await p.side.start(b, p.at, from as { cwd: string } | null, cmd, Object.values(s).flat(), sideCtx(s));
    }
    catch (e) { Object.assign(b, { state: "failed", why: e instanceof Error ? e.message : String(e) }); }
    if (b.state === "starting" && text) waitBoot(p.sid, n);
    return Response.json({ parent: p.sid, n, made: b.made, state: b.state, why: b.why ?? null, queued: !!text && b.state === "starting" }); // made: 画面が送った文をサイドチャット 1 本ごとに控える鍵 (番号は閉じると使い直す)
  });
}
// 動いている (はずの) サイドチャットへ text を渡す (/side/send)。起動中・queue に文が残っている (追い越さない) → queue に積む。それ以外はすぐ打つ (idle は見ない)。
// Rex のサイドチャットはいつも queue に積み、打つのは flushQueue だけにする (入力待ちならすぐ打たれる)。作業中に打つと、本文と Enter の間に許可のダイアログが出た時に Enter が『はい』になる
async function sideDeliver(b: Branch, s: Side, parent: string, text: string): Promise<Response> {
  b.used = new Date().toISOString();
  await handOff(b, s);
  if (b.state !== "starting" && b.state !== "live") return new Response(b.why ?? "止まった枝", { status: 409 });
  const side = sideOf(b);
  const now = await branchNow(b, s);
  if (typeof now === "object") { markGone(b, now); return new Response(now.gone, { status: 409 }); }
  if (now === "unknown") return new Response(`${side.label} に聞けない`, { status: 409 });
  // 終わったサイドチャットは gone と書いてから断る (照らし合わせと同じ形)
  if (now === "shell" && b.state === "live") { Object.assign(b, { state: "gone", why: b.auto?.why ?? ENDED }); return new Response(b.why, { status: 409 }); }
  if (now === "claude" && !side.flushOnly) b.state = "live"; // Rex は reconcileBranch が、立ち上がった回には打たないために変える
  if (side.flushOnly || b.state === "starting" || b.queue?.length) {
    queueText(b, text);
    waitBoot(parent, b.n);
    return Response.json({ ok: true, parent, n: b.n, made: b.made, state: b.state, queued: true });
  }
  const t = side.target(b), r = await submit(t, text);
  return r.code === 0 ? Response.json({ ok: true, parent, n: b.n, made: b.made, state: b.state, queued: false }) : new Response(failure(t, r), { status: 502 });
}
// 記録の (parent, n) を引く。無ければ理由の Response
const findBranch = (s: Side, body: Record<string, unknown>) => {
  const b = typeof body.parent === "string" ? s[body.parent]?.find((x) => x.n === body.n) : undefined;
  return b ?? new Response("その枝は記録に無い", { status: 409 });
};
// POST /side/send {parent, n, made?, text}: サイドチャットの pane へ送る。made がサイドチャットと違えば 409。動いているサイドチャットにはすぐ打つ (idle は見ない)。起動中・queue に文が残っている間は queue に積む (今も同じサイドチャットが居る時だけ)
async function sideSend(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  const text = sideText(body);
  if (text === null) return new Response("text must be 1..100000 chars", { status: 400 });
  await warmSide((b, parent) => parent === body.parent && b.n === body.n);
  return withSide(async (s) => {
    const b = findBranch(s, body);
    if (b instanceof Response) return b;
    // made (サイドチャットを作った時刻) を付けて来た時は、同じ番号でも作り直したサイドチャットなら送らない (古い画面の青行メモが、閉じて開き直した別のサイドチャットへ行かないように)。無い体は今のまま
    if (typeof body.made === "string" && body.made !== b.made) return new Response("その枝は閉じて開き直された", { status: 409 });
    return sideDeliver(b, s, body.parent as string, text);
  });
}
// POST /side/queue {parent, n, id, act: "retry" | "drop"}: 届いたか分からない文 (sending) を人が決める。retry = もう一度送る (wait に戻す) / drop = 送らずに捨てる
async function sideQueueAct(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  return withSide(async (s) => {
    const b = findBranch(s, body);
    if (b instanceof Response) return b;
    const i = b.queue?.findIndex((q) => q.id === body.id) ?? -1;
    if (i < 0) return new Response("その文は queue に無い", { status: 409 });
    if (body.act === "drop") b.queue!.splice(i, 1);
    else if (body.act === "retry") { await handOff(b, s); Object.assign(b.queue![i], { state: "wait", why: undefined }); }
    else return new Response("act must be retry | drop", { status: 400 });
    if (b.queue!.length) waitBoot(body.parent as string, b.n);
    return Response.json({ ok: true });
  });
}
// POST /side/close {parent, n, made}: そのサイドチャットを止める (サイドチャットタブの ×)。Rex のサイドチャットは、block がもう無くても空になった専用の session を片付けてから消す。rmv の作った tab が残っていれば閉じる。pane がもう rmv の作った tab でなければ何も送らず閉じず記録だけ消す
async function sideClose(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  const made = body.made;
  if (typeof made !== "string" || !made) return new Response("その枝は閉じて開き直された", { status: 409 });
  await warmSide((b, parent) => parent === body.parent && b.n === body.n && b.made === made); // herdr のサイドチャットの × では何も聞かない
  return withSide(async (s) => {
    const b = findBranch(s, body);
    if (b instanceof Response) return b;
    if (made !== b.made) return new Response("その枝は閉じて開き直された", { status: 409 });
    return closeBranch(b, s, body.parent as string);
  });
}
// サイドチャットを止めて記録から消す。× (sideClose) と、Hand off Main が読まれた後 (waitHand、auto) の両方がここを通る
async function closeBranch(b: Branch, s: Side, parent: string, auto = false): Promise<Response> {
  const drop = async () => { s[parent] = s[parent].filter((x) => x !== b); if (b.ownSid) await unlink(keptFile(b.ownSid)).catch(() => {}); return Response.json({ ok: true }); };
  const side = sideOf(b);
  if (b.lost && !side.leftover) return drop();
  const exit = watched(b); // /exit を打ってよいのは動いているはずのサイドチャットだけ (failed・gone には何も送らない)
  const now = await branchNow(b, s);
  if (typeof now === "object" && !now.mine && !side.leftover) return drop();
  if (now === "unknown") return new Response(`${side.label} に聞けない`, { status: 502 });
  if (auto && typeof now === "object" && now.mine) return new Response(now.gone, { status: 409 }); // 人がその端末で別の会話を開いている: 押していないのに止めない
  if (auto) {
    if (now === "claude" && (await inputText(side.target(b))) !== "") return new Response("サイドの入力欄に書きかけがあるか、読めない", { status: 409 });
    const typed = await handTyped(b); // 欄の後に見る (欄の書きかけを送ると、欄から記録へ移る)
    if (typed) await handOff(b, s);
    if (typed !== false) return new Response("サイドの端末で新しい文が送られたか、まだ分からない", { status: 409 });
  }
  b.state = "stopping";
  await writeSide(s);
  try { await stopBranch(b, exit && now === "claude"); return drop(); }
  catch (e) { return new Response(e instanceof Error ? e.message : String(e), { status: 502 }); }
}
// POST /side/keep {parent, n, made}: 待ちのサイドチャットに書き始めた・中に焦点が入った。自動で閉じるのを取りやめる
async function sideKeep(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  return withSide(async (s) => {
    const b = findBranch(s, body);
    if (b instanceof Response) return b;
    if (body.made !== b.made) return new Response("その枝は閉じて開き直された", { status: 409 });
    await handOff(b, s);
    return Response.json({ ok: true });
  });
}
// POST /side/used {parent, n, made}: サイドチャットタブを押した・サイドチャットの中を押した・字を打った。自動で止めるまでの時間を数え直す (/side/keep とは別: 待ちは取りやめない)
async function sideUsed(req: Request): Promise<Response> {
  const body = await sideBody(req);
  if (!body) return new Response("forbidden origin", { status: 403 });
  return withSide(async (s) => {
    const b = findBranch(s, body);
    if (b instanceof Response) return b;
    if (body.made !== b.made) return new Response("その枝は閉じて開き直された", { status: 409 });
    b.used = new Date().toISOString();
    return Response.json({ ok: true });
  });
}
// ---- 消し忘れたサイドチャットを自動で止める (R-204) ----
// 止めるのは『6 時間触っていない物』と『元の会話が居なくなった物』だけ。1 分ごとに見て、10 回続けて見えた時に、止める直前の見直し (stopWhy) を全部通った物だけ止める。
// 止め損ねは次の回でよいが、使っている会話は止めない: 読めない・聞けない・知らない値は全部『止めない』。Claude が居なくなったのを見るまで場所を閉じない (× の sideStop・rexSideStop は /exit が効かなくても閉じるので、/exit は任せない)
const IDLE_WHY = `${SIDE_IDLE_MS % 3600_000 ? `${SIDE_IDLE_MS / 60_000} 分` : `${SIDE_IDLE_MS / 3600_000} 時間`}使っていないので止めた`, PARENT_WHY = "元の会話が終わったので止めた";
const keptFile = (ownSid: string) => `${SIDE_KEPT}/${ownSid}.json`;
type Looks = { idle: number; gone: number }; // 続けて見えた回数 (6 時間・元の会話)
let looks = new Map<string, Looks>(); // 枝ごと。メモリだけなので、rmv を起こし直すと 0 から
const lookKey = (parent: string, b: Branch) => `${parent}:${b.n}:${b.made}`;
// 最後に触ってからの長さ。時刻が読めなければ NaN (どの比べも通らない)
const quietFor = (b: Branch, since: number) => Date.now() - Math.max(Date.parse(b.used ?? b.made), since);
// 今すぐ止めてよいか (withSide の中で、止める直前に全部読み直す)。よければ理由と Claude の pid、1 つでも欠ければ null
async function stopWhy(b: Branch, s: Side, parent: string, due: Looks): Promise<Branch["auto"] | null> {
  if (b.state !== "live" || b.queue?.length || !b.ownSid) return null;
  const side = sideOf(b), c = await side.claude(b, true); // fresh: 列の中でも聞き直す
  if (!c?.idle || c.sid !== b.ownSid || (b.sid && b.sid !== c.sid)) return null;
  if ((await branchNow(b, s)) !== "claude") return null;
  if (side.calm && !(await side.calm(b))) return null;
  const quiet = quietFor(b, c.since);
  // Hand off Main を打っている途中・読まれるのを待っている間は、6 時間では止めない (元の会話が居なければ、もう読まれないので止める)
  const why = due.idle >= 10 && quiet >= SIDE_IDLE_MS && !handWaiting(b) && !b.hand?.want.some((w) => !w.ok) ? IDLE_WHY
    : due.gone >= 10 && quiet >= SIDE_LOOK_MS * 10 && (await side.parentSeen(parent, b.up)).s === "gone" && (await side.elsewhere()) === false ? PARENT_WHY : null;
  return why && (await inputText(side.target(b))) === "" ? { why, pid: c.pid } : null;
}
// やりとりを写す (state/history は新しい 200 件だけなので、止めた後に読めなくなる)。本文が 1 つでも読めなければ写さず false
async function keepTalk(b: Branch, items: Items): Promise<boolean> {
  const t = await sideTalk(b, items);
  if (t.msgs.some((m) => m.body === null)) return false;
  await Bun.write(`${keptFile(b.ownSid!)}.tmp`, JSON.stringify(t));
  await rename(`${keptFile(b.ownSid!)}.tmp`, keptFile(b.ownSid!));
  return true;
}
// 見直し → 写す → もう一度見直し → /exit → 居なくなったのを見てから閉じる。stopping は通さない (照らし合わせが記録ごと消す)。居なくならなければ live のまま何も閉じない
async function autoStop(b: Branch, s: Side, parent: string, due: Looks, items: Items) {
  if (!(await stopWhy(b, s, parent, due)) || !(await keepTalk(b, items))) return;
  const auto = await stopWhy(b, s, parent, due);
  if (!auto) return;
  b.auto = auto;
  b.sid ??= b.ownSid!;
  await addSideMarks([b.ownSid!]); // 1 度も送っていないサイドチャットの記録も、× の後まで一覧に出さない
  if (handWaiting(b)) await handOff(b, s); // 元の会話が居ない時だけここに来る。もう読まれないので待ちを終える
  await writeSide(s);
  looks.delete(lookKey(parent, b)); // 効かなかった時に毎回打ち続けない (また 10 回見てから)
  const side = sideOf(b);
  await submit(side.target(b), "/exit"); // 戻り値は見ない: 効いたかは pid で決める
  const ended = async () => !side.pidAlive(auto.pid) && !["claude", "unknown"].includes((await side.look(b, true)).s);
  for (const until = Date.now() + 5000; !(await ended()); await Bun.sleep(200)) if (Date.now() > until) return;
  Object.assign(b, { state: "gone", why: auto.why });
  await autoClose(b);
}
// 自動で止めたサイドチャットの場所を閉じる。/exit を打った Claude が終わっていて、herdr なら tab に pane が 1 つで前面が空の shell の時だけ。閉じられなければ auto を残し、次の回にやり直す
async function autoClose(b: Branch) {
  const side = sideOf(b);
  if (side.pidAlive(b.auto!.pid)) return;
  const p = await side.look(b, true);
  if (p.s === "claude" || p.s === "unknown") return;
  const close = await side.vacate(b, p.s);
  if (close === null) return;
  try { if (close) await stopBranch(b, false); } catch { return; }
  b.lost = true;
  delete b.auto;
}
// 1 回ぶん。動いているサイドチャットも閉じ残しも無ければ、端末にも記録にも聞かない
async function sideLook() {
  if (!Object.values(await readSide()).flat().some((b) => b.state === "starting" || b.state === "live" || b.auto)) { looks.clear(); return; }
  await warmSide(watched);
  const todo = await withSide(async (s) => {
    await reconcileSide(s);
    const next = new Map<string, Looks>(), todo: { parent: string; n: number; made: string; due: Looks }[] = [];
    for (const [parent, bs] of Object.entries(s)) for (const b of bs) {
      const due = { idle: 0, gone: 0 }, at = { parent, n: b.n, made: b.made, due };
      if (b.state === "gone" && b.auto) todo.push(at);
      if (b.state !== "live") continue;
      if (b.auto && (sideOf(b).pidAlive(b.auto.pid) || (await branchNow(b, s)) === "claude")) delete b.auto; // /exit が効かずに動いたまま (端末に聞けない間は残す)
      const was = looks.get(lookKey(parent, b)), up = await sideOf(b).parentSeen(parent, b.up);
      if (up.s === "here") b.up = up.pid;
      if (up.s === "gone") due.gone = (was?.gone ?? 0) + 1;
      // pid の記録を聞くのは、rmv で触ってから 6 時間たった物だけ
      if (quietFor(b, 0) >= SIDE_IDLE_MS && quietFor(b, (await sideOf(b).claude(b, false))?.since ?? NaN) >= SIDE_IDLE_MS) due.idle = (was?.idle ?? 0) + 1;
      next.set(lookKey(parent, b), due);
      if (due.idle >= 10 || due.gone >= 10) todo.push(at);
    }
    looks = next;
    return todo;
  });
  if (!todo.length) return;
  const { items } = await historyItems(); // 列の外で読む (Orca が固まっても × と送信を止めない)
  // 1 本ずつ列に入る: /exit を待つ間に、ほかのサイドチャットの × と送信を何本ぶんも待たせない
  for (const k of todo) await withSide(async (s) => {
    const b = sideAt(s, k);
    if (b?.state === "gone" && b.auto) await autoClose(b);
    else if (b) await autoStop(b, s, k.parent, k.due, items);
  });
}
// server が動いている間ずっと回す (始め直す所を作らない)。前の回から 2 分以上余計に空いた = Mac が眠っていた時と、1 回が途中で失敗した時は、数えを 0 に戻す
async function sideWatch() {
  for (let t = Date.now(); ; ) {
    await Bun.sleep(SIDE_LOOK_MS);
    if (Date.now() - t > SIDE_LOOK_MS + 120_000) looks.clear();
    t = Date.now();
    try { await sideLook(); } catch (e) { looks.clear(); console.error(`サイドチャットの見回りに失敗: ${e}`); }
  }
}
// 自動で止めた時の写しのうち、どの枝の物でもない物を消す (枝が closeBranch を通らずに記録から消えた分)
async function sweepKept(s: Side) {
  const used = new Set(Object.values(s).flat().map((b) => `${b.ownSid}.json`));
  for (const n of await readdir(SIDE_KEPT).catch(() => [] as string[])) if (!used.has(n)) await unlink(`${SIDE_KEPT}/${n}`).catch(() => {});
}
// rmv を起動し直した後の照らし合わせ。queue の残るサイドチャットと、Hand off Main が読まれるのを待つサイドチャットは見張りを始める (sending の残りは届いたか分からないので送らない)
warmSide(watched).then(() => withSide(async (s) => { await reconcileSide(s); for (const [parent, bs] of Object.entries(s)) for (const b of bs) { if (b.queue?.length) waitBoot(parent, b.n); if (handWaiting(b)) waitHand({ parent, n: b.n, made: b.made }); } await sweepKept(s); })).catch((e) => console.error(`side.json の照らし合わせに失敗: ${e}`));
sideWatch();

// 起動し直す前に送信を切らないための数え: 処理中の POST の本数と、終了を決めたか (決めた後は新しい POST を受けない)
let posts = 0, leaving = false;
// 画面の部品 (ui/ 直下のこの形の名前だけ)。名前の並びは持たない: 部品を足しても server を直さずに配れる
const UI_PART = /^[a-z0-9-]+\.(css|js|mjs)$/;
const UI_TYPE: Record<string, string> = { css: "text/css; charset=utf-8", js: "text/javascript; charset=utf-8", mjs: "text/javascript; charset=utf-8" };
// 画面の版 = index.html と部品の更新時刻の最大。頼まれるたびに ui/ を読み、在るファイルだけ比べる (無いファイルの lastModified は巨大な数を返す)
const pageVersion = async () => {
  const parts = (await readdir(`${DIR}/ui`, { withFileTypes: true }).catch(() => [])).filter((e) => e.isFile() && UI_PART.test(e.name));
  return Math.max(Bun.file(`${DIR}/index.html`).lastModified, ...parts.map((e) => Bun.file(`${DIR}/ui/${e.name}`).lastModified));
};

type Handler = (req: Request, server: Bun.Server<undefined>) => Promise<Response>;
const countPosts = (handle: Handler): Handler => async (req, server) => {
  if (req.method !== "POST") return handle(req, server);
  if (leaving) return new Response("restarting", { status: 503 });
  posts++;
  try { return await handle(req, server); } finally { posts--; }
};

// dir の一覧に、同じ字の名前の普通のファイルとして在るか。symlink (ファイルでもフォルダそのものでも) の先は辿らず、Mac で大文字小文字だけ違う名前も通さない
const listedFile = async (dir: string, name: string) =>
  !(await lstat(dir).catch(() => null))?.isSymbolicLink() && (await readdir(dir, { withFileTypes: true }).catch(() => [])).some((e) => e.isFile() && e.name === name);

Bun.serve({
  hostname: "127.0.0.1",
  port: PORT,
  fetch: countPosts(async (req, server) => {
    const { pathname, searchParams } = new URL(req.url);
    // DNS rebinding 対策: 他サイトが自分のドメインを 127.0.0.1 に向けても Host が違うので読ませない
    if (!HOSTS.has(req.headers.get("host") ?? "")) return new Response("forbidden host", { status: 403 });
    const index = Bun.file(`${DIR}/index.html`);
    if (pathname === "/") return new Response(MAC ? index : (await index.text()).replace("<html ", "<html data-linux "), { headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } }); // no-store: ブラウザが古い index.html を使い回さない
    // 部品。形が合わない名前・ui/ の外 (.. は URL が畳んだ後で ui/ に残らない) は 404。
    // ui/ の一覧に同じ字の名前の普通のファイルとして在る時だけ返す: symlink は先 (ui/ の外) を辿らず、Mac で大文字小文字だけ違う名前も通さない (listedFile)
    const ui = pathname.match(/^\/ui\/([^/]+)$/);
    if (ui) {
      const f = Bun.file(`${DIR}/ui/${ui[1]}`);
      return UI_PART.test(ui[1]) && (await listedFile(`${DIR}/ui`, ui[1])) ? new Response(f, { headers: { "content-type": UI_TYPE[ui[1].split(".").pop()!], "cache-control": "no-store" } }) : new Response("not found", { status: 404 });
    }
    if (pathname === "/favicon.png") return new Response(Bun.file(`${DIR}/docs/favicon.png`), { headers: { "content-type": "image/png", "cache-control": "max-age=86400" } });
    if (pathname === "/font/mono") { // スマホには HackGen Console が無いので Mac のを配る。10MB あるので長く cache
      const f = Bun.file(MONO_FONT);
      return (await f.exists()) ? new Response(f, { headers: { "content-type": "font/ttf", "cache-control": "public, max-age=2592000" } }) : new Response("not found", { status: 404 });
    }
    if (pathname === "/fragment") {
      const f = Bun.file(FRAGMENT);
      if (!(await f.exists())) return new Response("", { headers: TEXT });
      return new Response(splitTopic(await f.text()).body, { headers: { ...TEXT, "last-modified": new Date(f.lastModified).toUTCString() } });
    }
    if (pathname === "/history") {
      const r = await history(searchParams.get("repo"), req.headers.has("x-rmv-notices"), req.headers.get("x-rmv-order") === "pane", listSeen(req)); // 知らせの行を分けて扱える viewer だけが付ける (古い画面や他の道具の一覧に混ぜない)
      r.headers.set("x-rmv-page", String(await pageVersion())); // 開きっぱなしの viewer が新しい index.html・部品に気づくための版
      if (BACK_LOG) r.headers.set("x-rmv-back-log", await changelogVersion()); // 画面に『戻るの記録を送ってよい』と版を伝える
      return r;
    }
    if (pathname === "/sessions") return sessions();
    // 外部ツールの口: Origin が RMV_EXT_ORIGINS に無ければ (未設定なら全部) 本文を読む前に 403
    if (pathname.startsWith("/ext/")) {
      const origin = req.headers.get("origin") ?? "";
      if (!EXT_ORIGINS.has(origin)) return new Response("forbidden origin", { status: 403 });
      // Firefox は拡張の fetch にも CORS をかける (2026-10-30 Zen で実測: 200 でも本文を捨てる)。許可した origin にだけ返し、JSON の事前確認に答える
      const cors = { "access-control-allow-origin": origin, vary: "Origin" };
      if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: { ...cors, "access-control-allow-methods": "POST", "access-control-allow-headers": "content-type", "access-control-max-age": "600" } });
      const r = pathname === "/ext/deliver" && req.method === "POST" ? await extDeliver(req) : new Response("not found", { status: 404 });
      const headers = new Headers(r.headers);
      for (const [k, v] of Object.entries(cors)) headers.set(k, v);
      return new Response(r.body, { status: r.status, statusText: r.statusText, headers });
    }
    // 相手が持つ口 (汎用の相手の返事 POST /peer/<名前>/reply・知らせの開いた印 POST /notice/seen)。確かめ (合言葉・Origin) は相手の部品の中
    const routed = await peerRoute(req, pathname);
    if (routed) return routed;
    if (pathname === "/send" && req.method === "POST") return send(req, {
      extendCodexTimeout: () => server.timeout(req, CODEX_QUEUE_TIMEOUT / 1000 + 5), // CLI の打ち切りを待って 504 を返せるようにする
    });
    if (pathname === "/dbg" && req.method === "POST") return dbg(req);
    if (pathname === "/switch" && req.method === "POST") return switchTo(req);
    if (pathname === "/approve" && req.method === "POST") return approve(req);
    { const r = await placeRoute(req, pathname); if (r) return r; } // 場所の部品の口 (POST /approve-worker = Orca の作業役の許可。place-orca.ts)
    if (pathname === "/paste" && req.method === "POST") return paste(req);
    if (pathname === "/open" && req.method === "POST") return open(req);
    if (pathname === "/new" && req.method === "POST") return newSession(req);
    if (pathname === "/side") return sideGet(searchParams.get("name"));
    if ((pathname === "/side/open" || pathname === "/side/ask") && req.method === "POST") return sideAsk(req);
    if (pathname === "/side/send" && req.method === "POST") return sideSend(req);
    if (pathname === "/side/queue" && req.method === "POST") return sideQueueAct(req);
    if (pathname === "/side/keep" && req.method === "POST") return sideKeep(req);
    if (pathname === "/side/used" && req.method === "POST") return sideUsed(req);
    if (pathname === "/side/close" && req.method === "POST") return sideClose(req);
    if (pathname === "/worktrees") return worktrees();
    if (pathname === "/speak" && req.method === "POST") return speak(req);
    if (pathname === "/media") return media(searchParams.get("name"));
    if (pathname === "/now") return now(searchParams.get("name"));
    if (pathname === "/skills") return skills(searchParams.get("cwd"));
    if (pathname === "/keys" && req.method === "POST") return saveKeys(req);
    if (pathname === "/keys") {
      if (CONFIG.keys) return Response.json(CONFIG.keys, { headers: { "X-Rmv-Keys": "config" } });
      const f = Bun.file(keysFile);
      return (await f.exists()) ? new Response(f, { headers: { "content-type": "application/json" } }) : Response.json({});
    }
    if (pathname === "/file") return file(searchParams.get("p"), searchParams.get("thumb") === "1", searchParams.get("player") === "1");
    const m = pathname.match(/^\/history\/(.+)$/);
    if (m && NAME.test(m[1])) {
      // 記録の無い行 (Codex の pane・知らせ・窓口役の Bot の仮の行) の本文は、その相手の部品が作る。本文の中のパスは今どおり控える (落とすと本文の絵・リンクが /file で 404)
      const r = await peerOfName(m[1])?.body?.(m[1], req);
      if (r) { if (r.ok) await keepShown(await r.clone().text()); return r; }
      if (m[1].startsWith("asking-")) { // 返事ゼロの仮 entry: 本文は依頼文そのもの
        const p = (await listedFile(PROMPT, `${m[1].slice(7, -3)}.json`)) ? await Bun.file(`${PROMPT}/${m[1].slice(7, -3)}.json`).json().catch(() => null) : null;
        return typeof p?.prompt === "string" ? new Response(p.waiting === true ? "(待機中: 最初の依頼を待っています)" : `(返事待ち)\n\n${p.prompt}`, { headers: TEXT }) : new Response("not found", { status: 404 });
      }
      const f = Bun.file(`${HIST}/${m[1]}`);
      return (await listedFile(HIST, m[1])) ? new Response(splitTopic(await f.text()).body, { headers: TEXT }) : new Response("not found", { status: 404 });
    }
    return new Response("not found", { status: 404 });
  }),
});
console.log(`rmx-a: http://127.0.0.1:${PORT}`);

// RMV_MAX_FOOTPRINT_MB を超えたら自分で終了し、launchd (KeepAlive) に起動し直させる。env が無い時 (手で起動した時) は何もしない。
// GPU 側の領域 (IOAccelerator) に溜まり、36 時間で 7.6GB まで膨らんだ (2026-10-05 実測)。process.memoryUsage には出ないので footprint で測る。
// Linux に footprint は無い。メモリの上限は systemd が見る (systemd/harness-rmv.service の MemoryMax)
// ponytail: 溜まる原因は未特定で、上限で切る対症療法。原因が分かったら外す
const MAX_FOOTPRINT = Number(process.env.RMV_MAX_FOOTPRINT_MB) * 1024 * 1024;
if (MAC && MAX_FOOTPRINT > 0) setInterval(async () => {
  const p = Bun.spawn(["footprint", "-f", "bytes", String(process.pid)], { stdout: "pipe", stderr: "ignore" });
  const bytes = Number((await new Response(p.stdout).text()).match(/Footprint: (\d+) B/)?.[1] ?? 0);
  if (bytes > MAX_FOOTPRINT) {
    console.log(`footprint ${Math.round(bytes / 1048576)} MB > ${process.env.RMV_MAX_FOOTPRINT_MB} MB: 終了して launchd に起動し直させる`);
    process.exit(0);
  }
}, 10 * 60_000);

// RMV_RESTART_ON_CHANGE=1 なら、読み込んだコードが手元の main で新しくなった時に自分で終了し、launchd (KeepAlive) に起動し直させる。env が無い時 (手で起動した時) は何もしない。
// git の hook では足りない: Orca はワークスペースを作る時に hook を切って main を早送りする (2026-11-22、merge した機能が起動したままの server に出なかった)。なので作業フォルダの中身を見る
// ponytail: POST を待つのは 60 秒まで。それを超える送信は切れて、画面に「送れませんでした」と出ることがある
if (process.env.RMV_RESTART_ON_CHANGE === "1") {
  // 見るファイルの中身の控え。1 本でも読めなければ null
  // 読めないフォルダが 1 つあると下までの scan が投げる。その時はログに 1 行出し (同じ理由は繰り返さない)、直下の .ts と前の回に見えた分で見張り続ける
  let lastTs: string[] = [], scanErr = "";
  const readSources = async () => {
    try {
      // フォルダの下の .ts も見る。. で始まるフォルダ (.worktrees/ 等) には Glob が入らない。test/・state/・node_modules/ は除く (試験・記録・別の作業場所の変更で起動し直さない)
      let ts: string[];
      try {
        ts = lastTs = [...new Bun.Glob("**/*.ts").scanSync(DIR)].filter((f) => !/^(test|state)\/|(^|\/)node_modules\//.test(f));
        scanErr = "";
      } catch (e) {
        if (String(e) !== scanErr) console.log(`${new Date().toISOString()} source watch: フォルダの下を探せない (${scanErr = String(e)})。直下の .ts と前に見えた分だけ見張る`);
        ts = [...new Set([...lastTs, ...new Bun.Glob("*.ts").scanSync(DIR)])];
      }
      const names = [...ts, "launchd/harness-rmv"].sort();
      return new Map(await Promise.all(names.map(async (f) => [f, String(Bun.hash(await Bun.file(`${DIR}/${f}`).bytes()))] as const)));
    } catch { return null; }
  };
  const git = async (...args: string[]) => { // 失敗したら null。optional-locks: 見張りが index.lock を取って user の git とぶつからないように (git diff は付けても取るので status を使う)
    const p = Bun.spawn(["git", "--no-optional-locks", "-C", DIR, ...args], { stdout: "pipe", stderr: "ignore", timeout: 5000 });
    const [out, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
    return code === 0 ? out.trim() : null;
  };
  const locked = () => existsSync(`${DIR}/.git/index.lock`);
  const base = (await readSources()) ?? new Map<string, string>();
  // 起動より後に書かれたファイルは、読み込んだ中身か新しい中身か分からない。控えずに『変わった』として扱う。未来の時刻は数えない (起動のたびに『変わった』になり、起動し直しが止まらない)
  for (const f of [...base.keys()]) {
    const mtime = (await stat(`${DIR}/${f}`).catch(() => null))?.mtimeMs ?? 0;
    if (mtime > performance.timeOrigin && mtime < Date.now() + 1) base.delete(f); // + 1: Date.now() はミリ秒未満を切り捨てる
  }
  // 起動した時と違う中身が、手元の main に commit 済みで入っている時だけ返す (別の枝・commit 前の書きかけ・checkout の途中は null)
  const committedChange = async () => {
    if (locked()) return null;
    const now = await readSources();
    if (!now) return null;
    const files = [...new Set([...base.keys(), ...now.keys()])];
    const changed = files.filter((f) => base.get(f) !== now.get(f));
    if (!changed.length) return null;
    const [head, dirty] = await Promise.all([git("symbolic-ref", "-q", "HEAD"), git("status", "--porcelain", "--untracked-files=no", "--", ...files)]);
    return head === "refs/heads/main" && dirty === "" && !locked() ? { changed, key: JSON.stringify([...now]) } : null;
  };
  const watch = async () => {
    for (let prev = ""; ; ) {
      await Bun.sleep(5000);
      const found = await committedChange().catch(() => null);
      if (found && found.key === prev) return found.changed; // 2 回続けて同じ中身
      prev = found?.key ?? "";
    }
  };
  watch().then(async (changed) => {
    leaving = true;
    console.log(`${new Date().toISOString()} source changed (${changed.join(", ")}): 終了して launchd に起動し直させる (処理中の POST ${posts} 本)`);
    for (const until = Date.now() + 60_000; posts && Date.now() < until; ) await Bun.sleep(100);
    await Bun.sleep(200); // 最後の応答を送り切る
    process.exit(0);
  });
}
