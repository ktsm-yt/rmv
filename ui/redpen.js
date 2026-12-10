"use strict";
// 赤ペン: 段 (N.) / 項目 (ⅰ〜) / 表の行をクリックでピン留めし、ひとことを添えて返事を出した Orca 端末へ送る。
// 下書きは表示中の返事ごとに drafts (name → 下書き) に持つ。← → で行き来しても消えない。
// ponytail: 下書きはメモリだけ (リロードで消える)。上限 = 1 タブで書いてすぐ送る用途。
const drafts = new Map();
const sendingNotes = new Set();
let pageVer = null; // 読み込んだ index.html の版 (/history の x-rmv-page)
let cur = null; // 表示中の履歴 entry。latest.html だけ映している間は null (送信不可・コピーのみ)
const curName = () => cur?.name ?? "";
const canSendNotes = () => {
  if (!cur?.codex) return !!cur?.terminal;
  if (cur.codexPane || cur.name !== shownName || cur.name !== list[idx]?.name || cur.livePane !== list[idx]?.livePane) return false;
  return !cur.livePane || all.some((e) => e.codexPane && e.name === cur.livePane && e.sid === cur.sid);
};
const draftOf = (n) => { if (!drafts.has(n)) drafts.set(n, { pins: new Map(), free: "", imgs: [] }); return drafts.get(n); };
// 空のひとことでも、選んだ札か写真があれば外さない (Esc 1 回で選択や写真だけの一言を失わせない)
const keepPin = (d, k) => !!d.pins.get(k)?.pick || !!d.pins.get(k)?.comment.trim() || d.imgs.some((i) => i.pin === k);
// 新しいピンから 1 つ外す (Esc とスマホの戻る)。ひとことか写真のあるピンに当たったら止める (打った文字は消さない)
const dropPin = () => { const d = drafts.get(curName()), last = d && [...d.pins.keys()].pop(); if (last != null && !keepPin(d, last)) { d.pins.delete(last); refresh(); } };
const hasDraft = (n) => { const d = drafts.get(n ?? ""); return !!d && (d.pins.size > 0 || !!d.free.trim() || d.imgs.length > 0); };
const cut = (s, n) => { const t = s.replace(/\s+/g, " ").trim(); return t.length > n ? t.slice(0, n) + "…" : t; };
const textOf = (el) => {
  const c = el.cloneNode(true);
  c.querySelectorAll(".pin").forEach((x) => x.remove()); // 段の下のひとこと欄 (スマホ 1 列) は引用に入れない
  if (c.classList.contains("pic")) return c.querySelector(".cap").textContent; // 選択肢の絵の札: 頭の字 (『1-A 選ぶと一覧を畳む』) だけ。ファイル名は入れない
  if (c.classList.contains("para")) return [...c.children].map((line) => line.textContent).join(" ");
  // 段ごと: 絵の組は前の形の字 (頭の題・写しの札は入れず、札は『1-A: 説明』+ ファイル名。render.js の template.was)
  c.querySelectorAll(".qhd").forEach((x) => x.remove());
  c.querySelectorAll(".pic").forEach((x) => x.replaceWith(x.querySelector("template.was").content));
  return el.tagName === "TR" ? [...c.cells].map((td) => td.textContent.trim()).join(" | ") : (c.querySelector(".body") ?? c).textContent;
};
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
  // 空行で区切った普通の段落も印の対象にする (表の下の "d61: …" の段落が直前の番号段落ごとにしか選べなかった)。
  // 錨のある段は 2 つ目以降のかたまりだけ (最初のかたまりは段の印と同じ)、名前は行頭の "d61:" の語、無ければ 2-段落N。
  // 錨の無い段 (返事の冒頭、Codex の返事) は全部包み、名前は返事全体の通し番号の 段落 N。ⅰ の項目・表・コードは包まない
  let n = 0;
  if (paras) el.querySelectorAll(".blk").forEach((b) => {
    const a = b.dataset.anchor;
    let paragraph, k = 1;
    // 返事の絵の札 (.rpic、render.js) の中のファイル名の行も、包む前と同じく数える (錨の無い段の『段落N』を今と同じにする)
    for (const line of b.querySelectorAll(":scope > .body > .ln:not(.item):not(.head), :scope > .body > .rpics > .rpic > .ln:not(.item), :scope > .body .pic")) {
      // 選択肢の絵の札 (rmv-k7u): 札ごとに錨 <段>-<記号>。札の前の形で段落を 1 つ数えていた所 (data-np、render.js) では数えを進め、組の外の『段落N』を今と同じ名前にする
      if (line.classList.contains("pic")) { if ("np" in line.dataset) { ++k; if (!a) ++n; } paragraph = null; line.dataset.anchor = a ? `${a}-${line.dataset.k}` : line.dataset.k; continue; }
      const prev = line.previousElementSibling;
      if (paragraph && prev === paragraph) { paragraph.append(line); continue; }
      paragraph = null;
      // 錨の無い段で絵なしの札のすぐ後 (空行なし) の行は、前の形ではその札の段落の続き: 番号を進めず、その段落の名前を付ける。
      // 札が段落を数えていない時 (前の札・前の行に空行なしで続く札) も同じ名前にする (錨が無く、その行だけにピンを付けられなかった、rmv-hjc)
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
  if (isMobileUA) pickTbls.forEach(cardify);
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

function applyMarks() {
  const d = drafts.get(curName());
  document.querySelectorAll("#reply [data-pin]").forEach((x) => {
    const on = !!d?.pins.has(x.dataset.pin);
    x.classList.toggle("pinned", on);
    if (x.classList.contains("blk") || x instanceof SVGElement) return; // 段は丸番号、図のノードは赤枠 (CSS) だけ
    const opts = x.querySelectorAll(".choice"), pick = on ? d.pins.get(x.dataset.pin).pick : "";
    if (x.dataset.ch) document.querySelectorAll(`#reply [data-mirror="${x.dataset.ch}"] .choice`).forEach((c) => { const sel = !!pick && pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); }); // 絵の組の頭の札の写し: 元の行と同じ印
    opts.forEach((c) => { const sel = !!pick && pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); });
    const add = x.querySelector(".addc");
    if (add) { add.classList.toggle("show", on); add.setAttribute("aria-pressed", String(on && d.pins.get(x.dataset.pin).open)); add.style.gridRow = pick ? String([...opts].findIndex((c) => c.dataset.c === pick) + 1) : ""; } // grid-row = スマホの一覧で選んだ行の右端に重ねる (PC の並びでは効かない)
    if (opts.length) return; // 札の行は名前札を出さない (行頭に札が入ると選択肢の札が横にずれる)。印は左の赤線と札の色
    const host = x.tagName === "TR" ? x.cells[0] : x.classList.contains("para") ? x.firstElementChild : x.classList.contains("pic") ? x.querySelector(".cap") : x; // 段落の札は 1 行目の頭に (段落の上に札だけの行を足すと本文が下にずれる)。絵の札は頭の行の頭に (札の 2 段の並びを崩さない)
    if (on) host.dataset.badge = x.dataset.anchor; else delete host.dataset.badge;
  });
}

function stackNotes(items, gap) {
  let floor = 0;
  return items.map(({ top, h }) => {
    const placed = top == null ? floor : Math.max(top, floor);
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
  b.textContent = p.anchor; b.title = b.textContent;
  q.className = "q"; q.textContent = `「${p.quote}」`;
  field.rows = 1; field.placeholder = "ひとこと"; field.value = p.comment;
  x.dataset.x = k; x.title = "外す"; x.textContent = "×";
  a.className = "pa"; a.dataset.pa = k; a.title = "写真・動画・PDF を添付 (欄に貼り付け・ドロップでも)"; a.textContent = "📎";
  // 💬 = この行についてサイドで聞く (ひとことがあればすぐ送る、空ならサイドの欄に引用を入れる)。出すかは renderSide (askable) が決める。狭い幅・スマホは字を隠して 💬 だけ (CSS)
  ps.className = "ps"; ps.dataset.ps = k; ps.title = "この行についてサイドで聞く (本筋には送らない。カードは残る)"; ps.innerHTML = '💬<span class="lbl">サイド</span>'; ps.hidden = true;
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
// ---- サイド: 本筋の返事 1 つについて聞く枝の会話を、タブ『メイン | 💬 12:13 × | ＋』で読み書きする (server.ts の /side・/side/ask・/side/open・/side/send・/side/queue・/side/close) ----
// 枝の記録・どの返事の枝か (reply)・起動を待って送る文 (queue)・上限はサーバーが持つ。画面は GET /side を読んでタブと欄を描くだけ (上限の数も limit で読む)。
// 置き場: 広い幅は返事の右の余白に重ねる。中 (700〜899)・狭い幅・スマホは返事の場所と入れ替える (#side を帯の下へ動かし、CSS が #reply を隠す)
const SIDE_LABEL = { rm: "メイン", side: (ts) => "💬 " + hhmm(new Date(ts)), short: (ts) => hhmm(new Date(ts)) }; // 札の文字。ts = 聞いている返事の時刻。short = 入りきらない時の選んでいない札
const sideTs = (b) => b.replyTs ?? b.made;
const sideClose = (parent, n) => sidePost("/side/close", { parent, n }); // タブの × : 押したらすぐ、その枝だけを止める (確かめを足すならここ 1 か所)
const sidePost = (path, body) => fetch(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
const sideEl = document.getElementById("side"), stabs = document.getElementById("stabs"), snote = document.getElementById("snote"), spanel = document.getElementById("spanel"), sta = spanel.querySelector("textarea"), handBtn = spanel.querySelector(".sho button");
let sideData = null, sideTab = 0, sideFor = null, sideErr = "", sideFull = null, sideFit = {}, sideOnNow = false; // sideTab 0 = メイン。sideFor = 最後に読んだ時の表示中の行。sideFull = 上限で断られた時の注意書き { name: 断られた返事の行, say: サーバーの文 } (＋ か 💬 を押した時だけ。枝の一覧と『閉じる』を添える)
let sideJustSent = null, sideHeld = null; // サイドを触った直後の ⌘+Enter を止める印と、出している知らせの 1 行 (sideHold)
const sidePending = new Map(); // "<親>:<番号>" → この画面から送ったが、まだ返事の記録に出ていない文 (欄に自分の吹き出しとして出しておく。queue にある間は queue の方で出す)
// 札と欄の書きかけは sessionStorage にも持つ (同じタブで読み直すと戻る。閉じたタブ・別の端末には残らない)。書き込めない時は画面のメモリだけで動く
class SessionMap extends Map {
  constructor(k) { let init = []; try { init = JSON.parse(sessionStorage.getItem(k)) ?? []; } catch {} super(init); this.k = k; }
  set(a, b) { super.set(a, b); this.save(); return this; }
  delete(a) { const r = super.delete(a); this.save(); return r; }
  save() { if (this.k) try { sessionStorage.setItem(this.k, JSON.stringify([...this])); } catch {} } // super(init) の中の set では this.k がまだ無いので書かない
}
const sideQuotes = new SessionMap("rmx.side.quotes"); // "<親>:<番号>" → 欄の上の引用の札 { text: 送る時に頭へ付ける 1〜2 行目, label: 札の字 }。× で外す。タブを替えても枝ごとに残る
const sideDrafts = new SessionMap("rmx.side.drafts"); // "<親>:<番号>" → サイドの欄の書きかけ。タブを替えると入れ替える (引用を入れた欄の字が別の枝へ送られないように)
// 青い札 (rmv-pka): サイドの返事の行・『決めること』の札を押すと、その枝の欄の上に積む。"<親>:<番号>@<made>" → [{ key, label, quote, pick, comment }]
// made (枝を作った時刻) を付けるのは、server が閉じた枝の番号を使い直すため (閉じた枝の札が同じ番号の新しい枝に出ない)。札の key = "<返事の name>#<data-pin>" (name はミリ秒つきのファイル名)
// 札の中身 (ひとこと・選んだ札) を書き換えたら save() を呼ぶ (入れ子の中身を変えただけでは sessionStorage に書かない)
const sidePins = new SessionMap("rmx.side.pins");
for (const [k, v] of [...sidePins]) if (!/^[^:]+:\d+@.+$/.test(k) || !Array.isArray(v) || !v.every((p) => p && ["key", "label", "quote", "pick", "comment"].every((f) => typeof p[f] === "string"))) sidePins.delete(k); // 形の合わない物は捨てる
const pinsKey = (b) => `${sideData.parent}:${b.n}@${b.made}`;
const sideCur = () => sideData?.branches.find((b) => b.n === sideTab);
let sideShown = null; // 欄に今出している書きかけの "<親>:<番号>"
const askingPins = new Set(); // 💬 の POST の返事を待っているカード ("<行>\0<ピン>")。待つ間は押せない (二重押しで同じ文を 2 回送らない)
let sideSending = false; // サイドの欄の送信の返事を待っている (待つ間は送信を押せない)
let sideComposing = false; // サイドの欄で変換中 (#side を動かすと変換が切れるので、その間は動かさない)
let sideSeq = 0; // sideLoad の番号。青い札を捨てるのは最後に出した GET の返事の時だけ (後から返った古い一覧で、新しい枝の札を消さない)
async function sideLoad() {
  const name = curName(), seq = ++sideSeq;
  let d = null;
  try { const r = await fetch(`/side?name=${encodeURIComponent(name)}`, { cache: "no-store" }); d = r.ok ? await r.json() : null; } catch {}
  if (curName() !== name) return; // 遅れて返った: 別の返事へ移っていたら捨てる (移った先の読み直しが続く)
  sideFor = name;
  if (d?.parent !== sideData?.parent) { sideTab = 0; sideErr = ""; } // 別の本筋の会話に移った: タブの列はその会話の枝に入れ替わり、メインから
  sideData = d;
  if (d && seq === sideSeq && d.all.length < d.limit) sideFull = null; // 空きができた
  if (d) for (const m of [sideQuotes, sideDrafts]) for (const k of [...m.keys()]) if (k.startsWith(d.parent + ":") && !d.branches.some((b) => k === `${d.parent}:${b.n}`)) m.delete(k); // 止めた・消えた枝の札と書きかけは捨てる (番号を使い直しても前の物が出ない)
  if (d && seq === sideSeq) for (const k of [...sidePins.keys()]) if (k.startsWith(d.parent + ":") && !d.branches.some((b) => k === pinsKey(b))) sidePins.delete(k); // 青い札も同じ (別の端末で閉じた枝・開き直した枝。止まった・失敗した枝は一覧に残るので × まで残す)
  if (sideTab && !d?.branches.some((b) => b.n === sideTab)) sideTab = 0;
  renderSide();
}
// #side の置き場: 広い幅で余白が足りる = main の先頭 (余白に重ねる) / 中 = 帯 (#band) の直後 / 狭い幅・スマホ = 札 (#chips) の直後 (#ask の上)。DOM は 1 つなので、幅を変えても選んだタブ・欄の字が残る
function placeSide() {
  const h = document.documentElement.classList, band = document.getElementById("band");
  const [parent, before] = h.contains("wide") && !h.contains("sswap") ? [mainEl, mainEl.firstElementChild] : h.contains("narrow") ? [band, document.getElementById("ask")] : [mainEl, document.getElementById("reply")];
  if (sideComposing || (sideEl.parentElement === parent && (before === sideEl || sideEl.nextElementSibling === before))) return;
  const active = sideEl.contains(document.activeElement) && document.activeElement instanceof HTMLTextAreaElement ? document.activeElement : null;
  const start = active?.selectionStart, end = active?.selectionEnd, direction = active?.selectionDirection;
  parent.insertBefore(sideEl, before);
  if (active) { active.focus({ preventScroll: true }); active.setSelectionRange(start, end, direction); }
}
// 💬 を出すか: サイドが出せて、表示中の返事から新しく開けるか、その返事の枝がもうある時
const askable = () => sideOnNow && !!sideData && sideFor === curName() && (sideData.canOpen || sideData.branches.some((b) => b.reply === curName()));
function drawSide() {
  const z = parseFloat(document.documentElement.style.zoom) || 1, cs = getComputedStyle(mainEl);
  // 余白 = 重ねた時の #side の幅 (reply.css の html.wide #side: 本文の内側の幅 − (measure + 20) + 40)。#side でなく main から出す (入れ替えると #side の幅が変わる)。縦のスクロールバーの分は clientWidth / offsetWidth で除く
  const w = mainEl.getBoundingClientRect().width / z * mainEl.clientWidth / (mainEl.offsetWidth || 1) - parseFloat(cs.paddingLeft) - parseFloat(cs.paddingRight) - parseFloat(cs.getPropertyValue("--measure")) + 20;
  const on = rmvScreen({ type: "side", tab: sideTab, w }).sideOn; // 重ねるか入れ替えるか (html.sswap) と side-open は ui/mode.js
  if (sideComposing && !spanel.contains(document.activeElement)) sideComposing = false; // 変換中の欄が外れた (札を外した・送れて消えた・枝が消えた・タブを替えた): compositionend は来ない
  placeSide();
  if (sideFull && sideFull.name !== curName()) sideFull = null; // 別の返事へ移った
  sideOnNow = on;
  sideEl.classList.toggle("on", on);
  const ask = askable();
  document.querySelectorAll(".pin .ps").forEach((b) => { b.hidden = !ask; b.disabled = askingPins.has(curName() + "\0" + b.dataset.ps); });
  const tab = on ? sideTab : 0;
  if (!on) return;
  const pins = drafts.get(curName())?.pins.size, bs = (sideData?.branches ?? []).slice().sort((a, b) => Date.parse(sideTs(a)) - Date.parse(sideTs(b))), mineNow = bs.some((b) => b.reply === curName());
  // 列 = メイン | (サイドの札を横に送る箱) | ＋。入りきらない時は選んでいない札を時刻だけにし、なお入らなければ箱の中を横に送る (メインと ＋ は両端に残す)
  const tabs = (short) => `<button data-n="0" class="${tab ? "" : "cur"}">${SIDE_LABEL.rm}${pins ? `<small>${pins}</small>` : ""}</button><span class="sl">`
    + bs.map((b) => `<button data-n="${b.n}" class="${b.n === tab ? "cur" : ""}" title="${esc(b.replyHead ? `${hhmm(new Date(sideTs(b)))} の返事「${b.replyHead}」` : "")}${b.why ? esc(" " + b.why) : ""}">${esc(short && b.n !== tab ? SIDE_LABEL.short(sideTs(b)) : SIDE_LABEL.side(sideTs(b)))}${b.state === "gone" ? '<span class="st">止まった</span>' : b.state === "failed" ? '<span class="st">失敗</span>' : ""}${sidePins.get(pinsKey(b))?.length ? `<small class="bn" title="青い札 (このサイドへ送る)">${sidePins.get(pinsKey(b)).length}</small>` : ""}<span class="x" data-x="${b.n}" title="この枝を止める">×</span></button>`).join("")
    + "</span>" + (sideData?.herdr || sideData?.rex ? `<button class="add" title="表示中の返事のサイドを開く (あればそこへ移る)"${sideData.canOpen || mineNow ? "" : " disabled"}>＋</button>` : "");
  const set = (el, h) => { if (el.dataset.h !== h) { el.dataset.h = h; el.innerHTML = h; } }; // 2 秒ごとの読み直しで、変わっていない所は描き直さない (押している途中の札を消さない)
  const whole = tabs(false), fitKey = whole + stabs.clientWidth;
  if (sideFit.key !== fitKey) { set(stabs, whole); const sl = stabs.querySelector(".sl"); sideFit = { key: fitKey, short: !!sl && sl.scrollWidth > sl.clientWidth }; }
  set(stabs, sideFit.short ? tabs(true) : whole);
  const sl = stabs.querySelector(".sl"), c = sl?.querySelector(".cur");
  if (c && (c.offsetLeft < sl.scrollLeft || c.offsetLeft + c.offsetWidth > sl.scrollLeft + sl.clientWidth)) sl.scrollLeft = c.offsetLeft - (sl.clientWidth - c.offsetWidth) / 2; // 選んだ札を見える所へ
  const why = sideHeld?.at === snote ? sideHeld.say : sideErr || sideFull?.say;
  snote.hidden = !why;
  set(snote, !why ? "" : `<span class="why">${esc(why)}</span>${sideFull ? '<button data-off title="この注意書きを閉じる">閉じる</button><br>' + (sideData?.all ?? []).map((x) => `<span>${esc(x.parentName)} ${esc(SIDE_LABEL.side(x.ts))}<button data-p="${esc(x.parent)}" data-n="${x.n}" title="この枝を止める">×</button></span>`).join("<br>") : ""}`);
  const b = bs.find((x) => x.n === tab);
  spanel.hidden = !b;
  if (!b) return;
  const key = `${sideData.parent}:${b.n}`;
  if (sideShown !== key) { sideShown = key; sta.value = sideDrafts.get(key) ?? ""; } // タブを替えた: その枝の書きかけに入れ替える
  const sq = sideQuotes.get(key), chip = spanel.querySelector(".sq");
  chip.hidden = !sq;
  set(chip, sq ? `<span>${esc(sq.label)}</span><button title="引用を外す (送る文に付けない)">×</button>` : "");
  set(spanel.querySelector(".sh"), `<b>${esc(SIDE_LABEL.side(sideTs(b)))}</b><span>${esc(hhmm(new Date(sideTs(b))))} の返事について</span>`);
  const said = b.msgs.map((m) => (m.prompt ?? "").trim()).filter(Boolean), q = b.queue ?? [];
  const pend = (sidePending.get(key) ?? []).filter((t) => !said.some((p) => t.trim().startsWith(p))); // 記録の依頼文は hook が頭から切り詰める
  sidePending.set(key, pend);
  const wait = pend.filter((t) => !q.some((x) => t.startsWith(x.text))); // queue に残る文は queue の方 (理由つき) で出す
  const sm = spanel.querySelector(".sm"), prev = sm.dataset.h;
  // .a に返事の name (青い札の key) と札に出す時刻を書く: 字が同じで name・時刻だけ替わった時も描き直す
  set(sm, b.msgs.map((m) => (m.prompt ? `<div class="q">${esc(m.prompt)}</div>` : "") + `<div class="a" data-name="${esc(m.name ?? "")}" data-at="${esc(sideAt(b, m))}">${renderLowLoad(m.body ?? "")}</div>`).join("")
    + wait.map((t) => `<div class="q wait">${esc(t)}</div>`).join("")
    + q.map((x) => `<div class="q wait">${esc(x.text)}</div>` + (x.why ? `<p class="why">${esc(x.why)}${x.state === "sending" ? ` <button data-qa="retry" data-id="${esc(x.id)}">もう一度送る</button><button data-qa="drop" data-id="${esc(x.id)}">捨てる</button>` : ""}</p>` : "")).join("")
    + (b.state === "starting" ? `<p class="why">起動中…${q.length ? " 立ち上がったら送る" : ""}</p>` : b.state === "failed" ? `<p class="why">起動に失敗した: ${esc(b.why ?? "")}</p>` : b.state === "gone" ? `<p class="why">止まった: ${esc(b.why ?? "")}</p>` : ""));
  if (sm.dataset.h !== prev) { // 描き直した時だけ: 本筋と同じ錨を付け (1 回だけ。スマホの cardify を二重にしない)、図を描き、下端へ
    sm.querySelectorAll(":scope > .a").forEach((a) => decorate(a, true));
    sm.querySelectorAll(".a .addc").forEach((x) => { x.tabIndex = -1; x.disabled = true; }); // ひとことは青い札の欄に書く
    const nodes = sm.querySelectorAll("pre.mermaid:not([data-processed])");
    if (nodes.length) window.mermaid?.run({ nodes }).catch(() => {}); // mermaid は module で後から入る。まだなら字のまま (次に描き直した時に描く)
    sm.scrollTop = sm.scrollHeight;
  }
  // 青い札: 押した行の印・選んだ札の印・欄の上の列。札の箱は使い回し、親が違う時だけ足す (描き直しで書きかけの字・焦点・変換が切れない)
  const bk = pinsKey(b), bpins = sidePins.get(bk) ?? [], sp = spanel.querySelector(".sp"), live = new Set();
  sm.querySelectorAll(".a [data-pin]").forEach((row) => {
    const p = bpins.find((x) => x.key === `${row.closest(".a").dataset.name}#${row.dataset.pin}`);
    row.classList.toggle("pinned", !!p);
    const cs = [...row.querySelectorAll(".choice"), ...(row.dataset.ch ? row.closest(".a").querySelectorAll(`[data-mirror="${row.dataset.ch}"] .choice`) : [])]; // 絵の組の頭の写しも元の行と同じ印
    cs.forEach((c) => { const sel = !!p?.pick && p.pick === c.dataset.c; c.classList.toggle("on", sel); c.setAttribute("aria-pressed", String(sel)); });
  });
  for (const p of bpins) {
    const n = spNode(p, bk), pk = n.querySelector(".pk"), say = p.pick ? `→ ${p.pick}` : "";
    if (pk.textContent !== say) pk.textContent = say;
    live.add(n);
    if (n.parentElement !== sp) sp.append(n);
  }
  const gone = [...sp.children].filter((n) => !live.has(n)), had = gone.some((n) => n.contains(document.activeElement));
  gone.forEach((n) => n.remove());
  if (had) sta.focus({ preventScroll: true }); // 焦点のあった箱が消えると焦点は body に落ち、次の ⌘+Enter が本筋の『送信』を押す。送っている間に別の所へ移った焦点は奪わない
  sp.hidden = !bpins.length;
  sideButtons();
}
// サイドの札に送る物があるか: 引用の札 (💬)・青い札のどれか (欄の字は見ない)
const sideChips = (b) => !!sideQuotes.get(`${sideData.parent}:${b.n}`) || !!sidePins.get(pinsKey(b))?.length;
const sideLast = (b) => b.msgs.findLast((m) => (m.body ?? "").trim()); // サイドの最後の返事 (msgs は古い順)
// 欄を空と見なして Hand off Main できるか: 送り先 (b.reply) があり、札かサイドの返事が 1 つでもある。語を打った時もこれで決める
const sideCanHand = (b) => !!b?.reply && (sideChips(b) || !!sideLast(b));
function sideButtons() {
  const b = sideCur();
  spanel.querySelector(".si button").disabled = sideSending;
  handBtn.disabled = sideSending || !b?.reply || !(sta.value.trim() || sideCanHand(b)); // 欄が空でもサイドに返事があれば押せる。返事がまだ無い枝は欄の字か札が要る
}
// 札に出す返事の時刻: 同じ枝に同じ分の返事がほかにもあれば秒まで
const sideAt = (b, m) => { const d = new Date(m.ts), hm = hhmm(d); return b.msgs.some((x) => x !== m && (x.body ?? "").trim() && hhmm(new Date(x.ts)) === hm) ? d.toLocaleTimeString("ja-JP", { hour12: false }) : hm; };
// 送る 1 行: 本筋の赤ペンの行 (pinLine) の頭に返事の時刻『14:02 の返事の 決めること-ⅰ「問い…」→ B ひとこと』
const sidePinText = (p) => pinLine(p.label, p.quote, [p.pick, p.comment.trim()].filter(Boolean).join(" "));
const sideNewPin = (row) => { const a = row.closest(".a"); return { key: `${a.dataset.name}#${row.dataset.pin}`, label: `${a.dataset.at} の返事の ${row.dataset.anchor}`, quote: cut(textOf(row), 30), pick: "", comment: "" }; }; // label は作った時に決める (送る文は押した時に見た形のまま)
const sideUnpin = (bk, p) => { const left = (sidePins.get(bk) ?? []).filter((x) => x !== p); if (left.length) sidePins.set(bk, left); else sidePins.delete(bk); renderSide(); };
const spNodes = new WeakMap();
// 青い札の箱: 頭の行『14:02 2-ⅱ「引用」→ 選んだ札 ×』とひとこと欄。Enter だけでは改行しない (PC。Shift+Enter で改行)。Esc はひとことも選んだ札も無ければ外し、あれば札を残してサイドの欄へ移る (body に落とすと次の ⌘+Enter が本筋の『送信』を押す)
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
    ev.preventDefault(); ev.stopPropagation(); // 外へ流さない (欄の外の Esc は本筋のピンを外す)
    if (p.pick || p.comment.trim()) sta.focus({ preventScroll: true }); else sideUnpin(bk, p);
  });
  n.querySelector("button").addEventListener("click", () => { sideUnpin(bk, p); sta.focus({ preventScroll: true }); }); // 字があっても外す
  spNodes.set(p, n);
  return n;
}
const sideFocusPin = (p, bk) => { const f = spNode(p, bk).querySelector("textarea"); if (!f.isConnected) return; f.focus({ preventScroll: true }); f.scrollIntoView({ block: "nearest" }); f.setSelectionRange(f.value.length, f.value.length); };
// サイドの返事の行を押す: 札が無ければ足して、そのひとこと欄に焦点。もう一度押すと、ひとことも選んだ札も無ければ外し、あれば欄に焦点を戻す (本筋の札・Esc と同じ keepPin の側)
function sidePinRow(row) {
  const b = sideCur();
  if (!b || !row.dataset.pin) return;
  const bk = pinsKey(b), all = sidePins.get(bk) ?? [], key = `${row.closest(".a").dataset.name}#${row.dataset.pin}`, p = all.find((x) => x.key === key);
  if (p && !p.pick && !p.comment.trim()) return sideUnpin(bk, p);
  if (p) return sideFocusPin(p, bk);
  const np = sideNewPin(row);
  sidePins.set(bk, [...all, np]);
  renderSide();
  row.scrollIntoView({ block: "nearest" }); // 札の列が増えると .sm が縮み、押した行が下に隠れる
  sideFocusPin(np, bk);
}
// サイドの返事の『決めること』の札を押す (本筋の pickChoice と同じ): その行の青い札が無ければ作って選ぶ。同じ札 = 選びを外す、別の札 = 置き換え。
// 選びもひとことも無くなったら札ごと外す。焦点は移さない (スマホでキーボードを出さない)。絵の組の頭の写しは元の行として押す
function sidePickChoice(btn) {
  const b = sideCur(), m = btn.closest("[data-mirror]"), row = m ? btn.closest(".a").querySelector(`.ln[data-ch="${m.dataset.mirror}"]`) : btn.closest("[data-pin]");
  if (!b || !row?.dataset.pin) return; // 錨の無い返事では何もしない
  const bk = pinsKey(b), key = `${row.closest(".a").dataset.name}#${row.dataset.pin}`, c = btn.dataset.c;
  let all = sidePins.get(bk) ?? [], p = all.find((x) => x.key === key);
  if (!p) { p = sideNewPin(row); all = [...all, p]; }
  p.pick = p.pick === c ? "" : c;
  if (!p.pick && !p.comment.trim()) all = all.filter((x) => x !== p);
  if (all.length) sidePins.set(bk, all); else sidePins.delete(bk);
  renderSide();
}
// 送れた後: 送る前に取った札 (同じ物) で、送っている間に字が変わっていない物だけ消す。外して作り直した札・書き換えた札は残す
const sideDropSent = (bk, snap) => { const left = (sidePins.get(bk) ?? []).filter((p) => !snap.some(([q, s]) => q === p && JSON.stringify(p) === s)); if (left.length) sidePins.set(bk, left); else sidePins.delete(bk); };
// ＋・💬 を断られた: 上限なら注意書き (一覧と『閉じる』つき)、ほかは理由の 1 行
async function sideRefused(r, name) {
  const say = await r.text(), full = r.headers.has("x-rmv-side-limit");
  sideFull = full ? { name, say } : null;
  sideErr = full ? "" : say;
}
const sideFullOff = () => { sideFull = null; sideErr = ""; renderSide(); }; // sideErr = 一覧の × が効かなかった理由
stabs.addEventListener("click", async (ev) => {
  const x = ev.target.closest(".x");
  if (x) { const n = +x.dataset.x, parent = sideData.parent, b = sideData.branches.find((y) => y.n === n), bk = b && pinsKey(b); if (sideTab === n) sideTab = 0; const r = await sideClose(parent, n); sideErr = r.ok ? "" : await r.text(); if (r.ok) { sideDrafts.delete(`${parent}:${n}`); if (bk) sidePins.delete(bk); if (sideShown === `${parent}:${n}`) sideShown = null; } return sideLoad(); } // 閉じた枝の書きかけと青い札は捨てる (番号を使い直しても前の字が出ない)。made は閉じる前に控える
  const add = ev.target.closest(".add");
  if (add) {
    sideJustSent = SIDE_TOUCHED;
    const name = curName();
    if (sideFull?.name === name && !sideData?.rex) return sideFullOff(); // もう一度 ＋: 上限の注意書きを閉じる。Rex の会話は、今までどおり開くのを試す
    add.disabled = true;
    const r = await sidePost("/side/open", { name });
    if (curName() === name) { if (r.ok) { sideTab = (await r.json()).n; sideErr = ""; sideFull = null; } else await sideRefused(r, name); }
    add.disabled = false; // もう一度押せるように戻す (断られた後・もう開いているサイドの返事で押した後)。列の中身が同じなら描き直されず、灰色のまま残る
    return sideLoad();
  }
  const t = ev.target.closest("button[data-n]");
  if (t) { sideTab = +t.dataset.n; renderSide(); if (sideTab) sideLoad(); }
});
snote.addEventListener("click", async (ev) => {
  if (ev.target.closest("button[data-off]")) return sideFullOff();
  const x = ev.target.closest("button[data-p]");
  if (!x) return;
  const r = await sideClose(x.dataset.p, +x.dataset.n);
  sideErr = r.ok ? "" : await r.text();
  sideLoad();
});
// 届いたか分からない文: 『もう一度送る』= 待ちに戻す / 『捨てる』= 送らない。パスのリンクは本筋の返事と同じく既定アプリで開く
spanel.addEventListener("click", async (ev) => {
  const qa = ev.target.closest("button[data-qa]");
  if (qa) {
    const parent = sideData?.parent, n = sideTab, key = `${parent}:${n}`;
    const t = sideData?.branches.find((b) => b.n === n)?.queue?.find((x) => x.id === qa.dataset.id)?.text;
    if (qa.dataset.qa === "drop" && t) sidePending.set(key, (sidePending.get(key) ?? []).filter((x) => !x.startsWith(t))); // 捨てた文は待ちの吹き出しからも消す
    const r = await sidePost("/side/queue", { parent, n, id: qa.dataset.id, act: qa.dataset.qa });
    spanel.querySelector(".sw").textContent = r.ok ? "" : await r.text();
    return sideLoad();
  }
  const ch = ev.target.closest(".sm .a .choice");
  if (ch) return sidePickChoice(ch);
  if (!ev.target.closest(".sm") || openPathLink(ev)) return;
  // 札の隙間・リンク・ボタン・欄・画像や動画・図の拡大と、文字の選択中は青い札にしない (本筋の返事の click と同じ除け)
  if (ev.target.closest(".choices, a, button, input, textarea, iframe, .media, .pin, .mmzoom") || String(getSelection())) return;
  const row = ev.target.closest(".a [data-pin]");
  if (row) sidePinRow(row);
});
// サイドの『送信』『Hand off Main』『＋』とカードの 💬 (ひとことあり) をボタンで押した後は、焦点がどの欄にも無く (↑↓ ですぐ会話を移れるように、欄へは移さない)、続けて押した ⌘+Enter が本筋の下書きを送る。
// そこで、ほかのキーかクリックが来るまでの間の ⌘+Enter を 1 回だけ止めて、1 行で知らせる。印は押した時に付ける (返事を待つ間と、送れなかった時も止まる)
// at = 1 行を出す所の順。字が画面の中に見える最初の所に出す: サイドの知らせの行 → タブの列の下 (メインのタブを見ている間) → 本筋の『送信』の横 (ページを送ってある時)
const sideWhy = spanel.querySelector(".sw"), akmsg = document.getElementById("akmsg");
const SIDE_HELD = { say: "サイドの送信の直後なので送っていません。もう一度押すと送ります", at: [sideWhy] }, SIDE_TOUCHED = { say: "サイドを触った直後なので送っていません。もう一度押すと送ります", at: [sideWhy, snote, akmsg] };
for (const t of ["keydown", "pointerdown", "click"]) document.addEventListener(t, (ev) => { // capture: 途中で止められるキーも拾う
  if (ev.repeat || ["Meta", "Control", "Shift", "Alt"].includes(ev.key)) return; // 修飾キーだけの打鍵と押しっぱなしは操作に数えない
  if (t !== "pointerdown") sideUnsay(); // 押し下げた時に消すと下の行がずれて、そのクリックが外れる
  if (!(ev.key === "Enter" && (ev.metaKey || ev.ctrlKey))) sideJustSent = null;
}, true);
// 1 行を消し、そこに元からあった字 (送れなかった理由など) に戻す。タブの列の下は drawSide が描く
function sideUnsay() {
  const h = sideHeld;
  if (!h) return;
  sideHeld = null;
  if (h.at === snote) drawSide(); else if (h.at.textContent === h.say) h.at.textContent = h.was;
}
// 画面の中に見えているか (画面の外・隠れている・上に貼り付いた帯の下なら false)
const onScreen = (el) => { const r = el.getBoundingClientRect(); return [r.top + 1, r.bottom - 1].every((y) => el.contains(document.elementFromPoint((r.left + r.right) / 2, y))); };
function sideSay({ say, at }) {
  if (sideTab) drawSide(); // 番号だけ替わって欄がまだ出ていない一瞬なら先に開く (後から開くと赤ペンのカードが『送信』の列へ移り、その横に出した字が画面の下へ外れる)
  for (const el of at) {
    sideUnsay();
    sideHeld = { say, at: el, was: el.textContent, tab: sideTab };
    if (el === snote) drawSide(); else el.textContent = say;
    if (onScreen(el)) return; // 見えなければ次の所
  }
  if (sideTab && at.length > 1) { mainEl.scrollTop = 0; sideSay({ say, at: [snote] }); } // どこも見えない: 開いたサイドを先頭へ戻して、タブの列の下に出す (💬 を押した行までページを送ったままサイドに入れ替わる幅。メインのタブを見ている間は動かさない)
}
// 描き直しの後も 1 行を残す: 待つ間に止めてからタブが替わったら、見える所へ出し直す。ほかの字に書き換わっていたら、その字を控えて出し直す (『送信』のボタンの後は、送れなかった理由が 1 行に替わる)
function renderSide() {
  drawSide();
  const h = sideHeld;
  if (!h || h.say === SIDE_HELD.say) return;
  if (h.tab !== sideTab) sideSay(SIDE_TOUCHED);
  else if (h.at !== snote && h.at.textContent !== h.say) { h.was = h.at.textContent; h.at.textContent = h.say; }
}
// ui/list.js の ⌘+Enter が本筋の『送信』を押す手前で呼ぶ。止めたら true。送れる下書きが無い時は止めない (『もう一度押すと送ります』が嘘になる)
function sideHold() {
  const mark = sideJustSent, hold = !!mark && hasDraft(curName()) && !document.getElementById("send").disabled;
  sideJustSent = null;
  if (hold) sideSay(mark);
  return hold;
}
// サイドへ送る: 青い札の行 → 引用の札の 2 行 (💬) → 欄の字。引用と欄の字は続けて読む 1 つの問いなので、札の行はその前に置く。空の部分は入れない。button = 『送信』のボタンから来た時
async function sideSend(button = false) {
  if (sideHandWord(sta.value)) return sideHandoff(true); // 欄に『handoff main』とだけ打った: Hand off Main を押したのと同じ (語はどこにも送らない)
  const b = sideCur(), typed = sta.value, n = sideTab, parent = sideData?.parent, key = `${parent}:${n}`, sq = sideQuotes.get(key);
  if (!b || !parent || sideSending) return;
  const bk = pinsKey(b), made = b.made, pins = sidePins.get(bk) ?? [], snap = pins.map((p) => [p, JSON.stringify(p)]);
  const text = [...pins.map(sidePinText), sq?.text, typed.trim() ? typed : ""].filter(Boolean).join("\n");
  if (!text) return; // 字も札も無い時だけ止める
  if (button) sideJustSent = SIDE_HELD;
  sideSending = true; renderSide();
  const why = spanel.querySelector(".sw");
  try {
    const r = await sidePost("/side/send", { parent, n, made, text }); // made: 別の端末で閉じて同じ番号で開き直された枝なら server が 409 で断る (札・引用・欄は全部残る)
    if (r.ok) {
      sidePending.get(key)?.push(text) ?? sidePending.set(key, [text]);
      if (sideQuotes.get(key) === sq) sideQuotes.delete(key);
      sideDropSent(bk, snap);
      if ((sideDrafts.get(key) ?? "") === typed) { sideDrafts.set(key, ""); if (sideShown === key) sta.value = ""; } // 送っている間に足した字は残す
      if (why.textContent === sideHeld?.say) sideHeld.was = ""; else why.textContent = ""; // 送っている間に止めた知らせは残す
    } else why.textContent = await r.text(); // 送れなかった文は欄に残す
  } catch (e) { why.textContent = `送れなかった: ${e.message ?? e}`; }
  finally { sideSending = false; }
  sideLoad();
}
// 『Hand off Main』: 札・欄の文とサイドの最後の返事の全文 (切らない) を、枝を起こした本筋の返事の行 (b.reply) へ本筋の送信と同じ /send で送り、メインのタブへ移る。
// 送り先は curName() でなく b.reply (古い行を表示中でも親そのものへ届く)。欄が空なら頭の行と最後の返事だけ。返事がまだ無い枝は札か欄の文が要る。送れなければ移らず、欄の文を残して理由を出す
const SIDE_HANDOFF = "Hand off Main"; // ボタンの字 (替えるならここ 1 か所)
// 欄の全体が『handoff main』だけか: 空白・ハイフン・中黒と大文字小文字を無視し、カタカナの『ハンドオフメイン』も当てる。文の中に含むだけ・後ろに文が続く形は当てない
const sideHandWord = (s) => /^(handoffmain|ハンドオフメイン)$/.test(s.toLowerCase().replace(/[\s\-‐・･]/g, ""));
const sideHandoffText = (b, said) => {
  const last = sideLast(b);
  return [`【サイドから】(${hhmm(new Date(sideTs(b)))} の返事のサイド)`, said, ...(last ? [`サイドの最後の返事 (${hhmm(new Date(last.ts))}):`, `「${last.body.trim()}」`] : [])].filter(Boolean).join("\n"); // 欄も札も空なら空行を挟まない
};
handBtn.textContent = SIDE_HANDOFF;
handBtn.title = "青い札・引用の札・欄の文とサイドの最後の返事を本筋の会話へ送り、メインのタブへ戻る。欄が空でも押せる (欄に handoff main とだけ打って送っても同じ)";
// word: 欄に打った語から来た時。語は本文に入れず、欄が空で押したのと同じ扱いにする。押せない枝なら、サイドへも送らず欄の字を残して理由を出す
async function sideHandoff(word = false) {
  const b = sideCur(), raw = sta.value, typed = word ? "" : raw, n = sideTab, parent = sideData?.parent, key = `${parent}:${n}`, sq = sideQuotes.get(key);
  const why = spanel.querySelector(".sw");
  if (word && !sideSending && b && !sideCanHand(b)) { why.textContent = b.reply ? "サイドに返事がまだ無いので、Hand off Main で本筋へ送る物が無い" : "この枝は送り先の本筋の返事が分からないので、Hand off Main できない"; return; }
  if (!b?.reply || !parent || sideSending) return;
  const bk = pinsKey(b), pins = sidePins.get(bk) ?? [], snap = pins.map((p) => [p, JSON.stringify(p)]);
  const said = [...pins.map(sidePinText), sq?.text, typed.trim() ? typed : ""].filter(Boolean).join("\n"); // 『送信』と同じ並び
  if (!said && !sideLast(b)) return; // 札も欄の字もサイドの返事も無い (押せない枝)
  const mark = word ? null : { ...SIDE_TOUCHED };
  if (mark) sideJustSent = mark;
  sideSending = true; renderSide();
  try {
    const r = await fetch("/send", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: b.reply, text: sideHandoffText(b, said), focus: false }) });
    if (r.ok) {
      if (mark && sideJustSent === mark) sideJustSent = null; // 送れたらメインへ移るので止めない。待つ間に押した別の 💬・＋ の印は残す
      if (sideQuotes.get(key) === sq) sideQuotes.delete(key);
      sideDropSent(bk, snap);
      if ((sideDrafts.get(key) ?? "") === raw) { sideDrafts.set(key, ""); if (sideShown === key) sta.value = ""; } // 打った語も消す。送っている間に足した字は残す
      why.textContent = "";
      if (sideData?.parent === parent && sideCur()?.made === b.made) sideTab = 0; // 押した枝を見ている時だけメインへ (サイドは閉じない)
    } else why.textContent = (await r.text()) || String(r.status); // 送れなかった札と文は残す
  } catch (e) { why.textContent = `送れなかった: ${e.message ?? e}`; }
  finally { sideSending = false; }
  renderSide();
}
handBtn.addEventListener("click", () => sideHandoff());
// サイドで聞く文: 1 行目 = どの返事のどこか / 2 行目 = 指した行の全文 / 3 行目 = 選んだ札とひとこと / 📎 = そのピンの写真のパス (1 行 1 枚)
const sideMessage = (p, k, d) => [`【サイドで聞く】${cur?.ts ? `${hhmm(new Date(cur.ts))} の返事の ` : ""}${p.anchor}`, `「${p.full ?? p.quote}」`, [p.pick, p.comment.trim()].filter(Boolean).join(" "),
  ...d.imgs.filter((i) => i.pin === k && i.path).map((i) => `📎 ${i.path}`)].filter(Boolean).join("\n");
// カードの 💬 : ひとことがあればその返事のサイドへすぐ送る (無ければ起こして、立ち上がったら送る)。ひとことが空なら送らず、欄の上に引用の札を出し、空の欄に焦点を置く。
// どちらもサイドのタブへ切り替える。カードと本筋の下書き (札の数・『赤 N』) には触らない
async function askSide(k) {
  const name = curName(), d = drafts.get(name), p = d?.pins.get(k), ak = name + "\0" + k;
  if (!p || askingPins.has(ak)) return;
  const text = sideMessage(p, k, d), say = !!p.comment.trim();
  if (say) sideJustSent = SIDE_TOUCHED; // ひとことが空の時は欄へ焦点が入る
  askingPins.add(ak); renderSide();
  let r = null;
  try { r = await sidePost("/side/ask", say ? { name, text } : { name }); } catch (e) { sideErr = `送れなかった: ${e.message ?? e}`; }
  askingPins.delete(ak);
  if (curName() !== name) return; // 遅れて返った: 別の返事へ移っていたら切り替えない
  if (r && !r.ok) await sideRefused(r, name); // 上限・起動の失敗: 理由を出し、カードは残す
  if (!r?.ok) {
    if (!sideFull) return renderSide();
    await sideLoad(); // 上限の一覧は今の枝で出す
    if (sideFull?.name === curName() && !onScreen(snote)) mainEl.scrollTop = 0; // 下の行で押すと、注意書きは本文の先頭に出て見えない幅がある: 断られた時の 1 回だけ先頭へ戻す (読み直しでは動かさない)
    return;
  }
  const j = await r.json(), key = `${j.parent}:${j.n}`;
  sideErr = ""; sideFull = null; sideTab = j.n;
  if (say) sidePending.get(key)?.push(text) ?? sidePending.set(key, [text]);
  if (!say) sideQuotes.set(key, { text: text.split("\n").slice(0, 2).join("\n"), label: `${cur?.ts ? hhmm(new Date(cur.ts)) + " の返事の " : ""}${p.anchor} 「${cut(p.full ?? p.quote, 20)}」` }); // 別の行の 💬 は札を入れ替える。欄に書きかけた字は残す
  await sideLoad();
  if (!say && sideTab === j.n && !spanel.hidden) { sta.focus(); sta.setSelectionRange(sta.value.length, sta.value.length); }
}
spanel.querySelector(".si button").addEventListener("click", () => sideSend(true));
spanel.querySelector(".sq").addEventListener("click", (ev) => { if (ev.target.closest("button")) { sideQuotes.delete(sideShown); renderSide(); sta.focus(); } });
sta.addEventListener("input", () => { if (sideShown) sideDrafts.set(sideShown, sta.value); sideButtons(); });
// 変換中 (サイドの欄と青い札のひとこと欄) は #side を動かさない (動かすと変換が切れる)
spanel.addEventListener("compositionstart", (ev) => { if (ev.target.matches?.("textarea")) sideComposing = true; });
spanel.addEventListener("compositionend", () => { sideComposing = false; });
// サイドの中の ⌘+Enter (Ctrl+Enter) は、焦点が欄でもボタンでも、変換中でも、送る物が無くても外へ流さない (document の ⌘+Enter は本筋の『送信』を押す)。
// 送るのは焦点がサイドの欄か青い札のひとこと欄で、変換中でない時だけ
spanel.addEventListener("keydown", (ev) => {
  if (ev.key !== "Enter" || !(ev.metaKey || ev.ctrlKey)) return;
  ev.preventDefault(); ev.stopPropagation();
  if (!ev.isComposing && ev.target.matches?.("textarea")) sideSend();
});
addEventListener("resize", renderSide);
setInterval(() => { if (sideFull || sideTab || curName() !== sideFor || sideData?.branches.some((b) => b.state === "starting" || b.state === "stopping" || (b.state === "live" && b.queue?.length))) sideLoad(); }, 2000); // 上限の注意書きが出ている間 (ほかの端末で空きができたら消す)・サイドを開いている間・表示中の行が替わった時・起動中の枝か、送る文の残る動いている枝がある間だけ読み直す (止まった・失敗した枝に残る文は、もう送られない)
function layoutMargin() {
  if (composingPin) { if (document.activeElement?.closest?.(".pin")) return; composingPin = false; } // 変換中の欄ごと返事が描き直されると compositionend が届かない (段の下の欄は #reply の中)。欄に焦点が無ければ変換は終わっている
  const d = drafts.get(curName()), desktop = document.documentElement.classList.contains("wide"); // wide は narrow と同時に付かない (ui/mode.js)
  if (margin.hidden === desktop) margin.hidden = !desktop;
  // 測る値 (getBoundingClientRect) は html の zoom を掛けた見た目の px、書く style.top / height と scrollTop は掛ける前の px。z で割って揃える (2026-11-15 user「X軸がずれる」: zoom 0.9 でカードが行より上、1.2 で下に出ていた)
  const z = parseFloat(document.documentElement.style.zoom) || 1, h = (node) => node.getBoundingClientRect().height / z;
  const available = desktop && margin.getBoundingClientRect().width / z >= 160;
  const entries = d ? [...d.pins].filter(([, p]) => p.open).map(([k, p]) => ({ k, p })) : []; // 札だけで選んだピン (open でない) は欄を出さない
  const mainRect = mainEl.getBoundingClientRect(), placed = [], fallback = [];
  const inline = isMobileUA && penFold && !document.documentElement.classList.contains("split"); // スマホ 1 列で赤ペン欄を開いていない間は、段の本文の末尾に置く
  entries.forEach((entry) => {
    entry.node = pinNode(entry.p, entry.k);
    const into = inline && marginAnchor(entry);
    entry.node.querySelector("textarea").placeholder = into ? `${entry.p.anchor} へのひとこと` : "ひとこと";
    if (into) { // 段 (.blk) の本文の末尾。段の外 (冒頭など) は返事の直下の塊の後ろ
      const host = into.closest(".blk")?.querySelector(":scope > .body") ?? into.closest(".blk");
      if (host) movePin(entry.node, host); else { const top = into.closest("#reply > *") ?? into; movePin(entry.node, top.parentElement, top.nextSibling); }
      return;
    }
    const anchor = available && marginAnchor(entry);
    if (anchor && anchor.getBoundingClientRect().height > 0) {
      entry.anchor = anchor; entry.top = (anchor.getBoundingClientRect().top - mainRect.top) / z + mainEl.scrollTop;
      placed.push(entry);
    } else fallback.push(entry);
  });
  const live = new Set(entries.map((entry) => entry.node));
  [...margin.children, ...pinsEl.children, ...document.querySelectorAll("#reply .pin")].forEach((node) => { if (!live.has(node)) { marginResize.unobserve(node); node.remove(); } });
  rmvScreen({ type: "margin", pins: d?.pins.size ?? 0, fallback: fallback.length }); // 欄を出さないピンだけの時も、下の欄は 1 行に畳む
  // ponytail: 既存カードを並べ替えず、新規カードだけ文書順の位置へ差し込む。
  placed.sort((a, b) => a.anchor === b.anchor ? 0 : (a.anchor.compareDocumentPosition(b.anchor) & Node.DOCUMENT_POSITION_FOLLOWING ? -1 : 1)).forEach((entry) => { movePin(entry.node, margin, [...margin.children].find((n) => (+n.style.top || 0) > entry.top)); marginResize.observe(entry.node); });
  fallback.forEach((entry) => {
    movePin(entry.node, pinsEl); marginResize.observe(entry.node);
  });
  const tops = stackNotes(placed.map((entry) => ({ top: entry.top, h: h(entry.node) })), 4);
  tops.forEach((top, i) => { const v = `${top}px`; if (placed[i].node.style.top !== v) placed[i].node.style.top = v; });
  const height = placed.length ? `${tops[tops.length - 1] + h(placed[placed.length - 1].node) + 32}px` : "0px";
  if (margin.style.height !== height) margin.style.height = height;
  margin.hidden = !placed.length;
  renderSide(); // メインの札の枚数・幅の境目・カードの 💬
}

let penFold = false; // スマホ: 赤ペン欄を畳んでいる
function renderTray() {
  const d = drafts.get(curName());
  const tray = document.getElementById("tray");
  tray.hidden = !d || !d.pins.size;
  if (isMobileUA) { // 畳んでいる間 (penFold) は帯に『赤ペン N』を出す。赤ペンが空になったら畳みも解く
    if (tray.hidden) penFold = !document.documentElement.classList.contains("split"); // ピンが無くなったら初めの形に戻す: 1 列は畳んだ形 (段の下に書く)、2 列は赤ペン欄を開く形
    const s = rmvScreen({ type: "tray", shown: !tray.hidden, penFold });
    const dpen = document.getElementById("dpen"); dpen.hidden = !penFold || tray.hidden; dpen.querySelector("b").textContent = d ? d.pins.size : "";
    document.getElementById("dsend").hidden = !s.dsend; // 帯の送信は 1 列の畳んだ間だけ (赤ペン欄を開くと欄の送信 1 つ、2 列は今までどおり)
    placeNav();
    backSync(); // ピンの数だけ戻るの印を積む
  } // スマホ: 赤ペン中は下の欄を赤ペン欄に入れ替える (送信欄と 2 段に積まない)
  scheduleMargin();
  const free = document.getElementById("free");
  if (free.value !== (d?.free ?? "")) free.value = d?.free ?? "";
  if (d) { // 外れたピンの写真も外す (その場で詰める: 積んでいる途中の addImages が同じ配列を持っている)
    for (let i = d.imgs.length - 1; i >= 0; i--) if (d.imgs[i].pin != null && !d.pins.has(d.imgs[i].pin)) { URL.revokeObjectURL(d.imgs[i].url); d.imgs.splice(i, 1); }
    d.pins.forEach((p, k) => { const n = d.imgs.filter((i) => i.pin === k).length, a = pinNode(p, k).querySelector(".pa"); a.textContent = n ? `📎${n}` : "📎"; a.classList.toggle("on", n > 0); });
  }
  const fimgs = document.getElementById("fimgs");
  fimgs.hidden = !(d?.imgs.length);
  fimgs.innerHTML = d?.imgs.map((p, i) => `<span class="cimg">${thumb(p)}${p.pin != null ? `<i class="pk">${esc(d.pins.get(p.pin)?.anchor ?? "")}</i>` : ""}<button data-i="${i}" title="外す">×</button></span>`).join("") ?? "";
  const send = document.getElementById("send");
  send.disabled = sendingNotes.has(curName()) || !canSendNotes();
  if (isMobileUA) document.getElementById("dsend").disabled = send.disabled;
  send.title = cur?.bot ? "Bot の会話へ手紙で送る" : cur?.codex ? "Codex の会話のキューに積む (文字だけ)" : cur?.terminal ? "返事を出した端末へ打ち込む" : "この返事は Orca / herdr の外で出たので送れません。コピーして貼ってください";
}
const refresh = () => { applyMarks(); renderTray(); };

// 赤ペンで送る 1 行『決めること-ⅰ「問い…」→ 札の字 ひとこと』。サイドの青い札 (sidePinText) も同じ形で、頭に返事の時刻が付く
const pinLine = (anchor, quote, say) => `${anchor}「${quote}」${say ? `→ ${say}` : ""}`;
function message(d) {
  const head = cur?.ts ? `【赤ペン】(${hhmm(new Date(cur.ts))} の返事へ)` : "【赤ペン】";
  // ピンの写真はそのピンの行の直下に 1 行 1 枚のパスで置く (クリップボードの [Image #N] ではどのピンの写真か届かない)
  // 選んだ札の字はひとことの欄に入れず、送る時にひとことの前へ付ける (『→ 札の字 ひとこと』)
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

// パスのリンク: 普通のクリックで既定アプリ (open 型) / ⌥クリックで Finder に表示 (open 型も /file 型も)。⌥クリックの既定動作 (Chromium はリンク先をダウンロードする) は止める。本筋の返事とサイドの返事で使う
function openPathLink(ev) {
  const pa = ev.target.closest("a"), pp = pa?.dataset.open ?? (ev.altKey && pa?.getAttribute("href")?.startsWith("/file?p=") ? new URL(pa.href).searchParams.get("p") : null);
  if (!pp) return false;
  ev.preventDefault();
  fetch("/open", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ p: pp, reveal: ev.altKey }) })
    .then(async (res) => { if (!res.ok) pa.title = await res.text(); }, (e) => { pa.title = String(e); }); // 失敗は title に出す
  return true;
}
const openPin = (d, k, t, open = true) => {
  d.pins.set(k, { anchor: t.dataset.anchor, quote: cut(textOf(t), 30), full: textOf(t).replace(/\s+/g, " ").trim(), comment: "", pick: "", open }); // full = 行の全文 (サイドで聞く文の 2 行目)。pick = 選んだ札の字 (← → で行き来しても札の印とひとことの頭を描き直せる)。open = ひとことの欄を出す
  sideTab = 0; // サイドを見ている間に赤ペンを付けたらメインのタブへ (枝は残す)
  penFold = isMobileUA && !document.documentElement.classList.contains("split"); // 2 列 (と PC) は赤ペン欄を開く。スマホ 1 列は段の下に欄を出し、下は普段の帯のまま
  rmvScreen({ type: "pin-open", penFold }); // 1 列で付けた時、送信欄を開いていたら畳んで帯に戻す
};
// 札を押す: 未ピンならピンにして札を選ぶ。別の札 = 入れ替え、同じ札 = 選択を外す。ひとことの欄の字には触らない (札の字は送る時に付ける、2026-12-01 user「ここに選択した文字列があるのがうざい」)。
// 字も写真も残らない時だけピンを外す (keepPin)。札で作ったピンはひとことの欄を出さず、focus もしない (2026-12-01 user「選択だけでキーボードが出てきてしまうから良くない」)。欄は『＋ ひとこと』で開く
function pickChoice(btn) {
  const m = btn.closest("[data-mirror]"), t = m ? document.querySelector(`#reply [data-ch="${m.dataset.mirror}"]`) : btn.closest("[data-pin]"); // 絵の組の頭の札は『決めること』の元の行として押す (同じピン・同じ送る文)
  if (!t?.dataset.pin) return; // 錨の無い表示 (Orca の item の知らせ) では元の札と同じく何もしない
  const k = t.dataset.pin, d = draftOf(curName()), c = btn.dataset.c;
  if (!d.pins.has(k)) openPin(d, k, t, false);
  const p = d.pins.get(k);
  p.pick = p.pick === c ? "" : c;
  if (!keepPin(d, k)) d.pins.delete(k);
  refresh();
}
// ひとこと欄へ焦点を移す。右の余白 (#margin) のカードは段の上端の高さに置くので、段の上が帯 (#band) に隠れているとカードも帯の下に入る。
// そのまま focus すると、ブラウザが帯の高さ (scroll-padding-top) を避けて欄を画面の中ほどまで寄せ、本文が最大 365px 飛んでいた (2026-12-01 item 211 の確認で実測)。
// 余白のカードだけ、動かさずに焦点を置き、帯の下に出るぶんだけ寄せる。下の欄 (#tray)・段の下の欄 (スマホ) は今のまま
const focusNote = (f) => { if (!f.closest("#margin")) return f.focus(); f.focus({ preventScroll: true }); f.scrollIntoView({ block: "nearest" }); };
// 『＋ ひとこと』(札の行・スマホの案のカード): 欄を開いて書ける所に焦点を置く。開いている時にもう一度押すと、字も写真も無ければ欄だけ畳む (選んだ札・カードは残す)。
// 足した字か写真がある時は畳まず欄へ焦点を戻す (見えない字を送らない)
function toggleNote(btn) {
  const k = btn.closest("[data-pin]").dataset.pin, d = draftOf(curName()), p = d.pins.get(k);
  if (!p) return;
  if (p.open && !p.comment.trim() && !d.imgs.some((i) => i.pin === k)) { p.open = false; return refresh(); }
  p.open = true; refresh();
  requestAnimationFrame(() => { const f = pinNode(p, k).querySelector("textarea"); if (!f.isConnected) return; focusNote(f); f.setSelectionRange(f.value.length, f.value.length); });
}
document.getElementById("reply").addEventListener("click", (ev) => {
  const im = ev.target.closest(".media img");
  if (im) { zoomSet = [...document.querySelectorAll("#reply .media img")]; return zoomGallery(zoomSet.indexOf(im)); } // 画像は mermaid と同じ全画面 (ホイール拡大・ドラッグ・Esc・← →)
  const cb = ev.target.closest(".cpbtn");
  if (cb) return copyWithFeedback(cb, cb.previousElementSibling.textContent.replace(/\n$/, ""));
  if (openPathLink(ev)) return;
  const add = ev.target.closest(".addc");
  if (add) return toggleNote(add); // 行の赤ペン (下の押すたびに付け外し) より先に受ける
  const btn = ev.target.closest(".choice");
  if (btn) return pickChoice(btn);
  if (ev.target.closest(".choices")) return; // 札と札の間の隙間: 何もしない (行の赤ペンにすると欄が開いてキーボードが出る)
  if (ev.target.closest("a, input, textarea, iframe, .media, .pin")) return; // 画像・動画・音声の操作と段の下のひとこと欄ではピンを付けない
  const d = draftOf(curName());
  const mm = ev.target.closest("pre.mermaid");
  if (mm?.querySelector("svg") && (ev.target.closest(".mmzoom") || !ev.target.closest("svg [data-pin]"))) return openZoom(mm.querySelector("svg")); // 図の空き地 / ⤢
  if (String(getSelection())) return; // 文字を選択している最中はピンにしない
  const t = ev.target.closest("[data-pin]");
  if (!t) return;
  const k = t.dataset.pin;
  if (d.pins.has(k)) d.pins.delete(k);
  else openPin(d, k, t, !t.matches("table.cards tr")); // スマホの案のカード: 選んだ印だけ付け、欄を開かず焦点も移さない (札と同じ。欄は『＋ ひとこと』)
  refresh();
  const p = d.pins.get(k);
  if (p?.open) requestAnimationFrame(() => { const f = drafts.get(curName())?.pins.get(k) === p && pinNode(p, k).querySelector("textarea"); if (f) focusNote(f); });
});
const pinInput = (ev) => {
  const k = ev.target.closest("[data-k]")?.dataset.k;
  const p = k != null && drafts.get(curName())?.pins.get(k);
  if (p) { p.comment = ev.target.value; scheduleMargin(); }
};
// Esc (ひとこと欄): 空ならそのピンを外す / 書きかけなら欄を抜けるだけ (打った文字は消さない)。PC は Enter だけでは改行しない (1 行欄だった頃と同じ)、Shift+Enter で改行。スマホは Shift+Enter が打てないので Enter で改行 (2026-12-07 user)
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
  const ps = ev.target.closest("[data-ps]");
  if (ps) return askSide(ps.dataset.ps);
  const pa = ev.target.closest("[data-pa]");
  if (pa) { const n = curName(), d = draftOf(n), k = pa.dataset.pa; fileTo = { n, d, k, p: d.pins.get(k) }; return ffile.click(); } // 押した時の下書きとピンに固定する
  const x = ev.target.closest("[data-x]");
  if (!x) return;
  const d = draftOf(curName());
  d.pins.delete(x.dataset.x);
  refresh();
};
// ピンのひとこと欄に貼った・落とした写真はそのピンに付ける (文字の貼り付けは既定動作のまま)
const pinFiles = (ev, files) => {
  const fs = files.filter(isMedia), k = ev.target.closest("[data-k]")?.dataset.k, n = curName(), d = drafts.get(n), p = k != null && d?.pins.get(k);
  if (!fs.length || !p) return;
  ev.preventDefault();
  attachNote({ n, d, k, p }, fs);
};
[pinsEl, margin, document.getElementById("reply")].forEach((el) => { // #reply = スマホ 1 列の段の下のひとこと欄
  el.addEventListener("input", pinInput); el.addEventListener("keydown", pinKeydown); el.addEventListener("click", pinClick);
  el.addEventListener("paste", (ev) => pinFiles(ev, [...(ev.clipboardData?.files ?? [])]));
  el.addEventListener("drop", (ev) => pinFiles(ev, droppedImages(ev)));
  el.addEventListener("compositionstart", () => { composingPin = true; });
  el.addEventListener("compositionend", () => { composingPin = false; scheduleMargin(); });
});
marginResize.observe(mainEl);
new ResizeObserver(fitTopic).observe(document.getElementById("stamp")); // 窓の幅・Fold の開閉・拡大・送信済の表示・件数の桁
["bar", "topic", "chips", "ask", "reply"].forEach((id) => marginResize.observe(document.getElementById(id)));
document.getElementById("ask").addEventListener("toggle", scheduleMargin);
document.addEventListener("rmx-wide", scheduleMargin);
document.fonts?.ready.then(scheduleMargin);
document.fonts?.addEventListener("loadingdone", scheduleMargin);
document.getElementById("reply").addEventListener("load", scheduleMargin, true);
document.getElementById("reply").addEventListener("loadedmetadata", scheduleMargin, true);
document.getElementById("free").addEventListener("input", (ev) => { draftOf(curName()).free = ev.target.value; });
document.getElementById("fimgs").addEventListener("click", (ev) => {
  const b = ev.target.closest("button[data-i]");
  if (!b) return;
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
  const say = document.getElementById("akmsg");
  try { await navigator.clipboard.writeText(message(draftOf(curName()))); say.textContent = "コピーしました"; }
  catch (e) { say.textContent = `コピーできませんでした: ${e.message ?? e}`; }
};
const noteDraftState = (d) => JSON.stringify([[...d.pins], d.free, d.imgs]);
document.getElementById("send").onclick = async () => {
  const say = document.getElementById("akmsg");
  const n = curName(), codex = cur?.codex, d = drafts.get(n);
  if (!canSendNotes() || !hasDraft(n) || sendingNotes.has(n)) return; // 中身の無い入れ物 (ピンを全部外した後) は送らない。欄が隠れていても Cmd+Enter は #send を押す
  if (!canOf(cur).images && d.imgs.length) { say.textContent = "Codex には画像を送れません。画像を外してから送ってください"; return; }
  const before = noteDraftState(d);
  const body = JSON.stringify({ name: n, livePane: cur.livePane, text: message(d), images: d.imgs.filter((p) => p.pin == null).map((p) => p.path) }); // ピンの写真は本文のパスの行で送る
  sendingNotes.add(n);
  renderTray();
  say.textContent = "送信中…";
  try {
    const r = await fetch("/send", { method: "POST", headers: { "content-type": "application/json" }, body });
    if (!r.ok) {
      const reason = await r.text();
      if (curName() === n) say.textContent = `送れませんでした: ${r.status} ${reason}`;
      return;
    }
    const home = (await r.json().catch(() => null))?.home === true; // Look around の返事の行は Bot の Home の会話へ回る (読めない時は今までどおりの表示)
    const unchanged = drafts.get(n) === d && noteDraftState(d) === before;
    if (unchanged) {
      d.imgs.forEach((p) => URL.revokeObjectURL(p.url));
      drafts.delete(n);
    }
    if (curName() === n) {
      say.textContent = unchanged ? "" : "送信中に編集した下書きを残しました";
      document.getElementById("sent").textContent = `${codex ? "キューに登録" : home ? "Home に送信済" : "送信済"} ${hhmm(new Date())}`;
    }
  } catch (e) {
    if (curName() === n) say.textContent = codex ? "通信が切れ、登録できたか分かりません。Codex のキューを確認してください" : `送れませんでした: ${e.message ?? e}`;
  } finally {
    sendingNotes.delete(n);
    if (curName() === n) refresh();
  }
};

