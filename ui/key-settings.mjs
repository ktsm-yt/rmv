import { colors, groups, icons } from "./key-options.mjs";

const digits = [..."1234567890"];
const auto = new Map([["全て推奨", "check-check"], ["続き", "play"], ["/compact", "shrink"], ["/exit", "log-out"]]);
const svg = path => `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path d="${path}"/></svg>`;
const gear = svg("M9 5l1-3h4l1 3 2 1 3-.5 2 3-2 2.5v2l2 2.5-2 3-3-.5-2 1-1 3h-4l-1-3-2-1-3 .5-2-3 2-2.5v-2L2 8.5l2-3 3 .5ZM15.5 12a3.5 3.5 0 1 0-7 0 3.5 3.5 0 1 0 7 0");
const empty = text => ({ text, name: "", icon: "", tint: "" });

function mark(el, a) {
  const icon = a.icon || auto.get(a.text);
  const path = icons[icon]?.[1];
  if (path) el.innerHTML = svg(path);
  else el.textContent = icon || a.name || a.text;
  el.style.color = colors[a.tint] || (a.text === "/exit" ? colors.赤 : colors.標準);
}

export function setupKeys(keys, fixed, locked) {
  const title = "クイックボタンの設定";
  const open = Object.assign(document.createElement("button"), { id: "key-open", title, innerHTML: gear });
  open.setAttribute("aria-label", title);
  csend.before(open);
  const dialog = document.createElement("dialog");
  dialog.id = "key-settings";
  dialog.setAttribute("aria-label", title);
  // HTML に入れるのは固定の候補だけ。保存した字は value と textContent で置く。
  dialog.innerHTML = `
    <header>${gear} ${title}</header>
    <div class="key-body">
      <section><div>数字キー</div>
        ${digits.map(k => `<button data-slot="${k}"><kbd>${k}</kbd><b></b><span></span></button>`).join("")}
      </section>
      <article>
        <div class="key-line"><strong>パネル入力欄</strong>見本・送信なし</div>
        <div class="key-preview"></div>
        <div class="key-draft">メッセージを入力<div class="key-line">${svg("M8 15l8-8a2 2 0 0 1 3 3l-8 8a4 4 0 0 1-6-6l9-9")} model ﹀　effort ﹀ <b>${svg(icons.send[1])}</b></div></div>
        <fieldset>
          <div class="key-line"><kbd></kbd><strong>割り当て</strong><label>入れ替え先 <select><option value="">選択</option>${digits.map(k => `<option>${k}</option>`).join("")}</select></label></div>
          <div class="key-line"><label>短い名前<input name="name" placeholder="3 字まで"></label><label>送る文<input name="text" maxlength="100000" placeholder="文またはコマンド"></label></div>
          <div class="key-line">色 <button data-tint="">自動</button>${Object.entries(colors).map(([t, color]) => `<button data-tint="${t}" title="${t}" aria-label="${t}" style="color:${color}">●</button>`).join("")}</div>
          <div class="key-line">マーク <button data-icon="">自動</button></div>
          <div class="key-groups">${groups.map((g, i) => `<button data-group="${i}">${g}</button>`).join("")}</div>
          <div class="key-icons"></div>
          <button class="key-clear">割り当てを外す</button>
        </fieldset>
        6〜0 は送り先によって押せないことがあります。1〜5 は外すと既定に戻ります。
      </article>
    </div>
    <footer><span role="alert"></span><button class="key-cancel">やめる</button><button class="key-save">保存</button></footer>`;
  document.getElementById("cform").append(dialog);
  const find = s => dialog.querySelector(s);
  const name = find('[name="name"]'), text = find('[name="text"]'), swap = find("select");
  const save = find(".key-save"), cancel = find(".key-cancel"), error = find('[role="alert"]');
  const slots = [...dialog.querySelectorAll("[data-slot]")];
  let draft, selected, group;
  const effective = k => draft[k].text ? draft[k] : empty(fixed[k] || "");

  function apply() {
    for (const b of document.querySelectorAll("#cact .q")) {
      const a = keys.quickButtons?.[b.dataset.k];
      const label = b.querySelector("span");
      b.style.removeProperty("--mark");
      b.style.color = "";
      if (a && Object.hasOwn(colors, a.tint)) b.style.color = colors[a.tint];
      if (a && Object.hasOwn(icons, a.icon)) {
        b.style.setProperty("--mark", "linear-gradient(transparent)");
        label.style.display = "grid";
        mark(label, { ...a, text: b.dataset.t });
      } else if (typeof a?.name === "string" && a.name) label.textContent = a.name;
    }
  }
  apply();

  function preview() {
    const row = find(".key-preview");
    row.replaceChildren();
    for (const button of slots) {
      const k = button.dataset.slot, a = effective(k);
      button.setAttribute("aria-pressed", k === selected);
      button.title = a.text || "追加";
      const symbol = button.querySelector("b");
      mark(symbol, a);
      const same = symbol.textContent === a.text;
      if (same && [...a.text].length > 3) symbol.textContent = "";
      button.querySelector("span").textContent = !a.text ? "＋ 追加" : symbol.textContent === a.text ? "" : a.text;
      if (!a.text) continue;
      const cap = document.createElement("button");
      cap.dataset.preview = k;
      cap.setAttribute("aria-pressed", k === selected);
      cap.title = a.text;
      cap.innerHTML = `<sup>${k}</sup><b></b>`;
      mark(cap.lastChild, a);
      row.append(cap);
    }
    const a = draft[selected];
    for (const prop of ["tint", "icon", "group"]) {
      for (const b of dialog.querySelectorAll(`[data-${prop}]`)) {
        b.setAttribute("aria-pressed", b.dataset[prop] === (prop === "group" ? group : a[prop]));
      }
    }
    const bad = digits.find(k => [...draft[k].name].length > 3 || (draft[k].text && !draft[k].text.trim()));
    error.textContent = locked ? "config.json の keys を使用中のため保存できません" : bad ? `${bad} 番の名前は 3 字まで、送る文に空白だけは使えません` : "";
    save.disabled = locked || !!bad;
  }
  function showGroup(i) {
    group = i;
    find(".key-icons").innerHTML = Object.entries(icons).slice(i * 16, i * 16 + 16).map(([id, [title, path]]) =>
      `<button data-icon="${id}" aria-label="${title}" title="${title}">${path ? svg(path) : id}</button>`).join("");
    preview();
  }
  function edit(k) {
    selected = k;
    const a = draft[k];
    find("fieldset kbd").textContent = k;
    name.value = a.name;
    text.value = a.text;
    swap.value = "";
    for (const option of swap.options) option.disabled = option.value === k;
    showGroup(String(Math.max(0, Math.floor(Object.keys(icons).indexOf(a.icon) / 16))));
  }
  function reset() {
    draft = {};
    for (const k of digits) {
      const a = keys.quickButtons?.[k];
      const value = typeof keys[k] === "string" ? keys[k] : KEYS_DEFAULT[k];
      draft[k] = empty(value || fixed[k] || "");
      if (typeof a?.name === "string") draft[k].name = a.name;
      if (a && Object.hasOwn(icons, a.icon)) draft[k].icon = a.icon;
      if (a && Object.hasOwn(colors, a.tint)) draft[k].tint = a.tint;
    }
    edit("1");
  }
  reset();
  open.onclick = () => {
    dialog.showModal();
    find(".key-body").scrollTop = 0;
  };
  dialog.onkeydown = ev => {
    ev.stopPropagation();
    if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey || (ev.isComposing && ev.target.tagName === "BUTTON"))) ev.preventDefault();
  };
  dialog.oncancel = ev => { if (cancel.disabled) ev.preventDefault(); };
  dialog.onclose = () => { reset(); open.focus(); };
  cancel.onclick = () => dialog.close();
  dialog.onclick = ev => {
    const d = ev.target.closest("button")?.dataset;
    if (!d) return;
    if (d.slot || d.preview) edit(d.slot || d.preview);
    if (d.group) showGroup(d.group);
    for (const prop of ["icon", "tint"]) if (prop in d) {
      draft[selected][prop] = d[prop];
      preview();
    }
  };
  name.oninput = text.oninput = ev => {
    draft[selected][ev.target.name] = ev.target.value;
    preview();
  };
  swap.onchange = () => {
    const k = swap.value;
    if (!k) return;
    [draft[k], draft[selected]] = [effective(selected), effective(k)];
    if (!draft[selected].text) draft[selected] = empty(fixed[selected] || "");
    if (!draft[k].text) draft[k] = empty(fixed[k] || "");
    edit(k);
  };
  find(".key-clear").onclick = () => {
    draft[selected] = empty(fixed[selected] || "");
    edit(selected);
  };
  save.onclick = async () => {
    save.disabled = cancel.disabled = true;
    find(".key-body").inert = true;
    try {
      const res = await fetch("/keys", { method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify(Object.fromEntries(digits.map(k => [k, effective(k)]))) });
      if (!res.ok) throw new Error();
      keys = await res.json();
      renderKeys(keys);
      apply();
      renderChat();
      dialog.close();
    } catch {
      error.textContent = "保存できませんでした";
    } finally {
      find(".key-body").inert = false;
      save.disabled = cancel.disabled = false;
    }
  };
}
