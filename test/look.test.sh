#!/usr/bin/env bash
# 見た目の切り替え (UI 刷新のステップ 1): アドレスの末尾の ?look=new / ?look=old で、その端末 (ブラウザ) だけ新しい見た目の色・線・角丸にする。
# 好みは ui/mode.js の PREFS の look (localStorage "rmx.look")。新の規則は ui/look-new.css に html[data-look="new"] で書く。
# 見る事: 例 1・2 (入・切と保存) / 例 3 (別の端末は今のまま) / 例 5 (明るい背景の Mac) / 例 6 (状態の色の役) / 例 7 (切り替えの再読み込みで消える物・残る物)
#   / ちらつき (最初の描画の時点で新) / URL と保存の順 (保存に失敗する端末・2 タブ) / 図の色に使う 6 つが 6 桁 / 色の変数の上書き漏れ。
# 並び (全要素の矩形) が今と新で同じことと、look-new.css の全セレクタが画面に当たることは test/look-screens.test.sh (全画面の書き出し、夜だけ)。
# 実行: bash test/look.test.sh   (bun / uv / playwright の chromium が要る。webkit が入っていれば例 3 を webkit でも見る)
#   別の木で: RMV_DIR=<木> bash test/look.test.sh   (例 7 は今の main でも同じ結果になる)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
STATE="$TMP/state"; mkdir -p "$STATE/history" "$STATE/perm" "$STATE/prompt"
P=11111111-1111-4111-8111-111111111111
# 返事 1 つ (段落 3 つと図 1 つ)。herdr の pane に紐づけて、サイドボタンでサイドチャットを開けるようにする
stem=20261212T120000000-aaaaaaaa
printf '1\\. 段落 1 の本文。\n\n2\\. 段落 2 の本文。\n\n3\\. 流れ。\n\n```mermaid\nflowchart LR\n  A[依頼] --> B[反映]\n```\n' > "$STATE/history/$stem.md"
printf '{"cwd":"/tmp/proj","session_id":"%s","ts":"2026-12-12T12:00:00+09:00","name":"%s.md","terminal":null,"herdr_pane":"wS:p1","herdr_tab":"wS:t1","prompt":"依頼"}\n' "$P" "$stem" > "$STATE/history/$stem.json"
echo '{"sideCommand":"fakeclaude --resume {session} --fork-session"}' > "$STATE/config.json"
# 偽の herdr はサイドチャットの試験 (test/side-tabs.test.sh) の物をそのまま使う
export HS="$TMP/herdr.json" HLOG="$TMP/herdr.log"
echo '{"next":2,"panes":{"wS:p1":{"tab":"wS:t1","ws":"wS","agent":"claude"}}}' > "$HS"
sed -n "/<<'STUB'\$/,/^STUB\$/p" "$A/test/side-tabs.test.sh" | sed '1d;$d' > "$TMP/herdr"; chmod +x "$TMP/herdr"
[ -s "$TMP/herdr" ] || { echo "FAIL 偽の herdr を test/side-tabs.test.sh から取り出せない"; exit 1; }

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 \
  RMV_SESSIONS_DIR="$TMP/no-sessions" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$RMV_DIR" <<'EOF'
import json, re, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
base, root = sys.argv[1:3]
fail = 0
def check(label, got, want):
    global fail
    ok = got == want
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {got!r}, want {want!r})"))
    fail += 0 if ok else 1
NEW_BG, OLD_DARK, OLD_LIGHT = "rgb(9, 10, 14)", "rgb(22, 23, 26)", "rgb(247, 247, 245)"
PC = {"viewport": {"width": 1280, "height": 800}, "color_scheme": "dark"}
SP = {"viewport": {"width": 390, "height": 844}, "color_scheme": "dark", "user_agent": "Mozilla/5.0 (Linux; Android 14; SM-F956Q) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36", "has_touch": True, "is_mobile": True}
LOOK = "document.documentElement.dataset.look ?? ''"
BG = "getComputedStyle(document.body).backgroundColor"
SAVED = "localStorage.getItem('rmx.look')"
def go(pg, q=""):
    pg.goto(base + q); pg.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 2')", timeout=10000)
def look(pg): return [pg.evaluate(LOOK), pg.evaluate(BG)]
# ちらつき: 最初の描画の直前 (最初の requestAnimationFrame) の時点の見た目を残す。body がまだ無ければ html の --bg を読む
FIRST = """requestAnimationFrame(() => { const d = document.documentElement;
  window.__first = [d.dataset.look ?? '', document.body ? getComputedStyle(document.body).backgroundColor : getComputedStyle(d).getPropertyValue('--bg').trim()] })"""
with sync_playwright() as p:
    b = p.chromium.launch()
    # 例 1・2: 入・切と保存
    cx = b.new_context(**PC); pg = cx.new_page()
    go(pg); check("初めての端末は今の見た目 (属性なし・今の暗い地)", look(pg), ["", OLD_DARK])
    go(pg, "/?look=new"); check("例 1 ?look=new で新 (属性 new・地 #090a0e)", look(pg) + [pg.evaluate(SAVED)], ["new", NEW_BG, "new"])
    check("例 1 ?look=new の後も ?look の字はアドレスに残る", "look=new" in pg.url, True)
    go(pg); check("例 1 次に ?look なしで開いても新", look(pg), ["new", NEW_BG])
    go(pg, "/?look=old"); check("例 2 ?look=old で今の見た目", look(pg) + [pg.evaluate(SAVED)], ["", OLD_DARK, "old"])
    go(pg); check("例 2 次に開いても今のまま", look(pg), ["", OLD_DARK])
    go(pg, "/?look=xyz"); check("知らない字は無視して保存も変えない", look(pg) + [pg.evaluate(SAVED)], ["", OLD_DARK, "old"])
    # 図の色に使う 6 つ (ui/render.js が起動時に読み、#rrggbb だけ混ぜられる) は新でも 6 桁
    go(pg, "/?look=new")
    six = pg.evaluate("['--bg', '--panel', '--fg', '--muted', '--line', '--yellow'].map(n => getComputedStyle(document.documentElement).getPropertyValue(n).trim())")
    check("新: 図の色に使う 6 つが 6 桁の #rrggbb", [bool(re.fullmatch(r"#[0-9a-f]{6}", v)) for v in six], [True] * 6)
    # 例 6: 状態の色の役 (返事待ち・入力待ち = 黄 / 許可待ち = 赤 / 済み = 緑 / 裏で待ち = 青)。送信先リストの点・時刻・パネル展開トグルの光を置いて読む
    DOTS = """() => { const c = document.getElementById('cchips'); c.insertAdjacentHTML('beforeend', ['wait', 'perm', 'ok', 'bg'].map(s => `<a class="chip t-${s}"><i class="${s}"></i><time class="${s}">1</time></a>`).join(''));
      const g = (s, sel, prop) => getComputedStyle(c.querySelector(`.t-${s} ${sel}`))[prop];
      return { wait: [g('wait', 'i', 'backgroundColor'), g('wait', 'i', 'boxShadow'), g('wait', 'time', 'color')], perm: [g('perm', 'i', 'backgroundColor'), g('perm', 'i', 'boxShadow')],
        ok: [g('ok', 'i', 'backgroundColor'), g('ok', 'time', 'color')], bg: [g('bg', 'i', 'borderTopColor'), g('bg', 'time', 'color')] } }"""
    NEWC = {"wait": ["rgb(239, 190, 87)", "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px", "rgb(239, 190, 87)"], "perm": ["rgb(238, 117, 101)", "rgba(238, 117, 101, 0.25) 0px 0px 0px 3px"],
            "ok": ["rgb(105, 200, 145)", "rgb(105, 200, 145)"], "bg": ["rgb(141, 186, 255)", "rgb(141, 186, 255)"]}
    OLDC = {"wait": ["rgb(229, 165, 10)", "rgba(229, 165, 10, 0.25) 0px 0px 0px 3px", "rgb(229, 165, 10)"], "perm": ["rgb(224, 27, 36)", "rgba(224, 27, 36, 0.25) 0px 0px 0px 3px"],
            "ok": ["rgb(46, 194, 126)", "rgb(46, 194, 126)"], "bg": ["rgb(53, 132, 228)", "rgb(53, 132, 228)"]}
    got = pg.evaluate(DOTS)
    for s in NEWC: check(f"例 6 新 PC の点・時刻 {s} は {s} の新しい色 (役は今と同じ)", got[s], NEWC[s])
    TOG = "(s) => { const t = document.getElementById('ctoggle'); document.body.classList.add('chat-closed'); t.className = s; const r = getComputedStyle(t).boxShadow; t.className = ''; document.body.classList.remove('chat-closed'); return r }"
    check("例 6 新 PC のパネル展開トグルの光: 許可待ちは赤", pg.evaluate(TOG, "perm"), "rgb(238, 117, 101) 0px 0px 0px 2px")
    check("例 6 新 PC のパネル展開トグルの光: 未読は黄", pg.evaluate(TOG, "unread"), "rgb(239, 190, 87) 0px 0px 0px 2px")
    go(pg, "/?look=old"); got = pg.evaluate(DOTS)
    for s in OLDC: check(f"例 6 今の見た目の PC の点・時刻 {s} は今の色のまま", got[s], OLDC[s])
    cx.close()
    # 例 6 スマホ下部バーの点 (#ddot)。bg は 133 行目で青にした後 138 行目で黄に上書きしている (今のまま。新も同じ字の置き換えなので黄の系)
    DDOT = "(s) => { const d = document.getElementById('ddot'); d.className = s; const c = getComputedStyle(d); return [c.backgroundColor, c.borderTopColor, c.boxShadow] }"
    for q, want in (("/?look=new", {"wait": ["rgb(239, 190, 87)", "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px"], "perm": ["rgb(238, 117, 101)", "rgba(238, 117, 101, 0.25) 0px 0px 0px 3px"], "ok": ["rgb(105, 200, 145)"], "bg": ["rgb(239, 190, 87)"], "hold": ["rgb(141, 186, 255)"]}),
                    ("/?look=old", {"wait": ["rgb(229, 165, 10)", "rgba(229, 165, 10, 0.25) 0px 0px 0px 3px"], "perm": ["rgb(224, 27, 36)", "rgba(224, 27, 36, 0.25) 0px 0px 0px 3px"], "ok": ["rgb(46, 194, 126)"], "bg": ["rgb(229, 165, 10)"], "hold": ["rgb(53, 132, 228)"]})):
        cx = b.new_context(**SP); pg = cx.new_page(); go(pg, q)
        for s, w in want.items():
            r = pg.evaluate(DDOT, s)
            got = [r[0], r[2]] if s in ("wait", "perm") else [r[0]] if s == "ok" else [r[1]]
            check(f"例 6 スマホ {q} 下部バーの点 {s}", got, w)
        cx.close()
    # 例 3: 好みはブラウザごと。PC を新にしても、別の端末 (スマホ・Float はそれぞれ別の保存) は今のまま
    pc = b.new_context(**PC); a = pc.new_page(); go(a, "/?look=new")
    sp = b.new_context(**SP); s = sp.new_page(); go(s)
    check("例 3 PC を新にしても、スマホ (別のブラウザ) は今のまま", look(s), ["", OLD_DARK])
    go(s, "/?look=new"); check("例 3 スマホも ?look=new を付けて 1 回開くと新、次は ?look なしでも新", (go(s), look(s))[1], ["new", NEW_BG])
    pc.close(); sp.close()
    # 例 5: 明るい背景の Mac
    cx = b.new_context(viewport={"width": 1280, "height": 800}, color_scheme="light"); pg = cx.new_page()
    go(pg); check("例 5 明るい背景の Mac で今の見た目は明るい地", look(pg), ["", OLD_LIGHT])
    go(pg, "/?look=new")
    check("例 5 明るい背景の Mac で ?look=new は暗い新の地・color-scheme dark", look(pg) + [pg.evaluate("getComputedStyle(document.documentElement).colorScheme")], ["new", NEW_BG, "dark"])
    pg.wait_for_function("document.querySelector('#reply pre.mermaid svg .node rect')", timeout=15000)
    fill = pg.evaluate("getComputedStyle(document.querySelector('#reply pre.mermaid svg .node rect')).fill")
    check("例 5 明るい背景の Mac で新の図 (mermaid) の箱は暗い (--panel #0e1014)", fill, "rgb(14, 16, 20)")
    check("例 5 明るい背景の Mac で新の図は暗い背景用の配色 (mermaid の darkMode)", pg.evaluate("window.mermaid.mermaidAPI.getConfig().themeVariables.darkMode"), True)
    go(pg, "/?look=old"); check("例 5 ?look=old で明るい背景に戻る", look(pg), ["", OLD_LIGHT])
    cx.close()
    # ちらつき: 最初の描画の時点で新になっている (URL で入れた時と、保存した値で開いた時)
    for q, label in (("/?look=new", "?look=new で開いた"), ("/", "保存した新で ?look なしで開いた")):
        cx = b.new_context(**PC); cx.add_init_script("localStorage.setItem('rmx.look', 'new')" if q == "/" else ""); cx.add_init_script(FIRST); pg = cx.new_page(); go(pg, q)
        first = pg.evaluate("window.__first")
        check(f"ちらつき無し: {label}時、最初の描画の時点で属性 new・新の地", [first[0], first[1] in (NEW_BG, "#090a0e")], ["new", True])
        cx.close()
    # URL と保存の順。投げる localStorage は init script で差し替える
    THROW_SET = "Storage.prototype.setItem = function () { throw new Error('quota') }"
    THROW_GET = "Storage.prototype.getItem = function () { throw new Error('blocked') }"
    cx = b.new_context(**PC); pg = cx.new_page(); go(pg)  # ① 保存が今 (無い) の端末で setItem が投げる
    pg.add_init_script(THROW_SET); go(pg, "/?look=new"); check("順 ① 保存に失敗しても今回は ?look=new の新で出す", look(pg), ["new", NEW_BG])
    go(pg); check("順 ① 次に ?look なしで開くと前の保存 (今の見た目)", look(pg), ["", OLD_DARK])
    cx.close()
    cx = b.new_context(**PC); cx.add_init_script("localStorage.setItem('rmx.look', 'new')"); pg = cx.new_page(); go(pg)  # ② 逆向き: 保存が新で ?look=old、setItem が投げる
    check("順 ② 保存が新の端末は新", look(pg), ["new", NEW_BG])
    pg.add_init_script(THROW_SET); go(pg, "/?look=old"); check("順 ② 保存に失敗しても今回は ?look=old の今の見た目", look(pg), ["", OLD_DARK])
    cx.close()
    cx = b.new_context(**PC); cx.add_init_script(THROW_GET); pg = cx.new_page()  # ③ getItem が投げる
    go(pg, "/?look=new"); check("順 ③ 読めない端末でも ?look=new は新", look(pg), ["new", NEW_BG])
    go(pg); check("順 ③ 読めない端末で ?look なしは今の見た目", look(pg), ["", OLD_DARK])
    cx.close()
    cx = b.new_context(**PC); ta = cx.new_page(); tb = cx.new_page()  # ④ 同じブラウザの 2 タブ
    go(ta, "/?look=new"); go(tb, "/?look=old")
    ta.reload(); ta.wait_for_function("document.querySelector('#reply')?.innerText.includes('段落 2')")
    check("順 ④ A で new → B で old → A を再読み込み → 新 (A のアドレスの字を保存し直す)", look(ta) + [ta.evaluate(SAVED)], ["new", NEW_BG, "new"])
    go(tb); check("順 ④ その後 ?look なしで開くと新", look(tb), ["new", NEW_BG])
    cx.close()
    # 例 7: 切り替えは同じタブの再読み込み。行メモ (赤メモ) と全体メモ欄は消え、引用行とサイド入力欄の書きかけは残る (今の再読み込みと同じ)
    # 引用行の頭の時刻はブラウザの時間帯で出るので、見本の ts (+09:00) と同じ時間帯に固定する (CI は UTC)
    cx = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo"); pg = cx.new_page(); go(pg)
    pg.wait_for_function("document.getElementById('side').classList.contains('on')", timeout=5000)
    pg.locator('#reply [data-anchor="1"]').first.click(); pg.wait_for_timeout(300)
    pg.locator(".pin").filter(has=pg.locator('b[title="1"]')).locator(".ps").click()  # 何も書かずにサイドボタン: 行メモは引用行に移る
    pg.wait_for_function("document.querySelector('#stabs .cur')?.textContent.startsWith('💬')", timeout=8000); pg.wait_for_timeout(1200)
    pg.locator("#spanel textarea").fill("サイドの書きかけ"); pg.wait_for_timeout(200)
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    pg.locator('#reply [data-anchor="2"]').first.click(); pg.wait_for_timeout(300)
    pg.locator(".pin").filter(has=pg.locator('b[title="2"]')).locator("textarea").fill("行メモの字")
    pg.locator("#free").fill("全体の字"); pg.wait_for_timeout(300)
    before = pg.evaluate("[document.querySelectorAll('.pin').length, document.getElementById('free').value]")
    go(pg, "/?look=new"); pg.wait_for_function("document.querySelector('#stabs button[data-n=\"1\"]')", timeout=8000)
    check("例 7 切り替える前は行メモ 1 つと全体メモ欄の字がある", before, [1, "全体の字"])
    check("例 7 切り替えた後: 行メモと全体メモ欄の字は消える", pg.evaluate("[document.querySelectorAll('.pin').length, document.getElementById('free').value]"), [0, ""])
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(800)
    sq, sta = pg.evaluate("[(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText })(), document.querySelector('#spanel textarea').value]")
    check("例 7 切り替えた後: 引用行は残る", sq.startswith("12:00 の返事の 1 「"), True)
    check("例 7 切り替えた後: サイド入力欄の書きかけは残る", sta, "サイドの書きかけ")
    cx.close()
    # webkit (Float は WKWebView) でも入・切と保存が同じに動くか。入っていなければ確かめていないと出す
    try: w = p.webkit.launch()
    except Exception as e: print("skip webkit: 入っていない (" + str(e).splitlines()[0][:80] + ")")
    else:
        cx = w.new_context(viewport={"width": 1280, "height": 800}, color_scheme="dark"); pg = cx.new_page()
        go(pg, "/?look=new"); check("webkit ?look=new で新", look(pg), ["new", NEW_BG])
        go(pg); check("webkit 次に ?look なしでも新", look(pg), ["new", NEW_BG])
        go(pg, "/?look=old"); check("webkit ?look=old で今の見た目", look(pg)[0], "")
        cx.close(); w.close()
    b.close()
# 色の変数の上書き漏れ: ui/*.css で使う色の変数のうち、look-new.css で上書きしていない物は、寸法などの色でない変数だけ
css = {f.name: f.read_text() for f in Path(root, "ui").glob("*.css")}
new = css.get("look-new.css", "")
used = sorted({m for n, t in css.items() if n != "look-new.css" for m in re.findall(r"var\(--([a-z0-9-]+)", t)})
over = set(re.findall(r"--([a-z0-9-]+)\s*:", new))
NOT_COLOR = {"measure", "z", "vvh", "rf", "pr", "pl", "pr4", "pl4", "psh", "pha", "nbd", "nbp", "g", "bandh", "ind", "pf", "rc"}  # 寸法・位置・倍率・字の大きさと、部品の中で色を受け渡す変数 (--rc は状態の色の変数から入る)
left = [v for v in used if v not in over and v not in NOT_COLOR]
check(f"色の変数の上書き漏れが無い (ui/*.css で使う変数 {len(used)} 個を見た)", left, [])
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
