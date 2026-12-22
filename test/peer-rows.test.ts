// 記録の無い行の試験: Bot の行の並び (許可待ち → 窓口役の仮の行 → 知らせ) と、Codex の行が記録の読み込みを待たずに pane を探し始める事を本物の rows で見る。
// 知らせの本文を開くと、その文を state/file-seen.txt に控える事も見る。控えないと本文の絵が /file で 404 になる。
// Orca と herdr は偽物で、部品は読み込んだ時の env を持ち続けるので子のプロセスで読む。実行: bun test test/peer-rows.test.ts
import { expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

const ROOT = join(import.meta.dir, ".."), TMP = mkdtempSync(join(tmpdir(), "rmv-peer-rows-")), STATE = `${TMP}/state`;
const file = (path: string, text: string) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); return path; };
const CHAT = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", FRONT = "bbbbbbbb-1111-4222-8333-444444444444", ITEM = "cccccccc-1111-4222-8333-444444444444", THREAD = "99999999-8888-4777-8666-555555555555";
const SHOT = `${TMP}/shot.png`, AGO = Date.now() - 600_000; // 知らせは、item が動いて 2 分たてば返事を待たずに出る
// 判断待ちの知らせ 1 つ・許可待ちで止まった会話 1 つ・Codex の pane 1 つ
const item = { uid: ITEM, number: 1, title: "見本", status: "needs_you", chat: { id: CHAT }, question: { eventId: "q1", text: `この絵でよいか\n\n${SHOT}` }, closeNote: null, lastEventId: "e1", snoozedUntil: null, updatedAt: AGO, closedAt: null };
const ok = (result: object) => JSON.stringify({ ok: true, result });
const bin = (name: string, body: string) => { file(`${TMP}/${name}`, `#!/bin/sh\necho "$*" >> ${TMP}/${name}.log\ncase "$*" in\n${body}\n  *) exit 1;;\nesac\n`); chmodSync(`${TMP}/${name}`, 0o700); return `${TMP}/${name}`; };
const orca = bin("orca", `  "bot item list"*needs_you*) cat ${file(`${TMP}/open.json`, ok({ items: [item] }))};;
  "bot item list"*) echo '${ok({ items: [] })}';;
  "bot item show"*) echo '${ok({ events: [{ id: "e1", kind: "status", actor: { kind: "bot", chatId: CHAT }, data: { to: "needs_you" }, at: AGO }] })}';;
  "orchestration inbox"*) echo '${ok({ messages: [] })}';;
  "bot chats"*) echo '${ok({ chats: [] })}';;
  "agent list"*blocked*) echo '${ok({ agents: [{ kind: "chat", state: "blocked", orcaSessionId: CHAT }] })}';;`);
const herdr = bin("herdr", `  "pane list"*) echo '${JSON.stringify({ result: { panes: [{ pane_id: "w1:p1", terminal_id: "term_c", agent: "codex", agent_status: "idle", cwd: "/w/app", terminal_title: `codex | ${THREAD.slice(0, 29)}...` }] } })}';;`);
file(`${TMP}/bots/front/bot.json`, JSON.stringify({ id: FRONT, name: "Front" }));
file(`${STATE}/notice-seen.json`, JSON.stringify({ since: AGO - 1000, seen: {} }));
const none = "/usr/bin/false";
const env = { PATH: process.env.PATH!, HOME: TMP, RMV_STATE_DIR: STATE, RMV_SESSIONS_DIR: `${TMP}/sessions`, RMV_ORCA_BOTS_DIR: `${TMP}/bots`, RMV_ORCA_BIN: orca, RMV_HERDR_BIN: herdr, RMV_REX_BIN: none, RMV_PS_BIN: none, RMV_CODEX_BIN: none,
  RMV_NOTICE_BOT: "Helper", RMV_MAIN_BOTS: "Front", RMV_NOTICE_TTL_MS: "0" };
// 本物の部品を子で読んで body を走らせ、最後に出した JSON を返す
function child(body: string) {
  const r = Bun.spawnSync([process.execPath, "-e", `import { existsSync, readFileSync } from "node:fs"; import { PEER_PARTS } from ${JSON.stringify(`${ROOT}/parts.ts`)};
    const part = (by) => PEER_PARTS.find((p) => p.by === by), until = async (ok) => { for (let i = 0; i < 100; i++) { if (await ok()) return true; await Bun.sleep(50); } return false; };
    ${body}`], { env });
  return r.exitCode === 0 ? JSON.parse(String(r.stdout)) : String(r.stderr);
}

test("Bot の行の並び: 許可待ち → 窓口役の仮の行 → 知らせ", () => {
  // 知らせは裏で取り直した後の回に出る
  expect(child(`const perm = { id: "p1", tool: "Bash", detail: "ls", ts: null, orca_bot: { name: "Helper", chat: ${JSON.stringify(CHAT)} } };
    const input = Promise.resolve({ items: [], at: new Map(), botPerms: new Map([["s1", perm]]) });
    let rows; await until(async () => (rows = await part("orca-bot").rows(input, { notices: true })).some((r) => r.notice));
    console.log(JSON.stringify(rows.map((r) => r.session)));`)).toEqual(["s1", `mainbot-${FRONT}`, `botitem-${ITEM}`]);
});

test("Codex の行: 記録の読み込みが終わる前に pane を探し始め、終わったら題名の会話に結ぶ", () => {
  expect(child(`let open; const input = new Promise((r) => (open = r)), got = part("codex").rows(input, { notices: true });
    const log = ${JSON.stringify(`${TMP}/herdr.log`)}, started = await until(() => existsSync(log) && readFileSync(log, "utf8").includes("pane list"));
    open({ items: [{ codex: true, sid: ${JSON.stringify(THREAD)} }], at: new Map(), botPerms: new Map() });
    console.log(JSON.stringify([started, (await got).map((r) => [r.name, r.sid])]));`)).toEqual([true, [["codex-pane-w1-p1-term_c.md", THREAD]]]);
}, 30_000);

test("絵のパスを含む知らせを開くと、その文が file-seen.txt に控えられる", async () => {
  const probe = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Response() }), port = probe.port, url = `http://127.0.0.1:${port}`, seen = () => (existsSync(`${STATE}/file-seen.txt`) ? readFileSync(`${STATE}/file-seen.txt`, "utf8") : "");
  await probe.stop(true);
  const server = Bun.spawn([process.execPath, `${ROOT}/server.ts`], { env: { ...env, RMV_PORT: String(port) }, stdout: "ignore", stderr: "ignore" });
  try {
    let name: string | undefined;
    for (let i = 0; i < 100 && !name; i++) {
      const rows = await fetch(`${url}/history`, { headers: { "x-rmv-notices": "1" } }).then((r) => r.json()).catch(() => []);
      name = rows.find((r: { notice?: unknown }) => r.notice)?.name ?? (await Bun.sleep(100), undefined);
    }
    expect([name, seen()]).toEqual([`botitem-${ITEM}.q1.md`, ""]); // 一覧に出しただけでは控えない
    const body = await fetch(`${url}/history/${name}`).then((r) => r.text());
    expect([body.includes(SHOT), seen()]).toEqual([true, `${body}\n`]);
  } finally { server.kill(); await server.exited; }
}, 30_000);
