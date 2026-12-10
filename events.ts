// 出来事の記録 state/events/<日付>.jsonl。hook 5 本 (hooks/stop-to-fragment.py の event) と peerReply が、今のファイルを書いた・消した後に 1 行ずつ足す。型の説明は docs/rebuild/contracts.md の (a)
import { closeSync, mkdirSync, openSync, readdirSync, unlinkSync, writeSync } from "node:fs";
import { STATE } from "./core.ts";

type EventBody = {
  at: string; // 起きた時刻 (ミリ秒まで、時差つき)。秒で切ると今のファイルの ts と同じ
  conv: { // 会話 (第一の単位)
    by: string; // "claude" | "codex" | "orca-bot" | "peer"。増えてよい
    id: string; // Claude の session_id / Codex の thread / Bot と汎用の相手の chat
    session: string | null; // 記録の session_id。汎用の相手は null
    who: { id: string; name: string } | null; // 名前のある相手 (Bot・汎用の相手)
  };
  place: { // その時いた場所。会話の鍵ではなく属性
    key: string; // 行のまとめ目印 (session_key)。汎用の相手は peer.<名前>.<chat>
    cwd: string | null;
    ref: Record<string, string | null>; // 相手に固有の宛先。名前は今のファイルの項目と同じ (terminal・herdr_pane・rex_block など)
  };
} & (
  | { kind: "start" }
  | { kind: "prompt"; text: string }
  | { kind: "reply"; record: string; prompt: string | null; title: string | null; sub: { type: string; id: string | null } | null } // 本文は history/<record>
  | { kind: "reply-none" } // Bot が NO_REPLY で終えた
  | { kind: "bg"; tasks: { id: string | null; type: string; description: string }[] } // 空 = 全部終わった
  | { kind: "perm-ask"; id: string; tool: string; detail: string; agentId: string | null }
  | { kind: "perm-clear"; id: string | null; by: string } // id = 消した許可待ちの id、by = hook の名前
);
export type RmvEvent = { v: 1; wrote: number } & EventBody; // wrote = この行を書いた時刻 (epoch のミリ秒)。今のファイルの更新時刻より後になる

const EVENTS = `${STATE}/events`, EVENT_DAYS = 7; // 残す日数は hooks/stop-to-fragment.py と同じ (片方だけ直さない)
const dayOf = (d: Date) => d.toLocaleDateString("sv-SE"); // 手元の日付の YYYY-MM-DD

// 失敗しても投げない (欠けた分は、読む側が今のファイルから補う)。改行 + JSON + 改行を 1 回の write で足す (hook と同時に書いても混ざらない)
export function appendEvent(e: EventBody): void {
  try {
    const now = new Date();
    // Date.now() はミリ秒に切り捨てるので、直前に書いたファイルの更新時刻 (小数つき) より前になる。1 足して後にする
    const row: RmvEvent = { v: 1, wrote: now.getTime() + 1, ...e };
    mkdirSync(EVENTS, { recursive: true });
    const path = `${EVENTS}/${dayOf(now)}.jsonl`;
    let fd: number, first = true;
    try { fd = openSync(path, "ax", 0o600); } catch { fd = openSync(path, "a", 0o600); first = false; }
    try { writeSync(fd, Buffer.from(`\n${JSON.stringify(row)}\n`)); } finally { closeSync(fd); }
    if (!first) return; // 古い日の掃除は、その日の最初の 1 行を書いた時だけ
    now.setDate(now.getDate() - EVENT_DAYS);
    for (const n of readdirSync(EVENTS)) if (/^\d{4}-\d{2}-\d{2}\.jsonl$/.test(n) && n.slice(0, 10) < dayOf(now)) unlinkSync(`${EVENTS}/${n}`);
  } catch {}
}
