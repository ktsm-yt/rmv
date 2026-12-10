// ほかの process の環境変数を ps で読む 2 か所 (peer-orca-term.ts の claudeProcs と、hooks/stop-to-fragment.py の terminal_ids) の試験。
// 偽物でない本物の ps で、claude という名前の process から読めること (Mac と Linux で書き方が違う。読めないと /ext/deliver と /switch が 409 で止まる)。
// Mac では Linux の書き方を本物で試せないので、-E を断る偽の ps (procps と同じ) も当てる。実行: bun test test/ps-env.test.ts
import { afterAll, expect, test } from "bun:test";
import { chmodSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const ROOT = process.env.RMV_DIR ?? join(import.meta.dir, ".."), TMP = mkdtempSync(join(tmpdir(), "rmv-ps-")), SESSIONS = `${TMP}/sessions`;
// 何もせずに待つだけの、claude という名前の process。bun を使う: Mac は OS 付属の道具 (sleep 等) の環境変数を ps に見せない
const claude = Bun.spawn([process.execPath, "-e", "setTimeout(() => {}, 60000)"], { argv0: "claude", env: { HERDR_ENV: "1", HERDR_PANE_ID: "w9:p9", HERDR_SOCKET_PATH: "/x/herdr.sock" }, stdout: "ignore", stderr: "ignore" });
const PID = String(claude.pid);
mkdirSync(SESSIONS);
writeFileSync(`${SESSIONS}/1.json`, JSON.stringify({ sessionId: "bg-1", kind: "bg", jobId: "j1" })); // 裏の会話と、それを映している対話側 (= 上の process)
writeFileSync(`${SESSIONS}/2.json`, JSON.stringify({ sessionId: "fg-1", kind: "interactive", pid: claude.pid, parkedJobId: "j1" }));
const PROCPS = `${TMP}/ps`;
writeFileSync(PROCPS, `#!/bin/sh\ncase "$1" in -E*) exit 1;; -axo) echo "${PID} claude";; eww) echo "claude HERDR_ENV=1 HERDR_PANE_ID=w9:p9 HERDR_SOCKET_PATH=/x/herdr.sock";; esac\n`);
chmodSync(PROCPS, 0o755);
afterAll(() => { claude.kill(); rmSync(TMP, { recursive: true }); });

// 別の process で聞く: ほかの試験が process.env に入れた偽の ps を継がない。手元の本物の Claude も載るので、出すのはこの試験の pid の分だけ
const run = (cmd: string[], env: Record<string, string>) => Bun.spawnSync(cmd, { env: { PATH: process.env.PATH!, HOME: TMP, RMV_STATE_DIR: `${TMP}/state`, RMV_SESSIONS_DIR: SESSIONS, PYTHONDONTWRITEBYTECODE: "1", ...env } }).stdout.toString().trim();
const server = (env = {}) => run([process.execPath, "-e", `import { claudeProcs, envOf } from ${JSON.stringify(`${ROOT}/peer-orca-term.ts`)};
  const p = (await claudeProcs())?.find((p) => p.pid === "${PID}"); console.log(p ? envOf(p.env, "HERDR_PANE_ID") : "読めない");`], env);
const hook = (env = {}) => run(["python3", "-c", `import importlib.util, sys
s = importlib.util.spec_from_file_location("frag", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(*m.terminal_ids("bg-1"))`, `${ROOT}/hooks/stop-to-fragment.py`], env);

test("server: 本物の ps で claude の環境変数を読む", () => expect(server()).toBe("w9:p9"));
test("hook: 本物の ps で claude の環境変数を読む", () => expect(hook()).toBe("None w9:p9 /x/herdr.sock"));
test("server: Linux では -E を使わない", () => expect(server({ RMV_PLATFORM: "linux", RMV_PS_BIN: PROCPS })).toBe("w9:p9"));
test("hook: Linux では -E を使わない", () => expect(hook({ RMV_PLATFORM: "linux", RMV_PS_BIN: PROCPS })).toBe("None w9:p9 /x/herdr.sock"));
