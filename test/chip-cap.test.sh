#!/usr/bin/env bash
# PC の送信先リスト (#cchips) は、動いている端末の会話を全部出す (新しい順に 5 件で切らない。2026-12-10 user「RMVのこの右側の欄に5件までしか入らないやつを、今すぐ直して。」)。
# 動いていない行 (Codex の会話など) は、動いている会話と合わせて 5 件までの余りにだけ入る。📌 の会話は枠の外でも出る。
# スマホも PC と同じ行を出し、枠の中の行を選んでも行は増えない (2026-12-14 user「A PC と同じ行だけ出す」「なぜか行が増えたりする現象も一緒に直して」)。
# 会話が 20 件でもパネル入力欄は画面の中に残り、送信先リストは中で送れ、↑↓ で移った行は見える所に来る。稼働リストの会話の行も箱の中で送る。
# PC は幅に関係なく、稼働リストの会話の行を『会話 N 件』の 1 行に畳み、押すと全件を開く。開閉の位置は送っても動かず、記憶は幅で分けない (2026-12-13 user「狭かろうがデフォで畳んでおいていい」)。スマホは畳む行を出さない。
# 返事の頭の番号『1\. 』は、送信先リスト・稼働リスト・サイドバー・サイドチャットタブの説明に逆スラッシュなしで出す (2026-12-12 user「1-A 直す」)。本文エリアは今のまま。
# 本物の state・Orca には繋がない (RMV_STATE_DIR は一時領域、orca と ps は stub。動いている端末の数は $TMP/nlive で変える)。
# 規則 (docs/rebuild/rules.md): R-043 送信先リストの枠
# 実行: bash test/chip-cap.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で画面の絵を残す)
#   直す前の版で落ちるのを見る: RMV_DIR=<直す前の checkout> bash test/chip-cap.test.sh
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history"
echo 11 > "$TMP/nlive"
# stub: 端末 term_101 〜 term_(100+nlive) がつながっていて、その数だけ claude が走っている
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "terminal list" ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1; out=
  while [ "$i" -le "$n" ]; do out="$out${out:+,}{\"handle\":\"term_$((100 + i))\",\"worktreePath\":\"/x/demo\",\"connected\":true,\"writable\":true}"; i=$((i + 1)); done
  echo "{\"result\":{\"terminals\":[$out]}}"; exit 0
fi
if [ "$1 $2" = "terminal send" ]; then printf '%s\n' "$*" >> "$TEST_TMP/terminal"; fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1
  while [ "$i" -le "$n" ]; do echo "$((100 + i)) claude"; i=$((i + 1)); done
else
  for pid in "$@"; do :; done
  echo "claude ORCA_TERMINAL_HANDLE=term_$pid"
fi
STUB
chmod +x "$TMP/orca" "$TMP/ps"
python3 - "$TMP" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
h = Path(sys.argv[1]) / "state" / "history"
now = datetime.now(timezone.utc)
def put(stem, meta, body):
    (h / f"{stem}.json").write_text(json.dumps(meta)); (h / f"{stem}.md").write_text(body)
# 返事の頭に逆スラッシュのある会話。20 はサイドバーの行 (repo で一番新しい返事) とスマホ、9〜11 は PC の一覧で見る
HEADS = {20: "1\\. 合ってる。年内に見本の色を決めて、残りは来週に回します。", 11: "1\\. 合ってる。年内に見本の色を決めて、残りは来週に回します。今月は見出しだけです。\n\n2\\. 次は見出しの字です。", 10: "了解、残タスクから外した。\n\n1\\. 頼まれていない直しは入れていません。", 9: "C:\\Users の下に見本 v1\\.2 を置きました。"}
# 端末の会話 20 件 (番号が大きいほど新しい)。動いているのは先頭から nlive 件 = 古い方から
for n in range(1, 21):
    put(f"20261122T09{n:02d}00000-a{n:07d}", {"cwd": "/x/demo", "session_id": f"a{n:07d}-0000-4000-8000-000000000000", "ts": (now - timedelta(minutes=30-n)).isoformat(), "terminal": f"term_{100 + n}"}, HEADS.get(n, f"端末 {n} の返事") + ("\n\n終了: NG (返事待ち: 決めること 1 つ)" if n <= 2 else ""))
# Codex の会話 4 件 (動いているかを rmv が判定できない行。端末の会話より古い)
for n in range(1, 5):
    put(f"20261122T080{n}00000-c{n:07d}", {"cwd": "/x/demo", "session_id": f"c{n:07d}-0000-4000-8000-000000000000", "ts": (now - timedelta(minutes=90-n)).isoformat(), "terminal": None, "agent_kind": "codex"}, f"Codex {n} の返事")
# 窓口役でない Bot の会話 3 件
for n in range(1, 4):
    put(f"20261122T070{n}00000-b{n:07d}-bot", {"cwd": "/x/worker", "session_id": f"b{n:07d}-0000-4000-8000-000000000000", "ts": (now - timedelta(minutes=150-n)).isoformat(), "terminal": None,
        "orca_bot": {"id": "d1d6349c-821c-4acf-82fc-673acd8d48df", "name": "Worker", "chat": f"bdfc8e14-4270-4eec-888d-b1071f1ceb5{n}", "home": "/x/worker"}}, f"Bot の返事 {n}")
PY
TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
  RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "${SHOTS:-}" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import json, sys, time
from pathlib import Path
from urllib.request import urlopen
from playwright.sync_api import expect, sync_playwright
base, tmp, shots = sys.argv[1], Path(sys.argv[2]), sys.argv[3]
SLOW = 20000  # 動いている端末の数は server が数秒おぼえているので、変えた後は長めに待つ
def live(n): (tmp / "nlive").write_text(str(n))
def keys(page, sel="#cchips .chip"): return page.locator(sel).evaluate_all("els => els.map(e => e.dataset.s)")
def shot(page, name):
    if shots: page.screenshot(path=f"{shots}/{name}.png")
hist = json.load(urlopen(base + "/history"))
sess = lambda prefix: {e["sid"][:8]: e["session"] for e in hist if (e.get("sid") or "").startswith(prefix)}
term, codex = sess("a"), sess("c")
assert len(term) == 20 and len(codex) == 4, (term, codex)
T = lambda n: term[f"a{n:07d}"]
with sync_playwright() as p:
    br = p.chromium.launch()
    ctx = br.new_context(viewport={"width": 1440, "height": 800})
    ctx.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.lives', '1')")
    page = ctx.new_page(); page.goto(base)
    chips = page.locator("#cchips .chip")
    expect(chips).to_have_count(11, timeout=SLOW)
    assert keys(page) == [T(n) for n in range(11, 0, -1)], keys(page)
    shot(page, "pc-11")
    print("ok   例 1: PC で動いている端末の会話が 11 件なら、送り先の一覧に 11 件とも新しい順に出る (Codex・Bot の行は余りが無いので出ない)", flush=True)

    chips.nth(7).click()  # 上から 8 件目 = 端末 4
    expect(page.locator(f'#cchips .chip.on[data-s="{T(4)}"]')).to_have_count(1)
    expect(page.locator("#chead")).to_have_css("background-color", "rgb(27, 41, 65)")  # 見出しの塗り (送り先ハイライト)。字は dest-highlight.test.sh
    page.locator("#ctext").fill("8 件目へ")
    page.locator("#csend").click()
    sent = tmp / "terminal"
    for _ in range(50):
        if sent.exists() and "term_104" in sent.read_text(): break
        time.sleep(0.1)
    assert "term_104" in sent.read_text(), sent.read_text() if sent.exists() else "(送っていない)"
    print("ok   例 2: 6 件目より下の行を押すと、その行が塗りつぶし・見出しも塗りになり、送った文がその端末に届く", flush=True)

    def fits(n):
        m = page.evaluate("""() => { const r = (id) => document.getElementById(id).getBoundingClientRect(), c = document.getElementById('cchips'), l = document.querySelector('#tstat .lives');
          return { h: innerHeight, send: r('csend').bottom, form: r('ctext').top, tstat: r('tstat').bottom, chipsH: c.clientHeight, chipsAll: c.scrollHeight, livesH: l ? l.clientHeight : -1, livesAll: l ? l.scrollHeight : -1,
                   rows: document.querySelectorAll('#tstat .lives .trow:not(.lmore)').length } }""")
        assert m["form"] > 0 and m["send"] <= m["h"] and m["tstat"] <= m["h"], (n, m)
        assert m["rows"] == n, (n, m)
        return m
    fits(11)
    live(20)
    expect(chips).to_have_count(20, timeout=SLOW)
    m = fits(20)
    assert m["chipsAll"] > m["chipsH"] and m["livesAll"] > m["livesH"], m  # 一覧と下の会話の行は、それぞれ箱の中で送る
    shot(page, "pc-20")
    print(f"ok   例 3: 高さ 800px で 11 件・20 件のどちらも送信欄と『送信』が画面の中に残る。20 件では一覧 ({m['chipsH']}/{m['chipsAll']}px) と下の会話の行 ({m['livesH']}/{m['livesAll']}px) を箱の中で送る", flush=True)

    inside = """() => { const c = document.getElementById('cchips'), on = c.querySelector('.chip.on'); if (!on) return null;
      const a = on.getBoundingClientRect(), b = c.getBoundingClientRect(); return { key: on.dataset.s, ok: a.top >= b.top - 1 && a.bottom <= b.bottom + 1, top: c.scrollTop } }"""
    page.locator("#chead").focus() if page.locator("#chead").get_attribute("tabindex") else page.evaluate("document.activeElement.blur()")
    order = keys(page)
    at = order.index(T(4))
    for step in range(at + 1, 20):  # ↓ で一番下まで
        page.keyboard.press("ArrowDown")
        expect(page.locator(f'#cchips .chip.on[data-s="{order[step]}"]')).to_have_count(1)
        s = page.evaluate(inside)
        assert s["ok"], (step, s)
    bottom = page.evaluate(inside)
    assert bottom["top"] > 0, bottom
    page.keyboard.press("ArrowDown")  # 端で止まる (今までどおり)
    assert page.evaluate(inside)["key"] == order[-1]
    for step in range(18, -1, -1):  # ↑ で一番上まで
        page.keyboard.press("ArrowUp")
        expect(page.locator(f'#cchips .chip.on[data-s="{order[step]}"]')).to_have_count(1)
        s = page.evaluate(inside)
        assert s["ok"], (step, s)
    assert page.evaluate(inside)["top"] == 0
    print("ok   例 3・6: ↑↓ で見えていない行へ移ると、その行が見える所まで一覧の中だけが送られる。端では止まる (20 件の端から端まで 19 回)", flush=True)

    # 書き直しをまたいで送り位置が残る: 一覧と下の会話の行を途中まで送ってから、端末を 1 つ減らして書き直させる
    page.evaluate("document.getElementById('cchips').scrollTop = 80; document.querySelector('#tstat .lives').scrollTop = 60")
    live(19)
    expect(page.locator("#tstat .lives .trow:not(.lmore)")).to_have_count(19, timeout=SLOW)
    tops = page.evaluate("[document.getElementById('cchips').scrollTop, document.querySelector('#tstat .lives').scrollTop]")
    assert tops == [80, 60], tops
    print("ok   例 3: 一覧が書き直されても、一覧と下の会話の行の送り位置は先頭に戻らない", flush=True)

    # 動いていない行の枠: 新しい画面 (📌 なし) で、動いている会話 3 件 → 3 件 + Codex 2 件 = 5 件
    live(3)
    ctx2 = br.new_context(viewport={"width": 1440, "height": 800})
    ctx2.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page2 = ctx2.new_page(); page2.goto(base)
    chips2 = page2.locator("#cchips .chip")
    expect(chips2).to_have_count(5, timeout=SLOW)
    for _ in range(100):  # 端末の数が 3 に落ち着くまで (20 → 3 の途中の 5 件を拾わない)
        k = keys(page2)
        if k[:3] == [T(3), T(2), T(1)]: break
        time.sleep(0.2)
    assert k[:3] == [T(3), T(2), T(1)] and set(k[3:]) <= set(codex.values()) and len(k) == 5, (k, codex)

    # 枠の中の行を選んでも、ほかの行は増えも減りもしない (📌 の行も枠を使う)。PC とスマホで同じ行が出る
    def settle(pg, n):  # 端末の数が落ち着き、行が n 件で止まるまで待つ
        expect(pg.locator("#cchips .chip")).to_have_count(n, timeout=SLOW)
        pg.wait_for_timeout(1500)  # 次の一覧の更新をまたいでも同じか見る
        return keys(pg)
    MOB = dict(viewport={"width": 400, "height": 800}, user_agent="Mozilla/5.0 (Linux; Android 14; SM-F946B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36", has_touch=True, is_mobile=True)
    ctxs = br.new_context(viewport={"width": 1440, "height": 800})
    ctxs.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    ps = ctxs.new_page(); ps.goto(base)
    assert settle(ps, 5) == k, (keys(ps), k)
    shot(ps, "pc-select-before")
    for s in (k[4], k[3], k[0]):  # 一番下の Codex の行 → もう 1 つの Codex の行 → 動いている行
        ps.locator(f'#cchips .chip[data-s="{s}"]').click()
        expect(ps.locator(f'#cchips .chip.on[data-s="{s}"]')).to_have_count(1)
        assert settle(ps, 5) == k, (s, keys(ps), k)
        if s == k[4]: shot(ps, "pc-select-after")
    print("ok   行を選ぶ 例 3 (PC): 枠の中の Codex の行・動いている行を選んでも、行は 5 件のまま同じ順", flush=True)
    mob3 = br.new_context(**MOB)
    pm3 = mob3.new_page(); pm3.goto(base)
    assert settle(pm3, 5) == k, (keys(pm3), k)
    pm3.locator("#ptoggle").click()
    shot(pm3, "mob-list")
    print("ok   行を選ぶ 例 1: 動いている会話 3 件・Codex 4 件の時、スマホにも PC と同じ 5 行 (動いている 3 + Codex 2) が同じ順に出る", flush=True)
    pm3.locator(f'#cchips .chip[data-s="{k[4]}"]').click()
    pm3.wait_for_function("s => chatTo()?.session === s", arg=k[4])
    assert settle(pm3, 5) == k, (keys(pm3), k)
    print("ok   行を選ぶ 例 3 (スマホ): 枠の中の Codex の行を選んでも、行は 5 件のまま", flush=True)
    mob3.close(); ctxs.close()
    old = codex[sorted(codex)[0]]  # 一番古い Codex の行 = 枠の外
    assert old not in k
    ctxo = br.new_context(viewport={"width": 1440, "height": 800})
    ctxo.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.pin', JSON.stringify({'': %s}))" % json.dumps(old))
    po = ctxo.new_page(); po.goto(f"{base}/?s={old}")
    assert settle(po, 6) == k + [old], (keys(po), k, old)
    ctxo.close()
    print("ok   行を選ぶ 例 4: 枠の外の Codex の行に 📌 が付いている時は、その 1 行だけ足して 6 行", flush=True)
    live(7)
    mob7 = br.new_context(**MOB)
    pm7 = mob7.new_page(); pm7.goto(base)
    for _ in range(100):  # 3 → 7 の途中を拾わない
        k7 = keys(pm7)
        if k7 == [T(n) for n in range(7, 0, -1)]: break
        time.sleep(0.2)
    assert k7 == [T(n) for n in range(7, 0, -1)], k7
    assert settle(pm7, 7) == k7
    mob7.close()
    print("ok   行を選ぶ 例 2: 動いている会話が 7 件なら、スマホにも 7 件全部が出る (余りが無いので Codex の行は出ない)", flush=True)
    live(11)
    expect(chips2).to_have_count(11, timeout=SLOW)
    assert not set(keys(page2)) & set(codex.values()), keys(page2)
    print("ok   例 4: 動いている会話が 3 件なら Codex の行が余りの 2 件に入って 5 件。11 件なら Codex・Bot の行は出ない", flush=True)

    pin = sorted(codex.values())[0]
    ctx3 = br.new_context(viewport={"width": 1440, "height": 800})
    ctx3.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.pin', JSON.stringify({'': %s}))" % json.dumps(pin))
    page3 = ctx3.new_page(); page3.goto(f"{base}/?s={pin}")
    expect(page3.locator("#cchips .chip")).to_have_count(12, timeout=SLOW)
    expect(page3.locator(f'#cchips .chip.on[data-s="{pin}"]')).to_have_count(1)
    print("ok   例 4: 📌 の会話は、動いている会話が 11 件あっても一覧に出る", flush=True)

    # PC の狭い幅 (送信欄が上の帯): 一覧と会話の行は低い高さで止まり、中で送れる。下の返事の欄が残る
    live(20)
    ctx4 = br.new_context(viewport={"width": 820, "height": 900})
    ctx4.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page4 = ctx4.new_page(); page4.goto(base)
    expect(page4.locator("#cchips .chip")).to_have_count(20, timeout=SLOW)
    n = page4.evaluate("""() => { const c = document.getElementById('cchips'), l = document.querySelector('#tstat .lives');
      return { wide: document.documentElement.classList.contains('wide'), chipsH: c.clientHeight, chipsAll: c.scrollHeight, livesH: l ? l.clientHeight : 0, main: document.querySelector('main').getBoundingClientRect().height, send: document.getElementById('csend').getBoundingClientRect().bottom, h: innerHeight } }""")
    assert not n["wide"] and n["chipsH"] <= 175 and n["chipsAll"] > n["chipsH"] and n["livesH"] <= 113 and n["main"] >= 300 and n["send"] <= n["h"], n
    shot(page4, "narrow-20")
    print(f"ok   狭い幅 (820): 20 件でも一覧は {n['chipsH']}px で止まって中で送り、下の返事の欄が {round(n['main'])}px 残る", flush=True)

    expect(page4.locator("#tstat .lmore")).to_be_visible(); expect(page4.locator("#tstat .lmore")).to_contain_text("会話 20 件")
    print("ok   狭い幅 (820): 会話の行も『会話 20 件』に畳む", flush=True)

    # PC の狭い幅 (560。拡張のパネルと同じ): 会話の行も『会話 N 件』の 1 行に畳み、開くと全件を並べる (2026-12-13 user「狭かろうがデフォで畳んでおいていい」)
    live(6)
    ctx7 = br.new_context(viewport={"width": 560, "height": 900})
    ctx7.add_init_script("if (!localStorage.getItem('rmx.chat.open')) localStorage.setItem('rmx.chat.open', '1')")
    page7 = ctx7.new_page(); page7.goto(base)
    more7 = page7.locator("#tstat .lmore")
    VIS = "[...document.querySelectorAll('#tstat .lives .trow:not(.lmore)')].filter((e) => e.checkVisibility()).length"
    expect(more7).to_have_text("会話 6 件返事待ち 2", timeout=SLOW); expect(more7).to_be_visible()
    assert page7.locator("#tstat .lmore em i.ng").is_hidden() and page7.evaluate(VIS) == 0, page7.evaluate(VIS)
    shot(page7, "narrow-fold")
    print("ok   狭い幅 例 1: 開閉を押していなければ、会話の行は『会話 6 件』と黄の点つきの『返事待ち 2』の 1 行だけで、会話の行は見えない", flush=True)
    # 開く前と後で、稼働リストより上の部品 (右パネルの直下の部品と、パネル入力欄・『送信』) の位置を比べる
    RECTS = """(() => { const r = (e) => { const b = e.getBoundingClientRect(); return [Math.round(b.x), Math.round(b.y), Math.round(b.width), Math.round(b.height)]; };
      return { parts: [...document.getElementById('chat').children].filter((e) => e.id !== 'tstat' && e.checkVisibility()).map((e) => [e.id || e.className, ...r(e)]).concat([['ctext', ...r(document.getElementById('ctext'))], ['csend', ...r(document.getElementById('csend'))]]),
        more: document.querySelector('#tstat .lmore').getBoundingClientRect().toJSON() }; })()"""
    a7 = page7.evaluate(RECTS)
    more7.click()
    expect(more7).to_have_text("畳む")
    o7 = page7.evaluate("(() => { const l = document.querySelector('#tstat .lives'); return { h: l.clientHeight, all: l.scrollHeight }; })()")
    assert page7.evaluate(VIS) == 6 and o7["h"] <= 115 and o7["all"] > o7["h"], (page7.evaluate(VIS), o7)
    b7 = page7.evaluate(RECTS)
    # 開いた会話の行の分だけ下のパネル入力欄が移動する。サイズと左右の位置は変わらない。
    assert a7["parts"][:2] == b7["parts"][:2]
    shift = b7["parts"][2][2] - a7["parts"][2][2]
    assert 0 < shift <= o7["h"]
    assert [[k, x, y + shift, w, h] for k,x,y,w,h in a7["parts"][2:]] == b7["parts"][2:]
    shot(page7, "narrow-open")
    print(f"ok   狭い幅 例 2: 押すと『畳む』に替わり、会話の行 6 件が高さ {o7['h']}px の箱に並び、残りは中で送る。稼働リストより上の部品 {len(a7['parts'])} 個は動かない", flush=True)
    page7.evaluate("(() => { const l = document.querySelector('#tstat .lives'); l.scrollTop = l.scrollHeight; })()")
    page7.wait_for_timeout(200)
    c7 = page7.evaluate(RECTS)
    m, n = a7["more"], c7["more"]
    assert abs(m["x"] - n["x"]) <= 1 and abs(m["y"] - n["y"]) <= 1 and abs(m["width"] - n["width"]) <= 1 and abs(m["height"] - n["height"]) <= 1, (m, n)
    cx, cy = m["x"] + m["width"] / 2, m["y"] + m["height"] / 2
    assert page7.evaluate(f"!!document.elementFromPoint({cx}, {cy})?.closest('[data-lives]')")
    shot(page7, "narrow-scrolled")
    page7.mouse.click(cx, cy)
    expect(more7).to_contain_text("会話 6 件")
    assert page7.evaluate(VIS) == 0 and page7.evaluate(RECTS)["parts"] == a7["parts"]
    print("ok   狭い幅 例 3: 箱を一番下まで送っても『畳む』は押した『会話 6 件』と同じ位置 (1px 以内) にあり、その位置を押すと畳める", flush=True)
    more7.click(); expect(more7).to_have_text("畳む")
    page7.reload()
    expect(more7).to_have_text("畳む", timeout=SLOW)
    print("ok   狭い幅 例 2: 開いたまま読み込み直すと開いた形で出る", flush=True)
    page7.set_viewport_size({"width": 1280, "height": 800})
    page7.wait_for_function("document.documentElement.classList.contains('wide')")
    expect(more7).to_have_text("畳む")
    more7.click(); expect(more7).to_contain_text("会話 6 件")
    page7.set_viewport_size({"width": 560, "height": 900})
    page7.wait_for_function("!document.documentElement.classList.contains('wide')")
    expect(more7).to_contain_text("会話 6 件")
    more7.click(); page7.set_viewport_size({"width": 1280, "height": 800}); page7.reload()
    expect(more7).to_have_text("畳む", timeout=SLOW)
    print("ok   例 4: 開閉の記憶は幅で分けない (560 で開く → 1280 でも開いた形、1280 で畳む → 560 でも畳んだ形)", flush=True)
    ctx7.close()
    live(0)
    ctx8 = br.new_context(viewport={"width": 560, "height": 900})
    ctx8.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    page8 = ctx8.new_page(); page8.goto(base)
    expect(page8.locator("#tstat .lives")).to_have_count(0, timeout=SLOW)
    expect(page8.locator("#tstat .lmore")).to_have_count(0)
    ctx8.close()
    print("ok   狭い幅 例 5: 生きている会話が 0 件なら畳む行は出ない", flush=True)

    # 広い幅: 下の一覧の会話の行は『会話 N 件』の 1 行に畳み、押すと開く。開閉は読み込み直しても残る
    live(11)
    ctx5 = br.new_context(viewport={"width": 1440, "height": 800})
    ctx5.add_init_script("if (!localStorage.getItem('rmx.chat.open')) localStorage.setItem('rmx.chat.open', '1')")
    page5 = ctx5.new_page(); page5.goto(base)
    more, rows5 = page5.locator("#tstat .lmore"), page5.locator("#tstat .lives .trow:not(.lmore)")
    expect(more).to_have_text("会話 11 件返事待ち 2", timeout=SLOW)
    expect(rows5).to_have_count(11)
    assert page5.evaluate("[...document.querySelectorAll('#tstat .lives .trow:not(.lmore)')].every((e) => !e.checkVisibility())")
    expect(page5.locator("#cchips .chip")).to_have_count(11)
    shot(page5, "fold")
    more.click()
    expect(more).to_have_text("畳む")
    assert page5.evaluate("[...document.querySelectorAll('#tstat .lives .trow:not(.lmore)')].filter((e) => e.checkVisibility()).length") >= 5
    shot(page5, "open")
    page5.reload()
    expect(more).to_have_text("畳む", timeout=SLOW)
    more.click()
    expect(more).to_contain_text("会話 11 件")
    page5.reload()
    expect(more).to_contain_text("会話 11 件", timeout=SLOW)
    print("ok   広い幅: 会話の行は『会話 11 件』と返事待ちの数の 1 行に畳まれ、押すと開いて『畳む』になる。開閉は読み込み直しても残る。上の送り先の一覧は変わらない", flush=True)

    # 返事の頭の番号の逆スラッシュ。WANT = 一覧に出る字 (server が 40 字で切った頭から、逆スラッシュ 1 字が減る)
    WANT = {11: "1. 合ってる。年内に見本の色を決めて、残りは来週に回します。今月は見出しだけです。"[:39], 10: "了解、残タスクから外した。 1. 頼まれていない直しは入れていません。", 9: "C:\\Users の下に見本 v1\\.2 を置きました。"}
    name11 = next(e["name"] for e in hist if e["session"] == T(11))
    ctx6 = br.new_context(viewport={"width": 1440, "height": 800})
    ctx6.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.chat.lives', '1')")
    page6 = ctx6.new_page()
    side = {"n": 1, "state": "live", "why": None, "sid": None, "reply": name11, "to": name11, "replyTs": next(e["ts"] for e in hist if e["session"] == T(11)), "made": next(e["ts"] for e in hist if e["session"] == T(12)), "replyHead": next(e["head"] for e in hist if e["session"] == T(11)), "queue": [], "msgs": []}
    page6.route("**/side?*", lambda r: r.fulfill(json={"parent": "a0000011-0000-4000-8000-000000000000", "herdr": True, "rex": False, "canOpen": True, "limit": 5, "branches": [side], "all": []}))
    page6.goto(f"{base}/?s={T(11)}")
    expect(page6.locator("#cchips .chip")).to_have_count(11, timeout=SLOW)
    lists = {n: [page6.locator(f'#cchips .chip[data-s="{T(n)}"] > span').text_content(), page6.locator(f'#tstat .lives .trow[data-s="{T(n)}"] > span').text_content().split(" · ", 1)[1]] for n in WANT}
    ph = page6.locator(f'#plist .tree-session[data-session="{T(11)}"] span').text_content()
    tip = page6.locator("#stabs button[data-n='1']").get_attribute("title")
    shot(page6, "head")
    assert lists[11] == [WANT[11]] * 2, lists[11]
    assert ph == WANT[11].removeprefix("1. "), ph
    assert f"「{WANT[11]}」" in tip, tip
    print("ok   返事の頭の番号 例 1: 『1\\. 』は送信先リスト・稼働リスト・サイドバー・サイドチャットタブの説明で『1. 』と出る", flush=True)
    assert lists[10] == [WANT[10]] * 2, lists[10]
    print("ok   返事の頭の番号 例 2: 途中の『1\\. 』も『1. 』と出る", flush=True)
    assert lists[9] == [WANT[9]] * 2, lists[9]
    print("ok   返事の頭の番号 例 3: 番号でない逆スラッシュ (C:\\Users・v1\\.2) はそのまま出る", flush=True)
    blk = page6.evaluate("[...document.querySelectorAll('#reply .blk')].map((b) => [b.querySelector('.num').textContent, b.querySelector('.body').textContent.trim()])")
    pins = page6.evaluate("[...document.querySelectorAll('#reply [data-pin]')].map((e) => e.dataset.anchor)")
    assert urlopen(f"{base}/history/{name11}").read().decode() == (tmp / "state" / "history" / name11).read_text(), "本文が保存した返事と違う"
    assert blk == [["1", "合ってる。年内に見本の色を決めて、残りは来週に回します。今月は見出しだけです。"], ["2", "次は見出しの字です。"]] and pins == ["1", "2"], (blk, pins)
    print("ok   返事の頭の番号 例 4: 同じ返事の本文は保存した物と同じで、段落の番号と行メモの名前は 1・2 のまま", flush=True)

    # スマホも PC と同じく、動いている会話は 20 件でも全部出す
    live(20)
    mob = br.new_context(**MOB)
    pm = mob.new_page(); pm.goto(base)
    for _ in range(100):
        k = keys(pm)
        if len(k) == 20 and k[0] == T(20): break
        time.sleep(0.2)
    assert len(k) == 20 and k[0] == T(20), k
    time.sleep(2)
    assert len(keys(pm)) == 20
    mob_heads = [pm.locator(f'#cchips .chip[data-s="{T(n)}"] > span').first.text_content() for n in WANT]
    assert all(h.startswith(w) for h, w in zip(mob_heads, WANT.values())), mob_heads
    assert pm.locator("#tstat .lives").count() == 0 or pm.locator("#tstat .lives").evaluate("e => getComputedStyle(e).display") == "contents"
    assert pm.locator("#tstat .lmore").count() == 0  # スマホには『会話 N 件』を出さない (2026-12-13 user: スマホは今どおり)
    print("ok   例 5: スマホも動いている会話が 20 件なら一覧に 20 件とも出る。返事の頭の番号は PC と同じ字で出る", flush=True)
    br.close()
print("checked 26 cases")
PY
