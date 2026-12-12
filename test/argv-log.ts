// 比べる道具 (test/argv-compare.sh) の preload。server が起こす子プロセス (偽の orca・herdr・rex・codex・汎用の相手の送るコマンド…) の argv と標準入力を
// RMV_ARGV_LOG の dir に 1 プロセス 1 ファイル・1 行 1 回の JSON で書き足す。RMV_ARGV_LOG が無い時は何もしない (server の動きは変えない)
import { appendFileSync } from "node:fs";

const dir = process.env.RMV_ARGV_LOG;
if (dir) {
  const file = `${dir}/${performance.timeOrigin.toFixed(3)}_${process.pid}.jsonl`; // 名前の頭 = 起動した時刻 (ms)。並べると起動の順
  const rec = (o: object) => appendFileSync(file, JSON.stringify(o) + "\n");
  const orig = Bun.spawn;
  (Bun as any).spawn = (cmd: any, opts?: any) => {
    const argv: string[] = Array.isArray(cmd) ? cmd : cmd.cmd;
    const o = Array.isArray(cmd) ? opts : cmd;
    const p: any = orig(cmd, opts);
    const env = o?.env ? Object.fromEntries(Object.entries(o.env).filter(([k]) => /^(HERDR|ORCA|CODEX)_/.test(k))) : undefined;
    const e: Record<string, unknown> = { argv, ...(env && Object.keys(env).length ? { env } : {}) };
    const s = o?.stdin;
    if (s instanceof Uint8Array || typeof s === "string" && s !== "pipe" && s !== "ignore" && s !== "inherit") e.stdin = Buffer.from(s as any).toString();
    if (s === "pipe" && p.stdin) { // 書き終わり (end) で 1 行にする。stdin は読み取り専用なので、包んだ物を返す (Proxy)
      const parts: string[] = [], sink = p.stdin;
      const fn = (t: any, k: PropertyKey) => { const v = Reflect.get(t, k); return typeof v === "function" ? v.bind(t) : v; };
      const stdin = new Proxy(sink, { get: (t, k) =>
        k === "write" ? (d: any) => (parts.push(typeof d === "string" ? d : Buffer.from(d).toString()), t.write(d))
        : k === "end" ? (...a: any[]) => (rec({ ...e, stdin: parts.join("") }), t.end(...a)) : fn(t, k) });
      return new Proxy(p, { get: (t, k) => (k === "stdin" ? stdin : fn(t, k)) });
    }
    rec(e);
    return p;
  };
}
