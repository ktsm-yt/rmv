#!/usr/bin/env bash
# 夜だけの試験 (test/nightly-only.txt)。main への push では回らない
# スマホの書きかけ (行メモ・選んだ選択肢・全体メモ・パネル入力欄・写真) が、同じタブで外へ出て帰っても・再読み込みしても残り、送った物・別の会話には出ないこと。
# 本物の state・herdr・Orca・走っている Claude は見ない (RMV_STATE_DIR を一時領域へ、orca / herdr / ps は差し替え)。送信は画面の試験内で受ける。
# 実行: bash rmv/test/mobile-draft-keep.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意: 無ければ SKIP)
#   RMV_DIR=<dir> で server.ts + index.html の置き場を差し替えられる (直す前の物に当てると FAIL = negative control)
#   BR="chromium" で片方だけ / ONLY="ex3 askrow" で組を絞る / SHOTS=<dir> で前後の絵 (書きかけの出る所を赤枠) / VIDEO=<dir> で録画
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
SV=""; trap '[ -n "$SV" ] && kill "$SV" 2>/dev/null' EXIT
cat > "$TMP/check.py" <<'PY'
import base64, io, json, os, sys, time
from datetime import datetime, timedelta
from pathlib import Path
from PIL import Image
from playwright.sync_api import sync_playwright
base, state, br, shots, video, repo = sys.argv[1:]
H, P = Path(state, "history"), Path(state, "prompt")
UA = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
PC = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/140.0.0.0 Safari/537.36"
BODY = "1\\. {t}の段落です。\n\n2\\. 二つ目の段落です。\n\n3\\. 三つ目の段落です。\n\n**決めること**\nⅰ 色はどうするか: 赤 / 青 (推奨)\nⅱ 形はどうするか: 丸 / 四角 (推奨)\n話題: 試験\n終了: NG (返事待ち: 決めること 2 つ)\n"
now = datetime.now().astimezone() - timedelta(minutes=4)
def rec(term, sid, text, step=1):
    global now
    now += timedelta(seconds=step)
    return dict(terminal=term, session_id=sid, prompt=text, ts=now.isoformat(timespec="seconds"), cwd=f"/tmp/rmv-fixture/{term}")
def reply(text, term="term_a", sid="sa", **more): # sid=None = 会話 ID の無い古い記録
    m = dict(rec(term, sid, "依頼"), **more); f = H / (now.strftime("%Y%m%dT%H%M%S000-") + (sid or "nosess") + ".md")
    if sid is None: del m["session_id"]
    if term is None: m["terminal"] = None
    f.with_suffix(".json").write_text(json.dumps(dict(m, name=f.name))); f.write_text(BODY.format(t=text))
    q = P / f"{term}.json"
    if q.exists(): q.rename(Path(state, f"prompt-done-{time.time_ns()}"))
    return f.name
def ask(term, sid, text, step=1): # step=0 = 1 つ前の依頼と同じ秒
    t = P / "new.tmp"; t.write_text(json.dumps(rec(term, sid, text, step))); t.replace(P / f"{term}.json")
CLIP = base64.b64decode("GkXfo59ChoEBQveBAULygQRC84EIQoKEd2VibUKHgQJChYECGFOAZwEAAAAAAAIvEU2bdLpNu4tTq4QVSalmU6yBoU27i1OrhBZUrmtTrIHYTbuMU6uEElTDZ1OsggE0TbuMU6uEHFO7a1OsggIZ7AEAAAAAAABZAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAVSalmsirXsYMPQkBNgI1MYXZmNjMuMTYuMTAwV0GNTGF2ZjYzLjE2LjEwMESJiEB5AAAAAAAAFlSua9euAQAAAAAAAE7XgQFzxYi5lpDaStp5fZyBACK1nIN1bmSIgQCGhVZfVlA4g4EBI+ODhAvrwgDgkLCBQLqBMJqBAlWwhFW5gQFV7oEA7AEAAAAAAAACAAASVMNn/HNzoGPAgGfImkWjh0VOQ09ERVJEh41MYXZmNjMuMTYuMTAwc3PWY8CLY8WIuZaQ2kraeX1nyKFFo4dFTkNPREVSRIeUTGF2YzYzLjI0LjEwMCBsaWJ2cHhnyKFFo4hEVVJBVElPTkSHkzAwOjAwOjAwLjQwMDAwMDAwMAAfQ7Z13+eBAKPCgQAAgJADAJ0BKkAAMAAARwiFhYiFhIgCAgJ1qgP4A/oCBzt54s8zHl4A/v1u8//jmTcwxP+Obf/xYTwOKMj/8VEAo5aBAMgA0QEABRCsABgAGFgv9AAIjAAAHFO7a5G7j7OBALeK94EB8YIBtfCBAw==") # 赤い 64×48 の動画 0.4 秒
b = io.BytesIO(); Image.effect_noise((3000, 2250), 60).convert("RGB").save(b, "JPEG", quality=85); JPG = b.getvalue()
ST = """() => { const v = s => document.querySelector(s)?.value ?? '', q = s => [...document.querySelectorAll(s)];
 return { name: curName(), on: q('#reply .choice.on').map(e => e.dataset.c), pins: drafts.get(curName())?.pins.size ?? 0,
  memo: [...new Set(q('#reply .pin textarea, #pins .pin textarea, #margin .pin textarea').map(e => e.value).filter(Boolean))],
  free: v('#free'), ctext: v('#ctext'), imgs: q('#fimgs img').map(e => e.complete && e.naturalWidth > 0), nimg: q('#fimgs .cimg').length, pimg: document.getElementById('cimgs').hidden ? [] : q('#cimgs .cimg').map(e => { const i = e.querySelector('img'); return i ? i.complete && i.naturalWidth > 0 : e.innerText.trim() }),
  cls: document.body.className.split(' ').filter(c => /pen|chat|proj|dsend/.test(c)).sort().join(' ') } }"""
n = bad = 0
def check(no, label, ok, got=""):
    global n, bad
    n += 1; bad += not ok
    print(("ok   " if ok else "FAIL ") + no + " " + label + ("" if ok else f" ← {got}"), flush=True)
def info(*a): print("     測定", *a, flush=True)
def cdn(r): # index.html が CDN から読む物は手元の写し (test/cdn) を返す。図の部品 (mermaid) は見本に図が無いので空の代わり
    f = Path(repo, "test/cdn", r.request.url.split("/npm/")[1]); head = {"access-control-allow-origin": "*"}
    r.fulfill(body=f.read_text() if f.exists() else "export default { initialize() {}, run() {}, async render() { return { svg: '' } }, async parse() { return false } };", content_type="text/javascript", headers=head)
class T:
    def __init__(s, B, w=360, h=860, ua=UA):
        kw = dict(viewport=dict(width=w, height=h), user_agent=ua, has_touch=True, device_scale_factor=2, record_video_dir=video or None)
        if br == "chromium": kw["is_mobile"] = ua == UA
        s.c = B.new_context(**kw); s.c.route("https://cdn.jsdelivr.net/**", cdn); s.p = s.c.new_page(); s.p.set_default_timeout(20000); s.sent = []; s.hold = False; s.other = []
        if br == "firefox": s.p.on("filechooser", lambda fc: None)  # ponytail: 購読を常駐させ、押下ごとの有効化・無効化を止める (rmv-pv79。Juggler 1572 での知らせの欠けの疑いで、原因は未確定)。playwright を上げたら外せるか見直す
        s.c.route("**/send", s._send)
        s.c.on("request", lambda r: s.other.append(r.url.replace(base, "")) if r.method == "POST" else None)
    def _send(s, r):
        s.sent.append(r.request.post_data_json)
        if not s.hold: r.fulfill(json={})
        else: s.held = r
    def open(s, name=None):
        s.p.goto(base + "/history"); s.p.goto(base); s.ready(name)
    def ready(s, name=None):
        s.p.wait_for_function("typeof curName === 'function' && curName() && document.querySelector('#reply .blk')"); s.p.wait_for_timeout(250)
        if name: s.to(name)
    def to(s, name):
        s.p.evaluate("n => { following = false; return showIdx(list.findIndex(e => e.name === n)) }", name)
        s.p.wait_for_function("n => curName() === n && shownName === n", arg=name); s.p.wait_for_timeout(250)
    def st(s): return s.p.evaluate(ST)
    def tap(s, q): s.p.locator(q).first.tap(); s.p.wait_for_timeout(150)
    def note(s, k, text):
        s.p.locator("#reply .blk[data-pin] .num").nth(k).tap(); s.p.wait_for_timeout(150)
        if not text: return
        s.p.locator("#reply .pin textarea:visible, #pins .pin textarea:visible, #margin .pin textarea:visible").last.tap(); s.p.keyboard.insert_text(text)
    def pick(s, i=0): s.p.locator("#reply .choice").nth(i).tap(); s.p.wait_for_timeout(150)
    def pen(s):
        if not s.p.locator("#free").is_visible(): s.tap("#dpen")
    def free(s, text): s.pen(); s.p.locator("#free").tap(); s.p.keyboard.insert_text(text)
    def photo(s, k=1):
        s.pen()
        for _ in range(k):
            m = s.p.locator("#fimgs .cimg").count()
            with s.p.expect_file_chooser() as fc: s.p.locator("#fattach").tap()
            fc.value.set_files(dict(name="a.jpg", mimeType="image/jpeg", buffer=JPG)); s.p.wait_for_function("m => document.querySelectorAll('#fimgs .cimg').length > m", arg=m)
    def open_panel(s):
        if not s.p.locator("#ctext").is_visible(): s.tap("#cto")
    def pphoto(s, k=1): # パネル入力欄の 📎 から
        s.open_panel()
        for _ in range(k):
            m = s.p.locator("#cimgs .cimg").count() if s.p.locator("#cimgs").is_visible() else 0
            with s.p.expect_file_chooser() as fc: s.p.locator("#cattach").tap()
            fc.value.set_files(dict(name="p.jpg", mimeType="image/jpeg", buffer=JPG)); s.p.wait_for_function("m => document.querySelectorAll('#cimgs .cimg').length > m", arg=m)
    def wait_ask(s, text): s.p.wait_for_function("x => all.some(e => e.asking?.prompt?.includes(x))", arg=text)
    def blur(s): s.p.evaluate("document.activeElement.blur(); ctext.blur()")
    def panel(s, text):
        s.open_panel()
        s.p.locator("#ctext").tap(); s.p.keyboard.insert_text(text)
    def out(s): return s.p.url.endswith("/history")
    def back(s): s.p.evaluate("() => { setTimeout(() => history.back(), 0) }"); s.p.wait_for_timeout(400)
    def home(s): # 外から『進む』で帰る
        s.p.evaluate("() => { setTimeout(() => history.forward(), 0) }"); s.p.wait_for_url(lambda u: not u.endswith("/history")); s.ready()
    def leave(s, how):
        if how == "reload": s.p.reload(); return s.ready()
        if how == "forward": # 外のページへ移ってから history.back で帰るのと同じ復帰 (戻るを止める行メモがある時も試せる)
            s.p.goto(base + "/history"); s.p.evaluate("() => { setTimeout(() => history.back(), 0) }"); s.p.wait_for_url(lambda u: not u.endswith("/history")); return s.ready()
        s.p.goto(base + "/history"); s.p.goto(base); s.ready()
    def shot(s, name):
        if shots: s.p.screenshot(path=f"{shots}/{br}-{name}.png", style="#reply .choice.on, .pin, #free, #fimgs .cimg, #ctext, #cimgs .cimg { outline: 3px solid red !important; outline-offset: 1px }") # 赤枠 = 書きかけの出る所
def fresh():
    for d in (H, P):
        d.rename(d.with_name(f"{d.name}-{time.time_ns()}")); d.mkdir()
def same(a, b, keys=("on", "memo", "free", "ctext", "imgs", "pins")): return all(a[k] == b[k] for k in keys)

def ex1(B):
    for w, h, tag in ((360, 860, "1列"), (821, 900, "2列")):
        for how in ("reopen", "forward", "reload"):
            a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, w, h); t.open(a)
            t.pick(0); t.note(0, "行のひとこと"); t.free("全体のひとこと"); t.photo(); pre = t.st(); t.shot(f"{tag}-{how}-before")
            assert pre["on"] and pre["memo"] and pre["free"] and pre["nimg"] == 1, pre
            t.leave(how); t.to(a); post = t.st(); t.shot(f"{tag}-{how}-after")
            check("2" if how == "reload" else "1", f"{tag} {how}: 選択・行メモ・ひとこと・写真が戻る", same(pre, post), (pre, post))
            info("開いている枠 前", pre["cls"], "/ 後", post["cls"]); t.c.close(); fresh()
def ex1b(B): # 依頼の 4 場面。外へ出るまでの戻るの回数も出す (main と同じか見る)
    for w, h, sz in ((821, 900, "2列"), (360, 860, "1列")):
        for tag in ("①選択＋ひとこと", "②選択＋写真", "③ひとことを残し別の返事", "④素早い戻る2回", "④素早い戻る2回・畳まない開"):
            a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, w, h); t.open(a)
            if tag[0] != "④": t.pick(0)
            else: t.note(0, "行のひとこと"); t.p.evaluate("document.activeElement.blur()")
            if tag[0] == "①": t.free("全体")
            if tag[0] == "②": t.photo()
            if tag[0] == "③": t.note(0, "行のひとこと")
            pre = t.st()
            t.p.evaluate("document.activeElement.blur()")
            if tag[-1] != "開" and (w > 800 or t.p.locator("#pfold").is_visible()): t.tap("#dpen" if w > 800 else "#pfold")
            if tag[0] == "③": t.to(z)
            k = 0; first = None
            if tag[0] == "④":
                t.p.evaluate("() => { setTimeout(() => { history.back(); history.back() }, 0) }"); t.p.wait_for_timeout(700); k = 2
            else: t.back(); k = 1
            first = t.p.url.endswith("/history") or t.p.url == "about:blank"
            # 戻るで出られる場面は main で測った通りに出ること。出られない組 (枠が閉じるだけ・戻るが止められる) は、住所を開いて出る
            want = f"{sz} {tag[0]}" not in (("1列 ①", "1列 ②") if br == "chromium" else ("1列 ①", "1列 ②", "1列 ④", "2列 ④"))
            if not first:
                if t.p.evaluate("curName()") == a: pre = t.st()
                t.p.goto(base + "/history")
            assert t.out() or t.p.url == "about:blank"
            if first and t.out(): t.home()
            else: t.p.goto(base); t.ready()
            t.to(a); post = t.st(); info(f"{sz} {tag}: 戻る {k} 回で外へ出た={first} 出る直前の行メモ={pre['pins']} 選択={len(pre['on'])} 写真={pre['nimg']}")
            check("1", f"{sz} 場面{tag} で外へ出て、出る直前と同じ物が残る", first == want and pre["pins"] and same(pre, post) and pre["nimg"] == post["nimg"], (first, want, pre, post)); t.c.close(); fresh()
def ex2(B):
    a = reply("A"); t = T(B); t.open(a); t.panel("パネルの字"); t.leave("reload"); post = t.st()
    check("2", "パネル入力欄の字が再読み込みで残る", post["ctext"] == "パネルの字", post); t.c.close(); fresh()
def ex3(B):
    a, z = reply("A"), reply("Z", "term_z", "sz")
    t = T(B); t.open(a); t.pick(0); t.pick(0); t.pick(2); t.free("消す字"); t.p.locator("#free").fill(""); t.photo(); t.p.locator("#fimgs button").first.tap(); t.p.wait_for_timeout(150); pre = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("3", "外した選択・写真・消した字は戻らない", same(pre, post) and not post["nimg"] and not post["free"] and len(post["on"]) == 1, (pre, post)); t.c.close()
    t = T(B, 821, 900); t.open(a); t.pick(0); t.note(0, "送る"); t.free("全体"); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "送った物は戻らない", len(t.sent) == 1 and not post["pins"] and not post["free"] and not post["ctext"], (t.sent, post)); t.c.close()
    t = T(B, 821, 900); t.open(a); t.pick(0); t.note(0, "送る"); t.free("全体"); t.hold = True; t.tap("#send"); t.to(z); t.held.fulfill(json={}); t.p.wait_for_function("!sendingNotes.size")
    ss = t.p.evaluate("[sessionStorage['rmx.notes'] ?? '', sessionStorage['rmx.chat.drafts'] ?? '']"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "送信中に別の返事へ移り、応答の直後の保存に残らず、再読み込みでも戻らない", not post["pins"] and not post["free"] and "送る" not in str(ss) and "全体" not in str(ss), (ss, post)); t.c.close()
    t = T(B, 821, 900); t.open(a); t.pick(0); t.note(0, "待つ"); t.free("全体"); pre = t.st(); t.hold = True; t.tap("#send"); k = len(t.sent); t.hold = False; t.leave("reopen"); t.to(a); t.p.wait_for_timeout(2500); post = t.st()
    check("3", "応答待ちで外へ出ると残り、送り直さない", k == 1 and len(t.sent) == 1 and same(pre, post), (len(t.sent), pre, post))
    t.held.abort(); t.c.close()
    t = T(B); t.open(a); t.panel("送るパネル"); t.tap("#csend"); t.p.wait_for_function("!chatBusy"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "パネルから送った字は戻らない", len(t.sent) == 1 and not post["ctext"] and not post["free"], post); t.c.close(); fresh()
def ex4(B):
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B); t.open(a); t.pick(0); t.note(0, "A の"); t.free("A の全体"); t.p.reload(); t.ready(); first = t.st()
    info("再読み込み直後", first["name"], "free", repr(first["free"]), "ctext", repr(first["ctext"]), "null 鍵", t.p.evaluate("chatDrafts.get(null) ?? null"))
    check("4", "再読み込み直後の最新の返事 (別の会話) に出ない", first["name"] == z and not first["pins"] and not first["free"] and not first["ctext"], first)
    t.to(z); post = t.st(); check("4", "別の会話には出ない", not post["pins"] and not post["free"] and not post["ctext"], post)
    ask("term_a", "sb", "次の会話"); t.p.wait_for_function("all.some(e => e.asking?.prompt === '次の会話')"); t.to("asking-term_a.md"); post = t.st()
    check("4", "/clear の後の依頼の行に出ない", not post["pins"] and not post["free"] and not post["ctext"], post)
    r2 = reply("新しい会話", "term_a", "sb"); t.leave("reload"); t.p.wait_for_function("n => list.some(e => e.name === n)", arg=r2); t.to(r2); post = t.st()
    check("4", "/clear の後の返事に出ない", not post["pins"] and not post["free"] and not post["ctext"], post)
    (H / a).with_suffix(".json").rename(Path(state, a + ".json")); (H / a).rename(Path(state, a)); t.leave("reload"); post = t.st()
    gone = t.p.evaluate("n => !all.some(e => e.name === n)", a); info("消えた返事の後: pageVer あり =", t.p.evaluate("!!pageVer"), "保存に残る行メモ", t.p.evaluate("drafts.size"))
    check("4", "消えた返事の行メモは出ず、Version の更新の読み直しを止めない", gone and not post["pins"] and t.p.evaluate("!!pageVer"), post); t.c.close(); fresh()
def edited(B): # 応答を待つ間に書き足した物は、応答の後も・再読み込みの後も残る
    a, z = reply("A"), reply("Z", "term_z", "sz")
    for what in ("行メモ", "全体メモ", "パネル"):
        t = T(B, 821, 900); t.open(a); t.hold = True
        if what == "パネル": t.panel("先に送る"); t.tap("#csend")
        else: t.note(0, "先に送る"); t.tap("#send")
        t.p.wait_for_timeout(200)
        t.p.evaluate("""w => { const e = w === '行メモ' ? document.querySelector('.pin textarea') : document.getElementById(w === 'パネル' ? 'ctext' : 'free'); e.value = '後から書いた'; e.dispatchEvent(new Event('input', { bubbles: true })) }""", what)
        t.held.fulfill(json={}); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.p.wait_for_timeout(200); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
        check("3", f"応答待ちの間に書き足した物 ({what}) は残る", "後から書いた" in str(live) and "後から書いた" in str(post) and same(live, post) and len(t.sent) == 1, (live, post)); t.c.close()
    t = T(B, 821, 900); t.open(a); t.note(0, "サイドへ"); box = []; t.c.route("**/side/ask", lambda r: box.append(r)); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { askSide(k) }", k); t.p.wait_for_timeout(300)
    t.p.evaluate("() => { const e = document.querySelector('.pin textarea'); e.value = '後から書いた'; e.dispatchEvent(new Event('input', { bubbles: true })) }"); box[0].fulfill(json=dict(n=1, made="x", parent="sa", state="ok")); t.p.wait_for_timeout(600); t.leave("reload"); t.to(a); post = t.st()
    check("3", "応答待ちの間に書き足した物 (サイドチャットへ送った行メモ) は残る", post["memo"] == ["後から書いた"], post); t.c.close(); fresh()
    for okay in (True, False): # 送っている間に /clear した行
        ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); t.note(0, "送る"); t.free("送る全体"); t.photo(); t.hold = True; t.tap("#send"); t.p.wait_for_timeout(200)
        ask("term_n", "s2", "1\\. 依頼2の段落\n\n2\\. 二つ目"); t.blur(); t.wait_ask("依頼2"); t.p.evaluate("showIdx(list.findIndex(e => e.name === 'asking-term_n.md'))"); t.p.wait_for_timeout(1500); live = t.st()
        check("4", f"依頼の行: 送っている間に /clear した行に、応答の前から前の行メモ・写真・字が出ない ({'成功' if okay else '失敗'}の前)", empty(live), live)
        t.note(0, "新しいメモ"); t.held.fulfill(json={}) if okay else t.held.fulfill(status=500, body="x"); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(300); now_ = t.st(); left = t.p.evaluate("[...chatDrafts]"); t.leave("reload"); t.to(N); post = t.st()
        check("4", f"依頼の行: その応答が{'成功' if okay else '失敗'}しても、新しい行に書いたメモだけが残る (再読み込みで消える)", now_["memo"] == ["新しいメモ"] and now_["pins"] == 1 and not post["pins"] and not now_["nimg"] and not post["nimg"] and not now_["free"] and not post["free"] and (left == [] if okay else [k for k, _ in left] == ["mobile:term_n:s1"] and left[0][1].startswith("送る全体\n【赤ペン】") and left[0][1].endswith("→ 送る")), (now_, post, left)); t.c.close(); fresh()
def late(B): # 別の返事へ移った後に終わる物
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.note(0, "写真を足す"); t.pen(); box = []
    t.c.route("**/paste", lambda r: box.append(r))
    with t.p.expect_file_chooser() as fc: t.p.locator("#fattach").tap()
    fc.value.set_files(dict(name="a.jpg", mimeType="image/jpeg", buffer=JPG)); t.p.wait_for_timeout(300); t.to(z); box[0].continue_(); t.p.wait_for_timeout(1200); t.leave("reload"); t.to(a); post = t.st()
    check("1", "写真を預けている間に別の返事へ移っても残る", post["imgs"] == [True] and post["memo"] == ["写真を足す"], post); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.note(0, "サイドへ送る"); t.note(1, "残す"); box = []
    t.c.route("**/side/ask", lambda r: box.append(r)); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { askSide(k) }", k); t.p.wait_for_timeout(400); t.to(z)
    box[0].fulfill(json=dict(n=1, made="x", parent="sa", state="ok")); t.p.wait_for_timeout(600); live = t.p.evaluate("n => drafts.get(n).pins.size", a); t.leave("reload"); t.to(a); post = t.st()
    check("3", "サイドチャットへ送った行メモは、別の返事へ移っていても戻らない", live == 1 and post["memo"] == ["残す"], (live, post)); t.c.close(); fresh()
def ver(B): # Version の更新の読み直し。x-rmv-page を途中で変える
    for gone in (False, True):
        a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B); v = ["v1"]
        def hist(r):
            try: x = r.fetch(); r.fulfill(response=x, headers={**x.headers, "x-rmv-page": v[0]})
            except Exception: pass
        t.c.route(lambda u: u == base + "/history", lambda r: hist(r) if r.request.resource_type == "fetch" else r.continue_())
        t.open(a); t.note(0, "残す")
        if gone: t.free("消えた会話の全体")
        t.p.evaluate("document.activeElement.blur()")
        if gone: (H / a).with_suffix(".json").rename(Path(state, a + ".json")); (H / a).rename(Path(state, a))
        t.leave("reload"); t.p.wait_for_timeout(2500)
        if not gone: t.to(a)
        t.p.evaluate("window.__old = 1"); v[0] = "v2"; t.p.wait_for_timeout(3000); kept = t.p.evaluate("window.__old === 1")
        if not gone:
            check("2", "書きかけがある間は自動の読み直しを待つ (今のまま)", kept); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { drafts.get(curName()).pins.delete(k); refresh(); mainEl.scrollTop = 0 }", k); t.p.wait_for_timeout(3500); kept = t.p.evaluate("window.__old === 1")
        check("4" if gone else "2", "消えた返事の書きかけは、Version 更新の読み直しを止めない" if gone else "復元した書きかけを消した後、Version 更新の読み直しが 1 回で効く", not kept); t.c.close(); fresh()
def verask(B): # 返事の前の依頼の行に書きかけがある時の、Version の更新
    for tag, new in (("同じ依頼のまま", False), ("次の依頼に替わった", True)):
        ask("term_n", "s1", R1); z = reply("Z", "term_z", "sz"); t = T(B, 821, 900); v = ["v1"]
        def hist(r):
            try: x = r.fetch(); r.fulfill(response=x, headers={**x.headers, "x-rmv-page": v[0]})
            except Exception: pass
        t.c.route(lambda u: u == base + "/history", lambda r: hist(r) if r.request.resource_type == "fetch" else r.continue_())
        t.open(z); t.p.wait_for_timeout(2500); t.to(N); t.note(0, "残す"); t.blur(); t.to(z)
        t.p.evaluate("following = false") # 新しい依頼の行へひとりでに移ると、開いた時に空になって試験にならない
        if new: ask("term_n", "s1", R2); t.wait_ask("次の依頼")
        t.p.evaluate("window.__old = 1"); v[0] = "v2"; t.p.wait_for_timeout(3500); kept = t.p.evaluate("window.__old === 1")
        check("4" if new else "2", f"依頼の行 {tag}: 書きかけは Version 更新の読み直しを{'止めない' if new else '待たせる'}", kept != new, kept); t.c.close(); fresh()
def edge(B):
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.p.evaluate("() => { let s = 'x'.repeat(1 << 20); for (;;) try { sessionStorage.setItem('fill' + sessionStorage.length, s) } catch { if (s.length < 2) break; s = s.slice(s.length >> 1) } }")
    t.note(0, "満杯"); t.pick(0); ok = t.st()["pins"] == 2; t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "保存がいっぱいでも書けて送れ、送った物は戻らない", ok and len(t.sent) == 1 and not post["pins"], (ok, len(t.sent), post)); t.c.close(); fresh()
    if br == "chromium":
        a = reply("A"); t = T(B); t.open(a); t.panel("")
        t.c.new_cdp_session(t.p).send("Input.imeSetComposition", dict(text="つづき", selectionStart=3, selectionEnd=3)); t.p.wait_for_timeout(200)
        same_focus = t.p.evaluate("document.activeElement === ctext && ctext.value"); t.leave("reload"); t.to(a); post = t.st()
        check("2", "変換中の字も残り、保存で変換が切れない", same_focus == "つづき" and post["ctext"] == "つづき", (same_focus, post)); t.c.close(); fresh()
def stale(B): # 保存できていた下書きの、更新・削除の書き込みだけが失敗する
    for bad_key in ("rmx.notes", "rmx.chat.drafts", ""):
        stop = "b => { const f = Storage.prototype.setItem; Storage.prototype.setItem = function (k, v) { if (!b || k === b) throw new DOMException('full', 'QuotaExceededError'); return f.call(this, k, v) } }"
        tag = bad_key or "両方"
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.pick(0); t.note(0, "古い字"); t.free("古い全体"); had = "古い字" in t.p.evaluate("sessionStorage['rmx.notes']") and "古い全体" in t.p.evaluate("sessionStorage['rmx.chat.drafts']")
        t.p.evaluate(stop, bad_key); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.leave("reload"); t.to(a); post = t.st()
        check("3", f"保存の書き込みだけ失敗 ({tag}): 送った物が戻らない", had and len(t.sent) == 1 and not post["pins"] and not post["free"] and not post["ctext"], (had, post)); t.c.close()
        t = T(B, 821, 900); t.open(a); t.note(0, "消す字"); t.free("消す全体"); t.photo(); t.p.evaluate(stop, bad_key)
        t.p.locator("#fimgs button").first.tap(); t.p.locator("#free").fill(""); t.p.locator(".pin textarea:visible").first.fill(""); t.p.wait_for_timeout(200); t.leave("reload"); t.to(a); post = t.st()
        check("3", f"保存の書き込みだけ失敗 ({tag}): 消した字・外した写真が戻らない", not post["memo"] and not post["free"] and not post["ctext"] and not post["nimg"], post); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.note(0, "サイドへ送る"); box = []; t.p.evaluate(stop, "rmx.notes")
    t.c.route("**/side/ask", lambda r: box.append(r)); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { askSide(k) }", k); t.p.wait_for_timeout(400); t.to(z)
    box[0].fulfill(json=dict(n=1, made="x", parent="sa", state="ok")); t.p.wait_for_timeout(600); t.leave("reload"); t.to(a); post = t.st()
    check("3", "保存の書き込みだけ失敗: サイドチャットへ送った行メモが戻らない", not post["pins"], post); t.c.close(); fresh()
def broken(B): # 形の崩れた保存が混ざっても、正しい 1 件は戻る
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.pick(0); t.note(0, "正しい字"); t.free("正しい全体"); t.photo(); pre = t.st(); ext = []
    t.c.on("request", lambda r: ext.append(r.url) if "example.invalid" in r.url else None)
    t.p.evaluate("""a => { const k = 'rmx.notes', j = JSON.parse(sessionStorage[k]), d = { pins: [], free: '', imgs: [] }, N = '20200101T000000000-x';
      sessionStorage[k] = JSON.stringify([[5, d], ['x', d], [N + '1.md', null], [N + '2.md', { ...d, pins: [1] }], [N + '3.md', { ...d, pins: [['0', null]] }], [N + '4.md', { ...d, imgs: [null] }], [N + '5.md', { ...d, imgs: 3 }], [N + '6.md', { ...d, pins: 7 }], [N + '7.md', { ...d, imgs: 'abc' }], [N + '8.md', { ...d, pins: [[]] }], [N + '9.md', { ...d, pins: null, free: 'x' }], ['asking-x.md', d], ['asking-y.md', { ...d, at: '' }], ...j]);
      const c = JSON.parse(sessionStorage['rmx.chat.drafts']); sessionStorage['rmx.chat.drafts'] = JSON.stringify([[null, 'x'], [7, 'x'], ['mobile:t:', 'x'], ['codex-pane-w1-p1-term_a', 'x'], ['mobile:t:s', 8], ...c]) }""", a)
    t.leave("reload"); t.to(a); post = t.st(); left = t.p.evaluate("[[...drafts.keys()], [...chatDrafts.keys()]]")
    check("2", "形の崩れた保存が混ざっても、正しい書きかけは戻る", same(pre, post) and len(left[0]) == 1 and len(left[1]) == 1, (left, post))
    t.p.evaluate("""() => { const j = JSON.parse(sessionStorage['rmx.notes']); j[0][1].imgs[0].url = 'http://example.invalid/x.png" onerror="window.__x=1'; sessionStorage['rmx.notes'] = JSON.stringify(j) }"""); t.leave("reload"); t.to(a); t.p.wait_for_timeout(400)
    check("5", "復元する写真は縮めた絵だけ。別の URL は読みに行かない", not ext and not t.p.evaluate("window.__x") and t.p.locator("#fimgs .cpdf").count() == 1, ext)
    t.p.evaluate("sessionStorage['rmx.notes'] = '{}'; sessionStorage['rmx.chat.drafts'] = '{'"); t.leave("reload"); t.to(a); check("2", "保存がまるごと壊れていても起動する", t.st()["name"] == a); t.c.close(); fresh()
def multi(B): # 2 枚のうち 1 枚だけ預け終わった所で離れる
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "写真"); t.pen(); box = []
    t.c.route("**/paste", lambda r: r.continue_() if not box and not box.append(0) else box.append(r))
    with t.p.expect_file_chooser() as fc: t.p.locator("#fattach").tap()
    fc.value.set_files([dict(name=f"{i}.jpg", mimeType="image/jpeg", buffer=JPG) for i in range(2)])
    for _ in range(40):
        if len(box) > 1: break
        t.p.wait_for_timeout(100)
    t.p.wait_for_timeout(300); kept = "data:image/" in (t.p.evaluate("sessionStorage['rmx.notes']") or ""); t.leave("reload"); t.to(a); post = t.st()
    check("1", "2 枚目を預けている間に離れても、1 枚目は残る (離れる前に保存済み)", kept and len(box) > 1 and post["imgs"] == [True], (len(box), post))
    for route in box[1:]: route.abort()
    t.c.close(); fresh()
def codex(B): # Codex の返事
    def cx(text, term, sid):
        n = reply(text, "term_c", sid); f = (H / n).with_suffix(".json"); m = json.loads(f.read_text()); m.update(agent_kind="codex", terminal=term); f.write_text(json.dumps(m)); return n
    for term in (None,): # Codex の記録はいつも端末なし (docs/rebuild/contracts.md の codex-stop.py)
        a, z = cx("A", term, "01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c"), cx("Z", term, "01a1edc0-bb13-7693-b3c6-e47822af640c"); t = T(B); t.open(a)
        keys = t.p.evaluate("([a, z]) => [a, z].map(n => chatDraftKey(all.find(e => e.name === n)))", [a, z]); info("Codex の鍵 terminal =", term, keys)
        t.panel("Codex の字"); t.note(0, "Codex のメモ"); t.leave("reload"); t.to(a); one = t.st(); t.to(z); two = t.st()
        check("4", f"Codex (terminal={term}): 元の会話に戻り、別の会話に出ない", one["ctext"] == "Codex の字" and one["memo"] == ["Codex のメモ"] and not two["ctext"] and not two["free"] and not two["pins"], (one, two)); t.c.close(); fresh()
def clip(B): # 動画と PDF
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "動画"); t.pen()
    for name, mime, data in (("v.webm", "video/webm", CLIP), ("見本.pdf", "application/pdf", b"%PDF-1.4\n%%EOF\n"), ("x.jpg", "image/jpeg", b"not an image")):
        m = t.p.locator("#fimgs .cimg").count()
        with t.p.expect_file_chooser() as fc: t.p.locator("#fattach").tap()
        fc.value.set_files(dict(name=name, mimeType=mime, buffer=data)); t.p.wait_for_function("m => document.querySelectorAll('#fimgs .cimg').length > m", arg=m)
    see = "() => [...document.querySelectorAll('#fimgs .cimg')].map(e => e.querySelector('img') ? 'img ' + (e.querySelector('img').naturalWidth > 0) : e.querySelector('video') ? 'video' : e.innerText.trim())"
    pre = t.p.evaluate(see); t.leave("reload"); t.to(a); t.p.wait_for_timeout(300); post = t.p.evaluate(see)
    check("1", "動画は 1 枚目の絵、PDF は名前、縮小できない写真は『写真』の字で戻る", pre[:2] == post[:2] and post[0] == "img true" and "見本.pdf" in post[1] and "写真" in post[2], (pre, post)); t.c.close(); fresh()
def ex5(B):
    a = reply("A"); t = T(B); t.open(a); t.pick(0); t.note(0, "内緒の字"); t.free("内緒の全体"); t.photo(10); t.pphoto()
    size = t.p.evaluate("[sessionStorage['rmx.notes']?.length ?? 0, sessionStorage['rmx.chat.drafts']?.length ?? 0]"); t.other.clear(); t.leave("reload"); t.to(a); post = t.st(); t.p.wait_for_timeout(2500)
    info("写真 10 枚の保存の字数", size)
    check("5", "写真 10 枚が戻る", post["imgs"] == [True] * 10, post["imgs"])
    check("5", "復元で POST を出さない", not t.other, t.other)
    files = [f for f in Path(state).rglob("*") if f.is_file()]
    check("5", f"server の置き場 ({len(files)} 個) に字が無い", files and not any("内緒" in f.read_text(errors="ignore") for f in files))
    p2 = t.c.new_page(); p2.goto(base); p2.wait_for_function("curName() && document.querySelector('#reply .blk')"); p2.wait_for_timeout(300); new = p2.evaluate(ST); sizes = p2.evaluate("[drafts, chatDrafts, panelImgs].map(m => [...m.values()].filter(d => typeof d === 'string' || d.length || d.pins?.size || d.free || d.imgs?.length).length)"); still_ = t.st()
    check("5", "普通の新しいタブで同じ返事を開いても、行メモ・写真・字のどれも出ず、元のタブには残っている", new["name"] == a and empty(new) and sizes == [0, 0, 0] and same(post, still_, KEYS) and post["pimg"] == [True], (new, sizes)); t.c.close()
    path = next(Path(state, "paste").glob("*")); g = B.new_context(); r = g.request.get(base + "/file", params=dict(p=str(path))); info("未送信の写真の /file", r.status); g.close()
    t = T(B, 1400, 900, PC); t.p.goto(base); t.ready(a); t.p.locator("#reply .choice").first.click(); t.p.wait_for_timeout(200); pins = t.st()["pins"]; ks = t.p.evaluate("Object.keys(sessionStorage)")
    t.p.reload(); t.ready(a); check("5", "PC は保存せず、再読み込みで今までどおり消える", pins == 1 and "rmx.notes" not in ks and "rmx.chat.drafts" not in ks and "rmx.chat.imgs" not in ks and not t.st()["pins"], (pins, ks)); t.c.close(); fresh()
def back(B):
    for w, h, tag in ((360, 860, "1列"), (821, 900, "2列")):
        ref = None
        for how in (None, "reload", "reopen"):
            a = reply("A"); t = T(B, w, h); t.open(a); t.note(0, ""); t.note(1, "")
            if how: t.leave(how); t.to(a)
            L = t.p.evaluate("[history.state?.rmv ?? 0, backDepth(), history.length]"); seq = []
            for _ in range(5):
                if t.out(): break
                t.back(); t.p.wait_for_load_state(); t.p.wait_for_timeout(400); seq.append("外" if t.out() else t.p.evaluate("drafts.get(curName())?.pins.size ?? 0"))
            info(tag, how or "そのまま", "印・深さ・履歴", L, "戻る →", seq); t.c.close(); fresh(); ref = ref or seq
            if how: check("5", f"{tag} {how}: 復元した後の戻るの回数が、書いた直後と同じ", seq == ref, (ref, seq))
    a = reply("A"); t = T(B); t.p.add_init_script("addEventListener('pageshow', e => { window.__ps = e.persisted })"); t.open(a); t.leave("forward"); info("帰った時 persisted =", t.p.evaluate("window.__ps")); t.c.close(); fresh()
def gone_(s): return not (s["pins"] or s["nimg"] or s["memo"] or s["on"])
KEYS = ("on", "memo", "free", "ctext", "imgs", "pins", "pimg")
def empty(s, keys=("pins", "nimg", "memo", "free", "ctext", "pimg")): return not any(s[k] for k in keys)
R1, R2 = "1\\. 最初の依頼の段落\n\n2\\. 二つ目", "1\\. 次の依頼の段落\n\n2\\. 二つ目"
N = "asking-term_n.md"
def fill(t): t.note(0, "仮の行のメモ"); t.free("仮の行の全体"); t.photo(); t.pphoto(); return t.st()
def askrow(B): # 返事の前の依頼の行。行メモと写真は保存せず、会話の字とパネルの写真は残す (2026-12-20 本人決定 A)
    OWN = ("ctext", "pimg"); gone = lambda s: not s["pins"] and not s["nimg"] and not s["memo"] and not s["on"]
    for w, h, tag in ((360, 860, "1列"), (821, 900, "2列")):
        for how in ("reload", "reopen", "forward"):
            z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, w, h); t.open(N); pre = fill(t); raw = store(t); t.shot(f"ask-{tag}-{how}-before"); t.leave(how); t.to(N); post = t.st(); t.pen(); t.shot(f"ask-{tag}-{how}-after")
            check("2" if how == "reload" else "1", f"依頼の行 {tag} {how}: 行メモと写真は保存にも無く戻らず、全体メモ・パネルの字と写真は戻る", pre["pins"] == 1 and pre["imgs"] == [True] and "行のメモ" not in raw and N not in raw and gone(post) and pre["pimg"] == [True] and same(pre, post, OWN), (pre, post)); t.note(0, ""); again = t.st(); check("2", f"依頼の行 {tag} {how}: 戻った字は、行メモを開くと全体メモ欄にも出る", again["free"] == pre["free"] == "仮の行の全体", again); t.c.close(); fresh()
    # 前の版が残した・手で入れた保存に依頼の行があっても出さない
    z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N)
    t.p.evaluate("n => sessionStorage.setItem('rmx.notes', JSON.stringify([[n, { pins: [['0', { pick: '', comment: '古い行メモ' }]], free: '', imgs: [{ path: '/x.jpg', url: 'data:image/png;base64,AAAA' }], at: rowAt(cur) }]]))", N)
    t.leave("reload"); t.to(N); post = t.st(); check("4", "依頼の行: 保存に残っていた行メモ・写真も復元しない", gone(post) and t.p.evaluate("drafts.get(curName())?.pins.size ?? 0") == 0, post); t.c.close(); fresh()
    # 離れている間に依頼が替わる
    for tag, sid, text, step, conv in (("同じ会話の次の依頼", "s1", R2, 1, True), ("同じ文の別の依頼", "s1", R1, 1, True), ("同じ秒・同じ文の別の依頼", "s1", R1, 0, True), ("/clear の後の同じ文の依頼", "s2", R1, 1, False), ("/clear の後の同じ秒・同じ文の依頼", "s2", R1, 0, False)):
        z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); pre = fill(t); t.p.goto(base + "/history"); ask("term_n", sid, text, step); t.p.goto(base); t.ready(); t.to(N); post = t.st()
        check("4", f"依頼の行 離れている間に{tag}: 行メモと写真は出ず、会話の字とパネルの写真は{'残る' if conv else '出ない'}", pre["pins"] == 1 and gone(post) and (same(pre, post, OWN) if conv else empty(post)), (pre, post)); t.c.close(); fresh()
    # 行を開いたまま依頼が替わる。描き直しを待つ間、欄に触っている時もある
    for tag, sid, text, step, conv in (("同じ会話の次の依頼", "s1", R2, 1, True), ("同じ会話の同じ文の依頼", "s1", R1, 1, True), ("同じ会話の同じ秒の別の文の依頼", "s1", R2, 0, True), ("/clear の後の依頼", "s2", R2, 1, False), ("/clear の後の同じ秒・同じ文の依頼", "s2", R1, 0, False)):
        for where in ("触っていない", "行メモに入力中", "全体メモに入力中", "パネルに入力中") if step else ("触っていない",):
            ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); pre = fill(t); t.blur()
            if where == "行メモに入力中": t.pen(); t.p.locator(PIN + " >> visible=true").first.tap()
            if where == "全体メモに入力中": t.pen(); t.p.locator("#free").tap()
            if where == "パネルに入力中": t.p.locator("#ctext").tap()
            was = t.p.evaluate("shownAsk"); ask("term_n", sid, text, step)
            try: t.p.wait_for_function("was => shownAsk !== was", arg=was, timeout=8000)
            except Exception: pass # 替わったと気づかない時は、下の確かめで落とす
            t.p.wait_for_timeout(2500); live = t.st(); body = t.p.locator("#reply").inner_text()
            check("4", f"依頼の行 開いたまま{tag} ({where}): 本文が新しくなり、行メモと写真は消え、会話の字とパネルの写真は{'残る' if conv else '出ない'}", pre["pins"] == 1 and text.split("の段落")[0][4:] in body and gone(live) and (same(pre, live, OWN) if conv else empty(live)), (pre, live, body))
            if where == "触っていない": t.note(0, ""); t.pick(0) if t.p.locator("#reply .choice").count() else None; t.tap("#send") if t.p.locator("#send").is_visible() else None; t.p.wait_for_timeout(400); check("4", f"依頼の行 開いたまま{tag}: 次に送る物に、前の依頼の行メモと写真が入らない", not any("行のメモ" in x["text"] or x["images"] for x in t.sent), t.sent)
            t.c.close(); fresh()
    # 変換の途中で次の依頼へ替わる
    if br == "chromium":
        for q in ("#free", "#ctext"):
            ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); t.note(0, "仮の行のメモ"); t.blur(); t.pen() if q == "#free" else t.open_panel(); t.p.locator(q).tap(); t.c.new_cdp_session(t.p).send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4)); was = t.p.evaluate("shownAsk")
            ask("term_n", "s1", R2); t.p.wait_for_function("was => shownAsk !== was", arg=was); t.p.wait_for_timeout(2500); live = t.st(); on = t.p.evaluate("q => document.activeElement === document.querySelector(q)", q); t.leave("reload"); t.to(N); t.note(0, ""); post = t.st(); info(q, "の変換中に次の依頼 → 焦点が残る =", on)
            check("4", f"依頼の行: {q} の変換中に次の依頼へ替わっても、変換中の字は 1 回だけ残る", live["pins"] == 0 and live["ctext"] == post["ctext"] == "へんかん" and post["free"] == "へんかん", (live, post)); t.c.close(); fresh()
    # 起動した直後 (待機中) の行が、最初の依頼に替わる
    z = reply("Z", "term_z", "sz"); wait = rec("term_n", "s1", ""); wait["waiting"] = True; (P / "term_n.json").write_text(json.dumps(wait)); t = T(B, 821, 900); t.p.goto(base + "/history"); t.p.goto(base); t.p.wait_for_function("n => all.some(e => e.name === n)", arg=N); t.to(N); first = t.p.locator("#reply").inner_text()
    ask("term_n", "s1", R1); t.p.wait_for_function("document.getElementById('reply').innerText.includes('最初の依頼')"); t.note(0, "書ける"); check("4", "依頼の行: 待機中の行が開け、最初の依頼が来たら本文が替わって行メモを書ける", "待機中" in first and t.st()["memo"] == ["書ける"], first); t.c.close(); fresh()
    # 別の返事にいる間に次の依頼が来る → 戻った時
    z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); fill(t); t.to(z); other = t.st(); t.to(N); again = t.st(); t.to(z); t.blur(); ask("term_n", "s1", R2); t.wait_ask("次の依頼"); t.to(N); live = t.st()
    check("4", "依頼の行: 別の会話には出ず、同じ依頼へ戻ると今までどおり残っている", empty(other) and again["pins"] == 1 and again["nimg"] == 1, (other, again))
    check("4", "依頼の行: 別の返事にいる間に次の依頼に替わった行には、戻っても行メモと写真が出ない", gone(live) and live["free"], live); t.c.close(); fresh()
    # 一覧を取った後、行を開く前に依頼が替わる
    for tag, sid in (("同じ会話の次の依頼", "s1"), ("/clear の後", "s2")):
        z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); fill(t); t.to(z); t.blur(); keep = []
        def old(r):
            if r.request.resource_type != "fetch": return r.continue_()
            if not keep: keep.append(r.fetch())
            r.fulfill(response=keep[0])
        t.c.route(lambda u: u == base + "/history", old); t.p.wait_for_timeout(2500); ask("term_n", sid, R2); t.p.evaluate("n => { following = false; showIdx(list.findIndex(e => e.name === n)).catch(() => {}) }", N); t.p.wait_for_timeout(2500); body = t.p.locator("#reply").inner_text(); live = t.st()
        check("4", f"依頼の行: 一覧を取った後に依頼が替わった行 ({tag}) を開いても、新しい本文に前の行メモが付かない", bool(keep) and not ("次の依頼" in body and live["pins"]), (body, live))
        t.c.unroute_all(); t.c.route("**/send", t._send); t.wait_ask("次の依頼"); t.p.wait_for_timeout(2500); t.to(N); body = t.p.locator("#reply").inner_text(); post = t.st()
        check("4", f"依頼の行: その行は、次の一覧で新しい依頼 ({tag}) として開ける", "次の依頼" in body and gone(post), (body, post)); t.c.close(); fresh()
    # 返事が来る
    z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); fill(t); t.p.goto(base + "/history"); r = reply("返事", "term_n", "s1"); t.p.goto(base); t.ready(); t.to(r); post = t.st()
    check("4", "依頼の行: 返事が来たら、その返事に行メモは出ず、同じ会話の字とパネルの写真は残る", gone(post) and post["ctext"] == "仮の行の全体" and post["pimg"] == [True], post); t.c.close(); fresh()
    # 消した・送った・応答待ち
    ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); fill(t); t.pen(); t.p.locator("#free").fill(""); t.p.locator("#cimgs button").first.evaluate("b => b.click()"); t.leave("reload"); t.to(N); post = t.st()
    check("3", "依頼の行: 消した字・外したパネルの写真は戻らない", empty(post), post); t.c.close(); fresh()
    ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); t.note(0, "送る"); t.free("送る全体"); t.photo(); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); live = t.st(); t.leave("reload"); t.to(N); post = t.st()
    check("3", "依頼の行: 行メモ・写真・全体メモを送れ、送った物は残らず戻らない", len(t.sent) == 1 and len(t.sent[0]["images"]) == 1 and "送る全体" in t.sent[0]["text"] and empty(live) and empty(post), (t.sent, live, post)); t.c.close(); fresh()
    ask("term_n", "s1", R1); t = T(B, 821, 900); t.open(N); t.note(0, "待つ"); t.free("待つ全体"); hold_send(t, "#send"); t.leave("reopen"); t.to(N); t.p.wait_for_timeout(2500); post = t.st()
    check("3", "依頼の行: 応答待ちで外へ出ると全体メモが残り、送り直さない", len(t.sent) == 1 and gone(post) and post["ctext"] == "待つ全体", (len(t.sent), post))
    t.held.abort(); t.c.close(); fresh()
    # 会話 ID の無い依頼の行 (依頼文に : と改行)
    z = reply("Z", "term_z", "sz"); ask("term_n", None, "1\\. 最初: 依頼\n\n2\\. 二つ目: 終わり:"); t = T(B, 821, 900); t.open(N); pre = fill(t); t.leave("reload"); t.to(N); post = t.st(); t.p.goto(base + "/history"); ask("term_n", None, R2); t.p.goto(base); t.ready(); t.to(N); nxt = t.st()
    check("2", "依頼の行 会話 ID 無し: 行メモと写真は戻らず、字とパネルの写真はその依頼の間だけ戻る", pre["pins"] == 1 and pre["pimg"] == [True] and pre["ctext"] and gone(post) and same(pre, post, OWN), (pre, post))
    check("4", "依頼の行 会話 ID 無し: 次の依頼には何も出ない", empty(nxt), nxt); t.c.close(); fresh()
def panel(B): # ① パネル入力欄の写真
    for w, h, tag in ((360, 860, "1列"), (821, 900, "2列")):
        for how in ("reload", "reopen", "forward"):
            a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, w, h); t.open(a); t.panel("写真につける字"); t.pphoto(2); pre = t.st(); t.shot(f"panel-{tag}-{how}-before"); t.leave(how); t.to(a); t.open_panel(); post = t.st(); t.shot(f"panel-{tag}-{how}-after"); t.to(z); other = t.st(); t.open_panel(); t.shot(f"panel-{tag}-{how}-other")
            check("2" if how == "reload" else "1", f"①パネルの写真 {tag} {how}: 2 枚と字が戻る", pre["pimg"] == [True, True] and same(pre, post, KEYS), (pre, post))
            check("4", f"①パネルの写真 {tag} {how}: 別の会話に出ない", empty(other), other); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.pphoto(); t.to(z); other = t.st(); t.open_panel(); t.panel("Z へ"); t.tap("#csend"); t.p.wait_for_function("!chatBusy"); t.to(a); back_ = t.st()
    check("4", "①パネルの写真: 再読み込みの前も、別の会話に出ず、そこから送っても付かず、元の会話に残る", not other["pimg"] and t.sent[0]["images"] == [] and back_["pimg"] == [True], (other, t.sent, back_))
    t.blur(); ask("term_a", "sa", R2); t.p.wait_for_function("all.some(e => e.next || e.asking?.prompt)"); r = reply("同じ会話の次の返事"); t.p.wait_for_function("n => list.some(e => e.name === n)", arg=r); t.to(r); live = t.st(); t.leave("reload"); t.to(r); post = t.st()
    check("2", "①パネルの写真: 同じ会話の次の返事でも残る", live["pimg"] == post["pimg"] == [True], (live, post))
    t.blur(); ask("term_a", "sb", R1); t.wait_ask("最初の依頼"); t.to("asking-term_a.md"); live = t.st(); t.leave("reload"); t.to("asking-term_a.md"); post = t.st()
    check("4", "①パネルの写真: /clear の後の依頼の行に、開いたままでも再読み込みの後でも出ない", empty(live) and empty(post), (live, post)); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.p.evaluate("pickChip('term_z')"); t.p.wait_for_function("chatTo()?.session === 'term_z'"); t.p.wait_for_timeout(300); t.pphoto(); t.p.evaluate("pickChip('')"); t.p.wait_for_timeout(300); t.to(a); one = t.st(); t.leave("reload"); t.to(a); two = t.st(); t.to(z); three = t.st()
    check("4", "①パネルの写真: 固定した送り先の会話に付き、表示中だった返事には付かない", not one["pimg"] and not two["pimg"] and three["pimg"] == [True], (one, two, three)); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.open_panel(); box = []; t.c.route("**/paste", lambda r: box.append(r))
    with t.p.expect_file_chooser() as fc: t.p.locator("#cattach").tap()
    fc.value.set_files(dict(name="p.jpg", mimeType="image/jpeg", buffer=JPG)); t.p.wait_for_timeout(300); t.to(z); box[0].continue_(); t.p.wait_for_timeout(1200); other = t.st(); t.to(a); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("4", "①パネルの写真: 預けている間に別の会話へ移っても、選んだ時の会話に付く", not other["pimg"] and live["pimg"] == post["pimg"] == [True], (other, live, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.pphoto(2); t.p.locator("#cimgs button").first.tap(); pre = t.st(); t.leave("reload"); t.to(a); post = t.st(); t.p.locator("#cimgs button").first.tap(); t.leave("reload"); t.to(a); none = t.st()
    check("3", "①パネルの写真: 外した写真は戻らない", pre["pimg"] == post["pimg"] == [True] and not none["pimg"], (pre, post, none))
    t.pphoto(); t.tap("#csend"); t.p.wait_for_function("!chatBusy"); live = t.st(); t.leave("reload"); t.to(a); t.p.wait_for_timeout(2500); post = t.st()
    check("3", "①パネルの写真: 送った写真は戻らず、送り直さない", len(t.sent) == 1 and len(t.sent[0]["images"]) == 1 and t.sent[0]["name"] == a and not live["pimg"] and not post["pimg"], (t.sent, live, post))
    t.pphoto(); t.hold = True; t.tap("#csend"); t.p.wait_for_timeout(200); t.hold = False; t.leave("reopen"); t.to(a); t.p.wait_for_timeout(2500); post = t.st()
    check("3", "①パネルの写真: 応答待ちで外へ出ると残り、送り直さない", len(t.sent) == 2 and post["pimg"] == [True], (len(t.sent), post))
    t.held.abort(); t.c.close(); fresh()
    a = reply("A"); t = T(B); t.open(a); t.pphoto(); t.note(0, "まとめて"); t.open_panel(); t.tap("#csend"); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "①パネルの写真: 1 列で行メモとまとめて送った後も戻らない", len(t.sent) == 1 and len(t.sent[0]["images"]) == 1 and empty(post), (t.sent, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.pphoto(); t.p.evaluate("() => { const f = Storage.prototype.setItem; Storage.prototype.setItem = function (k, v) { if (k === 'rmx.chat.imgs') throw new DOMException('full', 'QuotaExceededError'); return f.call(this, k, v) } }"); t.tap("#csend"); t.p.wait_for_function("!chatBusy"); t.leave("reload"); t.to(a); post = t.st()
    check("3", "①パネルの写真: 保存の書き込みだけ失敗しても、送った写真が戻らない", len(t.sent) == 1 and not post["pimg"], post)
    t.pphoto(); t.p.evaluate("() => { const j = JSON.parse(sessionStorage['rmx.chat.imgs']); sessionStorage['rmx.chat.imgs'] = JSON.stringify([[null, []], ['mobile:t:', j[0][1]], ['mobile:t:x', 3], ['mobile:t:y', [null]], ['mobile:t:w', ''], ['mobile:t:z', [{ path: 1, url: 'x' }]], ...j]) }"); t.leave("reload"); t.to(a); post = t.st()
    check("2", "①パネルの写真: 形の崩れた保存が混ざっても、正しい写真は戻る", post["pimg"] == [True] and t.p.evaluate("panelImgs.size") == 1, post); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 1400, 900, PC); t.p.goto(base); t.ready(a)
    with t.p.expect_file_chooser() as fc: t.p.locator("#cattach").click()
    fc.value.set_files(dict(name="p.jpg", mimeType="image/jpeg", buffer=JPG)); t.p.wait_for_function("document.querySelectorAll('#cimgs .cimg').length === 1"); blob = t.p.evaluate("document.querySelector('#cimgs img').src.startsWith('blob:')"); t.to(z); moved = t.st(); t.to(a); back = t.st(); ks = t.p.evaluate("Object.keys(sessionStorage)"); t.p.reload(); t.ready(a); post = t.st()
    check("5", "①パネルの写真: PC は会話を移ると付いて来ず、戻ると出る (保存せず・再読み込みで消える)", blob and not moved["pimg"] and back["pimg"] == [True] and "rmx.chat.imgs" not in ks and not post["pimg"], (blob, moved, back, ks, post)); t.c.close(); fresh()
def oldrec(B): # ③ 会話 ID の無い古い記録
    for term, w, h, tag in (("term_a", 360, 860, "1列"), ("term_a", 821, 900, "2列"), (None, 821, 900, "端末の記録も無い")):
        for how in ("reload", "reopen"):
            a, b_, z, new = reply("同じ文", term, None), reply("同じ文", term, None), reply("Z", "term_z", None), reply("新しい記録", "term_a", "sn"); t = T(B, w, h); t.open(a); t.note(0, "古い行"); t.free("古い全体"); t.photo(); pre = t.st(); live = []
            for n in (b_, z, new): t.to(n); live.append(t.st())
            t.to(a); again = t.st(); t.leave(how); t.to(a); post = t.st(); t.pen(); t.shot(f"old-{tag}-{how}-after"); rest = []
            for n in (b_, z, new): t.to(n); rest.append(t.st())
            check("2" if how == "reload" else "1", f"③古い記録 {tag} {how}: 全体メモ・行メモ・写真が戻る", pre["free"] == "古い全体" and same(pre, again, KEYS) and same(pre, post, KEYS), (pre, again, post))
            check("4", f"③古い記録 {tag} {how}: 同じ端末・同じ文の別の古い記録、別の端末、新しい会話に出ない (再読み込みの前も後も)", all(empty(x) for x in live + rest), (live, rest)); t.c.close(); fresh()
    a, b_ = reply("A", "term_a", None), reply("B", "term_a", None); t = T(B, 821, 900); t.open(a); t.panel("古いパネル"); t.pphoto(); pre = t.st(); t.leave("reload"); t.to(a); post = t.st(); t.to(b_); other = t.st()
    check("2", "③古い記録: パネルの字と写真も戻り、別の古い記録に出ない", pre["ctext"] == "古いパネル" and same(pre, post, KEYS) and empty(other), (pre, post, other))
    t.to(a); t.p.locator("#ctext").fill(""); t.p.locator("#cimgs button").first.tap(); t.leave("reload"); t.to(a); post = t.st(); check("3", "③古い記録: 消した字・外した写真は戻らない", empty(post), post)
    t.note(0, "送る"); t.free("送る全体"); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.leave("reload"); t.to(a); post = t.st(); check("3", "③古い記録: 送った物は戻らない", len(t.sent) == 1 and empty(post), (t.sent, post))
    t.note(0, "行"); t.free("記録が消える"); t.blur(); (H / a).with_suffix(".json").rename(Path(state, a + ".json")); (H / a).rename(Path(state, a)); t.leave("reload"); t.to(b_); post = t.st(); check("4", "③古い記録: 記録が消えたら出ない", empty(post) and t.p.evaluate("n => !all.some(e => e.name === n)", a), post); t.c.close(); fresh()
    a = reply("A", None, None); t = T(B, 821, 900); t.open(a); t.note(0, "行"); t.free("字だけ"); t.leave("reload"); t.to(a); one = t.st(); t.pen(); t.p.locator("#free").fill(""); t.leave("reload"); t.to(a); two = t.st()
    check("2", "③古い記録 端末の記録も無い: 全体メモを打った直後の再読み込みで戻る", one["free"] == "字だけ", one); check("3", "③古い記録 端末の記録も無い: 全体メモを消した直後の再読み込みで戻らない", not two["free"], two); t.c.close(); fresh()
    a, b_ = reply("A", "term_a", None), reply("B", "term_a", None); t = T(B); t.open(a); t.pphoto(); t.to(b_); t.note(0, "B の行"); t.open_panel(); t.tap("#csend"); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.p.wait_for_timeout(600); t.panel("B の字"); t.tap("#csend"); t.p.wait_for_function("!chatBusy"); t.to(a); t.open_panel(); back_ = t.st()
    check("4", "③古い記録: 同じ端末の別の記録から送っても (行メモとまとめて・字だけ)、この記録のパネルの写真は付かず、残る", len(t.sent) == 2 and all(x["images"] == [] and x["name"] == b_ for x in t.sent) and back_["pimg"] == [True], (t.sent, back_)); t.c.close(); fresh()
def peer(B): # 会話 ID を持たない汎用の相手 (設定の peers)。session が会話そのもの
    def pr(text, chat):
        i = str(time.time_ns()); n = reply(text, None, None, peer=dict(name="desk", chat=chat, id=i), cwd=None); m = n.replace("-nosess", f"-peer.desk.{i}-bot")
        for x in (n[:-3] + ".json", n): (H / x).rename(H / (m[:-3] + x[len(n) - 3:]))
        return m
    a, z = pr("A", "c1"), pr("Z", "c2"); t = T(B, 821, 900); t.open(a); t.panel("相手への字"); t.blur(); r = pr("A の次", "c1"); t.p.wait_for_function("n => all.some(e => e.name === n)", arg=r); t.to(r); live = t.st(); t.leave("reload"); t.to(r); post = t.st(); t.to(z); other = t.st()
    check("2", "汎用の相手: 同じ会話の次の返事でも字が残り (今のまま)、再読み込みで戻り、別の会話に出ない", live["ctext"] == post["ctext"] == "相手への字" and empty(other), (live, post, other)); t.c.close(); fresh()

def hold_send(t, q): t.hold = True; t.tap(q); t.p.wait_for_timeout(250); t.hold = False
def done(t, **kw): t.held.fulfill(**(kw or dict(json={}))); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.p.wait_for_timeout(250)
TYPE = """([q, at, text]) => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent) ?? document.querySelector(q); e.focus(); e.setSelectionRange(at, at) }"""
PIN = "#reply .pin textarea, #pins .pin textarea, #margin .pin textarea"
def add(t, q, at, text): t.p.evaluate(TYPE, [q, at, text]); t.p.keyboard.insert_text(text)
def store(t): return t.p.evaluate("JSON.stringify({ ...sessionStorage })")
def remain(B): # 例 3: 成功を確かめた後は、足した分だけが残る
    for w, h, tag, btn in ((360, 860, "1列", "#csend"), (821, 900, "2列", "#send")):
        for move in (False, True):
            a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, w, h); t.open(a); t.note(0, "赤を青に"); t.photo()
            if w < 800: t.pphoto()
            t.free("全体を送る"); t.blur()
            if w < 800: t.open_panel()
            hold_send(t, btn)
            if w < 800: t.p.evaluate("document.body.classList.contains('chat-closed') || rmvScreen({ type: 'back-chat' })")
            add(t, PIN, 0, "前"); add(t, PIN, 3, "中"); add(t, PIN, 6, "後"); t.pen(); add(t, "#free", 5, "足す"); t.photo(); t.note(1, "新しい行"); t.blur(); mid = t.st()
            if move: t.to(z)
            done(t)
            if move: t.to(a)
            live, raw = t.st(), store(t); t.leave("reload"); t.to(a); post = t.st()
            good = lambda s: sorted(s["memo"]) == sorted(["前中後", "新しい行"]) and s["pins"] == 2 and s["free"] == s["ctext"] == "足す" and s["nimg"] == 1 and s["imgs"] == [True] and not s["pimg"]
            check("3", f"{tag}{' 別の返事にいる間に応答' if move else ''}: 成功の後は足した字・行メモ・写真だけが残り、送った分は画面にも保存にも無い", len(t.sent) == 1 and "前赤を中青に後" in mid["memo"] and good(live) and good(post) and not any(x in raw for x in ("赤を青に", "全体を送る")), (t.sent, mid, live, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "ああ"); t.pick(0); hold_send(t, "#send"); add(t, PIN, 0, "あい"); t.p.keyboard.press("ArrowRight"); t.p.keyboard.press("Backspace"); t.p.locator("#reply .choice").nth(1).tap(); t.p.wait_for_timeout(150); mid = t.st(); done(t); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("3", "同じ字が並ぶ所に足し、送った字を 1 つ消しても、足した字だけが残る。選び直した答えは残る", "あいあ" in mid["memo"] and live["memo"] == post["memo"] == ["あい"] and len(live["on"]) == 1 and live["on"] == post["on"] == mid["on"], (mid, live, post)); t.c.close(); fresh()
    for tag, kw in (("断られた", dict(status=502, body="だめ")), ("通信が切れた", None)):
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "送る"); t.free("全体"); t.photo(); hold_send(t, "#send"); add(t, PIN, 2, "足す"); t.blur(); mid = t.st()
        if kw: done(t, **kw)
        else: t.held.abort(); t.p.wait_for_function("!sendingNotes.size")
        live = t.st(); t.leave("reload"); t.to(a); t.p.wait_for_timeout(2500); post = t.st()
        check("3", f"送信が{tag}時は、送った分も足した分も残り、送り直さない", len(t.sent) == 1 and mid["memo"] == ["送る足す"] and same(mid, live, KEYS) and same(mid, post, KEYS), (mid, live, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "送る"); hold_send(t, "#send"); add(t, PIN, 2, "足す"); t.blur(); mid = t.st(); t.leave("reopen"); t.to(a); t.p.wait_for_timeout(2500); post = t.st()
    check("3", "成功を見る前に外へ出た時は、全部残り、送り直さない", len(t.sent) == 1 and post["memo"] == ["送る足す"], (mid, post))
    t.held.abort(); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.open_panel(); t.panel("パネルを送る"); hold_send(t, "#csend"); t.p.evaluate("() => { const f = document.getElementById('free'); f.value += 'と足す'; f.dispatchEvent(new Event('input', { bubbles: true })) }"); done(t); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("3", "パネルから送った時も、足した字だけが残る", live["ctext"] == post["ctext"] == "と足す", (live, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "送る"); hold_send(t, "#send"); box = []; t.c.route("**/paste", lambda r: box.append(r)); t.pen()
    k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]")
    with t.p.expect_file_chooser() as fc: t.p.locator("[data-pa]:visible").first.tap()
    fc.value.set_files(dict(name="a.jpg", mimeType="image/jpeg", buffer=JPG)); t.p.wait_for_timeout(300); done(t); box[0].continue_(); t.p.wait_for_function("document.querySelectorAll('#fimgs .cimg').length === 1"); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("3", "応答の時にまだ預けている途中の写真は残り、送った字は残らない", live["nimg"] == post["nimg"] == 1 and post["pins"] == 1 and not live["memo"] and not post["memo"], (live, post)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "サイドへ"); t.photo(); box = []; t.c.route("**/side/ask", lambda r: box.append(r)); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { askSide(k) }", k); t.p.wait_for_timeout(300)
    add(t, PIN, 4, "足す"); t.blur(); box[0].fulfill(json=dict(n=1, made="x", parent="sa", state="ok")); t.p.wait_for_timeout(700); t.leave("reload"); t.to(a); post = t.st()
    check("3", "サイドチャットへ送った行メモも、足した字だけが残る (全体の写真は送っていないので残る)", post["memo"] == ["足す"] and post["nimg"] == 1, post); t.c.close(); fresh()
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.note(0, "送る行"); hold_send(t, "#send"); add(t, PIN, 3, "足す"); t.blur(); t.to(z); t.held.fulfill(json={}); t.p.wait_for_function("!sendingNotes.size"); raw = store(t); t.p.reload(); t.ready(); t.to(a); post = t.st()
    check("3", "別の返事にいる間に成功し、すぐ再読み込みしても、送った行メモは戻らない", "送る行" not in raw and post["memo"] == ["足す"], (raw[:200], post)); t.c.close(); fresh()
    a1, a2 = reply("A1"), reply("A2"); t = T(B, 821, 900); t.open(a1); t.note(0, "A1 の行"); t.free("会話の字"); t.blur(); t.to(a2); t.note(0, "A2 の行"); t.blur(); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(200); raw = store(t)
    check("3", "送った会話の字は、同じ会話の別の返事の保存にも残らない", "会話の字" in t.sent[0]["text"] and "会話の字" not in raw and "A1 の行" in raw, (t.sent, raw[:300])); t.c.close(); fresh()
    if br == "chromium":
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "送る"); hold_send(t, "#send"); t.p.evaluate(TYPE, [PIN, 2, ""])
        s = t.c.new_cdp_session(t.p); s.send("Input.imeSetComposition", dict(text="へんかん", selectionStart=4, selectionEnd=4)); t.p.wait_for_timeout(150); mid = t.st(); done(t); s.send("Input.imeSetComposition", dict(text="へんかんご", selectionStart=5, selectionEnd=5)); t.p.wait_for_timeout(150); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
        check("3", "日本語の変換中に成功が来ても、変換中の字だけが 1 回残る (同じ変換を続けようとしても二重にならない)", mid["memo"] == ["送るへんかん"] and live["memo"] == post["memo"] == ["へんかん"], (mid, live, post)); t.c.close(); fresh()
SET = "([q, v]) => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent) ?? document.querySelector(q); e.value = v; e.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertReplacementText' })) }"
def ime_swap(t, q, v, whole): # 変換の道で、欄の字を 1 回で丸ごと置き換える (前の字は変換の対象になる)
    t.p.evaluate(TYPE, [q, len(whole), ""]); s = t.c.new_cdp_session(t.p); s.send("Input.imeSetComposition", dict(text=v, selectionStart=len(v), selectionEnd=len(v), replacementStart=0, replacementEnd=len(whole)))
    return s
def twoplace(B):
    sent = "赤い車を買う"
    # 名前・待つ間の 1 回の入力の後の字・送った字を抜いた後に残るべき字
    cases = (("前と後ろに足す", "前赤い車を買う後", "前後"), ("途中の 2 か所に足す", "赤い🚗車を今買う", "🚗今"), ("前を書き換え後ろに足す", "青い車を買うね", "青ね"), ("1 か所を消し 1 か所に足す", "赤車を買うよ", "よ"), ("3 か所", "前赤い中車を買う後", "前中後"), ("ほとんど違う文への書き直しは全部残す", "明日は車で海へ行く", "明日は車で海へ行く"))
    for tag, v, want in cases:
        for where in ("行メモ", "全体メモ", "パネル", "サイドチャットへ送った行メモ"):
            a = reply("A"); t = T(B, 821, 900); t.open(a); box = []
            q = PIN if "行メモ" in where else "#free"
            if where == "パネル": t.note(0, "印"); t.panel(sent); hold_send(t, "#csend"); t.pen()
            elif where == "全体メモ": t.note(0, "印"); t.free(sent); hold_send(t, "#send")
            elif where == "行メモ": t.note(0, sent); hold_send(t, "#send")
            else: t.note(0, sent); t.c.route("**/side/ask", lambda r: box.append(r)); k = t.p.evaluate("[...drafts.get(curName()).pins.keys()][0]"); t.p.evaluate("k => { askSide(k) }", k); t.p.wait_for_timeout(300)
            t.p.evaluate(SET, [q, v]); mid = t.st(); t.blur()
            if box: box[0].fulfill(json=dict(n=1, made="x", parent="sa", state="ok")); t.p.wait_for_timeout(700)
            else: done(t)
            live = t.st(); raw = store(t); t.leave("reload"); t.to(a); post = t.st(); got = [s["memo"][0] if "行メモ" in where and s["memo"] else "" if "行メモ" in where else s["free"] or s["ctext"] for s in (mid, live, post)]
            check("3", f"1 回の入力で離れた所が変わる ({tag}・{where}): 送った字は残らず、足した字だけが残る", got == [v, want, want] and (v == want or sent not in raw), got); t.c.close(); fresh()
    if br == "chromium": # 本物の変換の道
        for tag, v, want, fix in [(*c, fix) for c in cases for fix in (False, True)]: # fix = 応答の前に変換を確定する
            a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, sent); hold_send(t, "#send"); n = t.p.evaluate("() => { window.__n = 0; document.addEventListener('input', () => window.__n++) }"); s = ime_swap(t, PIN, v, sent); s.send("Input.insertText", dict(text=v)) if fix else None; t.p.wait_for_timeout(100); k = t.p.evaluate("window.__n"); mid = t.st(); done(t); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
            check("3", f"日本語の変換で離れた所が変わる ({tag}・{'確定してから' if fix else '変換中に'}応答・input {k} 回): 足した字だけが残る", mid["memo"] == [v] and live["memo"] == post["memo"] == [want], (k, mid["memo"], live["memo"], post["memo"])); t.c.close(); fresh()
    # 全部選んで書き直した文は、送った文と同じ字があっても 1 字も欠けない
    for tag, was, v, ime in [(*c, ime) for c in (("同じ字が多い文", sent, "青い車を買う"), ("同じ文", sent, sent), ("短い文", "はい", "い")) for ime in ((False, True) if br == "chromium" else (False,))]: # Firefox の insert_text は、それだけで変換の道を通る
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, was); hold_send(t, "#send"); t.p.evaluate("q => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent); e.focus(); e.select() }", PIN); t.p.wait_for_timeout(100)
        if ime: tag += "・変換 1 回"; s = t.c.new_cdp_session(t.p); s.send("Input.imeSetComposition", dict(text=v, selectionStart=len(v), selectionEnd=len(v))); s.send("Input.insertText", dict(text=v))
        else: t.p.keyboard.insert_text(v)
        done(t); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
        check("3", f"待つ間に全部選んで打ち直した字 ({tag}) は、1 字も欠けずに残る", live["memo"] == post["memo"] == [v], (live["memo"], post["memo"])); t.c.close(); fresh()
    if br == "chromium":
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, sent); hold_send(t, "#send"); t.p.evaluate("q => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent); e.focus(); e.select() }", PIN); s = t.c.new_cdp_session(t.p)
        for x in ("あ", "あか", "あかい", "赤い車"): s.send("Input.imeSetComposition", dict(text=x, selectionStart=len(x), selectionEnd=len(x))); t.p.wait_for_timeout(40)
        s.send("Input.insertText", dict(text="赤い車")); mid = t.st(); done(t); live = t.st()
        check("3", "待つ間に全部選んで日本語の変換で打ち直した字は、1 字も欠けずに残る", mid["memo"] == live["memo"] == ["赤い車"], (mid["memo"], live["memo"])); t.c.close(); fresh()
    # 送った字を消してから取り消す
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, sent); hold_send(t, "#send"); add(t, PIN, 6, "ね"); t.p.evaluate("q => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent); e.focus(); e.setSelectionRange(0, 4) }", PIN); t.p.keyboard.press("Backspace"); cut_ = t.st(); t.p.keyboard.press("ControlOrMeta+z"); mid = t.st(); done(t); live = t.st()
    check("3", "待つ間に送った字を消して取り消しても、送った字は残らない", cut_["memo"] == ["買うね"] and mid["memo"] == [sent + "ね"] and live["memo"] == ["ね"], (cut_["memo"], mid["memo"], live["memo"])); t.c.close(); fresh()
def pinned(B): # ①③: 📌 の固定先と、別の ID 無しの記録
    o, n_ = reply("B", "term_a", None), reply("A", "term_a", None); t = T(B); t.open(o); t.p.evaluate("pickChip('term_a')"); t.p.wait_for_function("chatTo()?.session === 'term_a'"); t.p.wait_for_timeout(300); t.pphoto(); t.panel("固定先の字"); t.blur(); t.to(o); t.note(0, "B の行"); t.free("B の全体"); t.blur(); t.open_panel(); seen = t.st(); t.tap("#csend"); t.p.wait_for_timeout(700); why = t.p.locator("#cmsg").inner_text(); post = t.st(); t.leave("reload"); t.to(o); again = t.st()
    info("断りの文", why)
    check("4", "📌 の固定先と別の ID 無しの記録では、1 列のまとめ送信は 1 通も送らず、理由が出て、両方の下書きが残る", seen["pimg"] == [True] and seen["ctext"] == "固定先の字" and seen["free"] == "B の全体" and not t.sent and "送りませんでした" in why and same(seen, post, KEYS) and same(seen, again, KEYS), (seen, t.sent, why, post, again))
    t.p.evaluate("delete chatPins[REPO.toLowerCase()]; localStorage.removeItem('rmx.chat.pin'); SESS = ''; reselect()"); t.p.wait_for_timeout(500); t.to(o); t.open_panel(); t.tap("#csend"); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.p.wait_for_timeout(300); one = t.sent[-1:]; t.to(n_); left = t.st()
    check("4", "📌 を外して送ると、その記録の物だけが送られ、もう片方は残る", len(t.sent) == 1 and one[0]["name"] == o and one[0]["images"] == [] and "B の行" in one[0]["text"] and "B の全体" in one[0]["text"] and "固定先" not in one[0]["text"] and left["pimg"] == [True] and left["ctext"] == "固定先の字", (one, left))
    t.note(0, "A の行"); t.blur(); t.open_panel(); t.tap("#csend"); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); two = t.sent[-1]
    check("4", "同じ記録の行メモとパネルは、今までどおり 1 通で送れる", len(t.sent) == 2 and two["name"] == n_ and len(two["images"]) == 1 and "A の行" in two["text"] and "固定先の字" in two["text"] and "B の" not in two["text"], two); t.c.close(); fresh()
    for pin in ("固定先の返事", ): # 会話 ID のある会話を固定し、その会話の前の返事を見ている時は、今までどおり送れる
        o, n_ = reply("前"), reply("後"); t = T(B); t.open(o); t.p.evaluate("pickChip('term_a')"); t.p.wait_for_function("chatTo()?.session === 'term_a'"); t.p.wait_for_timeout(300); t.to(o); t.note(0, "行"); t.blur(); t.open_panel(); t.tap("#csend"); t.p.wait_for_timeout(600)
        check("4", "会話 ID が同じ返事どうしは、📌 があっても今までどおり送れる", len(t.sent) == 1 and t.sent[0]["name"] == o, t.sent); t.c.close(); fresh()

def hidden(B):
    for rl in (False, True):
        a = reply("A"); t = T(B, 821, 900); t.open(a); t.hold = True; t.panel("先に送る"); t.tap("#csend"); t.p.wait_for_timeout(200); t.hold = False
        t.p.evaluate("() => { ctext.value = '後から書いた'; ctext.dispatchEvent(new Event('input', { bubbles: true })) }"); done(t)
        vis = t.p.evaluate("!!document.getElementById('free').offsetParent")
        if rl: t.leave("reload"); t.to(a)
        t.note(0, "次の行"); t.blur(); s = t.st(); seen = t.p.evaluate("!!document.getElementById('free').offsetParent"); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size && !chatBusy"); t.p.wait_for_timeout(300); e = t.st()
        info(f"再読み込み{rl}", (vis, seen, s["free"], s["ctext"], [x["text"] for x in t.sent], e["free"], e["ctext"]))
        check("3", f"足した字は見えない欄と食い違わず、次の送信に 1 回だけ入る (再読み込み {rl})", not vis and seen and s["free"] == s["ctext"] == "後から書いた" and t.sent[-1]["text"].count("後から書いた") == 1 and "先に送る" not in t.sent[-1]["text"] and not e["free"] and not e["ctext"], s); t.c.close(); fresh()

def same_dest(B): # ①③ の条件で、正しい組のまとめ送信が新しく断られないか
    def cx(text, sid):
        n = reply(text, "term_c", sid); f = (H / n).with_suffix(".json"); m = json.loads(f.read_text()); m.update(agent_kind="codex", terminal=None); f.write_text(json.dumps(m)); return n
    def pr(text, chat):
        i = str(time.time_ns()); n = reply(text, None, None, peer=dict(name="desk", chat=chat, id=i), cwd=None); m = n.replace("-nosess", f"-peer.desk.{i}-bot")
        for x in (n[:-3] + ".json", n): (H / x).rename(H / (m[:-3] + x[len(n) - 3:]))
        return m
    S1 = "01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c"; N = "asking-term_n.md"
    def a1(): ask("term_n", "s1", "1\\. 依頼の段落\n\n2\\. 二つ目"); return N
    def a0(): ask("term_n", None, "1\\. 依頼の段落\n\n2\\. 二つ目"); return N
    for tag, make in (("Codex の同じ返事", lambda: cx("A", S1)), ("Codex の同じ会話の前の返事", lambda: (cx("A", S1), cx("B", S1))[0]), ("汎用の相手の同じ返事", lambda: pr("A", "c1")), ("汎用の相手の同じ会話の前の返事", lambda: (pr("A", "c1"), pr("B", "c1"))[0]), ("依頼の行 (会話 ID あり)", a1), ("依頼の行 (会話 ID なし)", a0), ("同じ会話の前の返事から、次の依頼の行が送り先", lambda: (reply("A", "term_n", "s1"), a1())[0])):
        n = make(); t = T(B); t.open(n); can = t.p.evaluate("canSendNotes()"); t.note(0, "行"); t.free("全体"); t.blur(); t.open_panel(); t.tap("#csend"); t.p.wait_for_timeout(700); why = t.p.locator("#cmsg").inner_text(); info(tag, dict(can=can, sent=len(t.sent), why=why))
        check("4", f"まとめ送信: {tag}は今までどおり送れる", len(t.sent) == 1 and "行" in t.sent[0]["text"] and "全体" in t.sent[0]["text"] and empty(t.st()), (t.sent, why, t.st())); t.c.close(); fresh()
def more(B): # 例 3 の足りなかった場面
    a, z = reply("A"), reply("Z", "term_z", "sz"); t = T(B, 821, 900); t.open(a); t.note(0, "行は送らない"); t.panel("先に送る"); hold_send(t, "#csend"); off = t.p.evaluate("ctext.disabled"); t.pen(); add(t, "#free", 4, "足す"); t.blur(); mid = t.st(); t.to(z); done(t); other = t.st(); t.to(a); live, raw = t.st(), store(t); t.leave("reload"); t.to(a); post = t.st()
    check("3", "字だけを送り、別の返事にいる間に成功しても、元の会話に足した字だけが残り、別の会話に出ない", off and mid["free"] == "先に送る足す" and t.sent[0]["text"] == "先に送る" and live["ctext"] == live["free"] == post["ctext"] == post["free"] == "足す" and live["memo"] == post["memo"] == ["行は送らない"] and "先に送る" not in raw and empty(other), (t.sent, mid, live, post, other)); t.c.close(); fresh()
    a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, "青"); hold_send(t, "#send"); t.p.evaluate("q => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent); e.focus(); e.select() }", PIN); t.p.keyboard.insert_text("緑"); mid = t.st(); done(t); live = t.st(); t.leave("reload"); t.to(a); post = t.st()
    check("3", "送った字を待つ間に書き換えたら、新しく打った字だけが残る", mid["memo"] == ["緑"] and live["memo"] == post["memo"] == ["緑"] and "青" in t.sent[0]["text"], (mid, live, post)); t.c.close(); fresh()
def asksend(B): # 依頼の行: 画面が次の依頼に気づく前 (最大 2 秒) に送っても、前の行メモと写真を次の依頼へ送らない
    CHK = lambda r: "x-rmv-notices" not in r.headers # 送る直前の取り直し。2 秒ごとの取り直しには、この印が付く
    def ready(B, w=821, h=900, ua=UA, pins=True):
        z = reply("Z", "term_z", "sz"); ask("term_n", "s1", R1); t = T(B, w, h, ua); t.looks = []; t.c.on("request", lambda r: t.looks.append(r.url) if r.url == base + "/history" and r.resource_type == "fetch" and CHK(r) else None); t.open(N)
        if pins: t.pre = fill(t); t.blur()
        if w < 800: t.open_panel()
        elif pins: t.pen()
        return z, t
    def aware(t): # 2 秒ごとの取り直しの直後 = 次に気づくまで約 2 秒ある
        with t.p.expect_response(lambda r: r.url == base + "/history" and not CHK(r.request)): pass
        t.p.wait_for_timeout(150)
    say = lambda t: t.p.locator("#cmsg").inner_text() if t.p.locator("#cmsg").is_visible() else ""
    gone = lambda t: t.p.evaluate("document.querySelector('#cgone .gone-reason')?.textContent ?? ''") # /clear の後は次の会話に理由を出さず、送信先リストの一番下の行に出す
    def kept(pre, live): # 送れなかった行メモと写真は、同じ会話のパネル入力欄へ移る
        return live["ctext"].startswith(pre["ctext"] + "\n【赤ペン】") and live["ctext"].endswith("→ 仮の行のメモ") and live["pimg"] == [True, True]
    for w, h, btn, size in ((821, 900, "#send", "2列"), (360, 860, "#csend", "1列")):
        for tag, sid, text in (("同じ文の次の依頼", "s1", R1), ("別の文の次の依頼", "s1", R2), ("/clear の後の同じ文の依頼", "s2", R1), ("/clear の後の別の文の依頼", "s2", R2)):
            z, t = ready(B, w, h); aware(t); was = t.p.evaluate("shownAsk"); ask("term_n", sid, text); still = t.p.evaluate("shownAsk") == was; t.tap(btn); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(100); first, ok1 = say(t), t.p.locator("#sent").inner_text(); t.shot(f"asksend-{size}-{sid}-{'same' if text == R1 else 'other'}"); t.p.wait_for_timeout(4500); live, later = t.st(), say(t) if sid == "s1" else "" if say(t) else gone(t)
            check("4", f"依頼の行 {size} 気づく前に{tag}へ: 1 通も送らず、成功と出さず、理由が描き直しの後も読める", still and t.pre["pins"] == 1 and not t.sent and not ok1 and "替わった" in first and first == later, (still, t.sent, ok1, first, later))
            check("4", f"依頼の行 {size} 気づく前に{tag}へ: 行メモと写真は次の依頼に出ず、会話の字とパネルの写真は{'残り、送れなかった行メモと写真もそこへ移る' if sid == 's1' else '出ない'}", gone_(live) and (kept(t.pre, live) if sid == "s1" else empty(live)), (t.pre, live)); t.c.close(); fresh()
    z, t = ready(B); aware(t); r = reply("返事", "term_n", "s1"); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); check("4", "依頼の行: 気づく前に返事が来て行が消えた時も送らない", not t.sent and "終わった" in say(t), (t.sent, say(t))); t.c.close(); fresh()
    for tag, fail in (("断られた", lambda r: r.fulfill(status=500, body="x")), ("通信が切れた", lambda r: r.abort()), ("読めない", lambda r: r.fulfill(body="<html>"))): # 確かめられない
        z, t = ready(B); look = lambda r: fail(r) if CHK(r.request) and r.request.resource_type == "fetch" else r.continue_(); t.c.route(base + "/history", look); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(2500); live, why, n0 = t.st(), say(t), len(t.sent); t.c.unroute(base + "/history", look); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(200)
        check("4", f"依頼の行: 一覧の取り直しが{tag}時は送らず全部残り、もう一度押すと 1 回だけ送る", n0 == 0 and "確かめられない" in why and same(t.pre, live, KEYS) and live["nimg"] == 1 and len(t.sent) == 1 and len(t.sent[0]["images"]) == 1 and "仮の行のメモ" in t.sent[0]["text"] and not say(t), (n0, why, live, len(t.sent), say(t))); t.c.close(); fresh()
    for tag in ("連打", "別の返事へ移る", "古い一覧が遅れて届き、先に次の依頼に気づく"): # 取り直しを待つ間
        z, t = ready(B); held = []; t.c.route(base + "/history", lambda r: held.append((r, r.fetch())) if CHK(r.request) and r.request.resource_type == "fetch" else r.continue_()); t.tap("#send"); t.p.wait_for_timeout(300)
        if tag == "連打": t.p.evaluate("() => { for (let i = 0; i < 3; i++) document.getElementById('send').click() }")
        if tag == "別の返事へ移る": t.to(z)
        if tag[0] == "古": ask("term_n", "s1", R2); t.wait_ask("次の依頼"); t.p.wait_for_timeout(400)
        t.p.wait_for_timeout(200); n0 = len(held); held[0][0].fulfill(response=held[0][1]); t.p.wait_for_function("!sendingNotes.size"); t.p.wait_for_timeout(300); want = 0 if tag[0] == "古" else 1
        check("4", f"依頼の行: 取り直しを待つ間に{tag}: {'送らない' if not want else '書いた依頼へ 1 回だけ送り、ほかの返事に何も出ない'}", n0 == 1 and len(t.sent) == want and all(x["name"] == N and "仮の行のメモ" in x["text"] for x in t.sent) and (tag[0] != "別" or empty(t.st())), (n0, t.sent, t.st())); t.c.close(); fresh()
    z, t = ready(B); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); a1 = len(t.looks); t.to(z); t.note(0, "返事の行"); t.tap("#send"); t.p.wait_for_function("!sendingNotes.size"); check("4", "依頼の行だけ、送る直前に 1 回取り直す。返事の行は取り直さない", a1 == 1 == len(t.looks) and len(t.sent) == 2, (a1, len(t.looks), t.sent)); t.c.close(); fresh()
    z, t = ready(B, 1280, 900, PC, False); t.p.locator("#reply .blk[data-pin] .num").first.click(); t.p.wait_for_timeout(150); t.p.keyboard.insert_text("PC の行"); t.p.evaluate("document.getElementById('send').click()"); t.p.wait_for_function("!sendingNotes.size"); check("5", "PC は今のまま: 依頼の行も取り直さずに送る", not t.looks and len(t.sent) == 1 and "PC の行" in t.sent[0]["text"], (t.looks, t.sent)); t.c.close(); fresh()
def sug(B): # 送信の応答を待つ間にコマンドの候補を選ぶ
    for w, h, ua, tag in ((821, 900, UA, "2列"), (360, 860, UA, "1列"), (1280, 900, PC, "PC")):
        a = reply("A"); t = T(B, w, h, ua); t.c.route("**/skills*", lambda r: r.fulfill(json=[dict(name="compact", desc="まとめる"), dict(name="cost", desc="費用")])); t.open(a)
        t.panel("/co"); t.p.locator("#sug [data-i]").first.wait_for(); t.hold = True; t.p.evaluate("csend.click()"); t.p.wait_for_timeout(250); t.hold = False; t.shot(f"sug-{tag}-before"); t.p.locator("#sug [data-i]").first.tap(); mid = t.st()["ctext"]; done(t); live = t.st()["ctext"]; t.shot(f"sug-{tag}-after"); t.leave("reload"); t.to(a); post = t.st()["ctext"]
        check("3" if ua == UA else "5", f"{tag}: 『/co』の応答待ちに候補をタップすると、選んだ『/compact 』が全部残る", t.sent[0]["text"] == "/co" and mid == live == "/compact " and post == ("/compact " if ua == UA else ""), (t.sent, mid, live, post)); t.c.close(); fresh()
        if ua == UA:
            a = reply("A"); t = T(B, w, h); t.c.route("**/skills*", lambda r: r.fulfill(json=[dict(name="compact", desc="まとめる")])); t.open(a); t.panel("/co"); t.p.locator("#sug [data-i]").first.tap(); check("3", f"{tag}: 送る前の候補のタップは今のまま", t.st()["ctext"] == "/compact " and not t.p.locator("#sug").is_visible(), t.st()["ctext"]); t.c.close(); fresh()
def longtext(B): # 約 2,000 字を超える文 (表の上限を超える)
    L = "".join(chr(0x4e00 + i % 1500) for i in range(2100))
    for q, put in ((PIN, lambda t: None), ("#free", lambda t: t.free(L))):
        for tag, want in (("離れた両端を 1 回の校正で変えると、足した字だけが残る", "前後"), ("全部を選んで同じ文を打ち直すと、全部が残る", L)):
            a = reply("A"); t = T(B, 821, 900); t.open(a); t.note(0, L if q == PIN else "行"); put(t); t.blur(); hold_send(t, "#send"); t.pen()
            if want == "前後": t.p.evaluate(SET, [q, "前" + L + "後"])
            else: t.p.evaluate("q => { const e = [...document.querySelectorAll(q)].find(x => x.offsetParent); e.focus(); e.select() }", q); t.p.wait_for_timeout(100); t.p.keyboard.insert_text(L)
            t.blur(); done(t); t.leave("reload"); t.to(a); s = t.st(); got = (s["memo"] or [""])[0] if q == PIN else s["free"] or s["ctext"]
            check("3", f"2,100 字の{'行メモ' if q == PIN else '全体メモ'}: {tag}", L in t.sent[0]["text"] and got == want, (len(got), got[:20])); t.c.close(); fresh()
with sync_playwright() as p:
    if br == "firefox" and not os.path.exists(p.firefox.executable_path): print("SKIP firefox: ブラウザが無い"); sys.exit(0)
    B = getattr(p, br).launch()
    only = os.environ.get("ONLY", "").split()
    for f in (ex1, ex1b, ex2, ex3, ex4, edited, late, multi, codex, ver, edge, stale, broken, clip, ex5, back, askrow, verask, panel, oldrec, peer, remain, twoplace, pinned, hidden, same_dest, more, asksend, sug, longtext):
        if only and f.__name__ not in only: continue
        try: f(B)
        except Exception as e: check(f.__name__, "操作失敗", False, f"{type(e).__name__} {e}"[:700] + f" @line {e.__traceback__.tb_next.tb_lineno if e.__traceback__.tb_next else e.__traceback__.tb_lineno}"); fresh()
    B.close()
print(f"{br}: scanned {n} checks, {bad} failed"); sys.exit(bool(bad or not n))
PY
rc=0
for br in ${BR:-chromium firefox}; do
  STATE="$TMP/$br/state"; mkdir -p "$STATE/perm" "$STATE/history" "$STATE/prompt"
  echo '{"mainBots":["desk"]}' > "$STATE/config.json"
  PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
  HOME="$TMP/$br" CODEX_HOME="$TMP/$br/codex" RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/$br/projects" bun "$RMV_DIR/server.ts" > "$TMP/$br/server.log" 2>&1 &
  SV=$!
  if curl -fs --retry 8 --retry-connrefused --retry-delay 1 "http://127.0.0.1:$PORT/history" > /dev/null; then
    uv run --quiet --with playwright --with pillow python -B "$TMP/check.py" "http://127.0.0.1:$PORT" "$STATE" "$br" "${SHOTS:-}" "${VIDEO:-}" "$A" || { rc=1; tail -5 "$TMP/$br/server.log"; }
  else echo "FAIL $br: server が起動しない"; cat "$TMP/$br/server.log"; rc=1; fi
  kill "$SV" 2>/dev/null; wait "$SV" 2>/dev/null; SV=""
done
exit $rc
