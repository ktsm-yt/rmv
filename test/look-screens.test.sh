#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。PR では残り時間の分だけ回る (この試験を変えた PR では回る)
# 見た目の切り替え (UI 刷新): 全画面の書き出し (tools/screens/screens.py の 20 画面) を今の見た目と新 (SCREENS_LOOK=new) で撮り、
#  ⅰ PC は幅ごとの外枠の座標、スマホと Fold は行の中身・行メモとまとめ送信枠・畳んだ時に入れ替わる部品を除いた矩形を比較。角丸は tokens の値への変更を許す
#  ⅱ ui/look-new.css の全セレクタが 20 画面のどこかで 1 つ以上の要素に当たる (main でセレクタが変わると、新の上書きだけ黙って外れるため)
#  ⅲ 両方の書き出しで、外れた操作とエラーが無く、画面の型 (html・body の class) が同じ (PC の＋にマウスを乗せた時の展開を除く)
# 実行: bash test/look-screens.test.sh   (bun / uv / playwright の chromium が要る。2 分ほど)。別の木で: RMV_DIR=<木> bash test/look-screens.test.sh
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
NOW="$(date -Iseconds)"  # 両方を同じ時刻で撮る (見本データの時刻の字で並びが動かないように)
SCREENS_NOW="$NOW" uv run --quiet --with playwright python "$A/tools/screens/screens.py" "$RMV_DIR" "$TMP/old" >/dev/null 2>"$TMP/old.err" || { echo "FAIL 今の見た目を書き出せない"; tail -5 "$TMP/old.err"; exit 1; }
SCREENS_NOW="$NOW" SCREENS_LOOK=new uv run --quiet --with playwright python "$A/tools/screens/screens.py" "$RMV_DIR" "$TMP/new" >/dev/null 2>"$TMP/new.err" || { echo "FAIL 新の見た目を書き出せない"; tail -5 "$TMP/new.err"; exit 1; }

PYTHONDONTWRITEBYTECODE=1 uv run --with playwright python - "$RMV_DIR" "$TMP" "$A/tools/screens" <<'EOF'
import glob, json, os, re, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
root, tmp, compare_dir = sys.argv[1:4]
sys.path.insert(0, compare_dir)
from compare import composer_delta, same_position, tray_delta
fail = 0
def check(label, ok, got=""):
    global fail
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" ({got})"))
    fail += 0 if ok else 1
# ⅲ 書き出しそのもの
o, n = (json.load(open(f"{tmp}/{k}/screens.json")) for k in ("old", "new"))
def key(r):
    h, b = r["class"]
    if r["rec"] == "pc" and r["key"] == "C":
        b = b.replace(" proj-peek", "")
    return r["rec"], r["key"], h, b
check("ⅲ 新の PC は＋でサイドバーを開かない", all("proj-peek" not in r["class"][1] for r in n if r["rec"] == "pc"))
check(f"ⅲ 両方とも 20 画面", len(o) == len(n) == 20, (len(o), len(n)))
check("ⅲ 画面の型 (class) が今と新で同じ", [key(r) for r in o] == [key(r) for r in n], [(key(a), key(b)) for a, b in zip(o, n) if key(a) != key(b)][:3])
check("ⅲ 外れた操作とエラーが無い", all(not r["missed"] and not r["errors"] for r in o + n), [(r["rec"], r["key"], r["missed"], r["errors"][:1]) for r in o + n if r["missed"] or r["errors"]][:3])
# ⅰ 並びと角丸
RAD = {"6px": {"7px", "8px", "10px", "12px"}, "4px": {"7px"}}  # 今の角丸 → 新で替わってよい値 (look-new.css の角丸の節)
els = moved = 0; rad = {}; badrad = []; inner = [0, 0]
small_pc = {f"etc/{key}-rects.json" for key in "CDEF"}
right = lambda rect: rect[0] + rect[2]
bottom = lambda rect: rect[1] + rect[3]
def small_pc_layout(k, x0, y0):
    # 5b: ヘッダートップの下は右パネル・本文エリアを上下に並べ、サイドバーは端に置く。
    boxes = {r[1] or r[0]: r[2:6] for r in y0 if r[1] or r[0] in ("MAIN", "BODY")}
    w, h = boxes["BODY"][2:4]
    chat, main, proj = (boxes[s] for s in ("chat", "MAIN", "proj"))
    check(f"ⅰ {k} ヘッダートップ・右パネル・本文エリア・サイドバー",
          boxes["bar"] == [0, 0, w, 43] and chat[:2] == [0, 43]
          and main[:2] == [0, bottom(chat)] and main[2] == chat[2] and main[3] > 0
          and proj[:2] == [chat[2], 43] and proj[2] > 0 and right(proj) == w
          and bottom(main) == bottom(proj) == h, [boxes[s] for s in ("bar", "chat", "MAIN", "proj")])
    heading, send_to, activity, form = (boxes[s] for s in ("chead", "cchips", "tstat", "cform"))
    parts = [heading, send_to, activity, form]
    within = all(chat[0] <= r[0] < right(r) <= right(chat) and chat[1] <= r[1] < bottom(r) <= bottom(chat) for r in parts)
    ordered = bottom(heading) <= send_to[1] and bottom(send_to) <= activity[1]
    if w < 600:
        arranged = send_to[0] == activity[0] == form[0] and bottom(activity) <= form[1]
    else:
        arranged = send_to[0] == activity[0] and max(right(send_to), right(activity)) <= form[0] and form[1] < activity[1]
    check(f"ⅰ {k} 右パネル内の並び", within and ordered and arranged, parts)
    delta = composer_delta(x0, y0)
    check(f"ⅰ {k} パネル入力欄の高さの増加が 20px 未満", delta < 20, delta)
    check(f"ⅰ {k} 会話チップと画像ギャラリーを隠す", boxes["chips"][2] == boxes["cmedia"][2] == 0)

for f in sorted(glob.glob(f"{tmp}/old/*/*-rects.json")):
    k = os.path.relpath(f, f"{tmp}/old"); x0 = json.load(open(f)); y0 = json.load(open(f"{tmp}/new/{k}"))
    if k.startswith("pc/") or k == "full/A-rects.json":
        # 5a: 広い PC は全列の幅と開始位置が変わる。ヘッダートップと各列が窓をすき間なく埋めるかを見る。
        boxes = {r[1]: r[2:6] for r in y0 if r[1]}
        w, h = next(r[4:6] for r in x0 if r[0] == "BODY")
        columns = sorted(r[2:6] for r in y0 if r[0] == "MAIN" or r[1] in ("proj", "chat"))
        check(f"ⅰ {k} ヘッダートップと 3 列", boxes["bar"] == [0, 0, w, 43] and len(columns) == 3
              and all(y == 43 and height == h-43 and width > 0 for x,y,width,height in columns)
              and [0] + [x+width for x,y,width,height in columns] == [x for x,y,width,height in columns] + [w], columns)
        check(f"ⅰ {k} 会話チップと画像ギャラリーを隠す", boxes["chips"][2] == boxes["cmedia"][2] == 0)
        continue
    if k in small_pc:
        small_pc_layout(k, x0, y0)
        continue
    # 送信先リスト・稼働リストの行の中身 (8 つ目の値が真: 状態アイコン・時刻・答えの頭・名前・ボタン・sup・em) は新で形が替わるので、両方から先に外す。行そのものと箱は残して比べる (UI 刷新 2)
    x, y = [r for r in x0 if not r[7]], [r for r in y0 if not r[7]]; inner[0] += len(x0) - len(x); inner[1] += len(y0) - len(y)
    # 11 番目はステップ 4 の変更範囲。スマホ 1 列で開いた時だけ高さの差が本文エリアにも及ぶ。
    delta = tray_delta(x, y) if k == "sp/E-rects.json" else 0
    x, y = [r for r in x if not r[10]], [r for r in y if not r[10]]
    if len(x) != len(y): check(f"ⅰ {k} 要素の数が同じ", False, (len(x), len(y))); continue
    for p, q in zip(x, y):
        els += 1
        if not same_position(p, q, delta):
            moved += 1
            if moved <= 3: print(f"  動いた {k}: 今 {p} / 新 {q}")
        if p[6] != q[6]:
            rad[f"{p[6]}→{q[6]}"] = rad.get(f"{p[6]}→{q[6]}", 0) + 1
            if q[6] not in RAD.get(p[6], ()): badrad.append((k, p, q))
check(f"ⅰ 変更範囲と許容した縦の移動を除き要素の矩形がスマホと Fold の今と新で一致 (比較 {els} 個。行の中身 今 {inner[0]} 個・新 {inner[1]} 個)", els > 0 and moved == 0 and 0 < inner[0] < els, f"動いた要素 {moved}")
check(f"ⅰ 角丸は今 6px・4px の部品だけが tokens の値に替わる ({rad})", not badrad, badrad[:3])
# ⅱ セレクタの当たり。見本データに出ない部品は名指しで外し、代わりに同じセレクタが今の CSS にまだあるかを字で見る
ABSENT = {  # 見本データ (screens.py) に出ない部品: 何か / 今の CSS に残っているかを見る字
    '#tstat .trow.orca button': ("作業役の『Bot許可』ボタン", '#tstat .trow.orca button'),
    '#tstat .trow.ask button': ("回答ボタン", '#tstat .trow.ask button'),
    '.cpdf': ("パネル入力欄に添付した PDF", '.cpdf'),
    '.cimg img': ("パネル入力欄に添付した画像", '.cimg img'), '.cimg video': ("パネル入力欄に添付した動画", '.cimg video'),
    '#reply .pic .nopic': ("本文エリアの絵が無い時の枠", ':is(#reply, #spanel .a) .pic .nopic'), '#spanel .a .pic .nopic': ("サイドチャットの絵が無い時の枠", ':is(#reply, #spanel .a) .pic .nopic'),
    '#margin input': ("余白の行メモの入力 (今は textarea だけ)", '#margin input'),
    # UI 刷新 2: 見本の 20 画面に出ない状態アイコン・Bot の行の名前・選んだ行・開いた稼働リスト。どれも test/look.test.sh (例 1・2・4) か test/bot-bulb.test.sh で実際に描いて見る
    '#cchips .chip > i.wait': ("送信先リストの入力待ちの状態アイコン", 'i.wait'),
    '#cchips .chip > i.wait::before': ("送信先リストの入力待ちの状態アイコンの形", 'i.wait'),
    '#tstat .trow > i.wait': ("稼働リストの入力待ちの状態アイコン", 'i.wait'),
    '#tstat .trow > i.wait::before': ("稼働リストの入力待ちの状態アイコンの形", 'i.wait'),
    '#cchips .chip > i.bg': ("送信先リストの裏で待ちの状態アイコン", 'i.bg'),
    '#cchips .chip > i.bg::before': ("送信先リストの裏で待ちの状態アイコンの形", 'i.bg'),
    '#tstat .trow > i.bg': ("稼働リストの裏で待ちの状態アイコン", 'i.bg'),
    '#tstat .trow > i.bg::before': ("稼働リストの裏で待ちの状態アイコンの形", 'i.bg'),
    '#cchips .chip > i.hold': ("送信先リストの作業待ちの状態アイコン", 'i.hold'),
    '#cchips .chip > i.hold::before': ("送信先リストの作業待ちの状態アイコンの形", 'i.hold'),
    '#tstat .trow > i.hold': ("稼働リストの作業待ちの状態アイコン", 'i.hold'),
    '#tstat .trow > i.hold::before': ("稼働リストの作業待ちの状態アイコンの形", 'i.hold'),
    '#cchips .chip > i.busy': ("送信先リストの作業中の状態アイコン", 'i.busy'),
    '#tstat .trow > i.busy': ("稼働リストの作業中の状態アイコン", 'i.busy'),
    '#cchips .chip > i.idle': ("送信先リストの静かの状態アイコン", 'i.idle'),
    '#tstat .trow > i.idle': ("稼働リストの静かの状態アイコン", 'i.idle'),
    '#cchips .chip > b': ("PC の送信先リストの Bot の行の名前", '#cchips .chip b'),
    '#cchips .chip.on:not(.mbot):not(:has(.live-codex-label))': ("PC の送信先リストの選んだ行", '.chip.on'),
    '#tstat .lives:not(.fold) .lmore span::after': ("開いた稼働リストの上向きの山形", '#tstat .lmore'),
    '#cact .q:not(:is([data-t="A"], [data-t="B"], [data-t="C"], [data-t="全て推奨"], [data-t="続き"], [data-t="/compact"], [data-t="/exit"]))': ("クイックボタンの任意の文 (test/look.test.sh)", '#cact .q'),
}
css = re.sub(r"/\*.*?\*/", "", Path(root, "ui/look-new.css").read_text(), flags=re.S)
sels = [s.strip() for blk in re.findall(r"([^{}]+)\{", css) for s in re.split(r",(?![^()]*\))", blk) if not blk.strip().startswith(("@media", "@container"))]
query = {s: re.sub(r":(?:hover|focus-visible|focus-within|focus|active|disabled)\b", ":where(*)", re.sub(r"::?(before|after|placeholder|backdrop)\b", "", s.replace(":not(:disabled)", ":enabled"))) for s in sels}
files = sorted(glob.glob(f"{tmp}/new/*/[A-F].html"))
hit = {s: 0 for s in sels}
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page()
    for f in files:
        pg.goto(Path(f).as_uri())
        # 固めた HTML で未読、空の画像ギャラリー、左に開いたサイドバー、畳んだ右パネルのセレクタも調べる。
        for variant in range(2 if f.endswith(("/pc/B.html", "/etc/C.html", "/etc/F.html")) else 1):
            if variant:
                if f.endswith("/etc/F.html"):
                    # 画像を付けて稼働リストを開いた時。実際の操作は look-frame で検査する。
                    pg.evaluate("""() => {
                      document.querySelector('#cimgs').hidden = false;
                      document.querySelector('#tstat .lives').classList.remove('fold');
                    }""")
                elif f.endswith("/etc/C.html"):
                    pg.evaluate("""() => {
                      document.documentElement.classList.add('proj-left');
                      document.body.classList.remove('proj-closed');
                      document.body.classList.add('chat-closed');
                    }""")
                else:
                    pg.evaluate("""() => {
                      document.querySelector('[data-view=main]').classList.add('unread');
                      document.querySelector('#proj').toggleAttribute('data-images', true);
                      document.querySelector('#cmedia').replaceChildren();
                      // フォルダの絞り・開閉、終了と裏で待つ会話の色。実際の操作は look-frame で検査する。
                      document.querySelector('.tree-folder .prow').classList.add('on');
                      document.querySelector('[data-fold]').setAttribute('aria-expanded', 'false');
                      document.querySelector('.tree-session').classList.add('dead');
                      document.querySelector('.tree-session time').className = 'bg';
                    }""")
            counts = pg.evaluate("ss => ss.map(s => document.querySelectorAll(s).length)", list(query.values()))
            for s, count in zip(query, counts): hit[s] += count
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
