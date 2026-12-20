#!/usr/bin/env bash
# 選択肢の比較カードの試験 (rmv-k7u、2026-12-01 user「画像は縦に並べると比較しづらいから、横に並べたい」「表と答えをセットにしたい」)。
# 『N-X: 説明』+ 次の行のパス (か『N-X: 絵なし』) を比較カードにし、同じ N の比較カードを横に並べる。PC と Fold の 2 列 (820) は 3 列 (4 つ以上は折り返す)、Fold の 1 列 (360) は 2 列。
# 推奨の印は『決めること』の選択肢の頭の記号から取り、食い違い・比較カードなし・記号なしでは出さない。
# 問いと『決めること』の行が対になる問いだけ、組の頭に『問い N: …』と選択肢ボタンの写しを出す。写しを押しても元の選択肢ボタンを押しても、同じ行メモ・同じ行バッジ・同じ送る文。
# 組の外の錨の名前と順は前と同じ (下の BEFORE は origin/main 69f1fe7 で同じ返事から取った列)。
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca は /usr/bin/true)。/send は page.route で捕まえて server へは送らない。
# 実行: bash test/pic-groups.test.sh   (bun / uv / playwright の chromium / pillow が要る)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
I="$TMP/img"
mkdir -p "$STATE/history" "$I"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"

entry() { # entry <時刻 HHMMSS> <session> : 本文は stdin
  local md="$STATE/history/20261202T$1000-$2.md"
  cat > "$md"
  printf '{"cwd":"/tmp/rmv-pics","session_id":"%s","ts":"2026-12-02T%s:%s:%s+09:00","name":"%s","terminal":"term_a","agent_kind":"claude"}\n' \
    "$2" "${1:0:2}" "${1:2:2}" "${1:4:2}" "$(basename "$md")" > "${md%.md}.json"
}
# 食い違い・割れた組・記号の無い選択肢 (← で開く 1 つ前の返事)
entry 110000 bbbbbbbb <<MD
1\. 割れた組と食い違い。

5-A: 絵 A
$I/a.png

5-B: 絵 B
$I/b.png

文が挟まる。

5-C: 割れた後の絵
$I/c.png

6-A: 推奨が食い違う
$I/a.png

6-B: 札 B
$I/b.png

7-A: 記号の無い選択肢の問い
$I/a.png

7-B: 札 B
$I/b.png

**決めること**
ⅰ 五: 5-A 一 (推奨) / 5-B 二 / 5-C 三
ⅱ 六: 6-A 一 (推奨) / 6-B 二
ⅲ 六の二: 6-A 一 / 6-B 二 (推奨)
ⅳ 七: 赤 / 青 (推奨)

終了: NG (返事待ち: 決めること 4 つ)
MD
entry 120000 aaaaaaaa <<MD
冒頭の無名の段落。

9-A: 冒頭の絵
$I/a.png
9-B: 冒頭の絵 2
$I/b.png

冒頭の後ろの段落。

1\. 問い 1: 送信欄。

| 案 | 内容 | Tier |
| --- | --- | --- |
| 1-A | 畳む | S |
| 1-B | 開く | B |

1-A: 説明の行 (次の行が文なので札にしない)
説明の続き。

1-A: 選ぶと一覧を畳む
$I/a.png

1-B: 一覧が開いたまま
$I/b.png

DECIDE: 組を閉じない行
1-C: 三つ目
$I/c.png

あとの無名の段落。

2\. 問い 2: 帯の並び。

共通: 今の帯
$I/common.png

2-A: 札 A
$I/a.png
2-B: 札 B
$I/b.png
2-C: 札 C
$I/c.png
2-D: 札 D
$I/a.png
2-E: 札 E
$I/b.png

2-F: 絵なし

2-G: 空白の入ったパス
/var/folders/x y/a.png

ⅰ 報告 1
$I/r1.png
ⅱ 報告 2
$I/r2.png

無名の段落の後ろ。

A: 数字なしの段
$I/a.png

3\. 問い 3: 同じ記号の繰り返し。

3-A: 一枚目
$I/a.png

3-A: 二枚目
$I/b.png

3-B: 別の案
$I/c.png

**決めること**
ⅰ 送信欄: 1-A 一覧を畳む (推奨) / 1-B 開いたまま / 1-C 三つ目
ⅱ 帯: 2-A 一 / 2-B 二 (推奨) / 2-C 三 / 2-D 四 / 2-E 五 / 2-F 六
ⅲ 同じ: 3-A 一 (推奨) / 3-B 二

終了: NG (返事待ち: 決めること 3 つ)
MD
last="$(ls "$STATE/history"/*.md | sort | tail -1)"
cp "$last" "$STATE/latest.html"; cp "${last%.md}.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "$I" "$RMV_DIR/ui/list.js" "$A/test/cdn" <<'EOF'
import json, re, sys
from PIL import Image
from playwright.sync_api import sync_playwright
base, img, listjs, cdn = sys.argv[1:5]
MARKED = "marked@14.1.2/lib/marked.umd.js"  # index.html が CDN から読む物。手元の写し (test/cdn) を返し、CDN が読めない日にも落ちないようにする
for n, c, size in [("a", "#1e3a5f", (300, 400)), ("b", "#4a1d5f", (300, 400)), ("c", "#14532d", (300, 400)), ("common", "#333", (600, 200)), ("r1", "#553", (300, 200)), ("r2", "#355", (300, 200))]:
    Image.new("RGB", size, c).save(f"{img}/{n}.png")
fail = 0
def check(label, cond, got=""):
    global fail
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
READ = re.search(r"function readableText\(\) \{[\s\S]*?\n\}", open(listjs, encoding="utf-8").read()).group(0)
ANDROID = "Mozilla/5.0 (Linux; Android 16; SM-F966N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
# 組の外の錨 (札 .pic を除く [data-anchor]) の名前と順。origin/main 69f1fe7 で同じ返事を描いて取った全部の錨の列から、札になった絵の行の段落 (DROP の位置) を除いた物
MAIN_69F = ["段落 1", "段落 2", "段落 3", "段落 4", "1", "表 1-A", "表 1-B", "1-1-A", "1-1-A", "1-1-B", "1-1-C", "1-段落6", "2", "2-段落2", "2-2-A", "2-2-F", "2-2-G", "2-ⅰ", "2-ⅱ", "2-段落6", "A", "3", "3-3-A", "3-3-A", "3-3-B", "決めること", "決めること-ⅰ", "決めること-ⅱ", "決めること-ⅲ", "決めること-段落2"]
EDGE_69F = ["1", "1-5-A", "1-5-B", "1-段落4", "1-5-C", "1-6-A", "1-6-B", "1-7-A", "1-7-B", "決めること", "決めること-ⅰ", "決めること-ⅱ", "決めること-ⅲ", "決めること-ⅳ", "決めること-段落2"]
BEFORE_MAIN = [x for i, x in enumerate(MAIN_69F) if i not in (1, 2, 8, 9, 10, 14, 15, 22, 23, 24)]
BEFORE_EDGE = [x for i, x in enumerate(EDGE_69F) if i not in (1, 2, 4, 5, 6, 7, 8)]
OUTSIDE = "[...document.querySelectorAll('#reply [data-anchor]')].filter((x) => !x.matches('.pic')).map((x) => x.dataset.anchor)"
CARDS = "[...document.querySelectorAll('#reply .pics')].map((g) => g.dataset.q + ':' + [...g.querySelectorAll('.pic')].map((c) => c.dataset.anchor + (c.classList.contains('rec') ? '*' : '')).join(','))"
HEADS = "[...document.querySelectorAll('#reply .qhd')].map((h) => h.querySelector('.qt').textContent + '|' + [...h.querySelectorAll('.choice')].map((c) => c.dataset.c).join(','))"
COLS = "(q) => { const cs = [...document.querySelectorAll(`#reply .pics[data-q='${q}'] .pic`)].map((c) => c.getBoundingClientRect()); return [new Set(cs.map((r) => Math.round(r.left))).size, new Set(cs.map((r) => Math.round(r.top))).size]; }"
QUOTE = "[...document.querySelectorAll('#reply .blk[data-anchor]')].map((b) => textOf(b).replace(/\\s+/g, ' ').trim())"
# 段ごとのピンの引用 (textOf) を origin/main 69f1fe7 で同じ返事から取った物
MAIN_QUOTE = ["問い 1: 送信欄。 案 内容 Tier 1-A 畳む S 1-B 開く B 1-A: 説明の行 (次の行が文なので札にしない)説明の続き。1-A: 選ぶと一覧を畳むa.png1-B: 一覧が開いたままb.png1-C: 三つ目c.pngあとの無名の段落。", "問い 2: 帯の並び。共通: 今の帯common.png2-A: 札 Aa.png2-B: 札 Bb.png2-C: 札 Cc.png2-D: 札 Da.png2-E: 札 Eb.png2-F: 絵なし2-G: 空白の入ったパスa.pngⅰ 報告 1r1.pngⅱ 報告 2r2.png無名の段落の後ろ。", "数字なしの段a.png", "問い 3: 同じ記号の繰り返し。3-A: 一枚目a.png3-A: 二枚目b.png3-B: 別の案c.png", "決めることⅰ 送信欄: 1-A 一覧を畳む (推奨) / 1-B 開いたまま / 1-C 三つ目ⅱ 帯: 2-A 一 / 2-B 二 (推奨) / 2-C 三 / 2-D 四 / 2-E 五 / 2-F 六ⅲ 同じ: 3-A 一 (推奨) / 3-B 二終了: NG (返事待ち: 決めること 3 つ)"]
ROW = '#reply [data-anchor="決めること-ⅰ"]'
MIR = "#reply .qhd .choices[data-mirror]"
ON = f"[[...document.querySelectorAll('{ROW} .choice.on')].map((c) => c.dataset.c), [...document.querySelectorAll('#reply .qhd .choice.on')].map((c) => c.dataset.c)]"
def ctx(b, w, h, mobile=False):
    c = b.new_context(color_scheme="dark", viewport={"width": w, "height": h}, **({"user_agent": ANDROID, "is_mobile": True, "has_touch": True} if mobile else {}))
    pg = c.new_page(); sends = []; served = []
    pg.route("https://cdn.jsdelivr.net/npm/" + MARKED, lambda r: (served.append(1), r.fulfill(path=f"{cdn}/{MARKED}")))
    pg.route("**/send", lambda r: (sends.append(json.loads(r.request.post_data)), r.fulfill(status=200, content_type="application/json", body='{"ok":true}')))
    pg.on("pageerror", lambda e: check(f"ページの例外なし ({w}px)", False, e))
    pg.goto(base)
    check(f"marked は手元の写しを返した ({w}px)", len(served) == 1, served)
    pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('決めること') && [...document.querySelectorAll('#reply img')].every((i) => i.complete)", timeout=10000)
    pg.wait_for_timeout(300)
    return c, pg, sends
with sync_playwright() as p:
    b = p.chromium.launch()
    c, pg, sends = ctx(b, 1400, 900)
    check("組: 同じ番号の札を 1 つの組に (空行・DECIDE をまたぐ、文・共通・別の番号で閉じる、同じ記号は 2 枚)。推奨の印 (*) は『決めること』の (推奨) の記号だけ",
          pg.evaluate(CARDS) == ["9:9-A,9-B", "1:1-1-A*,1-1-B,1-1-C", "2:2-2-A,2-2-B*,2-2-C,2-2-D,2-2-E,2-2-F", "3:3-3-A*,3-3-A*,3-3-B"], pg.evaluate(CARDS))
    check("組の外の錨の名前と順が前と同じ", pg.evaluate(OUTSIDE) == BEFORE_MAIN, pg.evaluate(OUTSIDE))
    check("段ごとのピンの引用は前と同じ字 (組の頭の題・写しの札を入れず、札は『1-A: 説明』+ ファイル名の形)", pg.evaluate(QUOTE) == MAIN_QUOTE, pg.evaluate(QUOTE))
    check("組の頭: 対になる問い 1・2・3 だけ『問い N: 題』と札の写し (『決めること』に行の無い問い 9 には出ない)",
          pg.evaluate(HEADS) == ["問い 1: 送信欄|1-A 一覧を畳む,1-B 開いたまま,1-C 三つ目", "問い 2: 帯|2-A 一,2-B 二,2-C 三,2-D 四,2-E 五,2-F 六", "問い 3: 同じ|3-A 一,3-B 二"], pg.evaluate(HEADS))
    check("説明の『1-A:』の行 (次が文)・共通の絵・『A:』の段・空白のパスの行は組に入らず今の形 (.ln と .media。空白のパスは今も 1 行のリンクと絵)。ⅰ ⅱ の報告の絵は選択肢の組には入らず、返事の絵の札 (.rpic) の中で説明 → ファイル名 → 絵の順 (item 302)",
          pg.evaluate("""() => { const t = (s) => [...document.querySelectorAll('#reply .ln')].find((l) => l.textContent.startsWith(s));
            const nm = (l) => l && !l.closest('.pics') && !l.closest('.qhd');
            return [nm(t('1-A: 説明の行')), nm(t('共通: 今の帯')) && !!t('common.png')?.closest('.para')?.nextElementSibling?.matches('.media'), nm(t('ⅰ 報告 1')) && !!t('ⅰ 報告 1').closest('.rpics > .rpic') && !!t('r1.png')?.nextElementSibling?.matches('.media'),
              !!document.querySelector('#reply .blk.alpha .media'), nm(t('2-G: 空白の入ったパス')), document.querySelectorAll('#reply .media:not(.pic .media)').length]; }""") == [True, True, True, True, True, 5],
          pg.evaluate("""() => { const t = (s) => [...document.querySelectorAll('#reply .ln')].find((l) => l.textContent.startsWith(s));
            const nm = (l) => l && !l.closest('.pics') && !l.closest('.qhd');
            return [nm(t('1-A: 説明の行')), nm(t('共通: 今の帯')) && !!t('common.png')?.closest('.para')?.nextElementSibling?.matches('.media'), nm(t('ⅰ 報告 1')) && !!t('ⅰ 報告 1').closest('.rpics > .rpic') && !!t('r1.png')?.nextElementSibling?.matches('.media'),
              !!document.querySelector('#reply .blk.alpha .media'), nm(t('2-G: 空白の入ったパス')), document.querySelectorAll('#reply .media:not(.pic .media)').length]; }"""))
    RP = "() => [...document.querySelectorAll('#reply .rpics')].map((g) => { const cs = [...g.children].map((c) => c.getBoundingClientRect()); return [g.children.length, new Set(cs.map((r) => Math.round(r.left))).size, new Set(cs.map((r) => Math.round(r.top))).size]; })"
    check("返事の絵の札 (item 302): 『ⅰ 報告 1』『ⅱ 報告 2』は 1 つの格子に 2 列 1 段", pg.evaluate(RP) == [[2, 2, 1]], pg.evaluate(RP))
    check("絵なしの札は絵の代わりに点線の枠", pg.evaluate("(() => { const c = document.querySelector('#reply .pic[data-k=\"2-F\"]'); return !c.querySelector('img') && !!c.querySelector('.nopic'); })()"))
    tops = pg.evaluate("[...document.querySelectorAll('#reply .pics[data-q=\"1\"] .pic img')].map((i) => i.getBoundingClientRect().top)")
    check("PC 1400: 問い 1 の 3 枚が 1 行に並び、絵の上端の差が 1px 以内", pg.evaluate(COLS, "1") == [3, 1] and max(tops) - min(tops) <= 1, [pg.evaluate(COLS, "1"), tops])
    check("PC 1400: 案 6 つ (問い 2) は 3 列で 2 行に折り返す", pg.evaluate(COLS, "2") == [3, 2], pg.evaluate(COLS, "2"))
    rt = pg.evaluate(f"() => {{ {READ}; return readableText(); }}").split("\n")
    check("読み上げ: 札は『1-A 選ぶと一覧を畳む (推奨)』『2-F 絵なし』の 1 行ずつ。組の頭とファイル名は読まない",
          "1-1-A" not in rt and "1-A 選ぶと一覧を畳む (推奨)" in rt and "2-F 絵なし" in rt and "1-B 一覧が開いたまま" in rt and "問い 1: 送信欄" not in rt and rt.count("a.png") == 2, [l for l in rt if "png" in l or "問い" in l])  # a.png の 2 行は、空白の入ったパスの行と『A:』の段の絵の名前 (どちらも組の外で前と同じ)
    pg.locator('#reply .pic[data-k="1-B"] img').click(); pg.wait_for_timeout(300)
    z = pg.evaluate("[!document.getElementById('mmzoom').hidden, zoomAt, zoomSet.length, document.querySelectorAll('#reply .media img').length]")
    pg.keyboard.press("ArrowRight"); pg.wait_for_timeout(200)
    z2 = pg.evaluate("zoomAt"); pg.keyboard.press("Escape"); pg.wait_for_timeout(200)
    check("組の絵を押すと拡大が開き、→ で返事の中の次の絵へ送る (組の内外をまたぐ)", z[0] and z[1] == 3 and z[2] == z[3] and z2 == 4, [z, z2])
    pg.locator('#reply .pic[data-k="1-A"] .cap').click(); pg.wait_for_timeout(200)
    check("札の頭を押すとその札にピン (錨 1-1-A)", pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((x) => x.dataset.anchor)") == ["1-1-A"], pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((x) => x.dataset.anchor)"))
    pg.locator('#reply .pic[data-k="1-A"] .cap').click(); pg.wait_for_timeout(200)
    # 写しの札と元の札
    pg.locator(f'{MIR} .choice[data-c="1-B 開いたまま"]').click(); pg.wait_for_timeout(200)
    check("頭の札 (写し) を押す → 元の『決めること-ⅰ』の行がピンになり、両方の 1-B に印", pg.evaluate(ON) == [["1-B 開いたまま"], ["1-B 開いたまま"]] and pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((x) => x.dataset.anchor)") == ["決めること-ⅰ"], [pg.evaluate(ON), pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((x) => x.dataset.anchor)")])
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('割れた組')")
    pg.keyboard.press("ArrowRight"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('冒頭の無名')"); pg.wait_for_timeout(300)
    check("← → で行き来しても両方の印が残る", pg.evaluate(ON) == [["1-B 開いたまま"], ["1-B 開いたまま"]], pg.evaluate(ON))
    pg.locator("#send").click(); pg.wait_for_timeout(500)
    via_mirror = sends[-1]["text"].split("\n")[1:] if sends else []
    pg.locator(f'{ROW} .choice[data-c="1-B 開いたまま"]').click(); pg.wait_for_timeout(200)
    check("元の札を押す → 写しにも同じ印", pg.evaluate(ON) == [["1-B 開いたまま"], ["1-B 開いたまま"]], pg.evaluate(ON))
    pg.locator("#send").click(); pg.wait_for_timeout(500)
    via_row = sends[-1]["text"].split("\n")[1:] if sends else []
    check("送る文は写しから押しても元の札から押しても同じ『決めること-ⅰ「…」→ 1-B 開いたまま』", via_mirror == via_row and len(via_row) == 1 and via_row[0].startswith("決めること-ⅰ「ⅰ 送信欄: 1-A") and via_row[0].endswith("→ 1-B 開いたまま"), [via_mirror, via_row])
    pg.locator(f'{ROW} .choice[data-c="1-A 一覧を畳む"]').click(); pg.wait_for_timeout(200)
    pg.locator(f'{MIR} .choice[data-c="1-A 一覧を畳む"]').click(); pg.wait_for_timeout(200)
    check("同じ札を写しで押し直す → 両方の印が外れ、ピンも外れる", pg.evaluate(ON) == [[], []] and pg.locator("#reply .pinned").count() == 0, [pg.evaluate(ON), pg.locator("#reply .pinned").count()])
    pg.keyboard.press("ArrowLeft"); pg.wait_for_function("document.querySelector('#reply').innerText.includes('割れた組')"); pg.wait_for_timeout(300)
    check("割れた組・食い違い: 同じ番号が 2 組 (5) と行が 2 つ (6) と記号の無い行 (7) には頭を出さない。6 の推奨は食い違うので印なし",
          pg.evaluate(CARDS) == ["5:1-5-A*,1-5-B", "5:1-5-C", "6:1-6-A,1-6-B", "7:1-7-A,1-7-B"] and pg.evaluate(HEADS) == [], [pg.evaluate(CARDS), pg.evaluate(HEADS)])
    check("組の外の錨の名前と順が前と同じ (食い違いの返事)", pg.evaluate(OUTSIDE) == BEFORE_EDGE, pg.evaluate(OUTSIDE))
    c.close()
    # 確認 1 回目 (Reviewer probe c06・c01・c02、2026-12-02): show() で 1 通ずつ描いて main 69f1fe7 と同じかを見る
    c, pg, _ = ctx(b, 1400, 900)
    SHOW = "async (md) => { await show(md, null); return [...document.querySelectorAll('#reply [data-anchor]')].filter((x) => !x.matches('.pic')).map((x) => x.dataset.anchor); }"
    c06 = f"1\\. 段\n\n1-A: 案\n{img}/a.png {img}/page.html\n"
    got = pg.evaluate(SHOW, c06)
    check("パスの行に絵と絵でないパス (c06): 札にせず今の形 (page.html のリンクが残る)", pg.evaluate("!!document.querySelector('#reply a[href*=\"page.html\"]') && !document.querySelector('#reply .pic')") and got == ["1", "1-1-A"], got)
    c01 = f"冒頭。\n\n9-A: 絵なし\n9-B: 絵 B\n{img}/b.png\n\n後ろの段落。\n\nもう一つ。\n\n1\\. 段\n本文\n"
    c02 = "9-A: 絵なし\nあとの文\n\n次の段落。\n\nさらに次。\n\n1\\. 段\n"
    got = [pg.evaluate(SHOW, c01), pg.evaluate(SHOW, c02)]
    check("錨の無い段で『N-X: 絵なし』の次に空行なしで行が続いても、組の外の『段落N』は前と同じ (c01・c02)", got == [["段落 1", "段落 3", "段落 4", "1"], ["段落 1", "段落 2", "段落 3", "1"]], got)
    # rmv-hjc 形 (3): 札が段落を数えない絵なしの札 (前の札に空行なしで続く 9-B) の次の行にも、前の形と同じ『段落N』の錨を付けてピンを付けられる (c21)
    c21 = "冒頭。\n\n9-A: 絵なし\n9-B: 絵なし\nあとの文\n\n次の段落。\n\n1\\. 段\n"
    got = pg.evaluate(SHOW, c21)
    ln = pg.locator("#reply .ln", has_text="あとの文").first.bounding_box()
    pg.mouse.click(ln["x"] + 8, ln["y"] + ln["height"] / 2); pg.wait_for_timeout(300)
    pin = pg.evaluate("[...document.querySelectorAll('#reply .pinned')].map((x) => [x.dataset.anchor, textOf(x).trim()])")
    check("絵なしの札が段落を数えない時も、次の行に錨『段落 2』が付き、その行だけにピンを付けられる (c21)", got == ["段落 1", "段落 2", "段落 3", "1"] and pin == [["段落 2", "あとの文"]], [got, pin])
    pg.evaluate("drafts.clear()")
    # rmv-292: 今の 2 つの返事に足すと上の期待値が全部ずれるので、show() で 1 通ずつ描いて見る
    ind = f"1\\. 段\n\n  1-A: 字下げ\n  {img}/a.png\n\n1-B: 字下げなし\n{img}/b.png\n"
    pg.evaluate(SHOW, ind)
    got = pg.evaluate("[[...document.querySelectorAll('#reply .pic')].map((c) => c.dataset.k), [...document.querySelectorAll('#reply .ln')].filter((l) => l.textContent.startsWith('1-A: 字下げ') && !l.closest('.pics')).length]")
    check("字下げした『1-A:』の行は札にせず今の行のまま (同じ返事の字下げ無しの 1-B だけが札)", got == [["1-B"], 1], got)
    fn = pg.evaluate("(() => { const a = document.querySelector('#reply .pic[data-k=\"1-B\"] .pfn a'); return a && [a.getAttribute('href'), a.target, a.textContent]; })()")
    from urllib.parse import parse_qs, urlsplit
    check("札の頭のファイル名は、ほかのパスと同じ /file?p=<そのパス> のリンクで別タブ (target=_blank。⌥クリックの Finder は /file?p= のリンク全部に効く)",
          bool(fn) and urlsplit(fn[0]).path == "/file" and parse_qs(urlsplit(fn[0]).query).get("p") == [f"{img}/b.png"] and fn[1:] == ["_blank", "b.png"], fn)
    mix = f"1\\. 段\n\n1-A: 一\n{img}/a.png\n\n1-B: 二\n{img}/b.png\n\n2\\. 段\n\n2-A: 三\n{img}/c.png\n\n2-B: 四\n{img}/a.png\n\n3\\. 段\n\n3-A: 五\n{img}/b.png\n\n3-B: 六\n{img}/c.png\n\n**決めること**\nⅰ 混ざり: 1-A 一 / 2-B 四\nⅱ 三: 3-A 五 / 3-B 六\n"
    pg.evaluate(SHOW, mix)
    got = [pg.evaluate("[...document.querySelectorAll('#reply .pics')].map((g) => g.dataset.q)"), pg.evaluate(HEADS)]
    check("『決めること』の行の記号が問い 1 と 2 で混ざると、1 にも 2 にも組の頭を出さない (揃った問い 3 には出す)", got == [["1", "2", "3"], ["問い 3: 三|3-A 五,3-B 六"]], got)
    nonum = f"冒頭の文。\nⅰ 前 (一)\n{img}/r1.png\nⅱ 後 (一)\n{img}/r2.png\n後ろの段落。\n\nもう一つ。\n\n1\\. 段\n本文\n"
    got = pg.evaluate("async (md) => { await show(md, null); return [!!document.querySelector('#reply .rpics'), [...document.querySelectorAll('#reply [data-anchor]')].map((x) => x.dataset.anchor)]; }", nonum)
    check("錨の無い段に返事の絵の札が 2 つ: 格子にしても錨の列は origin/main 731e885 と同じ (ファイル名の行が『段落N』を数えたまま)", got == [True, ["段落 1", "ⅰ", "段落 2", "ⅱ", "段落 3", "段落 4", "段落 5", "1"]], got)
    got = pg.evaluate("async (md) => { await show(md, null); return [document.querySelectorAll('#reply .rpics').length, [...document.querySelectorAll('#reply .media')].map((m) => m.children.length)]; }", f"1\\. 段\n\nⅰ 説明\n{img}/r1.png\nⅱ {img}/r2.png\nⅲ 説明 2\n{img}/a.png\n")
    check("『ⅰ 説明』+ パスの次の行が『ⅱ /b.png』(番号 + パスだけ) なら札にせず前の形 (2 枚が 1 つの .media)", got == [0, [2, 1]], got)
    c.close()
    for w, cols in [(360, 2), (820, 3)]:
        c, pg, _ = ctx(b, w, 800, mobile=True)
        check(f"Fold {w} (Android): 問い 2 は {cols} 列", pg.evaluate(COLS, "2")[0] == cols, pg.evaluate(COLS, "2"))
        if w == 360:
            pg.locator(f'{MIR} .choice[data-c="1-A 一覧を畳む"]').click(); pg.wait_for_timeout(300)
            check("Fold 360: 写しの札を押しても印だけ (ひとことの欄を出さず、入力欄に焦点が移らない)", pg.evaluate(ON) == [["1-A 一覧を畳む"], ["1-A 一覧を畳む"]] and not pg.evaluate("!!document.activeElement?.matches('textarea, input')"), pg.evaluate(ON))
        c.close()
    four = f"1\\. 前と後 2 組。\n\nⅰ 前 (一)\n{img}/r1.png\nⅱ 後 (一)\n{img}/r2.png\nⅲ 前 (二)\n{img}/a.png\nⅳ 後 (二)\n{img}/b.png\n"
    for w in (624, 821):
        c, pg, _ = ctx(b, w, 800, mobile=True)
        pg.evaluate("async (md) => { await show(md, null); }", four); pg.wait_for_timeout(300)
        got = pg.evaluate(RP)
        check(f"Fold {w} (Android): 返事の絵の札 4 つは 2 列 × 2 段", got == [[4, 2, 2]], got)
        MC = "async (md) => { await show(md, null); await new Promise((r) => setTimeout(r, 200)); return [...document.querySelectorAll('#reply .media')].map((m) => { const cs = [...m.children].map((c) => c.getBoundingClientRect()); return [new Set(cs.map((r) => Math.round(r.left))).size, new Set(cs.map((r) => Math.round(r.top))).size]; }); }"
        got = [pg.evaluate(MC, f"1\\. 段\n\n{img}/r1.png\n{img}/r2.png\n{img}/a.png\n"), pg.evaluate(MC, f"1\\. 段\n\n{img}/r1.png\n{img}/r2.png\n{img}/a.png\n{img}/b.png\n")]
        check(f"Fold {w} (Android): パスだけの行が 3 行なら 3 列 1 段、4 行なら 2 列 × 2 段 (狭い幅の 1 列に戻らない)", got == [[[3, 1]], [[2, 2]]], got)
        c.close()
    b.close()
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
