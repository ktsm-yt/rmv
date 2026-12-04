import { expect, test } from "bun:test";
import { readdirSync } from "node:fs";

// docs/rebuild/rules.md で試験が無かった規則のうち、ファイルを読むだけで見られる物 (rmv-e0g)。RMV_DIR で別の写しを読める (壊した写しで赤を見る用)
const dir = process.env.RMV_DIR ?? `${import.meta.dir}/..`;
const read = (p: string) => Bun.file(`${dir}/${p}`).text();
const html = (await read("index.html")).replace(/<!--[\s\S]*?-->/g, ""); // 注釈の『外した』の説明は数えない
const css = (await Promise.all(readdirSync(`${dir}/ui`).filter((f) => f.endsWith(".css")).map((f) => read(`ui/${f}`)))).join("\n") + html;
const js = (await Promise.all(readdirSync(`${dir}/ui`).filter((f) => /\.m?js$/.test(f)).map((f) => read(`ui/${f}`)))).join("\n");

test("R-086: viewport-fit=cover と body 下端の safe-area の余白を使わない (Soul が下のツールバーの分を返し、帯の下が空いた 2026-11-13)", () => {
  expect(html.match(/<meta name="viewport"[^>]*>/)?.[0]).toBeDefined();
  expect(html).not.toContain("viewport-fit");
  expect(css.match(/(^|[\s,}])body[^{,]*\{[^}]*safe-area-inset-bottom/m)).toBeNull();
});

test("R-200: 外から読むのは marked・mermaid・dompurify だけで、どれも CDN の版を x.y.z で固定する", () => {
  const urls = [...(html + js).matchAll(/https?:\/\/[^\s"'`)]+\.m?js\b/g)].map((m) => m[0]);
  expect(urls.map((u) => u.match(/\/npm\/([^@/]+)@/)?.[1]).sort()).toEqual(["dompurify", "marked", "mermaid"]);
  for (const u of urls) expect(u).toMatch(/^https:\/\/cdn\.jsdelivr\.net\/npm\/[a-z]+@\d+\.\d+\.\d+\//);
  expect(Bun.file(`${dir}/package.json`).size).toBe(0); // 依存を入れる package.json を持たない
});
