"use strict";
// 画面の型 = html / body の状態 class 17 個 (docs/rebuild/screen-modes.md)。付け外しと、UA・innerWidth・visualViewport を読むのはこのファイルだけ。
// head で同期に読むので、頂上では定義だけで DOM に触らない (test/ui-mode.test.ts が字をそのまま評価する)
// 正本は DOM の class: 試験が class を直に書くので、JS 側に覚えない
const HTML_CLASSES = ["mob", "proj-left", "wide", "xs", "split", "narrow", "zoomed", "kbd", "hid", "sswap"];
const BODY_CLASSES = ["proj-closed", "chat-closed", "side-open", "rp-margin", "pen", "dsend", "new-open"];

// スマホ (mobile UA) は幅に関係なく html.narrow。対応は Firefox 系・Chromium 系のスマホ表示だけ (『PC 版サイト』表示は対象外)
// html.narrow は PC の細い幅 (サイドパネル) と共用なので、スマホだけの直しは html.mob に載せる
const isMobileUA = /Android|iPhone|iPad|Mobile/.test(navigator.userAgent);
// 案内の文字だけの値で、受けるのはどの OS でも ⌘+Enter と Ctrl+Enter の両方。rmv の動く OS でなく、ブラウザの動く OS で見る
const SEND_KEY = /Mac/.test(navigator.platform) ? "⌘+Enter" : "Ctrl+Enter";
// @media は html の zoom を見ないので、幅は拡大率で割って測り、CSS 側は html.wide / html.xs で分ける
const pageWidth = () => innerWidth / (+document.documentElement.style.zoom || 1);
// スマホを 2 列 (html.split) にする幅。Fold の閉じた画面は Soul・Chrome 555 / Waterfox 624、開いた画面は短い辺でも 821 なので、その間
// ponytail: 端末の表示サイズ設定で倍率が変わると幅も動く。閉じた画面が 720 を超える設定にしたら、端末の画素数 (screen.width × devicePixelRatio) で判定する形に変える
const MOB_SPLIT_MIN = 720;
const SIDE_MIN = 360; // 広い幅でサイドチャットを余白に重ねる最小の余白 (ズームを掛けた後)。足りない時は本文エリアと入れ替える (html.sswap)

// c = 今の class ({ 名前: 真偽 })、ev = 起きた事、mobile = スマホの UA。返すのは次の class。DOM も localStorage も読まない
// 排他は強制しない: 幅で毎回決め直すと、狭い幅・2 列の切り替えの時だけ畳む作りが変わる
function screenStep(c, ev, mobile) {
  const n = { ...c }, set = (o) => Object.assign(n, o);
  switch (ev.type) {
    case "boot":
      return set({ mob: mobile, "proj-left": !mobile && ev.side === "left" }); // スマホでは PC の左右の設定を使わない
    case "width": { // 起動時・resize・拡大率の変更
      const split = mobile && ev.w >= MOB_SPLIT_MIN;
      set({ wide: !mobile && ev.w >= 900, xs: mobile || ev.w < 600 }); // スマホは幅が広くても PC の 3 列にせず、2 列の時も余白を狭い幅と同じに詰める
      if (split !== c.split) set({ split, "chat-closed": !split }); // Fold の開閉: 2 列では右パネルを出したまま、1 列に戻ったらスマホ下部バーに畳む
      // PC は重ねるサイドバーを畳んで始め、900 以上に戻ると保存値を読む。
      if (!mobile && (ev.force || n.wide !== c.wide)) {
        set({ "proj-closed": !n.wide || (ev.projR !== undefined && ev.projR !== "open") });
      }
      return n;
    }
    case "narrow": {
      if (!mobile) return set({ narrow: ev.w < 700 });
      return set({ narrow: true, "proj-closed": ev.force || !c.narrow || c["proj-closed"] });
    }
    case "chat-init": // スマホは返事を先に見せるため毎回畳んで始める (2 列の時は出したまま)
      return set({ "chat-closed": mobile ? !c.split : ev.chatOpen === "0" });
    case "vv": // kbd = 欄に焦点があり、この幅で見た最大より 120px 以上低い (アドレスバーの出入りは 60px 前後)
      return set({ zoomed: ev.scale > 1.02, kbd: ev.h < ev.maxH - 120 && !!ev.typing });
    case "hidden": return set({ hid: !!ev.hidden }); // 隠れている間は裏で待ちの明滅を止める
    case "composer": return set({ "chat-closed": !ev.open && !c["chat-closed"] });
    case "chead": { // toggle = パネル展開トグル (#ctoggle) を押した
      if (c.wide && !ev.toggle) return n;
      return set({ "chat-closed": !c["chat-closed"] });
    }
    case "pick": return mobile && !ev.same && !c.split ? set({ "chat-closed": true }) : n; // スマホ 1 列で送信先リストから別の会話を選んだ: 右パネルごと閉じて返事を見せる
    case "plist-row": {
      const close = mobile || (!c.wide && ev.session);
      return close ? set({ "proj-closed": true }) : n;
    }
    case "ptoggle": return set({ "proj-closed": !c["proj-closed"] });
    case "pside": return mobile ? n : set({ "proj-left": !c["proj-left"] });
    case "outside": return mobile ? set({ "proj-closed": true }) : n;
    case "newbtn": return mobile ? set({ "proj-closed": true }) : n;
    case "new-open": return set({ "new-open": true });
    case "new-close": return set({ "new-open": false });
    case "back-proj": return set({ "proj-closed": true });
    case "back-chat": return set({ "chat-closed": true });
    case "side": // w = 広い幅で余白に重ねた時の #side の幅 (main の幅から計算、拡大率で割った値)、tab = 見ているサイドチャットタブ (0 = メイン)
      // w は #side を測らない (入れ替えると #side が広がり、境目で行き来する)
      return set({ "side-open": ev.tab > 0, sideOn: true, sswap: !!c.wide && ev.w < SIDE_MIN });
    case "margin": return set({ "rp-margin": c.wide && ev.pins > 0 && !ev.fallback }); // fallback = 余白に置けなかった行メモの数
    case "tray": // pen = まとめ送信枠を開いた状態、dsend = 1 列で行メモを段の下に出した状態
      return set({ pen: ev.shown && !ev.penFold, dsend: ev.shown && ev.penFold && !c.split });
    case "pin-open": return ev.penFold ? set({ "chat-closed": true }) : n; // 右パネルを開いていたら畳んでスマホ下部バーに戻す
  }
  throw new Error(`rmvScreen: 知らない出来事 ${ev.type}`);
}

// 好みの保存値の一覧 (端末ごとの localStorage)。読み書きは getPref・setPref で通す
// 鍵の名前と字の形は変えない (前の版で保存した値をそのまま読む)。label は設定メニューの短い説明
// 字の項目は初期値でも書き、数の項目は初期値の時に消す。PC だけ・広い幅だけ覚える等の条件は書く所が決める
const PREFS = {
  zoom: { key: "rmx.zoom", type: "number", def: 1, label: "画面の拡大率 (Ctrl + / - / 0)" },
  replyFont: { key: "rmx.replyFont", type: "number", def: 1, label: "スマホで本文エリアの字の大きさ (2 本指で広げる / 狭める)" },
  ttsRate: { key: "rmx.ttsRate", type: "string", def: "2", label: "読み上げの速さ (🔊 の隣)" },
  side: { key: "rmx.side", type: "string", def: "right", label: "サイドバーを左右どちらに置くか (⇆。PC だけ)" },
  projR: { key: "rmx.projR", type: "string", def: "closed", label: "サイドバーを開いておくか (幅 900px 以上の PC)" },
  chatOpen: { key: "rmx.chat.open", type: "string", def: "1", label: "右パネルを開いておくか (パネル展開トグル。PC だけ)" },
  chatLives: { key: "rmx.chat.lives", type: "string", def: "0", label: "稼働リストの会話の行を開いておくか (PC だけ)" },
  menuHeight: { key: "rmx.menuHeight", type: "string", def: "normal", label: "メニューの高さ" },
  listSpacing: { key: "rmx.listSpacing", type: "string", def: "normal", label: "送信先リストの間隔" },
  projDead: { key: "rmx.proj.dead", type: "string", def: "hide", label: "終了したものも表示するか (サイドバーの末尾)" },
  collapsedFolders: { key: "rmx.tree.closed", type: "string", def: "[]", label: "サイドバーで畳んだフォルダ" },
  chipOrder: { key: "rmx.chat.order", type: "string", def: "new", label: "送信先リストの並び (新しい順 / herdr の pane の位置の順。並び順トグル、サイドバーの末尾)" },
};
// 無い・空・数でない時は初期値。localStorage が読めない時は undefined (サイドバーの開閉はこれを保存なしと分け、開く)
function getPref(name) {
  const p = PREFS[name];
  let v;
  try { v = localStorage.getItem(p.key); } catch { return undefined; }
  return p.type === "number" ? +v || p.def : v || p.def;
}
let prefWriteFailed = false;
function setPref(name, v) {
  const p = PREFS[name];
  try {
    if (p.type === "number" && v === p.def) localStorage.removeItem(p.key);
    else localStorage.setItem(p.key, v);
    prefWriteFailed = false;
  } catch { prefWriteFailed = true; }
}
function rmvScreen(ev) {
  const h = document.documentElement.classList, b = document.body.classList, c = {};
  for (const k of HTML_CLASSES) c[k] = h.contains(k);
  for (const k of BODY_CLASSES) c[k] = b.contains(k);
  const n = screenStep(c, ev, isMobileUA);
  for (const k of HTML_CLASSES) if (n[k] !== c[k]) h.toggle(k, n[k]);
  for (const k of BODY_CLASSES) if (n[k] !== c[k]) b.toggle(k, n[k]);
  // サイドバーを列として開く幅だけ、開閉を覚える。
  const docked = !isMobileUA && c.wide;
  if (ev.type === "ptoggle" && docked) setPref("projR", n["proj-closed"] ? "closed" : "open");
  if (ev.type === "pside" && !isMobileUA) setPref("side", n["proj-left"] ? "left" : "right");
  if (ev.type === "chead" && !isMobileUA && n["chat-closed"] !== c["chat-closed"]) setPref("chatOpen", n["chat-closed"] ? "0" : "1");
  return n;
}

let navReady = false; // ui/dock.js の buildDock() が済んだ印。起動時の applyWidth は #prev・#chead より前に走る
function applyWidth(force) {
  const h = document.documentElement.classList, w = pageWidth(), wide = h.contains("wide"), split = h.contains("split");
  const projR = getPref("projR");
  rmvScreen({ type: "width", w, force, projR });
  if (split !== h.contains("split")) {
    if (navReady) placeNav();
    document.dispatchEvent(new Event("rmx-split")); // 行メモの置き場も替わる (2 列は右パネルのまとめ送信枠、1 列は段の下)
  }
  rmvScreen({ type: "narrow", w, force });
  if (wide !== h.contains("wide")) document.dispatchEvent(new Event("rmx-wide"));
  if (location.hash.includes("dbg")) sendDbg();
}
// #dbg 付きで開いた時だけ、幅の判定に使った値をサーバーの state/dbg.jsonl へ送る (Soul は外から覗けない)
function sendDbg() {
  const vv = window.visualViewport, mq = (q) => matchMedia(q).matches;
  const v = { inner: [innerWidth, innerHeight], outer: [outerWidth, outerHeight], screen: [screen.width, screen.height], avail: [screen.availWidth, screen.availHeight],
    vv: vv && [vv.width, vv.height, vv.scale], dpr: devicePixelRatio, zoom: document.documentElement.style.zoom || "", page: pageWidth(), orient: screen.orientation?.type,
    dw555: mq("(max-device-width: 600px)"), cls: document.documentElement.className };
  fetch("/dbg", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(v) }).catch(() => {});
}
// Chrome のサイドパネルでは Cmd +/- がタブ側の拡大に取られるので、拡大率は rmv 自身で持つ
function setPageZoom(z) {
  z = Math.min(2, Math.max(0.5, Math.round(z * 10) / 10)) || 1;
  document.documentElement.style.zoom = z === 1 ? "" : z;
  document.documentElement.style.setProperty("--z", z); // html の zoom は 100dvh にも掛かるので、CSS がこの値で割り戻す (しないと本文が枠より高くなる)
  setPref("zoom", z);
  applyWidth();
}

// 描画前に型を決める (ちらつき防止)。body の頭で 1 回呼ぶ
function rmvBoot() {
  rmvScreen({ type: "boot", side: getPref("side") });
  applyWidth(true);
  addEventListener("resize", () => applyWidth());
  rmvScreen({ type: "chat-init", chatOpen: getPref("chatOpen") });
  setPageZoom(getPref("zoom") ?? 1);
  // 高さを実際に見えている範囲に合わせる。100dvh だけでは下に置いたアドレスバーと送信が重なる
  if (isMobileUA && window.visualViewport) {
    // 焦点 (:focus) だけで並びを変えると、送信や 📎 を押す指で焦点が外れた瞬間に並びが動くので、高さで見る
    // ピンチで拡大すると vv.height は倍率の分だけ縮むので、vv.scale を掛け戻してキーボードとアドレスバーの分だけを拾う。幅は拡大で動かない innerWidth で見る
    let maxH = 0, lastW = 0;
    const fit = () => {
      const vv = visualViewport;
      if (innerWidth !== lastW) { lastW = innerWidth; maxH = 0; }
      const h = vv.height * vv.scale;
      maxH = Math.max(maxH, h);
      rmvScreen({ type: "vv", scale: vv.scale, h, maxH, typing: !!document.activeElement?.matches?.("textarea, input") });
      document.documentElement.style.setProperty("--vvh", `${h}px`);
      requestAnimationFrame(() => { const a = document.activeElement; a?.closest?.("#reply .pin")?.scrollIntoView({ block: "nearest" }); /* nearest なので刺した段は行メモの上に残り、両方入らない時は行メモを優先 */ if (a?.matches?.("textarea, input") && a.closest("#chat")) { a.closest("#tray")?.querySelector(".row")?.scrollIntoView({ block: "nearest" }); a.scrollIntoView({ block: "nearest" }); } }); // まとめ送信枠は『送信』も見せ、両方入らない時は書いている欄を優先 (欄だけ送るとボタンがキーボードの裏に残る)
    };
    visualViewport.addEventListener("resize", fit);
    fit();
  }
}
