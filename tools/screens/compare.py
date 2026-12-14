# tools/screens/compare.sh の比べ。
#   same <a> <b> <名前>  今の見た目: 20 画面の絵の画素・矩形・固めた HTML (<style> を除く) が全部同じ
#   rows <a> <b> <名前>  新の見た目: 行の中身を除いた全要素の矩形が 0.5px 以内で同じ (行の外枠・#cchips・#tstat の箱を含む)
#   html <① の木> <② の木> <出力>  今の見た目 (look なし・?look=old) の #cchips・#tstat の innerHTML の全文が ① と ② で同じ
import datetime as dt, json, os, re, socket, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path

def runs(a, b):
    ra, rb = json.loads((a / "screens.json").read_text()), json.loads((b / "screens.json").read_text())
    keys = [(r["rec"], r["key"]) for r in ra]
    bad = [f'{r["rec"]}-{r["key"]}' for r in ra + rb if r["missed"] or r["errors"]]
    return keys, keys == [(r["rec"], r["key"]) for r in rb], bad

def perm(d):  # 許可待ちの行 (term_b) が PC 広いの開いた直後にあるか
    return 'class="trow perm" data-s="term_b"' in (d / "pc" / "A.html").read_text()

def strip(t):  # <style> の中身 (look-new.css が木ごとに違う) と server の port (書き出しごとに違う) を外す
    return re.sub(r"127\.0\.0\.1:\d+", "127.0.0.1:PORT", re.sub(r"<style[^>]*>.*?</style>", "<style/>", t, flags=re.S))

def same(a, b, name):
    from PIL import Image, ImageChops
    keys, ok_keys, bad = runs(a, b); diff = []
    for rec, key in keys:
        ia, ib = Image.open(a / rec / f"{key}-live.png").convert("RGBA"), Image.open(b / rec / f"{key}-live.png").convert("RGBA")
        px = ia.size != ib.size or ImageChops.difference(ia, ib).getbbox() is not None
        rc = (a / rec / f"{key}-rects.json").read_text() != (b / rec / f"{key}-rects.json").read_text()
        ht = strip((a / rec / f"{key}.html").read_text()) != strip((b / rec / f"{key}.html").read_text())
        if px or rc or ht: diff.append(f"{rec}-{key}:" + "絵" * px + "矩形" * rc + "HTML" * ht)
    ok = ok_keys and not bad and not diff and perm(a) and perm(b)
    print(("ok   " if ok else "FAIL ") + f"{name}: {len(keys)} 画面の絵・矩形・HTML の差 {len(diff)} 画面・許可待ちの行 {perm(a)}/{perm(b)}" + ("" if ok else f"  {diff[:8]} {bad[:4]}"))
    return ok

def rows(a, b, name):
    keys, ok_keys, bad = runs(a, b); diff = []; inner = [0, 0]; seen = 0; lives = 0
    for rec, key in keys:
        ra, rb = (json.loads((d / rec / f"{key}-rects.json").read_text()) for d in (a, b))
        inner[0] += sum(r[7] for r in ra); inner[1] += sum(r[7] for r in rb)
        oa, ob = [r for r in ra if not r[7]], [r for r in rb if not r[7]]
        seen += len(oa)
        if len(oa) != len(ob): diff.append(f"{rec}-{key}: 数 {len(oa)}/{len(ob)}"); continue
        for x, y in zip(oa, ob):
            # 稼働リストの会話の行の箱 (9 つ目の値) は、新で光の輪を収める上下 1px の余白を負の margin で打ち消すので、上へ 1px・高さ +2px だけ違ってよい
            if len(y) > 8 and y[8] and x[:3] == y[:3] and x[4] == y[4] and x[6] == y[6] and y[3] == x[3] - 1 and y[5] == x[5] + 2: lives += 1; continue
            if x[:2] != y[:2] or x[6] != y[6] or any(abs(x[i] - y[i]) > 0.5 for i in range(2, 6)): diff.append(f"{rec}-{key}: {x} → {y}"); break
    ok = ok_keys and not bad and not diff and perm(a) and perm(b) and 0 < inner[0]
    print(("ok   " if ok else "FAIL ") + f"{name}: 行の中身を除いた {seen} 要素が 0.5px 以内 (外した行の中身 ①{inner[0]}・②{inner[1]}、上下 1px 広げた会話の行の箱 {lives})・許可待ちの行 {perm(a)}/{perm(b)}" + ("" if ok else f"  {diff[:6]} {bad[:4]}"))
    return ok

def html(old, new, out):
    from playwright.sync_api import sync_playwright
    now = dt.datetime.fromisoformat(os.environ["SCREENS_NOW"]) if os.environ.get("SCREENS_NOW") else dt.datetime.now().astimezone()
    out.mkdir(parents=True, exist_ok=True)
    def serve(root, tmp):
        H = tmp / "state" / "history"; H.mkdir(parents=True)
        stem, ts = "20261212T120000000-aaaaaaaa", now.isoformat(timespec="seconds")
        (H / f"{stem}.md").write_text("1\\. 返事の本文。\n")
        (H / f"{stem}.json").write_text(json.dumps({"cwd": "/work/sample-app", "session_id": "aaaaaaaa-1111-4111-8111-111111111111", "ts": ts, "name": f"{stem}.md", "terminal": None, "prompt": "依頼"}))
        s = socket.socket(); s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]; s.close()
        env = {"PATH": os.environ["PATH"], "HOME": str(tmp), "RMV_STATE_DIR": str(tmp / "state"), "RMV_PORT": str(port), "RMV_ORCA_BIN": "/usr/bin/false", "RMV_PS_BIN": "/usr/bin/false",
               "RMV_HERDR_BIN": "/usr/bin/false", "RMV_PROJECTS_DIR": str(tmp / "p"), "RMV_SESSIONS_DIR": str(tmp / "s"), "RMV_CC_SETTINGS": str(tmp / "n.json"), "RMV_ORCA_BOTS_DIR": str(tmp / "bots"), "RMV_LIVE_TTL_MS": "0"}
        p = subprocess.Popen(["bun", "run", str(root / "server.ts")], env=env, cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(100):
            try: urllib.request.urlopen(f"http://127.0.0.1:{port}/history"); return p, f"http://127.0.0.1:{port}"
            except Exception: time.sleep(0.1)
        p.terminate(); raise SystemExit(f"FAIL server が立たない: {root}")
    def hist(route):  # Bot の行・許可待ち・返事待ちと作業中の会話 (稼働リストに出る) を足す
        res = route.fetch(); rows = res.json(); t = rows[0]
        rows += [{**t, "session": "bot_u", "name": "bot-u", "bot": "Usher", "botChat": "c1", "can": None, "terminal": None, "live": False},
                 {**t, "session": "term_p", "name": "perm-p", "live": True, "perm": {"id": "p9", "tool": "Bash", "detail": "bun test", "ts": t["ts"]}},
                 {**t, "session": "term_n", "name": "wait-n", "live": True, "end": "ng"}, {**t, "session": "term_m", "name": "work-m", "live": True}]
        route.fulfill(response=res, json=rows)
    DUMP = "() => [document.getElementById('cchips').innerHTML, document.getElementById('tstat').innerHTML]"
    got = {}
    with tempfile.TemporaryDirectory(prefix="rmv-compare-") as td, sync_playwright() as pw:
        br = pw.chromium.launch()
        for tag, root in (("①", old), ("②", new)):
            p, base = serve(root, Path(td) / tag)
            try:
                for q in ("/", "/?look=old"):
                    for vp, mob in (({"width": 1440, "height": 900}, False), ({"width": 820, "height": 900}, True)):
                        cx = br.new_context(viewport=vp, **({"has_touch": True, "is_mobile": True} if mob else {})); pg = cx.new_page()
                        pg.clock.set_fixed_time(now); pg.route("**/history", hist); pg.goto(base + q)
                        try: pg.wait_for_function("document.querySelector('#cchips .chip.mbot') && document.querySelector('#tstat .trow.perm')" + ("" if mob else " && document.querySelector('#tstat .lmore em')"), timeout=8000)
                        except Exception: print("FAIL 見本の行が出ない", tag, q, mob, pg.evaluate("[document.getElementById('cchips').innerHTML.slice(0, 600), document.getElementById('tstat').innerHTML.slice(0, 600)]")); raise
                        a = pg.evaluate(DUMP)
                        if not mob: pg.locator("#tstat .lmore").click(); pg.wait_for_function("!document.querySelector('#tstat .lives.fold')", timeout=5000)
                        b = pg.evaluate(DUMP)  # スマホの UA は稼働リストに会話の行を出さない (畳んだ行も無い) ので、2 回目も同じ物
                        got[(tag, q, mob)] = a + b; cx.close()
            finally: p.terminate()
        br.close()
    ok = True
    for q in ("/", "/?look=old"):
        for mob in (False, True):
            x, y = got[("①", q, mob)], got[("②", q, mob)]
            (out / f"{'fold' if mob else 'pc'}-{'old' if 'old' in q else 'none'}.txt").write_text("\n\n".join(x))
            same_ = x == y; ok &= same_
            print(("ok   " if same_ else "FAIL ") + f"今 innerHTML の全文: {q} {'Fold' if mob else 'PC'} の #cchips・#tstat (畳んだ時・開いた時) が ① と ② で同じ ({sum(map(len, x))} 字)"
                  + ("" if same_ else f"  {[i for i in range(4) if x[i] != y[i]]}"))
    return ok

if __name__ == "__main__":
    mode, a, b = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    sys.exit(0 if {"same": same, "rows": rows, "html": html}[mode](a, b, sys.argv[4] if mode != "html" else Path(sys.argv[4])) else 1)
