import { expect, test } from "bun:test";

// 画面の型 (html / body の状態 class) を決める ui/mode.js の screenStep を、画面が読むファイルの字そのまま評価して確かめる (docs/rebuild/screen-modes.md)
const src = await Bun.file(`${import.meta.dir}/../ui/mode.js`).text();
const { screenStep, HTML_CLASSES, BODY_CLASSES } = new Function("navigator", `${src}; return { screenStep, HTML_CLASSES, BODY_CLASSES }`)({ userAgent: "" });

type C = Record<string, boolean>;
const ALL: string[] = [...HTML_CLASSES, ...BODY_CLASSES];
const on = (c: C) => ALL.filter((k) => c[k]).sort();
const step = (c: C, ev: object, mobile: boolean, newLook = false): C => screenStep(c, ev, mobile, newLook);
// rmvBoot と同じ順 (setPageZoom の 2 回目の applyWidth と fit は、同じ幅では何も変えない)
const boot = (w: number, mobile: boolean, saved: { side?: string; projR?: string; chatOpen?: string } = {}, newLook = false) => {
  let c: C = Object.fromEntries(ALL.map((k) => [k, false]));
  c = step(c, { type: "boot", side: saved.side ?? null }, mobile, newLook);
  const event = { w, force: true, projR: saved.projR ?? null };
  c = step(c, { type: "width", ...event }, mobile, newLook);
  c = step(c, { type: "narrow", ...event }, mobile, newLook);
  return step(c, { type: "chat-init", chatOpen: saved.chatOpen ?? null }, mobile, newLook);
};
const resize = (c: C, w: number, mobile: boolean, projR: string | null = null, newLook = false) =>
  step(step(c, { type: "width", w, projR }, mobile, newLook), { type: "narrow", w, projR }, mobile, newLook);

test("19 個の class を 2 つの並びで持つ", () => {
  expect(HTML_CLASSES.length).toBe(10);
  expect(BODY_CLASSES.length).toBe(9);
  expect(new Set(ALL).size).toBe(19);
});

test("6 つの幅の型 (起動時)", () => {
  expect(on(boot(1280, false))).toEqual(["proj-closed", "wide"]);
  expect(on(boot(650, false))).toEqual(["narrow", "proj-closed"]);
  expect(on(boot(500, false))).toEqual(["narrow", "proj-closed", "xs"]);
  expect(on(boot(800, false))).toEqual(["proj-closed"]); // 700〜899 の PC は 2 列の素の形
  expect(on(boot(360, true))).toEqual(["chat-closed", "mob", "narrow", "proj-closed", "xs"]);
  expect(on(boot(820, true))).toEqual(["mob", "narrow", "proj-closed", "split", "xs"]);
});

test("幅の境目 599/600・699/700・719/720・899/900", () => {
  const has = (c: C, k: string) => c[k];
  expect(has(boot(599, false), "xs")).toBe(true);
  expect(has(boot(600, false), "xs")).toBe(false);
  expect(has(boot(699, false), "narrow")).toBe(true);
  expect(has(boot(700, false), "narrow")).toBe(false);
  expect(has(boot(899, false), "wide")).toBe(false);
  expect(has(boot(900, false), "wide")).toBe(true);
  expect(has(boot(719, true), "split")).toBe(false);
  expect(has(boot(720, true), "split")).toBe(true);
  expect(has(boot(1600, true), "wide")).toBe(false); // スマホは広くても 3 列にしない
});

test("起動時の保存した設定", () => {
  expect(boot(1280, false, { side: "left" })["proj-left"]).toBe(true);
  expect(boot(360, true, { side: "left" })["proj-left"]).toBe(false); // スマホは前に覚えた左も使わない
  expect(boot(1280, false, { projR: "open" })["proj-closed"]).toBe(false);
  expect(boot(650, false, { projR: "open" })["proj-closed"]).toBe(true); // 狭い幅は覚えた選択より畳む
  expect(boot(1280, false, { chatOpen: "0" })["chat-closed"]).toBe(true);
  expect(boot(360, true, { chatOpen: "1" })["chat-closed"]).toBe(true); // スマホは毎回畳んで始める
});

test("localStorage が読めない時 (getPref が undefined。保存なしとは別) は、広い幅で列を開く (今の動き。起動時と、狭い幅から広い幅へ戻った時)", () => {
  const unreadable = (c: C, w: number, force = false) => step(step(c, { type: "width", w }, false), { type: "narrow", w, force, projR: undefined }, false)["proj-closed"];
  const fresh = step(Object.fromEntries(ALL.map((k) => [k, false])), { type: "boot", side: undefined }, false);
  expect([unreadable(fresh, 1280, true), unreadable(fresh, 650, true), unreadable(boot(650, false), 1280)]).toEqual([false, true, false]);
});

test("狭いかが変わった時だけ列の開閉を決め直す (同じ側の resize では開いた列を畳まない)", () => {
  const opened = step(boot(1280, false), { type: "ptoggle" }, false);
  expect(opened["proj-closed"]).toBe(false);
  expect(resize(opened, 1100, false)["proj-closed"]).toBe(false);
  const narrowed = resize(opened, 650, false);
  expect(narrowed["proj-closed"]).toBe(true);
  expect(resize(narrowed, 1280, false, "open")["proj-closed"]).toBe(false);
});

test("2 列 (split) が変わった時だけ送信欄を開閉する", () => {
  let c = step(boot(360, true), { type: "dto" }, true);
  expect(c["to-open"]).toBe(true);
  c = resize(c, 820, true); // Fold を開く
  expect([c.split, c["chat-closed"], c["to-open"]]).toEqual([true, false, false]);
  c = resize(c, 360, true); // 閉じる
  expect([c.split, c["chat-closed"], c["to-open"]]).toEqual([false, true, false]);
  expect(resize(c, 380, true)).toEqual(c); // split が同じなら右パネルに触らない
});

test("#chead (送信欄の 1 行目)", () => {
  const one = boot(360, true), two = boot(820, true), pc = boot(1280, false), pcNarrow = boot(650, false);
  expect(on(step(one, { type: "chead", toggle: false }, true))).toContain("to-open"); // スマホ下部バー: どこを押しても送信先リストまで開く
  expect(step(one, { type: "chead", toggle: false }, true)["chat-closed"]).toBe(false);
  const open = step(one, { type: "dto" }, true);
  expect(step(open, { type: "chead", toggle: false }, true)["to-open"]).toBe(false); // 行 = 送信先リストの開閉
  expect(step(open, { type: "chead", toggle: true }, true)["chat-closed"]).toBe(true); // パネル展開トグル = 畳む
  expect(step(two, { type: "chead", toggle: false }, true)).toEqual(two); // 2 列の行は何もしない
  expect(step(two, { type: "dto" }, true)).toEqual(two); // 2 列の送り先はキーボードで押しても何もしない
  expect(step(two, { type: "chead", toggle: true }, true)["chat-closed"]).toBe(true); // 2 列で隠れたパネル展開トグルを JS で押すと split + chat-closed (排他は強制しない)
  expect(step(pc, { type: "chead", toggle: false }, false)).toEqual(pc); // 広い PC はパネル展開トグルだけ
  expect(step(pc, { type: "chead", toggle: true }, false)["chat-closed"]).toBe(true);
  expect(step(pcNarrow, { type: "chead", toggle: false }, false)["chat-closed"]).toBe(true); // 狭い PC はバー全体
});

test("送り先の一覧から会話を選ぶ (pick、rmv-nw4)", () => {
  const one = step(boot(360, true), { type: "dto" }, true), two = boot(820, true);
  expect([step(one, { type: "pick", same: false }, true)].map((c) => [c["chat-closed"], c["to-open"]])[0]).toEqual([true, false]); // 1 列: 右パネルごと閉じて返事を見せる
  expect(step(two, { type: "pick", same: false }, true)).toEqual(two); // 2 列: 送信先リストは出たまま、何もしない
  expect(step(one, { type: "pick", same: true }, true)).toEqual(one); // 今の固定先の行をもう一度: 何もしない (全文の開閉だけ)
  for (const w of [1280, 650]) { const pc = boot(w, false); expect(step(pc, { type: "pick", same: false }, false)).toEqual(pc); } // PC は変わらない
});

test("プロジェクトの列", () => {
  const pc = step(boot(1280, false), { type: "pointer", mouse: true, phead: true, proj: true }, false);
  expect(pc["proj-peek"]).toBe(true);
  expect(step(pc, { type: "pointer", mouse: true, phead: false, proj: true }, false)["proj-peek"]).toBe(true); // サイドバーの中は開いたまま
  expect(step(pc, { type: "pointer", mouse: true, phead: false, proj: false }, false)["proj-peek"]).toBe(false);
  expect(step(pc, { type: "pointer", mouse: false, phead: true, proj: true }, false)["proj-peek"]).toBe(true); // タッチは開かないが閉じもしない
  expect(step(pc, { type: "pointer-leave" }, false)["proj-peek"]).toBe(false);
  expect(on(step(pc, { type: "ptoggle" }, false))).not.toContain("proj-peek");
  const opened = step(boot(1280, false), { type: "ptoggle" }, false);
  expect(step(opened, { type: "plist-row" }, false)["proj-closed"]).toBe(false); // 広い幅は行を押しても畳まない
  const narrowOpen = step(boot(650, false), { type: "ptoggle" }, false);
  expect(step(narrowOpen, { type: "plist-row" }, false)["proj-closed"]).toBe(true);
  const mob = step(boot(360, true), { type: "ptoggle" }, true);
  expect(step(mob, { type: "outside" }, true)["proj-closed"]).toBe(true);
  expect(step(opened, { type: "outside" }, false)["proj-closed"]).toBe(false); // PC は外を押しても閉じない
  expect(step(mob, { type: "newbtn" }, true)["proj-closed"]).toBe(true);
  expect(step(opened, { type: "newbtn" }, false)["proj-closed"]).toBe(false);
  expect(step(boot(360, true), { type: "pside" }, true)["proj-left"]).toBe(false); // スマホは列の左右を持たない
  expect(step(boot(1280, false), { type: "new-open" }, false)["new-open"]).toBe(true);
  expect(step(step(pc, { type: "new-open" }, false), { type: "new-close" }, false)["new-open"]).toBe(false);
  expect(step(pc, { type: "new-pick" }, false)["proj-peek"]).toBe(false);
});

test("スマホの戻る・ピン・赤ペン欄", () => {
  const open = step(boot(360, true), { type: "dto" }, true);
  expect(on(step(open, { type: "back-chat" }, true))).toContain("chat-closed");
  expect(step(open, { type: "back-chat" }, true)["to-open"]).toBe(false);
  expect(step(step(open, { type: "ptoggle" }, true), { type: "back-proj" }, true)["proj-closed"]).toBe(true);
  expect(step(open, { type: "pin-open", penFold: true }, true)["chat-closed"]).toBe(true);
  expect([open["to-open"], step(open, { type: "pin-open", penFold: true }, true)["to-open"]]).toEqual([true, false]); // 送信先リストを開いていても、畳んだまとめ送信枠に行メモを付けたら閉じる
  expect(step(open, { type: "pin-open", penFold: false }, true)).toEqual(open);
  const one = boot(360, true), two = boot(820, true);
  expect([step(one, { type: "tray", shown: true, penFold: true }, true)].map((c) => [c.pen, c.dsend])[0]).toEqual([false, true]);
  expect([step(one, { type: "tray", shown: true, penFold: false }, true)].map((c) => [c.pen, c.dsend])[0]).toEqual([true, false]);
  expect([step(two, { type: "tray", shown: true, penFold: true }, true)].map((c) => [c.pen, c.dsend])[0]).toEqual([false, false]); // 2 列はスマホ下部バーの送信を出さない
  expect([step(one, { type: "tray", shown: false, penFold: false }, true)].map((c) => [c.pen, c.dsend])[0]).toEqual([false, false]);
});

test("測った値で決まる class (kbd・zoomed・hid・rp-margin・side-open)", () => {
  const m = boot(360, true);
  expect(step(m, { type: "vv", scale: 1, h: 480, maxH: 780, typing: true }, true).kbd).toBe(true);
  expect(step(m, { type: "vv", scale: 1, h: 480, maxH: 780, typing: false }, true).kbd).toBe(false);
  expect(step(m, { type: "vv", scale: 1, h: 700, maxH: 780, typing: true }, true).kbd).toBe(false); // アドレスバーの出入り (120px 未満)
  expect(step(m, { type: "vv", scale: 1.5, h: 780, maxH: 780, typing: false }, true).zoomed).toBe(true);
  expect(step(m, { type: "vv", scale: 1.02, h: 780, maxH: 780, typing: false }, true).zoomed).toBe(false);
  expect(step(m, { type: "hidden", hidden: true }, true).hid).toBe(true);
  expect(step(m, { type: "margin", pins: 2, fallback: 0 }, true)["rp-margin"]).toBe(false); // スマホ 1 列で段の下に置いた時は付けない (効く CSS は広い幅だけ)
  expect(step(m, { type: "margin", pins: 2, fallback: 1 }, true)["rp-margin"]).toBe(false);
  expect(step(m, { type: "margin", pins: 0, fallback: 0 }, true)["rp-margin"]).toBe(false);
  const pc = boot(1280, false);
  const side = (c: C, tab: number, w: number, mobile = false) => { const n = step(c, { type: "side", tab, w }, mobile); return [n.sideOn, n["side-open"]]; };
  expect(side(pc, 1, 360)).toEqual([true, true]);
  expect(side(pc, 0, 360)).toEqual([true, false]);
  expect(side(pc, 1, 359)).toEqual([true, true]); // 広い幅で余白 360 未満も出す (item 257)
  expect([359, 360].map((w) => step(pc, { type: "side", tab: 1, w }, false).sswap)).toEqual([true, false]); // 余白 359 は入れ替えの形 / 360 は重ねる形
  expect(step(boot(800, false), { type: "side", tab: 1, w: 0 }, false).sswap).toBe(false); // 中・狭い幅は sswap を付けない (html:not(.wide) の規則で入れ替わる)
  expect(side(boot(800, false), 1, 0)).toEqual([true, true]); // 中の幅: 本文エリアと入れ替える (幅を見ない)
  expect(side(boot(650, false), 0, 0)).toEqual([true, false]); // 狭い幅: サイドチャットタブ (メイン | ＋) はいつも出す
  expect(side(m, 1, 0, true)).toEqual([true, true]); // スマホ 1 列
  expect(side(boot(820, true), 1, 0, true)).toEqual([true, true]); // スマホ 2 列 (左の列で入れ替える)
});

test("⇆ (pside) の列の左右 (rmx.side) は PC だけ保存し、スマホでは書かない (#72)", () => {
  // rmvScreen を UA ごとに評価し、classList と localStorage は偽物で受ける。スマホでは proj-left が変わらないので、保存されるなら "right"
  const press = (userAgent: string) => {
    const cl = () => { const s = new Set<string>(); return { contains: (k: string) => s.has(k), toggle: (k: string, v: boolean) => (v ? s.add(k) : s.delete(k)) }; };
    const saved: Record<string, string> = {};
    const { rmvScreen } = new Function("navigator", "document", "localStorage", `${src}; return { rmvScreen }`)(
      { userAgent }, { documentElement: { classList: cl(), dataset: {} }, body: { classList: cl() } }, { setItem: (k: string, v: string) => { saved[k] = v; } });
    rmvScreen({ type: "pside" });
    return saved;
  };
  expect(press("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)")).toEqual({ "rmx.side": "left" }); // 対照: PC は書く
  expect(press("Mozilla/5.0 (Linux; Android 14; SM-F956Q) Mobile")).toEqual({});
});

test("新しい見た目の PC のサイドバーは 900 未満で畳んで始め、700 をまたいでも開閉を保つ", () => {
  const saved = { projR: "open", chatOpen: "0" };
  const wide = boot(900, false, saved, true);
  const compact = boot(899, false, saved, true);
  expect(on(wide)).toEqual(["chat-closed", "wide"]);
  expect(on(compact)).toEqual(["chat-closed", "proj-closed"]);
  expect(resize(wide, 899, false, "open", true)).toEqual(compact);
  const opened = step(compact, { type: "ptoggle" }, false, true);
  const shrink = resize(opened, 699, false, "open", true);
  expect(on(shrink)).toEqual(["chat-closed", "narrow"]);
  expect(resize(shrink, 700, false, "open", true)).toEqual(opened);
  expect(resize(shrink, 900, false, "open", true)).toEqual(wide);
  expect(on(resize(shrink, 900, false, "closed", true))).toEqual(["chat-closed", "proj-closed", "wide"]);
});

test("重ねたサイドバーは会話の行で閉じ、フォルダの行・本文エリアの押下・ホバーで開閉しない", () => {
  for (const w of [400, 599, 600, 699, 700, 899, 900]) {
    const closed = boot(w, false, {}, true);
    const opened = step(closed, { type: "ptoggle" }, false, true);
    expect(step(closed, { type: "pointer", mouse: true, phead: true, proj: true }, false, true)).toEqual(closed);
    expect(step(opened, { type: "plist-row" }, false, true)).toEqual(opened);
    expect(step(opened, { type: "outside" }, false, true)).toEqual(opened);
    expect(step(opened, { type: "plist-row", session: true }, false, true)).toEqual(w < 900 ? closed : opened);
    const header = { type: "chead", toggle: false };
    const chat = step(closed, header, false, true);
    expect(chat["chat-closed"]).toBe(w < 900);
    expect(step(chat, header, false, true)).toEqual(closed);
  }
});

test("新しい見た目を選んでもスマホと Fold の開閉・幅の次の状態は同じ", () => {
  const events = [
    { type: "width", w: 719 }, { type: "narrow", w: 719 }, { type: "width", w: 720 }, { type: "narrow", w: 720 },
    { type: "ptoggle" }, { type: "pointer", mouse: true, phead: true, proj: true }, { type: "plist-row" },
    { type: "pside" }, { type: "pick", same: false }, { type: "chead", toggle: false },
    { type: "newbtn" }, { type: "outside" }, { type: "back-proj" },
  ];
  for (const w of [400, 599, 600, 699, 700, 719, 720, 899, 900]) {
    const old = boot(w, true, { projR: "open" });
    const next = boot(w, true, { projR: "open" }, true);
    expect(next).toEqual(old);
    for (const ev of events) expect(step(next, ev, true, true)).toEqual(step(old, ev, true));
  }
});

test("開閉を保存する幅は今の見た目では 700 から、新しい見た目では 900 から", () => {
  const cl = (keys: string[]) => {
    const s = new Set(keys);
    return { contains: (k: string) => s.has(k), toggle: (k: string, v: boolean) => v ? s.add(k) : s.delete(k) };
  };
  for (const w of [400, 599, 600, 699, 700, 899, 900]) {
    for (const look of ["old", "new"]) {
      const c = boot(w, false, {}, look === "new");
      const classList = cl(HTML_CLASSES.filter((k: string) => c[k]));
      const document = { documentElement: { classList, dataset: { look } }, body: { classList: cl(BODY_CLASSES.filter((k: string) => c[k])) } };
      const saved: Record<string, string> = {};
      const localStorage = { setItem: (k: string, v: string) => { saved[k] = v; } };
      const rmvScreen = new Function("navigator", "document", "localStorage", `${src}; return rmvScreen`)({ userAgent: "" }, document, localStorage);
      rmvScreen({ type: "ptoggle" });
      expect(saved).toEqual(w >= (look === "new" ? 900 : 700) ? { "rmx.projR": "open" } : {});
      rmvScreen({ type: "ptoggle" });
      expect(saved).toEqual(w >= (look === "new" ? 900 : 700) ? { "rmx.projR": "closed" } : {});
    }
  }
});
