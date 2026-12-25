"use strict";
// 履歴: list[0] が最新。following = 最新を見ている間は新着で自動的に差し替える。
// all = /history の全件 (サイドバーのため常に絞らずに取る)、list = そのうち選択中プロジェクト (?repo=) かつセッション (?s=) の分。
// ← → と追従は list の中だけで動く。
let sideRows = [], all = [], list = [], idx = 0, following = true, shownName = null, shownAsk, showRequest = 0;
let botPerms = [];
// Bot の完了・判断待ちの知らせ (name が botitem-)。all に混ぜず、行を押した時だけ本文に出す。開いている分は稼働リストから消えても持っておく (読んでいる途中で本文が消えない)
let botNotes = [], noteMore = false, noteBack = { sess: "", name: null, follow: true, why: "", at: "" }; // noteBack = もう一度押した時に戻る表示 (name は前の返事を見ていた時と、書きかけの赤ペンがある時だけ)。at = 開いた時に本文に出ていた返事の session
const noteSession = (s) => s.startsWith("botitem-");
// 出す知らせ: 頼んだ会話 (notice.session) が開いている会話のもの + 頼んだ会話の分からないもの (閉じた・印なし・未確定 = null) + 今開いている知らせ。
// 開いている会話 = 本文に出している返事の session (送り先の固定とは別。固定先の行を見ている会話に出さない)。知らせを開いている間は開いた時の控え (noteBack.at)
// 行・右パネルの未読の印・スマホの待ちの数は全部これで数える。scope・chatTo・openNote は元の botNotes のまま (開いた本文を消さない)
const shownNotes = () => {
  const at = noteSession(SESS) ? noteBack.at : list[idx]?.session ?? "";
  return botNotes.filter((e) => !e.notice.session || e.notice.session === at || e.session === SESS);
};
const params = new URLSearchParams(location.search);
let SESS = params.get("s") || ""; // "" = 最新 (最後に返事したセッションを追う)
let REPO = params.get("repo") || ""; // "" = すべて
// モード: "" = 本体の返事だけ / "bots" = 窓口役でない Bot の返事だけ / "agents" = subagent と作業役の端末の返事だけ。混ぜない (2026-09-29 user)。
// inRepo で落とす = 稼働リスト・← →・追従・chip・送信先リスト・サイドバーがモードの entry だけを見る。?mode=bots / ?mode=agents に残す (localStorage には持たない = 開けば main)
let MODE = ["bots", "agents"].includes(params.get("mode")) ? params.get("mode") : ""; // 知らない値はメイン
const inMode = (e) => (!e.agent ? "" : e.bot ? "bots" : "agents") === MODE; // 窓口役でない Bot には server が bot と agent の両方を付ける
const isMainBot = (e) => !!e?.bot && !e.agent; // 窓口役の Bot (RMV_MAIN_BOTS)。窓口役でない Bot には server が agent を付けて「Bot」サイドバータブに出す
// 行の能力 (server が /history の各行に付ける can、docs/dev-notes.md)。can の無い行は今までの種類の判定から作る: merge の直後は新しい index.html を古い server が配る間がある
const canOf = (e) => e.can ?? { send: !!(e.terminal || e.codex), keys: !e.codex, images: !e.codex, media: !e.codex, model: !e.codex && !e.bot, commands: !e.codex && !e.bot, alive: !e.codex && !e.bot };
// 窓口役の Bot は会話がいくつあっても Bot ごとに 1 個 (一番新しい会話) だけ出す。es は新しい順
const mainBots = (es) => es.filter((e, i) => isMainBot(e) && es.findIndex((x) => isMainBot(x) && x.bot === e.bot) === i);
// 一覧に字のまま出す返事の頭。返事は段落の番号を『1\. 』と書く決まりなので、番号の逆スラッシュだけを外す (ほかの逆スラッシュは残す。2026-12-12 user「1-A 直す」)
function listExcerpt(text) {
  return headText(text).replace(/(?:^\s*|\s+)(?:\x60{3,}|~{3,})\s*mermaid\b.*/i, "").trimEnd();
}
const headText = (head) => (head ?? "").replace(/(^|\s)(\d+)\\\.(?=\s|$)/g, "$1$2.");
const agentTag = (e) => (e?.bot ? `${e.agent ? "🤖 " : ""}${e.bot}: ` : e?.agent ? ((t) => t === "worker" ? "Agent: " : `🤖 ${t || "agent"}: `)(String(e.agent.type ?? "").split(":").pop()) : e?.codex ? "Codex: " : e?.agy || e?.paneOnly ? `${e.peer}: ` : ""); // "claude-code-harness:worker" / Orca の作業役 → "Agent: "、他の種類は "🤖 Explore: " のまま
// 開始時のパスが不明なら、今までの repo と cwd。片付けた worktree も元の親で探せる。
const folderName = path => path?.split("/").filter(Boolean).pop();
function folderOf(e) {
  const path = e.startCwd || e.cwd;
  const parentPath = WT_RE.exec(path)?.[1];
  return { name: folderName(e.startCwd) || e.repo, path, parent: folderName(parentPath), parentPath };
}
function matchesRepo(e) {
  const key = REPO.toLowerCase();
  const f = folderOf(e);
  return f.name.toLowerCase() === key || f.parent?.toLowerCase() === key;
}
// bots = 窓口役の Bot は repo で絞っても通す (Botチップ・送信先リストと、Bot の会話を選んでいる時の表示。『許可待ち』の行と同じく絞り込みに関係なく出す。『最新』の追従には混ぜない)
const inRepo = (es, bots = false) => es.filter((e) => inMode(e) && (!REPO || (bots && isMainBot(e)) || matchesRepo(e)));
// repo 名 → 決定的な色 (文字列 hash → hue)。照合と同じく大文字小文字は無視
const repoColor = (r) => { let h = 0; for (const c of String(r ?? "").toLowerCase()) h = (h * 31 + c.codePointAt(0)) >>> 0; return `hsl(${h % 360} 55% 55%)`; };
const rcDot = '<i class="rc">●</i>';
const inSess = (es) => (SESS ? es.filter((e) => e.session === SESS) : es);
const codexPaneSession = (s) => /^(codex|agent)-pane-/.test(s); // 記録の無い pane の行 (Codex の pane・agy などの状態だけの行 paneOnly)
const archiveVisible = (e) => !e.archived || showDead;
const scope = () => {
  if (noteSession(SESS)) return botNotes.filter((e) => e.session === SESS);
  const entries = inRepo(all, !!SESS).filter((e) => archiveVisible(e) || (isMobileUA && e.session === SESS));
  const pane = entries.find((e) => e.codexPane && e.session === SESS);
  if (pane?.sid) {
    const replies = all.filter((e) => e.codex && !e.codexPane && e.sid === pane.sid && archiveVisible(e));
    if (replies.length) return replies.map((e) => ({ ...e, livePane: pane.name }));
  }
  return inSess(entries).filter((e) => SESS || (!e.codexPane && !e.paneOnly && !e.mainbotSlot));
};
let urlNow = location.href; // 最新の URL。スマホの戻るで着いた古い印 (下の backSync) にも置き直す
const setParam = (k, v) => { const u = new URL(location.href); if (v) u.searchParams.set(k, v); else u.searchParams.delete(k); history.replaceState(history.state, "", u); urlNow = u.href; };
function renderBar() {
  document.getElementById("pos").textContent = list.length ? `${list.length - idx} / ${list.length}` : "";
  document.getElementById("prev").disabled = idx >= list.length - 1;
  document.getElementById("next").disabled = idx <= 0;
}
// 同じ名前のまま中身が替わる依頼の行を見分ける。スマホは同じ会話の次の依頼でも開き直す (前の依頼の行メモを持ち越さない)
const askOf = (e) => isMobileUA && e.name.startsWith("asking-") ? rowAt(e) : e.askSid;
async function showIdx(i) {
  idx = Math.max(0, Math.min(i, list.length - 1));
  following = idx === 0;
  const e = list[idx];
  renderBar();
  if (e && e.name === cur?.name) renderPrompt(e);
  const samePaneBody = cur?.replyTurn === e?.replyTurn && (!!e?.replyTurn || cur?.status === e?.status);
  if (!e || (e.name === shownName && askOf(e) === shownAsk
      && e.livePane === cur?.livePane && (!(e.codexPane || e.paneOnly) || samePaneBody))) return;
  const request = ++showRequest;
  shownName = e.name; shownAsk = askOf(e);
  renderChat();
  if (cur?.codex) renderTray();
  let md;
  try {
    const reply = await fetch(`/history/${encodeURIComponent(e.name)}`, { cache: "no-store" });
    if (!reply.ok && !e.codexPane && !e.paneOnly) throw new Error(`history: ${reply.status}`);
    md = await reply.text();
    // スマホ: 一覧を取った後に依頼が替わっていたら出さない (前の依頼の行メモが新しい本文に付く)。次の poll が新しい一覧で出し直す
    if (isMobileUA && e.asking && e.name.startsWith("asking-") && (md.match(/^\(返事待ち\)\n\n(.*)$/s)?.[1] ?? "") !== e.asking.prompt) throw new Error("依頼が替わりました");
  } catch (err) {
    if (request === showRequest && shownName === e.name) { shownName = null; renderChat(); if (cur?.codex) renderTray(); }
    throw err;
  }
  if (request === showRequest && shownName === e.name) await show(md, e);
}
// #dbg 付きの時だけ: ← → の後 24 コマの高さの値を state/dbg.jsonl へ送る (スマホのちらつきを実機で捕まえる。直し方 2 回が当て推量で外れた、2026-11-15)
function traceSwitch() {
  if (!location.hash.includes("dbg")) return;
  const rows = [], t0 = performance.now(), vv = window.visualViewport, r = Math.round, chat = document.getElementById("chat"), reply = document.getElementById("reply");
  const tick = () => {
    const c = chat.getBoundingClientRect();
    rows.push([r(performance.now() - t0), r(document.body.getBoundingClientRect().height), parseInt(document.documentElement.style.getPropertyValue("--vvh")) || 0, r(c.top), r(c.bottom), vv ? r(vv.height) : 0, vv ? +vv.scale.toFixed(2) : 0, vv ? r(vv.offsetTop) : 0, innerHeight, r(mainEl.scrollTop), r(reply.getBoundingClientRect().height)]);
    if (rows.length < 24) return requestAnimationFrame(tick);
    fetch("/dbg", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ trace: "switch", cols: "t bodyH vvh chatT chatB vvH scale vvTop innerH scroll replyH", rows }) }).catch(() => {});
  };
  requestAnimationFrame(tick);
}
const older = () => { cancelFolderClick(); traceSwitch(); return showIdx(idx + 1); };
const newer = () => { cancelFolderClick(); traceSwitch(); return showIdx(idx - 1); };
// 読み上げ: 描画済み本文から、コード・表・図・画像・ボタン等の UI 部品を除いた文字だけを読む。もう一度押すと止まる。
// 声は server の /speak (Gemini TTS)。1 つ目のチャンクで失敗したら (キー無し等) ブラウザ内蔵の speechSynthesis で全文を読む
const speakBtn = document.getElementById("speak");
// 再生速度 (声の高さは変えない) は 🔊 の隣の select。選んだ値を localStorage "rmx.ttsRate" に覚える
const rateSel = document.getElementById("rate");
rateSel.value = getPref("ttsRate") ?? "2";
if (!rateSel.value) rateSel.value = "2"; // 覚えた値が選択肢に無い時
const ttsRate = () => +rateSel.value;
rateSel.onchange = () => {
  setPref("ttsRate", rateSel.value);
  rateSel.blur();
  if (speaking?.audio) speaking.audio.playbackRate = ttsRate(); // 鳴っている Gemini の声にもすぐ効かせる (内蔵の声は次の読み上げから)
};
let speaking = null; // 読み上げ中の 1 回分: Gemini = { ctl: AbortController, audio } / 予備 = SpeechSynthesisUtterance
let paused = false, onResume = null; // 一時停止中か / 一時停止中に Gemini の次チャンクが再開を待つ resolve
const resumed = () => paused && new Promise((r) => (onResume = r));
// 見える印は look-new.css が data-state で描く。字は画面では隠れ、声で読む道具には残る
const SPEAK_TEXT = { loading: "⏳", playing: "⏸", paused: "▶" };
function showSpeak(state) {
  speakBtn.textContent = SPEAK_TEXT[state] ?? "🔊";
  if (state) speakBtn.dataset.state = state;
  else delete speakBtn.dataset.state;
}
function stopSpeak() {
  if (!speaking) return;
  const s = speaking;
  speaking = null; // 止めた後に届く onend / onerror / fetch の結果は、speaking が変わっているので無視される
  if (s.ctl) { s.ctl.abort(); s.audio?.pause(); }
  else { speechSynthesis.cancel(); if (paused) speechSynthesis.resume(); } // pause のまま cancel すると次の speak も止まったままになるので解く
  paused = false; onResume?.(); onResume = null; // 再開待ちの loop を起こして抜けさせる
  showSpeak();
}
// Shift+R = 一時停止 / 再開 (読み上げ中だけ)。Gemini は鳴っている Audio を止め、次のチャンクは再開まで鳴らさない
function togglePause() {
  if (!speaking) return;
  paused = !paused;
  const a = speaking.audio;
  if (!speaking.ctl) paused ? speechSynthesis.pause() : speechSynthesis.resume();
  else if (paused) a?.pause();
  else a?.play().catch(() => {});
  if (!paused) { onResume?.(); onResume = null; }
  showSpeak(paused ? "paused" : speaking.ctl && !a ? "loading" : "playing");
}
// 声の選び方: Kyoko (拡張版があればそれ) → Otoya → lang が ja の最初。先頭を取るとおもしろ声 (Eddy / Grandma 等) になる。voices は非同期に揃うので voiceschanged で選び直す
let jaVoice = null;
function pickVoice() {
  const vs = speechSynthesis.getVoices();
  const kyoko = vs.filter((x) => /Kyoko/i.test(x.name));
  jaVoice = kyoko.find((x) => /拡張|Enhanced|Premium|プレミアム/i.test(x.name)) ?? kyoko[0] ?? vs.find((x) => /Otoya/i.test(x.name)) ?? vs.find((x) => /^ja/i.test(x.lang)) ?? null;
}
function readableText() {
  const c = document.getElementById("reply").cloneNode(true);
  c.querySelectorAll("pre, table, svg, img, video, audio, iframe, button:not(.choice), .media, .cp, .pin, .qhd, .pfn").forEach((n) => n.remove()); // .pin = 段の下の行メモ (スマホ 1 列)。.qhd = 比較カードの頭 (『決めること』の写し)、.pfn = 比較カードのファイル名
  c.querySelectorAll(".blk, .ln, .foot, p, li, h1, h2, h3, h4, h5, h6").forEach((n) => n.after("\n")); // textContent は段落を区切らないので、切れ目に改行を入れる
  return c.textContent.replace(/\n\s*/g, "\n").trim();
}
// 最初の短い声をすぐ出し、その間に後ろの声を作れる大きさで句読点・改行ごとに切る。
function speakChunks(text) {
  const caps = [40, 60, 80], units = text.match(/[^\n。！？]*[\n。！？]|[^\n。！？]+/gu) ?? [], out = [];
  let current = "";
  const size = (s) => Array.from(s).length;
  for (const unit of units) {
    let rest = unit;
    while (rest) {
      const cap = caps[out.length] ?? caps.at(-1), room = cap - size(current);
      if (size(rest) <= room) { current += rest; rest = ""; continue; }
      if (current) { out.push(current); current = ""; continue; }
      const chars = Array.from(rest);
      out.push(chars.slice(0, cap).join(""));
      rest = chars.slice(cap).join("");
    }
  }
  if (current) out.push(current);
  return out;
}
async function fetchWav(text, signal) {
  const r = await fetch("/speak", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ text }), signal });
  if (!r.ok) throw new Error(`/speak ${r.status}: ${(await r.text()).slice(0, 200)}`);
  return r.blob();
}
// 1 チャンクを最後まで鳴らす。止めた (abort) 時も resolve して読み上げの loop を抜けさせる
function playWav(blob, s) {
  const url = URL.createObjectURL(blob);
  const a = new Audio(url);
  a.playbackRate = ttsRate();
  a.preservesPitch = true;
  s.audio = a;
  return new Promise((res, rej) => {
    a.onended = res;
    a.onerror = () => rej(new Error("audio error"));
    s.ctl.signal.addEventListener("abort", res);
    a.play().catch((e) => { if (e.name !== "AbortError") rej(e); }); // AbortError = 鳴り始める前に pause された (一時停止)。失敗扱いにしない
  }).finally(() => { URL.revokeObjectURL(url); s.audio = null; }); // 鳴り終えた Audio を残すと、再開の play() が頭から鳴らし直す
}
// 再生中に 2 つ先のチャンクまで同時に取りに行く: 2 倍速だと 1 チャンクの再生時間 ≈ 次の生成時間で、1 つ先だけだと途切れる
async function speakGemini(text) {
  const s = { ctl: new AbortController(), audio: null };
  speaking = s;
  const parts = speakChunks(text), pending = [];
  const get = (j) => {
    if (j < parts.length && !pending[j]) { pending[j] = fetchWav(parts[j], s.ctl.signal); pending[j].catch(() => {}); } // 待つ前に失敗しても unhandled にしない
    return pending[j];
  };
  for (let i = 0; i < parts.length; i++) {
    get(i); get(i + 1); get(i + 2);
    if (!paused) showSpeak("loading");
    try {
      const blob = await pending[i];
      await resumed(); // 一時停止中は次のチャンクを鳴らさない
      if (speaking !== s) return;
      showSpeak("playing");
      await playWav(blob, s);
    } catch (e) {
      if (speaking !== s) return;
      if (i > 0) { console.warn(`Gemini の読み上げが途中で失敗したので止める: ${e.message}`); return stopSpeak(); }
      console.warn(`Gemini の読み上げに失敗したので内蔵の声で読む: ${e.message}`);
      s.ctl.abort();
      await resumed(); // 一時停止中に失敗したら、内蔵の声も再開まで待つ
      if (speaking !== s) return;
      speaking = null;
      return speakLocal(text);
    }
    if (speaking !== s) return;
  }
  stopSpeak();
}
function speakLocal(text) {
  if (!("speechSynthesis" in window)) return stopSpeak();
  const u = new SpeechSynthesisUtterance(text);
  u.lang = "ja-JP";
  u.rate = ttsRate();
  if (jaVoice) u.voice = jaVoice;
  const done = () => { if (speaking === u) stopSpeak(); };
  u.onend = done; u.onerror = done;
  speaking = u;
  showSpeak("playing");
  speechSynthesis.speak(u);
}
function toggleSpeak() {
  if (speaking) return stopSpeak();
  const text = readableText();
  if (!text) return;
  speakGemini(text);
}
// ボタン: 読み上げ中は押すと一時停止 ⏸ / 再開 ▶ (Shift+R と同じ)、長押し (0.6 秒) で止める。止める r キーはそのまま
let holdT = null, held = false;
speakBtn.onpointerdown = () => { held = false; holdT = speaking ? setTimeout(() => { held = true; stopSpeak(); }, 600) : null; };
speakBtn.onpointerup = speakBtn.onpointerleave = speakBtn.onpointercancel = () => clearTimeout(holdT);
speakBtn.oncontextmenu = (ev) => ev.preventDefault(); // 長押しで出るメニューを抑える
speakBtn.onclick = (ev) => {
  if (held) held = false;
  else if (speaking) togglePause();
  else if (!replyChanged(ev)) toggleSpeak();
};
if ("speechSynthesis" in window) { speechSynthesis.addEventListener("voiceschanged", pickVoice); pickVoice(); }
// 控えておいた行が今の並びの何番目か
const placeOf = (row) => {
  const i = list.findIndex((e) => e.name === row.name);
  // 仮の行だけは最初の返事で名前が替わる。
  return i < 0 && row.name.startsWith("asking-") ? list.findIndex((e) => sameRecipient(e, row)) : i;
};
// 控えておいた行き先へ移る。消えていれば動かさない
const stepTo = (destination) => {
  const i = placeOf(destination);
  if (i < 0) return;
  cancelFolderClick();
  traceSwitch();
  return showIdx(i);
};
// 押し始めに見ていた返事から数える。その返事か行き先が消えていれば動かさない
const stepFrom = (n) => (ev) => {
  if (!ev.detail || !replyPress) return n > 0 ? older() : newer();
  const { at, destination } = replyPress;
  if (at && destination && placeOf(at) >= 0) return stepTo(destination);
};
document.getElementById("prev").onclick = stepFrom(1);
document.getElementById("next").onclick = stepFrom(-1);
// スマホ: 本文エリアの上で左右にスワイプ = ◀ / ▶ (指を左へ = ▶ 次、右へ = ◀ 前。全画面の画像送りと同じ向き)。縦スクロール・横スクロールする要素・入力欄・行メモ・まとめ送信枠・拡大中は触らない
let swipe = null;
const swipeSkip = (t) => {
  if (t.closest("input, textarea, button, select, #tray, #margin, #settings, #mmzoom, #chat, #chips, .pin")) return true;
  for (let n = t; n && n !== document.body; n = n.parentElement) if (n.scrollWidth > n.clientWidth && /auto|scroll/.test(getComputedStyle(n).overflowX)) return true;
  return false;
};
document.addEventListener("touchstart", (ev) => {
  const p = ev.touches[0];
  swipe = ev.touches.length === 1 && p.clientX > 24 && p.clientX < innerWidth - 24 && !swipeSkip(ev.target) && !getSelection().toString() && !(visualViewport && visualViewport.scale > 1) ? {
    x: p.clientX, y: p.clientY, t: Date.now(),
    older: list[idx + 1], newer: list[idx - 1],
  } : null;
}, { passive: true });
document.addEventListener("touchend", (ev) => {
  const s = swipe; swipe = null;
  if (!s || ev.touches.length || Date.now() - s.t > 600 || getSelection().toString()) return;
  const p = ev.changedTouches[0], dx = p.clientX - s.x, dy = p.clientY - s.y;
  if (Math.abs(dx) <= 60 || Math.abs(dx) <= Math.abs(dy) * 1.5) return;
  const destination = dx > 0 ? s.older : s.newer;
  if (destination) stepTo(destination);
  else (dx > 0 ? older : newer)(); // 触れた時に隣が無かった向き: 離した時の並びで隣へ移る
}, { passive: true });
// スマホ: 2 本指で広げる / 狭める = 返事の字の大きさ (0.8〜2.5 倍、localStorage "rmx.replyFont" に覚える)。読んでいた位置は全体に対する割合で保つ
let replyFont = 1;
function showReplyFont(value) {
  replyFont = Math.min(2.5, Math.max(0.8, Math.round(value * 100) / 100));
  document.getElementById("reply").style.setProperty("--rf", replyFont);
}
function setReplyFont(value) {
  const at = mainEl.scrollTop / Math.max(1, mainEl.scrollHeight);
  showReplyFont(value);
  mainEl.scrollTop = at * mainEl.scrollHeight;
  setPref("replyFont", replyFont);
  fitPre(); scheduleMargin();
}
if (isMobileUA) {
  let pinch = null, frame = 0;
  showReplyFont(getPref("replyFont") ?? 1);
  const dist = (ev) => Math.hypot(ev.touches[0].clientX - ev.touches[1].clientX, ev.touches[0].clientY - ev.touches[1].clientY);
  document.addEventListener("touchstart", (ev) => {
    if (ev.touches.length !== 2 || ev.target.closest?.("#mmzoom, #settings") || document.documentElement.classList.contains("zoomed")) return;
    swipe = null;
    pinch = { d: dist(ev), rf: replyFont, at: mainEl.scrollTop / Math.max(1, mainEl.scrollHeight) };
  }, { passive: true });
  document.addEventListener("touchmove", (ev) => {
    if (!pinch || ev.touches.length !== 2) return;
    if (ev.cancelable) ev.preventDefault(); // touch-action が効かないブラウザでもページごと拡大させない (Soul で実際に効かなかった、2026-11-15)
    pinch.v = pinch.rf * dist(ev) / pinch.d;
    if (!frame) frame = requestAnimationFrame(() => { frame = 0; if (pinch) showReplyFont(pinch.v); mainEl.scrollTop = pinch ? pinch.at * mainEl.scrollHeight : mainEl.scrollTop; });
  }, { passive: false }); // 拡大を止めるため preventDefault できる形で受ける
  document.addEventListener("touchend", (ev) => {
    if (!pinch || ev.touches.length >= 2) return;
    pinch = null;
    setReplyFont(replyFont);
  }, { passive: true });
}
// 押している物は画面で 1 つだけ覚える。box の中の物を押している間、heldPaint(box, redraw) は true を返すので、描く側は描かずに戻る。離した後に redraw を 1 回呼ぶ。
// 押し下げたボタンが描き直しで消えると、マウスでは click が出ず、指ではその場所へ来た別の物に当たる。
// マウスは離したらすぐ解く。指は click まで待つ (来なければ 400ms)。指で横に送ると pointercancel が来るが、指はまだ置いてあるので touchend / touchcancel まで解かない
let pressed = null, pressTouch = false, pressUp = false, pressFree = 0;
const pressMissed = new Set();
addEventListener("pointerdown", (ev) => {
  clearTimeout(pressFree); // 続けて押した時に、前の解除で外れない
  pressed = ev.target; pressTouch = ev.pointerType === "touch"; pressUp = false;
}, true);
function releasePress(ev) {
  if (!pressed) return;
  if (ev.type === "pointerup") pressUp = true;
  if (ev.type === "click") {
    if (!pressUp) return; // 前の押下の遅れた click
    pressed = null;
  } else if (pressTouch) {
    if (!ev.touches || ev.touches.length) return;
  } else if (ev.type === "pointermove" && ev.buttons) return; // 枠の中で離した時は、外でボタンを押していない動きが来たら解く
  clearTimeout(pressFree);
  pressFree = setTimeout(() => {
    pressed = null;
    const pending = [...pressMissed];
    pressMissed.clear();
    for (const redraw of pending) redraw();
  }, pressTouch && pressed ? 400 : 0);
}
for (const t of ["pointerup", "pointercancel", "click", "contextmenu", "pointermove", "touchend", "touchcancel"]) addEventListener(t, releasePress, true);
function heldPaint(box, redraw) {
  if (!pressed || pressed === box || !box.contains(pressed)) return false;
  pressMissed.add(redraw);
  return true;
}
// 図の全画面: 図の複製を画面いっぱいに置き、viewBox を動かして拡大・移動する (CSS transform より拡大しても線がぼやけない)。
// 表示域と viewBox の縦横比を常に揃えるので preserveAspectRatio="none" で歪まない。
const zoom = document.getElementById("mmzoom");
let vb = null, box = null, drag = null, fitW = 0; // fitW = 全体表示の時の vb.w (これより小さければ拡大中)
const setVB = () => zoom.querySelector("svg")?.setAttribute("viewBox", `${vb.x} ${vb.y} ${vb.w} ${vb.h}`);
function fitZoom() {
  const W = zoom.clientWidth, H = zoom.clientHeight, pad = 1.08;
  const s = Math.max((box.width * pad) / W, (box.height * pad) / H); // 図の単位 / 画面 px
  vb = { w: W * s, h: H * s };
  fitW = vb.w;
  vb.x = box.x + box.width / 2 - vb.w / 2;
  vb.y = box.y + box.height / 2 - vb.h / 2;
  setVB();
}
function openZoom(svg) {
  const c = svg.cloneNode(true); // id も複製のまま: mermaid の <style> と矢印 marker が id 付きで参照するため
  c.removeAttribute("style");
  c.removeAttribute("width");
  c.removeAttribute("height");
  c.setAttribute("preserveAspectRatio", "none");
  c.querySelectorAll(".mmzoom").forEach((b) => b.remove());
  zoom.querySelector("svg")?.remove();
  zoom.prepend(c);
  box = svg.viewBox.baseVal;
  zoom.hidden = false;
  fitZoom();
  zbarUpdate();
}
// 画像 (png 等) は <svg><image> に包んで同じ全画面に載せる (viewBox の拡大・移動をそのまま使う)
function zoomImage(im) {
  const w = im.naturalWidth, h = im.naturalHeight;
  if (!w || !h) return;
  const ns = "http://www.w3.org/2000/svg";
  const s = document.createElementNS(ns, "svg");
  s.setAttribute("viewBox", `0 0 ${w} ${h}`);
  const i = document.createElementNS(ns, "image");
  i.setAttribute("href", im.src); i.setAttribute("width", w); i.setAttribute("height", h);
  s.append(i);
  openZoom(s);
}
// 画像ギャラリー (右下) と返事の本文の画像は ← → で前後の画像へ送る (端で止まる、回らない。2026-09-30 user)。画像ギャラリーの img は loading=lazy で
// 未読込のことがあるので、src から読み直してから開く
let zoomSet = null, zoomAt = 0;
function zoomGallery(i) {
  if (i < 0 || i >= zoomSet.length) return; // 端では何もしない
  zoomAt = i;
  zbarUpdate();
  if (zoomSet[zoomAt].tagName !== "IMG") return openZoom(zoomSet[zoomAt]); // mermaid 図
  const im = new Image();
  im.onload = () => zoomSet && zoomImage(im); // 読み込みの間に閉じた (× ・戻る) なら開き直さない
  im.src = zoomSet[zoomAt].dataset.full || zoomSet[zoomAt].src; // 画像ギャラリーの img は縮小版なので原寸 (data-full) を開く
}
const closeZoom = () => { zoom.hidden = true; zoom.querySelector("svg")?.remove(); zoomSet = null; };
// スマホ用の ◀ ✕ ▶: ◀ ▶ は画像ギャラリー (zoomSet) の時だけ、端では薄くして押せなくする
const zbar = document.getElementById("zbar");
const zbarUpdate = () => {
  zbar.classList.toggle("solo", !zoomSet);
  zbar.querySelector(".zp").disabled = !zoomSet || zoomAt <= 0;
  zbar.querySelector(".zn").disabled = !zoomSet || zoomAt >= zoomSet.length - 1;
};
zoom.querySelector(".zx").onclick = zbar.querySelector(".zc").onclick = closeZoom;
zbar.querySelector(".zp").onclick = () => zoomGallery(zoomAt - 1);
zbar.querySelector(".zn").onclick = () => zoomGallery(zoomAt + 1);
// 点 (px) を動かさずに k 倍する (k > 1 で拡大)。ホイールとピンチで共用
function zoomBy(k, clientX, clientY) {
  const r = zoom.getBoundingClientRect();
  const px = (clientX - r.left) / r.width, py = (clientY - r.top) / r.height; // 点の位置 (0..1)
  const cx = vb.x + px * vb.w, cy = vb.y + py * vb.h;
  vb.w /= k; vb.h /= k;
  vb.x = cx - px * vb.w; vb.y = cy - py * vb.h;
  setVB();
}
zoom.addEventListener("wheel", (ev) => {
  ev.preventDefault(); // trackpad のピンチは ctrl+wheel として届く
  if (ev.ctrlKey) return zoomBy(Math.exp(-ev.deltaY * 0.01), ev.clientX, ev.clientY);
  // 2 本指スクロール (上下左右) = 移動 (2026-10-18 user)。マウスのホイールも上下の移動になる
  const s = vb.w / zoom.clientWidth;
  vb.x += ev.deltaX * s; vb.y += ev.deltaY * s;
  setVB();
}, { passive: false });
// 指・マウスは pointer で扱う: 1 本 = ドラッグ移動、2 本 = ピンチ (間隔の比で拡大縮小、中点の移動で移動)。
// タッチで全体表示のまま 1 本ドラッグ = 左右スワイプで前後の画像 (拡大中は移動のまま)。ダブルタップ = 全体表示
const ptrs = new Map(); // pointerId → {x, y}
let pinch = null, tap = null, lastTap = null; // pinch = 直前の {d, x, y} / tap = スワイプ・タップ判定の始点 / lastTap = 直前のタップ
const zoomed = () => vb.w < fitW * 0.98;
const mid = () => { const [a, b] = [...ptrs.values()]; return { d: Math.hypot(a.x - b.x, a.y - b.y) || 1, x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }; };
zoom.addEventListener("pointerdown", (ev) => {
  if (ev.target.closest("button")) return;
  ptrs.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
  zoom.setPointerCapture(ev.pointerId);
  zoom.classList.add("drag");
  if (ptrs.size === 1) { drag = { x: ev.clientX, y: ev.clientY }; tap = { x: ev.clientX, y: ev.clientY, t: Date.now(), multi: false }; }
  else if (ptrs.size === 2) { drag = null; pinch = mid(); if (tap) tap.multi = true; }
});
zoom.addEventListener("pointermove", (ev) => {
  if (!ptrs.has(ev.pointerId)) return;
  ptrs.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
  if (pinch && ptrs.size === 2) {
    const m = mid(), s = vb.w / zoom.clientWidth;
    vb.x -= (m.x - pinch.x) * s; vb.y -= (m.y - pinch.y) * s; // 中点の移動ぶん動かしてから、中点を支点に拡大
    zoomBy(m.d / pinch.d, m.x, m.y);
    pinch = m;
    return;
  }
  if (!drag) return;
  const dx = ev.clientX - drag.x, dy = ev.clientY - drag.y;
  drag = { x: ev.clientX, y: ev.clientY };
  if (ev.pointerType === "touch" && !zoomed()) return; // 全体表示のタッチは動かさない (スワイプ判定だけ)
  const s = vb.w / zoom.clientWidth;
  vb.x -= dx * s; vb.y -= dy * s;
  setVB();
});
function endPtr(ev) {
  if (!ptrs.delete(ev.pointerId)) return;
  if (ptrs.size === 1) { // 2 本 → 1 本: 残った指でそのままドラッグを続ける (跳ばない)
    const [p] = ptrs.values();
    drag = { x: p.x, y: p.y }; pinch = null;
  }
  if (ptrs.size) return;
  drag = null; pinch = null;
  zoom.classList.remove("drag");
  if (ev.type !== "pointerup" || ev.pointerType !== "touch" || !tap || tap.multi) { tap = null; return; }
  const dx = ev.clientX - tap.x, dy = ev.clientY - tap.y, quick = Date.now() - tap.t < 300;
  tap = null;
  if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(dy) * 1.5 && !zoomed() && zoomSet) return zoomGallery(zoomAt + (dx < 0 ? 1 : -1)); // 左へ払う = 次
  if (Math.hypot(dx, dy) < 12 && quick) { // ダブルタップ = 全体表示 (touch-action: none だと dblclick が来ないことがある)
    if (lastTap && Date.now() - lastTap.t < 350 && Math.hypot(ev.clientX - lastTap.x, ev.clientY - lastTap.y) < 40) { lastTap = null; fitZoom(); }
    else lastTap = { x: ev.clientX, y: ev.clientY, t: Date.now() };
  }
}
zoom.addEventListener("pointerup", endPtr);
zoom.addEventListener("pointercancel", endPtr);
zoom.addEventListener("dblclick", (ev) => { if (!ev.target.closest("button")) fitZoom(); });
addEventListener("resize", () => { if (!zoom.hidden) fitZoom(); }); // 縦横比が変わるので合わせ直す

// 送り先 (= 会話) を移る ↑↓ か。下のキーの聞き手と、ui/redpen.js の『戻った後に操作した』の見分けで使う
const moveKey = (ev) => (ev.key === "ArrowUp" || ev.key === "ArrowDown") && !(ev.altKey || ev.ctrlKey || ev.metaKey || ev.shiftKey) && sug.hidden && (ev.target === ctext ? !ctext.value : !ev.target.closest?.("input, textarea, [contenteditable]"));
// ← = 前 (古い) / → = 次 (新しい)。修飾キー無しだけ拾い、赤メモ・全体メモ欄にいる間は拾わない。全画面の図を開いている間は Esc で閉じるだけ。
document.addEventListener("keydown", (ev) => {
  if (document.getElementById("settings")?.open) return; // 見本を描き直して焦点が外れた時も送らない
  if (!zoom.hidden) {
    if (ev.key === "Escape") closeZoom();
    else if (zoomSet && (ev.key === "ArrowLeft" || ev.key === "ArrowRight")) { ev.preventDefault(); zoomGallery(zoomAt + (ev.key === "ArrowLeft" ? -1 : 1)); }
    else if (ev.key.startsWith("Arrow")) ev.preventDefault();
    return;
  }
  if (ev.target.closest?.("select")) return;
  if (ev.ctrlKey && !ev.metaKey && !ev.altKey && /^[-=+;^0]$/.test(ev.key)) { ev.preventDefault(); return setPageZoom(ev.key === "0" ? 1 : (+document.documentElement.style.zoom || 1) + (ev.key === "-" ? -0.1 : 0.1)); } // Ctrl + / - / 0 = 拡大 / 縮小 / 戻す (JIS の ; ^ も +。Cmd +/- はブラウザの拡大のまま)
  if (ev.code === "KeyN" && ev.ctrlKey && !ev.metaKey && !ev.altKey && !ev.shiftKey) { ev.preventDefault(); return newpop.hidden ? openNew().then(() => newpop.querySelector(".it")?.focus({ focusVisible: true })) : closeNew(); } // Ctrl+N = 新規セッションの一覧を開く / 閉じる (入力欄の中でも。Cmd+N はブラウザ・Orca の新規ウィンドウ、Option+N は ˜ の入力なので空いている Ctrl に置いた)。focusVisible = 直前にマウスで押していても、最初の行にブラウザ既定の枠を出す
  if (!newpop.hidden && (ev.key === "ArrowUp" || ev.key === "ArrowDown")) { ev.preventDefault(); const its = [...newpop.querySelectorAll(".it")], i = its.indexOf(document.activeElement); return its.at(i < 0 && ev.key === "ArrowUp" ? -1 : (i + (ev.key === "ArrowDown" ? 1 : -1)) % its.length)?.focus(); } // 一覧が開いている間の ↑↓ = 行の移動 (Enter で起動、Esc で閉じる)
  if (ev.key === "Enter" && ev.shiftKey && (ev.metaKey || ev.ctrlKey)) { if (ev.isComposing) return; ev.preventDefault(); if (!ev.repeat) sideKey(ev.target); return; } // ⇧⌘Enter = 行メモのサイドボタンを押す (ui/redpen.js の sideKey)。何も送らない欄の中でも ⌘Enter の送信へは流さない (送信は ⌘Enter だけ)。押しっぱなしで次の行メモを送らない
  if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey) && !ev.isComposing) { ev.preventDefault(); if (ev.target !== ctext && (ev.repeat || sideHold())) return; return document.getElementById(ev.target === ctext ? "csend" : "send").click(); } // Cmd+Enter = 送信 (入力欄の中でも。パネル入力欄にいる時はパネル入力欄の送信)。サイドチャットの『送信』のボタンの直後・『Hand off Main』が送れなかった後・『＋』でサイドチャットを開いた後・赤メモを書いてサイドボタン (💬) を押した後は 1 回止める (sideHold)。押しっぱなしは『もう一度』に数えない
  if (ev.code === "KeyR" && ev.shiftKey && !ev.altKey && !ev.ctrlKey && !ev.metaKey && !ev.target.closest?.("input, textarea, [contenteditable]")) return togglePause(); // Shift+R = 読み上げの一時停止 / 再開 (下の修飾キー除けより前で拾う。ev.key だと Caps Lock ON で "r" になるので物理キーで見る)
  if (ev.altKey || ev.ctrlKey || ev.metaKey || ev.shiftKey) return;
  const qb = /^[0-9]$/.test(ev.key) && document.querySelector(`#cact .q[data-k="${ev.key}"]`);
  if (qb && !qb.disabled && !ev.target.closest?.("input, textarea, [contenteditable]") && sug.hidden) { ev.preventDefault(); return qb.click(); } // 数字 1〜0 = クイックボタン (欄の外だけ。空のパネル入力欄でも拾うと「3」を打とうとして A が送られた、2026-09-30)
  // ↑↓ = 送り先 chip (= 端末) を上下に移る。欄の外、または空のパネル入力欄で (skill 候補が出ている時は候補の移動が先)
  if (moveKey(ev)) {
    const cs = [...cchips.querySelectorAll(".chip")];
    let i = cs.findIndex((c) => c.classList.contains("on"));
    if (i < 0) { // どの行も選んでいない: 本文の会話の行から数える。Codex の返事は pane の行にまとまっている事がある
      const body = list[idx], row = joinedPanes().folded(body) ? all.find((e) => e.codexPane && e.sid === body.sid) : body;
      i = cs.findIndex((c) => c.dataset.s === row?.session);
    }
    const n = cs[i + (ev.key === "ArrowDown" ? 1 : -1)];
    if (n) { ev.preventDefault(); n.click(); }
    return;
  }
  if (ev.target.closest?.("input, textarea, [contenteditable]")) return;
  // g = 画像ギャラリーの一番新しい絵か図を全画面で開く (カードを押したのと同じ。画像ギャラリーは新しい順で、PDF は a.mt なので入らない)。y と同じく物理キーで見る
  if (ev.code === "KeyG") { const t = cmedia.querySelector("button.mt"); if (t) { ev.preventDefault(); t.click(); } return; }
  // y =状態行の「許可」を押す。送り先の端末の分を優先し、無ければ許可待ちが 1 つだけの時に限る (どの端末か決まらない時は押さない)。
  // ev.code で見る: 日本語入力が on だと ev.key が "Process" になる
  if (ev.code === "KeyY") {
    if (chatTo()?.codexPane || chatTo()?.paneOnly || codexPaneSession(SESS) || noteSession(SESS)) return; // 知らせへの答えのつもりの y で、別の会話を許可しない
    // 作業役の許可待ちを選んだ y で、許可待ちが 1 つだけの別の端末を許可しない (作業役は Orca で押す。item 276)。
    // 送り先を固定していない時の chatTo() は開いた時の行 (perm が古い) なので、今の一覧をその session で引き直して見る
    const toS = chatTo()?.session;
    if (toS && [...all, ...sideRows].some((e) => e.session === toS && (e.perm?.orca || e.perm?.ask))) return; // Rex の質問の行も同じ (回答ボタンは y で押さない)
    const bs = [...tstat.querySelectorAll("[data-approve]:not(:disabled)")];
    const b = bs.find((x) => x.dataset.approve === chatTo()?.session) ?? (bs.length === 1 ? bs[0] : null);
    if (b) { ev.preventDefault(); b.click(); }
    return;
  }
  if (ev.key === "r" && !speakBtn.hidden) return toggleSpeak(); // r = 読み上げ (他のキーと重ならない)
  // Esc (欄の外) = 1 回ごとに新しい行メモから外す。ひとことが書いてある行メモに当たったら止める (打った文字は消さない)
  if (ev.key === "Escape") return dropPin();
  if (ev.key === "ArrowLeft") { ev.preventDefault(); older(); }
  else if (ev.key === "ArrowRight") { ev.preventDefault(); newer(); }
});

