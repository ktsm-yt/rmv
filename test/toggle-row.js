// 開閉する UI の試験の雛形 (rule ui-toggle-stable-position 4 項)。
// 開く前と後で、指定した段の全部品の箱を取って比べる。ページ内で動くので Python / TS の Playwright どちらからも使える。
//   a = ToggleRow.snap(opt)          開く前
//   (開く操作)
//   c = ToggleRow.snap(opt, a.row)   開いた後。段の範囲は開く前に測ったものを使う (段ごと動いても入った部品を見逃さない)
//   r = ToggleRow.diff(a, c, { swaps: { 消える部品: 入る部品 } })   r.ok が false なら FAIL。r をそのまま失敗の出力に出す
// opt = { items: 部品の selector, band: 段を決める要素の selector, key: 名前に使う属性の順 (既定 ['id']) }
// 名前が取れない・同じ名前が 2 つある部品は例外にする (黙って上書きすると見逃すため)。
window.ToggleRow = {
  box(e) {
    if (!e || !e.checkVisibility()) return null;
    const b = e.getBoundingClientRect();
    return b.width && b.height ? { l: b.left, t: b.top, r: b.right, b: b.bottom } : null;
  },
  snap({ items, band, key = ['id'] }, row = ToggleRow.box(document.querySelector(band))) {
    const parts = {};
    if (!row) return { row: null, parts };
    for (const e of document.querySelectorAll(items)) {
      const b = ToggleRow.box(e);
      if (!b || b.b <= row.t || b.t >= row.b) continue;
      const name = key.map((k) => e.getAttribute(k)).find(Boolean);
      if (!name) throw new Error(`ToggleRow: 名前の無い部品 ${e.outerHTML.slice(0, 80)} (key を足す)`);
      if (name in parts) throw new Error(`ToggleRow: 同じ名前の部品が 2 つ: ${name}`);
      parts[name] = b;
    }
    return { row, parts };
  },
  // 残る部品は tol px 以内、消えた部品の場所に入ってよいのは swaps の組だけで swapTol px 以内
  diff({ parts: a }, { parts: c }, { swaps = {}, tol = 1, swapTol = 2 } = {}) {
    const d = (x, y) => Math.round(Math.max(...'ltrb'.split('').map((s) => Math.abs(x[s] - y[s]))) * 10) / 10;
    const over = (x, y) => x.l < y.r && y.l < x.r && x.t < y.b && y.t < x.b;
    const gone = Object.keys(a).filter((k) => !(k in c)), came = Object.keys(c).filter((k) => !(k in a));
    const moved = Object.keys(a).filter((k) => k in c && d(a[k], c[k]) > tol).map((k) => `${k} ${d(a[k], c[k])}px`);
    const hit = gone.flatMap((j) => came.filter((k) => swaps[j] !== k && over(c[k], a[j])).map((k) => `${k}×${j}`));
    const swap = Object.fromEntries(Object.entries(swaps).map(([j, k]) => [`${j}→${k}`, j in a && k in c ? d(a[j], c[k]) : null]));
    const badSwap = Object.keys(swap).filter((k) => swap[k] === null || swap[k] > swapTol);
    const scanned = { before: Object.keys(a).length, after: Object.keys(c).length };
    return { ok: scanned.before > 0 && scanned.after > 0 && !moved.length && !hit.length && !badSwap.length, scanned, moved, hit, swap, badSwap };
  },
};
