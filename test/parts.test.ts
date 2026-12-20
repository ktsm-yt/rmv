// 部品の一覧 (parts.ts) の試験。相手の部品が口を揃えて持つか、行の印と出来事の by からどの相手を引くか (今の動きと同じ振り分け) を見る。
// 場所の部品 (herdr・Rex・Orca の端末) は、口を揃えて持つか・並び・作業役の印を先に見る場所を見る。実行: bun test test/parts.test.ts
import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const TMP = mkdtempSync(join(tmpdir(), "rmv-parts-")), STATE = `${TMP}/state`;
mkdirSync(STATE, { recursive: true });
const fail = join(TMP, "fail");
writeFileSync(fail, "#!/bin/sh\nexit 1\n");
chmodSync(fail, 0o700);
writeFileSync(`${STATE}/config.json`, JSON.stringify({ workerLabels: ["rv"] })); // herdr の作業役の pane 名 (place-herdr.ts subType)
// 部品は読み込んだ時の env (ps・state の置き場…) を持ち続け、bun test は 1 つのプロセスで全部のファイルを流す。ここで読むと、後に流れる
// table.test.ts が自分の偽の ps を使えなくなる (CI の linux で順が当たって落ちた) ので、子の bun test で流す。読み込みで本物の state・orca・herdr・ps に触らない
const CHILD = !!process.env.RMV_PARTS_CHILD;
test.if(!CHILD)("部品の試験を子の bun test で流す", () => {
  const r = Bun.spawnSync([process.execPath, "test", import.meta.path], { stdout: "pipe", stderr: "pipe",
    env: { ...process.env, RMV_PARTS_CHILD: "1", RMV_STATE_DIR: STATE, RMV_ORCA_BIN: fail, RMV_HERDR_BIN: fail, RMV_PS_BIN: fail, RMV_CODEX_BIN: fail } });
  expect([r.exitCode, r.stderr.toString().match(/^ \d+ pass$/m)?.[0]], r.stderr.toString()).toEqual([0, " 12 pass"]);
}, 30_000);
const { PEER_AGENTS, PEER_PARTS, PLACE_PARTS, peerOfBy, peerOfName, peerOfRow, peerRows, placeGroup, placeOf, placeStarter, senderOfName, SIDE_PARTS, sideHome, sideOf } = CHILD ? await import("../parts.ts") : ({} as typeof import("../parts.ts")),
  { hereOf } = CHILD ? await import("../here.ts") : ({} as typeof import("../here.ts"));

test.if(CHILD)("相手の by が重ならず、どの部品も owns と can を持つ。Claude は最後", () => {
  const bys = PEER_PARTS.map((p) => p.by);
  expect(new Set(bys).size).toBe(bys.length);
  expect(bys).toEqual(["peer", "codex", "orca-bot", "agy", "claude"]);
  for (const p of PEER_PARTS) expect([typeof p.owns, typeof p.can]).toEqual(["function", "function"]);
  for (const by of bys) expect(peerOfBy(by).by).toBe(by);
});

test.if(CHILD)("場所を通らずに送る相手だけが deliver を持ち、外からの合図の確かめは Claude だけ", () => {
  expect(PEER_PARTS.filter((p) => p.deliver).map((p) => p.by)).toEqual(["peer", "codex", "orca-bot"]);
  expect(PEER_PARTS.filter((p) => p.check).map((p) => p.by)).toEqual(["claude"]);
});

test.if(CHILD)("一覧に無い by の記録は Claude の部品 (今どおり Claude の行として出す)", () => {
  expect(peerOfBy("grok").by).toBe("claude");
  expect(peerOfBy("").by).toBe("claude");
});

test.if(CHILD)("行の印で選ぶ相手と can (server.ts history の withPeer)", () => {
  const pick = (row: Parameters<typeof peerOfRow>[0]) => { const c = peerOfRow(row).can(row); return [c.peer, c.delivery, c.can.send]; };
  // 汎用の相手の行は bot も持つ。gen を先に見る
  expect(pick({ name: "a.md", gen: true, bot: "hermes" })).toEqual(["hermes", "command", true]);
  expect(pick({ name: "codex-pane-w1-p1-term_a.md", codex: true, codexPane: true, sid: null })).toEqual(["Codex", "terminal", true]);
  expect(pick({ name: "b.md", codex: true, sid: "x" })).toEqual(["Codex", "queue", true]);
  expect(pick({ name: "c-bot.md", bot: "Desk", terminal: true })).toEqual(["Orca Bot", "letter", true]);
  expect(pick({ name: "asking-x.md", bot: "Desk", terminal: true })).toEqual(["Orca Bot", "terminal", true]);
  expect(pick({ name: "botperm-x.md", bot: "Desk", terminal: false })).toEqual(["Orca Bot", null, false]);
  // 窓口役の Bot・Codex の返事前の仮の行は印が無い (hereOf の ask は bot が null・codex を付けない) ので、今どおり Claude の can
  expect(pick({ name: "asking-y.md", bot: null, terminal: true, session: "term_a" })).toEqual(["Claude Code", "terminal", true]);
  expect(pick({ name: "d.md", terminal: true, session: "structworker_1" })).toEqual(["Claude Code", "terminal", false]);
  expect(pick({ name: "e.md", terminal: false })).toEqual(["Claude Code", null, false]);
  // agy の返事の行は文字だけ端末に打つ。返事の記録の無い agent の pane (状態だけの行) は送れない
  expect(pick({ name: "f.md", agy: true, terminal: true, live: true })).toEqual(["Antigravity", "terminal", true]);
  expect(peerOfRow({ name: "f.md", agy: true, terminal: true, live: true }).can({ name: "f.md", agy: true, terminal: true, live: true }).can).toEqual({ send: true, keys: false, images: false, media: false, model: false, commands: false, alive: true });
  expect(pick({ name: "agent-pane-w1-p3-term_c.md", paneOnly: true, kind: "opencode" })).toEqual(["Opencode", null, false]);
  expect(pick({ name: "agent-pane-w1-p4-term_d.md", paneOnly: true, kind: "agy" })).toEqual(["Antigravity", null, false]);
});

test.if(CHILD)("返事の行の印 (here.ts hereOf の extra) は、どの相手でも同じ項目で、相手の部品が値を埋める", () => {
  const ans = { terms: [], claude: new Set<string>(), herdr: new Map([["", new Map()]]), gone: new Set<string>(), rex: new Map(), workers: new Set<string>(), approvals: new Map(), asks: new Map(), isSide: () => false } as any;
  const extra = (conv: Record<string, unknown>) => hereOf({ conv, place: { key: "term_a", ref: { terminal: "term_a" }, cwd: "/x/a" } } as any, "reply", ans).extra;
  expect(extra({ by: "claude", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: false, bot: null, botChat: null, botId: null });
  expect(extra({ by: "grok", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: false, bot: null, botChat: null, botId: null });
  expect(extra({ by: "codex", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: true, bot: null, botChat: null, botId: null });
  expect(extra({ by: "agy", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: false, bot: null, botChat: null, botId: null, agy: true });
  expect(extra({ by: "peer", id: "c1", session: null, who: { id: "hermes", name: "hermes" } })).toEqual({ gen: true, codex: false, bot: "hermes", botChat: null, botId: null });
  expect(extra({ by: "orca-bot", id: "c1", session: "s1", who: { id: "ABC-1", name: "Desk" } })).toEqual({ gen: false, codex: false, bot: "Desk", botChat: "c1", botId: "abc-1" });
  expect(extra({ by: "orca-bot", id: "", session: "s1", who: { id: "", name: "Desk" } })).toEqual({ gen: false, codex: false, bot: "Desk", botChat: null, botId: null });
});

test.if(CHILD)("記録の無い行の口: 本文・送る・返事の口・状態・行を持つ相手", () => {
  const has = (k: keyof (typeof PEER_PARTS)[number]) => PEER_PARTS.filter((p) => p[k]).map((p) => p.by);
  expect([has("ownsName"), has("sendsName"), has("body")]).toEqual([["codex", "orca-bot", "agy"], ["codex", "orca-bot"], ["codex", "orca-bot", "agy"]]);
  expect([has("route"), has("state"), has("rows"), has("waiting")]).toEqual([["peer", "orca-bot"], ["codex", "orca-bot", "agy"], ["codex", "orca-bot", "agy"], ["claude"]]);
});

test.if(CHILD)("名前で引く相手は 1 つまで。知らせの名前は本文だけで、送る先にしない (今どおり 404)", () => {
  const slot = "mainbot-0d6c3b0e-0000-4000-8000-000000000000.home.md", pane = "codex-pane-w1-p2-term_ab.md", other = "agent-pane-w1-p3-term_cd.md";
  for (const n of [slot, pane, other, "botitem-u1.k1.md", "a.md", "asking-x.md", "codex-pane-bad.md", "agent-pane-bad.md"]) expect(PEER_PARTS.filter((p) => p.ownsName?.(n)).length).toBeLessThanOrEqual(1);
  expect([peerOfName(pane)?.by, peerOfName(slot)?.by, peerOfName(other)?.by, peerOfName("agent-pane-bad.md")?.by, peerOfName("a.md")?.by]).toEqual(["codex", "orca-bot", "agy", undefined, undefined]);
  // 状態だけの行は送る先にしない (記録が無いので今どおり 404)
  expect([senderOfName(pane)?.by, senderOfName(slot)?.by, senderOfName(other)?.by, senderOfName("botitem-u1.k1.md")?.by, senderOfName("a.md")?.by]).toEqual(["codex", "orca-bot", undefined, undefined, undefined]);
});

test.if(CHILD)("/history の行の並び: 返事の行の後に Codex の pane → Bot の行 (許可待ち・窓口役の仮の行・知らせ)。rows は記録の読み込みを待たずに始まる", async () => {
  const saved = PEER_PARTS.map((p) => p.rows);
  const started: string[] = [];
  let open!: (v: any) => void;
  const input = new Promise<any>((r) => (open = r));
  try {
    for (const p of PEER_PARTS) p.rows = undefined;
    const by = (b: string) => PEER_PARTS.find((p) => p.by === b)!;
    by("codex").rows = async () => (started.push("codex"), [{ name: "codex-pane", repo: "" }]);
    by("orca-bot").rows = async (h) => { started.push("orca-bot"); await h; return [{ name: "botperm", repo: "" }, { name: "mainbot", repo: "" }, { name: "botitem", repo: "" }]; };
    by("claude").rows = async () => [{ name: "claude-extra", repo: "" }]; // 一覧の最後の相手の行は最後
    const got = peerRows(input.then(() => "記録"), input, { notices: true });
    expect(started).toEqual(["codex", "orca-bot"]); // 記録 (input) がまだでも、全部の相手の rows を呼んである
    open({ items: [], at: new Map(), botPerms: new Map() });
    const [h, rows] = await got;
    expect([h, rows.map((r) => r.name)]).toEqual(["記録", ["codex-pane", "botperm", "mainbot", "botitem", "claude-extra"]]);
    // 記録の読み込みが落ちたら一覧も落ちる (rows の reject を拾い残さない)
    await expect(peerRows(Promise.reject(new Error("x")), Promise.reject(new Error("x")), { notices: false })).rejects.toThrow("x");
  } finally { PEER_PARTS.forEach((p, i) => (p.rows = saved[i])); }
});

test.if(CHILD)("場所の部品: どれも打つ・画面・守り・許可・生死の口を持つ。並びは herdr → Rex → Orca の端末、起こすのは herdr と Rex", () => {
  expect(PLACE_PARTS.map((p) => p.via)).toEqual(["herdr", "rex", "orca"]);
  for (const p of PLACE_PARTS) expect([p.owns, p.targets, p.type, p.screen, p.guard, p.approve, p.alive].map((f) => typeof f)).toEqual(Array(7).fill("function"));
  expect(PLACE_PARTS.filter((p) => p.start).map((p) => p.via)).toEqual(["herdr", "rex"]);
  // 起こす場所: 送り先が Rex の会話 (rex_<UUID>) か、フォルダの一覧を Rex から作った時は Rex。送り先が herdr の会話・Orca の端末・無い時は herdr
  const rexKey = "rex_00000000-0000-4000-8000-000000000000";
  expect([[rexKey, null], [rexKey, "rex"], [undefined, "rex"], ["term_a__w1-p1", null], ["term_a", null], [undefined, null], ["rex_bad", null]].map(([n, by]) => placeStarter(n, by).via))
    .toEqual(["rex", "rex", "rex", "herdr", "herdr", "herdr", "herdr"]);
  // 記録の場所: herdr_pane があれば herdr (Orca の端末も持つ時も)、Rex の block は端末も pane も無い時だけ、ほかは Orca の端末
  const rexRef = { rex_block: "block:00000000-0000-4000-8000-000000000000" };
  expect([placeOf({ herdr_pane: "w1:p1", terminal: "term_a" }).via, placeOf(rexRef).via, placeOf({ ...rexRef, terminal: "term_a" }).via, placeOf({}).via]).toEqual(["herdr", "rex", "orca", "orca"]);
  // herdr の guard・alive に渡る agent の種類は、一覧の相手の agent (agy と Claude)
  expect([...PEER_AGENTS]).toEqual(["agy", "claude"]);
});

test.if(CHILD)("作業役の印は herdr の pane 名を先に見て、無ければ Orca の作業役の一覧", () => {
  const a = { workers: new Set(["term_w"]) } as any;
  expect(placeGroup({ herdr_label: "rv", terminal: "term_w" }, "term_w", null, a)).toBe("rv");
  expect(placeGroup({ herdr_label: "x", terminal: "term_w" }, "term_w", null, a)).toBe("worker");
  expect(placeGroup({ terminal: "term_w" }, "term_w", "sub1", a)).toBeNull(); // subagent の行は作業役にしない
  expect(placeGroup({ terminal: "term_a" }, "term_a", null, a)).toBeNull();
});

test.if(CHILD)("サイドの口: herdr の tab と Rex の block が持ち、Orca の端末は持たない。サイドチャットは rex の有無で、親は記録の場所で選ぶ", () => {
  expect([PLACE_PARTS.filter((p) => p.side).map((p) => p.via), SIDE_PARTS.map((s) => s.key)]).toEqual([["herdr", "rex"], ["herdr", "rex"]]);
  const must = ["owns", "home", "seed", "down", "start", "from", "now", "look", "target", "stop", "claude", "vacate", "parentSeen", "elsewhere", "pidAlive"] as const;
  for (const s of SIDE_PARTS) expect(must.map((k) => typeof s[k])).toEqual(Array(must.length).fill("function"));
  const has = (k: "calm" | "pre" | "warm" | "markOf" | "recMark" | "flushOnly" | "leftover") => SIDE_PARTS.filter((s) => s[k]).map((s) => s.key);
  expect([has("calm"), has("pre"), has("warm"), has("markOf"), has("recMark"), has("flushOnly"), has("leftover")]).toEqual([["herdr"], ["rex"], ["rex"], ["rex"], ["rex"], ["rex"], ["rex"]]);
  const b = { n: 1, made: "", pane: "", socket: null, tab: "", sid: null };
  expect([sideOf(b).key, sideOf({ ...b, rex: { server: null, session: null, block: null } }).key]).toEqual(["herdr", "rex"]);
  const rexRef = { rex_block: "block:00000000-0000-4000-8000-000000000000" };
  expect([sideHome({ herdr_pane: "w1:p1", terminal: "term_a" })?.side.key, sideHome(rexRef)?.side.key, sideHome({ ...rexRef, terminal: "term_a" }), sideHome({ terminal: "term_a" }), sideHome({ herdr_pane: "w1:p1", agent_kind: "agy" })]).toEqual(["herdr", "rex", null, null, null]); // agy の会話からは起こさない
});

test.if(CHILD)("Codex は読めた一番新しい返事から 24 時間で終了扱い", async () => {
  const { codexIdle } = await import("../peer-codex.ts");
  const now = Date.now(), day = 24 * 60 * 60 * 1000;
  const old = new Date(now - day).toISOString(), recent = new Date(now - day + 1).toISOString();
  expect(codexIdle([recent], now)).toBe(false);
  expect(codexIdle([old], now)).toBe(true);
  expect(codexIdle([null, "不明"], now)).toBe(false);
  const times = [recent, null, old, "不明"];
  expect(codexIdle(times, now)).toBe(false);
  expect(codexIdle(times.reverse(), now)).toBe(false);
  expect(codexIdle([null, old, "不明"], now)).toBe(true);
});
