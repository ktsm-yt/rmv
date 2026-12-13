// R-016 回答ボタン: Rex の画面の質問・計画の承認のダイアログを読む (rexAskOnScreen)。画面は Claude Code 2.1.346 の全画面を Rex 1.0.1 の block (120×50) で写し、
// パスと会話 ID を作り物に置き換えて、ダイアログの少し上から下を残した物 (test/rex-ask-screens)
import { expect, test } from "bun:test";
import { rexAskOnScreen } from "../place-rex.ts";

const at = async (name: string) => rexAskOnScreen(await Bun.file(`${import.meta.dir}/rex-ask-screens/${name}.vt`).text());
const COLORS = ["赤", "青", "緑"], PLAN = ["Yes, and use auto mode", "Yes, manually approve edits"];

test("R-016 質問: 問い・自由に書く行を除いた選択肢・カーソルを読む。計画モードの中の質問 (Planning: の行) も同じ", async () => {
  for (const n of ["ask", "ask-planning"]) expect(await at(n)).toEqual({ kind: "question", q: "好きな色は？", choices: COLORS, free: 4, cursor: 1 });
});
test("R-016 計画の承認: 選択肢 2 つ (3 番の『Tell Claude what to change』は自由に書く行で出さない)。一番下に名前入りの罫線があっても読む", async () => {
  for (const n of ["plan", "plan-named-rule"]) expect(await at(n)).toEqual({ kind: "plan", q: null, choices: PLAN, free: 3, cursor: 1 });
});
test("R-016 自由に書く行にカーソル・字を打った後は cursor が自由に書く行の番号 (押しても打たない側)", async () => {
  expect((await at("ask-free-cursor"))?.cursor).toBe(4);
  expect(await at("ask-free-typed")).toEqual({ kind: "question", q: "好きな色は？", choices: COLORS, free: 4, cursor: 4 });
  expect(await at("plan-free-cursor")).toEqual({ kind: "plan", q: null, choices: PLAN, free: 3, cursor: 3 });
});
test("R-016 書式の記号と長い問い: 字はそのまま、折り返しは空白でつなぐ", async () => {
  const s = await at("format");
  expect([s?.choices, s?.q?.startsWith("`git status` と **太字** を含む質問です。"), s?.q?.replace(/\s/g, "").endsWith("続きます。")]).toEqual([["`npm test`", "**強い**案", "普通"], true, true]);
});
test("R-016 2 問と複数選択の画面、ほかの許可の画面は読まない (null)", async () => {
  expect([await at("multi"), await at("bash-perm"), rexAskOnScreen("")]).toEqual([null, null, null]);
});
