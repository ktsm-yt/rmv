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
  if (!isMobileUA) {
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
  if (html === chipsHtml || heldPaint(document.getElementById("chips"), renderChips)) return; // 毎 poll 描き直すと横スクロール位置が飛ぶ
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
  if (pressGone(ev, b.dataset.s)) return renderChips();
  const s = b.dataset.s;
  // 『最新』は選んだ会話を外し、会話チップとBotチップは送信先リストの行と同じく送り先も移す。一覧に無い物 (返事の無い会話・開いている知らせ) は本文だけを替える
  if (!s || all.some((e) => e.session === s)) return pickChip(s);
  SESS = s;
  setParam("s", SESS);
  await reselect();
});
// chip / プロジェクトを選び直した後: 選択範囲の最新へ (name があればその返事へ)。以後その範囲の新着だけ追う
async function reselect(name) {
  dropPinOnLatest();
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
const plistHeld = () => heldPaint(document.getElementById("plist"), renderProjects);
let projHtml = null;
// 終了した repo (live な entry が 1 つも無い = 端末が全部閉じた) は既定で隠す。liveState = /history の x-rmv-live (ok 以外 = 判定不能なので全部出す)
let liveState = null, showDead = getPref("projDead") === "show";
// 並び順トグル: 送信先リストを herdr の pane の位置の順で固定するか (端末ごと。既定は今の新しい順)。保存の字が pane の時だけ固定、知らない字・読めない時は新しい順。
// 保存に失敗してもこの画面では押した方の並びにする (再読み込みで新しい順に戻る。showDead と同じ)
let paneOrder = getPref("chipOrder") === "pane";
// PC だけ。名前でまとめ、＋には一覧にある一意なパスが要る。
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

function projectTree(folderKeys) {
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
    folderKeys?.add(key);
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

function toggleFinished() {
  showDead = !showDead;
  setPref("projDead", showDead ? "show" : "hide");
  return refreshFinished();
}
function refreshFinished() {
  if (inRepo(all).some((e) => e.archived)) return reselect(shownName);
  renderChips(); // chip と送り先も同じスイッチ
  return renderProjects();
}
function renderProjects(tree) {
  // 2 回目の押下まで同じ位置に同じ行を残す。解除時に最新の all から描く。
  if (pendingFolder) return;
  const sel = REPO.toLowerCase(), judged = liveState === "ok";
  const { rows, unread, deadBtn } = tree ?? projectTree();
  const tabs = `<div class="ptabs"><button class="prow${sel || MODE ? "" : " on"}" data-r="" data-m=""><span class="pn"><b>メイン</b></span></button><button class="prow${MODE === "bots" ? " on" : ""}" data-r="" data-m="bots" title="窓口役でない Bot の返事を見る"><span class="pn"><b>Bot</b></span></button><button class="prow${MODE === "agents" ? " on" : ""}" data-r="" data-m="agents" title="subagent と作業役の端末の返事を見る"><span class="pn"><b>Agent</b></span></button></div>`;
  // 並び順トグルはいつも出し、#pdead の前に置く (#pdead は出たり消えたりするので、後ろに置くと字が動く)。押すたびに字が入れ替わる (#pdead と同じ形)
  const orderBtn = `<button id="porder" title="送信先リストの並び (この端末だけ)">${paneOrder ? "送信先の並びを新しい順に" : "送信先の並びを固定"}</button>`;
  const html = tabs + rows.join("") + orderBtn + (deadBtn ? `<button id="pdead" title="Claude が走っている端末が無い repo / セッション">${deadBtn}</button>` : "");
  document.getElementById("plist").title = judged ? "" : "端末の生死を判定できないので全部表示中";
  document.getElementById("ptoggle").classList.toggle("unread", unread); // 畳んでいても未読が分かるように
  if (html === projHtml) return syncProjectTabs?.(); // 毎 poll 描き直すと hover とスクロール位置が飛ぶ
  if (plistHeld()) return;
  projHtml = html;
  const box = document.getElementById("plist"), focus = document.activeElement;
  const restore = syncProjectTabs && box.contains(focus);
  const top = box.scrollTop;
  // scroll の通知より先に取り直した場合も、差し替え前の行で狙いを決める。
  if (syncProjectTabs) syncFolderAim(box);
  const listTop = box.querySelector(".mobile-list")?.scrollTop || 0;
  box.innerHTML = html;
  if (isMobileUA) {
    const rows = document.createElement("div");
    rows.className = "mobile-list";
    rows.append(...box.querySelectorAll(":scope > :not(.ptabs)"));
    box.append(rows);
    box.prepend(cmedia);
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
let folderAim, lastFold;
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
  if (fold) {
    const same = ev.detail < 2 || lastFold === fold; // 続けて押した 2 回目に、1 回目で動いた隣のフォルダへ当たった時は何もしない
    lastFold = fold;
    if (same && freshFolder(fold)) toggleFolder(fold);
    return;
  }
  if (cwd) {
    if (ev.detail) syncFolderAim(ev.currentTarget);
    button.blur();
    if (ev.detail > 1 || (ev.detail && folderAim && folderAim.cwd !== cwd) || startingFolders.has(cwd)) return;
    if (ev.detail && !freshFolder(button.closest(".tree-folder").querySelector("[data-fold]").dataset.fold)) return;
    startingFolders.add(cwd);
    try { await startConversation(cwd, folderName(cwd)); }
    finally { startingFolders.delete(cwd); }
    return;
  }
  if (syncProjectTabs && r && ev.detail) {
    if (pending?.name === r) {
      if (freshFolder(r)) return toggleFolder(r.toLowerCase());
      return;
    }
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

function freshFolder(repo) {
  // 300ms の間に別の行を押すと画面の一覧は古いまま。最新の一覧で表示する行を照合する。
  const keys = new Set();
  const tree = projectTree(keys);
  renderProjects(tree);
  return keys.has(repo.toLowerCase());
}

async function selectFolder(repo, mode) {
  if (repo && !freshFolder(repo)) return;
  REPO = repo;
  SESS = "";
  if (mode !== undefined) { MODE = mode; setParam("mode", mode); }
  setParam("repo", REPO);
  setParam("s", "");
  renderFilter();
  rmvScreen({ type: "plist-row" }); // PC はフォルダの行でサイドバーを閉じない
  await reselect();
}

// 列の開閉。狭い幅では毎回畳んだ状態から始め、覚えるのは広い幅での選択だけ。
function updateMobileSidebarActions(deadBtn) {
  const box = document.getElementById("plist");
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
    box.toggleAttribute("data-gallery", open);
    pressed(images, open);
  }
  box.closeGallery = () => gallery(false);
  box.clearMobileView = () => {
    if (box.hasAttribute("data-gallery")) gallery(false);
    if (box.hasAttribute("data-phone-history")) {
      box.removeAttribute("data-phone-history");
      pressed(history, false);
      const saved = getPref("projDead") === "show";
      if (showDead !== saved) { showDead = saved; refreshFinished(); }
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
    box.clearMobileView();
    gallery(true);
  };
  history.onclick = ev => {
    ev.stopPropagation();
    gallery(false);
    if (isOpen() && box.hasAttribute("data-phone-history")) {
      rmvScreen({ type: "back-proj" });
      return;
    }
    box.openFolders?.();
    box.setAttribute("data-phone-history", "");
    pressed(history, true);
    if (!showDead) { showDead = true; refreshFinished(); }
  };
}

document.getElementById("ptoggle").onclick = () => {
  if (isMobileUA) document.getElementById("plist").clearMobileView?.();
  rmvScreen({ type: "ptoggle" });
};
document.getElementById("pside").onclick = () => { rmvScreen({ type: "pside" }); };
if (isMobileUA) document.addEventListener("click", (ev) => { if(document.documentElement.matches(".split") && ev.target.closest("#chat")) return; if (!ev.composedPath().some((n) => n.id === "proj" || n.id === "ptoggle")) rmvScreen({ type: "outside" }); }); // スマホ: 重ねたサイドバーは外を押すと閉じる (『終了したものも表示』は押すと描き直されて DOM から外れるので、closest でなく通った経路で見る)
renderFilter();

// ＋ 新規: GET /worktrees の path を一覧にし、行を押したら即 POST /new (許可する cwd の判定は server だけ)。
// 並び = server の順 (herdr の workspace の番号順、Orca だけなら Orca の順) のまま。先頭 x-rmv-fixed 件より後ろ (どの workspace にも無い) だけ /history で最近返事があった順 (repo 基準)。
// worktree (/.worktrees/ /.harness-worktrees/ ~/orca/workspaces/<repo>/) は親の下に字下げ。選んでいる repo の行は印だけ付け、先頭には移さない (開くたびに順が変わらないように)
const newpop = document.getElementById("newpop");
const closeNew = () => { newpop.hidden = true; rmvScreen({ type: "new-close" }); };
const WT_RE = /^(.*?)\/\.(?:harness-)?worktrees\//;
const ORCA_WT_RE = /\/orca\/workspaces\/([^/]+)\/[^/]+$/; // Orca が作る worktree の既定の置き場。親のパスを含まないので、repo 名で親を探す
async function openNew() {
  const say = document.getElementById("cnote");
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
    const parentOf = (p) => {
      const repo = ORCA_WT_RE.exec(p)?.[1];
      if (!repo) return WT_RE.exec(p)?.[1];
      const same = paths.filter((q) => base(q) === repo && !WT_RE.test(q) && !ORCA_WT_RE.test(q));
      return same.length === 1 ? same[0] : undefined; // 同じ名前の repo が 2 つあれば親を決めない
    };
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
  const to = ev.detail && replyPress ? replyPress.to : chatTo();
  if (to?.terminal && pressGone(ev, to.session)) return;
  await startConversation(b.dataset.cwd, b.textContent.replace(/^└ |選択中$/g, ""), to);
});
async function startConversation(cwd, label, to = chatTo()) {
  const say = document.getElementById("cnote");
  const body = JSON.stringify({ cwd, near: to?.terminal ? to.session : undefined });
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
// 深さ = 図の拡大 + ＋ + ハンバーガーメニュー + 赤ペン + 1 列の右パネル。赤ペンは、2 列 = 行メモの数 (まとめ送信枠を畳んでいても数える。onlyPicked の時だけ 0)、1 列 = 段の下の行メモの数 + 『赤N』で開いたまとめ送信枠
// 一番新しい行メモが選択肢を選んだだけの物で、どの行メモにもひとこと・写真が無い。戻るで外れないので、2 列で畳んでいる間に数えると前のページへ出られなくなる
const onlyPicked = (d) => !!d && !![...d.pins.values()].pop()?.pick && ![...d.pins].some(([k, p]) => p.comment.trim() || d.imgs.some((i) => i.pin === k));
const backDepth = () => {
  const b = document.body.classList, one = !document.documentElement.classList.contains("split"), d = drafts.get(curName()), pins = !one && !b.contains("pen") && onlyPicked(d) ? 0 : d?.pins.size ?? 0;
  return !zoom.hidden + !newpop.hidden + !b.contains("proj-closed") + pins + (one && b.contains("pen")) + (one && !b.contains("chat-closed"));
};
const backN = () => history.state?.rmv ?? 0;
let backAt = backN(); // 前に居た印の番号。戻ると進むを見分ける
function backSync() {
  if (!isMobileUA) return;
  for (let n = backN(); n < backDepth(); backTop = true) history.pushState({ rmv: ++n }, "");
  backAt = backN();
}
// 戻るで行メモが外れなかった時だけ、その時の画面の状態を state/dbg.jsonl へ 1 行送る (閉じたスマホでだけ起き、手元で再現できない。原因が分かったら外す一時の仕組み)。server が RMV_BACK_LOG=1 の時だけ動く。行メモの字・本文・題・URL は送らない。
// 印を飛ばして前の rmv のページへ戻ると、popstate が来ずに読み直される。離れる直前の値を sessionStorage に置き、着いた側で『戻るで来た』と確かめられた時だけ送る
const BACK_KEY = "rmx.back";
let backOn = null; // /history の x-rmv-back-log から: 版の字 = 入 / "" = 切 / null = まだ分からない・通信に失敗した
let backWas = false; // 最後に確かめられた応答が入だった (通信の失敗では変えない)
let backVer = ""; // 画面の版。記録が入った時に 1 回だけ決める
let backPage = null; // 最初に受けた x-rmv-page。記録が入る前に部品が新しくなっていたら、画面の版は分からない
let backAsked = 0, backSeen = 0, backOk = 0; // /history を頼んだ順の番号と、反映した番号 (失敗も数える) と、入か切かを確かめられた番号。遅れて届いた古い応答で入に戻さない
let backTop = false; // 最後の popstate より後に印を積んだ = 進む先が無い
let backGone = false; // popstate の中で戻るを扱い終え、前のページへ出ようとしている (通信の失敗中で送れなくても、着いた側で拾い直さない)
let backHeld = null; // 着いた側で持っている 1 行。入か切かが分かるまで待つ
function backHeard(n, hr) {
  if (hr && n > backOk) { backOk = n; if (!hr.headers.get("x-rmv-back-log")) backWas = false, backHeld = null; else if (n >= backSeen) backWas = true; } // 後の回の失敗より遅れて届いても『切』は聞く
  if (n < backSeen) return;
  backSeen = n;
  backOn = hr && (hr.headers.get("x-rmv-back-log") ?? "");
  if (!hr) return;
  const page = hr.headers.get("x-rmv-page");
  backPage ??= page;
  if (backOn) backVer ||= page === backPage ? backOn : "unknown";
  backFlush();
}
const backIdx = () => window.navigation?.currentEntry?.id ?? null; // 番号 (index) は別サイトを挟むと振り直されるので、履歴の項目の id で比べる
const backPins = () => drafts.get(curName())?.pins.size ?? 0;
function backSnap(from) {
  if (!backVer || !backPins()) return null;
  const h = document.documentElement.classList, b = document.body.classList, ua = navigator.userAgent;
  return { ver: backVer, br: /Firefox\//.test(ua) ? "firefox" : /Chrome\//.test(ua) ? "chromium" : "other", w: Math.round(innerWidth), h: Math.round(innerHeight), cols: h.contains("split") ? 2 : 1,
    cls: [...HTML_CLASSES.filter((c) => h.contains(c)), ...BODY_CLASSES.filter((c) => b.contains(c))], pins: backPins(), from, kbd: h.contains("kbd"), focus: !!document.activeElement?.matches("textarea, input") };
}
// 戻るで閉じる物 (下の popstate の並びと同じ) が行メモより先にあれば layer。無ければ、一番新しい行メモが外れない理由 (keepPin の 3 つ)
function backWhy() {
  const b = document.body.classList, one = !document.documentElement.classList.contains("split"), d = drafts.get(curName()), [k, p] = [...d.pins].pop();
  if (!zoom.hidden || !newpop.hidden || !b.contains("proj-closed") || (one && (b.contains("pen") || !b.contains("chat-closed")))) return ["layer"];
  const why = [p.comment.trim() && "comment", d.imgs.some((i) => i.pin === k) && "photo", p.pick && "pick"].filter(Boolean);
  return why.length ? why : ["unknown"];
}
function backSend(snap, to, why) {
  if (snap) try { navigator.sendBeacon("/dbg", JSON.stringify({ trace: "back", ...snap, to, why })); } catch {}
  return !!snap;
}
// 離れる直前に置いた値を 1 回だけ取り出す (中身を読む前に消す)。次の 4 つがそろわなければ捨てる: 履歴を動いて着いた / 直前の文書が同じ rmv (別サイトを挟んだ古い値・復元したタブでない) / キャッシュから戻った画面でない / 進むでない
function backArrived(persisted) {
  try {
    const s = sessionStorage.getItem(BACK_KEY);
    sessionStorage.removeItem(BACK_KEY);
    if (persisted || !s || sessionStorage.getItem(BACK_KEY) !== null) return null;
    const { t, top, idx, v, ...rest } = JSON.parse(s), nav = performance.getEntriesByType("navigation")[0], now = backIdx();
    if (Object.keys(rest).length || !Number.isInteger(t) || typeof top !== "boolean" || !(idx === null || typeof idx === "string") || !v) return null;
    if (nav.type !== "back_forward") return null;
    if (!(nav.unloadEventStart > 0 && performance.timeOrigin <= t)) return null;
    if (!(top || (now !== null && navigation.entries().findIndex((e) => e.id === idx) > navigation.currentEntry.index))) return null;
    return v;
  } catch { return null; }
}
function backFlush() {
  if (!backHeld || backOn === null) return;
  if (backOn) backSend(backHeld, null, ["unknown"]);
  backHeld = null;
}
if (isMobileUA) {
  new MutationObserver(backSync).observe(document.body, { attributes: true, attributeFilter: ["class"] });
  for (const e of [zoom, newpop]) new MutationObserver(backSync).observe(e, { attributes: true, attributeFilter: ["hidden"] });
  addEventListener("pageshow", () => { backAt = backN(); });
  addEventListener("popstate", () => {
    const n = backN(), back = n < backAt, b = document.body.classList, snap = back && backOn ? backSnap(backAt) : null;
    backAt = n;
    backTop = backGone = false;
    if (location.href !== urlNow) history.replaceState(history.state, "", urlNow);
    if (!back) return; // 進む: 開き直さない
    if (!backDepth()) {
      backSend(snap, null, [onlyPicked(drafts.get(curName())) ? "pick" : "unknown"]); backGone = true;
      return history.go(-(n + 1)); // ponytail: rmv がタブの最初のページだと戻る先が無く、余りの印の分だけ空振りする
    }
    const why = snap && backWhy();
    if (!zoom.hidden) closeZoom();
    else if (!newpop.hidden) closeNew();
    else if (!b.contains("proj-closed")) rmvScreen({ type: "back-proj" });
    else if (b.contains("pen") && !document.documentElement.classList.contains("split")) { penFold = true; document.activeElement?.blur(); refresh(); } // 1 列: 『赤N』で開いたまとめ送信枠を畳んで段の下の行メモに戻す (▼ と同じ)
    else if (b.contains("pen")) dropPin(); // ひとことのある行メモでは止まり、下の backSync が印を 1 つ積み直す
    else if (!b.contains("chat-closed") && !document.documentElement.classList.contains("split")) rmvScreen({ type: "back-chat" });
    else dropPin(); // 1 列の段の下の行メモと、2 列でまとめ送信枠を畳んだ行メモ: 新しい物から 1 つずつ外す (まとめ送信枠と同じく、ひとことか写真のある行メモで止まる)
    backSync();
    if (snap && backPins() >= snap.pins) backSend(snap, n, why);
  });
  addEventListener("pagehide", () => {
    const v = !backGone && backWas ? backSnap(backN()) : null; // 通信の失敗だけでは置くのをやめない: Firefox は離れる時に取得中の /history を先に打ち切り、失敗が pagehide より前に届く。送るかは着いた側の応答で決める
    try {
      sessionStorage.removeItem(BACK_KEY); // 下で書けなくても、前の値を残さない
      if (v) sessionStorage.setItem(BACK_KEY, JSON.stringify({ t: Date.now(), top: backTop, idx: backIdx(), v }));
    } catch {}
  });
  addEventListener("pageshow", (ev) => {
    backGone = false;
    backHeld = backArrived(ev.persisted);
    backFlush();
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
  const asked = ++backAsked;
  try {
    const hr = await fetch("/history", { cache: "no-store", headers: { "x-rmv-notices": "1", ...(paneOrder && { "x-rmv-order": "pane" }) } }).catch((e) => { backHeard(asked, null); throw e; }); // 並び順トグルを入れた端末だけ herdr の位置を頼む (server はほかの要求では読まない)
    backHeard(asked, hr.ok ? hr : null); // 502 などは切でなく通信の失敗
    // index.html が更新されたら読み直す (サーバー再起動では開いたままの画面は変わらない、2026-09-29 実害)。書きかけがある間は待つ (ui/chat.js の reloadHolds)
    // 書きかけで見送った時は覚えている版を進めない: 送り終えた・消した後の次の確かめで読み直す (進めると次に部品が変わるまで読み直さなかった)
    const page = hr.headers.get("x-rmv-page");
    if (page) {
      const held = page !== pageVer && holdsReload();
      if (pageVer && page !== pageVer && !held && !busy()) { if (await readyToReload(busy)) return location.reload(); }
      else if (!held) pageVer = page;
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
    if (hr.ok) dropShutDrafts();
    // 選んでいた repo が履歴から消えたら (repo の決め方が変わった・古い URL 等) すべてに戻す。空の画面で止めない
    if (REPO && !codexPaneSession(SESS) && !codexPaneSession(chatPin()) && !all.some(matchesRepo)) { REPO = ""; SESS = ""; setParam("repo", ""); setParam("s", ""); renderFilter(); }
    dropPinOnLatest();
    pinFromUrl();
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
    // PC: 見ている依頼の行が最初の返事に替わった。行メモを打っている間は替えずに待ち、欄を離れた後 (ui/redpen.js の keepOldNotes が字を移す) の確かめで替える
    const replied = !isMobileUA && shownName === cur?.name && isAskTarget(cur) && !next.some((e) => e.name === shownName);
    if (replied && noteHeld()) return;
    list = next;
    let to = 0;
    if (keep) {
      const j = list.findIndex((e) => e.name === keep);
      // 追従のフラグは変えない: 読んでいる途中で新着を見送っただけなので、一番上に戻れば次の新着に追従する (showIdx(j) は j > 0 だと追従を切る)
      if (j >= 0) { const f = following, shown = showIdx(j); following = f; await shown; return; }
      if (replied) to = Math.max(0, list.findIndex((e) => askPanelKey(e) === askPanelKey(cur))); // 移した字のある会話に残る。先頭は別の会話の新着のことがある
    }
    if (shownName === cur?.name && isAskTarget(cur) && next[to]?.sid && next[to].peer === "Claude Code" && askPanelKey(cur) === askPanelKey(next[to])) {
      askReplyChange = { before: showRequest, after: showRequest + 1, name: next[to].name };
    }
    const f = following, shown = showIdx(to);
    if (to) following = f; // 上と同じく、新着を見送っただけなので追従は続ける
    await shown;
  } catch (e) { console.error(e); }
}

// PC。ヘッダートップ・＋・画像ギャラリーは初回に置き、幅をまたいでも入力欄とツリーを作り直さない。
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
if (!isMobileUA) setupDesktopFrame();

poll();
setInterval(poll, 2000);
