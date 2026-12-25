// 端末へ打ち込む側: 場所 (herdr の pane・Rex の block・Orca の端末) に、本文・画像・Enter を送る。どこへ送るか (送り先の解決・誤送信の確認) は server.ts の send() が決め、ここは決まった先へ打つだけ。
// 場所ごとに違う所 (打つ・画面を読む) は parts.ts の場所の部品の口 (type・screen)。ここは場所によらない所 (画像の貼り方・Enter の送り方)
import type { RexRef } from "./core.ts";
import { placeAt } from "./parts.ts";
import { squash } from "./screen.ts";

// 本文を打ってから Enter を送るまで: 入力欄に本文が見えるまで最大 ENTER_WAIT_MS 待ち (ENTER_POLL_MS ごとに読む)、見えたら ENTER_SETTLE_MS 置いて送る。
// 入力欄が読めない時は ENTER_BLIND_MS だけ待って送る。送った後も同じ ENTER_WAIT_MS の間、欄が空になるのを待つ。env はテストの時間短縮用
const ENTER_WAIT_MS = Number(process.env.RMV_ENTER_WAIT_MS ?? 2000);
const AGY_INPUT_MAX_MS = 30_000;
const ENTER_POLL_MS = 50, ENTER_SETTLE_MS = 80, ENTER_BLIND_MS = 150;
const CLIP_TIMEOUT_MS = Number(process.env.RMV_CLIP_TIMEOUT_MS ?? 10_000); // クリップボードの命令 1 回の上限。画像が入るのを待つ 10 秒にそろえた (本物の貼り付けの時間は測っていない)。env はテストの時間短縮用
const OSASCRIPT = process.env.RMV_OSASCRIPT_BIN || "osascript"; // env はテストの stub 差し替え用
const PBPASTE = process.env.RMV_PBPASTE_BIN || "pbpaste"; // 同上 (クリップボードの文字の退避と復元)
const PBCOPY = process.env.RMV_PBCOPY_BIN || "pbcopy";
export const CLIP_CLASS: Record<string, string> = { png: "PNGf", jpg: "JPEG", gif: "GIFf" }; // osascript でクリップボードに載せられる型だけ

export type Run = { out: string; err: string; code: number; stale?: "unread" | "changed"; late?: true };
// 打つ先: herdr の pane (sock はその session) か、Rex の block (rex) か、Orca の端末 (handle)。pane がある時は pane に打ち、handle は焦点を戻す先としてだけ使う。rex は pane も handle も無い時だけ
type AskWrite = "draft" | "enter";
export type Target = { pane: string | null; sock: string | null; handle: string | null; rex?: RexRef | null; agySession?: string; agyEnterDeadline?: number; verifyAsk?: (write?: AskWrite) => Promise<void>; beforeWait?: () => Promise<() => Promise<void>> };
export const failure = (t: Target, r: Run) => `${placeAt(t).via} exit ${r.code}: ${r.err.trim() || r.out.trim()}`;

// 本文と Enter を分けて送る: `--enter` は Claude 端末だと「turn が始まったか」を最大 8 秒観察してから戻る
// (2026-09-29 実測: --enter 8.2s / 本文 + "\r" 別送り 0.4s、--wait-submit では変わらない)。複数行は生送りでも 1 メッセージで届く
export async function typeInto(t: Target, s: string, write: AskWrite = "draft"): Promise<Run> {
  if (t.verifyAsk) await t.verifyAsk(write);
  return placeAt(t).type(t, s);
}

// 端末の下書き欄にある [Image #N] の数。読めない時は -1
async function imagesInDraft(t: Target): Promise<number> {
  const s = await placeAt(t).screen(t, "images");
  return s === null ? -1 : (s.match(/\[Image #\d+\]/g) ?? []).length;
}

// 画像はクリップボード経由で貼る: パスを文字で送っても Claude Code は画像にしない (文字のまま残る)。
// クリップボードに画像を載せて Ctrl+V (\x16) を送ると [Image #N] で入る (2026-09-29 実測)。
// 次の画像でクリップボードを上書きする前に、下書きの [Image #N] が増えるのを待つ (最大 10 秒)。
// 3 秒だと 663 KB のスクショで、実際は入っているのに「入らなかった」と返していた (2026-09-30)。大きい画像ほど取り込みが遅い
// 送る前のクリップボードの文字を控えて、貼り終えたら戻す (Mac 側で user が持っていたコピーを潰さない)。
// ponytail: 戻せるのは文字 (と空) だけ。画像・ファイルなど文字以外が入っていた時は戻せず、最後の画像のまま残る。文字と画像が両方入っていた時は文字だけ戻る。上限 = pbpaste / pbcopy で往復できる型
// 返らない命令は自分が起動した子だけを止める。出力の口は孫が開けたままにできるので、終わるのを先に待ち、失敗なら出力を待たない
const clipLimit = { timeout: CLIP_TIMEOUT_MS, killSignal: "SIGKILL" } as const;
async function clipOut(cmd: string[], env = process.env): Promise<string | null> {
  const p = Bun.spawn(cmd, { stdout: "pipe", stderr: "ignore", env, ...clipLimit });
  const out = new Response(p.stdout).text();
  return (await p.exited) === 0 ? out : null;
}
async function saveClip(): Promise<string | null> {
  try {
    const info = await clipOut([OSASCRIPT, "-e", "clipboard info"]);
    if (info === null) return null;
    if (!/utf8|«class ut16»|string|\bTEXT\b/.test(info)) return info.trim() === "" || info.trim() === "{}" ? "" : null; // 空 = 空に戻す / 文字以外 = 戻せない
    return await clipOut([PBPASTE], { ...process.env, LANG: "en_US.UTF-8" });
  } catch { return null; }
}
async function restoreClip(txt: string | null) {
  if (txt === null) return;
  try {
    const p = Bun.spawn([PBCOPY], { stdin: "pipe", stdout: "ignore", stderr: "ignore", env: { ...process.env, LANG: "en_US.UTF-8" }, ...clipLimit });
    p.stdin.write(txt); p.stdin.end();
    await p.exited;
  } catch {}
}
async function attach(t: Target, path: string): Promise<string | null> {
  if (!(await Bun.file(path).exists())) return `image not found: ${path}`;
  const before = await imagesInDraft(t);
  const o = Bun.spawn([OSASCRIPT, "-e", `set the clipboard to (read (POSIX file "${path}") as «class ${CLIP_CLASS[path.split(".").pop()!]}»)`], { stdout: "ignore", stderr: "pipe", ...clipLimit });
  const oerr = new Response(o.stderr).text(), ocode = await o.exited;
  if (o.signalCode) return `写真をクリップボードに載せる命令を止めました (osascript が ${CLIP_TIMEOUT_MS / 1000} 秒返らない)`;
  if (ocode !== 0) return `osascript exit ${ocode}: ${(await oerr).trim()}`;
  const v = await typeInto(t, "\x16");
  if (v.code !== 0) return failure(t, v);
  for (const t0 = Date.now(); Date.now() - t0 < 10_000; await Bun.sleep(150)) { // 回数でなく時間で区切る (orca terminal read 自体に時間がかかる)
    if ((await imagesInDraft(t)) > before) return null;
  }
  return "画像が端末に入らなかった (10 秒待っても [Image #N] が増えない)";
}
// 画像を順に貼る。貼り終えたら (失敗しても) クリップボードの文字を戻す。失敗した理由か null を返す
let clipQueue = Promise.resolve(), clipJobs = 0;
export async function attachImages(t: Target, paths: string[]): Promise<string | null> {
  if (!paths.length) return null;
  // 別の送信が照合中のクリップボードを上書きしないよう、復元まで待つ。
  const previous = clipQueue, { promise, resolve } = Promise.withResolvers<void>();
  clipQueue = promise;
  const queued = clipJobs++ > 0;
  let clip: string | null = null;
  try {
    // 列で待つ送信だけ、並んだ時の会話を控え、順番が来たら替わっていないかを確かめる (替わっていれば beforeWait の返す関数が投げる)
    const [unmoved] = await Promise.all([queued ? t.beforeWait?.() : undefined, previous]);
    await unmoved?.();
    clip = await saveClip();
    for (const p of paths) {
      const why = await attach(t, p);
      if (why) {
        if (t.verifyAsk) await t.verifyAsk();
        return why;
      }
    }
    return null;
  } finally {
    try { await restoreClip(clip); } finally { clipJobs--; resolve(); }
  }
}

// 書きかけの読み方は場所ごと (parts.ts の screen の口)。読めない時は null
export async function inputDraft(t: Target): Promise<boolean | null> {
  const d = await inputText(t);
  return d === null ? null : d !== "";
}
// 入力欄の書きかけの字 (空白を除く)。"" = 空 / null = 読めない
export async function inputText(t: Target): Promise<string | null> {
  try {
    return await placeAt(t).screen(t, "draft");
  } catch {
    return null;
  }
}

// 本文を打って Enter で送る (本文が空なら Enter だけ)。retry = Enter を送り直した時だけ { stuck: 送り直しても欄に残ったか }。
// 本文を打った直後に Enter を送ると、Claude Code が本文を取り込み終える前に Enter が届き、送信されずに本文が入力欄に残ることがあった
// (2026-11 user: Cmd+Enter が時々効かない)。入力欄に本文が見えてから Enter を送り、送った後に欄が空にならなければ 1 回だけ Enter を送り直す。
// 入力欄が読めない時 (Claude Code の画面の形が違う・読み取りの失敗) は確かめずに少し待って送る (今までどおり送る側に倒す)。
// Enter を 2 回送っても二重送信にはならない: 1 回目が効いていれば 2 回目は空の欄への Enter で何も起きない。
// ponytail: Orca の --screen は薄字の入力例も書きかけに見えるので、送信後に入力例が出る画面では送り直しが 1 回余計に出る (空の欄への Enter なので害は無い)
export async function submit(t: Target, text: string): Promise<Run & { retry?: { stuck: boolean }; typed?: boolean }> {
  const until = async (want: boolean): Promise<boolean | null> => {
    for (const t0 = Date.now(); ; await Bun.sleep(ENTER_POLL_MS)) {
      const d = await inputDraft(t);
      // Enter の後に読んだ欄が元の会話のものか確かめてから、受付済みとみなす。
      if (!want && t.verifyAsk) await t.verifyAsk();
      if (d === null || d === want || Date.now() - t0 >= ENTER_WAIT_MS) return d;
    }
  };
  let r: Run = text ? await typeInto(t, text) : { out: "", err: "", code: 0 };
  const typed = r.code === 0 && !!text; // 本文は打てた (この後 Enter だけ落ちたら、本文は欄に残っている)
  const shown = r.code === 0 && text ? await until(true) : null;
  if (r.code === 0 && text) await Bun.sleep(shown ? ENTER_SETTLE_MS : ENTER_BLIND_MS);
  // orca は失敗理由を stdout の JSON に出し stderr が空のことがある (terminal_not_writable、2026-09-29 実測)
  if (r.code === 0) {
    r = await typeInto(t, "\r", "enter");
    if (t.verifyAsk && r.code === 0 && !shown) await t.verifyAsk();
  }
  if (r.code === 0 && shown && (await until(false))) {
    r = await typeInto(t, "\r", "enter");
    const stuck = r.code === 0 ? await until(false) : null;
    return { ...r, typed, retry: { stuck: stuck === true } };
  }
  return { ...r, typed };
}

// 本文を打てた時の会話と文をメモリだけに残す。起こし直した後の書きかけには触らない。
const agyLeft = new Map<string, { sid: string; text: string }>();
const agyBusy = new Set<string>();
const AGY_LEFT = "Enter は押していません。文は Antigravity の入力欄に残っています";
const AGY_UNSURE = "届いたか分かりません。送り直す前に Antigravity の入力欄を確かめてください";
type LeftInBox = "unread" | "changed" | "box" | "after" | "type" | "enter";

// 照合できなかった時も、間を置いて欄を 2 回読む所からやり直す。
async function enterAgy(t: Target, want: string, typedAt?: number): Promise<Run | null> {
  const limit = typedAt === undefined ? Infinity : typedAt + AGY_INPUT_MAX_MS;
  let end = Math.min((typedAt ?? performance.now()) + ENTER_WAIT_MS, limit);
  let longest = 0;
  let last: Run | null = null;
  do {
    last = null;
    const draft = await inputText(t);
    const now = performance.now();
    if (now >= limit) return null;
    // 本文を打った直後だけ、先頭から一致する字がこれまでより増えた分だけ待ち直す。
    if (typedAt !== undefined && draft && draft.length > longest && want.startsWith(draft)) {
      longest = draft.length;
      end = Math.min(now + ENTER_WAIT_MS, limit);
    }
    if (draft === want) {
      await Bun.sleep(ENTER_SETTLE_MS);
      if (performance.now() >= limit) return null;
      if (await inputText(t) === want && performance.now() < limit) {
        last = await typeInto(typedAt === undefined ? t : { ...t, agyEnterDeadline: limit }, "\r");
        if (last.late) return null;
        if (last.stale !== "unread") return last;
      }
    }
    if (performance.now() < end) await Bun.sleep(ENTER_POLL_MS);
  } while (performance.now() < end);
  return last;
}

export async function submitAgy(t: Target, text: string): Promise<Run & { status?: number; leftInBox?: LeftInBox; unsure?: boolean }> {
  const key = `${t.sock ?? ""}|${t.pane}`, sid = t.agySession!, want = squash(text);
  const stop = (err: string, leftInBox?: LeftInBox, status = 409) => ({ code: 1, out: "", err, status, leftInBox, unsure: err.endsWith(AGY_UNSURE) });
  if (agyBusy.has(key)) return stop("この Antigravity へは送信中です");
  agyBusy.add(key);
  // herdr の出力や例外には本文が含まれ得るので、失敗した操作だけを伝える。
  let step: "type" | "enter" = "type";
  const failed = () => stop(`herdr への送信に失敗しました。${AGY_UNSURE}`, step, 502);
  try {
    const box = await inputText(t);
    let typedAt: number | undefined;
    if (box === null) return stop("Antigravity の入力欄を読めないので、何も打っていません。端末で入力欄の文を送るか消してから、もう一度送ってください。空でも止まる時は端末から送ってください");
    if (box === "") {
      agyLeft.delete(key);
      const r = await typeInto(t, text);
      typedAt = performance.now();
      if (r.stale) return stop(r.err);
      if (r.code !== 0) return failed();
      agyLeft.set(key, { sid, text });
    } else {
      const left = agyLeft.get(key);
      // 折り返しを除くのは画面だけ。送り直す文は空白・改行まで比べる。
      if (left?.sid !== sid || left.text !== text || box !== want) return stop("Antigravity の入力欄に文が残っているので、何も打っていません。端末で送るか消してから、もう一度送ってください");
    }

    step = "enter";
    for (let attempt = 1; ; attempt++) {
      const r = await enterAgy(t, want, attempt === 1 ? typedAt : undefined);
      if (!r || r.stale) {
        const why = r?.err ?? "Antigravity の入力欄が送る文と同じか確かめられません";
        return stop(`${why}。${attempt === 1 ? AGY_LEFT : AGY_UNSURE}`, r?.stale ?? (attempt === 1 ? "box" : "after"));
      }
      if (r.code !== 0) return failed();
      const end = Date.now() + ENTER_WAIT_MS;
      let draft = await inputText(t);
      while (draft !== "" && Date.now() < end) {
        await Bun.sleep(ENTER_POLL_MS);
        draft = await inputText(t);
      }
      // 返事の最中に欄を読めない時も、これまでどおり届いた扱い。次の書きかけには Enter を押さない。
      if (!draft?.includes(want)) {
        agyLeft.delete(key);
        return r;
      }
      if (draft !== want || attempt === 2) return stop(AGY_UNSURE, "after");
    }
  } catch {
    return failed();
  } finally {
    agyBusy.delete(key);
  }
}
