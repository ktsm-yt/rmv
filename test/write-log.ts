// 比べる道具 (test/list-compare.py) の preload。server がファイルに書く・名前を変える・消す呼び出しを RMV_WRITE_LOG のファイルに 1 行 1 回 (時刻・何を・パス) で書き足す。
// RMV_WRITE_LOG が無い時は何もしない。node:fs は require で取った物を差し替える (ESM の import の側は読み取り専用で差し替えられないが、後から読み込む server の import にはこちらが見える)
const log = process.env.RMV_WRITE_LOG;
if (log) {
  const fs = require("node:fs"), fsp = require("node:fs/promises");
  const append = fs.appendFileSync;
  const rec = (op: string, p: unknown) => append(log, `${new Date().toISOString()}\t${op}\t${typeof p === "string" ? p : (p as any)?.name ?? String(p)}\n`);
  const wrap = (m: any, names: string[]) => { for (const n of names) { const o = m[n]; m[n] = (p: unknown, ...a: unknown[]) => (rec(n, p), o(p, ...a)); } };
  wrap(fsp, ["appendFile", "writeFile", "rename", "unlink", "rm", "mkdir", "copyFile"]);
  wrap(fs, ["writeFileSync", "renameSync", "unlinkSync", "rmSync", "mkdirSync", "copyFileSync"]);
  fs.appendFileSync = (p: unknown, ...a: unknown[]) => (p !== log && rec("appendFileSync", p), append(p, ...a));
  const write = Bun.write;
  (Bun as any).write = (p: unknown, ...a: unknown[]) => (rec("Bun.write", p), (write as any)(p, ...a));
}
