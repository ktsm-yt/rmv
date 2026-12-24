#!/usr/bin/env bash
# 送り先ハイライト: 送り先を選んでいる間だけ、右パネルの見出し (スマホはスマホ下部バーの送り先) を選んだ行と同じ色で塗り、下線を付ける。📌 は出さない (2026-12-20 user「B 見出しを塗る」)。
# 例は 1 つずつ新しい画面で見て、落ちた例の名前と理由を全部出してから終了コード 1 で終わる。
# 本物の state・Orca・herdr には繋がない (state は一時領域、orca・ps・herdr・lsof は stub、ほかの道具は false)。
# 規則 (docs/rebuild/rules.md): R-056 送り先の chip / R-057 送り先の固定
# 実行: bash test/dest-highlight.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で画面の絵を残す)
#   直す前の版で落ちるのを見る: RMV_DIR=<直す前の checkout> bash test/dest-highlight.test.sh
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"; TMP="$(cd "$TMP" && pwd -P)"  # server は agy の lock を実体のパスで照合する (macOS の /var は /private/var)
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history"
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "terminal list" ]; then
  echo '{"result":{"terminals":[{"handle":"term_a","worktreePath":"/x/sample-app","connected":true,"writable":true},{"handle":"term_b","worktreePath":"/x/sample-site","connected":true,"writable":true},{"handle":"term_c","worktreePath":"/x/sample-app","connected":true,"writable":true}]}}'; exit 0
fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then echo "101 claude"; echo "102 claude"; echo "103 claude"; else
  for pid in "$@"; do :; done
  case "$pid" in 101) t=term_a ;; 102) t=term_b ;; *) t=term_c ;; esac
  echo "claude ORCA_TERMINAL_HANDLE=$t"
fi
STUB
# 色の違う行を出すための pane: Codex・opencode は状態だけの行、agy は返事つきの行になる
cat > "$TMP/herdr" <<'STUB'
#!/usr/bin/env python3
import json, sys
a = sys.argv[1:]; k = " ".join(a[:2])
panes = [{"agent": g, "pane_id": p, "terminal_id": f"term_{g}", "label": None, "cwd": "/x/lab", "agent_status": "idle"} for p, g in (("w1:p1", "agy"), ("w1:p2", "opencode"), ("w1:p3", "codex"))]
if k == "pane list": r = {"panes": panes}
elif k == "pane get": r = {"pane": next(p for p in panes if p["pane_id"] == a[2])}
elif k == "agent list": r = {"agents": [{**p, "terminal_title": "", "tab_id": "w1:t1"} for p in panes]}
elif k == "pane process-info": r = {"process_info": {"pane_id": a[3], "foreground_processes": [{"pid": 1000 + int(a[3][-1]), "argv": ["/opt/bin/agy"]}]}}
elif k == "tab list": r = {"tabs": []}
else: sys.exit(1)
print(json.dumps({"result": r}))
STUB
mkdir "$TMP/presence"
cat > "$TMP/lsof" <<STUB
#!/bin/sh
case "\$4" in 1001) printf 'p1001\nf42\nn$TMP/presence/dddddddd-0000-4000-8000-000000000000.lock\n' ;; esac
STUB
chmod +x "$TMP/orca" "$TMP/ps" "$TMP/herdr" "$TMP/lsof"
python3 - "$TMP" <<'PY'
import json, sys
from pathlib import Path
h = Path(sys.argv[1]) / "state" / "history"
# 同じフォルダに会話が 2 つあると、スマホの送り先の名前に時刻が付く
for hm, sid, term, repo, body in (("17:10", "cccccccc", "term_c", "sample-app", "前の会話の返事です。"), ("17:40", "bbbbbbbb", "term_b", "sample-site", "別の会話の返事です。"), ("17:51", "aaaaaaaa", "term_a", "sample-app", "1\\. 設定画面の色を決めました。\n\n2\\. 次は見出しの字です。")):
    stem = f"20261122T{hm.replace(':', '')}00000-{sid}"
    (h / f"{stem}.md").write_text(body)
    (h / f"{stem}.json").write_text(json.dumps({"cwd": f"/x/{repo}", "session_id": f"{sid}-0000-4000-8000-000000000000", "ts": f"2026-11-22T{hm}:00+09:00", "terminal": term}))
for hm, sid, kw, body in (("17:20", "dddddddd", {"cwd": "/x/lab", "agent_kind": "agy", "herdr_pane": "w1:p1", "herdr_socket": None, "herdr_label": None, "step_index": 3}, "agy の返事です。"),
                          ("17:30", "eeeeeeee", {"cwd": "/x/bot", "orca_bot": {"id": "eeeeeeee-1111-4111-8111-111111111111", "name": "見本の秘書", "chat": "eeeeeeee-2222-4222-8222-222222222222", "home": "/x/bot"}}, "今日の予定です。")):
    stem = f"20261122T{hm.replace(':', '')}00000-{sid}"
    (h / f"{stem}.md").write_text(body)
    (h / f"{stem}.json").write_text(json.dumps({"session_id": f"{sid}-0000-4000-8000-000000000000", "ts": f"2026-11-22T{hm}:00+09:00", "name": f"{stem}.md", "terminal": None, **kw}))
PY
RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_HERDR_BIN="$TMP/herdr" RMV_LSOF_BIN="$TMP/lsof" RMV_AGY_PRESENCE_DIR="$TMP/presence" RMV_MAIN_BOTS=見本の秘書 RMV_CODEX_BIN=/usr/bin/false RMV_REX_BIN=/usr/bin/false RMV_OPEN_BIN=/usr/bin/false RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false \
  RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" RMV_ORCA_BOTS_DIR="$TMP/bots" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import sys
from playwright.sync_api import expect, sync_playwright
base, shots = sys.argv[1], sys.argv[2]
expect.set_options(timeout=8000)
ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
FILL, CLEAR, LINE = "rgb(27, 41, 65)", "rgba(0, 0, 0, 0)", "rgb(167, 198, 253)"
ROW = '#cchips [data-s="term_a"]'
LOOK = """() => { const h = document.querySelector('#chead'), c = getComputedStyle(h), t = document.querySelector('#cto');
  const seen = (e) => e.checkVisibility() && e.getBoundingClientRect().width > 0;
  return { fill: c.backgroundColor, line: c.boxShadow, border: c.borderTopWidth, text: t.textContent, cut: Math.max(t.scrollWidth - t.clientWidth, t.scrollHeight - t.clientHeight),
    boxes: [h, ...h.children, ...document.querySelectorAll('#dock > *')].filter(seen).map((e) => { const r = e.getBoundingClientRect(); return [e.id, r.x, r.y, r.width, r.height]; }),
    inHead: [...h.querySelectorAll('button, [role=button]')].map((e) => e.id), buttons: [...document.querySelectorAll('button')].filter((e) => seen(e) && !e.closest('#cchips, #chips, #plist, #reply')).map((e) => e.id || e.textContent.trim()) }; }"""
# 選んだ行と見出しの地の色、見出しの字・印・下線と地の明るさの比 (WCAG の計算)
TONE = """() => { const q = (s) => document.querySelector(s), bg = (e, p) => getComputedStyle(e, p).backgroundColor, rgb = (c) => c.match(/[\\d.]+/g).map(Number);
  const lum = (c) => rgb(c).slice(0, 3).map((v) => (v /= 255) <= .04045 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4).reduce((n, v, i) => n + v * [.2126, .7152, .0722][i], 0), head = q('#chead'), line = getComputedStyle(head).boxShadow;
  const ratio = (c, d = bg(head)) => { const [a, b] = [lum(c), lum(d)].sort((x, y) => y - x); return Math.round((a + .05) / (b + .05) * 10) / 10; }, r = { 印: ratio(bg(q('#cto'), '::before')) };
  // 一番下の線が塗りと同じ色なら、その上の線が下線で、上も下も塗り。違うなら下線はすぐ下の地にも接する
  if (line !== 'none') { const cs = line.match(/rgb[^)]*\\)/g), edge = cs[0] !== bg(head); let up = head.parentElement; while (bg(up) === 'rgba(0, 0, 0, 0)') up = up.parentElement; r.下線 = ratio(cs[edge ? 0 : 1]); if (edge) r.下線と下の地 = ratio(cs[0], bg(up)); }
  for (const [k, s] of [['名前', '#cto'], ['時刻', '#ctime'], ['返事待ち', '#cwait'], ['使った量', '#cctx']]) { const e = q(s); if (e?.textContent && e.checkVisibility()) r[k] = ratio(getComputedStyle(e).color); }
  return { row: bg(q('#cchips .chip.on')), head: bg(head), line, ratio: r }; }"""
with sync_playwright() as p:
    br = p.chromium.launch()
    def view(w, h, mob=False, notice=False, change=None):  # change = /history の行を書き替える
        cx = br.new_context(viewport={"width": w, "height": h}, timezone_id="Asia/Tokyo", color_scheme="dark", **({"user_agent": ANDROID, "has_touch": True, "is_mobile": True, "device_scale_factor": 2} if mob else {}))
        cx.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
        pg = cx.new_page()
        if notice:  # Bot の知らせの行 (本物では Orca から来る) を一覧に足す
            def add(q):
                try: r = q.fetch(); rows = r.json()
                except Exception: return  # 画面を閉じた後に残った取得
                q.fulfill(response=r, json=rows + [{**rows[0], "name": "botitem-1.md", "session": "botitem-1", "sid": None, "bot": "見本の係", "repo": "見本の係", "label": None, "head": "色はどちらにするか", "ts": "2026-11-22T17:50:00+09:00", "live": False, "terminal": False, "perm": None, "notice": {"kind": "ask", "number": 1, "seen": False}}])
            pg.route("**/history", add)
        if change:
            def rewrite(q):
                try: r = q.fetch(); q.fulfill(response=r, json=[{**e, **change(e)} for e in r.json()])
                except Exception: return  # 画面を閉じた後に残った取得
            pg.route("**/history", rewrite)
        pg.goto(base); expect(pg.locator("#reply")).to_contain_text("設定画面の色"); expect(pg.locator("#cto")).to_contain_text("sample-app"); pg.wait_for_timeout(400)
        return pg
    def pin(pg, tap=False):
        if tap:  # 閉じたスマホの送信先リストはハンバーガーメニューの中
            pg.locator("#ptoggle").tap(); pg.locator(ROW).tap()
        else: pg.locator(ROW).click()
        pg.wait_for_function("(localStorage.getItem('rmx.chat.pin') || '').includes('term_a')"); pg.wait_for_timeout(400)
        if tap and not pg.evaluate("document.body.classList.contains('proj-closed')"): pg.locator("#ptoggle").tap(); pg.wait_for_timeout(400)
        pg.mouse.move(5, 500); pg.wait_for_timeout(200)
    def press(pg, sel):  # 画面の中で探してその場で押す。先に要素を取ると、2 秒ごとの描き直しで外れた行を押して空振りすることがある
        expect(pg.locator(sel)).not_to_have_count(0); pg.evaluate("s => document.querySelector(s).click()", sel)
    def shot(pg, name):
        if shots: pg.screenshot(path=f"{shots}/{name}.png")
    def is_off(pg, why):
        m = pg.evaluate(LOOK); assert (m["fill"], m["line"]) == (CLEAR, "none"), f"{why}: 選んでいないのに塗りか下線がある: {m['fill']} / {m['line']}"; assert "📌" not in m["text"], m["text"]; return m
    def is_on(pg, why):
        m = pg.evaluate(LOOK); assert m["fill"] == FILL, f"{why}: 選んでいるのに見出しが塗られていない: {m['fill']}"; assert LINE in m["line"] and "inset" in m["line"], f"{why}: 下線が無い: {m['line']}"
        assert "📌" not in m["text"], f"{why}: 見出しに 📌 がある: {m['text']}"; return m
    def still(a, b, why):
        assert [x[0] for x in a["boxes"]] == [x[0] for x in b["boxes"]], (why, a["boxes"], b["boxes"])
        moved = [(x, y) for x, y in zip(a["boxes"], b["boxes"]) if any(abs(s - t) > 1 for s, t in zip(x[1:], y[1:]))]; assert not moved, f"{why}: 部品が動いた: {moved}"

    def ex1():
        for w, h in ((1700, 960), (864, 800)):
            pg = view(w, h); m = is_off(pg, f"幅 {w}"); assert m["text"] == "sample-app" and m["border"] == "0px", m
            expect(pg.locator("#ctime")).to_have_text("17:51"); shot(pg, f"ex1-{w}"); pg.context.close()
    def ex2():
        for w, h in ((1700, 960), (864, 800)):
            pg = view(w, h); a = pg.evaluate(LOOK); pin(pg); b = is_on(pg, f"幅 {w}"); shot(pg, f"ex2-{w}")
            row = pg.locator(ROW).evaluate("e => getComputedStyle(e).backgroundColor"); assert row == b["fill"], f"行 {row} と見出し {b['fill']} の色が違う"
            still(a, b, f"幅 {w}"); pg.context.close()
        # 行の地の色は種類で違う。どれを選んでも見出しは行と同じ色になり、字と下線は読める濃さを保つ。1 枚の画面で続けて選ぶので、前の行の色が残れば落ちる
        for w, h in ((1700, 960), (864, 800)):
            pg = view(w, h); fills = {}
            for kind, text in (("紫の Bot", "今日の予定"), ("Codex の pane", "Codex · "), ("agy の返事つき", "agy の返事"), ("opencode の pane", "Opencode · "), ("ふつうの会話", "別の会話の返事")):
                row = pg.locator("#cchips .chip", has_text=text); expect(row).to_have_count(1); key = row.get_attribute("data-s"); press(pg, f'#cchips [data-s="{key}"]'); pg.mouse.move(5, 500)
                expect(pg.locator(f'#cchips .chip.on[data-s="{key}"]')).to_have_count(1); pg.wait_for_timeout(400); m = pg.evaluate(TONE); why = f"幅 {w} {kind}"; shot(pg, f"ex2-{w}-{text[:5].strip()}")
                assert m["head"] == m["row"], f"{why}: 行 {m['row']} と見出し {m['head']} の色が違う"; assert "inset" in m["line"], f"{why}: 下線が無い: {m['line']}"
                thin = {k: v for k, v in m["ratio"].items() if v < (3 if k in ("下線", "下線と下の地", "印") else 4.5)}; assert not thin and "下線" in m["ratio"] and "名前" in m["ratio"], f"{why}: 見出しの色の差が足りない: {thin or m['ratio']}"; fills[kind] = m["row"]
            assert len(set(fills.values())) == 3, f"行の色が 3 通り (紫・明るい・青) にならず、比べられていない: {fills}"
            pg.reload(); expect(pg.locator("#cchips .chip.on")).to_have_count(1); press(pg, '#cchips .chip.mbot'); pg.wait_for_timeout(400); pg.reload(); expect(pg.locator("#cchips .chip.mbot.on")).to_have_count(1); pg.wait_for_timeout(600); m = pg.evaluate(TONE); assert m["head"] == m["row"] == fills["紫の Bot"], f"幅 {w} 紫の Bot を選んで再読み込み: {m}"
            press(pg, '#chips [data-s=""]'); pg.wait_for_timeout(600); is_off(pg, f"幅 {w} 紫の Bot を外した後"); assert pg.evaluate("document.querySelector('#chead').style.cssText") == "", "外した後に前の色が残っている"; pg.context.close()
        # Bot の知らせを開いている間: 塗りと下線は残し、知らせの名前を『選んだ会話』と呼ばない。閉じると戻る
        pg = view(1700, 960, notice=True); pin(pg); cto = pg.locator("#cto"); note = pg.locator("#tstat [data-note]").first; expect(cto).to_have_attribute("title", "選んだ会話: sample-app")
        note.click(); expect(cto).to_have_text("見本の係 item 1"); is_on(pg, "Bot の知らせを開いている間"); expect(cto).to_have_attribute("title", "見本の係 item 1"); assert "term_a" in pg.evaluate("localStorage.getItem('rmx.chat.pin')")
        note.click(); expect(cto).to_have_text("sample-app"); is_on(pg, "Bot の知らせを閉じた後"); expect(cto).to_have_attribute("title", "選んだ会話: sample-app"); pg.context.close()
    def ex3():
        for w, h in ((360, 800), (390, 844), (820, 920)):
            pg = view(w, h, True); a = is_off(pg, f"幅 {w}"); assert a["border"] == "1px", a; shot(pg, f"ex3-{w}-off")
            pin(pg, tap=w < 820); b = is_on(pg, f"幅 {w}"); assert b["border"] == "1px", b; shot(pg, f"ex3-{w}-on"); still(a, b, f"幅 {w}")
            for m in (a, b): assert m["text"] == "sample-app 17:51" and m["cut"] <= 0, f"幅 {w} で名前と時刻が切れる: {m['text']} / {m['cut']}px"
            if w == 390:
                pg.locator("#reply .num").first.tap(); pg.locator("#dpen").tap(); expect(pg.locator("body")).to_have_class(__import__("re").compile(r"\bpen\b")); pg.wait_for_timeout(300)
                assert pg.locator("#note-destination").count(), "行メモの宛先が出ていない"; is_off(pg, "行メモの宛先を出している間")
            pg.context.close()
    def ex4():
        for w, h, mob in ((1700, 960, False), (390, 844, True)):
            pg = view(w, h, mob); a = pg.evaluate(LOOK); pin(pg, mob); is_on(pg, f"幅 {w} 選んだ後")
            pg.reload(); expect(pg.locator("#cto")).to_contain_text("sample-app"); pg.wait_for_timeout(600); is_on(pg, f"幅 {w} 再読み込みの後"); shot(pg, f"ex4-{w}-reload")
            pg.locator('#chips [data-s=""]').tap() if mob else pg.locator("#clatest").click()  # 『最新』はスマホでは会話チップ、PC では送信先リストの一番上
            pg.wait_for_timeout(600); b = is_off(pg, f"幅 {w} 『最新』で外した後"); still(a, b, f"幅 {w}"); assert a["text"] == b["text"]; shot(pg, f"ex4-{w}-released")
            # 選んだ会話が一覧に無い時は、その行を押して外す
            pg.route("**/history", lambda q: (lambda r: q.fulfill(response=r, headers={**r.headers, "x-rmv-live": "unknown"}))(q.fetch()))
            pg.evaluate("localStorage.setItem('rmx.chat.pin', JSON.stringify({ '': 'gone-session' }))"); pg.goto(base)
            ghost = pg.locator('#cchips .chip[data-s=""]'); expect(ghost).to_have_text("選んだ会話（返事なし）"); expect(ghost).to_have_attribute("title", "押すと選ぶのをやめる: gone-session"); expect(pg.locator("#cwhy")).to_have_text("選んだ会話の返事が一覧に無い（送れない）"); is_on(pg, f"幅 {w} 返事の無い会話")
            press(pg, '#cchips .chip[data-s=""]'); expect(ghost).to_have_count(0); is_off(pg, f"幅 {w} 行を押して外した後"); pg.unroute_all(behavior="ignoreErrors"); pg.context.close()
    def ex5():
        for w, h, mob in ((1700, 960, False), (390, 844, True)):
            pg = view(w, h, mob); a = pg.evaluate(LOOK); pin(pg, mob); b = pg.evaluate(LOOK)
            assert a["inHead"] == b["inHead"] == (["ctoggle", "cto"] if mob else ["ctoggle"]), f"幅 {w}: 見出しのボタンが増えた: {a['inHead']} → {b['inHead']}"; assert a["buttons"] == b["buttons"], f"幅 {w}: 選ぶとボタンが増えた: {sorted(set(b['buttons']) - set(a['buttons']))}"
            assert not set("×✕✖") & set(pg.locator("#chead").inner_text()), pg.locator("#chead").inner_text(); pg.context.close()
    ROWS = "() => [...document.querySelectorAll('#cchips > *, #ctext, #csend, #cact .q')].filter(e => e.offsetWidth).map(e => { const r = e.getBoundingClientRect(); return [e.dataset.s ?? e.id, r.x, r.y + (e.closest('#cchips')?.scrollTop ?? 0), r.width, r.height]; })"  # 下の行を選ぶとリストの中が送られるので、その分を戻して比べる
    def ex6():
        for w, h in ((1700, 960), (864, 800), (420, 800)):
            pg = view(w, h); top = pg.locator("#cchips > :first-child"); latest = pg.locator("#clatest"); why = f"幅 {w}"
            def rows(pressed):
                expect(latest).to_have_attribute("aria-pressed", pressed); pg.mouse.move(5, 500); pg.wait_for_timeout(300); m = pg.evaluate(ROWS)
                assert m[0][0] == "" and abs(m[0][4] - m[2][4]) <= 1, f"{why}: 一番上が『最新』でないか、会話の行と高さが違う: {m[:3]}"; return m
            expect(top).to_have_text("最新"); expect(top).to_have_id("clatest"); a = rows("true")
            pg.locator("#ctext").fill("最新あての書きかけ"); press(pg, '#cchips [data-s="term_c"]'); expect(pg.locator("#reply")).to_contain_text("前の会話の返事"); b = rows("false")
            expect(pg.locator("#ctext")).to_have_value(""); pg.locator("#ctext").fill("前の会話あての書きかけ"); latest.click()
            expect(pg.locator("#reply")).to_contain_text("設定画面の色"); expect(pg.locator("#ctime")).to_have_text("17:51"); expect(pg.locator("#cchips .chip.on")).to_have_count(0); c = rows("true")
            assert "term_c" not in (pg.evaluate("localStorage.getItem('rmx.chat.pin')") or ""), f"{why}: 固定が残っている"
            expect(pg.locator("#ctext")).to_have_value("最新あての書きかけ"); press(pg, '#cchips [data-s="term_c"]'); expect(pg.locator("#ctext")).to_have_value("前の会話あての書きかけ")
            for m in (b, c): moved = [(x, y) for x, y in zip(a, m, strict=True) if x[0] != y[0] or any(abs(s - t) > 1 for s, t in zip(x[1:], y[1:]))]; assert not moved, f"{why}: 『最新』を押す前後で部品が動いた: {moved}"
            # ↑ は一番上の会話で止まり、『最新』へは移らない
            pg.evaluate("document.activeElement.blur()"); first = pg.locator("#cchips .chip").first.get_attribute("data-s"); press(pg, f'#cchips .chip[data-s="{first}"]'); expect(pg.locator("#cchips .chip.on")).to_have_attribute("data-s", first)
            pg.keyboard.press("ArrowUp"); pg.wait_for_timeout(300); expect(pg.locator("#cchips .chip.on")).to_have_attribute("data-s", first); expect(latest).to_have_attribute("aria-pressed", "false"); shot(pg, f"ex6-{w}"); pg.context.close()
        for w, h in ((390, 844), (820, 920)):
            pg = view(w, h, True); expect(pg.locator("#cchips .chip")).not_to_have_count(0); assert pg.locator("#cchips > :not(.chip, #cgone)").count() == 0, f"スマホの幅 {w} の送信先リストに行が増えた"; pg.context.close()
    LONG = "とても長い会話の名前がここに入ります"
    TIME = """() => { const box = (e) => { const r = e.getBoundingClientRect(); return [r.x, r.y, r.right, r.bottom]; }, q = (s) => document.querySelector(s), [n, t] = q('#cto').children, line = parseFloat(getComputedStyle(n).lineHeight);
      return { head: box(q('#chead')), name: box(n), time: box(t), text: n.textContent, clock: t.textContent.trim(), lines: Math.round(n.clientHeight / line), more: n.scrollHeight > n.clientHeight + 1, cut: t.scrollWidth - t.clientWidth, title: q('#cto').title,
        parts: [...document.querySelectorAll('#dock > *, #ctoggle')].filter((e) => e.offsetWidth).map((e) => [e.id, ...box(e)]) }; }"""
    def ex7():
        app = lambda e: e["repo"] == "sample-app"
        for w, h in ((360, 800), (412, 915), (820, 920)):
            pg = view(w, h, True); short = pg.evaluate(TIME); pg.context.close()
            pg = view(w, h, True, change=lambda e: {"label": LONG} if app(e) else {}); m = pg.evaluate(TIME); shot(pg, f"ex7-{w}")
            assert m["parts"] == short["parts"], f"幅 {w}: 名前の長さで隣のボタンが動いた: {short['parts']} → {m['parts']}"
            assert m["text"] == f"{LONG} · sample-app" and m["clock"] == "17:51" and m["title"] == f"{LONG} · sample-app 17:51", m
            assert m["lines"] == 2 and m["more"], f"幅 {w}: 長い名前が 2 行で省略されていない: {m}"
            assert m["cut"] <= 0 and m["name"][2] <= m["time"][0] and m["time"][2] <= m["head"][2] and m["head"][1] <= m["time"][1] and m["time"][3] <= m["head"][3], f"幅 {w}: 時刻が全部見えていない: {m}"
            if w < 820:  # 行メモの宛先を出している間も同じ形
                pg.locator("#reply .num").first.tap(); pg.locator("#dpen").tap(); expect(pg.locator("body")).to_have_class(__import__("re").compile(r"\bpen\b")); pg.wait_for_timeout(300); n = pg.evaluate(TIME)
                assert (n["text"], n["clock"]) == (m["text"], m["clock"]) and n["cut"] <= 0 and n["name"][2] <= n["time"][0] and n["time"][2] <= n["head"][2], f"幅 {w} 行メモの宛先: {n}"
            pg.context.close()
        # 同じ名前・同じ分の会話は末尾の印で見分ける。同じ名前の会話が無ければ時刻は出ない
        pg = view(412, 915, True, change=lambda e: {"ts": "2026-11-22T17:51:00+09:00"} if app(e) else {}); m = pg.evaluate(TIME); assert (m["text"], m["clock"], m["title"]) == ("sample-app ·rm_a", "17:51", "sample-app 17:51 ·rm_a"), m; pg.context.close()
        pg = view(412, 915, True, change=lambda e: {"label": e["session"]} if app(e) else {}); m = pg.evaluate(TIME); assert m["text"] == "term_a · sample-app" and m["clock"] == "" and m["time"][2] == m["time"][0], m; pg.context.close()
    bad = 0
    for name, ex in (("例 1: PC で選んでいない時は塗りと下線が無い", ex1), ("例 2: PC で行を押すと、見出しが行と同じ色の塗りと下線になり 📌 は出ない。部品は動かない", ex2), ("例 3: スマホは選んでいない時が枠だけ、選ぶと塗りと下線。幅 360・390・820 で名前と時刻が切れない", ex3),
                     ("例 4: 再読み込みしても塗りが残り、外すと選んでいない時の形に戻る", ex4), ("例 5: 選んでも、× などの外すボタンは増えない", ex5),
                     ("例 6: PC の送信先リストの一番上の『最新』で固定が外れ、本文・送り先・書きかけが最新の会話に戻る。部品は動かず、↑↓ は通らない。スマホには出ない", ex6),
                     ("例 7: スマホの送り先は時刻を名前の右に全部出し、長い名前は 2 行で省略する。隣のボタンは動かない", ex7)):
        try: ex(); print("ok  ", name, flush=True)
        except Exception as e: bad += 1; print("FAIL", name, "\n     理由:", str(e).strip()[:600], flush=True)
    br.close(); print(f"見た例 7・落ちた例 {bad}"); sys.exit(1 if bad else 0)
PY
