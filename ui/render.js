"use strict";
// 図の配色はページの CSS 変数から作る (読むのは起動時 1 回。途中の dark/light 切替では描き直さない)
// ponytail: mix は "#rrggbb" だけ読む。上限 = :root の色トークンを 6 桁 hex で書いている間
const css = getComputedStyle(document.documentElement);
const [bg, panel, fg, muted, line, yellow] = ["--bg", "--panel", "--fg", "--muted", "--line", "--yellow"].map((n) => css.getPropertyValue(n).trim());
const rgb = (h) => h.slice(1).match(/../g).map((x) => parseInt(x, 16));
const mix = (a, b, t) => "#" + rgb(a).map((v, i) => Math.round(v + (rgb(b)[i] - v) * t).toString(16).padStart(2, "0")).join("");
const border = mix(line, fg, 0.3), edge = mix(muted, bg, 0.2), soft = mix(bg, fg, 0.035);
window.mermaid?.initialize({ // CDN の mermaid が届かない時は図を元の文字のまま出し、返事と一覧は動かす
  startOnLoad: false,
  theme: "base",
  flowchart: { curve: "basis", padding: 14 },
  themeVariables: {
    darkMode: true,
    fontFamily: getComputedStyle(document.body).fontFamily, fontSize: "17px",
    background: bg, textColor: fg, titleColor: fg,
    primaryColor: panel, primaryTextColor: fg, primaryBorderColor: border, secondaryColor: soft, tertiaryColor: soft,
    mainBkg: panel, nodeBorder: border, nodeTextColor: fg, lineColor: edge, edgeLabelBackground: bg,
    clusterBkg: soft, clusterBorder: line,
    actorBkg: panel, actorBorder: border, actorTextColor: fg, actorLineColor: line, signalColor: edge, signalTextColor: fg,
    labelBoxBkgColor: panel, labelBoxBorderColor: border, labelTextColor: fg, loopTextColor: fg,
    noteBkgColor: mix(bg, yellow, 0.14), noteBorderColor: mix(line, yellow, 0.45), noteTextColor: fg,
    activationBkgColor: soft, activationBorderColor: border, sequenceNumberColor: bg,
    stateBkg: panel, stateBorder: border, stateLabelColor: fg, transitionColor: edge, transitionLabelColor: fg,
    compositeBackground: soft, compositeTitleBackground: panel, altBackground: soft, specialStateColor: muted, innerEndBackground: muted,
  },
});

const esc = (s) => String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);

// 返事中の絶対パス: GET /file でその場に出す型 (server.ts の FILE_EXT と揃える。json は除く) 以外は全部 POST /open。
// 開けるかの最終判定は server だけ (拡張子一覧は持たない。403 は title に出る)
const FILE_EXT = "png|jpe?g|gif|webp|svg|mp4|mov|webm|m4a|mp3|wav|html?|pdf|txt";
const FILE_RE = new RegExp(`\\.(?:${FILE_EXT})$`, "i");
// /home と /mnt (WSL から見た Windows のフォルダ) は rmv が Linux で動いている時だけ: Mac の rmv では開けないので、リンクにせず字のまま出す (印は server.ts が / に付ける)
const ROOTS = "Users|private|tmp|var" + ("linux" in document.documentElement.dataset ? "|home|mnt" : "");
const IS_ROOT = new RegExp(`^/(${ROOTS})/`);
const MEDIA = [["img", /\.(png|jpe?g|gif|webp|svg)$/i], ["video", /\.(mp4|mov|webm)$/i], ["audio", /\.(m4a|mp3|wav)$/i]];
// 生の絶対パス: 直前が語・"/"・`](`・< " ' = (markdown リンク/画像や HTML 属性の中) なら置換しない。末尾の "." は句点として外す
const RAWPATH = new RegExp(`(?<![\\w/<"'=]|\\]\\()/(?:${ROOTS})/[^\\s)\\]"'<>]*\\.[A-Za-z0-9]{1,12}(?![\\w/-]|\\.\\w)`, "gi");
const WHOLE_PATH = new RegExp(`^/(?:${ROOTS})/[^)\\]"'<>\`]*\\.[A-Za-z0-9]{1,12}$`, "i");
const fileURL = (p) => `/file?p=${encodeURIComponent(p)}`;
// open 型 (/file 型以外) は navigable な URL にしない (renderer が <a href="#" data-open> にする)
const pathHref = (p) => !FILE_RE.test(p) ? `#open:${encodeURIComponent(p)}` : fileURL(p);
const mdText = (s) => s.replace(/[[\]\\*_]/g, "\\$&");
// 1 行の生パスを [basename](/file?p=…) に置き換え、画像・動画・音声のパスを media に集める。code span の中は触らない
function linkPaths(t, wholeLine = false) {
  const media = [];
  const link = (p) => {
    if (MEDIA.some(([, re]) => re.test(p))) media.push(p);
    return `[${mdText(p.split("/").pop())}](${pathHref(p)})`;
  };
  const md = t.split(/(`[^`]*`)/).map((s, i) => i % 2 ? s : s.replace(RAWPATH, link)).join("");
  // 既存のリンクを優先し、相対ファイル名で終わる地の文を巻き込まない
  if (wholeLine && md === t && WHOLE_PATH.test(t)) return { md: link(t), media };
  return { md, media };
}
let mediaV = 0;
// 同じ行のメディアは 1 つの .media に入れる (2 つ以上なら CSS で横並び)
function mediaHTML(paths) {
  const one = (p) => {
    const kind = MEDIA.find(([, re]) => re.test(p))?.[0];
    const u = esc(fileURL(p) + "&v=" + mediaV); // 返事ごとに変える: 同じ URL だとブラウザがページ内の古い画像を使い回す (上書きした png が替わらない)
    if (kind === "img") return `<img src="${u}" loading="lazy" title="クリックで拡大">`; // 拡大は zoomImage (mermaid と同じ全画面)
    if (kind === "video") return `<video controls preload="metadata" src="${u}"></video>`;
    return `<audio controls src="${u}"></audio>`;
  };
  return `<div class="media">${paths.map(one).join("")}</div>`;
}

// ```html は sandbox iframe、```mermaid は図、他は通常のコード
// markdown 内の生 HTML は DOMPurify を通す (<img> は残し、onerror / script / iframe は落とす)。
// 返事が web ページ等の外部文を引いた時に、その HTML が viewer と同じ origin で /send (端末へのキー入力) を叩けないように
window.marked ??= { use() {}, parse: (s) => `<pre>${esc(s)}</pre>`, parseInline: esc }; // CDN の marked が届かない時は本文を文字のまま出す
marked.use({
  // markdown リンク・画像の href が絶対パスなら /file 経由にする (renderer より前に token を書き換える)
  walkTokens(t) { if ((t.type === "link" || t.type === "image") && IS_ROOT.test(t.href)) t.href = t.type === "link" ? pathHref(t.href) : fileURL(t.href); },
  renderer: {
    html({ text }) { return window.DOMPurify ? DOMPurify.sanitize(text) : esc(text); }, // DOMPurify が届かない時は素通しせず文字で出す
    // http(s) と /file は新タブ: Orca のフローティングブラウザの viewer から離れないように。他は既定の描画
    // それ以外のスキーム (javascript: 等) は文字だけにする: 返事に混ざった外部文のリンクから /send を叩かせない。href は esc して文字参照でのすり抜けも止める
    link({ href, title, tokens }) {
      const text = this.parser.parseInline(tokens);
      if (href.startsWith("#open:")) return `<a href="#" data-open="${esc(decodeURIComponent(href.slice(6)))}"${title ? ` title="${esc(title)}"` : ""}>${text}</a>`;
      if (/^[a-z][\w+.-]*:/i.test(href) && !/^(https?|mailto):/i.test(href)) return text;
      const tab = /^(https?:\/\/|\/file\?)/i.test(href) ? ` target="_blank" rel="noopener"` : "";
      return `<a href="${esc(href)}"${title ? ` title="${esc(title)}"` : ""}${tab}>${text}</a>`;
    },
    code({ text, lang }) {
      if (lang === "mermaid") return `<pre class="mermaid">${esc(text)}</pre>`;
      if (lang === "html") return `<iframe sandbox="allow-scripts" srcdoc="${esc(text)}"></iframe>`;
      return `<div class="cp"><pre><code${lang ? ` class="language-${esc(lang)}"` : ""}>${esc(text)}</code></pre><button class="mmzoom cpbtn" title="コピー">⧉</button></div>`;
    },
  },
});

// Low-Load の型を固定の置き場所へ写す。行単位で読み、フェンスと表だけ marked に丸ごと渡す。
// ponytail: 認識するのは 行頭 "N. " の段 / ⅰ〜・英字の項目 / 🔴🟡🟢 / 表 / ``` / 見出し / 検証: DECIDE: だけ。上限 = Low-Load 型の返事。
// それ以外の markdown (- 箇条書き・引用・4 スペース code) は 1 行ずつ inline で描き、字下げは幅で表す。
const ROMAN = /^[ⅰ-ⅿ]/;
const LETTER_ITEM = /^(?:[-+*]\s+)?(?:\*\*)?(?:\(([A-Za-z])\)|([A-Za-z])(?:\\?\.|[)）:：．、]))(?:\*\*)?(?=\s|$|[^\x00-\x7F])/;
const PRI = [["🔴", "red"], ["🟡", "yellow"], ["🟢", "green"]];
// 決まり (docs/config.md・low-load.md と同じ 1 行): 『決めること』の ⅰ〜 の行で選ばせる時は『問い: 選択肢 / 選択肢 (推奨)』と書く。rmv は最後の『: 』より後ろを前後に空白のある『 / 』で切り、2 つ以上に分かれた行だけを押せる選択肢ボタンにする。選択肢の中に『: 』と『 / 』を書かず、最後の選択肢の後ろに文を続けず、推奨は選択肢の末尾の『 (推奨)』だけで示す。
// 細目: 『: 』= 半角コロン + 半角空白 (11:30・https:// は当たらない)、『 / 』= 前後とも半角空白 1 つ以上 (docs/a.png・A/B は当たらない)、空の選択肢があれば選択肢ボタンにしない。
// 返り値: null (選択肢ボタンにしない) か { head: 最後の『: 』までの元の字, choices: [{ text: 選択肢ボタンの字, rec: 推奨か, sep: 後ろの『 / 』の元の字 }] }。head + 各 (text + (rec ? " (推奨)" : "") + sep) = 元の行
function splitChoices(t) {
  const s = t.replace(/^[ⅰ-ⅿ]+\s*/, ""), i = s.lastIndexOf(": ");
  if (i < 0) return null;
  const parts = s.slice(i + 2).split(/( +\/ +)/), choices = [];
  for (let j = 0; j < parts.length; j += 2) {
    const rec = parts[j].endsWith(" (推奨)"), text = rec ? parts[j].slice(0, -5) : parts[j];
    if (!text.trim()) return null;
    choices.push({ text, rec, sep: parts[j + 1] ?? "" });
  }
  return choices.length < 2 ? null : { head: t.slice(0, t.length - s.length + i + 2), choices };
}
const chipsHTML = (ch) => ch.choices.map((c, i) => `<button type="button" class="choice${c.rec ? " rec" : ""}" data-c="${esc(c.text)}" style="grid-row:${i + 1}">${esc(c.text)}${c.rec ? '<span class="rs"> (推奨)</span>' : ""}</button>${c.sep ? `<span class="sep">${esc(c.sep)}</span>` : ""}`).join("");
const choicesHTML = (ch) => `${marked.parseInline(linkPaths(ch.head).md)}<span class="choices">${chipsHTML(ch)}<button type="button" class="addc" aria-label="ひとことを足す" aria-pressed="false"></button></span>`;
// 選択肢の絵 (rmv-k7u。決まりは README の『比較カード』): 字下げ 0 の『N-X: 説明』の行で、次の行がパスだけ (画像・動画・音声) か、字が『絵なし』だけの物を比較カードにし、
// 同じ N の比較カードを 1 つの組 (.pics) に横に並べる (間の空行はまたぐ)。それ以外の『N-X:』の行 (説明の文) は今のまま
const PICK = /^(\d+)-([A-Z])[:：]\s*(.*)$/;
const PICK_KEY = /^(\d+-[A-Z])(?=\s|$)/; // 『決めること』の選択肢の頭の記号 (『1-A 一覧を畳む』の 1-A)
// 組の頭 (『問い N: <決めることの行の題>』と選択肢ボタンの写し) と比較カードの推奨の印は、返事を読み終えてから付ける (『決めること』は返事の末尾にある)。
// 比較カードの template.was = 前の形の行 (『1-A: 説明』と最初のパスの行)。段ごとの行メモの引用を前と同じ字にする (redpen.js の textOf)
// dec = 選択肢ボタンにした行 ({ ch, id })。id は行の data-ch、写しの選択肢ボタンは data-mirror で同じ行を指す (押した時の行バッジ・送る文は元の行のもの、redpen.js)
function picsHTML(g, dec) {
  const rec = new Map(); // 記号 → 推奨か。同じ記号が 2 つ以上の選択肢に出て推奨が食い違えば印を出さない
  for (const { ch } of dec) for (const c of ch.choices) { const k = c.text.match(PICK_KEY)?.[1]; if (k) rec.set(k, rec.has(k) && rec.get(k) !== c.rec ? null : c.rec); }
  // 問い N の行: 選択肢が全部『N-X』で始まり N がそろう行。行がちょうど 1 つで、N の組もちょうど 1 つの時だけ頭を出す (Manager 2026-12-02: 対になった問いだけ)
  const rows = dec.filter(({ ch }) => ch.choices.every((c) => c.text.match(PICK_KEY)?.[1].split("-")[0] === g.q));
  const head = rows.length === 1 && g.only ? `<div class="qhd"><div class="qt">問い ${esc(g.q)}: ${marked.parseInline(linkPaths(rows[0].ch.head.replace(/^[ⅰ-ⅿ]+\s*/, "").replace(/:\s*$/, "")).md)}</div><span class="choices" data-mirror="${rows[0].id}">${chipsHTML(rows[0].ch)}</span></div>` : "";
  const card = (c) => {
    const r = rec.get(c.key) === true;
    return `<figure class="pic${r ? " rec" : ""}" data-k="${c.key}"${c.np ? ' data-np=""' : ""}><div class="ph"><div class="ln cap"><b class="pk">${c.key}</b> <span>${c.imgs.length ? marked.parseInline(linkPaths(c.text).md) : '<span class="rs">絵なし</span>'}</span>${r ? '<span class="rs"> (推奨)</span>' : ""}</div>${c.imgs.length ? `<span class="pfn">${c.imgs.map((p) => marked.parseInline(linkPaths(p).md)).join(" ")}</span>` : ""}</div>${c.imgs.length ? mediaHTML(c.imgs) : '<div class="nopic"></div>'}<template class="was">${c.was}</template></figure>`;
  };
  return `<div class="qset">${head}<div class="pics" data-q="${esc(g.q)}">${g.cards.map(card).join("")}</div></div>`;
}
// 報告カード (renderLowLoad の『ⅰ 説明』+ パス) を格子に包む。1 つだけなら包まず前の形のまま
const rpicsHTML = (rp) => rp.length > 1 ? `<div class="rpics">${rp.map((h) => `<div class="rpic">${h}</div>`).join("")}</div>` : rp[0];
// 行頭の 🔴🟡🟢 (色の帯の色を決める丸) を span.pd に包む。色の帯と同じ色の丸は CSS で見せない (reply.css)。textContent には残す (引用・読み上げの字は今と同じ)
// 色の帯と違う色の丸 (1 つの段に 🔴 と 🟢 の行がある時の 🟢) は色の帯に出ないので見せたまま
const priLead = (md) => { const p = PRI.find(([e]) => md.startsWith(e)); return p ? `<span class="pd" data-c="${p[1]}">${p[0]}</span>${marked.parseInline(md.slice(p[0].length))}` : marked.parseInline(md); };
function renderLowLoad(md) {
  const lines = md.replace(/\r\n?/g, "\n").split("\n");
  const blocks = [];
  const foot = [];
  let cur = null;
  const groups = [], dec = []; // 比較カードと選択肢ボタンの行 (picsHTML が返事の終わりに使う)
  const open = (num, label = null) => { cur = { num, label, html: [], pri: new Set() }; blocks.push(cur); };
  const push = (h) => { if (!cur) open(null); cur.html.push(h); };
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    const t = raw.trim();
    const ind = raw.length - raw.trimStart().length;
    if (/^(```|~~~)/.test(t)) {
      const fence = t.slice(0, 3);
      const chunk = [t];
      while (++i < lines.length && !lines[i].trim().startsWith(fence)) chunk.push(lines[i].slice(Math.min(ind, lines[i].length - lines[i].trimStart().length)));
      chunk.push(fence);
      push(marked.parse(chunk.join("\n")));
      continue;
    }
    if (t.startsWith("|")) {
      const chunk = [t];
      while (i + 1 < lines.length && lines[i + 1].trim().startsWith("|")) chunk.push(lines[++i].trim());
      push(`<div class="tbl">${marked.parse(chunk.join("\n")).replace(/[■□]{2,}/g, (b) => `<span class="bar5">${b}</span>`)}</div>`);
      continue;
    }
    const { md: lt, media } = linkPaths(t, true);
    if (/^(検証|DECIDE)\s*[:：]/.test(t)) { foot.push(`<div>${marked.parseInline(lt)}</div>`); continue; }
    if (!t) { if (cur && cur.html.length) cur.html.push('<div class="gap"></div>'); continue; }
    const pk = ind === 0 && t.match(PICK);
    if (pk) {
      const imgs = [];
      let j = i, mixed = false, was = `<div class="ln">${priLead(lt)}</div>`;
      // パスの行に絵でないパス (.html 等) が混ざる時は比較カードにしない (リンクを消さない。Reviewer 2026-12-02 高 2)
      for (let n; j + 1 < lines.length && (n = lines[j + 1].trim()) && !n.replace(RAWPATH, "").trim(); j++) { const p = linkPaths(n, true).media; if (!p.length) break; if (p.length !== n.match(RAWPATH).length) { mixed = true; break; } if (!imgs.length && !media.length) was += `<div class="ln">${priLead(linkPaths(n, true).md)}</div>`; imgs.push(...p); }
      if (!mixed && (imgs.length || pk[3].trim() === "絵なし")) {
        i = j;
        let k = cur ? cur.html.length - 1 : -1;
        while (k >= 0 && cur.html[k] === '<div class="gap"></div>') k--;
        const g = k >= 0 && cur.html[k].q === pk[1] ? cur.html[k] : null, gap = !!cur && k < cur.html.length - 1, last = cur?.html[k];
        // np: 比較カードの前の形なら赤ペンの段落を 1 つ数えていた所 (redpen.js の decorate が組の外の『段落N』の番号を今と同じにするのに使う)
        // 錨の無い段で前の比較カードが絵なし (空行なし) なら、前の形では同じ段落の続きだった (Reviewer 2026-12-02 高 3)
        const np = cur?.num || cur?.label ? gap : gap || (g ? g.cards.at(-1).imgs.length > 0 : !(typeof last === "string" && last.startsWith('<div class="ln" ')));
        const c = { key: `${pk[1]}-${pk[2]}`, text: pk[3], imgs, np, was };
        if (g) { cur.html.splice(k + 1); g.cards.push(c); }
        else { const ng = { q: pk[1], cards: [c] }; groups.push(ng); push(ng); }
        continue;
      }
    }
    // 報告カード (item 302): 字下げ 0 の『ⅰ 説明』の次の行がパスだけ (画像・動画・音声。空白入り・.html 等が混ざれば報告カードにしない) の物。
    // 空行なしで 2 つ以上続けば 1 つの格子 (.rpics) に横に並べる。報告カードの中の字の順は前の形と同じ (説明の行 → ファイル名の行 → 絵)。『決めること』の段の行は選択肢ボタンの選択肢なので対象外
    if (ind === 0 && ROMAN.test(t) && !media.length && t.replace(/^[ⅰ-ⅿ]+\s*/, "") && !(!cur?.num && cur?.label === "決めること")) {
      let j = i, imgs = [], fn = "";
      for (let n; j + 1 < lines.length && (n = lines[j + 1].trim()) && !n.replace(RAWPATH, "").trim(); j++) {
        const p = linkPaths(n, true);
        if (p.media.length !== n.match(RAWPATH).length) { imgs = []; break; }
        if (!imgs.length) fn = `<div class="ln" style="--ind:${lines[j + 1].length - lines[j + 1].trimStart().length}">${priLead(p.md)}</div>`;
        imgs.push(...p.media);
      }
      // 続く行が『ⅱ /b.png』(番号 + パスだけ) なら、前の形ではその絵も同じ .media に入っていた。報告カードにせず前の形のまま
      const nx = lines[j + 1]?.trim() ?? "";
      if (nx.match(RAWPATH) && !nx.replace(RAWPATH, "").replace(ROMAN, "").trim()) imgs = [];
      if (imgs.length) {
        i = j;
        const card = `<div class="ln item" data-item="${t.match(ROMAN)[0]}" style="--ind:0">${marked.parseInline(lt)}</div>${fn}${mediaHTML(imgs)}`, last = cur?.html.at(-1);
        if (last?.rp) last.rp.push(card); else push({ rp: [card] });
        continue;
      }
    }
    // 行頭 "A:" / "A：" (英大文字 1 字 + コロン) の段も番号段落と同じく独立した行メモ対象にする (表の下の 案 A〜D の理由段が直前の "3." に吸収されていた)
    const m = ind === 0 && (raw.match(/^(\d+)\\?\.\s+(.*)$/) ?? raw.match(/^([A-Z])[:：]\s*(.*)$/));
    // 太字だけの行・# 見出しも段の区切りにする (番号段落を使わない返事でも段ごとに行メモが付く)
    // 『**決めること** (user がすべき意思決定)』のように、決めること・残タスクの太字の後ろに括弧の説明が続く行も同じ段の区切りにする (出力スタイルの雛形がこの形で、選択肢ボタンが出ない返事があった)
    const hp = !m && ind === 0 && t.match(/^\*\*(決めること|残タスク)\*\*\s+[(（].*[)）]$/);
    const h = !m && ind === 0 && (t.match(/^\*\*(.+)\*\*$/) ?? hp ?? t.match(/^#{1,6}\s+(.+)$/));
    // パスだけの行 (「ⅱ /b.png」等) が画像の直後に続いたら、行を出さずに前の格子へ足す (画像 1・2・3 を 1 つの格子に)
    const pathOnly = media.length && !t.replace(RAWPATH, "").replace(ROMAN, "").trim();
    const last = cur?.html.at(-1) ?? "";
    if (!m && !h && pathOnly && typeof last === "string" && last.startsWith('<div class="media">')) { cur.html[cur.html.length - 1] = last.replace(/<\/div>$/, mediaHTML(media).slice('<div class="media">'.length)); continue; }
    if (m) { open(m[1]); if (m[2].trim()) push(`<div class="ln head">${priLead(linkPaths(m[2]).md)}</div>`); }
    else if (h) {
      const s = h[1].replace(/\*\*/g, "").trim();
      open(null, s.match(/^\d+(?:-[ⅰ-ⅿ]+)*(?=\s|$)/)?.[0] ?? cut(s, 12)); // "3-ⅴ 🟢 ui-design" → 3-ⅴ
      push(`<div class="ln head">${marked.parseInline(linkPaths(h === hp ? t : h[1]).md)}</div>`); // 括弧の説明は見出しの行に残す
    }
    else {
      const letter = t.match(LETTER_ITEM);
      const item = t.match(ROMAN)?.[0] ?? letter?.[1] ?? letter?.[2];
      const ch = ROMAN.test(t) && !cur?.num && cur?.label === "決めること" && splitChoices(t); // 選択肢ボタンは『決めること』の段の ⅰ〜 の行だけ (残タスク・番号段落・英字の項目は今のまま)
      if (ch) dec.push({ ch, id: dec.length });
      push(`<div class="ln${item ? " item" : ""}"${item ? ` data-item="${item}"` : ""}${ch ? ` data-ch="${dec.length - 1}"` : ""} style="--ind:${ind}">${ch ? choicesHTML(ch) : item ? marked.parseInline(lt) : priLead(lt)}</div>`);
    }
    if (!h && media.length) push(mediaHTML(media)); // .ln 行の直後に出す。見出し・表・フェンスは対象外
    const lead = m ? m[2].trim() : t; // "1. 🔴 …" の段見出しも拾う
    for (const [e, c] of PRI) if (lead.startsWith(e)) cur.pri.add(c);
  }
  for (const g of groups) g.only = groups.filter((x) => x.q === g.q).length === 1;
  const body = blocks.map((b) => {
    const pri = PRI.map(([, c]) => c).find((c) => b.pri.has(c)); // 赤 > 黄 > 緑
    return `<section class="blk${b.num ? "" : " nonum"}${/^[A-Z]$/.test(b.num ?? "") ? " alpha" : ""}${pri ? " pri-" + pri : ""}"${b.label ? ` data-label="${esc(b.label)}"` : ""}><div class="num">${esc(b.num ?? "")}</div><div class="body">${b.html.map((x) => typeof x === "string" ? x : x.rp ? rpicsHTML(x.rp) : picsHTML(x, dec)).join("")}</div></section>`;
  }).join("");
  return body + (foot.length ? `<div class="foot">${foot.join("")}</div>` : "");
}

const shellArg = (arg) => /^[\w./-]+$/.test(arg) ? arg : "'" + arg.replaceAll("'", "'\\''") + "'";

// 話題はヘッダートップの時刻の後ろに出し、1px でも省略される時はヘッダートップのすぐ下の行に全文を出す。幅の数字で切らない (話題と repo 名の長さ・送信済の表示でも変わる)
const bandHeld = (redraw) => ["band", "stabs"].some((id) => heldPaint(document.getElementById(id), redraw)); // 行が増えると、押しているタブと依頼の行が指の下から外れる
function fitTopic() {
  if (bandHeld(fitTopic)) return;
  const stamp = document.getElementById("stamp"), row = document.getElementById("topic"), topic = cur?.topic ?? "";
  stamp.querySelector("span")?.remove();
  const span = Object.assign(document.createElement("span"), { textContent: ` · ${topic}` });
  if (topic) stamp.append(span);
  if (desktopSideTabs() && stamp.textContent) stamp.title = stamp.textContent;
  else stamp.removeAttribute("title");
  const drop = !!topic && span.getBoundingClientRect().right > stamp.getBoundingClientRect().right;
  if (drop) span.remove();
  row.hidden = !drop;
  row.textContent = drop ? topic : "";
}

// 依頼の行。依頼文の無い返事には、同じ会話の 1 つ前の依頼を薄く出す (次に打つまで)。打った後は、返事を待つ間もその依頼に替える
const redrawPrompt = () => {
  const ask = document.getElementById("ask"), was = ask.lastChild.textContent;
  renderPrompt(cur);
  if (ask.lastChild.textContent !== was) ask.open = false;
};
function renderPrompt(e) {
  if (bandHeld(redrawPrompt)) return;
  const ask = document.getElementById("ask"), own = e?.prompt || e?.next, q = own || (e?.askFrom && all.find((x) => x.name === e.askFrom)?.prompt) || "";
  const line = q && (own ? "依頼: " : "1 つ前の依頼: ") + q.replace(/\s+/g, " ");
  if (ask.firstChild.textContent === line && ask.lastChild.textContent === q) return; // 2 秒ごとに呼ばれる。選択中の文字を消さない
  ask.hidden = !q;
  ask.classList.toggle("prev", !own);
  ask.firstChild.textContent = line;
  ask.lastChild.textContent = q;
}

function replySelection(el) {
  const s = getSelection();
  if (!s || s.isCollapsed || !el.contains(s.anchorNode) || !el.contains(s.focusNode)) return;
  const range = s.getRangeAt(0), prefix = document.createRange();
  prefix.selectNodeContents(el);
  prefix.setEnd(range.startContainer, range.startOffset);
  const backward = s.anchorNode === range.endContainer && s.anchorOffset === range.endOffset;
  return { text: range.toString(), at: prefix.toString().length, backward };
}

function restoreReplySelection(el, saved) {
  const { text, at, backward } = saved, body = el.textContent;
  const left = body.lastIndexOf(text, at), right = body.indexOf(text, at);
  const start = left < 0 || (right >= 0 && right - at < at - left) ? right : left;
  if (start < 0) return;
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  let offset = 0, first;
  for (let node; node = walker.nextNode();) {
    const next = offset + node.length;
    if (!first && next > start) first = [node, start - offset];
    if (next >= start + text.length) {
      const last = [node, start + text.length - offset];
      getSelection().setBaseAndExtent(...(backward ? last : first), ...(backward ? first : last));
      return;
    }
    offset = next;
  }
}

async function show(md, entry) {
  const el = document.getElementById("reply");
  stopSpeak(); // 返事が替わったら読み上げは止める
  mediaV = Date.now();
  // Codex の pane に保存済みの返事が出ている時は、状態だけの行として扱わない。
  const samePane = (entry?.paneOnly && cur?.paneOnly || entry?.codexPane && cur?.codexPane && !entry.replyTurn)
    && entry.name === cur.name && entry.session === cur.session && entry.sid === cur.sid && entry.replyTurn === cur.replyTurn;
  const saved = samePane && replySelection(el);
  el.innerHTML = md ? renderLowLoad(md) : "";
  if (entry?.sid && entry.cwd && !entry.codex && !entry.agy) { // claude --resume は Claude の会話だけ
    const { sid, cwd } = entry;
    const footer = document.createElement("footer");
    const button = document.createElement("button");
    const label = "⧉ セッション " + sid.slice(0, 8);
    footer.className = "reply-session";
    button.type = "button";
    button.title = "再開コマンドをコピー";
    button.textContent = label;
    button.onclick = (ev) => {
      ev.stopPropagation();
      copyWithFeedback(button, `cd ${shellArg(cwd)} && claude --resume ${shellArg(sid)}`, label, "✓ コピーしました", "× コピーできませんでした");
    };
    footer.append(button);
    el.append(footer);
  }
  document.getElementById("ask").open = false;
  renderPrompt(entry);
  const time = entry?.ts ? new Date(entry.ts).toLocaleTimeString("ja-JP", { hour12: false }) : "";
  // herdr の pane 名があれば先頭に出す (会話チップはあまり見ないので、いつも目に入るヘッダートップで会話を見分ける。2026-11-27 user)
  document.getElementById("stamp").textContent = entry ? agentTag(entry) + (entry.codexPane || entry.paneOnly ? [entry.label, entry.repo, entry.title] : [entry.notice ? null : entry.label, entry.notice ? `item ${entry.notice.number}` : entry.repo || "?", time]).filter(Boolean).join(" · ") : "";
  const was = cur;
  cur = entry;
  sideMove(was);
  fitTopic();
  renderChat();
  document.getElementById("sent").textContent = "";
  document.getElementById("aknote").textContent = sendingNotes.has(curName()) ? "送信中…" : "";
  if (!entry?.notice) decorate(el, !entry?.codexPane && !entry?.paneOnly); // Codex の状態表示 (待機中・作業中)・状態だけの行の画面の字は返事でないので段落の行バッジを付けない
  if (saved?.text) restoreReplySelection(el, saved);
  fitPre();
  refresh();
  try { await window.mermaid?.run({ nodes: el.querySelectorAll("pre.mermaid") }); }
  finally { if (!entry?.notice) decorateDiagrams(el); refresh(); scheduleMargin(); } // 図のノードは描画後にしか無い。同じ返事の描き直しでも行メモの赤枠を戻す
}

