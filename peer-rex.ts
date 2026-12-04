// Rex (端末アプリ) の block で動く Claude Code の会話のつなぎ役 (peer-herdr.ts と同じ『場所』の 1 つ)。docs/rebuild/contracts.md c-3 の 4 つの口の順に並べる:
//   見つける: なし (行は hook の記録 rex_block・rex_server から作る。Rex の一覧は読まない)
//   状態: rexAlive
//   届ける: rexRun・rexSend (本文と REX_KEYS)・rexScreen・rexCheck
//   できること: server.ts の claudePeer をそのまま使う
// terminal.ts を import しない (terminal.ts がこれを import する。循環させない)。peer-orca-term.ts も同じ理由で import しない
import { homedir } from "node:os";
import { LIVE_TTL, type RexRef } from "./core.ts";
import { draftTextOnScreen, dropDim } from "./screen.ts";

// 呼ぶ rex: RMV_REX_BIN (テストの偽の rex もここ)。無ければ Rex の入れ場所。rex は launchd の PATH にも Rex の外の shell の PATH にも無いので絶対パスで呼ぶ。
// 記録の REX_BIN_DIR は使わない (state のファイルから読んだパスを実行しない)
// ponytail: Rex の版が上がった時に Versions/Current が残るかは確かめていない。消えると rex が呼べず、行は fail open で live、送ると 409 (unverified: 様子が読めない)
const REX = process.env.RMV_REX_BIN || `${homedir()}/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex`;
const PS = process.env.RMV_PS_BIN || "ps"; // テストの stub 差し替え用 (peer-orca-term.ts と同じ env)
type Run = { out: string; err: string; code: number };

// rex を 1 回呼ぶ。--autostart=false: rmv が Rex の server を起こさない。-b は必ず付ける (無いと REX_BLOCK か焦点の block = user の会話に落ちうる)
export async function rexRun(r: RexRef, args: string[], opt: { stdin?: string; timeout?: string } = {}): Promise<Run> {
  const p = Bun.spawn([REX, "--autostart=false", ...(opt.timeout ? [`--timeout=${opt.timeout}`] : []), ...(r.server ? ["-S", r.server] : []), ...args, "-b", r.block],
    { stdin: opt.stdin !== undefined ? "pipe" : "ignore", stdout: "pipe", stderr: "pipe" });
  if (opt.stdin !== undefined) { p.stdin!.write(opt.stdin); p.stdin!.end(); }
  const [out, err, code] = await Promise.all([new Response(p.stdout).text(), new Response(p.stderr).text(), p.exited]);
  return { out, err, code };
}

// orca の terminal send に流している制御文字は send-key のキー名で送る (terminal.ts の HERDR_KEYS と同じ対応。Rex の claude で効くのを確かめた: 2026-12-05)。
// 本文は引数でなく標準入力で渡す: 先頭が `-` の行が flag に化けない。末尾に改行は足さない (足すと送信される)
const REX_KEYS: Record<string, string[]> = { "\r": ["enter"], "\x16": ["ctrl+v"], "\x15\x7f": ["ctrl+u", "backspace"] };
export function rexSend(r: RexRef, t: string): Promise<Run> {
  const keys = REX_KEYS[t];
  return keys ? rexRun(r, ["send-key", ...keys]) : rexRun(r, ["send"], { stdin: t });
}

// 端末の画面 (色付き)。読めない時は null。Claude Code は全画面 (alternate screen) で描くので、capture は画面 1 枚分 (1.4 KB・35 ms で測った)
export async function rexScreen(r: RexRef): Promise<string | null> {
  const run = await rexRun(r, ["capture", "--format", "vt"]).catch(() => null);
  return run && run.code === 0 ? run.out : null;
}
// 入力欄の書きかけの字 (空白を除く)。"" = 空 / null = 読めない。herdr と同じ読み方 (薄字の入力例は dropDim で落ちる)
export const rexDraft = (screen: string) => draftTextOnScreen(screen.split("\n").map(dropDim));

// 打つ直前の守り: その block の前面の process が Claude で、その Claude の今の会話が送る行の会話と同じ時だけ通す。
// 同じ block で /clear・/resume・別の claude を開き直した後に、前の会話の行から打たない。材料は /ext/deliver の extCheck と同じ (pid ごとの記録の sessionId)。
// fail closed: block が無い・前面が Claude でない・記録が読めない・会話が違う・許可か質問の答え待ち・行に会話 ID が無い・入力欄が読めない時は 409 (打たない)
// 代償: /clear・/resume の直後は、端末で最初の依頼を打つまで rmv から送れない (herdr はこの間も送れる)
export async function rexCheck(r: RexRef, meta: Record<string, unknown>): Promise<Response | null> {
  const no = (why: string) => new Response(why, { status: 409 });
  const sid = typeof meta.session_id === "string" ? meta.session_id : "";
  if (!sid) return no("unverified: この行の会話 ID が無い");
  const fg = await foreground(r, "");
  if (fg === "gone") return no("Rex の端末が閉じている");
  if (fg === "unknown") return no("unverified: Rex の端末の様子が読めない");
  if (fg === null) return no("Rex の端末で Claude が動いていない");
  if (fg.sessionId !== sid) return no("stale: Rex で別の会話が開かれている (端末で 1 回打つと送れる)");
  // 許可・質問のダイアログに打つと、先頭の数字が選択肢として選ばれる (server.ts の extCheck と同じ材料: pid の記録の status "waiting")
  if (fg.waiting !== null) return no(`permission pending: Rex で${fg.waiting === "permission prompt" ? "許可" : "答え"}待ち。答えてから送り直して`);
  if ((await rexScreen(r)) === null) return no("unverified: Rex の入力欄が読めない");
  return null;
}

// 前面の Claude の pid ごとの記録。null = 前面が Claude でない (shell に戻っている・記録が無い) / "gone" = block が無い (rex が exit 3) / "unknown" = rex か ps が答えない
async function foreground(r: RexRef, timeout: string): Promise<{ sessionId: string; waiting: string | null } | null | "gone" | "unknown"> {
  const run = await rexRun(r, ["block", "call", "process"], { timeout }).catch(() => null);
  if (!run) return "unknown";
  if (run.code === 3) return "gone";
  if (run.code !== 0) return "unknown";
  let pid: unknown;
  try { pid = JSON.parse(run.out)?.foreground?.pid; } catch { return "unknown"; }
  if (!Number.isInteger(pid)) return null;
  // 前面の process の名前は Claude の版番号 (2.1.336) なので見ない。ps の command (argv) が claude で始まる時だけ使う:
  // 消え残った sessions/<pid>.json の pid が shell に再利用されていると、本文がコマンドとして走る (hooks/stop-to-fragment.py の terminal_ids と同じ理由)
  const p = Bun.spawn([PS, "-Eww", "-o", "command=", "-p", String(pid)], { stdout: "pipe", stderr: "ignore" });
  const [cmd, code] = await Promise.all([new Response(p.stdout).text(), p.exited]);
  if (code !== 0 || !/^(\S*\/)?claude(\s|$)/.test(cmd.trimStart())) return null;
  // peer-orca-term.ts の ccSessionsDir と同じ式 (循環を避けて写した。片方だけ直さない)
  const conf = cmd.match(/(?:^|\s)CLAUDE_CONFIG_DIR=(\S+)/)?.[1];
  const dir = process.env.RMV_SESSIONS_DIR || `${conf || process.env.CLAUDE_CONFIG_DIR || `${homedir()}/.claude`}/sessions`;
  const rec = await Bun.file(`${dir}/${pid}.json`).json().catch(() => null);
  return rec && typeof rec.sessionId === "string" && String(rec.pid ?? pid) === String(pid) ? { sessionId: rec.sessionId, waiting: rec.status === "waiting" ? String(rec.waitingFor ?? "") : null } : null;
}

// 生きているか: 前面に Claude の記録がある時 true。block が無い・前面が Claude でない時 false。
// rex が答えない (server 停止・2 秒で打ち切り) 時は true (Orca・herdr と同じ fail open。送る時は rexCheck が止める)。
// server|block を鍵に LIVE_TTL 覚える。結果でなく Promise を覚える: /history は全部の行を並べて回すので、同じ block の行が N 件あっても rex は 1 回
const alive = new Map<string, { at: number; p: Promise<boolean> }>();
export function rexAlive(r: RexRef): Promise<boolean> {
  const k = `${r.server ?? "-"}|${r.block}`, hit = alive.get(k);
  if (hit && Date.now() - hit.at < LIVE_TTL) return hit.p;
  const p = foreground(r, "2s").then((fg) => fg === "unknown" || (fg !== null && fg !== "gone"));
  alive.set(k, { at: Date.now(), p });
  return p;
}
