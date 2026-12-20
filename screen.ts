// 端末の画面 (文字列) から入力欄の書きかけを読む。読むだけで何も打たない純粋な関数だけを置く (test/screen.test.ts で直接試す)。
// Claude Code の入力欄 = 画面の最後の 2 本の罫線 (─ で始まる行) の間で、先頭の行が ❯ (古い版は >) で始まる。true = 書きかけあり / false = 空 / null = 入力欄が見つからない。
// ponytail: 画面の見た目で判定する。Claude Code が入力欄の形を変えたら null (打たない) で止まる。
// 新しい会話の入力欄に薄字 (SGR 2) で出る入力例 (`Try "…"`) は、herdr では色付きで読んで dropDim で落とす。Orca の --screen は色を返さないので、入力例も書きかけに見えて『打たない』側に倒れる
export function draftOnScreen(lines: string[]): boolean | null {
  const d = draftTextOnScreen(lines);
  return d === null ? null : d !== "";
}
// 入力欄の書きかけの字を空白 (改行・折り返しの字下げ・全角空白) を除いて返す。"" = 空 / null = 入力欄が見つからない。読み方は draftOnScreen と同じ
export function draftTextOnScreen(lines: string[]): string | null {
  const rules = lines.flatMap((l, i) => (/^\s*─{3}/.test(l) ? [i] : []));
  if (rules.length < 2) return null;
  const box = lines.slice(rules[rules.length - 2] + 1, rules[rules.length - 1]);
  // 長い書きかけは上が切れて ❯ の行が見えず、上の罫線が `─── ↑ 1 more ───` になる。その時は ❯ が無くても入力欄として読む。
  // `↑ 1 more` は薄字なので、herdr の色付きの画面を dropDim に通すと `───  ───` (罫線の途中に空白 2 つ) だけが残る
  // ponytail: herdr の経路では上の罫線の薄字の見出しは何でも空白になり `↑ N more` と区別できない。別の薄字の見出しが出る画面が見つかったら、罫線の行だけ dropDim の前の文字で読む
  const cut = /^\s*─{3} (?:↑ \d+ more)? ─/.test(lines[rules[rules.length - 2]]);
  if (!box.length || (!cut && !/^\s*[❯>]/.test(box[0]))) return null;
  return squash(box.join("").replace(/^\s*[❯>]/, ""));
}
export const squash = (s: string) => s.replace(/[\s ]/g, ""); // 空白を除く (入力欄の字と送る本文を比べる時は両方に通す)

function agyLine(line: string) {
  let text = "";
  let color: number | null = null;
  const colors: (number | null)[] = [];
  for (const [, index, ch] of line.matchAll(/\x1b\[(?:0?|39|(?:0;)?38;5;(\d{1,3}))m|(.)/gsu)) {
    if (ch === undefined) {
      color = index === undefined ? null : Number(index);
      if (color !== null && color > 255) return null;
    } else {
      if (/\p{Cc}/u.test(ch)) return null;
      text += ch;
      colors.push(color);
    }
  }
  return { text, colors };
}

// agy 1.6.1 で実測。青い > の後の空白は会話の前は色なし、会話の後は青。灰色の枠の中で本文は色なし、案内は全文が灰色。
export function agyDraftOnScreen(screen: string): string | null {
  const lines = screen.split(/\r?\n/).map(agyLine);
  const rules = lines.flatMap((l, i) => l && /^─+$/.test(l.text) && l.colors.every(c => c === 8) ? [i] : []);
  if (rules.length < 2) return null;
  const [top, bottom] = rules.slice(-2);
  if (lines[top]!.text !== lines[bottom]!.text) return null;
  const [first, ...rest] = lines.slice(top + 1, bottom);
  if (!first || first.text[0] !== ">" || first.colors[0] !== 12) return null;
  if (first.text === ">") return rest.length ? null : "";
  if (first.text[1] !== " " || (first.colors[1] !== 12 && first.colors[1] !== null)) return null;

  let text = first.text.slice(2);
  const colors = first.colors.slice(2);
  const hint = "Auto mode: edits & safe commands auto-approved (shift+tab to cycle)";
  if (!rest.length && (!text || (text === hint && colors.every(c => c === 8)))) return "";
  if ((text && !text.trim()) || colors.some(c => c !== null)) return null;
  for (const line of rest) {
    if (!line || line.colors.some(c => c !== null) || (line.text.trim() && !line.text.startsWith("  "))) return null;
    text += line.text;
  }
  return squash(text) || null;
}

// 色付きの 1 行 (herdr pane read --format ansi) から薄字 (SGR 2) の文字と制御列を落とす。38;2;r;g;b などの色指定の中の 2 は薄字と数えない
export function dropDim(line: string): string {
  let dim = false;
  let out = "";
  for (const m of line.matchAll(/\x1b\[([0-9;:]*)m|\x1b\[[0-9;:?]*[A-Za-z]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|([^\x1b]+)/g)) {
    if (m[2] !== undefined) { if (!dim) out += m[2]; continue; }
    if (m[1] === undefined) continue;
    const ps = m[1].split(/[;:]/);
    for (let i = 0; i < ps.length; i++) {
      const p = ps[i];
      if (p === "" || p === "0" || p === "22") dim = false;
      else if (p === "2") dim = true;
      else if (p === "38" || p === "48" || p === "58") i += ps[i + 1] === "5" ? 2 : ps[i + 1] === "2" ? 4 : 0;
    }
  }
  return out;
}
export function codexDraftOnScreen(screen: string): boolean | null {
  const raw = screen.split("\n"), plain = raw.map((line) => line.replace(/\x1b\[[0-9;:?]*[A-Za-z]/g, ""));
  const marker = plain.findLastIndex((line) => /^›(?:\s|$)/.test(line));
  if (marker < 0 || !/^›(?:\s|$)/.test(dropDim(raw[marker]))) return null;
  const separator = plain.findIndex((line, i) => i > marker && !line.trim());
  // Codex 0.169 の入力の後ろには空行と状態表示がある。確認画面の選択肢にも › が出る。
  const status = plain[separator + 1] ?? "";
  const model = /^\s+(?:gpt-|o\d)\S+/.test(status);
  const usage = /\b\d{1,3}% (?:left|used)\b/.test(plain.slice(separator + 1, separator + 4).join(" "));
  const shortcuts = /^\s+(?:← for agents · )?\? for shortcuts\s*$/.test(plain[separator + 2] ?? "");
  if (separator < 0 || !/^\s+\S.* · /.test(status) || !(usage || model)) return null;
  if (raw.slice(marker, separator).map(dropDim).join("").replace(/^›/, "").trim()) return true;
  return usage || shortcuts ? false : null;
}

// Rex の質問・計画の承認 (回答ボタン、place-rex.ts の rexAnswer と一覧が使う)。core.ts を読み込まない純粋な関数なのでここに置く
// 画面の質問・計画の承認のダイアログを読む。null = その形のダイアログが無い・回答ボタンで答えない形 (質問が 2 つ以上・複数選べる・許可待ちの重なり)。
// ダイアログ = 罫線だけの最後の行 (───) より下 (会話に名前が付くと一番下に出る名前入りの罫線は数えない)。上から 質問: (`Planning: …`)・`Ask · <header>`・問い・選択肢 / 計画の承認: `Would you like to proceed?`・選択肢 (2.1.346 の全画面で見た形)。
// 選択肢 = 頭 (❯ と空白を除く) が 1 から続く番号 + `.` の行。最後の 1 つは Claude Code が足す自由に書く行で choices に入れない: 字はカーソルが乗ると薄字になり、端末で打つとその字に替わるので、字でなく位置で決める
// (質問は呼ぶ側が記録の選択肢の数 + 1 と照らし、計画の承認はすぐ下の `shift+tab to approve with this feedback` の行で確かめる)。cursor = ❯ の付いた番号。字は書式の記号 (` や **) もそのまま
export type AskScreen = { kind: "question" | "plan"; q: string | null; choices: string[]; free: number; cursor: number | null };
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
