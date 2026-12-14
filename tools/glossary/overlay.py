"""要素の枠を測り (MEASURE)、番号の丸と引き出し線を置いた絵を作る (compose)。丸は字・ボタン・ほかの丸に重ねない所を探して置く"""
import base64, html, math
MEASURE = r"""(parts) => {
  const z = parseFloat(document.documentElement.style.zoom) || 1, W = innerWidth, H = innerHeight;
  const clip = (el, r) => { let x0 = Math.max(0, r.left), y0 = Math.max(0, r.top), x1 = Math.min(W, r.right), y1 = Math.min(H, r.bottom);
    // モーダルは背後の列からはみ出しても見える。中でスクロールする範囲だけで切る
    for (let p = el.parentElement; p && p !== document.body && !el.matches(':modal'); p = p.parentElement) { const c = getComputedStyle(p); if (/(auto|scroll|hidden|clip)/.test(c.overflowX + c.overflowY)) { const q = p.getBoundingClientRect(); x0 = Math.max(x0, q.left); y0 = Math.max(y0, q.top); x1 = Math.min(x1, q.right); y1 = Math.min(y1, q.bottom); } if (p.matches(':modal') || getComputedStyle(el).position === 'fixed') break; }
    return [x0, y0, x1 - x0, y1 - y0]; };
  const shown = (el) => el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true });
  const top = (el, r) => { for (const [fx, fy] of [[.5, .5], [.15, .3], [.85, .7], [.5, .08], [.04, .5]]) { const h = document.elementFromPoint(r[0] + r[2] * fx, r[1] + r[3] * fy); if (h && (el.contains(h) || h.contains(el) && h !== document.body && h !== document.documentElement && h.tagName !== 'MAIN')) return true; } return false; };
  const badge = (el) => { const w = document.createTreeWalker(el, 4); let t; while ((t = w.nextNode()) && !t.data.trim()); const b = el.getBoundingClientRect(); if (!t) return b; const q = document.createRange(); q.selectNodeContents(t); const a = q.getClientRects()[0], l = b.left + parseFloat(getComputedStyle(el).paddingLeft) + parseFloat(getComputedStyle(el).borderLeftWidth) - 1; return new DOMRect(l, a.top, Math.max(14, a.left - l - 5), a.height + 2); }; // 行の頭の ::before の分
  const found = {};
  for (const [key, full] of parts) {
    const [sel, sp] = full.split(' >> ');
    if (sp === 'union') {
      const boxes = [...document.querySelectorAll(sel)].filter(shown)
        .map(el => clip(el, el.getBoundingClientRect())).filter(r => r[2] >= 5 && r[3] >= 5);
      if (boxes.length) {
        const x = Math.min(...boxes.map(r => r[0])), y = Math.min(...boxes.map(r => r[1]));
        found[key] = [x, y, Math.max(...boxes.map(r => r[0] + r[2])) - x, Math.max(...boxes.map(r => r[1] + r[3])) - y];
      }
      continue;
    }
    for (const el of document.querySelectorAll(sel)) {
      const kids = getComputedStyle(el).display === 'contents' ? [...el.children].filter((c) => shown(c) && c.getBoundingClientRect().height > 4) : null; // スマホの上の範囲は枠を持たないので子の枠を合わせる
      if (!kids?.length && !shown(el)) continue;
      let r = el.getBoundingClientRect();
      if (kids?.length) { const q = kids.map((c) => c.getBoundingClientRect()), l = Math.min(...q.map((x) => x.left)), u = Math.min(...q.map((x) => x.top)); r = new DOMRect(l, u, Math.max(...q.map((x) => x.right)) - l, Math.max(...q.map((x) => x.bottom)) - u); found[key] = [Math.max(0, r.left), Math.max(0, r.top), Math.min(W, r.right) - Math.max(0, r.left), Math.min(H, r.bottom) - Math.max(0, r.top)]; break; }
      if (sp === 'badge') r = badge(el);
      if (sp === 'bar') r = new DOMRect(r.left - 1, r.top, 6, r.height);
      if (key === 'agent') { const t = [...(function* () { const w = document.createTreeWalker(el, 4); let n; while (n = w.nextNode()) yield n; })()].find((n) => n.data.includes('Agent:')); if (!t) continue; const q = document.createRange(); const i = t.data.indexOf('Agent:'); q.setStart(t, i); q.setEnd(t, i + 6); r = q.getBoundingClientRect(); }
      const c = sp === 'margin' ? [r.left, r.top, r.width, Math.min(H, r.bottom) - r.top] : clip(el, r);
      if (c[2] < 5 || c[3] < 5 || !(sp === 'margin' || top(el, c))) continue;
      found[key] = c; break;
    }
  }
  const obst = [], w = document.createTreeWalker(document.body, 4); let t;
  while (t = w.nextNode()) { if (!t.data.trim() || !t.parentElement || !shown(t.parentElement) || /SCRIPT|STYLE|OPTION/.test(t.parentElement.tagName)) continue; const q = document.createRange(); q.selectNodeContents(t); for (const r of q.getClientRects()) { const c = clip(t.parentElement, r); if (c[2] > 1 && c[3] > 1) obst.push(c); } }
  for (const el of document.querySelectorAll('button, select, img, svg, i, .num, .chip, sup, b.pk, summary, .pic.rec .cap')) { if (!shown(el)) continue; const c = clip(el, el.getBoundingClientRect()); if (c[2] > 1 && c[3] > 1 && c[2] * c[3] < W * H / 12) obst.push(c); }
  for (const el of document.querySelectorAll('textarea')) { if (!shown(el)) continue; const c = clip(el, el.getBoundingClientRect()); if (c[2] > 1 && c[3] > 1) obst.push(c); }
  for (const el of document.querySelectorAll('#reply [data-badge]')) if (shown(el)) { const r = badge(el); if (r.top > 0 && r.bottom < H) obst.push([r.left, r.top, r.width, r.height]); }
  return { found, obst, W, H };
}"""
COL = ["#ffb020", "#4ade80", "#60c8ff", "#ff8ad8", "#f4f06a", "#ff7a6b", "#b79cff", "#d9a066"]
def place(items, obst, W, H, R, gut, names):
    """items = [(n, rect)]、names = {n: 呼び名}。丸と、その横の呼び名の分を空けた所だけを候補にする (番号だけの版と呼び名入りの版で丸の位置が同じになる)。線が字や丸を跨ぐほど高い"""
    import numpy as np
    gl, gr, gt, gb = gut; TW, TH = int(W + gl + gr), int(H + gt + gb); occ = np.zeros((TH + 1, TW + 1), np.int32); busy = np.zeros((TH, TW), bool)
    def fill(a, x0, y0, x1, y1, v=1): a[max(0, int(y0)):max(0, int(y1) + 1), max(0, int(x0)):max(0, int(x1) + 1)] = v
    for o in obst: fill(busy, o[0] + gl - 1, o[1] + gt - 1, o[0] + o[2] + gl + 1, o[1] + o[3] + gt + 1)
    text = busy.copy(); seg = []; out = {}
    for _, r in items:  # ほかの小さい部品の枠の中と線にも丸を重ねない
        if r[2] * r[3] < 40000: fill(busy, r[0] + gl - 3, r[1] + gt - 3, r[0] + r[2] + gl + 3, r[1] + r[3] + gt + 3)
    def free(x0, y0, x1, y1): # x0.. は配列 (絵の外も不可)
        S = np.zeros((TH + 1, TW + 1), np.int32); S[1:, 1:] = busy.cumsum(0).cumsum(1)
        ok = (x0 >= 2) & (y0 >= 2) & (x1 < TW - 2) & (y1 < TH - 2); a, b, c, d = [np.clip(v, 0, m).astype(int) for v, m in ((x0, TW), (y0, TH), (x1, TW), (y1, TH))]
        return ok & (S[d, c] - S[b, c] - S[d, a] + S[b, a] == 0)
    gx, gy = np.meshgrid(np.arange(R + 3, TW - R - 3, 4), np.arange(R + 3, TH - R - 3, 4)); gx, gy = gx.ravel().astype(float), gy.ravel().astype(float)
    for n, r in sorted(items, key=lambda i: i[1][2] * i[1][3]):  # 小さい物から良い場所を取る
        L = label_w(names[n], R); x0, y0, x1, y1 = r[0] + gl, r[1] + gt, r[0] + r[2] + gl, r[1] + r[3] + gt; big = r[2] * r[3] > 40000
        ex, ey = np.clip(gx, x0, x1), np.clip(gy, y0, y1); d = np.hypot(gx - ex, gy - ey); inside = d == 0
        rim = np.minimum(np.minimum(np.abs(gx - x0), np.abs(gx - x1)), np.minimum(np.abs(gy - y0), np.abs(gy - y1)))
        cost = np.where(inside, rim * 2 + (gy - y0) * .03, d * 3 + 15) if big else np.where(inside | (d < R + 3), 1e9, d)
        best = None
        for side in (1, -1):
            a, b = (gx - R, gx + R + L) if side == 1 else (gx - R - L, gx + R); ok = free(a - 2, gy - R - 2, b + 2, gy + R + 2); idx = np.where(ok & (cost < 1e8))[0]
            for i in idx[np.argsort(cost[idx])][:900]:
                c = cost[i]
                if best and c >= best[0]: break
                x, y, tx, ty = gx[i], gy[i], (gx[i] if big and inside[i] else ex[i]), (gy[i] if big and inside[i] else ey[i]); k = int(math.hypot(x - tx, y - ty) // 3)
                pts = [(x + (tx - x) * j / k, y + (ty - y) * j / k) for j in range(1, k)] if k > 1 else []
                c += 6 * sum(bool(text[min(TH - 1, int(q)), min(TW - 1, int(p))]) for p, q in pts) + 40 * sum(math.hypot(p - u, q - v) < R + 3 for p, q in pts for u, v in seg)
                if not best or c < best[0]: best = (c, x, y, tx, ty, side)
        assert best, f"{n} の丸を置く所が無い"
        _, x, y, tx, ty, side = best; fill(busy, *((x - R - 3, y - R - 3, x + R + L + 3, y + R + 3) if side == 1 else (x - R - L - 3, y - R - 3, x + R + 3, y + R + 3)))
        k = max(2, int(math.hypot(x - tx, y - ty) // 3))
        for j in range(k): p, q = x + (tx - x) * j / k, y + (ty - y) * j / k; fill(busy, p - 3, q - 3, p + 3, q + 3)
        seg.append((x, y)); out[n] = (x - gl, y - gt, tx - gl, ty - gt, side)
    return out
def label_w(t, R): return sum(1 if ord(c) > 255 else .6 for c in t) * R * 1.05 + 10
def compose(png, m, nums, names, R=13, gut=(0, 0, 0, 0)):
    """nums = {key: 番号}、names = {番号: 呼び名}。番号だけの版と呼び名入りの版の 2 つの HTML を返す。gut (左・右・上・下) は絵の外の空きで、込み合う所の丸はそこへ逃がす"""
    items = [(nums[k], r) for k, r in m["found"].items() if k in nums]; W, H = m["W"], m["H"]; pos = place(items, m["obst"], W, H, R, gut, names)
    gl, gr, gt, gb = gut; s = []; t = []; col = {n: COL[i % 8] for i, n in enumerate(sorted(n for n, _ in items))}
    for n, r in sorted(items, key=lambda i: -i[1][2] * i[1][3]):
        pad = 2 if r[2] * r[3] < 40000 else -2
        s.append(f'<rect x="{r[0]-pad}" y="{r[1]-pad}" width="{r[2]+2*pad}" height="{r[3]+2*pad}" rx="5" fill="none" stroke="{col[n]}" stroke-width="2"/>')
    for n, _ in items:
        x, y, tx, ty, _s = pos[n]
        if (x, y) != (tx, ty): s.append(f'<line x1="{x}" y1="{y}" x2="{tx}" y2="{ty}" stroke="{col[n]}" stroke-width="2"/>')
    for n, _ in items:
        c = col[n]; x, y, _x, _y, side = pos[n]; L = label_w(names[n], R)
        s.append(f'<circle cx="{x}" cy="{y}" r="{R}" fill="{c}" stroke="#000" stroke-width="1.5"/><text x="{x}" y="{y+R*.38}" text-anchor="middle" font-size="{R*1.12}" font-weight="800" font-family="Helvetica" fill="#000">{n}</text>')
        t.append(f'<rect x="{x-R if side == 1 else x-R-L}" y="{y-R}" width="{2*R+L}" height="{2*R}" rx="{R}" fill="#000" stroke="{c}" stroke-width="1.5"/><text x="{x+R+3 if side == 1 else x-R-3}" y="{y+R*.38}" text-anchor="{"start" if side == 1 else "end"}" font-size="{R*1.02}" font-weight="700" font-family="Hiragino Sans" fill="{c}">{html.escape(names[n])}</text>')
    img = base64.b64encode(png).decode(); TW, TH = W + gl + gr, H + gt + gb
    doc = lambda extra: f'<body style="margin:0;background:#05060a"><svg xmlns="http://www.w3.org/2000/svg" width="{TW}" height="{TH}" viewBox="{-gl} {-gt} {TW} {TH}"><image href="data:image/png;base64,{img}" x="0" y="0" width="{W}" height="{H}"/>{extra}</svg></body>'
    circles = [x for x in s if x.startswith("<circle")]; rest = [x for x in s if not x.startswith("<circle")]
    return TW, TH, doc("".join(rest + circles)), doc("".join(rest + t + circles))
