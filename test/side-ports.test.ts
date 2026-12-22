// サイドの口 3 つの試験: herdr の vacate (自動で止めた後に tab を閉じてよいか)・herdr の from の時刻の境目・Rex の leftover (端末が消えた後も専用の session を片付ける)。
// herdr と rex は偽物で、部品は読み込んだ時の env を持ち続けるので子のプロセスで読む。実行: bun test test/side-ports.test.ts
import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const ROOT = join(import.meta.dir, ".."), TMP = mkdtempSync(join(tmpdir(), "rmv-side-ports-")), STATE = `${TMP}/state`;
mkdirSync(STATE);
const bin = (name: string, body: string) => { writeFileSync(`${TMP}/${name}`, `#!/bin/sh\n${body}\n`); chmodSync(`${TMP}/${name}`, 0o700); return `${TMP}/${name}`; };
// tab t1 は pane 1 つ・t2 は 2 つ。pane w1:p1 は前面が shell 自身・w1:p2 は別のコマンド
const herdr = bin("herdr", `case "$*" in
  "tab get t1"*) echo '{"result":{"tab":{"pane_count":1}}}';;
  "tab get t2"*) echo '{"result":{"tab":{"pane_count":2}}}';;
  *process-info*w1:p1*) echo '{"result":{"process_info":{"shell_pid":7,"foreground_processes":[{"pid":7}]}}}';;
  *process-info*w1:p2*) echo '{"result":{"process_info":{"shell_pid":7,"foreground_processes":[{"pid":8}]}}}';;
  *) exit 1;;
esac`);
const id = (kind: string, n: number) => `${kind}:00000000-0000-4000-8000-00000000000${n}`;
// どの block ももう無い (exit 3)。session 4 だけは人の block が残っている
const rex = bin("rex", `echo "$*" >> ${TMP}/rex.log
case "$*" in
  *"block ls"*${id("session", 4)}*) echo '{"blocks":[{"block_id":"${id("block", 9)}"}]}';;
  *"block ls"*) echo '{"blocks":[]}';;
  *" kill "*) ;;
  *) echo "Error: block not found" >&2; exit 3;;
esac`);
const none = "/usr/bin/false";
const env = { PATH: process.env.PATH!, HOME: TMP, RMV_STATE_DIR: STATE, RMV_SESSIONS_DIR: `${TMP}/sessions`, RMV_ORCA_BOTS_DIR: `${TMP}/bots`, RMV_HERDR_BIN: herdr, RMV_REX_BIN: rex, RMV_ORCA_BIN: none, RMV_PS_BIN: none, RMV_CODEX_BIN: none };
const MADE = "2026-12-01T12:00:00.000+09:00";

// herdr の口を子で呼び、答えの JSON を返す。side = その口、b(pane, tab) = サイドチャットの記録
function herdrSide(expr: string) {
  const r = Bun.spawnSync([process.execPath, "-e", `import { SIDE_PARTS } from ${JSON.stringify(`${ROOT}/parts.ts`)};
    const side = SIDE_PARTS.find((s) => s.key === "herdr"), b = (pane, tab) => ({ n: 1, made: ${JSON.stringify(MADE)}, pane, socket: null, tab, sid: null });
    console.log(JSON.stringify(${expr}));`], { env });
  return r.exitCode === 0 ? JSON.parse(String(r.stdout)) : String(r.stderr);
}

test("herdr の vacate: tab に pane が 1 つで前面が空の shell の時だけ閉じる (true)。人の pane・動いているコマンドがあれば残し (null)、pane が無ければ閉じる物は無い (false)", () => {
  expect(herdrSide(`await Promise.all([side.vacate(b("w1:p1", "t1"), "shell"), side.vacate(b("w1:p1", "t2"), "shell"), side.vacate(b("w1:p2", "t1"), "shell"), side.vacate(b("w1:p1", "t1"), "gone")])`))
    .toEqual([true, null, null, false]);
});

test("herdr の from: 起こす 1 秒前ちょうどの記録までサイドに数え、それより前は数えない。時刻を渡さない時は pane だけで見る", () => {
  expect(herdrSide(`[-1000, -1001, 0].map((d) => side.from(b("w1:p1", "t1"), { herdr_pane: "w1:p1" }, Date.parse(${JSON.stringify(MADE)}) + d)).concat(side.from(b("w1:p1", "t1"), { herdr_pane: "w1:p1" }), side.from(b("w1:p1", "t1"), { herdr_pane: "w1:p2" }))`))
    .toEqual([true, false, true, true, false]);
});

test("Rex の leftover: 端末 (block) がもう無いサイドチャットも、空になった専用の session を消してから記録を外す。人の block が残る session は消さない", async () => {
  const parent = "11111111-2222-4333-8444-555555555555";
  // 1 = 止まったと分かっている (lost)・2 = 起動に失敗・3 = × の途中で rmv が落ちた (起動した時に片付ける)・4 = 人の block が残る session
  const b = (n: number, more: object) => ({ n, made: MADE, pane: "", socket: null, tab: "", sid: null, rex: { server: null, session: id("session", n), block: id("block", n) }, ...more });
  writeFileSync(`${STATE}/side.json`, JSON.stringify({ [parent]: [b(1, { state: "gone", lost: true }), b(2, { state: "failed" }), b(3, { state: "stopping" }), b(4, { state: "gone", lost: true })] }));
  const probe = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Response() }), port = probe.port, url = `http://127.0.0.1:${port}`;
  await probe.stop(true);
  const server = Bun.spawn([process.execPath, `${ROOT}/server.ts`], { env: { ...env, RMV_PORT: String(port) }, stdout: "ignore", stderr: "ignore" });
  const left = () => (JSON.parse(readFileSync(`${STATE}/side.json`, "utf8"))[parent] ?? []).map((x: { n: number }) => x.n);
  const killed = () => [1, 2, 3, 4].filter((n) => readFileSync(`${TMP}/rex.log`, "utf8").includes(`kill ${id("session", n)}`));
  try {
    for (let i = 0; i < 100 && left().includes(3); i++) await Bun.sleep(100);
    expect([left(), killed()]).toEqual([[1, 2, 4], [3]]);
    for (const n of [1, 2, 4]) {
      const r = await fetch(`${url}/side/close`, { method: "POST", headers: { origin: url, "content-type": "application/json" }, body: JSON.stringify({ parent, n, made: MADE }) });
      expect([n, r.status]).toEqual([n, 200]);
    }
    expect([left(), killed()]).toEqual([[], [1, 2, 3]]);
  } finally { server.kill(); await server.exited; }
}, 30_000);
