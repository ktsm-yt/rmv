#!/usr/bin/env bash
# 端末の設定や古い URL によらず、同じ配色と操作で使えることを確かめる。
# 実行: bash test/look.test.sh   (bun / uv / playwright の chromium が要る。pillow は uv が入れる。webkit があればステップ 3・4 の配置や赤メモの字の色も見る)
#   別の木で: RMV_DIR=<木> bash test/look.test.sh   (例 7 は今の main でも同じ結果になる)
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)" || exit 1
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
[ "$PORT" -gt 0 ] && [ "$PORT" != 4310 ] && [ "$PORT" != 4311 ] || exit 1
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
# 送信の試験を始める時だけ端末を足す。orca と ps は送信先リストの試験と同じ stub。
export TEST_TMP="$TMP"
echo 0 > "$TMP/nlive"
for stub in orca ps; do
  awk -v start="cat > \"\$TMP/$stub\" <<'STUB'" '$0 == start {copy = 1; next} copy && $0 == "STUB" {exit} copy' "$A/test/chip-cap.test.sh" > "$TMP/$stub"
done
[ -s "$TMP/orca" ] && [ -s "$TMP/ps" ] || { echo "FAIL 端末の stub を取り出せない"; exit 1; }
chmod +x "$TMP/orca" "$TMP/ps"
mkdir -p "$TMP/home"

HOME="$TMP/home" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_LIVE_TTL_MS=0 RMV_ENTER_WAIT_MS=0 \
  RMV_REX_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_OPEN_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false \
  RMV_TTS_KEYCHAIN_SERVICE=rmv-test-none RMV_VOICEVOX_URL=http://127.0.0.1:9 \
  RMV_SESSIONS_DIR="$TMP/no-sessions" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null; wait $SV 2>/dev/null; rm -rf "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright --with pillow python - "$BASE" "$RMV_DIR" <<'EOF'
import datetime as dt, io, json, os, re, sys
from PIL import Image, ImageChops
from pathlib import Path
from playwright.sync_api import expect, sync_playwright
base, root = sys.argv[1:3]
fail = 0
def check(label, got, want):
    global fail
    ok = got == want
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f" (got {got!r}, want {want!r})"))
    fail += 0 if ok else 1
EXPECTED_BG = "rgb(9, 10, 14)"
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
    # 初回の配色と保存値
    cx = b.new_context(**PC); pg = cx.new_page()
    go(pg)
    check("初回の配色と保存値", look(pg) + [pg.evaluate(SAVED)], ["", EXPECTED_BG, None])
    six = pg.evaluate("['--bg', '--panel', '--fg', '--muted', '--line', '--yellow'].map(n => getComputedStyle(document.documentElement).getPropertyValue(n).trim())")
    check("図の色に使う 6 つが 6 桁の #rrggbb", [bool(re.fullmatch(r"#[0-9a-f]{6}", v)) for v in six], [True] * 6)
    # 例 6: 状態の色の役 (返事待ち・入力待ち = 黄 / 許可待ち = 赤 / 済み = 緑 / 裏で待ち = 青)。送信先リストの点・時刻・パネル展開トグルの光を置いて読む
    DOTS = """() => { const c = document.getElementById('cchips'); c.insertAdjacentHTML('beforeend', ['wait', 'perm', 'ok', 'bg'].map(s => `<a class="chip t-${s}"><i class="${s}"></i><time class="${s}">1</time></a>`).join(''));
      const g = (s, sel, prop) => getComputedStyle(c.querySelector(`.t-${s} ${sel}`))[prop];
      return { wait: [g('wait', 'i', 'color'), g('wait', 'i', 'boxShadow'), g('wait', 'time', 'color')], perm: [g('perm', 'i', 'color'), g('perm', 'i', 'boxShadow')],
        ok: [g('ok', 'i', 'color'), g('ok', 'time', 'color')], bg: [g('bg', 'i', 'color'), g('bg', 'time', 'color')] } }"""
    STATUS_COLORS = {"wait": ["rgb(239, 190, 87)", "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px", "rgb(239, 190, 87)"], "perm": ["rgb(238, 117, 101)", "rgba(238, 117, 101, 0.25) 0px 0px 0px 3px"],
            "ok": ["rgb(105, 200, 145)", "rgb(105, 200, 145)"], "bg": ["rgb(141, 186, 255)", "rgb(141, 186, 255)"]}
    got = pg.evaluate(DOTS)
    for s in STATUS_COLORS: check(f"例 6 PC の状態アイコンと時刻の色 {s}", got[s], STATUS_COLORS[s])
    TOG = "(s) => { const t = document.getElementById('ctoggle'); document.body.classList.add('chat-closed'); t.className = s; const r = getComputedStyle(t).boxShadow; t.className = ''; document.body.classList.remove('chat-closed'); return r }"
    check("例 6 PC のパネル展開トグルの光: 許可待ちは赤", pg.evaluate(TOG, "perm"), "rgb(238, 117, 101) 0px 0px 0px 2px")
    check("例 6 PC のパネル展開トグルの光: 未読は黄", pg.evaluate(TOG, "unread"), "rgb(239, 190, 87) 0px 0px 0px 2px")
    cx.close()
    # スマホ下部バーの状態アイコン (#ddot)
    DDOT = "(s) => { const d = document.getElementById('ddot'); d.className = s; const c = getComputedStyle(d); return [c.backgroundColor, c.borderTopColor, c.boxShadow] }"
    want = {"wait": ["rgb(239, 190, 87)", "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px"], "perm": ["rgb(238, 117, 101)", "rgba(238, 117, 101, 0.25) 0px 0px 0px 3px"], "ok": ["rgb(105, 200, 145)"], "bg": ["rgb(239, 190, 87)"], "hold": ["rgb(141, 186, 255)"]}
    cx = b.new_context(**SP); pg = cx.new_page(); go(pg)
    for s, w in want.items():
        r = pg.evaluate(DDOT, s)
        got = [r[0], r[2]] if s in ("wait", "perm") else [r[0]] if s == "ok" else [r[1]]
        check(f"例 6 スマホ 下部バーの点 {s}", got, w)
    cx.close()
    cx = b.new_context(viewport={"width": 1280, "height": 800}, color_scheme="light"); pg = cx.new_page()
    go(pg)
    check("例 5 明るい背景の Mac で 暗い地・color-scheme dark", look(pg) + [pg.evaluate("getComputedStyle(document.documentElement).colorScheme")], ["", EXPECTED_BG, "dark"])
    pg.wait_for_function("document.querySelector('#reply pre.mermaid svg .node rect')", timeout=15000)
    fill = pg.evaluate("getComputedStyle(document.querySelector('#reply pre.mermaid svg .node rect')).fill")
    check("例 5 明るい背景の Mac で図 (mermaid) の箱は暗い (--panel #0e1014)", fill, "rgb(14, 16, 20)")
    check("例 5 明るい背景の Mac で図は暗い背景用の配色 (mermaid の darkMode)", pg.evaluate("window.mermaid.mermaidAPI.getConfig().themeVariables.darkMode"), True)
    cx.close()
    for opts in (PC, SP):
        for query, saved in (("/", None), ("/?look=old", "old"), ("/?look=new", "old"), ("/", "old")):
            cx = b.new_context(**opts)
            if saved:
                cx.add_init_script("localStorage.setItem('rmx.look','old')")
            cx.add_init_script(FIRST)
            pg = cx.new_page()
            go(pg, query)
            first = pg.evaluate("window.__first")
            check(f"初回描画 {query}", [first[0], first[1] in (EXPECTED_BG, "#090a0e")], ["", True])
            check(f"以前の指定は無視し保存値は変更しない {query}", look(pg) + [pg.evaluate(SAVED)], ["", EXPECTED_BG, saved])
            cx.close()
    cx = b.new_context(**PC)
    cx.add_init_script("Storage.prototype.getItem = Storage.prototype.setItem = () => {throw Error('blocked')}")
    pg = cx.new_page()
    go(pg)
    check("保存できない端末の配色", look(pg), ["", EXPECTED_BG])
    cx.close()
    # 再読み込みで行メモ・引用行・書きかけを保つ。
    cx = b.new_context(viewport={"width": 1700, "height": 800}, color_scheme="dark", timezone_id="Asia/Tokyo"); pg = cx.new_page(); go(pg)
    pg.wait_for_function("document.getElementById('side').classList.contains('on')", timeout=5000)
    pg.locator('#reply [data-anchor="1"]').first.click(); pg.wait_for_timeout(300)
    pg.locator(".pin").filter(has=pg.locator('b[title="1"]')).locator(".ps").click()  # 何も書かずにサイドボタン: 行メモは引用行に移る
    pg.wait_for_function("document.querySelector('#stabs .cur .bubble')", timeout=8000); pg.wait_for_timeout(1200)
    pg.locator("#spanel textarea").fill("サイドの書きかけ"); pg.wait_for_timeout(200)
    pg.locator("#stabs button[data-n='0']").click(); pg.wait_for_timeout(300)
    pg.locator('#reply [data-anchor="2"]').first.click(); pg.wait_for_timeout(300)
    pg.locator(".pin").filter(has=pg.locator('b[title="2"]')).locator("textarea").fill("行メモの字")
    pg.locator("#free").fill("全体の字"); pg.wait_for_timeout(300)
    before = pg.evaluate("[document.querySelectorAll('.pin').length, document.getElementById('free').value]")
    go(pg); pg.wait_for_function("document.querySelector('#stabs button[data-n=\"1\"]')", timeout=8000)
    check("例 7 再読み込み前は行メモ 1 つと全体メモ欄の字がある", before, [1, "全体の字"])
    check("例 7 再読み込み後: 行メモと全体メモ欄の字は消える", pg.evaluate("[document.querySelectorAll('.pin').length, document.getElementById('free').value]"), [0, ""])
    pg.locator("#stabs button[data-n='1']").click(); pg.wait_for_timeout(800)
    sq, sta = pg.evaluate("[(() => { const c = document.querySelector('#spanel .sq'); return c.hidden ? '' : c.innerText })(), document.querySelector('#spanel textarea').value]")
    check("例 7 再読み込み後: 引用行は残る", sq.startswith("12:00 の返事の 1 「"), True)
    check("例 7 再読み込み後: サイド入力欄の書きかけは残る", sta, "サイドの書きかけ")
    pg.locator("#stabs button[data-n='0']").click()
    pg.locator('#reply [data-anchor="2"]').first.click()
    pg.get_by_role("button", name="サイドチャットで聞く").click()
    pg.wait_for_function("document.querySelector('#stabs .cur')?.dataset.n === '2'", timeout=8000)
    check("PC の新しい見た目: サイドボタンを押すとサイドチャットが開く",
          pg.locator("#spanel .sq").inner_text().startswith("12:00 の返事の 2 「"), True)
    cx.close()
    # サイドチャットを開けない返事でも、行メモに無効なサイドボタンを出す。
    cx = b.new_context(**PC); pg = cx.new_page()
    pg.route("**/side?*", lambda route: route.fulfill(json={**route.fetch().json(), "canOpen": False}))
    go(pg)
    pg.wait_for_function("sideData?.canOpen === false")
    pg.locator('#reply [data-anchor="1"]').first.click()
    ps = pg.locator(".pin .ps")
    ps.wait_for(state="attached")
    unavailable = "この会話ではサイドチャットを利用できません"
    check("PC のサイドボタンは開けない時も表示し、無効の理由を伝える",
          [ps.is_visible(), ps.is_disabled(), ps.get_attribute("aria-label"), ps.get_attribute("title")],
          [True, True, unavailable, unavailable])
    bars = pg.evaluate("""() => ['main', '#plist', '#cchips'].map(sel =>
        getComputedStyle(document.querySelector(sel), '::-webkit-scrollbar').width)""")
    check("PC の縦スクロールバーは 2px", bars, ["2px"] * 3)
    cx.close()
    # ── UI 刷新 2: 送信先リスト・稼働リスト・許可待ちの行の形 (例の番号は bd rmv-qgf.4 の依頼の例 1〜7) ──
    ST8 = ["perm", "wait", "ng", "bg", "hold", "ok", "busy", "idle"]
    SHAPE = {"perm": "時計", "wait": "丸に点", "ng": "丸に点", "bg": "丸に点", "hold": "丸に点", "ok": "丸にチェック", "busy": "なし", "idle": "なし"}
    ROLE = {"perm": "rgb(238, 117, 101)", "wait": "rgb(239, 190, 87)", "ng": "rgb(239, 190, 87)", "bg": "rgb(141, 186, 255)", "hold": "rgb(141, 186, 255)", "ok": "rgb(105, 200, 145)"}
    GLOW = {"perm": "rgba(238, 117, 101, 0.25) 0px 0px 0px 3px", "wait": "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px", "ng": "rgba(239, 190, 87, 0.25) 0px 0px 0px 3px"}
    shape = lambda m: "時計" if "M12 6v6l4 2" in m else "丸にチェック" if "m16 9-5.5" in m else "丸に点" if "r='1.85'" in m and "stroke-width='3.5'" in m else "なし" if m in ("none", "") else m[:40]
    # 8 状態の行を送信先リスト (#cchips) と稼働リスト (#tstat) に差し込み、状態アイコンの形・色・光の輪・動きを読んで消す (2 秒ごとの描き直しの前に読み終える)
    ICONS = """(sts) => { const c = document.getElementById('cchips'), t = document.getElementById('tstat'), r = {};
      c.insertAdjacentHTML('beforeend', sts.map(s => `<a class="chip x2 t-${s}"><i class="${s}"></i><time class="${s}">1</time><span>x</span></a>`).join(''));
      t.insertAdjacentHTML('beforeend', sts.map(s => `<div class="trow x2 t-${s}"><i class="${s}"></i><span>x</span></div>`).join(''));
      for (const s of sts) for (const [k, el] of [['送信先リスト', c], ['稼働リスト', t]]) { const i = el.querySelector(`.x2.t-${s} > i`), a = getComputedStyle(i), b = getComputedStyle(i, '::before');
        r[k + ' ' + s] = { mask: b.maskImage === 'none' ? (b.webkitMaskImage ?? 'none') : b.maskImage, color: a.color, bg: a.backgroundColor, border: a.borderTopWidth, glow: a.boxShadow, size: a.width + ' ' + a.height,
          anim: [a.animationName, a.animationDuration, a.animationTimingFunction].join(' '), banim: b.animationName } }
      document.querySelectorAll('.x2').forEach(e => e.remove()); return r }"""
    def icons(pg, hid=None):
        if hid is not None: pg.evaluate(f"document.documentElement.classList.toggle('hid', {str(hid).lower()})")
        return pg.evaluate(ICONS, ST8)
    ANIM = {"busy": "tspin 1s steps(12", "bg": "tblink 2s steps(1)"}  # base.css の i の animation (名前・長さ・刻み)。ほかは止まっている (none)
    def anim_ok(r, label, want):  # want: 状態 → animation の頭の字。無い状態は止まっている
        check(label, {k: v["anim"] for k, v in r.items() if not v["anim"].startswith(want.get(k.split()[-1], "none "))}, {})
    cx = b.new_context(**PC); pg = cx.new_page(); go(pg); r = icons(pg)
    check("例 1 状態アイコンの形 (許可待ち = 時計・入力待ち/返事が要る/裏で待ち/作業待ち = 丸に点・閉じてよい = 丸にチェック・作業中/静か = 輪のまま)", {k: shape(v["mask"]) for k, v in r.items()}, {k: SHAPE[k.split()[-1]] for k in r})
    check("例 1 形の色は今と同じ役 (赤・黄・青・緑) で、地は塗らない (点でなく形)", {k: [v["color"], v["bg"]] for k, v in r.items() if k.split()[-1] in ROLE}, {k: [ROLE[k.split()[-1]], "rgba(0, 0, 0, 0)"] for k in r if k.split()[-1] in ROLE})
    check("例 1 許可待ち・黄には光の輪が残り、ほかは光らない", {k: v["glow"] for k, v in r.items()}, {k: GLOW.get(k.split()[-1], "none") for k in r})
    check("例 1 裏で待ち・作業待ちは青の輪を外して形だけ (線 0)", {k: v["border"] for k, v in r.items() if k.split()[-1] in ("bg", "hold")}, {k: "0px" for k in r if k.split()[-1] in ("bg", "hold")})
    check("例 1 状態アイコンは 14px (見本と同じ)", {v["size"] for v in r.values()}, {"14px 14px"})
    check(f"例 1: 形 (::before) には animation を付けない (付けると隠れたタブ・動きを減らす設定で止まらない)", {k: v["banim"] for k, v in r.items() if v["banim"] != "none"}, {})
    anim_ok(r, f"例 1: 動きは作業中 = 回る (tspin 1s 12 コマ)・裏で待ち = 明滅 (tblink 2s)・ほかは止まる", ANIM)
    anim_ok(icons(pg, True), f"例 1: タブが隠れている間は裏で待ちの明滅だけ止まる (作業中は回る)", {"busy": ANIM["busy"]})
    anim_ok(icons(pg, False), f"例 1: 戻ると裏で待ちの明滅も戻る", ANIM)
    cx.close()
    cx = b.new_context(**PC, reduced_motion="reduce"); pg = cx.new_page(); go(pg)
    anim_ok(icons(pg), f"例 1: 動きを減らす設定では作業中も裏で待ちも止まる", {})
    cx.close()
    # 例 2: 送信先リストの行 (PC)。時刻は右端、答えの頭が間を埋め、選んだ行は青い地で左の色の帯は残る。Codex の行とスマホの行は今の並び
    ROW2 = """() => { const c = document.getElementById('cchips');
      c.insertAdjacentHTML('beforeend', '<a class="chip on x2 r1" style="--rc: rgb(200, 50, 50)"><i class="ok"></i><time class="ok">12:00</time><span>答えの頭がここに入る</span></a>'
        + '<a class="chip x2 r2"><i class="busy"></i><time class="busy">12:00</time><span class="live-codex-label">Codex · pane · 作業中</span></a>'
        + '<a class="chip x2 r3"><i class="idle"></i><time class="idle">12:00</time><span class="live-codex-label">Antigravity · pane · 状態不明<br>返事の頭</span></a>');
      const R = (s) => c.querySelector(s).getBoundingClientRect(), cs = getComputedStyle(c.querySelector('.r1')), row = R('.r1'), tm = R('.r1 > time'), sp = R('.r1 > span');
      const out = { gap: Math.round(row.right - parseFloat(cs.borderRightWidth) - parseFloat(cs.paddingRight) - tm.right), spanLeftOfTime: sp.right <= tm.left, bg: cs.backgroundColor, color: cs.color, band: cs.borderLeftColor + ' ' + cs.borderLeftWidth, icon: getComputedStyle(c.querySelector('.r1 > i')).color,
        order: getComputedStyle(c.querySelector('.r1 > time')).order, codexTimeLeft: R('.r2 > time').left < R('.r2 > span').left, codexOrder: getComputedStyle(c.querySelector('.r2 > time')).order, agyTimeLeft: R('.r3 > time').left < R('.r3 > span').left, agyOrder: getComputedStyle(c.querySelector('.r3 > time')).order };
      document.querySelectorAll('.x2').forEach(e => e.remove()); return out }"""
    cx = b.new_context(**PC); pg = cx.new_page(); go(pg); r = pg.evaluate(ROW2); cx.close()
    check("例 2 PC: 時刻は行の右端 (内側の余白まで 1px 以内)・答えの頭は時刻より左", [abs(r["gap"]) <= 1, r["spanLeftOfTime"], r["order"]], [True, True, "1"])
    check("例 2 PC: 選んだ行は青い地 (#1b2941)・字は --text-selected、左の色の帯は repo の色のまま", [r["bg"], r["color"], r["band"]], ["rgb(27, 41, 65)", "rgb(214, 229, 255)", "rgb(200, 50, 50) 3px"])
    check("例 5 PC: Codex・Antigravity の行は時刻が左のまま (今の並び)", [r["codexTimeLeft"], r["codexOrder"], r["agyTimeLeft"], r["agyOrder"]], [True, "0", True, "0"])
    cx = b.new_context(**SP); pg = cx.new_page(); go(pg); r = pg.evaluate(ROW2); cx.close()
    check("例 5 新スマホ: 送信先リストの行は今の並び (時刻を右端へ送らない)", r["order"], "0")
    check("幅でそろえる 例 1 スマホ: 選んだ行は PC と同じ青い地・明るい字で、左の色の線と状態アイコンの色は残る", [r["bg"], r["color"], r["band"], r["icon"]], ["rgb(27, 41, 65)", "rgb(214, 229, 255)", "rgb(200, 50, 50) 4px", ROLE["ok"]])
    # 例 3・7: 許可待ちの行。端末の許可待ち 1 つと、作業役の許可待ち (Bot許可ボタン) 1 つを /history に足す
    def perm_hist(route):
        try: res = route.fetch(); rows = res.json()
        except Exception: return
        t = rows[0]
        rows += [{**t, "session": "term_p", "name": "perm-p", "repo": "sample-app", "live": True, "perm": {"id": "p9", "tool": "Bash", "detail": "bun test --filter report", "ts": t["ts"]}},
                 {**t, "session": "term_w", "name": "perm-w", "repo": "sample-app", "live": True, "perm": {"id": "w9", "tool": "Bash", "detail": "git push", "ts": t["ts"], "orca": True, "worker": "lookdown",
                  "approval": {"approvalId": "a9", "dispatchId": "d9", "tool": "Bash", "detail": "git push"}}},
                 {**t, "session": "term_n", "name": "wait-n", "repo": "sample-app", "live": True, "end": "ng"}]
        route.fulfill(response=res, json=rows)
    PERM = """() => { const t = document.getElementById('tstat'), b = t.querySelector('.trow.perm button[data-approve]'), w = t.querySelector('.trow.orca button'), row = b.closest('.trow'), sup = b.querySelector('sup');
      const s = (e) => { const c = getComputedStyle(e); return [c.backgroundColor, c.color, c.borderRadius, e.getBoundingClientRect().height] };
      return { btn: s(b), bot: s(w), text: b.innerText, sup: sup.checkVisibility({ visibilityProperty: true }), rowBg: getComputedStyle(row).backgroundColor, rowLine: getComputedStyle(row).borderTopColor, rowH: Math.round(row.getBoundingClientRect().height * 2) / 2 } }"""
    # 幅でそろえた 4 部品 (rmv-tzu7.2) の例 3・4: サイドバーの返事待ち・許可待ちのアイコンと、許可待ちの行の字の色・上下の中央
    TREE = """() => Object.fromEntries(['ng', 'perm'].map(k => { const i = document.querySelector(`#plist .tree-session > i.${k}`), r = document.createRange(); r.selectNodeContents(i.parentElement.querySelector('span'));
      const c = getComputedStyle(i), m = getComputedStyle(i, '::before'), q = i.getBoundingClientRect(); return [k, { mask: m.maskImage, color: c.color, glow: c.boxShadow, size: c.width + ' ' + c.height, gap: Math.round(r.getBoundingClientRect().left - q.right) }] }))"""
    MID = """() => { const row = document.querySelector('#tstat .trow.perm:has(button[data-approve])'), r = document.createRange(), y = (e) => { const q = e.getBoundingClientRect(); return q.top + q.height / 2 }; r.selectNodeContents(row.querySelector('span'));
      const mid = y(row.querySelector('button')); return { color: getComputedStyle(row.querySelector('span')).color, off: [y(row.querySelector('i')) - mid, y(r) - mid] } }"""
    for name, ctx in (("PC", PC), ("スマホ", SP)):
        cx = b.new_context(**ctx); pg = cx.new_page(); sent = {"approve": [], "approve-worker": []}
        pg.route("**/history", perm_hist)
        pg.route(re.compile(r"/approve(-worker)?$"), lambda r: (sent[r.request.url.rsplit("/", 1)[1]].append(r.request.post_data), r.fulfill(status=200, json={})))
        go(pg); pg.wait_for_selector("#tstat .trow.perm button[data-approve]", timeout=8000)
        r = pg.evaluate(PERM); m = pg.evaluate(MID)
        check(f"幅でそろえる 例 4 {name}: 許可待ちの行の字は白で、アイコンと字の中央がボタンと 1px 以内 {m['off']}", [m["color"], max(map(abs, m["off"])) <= 1], ["rgb(232, 234, 241)", True])
        if name == "PC": check("幅でそろえる 例 4 PC: 字が折り返す Bot の許可待ちの行は、アイコンが 1 行目に残る", pg.evaluate("""() => { const t = document.getElementById('tstat'); t.insertAdjacentHTML('beforeend', `<div class="trow perm bot-perm x2"><i class="perm"></i><span>${'長い字 '.repeat(60)}</span></div>`);
          const e = t.querySelector('.x2'), y = (q) => q.getBoundingClientRect().top, r = [e.offsetHeight > 40, y(e.querySelector('i')) - y(e)]; e.remove(); return r }"""), [True, 3])
        check(f"例 3 {name}: 許可ボタンとBot許可ボタンは同じグレー・角丸・高さ", [r["btn"], r["bot"]], [["rgb(27, 29, 35)", "rgb(232, 234, 241)", "7px", r["btn"][3]]] * 2)
        check(f"例 3・7 {name}: ボタンの字は『許可』だけ (y の字は見えない)", [r["text"], r["sup"]], ["許可", False])
        check(f"例 3 {name}: 許可待ちの行は地も枠も無し", [r["rowBg"], r["rowLine"]], ["rgba(0, 0, 0, 0)", "rgba(0, 0, 0, 0)"] if "スマホ" in name else ["rgba(0, 0, 0, 0)", r["rowLine"]])
        pg.evaluate("document.activeElement.blur()"); pg.keyboard.press("y"); pg.wait_for_timeout(500)
        check(f"例 3・7 {name}: y キーで許可が 1 回だけ送られる (今のまま)", [json.loads(x)["id"] for x in sent["approve"]], ["p9"])
        pg.locator("#tstat .trow.orca button").click(); pg.wait_for_timeout(500)
        check(f"例 3 {name}: Bot許可ボタンを押すと作業役の許可が送られる (今のまま)", [json.loads(x)["approvalId"] for x in sent["approve-worker"]], ["a9"])
        check(f"例 3 {name}: 押した後は『許可済み』に替わり、行ごと薄くなる (今のまま)", pg.evaluate("[...document.querySelectorAll('#tstat .trow.perm.sent')].map(e => [e.querySelector('button').innerText, getComputedStyle(e).opacity])"), [["許可済み", "0.45"], ["許可済み", "0.45"]])
        if name == "スマホ": pg.locator("#ptoggle").tap(); pg.locator("#switch-view button:last-child").tap()
        else: pg.locator("#ptoggle:visible, #phead [data-view=main]").first.click()
        pg.wait_for_selector("#plist .tree-session > i.perm"); r = pg.evaluate(TREE)
        check(f"幅でそろえる 例 3 {name}: サイドバーの返事待ち・許可待ちに中のマーク・色・3px の輪が出て、会話名と重ならない", {k: [shape(v["mask"]), v["color"], v["glow"], v["size"], v["gap"]] for k, v in r.items()}, {k: [SHAPE[k], ROLE[k], GLOW[k], "14px 14px", 6] for k in ("ng", "perm")})
    if "スマホ" in name:
        ask = pg.evaluate("""() => { const t = document.getElementById('tstat'); t.insertAdjacentHTML('beforeend', '<div class="trow perm ask x2 q1"><i class="perm"></i><span>質問</span><button data-answer="s" data-n="1">はい</button></div><div class="trow perm ask x2 q2"><i class="perm"></i><span>Rex の画面で答える</span></div>');
          const r = ['q1', 'q2'].map(k => getComputedStyle(t.querySelector('.' + k)).borderTopColor); t.querySelectorAll('.x2').forEach(e => e.remove()); return r }""")
        check(f"例 5 {name}: Rex の回答待ちの行 (回答ボタンあり・なし) は赤い枠のまま (見本に無い物は今の形。新の赤は ① の新と同じ値)", ask, ["rgb(238, 117, 101)"] * 2)
        cx.close()
    # 幅でそろえた 4 部品の例 2: 読み上げボタンの 4 つの印は、どの幅でも同じ線のマークで、絵文字は見えず、印が替わっても帯の部品は動かない
    SPEAK = """() => { const e = document.querySelector('#speak'), r = {}; for (const k of [undefined, 'loading', 'playing', 'paused']) { showSpeak(k); const c = getComputedStyle(e), m = getComputedStyle(e, '::before');
      r[k ?? 'idle'] = { mask: m.maskImage, size: m.width, hidden: c.fontSize === '0px' || c.webkitTextFillColor === 'rgba(0, 0, 0, 0)', boxes: ['#prev', '#next', '#speak', '#rate'].map(s => { const q = document.querySelector(s).getBoundingClientRect(); return [q.x, q.y, q.width, q.height].map(Math.round).join(' ') }).join(' / ') } }
      showSpeak(); return r }"""
    marks = {}
    for name, ctx, widths in (("PC", PC, (1280, 820, 640, 400)), ("スマホ", SP, (390, 820))):
        cx = b.new_context(**ctx); pg = cx.new_page(); go(pg)
        for w in widths:
            pg.set_viewport_size({"width": w, "height": 844}); pg.wait_for_timeout(300); r = pg.evaluate(SPEAK); marks[f"{name} {w}"] = {k: v["mask"] for k, v in r.items()}
            check(f"幅でそろえる 例 2 {name} {w}: 4 つの印は線の太さ 1.8 のマークで、絵文字は見えない", {k: ["stroke-width='1.8'" in v["mask"], v["size"], v["hidden"]] for k, v in r.items()}, {k: [True, "16px" if name == "PC" else "20px", True] for k in r})
            check(f"幅でそろえる 例 2 {name} {w}: 印が替わっても ◀・▶・読み上げボタン・速さの場所と大きさは同じ", len({v["boxes"] for v in r.values()}), 1)
        cx.close()
    check("幅でそろえる 例 2: 4 つの印は互いに違い、どの幅でも同じ", [len(set(marks["PC 1280"].values())), [k for k, v in marks.items() if v != marks["PC 1280"]]], [4, []])
    # 例 4: 稼働リストの畳んだ行。返事待ち (返事が要る) の会話を 1 つ足す
    def wait_hist(route):
        try: res = route.fetch(); rows = res.json()
        except Exception: return
        t = rows[0]; rows += [{**t, "session": "term_n", "name": "wait-n", "repo": "sample-app", "live": True, "end": "ng"}]
        route.fulfill(response=res, json=rows)
    LM = """() => { const m = document.querySelector('#tstat .lmore'), s = m.querySelector('span'), a = getComputedStyle(s, '::before'), z = getComputedStyle(s, '::after'), em = m.querySelector('em');
      return { text: s.innerText, before: a.maskImage === 'none' ? (a.webkitMaskImage ?? 'none') : a.maskImage, after: z.maskImage === 'none' ? (z.webkitMaskImage ?? 'none') : z.maskImage, turn: z.transform,
        em: em && [em.innerText, getComputedStyle(em).fontWeight, getComputedStyle(em).color, getComputedStyle(em.querySelector('i')).width, getComputedStyle(em.querySelector('i')).backgroundColor, getComputedStyle(em.querySelector('i')).boxShadow] } }"""
    cx = b.new_context(**PC); cx.add_init_script("localStorage.removeItem('rmx.chat.lives')"); pg = cx.new_page(); pg.route("**/history", wait_hist); go(pg)
    pg.wait_for_function("document.querySelector('#tstat .lmore em')", timeout=8000); r0 = pg.evaluate(LM)
    pg.locator("#tstat .lmore").click(); pg.wait_for_function("!document.querySelector('#tstat .lives.fold')", timeout=5000); r1 = pg.evaluate(LM)
    pg.locator("#tstat .lmore").click(); pg.wait_for_function("document.querySelector('#tstat .lives.fold')", timeout=5000); r2 = pg.evaluate(LM)
    cx.close()
    check("例 4 畳んだ行は『会話 N 件』(▼ なし)・前に波形・後ろに下向きの山形", [bool(re.fullmatch(r"会話 \d+ 件", r0["text"])), "M22 12h-2.48" in r0["before"], "m6 9 6 6 6-6" in r0["after"], r0["turn"]], [True, True, True, "none"])
    check("例 4 『返事待ち N』は細い字 (400)・--text-secondary に、5px の黄の点 (光らない)", r0["em"][1:], ["400", "rgb(194, 201, 213)", "5px", "rgb(239, 190, 87)", "none"])
    check("例 4 押すと開いて『畳む』と上向きの山形 (180 度)", [r1["text"], "m6 9 6 6 6-6" in r1["after"], r1["turn"], r1["em"]], ["畳む", True, "matrix(-1, 0, 0, -1, 0, 0)", None])
    check("例 4 もう一度押すと畳む (下向きに戻る)", [r2["text"] == r0["text"], r2["turn"]], [True, "none"])
    def bot_hist(route):
        try: res = route.fetch(); rows = res.json()
        except Exception: return
        rows += [{**rows[0], "session": "bot_u", "name": "bot-u", "bot": "Usher", "botChat": "c1", "can": None, "terminal": None, "live": False}]; route.fulfill(response=res, json=rows)
    want = ["I", "B", "TIME", "SPAN"]
    cx = b.new_context(**PC); pg = cx.new_page(); pg.route("**/history", bot_hist); go(pg); pg.wait_for_selector("#cchips .chip.mbot", timeout=8000)
    check(f"例 2・6: 窓口役の Bot の行の子の並び", pg.evaluate("[...document.querySelector('#cchips .chip.mbot').children].map(e => e.tagName)"), want); cx.close()
    # 例 1: 稼働リストを開いた時、光る状態アイコン (返事待ち) の輪が行の上下で切れない。一番上・真ん中・一番下の行と、行が多くて下まで送った時の一番下の行。
    # 輪あり・輪なしの画素の差で輪の高さを測る (14px + 輪 3px × 2 = 20px で、18px の行の上下へ 1px ずつ出る)。行の外枠と #tstat の箱は、手当てを外した時 (1a41997 と同じ) と 0.5px 以内
    def glow_hist(n):
        def h(route):
            try: res = route.fetch(); rows = res.json()
            except Exception: return
            t = rows[0]; rows += [{**t, "session": f"term_g{k}", "name": f"glow-{k}", "live": True, "end": "ng"} for k in range(n)]; rows[0] = {**t, "live": True, "end": "ng"}
            route.fulfill(response=res, json=rows)
        return h
    GROWS = "() => [...document.querySelectorAll('#tstat .lives > .trow')].filter(r => r.querySelector(':scope > i')).map(r => { const a = r.querySelector(':scope > i').getBoundingClientRect(), b = r.getBoundingClientRect(); return [a.left, a.right, b.top, b.bottom] })"
    BOXES = "() => [...document.querySelectorAll('#tstat, #tstat .trow')].map(e => { const r = e.getBoundingClientRect(); return [r.top, r.bottom, r.left, r.right] })"
    UNFIX = "html:root #tstat .trow { overflow: hidden !important; } html:root #tstat .lives { box-sizing: border-box !important; padding: 0 !important; margin: 0 !important; }"
    def glow(br, tag):
        got, moved = {}, {}
        for name, n, end in (("4 行", 3, False), ("17 行を下まで送る", 16, True)):
            cx = br.new_context(**PC, device_scale_factor=2); cx.add_init_script("localStorage.removeItem('rmx.chat.lives')"); pg = cx.new_page(); pg.route("**/history", glow_hist(n)); go(pg)
            pg.locator("#tstat .lmore").click(); pg.wait_for_timeout(400)
            if end: pg.evaluate("document.querySelector('#tstat .lives').scrollTop = 1e6"); pg.wait_for_timeout(200)
            pg.add_style_tag(content="#tstat .trow:not(.x-on) > i, html.x-off #tstat i { box-shadow: none !important; }")
            rows = pg.evaluate(GROWS); shot = lambda: Image.open(io.BytesIO(pg.screenshot(animations="disabled"))).convert("L")
            for where, k in ({"送った一番下": len(rows) - 1} if end else {"一番上": 0, "真ん中": len(rows) // 2, "一番下": len(rows) - 1}).items():
                pg.evaluate("(k) => { [...document.querySelectorAll('#tstat .lives > .trow')].filter(r => r.querySelector(':scope > i')).forEach((e, j) => e.classList.toggle('x-on', j === k)); document.documentElement.classList.remove('x-off') }", k)
                pg.wait_for_timeout(100); on = shot(); pg.evaluate("document.documentElement.classList.add('x-off')"); pg.wait_for_timeout(100); off = shot()
                x0, x1, top, bot = rows[k]; box = tuple(int(v * 2) for v in (x0 - 4, top - 4, x1 + 4, bot + 4))
                d = ImageChops.difference(on.crop(box), off.crop(box)).point(lambda v: 255 if v > 3 else 0).getbbox()
                h = (d[3] - d[1]) / 2 if d else 0  # 輪の高さ。切れなければ 14 + 3 × 2 = 20px、行で切れると 18px 以下 (行の y が端数の時は上下の割れ方が 0.5px ずれるので、高さで見る)
                got[f"{name} {where}"] = "切れない" if h >= 19.5 else f"切れる (輪の高さ {h}px、行は {round(bot - top, 1)}px)"
            if end:  # 途中まで送ると、上に貼り付いた『畳む』の行の上 1px (箱の余白) に下の行がのぞかない
                pg.evaluate("document.querySelector('#tstat .lives').scrollTop = 30"); pg.wait_for_timeout(200)
                m = pg.evaluate("() => { const l = document.querySelector('#tstat .lives').getBoundingClientRect(), m = document.querySelector('#tstat .lmore').getBoundingClientRect(); return [l.left, l.right, m.top] }")
                strip = Image.open(io.BytesIO(pg.screenshot(clip={"x": m[0], "y": m[2] - 1, "width": m[1] - m[0], "height": 2}, animations="disabled"))).convert("L")
                colors = set(strip.crop((0, 0, strip.width, 2)).get_flattened_data())
                got[f"{name} 途中まで送った『畳む』の上 1px"] = "のぞかない" if len(colors) == 1 else f"のぞく (色 {sorted(colors)[:4]})"
            # 検査用に上下の余白を外すと WebKit が scrollTop を 30 から 29 に補正する。
            # 行の外枠を同じスクロール位置で比べる。
            lives = pg.locator("#tstat .lives")
            initial = lives.evaluate("el => el.scrollTop")
            a = pg.evaluate(BOXES); pg.add_style_tag(content=UNFIX); pg.wait_for_timeout(100)
            lives.evaluate("(el, y) => el.scrollTop = y", initial)
            z = pg.evaluate(BOXES)
            moved[name] = len(a) == len(z) and max(abs(u - v) for p_, q_ in zip(a, z) for u, v in zip(p_, q_)) <= 0.5
            cx.close()
        check(f"例 1 {tag}稼働リストを開いた時、返事待ちの光の輪は一番上・真ん中・一番下の行でも上下で切れない (送った時も『畳む』の上に行がのぞかない)", got, {k: "のぞかない" if "畳む" in k else "切れない" for k in got})
        check(f"例 1・5 {tag}輪の手当てで行の外枠と #tstat の箱は動かない (手当てを外した時と 0.5px 以内)", moved, {k: True for k in moved})
    glow(b, "")
    # 例 5: 状態アイコン以外の部品の形・色を基準値と比べる。
    KEEP = """() => { const t = document.getElementById('tstat'), c = document.getElementById('cchips');
      t.insertAdjacentHTML('beforeend', '<div class="trow perm ask x2 k1"><i class="perm"></i><span>質問</span><button data-answer="s" data-n="1">はい</button></div>'
        + '<div class="trow perm orca x2 k2"><i class="perm"></i><span>作業役</span><em>Bot許可</em></div>'
        + '<div class="trow note x2 k3" style="--rc: rgb(1, 2, 3)"><i class="ng"></i><span>Usher 判断待ち: 件名</span><time>1分</time></div>'
        + '<div class="trow note more x2 k4"><span>▼ Bot の知らせ 3 件</span><em><i class="ng"></i>判断待ち 1</em></div>');
      c.insertAdjacentHTML('beforeend', '<a class="chip mbot x2 k5"><i class="mbot">🤖</i><time>12:00</time><em class="owed">💡</em><span>x</span></a>');
      const P = (e) => { const s = getComputedStyle(e); return [s.backgroundColor, s.borderTopColor, s.borderTopWidth, s.borderLeftColor, s.color, s.fontWeight, s.fontSize, s.borderRadius, s.boxShadow].join(' | ') };
      const out = { '回答ボタン': P(t.querySelector('.k1 button')), '『Bot許可』の札': P(t.querySelector('.k2 em')), 'Bot通知欄の 1 件の行': P(t.querySelector('.k3')), 'Bot通知欄の 1 件の行の字': P(t.querySelector('.k3 span')),
        'Bot通知欄の数の点': P(t.querySelector('.k4 em i')) + ' | ' + getComputedStyle(t.querySelector('.k4 em i')).width, 'Bot通知欄の数の字': P(t.querySelector('.k4 em')), '紫の Bot の行': P(c.querySelector('.k5')), '電球アイコン': P(c.querySelector('.k5 em')), '🤖': P(c.querySelector('.k5 i')) };  // 🤖 の幅は字体で決まる (Linux の CI では違う) ので見ない
      document.querySelectorAll('.x2').forEach(e => e.remove()); return out }"""
    cx = b.new_context(**PC); pg = cx.new_page(); go(pg); got = pg.evaluate(KEEP); cx.close()
    if os.environ.get("KEEP_PRINT"): print(json.dumps(got, ensure_ascii=False, indent=1))  # 期待値を取り直す時
    WANT5 = {  # 2d079e7 で KEEP_PRINT=1 で出した値 (札の字の色だけは、許可待ちの行の字を白にした後の値)
        "回答ボタン": "rgb(107, 107, 107) | rgb(238, 117, 101) | 1px | rgb(238, 117, 101) | rgb(255, 255, 255) | 400 | 11px | 7px | none",
        "『Bot許可』の札": "rgba(0, 0, 0, 0) | rgb(238, 117, 101) | 1px | rgb(238, 117, 101) | rgb(232, 234, 241) | 700 | 11px | 4px | none",
        "Bot通知欄の 1 件の行": "rgba(0, 0, 0, 0) | rgb(163, 169, 182) | 0px | rgb(1, 2, 3) | rgb(163, 169, 182) | 400 | 12px | 0px | none",
        "Bot通知欄の 1 件の行の字": "rgba(0, 0, 0, 0) | rgb(163, 169, 182) | 0px | rgb(163, 169, 182) | rgb(163, 169, 182) | 400 | 12px | 0px | none",
        "Bot通知欄の数の点": "rgb(239, 190, 87) | rgb(232, 234, 241) | 0px | rgb(232, 234, 241) | rgb(232, 234, 241) | 700 | 12px | 50% | rgba(239, 190, 87, 0.25) 0px 0px 0px 3px | 10px",
        "Bot通知欄の数の字": "rgba(0, 0, 0, 0) | rgb(232, 234, 241) | 0px | rgb(232, 234, 241) | rgb(232, 234, 241) | 700 | 12px | 0px | none",
        "紫の Bot の行": "rgb(109, 40, 217) | rgb(109, 40, 217) | 1px | rgb(109, 40, 217) | rgb(255, 255, 255) | 600 | 12px | 8px | none",
        "電球アイコン": "rgba(0, 0, 0, 0) | rgb(255, 255, 255) | 0px | rgb(255, 255, 255) | rgb(255, 255, 255) | 400 | 12px | 0px | none",
        "🤖": "rgba(0, 0, 0, 0) | rgb(255, 255, 255) | 0px | rgb(255, 255, 255) | rgb(255, 255, 255) | 600 | 12px | 0px | none",
    }
    for k, v in WANT5.items(): check(f"例 5 {k} の形と色", got.get(k), v)
    check("例 5 見比べた部品の数", len(WANT5), 9)

    # WebKit でも状態アイコンの形と光の輪を確かめる。
    try: w = p.webkit.launch()
    except Exception as e:
        print("skip webkit: 入っていない (" + str(e).splitlines()[0][:80] + ")")
        w = None
    if w is not None:
        cx = w.new_context(viewport={"width": 1280, "height": 800}, color_scheme="dark"); pg = cx.new_page()
        go(pg); r = icons(pg)
        check("例 1 webkit 状態アイコンの形 (mask) が出る", {k: shape(v["mask"]) for k, v in r.items()}, {k: SHAPE[k.split()[-1]] for k in r})
        cx.close(); glow(w, "webkit ")

    # ステップ 3。見本の割り当てには空き 2 つと、マークを出さない短い文・長い文を用意する。
    tmp = Path(os.environ["TEST_TMP"])
    keys_file = tmp / "state/keys.json"
    quick_keys = {"1": "続き", "2": "/compact", "3": "A", "4": "B", "5": "/exit",
                  "6": "全て推奨", "7": "", "8": "", "9": "sync", "0": "C"}
    keys_file.write_text(json.dumps(quick_keys))
    (tmp / "nlive").write_text("2")
    def composer_reply(n, minute=0, text="受け取った文を整理しました。"):
        now = dt.datetime.now(dt.timezone.utc) + dt.timedelta(minutes=minute, seconds=n)
        stem = f"{now:%Y%m%dT%H%M%S}000-c{n:07d}"
        path = tmp / "state/history"
        data = {"cwd": "/work/postcards", "session_id": f"c{n:07d}-0000-4000-8000-000000000000",
                "ts": now.isoformat(), "terminal": f"term_{n}", "name": f"{stem}.md"}
        (path / f"{stem}.md").write_text("1\\. " + text)
        (path / f"{stem}.json").write_text(json.dumps(data))
    composer_reply(101)
    composer_reply(102)
    on = "#cchips .chip.on"
    qsel = lambda k: f'#cact .q[data-k="{k}"]'
    def composer_page(br, **opts):
        ctx = br.new_context(**opts)
        ctx.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
        return ctx, ctx.new_page()
    def composer_open(pg):
        pg.goto(f"{base}/?s=term_102")
        pg.wait_for_function("""document.querySelector('#cact .q[data-k="9"]') &&
            document.querySelector('#cchips .chip[data-s="term_102"]') && !document.querySelector('#csend').disabled""", timeout=10000)

    def composer_shape(br, tag):
        for width in (1280, 1200, 820, 640, 420, 400):
            scale = 4 if width in (1280, 420) else 1
            ctx, pg = composer_page(br, device_scale_factor=scale, **{**PC, "viewport": {"width": width, "height": 800}})
            pg.route("**/media?**", lambda route: route.fulfill(json=[{"p": "/work/postcards/preview.png", "t": 0}]))
            pg.route("**/file?**", lambda route: route.fulfill(content_type="image/png", body=composer_png))
            composer_open(pg)
            if width >= 900:
                expect(pg.locator("#proj #cmedia img")).to_be_attached()
                expect(pg.locator("#cmedia")).to_be_hidden()
            bounds = pg.evaluate("""() => {
              const rect = e => e.getBoundingClientRect().toJSON();
              const bar = document.querySelector('#cbar');
              return {q: [...document.querySelectorAll('#cact .q')].map(rect),
                c: ['ctext','cbar','cchips','cform','tstat','cmedia'].map(id => rect(document.getElementById(id))),
                actions: ['#cattach','[data-cmd=model]','[data-cmd=effort]','#csend'].map(sel => rect(bar.querySelector(sel))),
                frame: ['#ctext','#cbar'].map(sel => { const s = getComputedStyle(document.querySelector(sel));
                  return [s.backgroundColor, s.borderTopWidth, s.borderBottomWidth, s.borderLeftWidth, s.borderRightWidth]; })
              }
            }""")
            t, rail, chips, form, stats, media = bounds["c"]
            q = bounds["q"]
            a = bounds["actions"]
            clip, model, effort, send = a
            check(f"ステップ 3 例 1 {tag} {width}: クイックボタンがパネル入力欄のすぐ上に 1 列",
                  len(q) == 8 and all(28 <= r["width"] <= 48 and r["top"] == q[0]["top"] and 0 < t["top"]-r["bottom"] <= 12 for r in q)
                  and all(x["right"] <= y["left"] for x, y in zip(q, q[1:])), True)
            check(f"ステップ 3 例 1 {tag} {width}: 枠の下の行に 📎、model、effort、右端に送信",
                  abs(t["bottom"]-rail["top"]) <= .5 and t["left"] == rail["left"] and t["right"] == rail["right"]
                  and bounds["frame"][0] == [bounds["frame"][1][0], "1px", "0px", "1px", "1px"]
                  and bounds["frame"][1][1:] == ["0px", "1px", "1px", "1px"]
                  and all(r["width"] > 0 and r["height"] > 0 and rail["top"] <= r["top"] < r["bottom"] <= rail["bottom"] for r in a)
                  and all(x["right"] <= y["left"] for x, y in zip(a, a[1:])), True)
            check(f"{tag} {width}: パネル入力欄の下の行と左・下・右の余白",
                  (rail["height"], clip["left"]-rail["left"], rail["bottom"]-send["bottom"], rail["right"]-send["right"]),
                  (27, 3, 3, 3))
            if width in (1280, 420):
                check(f"{tag} {width}: 字を打つ所と下の行の合計", t["height"] + rail["height"], 105 if width == 1280 else 87)
            centers = [(r["top"] + r["bottom"]) / 2 for r in a]
            check(f"{tag} {width}: クリップ・model・effort・送信ボタンの寸法と上下の中心",
                  ([r["height"] for r in a], clip["width"], send["width"], max(centers)-min(centers) <= 1),
                  ([24] * 4, 26, 28, True))
            if scale == 4:
                # 擬似要素は矩形を直接読めないので、赤い地の上の白い画素の外接矩形を測る。
                shot = Image.open(io.BytesIO(pg.screenshot())).convert("RGB")
                left, top, right, bottom = (round(send[k] * scale) for k in ("left", "top", "right", "bottom"))
                white = shot.crop((left, top, right, bottom)).getchannel("G").point(lambda g: 255 if g >= 180 else 0)
                box = white.getbbox()
                offset = tuple((box[i] + box[i+2] - white.size[i]) / (2 * scale) for i in (0, 1)) if box else None
                check(f"{tag} {width}: 紙飛行機の中心のずれ {offset} は左に 1px、上下は中央 (各 ±0.5px)",
                      offset is not None and abs(offset[0] + 1) <= .5 and abs(offset[1]) <= .5, True)
            if width >= 900:
                check(f"ステップ 5a 例 4 {tag} {width}: 送信先リスト、パネル入力欄、稼働リストの順",
                      chips["bottom"] <= form["top"] and form["bottom"] <= stats["top"] and media["height"] == 0, True)
            if width == 1280:
                buttons = pg.locator("#cact .q")
                marks = buttons.evaluate_all("""els => els.map(e => {
                  const label = e.querySelector('span'), s = getComputedStyle(e, '::before');
                  return [e.dataset.k, e.dataset.t, e.title, e.getAttribute('aria-label'),
                    label && getComputedStyle(label).display,
                    getComputedStyle(e).color, s.maskImage || s.webkitMaskImage, label && label.scrollWidth > label.clientWidth];
                })""")
                visible_keys = [(k, text) for k, text in quick_keys.items() if text]
                check(f"ステップ 3 例 2 {tag}: 空きの番号を詰めても番号と元の文は同じ",
                      [(r[0], r[1]) for r in marks], visible_keys)
                check(f"ステップ 3 例 2 {tag}: マーク・字の切替と /exit の赤",
                      [(r[0], r[4] == "none", r[5] == "rgb(255, 147, 136)") for r in marks],
                      [(k, k in "1256", k == "5") for k, _ in visible_keys])
                check(f"ステップ 3 例 2 {tag}: 4 種類のマークと短い任意の文",
                      len({r[6] for r in marks if r[4] == "none" and "data:image/svg+xml" in r[6]}) == 4
                      and all(not r[7] for r in marks if r[4] != "none"), True)
                check(f"ステップ 3 例 2 {tag}: クイックボタンの title と aria-label",
                      [(r[2], r[3]) for r in marks], [(f"{v} を送る ({k})",) * 2 for k, v in visible_keys])
                send = pg.locator("#csend")
                check(f"ステップ 3 例 1 {tag}: 送信の名前",
                      (pg.get_by_role("button", name="送信", exact=True).and_(send).count(),
                       send.get_attribute("title"), send.get_attribute("aria-label")), (1, "送信", "送信"))
                check(f"ステップ 3 例 1 {tag}: 紙飛行機、赤い地、📎 の形",
                      pg.evaluate("""['#csend','#cattach'].map(sel => {
                        const e = document.querySelector(sel), s = getComputedStyle(e), icon = getComputedStyle(e, '::before');
                        return [s.fontSize, icon.width, icon.height, (icon.maskImage || icon.webkitMaskImage).includes('data:image/svg+xml'),
                          s.backgroundImage.includes('rgb(228, 66, 58)')];
                      })"""), [["0px", "16px", "16px", True, True], ["0px", "19px", "19px", True, False]])
            ctx.close()
        # 長い文を枠に収め、マウスを乗せると番号と全文を表示する。
        long_text = "次の図版を角丸付きのカードに入れてください"
        keys_file.write_text(json.dumps({**quick_keys, "9": long_text}))
        ctx, pg = composer_page(br, **PC)
        composer_open(pg)
        pg.wait_for_function("(text) => document.querySelector('#cact .q[data-k=\\'9\\']')?.dataset.t === text", arg=long_text)
        for key, msg in (("2", "/compact"), ("9", long_text)):
            loc = pg.locator(qsel(key)); loc.hover()
            # Chromium は 1 つの文字列、WebKit は content の式ごとに分けて返す。
            content = loc.evaluate("(e) => getComputedStyle(e, '::after').content")
            check(f"ステップ 3 例 2 {tag}: {key} の補足に番号と全文",
                  "".join(re.findall(r'"([^"]*)"', content)), f"{key}　{msg}")
        check(f"ステップ 3 例 2 {tag}: 長い割り当ては省略",
              pg.locator(qsel("9") + " > span").evaluate("""e => e.scrollWidth > e.clientWidth
                && e.parentElement.getBoundingClientRect().width <= 48 && getComputedStyle(e).textOverflow === 'ellipsis'"""), True)
        ctx.close()
        keys_file.write_text(json.dumps({k: f"{text} {long_text}" for k, text in quick_keys.items()}))
        ctx, pg = composer_page(br, **PC)
        composer_open(pg)
        check(f"ステップ 3 例 2 {tag}: 長い割り当て 10 件も 1 列に収まる",
              pg.locator("#cact .q").evaluate_all("""els => els.length === 10 && els.every(e => {
                const r = e.getBoundingClientRect(), form = document.getElementById('cform').getBoundingClientRect();
                return r.top === form.top && r.width > 0 && r.left >= form.left && r.right <= form.right + 0.5;
              })"""), True)
        ctx.close()
        keys_file.write_text(json.dumps(quick_keys))

    png = io.BytesIO(); Image.new("RGB", (4, 4), "#165f75").save(png, format="PNG")
    composer_png = png.getvalue()
    composer_shape(b, "Chromium")
    # 各経路で送信の応答を待った直後、マウスも焦点も動かさずに ↓↑ を押す。
    def sent_texts():
        pth = tmp / "terminal"
        return [m for m in re.findall(r"terminal send --terminal (\S+) --text (.*?) --json", pth.read_text() if pth.exists() else "")
                if m[1] != "\x15\x7f"]
    def composer_send():
        ctx, pg = composer_page(b, **PC)
        composer_open(pg)
        text = pg.locator("#ctext")
        send = pg.locator("#csend")
        pg.locator('#cchips .chip[data-s="term_102"]').click()
        expect(pg.locator(on)).to_have_attribute("data-s", "term_102")
        before = len(sent_texts())
        results = []
        for name, msg in (("送信", "下絵を確認"), ("⌘+Enter", "余白を確認"), ("クイックボタン", "A"), ("数字キー", "B")):
            if name in ("送信", "⌘+Enter"):
                text.fill(msg)
            elif name == "数字キー":
                pg.locator("#cchips .chip.on").focus()
                check(f"ステップ 3 例 3: 数字キーの焦点はパネル入力欄の外", pg.evaluate("document.activeElement.id != 'ctext'"), True)
            with pg.expect_response(lambda r: r.url == base + "/send", timeout=7000) as sent:
                if name == "送信": send.click(timeout=3000)
                elif name == "⌘+Enter": pg.keyboard.press("Meta+Enter")
                elif name == "クイックボタン": pg.locator(qsel("3")).click()
                else: pg.keyboard.press("4")
            expect(send).to_be_enabled()
            focused = pg.evaluate("document.activeElement.id")
            pg.keyboard.press("ArrowDown")
            expect(pg.locator(on)).to_have_attribute("data-s", "term_101")
            down = pg.locator(on).get_attribute("data-s")
            pg.keyboard.press("ArrowUp")
            expect(pg.locator(on)).to_have_attribute("data-s", "term_102")
            result = (sent.value.status, sent_texts()[before:][-1:], focused, down, pg.locator(on).get_attribute("data-s"))
            check(f"ステップ 3 例 3: {name} の直後 ↓↑ で選択が移る", result, (200, [("term_102", msg)], "ctext", "term_101", "term_102"))
            results.append(result)
        before = len(sent_texts())
        text.fill("下書き")
        pg.keyboard.press("4")
        pg.keyboard.press("ArrowDown")
        check(f"ステップ 3 例 3: 入力中は数字を入力し、↓ で送り先が変わらない",
              (text.input_value(), pg.locator(on).get_attribute("data-s"), len(sent_texts())-before), ("下書き4", "term_102", 0))
        ctx.close()
        return results

    composer_send()

    def unavailable_history(route):
        response = route.fetch()
        entries = response.json()
        for entry in entries:
            if entry["session"] == "term_102":
                entry["can"]["send"] = False
                entry["perm"] = {"id": "layout-fixture", "tool": "Bash", "detail": "printf sample", "ts": entry["ts"]}
        route.fulfill(response=response, json=entries)
    for br, tag in ((b, "Chromium"), (w, "WebKit")):
        if br is None: continue
        ctx, pg = composer_page(br, **PC)
        pg.route("**/history", unavailable_history)
        pg.goto(base + "/?s=term_102")
        expect(pg.locator('#tstat .trow.perm[data-s="term_102"]')).to_have_count(1, timeout=10000)
        controls = pg.locator("#cact .q, #csend")
        check(f"ステップ 3 例 4 {tag}: 送れない許可待ちの会話ではクイックボタンと送信が無効で薄い",
              controls.evaluate_all("els => els.map(e => [e.disabled, getComputedStyle(e).opacity])"), [[True, "0.35"]] * 9)
        check(f"ステップ 3 例 4 {tag}: 送れない時はパネル入力欄の薄い字も薄くなる",
              pg.locator("#ctext").evaluate("e => [e.disabled, getComputedStyle(e, '::placeholder').opacity]"), [True, "0.35"])
        ctx.close()

    ctx, pg = composer_page(b, **PC)
    composer_open(pg)
    text = pg.locator("#ctext")
    text.focus()
    pg.evaluate("""() => {
      window.imeEvents = [];
      for (const type of ['keydown', 'compositionend']) document.querySelector('#ctext').addEventListener(type, e => {
        if (e.type === 'compositionend') imeEvents.push([e.type, e.data]);
        else if (e.key === 'Enter') imeEvents.push([e.type, e.isTrusted, e.isComposing, e.metaKey]);
      });
    }""")
    cdp = ctx.new_cdp_session(pg)
    send_posts = []
    pg.on("request", lambda req: send_posts.append(req.url) if req.url == base + "/send" else None)
    before = len(sent_texts())
    for key in ("Enter", "Meta+Enter"):
        cdp.send("Input.imeSetComposition", {"text": "はがき", "selectionStart": 3, "selectionEnd": 3})
        meta = key == "Meta+Enter"
        cdp.send("Input.dispatchKeyEvent", {"type": "rawKeyDown", "key": "Enter", "code": "Enter", "windowsVirtualKeyCode": 13, "modifiers": 4 if meta else 0})
        cdp.send("Input.dispatchKeyEvent", {"type": "keyUp", "key": "Enter", "code": "Enter", "windowsVirtualKeyCode": 13, "modifiers": 4 if meta else 0})
    cdp.send("Input.insertText", {"text": "葉書"})
    cdp.detach()
    check("ステップ 3 例 4: Chromium で変換中の Enter・⌘+Enter は送らず確定した字を残す",
          (pg.evaluate("imeEvents"), text.input_value(), send_posts, len(sent_texts())-before),
          ([["keydown", True, True, False], ["keydown", True, True, True], ["compositionend", "葉書"]], "葉書", [], 0))

    # 添付を選んでから選択範囲を作り、同じ会話の新着を server から読ませる。
    with pg.expect_file_chooser() as chooser:
        pg.locator("#cattach").click()
    chooser.value.set_files({"name": "postcard.png", "mimeType": "image/png", "buffer": composer_png})
    expect(pg.locator("#cimgs img")).to_be_visible()
    text.fill("図版の下に説明を足す")
    text.evaluate("""e => {
      window.draftNode = e; window.draftImg = document.querySelector('#cimgs img').src;
      e.setSelectionRange(2, 6);
    }""")
    reply_text = "新しい図版を確認しました。"
    composer_reply(102, minute=1, text=reply_text)
    expect(pg.locator("#reply")).to_contain_text(reply_text, timeout=10000)
    check("ステップ 3 例 4: 新着で描き直しても入力欄の要素・焦点・字・選択と画像が残る",
          text.evaluate("""e => [window.draftNode === e, document.activeElement === e, e.value,
            e.selectionStart, e.selectionEnd, !document.getElementById('cimgs').hidden,
            [...document.querySelectorAll('#cimgs img')].map(img => img.src === window.draftImg)]"""),
          [True, True, "図版の下に説明を足す", 2, 6, True, [True]])
    ctx.close()

    for width in (390, 820):
        ctx, pg = composer_page(b, **{**SP, "viewport": {"width": width, "height": 900}})
        composer_open(pg)
        if width == 390: pg.locator("#chead").tap()
        actual = pg.evaluate("""() => {
          const get = id => document.getElementById(id), form = get('cform');
          const rect = id => get(id).getBoundingClientRect().toJSON();
          return {mobile: document.documentElement.classList.contains('mob'), head: get('chead').parentElement.id,
            text: rect('ctext'), attach: rect('cattach'), send: rect('csend'), menu: rect('ptoggle'),
            picks: [...form.querySelectorAll('select')].map(e => [e.tagName, getComputedStyle(e).appearance,
              [...e.options].map(o => [o.value, o.textContent]), e.getBoundingClientRect().toJSON()])};
        }""")
        ctx.close()
        picks = actual["picks"]
        options = [[label for _, label in pick[2]] for pick in picks]
        expected = "dock"
        check(f"ステップ 3 例 5 スマホ幅 {width}: 入力欄、📎、送り先、ネイティブ select と略さない候補",
              actual["mobile"] and actual["head"] == expected
              and all(actual[k]["width"] > 0 and actual[k]["height"] > 0 for k in ("text", "attach", "send"))
              and len(picks) == 2 and all(pick[0] == "SELECT" and pick[3]["width"] > 0 for pick in picks)
              and "sonnet" in options[0] and "xhigh" in options[1], True)
        bar = [p[3] for p in actual["picks"]] + [actual["attach"], actual["send"]]
        check(f"ステップ 3 例 5 スマホ幅 {width}: 入力欄の下に model・effort・📎・送信、ハンバーガーメニューはその下",
              all(left["x"] + left["width"] <= right["x"] + 1
                  and abs(left["y"] + left["height"]/2 - right["y"] - right["height"]/2) <= 2
                  for left, right in zip(bar, bar[1:]))
              and bar[0]["y"] >= actual["text"]["y"] + actual["text"]["height"]
              and actual["menu"]["height"] >= 44 and actual["menu"]["y"] >= bar[-1]["y"] + bar[-1]["height"] - 1, True)

    if w is not None:
        composer_shape(w, "WebKit")

    # ステップ 4。実際の返事に続けて行メモを付け、送信先リストの移動まで試す。
    composer_reply(102, 3, "確認項目\n\n2\\. 一覧\n" + "\n".join(f"{n} 余白を確認" for n in "ⅰⅱⅲⅳⅴⅵⅶⅷ"))
    def notes_page(br, width, mobile=False):
        ctx = br.new_context(**{**(SP if mobile else PC), "viewport": {"width": width, "height": 900}})
        if not mobile: ctx.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
        pg = ctx.new_page()
        pg.set_default_timeout(15000)
        pg.goto(f"{base}/?s=term_102")
        pg.wait_for_selector("#reply .ln.item[data-pin]")
        return pg

    def pin(pg):
        pg.locator("#reply .num").first.click()
        field = pg.locator(".pin textarea").first
        expect(field).to_be_visible()
        return field

    def box(pg, selector):
        return pg.locator(selector).first.bounding_box()

    for br, tag in ((b, "Chromium"), (w, "WebKit")):
        if br is None: continue
        for width, mobile in ((1700, False), (1200, False), (400, False), (390, True), (820, True)):
            pg = notes_page(br, width, mobile)
            pin(pg)
            if width == 390:
                pg.locator("#dpen").click()
            field = pg.locator("#margin .pin textarea" if width == 1700 else "#pins .pin textarea")
            field.fill("確認")
            expect(field).to_be_focused()
            color = "e => getComputedStyle(e).color"
            normal = pg.locator("#free").evaluate(color)
            check(f"{tag} {width}: 赤メモの入力中の字は全体メモ欄と同じ色", field.evaluate(color), normal)
            field.blur()
            expect(field).not_to_be_focused()
            check(f"{tag} {width}: 焦点を外した赤メモの字も全体メモ欄と同じ色", field.evaluate(color), normal)
            pg.context.close()

        pg = notes_page(br, 1700)
        for row in pg.locator("#reply .ln.item[data-pin]").all(): row.click()
        expect(pg.locator("#margin .pin")).to_have_count(8)
        dims = pg.locator("#margin .pin").evaluate_all("""nodes => nodes.map(n => {
          const a = document.querySelector('#reply [data-pin="' + n.dataset.k + '"]').getBoundingClientRect();
          const r = n.getBoundingClientRect(), b = n.querySelector('b');
          return [a.top, r.top - a.top, r.height, b.scrollWidth <= b.clientWidth];
        })""")
        print(tag, "行上端・差・高さ・番号が収まる", dims)
        check(f"ステップ 4 例 1 {tag}: 連続 8 行でずれなし、空の高さ 28±2px", all(abs(d) <= .5 and 26 <= h <= 30 and fits for _, d, h, fits in dims), True)
        check(f"ステップ 4 例 2 {tag}: 余白の行メモの数と丸い枠", pg.locator("#tray").evaluate("""t => [t.dataset.count, getComputedStyle(t,'::after').content,
          getComputedStyle(t).borderRadius, getComputedStyle(t).borderTopWidth]"""), ["8", '"8"', "12px", "1px"])
        note = pg.locator("#margin .pin textarea").last
        note.fill("長い行メモ。" * 30)
        check(f"ステップ 4 例 1 {tag}: 長い赤メモは伸びる", box(pg, "#margin .pin:last-child")["height"] > 30, True)
        note.fill("")
        for width in (1700, 1200, 820, 400):
            pg.set_viewport_size({"width": width, "height": 900})
            if width != 1700: expect(pg.locator("#pins .pin")).to_have_count(8)
            pg.wait_for_function("w => innerWidth === w && document.documentElement.classList.contains('xs') === (w < 600)", arg=width)
            actions = pg.evaluate("""['free','fattach','send'].map(id => document.getElementById(id).getBoundingClientRect().toJSON())""")
            check(f"ステップ 4 例 2・3 {tag} {width}: 全体メモ欄と📎・送信が横並び",
                  all(r["width"] > 0 and r["height"] > 0 for r in actions)
                  and all(a["x"] + a["width"] <= z["x"] + .5 and abs(a["y"]+a["height"]/2-z["y"]-z["height"]/2) <= 1 for a,z in zip(actions, actions[1:])), True)
            check(f"ステップ 4 例 2・3 {tag} {width}: マークと名前", pg.locator("#fattach, #send").evaluate_all("""els => els.map(e => {
              const i = getComputedStyle(e,'::before');
              return i.height === '18px' && !!e.title && !!e.ariaLabel && (i.maskImage || i.webkitMaskImage).includes('data:image/svg+xml');
            })"""), [True]*2)
            expect(pg.locator("#copy")).to_be_hidden()
            if width != 1700:
                check(f"ステップ 4 例 3 {tag} {width}: 写しと赤メモを 1 行に収める", pg.locator("#pins .pin").first.evaluate("""n => {
                  const q = n.querySelector('.q').getBoundingClientRect(), f = n.querySelector('textarea').getBoundingClientRect();
                  return q.width > 0 && f.width > 0 && q.right <= f.left && q.bottom > f.top && q.top < f.bottom && n.scrollWidth <= n.clientWidth;
                }"""), True)
        pg.context.close()
        for method in ("紙飛行機", "Meta+Enter"):
            pg = notes_page(br, 1280)
            pg.locator('#cchips .chip[data-s="term_102"]').click()
            expect(pg.locator(on)).to_have_attribute("data-s", "term_102")
            # 空のパネル入力欄では焦点が移っても ↓↑ が効くため、書きかけを残す。
            pg.locator("#ctext").fill("書きかけ")
            field = pin(pg)
            field.press("Escape")
            expect(pg.locator(".pin")).to_have_count(0)
            field = pin(pg)
            field.fill("確認")
            field.press("Enter")
            expect(field).to_have_value("確認")
            field.press("Shift+Enter")
            expect(field).to_have_value("確認\n")
            field.press("Escape")
            check(f"ステップ 4 例 6 {tag}: 書きかけの Esc は抜けるだけ", field.evaluate("e => e !== document.activeElement"), True)
            pg.locator("#free").fill("全体")
            field.focus()
            stamp = pg.evaluate("new Date(cur.ts).toLocaleTimeString('ja-JP', {hour:'2-digit', minute:'2-digit', hour12:false})")
            offset = (tmp / "terminal").stat().st_size if (tmp / "terminal").exists() else 0
            with pg.expect_response(base + "/send") as sent:
                if method == "紙飛行機": pg.locator("#send").click()
                else: pg.keyboard.press(method)
            expect(pg.locator("#tray")).to_be_hidden()
            expect(pg.locator(".pin")).to_have_count(0)
            pg.keyboard.press("ArrowDown")
            expect(pg.locator(on)).to_have_attribute("data-s", "term_101")
            pg.keyboard.press("ArrowUp")
            expect(pg.locator(on)).to_have_attribute("data-s", "term_102")
            data = sent.value.request.post_data_json
            check(f"ステップ 4 例 6 {tag}: {method} 直後の ↓↑ と送信内容",
                  (sent.value.status, data["text"], data["images"]), (200, f"【赤ペン】({stamp} の返事へ)\n1「確認項目」→ 確認\n全体", []))
            check(f"ステップ 4 例 6 {tag}: 元の会話へ同じ文が届く", f"terminal send --terminal term_102 --text {data['text']} --json" in (tmp / "terminal").read_bytes()[offset:].decode(), True)
            pg.context.close()

    for width in (390, 820):
        pg = notes_page(b, width, True)
        dock = ("#mobile-images", "#mobile-history", "#dpen", "#chead", "#ptoggle")
        before = [box(pg, s) for s in dock]
        field = pin(pg)
        if width == 390:
            expect(pg.locator("#reply .pin")).to_be_visible()
            pg.locator("#dpen").click()
            expect(pg.locator("#pins .pin")).to_be_visible()
        elif not pg.locator("#free").is_visible():
            pg.locator("#dpen").tap()
        check(f"ステップ 4 例 5 {width}: 行メモを開いてもスマホ下部バーの位置と大きさを維持",
              [box(pg, s) for s in dock], before)
        card, free, send = [box(pg, s) for s in ("#pins .pin", "#free", "#send")]
        lower = box(pg, "#ptoggle")
        check(f"ステップ 4 例 4 {width}: 行メモと全体メモ欄を下端に積む",
              0 <= free["y"] - card["y"] - card["height"] <= 10 and free["y"] < send["y"]
              and send["y"] + send["height"] <= lower["y"] + 1 and lower["y"] + lower["height"] >= 888, True)
        if width == 390:
            pg.locator("#dpen").tap()
            field.press("Escape")
            expect(pg.locator("#dpen b")).to_have_text("0")
            field = pin(pg)
            field.fill("確認")
            pg.locator("#dpen").tap()
            pg.locator("#send").click()
            expect(pg.locator("#dpen b")).to_have_text("0")
            check("ステップ 4 例 5: 送った後のスマホ下部バー", [box(pg, s) for s in dock], before)
        pg.context.close()

    pg = notes_page(b, 1700)
    field = pin(pg)
    check("ステップ 4 例 9: 本文エリアの丸い番号と赤い左線", pg.locator("#reply .pinned").first.evaluate("""e => {
      const n = getComputedStyle(e.querySelector('.num')), s = getComputedStyle(e);
      return [n.borderRadius, n.backgroundColor, s.borderLeftColor];
    }"""), ["50%", "rgb(228, 66, 58)", "rgb(228, 66, 58)"])
    cdp = pg.context.new_cdp_session(pg)
    for name, el in (("赤メモ", field), ("全体メモ欄", pg.locator("#free"))):
        el.focus()
        el.evaluate("""e => {
          window.original = e; window.events = [];
          e.addEventListener('input', ev => { if (ev.isTrusted && ev.isComposing && !events.length) events.push('変換中') });
          e.addEventListener('compositionend', ev => events.push(ev.data));
        }""")
        cdp.send("Input.imeSetComposition", {"text": "にほんご", "selectionStart": 1, "selectionEnd": 3})
        pg.evaluate("renderTray()")
        check(f"ステップ 4 例 7: {name}の変換中の字・選択と焦点",
              el.evaluate("e => [e === original, e === document.activeElement, e.value, e.selectionStart, e.selectionEnd]"),
              [True, True, "にほんご", 1, 3])
        cdp.send("Input.insertText", {"text": "日本語"})
        check(f"ステップ 4 例 7: {name}の isComposing と compositionend", (pg.evaluate("events"), el.input_value()), (["変換中", "日本語"], "日本語"))
    cdp.detach()
    with pg.expect_file_chooser() as chooser: pg.locator(".pin .pa").click()
    chooser.value.set_files({"name": "note.png", "mimeType": "image/png", "buffer": composer_png})
    expect(pg.locator("#fimgs .pk")).to_have_text("1")
    pg.route("**/send", lambda r: r.fulfill(status=409, body="試験"))
    pg.locator("#send").click()
    expect(pg.locator("#akmsg")).to_have_text("送れませんでした: 409 試験")
    check("ステップ 4 例 7: 失敗しても字と写真が残る", [field.input_value(), pg.locator("#free").input_value(),
          pg.locator(".pin .pa").text_content(), pg.locator("#fimgs .pk").inner_text()], ["日本語", "日本語", "1", "1"])
    pg.context.close()

    def outside(route):
        res = route.fetch()
        route.fulfill(response=res, json=[{**e, "terminal": None} for e in res.json()])
    pg = b.new_page(**PC)
    pg.route("**/history", outside)
    pg.goto(base + "/?s=term_102")
    pin(pg)
    check("ステップ 4 例 7: 端末が無ければ紙飛行機だけが薄く無効",
          pg.locator("#send").evaluate("e => [e.disabled, getComputedStyle(e).opacity, document.querySelector('#copy').disabled]"),
          [True, "0.35", False])
    pg.context.close()

    # 行メモと行バッジの番号。画面で見出しを省いても、送る行番号には見出しが残る。
    heading = "設定画面"
    paragraph = heading + "-段落2"
    composer_reply(102, 4, f"記録\n\n**{heading}**\n\n作業を記録\n\n**決めること**\nⅰ 色\nⅱ 大きさ\nⅲ 日付\n\n2\\. 一覧\nⅰ 参考")
    labels = [paragraph, "決めること-ⅰ", "決めること-ⅱ", "決めること-ⅲ", "2-ⅰ"]
    for br, tag in ((b, "Chromium"), (w, "WebKit")):
        if br is None: continue
        for width, mobile in ((1700, False), (400, False), (390, True)):
            pg = notes_page(br, width, mobile)
            for label in labels:
                pg.locator(f'#reply [data-anchor="{label}"]').click()
            if mobile: pg.locator("#dpen").click()
            cards = pg.locator("#margin .pin" if width == 1700 else "#pins .pin")
            expect(cards).to_have_count(len(labels))
            sizes = cards.evaluate_all("""ns => ns.map(n => {
              const b = n.querySelector('b');
              const style = getComputedStyle(b);
              return [b.title, b.textContent, b.scrollWidth, b.clientWidth, n.offsetHeight, style.direction,
                      getComputedStyle(b, '::before').display];
            })""")
            expected = [(label, label.rsplit("-", 1)[-1] if not mobile and label != "2-ⅰ" else label) for label in labels]
            check(f"ステップ 4 例 1・3・4 {tag} {width}: 行番号と行メモの高さ",
                  sorted(s[:2] for s in sizes) == sorted([list(pair) for pair in expected])
                  and all(0 < sw <= cw and (mobile or h <= 30) for _, _, sw, cw, h, _, _ in sizes), True)
            if width == 1700:
                check(f"{tag}: 余白の行番号は最大48px、段落名と短い行番号は順序どおり収まる",
                      all(cw <= 48 and direction == "ltr" for _, _, _, cw, _, direction, _ in sizes), True)
                check(f"{tag}: 長い行番号は鉛筆を省く",
                      all(icon == "none" for anchor, _, _, _, _, _, icon in sizes if anchor != "2-ⅰ"), True)
            badge = pg.locator(f'#reply [data-anchor="{paragraph}"] [data-badge]')
            check(f"{tag} {width}: 行バッジの表示名", badge.get_attribute("data-badge"), paragraph if mobile else "段落2")
            buttons = ["#mobile-images", "#mobile-history", "#dpen", "#chead", "#ptoggle", "#send"] if mobile else ["#fattach", "#send"]
            # 行メモを置いた直後は次の描画で右余白の高さが決まる。送信ボタンが安定してから測る。
            pg.wait_for_function("marginFrame === 0")
            pg.locator("#send").click(trial=True)
            before = [box(pg, s) for s in buttons]
            pg.route("**/send", lambda r: r.fulfill(status=409, body="試験"))
            with pg.expect_request("**/send") as sent:
                pg.locator("#send").click()
            check(f"{tag} {width}: 送る文には完全な行番号がある", paragraph in sent.value.post_data, True)
            expect(pg.locator("#akmsg")).to_have_text("送れませんでした: 409 試験")
            check(f"ステップ 4 例 2・3・4 {tag} {width}: 知らせの前後で {buttons} が動かない",
                  [box(pg, s) for s in buttons], before)
            pg.context.close()

    if w is not None: w.close()
    b.close()
# 色の変数の上書き漏れ: ui/*.css で使う色・字の大きさ・ボタンの高さ・角丸の変数は、tokens.css (値の置き場) か look-new.css に定義がある。無い物は、寸法などの変数だけ
css = {f.name: f.read_text() for f in Path(root, "ui").glob("*.css")}
new = css.get("tokens.css", "") + css.get("look-new.css", "")
used = sorted({m for t in css.values() for m in re.findall(r"var\(--([a-z0-9-]+)", t)})
over = set(re.findall(r"--([a-z0-9-]+)\s*:", new))
NOT_COLOR = {"side-height", "control", "edge", "key-width", "left-space", "measure", "z", "vvh", "rf", "pr", "pl", "pr4", "pl4", "psh", "pha", "nbd", "nbp", "g", "bandh", "ind", "pf", "rc", "dest-bg", "dest-fg", "extent", "start"}  # 寸法・位置・倍率・字の大きさと、部品の中で色を受け渡す変数 (--rc は状態の色の変数、--dest-bg と --dest-fg は選んだ行の色から JS が入れる)
left = [v for v in used if v not in over and v not in NOT_COLOR]
check(f"色の変数の上書き漏れが無い (ui/*.css で使う変数 {len(used)} 個を見た)", left, [])
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
EOF
