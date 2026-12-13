// Rex (端末アプリ) の block で動く Claude Code の会話の場所の部品 (parts.ts の Place。place-herdr.ts と同じ『場所』の 1 つ)。docs/rebuild/contracts.md c-3 の 4 つの口の順に並べる:
//   見つける: なし (行は hook の記録 rex_block・rex_server から作る)。Rex の一覧を読むのは、＋ のフォルダの一覧 (rexFolders) とサイドチャットの作りかけを探す所 (rexSideFind) だけ
//   状態: rexAlive・rexNow
//   届ける: rexRun・rexSend (本文と REX_KEYS)・rexScreen・rexCheck・rexAsks (許可を押す前の照らし)・rexAnswer (回答ボタンを押す前の照らし。画面の読みは rexAskOnScreen)
//   できること: peer-claude.ts の claude をそのまま使う
//   新しい会話 (＋): rexFolders・rexStart (サイドの節の後。rex.start)
//   サイドチャット: rexSideCwd・rexSideStart・rexSideFind・rexSideNow・rexSideStop (末尾の節)。サイドの口 (parts.ts の SidePort) は一番下の rex.side
//   場所の口: 末尾のサイドの節の前の rex (打つ・画面を読む・送る前の守り・許可の 1 打・回答ボタンの中身と POST /answer・生死・/sessions の送れるか)
// terminal.ts・parts.ts からは型だけ読む (値を読むと、それらがこれを import するので循環する)。place-orca.ts も同じ理由で import しない
import { homedir } from "node:os";
import { readdir } from "node:fs/promises";
import { basename, relative } from "node:path";
import { type Ask, HIST, LIVE_TTL, ORIGINS, PERM_TTL, PROMPT, type Perm, REX_ANSWERS, type RexRef, loadPerm, rexOf, sessionKey } from "./core.ts";
import type { PermRec } from "./events.ts";
import type { Place, SideBranch, SidePort } from "./parts.ts";
import { NEW_CMD, herdrSockOf } from "./place-herdr.ts"; // Rex のサイドチャットの socket も今どおり記録の herdr_socket。新しい会話を起こすコマンドは herdr と同じ
import { ccSessionsDir, claudeElsewhere, parentSeen, pidAlive } from "./peer-claude.ts";
import type { Target } from "./terminal.ts";
import { draftTextOnScreen, dropDim, squash } from "./screen.ts";

// 呼ぶ rex: RMV_REX_BIN (テストの偽の rex もここ)。無ければ Rex の入れ場所。rex は launchd の PATH にも Rex の外の shell の PATH にも無いので絶対パスで呼ぶ。
// 記録の REX_BIN_DIR は使わない (state のファイルから読んだパスを実行しない)
// ponytail: Rex の版が上がった時に Versions/Current が残るかは確かめていない。消えると rex が呼べず、行は fail open で live、送ると 409 (unverified: 様子が読めない)
const REX = process.env.RMV_REX_BIN || `${homedir()}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex`;
const PS = process.env.RMV_PS_BIN || "ps"; // テストの stub 差し替え用 (peer-claude.ts と同じ env)
type Run = { out: string; err: string; code: number };

// rex を 1 回呼ぶ。--autostart=false: rmv が Rex の server を起こさない。-b は必ず付ける (無いと REX_BLOCK か焦点の block = user の会話に落ちうる)
export const rexRun = (r: RexRef, args: string[], opt: { stdin?: string; timeout?: string } = {}): Promise<Run> => spawnRex(r.server, [...args, "-b", r.block], opt);
async function spawnRex(server: string | null, args: string[], opt: { stdin?: string; timeout?: string }): Promise<Run> {
  const p = Bun.spawn([REX, "--autostart=false", ...(opt.timeout ? [`--timeout=${opt.timeout}`] : []), ...(server ? ["-S", server] : []), ...args],
    { stdin: opt.stdin !== undefined ? "pipe" : "ignore", stdout: "pipe", stderr: "pipe" });
  if (opt.stdin !== undefined) { p.stdin!.write(opt.stdin); p.stdin!.end(); }
  const [out, err, code] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]);
  return { out, err, code };
}

// orca の terminal send に流している制御文字は send-key のキー名で送る (terminal.ts の HERDR_KEYS と同じ対応。Rex の claude で効くのを確かめた: 2026-12-05)。
// 本文は引数でなく標準入力で渡す: 先頭が `-` の行が flag に化けない。末尾に改行は足さない (足すと送信される)
const REX_KEYS: Record<string, string[]> = { "\r": ["enter"], "\x16": ["ctrl+v"], "\x15\x7f": ["ctrl+u", "backspace"] };
export function rexSend(r: RexRef, t: string, timeout?: string): Promise<Run> {
  const keys = REX_KEYS[t];
  return keys ? rexRun(r, ["send-key", ...keys], { timeout }) : rexRun(r, ["send"], { stdin: t, timeout });
}

// 端末の画面 (色付き)。読めない時は null。Claude Code は全画面 (alternate screen) で描くので、capture は画面 1 枚分 (1.4 KB・35 ms で測った)
export async function rexScreen(r: RexRef, timeout?: string): Promise<string | null> {
  const run = await rexRun(r, ["capture", "--format", "vt"], { timeout }).catch(() => null);
  return run && run.code === 0 ? run.out : null;
}
// 入力欄の書きかけの字 (空白を除く)。"" = 空 / null = 読めない。herdr と同じ読み方 (薄字の入力例は dropDim で落ちる)
export const rexDraft = (screen: string) => draftTextOnScreen(screen.split("\n").map(dropDim));

// 打つ直前の守り: その block の前面の process が Claude で、その Claude の今の会話が送る行の会話と同じ時だけ通す。
// 同じ block で /clear・/resume・別の claude を開き直した後に、前の会話の行から打たない。材料は /ext/deliver の extCheck と同じ (pid ごとの記録の sessionId)。
// fail closed: block が無い・前面が Claude でない・記録が読めない・会話が違う・許可か質問の答え待ち・行に会話 ID が無い・入力欄が読めない時は 409 (打たない)
// 代償: /resume の直後は、端末で最初の依頼を打つまで前の会話の行から送れない (herdr はこの間も送れる)。/clear の直後は hooks/session-wait.py が新しい会話を待機中で置くので、その行から送れる (SessionStart の matcher が startup だけの人は今までどおり送れない)
export async function rexCheck(r: RexRef, meta: Record<string, unknown>): Promise<Response | null> {
  const no = (why: string) => new Response(why, { status: 409 });
  const sid = typeof meta.session_id === "string" ? meta.session_id : "";
  if (!sid) return no("unverified: この行の会話 ID が無い");
  const fg = await foreground(r, "");
  if (fg === "gone") return no("Rex の端末が閉じている");
  if (fg === "unknown") return no("unverified: Rex の端末の様子が読めない");
  if (fg === null) return no("Rex の端末で Claude が動いていない");
  if (fg.sessionId !== sid) return no("stale: Rex で別の会話が開かれている (端末で 1 回打つと送れる)");
  // 許可・質問のダイアログに打つと、先頭の数字が選択肢として選ばれる (peer-claude.ts の extCheck と同じ材料: pid の記録の status "waiting")
  if (fg.waiting !== null) return no(`permission pending: Rex で${fg.waiting === "permission prompt" ? "許可" : "答え"}待ち。答えてから送り直して`);
  if ((await rexScreen(r)) === null) return no("unverified: Rex の入力欄が読めない");
  return null;
}

// 許可 (/approve) を押す直前の守り: 記録した許可待ちが、今その block の画面に出ている物と同じ時だけ通す。どれかが読めない・合わない時は 409 (何も打たない)。
// 記録は hook が書いた時の物で、並走する subagent の許可・端末で先に答えた後の次の許可では、画面に出ているのが別の物になる
export async function rexAsks(r: RexRef, perm: Perm): Promise<Response | null> {
  const no = (why: string) => new Response(why, { status: 409 });
  const fg = await rexNow(r, 0);
  if (fg === "gone") return no("Rex の端末が閉じている");
  if (fg === "unknown") return no("unverified: Rex の端末の様子が読めない");
  if (fg === null) return no("Rex の端末で Claude が動いていない");
  if (fg.sessionId !== perm.session_id) return no("stale: Rex で別の会話が開かれている");
  if (fg.waiting !== "permission prompt") return no("許可待ちはもう無い");
  const screen = await rexScreen(r);
  return screen !== null && permOnScreen(screen, perm) ? null : no("許可待ちの中身が Rex の画面と違う。Rex で答えて");
}

// 画面の許可ダイアログが perm の物か。ダイアログ = 一番下の罫線 (───) より下で、上から 題・(パスなど)・点線 (╌╌╌)・中身・点線・問い・選択肢 (2.1.341 の全画面で見た形)。
// 空白を除いて比べる (折り返しで空白が落ちる)。中身が同じ時だけ合う: 『入っている』で見ると、`git status` の記録が `git status --short` の画面に合う。
// 合わない側に倒す物: 題と tool の組を見ていないツール (MCP など)・120 字で切れたパスと URL (hooks/perm-state.py の DETAIL_MAX)・ダイアログの頭が画面の上に切れて罫線が見えない時
const PERM_TITLE: Record<string, RegExp> = { Bash: /^Bashcommand(·|$)/, Edit: /^Editfile(·|$)/, Write: /^(Create|Overwrite)file(·|$)/, Read: /^Readfile(·|$)/, NotebookEdit: /^Editnotebook(·|$)/, WebFetch: /^Fetch(·|$)/ };
const DETAIL_MAX = 120;
export function permOnScreen(screen: string, perm: Pick<Perm, "tool" | "detail" | "cwd">): boolean {
  const raw = screen.split("\n").map((l) => l.replace(/\x1b\[\d*C/g, " ")); // 空白の一部はカーソル移動で書かれている
  const lines = raw.map(dropDim);
  const top = lines.findLastIndex((l) => /^\s*─{3}/.test(l));
  const box = lines.slice(top + 1).map(squash).filter(Boolean); // 空行は画面の高さで増減する
  const dots = box.flatMap((l, i) => (/^╌{3}/.test(l) ? [i] : []));
  // 許可待ちが重なると、題の右端に `1 of 2` が出て、画面は先の 1 つ、記録は後の 1 つになる。相対パスやコマンドの文が同じだと別の作業フォルダの物でも中身が合う。
  // `2 of 2` も後の 1 つとは限らない (後の agent を止めると、画面は先の 1 つのまま数だけ変わり、記録は止めた方が残る)。なので題に数字があれば、数の読み方によらず合わせない (薄字でも落とさずに読む)
  const title = (raw.slice(top + 1).map((l) => dropDim(l.replace(/\x1b\[[\d;:]*m/g, ""))).find((l) => squash(l)) ?? "").trimEnd();
  if (/\d/.test(title)) return false;
  // 題の右に `  N of M ` の幅が余っていないと、重なっていても数が出ない (狭い端末)。12 = 数が 2 桁ずつの時の幅 + 1。右端の案内 `ctrl+x r to report` は数より先に消えるので、余りに数える
  if ((lines[top] ?? "").trim().length - Bun.stringWidth(title.replace(/\s+ctrl\+x r to report.*$/, "")) < 12) return false;
  if (top < 0 || dots.length !== 2 || !PERM_TITLE[perm.tool]?.test(squash(title))) return false;
  // 計画の承認 (`1. Yes, and use auto mode`) と質問は、この行が無いので外れる
  if (!box.slice(dots[1] + 1).some((l) => /^❯?1\.Yes$/.test(l))) return false;
  const want = squash(perm.detail), cut = [...perm.detail].length >= DETAIL_MAX;
  const head = box.slice(1, dots[0]), rows = box.slice(dots[0] + 1, dots[1]), body = rows.join("");
  if (!want) return false;
  if (perm.tool === "Bash") return cut ? body.startsWith(want) : body === want;
  if (cut) return false;
  if (perm.tool === "Read") return body.startsWith(`Read(${want}`) && /^(·[a-z]+[\d,-]+)?\)$/.test(body.slice(5 + want.length)); // 後ろは範囲 (`· lines 5-14`) だけ
  if (perm.tool === "WebFetch") return rows[0] === `url:${want}`;
  // 題と点線の間がパス (画面は cwd からの相対か絶対)。NotebookEdit は最後の 1 行が `Replace cell contents for cell …`
  const shown = (perm.tool === "NotebookEdit" ? head.slice(0, -1) : head).join("");
  return shown === want || (!!perm.cwd && shown === squash(relative(perm.cwd, perm.detail)));
}

// ---- 回答ボタン (Rex の質問・計画の承認を、稼働リストの行の選択肢で答える)
// 画面の質問・計画の承認のダイアログを読む。null = その形のダイアログが無い・回答ボタンで答えない形 (質問が 2 つ以上・複数選べる・許可待ちの重なり)。
// ダイアログ = 罫線だけの最後の行 (───) より下 (会話に名前が付くと一番下に出る名前入りの罫線は数えない)。上から 質問: (`Planning: …`)・`Ask · <header>`・問い・選択肢 / 計画の承認: `Would you like to proceed?`・選択肢 (2.1.346 の全画面で見た形)。
// 選択肢 = 頭 (❯ と空白を除く) が 1 から続く番号 + `.` の行。最後の 1 つは Claude Code が足す自由に書く行で choices に入れない: 字はカーソルが乗ると薄字になり、端末で打つとその字に替わるので、字でなく位置で決める
// (質問は呼ぶ側が記録の選択肢の数 + 1 と照らし、計画の承認はすぐ下の `shift+tab to approve with this feedback` の行で確かめる)。cursor = ❯ の付いた番号。字は書式の記号 (` や **) もそのまま
export type AskScreen = { kind: Ask["kind"]; q: string | null; choices: string[]; free: number; cursor: number | null };
export function rexAskOnScreen(screen: string): AskScreen | null {
  const lines = screen.split("\n").map((l) => dropDim(l.replace(/\x1b\[\d*C/g, " ")).trimEnd()); // 空白の一部はカーソル移動で書かれている
  const top = lines.findLastIndex((l) => /^\s*─{3,}\s*$/.test(l));
  if (top < 0) return null;
  const box = lines.slice(top + 1).map((l) => l.trim()).filter(Boolean);
  const head = box[0]?.startsWith("Planning:") ? 1 : 0;
  const kind = /^Ask ·/.test(box[head] ?? "") ? "question" : head === 0 && box[0] === "Would you like to proceed?" ? "plan" : null;
  if (!kind || /\d+ of \d+/.test(box[head]) || box.some((l) => /\[[ x✔]\]/.test(l))) return null; // `[ ]` = 複数選べる (2 問の質問も同じ)
  const choices: string[] = [], rows: number[] = [];
  let cursor: number | null = null;
  box.forEach((l, i) => {
    const m = l.replace(/^❯\s*/, "").match(/^(\d+)\.(?:\s+(.*))?$/);
    if (!m || Number(m[1]) !== choices.length + 1) return;
    choices.push((m[2] ?? "").trim());
    rows.push(i);
    if (l.startsWith("❯")) cursor = choices.length;
  });
  if (choices.length < 2) return null;
  if (kind === "plan" && squash(box[rows.at(-1)! + 1] ?? "") !== "shift+tabtoapprovewiththisfeedback") return null;
  const q = kind === "question" ? box.slice(head + 1, rows[0]).map((l) => l.replace(/^│\s*/, "")).join(" ") || null : null; // 長い問いは行の頭に │ が付いて折り返す
  return { kind, q, choices: choices.slice(0, -1), free: choices.length, cursor };
}
// 記録の待ちの種類: 質問は pid の記録の waitingFor が "input needed"、計画の承認とほかの許可は "permission prompt"
const waitOf = (tool: string) => (tool === "AskUserQuestion" ? "input needed" : "permission prompt");
const same = (a: unknown, b: string[]) => Array.isArray(a) && a.length === b.length && a.every((x, i) => typeof x === "string" && squash(x) === squash(b[i]));
export const ASK_CHANGED = "Rex 側の質問が変わりました。Rex の画面で回答してください"; // 例 4 の文 (変えない)
const ASK_UNREAD = "unverified: Rex の画面が読めない。Rex の画面で回答してください";

// 回答ボタンを押す直前の照らし。送る n と行に出していた choices が、今その block の画面に出ている物と同じ時だけ、数字 n を 1 字打つ (Enter なし。記録は PostToolUse の hook が消す)。
// どれかが違う (端末で先に答えた・別の質問に替わった・自由に書く行にカーソルがある) 時は ASK_CHANGED、読めない時は ASK_UNREAD で、何も打たない
export async function rexAnswer(session: string, id: string, n: number, choices: string[]): Promise<Response> {
  const no = (why: string) => new Response(why, { status: 409 });
  const perm = await loadPerm(session);
  if (!perm || perm.id !== id || !rexOf(perm) || sessionKey(perm) !== session || !REX_ANSWERS.has(perm.tool)) return no(ASK_CHANGED);
  const ask = perm.ask, kind = perm.tool === "AskUserQuestion" ? "question" : "plan";
  // 質問は記録の選択肢と照らす。計画の承認の選択肢は記録に無い (一覧を作る時に画面から読む) ので、下の画面だけで照らす
  if (ask?.kind !== kind || (kind === "question" && (typeof ask.q !== "string" || !same(ask.choices, choices)))) return no(ASK_CHANGED);
  const r = rexOf(perm)!, fg = await rexNow(r, 0);
  if (fg === null || typeof fg === "string") return no(ASK_UNREAD);
  if (fg.sessionId !== perm.session_id || fg.waiting !== waitOf(perm.tool)) return no(ASK_CHANGED);
  const screen = await rexScreen(r, "2s");
  if (screen === null) return no(ASK_UNREAD);
  const s = rexAskOnScreen(screen);
  if (!s || s.kind !== kind || (kind === "question" && squash(s.q ?? "") !== squash(ask.q!)) || !same(s.choices, choices) || n > s.choices.length) return no(ASK_CHANGED);
  if (s.cursor === null || s.cursor > s.choices.length) return no(ASK_CHANGED); // 自由に書く行の上で数字を打つと、選ばれずに字として入る
  if ((await loadPerm(session))?.id !== perm.id) return no(ASK_CHANGED); // 画面を読む間に次の待ちに替わった
  const { out, err, code } = await rexSend(r, String(n)).catch((e) => ({ out: "", err: String(e), code: -1 }));
  return code !== 0 ? new Response(`rex exit ${code}: ${err.trim() || out.trim()}`, { status: 502 }) : new Response("{}", { headers: { "content-type": "application/json; charset=utf-8" } });
}
// POST /answer {session, id, n, choices}: 入口は /approve と同じ (ORIGINS の外は 403、/ext/ には開かない)
async function answerReq(req: Request): Promise<Response> {
  if (!ORIGINS.has(req.headers.get("origin") ?? "")) return new Response("forbidden origin", { status: 403 });
  const b = await req.json().catch(() => null);
  const ok = typeof b?.session === "string" && /^[\w-]+$/.test(b.session) && typeof b.id === "string" && Number.isInteger(b.n) && b.n >= 1 && b.n <= 8
    && Array.isArray(b.choices) && b.choices.length >= 1 && b.choices.length <= 8 && b.choices.every((c: unknown) => typeof c === "string");
  return ok ? rexAnswer(b.session, b.id, b.n, b.choices) : new Response("bad request", { status: 400 });
}
// 一覧の行に出す回答ボタンの中身。質問は記録のまま、計画の承認は画面から読む (id ごとに LIVE_TTL の間覚える。/history は 2 秒ごと)。読めない・形が違う時は choices を null にする (行は『Rex の画面で回答してください』)
const planSeen = new Map<string, { at: number; p: Promise<string[] | null> }>();
function askRow(p: PermRec, r: RexRef): Promise<Ask> | Ask {
  const ok = (c: unknown): c is string[] => Array.isArray(c) && c.length > 0 && c.every((x) => typeof x === "string");
  if (p.tool === "AskUserQuestion") return { kind: "question", q: typeof p.ask?.q === "string" ? p.ask.q : null, choices: p.ask?.kind === "question" && ok(p.ask.choices) ? p.ask.choices : null };
  if (p.ask?.kind !== "plan") return { kind: "plan", choices: null }; // 古い記録 (ask が無い) は /answer も断るので、ボタンを出さない
  let hit = planSeen.get(p.id);
  if (!hit || Date.now() - hit.at >= LIVE_TTL) planSeen.set(p.id, (hit = { at: Date.now(), p: rexScreen(r, "2s").then((s) => { const a = s === null ? null : rexAskOnScreen(s); return a?.kind === "plan" ? a.choices : null; }) }));
  return hit.p.then((choices) => ({ kind: "plan", choices }));
}

// 前面の Claude の pid ごとの記録。null = 前面が Claude でない (shell に戻っている・記録が無い) / "gone" = block が無い (rex が exit 3) / "unknown" = rex か ps が答えない
// status = 記録のまま (idle・busy・waiting。起動の直後は無い = null)。since = その様子になった時刻 (記録の statusUpdatedAt)。cwd = その Claude を起こした作業フォルダ (会話の中で cd しても変わらない)
type RexFg = { sessionId: string; waiting: string | null; status: string | null; since: number | null; pid: number; cwd: string | null } | null | "gone" | "unknown";
const rexProcess = (r: RexRef, timeout: string) => rexRun(r, ["block", "call", "process"], { timeout }).catch(() => null);
const foreground = async (r: RexRef, timeout: string) => readForeground(await rexProcess(r, timeout));
async function readForeground(run: Run | null): Promise<RexFg> {
  if (!run) return "unknown";
  if (run.code === 3) return "gone";
  if (run.code !== 0) return "unknown";
  let pid: unknown, cwd: unknown;
  try { ({ pid, cwd } = JSON.parse(run.out)?.foreground ?? {}); } catch { return "unknown"; }
  if (!Number.isInteger(pid)) return null;
  // 前面の process の名前は Claude の版番号 (2.1.336) なので見ない。ps の command (argv) が claude で始まる時だけ使う:
  // 消え残った sessions/<pid>.json の pid が shell に再利用されていると、本文がコマンドとして走る (hooks/stop-to-fragment.py の terminal_ids と同じ理由)
  const p = Bun.spawn([PS, "-Eww", "-o", "command=", "-p", String(pid)], { stdout: "pipe", stderr: "ignore" });
  const [cmd, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
  if (code !== 0 || !/^(\S*\/)?claude(\s|$)/.test(cmd.trimStart())) return null;
  // peer-claude.ts の ccSessionsDir と同じ式 (循環を避けて写した。片方だけ直さない)
  const conf = cmd.match(/(?:^|\s)CLAUDE_CONFIG_DIR=(\S+)/)?.[1];
  const dir = process.env.RMV_SESSIONS_DIR || `${conf || process.env.CLAUDE_CONFIG_DIR || `${homedir()}/.claude`}/sessions`;
  const rec = await Bun.file(`${dir}/${pid}.json`).json().catch(() => null);
  if (!rec || typeof rec.sessionId !== "string" || String(rec.pid ?? pid) !== String(pid)) return null;
  return { sessionId: rec.sessionId, waiting: rec.status === "waiting" ? String(rec.waitingFor ?? "") : null, status: typeof rec.status === "string" ? rec.status : null, since: typeof rec.statusUpdatedAt === "number" ? rec.statusUpdatedAt : null, pid: pid as number, cwd: typeof cwd === "string" ? cwd : null };
}

// 今の前面 (foreground)。ttl の間は覚えた物を返す (0 = 必ず読み直す。読んだ物は覚える)。2 秒で打ち切り、答えない時は "unknown"。
// server|block を鍵に覚える。結果でなく Promise を覚える: /history は全部の行を並べて回すので、同じ block の行が N 件あっても rex は 1 回
const now = new Map<string, { at: number; p: Promise<RexFg> }>();
export function rexNow(r: RexRef, ttl: number): Promise<RexFg> {
  const k = `${r.server ?? "-"}|${r.block}`, hit = now.get(k);
  if (hit && Date.now() - hit.at < ttl) return hit.p;
  const p = foreground(r, "2s").catch(() => "unknown" as const);
  now.set(k, { at: Date.now(), p });
  return p;
}
// 生きているか: 前面に Claude の記録がある時 true。block が無い・前面が Claude でない時 false。
// rex が答えない (server 停止・2 秒で打ち切り) 時は true (Orca・herdr と同じ fail open。送る時は rexCheck が止める)
export async function rexAlive(r: RexRef): Promise<boolean> {
  const fg = await rexNow(r, LIVE_TTL);
  return fg === "unknown" || (fg !== null && fg !== "gone");
}

const rexKey = (r: RexRef) => `${r.server ?? ""}|${r.block}`;
// 記録の Rex の block (core.ts rexOf: Orca の端末も herdr の pane も無い時だけ)。打つ前に前面の Claude の今の会話を確かめ (rexCheck)、焦点は動かさない
export const rex: Place = {
  via: "rex",
  owns: (ref) => rexOf(ref) !== null,
  targets: (t: Target) => !!t.rex,
  type: (t, s) => rexSend(t.rex!, s),
  async screen(t, what) { const s = await rexScreen(t.rex!); return s === null || what === "images" ? s : rexDraft(s); },
  // Rex は resolveTerminal を呼ばない: 記録の端末が無いと『同じフォルダで書ける Orca の端末』を代わりに選ぶので、別の Claude に打ちうる
  async guard(meta) { const r = rexOf(meta)!, bad = await rexCheck(r, meta); return bad ?? { meta, pane: null, sock: null, handle: null, rex: r }; },
  async approve(perm: Perm, key) { // 今の会話・待ち・画面の中身が記録と同じ時だけ打つ。画面を読む間に記録が替わっていたら打たない
    if (REX_ANSWERS.has(perm.tool)) return new Response("質問と計画の承認は回答ボタンで答える (許可では打たない)", { status: 409 });
    const r = rexOf(perm)!, bad = await rexAsks(r, perm);
    if (bad) return bad;
    if ((await loadPerm(sessionKey(perm)))?.id !== perm.id) return new Response("許可待ちはもう無い", { status: 409 });
    const { out, err, code } = await rexSend(r, key).catch((e) => ({ out: "", err: String(e), code: -1 }));
    return code !== 0 ? new Response(`rex exit ${code}: ${err.trim() || out.trim()}`, { status: 502 }) : new Response("{}", { headers: { "content-type": "application/json; charset=utf-8" } });
  },
  async ask(a, input) {
    if (!input) return;
    const rexes = new Map(input.rows.flatMap((row) => { const x = rexOf(row.place.ref); return x ? [[rexKey(x), x] as const] : []; }));
    for (const [k, alive] of await Promise.all([...rexes].map(async ([k, x]) => [k, await rexAlive(x)] as const))) a.rex.set(k, alive);
    // 開いている質問・計画の承認の回答ボタンの中身 (行に出す物は here.ts hereOf の permExtra が足す)
    await Promise.all(input.perms.map(async ([key, p]) => { const x = rexOf(p.place.ref); if (x && REX_ANSWERS.has(p.tool)) a.asks.set(key, await askRow(p, x)); }));
  },
  alive({ ref }, a) { const r = rexOf(ref); return r ? { alive: a.rex.get(rexKey(r)) ?? true, placed: true } : null; },
  // 30 分以内でも聞く: Esc で断ると hook が走らず記録が残る
  async held(p: PermRec, now) {
    const r = rexOf(p.place.ref);
    if (!r) return undefined;
    const fg = await rexNow(r, now - Date.parse(p.ts ?? "") < PERM_TTL ? 0 : LIVE_TTL);
    return fg === "unknown" ? null : fg !== null && fg !== "gone" && fg.sessionId === p.conv.session && fg.waiting === waitOf(p.tool);
  },
  route: (req, path) => (path === "/answer" && req.method === "POST" ? answerReq(req) : null), // 回答ボタン (Rex の質問・計画の承認)
  // 今の会話がその行の会話で、許可・質問のどれも待っていない時だけ送れる。読めない時は送りも 409 になるので false
  async ready(meta, key, sid) {
    const fg = sessionKey(meta) === key ? await rexNow(rexOf(meta)!, LIVE_TTL) : null;
    return fg !== null && typeof fg === "object" && fg.sessionId === sid && fg.waiting === null;
  },
};

// ---- サイドチャット (元の会話を枝分けした会話) を Rex の専用の session に起こす・見る・止める。どこに何本あるか (state/side.json) は server.ts が持ち、ここは rex を叩くだけ ----
// サイドチャットは SIDE_SESSION という名前の session にまとめる (user の session のタブの並びを増やさない)。同じ名前の session は 2 つ作れて、名前で指すと当たらないので、足す・閉じるのは ID だけでする。
// `-b` を付けない rex はこの rexTop を通る物だけ: new・window new・block close・block ls・kill・ls・window ls
const SIDE_SESSION = "rmv-side";
const REX_ID = /^(session|block):[0-9a-f-]{36}$/;
const rexTop = (server: string | null, args: string[], timeout: string): Promise<Run | null> => spawnRex(server, args, { timeout }).catch(() => null);
const jsonOf = (run: Run | null) => { try { return run?.code === 0 ? JSON.parse(run.out) : null; } catch { return null; } };
const idOf = (v: unknown) => (typeof v === "string" && REX_ID.test(v) ? v : null);
const rexDown = (run: Run | null) => !run || /no Rex server is running/.test(run.err);
const REX_DOWN = "Rex が動いていない。Rex を開いてから ＋ を押す";
export type RexPlace = { session: string; block: string };

// サイドチャットを起こす前の確かめ: 元の会話の block の前面が、今もその会話 (sid) の Claude か。サイドチャットはその Claude と同じ作業フォルダで起こす (--resume が親の会話を探す所)
export async function rexSideCwd(r: RexRef, sid: string): Promise<{ cwd: string } | { why: string }> {
  const run = await rexProcess(r, "2s"), fg = await readForeground(run);
  if (fg === "unknown") return { why: rexDown(run) ? REX_DOWN : "Rex が 2 秒答えないので開けない" };
  if (fg === null || fg === "gone") return { why: "本筋の Rex の端末で Claude が動いていない" };
  if (fg.sessionId !== sid) return { why: "本筋の Rex の端末で別の会話が開かれている" };
  return fg.cwd ? { cwd: fg.cwd } : { why: "本筋の Rex の端末の作業フォルダが読めない" };
}

// サイドチャットを起こす。session があれば裏のタブとして足し (今見ている画面は変えない)、無い・消えていれば作る。label = タブの名札 (作りかけを rexSideFind で探す鍵)。
// 場所が分かったらすぐ onPlace に渡す。時間切れ・返事が読めない時は、Rex の側ではできているかもしれないので、場所を渡さずに黙って戻る (次の照らし合わせが名札で探す)。
// zsh -c: `cd … ; claude …` の形でも最後の claude が前面になる (sh -c だと sh が前面のまま)。--interactive: ~/.zshrc の環境変数を元の会話と同じに入れる (代償は起動が約 1.5 秒遅い)
export async function rexSideStart(server: string | null, session: string | null, label: string, cwd: string, cmd: string, onPlace: (p: RexPlace) => Promise<void>): Promise<void> {
  const tail = ["-c", cwd, "--interactive", "--json", "--", "/bin/zsh", "-c", cmd];
  let at = idOf(session), run = at && (await rexTop(server, ["window", "new", label, "-s", at, "--focus=false", ...tail], "5s"));
  if (!at || run?.code === 3) { at = null; run = await rexTop(server, ["new", SIDE_SESSION, "--window", label, ...tail], "5s"); }
  if (rexDown(run)) throw new Error(REX_DOWN);
  if (run!.code !== 0 && !/timed out/.test(run!.err)) throw new Error(`Rex で枝を起こせない: ${run!.err.trim() || run!.code}`);
  const j = jsonOf(run), block = idOf((at ? j : j?.initial_windows?.[0])?.block_ids?.[0]);
  at ??= idOf(j?.session_id);
  if (!at || !block) return;
  try { await onPlace({ session: at, block }); }
  catch (e) { await rexTop(server, ["block", "close", block], "5s"); throw new Error(`記録を書けない: ${e instanceof Error ? e.message : e}`); }
  await rexRun({ server, block }, ["block", "call", "resize", '{"columns":120,"rows":50}'], { timeout: "2s" }).catch(() => null); // 既定の 80×24 だと、幅が要る許可の確かめ (permOnScreen) が通りにくい
}

// 作りかけのサイドチャットを名札で探す (起こす途中で rmv が落ちた・作る命令が時間切れになった)。null = 無い / "unknown" = Rex が答えない・1 つに決まらない (触らない)。
// 覚える時間は rexSideNow と同じ (結果でなく Promise を覚えるのは rexNow と同じ理由)
const found = new Map<string, { at: number; p: Promise<RexPlace | null | "unknown"> }>();
export function rexSideFind(server: string | null, label: string, fresh: boolean): Promise<RexPlace | null | "unknown"> {
  const k = `${server ?? "-"}|${label}`, hit = found.get(k);
  if (hit && !fresh && Date.now() - hit.at < SIDE_TTL) return hit.p;
  const p = findPlace(server, label).catch(() => "unknown" as const);
  found.set(k, { at: Date.now(), p });
  return p;
}
async function findPlace(server: string | null, label: string): Promise<RexPlace | null | "unknown"> {
  const all = jsonOf(await rexTop(server, ["ls", "--json"], "2s"))?.sessions;
  if (!Array.isArray(all)) return "unknown";
  const hits: RexPlace[] = [];
  for (const x of all) {
    const session = x?.label === SIDE_SESSION ? idOf(x.session_id) : null;
    if (!session) continue;
    const run = await rexTop(server, ["window", "ls", "-s", session, "--json"], "2s"), windows = jsonOf(run)?.windows;
    if (run?.code === 3) continue; // 一覧の後に消えた
    if (!Array.isArray(windows)) return "unknown";
    for (const w of windows) if (w?.label === label) for (const b of w.layers.flatMap((l: any) => l.blocks)) { const block = idOf(b?.block_id); if (block) hits.push({ session, block }); }
  }
  return hits.length > 1 ? "unknown" : hits[0] ?? null;
}

// サイドチャットの block の今 (place-herdr.ts の sidePane と同じ 4 つ)。idle = 入力待ち (記録の status が "idle" の時だけ。起動の直後の null は入力待ちと読まない)。
// draft = 入力欄の書きかけ ("" = 空 / null = 読めない。許可・質問・/resume の一覧・信頼のダイアログの間は読めない)。読むのは fresh の時だけ。
// fresh でない時は SIDE_TTL の間、覚えた様子を使う: サイドチャットは server.ts の 1 本の列で順に照らすので、固まった Rex (2 秒で打ち切り) を列の中で待つと herdr のサイドチャットまで止まる。
// 列に入る前に fresh で聞いておき、列の中では聞き直さない。5 秒 = 打ち切りの 2 秒 + 列を待つ 3 秒
const SIDE_TTL = 5000;
export type RexSide = { s: "claude"; sid: string; idle: boolean; since: number | null; pid: number; draft: string | null } | { s: "shell" | "gone" | "unknown" };
export async function rexSideNow(r: RexRef, fresh: boolean): Promise<RexSide> {
  const fg = await rexNow(r, fresh ? 0 : SIDE_TTL);
  if (fg === "gone" || fg === "unknown") return { s: fg };
  if (fg === null) return { s: "shell" };
  const screen = fresh ? await rexScreen(r, "2s") : null;
  return { s: "claude", sid: fg.sessionId, idle: fg.status === "idle", since: fg.since, pid: fg.pid, draft: screen === null ? null : rexDraft(screen) };
}

// サイドチャットを止める: 入力待ちで欄が空で、会話も同じ (sid) 時だけ /exit を打ち、居なくなるのを 5 秒まで待つ。それ以外 (sid が null・答え待ち・作業中・書きかけ・読めない) は何も打たない。
// その後 block を閉じ (もう無ければ済み)、専用の session が空になっていれば消す。閉じられなければ理由を投げる (記録は stopping のまま残り、次に片付ける)
export async function rexSideStop(r: RexRef, session: string, sid: string | null): Promise<void> {
  const p = sid ? await rexSideNow(r, true) : null;
  if (p?.s === "claude" && p.sid === sid && p.idle && p.draft === "") {
    const typed = (await rexSend(r, "/exit", "5s")).code === 0;
    if (typed) await Bun.sleep(150); // Enter が本文の取り込みより先に届かないように (terminal.ts の ENTER_BLIND_MS と同じ長さ)
    if (typed && (await rexSend(r, "\r", "5s")).code === 0)
      for (const until = Date.now() + 5000; Date.now() < until; await Bun.sleep(200)) { const fg = await rexNow(r, 0); if (fg === null || typeof fg === "string") break; }
  }
  const c = await rexTop(r.server, ["block", "close", r.block], "5s");
  if (c?.code !== 0 && c?.code !== 3) throw new Error(`Rex の枝を閉じられない: ${c?.err.trim() || "rex が動かない"}`);
  // user が専用の session に自分のタブを足していれば残す。一覧や kill が失敗したら、空の session が 1 つ残るだけなので気にしない
  const left = idOf(session) ? jsonOf(await rexTop(r.server, ["block", "ls", "-s", session, "--json"], "2s"))?.blocks : null;
  if (Array.isArray(left) && !left.length) await rexTop(r.server, ["kill", session], "5s");
}

// ---- 新しい会話 (＋) を Rex に起こす。parts.ts の placeStarter がここを選ぶのは、送り先が Rex の会話の時と、herdr も Orca も止まっていてフォルダの一覧を Rex から作った時 (folders.ts)
const REX_NO_CLAUDE = "Rex で動いている Claude が無い。herdr か Orca を開くか、Rex で Claude を 1 つ起こしてから ＋ を押す";
const REX_KEY = /^rex_[0-9a-f-]{36}$/; // core.ts sessionKey の Rex の鍵
// Rex で前面が Claude の block の作業フォルダと、その block の session (session の並び → block の並びの順。同じフォルダは先頭の 1 つ)。null = Rex が答えない。
// サイドチャットの session (rmv-side) は入れない (選ぶと新しい会話がサイドチャットの session に入る)。session の一覧の後に消えた・答えない session は飛ばす
// ponytail: 既定の Rex server だけ見る (rexOf が受ける unix:// の別の server は見ない)。block ごとに process を聞く (session 3・block 8 で逐次 0.57 秒。/worktrees の一覧は folders.ts が 60 秒覚える)
export async function rexFolders(): Promise<{ cwd: string; session: string }[] | null> {
  const all = jsonOf(await rexTop(null, ["ls", "--json"], "2s"))?.sessions;
  if (!Array.isArray(all)) return null;
  const out = new Map<string, string>();
  for (const x of all) {
    const session = x?.label === SIDE_SESSION ? null : idOf(x?.session_id);
    const blocks = session ? jsonOf(await rexTop(null, ["block", "ls", "-s", session, "--json"], "2s"))?.blocks : null;
    if (!Array.isArray(blocks)) continue;
    const fgs = await Promise.all(blocks.flatMap((b: any) => { const block = idOf(b?.block_id); return block ? [foreground({ server: null, block }, "2s")] : []; }));
    for (const fg of fgs) if (fg && typeof fg === "object" && fg.cwd && !out.has(fg.cwd)) out.set(fg.cwd, session!);
  }
  return [...out].map(([cwd, session]) => ({ cwd, session }));
}
// folders.ts の一覧の口: 一覧を作った部品の名前 (POST /new はこの部品に起こす)・フォルダ・Claude が 0 の時に一覧を開かずに出す文。null = Rex が答えない
export async function rexFolderList(): Promise<{ by: string; paths: string[]; empty: string } | null> {
  const all = await rexFolders();
  return all && { by: rex.via, paths: all.map((f) => f.cwd), empty: REX_NO_CLAUDE };
}
// 送り先の会話の鍵 (rex_<UUID>) の記録の block と server。待機中の記録 → 新しい返事の記録の順に探し、無ければ鍵の block と既定の server
async function rexOfKey(near: string): Promise<RexRef> {
  for (const [dir, only] of [[PROMPT, `${near}.json`], [HIST, null]] as const) {
    for (const n of (await readdir(dir).catch(() => [] as string[])).filter((n) => (only ? n === only : n.endsWith(".json"))).sort().reverse()) {
      const m = await Bun.file(`${dir}/${n}`).json().catch(() => null), r = rexOf(m);
      if (r && sessionKey(m) === near) return r;
    }
  }
  return { block: `block:${near.slice(4)}`, server: null };
}
// 送り先が Rex の会話なら、その block と同じ session に、無ければ rexFolders で選んだフォルダの Claude の block (先頭) と同じ session に、新しい window として起こす。
// --focus=false: 今見ている Rex の画面は変えない。起こすコマンドは herdr と同じ NEW_CMD を zsh -c で (--interactive の理由はサイドチャットの rexSideStart と同じ)。返すのは新しい block。
// Rex が止まっている時は REX_DOWN を投げ、herdr には落とさない (送り先が Rex の会話のまま herdr に起こすことはしない)
async function rexStart(cwd: string, near: unknown): Promise<string> {
  let server: string | null = null, session: string | null;
  if (typeof near === "string" && REX_KEY.test(near)) {
    const r = await rexOfKey(near), run = await rexTop((server = r.server), ["block", "inspect", r.block, "--json"], "2s");
    if (rexDown(run)) throw new Error(REX_DOWN);
    if (run!.code === 3) throw new Error("送り先の Rex の会話の画面が閉じている");
    session = idOf(jsonOf(run)?.session_id);
  } else {
    const all = await rexFolders();
    if (!all) throw new Error(REX_DOWN);
    if (!all.length) throw new Error(REX_NO_CLAUDE);
    session = all.find((f) => f.cwd === cwd)?.session ?? null;
    if (!session) throw new Error("このフォルダで動いている Rex の Claude が無い。＋ を押し直す");
  }
  if (!session) throw new Error("送り先の Rex の会話の session が読めない");
  const run = await rexTop(server, ["window", "new", basename(cwd) || cwd, "-s", session, "--focus=false", "-c", cwd, "--interactive", "--json", "--", "/bin/zsh", "-c", NEW_CMD], "5s");
  if (rexDown(run)) throw new Error(REX_DOWN);
  if (run!.code !== 0) throw new Error(`Rex で新しい会話を起こせない: ${run!.err.trim() || run!.code}`);
  const block = idOf(jsonOf(run)?.block_ids?.[0]);
  if (!block) throw new Error("Rex の返事が読めない (新しい window はできているかもしれない)");
  await rexRun({ server, block }, ["block", "call", "resize", '{"columns":120,"rows":50}'], { timeout: "2s" }).catch(() => null); // サイドチャットと同じ: 裏の window は 80×24 のままで、許可の確かめ (permOnScreen) が通りにくい
  return block;
}
rex.startsFor = (near) => typeof near === "string" && REX_KEY.test(near);
rex.start = rexStart;

// サイドの口 (parts.ts の SidePort)。Rex の専用の session のタブのサイドチャット (pane・tab は空で、block の ID で見分ける)
const sideRef = (b: SideBranch) => (b.rex?.block ? { block: b.rex.block, server: b.rex.server } : null);
const sideLabel = (b: SideBranch) => `rmv-side-${b.n}-${Date.parse(b.made)}`; // Rex のタブの名札。番号は使い直すので、起こした時刻も入れて 1 本に決まるようにする
// 次のサイドチャットを足す session = 同じ server のサイドチャットのうち、一番新しいサイドチャットが居る所 (消えていれば rexSideStart が作り直す)。user が同じ名前の session を持っていても、記録に無いので触らない
const sideSession = (all: SideBranch[], server: string | null) =>
  all.filter((b) => b.rex?.session && b.rex.server === server).sort((a, b) => Date.parse(b.made) - Date.parse(a.made))[0]?.rex?.session ?? null;
// サイドチャットの場所を書く (起こした直後か、名札で見つけた時だけ)。一覧から外す印は先に足す
async function setPlace(b: SideBranch, at: RexPlace, c: { mark(xs: string[]): Promise<void>; save(): Promise<void> }) {
  Object.assign(b.rex!, at);
  await c.mark([at.block]);
  await c.save();
}
rex.side = {
  key: "rex",
  label: "Rex",
  // 作業中に打つと、本文と Enter の間に許可のダイアログが出た時に Enter が『はい』になる。sideCommand に最初の指示文があると、それが始まる前の一瞬が入力待ちに見える
  flushOnly: true,
  leftover: true,
  owns: (b) => !!b.rex,
  home(meta) { const r = rexOf(meta); return r ? { rex: r, sock: herdrSockOf(meta) } : null; },
  seed: (h) => ({ rex: { server: h.rex.server, session: null, block: null } }),
  down: async () => null, // 動いているかは見ない: 押した時に pre が理由を返す
  pre: (h, sid) => rexSideCwd(h.rex, sid),
  start: (b, _h, pre, cmd, all, c) => rexSideStart(b.rex!.server, sideSession(all, b.rex!.server), sideLabel(b), pre!.cwd, cmd, (at) => setPlace(b, at, c)),
  markOf: (b) => b.rex?.block, // 止まったサイドチャットも (block の ID は使い回されない)
  recMark: (r) => rexOf(r)?.block,
  from: (b, r) => !!b.rex?.block && rexOf(r)?.block === b.rex.block,
  warm(b) { const r = sideRef(b); return r ? rexNow(r, 0) : rexSideFind(b.rex!.server, sideLabel(b), true); },
  // 様子は warm が列に入る前に聞いた物を使う。会話 ID は最初に見えた物で決め、違う会話に替わったら止まったサイドチャットにする
  async now(b, c) {
    const rex = b.rex!;
    if (!rex.block) {
      const at = await rexSideFind(rex.server, sideLabel(b), false);
      if (at === "unknown") return at;
      if (!at) return c.late() ? { gone: "Rex に枝を作る前に止まった", mine: false } : "shell";
      await setPlace(b, at, c);
    }
    const p = await rexSideNow(sideRef(b)!, false);
    if (p.s === "gone") return { gone: "Claude が終わって Rex の画面が閉じた", mine: false };
    if (p.s !== "claude") return p.s;
    if (!b.sid) await c.learnSid(p.sid);
    if (c.booted()) await c.learnOwn(p.sid);
    return p.sid === b.sid ? "claude" : { gone: "枝の中で別の会話が開かれた", mine: true };
  },
  look(b, fresh) { const r = sideRef(b); return r ? rexSideNow(r, fresh) : Promise.resolve({ s: "shell" as const }); }, // block の無いサイドチャット = 作る前 (照らし合わせが場所を見つけるまで動いている扱いにならない)
  target: (b) => ({ pane: null, sock: b.socket, handle: null, rex: sideRef(b) }),
  async stop(b, exit, mark) {
    const r = sideRef(b);
    if (!r) return; // Rex に作られていない
    await rexSideStop(r, b.rex!.session ?? "", exit ? b.sid : null);
    await mark([r.block]); // 起こした時に足せていなければここで (この後 side.json から消える)
  },
  async claude(b, fresh) {
    const r = sideRef(b);
    if (!r) return null;
    const p = await rexSideNow(r, fresh);
    return p.s === "claude" ? { ...p, since: p.since ?? NaN } : null;
  },
  vacate: async () => true,
  parentSeen: (sid, up) => parentSeen(ccSessionsDir(""), sid, up),
  elsewhere: () => claudeElsewhere(ccSessionsDir("")),
  pidAlive: (pid) => pidAlive(pid),
} satisfies SidePort;
