// 会話の表 (events.ts の読む側 → here.ts → table.ts) の試験。規則 (docs/rebuild/rules.md の『会話の表』) ごとに、今のファイルの形の入力と、行の出力の組を置く。
// 相手の答え (端末・pane・ps) は作った値を渡す。聞く関数そのものを見る R-005 と R-016 だけ、偽の ps・herdr を呼ぶ。実行: bun test test/table.test.ts
import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import type { Answers } from "../here.ts";

const TMP = mkdtempSync(join(tmpdir(), "rmv-table-")), STATE = `${TMP}/state`;
const file = (path: string, text: string) => { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, text); return path; };
const tool = (name: string, sh: string) => { const p = file(`${TMP}/${name}`, `#!/bin/sh\n${sh}\n`); chmodSync(p, 0o700); return p; };
file(`${STATE}/config.json`, JSON.stringify({ mainBots: ["Desk"], workerLabels: ["reviewer"] }));
const ENV = { RMV_STATE_DIR: STATE, RMV_ORCA_BIN: tool("orca", "exit 1"),
  RMV_HERDR_BIN: tool("herdr", `[ "$1 $2" = "agent list" ] && echo '{"result":{"agents":[{"pane_id":"w1:p1","agent":"claude","agent_status":"blocked"},{"pane_id":"w1:p2","agent":"claude","agent_status":"idle"}]}}'`),
  // 2 つの Claude が同じ端末を継いでいる。11 は pane の中、12 は端末で直に動いている
  RMV_PS_BIN: tool("ps", `case "$*" in *"-p 11"*) echo "claude ORCA_TERMINAL_HANDLE=term_h HERDR_PANE_ID=w1:p1";; *"-p 12"*) echo "claude ORCA_TERMINAL_HANDLE=term_a";; *"-p 21"*) echo "claude";; *) printf '11 claude\\n12 claude\\n13 claude -p x\\n';; esac`),
  // Rex: block …0a の前面は pid 21 の Claude (記録は sessions/21.json)。ほかの block は rex が答えない (exit 1)
  RMV_REX_BIN: tool("rex", `case "$*" in *"block:01a2aaaa-0000-7000-8000-00000000000a"*) echo '{"foreground":{"pid":21}}';; *) exit 1;; esac`), RMV_SESSIONS_DIR: `${TMP}/sessions` };
Object.assign(process.env, ENV);
const { endOf } = await import("../core.ts"), { readState, recOfFile } = await import("../events.ts"), { heldOf, hereOf } = await import("../here.ts"), { buildTable } = await import("../table.ts"), { claudeTerminals } = await import("../peer-claude.ts");

type Json = Record<string, any>;
const NOW = Date.parse("2026-12-10T12:00:00+09:00"), MIN = 60_000;
const at = (minutes: number) => new Date(NOW - minutes * MIN).toISOString().replace(".000Z", "+00:00"); // NOW の何分前か
const pane = (status = "idle") => ({ title: "pane の題", status, tab: "w1:t1" });
const term = (handle: string, worktreePath = "") => ({ handle, worktreePath, title: "端末の題", lastOutputAt: 5 });
const ans = (a: Partial<Answers> = {}): Answers => ({ terms: [], claude: new Set(), herdr: new Map([["", new Map()]]), gone: new Set(), rex: new Map(), workers: new Set(), approvals: new Map(), asks: new Map(), isSide: () => false, ...a });
const herdr = (...panes: string[]) => ans({ herdr: new Map([["", new Map(panes.map((p) => [p, pane()]))]]) });
type Input = { replies?: [minutes: number, raw: Json][]; asks?: Json; perms?: Json; bgs?: Json };
// 今のファイルの形の入力 → 一覧。返事は新しい順に書き、名前は r1, r2, … になる
function table(a: Answers, { replies = [], asks = {}, perms = {}, bgs = {} }: Input) {
  const each = <T>(o: Json, make: (key: string, raw: Json) => T) => new Map(Object.entries(o).map(([key, { min, ...raw }]) => [key, make(key, { cwd: "/w/app", ts: at(min), ...raw })]));
  return buildTable({
    now: NOW,
    replies: replies.map(([min, raw], i) => { const r = { ...recOfFile({ cwd: "/w/app", ts: at(min), ...raw }), name: `r${i + 1}.md`, prompt: raw.prompt ?? null, sub: raw.agent ?? null, head: "", end: null, topic: "" }; return { ...r, here: hereOf(r, "reply", a) }; }),
    asks: each(asks, (key, raw) => { const r = { ...recOfFile(raw, key), text: raw.prompt ?? "", waiting: raw.waiting === true }; return { ...r, here: hereOf(r, "ask", a) }; }),
    perms: each(perms, (key, raw) => ({ ...recOfFile(raw, key), id: raw.id ?? "p1", tool: "Bash", detail: "ls", held: raw.held ?? null })),
    bgs: each(bgs, (key, raw) => ({ ...recOfFile(raw, key), tasks: raw.tasks })),
  });
}
const live = (t: ReturnType<typeof table>) => Object.fromEntries(t.items.map((e) => [e.name, e.live]));
const A = { terminal: "term_a" }, P1 = { herdr_pane: "w1:p1" }, P2 = { herdr_pane: "w1:p2" }, onA = (root = "") => ans({ terms: [term("term_a", root)], claude: new Set(["term_a"]) });

test("R-001 行の鍵は pane・端末・session_id の順で決める", () => {
  const sock = "/x/sessions/demo/herdr.sock";
  expect([{ ...A, ...P1 }, { ...A, ...P1, herdr_socket: sock }, P1, A, { session_id: "s1" }].map((raw) => table(ans(), { replies: [[1, raw]] }).items[0].session)).toEqual(["term_a__w1-p1", "term_a__w1-p1__demo", "herdr__w1-p1", "term_a", "s1"]);
});
test("R-002 repo は端末が生きていれば Orca の作業フォルダ、無ければ cwd。cwd は元のまま", () => {
  const row = (a: Answers) => { const { cwd, root, repo } = table(a, { replies: [[1, A]] }).items[0]; return [cwd, root, repo]; };
  expect([row(onA("/w/tree")), row(ans())]).toEqual([["/w/app", "/w/tree", "tree"], ["/w/app", "/w/app", "app"]]);
});
test("R-003 端末の生死は、Claude が走っていて Orca の一覧にもある時だけ真", () => {
  const raw: Input = { replies: [[1, A], [2, { terminal: "term_b" }], [3, { terminal: "term_c" }], [4, { session_id: "s1" }]] };
  expect(live(table(ans({ terms: [term("term_a"), term("term_b")], claude: new Set(["term_a", "term_c"]) }), raw))).toEqual({ "r1.md": true, "r2.md": false, "r3.md": false, "r4.md": false });
});
test("R-004 Orca の一覧が取れない時は ps だけ、ps が取れない時は一覧だけで決め、どちらも取れない時は全部真", () => {
  const raw: Input = { replies: [[1, A], [2, { terminal: "term_b" }]] }, terms = [term("term_a")], claude = new Set(["term_a"]);
  expect([ans({ terms: null, claude }), ans({ terms, claude: null }), ans({ terms: null, claude: null })].map((a) => Object.values(live(table(a, raw))))).toEqual([[true, false], [true, false], [true, true]]);
});
test("R-005 pane の中の Claude は、端末の生死の数に入れない", async () => {
  expect([...(await claudeTerminals(0))!]).toEqual(["term_a"]);
});
test("R-006 同じ端末で別の repo を開いたら、最新の本体の返事の repo だけ真", () => {
  expect(live(table(onA(), { replies: [[1, { ...A, cwd: "/w/new", agent: { type: "Explore", id: "a" } }], [2, { ...A, cwd: "/w/new" }], [3, { ...A, cwd: "/w/old" }]] }))).toEqual({ "r1.md": true, "r2.md": true, "r3.md": false });
});
test("R-007 同じ端末の今の会話と違う会話の行は偽。返事より新しい起動の記録があれば、その会話が今の会話", () => {
  const replies: Input["replies"] = [[5, { ...A, session_id: "s2" }], [9, { ...A, session_id: "s1" }]];
  expect(live(table(onA(), { replies }))).toEqual({ "r1.md": true, "r2.md": false });
  const next = table(onA(), { replies, asks: { term_a: { ...A, min: 1, session_id: "s3", waiting: true } } });
  expect([live(next), next.curSid.get("term_a"), next.replySid.get("term_a")]).toEqual([{ "asking-term_a.md": true, "r1.md": false, "r2.md": false }, "s3", "s2"]);
});
test("R-008 同じ pane が別の端末の名前で記録されていれば、最新の鍵だけ真", () => {
  expect(live(table(herdr("w1:p1"), { replies: [[1, { ...P1, terminal: "term_a" }], [2, { ...P1, terminal: "term_b" }]] }))).toEqual({ "r1.md": true, "r2.md": false });
});
test("R-009 別の pane で再開した会話の前の返事は、今の pane の行に寄せる。両方の pane で真なら寄せない。pane の無い端末は寄せない", () => {
  const replies: Input["replies"] = [[1, { ...P2, session_id: "s1" }], [5, { ...P1, session_id: "s1" }]], perms = { "herdr__w1-p2": { ...P2, min: 1 } };
  const moved = table(herdr("w1:p2"), { replies, perms }).items[1];
  expect([moved.session, moved.live, moved.perm?.id]).toEqual(["herdr__w1-p2", true, "p1"]);
  expect(table(herdr("w1:p1", "w1:p2"), { replies }).items.map((e) => e.session)).toEqual(["herdr__w1-p2", "herdr__w1-p1"]);
  const orca = table(onA(), { replies: [[1, { ...A, session_id: "s1" }], [5, { terminal: "term_b", session_id: "s1" }]] }).items[1];
  expect([orca.session, orca.live]).toEqual(["term_b", false]);
});
test("R-010 socket の消えた名前付き herdr session の返事は残すが偽。一覧だけ取れない時は真", () => {
  const sock = "/x/sessions/demo/herdr.sock", replies: Input["replies"] = [[1, { ...P1, herdr_socket: sock }]], herdrDown = new Map([[sock, null]]);
  expect([live(table(ans({ herdr: herdrDown, gone: new Set([sock]) }), { replies })), live(table(ans({ herdr: herdrDown }), { replies }))]).toEqual([{ "r1.md": false }, { "r1.md": true }]);
});
test("R-011 返事の無い会話は、依頼の記録から仮の行を作る", () => {
  const t = table(onA(), { asks: { term_a: { ...A, min: 1, session_id: "s1", prompt: "直して" } } }), e = t.items[0];
  expect([e.name, e.session, e.prompt, e.live, e.terminal, t.asking.get("term_a"), t.askSid.get("term_a")]).toEqual(["asking-term_a.md", "term_a", null, true, true, { prompt: "直して", ts: at(1) }, "s1"]);
});
test("R-012 cwd の無い記録・鍵と中身の合わない記録・socket の消えた session からは仮の行を作らない", () => {
  const sock = "/x/sessions/demo/herdr.sock";
  const t = table({ ...herdr("w1:p1", "w1:p2"), gone: new Set([sock]) }, { asks: { term_a: { ...A, min: 1, cwd: null }, "herdr__w1-p2": { ...P1, min: 1 }, "term_b__w1-p1": { min: 1 }, "herdr__w1-p1__demo": { ...P1, herdr_socket: sock, min: 1 }, "herdr__w1-p1": { ...P1, min: 1 } } });
  expect(t.items.map((e) => e.name)).toEqual(["asking-herdr__w1-p1.md"]);
});
test("R-013 起動した直後の会話は待機中の仮の行。24 時間を過ぎたら出さない", () => {
  const t = table(onA(), { asks: { term_a: { ...A, min: 23 * 60, waiting: true }, term_b: { terminal: "term_b", min: 24 * 60 + 1, waiting: true } } });
  expect([t.items.map((e) => e.name), t.asking.get("term_a")]).toEqual([["asking-term_a.md"], { prompt: "", ts: at(23 * 60), waiting: true }]);
});
test("R-014 返事より後の依頼は返事待ち。30 分を過ぎた依頼と、返事より古い依頼は付けない。返事の行に付ける依頼文 (next) は期限で消えない", () => {
  const t = (min: number) => { const r = table(onA(), { replies: [[60, { ...A, session_id: "s1" }]], asks: { term_a: { ...A, min, session_id: "s1", prompt: "続き" } } }); return [r.asking.get("term_a")?.prompt ?? null, r.items[0].next]; };
  expect([t(1), t(31), t(61)]).toEqual([["続き", "続き"], [null, "続き"], [null, null]]);
  // 期限の内でも、返事 (10 分前) より古い依頼 (20 分前) は付けない
  const older = table(onA(), { replies: [[10, { ...A, session_id: "s1" }]], asks: { term_a: { ...A, min: 20, session_id: "s1", prompt: "前の依頼" } } });
  expect([older.asking.get("term_a"), older.items[0].next]).toEqual([null, null]);
});
test("R-015 仮の行も時刻の新しい順に並べる", () => {
  expect(table(onA(), { replies: [[1, A], [9, A]], asks: { term_b: { terminal: "term_b", min: 5 } } }).items.map((e) => e.name)).toEqual(["r1.md", "asking-term_b.md", "r2.md"]);
});
test("R-016 許可待ちは 30 分で切る。相手が今も待っていると答えれば残し、待っていないと答えれば消す", async () => {
  const id = (min: number, held: boolean | null) => table(onA(), { replies: [[60, A]], perms: { term_a: { ...A, min, held } } }).items[0].perm?.id ?? null;
  expect([id(29, null), id(31, null), id(31, true), id(1, false)]).toEqual(["p1", null, "p1", null]);
  // 依頼が期限切れでも、許可待ちが残っていれば仮の行を作る
  expect(table(herdr("w1:p1"), { asks: { "herdr__w1-p1": { ...P1, min: 50, prompt: "長い依頼" } }, perms: { "herdr__w1-p1": { ...P1, min: 40, held: true } } }).items.map((e) => [e.name, e.perm?.id])).toEqual([["asking-herdr__w1-p1.md", "p1"]]);
  const held = (min: number, raw: Json, toolName = "Bash") => heldOf({ ...recOfFile({ ts: at(min), ...raw }), id: "p1", tool: toolName, detail: "" }, NOW);
  // pane は待ち中 (blocked) の時だけ 30 分の後も有効。30 分の前は聞かない
  expect([await held(31, P1), await held(31, P2), await held(1, P2), await held(31, A)]).toEqual([true, null, null, null]);
  // Rex の質問・計画の承認 (回答ボタン): 前面の Claude の記録の待ちが、質問は "input needed"・計画の承認は "permission prompt" の時だけ待っている。rex が答えない block は分からない (null)
  const REX = { session_id: "s-rex", rex_block: "block:01a2aaaa-0000-7000-8000-00000000000a" };
  const rexWait = (waitingFor: string) => file(`${TMP}/sessions/21.json`, JSON.stringify({ pid: 21, sessionId: "s-rex", status: "waiting", waitingFor }));
  rexWait("input needed");
  const q = [await held(1, REX, "AskUserQuestion"), await held(1, REX, "ExitPlanMode"), await held(1, { ...REX, rex_block: "block:01a2bbbb-0000-7000-8000-00000000000b" }, "AskUserQuestion")];
  rexWait("permission prompt");
  expect([...q, await held(1, REX, "AskUserQuestion"), await held(1, REX, "ExitPlanMode")]).toEqual([true, false, null, false, true]);
});
test("R-017 載せる行の無い許可待ちを集める", () => {
  expect(table(ans(), { replies: [[1, A]], perms: { term_a: { ...A, min: 1 } } }).orphans.map(({ session, rows, liveRows, perm }) => [session, rows, liveRows, perm.id])).toEqual([["term_a", 1, 0, "p1"]]);
  expect(table(onA(), { replies: [[1, A]], perms: { term_a: { ...A, min: 1 } } }).orphans).toEqual([]);
});
test("R-018 設定の workerLabels にある pane 名の返事は Agent 側に出す", () => {
  expect(table(herdr("w1:p1"), { replies: [[1, { ...P1, herdr_label: "reviewer" }], [2, { ...P1, herdr_label: "main" }]] }).items.map((e) => [e.sub, e.label])).toEqual([["reviewer", "reviewer"], [null, "main"]]);
});
test("R-019 Orca の作業役は返事の行も仮の行も Agent 側に出す。その subagent と pane は今のまま", () => {
  const t = table(ans({ workers: new Set(["term_a", "structworker_b"]) }), { replies: [[1, A], [2, { ...A, agent: { type: "Explore", id: "a" } }], [3, { ...A, ...P1 }]], asks: { structworker_b: { terminal: "structworker_b", min: 4 } } });
  expect(t.items.map((e) => e.sub)).toEqual(["worker", null, null, "worker"]);
});
test("R-020 窓口役の Bot はメイン、それ以外の Bot は返事も返事待ちも Agent 側。どちらの返事も偽", () => {
  const bot = (name: string) => ({ orca_bot: { id: `ID-${name}`, name, chat: `chat-${name}` } });
  const a = ans({ terms: null, claude: null }); // 端末の一覧が取れず、ほかの行は全部真になる時
  const t = table(a, { replies: [[1, { session_id: "s1", ...bot("Desk") }], [2, { session_id: "s2", ...bot("Helper") }]], asks: { s3: { session_id: "s3", min: 3, ...bot("Desk") }, s4: { session_id: "s4", min: 4, ...bot("Helper") } } });
  expect(t.items.map((e) => [e.repo, e.sub, (e as Json).bot, (e as Json).botId, e.live])).toEqual([["Desk", null, "Desk", "id-desk", false], ["Helper", "Helper", "Helper", "id-helper", false], ["app", null, null, undefined, true], ["Helper", "Helper", "Helper", undefined, false]]);
});
test("R-024 Codex の返事は偽", () => {
  const e = table(ans({ terms: null, claude: null }), { replies: [[1, { session_id: "t1", agent_kind: "codex" }]] }).items[0];
  expect([(e as Json).codex, e.live]).toEqual([true, false]);
});
test("R-026 裏の作業は、同じ会話で 24 時間以内の物だけ載せる", () => {
  const tasks = [{ type: "shell", description: "待つ" }], t = (min: number, session_id: string) => table(onA(), { replies: [[60, { ...A, session_id: "s1" }]], bgs: { term_a: { min, session_id, tasks } } }).items[0].bg;
  expect([t(1, "s1"), t(1, "s2"), t(24 * 60 + 1, "s1")]).toEqual([tasks, null, null]);
});
test("R-027 依頼文の無い返事に、同じ会話の 1 つ前の依頼がある返事の名前を付ける。subagent と次の会話には付けない", () => {
  const t = table(onA(), { replies: [[1, { ...A, session_id: "s2" }], [2, { ...A, session_id: "s1" }], [3, { ...A, session_id: "s1", agent: { type: "Explore", id: "a" } }], [4, { ...A, session_id: "s1", prompt: "直して" }]] });
  expect(t.items.map((e) => e.askFrom)).toEqual([null, "r4.md", null, null]);
});
test("R-028 枝の記録には印を付け、許可待ちは残す。印を決める関数には会話と宛先を渡す", () => {
  const seen: Json[] = [], isSide: Answers["isSide"] = (r) => (seen.push(r!), r!.session_id === "s1");
  const t = table({ ...herdr("w1:p1", "w1:p2"), isSide }, { replies: [[1, { ...P1, session_id: "s1" }], [2, { ...P2, session_id: "s2" }]], perms: { "herdr__w1-p1": { ...P1, min: 1 } } });
  expect([t.items.map((e) => [e.side, e.perm?.id]), seen[0]]).toEqual([[[true, "p1"], [false, undefined]], { session_id: "s1", ...P1 }]);
});
test("R-029 汎用の相手の返事は Bot と同じ形の行", () => {
  const e = table(ans({ terms: null, claude: null }), { replies: [[1, { peer: { name: "fake", chat: "c1" } }]] }).items[0] as Json;
  expect([e.session, e.gen, e.bot, e.sub, e.repo, e.terminal, e.live]).toEqual(["peer.fake.c1", true, "fake", "fake", "fake", true, false]);
});
test("R-034 締めは末尾の最後の 1 つを見て、閉じてよい・返事が要る・作業待ちに分ける", () => {
  expect(["終了: OK", "終了: NG (返事待ち: 1 つ)", "終了: NG (結果待ち: CI)", "終了: OK\n\n終了: NG (返事待ち)", "ふつうの返事"].map((s) => endOf(s))).toEqual(["ok", "ng", "work", "ng", null] as any);
});

// 生死を決める順 (repo → 今の会話 → 同じ pane → 寄せる)。寄せてから同じ pane を見ると、寄せた行 (r3) の会話が前の鍵のまま残る
test("生死は R-006 → R-007 → R-008 → R-009 の順に決める", () => {
  const t = table(herdr("w1:p1"), { replies: [
    [1, { ...P1, terminal: "term_b", session_id: "s2" }], // 今の鍵の今の会話
    [2, { ...P1, terminal: "term_b", session_id: "s1" }], // 同じ鍵の前の会話 (R-007 で落ちる)
    [3, { ...P1, terminal: "term_a", session_id: "s2" }], // 同じ pane の前の鍵 (R-008 で落ち、R-009 で今の鍵に寄る)
    [4, { ...P1, terminal: "term_b", session_id: "s2", cwd: "/w/old" }], // 前の repo (R-006 で落ちる。鍵が同じなので寄らない)
  ] });
  expect(t.items.map((e) => [e.session, e.live])).toEqual([["term_b__w1-p1", true], ["term_b__w1-p1", false], ["term_b__w1-p1", true], ["term_b__w1-p1", false]]);
});

// 端末ごと閉じたと分かる行だけに shut を付ける (画面は、これが続くとその会話の打ちかけの字を消す)。中の Claude だけが終わった・書けない・一覧が取れない時は付けない
test("shut は、端末・pane・block が無いと分かっている時だけ付ける", async () => {
  const shut = (a: Partial<Answers>, raw: Json) => { const input = ans(a); return [table(input, { replies: [[1, raw]] }).items[0], table(input, { asks: { [raw.terminal ?? "herdr__w1-p1"]: { ...raw, min: 1 } } }).items[0]].map((e) => (e as Json)?.shut ?? 0); };
  const off = [0, 0], on = [7, 7]; // 7 = 一覧を取った時刻
  expect([shut({ handles: { at: 7, open: new Set(["term_b"]) } }, A), shut({ handles: { at: 7, open: new Set(["term_a"]) } }, A), shut({ handles: null, terms: null, claude: new Set() }, A), shut({}, A)]).toEqual([on, off, off, off]);
  expect((table(ans({ handles: { at: 7, open: new Set() } }), { asks: { structworker_b: { terminal: "structworker_b", min: 1 } } }).items[0] as Json).shut ?? false).toBe(false); // 作業役の端末は一覧に出ないことがある
  expect([shut({ shutPanes: new Map([["", { at: 7, closed: new Set(["w1:p1"]) }]]) }, P1), shut({ shutPanes: new Map([["", { at: 7, closed: new Set(["w1:p2"]) }]]) }, P1), shut({ shutPanes: new Map() }, P1)]).toEqual([on, off, off]);
  // 名前付きの herdr session の socket が無いだけでは、閉じたと言わない
  const named = "/x/sessions/rv/herdr.sock";
  expect(shut({ gone: new Set([named]) }, { ...P1, herdr_socket: named })).toEqual(off);
  // Orca の端末の中の herdr の pane は、pane の方で決める
  expect(shut({ handles: { at: 7, open: new Set() }, shutPanes: new Map([["", { at: 7, closed: new Set() }]]) }, { ...A, ...P1 })[0]).toBe(0);
  const REX = { session_id: "s-rex", rex_block: "block:01a2aaaa-0000-7000-8000-00000000000a" }, rexShut = (gone: string[]) => (table(ans({ rexGone: new Map(gone.map((k) => [k, 7])) }), { replies: [[1, REX]] }).items[0] as Json).shut ?? 0;
  expect([rexShut([`|${REX.rex_block}`]), rexShut([])]).toEqual([7, 0]);
});

// 許可待ちが 2 つほぼ同時に来ると、残ったファイルと一番新しい出来事が別の許可待ちを指す。ファイルの方を使う
test("許可待ちは、出来事と今のファイルの id が違えばファイルを使う", async () => {
  const ev = (id: string, tool: string, wrote: number) => JSON.stringify({ v: 1, at: "2026-12-10T12:00:00.123+09:00", wrote, conv: { by: "claude", id: "s1", session: "s1", who: null }, place: { key: "term_a", cwd: "/w/app", ref: A }, kind: "perm-ask", id, tool, detail: "", agentId: null });
  const path = file(`${STATE}/perm/term_a.json`, JSON.stringify({ id: "first", tool: "Read", detail: "a.ts", ts: "2026-12-10T12:00:00+09:00", session_id: "s1", cwd: "/w/app", ...A }));
  utimesSync(path, NOW / 1000, NOW / 1000);
  const log = (...lines: string[]) => file(`${STATE}/events/2026-12-10.jsonl`, lines.map((l) => `\n${l}\n`).join(""));
  log(ev("first", "Read", NOW + 10), ev("second", "Write", NOW + 20));
  expect((await readState()).perms.get("term_a")).toMatchObject({ id: "first", tool: "Read", detail: "a.ts" });
  log(ev("first", "Bash", NOW + 10)); // 同じ id なら出来事を使う (縮んだので全部読み直す)
  expect((await readState()).perms.get("term_a")).toMatchObject({ id: "first", tool: "Bash", ts: "2026-12-10T12:00:00+09:00" });
});
