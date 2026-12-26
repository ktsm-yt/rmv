"use strict";
// 本文を出すのに 3 秒より長くかかった時だけ、どの段で止まっていたかを server (POST /stall → state/body-stall.jsonl) へ送る。画面の見た目と本文の取り方は変えない。読み方は docs/config.md
// 本文・依頼文の字・パス・会話名は送らない。どの本文の要求かは、画面ごとの乱数と通し番号の印 (x-rmv-body) で server が突き合わせる
const watchBody = (() => {
  const SLOW = 3000, ROWS = 40, NET_WAIT = 500, RETRY = 10_000, PROTOS = ["http/1.0", "http/1.1", "h2", "h3"];
  const page = [...crypto.getRandomValues(new Uint8Array(4))].map((b) => b.toString(16).padStart(2, "0")).join("");
  const plain = window.fetch; // 記録の送信は差し替える前の fetch で送り、下の数に入れない
  const watches = new Set(); // 書き終えていない見張り
  const pending = { list: 0, body: 0, pics: 0, other: 0 }; // 返っていない要求の本数 (一覧 / 本文 / 画像ギャラリーに出す図の取得 / ほか)
  let listMs = null, clk = null; // 直近の一覧の取得にかかった時間 / server の時計 − 画面の時計 (Date ヘッダは粗く、2 秒ほどずれる)

  function kindOf(input, init) {
    try {
      const path = new URL(input.url ?? input, location.href).pathname;
      if (path === "/history") return "list";
      return !path.startsWith("/history/") ? "other" : init?.headers?.["x-rmv-body"] ? "body" : "pics";
    } catch { return "other"; }
  }
  // 渡された promise をそのまま返す (待つ側の順序を変えない)。一覧と本文は大きいので読み終わりまで、ほかは応答の頭まで数える
  window.fetch = function (...args) {
    const kind = kindOf(...args), t0 = performance.now(), p = plain.apply(window, args);
    let open = true;
    const done = () => { if (open) pending[kind]--; open = false; };
    pending[kind]++;
    p.then((r) => {
      if (kind === "other" || !r.ok) return done();
      if (kind === "list") { const d = Date.parse(r.headers.get("date")) - Date.now(); clk = Number.isFinite(d) ? d : null; }
      for (const k of ["json", "text"]) {
        const read = r[k];
        r[k] = () => { const q = read.call(r); q.then(() => { done(); if (kind === "list") listMs = Math.round(performance.now() - t0); }, done); return q; };
      }
    }, done);
    return p;
  };

  // 行ごとに届くので、一覧の取得で 250 件の buffer が埋まった後も取れる。画像ギャラリーに出す図の取得も同じ URL を取るので、始めた時刻が一番近い物だけを本文の物とみる
  let net = null;
  function readNet(entries) {
    for (const e of entries) for (const w of watches) {
      const off = Math.abs(e.startTime - w.t0);
      if (e.name !== w.href || off > 50 || off >= w.off) continue;
      const wait = e.requestStart - e.startTime, ttfb = e.responseStart - e.requestStart, recv = e.responseEnd - e.responseStart, got = e.requestStart > 0 && e.responseStart > 0 && wait >= 0 && ttfb >= 0 && recv >= 0;
      w.off = off;
      w.net = { sendWait: got ? Math.round(wait) : null, firstByte: got ? Math.round(ttfb) : null, recv: got ? Math.round(recv) : null, proto: !e.nextHopProtocol ? null : PROTOS.includes(e.nextHopProtocol) ? e.nextHopProtocol : "other" };
    }
  }
  try { net = new PerformanceObserver((l) => readNet(l.getEntries())); net.observe({ type: "resource" }); } catch {}

  // 送信は同時に 1 本。待つ間の行はまとめ、あふれた分は捨てる。通信の失敗と、server が起動し直しの途中 (503、中継ごしは 502・504) の時だけ後で送り直す (同じ行が 2 回届いたら server が落とす)
  let queue = [], sending = null, retry;
  function push(row) {
    if (queue.length < ROWS) queue.push(row);
    send();
  }
  async function send() {
    if (sending || !queue.length) return;
    clearTimeout(retry);
    sending = queue; queue = [];
    let ok = false;
    try { ok = ![502, 503, 504].includes((await plain.call(window, "/stall", { method: "POST", body: JSON.stringify(sending), keepalive: true })).status); } catch {}
    if (!ok) { queue = [...sending, ...queue].slice(0, ROWS); retry = setTimeout(send, RETRY); }
    sending = null;
    if (ok) send();
  }
  addEventListener("pagehide", () => {
    for (const w of [...watches]) w.leave();
    const rows = [...(sending ?? []), ...queue];
    queue = [];
    if (rows.length) try { navigator.sendBeacon("/stall", JSON.stringify(rows)); } catch {}
  });

  // 本文を 1 回出すごとの見張り。段 (stage) は head (応答の頭待ち) → text (本文の受け取り中) → show (描画中) → diagram (図の描画中) → null (終わった)
  // n = 通し番号、passed = 後の回に追い越されたか
  return function watchBody(n, url, passed) {
    const t0 = performance.now(), w = { t0, href: new URL(url, location.href).href, off: Infinity, net: null };
    const ms = () => Math.round(performance.now() - t0), steps = { text: null, show: null, diagram: null }; // steps = 始めてからその段に入るまでの ms
    let stage = "head", code = null, said = false, last = null;
    const row = (e, more) => ({ e, page, n, at: Date.now(), ms: ms(), stage, steps: { ...steps }, over: passed(), ...more });
    function slow() {
      said = true;
      push(row("slow", { late: Math.max(0, ms() - SLOW), open: { ...pending }, list: listMs, order: paneOrder, vis: document.visibilityState, clk }));
    }
    const timer = setTimeout(slow, SLOW);
    function write() { // end の行。ResourceTiming が届くまで少し待ってから書く
      if (!last) return;
      readNet(net?.takeRecords() ?? []);
      watches.delete(w);
      push({ ...last, ...(w.net ?? { sendWait: null, firstByte: null, recv: null, proto: null }) });
      last = null;
    }
    function end(how) {
      if (!stage) return;
      clearTimeout(timer);
      if (!said && performance.now() - t0 >= SLOW) slow(); // 画面の処理が詰まって時計が鳴れなかった
      // 速い失敗で書くのは本文の描画だけ。通信の失敗・『依頼が替わりました』・壊れた図は普段も起きる
      if (said || (how === "failed" && stage === "show")) { last = row("end", { how, code }); setTimeout(write, NET_WAIT); }
      else watches.delete(w);
      stage = null;
    }
    w.leave = () => { end("left"); write(); };
    watches.add(w);
    const quiet = (f) => (...a) => { try { f(...a); } catch (e) { console.error(e); } }; // 記録の失敗で、本文を出す側の流れを変えない
    return { headers: { "x-rmv-body": `${page}-${n}` }, at: quiet((s, status = code) => { if (stage) { stage = s; steps[s] = ms(); code = status; } }), end: quiet(end) };
  };
})();
