// docs/rebuild/rules.md の層が『会話の表』の規則に、どれも番号 (R-0xx) を書いた試験があるか。番号は 1 つずつ書く (『R-001〜020』のような範囲は読まない)
import { expect, test } from "bun:test";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

test("『会話の表』の規則は、全部どれかの試験に番号がある", () => {
  const rules = readFileSync(join(import.meta.dir, "../docs/rebuild/rules.md"), "utf8").split("\n").map((l) => l.split(/(?<!\\)\|/).map((c) => c.trim())).filter((c) => /^R-\d{3}$/.test(c[1] ?? "") && c[4] === "会話の表").map((c) => c[1]);
  const tests = readdirSync(import.meta.dir).filter((n) => /\.test\.(ts|sh)$/.test(n) && n !== "rules-linked.test.ts").map((n) => readFileSync(join(import.meta.dir, n), "utf8")).join("\n");
  const missing = rules.filter((id) => !tests.includes(id));
  console.log(`見た規則 ${rules.length}・番号の無い規則 ${missing.length}`, missing.join(" "));
  expect(rules.length).toBeGreaterThan(0); // 表の読み方が壊れた時
  expect(missing).toEqual([]);
});
