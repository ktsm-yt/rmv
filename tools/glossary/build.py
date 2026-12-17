"""parts.py + shots.json から docs/glossary.md を作り直し、絵の参照と番号を照合する。docs/glossary/ の絵には触らない。usage: python3 tools/glossary/build.py"""
import json, re
from pathlib import Path
from parts import PARTS, BY, TITLE
D = Path(__file__).resolve().parent; WT = D.parents[1] / "docs"; S = json.loads((D / "shots.json").read_text()); ORDER = list(TITLE); assert set(ORDER) == set(S)
where = {p["key"]: [n for n in ORDER if p["key"] in S[n]["keys"]] for p in PARTS}; cell = lambda s: s.replace("|", "\\|"); cut = sum(p["fuda"] for p in PARTS)
md = f"""# rmv の用語集

画面の部品 {len(PARTS)} 個の呼び名と、会話や操作を指す語をまとめた表。画面のどこかを指す時は、この表の『呼び名』で呼ぶ。番号は絵の番号と同じで、同じ部品は PC・スマホ・Float で同じ番号にしてある。

新しい見た目が標準。従来の見た目の絵も残している。[見た目の切り替え方](config.md)

- 『{BY['main']['rec']}』({BY['main']['n']} 番) は場所の名前。{BY['side']['rec']}に対する元の会話を指す時は『元の会話』と書く。前の呼び名は『本筋』『メイン』
- 『赤ペン』は、行にメモを付けて送る流れの全体を指す語で、部品の名前ではない (番号は無い)。古い文書では{BY['pin']['rec']}を『赤ペン』、{BY['tray']['rec']}を『赤ペン欄』と呼んでいる所がある
- 『前の呼び名』は、古い文書や commit の語から引くための物。同じ語が 2 つ以上の部品を指していた時は、当たる行の全部に書いてある
- 画面の字をそのまま言えば通じる物 (『◀ 前』『次 ▶』『送信』『コピー』『Hand off Main』『新規セッション』『依頼:』など) は入れていない
- 絵は全部、見本のデータで撮った。Float の窓の上の行と一番下の行は、アプリのソースから描いた略図

| 番号 | 呼び名 | 画面に出ている文字 | どこにあって何をする部品か | 前の呼び名 | 出ている絵 |
|---|---|---|---|---|---|
""" + "\n".join("| " + " | ".join(map(cell, [str(p["n"]), p["rec"], p["text"], p["desc"], "、".join(p["old"]), " ".join(f"[{n}](glossary/{n}.png)" for n in where[p["key"]])])) + " |" for p in PARTS) + "\n\n## 絵\n\n" + "\n".join(f"### {n} {TITLE[n]}\n\n![{n}](glossary/{n}.png)\n" for n in ORDER)
(WT / "glossary.md").write_text(md)
# 照合
rows = re.findall(r"^\| (\d+) \|", md, re.M); refs = re.findall(r"\]\(([^)]+)\)", md); pngs = sorted(f.name for f in (WT / "glossary").iterdir())
print("絵の参照", len(refs), "切れた参照", [r for r in refs if not (WT / r).is_file()], "/ 参照の無い絵", [f for f in pngs if f"glossary/{f}" not in refs], "絵", len(pngs))
nums = {BY[k]["n"] for n in ORDER for k in S[n]["keys"]}; print("絵の番号", len(nums), "md の行", len(rows), "差", sorted(nums ^ set(map(int, rows))))
