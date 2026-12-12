// 部品の一覧 (parts.ts) の試験。相手の部品が口を揃えて持つか、行の印と出来事の by からどの相手を引くか (今の動きと同じ振り分け) を見る。
// ponytail: 場所の部品 (type・screen・guard、start は herdr だけ) の口の試験は、場所の部品を一覧に足す時にここへ足す。実行: bun test test/parts.test.ts
import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const TMP = mkdtempSync(join(tmpdir(), "rmv-parts-")), STATE = `${TMP}/state`;
mkdirSync(STATE, { recursive: true });
const fail = join(TMP, "fail");
writeFileSync(fail, "#!/bin/sh\nexit 1\n");
chmodSync(fail, 0o700);
// 部品は読み込んだ時の env (ps・state の置き場…) を持ち続け、bun test は 1 つのプロセスで全部のファイルを流す。ここで読むと、後に流れる
// table.test.ts が自分の偽の ps を使えなくなる (CI の linux で順が当たって落ちた) ので、子の bun test で流す。読み込みで本物の state・orca・herdr・ps に触らない
const CHILD = !!process.env.RMV_PARTS_CHILD;
test.if(!CHILD)("部品の試験を子の bun test で流す", () => {
  const r = Bun.spawnSync([process.execPath, "test", import.meta.path], { stdout: "pipe", stderr: "pipe",
    env: { ...process.env, RMV_PARTS_CHILD: "1", RMV_STATE_DIR: STATE, RMV_ORCA_BIN: fail, RMV_HERDR_BIN: fail, RMV_PS_BIN: fail, RMV_CODEX_BIN: fail } });
  expect([r.exitCode, r.stderr.toString().match(/^ \d+ pass$/m)?.[0]], r.stderr.toString()).toEqual([0, " 5 pass"]);
}, 30_000);
const { PEER_PARTS, peerOfBy, peerOfRow } = CHILD ? await import("../parts.ts") : ({} as typeof import("../parts.ts")),
  { hereOf } = CHILD ? await import("../here.ts") : ({} as typeof import("../here.ts"));

test.if(CHILD)("相手の by が重ならず、どの部品も owns と can を持つ。Claude は最後", () => {
  const bys = PEER_PARTS.map((p) => p.by);
  expect(new Set(bys).size).toBe(bys.length);
  expect(bys).toEqual(["peer", "codex", "orca-bot", "claude"]);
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
});

test.if(CHILD)("返事の行の印 (here.ts hereOf の extra) は、どの相手でも同じ項目で、相手の部品が値を埋める", () => {
  const ans = { terms: [], claude: new Set<string>(), herdr: new Map([["", new Map()]]), gone: new Set<string>(), rex: new Map(), workers: new Set<string>(), approvals: new Map(), isSide: () => false } as any;
  const extra = (conv: Record<string, unknown>) => hereOf({ conv, place: { key: "term_a", ref: { terminal: "term_a" }, cwd: "/x/a" } } as any, "reply", ans).extra;
  expect(extra({ by: "claude", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: false, bot: null, botChat: null, botId: null });
  expect(extra({ by: "grok", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: false, bot: null, botChat: null, botId: null });
  expect(extra({ by: "codex", id: "s1", session: "s1", who: null })).toEqual({ gen: false, codex: true, bot: null, botChat: null, botId: null });
  expect(extra({ by: "peer", id: "c1", session: null, who: { id: "hermes", name: "hermes" } })).toEqual({ gen: true, codex: false, bot: "hermes", botChat: null, botId: null });
  expect(extra({ by: "orca-bot", id: "c1", session: "s1", who: { id: "ABC-1", name: "Desk" } })).toEqual({ gen: false, codex: false, bot: "Desk", botChat: "c1", botId: "abc-1" });
  expect(extra({ by: "orca-bot", id: "", session: "s1", who: { id: "", name: "Desk" } })).toEqual({ gen: false, codex: false, bot: "Desk", botChat: null, botId: null });
});
