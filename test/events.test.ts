// 出来事の記録 (state/events/<日付>.jsonl) の試験。hook 5 本と peerReply を一時の置き場で動かし、今のファイルと出来事を照らす。
// hook は環境を全部渡し直して起こす (動かした人の端末・pane・Bot の値を継がない)。実行: bun test test/events.test.ts
import { expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";

const ROOT = join(import.meta.dir, ".."), TMP = mkdtempSync(join(tmpdir(), "rmv-events-"));
const file = (path: string, text: string) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); return path; };
const SID = "11111111-2222-4333-8444-555555555555", CHAT = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", THREAD = "99999999-8888-4777-8666-555555555555";
const herdr = file(`${TMP}/herdr`, `#!/bin/sh\necho '{"result":{"pane":{"label":"work","tab_id":"w1:t1"}}}'\n`);
chmodSync(herdr, 0o700);
const home = `${TMP}/bots/helper`, bot = { id: "bbbbbbbb-1111-4222-8333-444444444444", name: "Helper" };
file(`${home}/bot.json`, JSON.stringify(bot));
const talk = file(`${TMP}/projects/talk/a.jsonl`, '{"type":"ai-title","aiTitle":"会話の題"}\n');
const botTalk = `${TMP}/projects/${home.replace(/[^A-Za-z0-9]/g, "-")}/b.jsonl`;
const rollout = file(`${TMP}/rollout.jsonl`, JSON.stringify({ type: "session_meta", payload: { id: THREAD, source: "cli" } }) + "\n");

const PANE = { ORCA_TERMINAL_HANDLE: "term_a", HERDR_ENV: "1", HERDR_PANE_ID: "w1:p1", HERDR_SOCKET_PATH: "/x/herdr.sock" };
const BOT = { ORCA_STRUCTURED_SESSION: "1", ORCA_AGENT_SESSION_ID: CHAT };
type Json = Record<string, any>;
type Step = { out: string; events: Json[]; files: Record<string, string>; mtime: Record<string, number> };

// 1 回動かして、増えた出来事と、動かした後の今のファイル (history・prompt・perm・bg・latest) を返す
function stage(state: string) {
  let seen = 0;
  const read = (): Json[] => existsSync(`${state}/events`) && statSync(`${state}/events`).isDirectory()
    ? readdirSync(`${state}/events`).sort().flatMap((n) => readFileSync(`${state}/events/${n}`, "utf8").split("\n").filter(Boolean).map((l) => JSON.parse(l))) : [];
  const run = (cmd: string[], env: Record<string, string>, stdin = ""): Step => {
    const p = Bun.spawnSync(cmd, { stdin: Buffer.from(stdin), env: { PATH: process.env.PATH!, HOME: TMP, RMV_STATE_DIR: state, RMV_SESSIONS_DIR: `${TMP}/none`, RMV_ORCA_BOTS_DIR: `${TMP}/bots`, RMV_HERDR_BIN: herdr, ...env } });
    const all = read(), events = all.slice(seen), files: Step["files"] = {}, mtime: Step["mtime"] = {};
    seen = all.length;
    for (const n of (readdirSync(state, { recursive: true }) as string[]).sort()) {
      const st = statSync(`${state}/${n}`);
      if (st.isFile() && !n.startsWith("events")) { files[n] = readFileSync(`${state}/${n}`, "utf8"); mtime[n] = st.mtimeMs; }
    }
    return { out: `${p.exitCode}|${p.stdout}|${p.stderr}`, events, files, mtime };
  };
  const hook = (name: string, env: Record<string, string>, data: Json) => run(["python3", `${ROOT}/hooks/${name}.py`], env, JSON.stringify(data));
  return { run, hook };
}

// hook 5 本と peerReply を 1 通り動かす。普通の置き場 (試験 1) と、出来事を書けない置き場 (試験 2) の両方で使う
function walk(state: string) {
  file(`${state}/config.json`, JSON.stringify({ peers: [{ name: "fake", tokenEnv: "RMV_PEER_TOKEN_FAKE", send: ["/usr/bin/true"] }] }));
  const { run, hook } = stage(state), base = { session_id: SID, cwd: "/w/app", transcript_path: talk };
  const ask = (more: Json = {}) => hook("perm-state", PANE, { ...base, hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: { command: "ls  -l" }, ...more });
  const stop = (tasks: Json[], text: string) => hook("stop-to-fragment", PANE, { ...base, hook_event_name: "Stop", last_assistant_message: text, background_tasks: tasks });
  const botSide = { ...base, transcript_path: botTalk };
  return {
    start: hook("session-wait", PANE, { ...base, source: "startup" }),
    prompt: hook("prompt-state", PANE, { ...base, prompt: "直して\n2 行目" }),
    ask: ask(),
    clear: hook("perm-state", PANE, { ...base, hook_event_name: "PostToolUse" }),
    askSub: ask({ agent_id: "ag1" }),
    sub: hook("stop-to-fragment", PANE, { ...base, hook_event_name: "SubagentStop", agent_id: "ag1", agent_type: "Explore", last_assistant_message: "調べた" }),
    askAgain: ask(),
    clearByPrompt: hook("perm-state", PANE, { ...base, hook_event_name: "UserPromptSubmit" }),
    stopBg: stop([{ id: "t1", type: "shell", status: "running", description: "待つ" }, { id: "t2", type: "shell", status: "completed" }], "直した"),
    stopDone: stop([], "終わり"),
    botPrompt: hook("prompt-state", BOT, { ...botSide, prompt: "見て" }),
    botReply: hook("stop-to-fragment", BOT, { ...botSide, hook_event_name: "Stop", last_assistant_message: "見た" }),
    botPrompt2: hook("prompt-state", BOT, { ...botSide, prompt: "知らせ" }),
    botNone: hook("stop-to-fragment", BOT, { ...botSide, hook_event_name: "Stop", last_assistant_message: "NO_REPLY" }),
    codex: hook("codex-stop", {}, { session_id: THREAD, cwd: "/w/app", transcript_path: rollout, hook_event_name: "Stop", last_assistant_message: "codex の返事" }),
    peer: run([process.execPath, "-e", `import { peerReply } from ${JSON.stringify(`${ROOT}/peer-generic.ts`)};
      for (let i = 0; i < 2; i++) {
        const r = await peerReply(new Request("http://x/", { method: "POST", headers: { "x-rmv-token": "t" }, body: JSON.stringify({ id: "r1", chat: "c1", text: "相手の返事" }) }), "fake");
        console.log(r.status, await r.text());
      }`], { RMV_PEER_TOKEN_FAKE: "t" }),
  };
}
const PEER_OUT = '0|200 {"ok":true}\n200 {"ok":true}\n|';

test("1. hook 5 本と peerReply の出来事が 1 行ずつ出て、今のファイルと値が合う", () => {
  const w = walk(`${TMP}/s1`), KEY = "term_a__w1-p1";
  expect(Object.fromEntries(Object.entries(w).map(([k, s]) => [k, s.events.map((e) => e.kind).join(" ")]))).toEqual({
    start: "start", prompt: "prompt", ask: "perm-ask", clear: "perm-clear", askSub: "perm-ask", sub: "perm-clear reply", askAgain: "perm-ask", clearByPrompt: "perm-clear",
    stopBg: "bg reply", stopDone: "bg reply", botPrompt: "prompt", botReply: "reply", botPrompt2: "prompt", botNone: "reply-none", codex: "reply", peer: "reply",
  });
  // 今のファイルと同じ時刻 (秒で切ると ts)・同じ会話・同じ場所で、今のファイルの後に書いている
  const same = (s: Step, e: Json, path: string) => {
    const now = JSON.parse(s.files[path]);
    expect(e.v).toBe(1);
    expect(e.at).toMatch(/\.\d{3}[+-]\d\d:\d\d$/);
    expect(e.at.replace(/\.\d{3}/, "")).toBe(now.ts);
    expect(e.wrote).toBeGreaterThanOrEqual(s.mtime[path]);
    expect(e.conv.session).toBe(now.session_id ?? null);
    return now;
  };
  const claude = { by: "claude", id: SID, session: SID, who: null }, helper = { by: "orca-bot", id: CHAT, session: SID, who: bot };
  const place = (now: Json) => ({ key: KEY, cwd: now.cwd, ref: Object.fromEntries(Object.entries(now).filter(([k]) => /^(terminal|herdr_|rex_)/.test(k))) });

  for (const [s, text] of [[w.start, undefined], [w.prompt, "直して\n2 行目"]] as const) {
    const now = same(s, s.events[0], `prompt/${KEY}.json`);
    expect(s.events[0]).toMatchObject({ conv: claude, place: place(now) });
    expect(s.events[0].text).toBe(text);
  }
  for (const [s, agent] of [[w.ask, null], [w.askSub, "ag1"]] as const) {
    const now = same(s, s.events[0], `perm/${KEY}.json`);
    expect(s.events[0]).toMatchObject({ conv: claude, place: place(now), id: now.id, tool: "Bash", detail: "ls -l", agentId: agent });
  }
  for (const [asked, s, by] of [[w.ask, w.clear, "PostToolUse"], [w.askSub, w.sub, "SubagentStop"], [w.askAgain, w.clearByPrompt, "UserPromptSubmit"]] as const) {
    expect(s.files[`perm/${KEY}.json`]).toBeUndefined();
    expect(s.events[0]).toMatchObject({ conv: claude, place: asked.events[0].place, id: asked.events[0].id, by });
  }
  const bg = same(w.stopBg, w.stopBg.events[0], `bg/${KEY}.json`);
  expect(w.stopBg.events[0]).toMatchObject({ conv: claude, place: { key: KEY, cwd: "/w/app" }, tasks: bg.tasks });
  expect(bg.tasks).toEqual([{ id: "t1", type: "shell", description: "待つ" }]);
  expect(w.stopDone.files[`bg/${KEY}.json`]).toBeUndefined();
  expect(w.stopDone.events[0]).toMatchObject({ conv: claude, tasks: [] });

  const replies = [
    [w.sub, claude, KEY, { prompt: null, title: null, sub: { type: "Explore", id: "ag1" } }, "調べた"],
    [w.stopBg, claude, KEY, { prompt: "直して\n2 行目", title: "会話の題", sub: null }, "直した"],
    [w.stopDone, claude, KEY, { prompt: null, title: "会話の題", sub: null }, "終わり"],
    [w.botReply, helper, SID, { prompt: "見て", title: null, sub: null }, "見た"],
    [w.codex, { by: "codex", id: THREAD, session: THREAD, who: null }, THREAD, { prompt: null, title: null, sub: null }, "codex の返事"],
    [w.peer, { by: "peer", id: "c1", session: null, who: { id: "fake", name: "fake" } }, "peer.fake.c1", { prompt: null, title: null, sub: null }, "相手の返事"],
  ] as const;
  for (const [s, conv, key, more, body] of replies) {
    const e = s.events.at(-1)!, now = same(s, e, `history/${e.record.slice(0, -3)}.json`);
    expect(e).toMatchObject({ conv, place: { ...place(now), key, cwd: now.cwd ?? null }, ...more });
    expect([now.prompt ?? null, now.session_title ?? null, now.agent ?? null]).toEqual([more.prompt, more.title, more.sub]);
    expect(s.files[`history/${e.record}`]).toBe(body);
  }
  for (const s of [w.botPrompt, w.botNone]) expect(s.events[0]).toMatchObject({ conv: helper, place: { key: SID } });
  expect(w.botNone.files[`prompt/${SID}.json`]).toBeUndefined();
}, 60_000);

test("2. 出来事を書けなくても、今のファイル・標準出力・標準エラー・終了コード・peerReply の答えが変わらない", () => {
  file(`${TMP}/s2/events`, ""); // 置き場の名前を普通のファイルでふさぐ
  const ok = walk(`${TMP}/s3`), ng = walk(`${TMP}/s2`);
  // 回ごとに変わる値 (時刻・許可の id・Codex の記録の乱数) だけを伏せて比べる
  const mask = (s: Step) => JSON.stringify(Object.entries(s.files)).replace(/\d{8}T\d{9,12}/g, "<名前の時刻>").replace(/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d/g, "<ts>").replace(/\\"id\\": \\"[0-9a-f]{8}\\"/g, "<id>").replace(/-[0-9a-f]{32}/g, "<乱数>");
  for (const k of Object.keys(ok) as (keyof typeof ok)[]) {
    expect([k, ng[k].out]).toEqual([k, k === "peer" ? PEER_OUT : "0||"]);
    expect([k, ok[k].out]).toEqual([k, ng[k].out]);
    expect([k, mask(ng[k])]).toEqual([k, mask(ok[k])]);
    expect(ng[k].events).toEqual([]);
    expect(ok[k].events.length).toBeGreaterThan(0);
  }
}, 60_000);

test("3. 何も消さなかった perm-state.py は出来事を書かない", () => {
  const { hook } = stage(`${TMP}/s4`), base = { session_id: SID, cwd: "/w/app" };
  mkdirSync(`${TMP}/s4`);
  for (const ev of ["PostToolUse", "Stop", "UserPromptSubmit"]) expect(hook("perm-state", PANE, { ...base, hook_event_name: ev }).events).toEqual([]); // 許可待ちが無い
  expect(hook("perm-state", PANE, { ...base, hook_event_name: "PermissionRequest", tool_name: "Bash", tool_input: {}, agent_id: "ag1" }).events.length).toBe(1);
  const s = hook("perm-state", PANE, { ...base, hook_event_name: "PostToolUse" }); // 別の agent の許可待ちは残す
  expect(s.events).toEqual([]);
  expect(s.files["perm/term_a__w1-p1.json"]).toBeDefined();
}, 60_000);

test("4. 時刻・会話・場所・Bot の名前のどれかが欠けた出来事は飛ばして今のファイルの方を読み、/history には全部の行が残る", async () => {
  const state = `${TMP}/s5`, env = { PATH: process.env.PATH!, HOME: TMP, RMV_STATE_DIR: state, RMV_ORCA_BOTS_DIR: `${TMP}/bots`, RMV_HERDR_BIN: herdr, RMV_ORCA_BIN: "/usr/bin/false", RMV_REX_BIN: "/usr/bin/false", RMV_PS_BIN: "/usr/bin/false" };
  const w = walk(state), record = (s: Step) => s.events.at(-1)!.record as string;
  const probe = Bun.serve({ port: 0, hostname: "127.0.0.1", fetch: () => new Response() }), port = probe.port;
  await probe.stop(true);
  const server = Bun.spawn([process.execPath, `${ROOT}/server.ts`], { env: { ...env, RMV_PORT: String(port) }, stdout: "ignore", stderr: "ignore" });
  const list = async () => { const r = await fetch(`http://127.0.0.1:${port}/history`); return [r.status, r.ok ? await r.json() : null]; };
  try {
    let before: Awaited<ReturnType<typeof list>> | null = null;
    for (let i = 0; i < 100 && !before; i++) before = await list().catch(() => Bun.sleep(100).then(() => null));
    expect(before![1].map((e: Json) => e.name).sort()).toEqual([w.sub, w.stopBg, w.stopDone, w.botReply, w.codex, w.peer].map(record).sort());
    const lost = new Map([[record(w.stopBg), "at"], [record(w.codex), "conv"], [record(w.stopDone), "place"], [record(w.botReply), "name"]]);
    const day = `${state}/events/${readdirSync(`${state}/events`)[0]}`, whole = readFileSync(day, "utf8");
    const drop = (lost: Map<string, string>) => writeFileSync(day, whole.split("\n").filter(Boolean).map((l) => { const e = JSON.parse(l), key = lost.get(e.record) ?? ""; delete (key === "name" ? e.conv.who : e)[key]; return `\n${JSON.stringify(e)}\n`; }).join(""));
    drop(lost);
    expect(await list()).toEqual([200, before![1]]);
    // 欠け方 4 つを 1 つずつ: どれを飛ばし忘れても、その返事の時刻・会話・場所が変わるか、読むのが落ちる
    const read = () => String(Bun.spawnSync([process.execPath, "-e", `import { readState } from ${JSON.stringify(`${ROOT}/events.ts`)}; console.log(JSON.stringify((await readState()).replies))`], { env }).stdout);
    writeFileSync(day, whole);
    const all = read();
    expect(JSON.parse(all).length).toBe(6);
    // 正しい行は捨てない: 出来事の依頼文だけを返事の記録の名前に変える。捨てて今のファイルを読めば元の依頼文が出る
    writeFileSync(day, whole.split("\n").filter(Boolean).map((l) => { const e = JSON.parse(l); return `\n${JSON.stringify(e.kind === "reply" ? { ...e, prompt: e.record } : e)}\n`; }).join(""));
    expect(JSON.parse(read()).map((r: Json) => r.prompt)).toEqual(JSON.parse(all).map((r: Json) => r.name));
    for (const one of lost) { drop(new Map([one])); expect([one[1], read()]).toEqual([one[1], all]); }
  } finally { server.kill(); await server.exited; }
}, 60_000);
