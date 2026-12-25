# 同じ版の再現性は HTML と配置まで、構造を変えた版同士は全画素で比較する。
import json, re, sys
from pathlib import Path

def runs(a, b):
    ra, rb = json.loads((a / "screens.json").read_text()), json.loads((b / "screens.json").read_text())
    keys = [(r["rec"], r["key"]) for r in ra]
    bad = [f'{r["rec"]}-{r["key"]}' for r in ra + rb if r["missed"] or r["errors"]]
    sizes = {(r["rec"], r["key"]): (r["w"], r["h"]) for r in ra}
    poses = [(r["rec"], r["key"], r["w"], r["h"]) for r in rb]
    return keys, len(keys) == len(sizes) == 25 and [(*k, *sizes[k]) for k in keys] == poses, bad

def perm(d):  # 許可待ちの行 (term_b) が PC 広いの開いた直後にあるか
    return 'class="trow perm" data-s="term_b"' in (d / "pc" / "A.html").read_text()

def strip(t):  # <style> の中身 (look-new.css が木ごとに違う) と server の port (書き出しごとに違う) を外す
    return re.sub(r"127\.0\.0\.1:\d+", "127.0.0.1:PORT", re.sub(r"<style[^>]*>.*?</style>", "<style/>", t, flags=re.S))

def exact_diffs(a, b, keys, pixels_only):
    from PIL import Image, ImageChops
    diff = []
    for rec, key in keys:
        ra = (a / rec / f"{key}-rects.json").read_text()
        rb = (b / rec / f"{key}-rects.json").read_text()
        ha = strip((a / rec / f"{key}.html").read_text())
        hb = strip((b / rec / f"{key}.html").read_text())
        rc, ht = not pixels_only and ra != rb, not pixels_only and ha != hb
        with Image.open(a / rec / f"{key}-live.png") as ia, Image.open(b / rec / f"{key}-live.png") as ib:
            px = ia.size != ib.size
            if not px:
                pixels = ImageChops.difference(ia.convert("RGBA"), ib.convert("RGBA"))
                px = pixels.getbbox(alpha_only=False) is not None
        if px or rc or ht: diff.append(f"{rec}-{key}:" + "絵" * px + "矩形" * rc + "HTML" * ht)
    return diff

def same(a, b, name, pixels_only):
    keys, ok_keys, bad = runs(a, b)
    diff = exact_diffs(a, b, keys, pixels_only) if ok_keys else ["画面の組み合わせが違う"]
    ok = ok_keys and not bad and not diff and perm(a) and perm(b)
    print(("ok   " if ok else "FAIL ") + f"{name}: {len(keys)} 画面の差 {len(diff)} 画面・許可待ちの行 {perm(a)}/{perm(b)}" + ("" if ok else f"  {diff[:8]} {bad[:4]}"))
    return ok

if __name__ == "__main__":
    mode, a, b, name = sys.argv[1:]
    if mode not in ("same", "pixels"):
        sys.exit("usage: compare.py same|pixels DIR DIR NAME")
    sys.exit(0 if same(Path(a), Path(b), name, mode == "pixels") else 1)
