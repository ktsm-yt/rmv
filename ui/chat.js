"use strict";
// スマホ 1 列の送信ボタンは、表示中の返事の行メモもまとめて送る。focus:false = 端末タブへ切り替えず画面に留まる
const chat = document.getElementById("chat"), ctext = document.getElementById("ctext"), csend = document.getElementById("csend");
if (!isMobileUA) csend.title = "送信";
let chipLabels = new Map(), chatNames = new Map(), chatBusy = false;
const keyHasConv = (k) => /^mobile:.*:(@.*|[^:]+)$|[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/s.test(k); // 会話 ID か、その 1 件の印 (@) で終わる鍵か
const chatDrafts = new SessionMap(isMobileUA && "rmx.chat.drafts", keyHasConv); // 鍵は panelDraftKey
for (const [k, v] of [...chatDrafts]) if (typeof v !== "string") chatDrafts.delete(k);
const panelImgs = new SessionMap(isMobileUA && "rmx.chat.imgs", keyHasConv);
const panelImgsOf = (to) => panelImgs.get(panelDraftKey(to)) ?? []; // 字と同じ鍵
for (const [k, l] of [...panelImgs]) try { cleanImgs(l); } catch { panelImgs.delete(k); }
const keepChatDraft = () => { if (isMobileUA && draftSession) { if (ctext.value) chatDrafts.set(draftSession, ctext.value); else chatDrafts.delete(draftSession); } };
let draftSession = null, suggestionSession = null;
const codexPaneReady = (pane) => !!pane.sid || pane.status === "idle" || pane.status === "done";
const convId = (e) => e?.sid ?? e?.askSid ?? "";
const chatDraftKey = (entry) => {
  if (entry.codexPane && entry.sid) return `${entry.session}:${entry.sid}`;
  if (entry.codex) return entry.session;
  // 頭の mobile: は、スマホが保存した鍵を読めるように残す
  // 会話 ID の無い返事・依頼は、どの会話の物か分からないので、その 1 件だけの下書きにする。汎用の相手 (peer.) は session が会話そのもの
  return entry.session ? `mobile:${entry.session}:${convId(entry) || (entry.session.startsWith("peer.") ? "chat" : /^\d{8}T/.test(entry.name) ? "@" + entry.name : entry.name.startsWith("asking-") ? "@" + rowAt(entry) : "")}` : null;
};
const isAskTarget = (to) => to?.name.startsWith("asking-") && to.peer === "Claude Code";
const askPanelKey = (to) => to ? JSON.stringify([to.session, convId(to) || (isAskTarget(to) ? rowAt(to) : to.name), !!convId(to)]) : null;
const panelUploads = new Set();
// 下書きの鍵 → 元の会話・送信の失敗の知らせ。PC では送り先になった会話を全部持ち、端末の会話が替わったら、送っていない字と写真を今の会話の下書きへ移す (moveDrafts)
const sentKeep = new Map(), openGone = new Set();
let goneDismissedAt = -Infinity;
// number = 送り始めた順、texts = その送信が運んだ物 (パネルの下書きの鍵・写真・赤ペンの下書き)、failed = 送信に失敗してまだ手元に残っている物 (送っていない物と見分ける。無ければ undefined)、via = 送った口 ("panel"・"quick"・赤ペンの下書き・サイドボタンで聞いた行メモ)
// older = 別の口で先に失敗した控え、view = パネルから送った時に開いていた返事と絞り込み { reply, sess }、tray = 理由をまとめ送信枠に出す下書き (null = 送れなかった時に枠ごと隠れる)、notes = 送れなかった赤ペンの下書き [{ d, e: 送った返事, panelKey }]
const keepUnsent = (key, to, failed) => sentKeep.set(key, { to, key, label: chatNames.get(to.session) ?? to.session, reason: "", failed });
// まだ手元にある物を返す。sent = いま届いた物。スマホの全体メモの字はパネルの下書きの側で数える
function stillFailed(texts = [], sent = []) {
  const left = texts.filter((x) => !sent.includes(x) && (typeof x === "string" ? readChatDraft(x).trim()
    : x.pins ? (isMobileUA ? slotOf(x) != null && (x.pins.size || x.imgs.length) : noteLeft(x)) : [...panelImgs.values()].some((l) => l.includes(x))));
  return left.length ? left : undefined;
}
// PC は会話の控えを残し、送れなかった文が手元に残っていればその印も引き継ぐ
function clearNotice(key) {
  const entry = sentKeep.get(key);
  if (entry && !isMobileUA) keepUnsent(key, entry.to, stillFailed(entry.failed));
  else sentKeep.delete(key);
}
// PC: 下書きの鍵 → [{ said: 送れなかった字, at: 始まる所, now: 今の字 }] (前から順)。同じ字を足しても取り違えないよう、字を探さず、打つたびに場所を追う (editSaid)
const saidAt = new Map();
// 送れなかった赤ペンの下書き d を text にして key のパネルの下書きへ移したら、控えの運んだ物も移した先を指す
function noteMoved(key, d, text) {
  if (text) saidAt.set(key, [...saidAt.get(key) ?? [], { said: text, at: readChatDraft(key).length - text.length, now: text }]);
  for (let x = sentKeep.get(key); x; x = x.older) for (const l of [x.texts, x.failed]) if (l?.includes(d)) l.push(key, ...d.imgs);
}
let draftAsk = null, askReplyChange = null, noticeNumber = 0, askSending = false, sendingId = null; // sendingId = 欄の文と写真を送って結果を待っている下書きの鍵。届いているかもしれないので、下書きを移さない
const cfail = document.getElementById("cfail"), akfail = document.getElementById("akfail");
// 届いたか分からないか。server の印が先で、無ければ番号で決める (server.ts の notSent の注記と同じ決まり)
const sendUnsure = (r) => { const mark = r.headers.get("X-Rmv-Unconfirmed"); return mark ? mark === "1" : r.status >= 500; };
const CHECK_SENT = "届いているか確かめてください";
// Codex の返事の行と pane の行は、同じ会話でも鍵が違う
const talkKeeps = (key, to) => [...sentKeep.values()].filter((f) => f.key === key || (f.to.codex && to.codex && !!to.sid && f.to.sid === to.sid));
const sameTalk = (a, b) => panelDraftKey(a) === panelDraftKey(b) || !!(a.codex && b.codex && a.sid && a.sid === b.sid);
const failOf = (to) => talkKeeps(panelDraftKey(to), to).find((f) => f.reason);
function keepFail({ note, ...fail }) {
  const talk = talkKeeps(fail.key, fail.to), newer = talk.find((f) => f.reason && f.number > fail.number);
  const notes = [...talk.flatMap((f) => f.notes ?? []).filter((x) => x.d !== note?.d), ...(note ? [note] : [])];
  if (fail.unconfirmed && !fail.reason.endsWith(CHECK_SENT)) fail.reason = `${fail.reason.replace(/[。\s]+$/, "")}。${CHECK_SENT}`;
  const last = newer ? newer.older : talk.find((f) => f.reason);
  const entry = { ...fail, notes, older: last?.via === fail.via ? last.older : last };
  entry.failed = stillFailed([...sentKeep.get(fail.key)?.failed ?? [], ...fail.texts]);
  if (newer) { // 後に始めた送信の失敗を残す
    newer.notes = notes;
    if (newer.key === fail.key) newer.failed = entry.failed;
    if (newer.via !== fail.via) newer.older = entry;
    return;
  }
  for (const f of talk) clearNotice(f.key);
  sentKeep.set(fail.key, entry);
}
// 同じ会話の知らせを消すが、後に始めた送信の失敗と、別の口で送れずまだ手元に残っている文の知らせは残す。texts = 届いた物 (待つ間に欄へ足した字は、届いた文の残りに数えない)。無い時はサイドチャットに届いた物なので、同じ口の知らせだけを消す
function keepSent(key, to, number, via, texts) {
  const stays = (f) => f.reason && (f.number > number || (f.via !== via && (!texts || stillFailed(f.texts, texts))));
  for (const f of talkKeeps(key, to)) {
    f.failed = stillFailed(f.failed, texts);
    const rest = [];
    for (let x = f; x; x = x.older) if (stays(x)) rest.push(x);
    rest.forEach((x, i) => { x.older = rest[i + 1]; });
    const [top] = rest;
    if (top === f) continue;
    if (!top && !texts && isMobileUA && hasKeptDraft(f)) { f.reason = ""; f.older = undefined; continue; } // スマホ: 残した字へ戻る行を消さない
    clearNotice(f.key);
    if (top) sentKeep.set(top.key, Object.assign(top, { failed: sentKeep.get(top.key)?.failed }));
  }
}
// 『×』: 別の口で先に失敗した知らせも一緒に消す (残すと、次に何かが届いた時に出てくる)。PC では、手元に残した文を送っていない字と同じに扱い、/clear の後は今の会話へ移す
function dismissFail(f) {
  if (!isMobileUA) for (let x = f; x; x = x.older) {
    saidAt.delete(x.key);
    for (const e of [x, sentKeep.get(x.key)]) if (e) e.failed = undefined;
  }
  f.reason = "";
  f.older = undefined;
  if (!hasKeptDraft(f)) clearNotice(f.key);
}
const latestAt = (session) => all.find((e) => e.session === session && (!e.agent || e.bot));
function currentAskDraft(to) {
  const latest = latestAt(to.session);
  return !!latest && archiveVisible(latest) && latest.peer === "Claude Code" && askPanelKey(latest) === askPanelKey(to);
}
// PC で同じ端末の前の会話の返事を開いている時は、送ると届くのは端末の今の会話なので、その会話の下書きを使う
const draftOwner = (to) => isMobileUA || isAskTarget(to) ? to : latestAt(to.session) ?? to;
const panelDraftKey = (to) => to ? chatDraftKey(draftOwner(to)) : null;
// アーカイブした会話は選んでも送り先にならない
function draftReturns({ to, key }) {
  const latest = latestAt(to.session);
  return !!latest && (isMobileUA ? archiveVisible(latest) : !latest.archived) && (latest.live || !canOf(latest).alive) && panelDraftKey(latest) === key;
}
// PC: 下書きを、送れなかった物 (lost) と送っていない物 (fresh) に分ける。said = lost だけを残した時の saidAt の中身
// 送れなかった文の前後に足した字は送っていない字。途中を直した字は送れなかった文とみなす (半分より多く書き直した時は、送っていない字)
function splitDraft(key) {
  const text = readChatDraft(key), imgs = panelImgs.get(key) ?? [], failed = sentKeep.get(key)?.failed ?? [];
  const same = ({ said, now }) => now === said || kept([...said], [...now], Array(said.length).fill(false)).filter((added) => !added).length * 2 > [...now].length;
  const saids = failed.includes(key) ? (saidAt.get(key) ?? []).filter((s) => text.startsWith(s.now, s.at) && same(s)) : [];
  let fresh = text, at = 0;
  for (const s of saids.toReversed()) fresh = [fresh.slice(0, s.at).replace(/\n$/, ""), fresh.slice(s.at + s.now.length).replace(/^\n/, "")].filter(Boolean).join("\n");
  const said = saids.map((s) => { const left = { ...s, at }; at += s.now.length + 1; return left; });
  return { lost: fresh ? said.map((s) => s.now).join("\n") : text, said, fresh, lostImgs: imgs.filter((p) => failed.includes(p)), freshImgs: imgs.filter((p) => !failed.includes(p)) };
}
// 送れなかった文の場所を、欄の字の [a, b) が c までの字に替わった分だけ動かす。そのままの文のすぐ前後に足した字は外、途中を直した字は中 (2 つにまたがる時は前の文の中)。丸ごと打ち替えた・消した文は捨てる
const editSaid = (saids, now, [a, b, c]) => { let last = 0; return saids.flatMap((s) => { // last = 前の文の終わり
  const { said, at } = s, end = at + s.now.length;
  if (s.now === said ? a >= end || b <= at : a > end || b < at) return [b <= at ? { ...s, at: at + c - b } : s];
  if (a <= at && b >= end) return [];
  const from = Math.max(Math.min(a, at), last), text = now.slice(from, Math.max(b, end) + c - b), i = text.indexOf(said); // 直した字が元に戻ったら、そのままの文に戻す
  const left = i < 0 ? { said, at: from, now: text } : { said, at: from + i, now: said };
  last = left.at + left.now.length;
  return [left];
}); };
// 替わった所 [始まり, 前の終わり, 今の終わり]。start = 前に選んでいた所の頭、caret = 今のカーソル。選んで打ち替えた時は、同じ字があっても全部が替わったと数える
function editedAt({ value: was, start }, now, caret) {
  const grown = now.length - was.length;
  const from = Math.min(start, caret), to = caret - grown; // 打った・貼った字、消した字
  if (from <= to && was.slice(0, from) === now.slice(0, from) && was.slice(to) === now.slice(caret)) return [from, to, caret];
  const most = Math.min(was.length, now.length); // 取り消し・字のドラッグ: 前と後ろから、同じ字の所を除く
  let a = 0, z = 0;
  while (a < most && was[a] === now[a]) a++;
  while (z < most - a && was.at(-1 - z) === now.at(-1 - z)) z++;
  return [a, was.length - z, now.length - z];
}
const imgsIn = (of) => of.imgs ?? panelImgs.get(of) ?? []; // of = 行メモの下書きか、パネルの下書きの鍵
const setPictures = (key, l) => l.length ? panelImgs.set(key, l) : panelImgs.delete(key);
// PC: 下書きの行き先になる今の会話の行。端末が動いていなければ、同じ会話を別の端末で開き直した行。窓口役の Bot は、送信先リストに出る一番新しい会話
function currentRow(to) {
  if (isMainBot(to)) return all.find((e) => isMainBot(e) && e.bot === to.bot && (!e.archived || e.session === to.session));
  const latest = latestAt(to.session) ?? all.find((e) => e.session === to.session), sid = convId(to);
  if (latest?.live) return latest;
  const same = all.filter((e) => sid && convId(e) === sid && !e.agent && (!e.codexPane || e.titleSid));
  return same.find((e) => e.live) ?? latest ?? same[0];
}
// PC: 端末の会話が替わったら、送っていない字と写真を今の会話の下書きの後ろへ移す。送れなかった物は元の会話に残す
// いまの送り先の下書きは欄から消さず、離れてから移す。送って結果を待っている間は、送った物と混ざるので待つ
function moveDrafts(to) {
  if (isMobileUA) return;
  const at = panelDraftKey(to);
  for (const [key, entry] of [...sentKeep]) {
    const row = currentRow(entry.to), next = row && chatDraftKey(row);
    if (!next || next === key || key === at || [key, next].includes(sendingId)) continue;
    const { lost, said, fresh, lostImgs, freshImgs } = splitDraft(key), pictures = canOf(row).images ? freshImgs : [];
    if (!fresh && !pictures.length) continue;
    const shown = [key, next].includes(draftSession);
    if (shown && panelComposing) continue; // 変換中の欄は書き換えない。変換が終わると描き直す
    if (!sentKeep.has(next)) keepUnsent(next, row);
    if (fresh) {
      const has = readChatDraft(next), text = [has, fresh].filter(Boolean).join("\n");
      if (key === draftSession && next === at && !lost) { // 字が同じなら触らない (カーソルと取り消しの履歴が残る)
        chatDrafts.delete(key);
        draftSession = next;
        fillPanel(text, text.length - fresh.length);
      } else {
        writeChatDraft(key, lost);
        saidAt.set(key, said);
        if (next === draftSession) fillPanel(text); else writeChatDraft(next, text);
      }
    }
    if (pictures.length) {
      setPictures(key, [...lostImgs, ...freshImgs.filter((p) => !pictures.includes(p))]);
      setPictures(next, [...panelImgs.get(next) ?? [], ...pictures]);
    }
    moveHeld(key, next);
    if (shown || next === at) renderImgs();
  }
}
// PC: 端末ごと閉じて、続きの会話がどの端末にも無ければ、送っていない字と写真を消す (送れなかった物は残す)。閉じた後に打った字は消さない
// 行の shut = server が閉じたと分かった一覧を取った時刻 (ms)。Claude だけを終えた・端末の一覧が取れない時は付かない
// 1 回だけ欠けた一覧で消さないよう、SHUT_GAP 以上あけて取った 2 つの一覧が続けて閉じたと言う時に 1 度だけ消す
const SHUT_GAP = 5000; // 1 回の欠けは約 5.9 秒続くが差は 0、本当に閉じた時の差は約 6 秒 (既定の設定)
const SHUT_DONE = Number.MAX_SAFE_INTEGER, shutSeen = new Map(); // 下書きの鍵 → 閉じたと初めて言った一覧の時刻。消し終えたか、閉じてから開いた会話は SHUT_DONE
function dropShutDrafts() {
  if (isMobileUA) return;
  for (const [key, { to }] of sentKeep) {
    const row = currentRow(to);
    if (!row?.shut || chatDraftKey(row) !== key) { shutSeen.delete(key); continue; }
    if (key === sendingId || (panelComposing && key === draftSession)) continue;
    if (!shutSeen.has(key)) shutSeen.set(key, row.shut);
    if (row.shut - shutSeen.get(key) < SHUT_GAP) continue;
    shutSeen.set(key, SHUT_DONE);
    const { lost, said, freshImgs } = splitDraft(key);
    writeChatDraft(key, lost);
    saidAt.set(key, said);
    clearSentImages(freshImgs);
  }
}
// カーソルを同じ字の所に残す (shift = 前に入った字の数)
function fillPanel(text, shift = 0) {
  if (ctext.value === text) return;
  const { selectionStart, selectionEnd } = ctext;
  ctext.value = text;
  if (document.activeElement === ctext) ctext.setSelectionRange(selectionStart + shift, selectionEnd + shift);
}
// 変換中の欄を書き換えると変換が壊れるので、下書きの入れ替えは変換が終わってからまとめてする
let panelComposing = false;
if (!isMobileUA) {
  ctext.addEventListener("compositionstart", () => { panelComposing = true; });
  ctext.addEventListener("compositionend", () => setTimeout(() => { panelComposing = false; renderChat(); }));
  // 打つ直前の欄を控え、打った後に送れなかった文の場所を動かす。変換中は、変換を始める前の欄から数える。取り消しで元の字に戻ったら、場所も戻す
  let before = null, undo = null;
  const hold = () => { before = { id: draftSession, value: ctext.value, start: ctext.selectionStart, saids: saidAt.get(draftSession) }; };
  ctext.addEventListener("compositionstart", hold);
  ctext.addEventListener("beforeinput", (ev) => { if (!ev.isComposing) hold(); });
  ctext.addEventListener("input", (ev) => {
    if (before?.id !== draftSession || !before.saids) return;
    const back = ev.inputType?.startsWith("history") && undo?.id === draftSession && undo.value === ctext.value;
    const next = back ? undo.saids : editSaid(before.saids, ctext.value, editedAt(before, ctext.value, ctext.selectionEnd));
    if (next.length < before.saids.length) undo = before;
    saidAt.set(draftSession, next);
  });
}
const keptPictures = (entry) => isMobileUA ? panelImgs.get(entry.key) ?? [] : splitDraft(entry.key).lostImgs;
const lostText = (key) => isMobileUA ? readChatDraft(key) : splitDraft(key).lost;
// 届いた・パネルの下書きへ移した赤ペンの下書きは、下書きの一覧 (drafts) に無い
const noteLeft = (d) => slotOf(d) != null && !!(d.pins.size || d.free.trim() || d.imgs.length);
const keptNotes = (entry) => entry.reason ? (entry.notes ?? []).filter(({ d }) => noteLeft(d)) : [];
// PC は送れなかった物だけを数える (送っていない物は会話の欄に出る)
const hasKeptDraft = (entry) => !!(lostText(entry.key).trim() || keptPictures(entry).length || keptNotes(entry).length);
function keptBody(entry) {
  const notes = keptNotes(entry), panels = [...new Set([entry.key, ...notes.map((x) => x.panelKey)])].filter(Boolean);
  // スマホの全体メモ欄の字はパネル入力欄と同じ下書きなので、2 度出さない
  const text = [...panels.map(lostText), ...notes.map(({ d, e }) => d.pins.size || (!isMobileUA && d.free.trim()) ? message({ ...d, imgs: [], free: isMobileUA ? "" : d.free }, e) : "")].filter((x) => x.trim()).join("\n");
  return esc(text) + [...panels.flatMap((key) => keptPictures({ key })), ...notes.flatMap(({ d }) => d.imgs)].map(thumb).join("");
}
// PC で待たせるのは、送っている間・知らせ・いまの欄の字と写真だけ。欄に出ていない下書きは stashDrafts で持ち越す
const holdPanelReload = () => askSending || panelUploads.size > 0 || (isMobileUA ? [...sentKeep.values()].some((entry) => entry.reason || hasKeptDraft(entry))
  : !!sendingId || [...sentKeep.values()].some((entry) => entry.reason) || !!readChatDraft(draftSession).trim() || panelImgs.has(draftSession));
// PC: 自動の再読み込みの直前だけ、欄に出ていない下書きを同じタブに控える (手での再読み込みでは残らない)。控えられなければ偽 = 再読み込みを待つ
const STASH = "rmx.chat.reload";
async function stashDrafts(writing) {
  if (isMobileUA) return true;
  for (const p of [...panelImgs.values()].flat()) if (!p.pdf && p.url.startsWith("blob:")) p.url = await shrink(p.url, p.video);
  if (writing() || holdsReload()) return false; // 絵を作る間に打ち始めた
  const rows = [...sentKeep.values()].map(({ to, key, label }) => ({ to, key, label, text: readChatDraft(key), imgs: panelImgs.get(key) ?? [], shut: shutSeen.get(key) })).filter((x) => x.text || x.imgs.length);
  try { sessionStorage.setItem(STASH, JSON.stringify(rows)); return true; } catch { return false; }
}
// 画面を読み直してよいか。自動の読み直し (ui/nav.js の poll) も Float (float/Sources/AppDelegate.swift) も readyToReload だけに聞く。
// 字を打てる欄を足したら、打ちかけを待たせる物をここに 1 つ入れるか、控えて読み直した後に戻す (入れ忘れは test/reload-fields.test.sh が赤にする)
const reloadHolds = [
  // 下書きは中身 (行メモ・ひとこと・写真) のある物だけ数える (Esc で外した後・返事をクリックしただけの空の入れ物で止まっていた、rmv-y1t)
  () => [...drafts.keys()].some((n) => hasDraft(n) && (!isMobileUA || all.some((e) => e.name === n && (!drafts.get(n).at || drafts.get(n).at === rowAt(e))))),
  () => isMobileUA && [...chatDrafts].some(([key, text]) => key !== draftSession && text.trim() && all.some((e) => chatDraftKey(e) === key)),
  holdPanelReload,
  holdsError, // 直っていないエラーが見えている間は待つ (読み直すと消える)
];
const holdsReload = () => reloadHolds.some((f) => f());
// writing = 打っている途中か。poll は読んでいる途中も止める busy を渡す
const readyToReload = async (writing = typing) => {
  try { sessionStorage.removeItem(STASH); } catch {} // 前に控えた後で読み直せなかった物。残すと、送った字が後の読み直しで戻る
  return !writing() && !holdsReload() && stashDrafts(writing);
};
if (!isMobileUA) try {
  const rows = JSON.parse(sessionStorage.getItem(STASH)) ?? [];
  sessionStorage.removeItem(STASH);
  for (const { to, key, label, text, imgs, shut } of rows) {
    cleanImgs(imgs);
    if (text) chatDrafts.set(key, text);
    if (imgs.length) panelImgs.set(key, imgs);
    if (shut) shutSeen.set(key, shut);
    sentKeep.set(key, { to, key, label, reason: "" });
  }
} catch (e) { console.error(e); }
const failMark = (entry) => `<em class="gone-mark${entry.unconfirmed ? " unconfirmed" : ""}">${entry.unconfirmed ? "未確認" : "送れず"}</em>`;
// 赤ペンで送った返事を開いていて、まとめ送信枠が見えている間はその中、ほかはパネル入力欄の側に出す
let hereFail = null, openFail = null; // 送り先の会話の控えと、開いている返事の会話の控え。送り先を固定して別の会話の返事を開いている時だけ違う
// 送り先を固定したまま別の会話の返事を開いている時は、パネルから送ったのがその返事を開いている間なら出す (最新を追って自動で進んだ時は、移ったと数えない)
const sentHere = ({ view }) => !!view && ((!!view.reply && sameTalk(view.reply, cur)) || (following && SESS === view.sess));
function renderFail() {
  const tray = document.getElementById("tray");
  const inTray = openFail?.reason && openFail.tray && drafts.get(curName()) === openFail.tray && !tray.hidden && tray.checkVisibility() ? openFail : null;
  const inPanel = hereFail?.reason ? (hereFail === inTray ? null : hereFail) : openFail?.reason && openFail.tray === null ? openFail : null;
  for (const [el, entry] of [[cfail, inPanel], [akfail, inTray]]) {
    const want = entry ? `<span>${esc(entry.reason)}</span><button type="button" data-notice="${entry.number}" data-key="${esc(entry.key)}" aria-label="知らせを消す"></button>` : "";
    if (el.failHtml === want) continue;
    el.failHtml = want;
    el.innerHTML = want;
    el.classList.toggle("unconfirmed", !!entry?.unconfirmed);
  }
}
for (const el of [cfail, akfail]) {
  el.addEventListener("pointerdown", (ev) => { if (ev.target.closest("button")) ev.preventDefault(); });
  el.addEventListener("click", (ev) => {
    const b = ev.target.closest("button"), entry = b && sentKeep.get(b.dataset.key);
    if (!entry?.reason || String(entry.number) !== b.dataset.notice) return;
    dismissFail(entry);
    renderChat();
  });
}
// PC の末尾の行の × は、送れなかった文・写真・行メモも消す。送っていない物は残す
function dropLost(entry) {
  const { fresh, lostImgs } = splitDraft(entry.key);
  for (const { d } of keptNotes(entry)) { dropImgs(d, [...d.imgs]); drafts.delete(slotOf(d)); }
  writeChatDraft(entry.key, fresh);
  saidAt.delete(entry.key);
  clearSentImages(lostImgs);
}
function renderGone(gone) {
  const say = (entry) => entry.reason ? `${failMark(entry)}<span class="gone-reason">${esc(entry.reason)}</span>` : "";
  const rows = gone.map(([id, entry]) => {
    const open = openGone.has(id), hasDraft = hasKeptDraft(entry);
    const name = `<b>${esc(entry.label)}</b>${say(entry)}`;
    const toggle = hasDraft ? `<button type="button" class="gone-toggle" data-gone="${esc(id)}" aria-expanded="${open}">${name}</button>` : `<span class="gone-label">${name}</span>`;
    const dismiss = entry.reason ? `<button type="button" class="gone-dismiss" data-gone="${esc(id)}" data-notice="${entry.number}" aria-label="知らせを消す">×</button>` : "";
    const body = open && hasDraft ? `<div class="gone-body">${keptBody(entry)}</div>` : "";
    return `<div class="gone-row">${toggle}${dismiss}${body}</div>`;
  }).join("");
  let box = document.getElementById("cgone");
  if (!rows) { box?.remove(); return; }
  if (!box) {
    box = document.createElement("div");
    box.id = "cgone";
    cchips.append(box);
  }
  if (box.goneHtml === rows) return;
  const active = document.activeElement;
  box.goneHtml = rows;
  box.innerHTML = rows;
  if (active?.dataset.gone) [...box.querySelectorAll(".gone-toggle")].find((el) => el.dataset.gone === active.dataset.gone)?.focus({ preventScroll: true });
}
function sharedNoteDraftKey() {
  // 送り先を別の会話に固定していても、全体メモ欄は表示中の会話の下書きを使う
  return isMobileUA && cur?.session && curName() ? chatDraftKey(cur) : null;
}
function readChatDraft(key) {
  return key === draftSession ? ctext.value : chatDrafts.get(key) ?? "";
}
function writeChatDraft(key, text) {
  if (key === draftSession) { ctext.value = text; keepChatDraft(); }
  else if (text) chatDrafts.set(key, text);
  else chatDrafts.delete(key);
}
function clearSharedNoteDraft(key, text) {
  if (!key || (draftSession === key ? ctext.value : chatDrafts.get(key)) !== text) return;
  chatDrafts.delete(key);
  if (draftSession === key) ctext.value = "";
}
const codexPaneStatus = new Map([["working", "作業中"], ["idle", "待機中"], ["blocked", "入力待ち"], ["done", "完了"]]);
// 送り先の固定: サイドバーの選択 (repo 小文字、"すべて" は "") → session key。無ければ表示中の返事の端末
const cchips = document.getElementById("cchips");
const scrollToRow = (row) => { const r = row.getBoundingClientRect(), c = cchips.getBoundingClientRect(); cchips.scrollTop += r.top < c.top ? r.top - c.top : Math.max(0, r.bottom - c.bottom); };
let chatPins = {}, cchipsHtml = null, cchipsOn = null, chipEntries = new Map();
try { chatPins = JSON.parse(localStorage.getItem("rmx.chat.pin")) || {}; } catch {}
// アドレス (?s=) の会話は、保存した固定より優先する (保存はどのタブも同じ物を使うので、別のタブで選んだ会話が入っている事がある)
// 一覧に来るまで待たずに選ぶと、まだ返事の無い会話を開いた時に dropGonePins が外して、別の会話へ移る
let urlPin = "";
if (SESS && !noteSession(SESS) && chatPins[REPO.toLowerCase()] !== SESS) {
  delete chatPins[REPO.toLowerCase()];
  urlPin = SESS;
}
function pinFromUrl() {
  if (!urlPin || !all.some((e) => e.session === urlPin)) return;
  if (SESS === urlPin) chatPins[REPO.toLowerCase()] = urlPin;
  urlPin = "";
}
// 固定先の端末が終了していたら固定を無視して追従に戻す (残すと、/clear や端末の開き直しの後も終了した端末を指したまま送信が失敗する)
// /exit で閉じた Codex の返事の行も同じ。新しい返事で行が戻ると 📌 も戻る
const chatPin = () => {
  const p = chatPins[REPO.toLowerCase()] ?? "";
  return p && all.some((e) => e.session === p) && !all.some((e) => e.session === p && (e.live || (e.codex && !e.closed) || (e.bot && inMode(e)))) ? "" : p;
};
// クイックボタン (1〜5・6〜0、opt = 6〜0) を押せるか。Codex の行は can.keys・can.model を見ず (pane の行は can.model が真)、字で決める
// / で始まらない字は送る。/exit は返事の行を閉じる (herdr の pane の行と、pane にまとめた返事の行では押せない)。ほかの / は押せない
const quickOn = (to, t, opt) => sendingOneColNotes ? false : !to ? true
  : to.codex ? !/^\s*\//.test(t) || (t.trim() === "/exit" && !to.codexPane && !all.some((e) => e.codexPane && e.sid === to.sid))
  : canOf(to).keys && (!opt || (canOf(to).model && canOf(to).commands));
// 本文が最新を追う間 (SESS が空) は、選んだ会話を覚えない。残すと、見ている会話と違う会話へ送る
function dropPinOnLatest() {
  const key = REPO.toLowerCase();
  if (SESS || !(key in chatPins)) return;
  delete chatPins[key];
  try { localStorage.setItem("rmx.chat.pin", JSON.stringify(chatPins)); } catch {}
}
// 📌 の会話が一覧から丸ごと消えたら 📌 を外して追従に戻す。Codex の pane と窓口役の仮の行は、herdr・Orca の一覧が取れないだけでも消えるので外さない
// 返事を書く途中 (依頼の記録を消してから返事を書くまで) の一瞬の不在で外さないよう、2 回続けて無い時だけ外す
let pinMiss = new Set();
function dropGonePins() {
  if (liveState !== "ok" || !all.some((e) => !e.codexPane && !e.paneOnly && !e.mainbotSlot)) { pinMiss = new Set(); return; } // 生死が取れない・記録の行が 1 つも無い時は判断しない
  const miss = new Set(Object.values(chatPins).filter((s) => !/^(codex-pane-|agent-pane-|mainbot-)/.test(s) && ![...all, ...sideRows].some((e) => e.session === s)));
  const gone = [...miss].filter((s) => pinMiss.has(s));
  pinMiss = miss;
  if (!gone.length) return;
  for (const [k, s] of Object.entries(chatPins)) if (gone.includes(s)) delete chatPins[k];
  try { localStorage.setItem("rmx.chat.pin", JSON.stringify(chatPins)); } catch {}
  if (gone.includes(SESS)) { SESS = ""; setParam("s", ""); } // 表示も同じ会話へ絞っている。残すと表示中の返事が無く送れない
}
const cmedia = document.getElementById("cmedia");
let mediaFor, mediaSeq = 0, mediaHtml = null, mmSeq = 0;
// 送り先を ↑↓ で替えるたびに図を描き直すと WKWebView (Float) が止まるので、返事の図の code と描いた図を覚えて使い回す
// 時刻で始まる名前の返事は本文が変わらないので名前で覚え、依頼文の仮の行 (asking-)・窓口役の Bot の行 (mainbot-) は server が毎回本文を作るので覚えない
// Promise で覚え、取得中・描画中の分を重ねない
// ponytail: 上限 400 件を超えたら一番長く使っていない物から捨てる。12 会話 × 返事 30 本・20 会話 × 図 20 枚が収まる数
const mdMemo = new Map(), svgMemo = new Map();
const memo = (m, k, make) => {
  const v = m.has(k) ? m.get(k) : make();
  m.delete(k); m.set(k, v);
  if (m.size > 400) m.delete(m.keys().next().value);
  return v;
};
const replyCodes = (name) => fetch(`/history/${encodeURIComponent(name)}`).then((r) => r.ok ? r.text() : Promise.reject())
  .then((t) => [...t.matchAll(/^```mermaid[^\n]*\n([\s\S]*?)^```/gm)].map((m) => m[1]));
// 同じセッションの本体の返事 (新しい順、直近 30 件) から拾う。描く前に送り先が替わっていたら (alive が false) null を返す
async function sessionDiagrams(to, alive) {
  if (!window.mermaid) return []; // CDN の mermaid が届かない時は図だけ無しで、画像ギャラリーは出す
  const es = all.filter((e) => e.session === to.session && !e.agent).slice(0, 30);
  const codes = await Promise.all(es.map((e) => (/^\d{8}T\d{6}/.test(e.name)
    ? memo(mdMemo, e.name, () => replyCodes(e.name).catch(() => { mdMemo.delete(e.name); return []; })) // 取れなかった分は覚えず、次に取り直す
    : replyCodes(e.name).catch(() => []))));
  const byCode = new Map(); // 図の code → 出た時刻 (es は新しい順なので最初に見た = 最新)
  codes.forEach((cs, i) => { for (const c of cs) if (!byCode.has(c)) byCode.set(c, Date.parse(es[i].ts) || 0); });
  const items = [];
  for (const [code, t] of [...byCode].slice(0, 20)) {
    if (!svgMemo.has(code) && !alive()) return null;
    const id = `mmg${++mmSeq}`;
    const svg = await memo(svgMemo, code, () => mermaid.render(id, code).then((r) => r.svg, () => { document.getElementById("d" + id)?.remove(); return null; })); // 壊れた図は null で覚えて飛ばす
    if (svg) items.push({ svg, t });
  }
  return items;
}
let mediaOf = null;
async function loadMedia(to) {
  const name = to?.name ?? null;
  if (name === mediaFor) return;
  mediaFor = name;
  const seq = ++mediaSeq, alive = () => seq === mediaSeq; // 名前でなく通し番号で見る (A→B→A と続けて押すと 1 本目と 3 本目の名前が同じ)
  await new Promise((r) => setTimeout(r, 250)); // ↑↓ を続けて押している間は作らない
  if (!alive()) return;
  let list = [], svgs = [];
  try {
    if (name) [list, svgs] = await Promise.all([
      !canOf(to).media ? [] : fetch("/media?name=" + encodeURIComponent(name)).then((r) => r.json()),
      sessionDiagrams(to, alive),
    ]);
  } catch {}
  if (!alive() || !svgs) return;
  // セッションで出た順 (新しい順) に混ぜる。時刻が同じ・無い (0) 時は図が先 (sort は安定)
  const cards = [...svgs.map(({ svg, t }) => ({ t, html: `<button class="mt mm" title="mermaid 図">${svg}</button>` })), ...list.map(({ p, t }) => {
    const u = "/file?p=" + encodeURIComponent(p), n = esc(p.split("/").pop());
    const kind = /\.pdf$/i.test(p) ? "pdf" : MEDIA.find(([tag, re]) => tag === "video" && re.test(p))?.[0];
    return { t, html: kind ? `<a class="mt ${kind}" href="${u}${kind === "video" ? "&player=1" : ""}" target="_blank" title="${esc(p)}"><b>${kind === "pdf" ? "PDF" : "▶"}</b><span>${n}</span></a>`
      : `<button class="mt" title="${esc(p)}"><img src="${u}&thumb=1" data-full="${u}" alt="${n}" loading="lazy"></button>` };
  })];
  const html = cards.sort((a, b) => b.t - a.t).map((c) => c.html).join("");
  const draw = () => {
    if (!alive() || heldPaint(cmedia, draw)) return;
    mediaOf = to?.session;
    if (html !== mediaHtml) cmedia.innerHTML = mediaHtml = html; // 同じ動画を入れ直すと再生が止まる
  };
  draw();
}
cmedia.addEventListener("click", (ev) => {
  if (pressGone(ev, mediaOf)) return ev.preventDefault();
  const t = ev.target.closest("button.mt")?.querySelector(":scope > img, :scope > svg");
  if (!t) return;
  zoomSet = [...cmedia.querySelectorAll("button.mt > :is(img, svg)")]; // 動画と PDF は送りに入れない
  zoomGallery(zoomSet.indexOf(t));
});
const chatTo = () => {
  if (noteSession(SESS)) return botNotes.find((e) => e.session === SESS) ?? null; // 知らせを開いている間は、固定した送り先にも送らない (問いへの答えのつもりの『A』が別の会話へ届くのを防ぐ)
  const fixed = chatPins[REPO.toLowerCase()];
  // アーカイブされた本文や固定先から別の会話へ送信先を切り替えない
  const selected = SESS || fixed || cur?.session;
  if (selected && all.some((e) => e.session === selected && e.archived)) return null;
  const p = chatPin();
  if (p) return all.find((e) => e.session === p) ?? null;
  if (codexPaneSession(SESS)) return all.find((e) => e.session === SESS) ?? null;
  if (isAskTarget(cur) && !currentAskDraft(cur)) {
    const next = list[idx];
    return next?.name === shownName && next.sid && currentAskDraft(next) && askPanelKey(cur) === askPanelKey(next) ? next : null;
  }
  if (!cur || shownName === cur.name) return cur;
  const next = list[idx];
  return next && shownName === next.name && next.session === cur.session && convId(next) === convId(cur) ? next : null;
};
const destinationState = e => e.live ? stOf(e).st : "dead";
function joinedPanes() {
  const paneReply = new Map();
  for (const e of all) if (e.codex && !e.codexPane && e.sid && !paneReply.has(e.sid)) paneReply.set(e.sid, e); // all は新しい順
  const joined = new Set(all.filter((e) => e.titleSid && paneReply.has(e.sid)).map((e) => e.sid));
  const folded = (e) => e?.codex && !e.codexPane && joined.has(e.sid);
  return { paneReply, joined, folded };
}
function orderDestinations(shown) {
  const at = (e) => (e.live && Number.isFinite(e.pos) ? e.pos : Infinity);
  return paneOrder ? shown.toSorted((x, y) => (at(x) === at(y) ? 0 : at(x) < at(y) ? -1 : 1)) : shown;
}
function renderChat() {
  moveDrafts(chatTo()); // 行メモより先に移す: 打っていた字の後ろに行メモが続く
  if (keepOldNotes()) moveDrafts(chatTo());
  const to = chatTo(), pane = to?.codexPane ? to : null, only = to?.paneOnly ? to : null; // only = 返事の記録の無い agent の pane (送れない)
  const pin = chatPin();
  // 送り先なしは undefined (会話の鍵とも、開いた直後の null とも違う)
  const draftKey = to ? panelDraftKey(to) : undefined;
  if (!isMobileUA && to && !sentKeep.has(draftKey)) {
    keepUnsent(draftKey, draftOwner(to));
    if (draftOwner(to).shut) shutSeen.set(draftKey, SHUT_DONE);
  }
  if (draftKey !== draftSession && !panelComposing && (to || draftAsk || (sentKeep.has(draftSession) && !sentKeep.get(draftSession).textStays))) {
    if (ctext.value) chatDrafts.set(draftSession, ctext.value); else chatDrafts.delete(draftSession);
    draftSession = draftKey;
    ctext.value = chatDrafts.get(draftKey) ?? "";
    renderImgs();
  }
  draftAsk = isAskTarget(to) ? to : null;
  // 送り先を固定したまま別の会話の返事を開いている間は null。送り先が無い間は、開いている返事の会話
  const here = to ? (!cur || sameTalk(to, cur) ? to : null) : shownName === cur?.name ? cur : null;
  openFail = (to || here) && cur ? failOf(cur) : null;
  hereFail = (to || here) && failOf(to ?? here);
  if (hereFail && !here && !sentHere(hereFail)) hereFail = null;
  renderFail();
  drawNotices();
  if (suggestionSession !== (to?.session ?? null)) {
    suggestionSession = to?.session ?? null;
    renderSug();
  }
  if (!to?.notice) { loadMedia(pane || only ? null : to); loadNow(only ? null : to); } // 知らせを開いている間は元の会話の画像・モデルを置いたまま (消すと周りが動く)
  const cto = document.getElementById("cto"), time = document.getElementById("ctime");
  const labels = time ? chatNames : chipLabels;
  const lbl = to?.notice ? `${to.bot} item ${to.notice.number}` : pane ? `Codex · ${pane.label}` : only ? `${only.peer} · ${only.label}` : to ? (to.codex ? "Codex · " : to.agy ? "Antigravity · " : "") + (labels.get(to.session) ?? `${to.repo || "?"} · ${to.session}`) : pin;
  const name = lbl || "(送り先なし)";
  if (isMobileUA) highlightDestination(to);
  if (time) {
    highlightDestination(to);
    time.textContent = to?.ts ? hhmm(new Date(to.ts)) : "";
    time.hidden = !time.textContent;
  }
  cto.dataset.chatName = (isMobileUA || time ? "" : "→ ") + name;
  cto.dataset.destPin = pin;
  cto.dataset.notice = to?.notice ? "1" : "";
  renderDockDestination();
  const why = pane ? (codexPaneReady(pane) ? "" : "Codexが入力できる状態になるまで待ってください")
    : only ? "返事が保存されていないので送れません"
    : !to ? (codexPaneSession(pin || SESS) ? "選んだ端末が見つかりません" : pin ? "選んだ会話の返事が一覧に無い（送れない）" : "表示中の返事が無い (送れない)")
    : !canOf(to).send ? (to.session?.startsWith("structworker_") ? "Orca の作業役へは rmv から送れない (Orca で送る)" : pin ? "選んだ会話は Orca / herdr 外の端末（送れない）" : "この返事は Orca / herdr 外の端末 (送れない)") : "";
  document.getElementById("cwhy").textContent = why;
  ctext.placeholder = (pane && !pane.sid ? "メッセージを入力（1行）" : "メッセージを入力") + (isMobileUA ? "" : ` (${SEND_KEY})`);
  const canContinue = oneCol() && chatBusy === "send";
  ctext.disabled = (!pane && !!why) || (chatBusy && !canContinue);
  const closed = !!why || !!chatBusy;
  csend.disabled = closed || busyAt(to);
  renderPickSend(); // 新しい依頼や返事で、推奨を送れる返事かが替わる
  if (to?.notice) { document.getElementById("cwhy").textContent = noteBack.why; ctext.placeholder = "知らせを表示中 (ここからは返せません)"; } // 案内の行を足しも消しもしない (下の知らせの行が動くため)
  const terminalControlsDisabled = closed || (!!to && !canOf(to).keys);
  document.getElementById("cattach").disabled = terminalControlsDisabled;
  document.querySelectorAll("#cact .q").forEach((b) => { b.disabled = csend.disabled || !quickOn(to, b.dataset.t, !!b.closest("#copt")); });
  // Codex の pane の行のプルダウンは作業中も選べる (選ぶと server が『今は切り替えられません』で断る)
  document.querySelectorAll("#cact .cpick").forEach((b) => { b.disabled = sendingOneColNotes || (to?.codexPane ? chatBusy : terminalControlsDisabled) || (!!to && !canOf(to).model); });
  if (!heldPaint(cimgs, renderImgs)) cimgs.hidden = !to || !canOf(to).images || !panelImgsOf(to).length;
  const sending = chatBusy || sendingOneColNotes || (oneCol() && sendingNotes.has(curName()));
  const sendLabel = !isMobileUA && sending ? "送信中…" : "送信";
  if (csend.textContent !== sendLabel) csend.textContent = sendLabel; // 同じ字でも入れ替えると、押している間の click が消える
  if (!isMobileUA) csend.setAttribute("aria-label", csend.textContent);
  if (isMobileUA) csend.ariaBusy = sending ? "true" : null;
  const dot = (e, st) => isMainBot(e) ? '<i class="mbot">🤖</i>' : `<i class="${st}"></i>`;
  // 窓口役の Bot が返事を求めている電球アイコン (server の owed)。送信先リストの行だけに出し、右パネルの見出しには出さない
  const owedBots = new Set(all.filter((e) => e.owed).map((e) => e.bot));
  const bulb = (e) => isMainBot(e) && owedBots.has(e.bot) ? '<em class="owed" title="返事を求めている (返事待ち)">💡</em>' : "";
  const fails = [...sentKeep.values()].filter((f) => f.reason);
  // 送信の失敗が残っている会話では、時刻の場所に印を出す
  const when = (e, st, ts = e.ts) => { const f = fails.length && failOf(e); return f && draftReturns(f) ? failMark(f) : ts ? `<time class="${st}">${esc(hhmm(new Date(ts)))}</time>` : ""; };
  const row = (e) => { const st = destinationState(e); return `${dot(e, st)}${isMainBot(e) ? `<b>${esc(e.bot)} Bot</b>` : ""}${when(e, st)}${bulb(e)}<span>${esc((isMainBot(e) ? "" : agentTag(e)) + listExcerpt(e.head))}</span>`; };
  // スマホ: 2 行目 = 依頼文の冒頭・裏の待ち・経過時間。行を押すと依頼文の全文を開閉する
  const mobRow = (e) => {
    const { st, bg } = e.live ? stOf(e) : { st: "dead" };
    const sub = (e.perm?.ask ? (e.perm.ask.kind === "plan" ? "計画の承認待ち" : (e.perm.ask.q ? `質問待ち: ${e.perm.ask.q}` : "質問待ち")) : e.perm ? `${e.perm.orca ? "作業役 · Bot許可 · " : ""}${e.perm.approval?.tool || e.perm.tool} 許可待ち` : e.asking ? askText(e) : bg && st !== "ng" ? "裏で待ち: " + bgSum(bg) : (isMainBot(e) ? "" : agentTag(e)) + listExcerpt(e.head)) + (e.live && e.lastOutputAt ? ` · ${ago(e.lastOutputAt)}` : "");
    const ask = openAsk.has(e.session) && (e.asking?.prompt ?? e.prompt);
    return `${dot(e, st)}<b>${esc(chipLabels.get(e.session) ?? (e.repo || "?"))}</b>${when(e, st)}${bulb(e)}<span>${esc(sub)}</span>${ask ? `<span class="task">${esc(ask)}</span>` : ""}`;
  };
  // 会話 ID の分かった Codex の pane は、同じ会話の返事の行と 1 行にまとめ、返事の行は出さない
  const { paneReply, joined, folded } = joinedPanes();
  const pinned = all.find((e) => e.session === pin), pinOn = (e) => e.session === pin || (e.codexPane && folded(pinned) && pinned.sid === e.sid); // 📌 が畳んだ返事の行なら pane の行を塗る
  const entries = [...chipEntries.values()].filter((e) => !folded(e) && archiveVisible(e) && (e.live || !canOf(e).alive || showDead || e.session === pin));
  // 窓口役の Bot (Bot ごとに 1 行) と動いている端末の会話は、枠の外で全部出す
  // 枠 (5) は動いていない行の歯止め: 終わったか分からない会話・『終了したものも表示』の行・窓口役でない Bot は、動いている会話と合わせて 5 件までの余りにだけ入る。枠の外の 📌 だけ 1 行足す
  const bots = mainBots(entries);
  const cap = 5, term = entries.filter((e) => !e.codexPane && !e.paneOnly && !e.bot);
  let room = Math.max(0, cap - term.filter((e) => e.live).length);
  const plain = term.filter((e) => !e.archived && (e.live || room-- > 0 || e.session === pin));
  const keep = new Set([...plain, ...entries.filter((e) => !e.codexPane && !e.paneOnly && e.bot && !isMainBot(e)).filter((e, i) => i < cap - plain.length || e.session === pin)]);
  const shown = [...entries.filter((e) => keep.has(e) || (e.archived && !e.codexPane)), ...entries.filter((e) => e.codexPane || e.paneOnly)];
  const paneRow = (e, r = joined.has(e.sid) && paneReply.get(e.sid), st = stOf(e).st) => r
    ? `<i class="${st}"></i>${when(e, st, r.ts)}<span class="live-codex-label">${esc(`Codex · ${e.label} · ${codexPaneStatus.get(e.status) ?? "状態不明"}`)}<br>${esc(listExcerpt(r.head))}</span>`
    : `<i class="${st}"></i>${when(e, st, null)}<span class="live-codex-label">${esc(`Codex · ${e.label} · ${e.repo} · ${codexPaneStatus.get(e.status) ?? "状態不明"}`)}</span>`;
  // agy の返事の行は Codex の pane のまとめた行と同じ形にそろえる
  const agyRow = (e, st = e.live ? stOf(e).st : "dead") => `<i class="${st}"></i>${when(e, st)}<span class="live-codex-label">${esc(`Antigravity · ${e.label || e.pane || "?"} · ${codexPaneStatus.get(e.status) ?? "状態不明"}`)}<br>${esc(listExcerpt(e.head))}</span>`;
  const onlyRow = (e, st = stOf(e).st) => `<i class="${st}"></i><span class="live-codex-label">${esc(`${e.peer} · ${e.label} · ${codexPaneStatus.get(e.status) ?? "状態不明"}`)}</span>`;
  const chipContent = (e) => e.codexPane ? paneRow(e) : e.paneOnly ? onlyRow(e) : e.agy ? agyRow(e) : (isMobileUA ? mobRow : row)(e);
  // 許可待ちは、プロジェクトの絞り込みと 5 件の枠に関係なく先頭に出す (別 repo の許可待ちを見落とさない)
  const perms = [...new Map([...all, ...sideRows].filter((e) => e.session && e.live && e.perm).map((e) => [e.session, e])).values()];
  // 判断待ち → 閉じた物、それぞれ新しい順。開いても並べ替えない (押した行を動かさない)
  const notes = shownNotes().sort((x, y) => (x.notice.kind !== "ask") - (y.notice.kind !== "ask") || tsOf(y) - tsOf(x));
  document.getElementById("ctoggle").classList.toggle("unread", notes.some((e) => !e.notice.seen) || fails.some((f) => f.unconfirmed)); // 右パネルを畳んでいても気づけるように。届いたか分からない送信が残っている間も黄
  document.getElementById("ctoggle").classList.toggle("perm", perms.length + botPerms.length > 0 || fails.some((f) => !f.unconfirmed)); // 許可待ちと、送れなかった送信は赤い輪。黄色の輪と両方なら赤
  const live = isMobileUA ? [] : shown.filter((e) => e.live && !perms.some((p) => p.session === e.session));
  if (heldPaint(cchips, renderChat)) return; // 稼働リストは送信先リストの上にあり、行が増えると押している行が下がる。ここから下は離した後にまとめて描く
  const rows = [...bots, ...shown];
  // 送信の失敗は、行の印・入力欄のそば・末尾の行のどれかに必ず出す
  const reachable = (entry) => entry.reason ? entry === hereFail || (draftReturns(entry) && rows.some((e) => failOf(e) === entry)) : !isMobileUA || draftReturns(entry);
  const gone = [...sentKeep].filter(([, entry]) => !reachable(entry) && (entry.reason || hasKeptDraft(entry)));
  for (const id of openGone) if (!gone.some(([key]) => key === id)) openGone.delete(id);
  renderGone(gone);
  renderTstat([...perms, ...botPerms, ...live, ...noteRows(notes)]);
  if (isMobileUA) { // スマホ下部バー: 閉じていても、返事を待っているセッションの数が分かるように出す
    const sts = [...new Map([...perms, ...chipEntries.values()].filter((e) => e.live).map((e) => [e.session, stOf(e).st])).values()];
    const wait = botPerms.length + shownNotes().filter((e) => !e.notice.seen).length + sts.filter((x) => x === "ng" || x === "wait" || x === "perm").length, run = sts.filter((x) => x === "busy" || x === "bg" || x === "hold").length;
    document.getElementById("ddot").className = to?.live ? stOf(to).st : "";
    document.getElementById("dwait").innerHTML = (wait ? `<b>待ち </b>${wait}` : "") + (run ? `<span>${wait ? " / " : ""}動作中 ${run}</span>` : "");
  }
  // 並び順トグル (ui/nav.js の paneOrder) が替えるのは送信先リストの行だけ。位置の無い行は後ろに新しい順のまま (安定な並べ替え)
  const listed = orderDestinations(shown);
  let html = bots.map((e) => chipBtn(e.session, e.session === pin, chipContent(e), `押すと送り先に選ぶ: 送り先を ${e.bot} の一番新しい会話にする`, true, null, " mbot")).join("") + listed.map((e) => chipBtn(e.session, pinOn(e), chipContent(e), `押すと送り先に選ぶ: 送り先をここにする: ${chipLabels.get(e.session)}`, true, e.repo)).join("");
  if (pin && !chipLabels.has(pin)) html += chipBtn("", true, "選んだ会話（返事なし）", `押すと選ぶのをやめる: ${pin}`); // 固定先が履歴に無い時は上の『最新』が出ないことがあるので、ここでも外せるようにする
  if (html === cchipsHtml) return; // 毎 poll 描き直すと横スクロール位置が飛ぶ
  cchipsHtml = html;
  const top = cchips.scrollTop;
  for (const child of [...cchips.children]) if (child.id !== "cgone") child.remove();
  cchips.insertAdjacentHTML("afterbegin", html);
  syncSpin(cchips);
  if (isMobileUA) return;
  // 書き直すと送り位置が先頭に戻るので戻す。📌 が替わった時だけ、その行が見える所まで送る (毎回送ると、下の行を見ている間に引き戻される)
  cchips.scrollTop = top;
  const on = cchips.querySelector(".chip.on"), key = on?.dataset.s ?? null;
  if (on && key !== cchipsOn) scrollToRow(on);
  cchipsOn = key;
  // 見出しを選んだ行と同じ色にする (look-new.css の #chead.dest-pin)。青い行は見出しの元の色のまま、行が無ければ空にして青に戻す
  const look = on && getComputedStyle(on), own = look && !look.getPropertyValue("--pin-blue"), head = cto.parentElement.style;
  head.setProperty("--dest-bg", own ? look.backgroundColor : "");
  head.setProperty("--dest-fg", own ? look.color : "");
}
// title の先頭は Claude Code が tab 題名に付ける記号: ◑◐◓◒ = 作業中 / ✳ = 入力待ち
const tstat = document.getElementById("tstat");
let tstatHtml = null, tstatList = [], noteTop = "", livesOpen = getPref("chatLives") === "1"; // noteTop = 描いてある一番上の知らせの name。livesOpen = PC で会話の行を開いているか (幅で分けない)
function toggleLives() { livesOpen = !livesOpen; setPref("chatLives", livesOpen ? "1" : "0"); renderChat(); }
// 押した許可待ち (鍵 = session と perm.id) → "sending" / "done"。DOM の外に持つ: 応答の前に描き直されても、押せる『許可』に戻して同じ許可を送り直さない
// "done" は『端末へ 1 を送れた』印で、端末が受け取った印ではない。ページを開いている間は戻さない
const approving = new Map(), approveKey = (session, id) => `${session}\n${id}`;
const workerErr = new Map(); // 『Bot許可』と回答ボタンを断られた理由 (鍵は approving と同じ、id = Orca の approvalId か perm.id)。次に押すか行が消えたら消す
const answering = new Map(); // 押した質問 (鍵は approving と同じ) → { n: 押した番号, done }。DOM の外に持ち、2 回目は送らない
const openAsk = new Set(); // 依頼文を開いている端末 (再描画しても開いたまま)
// 端末の状態 1 語: perm 許可待ち / busy 作業中 / wait 入力待ち / idle 静か / bg 裏で待ち / hold 作業待ち (裏で走っている物なし) / ok 閉じてよい / ng 返事が要る
function stOf(e) {
  const c = String(e.title ?? "").trim()[0] ?? "", wait = c === "✳", perm = e.perm;
  // herdr の agent_status があればそれを正にする。題名の記号は作業中でも付かない時があるので、記号が無ければ最終出力の新しさで見る
  // bg = shell / monitor / subagent が走っていて、終わると起きる
  const bg = Array.isArray(e.bg) && e.bg.length ? e.bg : null;
  const st0 = e.codexPane || e.paneOnly ? (e.status === "working" ? "busy" : e.status === "blocked" ? "wait" : "idle")
    : perm ? "perm" : e.status ? (e.status === "working" || e.status === "blocked" ? "busy" : "wait") : wait ? "wait" : (c && "◑◐◓◒".includes(c)) || (e.lastOutputAt && Date.now() - e.lastOutputAt < 15000) ? "busy" : "idle";
  // 入力待ち・静かは、最後の返事の締め (終了: OK / NG) で分ける。返事が要る (ng) は、裏で見張りを回していても先に見る
  // 作業待ち (end "work") は、裏で走っている物があれば bg、無ければ hold (起こす物が無いまま待っている)
  const quiet = st0 === "wait" || st0 === "idle";
  const st = !quiet ? st0 : e.end === "ng" ? "ng" : bg ? "bg" : e.end === "work" ? "hold" : e.end || st0;
  return { st, wait, perm, bg };
}
// 書き直しで回転が 0 コマ目に戻らないよう、全部の状態アイコンを同じ時計に合わせる。ずれると描き直しが状態アイコンの数だけ増える
const syncSpin = (el) => el.getAnimations({ subtree: true }).forEach((a) => { a.startTime = 0; });
const onVis = () => { rmvScreen({ type: "hidden", hidden: document.hidden }); if (!document.hidden) { syncSpin(cchips); syncSpin(tstat); } }; // 隠れている間は裏で待ちの明滅を止め、戻ったら時計をそろえ直す
document.addEventListener("visibilitychange", onVis); onVis(); // 裏のタブで開いた時も最初から止める
const ago = (t) => { const m = Math.max(0, Math.floor((Date.now() - t) / 60000)); return m > 60 ? `${Math.floor(m / 60)} 時間` : `${m} 分`; };
const askText = (e) => e.asking.waiting ? "待機中" : "依頼: " + e.asking.prompt.replace(/\s+/g, " ").slice(0, 60); // 起動直後で依頼が無ければ『待機中』
const bgSum = (bg) => [...bg.reduce((m, t) => m.set(t.type, (m.get(t.type) ?? 0) + 1), new Map()).entries()].map(([k, n]) => `${k} ${n}`).join(" "); // 種類ごとの数 ("shell 1 subagent 1")
// 知らせは『▼ Bot の知らせ N 件』の 1 行に畳む。この行は押しても動かない所に置く: 列 (PC と開いた Fold) は外に出した判断待ちのすぐ下、スマホの 1 列はスマホ下部バーに付くので最後
// 列は判断待ちを ASK_OUT 件まで畳まずに外へ出し、畳んだ側に残る判断待ちの数を行に出す。未読・既読は問わない (答えると item が動いて行が消えるので、残っている物は待ち)
const ASK_OUT = 3;
const oneCol = () => isMobileUA && !document.documentElement.classList.contains("split");
const noteRows = (notes) => {
  if (!notes.length) return notes;
  const one = oneCol(), out = one ? [] : notes.filter((e) => e.notice.kind === "ask").slice(0, ASK_OUT), folded = notes.slice(out.length); // notes は判断待ちが先頭
  if (!folded.length) return out;
  const rest = noteMore ? folded : [], more = { name: "botitem-more", rest: folded.length, ask: one ? 0 : folded.filter((e) => e.notice.kind === "ask").length };
  return one ? [...rest, more] : [...out, more, ...rest];
};
const NOTE = { ask: ["ng", "判断待ち"], done: ["ok", "完了"], canceled: ["idle", "取り下げ"] };
const noteRow = (e) => {
  if (e.name === "botitem-more") return `<div class="trow note more" data-more="1"><span>${noteMore ? "▲ 畳む" : `▼ Bot の知らせ ${e.rest} 件`}</span>${e.ask ? `<em><i class="ng"></i>判断待ち ${e.ask}</em>` : ""}</div>`;
  const [dot, word] = NOTE[e.notice.kind], on = e.session === SESS;
  const bold = (tag, t) => `<${tag} data-t="${esc(t)}"><b>${esc(t)}</b></${tag}>`;
  // PC は乗せると知らせカードが出るので、素の吹き出し (title) は付けず、同じ字を読み上げ用に残す。data-go = 乗せた時に時刻の所へ出す字
  const says = `${esc(e.bot)} の返事を開く${on ? " / もう一度押すと戻る" : ""}`;
  return `<div class="trow note${e.notice.seen ? "" : " new"}${on ? " on" : ""}" data-note="${esc(e.session)}" ${isMobileUA ? `title="${says}"` : `data-go="${on ? "戻る" : "開く →"}" aria-description="${says}"`}><i class="${dot}"></i>${bold("span", `${e.bot} ${word}: ${e.head}`)}${bold("time", ago(tsOf(e)))}</div>`;
};
async function openNote(session) {
  const e = session === SESS ? null : botNotes.find((n) => n.session === session); // null = もう一度押した
  if (e === undefined) return;
  if (e && !noteSession(SESS)) noteBack = { sess: SESS, name: idx > 0 || hasDraft(shownName) ? shownName : null, follow: following, why: document.getElementById("cwhy").textContent, at: list[idx]?.session ?? "" };
  SESS = e ? session : noteBack.sess;
  setParam("s", SESS);
  const seen = !e || e.notice.seen;
  if (e) e.notice.seen = true;
  try {
    await reselect(e ? null : noteBack.name);
    if (!e && hasDraft(noteBack.name)) following = noteBack.follow; // 書きかけを送り終えたら、前と同じく新着を追う
  } finally {
    // 本文が出てから開いた印を送る (本文を読み込めなかった完了が、読まれずに消えない)
    if (!seen) {
      const r = cur?.name === e.name && await fetch("/notice/seen", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: e.name }) }).catch(() => null);
      if (!r?.ok) { e.notice.seen = false; renderChat(); }
    }
  }
}
function onNote(ev) {
  if (ev.target.closest("[data-more]")) { noteMore = !noteMore; renderChat(); return true; }
  const n = ev.target.closest("[data-note]");
  if (n) openNote(n.dataset.note);
  return !!n;
}
function renderTstat(list) {
  tstatList = list;
  const errShown = new Set();
  const rows = list.map((e) => {
    if (e.name.startsWith("botitem-")) return noteRow(e);
    if (e.name.startsWith("botperm-") && e.perm) return `<div class="trow perm bot-perm" title="Orca の ${esc(e.bot)} の会話を開いて許可する"><i class="perm"></i><span>${esc(e.bot)} が許可待ち: ${esc(e.perm.tool)} ${esc(e.perm.detail)}</span></div>`;
    const { st, wait, perm, bg } = stOf(e);
    const stTitle = { perm: "許可待ち", wait: "入力待ち", busy: "作業中", idle: "静か", bg: "裏で待ち", hold: "作業待ち (裏で走っている物なし)", ok: "閉じてよい", ng: "返事が要る" }[st];
    const bgText = bg ? ` · ${st === "ng" ? "裏も稼働" : "裏で待ち"}: ` + bgSum(bg) : ""; // 返事が要る行は『待ち』と書かない (人の番なのに待つだけに読める)
    const ask = e.asking?.prompt ?? e.prompt;
    const ap = perm && approving.get(approveKey(e.session, perm.id));
    // Orca の知らせがまだ無い・読めない作業役の行は、許可ボタンを出さない (y も押す相手が無い)
    if (perm?.orca && !perm.approval) return `<div class="trow perm orca" data-s="${esc(e.session)}" style="--rc:${repoColor(e.repo)}" title="Orca の作業役の許可待ち。許可は Orca で押す (rmv からは通せない)"><i class="perm"></i><span>作業役 ${esc(perm.worker || e.repo || "?")} · ${esc(perm.tool)} 許可待ち · ${esc(perm.detail)}</span><em>Bot許可</em></div>`;
    // data-approve を付けないので y には拾われない
    // answered = tool が終わって記録が消えるまで『許可済み』のまま薄くする。人しか押せない許可はボタンにしない
    if (perm?.orca) {
      const a = perm.approval, worker = `作業役 ${esc(perm.worker || e.repo || "?")}`, attrs = `data-s="${esc(e.session)}" style="--rc:${repoColor(e.repo)}"`;
      if (a.answered) return `<div class="trow perm orca sent" ${attrs} title="Orca の作業役の許可を通した"><i class="perm"></i><span>${worker} · ${esc(perm.tool)} 許可待ち · ${esc(perm.detail)}</span><button disabled>許可済み</button></div>`;
      const what = `${worker} · ${esc(a.tool)} 許可待ち${a.more ? ` · ほか ${a.more} 件` : ""} · ${esc(a.detail)}`;
      if (a.personOnly) return `<div class="trow perm orca" ${attrs} title="この許可は人しか押せない。PC の Orca で押す"><i class="perm"></i><span>${what}</span><small>人しか押せない · PC の Orca で</small><em>Bot許可</em></div>`;
      const key = approveKey(e.session, a.approvalId), wap = approving.get(key), err = workerErr.get(key);
      if (err) errShown.add(key);
      return `<div class="trow perm orca${wap ? " sent" : ""}" ${attrs} title="Orca の作業役の許可待ち。Bot許可 で通す"><i class="perm"></i><span>${what}</span><button data-worker-approve="${esc(e.session)}" data-dispatch="${esc(a.dispatchId)}" data-approval="${esc(a.approvalId)}"${wap ? ` disabled>${wap === "done" ? "許可済み" : "許可中…"}` : ` title="この許可 1 回だけを Orca で通す">Bot許可`}</button></div>` + (err ? `<div class="werr">${esc(err)}</div>` : "");
    }
    // Rex の質問・計画の承認 (perm.ask)。data-approve を付けないので y には拾われない
    // choices が null (2 問・複数選べる・画面が読めない等) はボタンを出さず、Rex の画面で答える事だけを出す
    if (perm?.ask) {
      const k = perm.ask, key = approveKey(e.session, perm.id), an = answering.get(key), err = workerErr.get(key), attrs = `data-s="${esc(e.session)}" style="--rc:${repoColor(e.repo)}"`;
      if (!k.choices?.length) return `<div class="trow perm ask" ${attrs} title="Rex の画面で答える"><i class="perm"></i><span>${esc(e.repo || "?")} · 回答待ちの質問があります。Rex の画面で回答してください</span></div>`;
      if (err) errShown.add(key);
      const btns = k.choices.map((c, i) => `<button data-answer="${esc(e.session)}" data-id="${esc(perm.id)}" data-n="${i + 1}" title="${i + 1}. ${esc(c)}"${an ? " disabled" : ""}>${esc(c)}${an?.n === i + 1 ? (an.done ? " · 送信済み" : " · 送信中…") : ""}</button>`).join("");
      return `<div class="trow perm ask${an ? " sent" : ""}" ${attrs} title="Rex の${k.kind === "plan" ? "計画の承認" : "質問"}。押した選択肢の番号を Rex に送る"><i class="perm"></i><span>${esc(e.repo || "?")} · ${esc(k.kind === "plan" ? "計画の承認" : k.q || "質問")}</span>${btns}</div>` + (err ? `<div class="werr">${esc(err)}</div>` : "");
    }
    if (perm) return `<div class="trow perm${ap ? " sent" : ""}" data-s="${esc(e.session)}" style="--rc:${repoColor(e.repo)}" title="許可待ち"><i class="perm"></i><span>${esc(e.repo || "?")} · ${esc(perm.tool)} 許可待ち · ${esc(perm.detail)}</span><button data-approve="${esc(e.session)}" data-id="${esc(perm.id)}"${ap ? ` disabled>${ap === "done" ? "許可済み" : "許可中…"}` : ` title="許可する (y)">許可<sup>y</sup>`}</button></div>`;
    return `<div class="trow${st === "ng" || st === "wait" ? " wait" : ""}" data-s="${esc(e.session)}" style="--rc:${repoColor(e.repo)}" title="${stTitle}${bg ? " · " + esc(bg.map((t) => t.description).join(" / ")) : ""} · 押すと依頼文を開き、この端末を送り先にする"><i class="${st}"></i><span>${e.ts ? esc(hhmm(new Date(e.ts))) + " " : ""}${esc(e.repo || "?")}${esc(bgText)} · ${e.asking ? esc(askText(e)) : esc((e.codexPane || e.paneOnly || e.agy ? agentTag(e) : "") + listExcerpt(e.head))}</span><time>${e.lastOutputAt ? ago(e.lastOutputAt) : ""}</time></div>` + (openAsk.has(e.session) && ask ? `<div class="task">${esc(ask)}</div>` : "");
  });
  for (const k of workerErr.keys()) if (!errShown.has(k)) workerErr.delete(k);
  // 知らせの行を 1 つの箱にまとめ、PC では高さの上限をこの箱だけに掛けて、許可待ちと会話の行を巻き込まない。スマホは display: contents
  const ni = list.findIndex((e) => e.name.startsWith("botitem-")), nn = list.filter((e) => e.name.startsWith("botitem-")).length;
  if (nn) rows.splice(ni, nn, `<div class="notes">${rows.slice(ni, ni + nn).join("")}</div>`);
  // 会話の行も箱にまとめる (前に並ぶので、後ろの知らせの箱を先に畳んでから)。PC では会話が多い時に下の知らせを列の外へ押し出さない
  const conv = (e) => !e.perm && !e.name.startsWith("botitem-") && !e.name.startsWith("botperm-"), ci = list.findIndex(conv), cn = list.filter(conv).length;
  // 畳んでいる間も行は DOM に置き、CSS で隠す (base.css)
  const wait = list.filter((e) => conv(e) && ["ng", "wait"].includes(stOf(e).st)).length;
  const count = document.getElementById("cwait");
  if (count) count.textContent = wait ? `返事待ち ${wait}` : "";
  if (cn) {
    const more = `<div class="trow lmore" data-lives="1" title="会話の行を開く / 畳む"><span>${livesOpen ? "畳む" : `会話 ${cn} 件`}</span>${!livesOpen && wait ? `<em><i class="ng"></i>返事待ち ${wait}</em>` : ""}</div>`;
    rows.splice(ci, cn, `<div class="lives${livesOpen ? "" : " fold"}">${more}${rows.slice(ci, ci + cn).join("")}</div>`);
  }
  const html = rows.join("");
  // 一番上の知らせが替わった時だけ、知らせの箱を先頭へ戻す (届いた判断待ちが箱の上に隠れないように)。同じ item の問い直しも新しい知らせなので、session でなく鍵入りの name で比べる
  const first = list.find((e) => e.notice)?.name ?? "", moved = first !== noteTop;
  if (html === tstatHtml && !moved) return cardSync();
  if (heldPaint(tstat, renderChat)) return; // 押している間も書き直さず、離した後にまとめて描く
  tstatHtml = html;
  const at = [".lives", ".notes"].map((q) => [q, tstat.querySelector(q)?.scrollTop ?? 0]); // 会話の行の箱と知らせの箱の送り位置は書き直しをまたいで保つ (経過時間の字が変わるたびに先頭へ戻さない)
  tstat.innerHTML = html;
  noteTop = first;
  for (const [q, top] of at) if (top && !(moved && q === ".notes")) { const l = tstat.querySelector(q); if (l) l.scrollTop = top; }
  syncSpin(tstat);
  cardSync();
}
// 知らせカード (Bot通知欄の行に乗せると出る。PC のマウスだけ)。行は経過時間の字が変わるたびに作り直されるので、DOM の行でなく知らせの session で追う。
// 状態はこの 1 つだけで持つ: off / wait = 出すまで待つ / open = 出ている / swap = 隣の行 (to) に替えるまで待つ / leave = 消すまで待つ / mute = 押した行。外すまで出さない
// swap の待ちは、行から知らせカードへ斜めに渡る間に、横切った行の中身へ替わらないため。知らせカードの方へ動いている間は待ちを測り直すので、ゆっくり渡っても替わらない
const CARD_OPEN = 300, CARD_SWAP = 120, CARD_LEAVE = 200, CARD_LEAVE_FAR = 400; // FAR = 幅 900 未満。知らせカードは右パネルの下に出るので、渡る道が長い
const ncard = document.getElementById("ncard");
const CARD_OFF = { st: "off", s: "" };
let card = CARD_OFF, cardTimer = 0, cardHtml = "";
let cardMouse = null, cardAt = ""; // マウスの位置 (稼働リストか知らせカードの上にある間だけ) と、その下の物 ("" / "card" / 行の知らせの session)
const cardShown = () => card.st === "open" || card.st === "swap" || card.st === "leave" ? card.s : "";
const cardUnder = (el) => el?.closest("#ncard") ? "card" : el?.closest("#tstat [data-note]")?.dataset.note ?? "";
function cardGo(next, ms, then) {
  clearTimeout(cardTimer);
  if (next.s !== card.s) ncard.scrollTop = 0; // 別の知らせの中身は先頭から見せる
  card = next;
  if (then) cardTimer = setTimeout(cardGo, ms, then);
  cardPaint();
}
function cardMove(toward) { // toward = マウスが知らせカードの方へ動いた
  const s = cardShown(), at = cardAt;
  if (!s) {
    if (at === card.s) return cardPaint(); // 待っている行・押した行の上のまま。出していない間に外れた行の光りはここで消える
    return at && at !== "card" ? cardGo({ st: "wait", s: at }, CARD_OPEN, { st: "open", s: at }) : cardGo(CARD_OFF);
  }
  if (at === "card" || at === s) { if (card.st !== "open") cardGo({ st: "open", s }); }
  else if (at) { if (card.to !== at || toward) cardGo({ st: "swap", s, to: at }, CARD_SWAP, { st: "open", s: at }); }
  else if (card.st !== "leave" || toward) cardGo({ st: "leave", s }, document.documentElement.classList.contains("wide") ? CARD_LEAVE : CARD_LEAVE_FAR, CARD_OFF);
}
// 一覧を描き直した・送った後に、止まっているマウスの下を見直す。行がずれて別の知らせが来たら閉じ、次に動かすまで出さない
// 押した印 (mute) は行がずれただけでは消さない: 開いた行をもう一度押して戻る時、行が一瞬だけ 24px 下がる
function cardSync() {
  const was = cardAt;
  if (cardMouse) cardAt = cardUnder(document.elementFromPoint(cardMouse.x, cardMouse.y));
  if ((cardAt !== was && card.st !== "mute") || (card.s && !tstatList.some((e) => e.session === card.s))) cardGo(CARD_OFF);
  else cardPaint();
}
function cardPaint() {
  const s = cardShown(), e = s && tstatList.find((x) => x.session === s), lit = cardAt && cardAt !== "card" ? cardAt : s;
  let from = null;
  for (const r of tstat.querySelectorAll("[data-note]")) {
    r.classList.toggle("lit", r.dataset.note === lit);
    if (r.dataset.note === s) from = r;
  }
  if (!e || !from) {
    ncard.hidden = true;
    if (cardAt === "card") { cardAt = ""; cardMouse = null; }
    return;
  }
  const [, word] = NOTE[e.notice.kind], line = (cls, t) => t ? `<p class="${cls}">${esc(t)}</p>` : "";
  const html = `${line(`when ${e.notice.kind}`, `${word} · ${ago(tsOf(e))}前`)}${line("name", e.head)}${line("lead", e.notice.lead)}${(e.notice.asks ?? []).map((a) => `<div class="q">${line("ques", a.q)}${a.picks.map((t) => line("pick", `推奨: ${t}`)).join("")}</div>`).join("")}<div class="go"><button type="button" tabindex="-1">${e.session === SESS ? "戻る" : "開く"}</button></div>`;
  if (html !== cardHtml && !heldPaint(ncard, cardPaint)) ncard.innerHTML = cardHtml = html;
  ncard.hidden = false;
  cardPlace(from.getBoundingClientRect());
}
// 広い幅は右パネルの左、行と同じ高さ。幅 900 未満は左に場所が無いので右パネルの下 (パネル入力欄を隠さない)。下が低すぎる窓では出さない
function cardPlace(row) {
  const wide = document.documentElement.classList.contains("wide"), panel = document.getElementById("chat").getBoundingClientRect(), gap = 8;
  const top = wide ? gap : panel.bottom + gap, room = innerHeight - gap - top;
  ncard.style.maxWidth = ""; // maxHeight は外さない (外すと、知らせカードの中を送った位置が描き直しのたびに先頭へ戻る)
  const k = ncard.getBoundingClientRect().width / ncard.offsetWidth; // 画面の拡大率 (Ctrl +)。矩形は拡大後、style は拡大前の px
  if (room < 120 * k) { ncard.hidden = true; return; }
  ncard.style.maxWidth = `${((wide ? panel.left : innerWidth) - gap * 2) / k}px`;
  ncard.style.maxHeight = `${room / k}px`;
  ncard.classList.remove("low");
  if (ncard.scrollHeight > ncard.clientHeight) ncard.classList.add("low"); // 入り切らない時は中身の頭と問いを短くして、推奨と『開く』を残す
  const { width, height } = ncard.getBoundingClientRect();
  ncard.style.left = `${(wide ? panel.left - gap - width : Math.max(gap, Math.min(row.left, innerWidth - gap - width))) / k}px`;
  ncard.style.top = `${(wide ? Math.max(gap, Math.min(row.top, innerHeight - gap - height)) : top) / k}px`;
}
if (!isMobileUA) {
  const onMouse = (ev) => {
    const out = ev.type === "pointerleave";
    if (ev.pointerType !== "mouse" || (!out && ev.buttons)) return; // 本文の選択を引いたまま通った時も出さない
    if (!out && cardMouse?.x === ev.clientX && cardMouse.y === ev.clientY) return; // 描き直しの後にブラウザが出す、動いていない pointermove
    const toward = !out && cardMouse && (document.documentElement.classList.contains("wide") ? ev.clientX < cardMouse.x : ev.clientY > cardMouse.y);
    cardMouse = out ? null : { x: ev.clientX, y: ev.clientY };
    cardAt = out ? "" : cardUnder(ev.target);
    cardMove(toward);
  };
  for (const el of [tstat, ncard]) for (const t of ["pointermove", "pointerleave"]) el.addEventListener(t, onMouse);
  tstat.addEventListener("pointerdown", (ev) => { const s = cardUnder(ev.target); if (s) cardGo({ st: "mute", s }); });
  ncard.addEventListener("click", (ev) => {
    if (!ev.target.closest("button")) return;
    const { s } = card;
    cardGo(CARD_OFF);
    openNote(s);
  });
  ncard.addEventListener("mousedown", (ev) => { if (!ev.target.closest("button")) ev.preventDefault(); }); // 知らせカードの字を押しても入力欄の焦点を動かさない。『開く』は行を押した時と同じ (変換中の字を決めてから開く)
  const cardDrop = () => { cardMouse = null; cardAt = ""; cardGo(CARD_OFF); };
  document.getElementById("chat").addEventListener("scroll", cardSync, true);
  addEventListener("resize", cardDrop);
  addEventListener("blur", cardDrop);
  document.addEventListener("visibilitychange", cardDrop);
}
tstat.addEventListener("click", async (ev) => {
  if (onNote(ev)) return;
  if (ev.target.closest("[data-lives]")) { toggleLives(); return; }
  const hit = ev.target.closest("button"), b = hit && fresh(hit);
  if (hit && !b) return; // 押している間に、その許可・質問が消えたか替わった
  if (b?.matches("[data-worker-approve]")) return approveWorker(b); // 行の押下 (送り先の切り替え) は起こさない
  if (b?.matches("[data-answer]")) return answerRex(b);
  if (!b) {
    const r = ev.target.closest("[data-s]");
    if (!r) return;
    const s = r.dataset.s;
    if (pressGone(ev, s)) return renderChat();
    openAsk.has(s) ? openAsk.delete(s) : openAsk.add(s);
    tstatHtml = null; renderTstat(tstatList);
    pickChip(s);
    return;
  }
  // id は render 時点のもの: 端末で先に答えていれば server が 409 で断る
  const key = approveKey(b.dataset.approve, b.dataset.id);
  if (approving.has(key)) return; // 送信中・送った後の 2 回目 (タップ・y) は送らない
  approving.set(key, "sending");
  tstatHtml = null; renderTstat(tstatList);
  const why = "approve " + key, n = ++noticeNumber;
  try {
    const r = await fetch("/approve", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ session: b.dataset.approve, id: b.dataset.id }) });
    if (!r.ok) throw new Error((await r.text()) || String(r.status));
    approving.set(key, "done");
    release({ at: "panel", of: ANY, why, n });
  } catch (e) {
    approving.delete(key); // 断られた (409 等): 押し直せるようにする
    hold({ at: "panel", of: ANY, why, say: e.message ?? String(e), x: true });
  }
  tstatHtml = null; renderTstat(tstatList);
});
// server の待ちは最大 20 秒 (読む 5 + 5、approve 10) なので、画面は 30 秒で切る (server より先に切らない)
async function approveWorker(b) {
  const { workerApprove: session, dispatch: dispatchId, approval: approvalId } = b.dataset, key = approveKey(session, approvalId);
  if (approving.has(key)) return;
  approving.set(key, "sending");
  workerErr.delete(key);
  tstatHtml = null; renderTstat(tstatList);
  try {
    const r = await fetch("/approve-worker", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ session, dispatchId, approvalId }), signal: AbortSignal.timeout(30000) });
    if (!r.ok) throw new Error((await r.text()) || String(r.status));
    approving.set(key, "done");
  } catch (e) {
    approving.delete(key);
    const why = e.name === "TimeoutError" ? "rmv の返事が来ない。Orca で通ったか見て" : e.message ?? String(e);
    workerErr.set(key, why); // 断りは行のすぐ下だけに出す (#cmsg にも書くとスマホで同じ文が 2 回並ぶ)
  }
  tstatHtml = null; renderTstat(tstatList);
}
// 番号と一緒に、行に出していた選択肢も送る。server は打つ直前に Rex の画面と照らし、違えば 409 で何も打たない
async function answerRex(b) {
  const { answer: session, id } = b.dataset, n = Number(b.dataset.n), key = approveKey(session, id);
  const choices = tstatList.find((e) => e.session === session && e.perm?.id === id)?.perm.ask?.choices;
  if (answering.has(key) || !choices) return;
  answering.set(key, { n, done: false });
  workerErr.delete(key);
  tstatHtml = null; renderTstat(tstatList);
  try {
    const r = await fetch("/answer", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ session, id, n, choices }), signal: AbortSignal.timeout(30000) });
    if (!r.ok) throw new Error((await r.text()) || String(r.status));
    answering.set(key, { n, done: true });
  } catch (e) {
    answering.delete(key);
    workerErr.set(key, e.name === "TimeoutError" ? "rmv の返事が来ない。Rex の画面で見て" : e.message ?? String(e));
  }
  tstatHtml = null; renderTstat(tstatList);
}
// 稼働リストは、押し始めた物・離した所・click の的がそろった時だけ通す。押している間に一覧が替わると、指では同じ位置に来た別の会話の許可・回答に click が届く
// 同じ物かは data-* と title で見る (PC の知らせの行は title が無く、開いているかが data-go に入る。回答ボタンは title に選択肢の文が入るので、並びが替わった選択肢は別の物になる)
const tstatKey = (t) => { const el = t?.closest?.("#tstat :is(button, .trow)"); return el ? JSON.stringify({ ...el.dataset }) + el.title : ""; };
let tstatDown = null; // null か up が false の間は、どの click も通さない (前の押下の click が遅れて来ても効かない)
addEventListener("pointerdown", (ev) => { tstatDown = { key: tstatKey(ev.target), row: tstatKey(ev.target.closest?.(".trow")), x: ev.clientX, y: ev.clientY, up: false }; }, true);
addEventListener("touchstart", (ev) => { if (ev.touches.length > 1) tstatDown = null; }, { capture: true, passive: true }); // 指が 2 本以上: 次に 1 本で押すまで通さない
addEventListener("pointerup", (ev) => { // 指の ev.target は押し始めの物のままなので、離した所は座標で見る。ボタンの縁を押したタップは同じ行の字や外で離した事になるので、16px 未満なら通す
  const d = tstatDown, at = tstatKey(document.elementFromPoint(ev.clientX, ev.clientY));
  if (d) d.up = at === d.key || (["", d.row].includes(at) && Math.hypot(ev.clientX - d.x, ev.clientY - d.y) < 16);
}, true);
addEventListener("click", (ev) => { // y キーの b.click() は detail が 0 なので見ない
  if (!ev.detail || !tstat.contains(ev.target)) return;
  if (tstatDown?.up && tstatKey(ev.target) === tstatDown.key) tstatDown = null; // 1 回の押下で通すのは 1 回
  else ev.stopImmediatePropagation();
}, true);
// 送る直前に、止めていた描き直しを済ませて同じボタンを引き直す。もう無い・押せない形に替わっていれば undefined
// renderChat から描く: 送信先リストの保留の間は tstatList も古いままで、そこから描くと消えた許可に送る
const fresh = (b) => { const k = tstatKey(b); renderChat(); return [...tstat.querySelectorAll("button:not(:disabled)")].find((x) => tstatKey(x) === k); };
cchips.addEventListener("pointerdown", (ev) => {
  if (ev.target.closest("button[data-gone]")) ev.preventDefault();
});
cchips.addEventListener("click", (ev) => {
  const gone = ev.target.closest("button[data-gone]");
  if (gone) {
    const id = gone.dataset.gone, entry = sentKeep.get(id);
    if (!entry) return;
    if (gone.matches(".gone-dismiss")) {
      const current = document.getElementById("cgone");
      if (!current.contains(gone)) return;
      // 1 回目の × で行が描き替わり、同じ場所に別の × が来る。PC の × は文と写真も消すので、続けて押した 2 回目で隣の行を消さない
      const again = !isMobileUA && (ev.detail > 1 || performance.now() - goneDismissedAt < 700);
      if (again || String(entry.number) !== gone.dataset.notice || !entry.reason) return;
      goneDismissedAt = performance.now();
      if (!isMobileUA) dropLost(entry);
      dismissFail(entry);
    } else if (!openGone.delete(id)) openGone.add(id);
    renderChat();
    return;
  }
  const b = ev.target.closest("[data-s]");
  if (!b) return;
  if (pressGone(ev, b.dataset.s)) return renderChat();
  const s = b.dataset.s, same = s === chatPin(); // pickChip の前に見る (後だと必ず同じになる)
  if (isMobileUA && s && same) openAsk.has(s) ? openAsk.delete(s) : openAsk.add(s); // スマホ: 今の固定先の行をもう一度押すと依頼文の全文を開閉する
  rmvScreen({ type: "pick", same }); // スマホ 1 列で別の会話を選んだら、右パネルを閉じて返事を見せる
  pickChip(s);
});
async function pickChip(s) {
  cancelFolderClick();
  if (s) chatPins[REPO.toLowerCase()] = s; else delete chatPins[REPO.toLowerCase()];
  try { localStorage.setItem("rmx.chat.pin", JSON.stringify(chatPins)); } catch {}
  // 送り先と一緒に表示もその会話へ切り替える (s = "" は固定を外して最新に戻す)
  SESS = s;
  setParam("s", SESS);
  await reselect();
}
async function sendText(text, clear, to = chatTo()) {
  if (!to || (!canOf(to).send || (!clear && !quickOn(to, text))) || chatBusy || sendingOneColNotes || busyAt(to)) return;
  if (to.codex && text.trim() === "/exit" && !quickOn(to, text)) { const of = panelDraftKey(to); hold({ at: "panel", of, why: "exit", say: "herdr の pane で動く Codex は rmv から閉じません", fixed: (key) => readChatDraft(key).trim() !== "/exit" }); return; } // 送信欄で打った /exit もボタンと同じ (pane で動く会話は閉じない)
  if (to.codexPane && !codexPaneReady(to)) return;
  const attachments = clear && canOf(to).images ? [...panelImgsOf(to)] : [];
  if (!text.trim() && !attachments.length) return;
  const owner = clear ? draftOwner(to) : to; // 依頼の行に書いた下書きは、◀ で前の返事を見ていても依頼の行として送り、元の会話を確かめる
  const guarded = clear && isAskTarget(owner), expectedAskSid = guarded ? owner.askSid : undefined;
  const key = panelDraftKey(to);
  const request = showRequest, origin = curName(), shown = shownName;
  const sameView = () => (curName() === origin && shownName === shown && showRequest === request)
    || (askReplyChange?.before === request && askReplyChange.after === showRequest && askReplyChange.name === shownName);
  const label = document.getElementById("cto").dataset.chatName?.trim() || to.session;
  const number = ++noticeNumber, via = clear ? "panel" : "quick", texts = clear ? [key, ...attachments] : [], view = { reply: cur, sess: SESS };
  const fail = (reason, unconfirmed = false) => {
    if (clear && !isMobileUA) saidAt.set(key, [{ said: text, at: 0, now: text }]);
    keepFail({ to: owner, key, label, reason, unconfirmed, number, via, texts, view });
  };
  if (guarded && (typeof expectedAskSid !== "string" || !expectedAskSid.trim())) {
    fail("元の会話を確かめられないので、送りませんでした");
    renderChat();
    return;
  }
  const panelMode = () => [oneCol(), document.body.matches(".chat-closed"), document.body.matches(".pen")].join();
  const mode = panelMode();
  const sameTarget = () => {
    const next = chatTo();
    return next?.session === to.session && convId(next) === convId(to);
  };
  const rest = (isMobileUA || guarded) && clear && key ? unsent(() => readChatDraft(key)) : null;
  const fromPanel = oneCol() && !document.body.matches(".chat-closed, .pen");
  const expectedDraft = clear ? "" : ctext.value; // クイックボタンを押す前の書きかけは残したまま閉じる
  let left = null, sent = false;
  chatBusy = "send";
  askSending = guarded;
  sendingId = clear ? key : null;
  textTo = { session: to.session, sid: to.sid, panel: clear };
  renderSend();
  renderChat();
  try {
    const body = { name: (guarded ? owner : to).name, expectedAskSid, liveThread: to.codexPane && to.sid ? to.sid : undefined, text, images: attachments.map((p) => p.path), focus: false, reset: !clear && !to.codex }; // Codex はキューか 1 行打つだけで、端末の入力欄を空にする操作が無い
    const r = await fetch("/send", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) });
    if (!r.ok) {
      let why = (await r.text()) || String(r.status);
      if (!isMobileUA && !clear && r.status === 404 && to.name.startsWith("asking-")) { // 依頼の行がもう無い。一覧を取り直し、同じ会話の返事があれば本文もそれに替わる
        await poll();
        why = convId(to) && all.some((e) => !e.name.startsWith("asking-") && askPanelKey(e) === askPanelKey(to)) ? "返事が届いたので、送りませんでした" : "依頼の行がもう無いので、送りませんでした";
      }
      fail(why, sendUnsure(r));
      return;
    }
    if (rest) { // スマホ: 送った字だけを抜き、待つ間に全体メモ欄で足した字を残す
      if (!guarded || sameView()) endComposing(rest);
      left = rest(); writeChatDraft(key, left);
      if ((!guarded || sameView()) && sharedNoteDraftKey() === key) { const d = drafts.get(curName()); if (d) d.free = left; document.getElementById("free").value = d ? left : ""; }
    } else if (clear && (draftSession === key ? ctext.value : chatDrafts.get(key)) === text) {
      chatDrafts.delete(key);
      if (draftSession === key) ctext.value = "";
      if (sharedNoteDraftKey() === key && key) {
        const draft = drafts.get(curName());
        if (draft?.free === text) {
          draft.free = "";
          document.getElementById("free").value = "";
        }
      }
    }
    clearSentImages(attachments, !guarded || draftSession === key);
    const res = await r.json().catch(() => null), home = res?.home === true; // Look around の返事の行は Bot の Home の会話へ回る
    if ((to.codex || home) && sameTarget()) tip(home ? "Home に送りました" : res?.via === "closed" ? "行を閉じました" : to.codexPane && !to.sid ? "端末へ送信" : "キューに登録");
    keepSent(key, owner, number, via, texts);
    if (clear) saidAt.delete(key);
    sent = true;
  } catch {
    fail(guarded ? "送信結果を確認できません。送り直す前に元の会話を確認してください" : to.codexPane && !to.sid ? "送信結果を確認できません。端末を確認してください" : to.codex ? "通信が切れ、登録できたか分かりません。Codexのキューを確認してください" : "通信が切れました", true);
  } finally {
    if (rest && left === null) rest();
    chatBusy = false;
    askSending = false;
    sendingId = null;
    textTo = null;
    renderSend();
    renderChat();
    if (sameTarget() && (!guarded || sameView() && panelMode() === mode)) {
      const photosLeft = guarded && (panelImgs.has(key) || [...panelUploads].some((upload) => upload.key === key));
      if (sent && fromPanel && oneCol() && draftSession === key && ctext.value === expectedDraft && !photosLeft && !composing) {
        ctext.blur();
        rmvScreen({ type: "back-chat" });
      } else if (oneCol() || !document.activeElement?.matches("textarea, input")) ctext.focus(); // 待つ間に行メモの欄などで打ち始めていたら、焦点を奪わない
    }
  }
}
csend.onclick = (ev) => {
  const { text, imgs } = ev?.detail && replyPress ? replyPress : { text: ctext.value, imgs: drawnImgs }; // 押した時に見えていた字と写真
  if (panelComposing) { panelComposing = false; renderChat(); } // 待っていた下書きの入れ替えを、欄の字を読む前に済ませる (後にすると、送った字が次の会話の欄に残る)
  if (ev?.detail && replyPress && !sameRecipient(replyPress.to, chatTo())) return; // 押している間に送り先の会話が替わった・消えた
  if (!isMobileUA && (ctext.value !== text || drawnImgs.some((p) => !imgs.includes(p)))) return; // 入れ替えで、見えていなかった字か写真が足された: 送らずに見せる
  if (!oneCol() || !drafts.get(curName())?.pins.size) return sendText(ctext.value, true);
  const say = notesBlocked(), d = drafts.get(curName());
  if (say) return void hold({ at: "panel", of: d, why: "dest", say, fixed: () => !d.pins.size || !notesBlocked() });
  return sendNotes(chatDraftKey(chatTo()));
};
// 行メモを今の送り先へ送れない理由。送れるなら空
function notesBlocked() {
  const to = chatTo();
  if (!canSendNotes() || !to) return "この返事には行メモを送れません";
  const samePane = cur.codex && to.codexPane && cur.sid && cur.sid === to.sid;
  if (!samePane && (cur.session !== to.session || convId(cur) !== convId(to) || (isMobileUA && chatDraftKey(cur) !== chatDraftKey(to)))) { // 会話 ID の無い記録どうしは、同じ場所でも 1 件ずつ別
    const from = document.getElementById("note-destination").title;
    const target = document.getElementById("cto").dataset.chatName;
    const origin = cur.session === to.session ? `${from}の前の会話` : from;
    return `行メモは${origin}宛てです。今の送り先（${target}）と違うため、送りませんでした`;
  }
  return "";
}
// 送信時に server が 1 枚ずつクリップボード経由で端末に貼る (Claude Code の欄に [Image #N] で入る)
const cimgs = document.getElementById("cimgs");
function clearSentImages(attachments, render = true) {
  if (!attachments.length) return;
  for (const p of attachments) URL.revokeObjectURL(p.url);
  for (const [k, l] of [...panelImgs]) { const left = l.filter((p) => !attachments.includes(p)); if (left.length < l.length) { if (left.length) panelImgs.set(k, left); else panelImgs.delete(k); } }
  if (render) renderImgs();
}
let drawnImgs = [];
function renderImgs() {
  if (heldPaint(cimgs, renderImgs)) return;
  const to = chatTo(), list = drawnImgs = to ? panelImgsOf(to) : [];
  cimgs.hidden = !to || !canOf(to).images || !list.length;
  cimgs.innerHTML = list.map((p, i) => `<span class="cimg">${thumb(p)}<button data-i="${i}" title="外す">×</button></span>`).join("");
}
cimgs.addEventListener("click", (ev) => {
  const b = ev.target.closest("button[data-i]");
  if (!b || (ev.detail && replyPress && replyPress.imgs !== drawnImgs)) return; // 別の部品の上で押し始め、替わった先の写真の × が指の下に来た (cimgs の中で押している間は描き直さない)
  clearSentImages([drawnImgs[+b.dataset.i]]);
  drawNotices();
});
// list = 積む先の配列、render = 描き直し、where = 失敗を出す置き場と持ち主 (hold に渡す) を返す関数 (パネル入力欄と赤ペンで共用)
// 動画・PDF は、server がクリップボードでなくパスで端末に送る (Claude Code はパスから PDF を読む)
function isMedia(f) { return /^(image|video)\//.test(f.type) || f.type === "application/pdf"; }
function thumb(p) { return p.pdf ? `<span class="cpdf" title="${esc(p.pdf)}">📄 ${esc(p.pdf)}</span>` : p.url.startsWith("blob:") && p.video ? `<video src="${p.url}" muted></video>` : `<img src="${p.url}" alt="">`; }
// スマホは保存して戻せるよう、長い辺 240px の絵を data URL で持つ。送る前の写真は /file では読めない
async function still(f) {
  const url = URL.createObjectURL(f);
  return !isMobileUA || f.type === "application/pdf" ? url : shrink(url, f.type.startsWith("video/"));
}
async function shrink(url, video) {
  try {
    const el = video ? Object.assign(document.createElement("video"), { muted: true, preload: "auto" }) : new Image();
    await new Promise((ok, no) => { el.onload = el.onloadeddata = ok; el.onerror = no; setTimeout(no, 3000); el.src = url; });
    const w = el.videoWidth || el.naturalWidth, h = el.videoHeight || el.naturalHeight, k = Math.min(1, 240 / Math.max(w, h));
    const c = Object.assign(document.createElement("canvas"), { width: Math.max(1, w * k), height: Math.max(1, h * k) });
    c.getContext("2d").drawImage(el, 0, 0, c.width, c.height);
    const data = c.toDataURL("image/webp", 0.7);
    URL.revokeObjectURL(url);
    return data;
  } catch { return url; }
}
// extra (赤ペンだけ): pin = 付ける行メモのキー / alive = 預け終わった時にまだ積んでよいか (偽なら捨てて gone を出す) / max = 積める枚数
async function addImages(fs, list, render, where, extra = {}) {
  const n = ++noticeNumber;
  let whole = true; // 1 枚でも入らなければ偽
  const lost = (why, say, more) => { whole = false; hold({ ...where(), why, say, ...more }); };
  for (const f of fs) {
    try {
      const r = await fetch("/paste", { method: "POST", headers: { "content-type": f.type }, body: f });
      if (!r.ok) throw new Error((await r.text()) || String(r.status));
      const path = (await r.json()).path, url = await still(f);
      if (extra.alive && !extra.alive()) { lost("gone", extra.gone, { pin: undefined, x: true }); continue; }
      if (extra.max && list.length >= extra.max) { lost("limit", ...extra.full()); continue; }
      list.push({ path, url, video: f.type.startsWith("video/"), pdf: f.type === "application/pdf" ? f.name || "PDF" : "", ...(extra.pin != null ? { pin: extra.pin } : {}) });
      drafts.save();
    } catch (e) { lost("paste", `画像を貼れませんでした: ${e.message ?? e}`, { x: true }); }
  }
  render();
  if (whole) for (const why of ["limit", "paste"]) release({ ...where(), why, n });
}
ctext.addEventListener("paste", (ev) => {
  const fs = [...(ev.clipboardData?.files ?? [])].filter(isMedia);
  if (!fs.length) return;
  ev.preventDefault();
  addChatImages(fs);
});
const cfile = document.getElementById("cfile"), cattach = document.getElementById("cattach");
function addChatImages(fs) {
  const to = chatTo();
  if (!to?.terminal || !canOf(to).images || chatBusy || !fs.length) return;
  const key = panelDraftKey(to);
  const list = { get length() { return panelImgs.get(key)?.length ?? 0; }, push(p) { panelImgs.set(key, [...panelImgs.get(key) ?? [], p]); } };
  const where = () => ({ at: "panel", of: key });
  if (isMobileUA && !isAskTarget(to)) return addImages(fs, list, renderImgs, where);
  const upload = { key };
  panelUploads.add(upload);
  const done = () => { panelUploads.delete(upload); renderChat(); }; // 預ける間に会話が替わっていれば、末尾の行に出す
  if (!isAskTarget(to)) return addImages(fs, list, renderImgs, where).finally(done);
  const visible = () => draftSession === key && !!chatTo();
  addImages(fs, list, () => { if (visible()) renderImgs(); }, where).finally(done);
}
cattach.onclick = (ev) => {
  if (ev?.detail && replyPress && !keepsRecipient(replyPress.to, chatTo())) return; // 押している間に送り先の会話が替わった・消えた
  if (!cattach.disabled) cfile.click();
};
cfile.onchange = () => { addChatImages([...cfile.files].filter(isMedia)); cfile.value = ""; }; // 同じ写真をもう一度選べるように空に戻す
// ファイルを運んでいる時はページ全体で既定動作を止める: 止めないと欄で drop が起きず、欄の外に落とすと画面がそのファイルに置き換わる
const draggedFiles = (ev) => ev.dataTransfer?.types.includes("Files");
addEventListener("dragover", (ev) => { if (draggedFiles(ev)) ev.preventDefault(); });
addEventListener("drop", (ev) => { if (draggedFiles(ev)) ev.preventDefault(); });
const droppedImages = (ev) => [...(ev.dataTransfer?.files ?? [])].filter(isMedia);
ctext.addEventListener("drop", (ev) => addChatImages(droppedImages(ev)));
document.getElementById("pfold").onclick = () => { penFold = true; document.activeElement?.blur(); refresh(); };
if (isMobileUA) document.getElementById("dpen").onclick = e => {
    if(isMobileUA && !drafts.get(curName())?.pins.size){
      const btn=e.currentTarget;
      btn.ariaExpanded=String(btn.ariaExpanded!=="true");
      btn.ariaLabel=btn.title=btn.ariaExpanded==="true"?"まとめ送信枠を畳む":"まとめ送信枠を開く";
      return;
    }
    penFold = isMobileUA && document.body.classList.contains("pen");
    document.activeElement?.blur();
    refresh();
  };
document.addEventListener("rmx-split", () => { penFold = !document.documentElement.classList.contains("split"); refresh(); }); // Fold を開くと右パネルのまとめ送信枠、閉じると段の下の行メモに移す
const ffile = document.getElementById("ffile");
// t = { n: 返事の名前, d: 下書き, k?: 行メモのキー, p?: 行メモの実体 } (押した・貼った時の値)。上限は行メモと全体の合計で、server の images の上限と同じ
const NOTE_IMGS_MAX = 10;
const noteUploads = new Set(); // アップロードの終わっていない t (サイドボタンで送れても、写真の入っていない行メモを消さない)
function attachNote(t, fs) {
  if (!fs.length) return;
  const where = () => ({ at: "tray", of: slotOf(t.d) == null ? t.n : t.d, pin: t.p }); // 下書きがもう無ければ、その返事に出す
  const alive = () => slotOf(t.d) != null && (t.k == null || t.d.pins.get(t.k) === t.p);
  const gone = t.k == null ? "下書きが無くなったので写真を捨てました" : "ピンが外れたので写真を捨てました";
  if (!alive()) { hold({ ...where(), pin: undefined, why: "gone", say: gone, x: true }); return; } // 写真を選んでいる間に送り終わった・行メモを外した。枚数より先に見る (無くなった下書きの枚数では、断りが出てすぐ消える)
  // 10 枚より少ない所へ一度に多く足した時は、外す写真が無い事もあるので × も付ける
  const full = () => { const was = t.d.imgs.length; return [`写真は ${NOTE_IMGS_MAX} 枚までです`, { fixed: (of) => imgsIn(of).length < was, x: was < NOTE_IMGS_MAX }]; };
  if (t.d.imgs.length + fs.length > NOTE_IMGS_MAX) { const [say, more] = full(); hold({ ...where(), why: "limit", say, ...more }); return; }
  noteUploads.add(t);
  addImages(fs, t.d.imgs, refresh, where, { pin: t.k, alive, max: NOTE_IMGS_MAX, full, gone }).finally(() => { noteUploads.delete(t); moveOldNotes(); });
}
let fileTo = null; // 📎 を押した時の積む先 (選んでいる間に返事を切り替えても、押した時の下書きに入る)
document.getElementById("fattach").onclick = (ev) => {
  if (replyMoved(ev)) return;
  fileTo = { n: curName(), d: draftOf(curName()) };
  ffile.click();
};
ffile.onchange = () => { attachNote(fileTo ?? { n: curName(), d: draftOf(curName()) }, [...ffile.files].filter(isMedia)); fileTo = null; ffile.value = ""; };
ffile.oncancel = () => { if (fileTo) fileTo.closed = true; moveOldNotes(); }; // 取り消しの後に選んだ知らせが来ることがある (playwright の Firefox) ので、積む先は残す
document.getElementById("free").addEventListener("drop", (ev) => attachNote({ n: curName(), d: draftOf(curName()) }, droppedImages(ev)));
// 無効なボタンを押してもパネル入力欄の変換を切らない
// クイックボタンは押し始めた時の会話へ送る。押している間に新着で送り先が替わっても、新着の会話へは送らない。その会話が一覧から消えた・同じ端末で別の会話に替わったら送らない
let quickFrom = null; // { b: 押したボタン, on: 左ボタンか指で、押せる時に押し始めたか, to: 押し始めの送り先, session, conv: その会話, top: 押し始めにその端末で一番新しい会話, key・label: 押し始めの下書きの鍵と名前, box: 押し始めのボタンの位置 }
const sameRecipient = (a, b) => a?.session === b?.session && convId(a) === convId(b);
// 同じ端末で会話 ID が付くのは通す。既にあった ID が替わったり消えたりしたら止める
const keepsRecipient = (from, to) => convId(from) ? sameRecipient(from, to) : from?.session === to?.session;
const pressGone = (ev, s) => !!(ev.detail && s) && ![...all, ...sideRows, ...botNotes].some((e) => e.session === s); // 押している間に、その会話が一覧から消えた
const quickRows = (s) => [...all, ...botNotes].filter((x) => x.session === s); // all は新しい順
addEventListener("pointerdown", () => { if (quickFrom) quickFrom.on = false; }, true); // やめた押下の控えで理由を出さない
document.getElementById("cact").addEventListener("pointerdown", (ev) => {
  if (sendingOneColNotes && ev.target.closest(":disabled")) ev.preventDefault();
  const b = ev.target.closest(".q"), to = b && chatTo();
  quickFrom = to ? { b, on: !b.disabled && !ev.button && !ev.ctrlKey, to, session: to.session, conv: convId(to), top: convId(quickRows(to.session)[0]), key: panelDraftKey(to), label: document.getElementById("cto").dataset.chatName?.trim() || to.session, box: b.getBoundingClientRect() } : null; // ◀ で前の会話を表示中なら conv と top が違う
});
addEventListener("touchstart", (ev) => { if (ev.touches.length > 1) quickFrom = null; }, { capture: true, passive: true }); // 指が 2 本以上 (2 本目が #cact の外でも): その押下では送らない
// 押し始めの会話の今の一番新しい行。端末の会話が替わった・押し始めの会話の行が消えた時は、古い行が残っていても無い
const quickRow = (d) => { const rows = quickRows(d.session); return rows.length && convId(rows[0]) === d.top ? rows.find((x) => convId(x) === d.conv) : undefined; };
let lostRow = 0; // まだ見せていない知らせの番号
function quickLost({ to, key, label }) {
  // textStays = スマホ: 送り先が無くなっても、打ちかけの字を欄に残す。前からの控えがあれば、その扱いのまま
  const textStays = isMobileUA && (sentKeep.get(key)?.textStays ?? !sentKeep.has(key));
  keepFail({ to, key, label, reason: "押している間に会話が替わったか終わったので、送りませんでした", number: lostRow = ++noticeNumber, via: "quick", texts: [], textStays });
  renderChat();
  showLostRow();
  document.getElementById("cact").classList.add("tipless"); // 乗せたままのカーソルで出ている説明が、理由の行に被さる
}
for (const t of ["pointerenter", "pointerleave"]) document.getElementById("cact").addEventListener(t, (ev) => ev.currentTarget.classList.remove("tipless")); // enter = 離した時にもう列の外にいた
// 会話が多いと一番下の行が見えないので、そこまで 1 回だけ送る。送信先リストが閉じていれば、開いた時に送る
function showLostRow() {
  if (!lostRow || !cchips.clientHeight) return;
  const row = cchips.querySelector(`.gone-dismiss[data-notice="${lostRow}"]`)?.parentElement;
  lostRow = 0;
  if (row) scrollToRow(row);
}
new ResizeObserver(showLostRow).observe(cchips);
// 選んでいた送り先が消える・アーカイブされると、ボタンが無効になるか、上の知らせの増減でずれて、click が来ない。#cact の外で離しても受け、押し始めの位置と比べる
addEventListener("pointerup", (ev) => {
  const d = quickFrom, row = d && quickRow(d);
  if (!d?.on || (row && !row.archived)) return;
  const { left, right, top, bottom } = d.box, { clientX: x, clientY: y } = ev;
  if (x < left || x > right || y < top || y > bottom) return;
  if (!d.b.disabled && d.b.contains(document.elementFromPoint(x, y))) return; // click が来る
  quickFrom = null;
  quickLost(d);
});
document.getElementById("cact").addEventListener("click", (ev) => {
  const b = ev.target.closest(".q"), d = quickFrom;
  if (!b) return;
  quickFrom = null;
  if (!ev.detail) return sendText(b.dataset.t, false); // 数字キーの qb.click()・Enter は押し始めが無いので、今の送り先のまま
  if (d?.b !== b) return;
  const row = quickRow(d);
  if (!row) return quickLost(d);
  sendText(b.dataset.t, false, chatTo() === d.to ? d.to : row); // 何も替わっていなければ今と同じ物へ
});
// /switch は、打つ直前に端末の今の会話・許可待ち・入力欄の書きかけを確かめてから打つ。打たなかった時は理由を出してプルダウンを今の値に戻す
// ponytail: 端末で直接 /model を打った分は次の返事まで古い表示。上限 = 返事ごとの 1 回の取得で足りる間
// state/keys.json の "models" が Claude のモデル候補をその並びで置き換える (renderKeys)。Codex の pane の行は /now の候補を使う (nowPicks)
const MODELS_DEFAULT = ["fable", "opus", "sonnet", "haiku"];
const PICKS = { model: MODELS_DEFAULT, effort: ["low", "medium", "high", "xhigh", "max"] };
let nowPicks = null;
const nowVal = { model: null, effort: null }; // 候補に無ければ候補の先頭に足す
// スマホで落とすのは [1m] の印と Codex の先頭の gpt- だけ。送る値は元のまま
const pickLabel = (x) => isMobileUA ? x.replace("[1m]", "").replace(/^gpt-/, "") : x;
function fillPick(sel) {
  const c = sel.dataset.cmd, v = nowVal[c], l = (nowPicks ?? PICKS)[c].filter((x) => !v || x === v || x !== pickLabel(v)); // スマホで今の値が opus[1m] の時、同じ字に見える opus を落とす
  sel.replaceChildren(sel.firstElementChild, ...(v && !l.includes(v) ? [v, ...l] : l).map((x) => new Option(pickLabel(x), x)));
  if (isMobileUA) {
    sel.firstElementChild.textContent = c;
    sel.classList.toggle("unselected", !v);
  }
  sel.value = v ?? ""; // 代入は change を出さないので打ち込みは走らない
}
async function switchTo(sel) {
  const from = sel.from;
  let to = chatTo();
  if (from && from.session !== to?.session) to = quickRows(from.session).find((x) => sameRecipient(x, from));
  if (from && !keepsRecipient(from, to)) to = null; // 古い行が残っていても止める
  const c = sel.dataset.cmd, v = sel.value;
  sel.blur(); // 選んだ後もフォーカスが残ると ↑↓ が送り先の切り替えと取り合う
  if (!v || !(to?.terminal || to?.codexPane) || !canOf(to).model || chatBusy || sendingOneColNotes) return fillPick(sel);
  if (to.codexPane ? nowDone !== to.name || !nowPicks : nowPicks) return fillPick(sel); // 行を移った直後で /now がまだの間は、前の行の候補 (Codex → Claude・Claude → Codex・Codex → 別の Codex) を打たない
  chatBusy = "switch";
  const of = panelDraftKey(to), why = "switch", n = ++noticeNumber;
  const fail = (say) => hold({ at: "panel", of, why, say, x: true });
  renderChat();
  try {
    // Codex の pane の行は会話 ID を添える (server が今の pane の会話と照らす)
    const r = await fetch("/switch", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ name: to.name, cmd: c, value: v, liveThread: to.codexPane && to.sid ? to.sid : undefined }) });
    if (!to.codexPane) {
      if (!r.ok) throw new Error((await r.text()) || String(r.status));
      if (chatTo()?.name === to.name) nowVal[c] = v;
    } else if (!r.ok) fail((await r.text()) || String(r.status));
    if (r.ok) release({ at: "panel", of, why, n });
    if (to.codexPane && chatTo()?.name === to.name) { // 待つ間に送り先が変わったら、今の値の答えは捨てる
      if (r.ok) { const j = await r.json(); nowVal.model = j.model; nowVal.effort = j.effort; if (nowPicks && Array.isArray(j.efforts)) nowPicks = { ...nowPicks, effort: j.efforts }; } // model を替えると effort の候補も替わる
      else if (r.status === 502) { nowFor = undefined; loadNow(to); } // 502 = 切り替わったか分からないので取り直す
    }
  } catch (e) { fail(`${c} を切り替えなかった: ${String(e.message ?? e).replace(/ \(.*\)$/, "")}`); } // 末尾の括弧 (/rmp の合図向けの説明) は落とす
  chatBusy = false;
  renderChat();
  document.querySelectorAll("#cact .cpick").forEach(fillPick);
}
document.querySelectorAll("#cact .cpick").forEach((sel) => {
  fillPick(sel);
  // 指の focus は離した後に来るので、開き始めた時点で送り先を控える
  sel.onpointerdown = () => { sel.from = chatTo(); };
  sel.onkeydown = (ev) => { if (ev.key !== "Escape") sel.from = chatTo(); };
  sel.onchange = () => switchTo(sel);
});
// % は Claude Code の下の行の『ctx N%』と同じ基準
// 色は % でなく量で決める (% の割る数は自動の圧縮の線で、人や会話で変わるため)
const CTX_WARN_TOKENS = 300_000, CTX_CRIT_TOKENS = 500_000;
const cctx = document.getElementById("cctx");
const kfmt = (n) => n >= 1e6 ? +(n / 1e6).toFixed(1) + "M" : Math.round(n / 1e3) + "k";
function showCtx(c) {
  const ok = c && c.used >= 0 && c.limit > 0, pct = ok ? c.pct ?? c.used / c.limit * 100 : 0;
  cctx.textContent = ok ? `${kfmt(c.used)} · ${Math.round(pct)}%` : "";
  cctx.title = ok ? `最後の返事の時点の値\n% = 自動の圧縮が始まる線 (${kfmt(c.limit)}) までの割合 (${pct.toFixed(1)}%)\n色 = 量が増えて読み取りが落ちてくる目安 (黄 ${kfmt(CTX_WARN_TOKENS)}〜・赤 ${kfmt(CTX_CRIT_TOKENS)}〜)` : "";
  cctx.className = !ok ? "" : c.used >= CTX_CRIT_TOKENS ? "crit" : c.used >= CTX_WARN_TOKENS ? "warn" : "";
}
let nowFor, nowDone; // /now を読み終わった行の名前
async function loadNow(to) {
  const name = to?.name ?? null;
  if (name === nowFor) return;
  nowFor = name;
  let r = {};
  try { if (name && canOf(to).model) r = await (await fetch("/now?name=" + encodeURIComponent(name))).json(); } catch {}
  if (nowFor !== name) return;
  nowDone = name;
  nowVal.model = r.model || null; nowVal.effort = r.effort || null;
  nowPicks = Array.isArray(r.models) ? { model: r.models, effort: Array.isArray(r.efforts) ? r.efforts : PICKS.effort } : null;
  showCtx(r.ctx);
  document.querySelectorAll("#cact .cpick").forEach(fillPick);
}
// state/keys.json の同じ番号が上書きする ("" で消す。1〜5 も上書きできる)
const KEYS_DEFAULT = { 6: "/compact", 7: "/exit" };
function renderKeys(m) {
  const ms = Array.isArray(m.models) ? m.models.filter((v) => typeof v === "string" && v.trim()) : [];
  PICKS.model = ms.length ? ms : MODELS_DEFAULT; fillPick(document.querySelector('#cact .cpick[data-cmd=model]'));
  const all = { ...KEYS_DEFAULT, ...m }, ok = (k) => typeof all[k] === "string" && all[k];
  const label = (b, k, text) => {
    b.dataset.k = k; b.dataset.t = text; b.title = `${text} を送る (${k})`;
    const sup = Object.assign(document.createElement("sup"), { textContent: k });
    if (!isMobileUA) {
      b.setAttribute("aria-label", b.title);
      b.replaceChildren(Object.assign(document.createElement("span"), { textContent: text }), sup);
    } else b.replaceChildren(text, sup);
  };
  document.querySelectorAll("#cact > .q").forEach((b) => {
    const k = b.dataset.k;
    if (ok(k) && (!isMobileUA || all[k] !== b.dataset.t)) label(b, k, all[k]);
    else if (!isMobileUA && !b.hasAttribute("aria-label")) label(b, k, b.dataset.t);
  });
  const to = chatTo();
  document.getElementById("copt").replaceChildren(...["6", "7", "8", "9", "0"].filter(ok).map((k) => { const b = Object.assign(document.createElement("button"), { className: "q", disabled: csend.disabled || !quickOn(to, all[k], true) }); label(b, k, all[k]); return b; }));
}
const fixedKeys = !isMobileUA && Object.fromEntries([...document.querySelectorAll("#cact > .q")].map(b => [b.dataset.k, b.dataset.t]));
renderKeys({});
fetch("/keys").then(async r => {
  if (!r.ok) return;
  const keys = await r.json();
  renderKeys(keys);
  if (!isMobileUA) (await import("./key-settings.mjs")).setupKeys(keys, fixedKeys, r.headers.get("X-Rmv-Keys") === "config");
}).catch(() => {});
// 取得は送り先 (cwd) が変わった時か 60 秒経過で 1 回
const sug = document.getElementById("sug");
let skillList = [], skillCwd = null, skillAt = 0, sugItems = [], sugI = 0;
async function loadSkills() {
  const to = chatTo();
  if (!to?.terminal || !canOf(to).commands) return;
  const cwd = to.cwd ?? "";
  if (skillCwd === cwd && Date.now() - skillAt < 60000) return;
  skillCwd = cwd; skillAt = Date.now();
  try { skillList = await (await fetch("/skills" + (cwd ? "?cwd=" + encodeURIComponent(cwd) : ""))).json(); } catch { skillList = []; }
  renderSug();
}
function renderSug() {
  const m = ctext.value.match(/^\/(\S*)$/);
  const to = chatTo();
  if (!m || !to?.terminal || !canOf(to).commands) { sugItems = []; sug.hidden = true; return; }
  const q = m[1].toLowerCase();
  let hit = skillList.filter((s) => s.name.toLowerCase().startsWith(q));
  if (!hit.length) hit = skillList.filter((s) => s.name.toLowerCase().includes(q));
  sugItems = hit.slice(0, 12);
  sugI = Math.min(sugI, Math.max(sugItems.length - 1, 0));
  sug.hidden = !sugItems.length;
  sug.innerHTML = sugItems.map((s, i) => `<div data-i="${i}"${i === sugI ? ' class="on"' : ""}><b>${esc(s.name)}</b><span>${esc(s.desc)}</span></div>`).join("");
}
// 選んだ候補は全部が新しい字。送っている途中 (unsent) に、前の字と重なる頭を送った字と数えないよう、一度空になった事を知らせる
const pickSug = (i) => { const v = `/${sugItems[i].name} `; ctext.value = ""; saidAt.delete(draftSession); document.dispatchEvent(new Event("input")); ctext.value = v; sugItems = []; sug.hidden = true; keepChatDraft(); ctext.focus(); };
ctext.addEventListener("input", () => { keepChatDraft(); sugI = 0; loadSkills(); renderSug(); });
ctext.addEventListener("keydown", (ev) => {
  if (ev.key === "Escape" && !ev.isComposing && sug.hidden) { ev.preventDefault(); return ctext.blur(); } // 変換中は変換の取り消し、候補が出ている時は候補を閉じるのが先
  if (sug.hidden || ev.metaKey || ev.ctrlKey) return;
  if (ev.key === "ArrowDown" || ev.key === "ArrowUp") { ev.preventDefault(); sugI = (sugI + (ev.key === "ArrowDown" ? 1 : sugItems.length - 1)) % sugItems.length; renderSug(); }
  else if (ev.key === "Tab" || ev.key === "Enter") { ev.preventDefault(); pickSug(sugI); }
  else if (ev.key === "Escape") { ev.preventDefault(); sugItems = []; sug.hidden = true; }
});
sug.addEventListener("mousedown", (ev) => { const d = ev.target.closest("[data-i]"); if (d) { ev.preventDefault(); pickSug(+d.dataset.i); } });
document.getElementById("chead").onclick = (ev) => {
  if (isMobileUA) {
    const pen = document.getElementById("dpen");
    if (document.body.classList.contains("pen")) {
      penFold = true;
      document.activeElement?.blur();
      refresh();
      rmvScreen({ type: "composer", open: true });
      renderDockDestination();
      return;
    }
    if (pen.ariaExpanded === "true") {
      pen.ariaExpanded = "false";
      pen.ariaLabel = pen.title = "まとめ送信枠を開く";
      if (!document.body.classList.contains("chat-closed")) return;
    }
    rmvScreen({ type: "composer" });
    renderDockDestination();
    return;
  }
  rmvScreen({ type: "chead", toggle: !!ev.target.closest("#ctoggle") });
};
// 送信を押してもパネル入力欄の焦点を外さない (外れるとキーボードが引っ込み、クイックボタンが戻って並びが動く)
if (isMobileUA) csend.addEventListener("mousedown", (ev) => ev.preventDefault());

