#!/usr/bin/env bash
# 字を打てる欄の全部で、打ちかけの字が画面の自動の読み直しで消えないか。待つ (ui/chat.js の reloadHolds) か、控えて読み直した後に戻すかのどちらかであればよい。
# 欄を足したら下の FIELDS に 1 行足す。足し忘れは、ソースの走査か、開いた画面の走査で赤になる。
# 用語集の見本 server を使う (毎回別の一時 state と空きポート、端末は偽物)。
set -eu
cd "$(dirname "$0")/.."
PYTHONDONTWRITEBYTECODE=1 uv run --with playwright --with pillow python -u - <<'PY'
import json, re, sys
from collections import Counter
from pathlib import Path
from playwright.sync_api import sync_playwright
sys.path.insert(0, "tools/glossary")
from fixture import MAIN, server

bad = []
def check(name, ok, got=""):
    print("ok" if ok else "NG", name, "" if ok else got, flush=True)
    if not ok: bad.append(name)

# ---- 欄の開き方 (開いた欄を返す。読み直した後に同じ物を見る時も使う)
def note(pg):
    if not pg.locator(".pin textarea:visible").count(): pg.locator('#reply [data-anchor="2"]').first.click()
    if pg.phone and not pg.locator(".pin textarea:visible").count(): pg.locator("#reply .addc.show:visible").first.click() # スマホは『＋ ひとこと』で欄が開く
    return pg.locator(".pin textarea:visible").first
def free(pg):
    if pg.phone and not pg.locator("#free").is_visible():
        pg.locator('#reply [data-anchor="2"]').first.click(); pg.locator("#dpen").click()
    elif not pg.phone: note(pg)
    return pg.locator("#free")
def panel(pg):
    if not pg.locator("#ctext").is_visible(): pg.locator("#ctoggle").click()
    return pg.locator("#ctext")
def side(pg):
    pg.wait_for_function("sideData && sideFor === curName()")
    if not pg.locator("#spanel").is_visible():
        pg.locator("#stabs button[data-n]:not([data-n='0'])" if pg.evaluate("sideData.branches.length") else "#stabs .add").first.click()
    pg.wait_for_function("sideCur()?.state === 'live'", timeout=15000)
    return pg.locator("#spanel .si textarea")
def side_note(pg):
    side(pg)
    if not pg.evaluate("sideCur().msgs.some((m) => (m.body ?? '').includes('枝の返事'))"):
        put(0, "77777777-0000-4000-8000-000000000007", json.loads((state / "side.json").read_text()).popitem()[1][-1]["pane"], "/work/sample-app", "1\\. 枝の返事です。\n\n2\\. 二つ目です。\n\n終了: OK", "見て")
    pg.locator("#spanel .a [data-pin]").first.wait_for(timeout=15000)
    if not pg.locator("#spanel .spin textarea").count(): pg.locator("#spanel .a [data-pin]").first.click()
    return pg.locator("#spanel .spin textarea").first
def keys(name):
    def open_keys(pg):
        if not pg.locator("#key-settings").is_visible(): pg.locator("#settings-open").click(); pg.locator("#key-open").click()
        return pg.locator(f'#key-settings [name="{name}"]')
    return open_keys

# 欄の名前, 置いてあるファイルとその字, 画面での場所, 開き方, スマホにもあるか
FIELDS = [
    ("行メモの欄", "ui/redpen.js", 'field = document.createElement("textarea")', ".pin textarea", note, True),
    ("全体メモ欄", "index.html", '<textarea id="free"', "#free", free, True),
    ("パネル入力欄", "index.html", '<textarea id="ctext"', "#ctext", panel, True),
    ("サイド入力欄", "index.html", '<textarea placeholder="本筋へは handoff main"', "#spanel .si textarea", side, True),
    ("青行メモの欄", "ui/redpen.js", '<textarea rows="1" placeholder="ひとこと"', "#spanel .spin textarea", side_note, True),
    ("クイックボタンの設定の短い名前", "ui/key-settings.mjs", '<input name="name"', '#key-settings [name="name"]', keys("name"), False),
    ("クイックボタンの設定の送る文", "ui/key-settings.mjs", '<input name="text"', '#key-settings [name="text"]', keys("text"), False),
]
# 欄を作る字だが、人が打つ欄ではない物
NOT_FIELDS = [("ui/redpen.js", 'field = document.createElement("textarea")', "コピーに使う、見えない readOnly の欄")]

# ---- 1. ソースの走査: 欄を作っている所の全部が、上の表にある (同じ字が 2 か所あれば表にも 2 行)
UNTYPED = "file|checkbox|radio|button|submit|reset|range|color|hidden|image"
MAKE = re.compile(r"<(?:textarea|input)\b[^>]*|<[a-z]+\s[^>]*\bcontenteditable\b[^>]*|\w+ = document\.createElement\([\"'`](?:textarea|input)[\"'`]\)|createElement\([\"'`](?:textarea|input)[\"'`]\)|contentEditable\s*=|setAttribute\([\"'`]contenteditable", re.I)
listed = [(f, s) for _, f, s, *_ in FIELDS] + [(f, s) for f, s, _ in NOT_FIELDS]
found, unknown = Counter(), []
for path in [Path("index.html"), *sorted(p for p in Path("ui").iterdir() if p.suffix in (".js", ".mjs", ".html"))]:
    for n, line in enumerate(path.read_text().splitlines(), 1):
        for m in MAKE.finditer(line):
            if re.search(rf"type=[\"']?(?:{UNTYPED})\b", m[0]): continue
            hit = next((x for x in listed if x[0] == str(path) and m[0].startswith(x[1])), None)
            if hit: found[hit] += 1
            else: unknown.append(f"{path}:{n} {m[0][:80]}")
total = found.total() + len(unknown)
print(f"ソースで見た欄 {total} か所")
check("ソースにある欄は全部この試験の表にある", total > 0 and not unknown and found == Counter(listed), dict(表に無い=unknown, 数が違う={k: (found[k], v) for k, v in Counter(listed).items() if found[k] != v}))

# ---- 2. 実物: 打って欄を離れ、rmv を新しくする
PHONE = dict(viewport=dict(width=390, height=844), is_mobile=True, has_touch=True, user_agent="Mozilla/5.0 (Linux; Android 14) Chrome/130 Mobile Safari/537.36")
SEEN = f"""() => [...document.querySelectorAll('textarea, input, [contenteditable]')].filter((e) => !/^({UNTYPED})$/.test(e.type) && e.checkVisibility()).map((e) => [e.outerHTML.slice(0, 90), %s.filter((s) => e.matches(s))])"""
with server() as (base, state, put), sync_playwright() as pw:
    browser = pw.chromium.launch()
    def start(phone):
        pg = browser.new_context(**(PHONE if phone else dict(viewport=dict(width=1700, height=900)))).new_page(); pg.set_default_timeout(8000); pg.ver, pg.phone = "1", phone
        def rows(r): a = r.fetch(); r.fulfill(response=a, headers={**a.headers, "x-rmv-page": pg.ver})
        pg.route("**/history", rows)
        load(pg, lambda: pg.goto(base + "/")); return pg
    def load(pg, act): act(); pg.wait_for_function("typeof poll === 'function' && cur?.sid && shownName === curName() && !document.getElementById('key-open')?.disabled"); pg.wait_for_function("pageVer")
    def close(pg): pg.unroute_all(behavior="ignoreErrors"); pg.context.close() # 受け渡しの途中の /history が、閉じた後に例外を出さないように
    def renewed(pg):
        """rmv が新しくなる → 自動で読み直したか"""
        pg.evaluate("document.activeElement?.blur(); mainEl.scrollTop = 0; window.old = 1"); pg.wait_for_timeout(100)
        pg.ver += "+"
        for _ in range(4):
            try:
                pg.evaluate("poll()"); pg.wait_for_timeout(150)
                if pg.evaluate("window.old") == 1: continue
            except Exception: pass # 読み直している
            load(pg, lambda: pg.wait_for_function("window.old !== 1")); return True
        return False
    tried = 0
    for phone in (False, True):
        dev = "スマホ" if phone else "PC"
        pg = start(phone); check(f"{dev}: 何も打っていなければ読み直す", renewed(pg)); close(pg)
        for name, _, _, css, open_field, on_phone in FIELDS:
            if phone and not on_phone: continue
            pg = start(phone); text = "打ちかけ"
            try:
                field = open_field(pg); seen = pg.evaluate(SEEN % json.dumps([f[3] for f in FIELDS]))
                check(f"{dev}: {name}を開いた画面の欄 {len(seen)} つは全部この試験の表にある", any(css in s for _, s in seen) and all(s for _, s in seen), seen)
                field.click(); field.press("ControlOrMeta+a"); pg.keyboard.type(text)
                again = renewed(pg)
                got = (open_field(pg) if again else field).input_value()
                check(f"{dev}: {name}に打った字は残る ({'控えて戻す' if again else '読み直しが待つ'})", got == text, [again, got])
            except Exception as e: check(f"{dev}: {name}", False, repr(e)[:400])
            tried += 1; close(pg)
    print(f"打って確かめた欄 {tried} つ")
    check("表の欄を全部打った", tried == len(FIELDS) + sum(f[5] for f in FIELDS), tried)
    browser.close()
sys.exit(f"NG {len(bad)} 件" if bad else 0)
PY
