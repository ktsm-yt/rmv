"use strict";
// 画面の型 = html / body の状態 class 19 個 (docs/rebuild/screen-modes.md)。付け外しと、UA・innerWidth・visualViewport を読むのはこのファイルだけ。
// head で同期に読む。頂上では定義だけで DOM に触らない (test/ui-mode.test.ts が字をそのまま評価する)。描画の前に index.html の rmvBoot() が付ける
// 正本は DOM の class: rmvScreen が毎回 classList から今の値を読み、screenStep が次を決め、変わった class だけを並びの順に書く (試験が class を直に書くので、JS 側に覚えない)
const HTML_CLASSES = ["mob", "proj-left", "wide", "xs", "split", "narrow", "zoomed", "kbd", "hid", "sswap"];
const BODY_CLASSES = ["proj-closed", "proj-peek", "chat-closed", "to-open", "side-open", "rp-margin", "pen", "dsend", "new-open"];

// スマホ (mobile UA) は幅に関係なく狭い幅と同じ並びにする。CSS 側は html.narrow。対応は Firefox 系・Chromium 系のスマホ表示だけ (『PC 版サイト』表示の Soul 向けの直しは 2026-11-15 に外した、user「firefox, chromium 系だけ対応にする」)
// スマホだけの並び・大きさは html.mob で分ける。html.narrow は PC の細い幅 (サイドパネル) と共用なので、スマホ用の直しを載せると PC も変わる (2026-11-13 user)
const isMobileUA = /Android|iPhone|iPad|Mobile/.test(navigator.userAgent);
// 案内に書く送信のキー。受けるのはどの OS でも ⌘+Enter と Ctrl+Enter の両方で、文字だけ手元のキーボードに合わせる (rmv の動く OS でなく、ブラウザの動く OS で見る)
const SEND_KEY = /Mac/.test(navigator.platform) ? "⌘+Enter" : "Ctrl+Enter";
// 幅は Ctrl + の拡大率で割って測る。@media は html の zoom を見ないので、拡大すると狭いのに 3 列のままだった (2026-10-31 user、Zen のサイドバー)
// CSS 側は html.wide (>= 900px) / html.xs (< 600px)
const pageWidth = () => innerWidth / (+document.documentElement.style.zoom || 1);
// スマホで左に本文エリア・右に右パネルの 2 列にする幅 (html.split)。変えるのはここだけ
// Fold 実機 (2026-11-14 adb で実測): 閉じた画面は Soul・Chrome 555 / Waterfox 624 (画面の倍率を 2.25 でなく 2 で扱う)、開いた画面は短い辺でも 821。
// 600 では Waterfox の閉じた画面が 2 列になっていたので、間の 720 にする
// ponytail: 端末の表示サイズ設定で倍率が変わると幅も動く。閉じた画面が 720 を超える設定にしたら、端末の画素数 (screen.width × devicePixelRatio) で判定する形に変える
const MOB_SPLIT_MIN = 720;
const SIDE_MIN = 360; // 広い幅: 余白 (ズームを掛けた後) がこの幅以上なら余白に重ねる。足りない時は中・狭い幅と同じく本文エリアと入れ替える (html.sswap)

// c = 今の class ({ 名前: 真偽 })、ev = 起きた事、mobile = スマホの UA。返すのは次の class。DOM も localStorage も読まない
// 排他は強制しない: 今のコードと同じ出来事の時だけ同じ書き換えをする (幅で毎回決め直すと、狭い幅・2 列の切り替えの時だけ畳む作りが変わる)
function screenStep(c, ev, mobile, newLook = false) {
  const n = { ...c }, set = (o) => Object.assign(n, o);
  const newDesktop = newLook && !mobile;
  switch (ev.type) {
    case "boot": // 起動時 1 回
      return set({ mob: mobile, "proj-left": !mobile && ev.side === "left" }); // 列の左右 (⇆)。スマホはサイドバーごと出さないので、前に覚えた左も使わない
    case "width": { // 幅 (pageWidth) を測った時: 起動時・resize・拡大率の変更
      const split = mobile && ev.w >= MOB_SPLIT_MIN;
      set({ wide: !mobile && ev.w >= 900, xs: mobile || ev.w < 600 }); // スマホは幅が広くても PC の 3 列にしない (並びは html.mob の規則だけで決める)。スマホは 2 列の時も余白を狭い幅と同じに詰める
      if (split !== c.split) set({ split, "chat-closed": !split, "to-open": false }); // Fold の開閉: 2 列では右パネルを出したまま、1 列に戻ったらスマホ下部バーに畳む
      // 新しい見た目の PC は重ねるサイドバーを畳んで始め、900 以上に戻ると保存値を読む。
      if (newDesktop && (ev.force || n.wide !== c.wide)) {
        set({ "proj-closed": !n.wide || (ev.projR !== undefined && ev.projR !== "open") });
      }
      return n;
    }
    case "narrow": { // 列の開閉の既定。狭い幅 (< 700px) とスマホは畳む、広い幅は保存した選択 (projR、保存なしは畳む、localStorage が読めない時は開く)。起動時 (force) と狭いかが変わった時だけ
      const narrow = mobile || ev.w < 700;
      if (newDesktop) return set({ narrow });
      return ev.force || narrow !== c.narrow ? set({ narrow, "proj-closed": narrow || (ev.projR !== undefined && ev.projR !== "open") }) : n;
    }
    case "chat-init": // 右パネルの開閉。スマホは毎回畳んで始める (返事を先に見せる、2026-11-11 user。畳む先はスマホ下部バー、2 列の時は出したまま)。PC は覚えた開閉 (既定は開)
      return set({ "chat-closed": mobile ? !c.split : ev.chatOpen === "0" });
    case "pointer": // ホバー展開: ハンバーガーメニュー ＋ ⇆ (#phead) にマウスが乗ったら開き、広がったサイドバーから出たら閉じる。タッチは対象外 (ハンバーガーメニューを押す)
      if (newDesktop) return n;
      if (ev.mouse && ev.phead) return set({ "proj-peek": true });
      return ev.proj ? n : set({ "proj-peek": false });
    case "pointer-leave": return set({ "proj-peek": false });
    case "vv": // スマホの見えている高さ。kbd = 欄に焦点があり、この幅で見た最大より 120px 以上低い (アドレスバーの出入りは 60px 前後)
      return set({ zoomed: ev.scale > 1.02, kbd: ev.h < ev.maxH - 120 && !!ev.typing });
    case "hidden": return set({ hid: !!ev.hidden }); // 隠れている間は裏で待ちの明滅を止める
    case "composer": return set({ "chat-closed": !ev.open && !c["chat-closed"], "to-open": false });
    case "chead": { // #chead を押した。toggle = パネル展開トグル (#ctoggle) を押した
      if (mobile && c["chat-closed"]) return set({ "chat-closed": false, "to-open": true }); // スマホ 1 列のスマホ下部バー: どこを押しても送信先リストまで開く
      if (mobile && !ev.toggle) return c.split ? n : set({ "to-open": !c["to-open"] }); // スマホ: 行 = 送信先リストの開閉、畳むのは右端のパネル展開トグル (2 列の時は送信先リストも右パネルも出したまま)
      const barToggle = newDesktop ? !c.wide : c.narrow;
      if (!barToggle && !ev.toggle) return n;
      return set({ "chat-closed": !c["chat-closed"], "to-open": false });
    }
    case "dto": return c.split ? n : set({ "chat-closed": false, "to-open": true }); // スマホ下部バーの送り先: 送信先リストまで 1 回で開く (2026-11-13 user)。2 列は送信先リストが出たままなので何もしない (キーボードで押すと右パネルが崩れた)
    case "pick": return mobile && !ev.same && !c.split ? set({ "chat-closed": true, "to-open": false }) : n; // スマホ 1 列で送信先リストから別の会話を選んだ: 右パネルごと閉じて返事を見せる (rmv-nw4)。同じ行・2 列・PC は何もしない
    case "plist-row": {
      const close = newDesktop ? !c.wide && ev.session : c.narrow;
      return set({ ...(close && { "proj-closed": true }), "proj-peek": false });
    }
    case "ptoggle": return set({ "proj-peek": false, "proj-closed": !c["proj-closed"] }); // ホバーで開いた分はハンバーガーメニューで閉じる
    case "pside": return mobile ? n : set({ "proj-left": !c["proj-left"] }); // スマホは列の左右を持たない (起動時と同じ。#phead も出さない)
    case "outside": return mobile ? set({ "proj-closed": true }) : n; // スマホ: 重ねたサイドバーは外を押すと閉じる
    case "newbtn": return mobile ? set({ "proj-closed": true }) : n;
    case "new-open": return set({ "new-open": true });
    case "new-close": return set({ "new-open": false });
    case "new-pick": return set({ "proj-peek": false });
    case "back-proj": return set({ "proj-closed": true }); // スマホの戻る: 開いた列を閉じる
    case "back-chat": return set({ "chat-closed": true, "to-open": false }); // スマホの戻る: 1 列の右パネルを畳む
    case "side": // サイドチャットタブ: w = 広い幅で余白に重ねた時の #side の幅 (main の幅から計算、拡大率で割った値)、tab = 見ているサイドチャットタブ (0 = メイン)。サイドチャットタブ (#side.on) はいつも出す
      // 広い幅で余白 360 以上は余白に重ねる。足りない時 (sswap) と中・狭い幅・スマホは本文エリアと入れ替える。w は #side を測らない (入れ替えると #side が広がり、境目で行き来するため、item 257)
      return set({ "side-open": ev.tab > 0, sideOn: true, sswap: !!c.wide && ev.w < SIDE_MIN });
    case "margin": return set({ "rp-margin": c.wide && ev.pins > 0 && !ev.fallback }); // 広い幅で行メモがあり、余白に置けなかった物 (fallback) が 0 (効く CSS は広い幅だけ。スマホ 1 列の段の下の行メモでは付けない)。赤メモを出さない行メモだけの時も、下のまとめ送信枠は 1 行に畳む
    case "tray": // スマホのまとめ送信枠: shown = 行メモがある、penFold = 畳んでいる (スマホ下部バーに『赤N』)。スマホ下部バーの送信 (dsend) は 1 列の畳んだ間だけ
      return set({ pen: ev.shown && !ev.penFold, dsend: ev.shown && ev.penFold && !c.split });
    case "pin-open": return ev.penFold ? set({ "chat-closed": true, "to-open": false }) : n; // 行メモを付けた: 右パネルを開いていたら畳んでスマホ下部バーに戻す
  }
  throw new Error(`rmvScreen: 知らない出来事 ${ev.type}`);
}

// 好みの保存値の一覧 (端末ごとの localStorage)。読み書きは getPref・setPref でこの一覧を通す。項目を足す時はここに 1 行足す
// 値は保存する字のまま持つ (鍵の名前と字の形は変えない。前の版で保存した値をそのまま読むため)。label は設定メニューに出す時の短い説明
// 字の項目は初期値でも字で書き、数の項目は初期値の時に消す (前の版と同じ)。PC だけ・広い幅だけ覚える等の条件は書く所が決める
const PREFS = {
  zoom: { key: "rmx.zoom", type: "number", def: 1, label: "画面の拡大率 (Ctrl + / - / 0)" },
  replyFont: { key: "rmx.replyFont", type: "number", def: 1, label: "スマホで本文エリアの字の大きさ (2 本指で広げる / 狭める)" },
  ttsRate: { key: "rmx.ttsRate", type: "string", def: "2", label: "読み上げの速さ (🔊 の隣)" },
  side: { key: "rmx.side", type: "string", def: "right", label: "サイドバーを左右どちらに置くか (⇆。PC だけ)" },
  projR: { key: "rmx.projR", type: "string", def: "closed", label: "サイドバーを開いておくか (今の見た目は幅 700px 以上、新しい見た目は 900px 以上の PC)" },
  chatOpen: { key: "rmx.chat.open", type: "string", def: "1", label: "右パネルを開いておくか (パネル展開トグル。PC だけ)" },
  chatLives: { key: "rmx.chat.lives", type: "string", def: "0", label: "稼働リストの会話の行を開いておくか (PC だけ)" },
  menuHeight: { key: "rmx.menuHeight", type: "string", def: "normal", label: "メニューの高さ" },
  listSpacing: { key: "rmx.listSpacing", type: "string", def: "normal", label: "送信先リストの間隔" },
  projDead: { key: "rmx.proj.dead", type: "string", def: "hide", label: "終了したものも表示するか (サイドバーの末尾)" },
  collapsedFolders: { key: "rmx.tree.closed", type: "string", def: "[]", label: "サイドバーで畳んだフォルダ" },
  chipOrder: { key: "rmx.chat.order", type: "string", def: "new", label: "送信先リストの並び (新しい順 / herdr の pane の位置の順。並び順トグル、サイドバーの末尾)" },
  look: { key: "rmx.look", type: "string", def: "new", label: "見た目 (標準は新。アドレスの末尾に ?look=new / ?look=old)" },
};
// 保存した値 (数の項目は数)。無い・空・数でない時は初期値。localStorage が読めない時は undefined (サイドバーの開閉はこれを保存なしと分け、開く)
function getPref(name) {
  const p = PREFS[name];
  let v;
  try { v = localStorage.getItem(p.key); } catch { return undefined; }
  return p.type === "number" ? +v || p.def : v || p.def;
}
function setPref(name, v) {
  const p = PREFS[name];
  try { p.type === "number" && v === p.def ? localStorage.removeItem(p.key) : localStorage.setItem(p.key, v); } catch {}
}
// 画面に当てる口: 出来事を渡すと、変わった class だけを同期で付け外しし、覚える設定を保存して、次の class を返す
function rmvScreen(ev) {
  const h = document.documentElement.classList, b = document.body.classList, c = {};
  for (const k of HTML_CLASSES) c[k] = h.contains(k);
  for (const k of BODY_CLASSES) c[k] = b.contains(k);
  const newLook = document.documentElement.dataset.look === "new";
  const n = screenStep(c, ev, isMobileUA, newLook);
  for (const k of HTML_CLASSES) if (n[k] !== c[k]) h.toggle(k, n[k]);
  for (const k of BODY_CLASSES) if (n[k] !== c[k]) b.toggle(k, n[k]);
  // サイドバーを列として開く幅だけ、開閉を覚える。
  const docked = newLook && !isMobileUA ? c.wide : !c.narrow;
  if (ev.type === "ptoggle" && docked) setPref("projR", n["proj-closed"] ? "closed" : "open");
  if (ev.type === "pside" && !isMobileUA) setPref("side", n["proj-left"] ? "left" : "right");
  if (ev.type === "chead" && !isMobileUA && n["chat-closed"] !== c["chat-closed"]) setPref("chatOpen", n["chat-closed"] ? "0" : "1");
  return n;
}

const mobileNewLook = () => isMobileUA && document.documentElement.dataset.look === "new";
let navReady = false; // ui/dock.js の buildDock() が済んだ (placeNav が呼べる)。起動時の applyWidth は #prev・#chead より前に走る
function applyWidth(force) {
  const h = document.documentElement.classList, w = pageWidth(), wide = h.contains("wide"), split = h.contains("split");
  const projR = getPref("projR");
  rmvScreen({ type: "width", w, force, projR });
  if (split !== h.contains("split")) {
    if (navReady) placeNav();
    document.dispatchEvent(new Event("rmx-split")); // 行メモの置き場も替える (2 列は右パネルのまとめ送信枠、1 列は段の下)
  }
  rmvScreen({ type: "narrow", w, force, projR });
  if (wide !== h.contains("wide")) document.dispatchEvent(new Event("rmx-wide"));
  if (location.hash.includes("dbg")) sendDbg(); // 幅が変わるたび (Fold の開閉を含む) 値を残す
}
// #dbg 付きで開いた時だけ、幅の判定に使った値をサーバーの state/dbg.jsonl へ送る。Soul は外から覗けないので画面の側から送らせる (2026-11-14)
function sendDbg() {
  const vv = window.visualViewport, mq = (q) => matchMedia(q).matches;
  const v = { inner: [innerWidth, innerHeight], outer: [outerWidth, outerHeight], screen: [screen.width, screen.height], avail: [screen.availWidth, screen.availHeight],
    vv: vv && [vv.width, vv.height, vv.scale], dpr: devicePixelRatio, zoom: document.documentElement.style.zoom || "", page: pageWidth(), orient: screen.orientation?.type,
    dw555: mq("(max-device-width: 600px)"), cls: document.documentElement.className };
  fetch("/dbg", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(v) }).catch(() => {});
}
// 画面の拡大率 (Ctrl + / - / 0)。Chrome のサイドパネルでは Cmd +/- がタブ側の拡大に取られるので rmv 自身で持つ。localStorage "rmx.zoom" に覚える
function setPageZoom(z) {
  z = Math.min(2, Math.max(0.5, Math.round(z * 10) / 10)) || 1;
  document.documentElement.style.zoom = z === 1 ? "" : z;
  document.documentElement.style.setProperty("--z", z); // html の zoom は 100dvh にも掛かり、本文が枠より高くなって外側にもスクロールが出ていた (2026-10-31 user、Zen / Chrome とも)
  setPref("zoom", z);
  applyWidth();
}

// 描画前に型を決める (ちらつき防止)。body の頭で 1 回呼ぶ。幅が変わった時も applyWidth を呼ぶ
function rmvBoot() {
  // 見た目を最初の描画より前に決める。今回の表示は URL の字 → 保存した値 → 標準 (新) の順。知らない字は無視して保存しない
  // 保存に失敗しても今回は URL の見た目で出す。新の規則は ui/look-new.css に html[data-look="new"] で書く
  const q = new URLSearchParams(location.search).get("look");
  const specified = q === "new" || q === "old";
  const look = specified ? q : getPref("look");
  if (specified) setPref("look", q);
  // 保存値が読めない場合や未知の値でも標準で開く。
  if (look !== "old") document.documentElement.dataset.look = "new";
  rmvScreen({ type: "boot", side: getPref("side") });
  applyWidth(true);
  addEventListener("resize", () => applyWidth());
  // この script は #proj より前にあるので document で受ける
  document.addEventListener("pointerover", (e) => {
    const t = e.target instanceof Element ? e.target : null;
    rmvScreen({ type: "pointer", mouse: e.pointerType === "mouse", phead: !!t?.closest("#phead"), proj: !!t?.closest("#proj") });
  });
  document.documentElement.addEventListener("pointerleave", () => rmvScreen({ type: "pointer-leave" }));
  rmvScreen({ type: "chat-init", chatOpen: getPref("chatOpen") });
  setPageZoom(getPref("zoom") ?? 1);
  // スマホ: 高さを実際に見えている範囲 (キーボードと下に置いたアドレスバーを除く) に合わせる。100dvh だけでは下のアドレスバーと赤ペンの送信が重なった
  if (isMobileUA && window.visualViewport) {
    // キーボードが出て高さが縮んだ後、書いている欄 (赤メモ・パネル入力欄) が右パネルの中で隠れていたら見える所へ送る (2026-11-13 user)
    // 焦点 (:focus) だけで並びを変えると、送信や 📎 を押す指で焦点が外れた瞬間に並びが動く。高さで見れば、戻るボタンでキーボードだけ閉じた時にも元に戻る。焦点の出入りだけでは測り直さない
    // ピンチで拡大すると vv.height は倍率の分だけ縮む。そのまま使うと画面の高さが縮み、スマホ下部バーが画面の途中に浮いた (2026-11-15 user)。
    // 拡大分 (vv.scale) を掛け戻し、キーボードとアドレスバーの分だけを拾う。幅は拡大で動かない innerWidth で見る
    let maxH = 0, lastW = 0;
    const fit = () => {
      const vv = visualViewport;
      if (innerWidth !== lastW) { lastW = innerWidth; maxH = 0; }
      const h = vv.height * vv.scale;
      maxH = Math.max(maxH, h);
      rmvScreen({ type: "vv", scale: vv.scale, h, maxH, typing: !!document.activeElement?.matches?.("textarea, input") });
      document.documentElement.style.setProperty("--vvh", `${h}px`);
      requestAnimationFrame(() => { const a = document.activeElement; a?.closest?.("#reply .pin")?.scrollIntoView({ block: "nearest" }); /* 段の下の行メモは 1 行ごと見える所まで本文エリアを寄せる。nearest なので刺した段は行メモの上に残り、両方入らない時は行メモを優先 */ if (a?.matches?.("textarea, input") && a.closest("#chat")) { a.closest("#tray")?.querySelector(".row")?.scrollIntoView({ block: "nearest" }); a.scrollIntoView({ block: "nearest" }); } }); // まとめ送信枠は欄の下の『コピー / 送信』も見せる (欄だけ送るとボタンがキーボードの裏に残った、2026-11-13 user)。狭くて両方入らない時は書いている欄を優先
    };
    visualViewport.addEventListener("resize", fit);
    fit();
  }
}
