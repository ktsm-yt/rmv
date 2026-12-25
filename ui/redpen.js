"use strict";
// 赤ペン: 段 (N.) / 項目 (ⅰ〜) / 表の行をクリックで行メモを付け、ひとことを添えて返事を出した Orca 端末へ送る。
// 下書きは表示中の返事ごとに drafts (name → 下書き) に持つ。← → で行き来しても消えない。
// 下書きは PC ではメモリだけ (リロードで消える)。スマホでは sessionStorage にも持ち、同じタブで開き直すと戻る。
// fits = 保存してよい鍵か。これを渡した表は、書き込めない時に古い保存を消す (残すと、送った物・消した字が読み直しで戻る)
class SessionMap extends Map {
  constructor(k, fits) { let init = []; if (k) try { init = JSON.parse(sessionStorage.getItem(k)).filter((e) => Array.isArray(e) && (!fits || fits(e[0]))); } catch {} super(init); this.k = k; this.fits = fits; }
  set(a, b) { super.set(a, b); this.save(); return this; }
  delete(a) { const r = super.delete(a); this.save(); return r; }
  save() { if (this.k) try { sessionStorage.setItem(this.k, JSON.stringify([...this].filter(([n]) => !this.fits || this.fits(n)), function (k, v) { return v instanceof Map ? [...v] : k === "free" && this.freeKey ? "" : v; })); } catch { if (this.fits) sessionStorage.removeItem(this.k); } } // super(init) の中の set では this.k がまだ無いので書かない
}
// 返事の前の依頼の行 (asking-) は、次の依頼でも /clear の後でも同じ名前なので、行メモと写真を保存しない (どの依頼の物か分からなくなる)
const drafts = new SessionMap(isMobileUA && "rmx.notes", (n) => /^\d{8}T/.test(n));
// 送る前の写真の保存は、自分で作った縮小の絵だけを絵として戻す
const cleanImgs = (l) => { if (!Array.isArray(l)) throw 0; for (const i of l) { if (typeof i.path !== "string") throw 0; if (!/^data:image\/(webp|png);base64,[\w+/=]+$/.test(i.url)) i.pdf ||= i.video ? "動画" : "写真"; } };
// どの依頼の行か。開いたまま次の依頼に替わった時に見分ける
const rowAt = (e) => `${convId(e)}|${e?.ts}|${e?.asking?.prompt ?? ""}`;
for (const [n, d] of [...drafts]) {
  try {
    if (typeof d.free !== "string" || !Array.isArray(d.pins)) throw 0;
    d.pins = new Map(d.pins);
    for (const p of d.pins.values()) p.comment.trim();
    cleanImgs(d.imgs);
  } catch { drafts.delete(n); }
}
const sendingNotes = new Map(); // 送っている行メモの、返事の名前 → その返事
let textTo = null, handTo = null; // クイックボタンかパネル入力欄の文 (panel = パネル入力欄)・Hand off Main の文を送っている間の送り先。model・effort の切り替えでは null のまま (chatBusy は立つ)
let composing = false, picked = []; // picked = 最後に知らされた、欄とその選んでいる範囲。変換が自分で元の字を取り込んだ時は、変換が始まるまでに知らされない
if (isMobileUA) for (const t of ["compositionstart", "compositionend"]) document.addEventListener(t, () => { composing = t === "compositionstart"; }, true);
if (isMobileUA) document.addEventListener("selectionchange", () => { const f = document.activeElement; picked = [f, f?.selectionStart, f?.selectionEnd]; });
// スマホ: 送っている間に足した字だけを数える。input のたびに変わった所を見て、送った字か足した字かの印を付ける。返す関数は 1 回呼び、足した字だけを返す
function unsent(get) {
  let a = [...get()], mark = a.map(() => false), sel = null;
  const seen = new Map([[a.join(""), mark]]); // 取り消し・やり直しで前の字に戻った時は、その時の印に戻す
  const aim = (ev) => { const f = ev.target; sel = { f, ime: composing, over: f.selectionStart < f.selectionEnd && picked[0] === f && picked[1] === f.selectionStart && picked[2] === f.selectionEnd, was: f.value, head: f.value?.slice(0, f.selectionStart), tail: f.value?.slice(f.selectionEnd) }; };
  const step = (ev) => {
    const v = get(), b = [...v], f = ev?.target, mine = f?.value === v;
    if (mine && ev.inputType?.startsWith("history") && seen.has(v)) { a = b; mark = seen.get(v); return; }
    let i = 0, j = 0, fresh = false;
    if (mine && sel?.f === f && sel.was === a.join("") && v.length >= sel.head.length + sel.tail.length && v.startsWith(sel.head) && v.endsWith(sel.tail)) { // 選んでいた所だけが入れ替わった
      i = [...sel.head].length; j = [...sel.tail].length;
      fresh = sel.ime ? sel.over : /^insert(Text|LineBreak|From(Paste|Drop))$/.test(ev.inputType); // 打った・貼った字と、自分で選んだ所を変換で置き換えた字は、送った字と同じ字でも足した字。ほかの変換や校正は元の字を含めて入れ替える
    } else {
      const caret = mine ? [...v.slice(f.selectionEnd)].length : Infinity; // 同じ字が並ぶ所は、カーソルの位置で決める
      while (j < Math.min(a.length, b.length, caret) && a.at(-1 - j) === b.at(-1 - j)) j++;
      while (i < Math.min(a.length, b.length) - j && a[i] === b[i]) i++;
    }
    const mid = fresh ? Array(b.length - i - j).fill(true) : kept(a.slice(i, a.length - j), b.slice(i, b.length - j), mark.slice(i)); // 変換や校正は、離れた 2 か所を 1 回の input で変えることがある
    mark = [...mark.slice(0, i), ...mid, ...mark.slice(a.length - j)]; a = b; seen.set(v, mark);
  };
  document.addEventListener("beforeinput", aim, true);
  document.addEventListener("input", step);
  const take = () => { document.removeEventListener("beforeinput", aim, true); document.removeEventListener("input", step); step(); return a.filter((_, i) => mark[i]).join(""); };
  take.cuts = (v) => mark.includes(false) && get() === v; // v の欄に、抜く字が残っているか
  return take;
}
// a を b に変えた時の b の印。a から順に残っている字は元の印、ほかは足した字。残りが a の半分に届かなければ書き直しとみなし、全部を足した字にする (打った字を失うより、送った字が残る方を選ぶ)
// 比べる表は 400 万マスまで。超える長い文 (約 2,000 字から) は、元の位置から前後 W 字までの所だけを比べる。それより大きくずれた時は全部を足した字にする
function kept(a, b, mark) {
  const all = b.map(() => true);
  if (!a.length || !b.length) return all;
  const far = a.length * b.length > 4e6, W = far ? Math.floor(2e6 / a.length) : b.length, w = far ? 2 * W + 2 : b.length + 1, at = (x, y) => x * w + (far ? y - x + W : y);
  if (Math.abs(a.length - b.length) > W) return all;
  const n = new Uint32Array((a.length + 1) * w);
  for (let x = a.length; x--;) for (let y = Math.min(b.length - 1, x + W), end = far ? Math.max(0, x - W) : 0; y >= end; y--) n[at(x, y)] = a[x] === b[y] ? n[at(x + 1, y + 1)] + 1 : Math.max(n[at(x + 1, y)], n[at(x, y + 1)]);
  if (n[at(0, 0)] * 2 < a.length) return all;
  for (let x = 0, y = 0; n[at(x, y)];) if (a[x] === b[y]) all[y++] = mark[x++]; else if (n[at(x + 1, y)] >= n[at(x, y + 1)]) x++; else y++; // 0 = この先に残っている字は無い
  return all;
}
const endComposing = (...says) => { const f = document.activeElement; if (composing && (f !== ctext || says.some((s) => s?.cuts(f.value)))) f?.blur(); }; // 送った字を抜く前に、変換中の字を確定する。抜く字の無いパネル入力欄で次の文を変換している時は、そのまま続けられる
// 行メモ 1 つの、送った分の控え。返す関数は ok の時だけ、送ったひとこと・選択・写真を抜く。何も残らなければ行メモごと外す (stay = 空の行メモを残す)
function holdPin(d, k) {
  const p = d.pins.get(k), { pick } = p, imgs = d.imgs.filter((i) => i.pin === k), say = unsent(() => p.comment);
  return (ok, stay) => {
    const rest = say();
    if (!ok || d.pins.get(k) !== p) return;
    dropImgs(d, imgs);
    p.comment = rest; if (p.pick === pick) p.pick = "";
    const f = pinNode(p, k).querySelector("textarea"); if (f.value !== rest) f.value = rest;
    if (!stay && !keepPin(d, k) && ![...noteUploads].some((t) => t.p === p)) d.pins.delete(k);
  };
}
const dropImgs = (d, sent) => { for (const p of sent) { const i = d.imgs.indexOf(p); if (i >= 0) { URL.revokeObjectURL(p.url); d.imgs.splice(i, 1); } } };
let sendingOneColNotes = false; // 1 列で送り始めたら、別の返事へ移っても Fold を開いても送信を重ねない
let pageVer = null; // 読み込んだ index.html の版 (/history の x-rmv-page)
let cur = null; // 表示中の履歴 entry。latest.html だけ映している間は null (送信不可・コピーのみ)
const curName = () => cur?.name ?? "";
const canSendNotes = () => {
  if (!cur?.codex) return !!cur?.terminal;
  if (cur.codexPane || cur.name !== shownName || cur.name !== list[idx]?.name || cur.livePane !== list[idx]?.livePane) return false;
  return !cur.livePane || all.some((e) => e.codexPane && e.name === cur.livePane && e.sid === cur.sid);
};
const draftOf = (n) => { if (!drafts.has(n)) drafts.set(n, { pins: new Map(), free: "", imgs: [], ...(n.startsWith("asking-") && (isMobileUA ? { at: rowAt(cur) } : isAskTarget(cur) && { ask: cur })) }); return drafts.get(n); };
// 空のひとことでも、選んだ選択肢ボタンか写真があれば外さない (Esc 1 回で選択や写真だけの一言を失わせない)
const keepPin = (d, k) => !!d.pins.get(k)?.pick || !!d.pins.get(k)?.comment.trim() || d.imgs.some((i) => i.pin === k);
// 新しい行メモから 1 つ外す (Esc とスマホの戻る)。ひとことか写真のある行メモに当たったら止める (打った文字は消さない)
const dropPin = () => { const d = drafts.get(curName()), last = d && [...d.pins.keys()].pop(); if (last != null && !keepPin(d, last)) { d.pins.delete(last); refresh(); } };
const hasDraft = (n) => { const d = drafts.get(n ?? ""); return !!d && (d.pins.size > 0 || !!d.free.trim() || d.imgs.length > 0); };
const cut = (s, n) => { const t = s.replace(/\s+/g, " ").trim(); return t.length > n ? t.slice(0, n) + "…" : t; };
const textOf = (el) => {
  const c = el.cloneNode(true);
  c.querySelectorAll(".pin").forEach((x) => x.remove()); // 段の下の行メモ (スマホ 1 列) は引用に入れない
  if (c.classList.contains("pic")) return c.querySelector(".cap").textContent; // 比較カード: 頭の字 (『1-A 選ぶと一覧を畳む』) だけ。ファイル名は入れない
  if (c.classList.contains("para")) return [...c.children].map((line) => line.textContent).join(" ");
  // 段ごと: 比較カードは前の形の字 (頭の題・写しの選択肢ボタンは入れず、比較カードは『1-A: 説明』+ ファイル名。render.js の template.was)
  c.querySelectorAll(".qhd").forEach((x) => x.remove());
  c.querySelectorAll(".pic").forEach((x) => x.replaceWith(x.querySelector("template.was").content));
  return el.tagName === "TR" ? [...c.cells].map((td) => td.textContent.trim()).join(" | ") : (c.querySelector(".body") ?? c).textContent;
};
// 行メモの引用。描いた mermaid 図の中の <style> の字 (#mermaid-…{font…) は入れない。図の名札は残る
const quoteOf = (el) => { const c = el.cloneNode(true); c.querySelectorAll("svg style").forEach((x) => x.remove()); return cut(textOf(c), 30); };
const hhmm = (d) => d.toLocaleTimeString("ja-JP", { hour: "2-digit", minute: "2-digit", hour12: false });

// スマホ: 案表を行ごとのカードにする。DOM は表のまま、列ごとの役割の class と見出しの文字 (data-th) を足して CSS で並べる。
// 列名は決め打ちしない (人によって違う): 1 列目 = 記号 / 2 列目 = 題 / 3 列目以降で値が全部 SS・S・A〜D の列 = 右上の印 / それ以外の最後の列 = 理由 / 残りは見出しつきで 2 行目
const GRADE = /^(SS|[SABCD])[+-]?$/;
function cardify(t) {
  const heads = [...(t.tHead?.rows[0]?.cells ?? [])].map((c) => c.textContent.trim()), rows = [...t.tBodies[0].rows], n = heads.length;
  let badge = -1;
  for (let j = n - 1; j >= 2 && badge < 0; j--) if (rows.every((r) => GRADE.test(r.cells[j]?.textContent.trim() ?? ""))) badge = j;
  const reason = [n - 1, n - 2].find((j) => j >= 2 && j !== badge) ?? -1;
  t.classList.add("cards");
  rows.forEach((r) => {
    [...r.cells].forEach((c, j) => { c.className = j === 0 ? "ck" : j === 1 ? "ct" : j === badge ? "cb" : j === reason ? "cr" : "cm"; c.dataset.th = heads[j] ?? ""; });
    r.cells[1]?.insertAdjacentHTML("beforeend", '<button type="button" class="addc" aria-label="ひとことを足す" aria-pressed="false"></button>'); // 選んだカードの右下に出す (mobile.css)。字が無いので引用の字は変わらない
  });
}
// スマホ: 幅を超える罫線図・コードは、収まるまで字を小さくする (下限 9px)。下限でも収まらない物は元の大きさで横スクロールのまま (長い 1 行のコードを 9px にしても読めない)
// 幅が変わった時 (Fold の開閉) とフォントが届いた時にも測り直す
function fitPre() {
  if (!isMobileUA) return;
  for (const p of document.querySelectorAll("#reply pre:not(.mermaid)")) {
    p.style.removeProperty("--pf");
    if (p.scrollWidth <= p.clientWidth) continue;
    const cs = getComputedStyle(p), pad = parseFloat(cs.paddingLeft) + parseFloat(cs.paddingRight);
    let f = Math.floor(parseFloat(cs.fontSize) * (p.clientWidth - pad) / (p.scrollWidth - pad) * 10) / 10;
    for (; f >= 9; f = Math.round((f - 0.3) * 10) / 10) { p.style.setProperty("--pf", f + "px"); if (p.scrollWidth <= p.clientWidth) break; }
    if (f < 9) p.style.removeProperty("--pf");
  }
}
addEventListener("resize", fitPre);
document.fonts?.ready.then(fitPre);
document.fonts?.addEventListener("loadingdone", fitPre);

// 描画後の DOM に錨を付ける: data-anchor = 表示名 (2 / 2-ⅱ / 表 A)、data-pin = 返事内の通し番号 (本文は不変なので番号で同定できる)
function decorate(el, paras) {
  el.querySelectorAll(".blk").forEach((b) => {
    const a = b.classList.contains("nonum") ? b.dataset.label : b.querySelector(".num").textContent;
    if (a) b.dataset.anchor = a; // 見出しの無い番号なし段 (返事冒頭など) は従来どおり対象外
  });
  // 空行で区切った普通の段落も行バッジの対象にする (表の下の "d61: …" の段落が直前の番号段落ごとにしか選べなかった)。
  // 錨のある段は 2 つ目以降のかたまりだけ (最初のかたまりは段の行バッジと同じ)、名前は行頭の "d61:" の語、無ければ 2-段落N。
  // 錨の無い段 (返事の冒頭、Codex の返事) は全部包み、名前は返事全体の通し番号の 段落 N。ⅰ の項目・表・コードは包まない
  let n = 0;
  if (paras) el.querySelectorAll(".blk").forEach((b) => {
    const a = b.dataset.anchor;
    let paragraph, k = 1;
    // 報告カード (.rpic、render.js) の中のファイル名の行も、包む前と同じく数える (錨の無い段の『段落N』を今と同じにする)
    for (const line of b.querySelectorAll(":scope > .body > .ln:not(.item):not(.head), :scope > .body > .rpics > .rpic > .ln:not(.item), :scope > .body .pic")) {
      // 比較カード (rmv-k7u): 比較カードごとに錨 <段>-<記号>。比較カードの前の形で段落を 1 つ数えていた所 (data-np、render.js) では数えを進め、組の外の『段落N』を今と同じ名前にする
      if (line.classList.contains("pic")) { if ("np" in line.dataset) { ++k; if (!a) ++n; } paragraph = null; line.dataset.anchor = a ? `${a}-${line.dataset.k}` : line.dataset.k; continue; }
      const prev = line.previousElementSibling;
      if (paragraph && prev === paragraph) { paragraph.append(line); continue; }
      paragraph = null;
      // 錨の無い段で絵なしの比較カードのすぐ後 (空行なし) の行は、前の形ではその比較カードの段落の続き: 番号を進めず、その段落の名前を付ける。
      // 比較カードが段落を数えていない時 (前の比較カード・前の行に空行なしで続く比較カード) も同じ名前にする (錨が無く、その行だけに行メモを付けられなかった、rmv-hjc)
      const tail = !a && prev?.matches(".qset") && prev.querySelector(".pic:last-child > .nopic");
      if (tail) {
        paragraph = document.createElement("div");
        paragraph.className = "para";
        paragraph.dataset.anchor = `段落 ${n || ++n}`;
        line.before(paragraph);
        paragraph.append(line);
        continue;
      }
      if (a && !prev?.classList.contains("gap")) continue; // 空行を挟まない続きの行は前の段・項目のうち
      const key = line.textContent.match(/^([\w-]{1,16})[:：](?!\/)/)?.[1], no = ++k;
      paragraph = document.createElement("div");
      paragraph.className = "para";
      paragraph.dataset.anchor = a ? `${a}-${key ?? `段落${no}`}` : `段落 ${++n}`;
      line.before(paragraph);
      paragraph.append(line);
    }
  });
  el.querySelectorAll(".ln.item").forEach((it) => {
    const n = it.closest(".blk")?.dataset.anchor;
    const r = it.dataset.item;
    it.dataset.anchor = n ? `${n}-${r}` : r;
  });
  const isPickRow = (tr) => /^[A-E]$/.test(tr.cells[0]?.textContent.trim() ?? "");
  const pickTbls = [...el.querySelectorAll("table")].filter((t) => [...t.querySelectorAll("tbody tr")].some(isPickRow)); // Low-Load の案表
  pickTbls.forEach((t, i) => { t.dataset.ptbl = String(i); });
  el.querySelectorAll("table tbody tr").forEach((tr) => {
    const first = tr.cells[0]?.textContent.trim() ?? "";
    tr.dataset.anchor = `表 ${cut(first, 12)}`;
  });
  if (isMobileUA && el.id === "reply") pickTbls.forEach(cardify); // サイドチャットは表の行を押すと直接、青メモが開く
  el.querySelectorAll("[data-anchor]").forEach((x, i) => { x.dataset.pin = String(i); x.classList.add("pinable"); });
}

// 図のノード (flowchart / state のノード、sequence の登場人物と矢印の文言) に錨を付ける。
// data-pin = "図:<ラベル>#<返事内で同じラベルが何回目か>": 同じ返事を描き直しても同じキーになる (登場人物は上下 2 回出るので #0 / #1)
function decorateDiagrams(el) {
  const seen = new Map();
  el.querySelectorAll("pre.mermaid").forEach((pre) => {
    const svg = pre.querySelector("svg");
    if (!svg) return; // 描画に失敗した図
    if (!pre.querySelector(".mmzoom")) pre.insertAdjacentHTML("beforeend", '<button class="mmzoom" title="全画面で見る">⤢</button>');
    svg.querySelectorAll("g.node, text.actor, text.messageText").forEach((n) => {
      const label = n.textContent.replace(/\s+/g, " ").trim();
      if (!label) return; // 開始・終了の丸
      const x = n.matches("text.actor") && n.parentNode.querySelector("rect.actor") ? n.parentNode : n; // 登場人物は箱ごと
      const i = seen.get(label) ?? 0;
      seen.set(label, i + 1);
      x.dataset.anchor = `図: ${cut(label, 20)}`;
      x.dataset.pin = `図:${label}#${i}`;
      x.classList.add("pinable");
    });
  });
}

// PC では、見出しから作った行番号を表示する時だけ見出しを省く。
function pinLabel(row) {
  const anchor = row.dataset.anchor;
  if (isMobileUA) return anchor;
  const heading = row.closest(".blk.nonum[data-label]")?.dataset.label;
  if (!heading) return anchor;
  if (row.classList.contains("item")) return row.dataset.item;
  const suffix = anchor.slice(heading.length + 1);
  return row.classList.contains("para") && /^段落\d+$/.test(suffix) ? suffix : anchor;
}
function applyMarks() {
  const d = drafts.get(curName());
  document.querySelectorAll("#reply [data-pin]").forEach((x) => {
    const on = !!d?.pins.has(x.dataset.pin);
    x.classList.toggle("pinned", on);
    if (x.classList.contains("blk") || x instanceof SVGElement) return; // 段は丸番号、図のノードは赤枠 (CSS) だけ
    const opts = x.querySelectorAll(".choice"), pick = on ? d.pins.get(x.dataset.pin).pick : "";
    if (x.dataset.ch) document.querySelectorAll(`#reply [data-mirror="${x.dataset.ch}"] .choice`).forEach((c) => { const sel = !!pick && pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); }); // 比較カードの頭の選択肢ボタンの写し: 元の行と同じ印
    opts.forEach((c) => { const sel = !!pick && pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); });
    const add = x.querySelector(".addc");
    if (add) { add.classList.toggle("show", on); add.setAttribute("aria-pressed", String(on && d.pins.get(x.dataset.pin).open)); add.style.gridRow = pick ? String([...opts].findIndex((c) => c.dataset.c === pick) + 1) : ""; } // grid-row = スマホの一覧で選んだ行の右端に重ねる (PC の並びでは効かない)
    if (opts.length) return; // 選択肢ボタンの行は行バッジを出さない (行頭に行バッジが入ると選択肢ボタンが横にずれる)。印は左の赤線と選択肢ボタンの色
    const host = x.tagName === "TR" ? x.cells[0] : x.classList.contains("para") ? x.firstElementChild : x.classList.contains("pic") ? x.querySelector(".cap") : x; // 段落の行バッジは 1 行目の頭に (段落の上に行バッジだけの行を足すと本文が下にずれる)。比較カードは頭の行の頭に (比較カードの 2 段の並びを崩さない)
    if (on) host.dataset.badge = pinLabel(x); else delete host.dataset.badge;
  });
}

function stackNotes(items, gap, scrollTop, noticeBottom) {
  let floor = 0;
  return items.map(({ top, h }) => {
    let placed = top == null ? floor : Math.max(top, floor);
    // 上へ流れ切った行メモは元の位置に残し、見えるものから注意書きの下に積む。
    if (noticeBottom && placed + h > scrollTop) placed = Math.max(placed, noticeBottom + gap);
    floor = placed + h + gap;
    return placed;
  });
}

const pinNodes = new WeakMap();
let marginFrame = 0, composingPin = false;
const margin = document.getElementById("margin"), pinsEl = document.getElementById("pins"), mainEl = document.querySelector("main");
const marginResize = new ResizeObserver(() => scheduleMargin());
const pinNode = (p, k) => {
  let node = pinNodes.get(p);
  if (node) return node;
  node = document.createElement("div"); node.className = "pin";
  node.dataset.k = k;
  const b = document.createElement("b"), q = document.createElement("span"), field = document.createElement("textarea"), ps = document.createElement("button"), a = document.createElement("button"), x = document.createElement("button");
  b.textContent = p.label; b.title = p.anchor;
  if (!isMobileUA && (p.label.length > 3 || p.label !== p.anchor)) b.className = "long";
  q.className = "q"; q.textContent = `「${p.quote}」`;
  field.rows = 1; field.placeholder = "ひとこと"; field.value = p.comment;
  x.dataset.x = k; x.title = "外す"; x.textContent = "×";
  a.className = "pa"; a.dataset.pa = k; a.title = "写真・動画・PDF を添付 (欄に貼り付け・ドロップでも)";
  // ひとこと・選んだ答え・写真があれば送る。何も無ければサイド入力欄の上に引用行を出す。
  ps.className = "ps"; ps.dataset.ps = k; ps.innerHTML = '💬<span class="lbl">サイド</span>';
  updatePinSideButton(ps, askable());
  x.ariaLabel = x.title;
  node.append(b, q, field, ps, a, x); pinNodes.set(p, node);
  return node;
};
const movePin = (node, parent, before) => {
  if (node.parentElement === parent) return;
  const active = node.contains(document.activeElement) && document.activeElement instanceof HTMLTextAreaElement ? document.activeElement : null;
  const start = active?.selectionStart, end = active?.selectionEnd, direction = active?.selectionDirection;
  parent.insertBefore(node, before ?? null);
  if (active) { active.focus({ preventScroll: true }); active.setSelectionRange(start, end, direction); }
};
const marginAnchor = (entry) => document.querySelector(`#reply [data-pin="${CSS.escape(entry.k)}"]`);
const scheduleMargin = () => { if (!marginFrame) marginFrame = requestAnimationFrame(() => { marginFrame = 0; layoutMargin(); }); };
// ---- サイドチャット: 元の会話の返事 1 つについて聞く会話を、サイドチャットタブ『メイン | 💬 12:13 × | 💬 12:13 ·2 × | ＋』で読み書きする。返事 1 つから何本でも開け、サイドボタンと ＋ は押すたびに新しい 1 本 (server.ts の /side・/side/ask・/side/open・/side/send・/side/queue・/side/keep・/side/close) ----
// サイドチャットの記録・どの返事のサイドチャットか (reply)・起動を待って送る文 (queue)・上限はサーバーが持つ。画面は GET /side を読んでサイドチャットタブとサイドチャットを描くだけ (上限の数も limit で読む)。
// 置き場: 広い幅は本文エリアの右の余白に重ねる。中 (700〜899)・狭い幅・スマホは本文エリアと入れ替える (#side をヘッダーエリアの下へ動かし、CSS が #reply を隠す)
const SIDE_LABEL = { rm: "メイン", side: (ts, nth) => "💬 " + hhmm(new Date(ts)) + (nth > 1 ? " ·" + nth : ""), short: (ts, nth) => hhmm(new Date(ts)) + (nth > 1 ? "·" + nth : ""), ahead: (n) => "~" + n, wait: "待ち" }; // サイドチャットタブの文字。ts = 聞いている返事の時刻。nth = 同じ返事から開いた何本目か (server が開いた時に決め、ほかを閉じても変えない。2 本目から『·2』)。short = 入りきらない時の選んでいないサイドチャットタブ。ahead = 元の会話が進んだ数 (sideAhead)。wait = Hand off Main で送った文が元の会話に読まれるのを待っている (読まれたら server が閉じる)
const sideTs = (b) => b.replyTs ?? b.made;
// サイドチャットを開いた (made) 後に増えた、元の会話の確定した返事の数。サイドチャットは開いた時の元の会話を写して始まるので、聞いている返事の時刻でなく made から数える。仮の行 (asking-) は sid が無いので入らない。
// ponytail: 数えるのは /history にある分だけ。hook が残す全部の会話で合わせて 200 件 (hooks/stop-to-fragment.py の KEEP) より前の返事は数から抜ける
const sideAhead = (b) => all.filter((e) => e.sid === sideData.parent && !e.agent && Date.parse(e.ts) > Date.parse(b.made)).length;
const sidePost = (path, body) => fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
const sideEl = document.getElementById("side"), stabs = document.getElementById("stabs"), snote = document.getElementById("snote"), spanel = document.getElementById("spanel"), sta = spanel.querySelector("textarea"), handBtn = spanel.querySelector(".sho button");
const desktopSideTabs = () => !isMobileUA && document.documentElement.classList.contains("wide");
const sideSendBtn = spanel.querySelector(".si > button");
const sideBubble = '<i class="bubble" aria-hidden="true"></i>';
sta.placeholder = "サイドチャットに返信";
sideSendBtn.ariaLabel = sideSendBtn.title = "サイドチャットに送信";
sideSendBtn.textContent = "";
sideSendBtn.before(handBtn.parentElement);
// 本文エリアと入れ替える幅では、サイド入力欄までを画面に収めて返事の中をスクロールする。
function fitSideHeight() {
  if (spanel.hidden || !sideEl.classList.contains("on") || document.documentElement.matches(".wide:not(.sswap)")) return;
  const z = parseFloat(document.documentElement.style.zoom) || 1;
  const top = spanel.getBoundingClientRect().top + mainEl.scrollTop * z;
  let bottom = Math.min(innerHeight, mainEl.getBoundingClientRect().bottom);
  if (isMobileUA) for (const el of document.querySelectorAll("#chips, #dock")) {
    const r = el.getBoundingClientRect();
    if (r.height && r.top > top) bottom = Math.min(bottom, r.top);
  }
  spanel.style.setProperty("--side-height", Math.floor((bottom - top - 10) / z) + "px");
}
const resize = new ResizeObserver(fitSideHeight);
for (const el of document.querySelectorAll("main, #stabs, #snote, #chips, #dock")) resize.observe(el);
window.addEventListener("resize", fitSideHeight);
let sideData = null, sideTab = 0, sideFor = null, sideErr = "", sideFull = null, sideFit = {}, sideOnNow = false; // sideTab 0 = メイン。sideFor = 最後に読んだ時の表示中の行。sideFull = 上限で断られた時の注意書き { name: 断られた返事の行, say: サーバーの文 } (＋ かサイドボタンを押した時だけ。サイドチャットの一覧と『閉じる』を添える)
let sideDrawn = {}; // 今見えているサイドチャットタブの会話と一覧
let sideJustSent = null, sideHeld = null; // サイドチャットを触った直後の ⌘+Enter を止める印と、出している知らせの 1 行 (sideHold)
const sidePending = new Map(); // "<親>:<番号>@<made>" → この画面から送ったが、まだ返事の記録に出ていない文 [{ text, after: 積んだ時のそのサイドチャットの最後の記録の name }] (サイドチャットに自分の吹き出しとして出しておく。queue にある間は queue の方で出す)。made を付けるのは青行メモと同じ (番号は閉じると使い直す)
// 引用行・青行メモとサイド入力欄の書きかけは sessionStorage にも持つ (同じタブで読み直すと戻る。閉じたタブ・別の端末には残らない)。書き込めない時は画面のメモリだけで動く
const sideQuotes = new SessionMap("rmx.side.quotes"); // "<親>:<番号>@<made>" → サイド入力欄の上の引用行 { text: 送る時に頭へ付ける 1〜2 行目, label: 引用行の字 }。× で外す。サイドチャットタブを替えてもサイドチャットごとに残る
const sideDrafts = new SessionMap("rmx.side.drafts"); // "<親>:<番号>@<made>" → サイド入力欄の書きかけ。サイドチャットタブを替えると入れ替える (引用を入れたサイド入力欄の字が別のサイドチャットへ送られないように)
// 青行メモ (rmv-pka): サイドチャットの返事の行・選択肢ボタンを押すと、そのサイドチャットのサイド入力欄の上に積む。"<親>:<番号>@<made>" → [{ key, label, quote, pick, comment }]
// made (サイドチャットを作った時刻) を付けるのは、server が閉じたサイドチャットの番号を使い直すため (閉じたサイドチャットの青行メモが同じ番号の新しいサイドチャットに出ない)。青行メモの key = "<返事の name>#<data-pin>" (name はミリ秒つきのファイル名)
// 青行メモの中身 (青メモ・選んだ選択肢ボタン) を書き換えたら save() を呼ぶ (入れ子の中身を変えただけでは sessionStorage に書かない)
const sidePins = new SessionMap("rmx.side.pins");
for (const [k, v] of [...sidePins]) if (!/^[^:]+:\d+@.+$/.test(k) || !Array.isArray(v) || !v.every((p) => p && ["key", "label", "quote", "pick", "comment"].every((f) => typeof p[f] === "string"))) sidePins.delete(k); // 形の合わない物は捨てる
const sideKeyFor = (b, parent = sideData.parent) => `${parent}:${b.n}@${b.made}`;
const sideCur = () => sideData?.branches.find((b) => b.n === sideTab);
let sideShown = null; // サイド入力欄に今出している書きかけの "<親>:<番号>@<made>"
const askingPins = new Set(); // サイドボタンを押した行メモ ("<行>\0<行メモ>")。POST の返事・sideLoad・行メモを消す (drop) が済むまで押せない (server は押すたびに新しく開くので、二重押しで 2 本開かない・同じ文を 2 回送らないための止め)
let sideOpening = false; // ＋ の POST と sideLoad を待っている。待つ間はどの返事の ＋ も押せない (二重押しで 2 本開かない)
let sideSending = false; // サイド入力欄の送信の返事を待っている (待つ間は送信を押せない)
let sideComposing = false; // サイド入力欄で変換中 (#side を動かすと変換が切れるので、その間は動かさない)
let sideReadAt = 0; // 最後に sideLoad を始めた時刻
let sideSeq = 0, sideApplied = 0; // 新しい一覧を出した後から返る古い一覧は捨てる
async function sideLoad() {
  const name = curName(), seq = ++sideSeq;
  sideReadAt = Date.now();
  let d = null;
  try { const r = await fetch(`/side?name=${encodeURIComponent(name)}`, { cache: "no-store" }); d = r.ok ? await r.json() : null; } catch {}
  if (curName() !== name || seq < sideApplied) return;
  sideApplied = seq;
  sideFor = name;
  if (d?.parent !== sideData?.parent) { sideTab = 0; sideErr = ""; } // 別の元の会話に移った: サイドチャットタブはその会話のサイドチャットに入れ替わり、メインから
  sideData = d;
  // 会話を移って最初に読めた時: その会話を離れた時に開いていたサイドチャットが今もあれば (同じ番号・同じ made)、開いたまま出す。焦点は動かさない (↑↓ で続けて移れる)。読めなかった時は印を残す
  if (sideBack && d) { const m = sideBackTo.get(d.parent), b = m && d.branches.find((x) => x.n === m.n && x.made === m.made); if (b) sideTab = b.n; sideBackTo.delete(d.parent); sideBack = false; }
  if (d && seq === sideSeq && d.all.length < d.limit) sideFull = null; // 空きができた
  if (d && seq === sideSeq) {
    const keys = new Set(d.branches.map((b) => sideKeyFor(b)));
    for (const m of [sideQuotes, sideDrafts, sidePins]) {
      for (const k of m.keys()) if (k.startsWith(d.parent + ":") && !keys.has(k)) m.delete(k);
    }
  }
  if (sideTab && !d?.branches.some((b) => b.n === sideTab)) sideTab = 0;
  renderSide();
}
// 元の会話ごとに、離れた時に開いていたサイドチャット (親 → { n, made })。画面を開いている間だけ覚える (再読み込みの後はメインから)。sideBack = 会話を移った後、まだ戻す所を見ていない。一覧が返る前に人が操作したら消す (下の capture の聞き手)
const sideBackTo = new Map();
let sideBack = false;
// 表示中の行が替わった (render.js の show): 2 秒おきの見回りを待たずに読み直す。was = 替わる前の行
let sideMoving = false; // ここから出した GET の返事を待っている。server は /side を 1 本ずつ順に返すので、↑↓ を続けて押しても同時に出すのは 1 本だけにして、返ったら最後に止まった行を読む
async function sideMove(was) {
  if (was?.name === cur?.name) return;
  if (was?.session !== cur?.session) { // 会話を離れる: 開いていたサイドチャットを覚え、メインを選んでいたら忘れる。branches が空 = 前の移動で空にしたまま、まだ読めていない (覚えた物を残す)
    if (sideData?.branches.length) { const b = sideCur(); if (b) sideBackTo.set(sideData.parent, { n: b.n, made: b.made }); else sideBackTo.delete(sideData.parent); }
    sideBack = true;
  }
  if (sideData && was?.session !== cur?.session && cur?.sid !== sideData.parent) { sideData = { ...sideData, branches: [] }; sideTab = 0; } // 別の会話へ移った: 前の会話のサイドチャットタブを先に消す (＋ は返事が来るまで残す)
  if (sideMoving) return;
  sideMoving = true;
  try { for (let name; name !== curName();) { name = curName(); await sideLoad(); } } finally { sideMoving = false; } // 失敗しても同じ行では出し直さない (見回りが拾う)
}
// #side の置き場: 広い幅で余白が足りる = main の先頭 (余白に重ねる) / 中 = ヘッダーエリア (#band) の直後 / 狭い幅・スマホ = 会話チップ (#chips) の直後 (#ask の上)。DOM は 1 つなので、幅を変えても選んだサイドチャットタブ・サイド入力欄の字が残る
function placeSide() {
  const h = document.documentElement.classList, band = document.getElementById("band");
  const [parent, before] = h.contains("wide") && !h.contains("sswap") ? [mainEl, mainEl.firstElementChild] : h.contains("narrow") ? [band, document.getElementById("ask")] : [mainEl, document.getElementById("reply")];
  if (sideComposing || (sideEl.parentElement === parent && (before === sideEl || sideEl.nextElementSibling === before))) return;
  const active = sideEl.contains(document.activeElement) && document.activeElement instanceof HTMLTextAreaElement ? document.activeElement : null;
  const start = active?.selectionStart, end = active?.selectionEnd, direction = active?.selectionDirection;
  parent.insertBefore(sideEl, before);
  if (active) { active.focus({ preventScroll: true }); active.setSelectionRange(start, end, direction); }
}
// 表示中の返事からサイドチャットを新しく開けるか。
const askable = () => sideOnNow && !!sideData && sideFor === curName() && sideData.canOpen;
function updatePinSideButton(button, ask) {
  button.disabled = !ask || askingPins.has(curName() + "\0" + button.dataset.ps);
  button.title = !ask ? "この会話ではサイドチャットを利用できません" : "この行についてサイドで聞く (本筋には送らない。送れたらカードは消える)";
  button.ariaLabel = !ask ? button.title : "サイドチャットで聞く";
}
// 待ちのサイドチャットに書き始めた (サイド入力欄の字・引用行・青行メモがある)・見ているサイドチャットの中に焦点がある: 自動で閉じるのを取りやめるよう server に知らせる。
// 欄でなくボタンの焦点も数える: 焦点を持ったまま閉じると、続けて押した ⌘+Enter が元の会話の下書きを送る。サイドチャットタブ (#stabs) のボタンは数えない (開いて見ているだけなら閉じる)
// Hand off Main の返事を待つ間は見ない (送った字がまだ欄に残っていて、自分で取りやめてしまう)。知らせられなければ、次の見回りでまた見る
function sideKeep() {
  if (sideSending) return;
  const parent = sideData?.parent, inside = spanel.contains(document.activeElement);
  for (const b of sideData?.branches ?? []) if (b.hand && ((sideDrafts.get(sideKeyFor(b)) ?? "").trim() || sideChips(b) || (inside && b.n === sideTab))) {
    b.hand = false;
    sidePost("/side/keep", { parent, n: b.n, made: b.made }).then(sideLoad, () => {});
  }
}
spanel.addEventListener("focusin", sideKeep);
// 見ているサイドチャットを触った (サイドチャットタブを押した・中を押した・字を打った): server が使っていないサイドチャットを自動で止めるまでの時間を数え直す。出したまま置いてあるだけは数えない。
// ＋ とサイドボタンは server が受けた時に数え直す。送るのは 1 本につき 1 分に 1 回まで。届かなければ次に触った時にまた送る
const sideUsedAt = new Map();
function sideUsed() {
  const b = sideCur(), k = b && sideKeyFor(b);
  if (!b || Date.now() - (sideUsedAt.get(k) ?? 0) < 60_000) return;
  const again = () => sideUsedAt.delete(k);
  sideUsedAt.set(k, Date.now());
  sidePost("/side/used", { parent: sideData.parent, n: b.n, made: b.made }).then((r) => { if (!r.ok) again(); }, again);
}
for (const type of ["pointerdown", "keydown"]) spanel.addEventListener(type, sideUsed, true);
function drawSide() {
  sideKeep();
  // 消えたサイドチャットの下にある本文エリアへ、指を離した時の click を通さない。
  const sm = spanel.querySelector(".sm");
  if (heldPaint(sm, renderSide)) return;
  const z = parseFloat(document.documentElement.style.zoom) || 1, cs = getComputedStyle(mainEl);
  // 余白 = 重ねた時の #side の幅 (reply.css の html.wide #side: 本文の内側の幅 − (measure + 20) + 40)。#side でなく main から出す (入れ替えると #side の幅が変わる)。縦のスクロールバーの分は clientWidth / offsetWidth で除く
  const w = mainEl.getBoundingClientRect().width / z * mainEl.clientWidth / (mainEl.offsetWidth || 1) - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight) - parseFloat(cs.getPropertyValue("--measure")) + 20;
  const on = rmvScreen({ type: "side", tab: sideTab, w }).sideOn; // 重ねるか入れ替えるか (html.sswap) と side-open は ui/mode.js
  if (sideComposing && !spanel.contains(document.activeElement)) sideComposing = false; // 変換中の青メモが外れた (青行メモを外した・送れて消えた・サイドチャットが消えた・サイドチャットタブを替えた): compositionend は来ない
  placeSide();
  // 本文エリアが狭い時は、話題と返事の操作の幅を確保してタブをその下に置く。
  const desktop = desktopSideTabs(), inHeader = desktop && mainEl.clientWidth >= 480;
  const tabsHost = inHeader ? document.getElementById("bar") : snote.parentElement;
  if (stabs.parentElement !== tabsHost) tabsHost.insertBefore(stabs, inHeader ? null : snote);
  stabs.toggleAttribute("data-desktop-tabs", desktop);
  if (sideFull && sideFull.name !== curName()) sideFull = null; // 別の返事へ移った
  sideOnNow = on;
  sideEl.classList.toggle("on", on);
  const ask = askable();
  document.querySelectorAll(".pin .ps").forEach((button) => updatePinSideButton(button, ask));
  const tab = on ? sideTab : 0;
  if (!on) return;
  const pins = drafts.get(curName())?.pins.size, bs = (sideData?.branches ?? []).slice().sort((a, b) => Date.parse(sideTs(a)) - Date.parse(sideTs(b)) || a.nth - b.nth || Date.parse(a.made) - Date.parse(b.made)); // 聞いている返事の時刻 → 同じ返事の何本目か → 開いた順
  // 列 = メイン | (サイドチャットタブを横に送る箱) | ＋。入りきらない時は選んでいないサイドチャットタブを時刻だけにし、なお入らなければ箱の中を横に送る (メインと ＋ は両端に残す)
  const tabLabel = (b, short) => {
    if (short && b.n !== tab) return esc(SIDE_LABEL.short(sideTs(b), b.nth));
    return sideBubble + esc(SIDE_LABEL.short(sideTs(b), b.nth));
  };
  const start = "表示中の返事のサイドを開く (押すたびに新しく開く)";
  const add = desktop
    ? `<button class="add" title="${ask ? start : "この会話ではサイドチャットを利用できません"}" aria-label="${ask ? "サイドチャットを開く" : "この会話ではサイドチャットを利用できません"}"${ask && !sideOpening ? "" : " disabled"}>＋</button>`
    : sideData?.herdr || sideData?.rex ? `<button class="add" title="${start}"${sideData.canOpen && !sideOpening ? "" : " disabled"}>＋</button>` : "";
  const main = desktop && !bs.length ? "" : `<button data-n="0" class="${tab ? "" : "cur"}">${SIDE_LABEL.rm}${pins ? `<small>${pins}</small>` : ""}</button>`;
  const tabs = (short) => main + '<span class="sl">'
    + bs.map((b) => { const ahead = sideAhead(b); return `<button data-n="${b.n}" class="${b.n === tab ? "cur" : ""}${b.hand ? " hand" : ""}" title="${esc(b.replyHead ? `${hhmm(new Date(sideTs(b)))} の返事「${headText(b.replyHead)}」` : "")}${b.why ? esc(" " + b.why) : ""}${ahead ? ` 元の会話はこの後 ${ahead} 返事進んでいる` : ""}${b.hand ? " 元の会話に読まれたら閉じる" : ""}">${tabLabel(b, short)}${ahead ? `<span class="ah">${SIDE_LABEL.ahead(ahead)}</span>` : ""}${b.state === "gone" ? '<span class="st">止まった</span>' : b.state === "failed" ? '<span class="st">失敗</span>' : b.hand ? `<span class="st">${SIDE_LABEL.wait}</span>` : ""}${sidePins.get(sideKeyFor(b))?.length ? `<small class="bn" title="青い札 (このサイドへ送る)">${sidePins.get(sideKeyFor(b)).length}</small>` : ""}<span class="x" data-x="${b.n}" title="この枝を止める">×</span></button>`; }).join("")
    + "</span>" + add;
  const set = (el, h) => { if (el.dataset.h !== h) { el.dataset.h = h; el.innerHTML = h; } }; // 2 秒ごとの読み直しで、変わっていない所は描き直さない (押している途中のサイドチャットタブを消さない)
  if (!heldPaint(stabs, renderSide)) { // 押している間に描き直す・横に送ると、押し下げたボタンが指の下から無くなって click が出ない
    sideDrawn = { session: cur?.session, data: sideData };
    const whole = tabs(false), fitKey = whole + stabs.clientWidth;
    if (sideFit.key !== fitKey) { set(stabs, whole); const sl = stabs.querySelector(".sl"); sideFit = { key: fitKey, short: !!sl && sl.scrollWidth > sl.clientWidth }; }
    set(stabs, sideFit.short ? tabs(true) : whole);
    const sl = stabs.querySelector(".sl"), c = sl?.querySelector(".cur");
    if (c && (c.offsetLeft < sl.scrollLeft || c.offsetLeft + c.offsetWidth > sl.scrollLeft + sl.clientWidth)) sl.scrollLeft = c.offsetLeft - (sl.clientWidth - c.offsetWidth) / 2; // 選んだサイドチャットタブを見える所へ
  }
  const why = sideHeld?.at === snote ? sideHeld.say : sideErr || sideFull?.say;
  const noteHeld = heldPaint(snote, renderSide); // 押している間は、閉じるのも中身を替えるのも離した後
  if (!noteHeld) snote.hidden = !why;
  if (!noteHeld) set(snote, !why ? "" : `<span class="why">${esc(why)}</span>${sideFull ? '<button data-off title="この注意書きを閉じる">閉じる</button><div class="ls">' + (sideData?.all ?? []).map((x) => `<span>${esc(x.parentName)} ${esc(SIDE_LABEL.side(x.ts, x.nth))}<button data-p="${esc(x.parent)}" data-n="${x.n}" data-made="${esc(x.made ?? "")}" title="この枝を止める">×</button></span>`).join("<br>") + "</div>" : ""}`); // 一覧は最大 15 行。狭い幅で下の帯に隠れないよう、高さを抑えて中を送る (reply.css の #snote .ls)
  const b = bs.find((x) => x.n === tab);
  spanel.hidden = !b;
  if (!b) return;
  const key = sideKeyFor(b);
  if (sideShown !== key) { sideShown = key; sta.value = sideDrafts.get(key) ?? ""; } // サイドチャットタブを替えた: そのサイドチャットの書きかけに入れ替える
  const sq = sideQuotes.get(key), chip = spanel.querySelector(".sq");
  chip.hidden = !sq;
  set(chip, sq ? `${sideBubble}<span>${esc(sq.label)}</span><button title="引用を外す (送る文に付けない)">×</button>` : "");
  fitSideHeight();
  set(spanel.querySelector(".sh"),
    `${sideBubble}<b>${esc(b.replyHead ? headText(b.replyHead) : "サイドチャット")}</b><span>${esc(hhmm(new Date(sideTs(b))))} の返事</span>`);
  const q = b.queue ?? [], pk = sideKeyFor(b), names = b.msgs.map((m) => m.name), all = sidePending.get(pk) ?? [];
  // 記録を古い順に見て、その記録より前に積んだ文 (after が新しい 10 件に無ければ全部の記録より前) から、依頼と字が同じ文 (無ければ頭が合う最初の文) を探し、そこまで前を全部消す。記録の依頼文は hook が頭から切り詰める。
  // 前の文も消すのは、1 本のサイドチャットへ送った文は送った順に届き、続けて送った文が 1 回の返事にまとめて答えられると記録の依頼は後の文だけになるため。残した前の文はその記録の後に積んだ事にする (控えを書き戻すので、次の描き直しで同じ記録が後ろの文に当たらないように)
  // ponytail: 並びは画面が POST の返事を受け取った順。返事が逆の順に着く・答えの記録が画面に着く前に次を送ると外れ得る。同じ字を忙しい間に続けて送ると 1 つ残る (閉じれば消える)。直すなら server が届いた順の番号と受けた記録の name を返す
  let pend = all;
  b.msgs.forEach((m, i) => { const p = (m.prompt ?? "").trim(); if (!p) return;
    const before = (t) => (t.after ? names.indexOf(t.after) : -1) < i, eq = pend.findIndex((t) => before(t) && t.text.trim() === p);
    const k = eq >= 0 ? eq : pend.findIndex((t) => before(t) && t.text.trim().startsWith(p));
    if (k >= 0) pend = pend.slice(k + 1).map((t) => (before(t) ? { ...t, after: m.name } : t)); });
  sidePending.set(pk, pend);
  const wait = pend.filter((t) => !q.some((x) => t.text.startsWith(x.text))).map((t) => t.text); // queue に残る文は queue の方 (理由つき) で出す
  const prev = sm.dataset.h;
  // .a に返事の name (青行メモの key) と青行メモに出す時刻を書く: 字が同じで name・時刻だけ替わった時も描き直す
  set(sm, b.msgs.map((m) => (m.prompt ? `<div class="q">${esc(m.prompt)}</div>` : "") + `<div class="a" data-name="${esc(m.name ?? "")}" data-at="${esc(sideAt(b, m))}">${renderLowLoad(m.body ?? "")}</div>`).join("")
    + wait.map((t) => `<div class="q wait">${esc(t)}</div>`).join("")
    + q.map((x) => `<div class="q wait">${esc(x.text)}</div>` + (x.why ? `<p class="why">${esc(x.why)}${x.state === "sending" ? ` <button data-qa="retry" data-id="${esc(x.id)}" data-side="${esc(pk)}">もう一度送る</button><button data-qa="drop" data-id="${esc(x.id)}" data-side="${esc(pk)}">捨てる</button>` : ""}</p>` : "")).join("")
    + (b.state === "starting" ? `<p class="why">起動中…${q.length ? " 立ち上がったら送る" : ""}</p>` : b.state === "failed" ? `<p class="why">起動に失敗した: ${esc(b.why ?? "")}</p>` : b.state === "gone" ? `<p class="why">止まった: ${esc(b.why ?? "")}</p>` : ""));
  if (sm.dataset.h !== prev) { // 描き直した時だけ: 本文エリアと同じ錨を付け、図を描き、下端へ
    sm.querySelectorAll(":scope > .a").forEach((a) => decorate(a, true));
    const nodes = sm.querySelectorAll("pre.mermaid:not([data-processed])");
    if (nodes.length) window.mermaid?.run({ nodes }).catch(() => {}); // mermaid は module で後から入る。まだなら字のまま (次に描き直した時に描く)
    sm.scrollTop = sm.scrollHeight;
  }
  // 青行メモ: 押した行の印・選んだ選択肢ボタンの印・サイド入力欄の上の列。青行メモの箱は使い回し、親が違う時だけ足す (描き直しで書きかけの字・焦点・変換が切れない)
  const bk = sideKeyFor(b), bpins = sidePins.get(bk) ?? [], sp = spanel.querySelector(".sp"), live = new Set();
  const picked = new Set();
  sm.querySelectorAll(".a [data-pin]").forEach((row) => {
    const p = bpins.find((x) => x.key === `${row.closest(".a").dataset.name}#${row.dataset.pin}`);
    row.classList.toggle("pinned", !!p);
    const cs = [...row.querySelectorAll(".choice"), ...(row.dataset.ch ? row.closest(".a").querySelectorAll(`[data-mirror="${row.dataset.ch}"] .choice`) : [])]; // 比較カードの頭の写しも元の行と同じ印
    if (row.classList.contains("ln")) {
      const plus = row.querySelector(".choices .addc");
      if (plus) {
        if (p?.pick) picked.add(p);
        plus.disabled = !p;
        plus.classList.toggle("show", !!p);
        plus.setAttribute("aria-pressed", String(!!p && (!p.pick || sideNotesOpen.has(p) || !!p.comment.trim())));
      }
    }
    cs.forEach((c) => { const sel = !!p?.pick && p.pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); });
  });
  for (const p of bpins) {
    // 選択だけなら青メモを閉じる。元の行が履歴から外れた場合は、ここから取り消せるように残す。
    if (picked.has(p) && !sideNotesOpen.has(p) && !p.comment.trim()) continue;
    sideNotesOpen.add(p);
    const n = spNode(p, bk), pk = n.querySelector(".pk"), say = p.pick ? `→ ${p.pick}` : "";
    if (pk.textContent !== say) pk.textContent = say;
    live.add(n);
    if (n.parentElement !== sp) sp.append(n);
  }
  const gone = [...sp.children].filter((n) => !live.has(n)), had = gone.some((n) => n.contains(document.activeElement));
  gone.forEach((n) => n.remove());
  if (had) sta.focus({ preventScroll: true }); // 焦点のあった箱が消えると焦点は body に落ち、次の ⌘+Enter がまとめ送信枠の『送信』を押す。送っている間に別の所へ移った焦点は奪わない
  sp.hidden = !live.size;
  sideButtons();
}
// サイドチャットの引用行・青行メモに送る物があるか: 引用行 (サイドボタン)・青行メモのどれか (サイド入力欄の字は見ない)
const sideChips = (b) => !!sideQuotes.get(sideKeyFor(b)) || !!sidePins.get(sideKeyFor(b))?.length;
const sideLast = (b) => b.msgs.findLast((m) => (m.body ?? "").trim()); // サイドチャットの最後の返事 (msgs は古い順)
// サイド入力欄を空と見なして Hand off Main できるか: 送り先 (b.reply) があり、引用行・青行メモかサイドチャットの返事が 1 つでもある。語を打った時もこれで決める
const sideCanHand = (b) => !!b?.reply && (sideChips(b) || !!sideLast(b));
function sideButtons() {
  const b = sideCur();
  sideSendBtn.disabled = sideSending;
  handBtn.disabled = sideSending || busyAt(cur) || !b?.reply || !(sta.value.trim() || sideCanHand(b)); // サイド入力欄が空でもサイドチャットに返事があれば押せる。返事がまだ無いサイドチャットはサイド入力欄の字か引用行・青行メモが要る
}
// 青行メモに出す返事の時刻: 同じサイドチャットに同じ分の返事がほかにもあれば秒まで
const sideAt = (b, m) => { const d = new Date(m.ts), hm = hhmm(d); return b.msgs.some((x) => x !== m && (x.body ?? "").trim() && hhmm(new Date(x.ts)) === hm) ? d.toLocaleTimeString("ja-JP", { hour12: false }) : hm; };
// 送る 1 行: 元の会話の行メモの行 (pinLine) の頭に返事の時刻『14:02 の返事の 決めること-ⅰ「問い…」→ B ひとこと』
const sidePinText = (p) => pinLine(p.label, p.quote, [p.pick, p.comment.trim()].filter(Boolean).join(" "));
const sideNewPin = (row) => { const a = row.closest(".a"); return { key: `${a.dataset.name}#${row.dataset.pin}`, label: `${a.dataset.at} の返事の ${row.dataset.anchor}`, quote: cut(textOf(row), 30), pick: "", comment: "" }; }; // label は作った時に決める (送る文は押した時に見た形のまま)
const sideUnpin = (bk, p) => { const left = (sidePins.get(bk) ?? []).filter((x) => x !== p); if (left.length) sidePins.set(bk, left); else sidePins.delete(bk); renderSide(); };
const spNodes = new WeakMap();
// 『＋』の開閉は送信内容に含めない。送信中に開いても、送れた選択が残らないようにする。
const sideNotesOpen = new WeakSet();
// 青行メモの箱: 頭の行『14:02 2-ⅱ「引用」→ 選んだ選択肢ボタン ×』と青メモ。Enter だけでは改行しない (PC。Shift+Enter で改行)。Esc はひとことも選んだ選択肢ボタンも無ければ外し、あれば青行メモを残してサイド入力欄へ移る (body に落とすと次の ⌘+Enter がまとめ送信枠の『送信』を押す)
function spNode(p, bk) {
  let n = spNodes.get(p);
  if (n) return n;
  n = document.createElement("div"); n.className = "spin";
  n.innerHTML = '<b></b><span class="qt"></span><em class="pk"></em><button type="button" title="外す">×</button><textarea rows="1" placeholder="ひとこと"></textarea>';
  n.querySelector("b").textContent = p.label.replace(" の返事の ", " "); n.querySelector("b").title = p.label;
  n.querySelector(".qt").textContent = `「${p.quote}」`;
  const f = n.querySelector("textarea");
  f.value = p.comment;
  f.addEventListener("input", () => { p.comment = f.value; sidePins.save(); sideButtons(); });
  f.addEventListener("keydown", (ev) => {
    if (!isMobileUA && ev.key === "Enter" && !ev.shiftKey && !ev.metaKey && !ev.ctrlKey && !ev.isComposing) return ev.preventDefault();
    if (ev.key !== "Escape" || ev.isComposing) return;
    ev.preventDefault(); ev.stopPropagation(); // 外へ流さない (欄の外の Esc は元の会話の行メモを外す)
    if (p.pick || p.comment.trim()) sta.focus({ preventScroll: true }); else sideUnpin(bk, p);
  });
  n.querySelector("button").addEventListener("click", (ev) => { if (sideMoved(ev)) return; sideUnpin(bk, p); sta.focus({ preventScroll: true }); }); // 字があっても外す
  spNodes.set(p, n);
  return n;
}
const sideFocusPin = (p, bk) => { const f = spNode(p, bk).querySelector("textarea"); if (!f.isConnected) return; f.focus({ preventScroll: true }); f.scrollIntoView({ block: "nearest" }); f.setSelectionRange(f.value.length, f.value.length); };
// サイドチャットの返事の行を押す: 青行メモが無ければ足して、その青メモに焦点。もう一度押すと、ひとことも選んだ選択肢ボタンも無ければ外し、あれば青メモに焦点を戻す (本文エリアの選択肢ボタン・Esc と同じ keepPin の側)
function sidePinRow(row) {
  const b = sideCur();
  if (!b || !row.dataset.pin) return;
  const bk = sideKeyFor(b), all = sidePins.get(bk) ?? [], key = `${row.closest(".a").dataset.name}#${row.dataset.pin}`, p = all.find((x) => x.key === key);
  if (p && !p.pick && !p.comment.trim()) return sideUnpin(bk, p);
  if (p) {
    if (!sideNotesOpen.has(p)) { sideNotesOpen.add(p); renderSide(); }
    return sideFocusPin(p, bk);
  }
  const np = sideNewPin(row);
  sidePins.set(bk, [...all, np]);
  renderSide();
  row.scrollIntoView({ block: "nearest" }); // 青行メモの列が増えると .sm が縮み、押した行が下に隠れる
  sideFocusPin(np, bk);
}
// サイドチャットの返事の選択肢ボタンを押す (本文エリアの pickChoice と同じ): その行の青行メモが無ければ作って選ぶ。同じ選択肢ボタン = 選びを外す、別の選択肢ボタン = 置き換え。
// 選びもひとことも無くなったら青行メモごと外す。焦点は移さない (スマホでキーボードを出さない)。比較カードの頭の写しは元の行として押す
function sidePickChoice(btn) {
  const b = sideCur(), m = btn.closest("[data-mirror]"), row = m ? btn.closest(".a").querySelector(`.ln[data-ch="${m.dataset.mirror}"]`) : btn.closest("[data-pin]");
  if (!b || !row?.dataset.pin) return; // 錨の無い返事では何もしない
  const bk = sideKeyFor(b), key = `${row.closest(".a").dataset.name}#${row.dataset.pin}`, c = btn.dataset.c;
  let all = sidePins.get(bk) ?? [], p = all.find((x) => x.key === key);
  if (!p) { p = sideNewPin(row); all = [...all, p]; }
  p.pick = p.pick === c ? "" : c;
  if (!p.pick && !p.comment.trim()) all = all.filter((x) => x !== p);
  if (all.length) sidePins.set(bk, all); else sidePins.delete(bk);
  renderSide();
}
// 送れた後: 送る前に取った青行メモ (同じ物) で、送っている間に字が変わっていない物だけ消す。外して作り直した青行メモ・書き換えた青行メモは残す
const sideDropSent = (bk, snap) => { const left = (sidePins.get(bk) ?? []).filter((p) => !snap.some(([q, s]) => q === p && JSON.stringify(p) === s)); if (left.length) sidePins.set(bk, left); else sidePins.delete(bk); };
// ＋・サイドボタンを断られた: 上限なら注意書き (一覧と『閉じる』つき)、ほかは理由の 1 行
async function sideRefused(r, name) {
  const say = await r.text(), full = r.headers.has("x-rmv-side-limit");
  sideFull = full ? { name, say } : null;
  sideErr = full ? "" : say;
}
const sideFullOff = () => { sideFull = null; sideErr = ""; renderSide(); }; // sideErr = 一覧の × が効かなかった理由
// 画面に出した枝だけを閉じる。別の端末で番号を使い直していたら、サーバーが 409 を返す。
async function sideClose(parent, b) {
  const key = sideKeyFor(b, parent);
  try {
    const r = await sidePost("/side/close", { parent, n: b.n, made: b.made });
    sideErr = r.ok ? "" : await r.text();
    if (r.ok) {
      for (const m of [sideDrafts, sideQuotes, sidePins, sidePending]) m.delete(key);
      const current = sideCur();
      if (current && sideKeyFor(current) === key) sideTab = 0;
      if (sideShown === key) sideShown = null;
    }
  } catch (e) { sideErr = e.message ?? String(e); }
  return sideLoad();
}
stabs.addEventListener("click", async (ev) => {
  const pn = +(ev.target.closest("button[data-n]")?.dataset.n ?? 0), made = (d) => d?.branches.find((b) => b.n === pn)?.made;
  // 押している間に、表示中の会話が替わった・押したサイドチャットが消えた・同じ番号の別のサイドチャットに替わった: 見えていた物と違う物に効くので、何もしない (離した後に今の列を描く)
  // 別の部品の上で押し始め、替わった先のタブや × が指の下に来た時も同じ。一覧の行 (at) は新着の本文を取る間に先へ進むので、表示中だった物 (shown) と比べる
  if ((ev.detail && replyPress && !keepsRecipient(replyPress.shown, cur)) || sideDrawn.session !== cur?.session || (pn && (sideDrawn.data?.parent !== sideData?.parent || made(sideDrawn.data) !== made(sideData)))) return;
  const x = ev.target.closest(".x");
  if (x) {
    const b = sideDrawn.data?.branches.find((b) => b.n === pn);
    if (b) return sideClose(sideDrawn.data.parent, b);
    return;
  }
  const add = ev.target.closest(".add");
  if (add) {
    const name = ev.detail && replyPress ? replyPress.name : curName();
    if (ev.detail && !all.some((e) => e.name === name)) return;
    sideJustSent = SIDE_TOUCHED;
    if (sideOpening) return;
    if (sideFull?.name === name && !sideData?.rex) return sideFullOff(); // もう一度 ＋: 上限の注意書きを閉じる。Rex の会話は、今までどおり開くのを試す
    sideOpening = true; renderSide(); // 開いたサイドチャットが列に出るまで ＋ を灰色に (drawSide)。server は押すたびに新しく開く
    try {
      const r = await sidePost("/side/open", { name });
      if (curName() === name) { if (r.ok) { sideTab = (await r.json()).n; sideErr = ""; sideFull = null; } else await sideRefused(r, name); }
      await sideLoad();
    } finally { sideOpening = false; renderSide(); } // 断られた・別の返事へ移った・通信が投げた時も戻す
    return;
  }
  const t = ev.target.closest("button[data-n]");
  if (t) { sideTab = +t.dataset.n; renderSide(); sideUsed(); if (sideTab) sideLoad(); }
});
snote.addEventListener("click", async (ev) => {
  if (ev.target.closest("button[data-off]")) return sideFullOff();
  const x = ev.target.closest("button[data-p]");
  if (!x) return;
  if (ev.detail && !sideData?.all.some((b) => b.parent === x.dataset.p && b.n === +x.dataset.n && b.made === x.dataset.made)) return;
  return sideClose(x.dataset.p, { n: +x.dataset.n, made: x.dataset.made });
});
// 届いたか分からない文: 『もう一度送る』= 待ちに戻す / 『捨てる』= 送らない。パスのリンクは元の会話の返事と同じく既定アプリで開く
spanel.addEventListener("click", async (ev) => {
  if (sideMoved(ev)) return ev.preventDefault(); // 押している間に別のサイドチャットに替わった (別の部品の上で押し始めた時も)
  const qa = ev.target.closest("button[data-qa]");
  if (qa) {
    const parent = sideData?.parent, n = sideTab, b = sideData?.branches.find((x) => x.n === n), pk = b && sideKeyFor(b);
    if (qa.dataset.side !== pk) return; // 押している間に別のサイドチャットに替わった: 見えていた物と違う物に効くので、何もしない
    const t = b?.queue?.find((x) => x.id === qa.dataset.id)?.text;
    if (t == null) return;
    if (qa.dataset.qa === "drop" && t) sidePending.set(pk, (sidePending.get(pk) ?? []).filter((x) => !x.text.startsWith(t))); // 捨てた文は待ちの吹き出しからも消す
    const r = await sidePost("/side/queue", { parent, n, id: qa.dataset.id, act: qa.dataset.qa });
    spanel.querySelector(".sw").textContent = r.ok ? "" : await r.text();
    return sideLoad();
  }
  const message = ev.target.closest(".sm .a");
  if (message && ev.detail && ev.target.closest("[data-pin], .choice") && !sideCur()?.msgs.some((m) => (m.name ?? "") === message.dataset.name)) return;
  const plus = ev.target.closest(".sm .a .choices .addc");
  if (plus) {
    const row = plus.closest("[data-pin]"), b = sideCur();
    if (!row || !b) return;
    const p = sidePins.get(sideKeyFor(b))?.find((x) => x.key === `${row.closest(".a").dataset.name}#${row.dataset.pin}`);
    if (p?.pick && sideNotesOpen.has(p) && !p.comment.trim()) {
      sideNotesOpen.delete(p);
      renderSide();
    } else if (p) sidePinRow(row);
    return;
  }
  const ch = ev.target.closest(".sm .a .choice");
  if (ch) return sidePickChoice(ch);
  const cb = ev.target.closest(".sm .cpbtn");
  if (cb) return copyWithFeedback(cb, cb.previousElementSibling.textContent.replace(/\n$/, "")); // コードブロックの ⧉ は元の会話の返事と同じ (下の button の除けより先に受ける)
  if (!ev.target.closest(".sm") || openPathLink(ev)) return;
  // 選択肢ボタンの隙間・リンク・ボタン・欄・画像や動画・図の拡大と、文字の選択中は青行メモにしない (元の会話の返事の click と同じ除け)
  if (ev.target.closest(".choices, a, button, input, textarea, iframe, .media, .pin, .mmzoom") || String(getSelection())) return;
  const row = ev.target.closest(".a [data-pin]");
  if (row) sidePinRow(row);
});
// サイドチャットの『送信』『Hand off Main』『＋』と行メモのサイドボタン (送る中身あり) をボタンで押した後は、焦点がどの欄にも無く (↑↓ ですぐ会話を移れるように、欄へは移さない)、続けて押した ⌘+Enter が元の会話の下書きを送る。
// そこで、ほかのキーかクリックが来るまでの間の ⌘+Enter を 1 回だけ止めて、1 行で知らせる。印は押した時に付ける (返事を待つ間と、送れなかった時も止まる)
// at = 1 行を出す所の順。字が画面の中に見える最初の所に出す: サイドチャットの知らせの行 → サイドチャットタブの下 (元の会話を見ている間) → まとめ送信枠の『送信』の横 (ページを送ってある時)
const sideWhy = spanel.querySelector(".sw"), akmsg = document.getElementById("akmsg"), aknote = document.getElementById("aknote");
// 短い返事ではまとめ送信枠が下端に届かない。知らせを除いて収まる時だけ下に足す。
if (!isMobileUA) {
  const tray = document.getElementById("tray");
  const positionMessage = new ResizeObserver(() => {
    if (tray.hidden) return;
    if (akmsg.textContent) akmsg.hidden = true;
    const below = akmsg.textContent && mainEl.scrollHeight <= mainEl.clientHeight;
    akmsg.hidden = false;
    akmsg.style.order = below ? "2" : "";
    tray.style.bottom = below ? "auto" : "";
  });
  for (const el of [mainEl, document.getElementById("reply"), tray, akmsg]) positionMessage.observe(el);
}
const SIDE_HELD = { say: "サイドの送信の直後なので送っていません。もう一度押すと送ります", at: [sideWhy] }, SIDE_TOUCHED = { say: "サイドを触った直後なので送っていません。もう一度押すと送ります", at: [sideWhy, snote, aknote] };
for (const t of ["keydown", "pointerdown", "click"]) document.addEventListener(t, (ev) => { // capture: 途中で止められるキーも拾う
  if (ev.repeat || ["Meta", "Control", "Shift", "Alt"].includes(ev.key)) return; // 修飾キーだけの打鍵と押しっぱなしは操作に数えない
  // 会話へ戻った後に操作した人を、遅れて返った一覧でサイドチャットへ移さない。会話を移る ↑↓ と会話の行を押すのは操作に数えない。覚えた物 (sideBackTo) は残す
  if (t === "keydown" ? !moveKey(ev) : t === "click" && !ev.target.closest?.("[data-s], [data-session], [data-peer], [data-note]")) sideBack = false;
  if (t !== "pointerdown") sideUnsay(); // 押し下げた時に消すと下の行がずれて、そのクリックが外れる
  if (!(ev.key === "Enter" && (ev.metaKey || ev.ctrlKey) && !ev.shiftKey)) sideJustSent = null; // ⇧⌘Enter はサイドボタンを押したのと同じ扱い (クリックと同じく消し、送る時は askSide が付け直す)
}, true);
// 1 行を消し、そこに元からあった字 (送れなかった理由など) に戻す。サイドチャットタブの下は drawSide が描く
function sideUnsay() {
  const h = sideHeld;
  if (!h) return;
  sideHeld = null;
  if (h.at === snote) drawSide(); else if (h.at.textContent === h.say) h.at.textContent = h.was;
}
// 画面の中に見えているか (画面の外・隠れている・上に貼り付いたヘッダーエリアの下なら false)
const onScreen = (el) => { const r = el.getBoundingClientRect(); return [r.top + 1, r.bottom - 1].every((y) => el.contains(document.elementFromPoint((r.left + r.right) / 2, y))); };
function sideSay({ say, at }) {
  if (sideTab) drawSide(); // 番号だけ替わってサイドチャットがまだ出ていない一瞬なら先に開く (後から開くと行メモが『送信』の列へ移り、その横に出した字が画面の下へ外れる)
  for (const el of at) {
    sideUnsay();
    sideHeld = { say, at: el, was: el.textContent, tab: sideTab };
    if (el === snote) drawSide(); else el.textContent = say;
    if (onScreen(el)) return; // 見えなければ次の所
  }
  if (sideTab && at.length > 1) { mainEl.scrollTop = 0; sideSay({ say, at: [snote] }); } // どこも見えない: 開いたサイドチャットを先頭へ戻して、サイドチャットタブの下に出す (サイドボタンを押した行までページを送ったままサイドチャットに入れ替わる幅。元の会話を見ている間は動かさない)
}
// 描き直しの後も 1 行を残す: 待つ間に止めてからサイドチャットタブが替わったら、見える所へ出し直す。ほかの字に書き換わっていたら、その字を控えて出し直す (『送信』のボタンの後は、送れなかった理由が 1 行に替わる)
function renderSide() {
  drawSide();
  const h = sideHeld;
  if (!h || h.say === SIDE_HELD.say) return;
  if (h.tab !== sideTab) sideSay(SIDE_TOUCHED);
  else if (h.at !== snote && h.at.textContent !== h.say) { h.was = h.at.textContent; h.at.textContent = h.say; }
}
// ui/list.js の ⌘+Enter がまとめ送信枠の『送信』を押す手前で呼ぶ。止めたら true。送れる下書きが無い時は止めない (『もう一度押すと送ります』が嘘になる)
function sideHold() {
  const mark = sideJustSent, hold = !!mark && hasDraft(curName()) && !document.getElementById("send").disabled;
  sideJustSent = null;
  if (hold) sideSay(mark);
  return hold;
}
// サイドチャットへ送る: 青行メモの行 → 引用行の 2 行 (サイドボタン) → サイド入力欄の字。引用とサイド入力欄の字は続けて読む 1 つの問いなので、青行メモの行はその前に置く。空の部分は入れない。button = 『送信』のボタンから来た時
async function sideSend(button = false) {
  if (sideHandWord(sta.value)) return sideHandoff(true); // サイド入力欄に『handoff main』とだけ打った: Hand off Main を押したのと同じ (語はどこにも送らない)
  const b = sideCur(), typed = sta.value, n = sideTab, parent = sideData?.parent;
  if (!b || !parent || sideSending) return;
  const key = sideKeyFor(b), sq = sideQuotes.get(key), made = b.made, pins = sidePins.get(key) ?? [], snap = pins.map((p) => [p, JSON.stringify(p)]);
  const text = [...pins.map(sidePinText), sq?.text, typed.trim() ? typed : ""].filter(Boolean).join("\n");
  if (!text) return; // 字も引用行・青行メモも無い時だけ止める
  if (button) sideJustSent = SIDE_HELD;
  sideSending = true; renderSide();
  const why = spanel.querySelector(".sw");
  try {
    const r = await sidePost("/side/send", { parent, n, made, text }); // made: 別の端末で閉じて同じ番号で開き直されたサイドチャットなら server が 409 で断る (青行メモ・引用・サイド入力欄は全部残る)
    if (r.ok) {
      const pend = { text, after: b.msgs.at(-1)?.name ?? "" };
      sidePending.get(key)?.push(pend) ?? sidePending.set(key, [pend]);
      if (sideQuotes.get(key) === sq) sideQuotes.delete(key);
      sideDropSent(key, snap);
      if ((sideDrafts.get(key) ?? "") === typed) { sideDrafts.set(key, ""); if (sideShown === key) sta.value = ""; } // 送っている間に足した字は残す
      if (why.textContent === sideHeld?.say) sideHeld.was = ""; else why.textContent = ""; // 送っている間に止めた知らせは残す
    } else why.textContent = await r.text(); // 送れなかった文はサイド入力欄に残す
  } catch (e) { why.textContent = `送れなかった: ${e.message ?? e}`; }
  finally { sideSending = false; }
  sideLoad();
}
// 『Hand off Main』: 引用行・青行メモ・サイド入力欄の文とサイドチャットの最後の返事の全文 (切らない) を、サイドチャットを起こした元の会話の返事の行 (b.reply) へ元の会話の送信と同じ /send で送り、元の会話へ移る。
// 送り先は curName() でなく b.reply (古い行を表示中でも親そのものへ届く)。サイド入力欄が空なら頭の行と最後の返事だけ。返事がまだ無いサイドチャットは引用行・青行メモかサイド入力欄の文が要る。送れなければ移らず、サイド入力欄の文を残して理由を出す
const SIDE_HANDOFF = "Hand off Main"; // ボタンの字 (替えるならここ 1 か所)
// サイド入力欄の全体が『handoff main』だけか: 空白・ハイフン・中黒と大文字小文字を無視し、カタカナの『ハンドオフメイン』も当てる。文の中に含むだけ・後ろに文が続く形は当てない
const sideHandWord = (s) => /^(handoffmain|ハンドオフメイン)$/.test(s.toLowerCase().replace(/[\s\-‐・･]/g, ""));
const sideHandoffText = (b, said) => {
  const last = sideLast(b), ahead = sideAhead(b);
  return [`【サイドから】(${hhmm(new Date(sideTs(b)))} の返事のサイド)`, ahead && `(このサイドを開いた後、元の会話は返事 ${ahead} つぶん進んでいる)`, said, ...(last ? [`サイドの最後の返事 (${hhmm(new Date(last.ts))}):`, `「${last.body.trim()}」`] : [])].filter(Boolean).join("\n"); // サイド入力欄も引用行・青行メモも空なら空行を挟まない
};
handBtn.textContent = SIDE_HANDOFF;
handBtn.title = "青い札・引用の札・欄の文とサイドの最後の返事を本筋の会話へ送り、メインのタブへ戻る。元の会話に読まれたら、このサイドチャットは閉じる。欄が空でも押せる (欄に handoff main とだけ打って送っても同じ)";
// word: サイド入力欄に打った語から来た時。語は本文に入れず、サイド入力欄が空で押したのと同じ扱いにする。押せないサイドチャットなら、サイドチャットへも送らずサイド入力欄の字を残して理由を出す
async function sideHandoff(word = false) {
  const b = sideCur(), raw = sta.value, typed = word ? "" : raw, n = sideTab, parent = sideData?.parent;
  const why = spanel.querySelector(".sw");
  if (word && !sideSending && b && !sideCanHand(b)) { why.textContent = b.reply ? "サイドに返事がまだ無いので、Hand off Main で本筋へ送る物が無い" : "この枝は送り先の本筋の返事が分からないので、Hand off Main できない"; return; }
  if (!b?.reply || !parent || sideSending || busyAt(cur)) return;
  const key = sideKeyFor(b), sq = sideQuotes.get(key), pins = sidePins.get(key) ?? [], snap = pins.map((p) => [p, JSON.stringify(p)]);
  const said = [...pins.map(sidePinText), sq?.text, typed.trim() ? typed : ""].filter(Boolean).join("\n"); // 『送信』と同じ並び
  if (!said && !sideLast(b)) return; // 引用行・青行メモもサイド入力欄の字もサイドチャットの返事も無い (押せないサイドチャット)
  const mark = word ? null : { ...SIDE_TOUCHED };
  if (mark) sideJustSent = mark;
  sideSending = true; handTo = cur; renderSide(); renderSend(); renderChat();
  try {
    const r = await fetch("/send", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: b.to ?? b.reply, text: sideHandoffText(b, said), focus: false, side: { parent, n, made: b.made } }) }); // side: 読まれたら閉じるサイドチャット (server が控える)
    if (r.ok) {
      if (mark && sideJustSent === mark) sideJustSent = null; // 送れたら元の会話へ移るので止めない。待つ間に押した別のサイドボタン・＋ の印は残す
      if (sideQuotes.get(key) === sq) sideQuotes.delete(key);
      sideDropSent(key, snap);
      if ((sideDrafts.get(key) ?? "") === raw) { sideDrafts.set(key, ""); if (sideShown === key) sta.value = ""; } // 打った語も消す。送っている間に足した字は残す
      why.textContent = "";
      // 送る間に足した物が残っていれば、自動で閉じるのを取りやめる。sideKeep は今見ている会話しか見ないので、別の会話へ移っていてもここで知らせる
      if ((sideDrafts.get(key) ?? "").trim() || sideQuotes.get(key) || sidePins.get(key)?.length) sidePost("/side/keep", { parent, n, made: b.made }).catch(() => {});
      if (sideCur() && sideKeyFor(sideCur()) === key) sideTab = 0; // 押したサイドチャットを見ている時だけ元の会話へ (サイドチャットは、元の会話に読まれてから server が閉じる)
    } else why.textContent = (await r.text()) || String(r.status); // 送れなかった引用行・青行メモと文は残す
  } catch (e) { why.textContent = `送れなかった: ${e.message ?? e}`; }
  finally { sideSending = false; handTo = null; }
  renderSide(); renderSend(); renderChat();
  sideLoad(); // 待ちの印を出す
}
handBtn.addEventListener("click", (ev) => { if (!sideMoved(ev)) sideHandoff(); });
// サイドチャットで聞く文: 1 行目 = どの返事のどこか / 2 行目 = 指した行の全文 / 3 行目 = 選んだ選択肢ボタンとひとこと / 📎 = その行メモの写真のパス (1 行 1 枚)
const sideMessage = (p, k, d) => [`【サイドで聞く】${cur?.ts ? `${hhmm(new Date(cur.ts))} の返事の ` : ""}${p.anchor}`, `「${p.full ?? p.quote}」`, [p.pick, p.comment.trim()].filter(Boolean).join(" "),
  ...d.imgs.filter((i) => i.pin === k && i.path).map((i) => `📎 ${i.path}`)].filter(Boolean).join("\n");
// ⇧⌘Enter (Ctrl+Shift+Enter、ui/list.js が呼ぶ) = 行メモのサイドボタンを押したのと同じ。赤メモの中ならその行メモ、どの欄にも焦点が無ければ一番新しい行メモ (Esc が外す順)。
// ほかの欄の中と、サイドボタンが出ていない行メモ (サイドチャットを開けない・選択肢ボタンだけで選んで赤メモが無い・送っている途中) では何もしない
function sideKey(t) {
  const inPin = t.closest?.(".pin");
  if (!inPin && t.closest?.("input, textarea, [contenteditable]")) return;
  const d = drafts.get(curName()), k = inPin ? inPin.dataset.k : d && [...d.pins.keys()].pop(), p = k != null && d?.pins.get(k);
  if (!p?.open || !askable() || askingPins.has(curName() + "\0" + k)) return;
  if (inPin) t.blur?.(); // 焦点を赤メモに残さない (↑↓ ですぐ会話を移れる)。送る物が無い時は askSide がサイド入力欄へ入れる
  askSide(k);
}
// 行メモのサイドボタン : 送る中身 (ひとこと・選んだ答え・写真) が 1 つでもあれば、押すたびに新しいサイドチャットを開き、立ち上がったら送る。何も無ければ送らず、サイド入力欄の上に引用行を出し、空のサイド入力欄に焦点を置く。
// どちらもサイドチャットタブへ切り替え、送れた・引用行に移った行メモを 1 つだけ消す (元の会話の下書きのほかの行メモ・全体メモ欄・行メモに付いていない写真には触らない)。送れなければ残す
async function askSide(k) {
  const name = curName(), d = drafts.get(name), p = d?.pins.get(k), ak = name + "\0" + k;
  if (!p || askingPins.has(ak)) return;
  const text = sideMessage(p, k, d), say = keepPin(d, k);
  const uploading = () => [...noteUploads].some((t) => t.p === p), now = () => JSON.stringify([p.pick, p.comment, d.imgs.filter((i) => i.pin === k)]);
  const sent = uploading() ? null : now(); // null = 送った文に入っていない写真がある
  const held = isMobileUA && say ? holdPin(d, k) : null;
  // 送れなかった時の控え (chat.js の sentKeep)。押した時の会話で作る。note は渡さない: 一番下の行の × が、聞いていないほかの行メモまで消す
  const owner = d.ask ?? draftOwner(cur), notice = { to: owner, key: chatDraftKey(owner), label: chatNames.get(cur.session) ?? chipLabels.get(cur.session) ?? cur.session, number: ++noticeNumber, via: p, texts: [d], tray: d };
  const drop = () => { // 押した時のままの行メモだけを消す。待つ間に外した・付け直した・書き換えた・写真を足した物は残す
    if (held) { // スマホ: 送った分だけを抜き、待つ間に足した分を残す
      endComposing(); held(true, curName() === name && d.pins.size === 1 && document.activeElement === document.getElementById("free")); drafts.save();
      if (curName() === name) refresh();
      return;
    }
    if (d.pins.get(k) !== p || uploading() || now() !== sent) return;
    if (sendingNotes.has(name)) return; // 元の会話へ送っている途中に下書きを変えると、『送信中に編集した』扱いになり、送れたほかの行メモが残る
    if (curName() === name && d.pins.size === 1 && document.activeElement === document.getElementById("free")) return; // 最後の 1 つが消えるとまとめ送信枠ごと隠れ、書いている全体メモ欄の焦点と変換が落ちる
    d.pins.delete(k); trimImgs(d); drafts.save();
    if (curName() === name) refresh();
  };
  if (say) sideJustSent = SIDE_TOUCHED; // 送らない時はサイド入力欄へ焦点が入る
  askingPins.add(ak); renderSide();
  try {
    let r = null, j = null, noReply = false;
    try { r = await sidePost("/side/ask", say ? { name, text } : { name }); if (r.ok) j = await r.json(); } catch (e) { noReply = true; if (!say || curName() === name) sideErr = `送れなかった: ${e.message ?? e}`; }
    const key = j && sideKeyFor(j, j.parent), ok = !!j && j.state !== "failed"; // failed = 受け付けたが起動できなかった: 送れていない
    if (j && say) { // ponytail: made の無い返事 (入れ替える前の server) は鍵が「…@undefined」になり、記録が着くまで吹き出しが出ない。server を再起動すれば揃う
      const pend = { text, after: sideData?.parent === j.parent ? sideData.branches.find((x) => x.n === j.n && x.made === j.made)?.msgs.at(-1)?.name ?? "" : "" };
      sidePending.get(key)?.push(pend) ?? sidePending.set(key, [pend]);
    }
    if (ok && say) { keepSent(notice.key, notice.to, notice.number, p); renderChat(); }
    if (curName() !== name) { // 遅れて返った: 別の返事へ移っていたら切り替えない。引用行は出していないので、送らなかった行メモは残す
      if (ok && say) drop();
      if (!j && say) { // 断られた・通信が切れた: 本文の上には出せないので、元の会話の『送れず』にする
        keepFail({ ...notice, reason: `サイドチャットへ送れませんでした: ${noReply ? "通信が切れました" : (await r.text().catch(() => "")) || r.status}`, unconfirmed: noReply || sendUnsure(r) });
        renderChat();
      }
      return;
    }
    if (r && !r.ok) await sideRefused(r, name); // 上限・起動の失敗: 理由を出し、行メモは残す
    if (!j) {
      if (!sideFull) return renderSide();
      renderSide(); if (!onScreen(snote)) mainEl.scrollTop = 0; // 下の行で押すと、注意書きは本文の先頭に出て見えない幅がある: 断られた時の 1 回だけ先頭へ戻す (読み直しでは動かさない)。GET /side を待つ前に戻す: 遅い間に人が送った位置を、後から先頭へ戻さない
      await sideLoad(); // 上限の一覧は今のサイドチャットで出し直す
      return;
    }
    sideErr = ""; sideFull = null; sideTab = j.n;
    if (!say) sideQuotes.set(key, { text: text.split("\n").slice(0, 2).join("\n"), label: `${cur?.ts ? hhmm(new Date(cur.ts)) + " の返事の " : ""}${p.anchor} 「${cut(p.full ?? p.quote, 20)}」` }); // 別の行のサイドボタンは引用行を入れ替える。サイド入力欄に書きかけた字は残す
    await sideLoad();
    if (ok) drop();
    if (!say && sideCur() && sideKeyFor(sideCur()) === key && !spanel.hidden) { sta.focus(); sta.setSelectionRange(sta.value.length, sta.value.length); }
  } finally { held?.(false); askingPins.delete(ak); renderSide(); } // 行メモを消すまで止める (sideLoad の間に ⇧⌘Enter でもう一度押せない)
}
sideSendBtn.addEventListener("click", (ev) => { if (!sideMoved(ev)) sideSend(true); });
spanel.querySelector(".sq").addEventListener("click", (ev) => { if (ev.target.closest("button") && !sideMoved(ev)) { sideQuotes.delete(sideShown); renderSide(); sta.focus(); } });
sta.addEventListener("input", () => { if (sideShown) sideDrafts.set(sideShown, sta.value); sideButtons(); });
// 変換中 (サイド入力欄と青行メモの青メモ) は #side を動かさない (動かすと変換が切れる)
spanel.addEventListener("compositionstart", (ev) => { if (ev.target.matches?.("textarea")) sideComposing = true; });
spanel.addEventListener("compositionend", () => { sideComposing = false; });
// サイドチャットの中の ⌘+Enter (Ctrl+Enter) は、焦点が欄でもボタンでも、変換中でも、送る物が無くても外へ流さない (document の ⌘+Enter はまとめ送信枠の『送信』を押す)。
// 送るのは焦点がサイド入力欄か青行メモの青メモで、変換中でない時だけ。⇧ 付きは何も送らない (外へ流すと元の会話の行メモをサイドチャットへ送る)
spanel.addEventListener("keydown", (ev) => {
  if (ev.key !== "Enter" || !(ev.metaKey || ev.ctrlKey)) return;
  ev.preventDefault(); ev.stopPropagation();
  if (!ev.isComposing && !ev.shiftKey && ev.target.matches?.("textarea")) sideSend();
});
addEventListener("resize", renderSide);
setInterval(() => { if (sideFull || sideTab || !sideData || curName() !== sideFor || sideData?.branches.some((b) => b.hand || b.state === "starting" || b.state === "stopping" || (b.state === "live" && (b.queue?.length || Date.now() - sideReadAt >= 60_000)))) sideLoad(); }, 2000); // 上限の注意書きが出ている間 (ほかの端末で空きができたら消す)・サイドチャットを開いている間・表示中の行の分をまだ読めていない時 (GET の失敗も)・元の会話に読まれるのを待つサイドチャットがある間・起動中のサイドチャットか、送る文の残る動いているサイドチャットがある間だけ読み直す。動いているサイドチャットがあるだけの時は 60 秒に 1 回 (server が自動で止めた時に『止まった』を付ける) (止まった・失敗したサイドチャットに残る文は、もう送られない)
// スマホの段の下の赤メモ: 中身に合わせて伸びる指定 (field-sizing) の無いブラウザだけ、高さを字に合わせる。上限 (40vh) は ui/mobile.css のまま
const fieldGrows = CSS.supports("field-sizing", "content");
function fitPinNote(field) {
  if (fieldGrows || !field.closest("#reply")) return;
  const at = mainEl.scrollTop;
  field.style.height = "auto"; // 字が減った時に縮める
  field.style.height = `${field.scrollHeight + field.offsetHeight - field.clientHeight}px`;
  if (mainEl.scrollTop !== at) mainEl.scrollTop = at; // 測る間だけ縮むので、本文エリアの位置を戻す
}
function layoutMargin() {
  if (composingPin) { if (document.activeElement?.closest?.(".pin")) return; composingPin = false; } // 変換中の赤メモごと返事が描き直されると compositionend が届かない (段の下の赤メモは #reply の中)。赤メモに焦点が無ければ変換は終わっている
  const d = drafts.get(curName()), desktop = document.documentElement.classList.contains("wide"); // wide は narrow と同時に付かない (ui/mode.js)
  if (margin.hidden === desktop) margin.hidden = !desktop;
  // 測る値 (getBoundingClientRect) は html の zoom を掛けた見た目の px、書く style.top / height と scrollTop は掛ける前の px。z で割って揃える (2026-11-15 user「X軸がずれる」: zoom 0.9 で行メモが行より上、1.2 で下に出ていた)
  const z = parseFloat(document.documentElement.style.zoom) || 1, h = (node) => node.getBoundingClientRect().height / z;
  const available = desktop && margin.getBoundingClientRect().width / z >= 160;
  const entries = d ? [...d.pins].filter(([, p]) => p.open).map(([k, p]) => ({ k, p })) : []; // 選択肢ボタンだけで選んだ行メモ (open でない) は赤メモを出さない
  const mainRect = mainEl.getBoundingClientRect(), placed = [], fallback = [];
  const inline = isMobileUA && penFold && !document.documentElement.classList.contains("split"); // スマホ 1 列でまとめ送信枠を開いていない間は、段の本文の末尾に置く
  entries.forEach((entry) => {
    entry.node = pinNode(entry.p, entry.k);
    const into = inline && marginAnchor(entry);
    const field = entry.node.querySelector("textarea");
    field.placeholder = into ? `${entry.p.anchor} へのひとこと` : "ひとこと";
    if (into) { // 段 (.blk) の本文の末尾。段の外 (冒頭など) は返事の直下の塊の後ろ
      const host = into.closest(".blk")?.querySelector(":scope > .body") ?? into.closest(".blk");
      if (host) movePin(entry.node, host); else { const top = into.closest("#reply > *") ?? into; movePin(entry.node, top.parentElement, top.nextSibling); }
      fitPinNote(field);
      return;
    }
    if (isMobileUA && !fieldGrows && entry.node.parentElement !== pinsEl) field.style.height = ""; // 段の下から右パネルへ移す時は、合わせた高さを持ち込まない
    const anchor = available && marginAnchor(entry);
    if (anchor && anchor.getBoundingClientRect().height > 0) {
      entry.anchor = anchor; entry.top = (anchor.getBoundingClientRect().top - mainRect.top) / z + mainEl.scrollTop;
      placed.push(entry);
    } else fallback.push(entry);
  });
  const live = new Set(entries.map((entry) => entry.node));
  [...margin.children, ...pinsEl.children, ...document.querySelectorAll("#reply .pin")].forEach((node) => { if (!live.has(node)) { marginResize.unobserve(node); node.remove(); } });
  rmvScreen({ type: "margin", pins: d?.pins.size ?? 0, fallback: fallback.length }); // 赤メモを出さない行メモだけの時も、下のまとめ送信枠は 1 行に畳む
  // ponytail: 既存行メモを並べ替えず、新規行メモだけ文書順の位置へ差し込む。
  placed.sort((a, b) => a.anchor === b.anchor ? 0 : (a.anchor.compareDocumentPosition(b.anchor) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1)).forEach((entry) => { movePin(entry.node, margin, [...margin.children].find((n) => (+n.style.top || 0) > entry.top)); marginResize.observe(entry.node); });
  fallback.forEach((entry) => {
    movePin(entry.node, pinsEl); marginResize.observe(entry.node);
  });
  const scroll = mainEl.scrollTop;
  const noticeBottom = placed.length && !snote.hidden && !document.documentElement.classList.contains("sswap")
    ? scroll + (snote.getBoundingClientRect().bottom - mainRect.top) / z : 0;
  if (noticeBottom) mainEl.addEventListener("scroll", scheduleMargin);
  else mainEl.removeEventListener("scroll", scheduleMargin);
  const tops = stackNotes(placed.map((entry) => ({ top: entry.top, h: h(entry.node) })), 4, scroll, noticeBottom);
  tops.forEach((top, i) => { const v = `${top}px`; if (placed[i].node.style.top !== v) placed[i].node.style.top = v; });
  const height = placed.length ? `${tops[tops.length - 1] + h(placed[placed.length - 1].node) + 32}px` : "0px";
  if (margin.style.height !== height) margin.style.height = height;
  margin.hidden = !placed.length;
  renderSide(); // メインの未送信バッジの数・幅の境目・行メモのサイドボタン
}

let penFold = isMobileUA && !document.documentElement.classList.contains("split"); // スマホ: まとめ送信枠を畳んでいる
// 外れた行メモの写真も外す (その場で詰める: 積んでいる途中の addImages が同じ配列を持っている)
const trimImgs = (d) => { for (let i = d.imgs.length - 1; i >= 0; i--) if (d.imgs[i].pin != null && !d.pins.has(d.imgs[i].pin)) { URL.revokeObjectURL(d.imgs[i].url); d.imgs.splice(i, 1); } };
function renderDockDestination() {
  const label = document.getElementById("cto");
  const noteTarget = isMobileUA &&
    document.body.matches(".pen, .dsend.chat-closed") ? document.getElementById("note-destination") : null;
  label.textContent = noteTarget?.title || label.dataset.chatName || "";
  // 送り先ハイライト: 送り先を選んでいる間だけ見出しを塗る。行メモの宛先を出している間は、選んだ会話の名前ではないので塗らない
  const pinned = !noteTarget?.title && !!label.dataset.destPin;
  label.parentElement.classList.toggle("dest-pin", pinned);
  // Bot の知らせを開いている間の名前は知らせの物で、選んだ会話ではない
  label.title = (pinned && !label.dataset.notice ? "選んだ会話: " : "") + label.textContent;
}
function renderTray() {
  const d = drafts.get(curName());
  const tray = document.getElementById("tray");
  tray.hidden = !d || !d.pins.size;
  if (isMobileUA || !tray.hidden) {
    if (isMobileUA) {
      let dest = document.getElementById("note-destination");
      if (!dest) {
        dest = Object.assign(document.createElement("span"), { id:"note-destination" });
        document.getElementById("pfold").after(dest);
        const fit = () => {
          if (!dest.clientWidth) return;
          const letters = Array.from(dest.title);
          dest.textContent = dest.title;
          for (let n = letters.length - 1; n > 0 && dest.scrollWidth > dest.clientWidth; n--) {
            dest.textContent = letters.slice(0, Math.ceil(n/2)).join("") + "…" + letters.slice(letters.length - Math.floor(n/2)).join("");
          }
        };
        new ResizeObserver(fit).observe(dest);
        dest.fit = fit;
      }
      const entry = all.find(e => e.name === curName()) ?? cur;
      dest.title = entry?.bot ? entry.bot : chipLabels.get(entry?.session) || entry?.repo || entry?.session || "送り先なし";
      dest.setAttribute("aria-label","送信先 " + dest.title);
      dest.fit();
    }
    tray.dataset.count = d?.pins.size || 0; // 赤メモを開いていない行も含む
    for (const [id, label] of [["copy", "コピー"], ["send", "元の会話へ送信"], ["pfold", "まとめ送信枠を畳む"], ["fattach", "写真・動画・PDF を添付"]]) {
      const button = document.getElementById(id);
      button.setAttribute("aria-label", label);
      if (!button.title) button.title = label;
    }
  }
  if (isMobileUA) { // 畳んでいる間 (penFold) はスマホ下部バーに『赤ペン N』を出す。まとめ送信枠が空になったら畳みも解く
    if (tray.hidden) penFold = !document.documentElement.classList.contains("split"); // 行メモが無くなったら初めの形に戻す: 1 列は畳んだ形 (段の下に書く)、2 列はまとめ送信枠を開く形
    const s = rmvScreen({ type: "tray", shown: !tray.hidden, penFold });
    const dpen = document.getElementById("dpen"), fold = document.getElementById("pfold");
    const count = d?.pins.size || 0;
    if (count || dpen.dataset.session !== curName()) dpen.ariaExpanded = "false";
    dpen.dataset.session = curName();
    dpen.querySelector("b").textContent = fold.dataset.count = String(count);
    fold.ariaLabel = (s.split ? "" : "赤" + count + "、") + "まとめ送信枠を畳む";
    dpen.ariaLabel = dpen.title = (count ? count + "件、" : "") +
      (s.pen || dpen.ariaExpanded === "true" ? "まとめ送信枠を畳む" : "まとめ送信枠を開く");
    renderDockDestination();
    backSync(); // 行メモの数だけ戻るの印を積む
  } // スマホ: 赤ペン中は右パネルをまとめ送信枠に入れ替える (パネル入力欄と 2 段に積まない)
  scheduleMargin();
  const free = document.getElementById("free");
  const sharedKey = sharedNoteDraftKey();
  if (d && sharedKey) {
    d.freeKey = sharedKey;
    d.free = readChatDraft(sharedKey);
  }
  if (free.value !== (d?.free ?? "")) free.value = d?.free ?? "";
  if (d) {
    trimImgs(d);
    d.pins.forEach((p, k) => {
      const n = d.imgs.filter((i) => i.pin === k).length, a = pinNode(p, k).querySelector(".pa");
      a.textContent = n ? String(n) : "";
      a.setAttribute("aria-label", n ? `添付 ${n} 件` : "写真・動画・PDF を添付");
      a.classList.toggle("on", n > 0);
    });
  }
  if (isMobileUA) {
    drafts.save();
    const clip = document.getElementById("fattach"), count = d?.imgs.filter(i => i.pin == null).length || 0;
    clip.dataset.files = count || "";
    clip.ariaLabel = count ? "添付 " + count + " 件" : "写真・動画・PDF を添付";
  }
  const fimgs = document.getElementById("fimgs");
  fimgs.hidden = !(d?.imgs.length);
  fimgs.innerHTML = d?.imgs.map((p, i) => `<span class="cimg">${thumb(p)}${p.pin != null ? `<i class="pk">${esc(d.pins.get(p.pin)?.anchor ?? "")}</i>` : ""}<button data-i="${i}" title="外す">×</button></span>`).join("") ?? "";
  renderSend();
  renderFail();
  document.getElementById("send").title = cur?.bot ? "Bot の会話へ手紙で送る" : cur?.codex ? "Codex の会話のキューに積む (文字だけ)" : cur?.terminal ? "返事を出した端末へ打ち込む" : "この返事は Orca / herdr の外で出たので送れません。";
}
// 同じ端末か同じ会話へ、ほかの送信が終わっていないか。端末へ 2 つ続けて打つと 1 通につながって届く
const sameEnd = (a, b) => !!a && !!b && (a.session === b.session || (!!a.sid && a.sid === b.sid));
// PC・2 列のクイックボタン・パネル入力欄の送信・Hand off Main を止める (1 列は sendingOneColNotes と chatBusy で止める)
const busyAt = (to) => !oneCol() && [textTo, handTo, ...sendingNotes.values()].some((e) => sameEnd(e, to));
// まとめ送信を止める。スマホの幅のパネル入力欄の送信では止めない
const textBusy = () => (sameEnd(textTo, cur) && !(isMobileUA && textTo.panel)) || (!oneCol() && sameEnd(handTo, cur));
function renderSend() {
  document.getElementById("send").disabled = sendingOneColNotes || sendingNotes.has(curName()) || textBusy() || !canSendNotes();
  sideButtons();
}
const dropOldAsk = () => { const n = curName(), at = drafts.get(n)?.at; if (at && at !== rowAt(cur)) drafts.delete(n), draftOf(n); }; // 全体メモの字は会話の鍵で持つので、空の下書きを作り直せば出る
// PC: 依頼の行の名前は /clear の後も同じ。行メモを書いた後に端末の会話が替わったら、次の会話へ『送信』で送らないよう、送る文と同じ形の字にして今の会話のパネルの下書きへ移す (送れなかった行メモは元の会話の下書きへ)
const noteTyping = () => !!document.activeElement?.matches(".pin textarea, #free");
const slotOf = (d) => [...drafts].find(([, x]) => x === d)?.[0]; // 切り離した下書きは鍵が替わるので、名前でなく中身で探す
// press = 本文を押した時 (番号・選択肢ボタン)。ここから次の依頼の行メモになるので、移すのを待つ前の行メモは、行の名前でない鍵へ切り離す (同じ下書きに足すと、消えるか混ざる)
function notesToPanel(key, d, e, failed) {
  const text = message(d, e);
  writeChatDraft(key, [readChatDraft(key), text].filter(Boolean).join("\n"));
  const pictures = d.imgs.filter((i) => i.pin == null); // 行メモの写真は、送る時と同じく字の中のパスの行になる
  if (pictures.length) panelImgs.set(key, [...panelImgs.get(key) ?? [], ...pictures]);
  dropImgs(d, d.imgs.filter((i) => i.pin != null));
  noteMoved(key, d, failed && text);
}
function keepOldNotes(press = false) {
  let moved = false;
  // スマホの依頼の行は次の依頼で行メモを捨てる (dropOldAsk)。送れなかった物だけは、元の会話のパネルの下書きへ移して残す (全体メモの字はもうそこにある)
  if (isMobileUA) for (const f of sentKeep.values()) for (const x of f.notes ?? []) {
    if (slotOf(x.d) != null || !(x.d.pins.size || x.d.imgs.length)) continue;
    if (x.d.pins.size) notesToPanel(f.key, { ...x.d, free: "" }, x.e);
    else panelImgs.set(f.key, [...panelImgs.get(f.key) ?? [], ...x.d.imgs]);
    f.notes = f.notes.filter((y) => y !== x);
    noteMoved(f.key, x.d);
    renderImgs(); // 移した写真を、見えないまま次の送信に付けない
  }
  for (const [n, d] of [...drafts]) {
    if (!d.ask) continue;
    const name = d.ask.name, key = chatDraftKey(d.ask), latest = latestAt(d.ask.session), apart = n !== name, here = n === curName();
    if (!apart && (!latest || chatDraftKey(latest) === key || tsOf(latest) < tsOf(d.ask))) continue; // 依頼の記録が消えて返事が出るまでの間は、前の会話の行が一番新しく見える
    if (here && !press && (noteTyping() || heldPaint(document.getElementById("tray"), renderChat) || heldPaint(margin, renderChat))) continue; // 打っている欄を消すと、続きの数字キーがクイックボタンとして次の会話へ届く。窓を離れている間も欄は残し、欄を離れてから移す (それまでに送っても server が止める)。『送信』や 📎 を押している間も待つ (消すと click が出ず、止めた理由も、写真を選ぶ窓も出ない)
    const wait = sendingNotes.has(name) || sendingId === key || (fileTo?.d === d && !fileTo.closed) || [...noteUploads].some((t) => t.d === d) || (panelComposing && key === draftSession); // 送っている途中の行メモは、届けば消え、届かなければ送り終わりの描き直しで移る。同じ会話へパネル入力欄の文を送っている間は、送った文とつながるので待つ。写真は、選ぶ窓を閉じて預け終わるまで待つ。足す先の欄で変換している間は、変換が切れるので待つ
    if (wait && !(here && press)) continue;
    if (wait) {
      let slot = `${n}#`;
      while (drafts.has(slot)) slot += "#";
      drafts.set(slot, d);
    } else if (hasDraft(n)) {
      notesToPanel(key, d, d.ask, sentKeep.get(key)?.failed?.includes(d));
      if (!sentKeep.has(key)) keepUnsent(key, d.ask);
    }
    drafts.delete(n);
    moved = true;
    if (here) refresh();
  }
  return moved;
}
const moveOldNotes = (press) => { if (keepOldNotes(press)) renderChat(); }; // 移した時だけ描き直す (押している途中のボタンを差し替えない)
document.addEventListener("focusout", () => setTimeout(moveOldNotes));
const refresh = () => { dropOldAsk(); applyMarks(); renderTray(); };

// 赤ペンで送る 1 行『決めること-ⅰ「問い…」→ 選択肢ボタンの字 ひとこと』。サイドチャットの青行メモ (sidePinText) も同じ形で、頭に返事の時刻が付く
const pinLine = (anchor, quote, say) => `${anchor}「${quote}」${say ? `→ ${say}` : ""}`;
function message(d, e = cur) {
  const head = e?.ts ? `【赤ペン】(${hhmm(new Date(e.ts))} の返事へ)` : "【赤ペン】";
  // 行メモの写真はその行メモの行の直下に 1 行 1 枚のパスで置く (クリップボードの [Image #N] ではどの行メモの写真か届かない)
  // 選んだ選択肢ボタンの字は赤メモに入れず、送る時にひとことの前へ付ける (『→ 選択肢ボタンの字 ひとこと』)
  const pins = [...d.pins].flatMap(([k, p]) => { const say = [p.pick, p.comment.trim()].filter(Boolean).join(" "); return [pinLine(p.anchor, p.quote, say), ...d.imgs.filter((i) => i.pin === k).map((i) => `  📎 ${i.path}`)]; });
  return [head, ...pins, d.free.trim()].filter(Boolean).join("\n");
}

async function copyWithFeedback(button, text, label = "⧉", done = "✓", failed = "×") {
  let feedback = done;
  try {
    if (navigator.clipboard?.writeText) await navigator.clipboard.writeText(text);
    else {
      // HTTP では Clipboard API が無いので、クリック中にブラウザのコピーを実行する。
      const active = document.activeElement;
      const field = document.createElement("textarea");
      field.value = text;
      field.readOnly = true;
      field.style.cssText = "position:fixed;top:0;left:0;opacity:0";
      document.body.append(field);
      try {
        field.select();
        if (!document.execCommand("copy")) feedback = failed;
      } finally {
        field.remove();
        active?.focus({ preventScroll: true });
      }
    }
  } catch {
    feedback = failed;
  }
  button.textContent = feedback;
  setTimeout(() => (button.textContent = label), 1200);
}

// パスのリンク: 普通のクリックで既定アプリ (open 型) / ⌥クリックで Finder に表示 (open 型も /file 型も)。⌥クリックの既定動作 (Chromium はリンク先をダウンロードする) は止める。元の会話の返事とサイドチャットの返事で使う
function openPathLink(ev) {
  const pa = ev.target.closest("a"), pp = pa?.dataset.open ?? (ev.altKey && pa?.getAttribute("href")?.startsWith("/file?p=") ? new URL(pa.href).searchParams.get("p") : null);
  if (!pp) return false;
  ev.preventDefault();
  fetch("/open", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ p: pp, reveal: ev.altKey }) })
    .then(async (res) => { if (!res.ok) pa.title = await res.text(); }, (e) => { pa.title = String(e); }); // 失敗は title に出す
  return true;
}
const openPin = (d, k, t, open = true) => {
  d.pins.set(k, { anchor: t.dataset.anchor, label: pinLabel(t), quote: quoteOf(t), full: textOf(t).replace(/\s+/g, " ").trim(), comment: "", pick: "", open }); // full = 行の全文 (サイドチャットで聞く文の 2 行目)。pick = 選んだ選択肢ボタンの字 (← → で行き来しても選択肢ボタンの印と赤メモの頭を描き直せる)。open = 赤メモを出す
  sideTab = 0; // サイドチャットを見ている間に行メモを付けたら元の会話へ (サイドチャットは残す)
  penFold = isMobileUA && !document.documentElement.classList.contains("split"); // 2 列 (と PC) はまとめ送信枠を開く。スマホ 1 列は段の下に行メモを出し、下は普段のスマホ下部バーのまま
  if(isMobileUA &&
      (document.getElementById("dpen").ariaExpanded==="true" || document.body.classList.contains("pen"))) penFold=false;
  rmvScreen({ type: "pin-open", penFold }); // 1 列で付けた時、右パネルを開いていたら畳んでスマホ下部バーに戻す
};
// 選択肢ボタンを押す: 行メモが無ければ付けて選択肢ボタンを選ぶ。別の選択肢ボタン = 入れ替え、同じ選択肢ボタン = 選択を外す。赤メモの字には触らない (選択肢ボタンの字は送る時に付ける、2026-12-01 user「ここに選択した文字列があるのがうざい」)。
// 字も写真も残らない時だけ行メモを外す (keepPin)。選択肢ボタンで作った行メモは赤メモを出さず、focus もしない (2026-12-01 user「選択だけでキーボードが出てきてしまうから良くない」)。赤メモは『＋ ひとこと』で開く
function pickChoice(btn) {
  const m = btn.closest("[data-mirror]"), t = m ? document.querySelector(`#reply [data-ch="${m.dataset.mirror}"]`) : btn.closest("[data-pin]"); // 比較カードの頭の選択肢ボタンは『決めること』の元の行として押す (同じ行メモ・同じ送る文)
  if (!t?.dataset.pin) return; // 錨の無い表示 (Orca の item の知らせ) では元の選択肢ボタンと同じく何もしない
  const k = t.dataset.pin, d = draftOf(curName()), c = btn.dataset.c;
  if (!d.pins.has(k)) openPin(d, k, t, false);
  const p = d.pins.get(k);
  p.pick = p.pick === c ? "" : c;
  if (!keepPin(d, k)) d.pins.delete(k);
  refresh();
}
// 赤メモへ焦点を移す。右の余白 (#margin) の行メモは段の上端の高さに置くので、段の上がヘッダーエリア (#band) に隠れていると行メモもヘッダーエリアの下に入る。
// そのまま focus すると、ブラウザがヘッダーエリアの高さ (scroll-padding-top) を避けて赤メモを画面の中ほどまで寄せ、本文が最大 365px 飛んでいた (2026-12-01 item 211 の確認で実測)。
// 余白の行メモだけ、動かさずに焦点を置き、ヘッダーエリアの下に出るぶんだけ寄せる。下のまとめ送信枠 (#tray)・段の下の行メモ (スマホ) は今のまま
const focusNote = (f) => { if (!f.closest("#margin")) return f.focus(); f.focus({ preventScroll: true }); f.scrollIntoView({ block: "nearest" }); };
// iPad でキーボードを出せるよう、赤メモの配置と focus を click の中で済ませる。
function focusPinNote(p, k, atEnd = false) {
  cancelAnimationFrame(marginFrame);
  marginFrame = 0;
  layoutMargin();
  const f = pinNode(p, k).querySelector("textarea");
  if (!f.isConnected) return;
  focusNote(f);
  if (atEnd) f.setSelectionRange(f.value.length, f.value.length);
}
// 『＋ ひとこと』(選択肢ボタンの行・スマホの案のカード): 赤メモを開いて書ける所に焦点を置く。開いている時にもう一度押すと、字も写真も無ければ赤メモだけ畳む (選んだ選択肢ボタン・カードは残す)。
// 足した字か写真がある時は畳まず赤メモへ焦点を戻す (見えない字を送らない)
function toggleNote(btn) {
  const k = btn.closest("[data-pin]").dataset.pin, d = draftOf(curName()), p = d.pins.get(k);
  if (!p) return;
  if (p.open && !p.comment.trim() && !d.imgs.some((i) => i.pin === k)) { p.open = false; return refresh(); }
  p.open = true; refresh();
  focusPinNote(p, k, true);
}
// showIdx と同じ組を、今見えている本文の cur から取る。
const replyPressKey = () => cur ? JSON.stringify([
  cur.name, askOf(cur), cur.livePane,
  (cur.codexPane || cur.paneOnly) && [cur.replyTurn, cur.replyTurn ? null : cur.status],
]) : "";
let replyPress;
const sidePressKey = () => { const b = sideCur(); return b ? sideKeyFor(b) : ""; };
const sideMoved = (ev) => ev.detail && replyPress && replyPress.side !== sidePressKey();
const replyMoved = (ev) => ev?.detail && replyPress && replyPress.name !== curName();
addEventListener("pointerdown", (ev) => {
  if (!ev.isPrimary) return;
  const step = ev.target.closest("#prev") ? 1 : ev.target.closest("#next") ? -1 : 0;
  replyPress = {
    key: replyPressKey(), name: curName(), to: chatTo(), body: !!ev.target.closest("#reply"),
    side: sidePressKey(), text: ctext.value, imgs: drawnImgs, at: list[idx], shown: cur, destination: step ? list[idx + step] : null,
  };
}, true);
const replyChanged = (ev) => ev.detail && replyPress && replyPress.key !== replyPressKey();
// 本文エリアの外で押した物が消えて、指の下に本文が来ることもある。⧉ セッション自身の click より先に止める。
document.getElementById("reply").addEventListener("click", (ev) => {
  if (replyChanged(ev) || (ev.detail && replyPress && !replyPress.body)) {
    ev.preventDefault();
    ev.stopImmediatePropagation();
  }
}, true);
document.getElementById("reply").addEventListener("click", (ev) => {
  const im = ev.target.closest(".media img");
  if (im) { zoomSet = [...document.querySelectorAll("#reply .media img")]; return zoomGallery(zoomSet.indexOf(im)); } // 画像は mermaid と同じ全画面 (ホイール拡大・ドラッグ・Esc・← →)
  const cb = ev.target.closest(".cpbtn");
  if (cb) return copyWithFeedback(cb, cb.previousElementSibling.textContent.replace(/\n$/, ""));
  if (openPathLink(ev)) return;
  moveOldNotes(true);
  const add = ev.target.closest(".addc");
  if (add) return toggleNote(add); // 行の行メモ (下の押すたびに付け外し) より先に受ける
  const btn = ev.target.closest(".choice");
  if (btn) return pickChoice(btn);
  if (ev.target.closest(".choices")) return; // 選択肢ボタンと選択肢ボタンの間の隙間: 何もしない (行に行メモを付けると赤メモが開いてキーボードが出る)
  if (ev.target.closest("a, input, textarea, iframe, .media, .pin")) return; // 画像・動画・音声の操作と段の下の行メモの中では、新しい行メモを付けない
  const d = draftOf(curName());
  const mm = ev.target.closest("pre.mermaid");
  if (mm?.querySelector("svg") && (ev.target.closest(".mmzoom") || !ev.target.closest("svg [data-pin]"))) return openZoom(mm.querySelector("svg")); // 図の空き地 / ⤢
  if (String(getSelection())) return; // 文字を選択している最中は行メモを付けない
  const t = ev.target.closest("[data-pin]");
  if (!t) return;
  const k = t.dataset.pin;
  if (d.pins.has(k)) d.pins.delete(k);
  else openPin(d, k, t, !t.matches("table.cards tr")); // スマホの案のカード: 選んだ印だけ付け、赤メモを開かず焦点も移さない (選択肢ボタンと同じ。赤メモは『＋ ひとこと』)
  refresh();
  const p = d.pins.get(k);
  if (p?.open) focusPinNote(p, k);
});
const pinInput = (ev) => {
  const k = ev.target.closest("[data-k]")?.dataset.k;
  const p = k != null && drafts.get(curName())?.pins.get(k);
  if (p) { p.comment = ev.target.value; drafts.save(); fitPinNote(ev.target); scheduleMargin(); } // 変換中は layoutMargin が止まるので、高さはここで合わせる
};
// Esc (赤メモ): 空ならその行メモを外す / 書きかけなら赤メモを抜けるだけ (打った文字は消さない)。PC は Enter だけでは改行しない (1 行の赤メモだった頃と同じ)、Shift+Enter で改行。スマホは Shift+Enter が打てないので Enter で改行 (2026-12-07 user)
const pinKeydown = (ev) => {
  if (!isMobileUA && ev.key === "Enter" && !ev.shiftKey && !ev.isComposing && ev.target.tagName === "TEXTAREA") return ev.preventDefault();
  if (ev.key !== "Escape" || ev.target.tagName !== "TEXTAREA") return;
  ev.preventDefault();
  const d = draftOf(curName()), k = ev.target.closest("[data-k]").dataset.k;
  if (keepPin(d, k)) return ev.target.blur();
  d.pins.delete(k);
  refresh();
};
const pinClick = (ev) => {
  if (replyChanged(ev)) return ev.preventDefault();
  const ps = ev.target.closest("[data-ps]");
  if (ps) return askSide(ps.dataset.ps);
  const pa = ev.target.closest("[data-pa]");
  if (pa) { const n = curName(), d = draftOf(n), k = pa.dataset.pa; fileTo = { n, d, k, p: d.pins.get(k) }; return ffile.click(); } // 押した時の下書きと行メモに固定する
  const x = ev.target.closest("[data-x]");
  if (!x) return;
  const d = draftOf(curName());
  d.pins.delete(x.dataset.x);
  refresh();
};
// 行メモの赤メモに貼った・落とした写真はその行メモに付ける (文字の貼り付けは既定動作のまま)
const pinFiles = (ev, files) => {
  const fs = files.filter(isMedia), k = ev.target.closest("[data-k]")?.dataset.k, n = curName(), d = drafts.get(n), p = k != null && d?.pins.get(k);
  if (!fs.length || !p) return;
  ev.preventDefault();
  attachNote({ n, d, k, p }, fs);
};
[pinsEl, margin, document.getElementById("reply")].forEach((el) => { // #reply = スマホ 1 列の段の下の行メモ
  el.addEventListener("input", pinInput); el.addEventListener("keydown", pinKeydown); el.addEventListener("click", pinClick);
  el.addEventListener("paste", (ev) => pinFiles(ev, [...(ev.clipboardData?.files ?? [])]));
  el.addEventListener("drop", (ev) => pinFiles(ev, droppedImages(ev)));
  el.addEventListener("compositionstart", () => { composingPin = true; });
  el.addEventListener("compositionend", () => { composingPin = false; scheduleMargin(); });
});
marginResize.observe(mainEl);
new ResizeObserver(() => requestAnimationFrame(fitTopic)).observe(document.getElementById("stamp")); // 窓の幅・Fold の開閉・拡大・送信済の表示・件数の桁
["bar", "topic", "chips", "ask", "reply", "snote"].forEach((id) => marginResize.observe(document.getElementById(id)));
document.getElementById("ask").addEventListener("toggle", scheduleMargin);
document.addEventListener("rmx-wide", scheduleMargin);
document.fonts?.ready.then(scheduleMargin);
document.fonts?.addEventListener("loadingdone", scheduleMargin);
document.getElementById("reply").addEventListener("load", scheduleMargin, true);
document.getElementById("reply").addEventListener("loadedmetadata", scheduleMargin, true);
document.getElementById("free").addEventListener("input", (ev) => {
  const text = ev.target.value;
  draftOf(curName()).free = text;
  const sharedKey = sharedNoteDraftKey();
  if (sharedKey) writeChatDraft(sharedKey, text);
  else drafts.save();
});
document.getElementById("fimgs").addEventListener("click", (ev) => {
  const b = ev.target.closest("button[data-i]");
  if (!b || replyMoved(ev)) return;
  const imgs = draftOf(curName()).imgs;
  URL.revokeObjectURL(imgs[+b.dataset.i].url);
  imgs.splice(+b.dataset.i, 1);
  refresh();
});
document.getElementById("free").addEventListener("paste", (ev) => {
  const fs = [...(ev.clipboardData?.files ?? [])].filter(isMedia);
  if (!fs.length) return; // 文字の貼り付けは既定動作のまま
  ev.preventDefault();
  attachNote({ n: curName(), d: draftOf(curName()) }, fs); // 積む先は貼った時点の下書き (返事を切り替えても混ざらない)
});
document.getElementById("copy").onclick = async () => {
  const say = aknote;
  try { await navigator.clipboard.writeText(message(draftOf(curName()))); say.textContent = "コピーしました"; }
  catch (e) { say.textContent = `コピーできませんでした: ${e.message ?? e}`; }
};
const noteDraftState = (d) => JSON.stringify([[...d.pins], d.imgs]);
document.getElementById("send").onclick = (ev) => { if (!replyMoved(ev)) return sendNotes(); };
async function sendNotes(panelKey) {
  const say = panelKey ? document.getElementById("cnote") : aknote;
  const n = curName(), codex = cur?.codex, d = drafts.get(n);
  if (sendingOneColNotes || !canSendNotes() || !hasDraft(n) || sendingNotes.has(n) || textBusy()) return; // 中身の無い入れ物 (行メモを全部外した後) は送らない。まとめ送信枠が隠れていても Cmd+Enter は #send を押す
  const single = oneCol(), sent = cur;
  if (single || isMobileUA) (panelKey ? aknote : document.getElementById("cnote")).textContent = "";
  if (!canOf(cur).images && d.imgs.length) { say.textContent = `${cur.peer ?? "Codex"} には画像を送れません。画像を外してから送ってください`; return; }
  const sharedKey = sharedNoteDraftKey();
  if (sharedKey) d.free = readChatDraft(sharedKey);
  const sharedText = d.free;
  // Codex の返事と pane は同じ会話でも鍵が違う。下書きは別々に保ち、送る文だけ合わせる。
  const panelText = panelKey && panelKey !== sharedKey ? readChatDraft(panelKey) : "";
  const outgoing = panelText && panelText !== sharedText ? { ...d, free: [sharedText, panelText].join("\n") } : d;
  const before = noteDraftState(d);
  const attachments = panelKey && canOf(cur).images ? [...panelImgs.get(panelKey) ?? []] : [];
  const images = d.imgs.filter((p) => p.pin == null).concat(attachments).map((p) => p.path); // 行メモの写真は本文のパスの行で送る
  const held = isMobileUA && { pins: [...d.pins.keys()].map((k) => holdPin(d, k)), imgs: [...d.imgs], free: unsent(() => sharedKey ? readChatDraft(sharedKey) : d.free), panel: panelText ? unsent(() => readChatDraft(panelKey)) : null };
  let passed = false;
  const owner = d.ask ?? draftOwner(sent), key = chatDraftKey(owner), number = ++noticeNumber;
  const label = chatNames.get(sent.session) ?? chipLabels.get(sent.session) ?? sent.session;
  // tray = 理由をまとめ送信枠に出す下書き。行メモがパネルの下書きへ移る断りでは枠ごと隠れるので、パネルの側に出す
  const texts = [d, ...[sharedKey, panelKey].filter(Boolean), ...attachments]; // スマホの全体メモ欄の字は、パネル入力欄と同じ下書き
  const fail = (reason, unconfirmed = false, tray = panelKey ? undefined : d) => keepFail({ to: owner, key, label, reason, unconfirmed, number, via: d, texts, tray, note: { d, e: sent, panelKey } });
  const expectedAskSid = d.ask?.askSid || undefined; // PC の依頼の行: 書いた時の会話のままかを server が確かめる
  const body = JSON.stringify({ name: n, expectedAskSid, livePane: cur.livePane, text: message(outgoing), images });
  sendingNotes.set(n, cur);
  sendingOneColNotes = single;
  renderTray();
  say.textContent = panelKey ? "" : "送信中…";
  renderChat();
  try {
    if (isMobileUA && n.startsWith("asking-")) { // スマホ: 依頼の行は次の依頼でも /clear の後でも同じ名前。送る直前に一覧を取り直し、書いた時の依頼のままの時だけ送る
      const rows = await fetch("/history", { cache: "no-store" }).then((r) => r.ok ? r.json() : null).catch(() => null), e = rows?.find((e) => e.name === n);
      if (!e || rowAt(e) !== d.at || drafts.get(n) !== d) {
        fail(rows ? "依頼が替わったか終わったので、送りませんでした" : "今の依頼を確かめられないので、送りませんでした", false, null);
        return;
      }
    }
    const r = await fetch("/send", { method: "POST", headers: { "content-type": "application/json" }, body });
    if (!r.ok) {
      const reason = await r.text();
      if (expectedAskSid && r.status === 409) fail(reason, sendUnsure(r), null);
      else fail(`送れませんでした: ${r.status} ${reason}`, sendUnsure(r));
      return;
    }
    const home = (await r.json().catch(() => null))?.home === true; // Look around の返事の行は Bot の Home の会話へ回る (読めない時は今までどおりの表示)
    clearSentImages(attachments);
    // /clear 後の同名の仮の行に写した全体メモは、送信中の編集に数えない。
    const sameText = d.free === sharedText || (sharedKey && d.freeKey !== sharedKey);
    const slot = slotOf(d), live = slot != null; // 送っている間に次の依頼へ替わった行には、もう別の下書きがある
    let unchanged = live && (panelKey || sameText) && noteDraftState(d) === before;
    if (held) { // スマホ: 送った分だけを抜き、待つ間に足した分を残す
      endComposing(held.free, held.panel); passed = true;
      held.pins.forEach((f) => f(true)); dropImgs(d, held.imgs);
      d.free = held.free(); if (sharedKey) writeChatDraft(sharedKey, d.free);
      if (held.panel) writeChatDraft(panelKey, held.panel());
      unchanged = !(d.pins.size || d.free.trim() || d.imgs.length);
      if (live && unchanged && ![...noteUploads].some((t) => t.d === d)) drafts.delete(slot); else drafts.save();
    } else if (unchanged) {
      d.imgs.forEach((p) => URL.revokeObjectURL(p.url));
      drafts.delete(slot);
      clearSharedNoteDraft(sharedKey, sharedText);
      if (panelText) clearSharedNoteDraft(panelKey, panelText);
    }
    keepSent(key, owner, number, d, texts);
    if (curName() === n) {
      say.textContent = unchanged ? "" : held ? "送信中に足した分を残しました" : "送信中に編集した下書きを残しました";
      document.getElementById("sent").textContent = `${codex ? "キューに登録" : home ? "Home に送信済" : "送信済"} ${hhmm(new Date())}`;
    }
  } catch {
    fail(codex ? "通信が切れ、登録できたか分かりません。Codex のキューを確認してください" : "通信が切れました", true);
  } finally {
    if (held && !passed) { held.pins.forEach((f) => f(false)); held.free(); held.panel?.(); }
    sendingNotes.delete(n);
    if (aknote.textContent === "送信中…" && !sendingNotes.has(curName())) aknote.textContent = ""; // 送信中に返事を描き直すと show() が書く
    if (single) sendingOneColNotes = false;
    if (curName() === n) refresh();
    else if (single) renderTray();
    renderChat();
  }
}

