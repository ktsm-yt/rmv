"use strict";
// スマホ: 下端の操作 (#dock) とまとめ送信枠 (#tray) を #chat の中に置く。
// 押した時の処理は id で付くので、移しても変わらない。mermaid の CDN を待つ部品より前に済ませ、読み込み中に並びが跳ねないようにする
function placeNav() {
  // 新しい見た目では ◀ ▶ をヘッダートップに残し、送り先をスマホ下部バーに置く。
  const $ = (id) => document.getElementById(id), prev = $("prev"), next = $("next"), split = document.documentElement.classList.contains("split");
  const chead = $("chead"), dot = $("ddot"), wait = $("dwait"), dock = $("dock"), chat = $("chat");
  const newLook = mobileNewLook(), pen = document.body.classList.contains("pen");
  const tray = $("tray").querySelector(".row");
  if (newLook || !split) {
    if (dot.parentElement !== chead) chead.append(dot, wait);
    const host = newLook || document.body.classList.contains("chat-closed") ? dock : $("cbar");
    if (chead.parentElement !== host) host.insertBefore(chead, host === dock ? $("newbtn") : $("csend"));
  } else {
    if (chead.parentElement !== chat) chat.insertBefore(chead, $("cwhy"));
    if (dot.parentElement !== $("dto")) { $("dto").prepend(dot); $("dto").append(wait); }
  }
  if (newLook) {
    // 開いたスマホでは＋をサイドバータブと同じ段に置く。一覧を描き直しても残る親に移す。
    const plus = $("newbtn");
    if (split && plus.parentElement !== $("proj")) $("proj").append(plus);
    if (!split && plus.parentElement !== dock) $("ptoggle").before(plus);
    const free = $("free"), notice = $("akmsg"), bar = $("bar");
    if (notice.nextElementSibling !== free) free.before(notice);
    if (split && !$("foldbar")) {
      const row = Object.assign(document.createElement("div"), { id: "foldbar" });
      document.querySelector("main").before(row);
      row.append(bar);
    } else if (!split && $("foldbar")) {
      $("band").prepend(bar);
      $("foldbar").remove();
    }
  }
  const to = split || newLook ? $("bar") : pen ? tray : $("dock");
  if (prev.parentElement === to) return;
  if (to.id === "bar") { $("pos").before(prev); $("pos").after(next); }
  else to.prepend(prev, next);
}
// head で読み、index.html の #chat の後ろで buildDock() を 1 回呼ぶ (定義だけをここに置く)
function buildDock() {
  navReady = true;
  if (!isMobileUA) return;
  const $ = (id) => document.getElementById(id);
  const dock = Object.assign(document.createElement("div"), { id: "dock" });
  dock.innerHTML = '<button id="dpen" hidden title="赤ペン欄を開く: 全体へのひとこと・コピー・ピンの一覧 (数字はピンの数)">赤<b></b></button><button id="dsend" hidden title="赤ペンを送る (赤ペン欄の送信と同じ)">送信</button><button id="dto" title="送信欄を開く"><i id="ddot"></i><span id="dname"></span><small id="dwait"></small></button>'; // 赤N は送り先の左 (送り先の位置を右パネルとそろえるため)
  if(document.documentElement.dataset.look==="new") {
    $("cto").tabIndex = 0;
    $("cto").setAttribute("role","button");
    $("cto").onkeydown = e=>{if(["Enter"," "].includes(e.key)){e.preventDefault();$("cto").click();}};
    setupMobileSidebar($);
  }
  dock.append($("newbtn"), $("ptoggle"));
  $("chat").prepend(dock);
  $("chat").append($("tray"));
  if (mobileNewLook()) placeDockChips($, dock);
  placeNav();
  new MutationObserver(placeNav).observe(document.body, { attributes: true, attributeFilter: ["class"] }); // 右パネルの開閉 (chat-closed) で送り先の部品をスマホ下部バー ⇄ 最下段へ移す
}

// 会話チップは描き直さず移動し、横スクロールと選択を同じ要素に残す。
function placeDockChips($, dock) {
  const chips = $("chips"), home = chips.parentElement, anchor = chips.nextElementSibling;
  const split = () => document.documentElement.classList.contains("split");
  let scrollLeft = chips.scrollLeft, selected = null, visible = false;
  function sync() {
    const atDock = !split();
    if (atDock && chips.parentElement === home) dock.before(chips);
    if (!atDock && chips.parentElement !== home) home.insertBefore(chips, anchor);
    const wasVisible = visible;
    visible = atDock && chips.clientWidth > 0;
    if (!visible || wasVisible) return;
    chips.scrollLeft = scrollLeft;
    const active = chips.querySelector(".on");
    if (active && active.dataset.s !== selected) {
      const item = active.getBoundingClientRect(), row = chips.getBoundingClientRect();
      chips.scrollLeft += Math.min(0, item.left - row.left) || Math.max(0, item.right - row.right);
    }
    selected = active?.dataset.s ?? null;
    scrollLeft = chips.scrollLeft;
  }
  chips.addEventListener("scroll", () => {
    if (visible && chips.clientWidth) scrollLeft = chips.scrollLeft;
  }, { passive: true });
  const state = new MutationObserver(sync);
  state.observe(document.body, { attributes: true, attributeFilter: ["class"] });
  state.observe($("dpen"), { attributes: true, attributeFilter: ["aria-expanded"] });
  new MutationObserver(() => {
    if (visible && chips.clientWidth) {
      selected = chips.querySelector(".on")?.dataset.s ?? null;
      scrollLeft = chips.scrollLeft;
    }
  }).observe(chips, { childList: true });
  document.addEventListener("rmx-split", sync);
  sync();
}

// スマホ 1 列の一覧と、2 列で入力欄の上に出すサイドバーを管理する。
function setupMobileSidebar($) {
  const hint=document.createElement("div");
  hint.id="note-help";
  hint.setAttribute("role","status");
  hint.innerHTML="<strong>行メモはまだありません</strong>本文の行を押すと、ここに行メモが並びます。";
  $("chat").append(hint);
  const group=document.createElement("div");
  group.id="switch-view";
  group.innerHTML='<button type="button" aria-pressed="true">送信先リスト</button><button type="button" aria-pressed="false">フォルダ</button>';
  const proj=$("proj"), list=$("cchips"), home=list.parentElement, after=list.nextElementSibling;
  proj.prepend(group);
  function showList(on){
    proj.classList.toggle("show-list",on);
    if (!splitMode()) box.closeGallery?.();
    filterSheet(MODE);
    group.firstElementChild.ariaPressed=String(on);
    group.lastElementChild.ariaPressed=String(!on);
  }
  group.onclick=e=>{if(e.target.matches("button"))showList(e.target===group.firstElementChild);};
  const peers=document.createElement("div");
  peers.id="member-list";
  group.after(peers);
  const box=$("plist");
  function splitMode(){return document.documentElement.classList.contains("split");}
  function filterSheet(mode){
    const other=mode!==MODE;
    proj.classList.toggle("peer-list",other);
    proj.dataset.filter=mode;
    box.querySelectorAll(".ptabs [data-m]").forEach(b=>{
      b.classList.toggle("on",b.dataset.m===mode);
      b.ariaPressed=String(b.dataset.m===mode);
    });
    peers.replaceChildren();
    if(!other)return;
    const seen=new Set();
    for(const item of all){
      if((!item.agent?"":item.bot?"bots":"agents")!==mode || !item.session || seen.has(item.session) || item.archived)continue;
      seen.add(item.session);
      const btn=document.createElement("button");
      btn.type="button";btn.dataset.peer=item.session;
      const title=document.createElement("b"), detail=document.createElement("span");
      title.textContent=item.bot || item.repo || item.agent?.type || item.session;
      detail.textContent=item.head || item.topic || item.title || item.session;
      btn.append(title,detail);
      btn.onclick=async()=>{
        MODE=mode;setParam("mode",mode);REPO="";setParam("repo","");renderFilter();
        rmvScreen({type:"back-proj"});await pickChip(item.session);
      };
      peers.append(btn);
    }
    if(!seen.size) peers.textContent="ここに表示できる会話はありません。";
  }
  proj.addEventListener("click",e=>{
    const tab=e.target.closest("[data-m]");
    if(e.target.closest(".extras")){
      if(!splitMode() && proj.classList.contains("show-list"))showList(false);
    }else if(tab){
      e.stopPropagation();filterSheet(tab.dataset.m);
    }
  },true);
  new MutationObserver(()=>{
    if(splitMode() || proj.classList.contains("show-list"))filterSheet(proj.dataset.filter ?? MODE);
  }).observe(box,{childList:true});
  function measure(){
    if(!splitMode())return;
    const top=$("chat").getBoundingClientRect().top;
    const bounds=$("cchips").getBoundingClientRect();
    const end=document.body.classList.contains("pen")?$("tray").getBoundingClientRect().top-6:bounds.bottom;
    proj.style.setProperty("--start",top+"px");
    proj.style.setProperty("--extent",Math.max(0,end-top)+"px");
  }
  const resize=new ResizeObserver(measure);
  for(const id of ["chat","cchips","chead","cform","ctext","tray"])resize.observe($(id));
  document.addEventListener("rmx-split",()=>requestAnimationFrame(measure));
  function setSheet(destinations = true) {
    const closed = document.body.classList.contains("proj-closed");
    const open = !closed && !splitMode();
    if (open && list.parentElement !== proj) {
      group.after(list);
      showList(destinations);
    }
    if (!open && list.parentElement === proj) {
      home.insertBefore(list, after);
      showList(false);
    }
    if (closed) box.clearMobileView?.();
    if (splitMode() && closed && proj.classList.contains("peer-list")) filterSheet(MODE);
  }
  new MutationObserver(() => setSheet()).observe(document.body, { attributes: true, attributeFilter: ["class"] });
  document.addEventListener("rmx-split", () => setSheet());
  document.addEventListener("click", ev => {
    if (!document.body.classList.contains("proj-closed") && ev.target.closest("#dock :is(#dpen,#chead)")) {
      box.closeGallery?.();
      rmvScreen({ type: "back-proj" });
    }
  }, true);
  box.openFolders = () => {
    if (splitMode()) filterSheet(MODE);
    if (document.body.classList.contains("proj-closed")) {
      rmvScreen({ type: "ptoggle" });
      setSheet(false);
    } else if (!splitMode()) {
      showList(false);
    }
  };
  list.addEventListener("click", e=>{if(e.target.closest("[data-s]")&&list.parentElement===proj)rmvScreen({type:"back-proj"});});
}
