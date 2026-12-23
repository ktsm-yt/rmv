"use strict";

// この端末は既存の操作と同じ保存先を使う。全端末共通の下書きと保存は key-settings.mjs が受け持つ。
setupSettings();

function setupSettings() {
  const $ = id => document.getElementById(id);
  const icon = path => `<svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${path}"/></svg>`;
  const gear = icon("M9 5l1-3h4l1 3 2 1 3-.5 2 3-2 2.5v2l2 2.5-2 3-3-.5-2 1-1 3h-4l-1-3-2-1-3 .5-2-3 2-2.5v-2L2 8.5l2-3 3 .5ZM15.5 12a3.5 3.5 0 1 0-7 0 3.5 3.5 0 1 0 7 0");
  const entry = Object.assign(document.createElement("button"), {
    id: "settings-open", title: !isMobileUA && /Mac/.test(navigator.platform) ? "設定（⌘,）" : "設定", innerHTML: gear
  });
  entry.setAttribute("aria-label", "設定");
  entry.setAttribute("aria-haspopup", "dialog");
  if (isMobileUA) {
    // スマホは『送信先リスト』『フォルダ』の右。Fold は一覧のスクロールの外に置く。
    const row = document.createElement("div");
    row.id = "settings-row";
    entry.insertAdjacentHTML("beforeend", "<span>設定</span>");
    function place() {
      const order = $("porder");
      if (document.documentElement.classList.contains("split")) {
        if (!order) return;
        row.replaceChildren(order, entry);
        $("plist").append(row);
      } else {
        if (row.contains(order)) $("plist").querySelector(".mobile-list").append(order);
        row.remove();
        $("switch-view").lastElementChild.before(entry);
      }
    }
    $("plist").placeSettings = place;
    document.addEventListener("rmx-split", place);
    place();
  } else {
    $("phead").append(entry);
    entry.setAttribute("aria-keyshortcuts", "Meta+,");
  }

  const dialog = document.createElement("dialog");
  dialog.id = "settings";
  dialog.setAttribute("aria-label", "設定");
  const line = (label, control, note = "") => `<div class="pref-line"><div>${label}${note ? `<small>${note}</small>` : ""}</div>${control}</div>`;
  const scale = (key, label) => line(label, `<div class="values" data-scale="${key}">
    <button data-step="-1" aria-label="${label}を小さくする">${icon("M5 12h14")}</button>
    <button data-step="0" aria-label="${label}を100%に戻す"></button>
    <button data-step="1" aria-label="${label}を大きくする">${icon("M5 12h14M12 5v14")}</button></div>`);
  const toggle = (key, label, note) => line(label, `<button role="switch" aria-label="${key === "projR" ? "サイドバーを" : key === "chatOpen" ? "右パネルを" : ""}${label}" data-toggle="${key}"><i></i></button>`, note);
  const sizes = ["low", "normal", "high"];
  const layout = (key, labels) => `<div class="pref-line" data-layout="${key}"><div>${PREFS[key].label}</div>
    <div class="values" role="group" aria-label="${PREFS[key].label}">${sizes.map((v, i) => `<button data-size="${v}">${labels[i]}</button>`).join("")}</div></div>`;
  const tabs = `<div class="settings-tabs">
    <button id="device-open">${icon("M2 4h20v13H2zM12 17v4M8 21h8")}この端末</button>
    <button id="key-open" disabled>${icon("M2 5h20v14H2zM6 9h.1M10 9h.1M14 9h.1M18 9h.1M6 12h.1M10 12h.1M14 12h.1M18 12h.1M8 15h8")}クイックボタン<small>全端末共通</small></button>
  </div>`;
  dialog.innerHTML = `
    <div class="settings-head">${gear}<strong>設定</strong>${isMobileUA ? "<small>この端末</small>" : /Mac/.test(navigator.platform) ? "<kbd>⌘ ,</kbd>" : ""}
      <button id="settings-close" aria-label="設定を閉じる">${icon("M6 6l12 12M6 18 18 6")}</button>
    </div>
    ${isMobileUA ? "" : tabs}
    <div id="device-settings">
      <h3>表示と読み上げ</h3><div class="group">
        ${scale("zoom","画面の拡大率")}
        ${isMobileUA ? scale("replyFont","本文エリアの字の大きさ") : ""}
        ${line("読み上げの速さ", '<select id="settings-rate" aria-label="読み上げの速さ"></select>')}
      </div>
      <h3>サイドバー</h3><div class="group">
        ${isMobileUA ? layout("menuHeight", ["低め","標準","高め"]) + layout("listSpacing", ["狭め","標準","広め"]) :
          line("表示位置", `<div class="values"><button data-side="left">${icon("M3 3h18v18H3zM9 3v18")}左</button><button data-side="right">${icon("M3 3h18v18H3zM15 3v18")}右</button></div>`) +
          toggle("projR","最初から開いておく","幅 900px 以上のとき")}
        ${toggle("projDead","終了したプロジェクトと会話も表示")}
      </div>
      ${isMobileUA ? "" : `<h3>右パネル</h3><div class="group">${toggle("chatOpen","最初から開いておく")}${toggle("chatLives","稼働リストの会話を開いておく")}</div>`}
      <small role="alert" hidden>このブラウザには設定を保存できません。</small>
    </div>`;
  document.body.append(dialog);
  const device = $("device-settings"), rate = $("settings-rate");
  for (const opt of rateSel.options) rate.add(new Option(opt.value + " 倍", opt.value));
  const pressed = (b, value) => b.setAttribute("aria-pressed", value);
  function layoutValue(key) {
    const value = getPref(key);
    return sizes.includes(value) ? value : "normal";
  }
  function applyLayout() {
    for (const key of ["menuHeight", "listSpacing"]) document.documentElement.dataset[key] = layoutValue(key);
  }
  if (isMobileUA) applyLayout();

  // スマホで履歴を開いている間の showDead は一時の表示なので、設定は保存値を見る。
  const inPhoneHistory = () => $("plist").hasAttribute("data-phone-history");

  function sync() {
    rate.value = rateSel.value;
    for (const item of device.querySelectorAll("[data-scale]")) {
      const font = item.dataset.scale === "replyFont";
      const pct = Math.round(100 * (font ? replyFont : +document.documentElement.style.zoom || 1));
      item.children[0].disabled = pct <= (font ? 80 : 50);
      item.children[1].textContent = pct + "%";
      item.children[2].disabled = pct >= (font ? 250 : 200);
    }
    for (const b of device.querySelectorAll("[data-size]")) pressed(b, b.dataset.size === layoutValue(b.closest("[data-layout]").dataset.layout));
    for (const b of device.querySelectorAll("[data-side]")) pressed(b, b.dataset.side === (document.documentElement.classList.contains("proj-left") ? "left" : "right"));
    const on = { projR: getPref("projR") === "open", chatOpen: getPref("chatOpen") !== "0", chatLives: livesOpen, projDead: inPhoneHistory() ? getPref("projDead") === "show" : showDead };
    for (const b of device.querySelectorAll("[data-toggle]")) b.setAttribute("aria-checked", on[b.dataset.toggle]);
    device.querySelector("[role=alert]").hidden = !prefWriteFailed && getPref("zoom") !== undefined;
  }
  rate.onchange = () => {
    rateSel.value = rate.value;
    rateSel.dispatchEvent(new Event("change"));
    sync();
  };
  device.onclick = ev => {
    const button = ev.target.closest("button");
    if (!button) return;
    const { step, size, side, toggle } = button.dataset;
    if (step !== undefined) {
      const adjust = v => +step ? v + 0.1 * Number(step) : 1;
      if (button.parentElement.dataset.scale === "zoom") setPageZoom(adjust(+document.documentElement.style.zoom || 1));
      else setReplyFont(adjust(replyFont));
    }
    if (size) {
      setPref(button.closest("[data-layout]").dataset.layout, size);
      applyLayout();
    }
    if (side) {
      if (button.getAttribute("aria-pressed") === "true") setPref("side", side);
      else rmvScreen({ type: "pside" });
    }
    const enable = button.getAttribute("aria-checked") !== "true";
    if (toggle === "projDead") {
      if (inPhoneHistory()) setPref("projDead", enable ? "show" : "hide");
      else toggleFinished();
    }
    if (toggle === "chatLives") toggleLives();
    if (toggle === "projR") {
      setPref("projR", enable ? "open" : "closed");
      if (document.documentElement.classList.contains("wide")) applyWidth(true);
    }
    if (toggle === "chatOpen") {
      const chatOpen = enable ? "1" : "0";
      setPref("chatOpen", chatOpen);
      rmvScreen({ type: "chat-init", chatOpen });
    }
    sync();
  };

  function showDevice(active) {
    device.hidden = !active;
    if (!isMobileUA) {
      pressed($("device-open"), active);
      pressed($("key-open"), !active);
      if ($("key-settings")) $("key-settings").hidden = active;
    }
    dialog.scrollTop = 0;
    if (active) sync();
  }
  if (!isMobileUA) {
    $("device-open").onclick = () => showDevice(true);
    $("key-open").onclick = () => showDevice(false);
    document.addEventListener("keydown", ev => {
      if (ev.key !== "," || !ev.metaKey || ev.ctrlKey || ev.altKey || ev.shiftKey || ev.isComposing || ev.defaultPrevented) return;
      ev.preventDefault();
      if (!ev.repeat && !dialog.open && !document.querySelector("dialog[open]")) entry.click();
    });
  }
  entry.onclick = ev => {
    ev.stopPropagation();
    showDevice(true);
    dialog.showModal();
  };
  // 設定での操作を背面の会話やサイドバーへ渡さない。
  dialog.onclick = ev => ev.stopPropagation();
  dialog.onkeydown = ev => ev.stopPropagation();
  $("settings-close").onclick = () => dialog.close();
}
