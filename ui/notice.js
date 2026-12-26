"use strict";
// 知らせの出し方と消えるきっかけ。軽い知らせ (tip) は 4 秒で消し、エラー (hold) は直ったか × を押すまで残す。
// 送信の失敗 (『送れず』『未確認』、ui/chat.js の keepFail) は別の仕組みで、ここには流さない (送信先リストに行が増える)
const tipEl = document.getElementById("tip"), tipMain = document.querySelector("main");
// 画面の px と style の px の比 (html の zoom)
const pageZoom = () => parseFloat(document.documentElement.style.zoom) || 1;
const TIP_MS = 4000;
let tipTimer = 0;
const tipParts = ["#tray", "#spanel .si"].map((q) => document.querySelector(q));
// PC と開いた Fold は本文エリアの左下、閉じたスマホは下の部品のすぐ上。まとめ送信枠・サイド入力欄に重なる時は、その上
function placeTip() {
  if (!tipEl.textContent) return;
  const one = isMobileUA && !document.documentElement.classList.contains("split"), main = tipMain.getBoundingClientRect();
  const left = Math.max(document.getElementById("reply").getBoundingClientRect().left, main.left + 8), { width, height } = tipEl.getBoundingClientRect();
  let floor = Math.min(innerHeight, one ? document.getElementById("chat").getBoundingClientRect().top : main.bottom);
  if (!one) for (const r of tipParts.map((el) => el.getBoundingClientRect()).sort((a, b) => b.top - a.top)) {
    if (r.height && r.left < left + width && r.right > left && r.top < floor && r.bottom > floor - height - 24) floor = r.top;
  }
  const z = pageZoom();
  tipEl.style.left = `${left / z}px`;
  tipEl.style.top = `${Math.max(8, floor - height - 12) / z}px`;
}
// 出ている間に右パネル・キーボードが閉じると下端が動くので、測り直す
const tipSizes = new ResizeObserver(placeTip);
tipMain.addEventListener("scroll", placeTip, { passive: true }); // まとめ送信枠は、返事の終わりまで送ると下端から離れる
function tip(say) {
  clearTimeout(tipTimer);
  tipEl.textContent = say;
  placeTip();
  for (const el of [tipMain, document.getElementById("chat"), ...tipParts]) tipSizes.observe(el);
  tipTimer = setTimeout(() => { tipEl.textContent = ""; tipSizes.disconnect(); }, TIP_MS);
}

// エラーと『起動中』の控え (前から古い順)。1 つの置き場には一番新しい 1 つを出し、それが直ったら前の物に戻る
// at = 置き場 ("panel" = #cnote / "tray" = まとめ送信枠の写真の下 / "side" = #snote)、of = 持ち主 (操作を始めた時の下書き・返事の名前・下書きの鍵・元の会話)。持ち主を見ている間だけ出す
// why = 原因 (同じ行メモの同じ原因は上書き)、n = 失敗した時の番号、pin = 📎 を押した行メモ (外れたら消す)、fixed = 今の持ち主を受け取り、直ったかを返す、x = × を出すか、busy = 途中の経過 (エラーの枠を付けない)
const ANY = Symbol("どこを見ていても出す");
const heldNotes = [];
const [cnote, fnote] = ["cnote", "fnote"].map((id) => document.getElementById(id)), noteBoxes = [cnote, fnote, document.getElementById("snote")];
const sideOwner = () => convId(cur) || cur?.session || "";
const noteSeen = ({ at, of }) => of === ANY || (at === "side" ? of === sideOwner() : [curName(), drafts.get(curName()), panelDraftKey(chatTo())].includes(of));
const heldSeen = (at) => heldNotes.findLast((e) => e.at === at && noteSeen(e));
const holdsError = () => noteBoxes.some((el) => el.heldError && el.checkVisibility()); // 右パネルを閉じている間などの、見えないエラーでは待たない
const drawHeld = (at) => at === "side" ? renderSide() : drawNotices(); // #snote は上限の注意書きと同じ欄なので、drawSide が描く
const sameCause = (a, b) => a.at === b.at && a.of === b.of && a.why === b.why && a.pin === b.pin;
function hold(entry) {
  const i = heldNotes.findIndex((e) => sameCause(e, entry));
  if (i >= 0) heldNotes.splice(i, 1);
  heldNotes.push(Object.assign(entry, { n: ++noticeNumber }));
  drawHeld(entry.at);
  return entry;
}
function dropHeld(gone) {
  const out = heldNotes.filter(gone);
  if (!out.length) return;
  for (const e of out) heldNotes.splice(heldNotes.indexOf(e), 1);
  new Set(out.map((e) => e.at)).forEach(drawHeld);
}
// 同じ操作が通った。n = その操作を始めた時の番号。始めた後の失敗は残す (並んで走った操作の片方が通っても、もう片方の失敗は直っていない)
const release = (done) => dropHeld((e) => sameCause(e, done) && e.n < done.n);
// 下書きの字と写真が別の下書きへ移ったら、エラーも付いていく。行メモはパネル入力欄の字になるので、行メモごとの区別は無くなる。写真は元からあった分と混ざり、枚数では直ったと分からない事があるので × も付ける
function moveHeld(from, to) {
  for (const e of heldNotes) if (e.of === from) Object.assign(e, { of: to, at: "panel", pin: undefined, x: e.x || typeof from === "object" });
}
const heldButton = (e) => e?.x ? `<button type="button" data-held="${e.n}" aria-label="知らせを消す"></button>` : "";
function paintHeld(el, e) {
  const html = e ? `<span>${esc(e.say)}</span>${heldButton(e)}` : "";
  if (el.heldHtml === html) return;
  el.heldHtml = html;
  el.innerHTML = html;
  el.heldError = !!e && !e.busy; // 今出している字が、控えのエラーか (#snote は drawSide が付ける)
  el.className = el.heldError ? "trouble" : "";
}
// 入力欄と行メモは作り直さず、focus も呼ばない (日本語の変換を切らない)
function drawNotices() {
  if (!heldNotes.length && !cnote.heldHtml && !fnote.heldHtml) return;
  if (heldPaint(tipMain, drawNotices) || heldPaint(document.getElementById("chat"), drawNotices)) return; // 押している間に行が増減すると、押したボタンが指の下から外れる
  for (const e of [...heldNotes]) {
    // fixed は持ち主を見ている間だけ調べる (よその会話の欄の字で判定しない)
    const lost = typeof e.of === "object" && (slotOf(e.of) == null || (e.pin && ![...e.of.pins.values()].includes(e.pin)));
    if (lost || (noteSeen(e) && e.fixed?.(e.of))) heldNotes.splice(heldNotes.indexOf(e), 1);
  }
  let tray = heldSeen("tray"), panel = heldSeen("panel");
  const photos = document.getElementById("fimgs"), pin = tray?.pin && pinNode(tray.pin);
  const home = !tray || photos.parentElement.checkVisibility() ? photos.parentElement : pin?.isConnected && pin.checkVisibility() ? pin : null;
  if (!home) { // 枠も行メモも見えない: パネルの側に出す
    if (!panel || panel.n < tray.n) panel = tray;
    tray = null;
  }
  if (home === pin) { if (pin && fnote.parentElement !== pin) pin.append(fnote); }
  else if (photos.nextElementSibling !== fnote) photos.after(fnote);
  paintHeld(fnote, tray);
  paintHeld(cnote, panel);
}
for (const el of noteBoxes) {
  el.addEventListener("pointerdown", (ev) => { if (ev.target.closest("[data-held]")) ev.preventDefault(); }); // 打っている欄の焦点を動かさない
  el.addEventListener("click", (ev) => {
    const b = ev.target.closest("[data-held]");
    if (b) dropHeld((e) => String(e.n) === b.dataset.held);
  });
}
