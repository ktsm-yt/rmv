// 右パネルの文脈の量の色 (ui/chat.js の showCtx) の試験。色は % でなく used のトークン数で決める (黄 30 万〜・赤 50 万〜)
// CHAT_JS=<file> で読む chat.js を差し替えられる (旧版に当てると FAIL = negative control)
import { expect, test } from "bun:test";

const js = await Bun.file(process.env.CHAT_JS ?? `${import.meta.dir}/../ui/chat.js`).text();
const consts = js.match(/^const CTX_WARN_TOKENS[^\n]*\n/m)?.[0] ?? "";
const kfmt = js.match(/^const kfmt[^\n]*\n/m)?.[0];
const show = js.match(/function showCtx\(c\) \{[\s\S]*?\n\}\n/)?.[0];
if (!kfmt || !show) throw new Error("kfmt / showCtx not found in ui/chat.js");
type Ctx = { used: number; limit: number; pct?: number } | null;
const run = new Function("cctx", `${consts}${kfmt}${show}; return showCtx`);
const view = (c: Ctx) => { const el = { textContent: "", title: "", className: "" }; run(el)(c); return el; };

const CASES: [string, Ctx, string][] = [
  ["299,999 は色なし", { used: 299_999, limit: 1_000_000 }, ""],
  ["300,000 で黄", { used: 300_000, limit: 1_000_000 }, "warn"],
  ["499,999 は黄", { used: 499_999, limit: 1_000_000 }, "warn"],
  ["500,000 で赤", { used: 500_000, limit: 1_000_000 }, "crit"],
  ["% が 47 でも 30 万未満なら色なし (189k / 40 万)", { used: 189_000, limit: 400_000 }, ""],
  ["state/ctx の pct が 80 でも 30 万未満なら色なし", { used: 250_000, limit: 400_000, pct: 80 }, ""],
  ["% が 80 でも 30 万台は黄 (320k / 40 万)", { used: 320_000, limit: 400_000 }, "warn"],
  ["null は出さない", null, ""],
];
for (const [name, c, want] of CASES) test(name, () => expect(view(c).className).toBe(want));

test("% の表示は今のまま (189k · 47%)", () => expect(view({ used: 189_000, limit: 400_000 }).textContent).toBe("189k · 47%"));
test("hover に % と色の意味が 1 行ずつ", () => {
  const t = view({ used: 189_000, limit: 400_000 }).title.split("\n");
  expect(t.some((l) => l.startsWith("% = 自動の圧縮が始まる線"))).toBe(true);
  expect(t.some((l) => l.startsWith("色 = ") && l.includes("黄 300k〜・赤 500k〜"))).toBe(true);
});
