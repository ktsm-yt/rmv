"use strict";
// セッション chip: 選択中プロジェクトの all (新しい順) で各セッションが最初に現れた entry = そのセッションの最新返事。並びも新しい順。
// 同じ repo のセッションが 2 つ以上なら HH:MM を添えて見分ける。
let chipsHtml = null;
const chipBtn = (key, on, label, title, raw = false, repo = null, cls = "") => `<button class="chip${cls}${on ? " on" : ""}" data-s="${esc(key)}" aria-pressed="${on}" title="${esc(title)}"${repo === null ? "" : ` style="--rc:${repoColor(repo)}"`}>${raw ? label : esc(label)}</button>`;
function renderChips() {
  const seen = new Map();
  for (const e of inRepo(all, true)) if (e.session && !seen.has(e.session)) seen.set(e.session, e);
  const ss = [...seen.values()];
  const perRepo = new Map();
  const own = (e) => (e.label ? `${e.label} · ` : "") + (e.repo || "?"); // herdr の pane 名があれば先に付ける (同じ repo の会話を名前で見分ける)
  for (const e of ss) perRepo.set(own(e), (perRepo.get(own(e)) ?? 0) + 1);
  const chip = (key, label, title) => chipBtn(key, key === SESS, label, title);
  const base = (e) => e.codexPane ? `Codex · ${e.label}` : e.paneOnly ? `${e.peer} · ${e.label}` : own(e) + (perRepo.get(own(e)) > 1 && e.ts ? ` ${hhmm(new Date(e.ts))}` : "");
  const dup = new Map();
  for (const e of ss) dup.set(base(e), (dup.get(base(e)) ?? 0) + 1);
  const label = (e, text = base(e)) => text + (dup.get(base(e)) > 1 ? ` ·${e.session.slice(-4)}` : ""); // 同じ分に返事した同 repo 同士は鍵の末尾で見分ける
  chipLabels = new Map(ss.map((e) => [e.session, label(e)]));
  // 送り先の見出しでは、同名の会話を区別する末尾の印を残し、時刻だけ別に出す。
  if (newPcComposer) {
    chatNames = new Map(ss.map(e => [e.session, label(e, own(e))]));
  }
  chipEntries = seen;
  renderChat();
  // 既定は live なセッションだけ (終了したものは #pdead で出す)。選択中は live でなくても出す (消えると迷子)
  const shown = ss.filter((e) => !isMainBot(e) && archiveVisible(e) && (e.live || !canOf(e).alive || showDead || e.session === SESS)); // Bot や終了扱いになっていない Codex の返事は live でなくても出す
  const note = noteSession(SESS) && botNotes.find((e) => e.session === SESS);
  // Botチップは『最新』のすぐ隣に Bot ごとに 1 個。押すと一番新しい会話を開く (選んだ後に次の会話が来たら光が外れ、もう一度押すとそちらへ移る)
  const bots = mainBots(ss).map((e) => chipBtn(e.session, e.session === SESS, `🤖 ${esc(e.bot)} Bot${e.ts ? ` <time>${esc(hhmm(new Date(e.ts)))}</time>` : ""}`, `${e.bot} の一番新しい返事を開く`, true, null, " mbot")).join("");
  let html = ss.length || SESS ? chip("", "最新", "最後に返事したセッションを追う") + bots + shown.map((e) => chipBtn(e.session, e.session === SESS, rcDot + esc(label(e)), `${e.repo} / ${e.session}`, true, e.repo)).join("") : "";
  if (SESS && !seen.has(SESS)) html += chip(SESS, note ? `${note.bot} item ${note.notice.number}` : "選択中 (返事なし)", SESS); // 履歴から消えたセッションを URL で指している
  if (html === chipsHtml) return; // 毎 poll 描き直すと横スクロール位置が飛ぶ
  chipsHtml = html;
  const box = document.getElementById("chips");
  box.innerHTML = html;
  // 選択中の chip が見えるよう会話チップの並びだけを横に動かす。scrollIntoView は本文 (main) まで縦に動かし、新着で chip が描き直されるたびに読んでいた位置が上へ飛んだ (2026-10-18 user)
  const on = box.querySelector(".on")?.getBoundingClientRect(), bb = box.getBoundingClientRect();
  if (on) box.scrollLeft += Math.min(0, on.left - bb.left) || Math.max(0, on.right - bb.right);
}
document.getElementById("chips").addEventListener("click", async (ev) => {
  const b = ev.target.closest("[data-s]");
  if (!b) return;
  if (!b.dataset.s) return pickChip(""); // 『最新』は送り先の固定も外す (『追従』の行を無くした代わり、rmv-crd)。会話チップは固定を変えない
  SESS = b.dataset.s;
  setParam("s", SESS);
  await reselect();
});
// chip / プロジェクトを選び直した後: 選択範囲の最新へ (name があればその返事へ)。以後その範囲の新着だけ追う
async function reselect(name) {
  renderChips();
  renderProjects();
  list = scope();
  if (!list.length) { idx = 0; shownName = null; renderBar(); await show("", null); return; }
  await showIdx(Math.max(0, name ? list.findIndex((e) => e.name === name) : 0));
}

// サイドバー: all を repo ごとにまとめ、最後に返事した順に 1 行ずつ。先頭の「メイン」= 本体の返事を repo で絞らない。
// 未読 = そのプロジェクトを最後に選んで見た時より新しい返事がある。lastSeen (repo 小文字 → ts ms) を localStorage "rmx.seen" に持つ。
const tsOf = (e) => Date.parse(e?.ts ?? "") || 0;
let lastSeen = null;
try { lastSeen = JSON.parse(localStorage.getItem("rmx.seen")); } catch {}
const saveSeen = () => { try { localStorage.setItem("rmx.seen", JSON.stringify(lastSeen)); } catch {} };
const renderFilter = () => { document.getElementById("filter").innerHTML = REPO ? `[<span class="lbl">repo: </span>${esc(REPO)}]` : ""; };
let projHtml = null;
// 終了した repo (live な entry が 1 つも無い = 端末が全部閉じた) は既定で隠す。liveState = /history の x-rmv-live (ok 以外 = 判定不能なので全部出す)
let liveState = null, showDead = getPref("projDead") === "show";
// 並び順トグル: 送信先リストを herdr の pane の位置の順で固定するか (端末ごと。既定は今の新しい順)。保存の字が pane の時だけ固定、知らない字・読めない時は新しい順。
// 保存に失敗してもこの画面では押した方の並びにする (再読み込みで新しい順に戻る。showDead と同じ)
let paneOrder = getPref("chipOrder") === "pane";
// 新しい見た目の PC だけ。名前でまとめ、＋には一覧にある一意なパスが要る。
const FOLDER_CLICK_MS = 300;
let pendingFolder, treePaths = new Set(), loadingPaths = false, nextPaths = 0;
let collapsed = new Set();
try { collapsed = new Set(JSON.parse(getPref("collapsedFolders"))); } catch {}

async function refreshPaths() {
  if (loadingPaths || !syncProjectTabs || document.body.classList.contains("proj-closed")) return;
  loadingPaths = true;
  nextPaths = Date.now() + 60_000; // server の一覧の保存時間と同じ
  try {
    const r = await fetch("/worktrees", { cache: "no-store" });
    treePaths = new Set(r.ok ? await r.json() : []);
  } catch { treePaths.clear(); }
  finally { loadingPaths = false; }
  if (syncProjectTabs) renderProjects();
}

function projectTree() {
  const roots = new Map(), sessions = new Map(), dots = new Set();
  const sel = REPO.toLowerCase(), first = !lastSeen;
  lastSeen ??= {};
  const read = new Map(), unseen = new Set();
  const group = (map, name, path) => {
    const key = name.toLowerCase();
    if (!map.has(key)) map.set(key, { name, key, paths: new Set(), kids: new Map(), rows: [], states: new Set() });
    const g = map.get(key);
    if (path) g.paths.add(path);
    return g;
  };
  for (const e of all) {
    if (!e.session || e.mainbotSlot) continue;
    if (inMode(e) && !sessions.has(e.session)) sessions.set(e.session, e);
    if (e.agent || !archiveVisible(e)) continue; // 隠している会話の未読で、フォルダに赤丸だけを残さない
    const f = folderOf(e), key = f.name.toLowerCase(), parent = f.parent?.toLowerCase();
    const repo = e.repo.toLowerCase(), ts = tsOf(e);
    // 開始先の既読は、最後にいた repo の既読と分ける。フォルダ名には / が入らない。
    if (first || (!MODE && sel && matchesRepo(e))) {
      for (const k of ["/" + key, repo]) read.set(k, Math.max(read.get(k) ?? 0, ts));
    } else if (ts > (lastSeen["/" + key] ?? 0) && ts > (lastSeen[repo] ?? 0)) {
      dots.add(key);
      if (parent) dots.add(parent);
      unseen.add(repo);
    }
  }
  // 同じ repo で終わった別の未読があれば、狭い幅の既読時刻は進めない。
  let changed = first;
  for (const [key, ts] of read) {
    if (!unseen.has(key) && ts > (lastSeen[key] ?? 0)) {
      lastSeen[key] = ts;
      changed = true;
    }
  }
  if (changed) saveSeen();
  const { paneReply, joined, folded } = joinedPanes();
  let dead = false, unread = false;
  const entries = [...sessions.values()].filter(e => !folded(e));
  const ordered = orderDestinations([...entries.filter(e => !e.codexPane && !e.paneOnly), ...entries.filter(e => e.codexPane || e.paneOnly)]);
  for (const e of ordered) {
    const ended = e.archived || (liveState === "ok" && !e.live && canOf(e).alive); // アーカイブは端末の生死が取れない時も分かる
    if (ended) dead = true;
    if (ended && !showDead) continue;
    const f = folderOf(e);
    const root = group(roots, f.parent || f.name, f.parentPath || f.path);
    const g = f.parent ? group(root.kids, f.name, f.path) : root;
    const st = destinationState(e);
    const mark = statusMark(st === "wait" ? "ng" : st);
    if (mark) {
      g.states.add(mark);
      root.states.add(mark);
    }
    const reply = e.codexPane && joined.has(e.sid) ? paneReply.get(e.sid) : e;
    const preview = listExcerpt(reply.head).replace(/^\d+\.\s*/, "");
    const title = isMobileUA ? listExcerpt(reply.topic) : reply.topic;
    const topic = (isMobileUA && preview.startsWith(title) ? preview : title) || preview || e.label || "?";
    const time = reply.ts ? hhmm(new Date(reply.ts)) : "";
    const alias = reply === e ? "" : ` data-reply-sid="${esc(reply.sid)}"`;
    g.rows.push(`<button class="tree-session${ended ? " dead" : ""}" data-session="${esc(e.session)}"${alias} title="${esc(topic)}">${statusMark(st)}<span>${esc(topic)}</span><time class="${esc(st)}">${time}</time></button>`);
  }
  function statusMark(st) {
    return ["ng", "wait", "perm"].includes(st) ? `<i class="${st}" title="${st === "perm" ? "許可待ち" : "返事待ち"}"></i>` : "";
  }
  function branch(g) {
    const { key, name, paths, states } = g;
    const closed = collapsed.has(key), dot = dots.has(key);
    unread ||= dot;
    const [path] = paths;
    const add = paths.size === 1 && treePaths.has(path);
    const label = esc(name), fold = label + (closed ? " を開く" : " を畳む");
    const marks = closed ? [...states].join("") : "";
    const plus = label + " で新しい会話を始める";
    return `<div class="tree-folder">
      <button data-fold="${esc(key)}" aria-expanded="${!closed}" title="${fold}" aria-label="${fold}"></button>
      <button class="prow${key === sel ? " on" : ""}" data-r="${label}" title="${label} に絞る${isMobileUA ? "" : "（2 回押すと開閉）"}" style="--rc:${repoColor(name)}">${rcDot}<b>${label}</b>${dot ? '<i class="dot" title="未読"></i>' : ""}${marks}</button>
      ${add ? `<button data-cwd="${esc(path)}" title="${plus}" aria-label="${plus}">＋</button>` : ""}
    </div>` + (closed ? "" : `<div class="tree-children">${g.rows.join("")}${[...g.kids.values()].map(branch).join("")}</div>`);
  }
  const rows = [...roots.values()].map(branch);
  return { rows, unread, deadBtn: !dead ? "" : showDead ? "終了したものを隠す" : "終了したものも表示" };
}

function highlightDestination(to) {
  for (const b of document.querySelectorAll("#plist [data-session]")) {
    const joined = to?.codex && !to.codexPane && to.sid && b.dataset.replySid === to.sid;
    b.classList.toggle("on", b.dataset.session === to?.session || !!joined);
  }
}

function toggleFolder(key) {
  if (!collapsed.delete(key)) collapsed.add(key);
  setPref("collapsedFolders", JSON.stringify([...collapsed]));
  renderProjects();
}

function cancelFolderClick() {
  clearTimeout(pendingFolder?.timer);
  pendingFolder = null;
}

function projectRows() {
  // latest = 行に出す (モードの entry) / mainLatest = 未読の判定用 (本体の返事だけ、subagent の新着では赤くしない)
  const latest = new Map(), mainLatest = new Map(), alive = new Set();
  for (const e of all) {
    if (e.mainbotSlot || !archiveVisible(e)) continue; // 窓口役の仮の行は列を作らない (押しても『最新』から外していて空の画面になる)
    const k = e.repo.toLowerCase();
    if (!e.agent && !mainLatest.has(k)) mainLatest.set(k, e);
    if (!inMode(e)) continue;
    if (!latest.has(k)) latest.set(k, e);
    if (e.live || !canOf(e).alive) alive.add(k);
  }
  if (!lastSeen) { lastSeen = Object.fromEntries([...mainLatest].map(([k, e]) => [k, tsOf(e)])); saveSeen(); } // 初回は全部既読から始める
  const sel = REPO.toLowerCase();
  if (!MODE && mainLatest.has(sel) && tsOf(mainLatest.get(sel)) > (lastSeen[sel] ?? 0)) { lastSeen[sel] = tsOf(mainLatest.get(sel)); saveSeen(); } // main で選んでいる間は既読
  const judged = liveState === "ok";
  let unread = false, hidden = 0, hiddenUnread = false;
  const rows = [...latest].map(([k, e]) => {
    const dot = tsOf(mainLatest.get(k)) > (lastSeen[k] ?? 0);
    const dead = judged && !alive.has(k) && k !== sel; // 選んでいる repo は隠さない (消えると迷子)
    if (dead) { hidden++; hiddenUnread ||= dot; }
    if (dead && !showDead) return "";
    unread ||= dot; // ハンバーガーメニューの赤は表示中の repo だけで数える
    return `<button class="prow${k === sel ? " on" : ""}${dead ? " dead" : ""}" data-r="${esc(e.repo)}" title="${esc(e.repo)}"><span class="pn" style="--rc:${repoColor(e.repo)}">${dot ? '<i class="dot" title="未読"></i>' : ""}<b>${rcDot}${esc(e.repo || "?")}</b><time>${e.ts ? hhmm(new Date(e.ts)) : ""}</time></span><span class="ph">${esc(cut(agentTag(e) + listExcerpt(e.head), 30))}</span></button>`;
  });
  if (sel && !latest.has(sel)) rows.push(`<button class="prow on" data-r="${esc(REPO)}"><span class="pn"><b>${esc(REPO)}</b></span><span class="ph">返事なし</span></button>`); // URL が履歴に無い repo を指している
  const deadSess = all.some((e) => e.archived && inMode(e)) || (judged && inRepo(all).some((e) => !e.live && canOf(e).alive)); // 別の repo のアーカイブした会話もサイドバーから開けるようにする
  const deadBtn = !hidden && !deadSess ? "" : showDead ? "終了したものを隠す" : `終了したものも表示${hidden ? ` (${hidden}${hiddenUnread ? "・未読あり" : ""})` : ""}`;
  return { rows, unread, deadBtn };
}

function toggleFinished() {
  showDead = !showDead;
  setPref("projDead", showDead ? "show" : "hide");
  if (inRepo(all).some((e) => e.archived)) return reselect(shownName);
  renderChips(); // chip と送り先も同じスイッチ
  return renderProjects();
}
function renderProjects() {
  // 2 回目の押下まで同じ位置に同じ行を残す。解除時に最新の all から描く。
  if (pendingFolder) return;
  const sel = REPO.toLowerCase(), judged = liveState === "ok";
  const mobileTree = isMobileUA && document.documentElement.dataset.look === "new";
  const { rows, unread, deadBtn } = (syncProjectTabs || mobileTree) ? projectTree() : projectRows();
  const tabs = `<div class="ptabs"><button class="prow${sel || MODE ? "" : " on"}" data-r="" data-m=""><span class="pn"><b>メイン</b></span></button><button class="prow${MODE === "bots" ? " on" : ""}" data-r="" data-m="bots" title="窓口役でない Bot の返事を見る"><span class="pn"><b>Bot</b></span></button><button class="prow${MODE === "agents" ? " on" : ""}" data-r="" data-m="agents" title="subagent と作業役の端末の返事を見る"><span class="pn"><b>Agent</b></span></button></div>`;
  // 並び順トグルはいつも出し、#pdead の前に置く (#pdead は出たり消えたりするので、後ろに置くと字が動く)。押すたびに字が入れ替わる (#pdead と同じ形)
  const orderBtn = `<button id="porder" title="送信先リストの並び (この端末だけ)">${paneOrder ? "送信先の並びを新しい順に" : "送信先の並びを固定"}</button>`;
  const html = tabs + rows.join("") + orderBtn + (deadBtn ? `<button id="pdead" title="Claude が走っている端末が無い repo / セッション">${deadBtn}</button>` : "");
  document.getElementById("plist").title = judged ? "" : "端末の生死を判定できないので全部表示中";
  document.getElementById("ptoggle").classList.toggle("unread", unread); // 畳んでいても未読が分かるように
  if (html === projHtml) return syncProjectTabs?.(); // 毎 poll 描き直すと hover とスクロール位置が飛ぶ
  projHtml = html;
  const box = document.getElementById("plist"), focus = document.activeElement;
  const restore = syncProjectTabs && box.contains(focus);
  const top = box.scrollTop;
  // scroll の通知より先に取り直した場合も、差し替え前の行で狙いを決める。
  if (syncProjectTabs) syncFolderAim(box);
  const listTop = box.querySelector(".mobile-list")?.scrollTop || 0;
  const keptMedia = box.querySelector("#cmedia");
  if (keptMedia) document.getElementById("chat").append(keptMedia);
  box.innerHTML = html;
  if (box.id === "plist" && isMobileUA && document.documentElement.dataset.look === "new") {
    const rows = document.createElement("div");
    rows.className = "mobile-list";
    rows.append(...box.querySelectorAll(":scope > :not(.ptabs)"));
    box.append(rows);
    const tabs = box.querySelector(".ptabs");
    for (const tab of tabs.children) {
      tab.ariaLabel = tab.dataset.m ? tab.textContent : "会話";
      tab.title = tab.ariaLabel;
      tab.setAttribute("aria-pressed", tab.classList.contains("on"));
    }
    const extra = document.createElement("div");
    extra.className = "extras";
    tabs.append(extra); // 下段のボタンを移した後も、一覧の下に同じ高さを確保する。
    updateMobileSidebarActions(deadBtn);
    box.placeSettings?.();
    tabs.addEventListener("click", ev => {
      if (ev.target.closest("[data-m]")) box.closeGallery?.();
    });
    rows.scrollTop = listTop;
    highlightDestination(chatTo());

  }
  if (syncProjectTabs) {
    highlightDestination(chatTo());
    if (restore) {
      const attr = ["data-r", "data-session", "data-fold", "data-cwd", "id"].find(k => focus.hasAttribute(k));
      if (attr) box.querySelector(`[${attr}="${CSS.escape(focus.getAttribute(attr))}"]`)?.focus({ preventScroll: true });
    }
    box.scrollTop = top;
    // 行が減って元の位置に戻せない時も、復元による scroll では狙いを替えない。
    if (folderAim) folderAim.top = box.scrollTop;
  }
  syncProjectTabs?.();
}
const startingFolders = new Set();
let folderAim;
function syncFolderAim(box) {
  if (!folderAim || folderAim.top === box.scrollTop) return;
  const { x, y } = folderAim;
  folderAim.top = box.scrollTop;
  folderAim.cwd = document.elementFromPoint(x, y)?.closest("#plist [data-cwd]")?.dataset.cwd;
}
document.getElementById("plist").addEventListener("scroll", ev => {
  if (syncProjectTabs) syncFolderAim(ev.currentTarget);
});
// 取り直しで ＋ が入れ替わっても、同じ座標に届く move で狙いを替えない。
document.addEventListener("mousemove", ev => {
  if (!syncProjectTabs) return;
  const { clientX: x, clientY: y } = ev;
  if (folderAim?.x === x && folderAim.y === y) return;
  folderAim = { x, y, top: document.getElementById("plist").scrollTop, cwd: ev.target.closest("#plist [data-cwd]")?.dataset.cwd };
});
document.getElementById("plist").addEventListener("click", async (ev) => {
  const pending = pendingFolder;
  cancelFolderClick();
  const button = ev.target.closest("button");
  if (!button) return;
  const { session, fold, cwd, r, m } = button.dataset;
  if (session) {
    const e = all.find(e => e.session === session);
    if (!e) return renderProjects();
    if (REPO && !matchesRepo(e)) {
      const f = folderOf(e);
      REPO = f.parent || f.name;
      setParam("repo", REPO);
      renderFilter();
    }
    rmvScreen({ type: "plist-row", session: true });
    return pickChip(session);
  }
  if (fold) return toggleFolder(fold);
  if (cwd) {
    if (ev.detail) syncFolderAim(ev.currentTarget);
    button.blur();
    if (ev.detail > 1 || (ev.detail && folderAim && folderAim.cwd !== cwd) || startingFolders.has(cwd)) return;
    startingFolders.add(cwd);
    try { await startConversation(cwd, folderName(cwd)); }
    finally { startingFolders.delete(cwd); }
    return;
  }
  if (syncProjectTabs && r && ev.detail) {
    if (pending?.name === r) return toggleFolder(r.toLowerCase());
    pendingFolder = { name: r, timer: setTimeout(() => {
      pendingFolder = null;
      selectFolder(r);
    }, FOLDER_CLICK_MS) };
    return;
  }
  if (ev.target.closest("#porder")) {
    paneOrder = !paneOrder;
    setPref("chipOrder", paneOrder ? "pane" : "new");
    renderProjects();
    renderChat();
    return poll(); // 固定にした直後は行に位置 (pos) がまだ無いので、次の 2 秒を待たずに取り直す
  }
  if (ev.target.closest("#pdead")) return toggleFinished();
  if (r !== undefined) await selectFolder(r, m);
});

async function selectFolder(repo, mode) {
  REPO = repo;
  SESS = "";
  if (mode !== undefined) { MODE = mode; setParam("mode", mode); }
  setParam("repo", REPO);
  setParam("s", "");
  renderFilter();
  rmvScreen({ type: "plist-row" }); // 新しい見た目の PC はフォルダの行でサイドバーを閉じない
  await reselect();
}

// 列の開閉。狭い幅では毎回畳んだ状態から始め、覚えるのは広い幅での選択だけ。
function updateMobileSidebarActions(deadBtn) {
  const box = document.getElementById("plist"), media = document.getElementById("cmedia");
  const dock = document.getElementById("dock");
  const button = (id, label, icon) => {
    const existing = document.getElementById(id);
    if (existing) return existing;
    const next = Object.assign(document.createElement("button"), { id, type: "button", title: label, ariaLabel: label });
    next.innerHTML = `<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${icon}"/></svg>`;
    dock.append(next);
    return next;
  };
  const images = button("mobile-images", "画像", "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2ZM3 18l6-6 4 4 4-5 4 5M15 7h.1");
  const history = button("mobile-history", "履歴", "M3 4v6h6M3.5 10a9 9 0 1 1 1 7M12 7v5l3 2");
  const isOpen = () => !document.body.classList.contains("proj-closed");
  function pressed(control, value) {
    control.ariaPressed = String(value);
    control.classList.toggle("on", value);
  }
  function gallery(open) {
    if (open) box.insertBefore(media, box.querySelector(".ptabs"));
    else if (media.parentElement === box) document.getElementById("chat").append(media);
    box.toggleAttribute("data-gallery", open);
    pressed(images, open);
  }
  box.closeGallery = () => gallery(false);
  box.clearMobileView = () => {
    if (box.hasAttribute("data-gallery")) gallery(false);
    if (box.hasAttribute("data-phone-history")) {
      box.removeAttribute("data-phone-history");
      pressed(history, false);
    }
  };
  gallery(box.hasAttribute("data-gallery"));
  history.disabled = !deadBtn;
  pressed(history, box.hasAttribute("data-phone-history") && isOpen());
  images.onclick = ev => {
    ev.stopPropagation();
    if (isOpen() && box.hasAttribute("data-gallery")) {
      gallery(false);
      rmvScreen({ type: "back-proj" });
      return;
    }
    box.openFolders?.();
    box.removeAttribute("data-phone-history");
    pressed(history, false);
    gallery(true);
  };
  history.onclick = ev => {
    ev.stopPropagation();
    gallery(false);
    if (isOpen() && box.hasAttribute("data-phone-history")) {
      if (showDead) box.querySelector("#pdead")?.click();
      box.removeAttribute("data-phone-history");
      pressed(history, false);
      rmvScreen({ type: "back-proj" });
      return;
    }
    box.openFolders?.();
    box.setAttribute("data-phone-history", "");
    pressed(history, true);
    if (!showDead) box.querySelector("#pdead")?.click();
  };
}

document.getElementById("ptoggle").onclick = () => {
  if (mobileNewLook()) document.getElementById("plist").clearMobileView?.();
  rmvScreen({ type: "ptoggle" });
};
document.getElementById("pside").onclick = () => { rmvScreen({ type: "pside" }); };
if (isMobileUA) document.addEventListener("click", (ev) => { if(document.documentElement.matches(".split[data-look=new]") && ev.target.closest("#chat")) return; if (!ev.composedPath().some((n) => n.id === "proj" || n.id === "ptoggle")) rmvScreen({ type: "outside" }); }); // スマホ: 重ねたサイドバーは外を押すと閉じる (『終了したものも表示』は押すと描き直されて DOM から外れるので、closest でなく通った経路で見る)
renderFilter();

// ＋ 新規: GET /worktrees の path を一覧にし、行を押したら即 POST /new (許可する cwd の判定は server だけ)。
// 並び = server の順 (herdr の workspace の番号順、Orca だけなら Orca の順) のまま。先頭 x-rmv-fixed 件より後ろ (どの workspace にも無い) だけ /history で最近返事があった順 (repo 基準)。
// worktree (/.worktrees/ /.harness-worktrees/) は親の下に字下げ。選んでいる repo の行は印だけ付け、先頭には移さない (開くたびに順が変わらないように)
const newpop = document.getElementById("newpop");
const closeNew = () => { newpop.hidden = true; rmvScreen({ type: "new-close" }); };
const WT_RE = /^(.*?)\/\.(?:harness-)?worktrees\//;
async function openNew() {
  const say = document.getElementById("cmsg");
  try {
    const r = await fetch("/worktrees", { cache: "no-store" });
    if (!r.ok) throw new Error((await r.text()) || String(r.status));
    const paths = await r.json();
    const fixed = Number(r.headers.get("x-rmv-fixed")) || 0;
    if (!Array.isArray(paths) || !paths.length) throw new Error("worktree が無い");
    const base = (p) => p.split("/").filter(Boolean).pop();
    const last = new Map(); // repo (小文字) → 最後の返事の時刻
    for (const e of all) { const k = e.repo.toLowerCase(), t = Date.parse(e.ts ?? "") || 0; if (t > (last.get(k) ?? -1)) last.set(k, t); }
    const rank = (p) => last.get(base(p).toLowerCase()) ?? -1;
    const byRank = (a, b) => rank(b) - rank(a);
    const want = (REPO || cur?.repo || "").toLowerCase();
    const curPath = want ? paths.find((p) => base(p).toLowerCase() === want && !WT_RE.test(p)) ?? paths.find((p) => base(p).toLowerCase() === want) : null;
    const parentOf = (p) => WT_RE.exec(p)?.[1];
    const mains = paths.filter((p) => !parentOf(p) || !paths.includes(parentOf(p)));
    const kids = (m) => paths.filter((p) => parentOf(p) === m).sort(byRank);
    const groupRank = (m) => Math.max(rank(m), ...kids(m).map(rank));
    const pos = (p) => { const i = paths.indexOf(p); return i < fixed ? i : Infinity; };
    const groupPos = (m) => Math.min(pos(m), ...kids(m).map(pos)); // 親の pane が無く worktree にだけ pane がある repo も、その workspace の位置に置く
    mains.sort((a, b) => groupPos(a) - groupPos(b) || groupRank(b) - groupRank(a)); // 固定順どうしは server の順、残り (Infinity - Infinity = NaN) は最近の順
    const cnt = new Map(); for (const m of mains) cnt.set(base(m), (cnt.get(base(m)) ?? 0) + 1);
    const label = (p) => cnt.get(base(p)) > 1 ? p.split("/").filter(Boolean).slice(-2).join("/") : base(p);
    const row = (p, sub) => `<button class="it${sub ? " sub" : ""}${p === curPath ? " cur" : ""}" data-cwd="${esc(p)}" title="${esc(p)}"><span>${sub ? "└ " : ""}${esc(sub ? base(p) : label(p))}</span>${p === curPath ? '<span class="k">選択中</span>' : ""}</button>`;
    newpop.innerHTML = `<div class="hd">どのフォルダで新しく始める?</div>` + mains.map((m) => row(m, false) + kids(m).map((c) => row(c, true)).join("")).join("");
    newpop.hidden = false;
    rmvScreen({ type: "new-open" });
    say.textContent = "";
  } catch (e) { say.textContent = e.message ?? String(e); }
}
document.getElementById("newbtn").onclick = (ev) => { ev.stopPropagation(); rmvScreen({ type: "newbtn" }); if (newpop.hidden) openNew(); else closeNew(); };
newpop.addEventListener("click", async (ev) => {
  ev.stopPropagation();
  const b = ev.target.closest("[data-cwd]");
  if (!b) return;
  closeNew();
  rmvScreen({ type: "new-pick" });
  await startConversation(b.dataset.cwd, b.textContent.replace(/^└ |選択中$/g, ""));
});
async function startConversation(cwd, label) {
  const say = document.getElementById("cmsg");
  const body = JSON.stringify({ cwd, near: chatTo()?.terminal ? chatTo().session : undefined });
  say.textContent = `起動中: ${label}`;
  try {
    const r = await fetch("/new", { method: "POST", headers: { "content-type": "application/json" }, body });
    if (!r.ok) throw new Error((await r.text()) || String(r.status));
    say.textContent = "";
  } catch (e) { say.textContent = e.message ?? String(e); }
}
document.addEventListener("click", () => { if (!newpop.hidden) closeNew(); });
document.addEventListener("keydown", (ev) => { if (ev.code === "Escape" && !newpop.hidden) closeNew(); });

// スマホ: ブラウザの戻る (ジェスチャー) = Esc。開いている物の数だけ履歴に印 { rmv: n } を積み、戻る 1 回で上から 1 つ閉じる (前のページへ出て書きかけが消えた、2026-11-27 user)。
// 積むのは開く操作の中 (操作なしで積んだ印は Chrome・Gecko が戻るで飛ばす)。× や外を押して閉じた後の余りの印はそのまま使い、何も開いていない所へ戻ったら印を全部飛ばして前のページへ。PC では積まない
// 深さ = 図の拡大 + ＋ + ハンバーガーメニュー + 赤ペン + 1 列の右パネル。赤ペンは、2 列 = 開いたまとめ送信枠の行メモの数、1 列 = 段の下の行メモの数 + 『赤N』で開いたまとめ送信枠
const backDepth = () => {
  const b = document.body.classList, one = !document.documentElement.classList.contains("split"), pins = drafts.get(curName())?.pins.size ?? 0;
  return !zoom.hidden + !newpop.hidden + !b.contains("proj-closed") + (one ? pins + b.contains("pen") : b.contains("pen") ? pins : 0) + (one && !b.contains("chat-closed"));
};
const backN = () => history.state?.rmv ?? 0;
let backAt = backN(); // 前に居た印の番号。戻ると進むを見分ける
function backSync() {
  if (!isMobileUA) return;
  for (let n = backN(); n < backDepth(); ) history.pushState({ rmv: ++n }, "");
  backAt = backN();
}
if (isMobileUA) {
  new MutationObserver(backSync).observe(document.body, { attributes: true, attributeFilter: ["class"] });
  for (const e of [zoom, newpop]) new MutationObserver(backSync).observe(e, { attributes: true, attributeFilter: ["hidden"] });
  addEventListener("pageshow", () => { backAt = backN(); });
  addEventListener("popstate", () => {
    const n = backN(), back = n < backAt, b = document.body.classList;
    backAt = n;
    if (location.href !== urlNow) history.replaceState(history.state, "", urlNow);
    if (!back) return; // 進む: 開き直さない
    if (!backDepth()) return history.go(-(n + 1)); // ponytail: rmv がタブの最初のページだと戻る先が無く、余りの印の分だけ空振りする
    if (!zoom.hidden) closeZoom();
    else if (!newpop.hidden) closeNew();
    else if (!b.contains("proj-closed")) rmvScreen({ type: "back-proj" });
    else if (b.contains("pen") && !document.documentElement.classList.contains("split")) { penFold = true; document.activeElement?.blur(); refresh(); } // 1 列: 『赤N』で開いたまとめ送信枠を畳んで段の下の行メモに戻す (▼ と同じ)
    else if (b.contains("pen")) dropPin(); // ひとことのある行メモでは止まり、下の backSync が印を 1 つ積み直す
    else if (!b.contains("chat-closed") && !document.documentElement.classList.contains("split")) rmvScreen({ type: "back-chat" });
    else dropPin(); // 1 列: 段の下の行メモを新しい物から 1 つずつ外す (まとめ送信枠と同じく、ひとことか写真のある行メモで止まる)
    backSync();
  });
}

let fragMod; // 未読み込み = undefined。latest.html が無い時の null とも区別して、空の画面も 1 回は描く
// 入力中 = 右のパネル入力欄か、カーソルのある入力欄に文字がある。この間は画面を差し替えない (送信後も右のパネル入力欄にカーソルが残るので、空なら追従を止めない)
const typing = () => { const a = document.activeElement; return !!ctext.value.trim() || (!!a?.matches?.("textarea, input") && !!a.value.trim()); };
// 読んでいる途中 = 本文を下へスクロールしている。入力中と同じく差し替え・読み直しを止め、一番上に戻ったら追従を再開する (2026-10-18 user: 新着が来るたびに読んでいた返事が新着に替わり、一番上に戻されたように見えた)
const busy = () => typing() || mainEl.scrollTop > 0;
// ヘッダーエリアの高さを main の scroll-padding-top に渡す (PageDown・Space でヘッダーエリアの下の行を飛ばさない)。class ではなく style の変数なので ui/mode.js の決まりの外
new ResizeObserver(() => mainEl.style.setProperty("--bandh", `${document.getElementById("band").offsetHeight}px`)).observe(document.getElementById("band"));
// PC の幅で、下へ読んでいる途中にヘッダーエリアの依頼の行を開いたら一番上へ戻し、開いた依頼文を見せる (開いている間はヘッダーエリアが流れるので、戻さないと開いた物が画面の外に出る。2026-12-01 user 1-B)。狭い幅・スマホは今のまま
document.getElementById("ask").addEventListener("toggle", (ev) => { if (ev.target.open && !document.documentElement.classList.contains("narrow")) mainEl.scrollTop = 0; });
async function poll() {
  try {
    const hr = await fetch("/history", { cache: "no-store", headers: { "x-rmv-notices": "1", ...(paneOrder && { "x-rmv-order": "pane" }) } }); // 並び順トグルを入れた端末だけ herdr の位置を頼む (server はほかの要求では読まない)
    // index.html が更新されたら読み直す (サーバー再起動では開いたままの画面は変わらない、2026-09-29 実害)。赤ペンの下書き中は消さない
    // 下書きは中身 (行メモ・ひとこと・写真) のある物だけ数える (Esc で外した後・返事をクリックしただけの空の入れ物で止まっていた、rmv-y1t)。
    // 下書きで見送った時は覚えている版を進めない: 送り終えた・消した後の次の確かめで読み直す (進めると次に部品が変わるまで読み直さなかった)
    const page = hr.headers.get("x-rmv-page");
    if (page) {
      const savedChat = [...chatDrafts].some(([key, text]) => key !== draftSession && text.trim());
      const held = [...drafts.keys()].some(hasDraft) || savedChat;
      if (pageVer && page !== pageVer && !held && !busy()) return location.reload();
      if (!held) pageVer = page;
    }
    const previousLiveState = liveState;
    const rows = await hr.json();
    liveState = hr.headers.get("x-rmv-live");
    document.getElementById("liveerr").hidden = liveState !== "unknown"; // herdr・Orca の一覧が取れない (入っていない・止まっている) と画面で気づけるように
    botPerms = rows.filter((e) => e.name.startsWith("botperm-"));
    const notes = rows.filter((e) => e.name.startsWith("botitem-"));
    botNotes = [...notes, ...botNotes.filter((e) => e.session === SESS && !notes.some((n) => n.session === SESS))];
    sideRows = rows.filter((e) => e.side); // サイドチャットの行: 一覧・追従には出さず、許可ボタンの行にだけ出す
    all = rows.filter((e) => !e.side && !e.name.startsWith("botperm-") && !e.name.startsWith("botitem-"));
    // 一覧を再び取れたら、表示中の返事でサイドチャットを開けるか確かめ直す。
    if (previousLiveState === "unknown" && liveState === "ok" && sideData && !sideData.canOpen && sideFor === curName() && !sideMoving) sideLoad();
    if (Date.now() >= nextPaths) refreshPaths();
    renderSide(); // 元の会話が進んだ数: 表示中の行が替わらない間も、返事が増えたら数え直す
    if (hr.ok) dropGonePins();
    // 選んでいた repo が履歴から消えたら (repo の決め方が変わった・古い URL 等) すべてに戻す。空の画面で止めない
    if (REPO && !codexPaneSession(SESS) && !codexPaneSession(chatPin()) && !all.some(matchesRepo)) { REPO = ""; SESS = ""; setParam("repo", ""); setParam("s", ""); renderFilter(); }
    renderChips();
    renderProjects();
    const next = scope();
    if (!next.length && (REPO || SESS || MODE || all.some((e) => e.archived))) { list = []; idx = 0; shownName = null; renderBar(); await show("", null); return; } // 絞り込みやアーカイブで空なら latest.html に戻さない
    if (!next.length) { // 履歴導入前の state: latest.html だけ映す
      const r = await fetch("/fragment", { cache: "no-store" });
      const mod = r.headers.get("last-modified");
      const md = await r.text();
      // 記録が 1 件も無い (latest.html も無い) 初めての画面: 何をすれば出るかを出す。絞り込みの 0 件は上の行で返るので来ない
      if (mod !== fragMod) { fragMod = mod; await show(md || (all.length ? "" : "herdr の pane の中で claude を起動すると、ここに出ます"), null); }
      list = []; renderBar(); return;
    }
    // 入力中・読んでいる途中でも、表示中と同じセッションの新着には切り替える (2026-10-22 user: 止めたかったのは他セッションの新着だけ)
    const sameSess = !!list[idx]?.session && next[0]?.session === list[idx].session;
    const keep = following && !hasDraft(shownName) && (!busy() || sameSess) ? null : list[idx]?.name; // 書きかけの赤ペン・入力中・読んでいる途中は新着で差し替えない (2026-10-16 user: 右のパネル入力欄で返事を書いている最中に別の返事へ切り替わり、一番上に戻されたように見えた)
    list = next;
    if (keep) {
      const j = list.findIndex((e) => e.name === keep);
      // 追従のフラグは変えない: 読んでいる途中で新着を見送っただけなので、一番上に戻れば次の新着に追従する (showIdx(j) は j > 0 だと追従を切る)
      if (j >= 0) { const f = following, shown = showIdx(j); following = f; await shown; return; }
    }
    await showIdx(0);
  } catch (e) { console.error(e); }
}

// 新しい見た目の PC。ヘッダートップ・＋・画像ギャラリーは初回に置き、幅をまたいでも入力欄とツリーを作り直さない。
function setupDesktopFrame() {
  const get = id => document.getElementById(id);
  const bar = get("bar"), proj = get("proj"), plus = get("newbtn");
  const icon = d => `<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${d}"/></svg>`;
  const tabs = [
    ["main", "会話", "M5 4h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9l-6 4V6a2 2 0 0 1 2-2Z", ""],
    ["bot", "Bot", "M12 7V3H9M6 7h12a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2ZM2 13h2m16 0h2M9 12v3m6-3v3", "bots"],
    ["agent", "Agent", "M10 3a4 4 0 1 1 0 8 4 4 0 1 1 0-8ZM3 21v-2a5 5 0 0 1 5-5h4M18 11l1.4 3.6L23 16l-3.6 1.4L18 21l-1.4-3.6L13 16l3.6-1.4Z", "agents"],
    ["history", "履歴", "M3 4v6h6M3.5 10a9 9 0 1 1 1 7M12 7v5l3 2"],
    ["images", "画像", "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2ZM3 18l6-6 4 4 4-5 4 5M15 7h.1"],
  ];
  const buttons = tabs.map(([view, name, path, mode]) => {
    const b = document.createElement("button");
    b.dataset.view = view;
    b.title = name;
    b.setAttribute("aria-label", name);
    b.innerHTML = icon(path);
    b.onclick = () => {
      if (view === "history") return get("pdead")?.click();
      cancelFolderClick();
      const closed = document.body.classList.contains("proj-closed");
      const same = b.getAttribute("aria-pressed") === "true";
      if (closed || same) rmvScreen({ type: "ptoggle" });
      // 画像から戻る時も、同じモードなら絞りと読んでいる返事を保つ。
      if (mode !== undefined && mode !== MODE) get("plist").querySelector(`[data-m="${mode}"]`)?.click();
      syncTabs(view === "images");
      if (closed && view !== "images") refreshPaths();
    };
    return b;
  });
  function syncTabs(images = proj.hasAttribute("data-images")) {
    proj.toggleAttribute("data-images", images);
    const open = !document.body.classList.contains("proj-closed");
    buttons.forEach((b, i) => {
      const [view, , , mode] = tabs[i];
      const history = view === "history";
      b.disabled = history && !get("pdead");
      b.setAttribute("aria-pressed", history ? showDead : open && (images ? view === "images" : mode === MODE));
      b.classList.toggle("unread", view === "main" && get("ptoggle").classList.contains("unread"));
    });
  }
  const marks = [
    [get("prev"), "前の返事", "M15 5l-7 7 7 7"],
    [get("next"), "次の返事", "M9 5l7 7-7 7"],
    [plus, plus.title, "M5 12h14M12 5v14"],
    [get("pside"), get("pside").title, "M3 8h18l-4-4M21 16H3l4 4"],
  ];
  const filter = get("filter");
  const clear = Object.assign(document.createElement("button"), { id: "filter", title: "フォルダの絞りを解除" });
  clear.setAttribute("aria-label", clear.title);
  clear.onclick = () => get("plist").querySelector('[data-m=""]')?.click();
  const time = Object.assign(document.createElement("time"), { id: "ctime" });
  const wait = Object.assign(document.createElement("span"), { id: "cwait" });
  const headReply = Object.assign(document.createElement("div"), { id: "head-reply" });
  const controls = Object.assign(document.createElement("div"), { id: "reply-controls" });
  controls.setAttribute("role", "group");
  controls.setAttribute("aria-label", "返事の移動と読み上げ");
  const headPanel = Object.assign(document.createElement("div"), { id: "head-panel" });
  const headNew = Object.assign(document.createElement("div"), { id: "head-new" });
  const chead = get("chead"), toggle = get("ctoggle"), chat = get("chat");
  filter.replaceWith(clear);
  proj.before(bar);
  get("pside").before(...buttons);
  proj.append(cmedia);
  get("cto").after(time);
  chead.append(wait);
  function placeHeader() {
    const active = document.activeElement;
    if (desktopSideTabs()) {
      controls.append(...["prev", "pos", "next", "speak", "rate"].map(get));
      headReply.append(clear, get("stamp"), get("sent"), controls);
      bar.prepend(headReply);
      bar.after(headPanel, headNew);
      headPanel.append(chead);
      chead.append(toggle);
      headNew.append(plus);
    } else {
      bar.append(clear, get("stamp"), get("sent"), ...["prev", "pos", "next", "speak", "rate"].map(get), plus);
      chat.prepend(chead);
      chead.prepend(toggle);
      headReply.remove();
      headPanel.remove();
      headNew.remove();
    }
    renderSide();
    if (active?.isConnected && document.activeElement !== active) active.focus({ preventScroll: true });
  }
  placeHeader();
  syncProjectTabs = syncTabs;
  syncTabs(false);
  for (const [b, name, path] of marks) {
    b.title = name;
    b.setAttribute("aria-label", name);
    b.insertAdjacentHTML("beforeend", icon(path));
  }
  renderFilter();
  fitTopic();
  renderChat();
  document.addEventListener("rmx-wide", () => {
    cancelFolderClick();
    placeHeader();
    syncTabs();
    fitTopic();
  });
}
let syncProjectTabs = null;
if (newPcComposer) setupDesktopFrame();

poll();
setInterval(poll, 2000);
