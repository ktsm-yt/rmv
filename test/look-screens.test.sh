#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。PR では残り時間の分だけ回る (この試験を変えた PR では回る)
# 見た目の切り替え (UI 刷新): 全画面の書き出し (tools/screens/screens.py の 20 画面) を今の見た目と新 (SCREENS_LOOK=new) で撮り、
#  ⅰ 並びが同じ: 全要素の矩形が 0.5px 以内で一致し、角丸は今 6px・4px の部品が tokens の値 (7・8・10・12px) に替わるだけ (0・50%・999px の形は替わらない)
#  ⅱ ui/look-new.css の全セレクタが 20 画面のどこかで 1 つ以上の要素に当たる (main でセレクタが変わると、新の上書きだけ黙って外れるため)
#  ⅲ 両方の書き出しで、外れた操作とエラーが無く、画面の型 (html・body の class) が同じ
# 実行: bash test/look-screens.test.sh   (bun / uv / playwright の chromium が要る。2 分ほど)。別の木で: RMV_DIR=<木> bash test/look-screens.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
NOW="$(date -Iseconds)"  # 両方を同じ時刻で撮る (見本データの時刻の字で並びが動かないように)
SCREENS_NOW="$NOW" uv run --quiet --with playwright python "$A/tools/screens/screens.py" "$RMV_DIR" "$TMP/old" >/dev/null 2>"$TMP/old.err" || { echo "FAIL 今の見た目を書き出せない"; tail -5 "$TMP/old.err"; exit 1; }
SCREENS_NOW="$NOW" SCREENS_LOOK=new uv run --quiet --with playwright python "$A/tools/screens/screens.py" "$RMV_DIR" "$TMP/new" >/dev/null 2>"$TMP/new.err" || { echo "FAIL 新の見た目を書き出せない"; tail -5 "$TMP/new.err"; exit 1; }

uv run --with playwright python - "$RMV_DIR" "$TMP" <<'EOF'
import glob, json, os, re, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
root, tmp = sys.argv[1:3]
fail = 0
def check(label, ok, got=""):
    global fail
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" ({got})"))
    fail += 0 if ok else 1
# ⅲ 書き出しそのもの
o, n = (json.load(open(f"{tmp}/{k}/screens.json")) for k in ("old", "new"))
key = lambda r: (r["rec"], r["key"], r["class"])
check(f"ⅲ 両方とも 20 画面", len(o) == len(n) == 20, (len(o), len(n)))
check("ⅲ 画面の型 (class) が今と新で同じ", [key(r) for r in o] == [key(r) for r in n], [(key(a), key(b)) for a, b in zip(o, n) if key(a) != key(b)][:3])
check("ⅲ 外れた操作とエラーが無い", all(not r["missed"] and not r["errors"] for r in o + n), [(r["rec"], r["key"], r["missed"], r["errors"][:1]) for r in o + n if r["missed"] or r["errors"]][:3])
# ⅰ 並びと角丸
RAD = {"6px": {"7px", "8px", "10px", "12px"}, "4px": {"7px"}}  # 今の角丸 → 新で替わってよい値 (look-new.css の角丸の節)
els = moved = 0; rad = {}; badrad = []
for f in sorted(glob.glob(f"{tmp}/old/*/*-rects.json")):
    k = os.path.relpath(f, f"{tmp}/old"); x = json.load(open(f)); y = json.load(open(f"{tmp}/new/{k}"))
    if len(x) != len(y): check(f"ⅰ {k} 要素の数が同じ", False, (len(x), len(y))); continue
    for p, q in zip(x, y):
        els += 1
        if p[:2] != q[:2] or any(abs(u - v) > 0.5 for u, v in zip(p[2:6], q[2:6])):
            moved += 1
            if moved <= 3: print(f"  動いた {k}: 今 {p} / 新 {q}")
        if p[6] != q[6]:
            rad[f"{p[6]}→{q[6]}"] = rad.get(f"{p[6]}→{q[6]}", 0) + 1
            if q[6] not in RAD.get(p[6], ()): badrad.append((k, p, q))
check(f"ⅰ 全要素の矩形が今と新で一致 (要素 {els} 個を見た)", els > 0 and moved == 0, f"動いた要素 {moved}")
check(f"ⅰ 角丸は今 6px・4px の部品だけが tokens の値に替わる ({rad})", not badrad, badrad[:3])
# ⅱ セレクタの当たり。見本データに出ない部品は名指しで外し、代わりに同じセレクタが今の CSS にまだあるかを字で見る
ABSENT = {  # 見本データ (screens.py) に出ない部品: 何か / 今の CSS に残っているかを見る字
    '#tstat .trow.orca button': ("作業役の『Bot許可』ボタン", '#tstat .trow.orca button'),
    '#tstat .trow.ask button': ("回答ボタン", '#tstat .trow.ask button'),
    '.cpdf': ("パネル入力欄に添付した PDF", '.cpdf'),
    '.cimg img': ("パネル入力欄に添付した画像", '.cimg img'), '.cimg video': ("パネル入力欄に添付した動画", '.cimg video'),
    '#reply .pic .nopic': ("本文エリアの絵が無い時の枠", ':is(#reply, #spanel .a) .pic .nopic'), '#spanel .a .pic .nopic': ("サイドチャットの絵が無い時の枠", ':is(#reply, #spanel .a) .pic .nopic'),
    '#margin input': ("余白の行メモの入力 (今は textarea だけ)", '#margin input'),
}
css = re.sub(r"/\*.*?\*/", "", Path(root, "ui/look-new.css").read_text(), flags=re.S)
sels = [s.strip() for blk in re.findall(r"([^{}]+)\{", css) for s in blk.split(",")]
query = {s: re.sub(r":(hover|focus|active)\b|::?(before|after)\b", "", s) for s in sels}
files = sorted(glob.glob(f"{tmp}/new/*/[A-F].html"))
hit = {s: 0 for s in sels}
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page()
    for f in files:
        pg.goto(Path(f).as_uri())
        for s in sels: hit[s] += pg.evaluate("s => document.querySelectorAll(s).length", query[s])
    b.close()
base = re.sub(r"/\*.*?\*/", "", "".join(Path(root, "ui", x).read_text() for x in ("base.css", "reply.css", "mobile.css")), flags=re.S)
bare = lambda s: re.sub(r'^html(\.[a-z-]+)*\[data-look="new"\](:not\(\.mob\))?\s*', "", s)
zero = [s for s in sels if hit[s] == 0 and bare(s) not in ABSENT]
gone = [s for s in sels if hit[s] == 0 and bare(s) in ABSENT and ABSENT[bare(s)][1] not in base]
check(f"ⅱ look-new.css のセレクタ {len(sels)} 個が {len(files)} 画面のどこかに当たる (見本に出ない {len(ABSENT)} 個は名指しで外した)", len(sels) > 0 and len(files) == 20 and not zero, zero)
check("ⅱ 見本に出ない部品のセレクタが、今の CSS (base・reply・mobile) にまだある", not gone, gone)
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
