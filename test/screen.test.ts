// screen.ts の入力欄の読み取りを、端末を使わずに画面の文字列だけで試す
import { expect, test } from "bun:test";
import { agyDraftOnScreen, codexDraftOnScreen, draftOnScreen, draftTextOnScreen, dropDim } from "../screen.ts";

const box = (inner: string[]) => ["out", "─────", ...inner, "─────", "  status"];

test("draftOnScreen: 空の欄は false、書きかけは true", () => {
  expect(draftOnScreen(box(["❯ "]))).toBe(false);
  expect(draftOnScreen(box(["❯ 直して"]))).toBe(true);
  expect(draftOnScreen(box(["> 古い版の印"]))).toBe(true);
  expect(draftOnScreen(box(["❯ 1 行目", "  2 行目"]))).toBe(true);
  expect(draftOnScreen(box(["❯ 　 "]))).toBe(false); // 全角空白だけは空
});

test("draftOnScreen: 入力欄が見つからない画面は null", () => {
  expect(draftOnScreen(["no input box"])).toBeNull();
  expect(draftOnScreen(box(["Do you want to proceed?"]))).toBeNull();
  expect(draftOnScreen(box([]))).toBeNull();
});

test("draftOnScreen: 最後の 2 本の罫線の間だけを見る", () => {
  expect(draftOnScreen(["─────", "❯ 前の書きかけ", "─────", "out", ...box(["❯ "])])).toBe(false);
});

test("draftOnScreen: 長い書きかけで上が切れ、上の罫線に『↑ N more』が出た欄も入力欄として読む", () => {
  // 2026-11-20 実機の 20 行・約 1100 字の本文: ❯ の行が上に流れて見えず、欄の先頭は 2 行目から始まる
  const more = (inner: string[]) => ["out", "─── ↑ 1 more ─────", ...inner, "─────", "  status"];
  expect(draftOnScreen(more(["  2行目: 試験 8 回目。返事は『了解』だけ。", "  20行目: 試験 8 回目。", "  "]))).toBe(true);
  expect(draftOnScreen(more(["  ", "　"]))).toBe(false);
  // herdr の色付きの画面: `↑ 1 more` は薄字で、dropDim を通すと罫線の途中の空白になる
  const grey = (s: string) => `\x1b[38;2;136;136;136m${s}\x1b[0m`;
  const herdr = ["out", `${grey("───")} \x1b[2m↑ 1 more\x1b[0m ${grey("─────")}`, "  2行目: 試験 8 回目。", "  ", grey("─────"), "  status"];
  expect(draftOnScreen(herdr.map(dropDim))).toBe(true);
  // ❯ の無い欄を読むのは `↑ N more` の罫線の時だけ。見出しの付いた罫線 (履歴の呼び出し) は今までどおり ❯ を要る
  expect(draftOnScreen(["out", "─── History 3/9 ───", "  2 行目", "─────", "  status"])).toBeNull();
});

const grey = (s: string) => "\x1b[0m\x1b[38;5;8m" + s + "\x1b[0m";
const prompt = "\x1b[0m\x1b[38;5;12m>\x1b[0m ";
const rule = grey("─".repeat(206));
const agyBox = (first: string, ...rest: string[]) =>
  [rule, prompt + first, ...rest, rule, "  status"].join("\r\n");

test("agyDraftOnScreen: 上下の罫線に切れ目や見出しがある欄は読まない", () => {
  for (const lines of [
    ["─── ↑ 1 more ───", "  下", "─────"],
    ["───  ───", "  下", "─────"],
    ["─── History ───", "❯ 下", "─────"],
    ["─────", "❯ 下", "─── ↓ 1 more ───"],
  ]) {
    expect(draftTextOnScreen(lines)).toBe("下");
    const [top, , bottom] = lines;
    const width = Math.max(top.length, bottom.length);
    expect(agyDraftOnScreen([grey(top.padEnd(width, "─")), prompt + "下", grey(bottom.padEnd(width, "─"))].join("\n"))).toBeNull();
  }
  expect(agyDraftOnScreen(agyBox("上", "  下"))).toBe("上下");
  expect(agyDraftOnScreen(agyBox(""))).toBe("");
});

test("agyDraftOnScreen: 空と灰色の案内 1 行だけが空欄", () => {
  const narrow = grey("─".repeat(149));
  expect(agyDraftOnScreen([narrow, prompt, narrow].join("\n"))).toBe("");
  const hint = "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)";
  expect(agyDraftOnScreen(agyBox(grey(hint)))).toBe("");
  expect(agyDraftOnScreen(agyBox(hint))).toBe("Automode:edits&safecommandsauto-approved(shift+tabtocycle)");
  for (const first of [grey("別の案内"), "前" + grey(hint), grey(hint) + "後", grey(hint).replace(";8m", ";7m"), " ", "　"]) {
    expect(agyDraftOnScreen(agyBox(first))).toBeNull();
  }
  expect(agyDraftOnScreen(agyBox("", "  " + grey(hint)))).toBeNull();
  expect(agyDraftOnScreen(agyBox(grey(hint), "  "))).toBeNull();
  expect(agyDraftOnScreen(agyBox("", "  "))).toBeNull();
  expect(agyDraftOnScreen(agyBox(" ", "  下"))).toBeNull();
});

const bootEmpty = "\x1b[0m\x1b[38;5;12m>\x1b[0m";
const bootPrompt = "\x1b[0m\x1b[38;5;12m> \x1b[0m";
const bootHint = "\x1b[38;5;8mAuto mode: edits & safe commands auto-approved (shift+tab to cycle)\x1b[0m";

test("agyDraftOnScreen: 起動直後の空欄", () => {
  const narrow = grey("─".repeat(149));
  expect(agyDraftOnScreen([narrow, bootEmpty, narrow].join("\r\n"))).toBe("");
});

test("agyDraftOnScreen: 起動直後の灰色の案内", () => {
  expect(agyDraftOnScreen([rule, bootPrompt + bootHint, rule].join("\r\n"))).toBe("");
});

test("agyDraftOnScreen: 起動直後の形と違う行・複数行・欠けた枠は読まない", () => {
  for (const line of [
    bootEmpty + "本文", bootPrompt + bootHint.slice(0, 24),
    bootPrompt + bootHint.replace(";8m", ";7m"), bootPrompt + "前" + bootHint, bootPrompt + bootHint + "後",
  ]) expect(agyDraftOnScreen([rule, line, rule].join("\r\n"))).toBeNull();
  for (const line of [bootEmpty, bootPrompt + bootHint]) {
    expect(agyDraftOnScreen([rule, line, "  下", rule].join("\r\n"))).toBeNull();
    expect(agyDraftOnScreen([rule, line].join("\r\n"))).toBeNull();
  }
});

test("agyDraftOnScreen: 区切りの空白の色が青でも色なしでも同じに読む", () => {
  const hint = "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)";
  for (const head of [bootPrompt, prompt]) {
    const read = (body: string, ...rest: string[]) =>
      agyDraftOnScreen([rule, head + body, ...rest, rule].join("\r\n"));
    expect(read("本文")).toBe("本文");
    expect(read("")).toBe("");
    expect(read(bootHint)).toBe("");
    expect(read("\x1b[0m" + bootHint)).toBe("");
    expect(read("字")).toBe("字");
    expect(read("日", "  本語", "", "  ───", "  exa", "  mple🍎")).toBe("日本語───example🍎");
    expect(read("> 本文")).toBe(">本文");
    expect(read(hint)).toBe("Automode:edits&safecommandsauto-approved(shift+tabtocycle)");
    for (const body of [
      " ", "　", grey("↑ 47 more lines"), grey(hint.slice(0, -1)) + ")",
      "本\x1b[2K文", "本\t文", "\x1b[38;5;7m本文", "\x1b[1m本文", "\x1b[2m本文",
      "\x1b[48;5;8m本文", "\x1b[34m本文", "\x1b[38;2;1;2;3m本文",
    ]) expect(read(body)).toBeNull();
    expect(read("上", " 下")).toBeNull();
    expect(read("上", "  " + grey("下"))).toBeNull();
    expect(read(bootHint, "  下")).toBeNull();
    expect(agyDraftOnScreen([rule, head.replace(";12m", ";7m") + "本文", rule].join("\n"))).toBeNull();
  }
  expect(agyDraftOnScreen([rule, bootEmpty + grey(" ") + "本文", rule].join("\n"))).toBeNull();
  const border = "\x1b[0;38;5;8m" + "─".repeat(206) + "\x1b[m";
  expect(agyDraftOnScreen([border, "\x1b[0;38;5;12m> \x1b[39m本\x1b[m文", rule].join("\n"))).toBe("本文");
});

test("agyDraftOnScreen: 本文の罫線・空行・折り返しを最後の枠の中で読む", () => {
  expect(agyDraftOnScreen(agyBox("上", "  ───", "  ─── 見出し ───", "  下"))).toBe("上──────見出し───下");
  expect(agyDraftOnScreen(agyBox("───", "  本文"))).toBe("───本文");
  expect(agyDraftOnScreen(agyBox("─".repeat(203), "  ───"))).toBe("─".repeat(206));
  const old = agyBox("古い文") + "\r\n─────\r\n";
  expect(agyDraftOnScreen(old + agyBox("日", "  本語", "", " ", "  ", "  exa", "  mple🍎"))).toBe("日本語example🍎");
  expect(agyDraftOnScreen(agyBox("本文").replaceAll("\r", ""))).toBe("本文");
});

test("agyDraftOnScreen: 欠けた枠・印や字下げの違い・制御列・上が切れた欄は読まない", () => {
  for (const lines of [
    [prompt], [rule, prompt], [rule, rule], [rule, prompt, grey("─".repeat(149))],
    [grey("──"), grey("───"), prompt, grey("─────")], [" " + rule, prompt, " " + rule],
    ["─────", prompt, "─────"], [rule, "> 本文", rule], [rule, prompt.trimEnd() + "本文", rule],
    [rule, prompt + "上", " 下", rule], [rule, prompt + "上", "  下\x1b[2K", rule],
    [rule, prompt + grey("↑ 47 more lines"), "  末尾", rule],
  ]) expect(agyDraftOnScreen(lines.join("\r\n"))).toBeNull();
});

test("dropDim: 薄字 (SGR 2) と制御列を落とし、色指定の中の 2 は薄字と数えない", () => {
  expect(dropDim("❯ \x1b[2mTry \"fix\"\x1b[22m")).toBe("❯ ");
  expect(dropDim("\x1b[38;2;2;2;2m直して\x1b[0m")).toBe("直して");
  expect(dropDim("\x1b[2ma\x1b[0mb")).toBe("b");
  expect(dropDim("\x1b]8;;http://x\x07link\x1b]8;;\x07")).toBe("link");
});

test("draftOnScreen + dropDim: 新しい会話の薄字の入力例は書きかけにしない", () => {
  expect(draftOnScreen(box(["❯ \x1b[2mTry \"refactor\"\x1b[0m"]).map(dropDim))).toBe(false);
});

const codex = (input: string[], status = "  gpt-5 high · ~/x", tail = "  ? for shortcuts") => ["out", ...input, "", status, tail].join("\n");

test("codexDraftOnScreen: 空の欄は false、書きかけは true", () => {
  expect(codexDraftOnScreen(codex(["› "]))).toBe(false);
  expect(codexDraftOnScreen(codex(["› 直して"]))).toBe(true);
  expect(codexDraftOnScreen(codex(["› 1 行目", "  2 行目"]))).toBe(true);
});

test("codexDraftOnScreen: 状態表示が無い・確認画面は null", () => {
  expect(codexDraftOnScreen("out\n› 選択肢\n")).toBeNull();
  expect(codexDraftOnScreen(codex(["› "], "  something else"))).toBeNull();
  expect(codexDraftOnScreen("no marker")).toBeNull();
});
