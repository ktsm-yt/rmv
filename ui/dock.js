"use strict";
// スマホ: 操作を画面の下端の 1 本 (#dock) に集める。ハンバーガーメニュー ＋ ◀ ▶ とまとめ送信枠 (#tray) を #chat の中へ移し、#chat を下の欄にする (2026-11-13 user)。
// 押した時の処理は id で付くので、移しても変わらない。mermaid の CDN を待つ部品より前に済ませ、読み込み中に並びが跳ねないようにする
function placeNav() { // ◀ ▶ の置き場: 2 列の時はヘッダートップ (元の場所) / 赤ペン中はまとめ送信枠の最下段 / それ以外はスマホ下部バー。1 列ではどちらも左端 (スマホ下部バーとまとめ送信枠で位置が変わってちぐはぐだった、2026-11-13 user)
  const $ = (id) => document.getElementById(id), prev = $("prev"), next = $("next"), split = document.documentElement.classList.contains("split");
  // 右パネルの 1 行目 (送り先・文脈量・パネル展開トグル) は、1 列では最下段のモデル・エフォートと送信の間に置き、スマホ下部バーの送り先と同じ幅・同じ位置にする。開いたスマホ下部バーと同じ場所で閉じられる (上の行まで指を伸ばしていた、2026-11-13 user)
  const ch = $("chead"), dot = $("ddot"), wait = $("dwait");
  if (split) { if (ch.parentElement !== $("chat")) $("chat").insertBefore(ch, $("cwhy")); if (dot.parentElement !== $("dto")) { $("dto").prepend(dot); $("dto").append(wait); } }
  else {
    if (dot.parentElement !== ch) ch.append(dot, wait);
    const at = document.body.classList.contains("chat-closed") ? $("dock") : $("cbar");
    if (ch.parentElement !== at) at.insertBefore(ch, at.id === "dock" ? $("newbtn") : $("csend"));
  }
  const to = split ? $("bar") : document.body.classList.contains("pen") ? $("tray").querySelector(".row") : $("dock");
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
  dock.append($("newbtn"), $("ptoggle")); // ハンバーガーメニューはスマホ下部バーの右端。＋ はその左で、サイドバーを開いている間だけ出す (2026-11-13 user)
  $("chat").prepend(dock);
  $("chat").append($("tray"));
  placeNav();
  new MutationObserver(placeNav).observe(document.body, { attributes: true, attributeFilter: ["class"] }); // 右パネルの開閉 (chat-closed) で送り先の部品をスマホ下部バー ⇄ 最下段へ移す
}
