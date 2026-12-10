// 『決めること』の行を選択肢ボタンに切り分ける決まり (index.html の splitChoices) の試験。押す動きは test/choice-chips.test.sh
import { expect, test } from "bun:test";

const html = await Bun.file(`${import.meta.dir}/../ui/render.js`).text();
const source = html.match(/function splitChoices\(t\) \{[\s\S]*?\n\}\n/)?.[0];
if (!source) throw new Error("splitChoices not found in index.html");
type Split = { head: string; choices: { text: string; rec: boolean; sep: string }[] } | null;
const splitChoices = new Function(`${source}; return splitChoices`)() as (t: string) => Split;

// 選択肢ボタンの字と推奨の印。選択肢ボタンにしない行は null
const chips = (t: string) => splitChoices(t)?.choices.map((c) => (c.rec ? `${c.text}*` : c.text)) ?? null;
// 切った片をつなぐと元の行に戻る (引用・読み上げの字を今と同じにするため)
const joined = (t: string) => { const s = splitChoices(t)!; return s.head + s.choices.map((c) => c.text + (c.rec ? " (推奨)" : "") + c.sep).join(""); };

const CASES: [string, string, string[] | null][] = [
  ["1 例の行", "ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く / 3-D このまま出す", ["3-B あなたが 1 行流す*", "3-C 今月は手で書く", "3-D このまま出す"]],
  ["2 選択肢が 2 つ", "ⅰ 札の色: 赤 / 青", ["赤", "青"]],
  ["3 『: 』が無い", "ⅰ 赤 / 青 のどちらにするか", null],
  ["3b 『 / 』が無い", "ⅰ 取り込み: 待つか、今やるか", null],
  ["4 問いの中に『 / 』", "ⅰ 入出力 / 表示の分け方: A 分ける / B 分けない", ["A 分ける", "B 分けない"]],
  ["4b 問いの中に空白の無い『/』", "ⅰ A/B 試験: 残す / 消す", ["残す", "消す"]],
  ["5 問いにパス", "ⅰ /Users/x/docs/a.png を差し替えるか: 差し替える / そのまま", ["差し替える", "そのまま"]],
  ["5b 選択肢に URL", "ⅰ 見本: https://example.com/a/b を使う / 使わない", ["https://example.com/a/b を使う", "使わない"]],
  ["5c 選択肢がパス", "ⅰ 置き場: docs/a.png / docs/b.png", ["docs/a.png", "docs/b.png"]],
  ["6 推奨が先頭", "ⅰ 版: A 0.32.0 (推奨) / B 0.31.3", ["A 0.32.0*", "B 0.31.3"]],
  ["時刻の『:』では切らない", "ⅰ 11:30 に流すか: 流す / 流さない", ["流す", "流さない"]],
  ["空の選択肢があれば札にしない", "ⅰ 札の色:  / 青", null],
];

for (const [name, line, want] of CASES) {
  test(name, () => {
    expect(chips(line)).toEqual(want);
    if (want) expect(joined(line)).toBe(line);
  });
}

test("問いの部分は最後の『: 』まで", () => {
  expect(splitChoices("ⅰ 設定診断の行: 3-B あなたが 1 行流す (推奨) / 3-C 今月は手で書く")!.head).toBe("ⅰ 設定診断の行: ");
  expect(splitChoices("ⅰ 入出力 / 表示の分け方: A 分ける / B 分けない")!.head).toBe("ⅰ 入出力 / 表示の分け方: ");
});
