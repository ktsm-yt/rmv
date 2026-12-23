// 相手の部品: herdr の pane の Antigravity (agy) と、返事を保存する hook の無い agent (item 544 の例 2・例 3)。
// agy の返事の行: hooks/agy-stop.py が agent_kind: "agy" で書いた記録 (印 agy)。送るのは場所の部品 herdr (端末に打つ)。文字だけ (画像・数字キー・モデル・許可ボタンは無し)
// 状態だけの行 (印 paneOnly): herdr の pane のうち agent が claude・codex 以外の物 (agy は今の会話の返事が出ていない間だけ) を 1 pane 1 行。
//   押すと『返事は保存されていません』と画面の最後の字 (herdr agent read)。送れない (記録が無いので /send は今どおり 404)
import { countRead } from "./pane-read-log.ts";
import { sessionKey, TEXT } from "./core.ts";
import { herdrRun, type HerdrPane, readHerdrPanes } from "./place-herdr.ts";
import type { HistInput, HistItem, ListRow, Peer, Row } from "./parts.ts";

const OWN = new Set(["claude", "codex"]); // 自分の部品が行を出す種類 (peer-claude.ts・peer-codex.ts)
const PANE_ID = /^w[\da-z]+:p[\da-z]+$/i, TERM_ID = /^term_[\da-z]+$/i, KIND = /^[a-z][a-z0-9-]{0,31}$/;
// 表示名: agy → Antigravity、ほかは種類の頭を大文字 (cursor → Cursor)
export const kindName = (kind: string) => (kind === "agy" ? "Antigravity" : kind[0].toUpperCase() + kind.slice(1));
const NAME = /^agent-pane-(w[\da-z]+)-(p[\da-z]+)-(term_[\da-z]+)\.md$/i;
const refOf = (name: string) => { const m = NAME.exec(name); return m ? { pane: `${m[1]}:${m[2]}`, terminal: m[3] } : null; };
type PaneRef = { pane: string; terminal: string; kind: string; label: string; repo: string; status: string };
function paneOf(p: HerdrPane | null | undefined): PaneRef | null {
  if (typeof p?.agent !== "string" || !KIND.test(p.agent) || OWN.has(p.agent)) return null;
  if (typeof p.pane_id !== "string" || !PANE_ID.test(p.pane_id) || typeof p.terminal_id !== "string" || !TERM_ID.test(p.terminal_id)) return null;
  const label = typeof p.label === "string" ? p.label.trim() : "", cwd = typeof p.cwd === "string" ? p.cwd : "";
  return { pane: p.pane_id, terminal: p.terminal_id, kind: p.agent, label: label || p.pane_id, repo: cwd.split("/").filter(Boolean).at(-1) ?? "", status: typeof p.agent_status === "string" ? p.agent_status : "unknown" };
}
// 読む直前に pane を取り直す: 同じ terminal で、今も状態だけの行の種類の agent が居る時だけ (名前を作っても Claude の pane・素の shell の画面は返さない)
async function screenOf({ pane, terminal }: { pane: string; terminal: string }, got?: (code: number) => void): Promise<Response> {
  try {
    const g = await herdrRun(["pane", "get", pane]);
    got?.(g.code);
    const p = g.code === 0 ? paneOf(JSON.parse(g.out)?.result?.pane) : null;
    if (p?.terminal !== terminal) return new Response("選んだ端末が見つからないか、入れ替わりました", { status: 409 });
    const r = await herdrRun(["agent", "read", pane, "--source", "recent", "--lines", "30"]);
    if (r.code !== 0) return new Response("画面の字を読めません", { status: 502 });
    const fence = "`".repeat(Math.max(3, ...[...r.out.matchAll(/`+/g)].map((m) => m[0].length + 1))); // 画面の字に ``` があっても囲みが切れない
    return new Response(`返事は保存されていません\n\n${fence}text\n${r.out.replace(/\s+$/, "")}\n${fence}\n`, { headers: TEXT });
  } catch { return new Response("画面の字を読めません", { status: 502 }); }
}
const paneSession = (p: PaneRef) => `agent-pane-${p.pane.replace(":", "-")}-${p.terminal}`;
// 返事の行の pane (場所の鍵 herdr__<pane>[__<名前>] の pane。pane の ":" は鍵では "-")
const paneOfKey = (session: string) => session.split("__")[1]?.replace("-", ":") ?? null;

export const herdrAgent = {
  by: "agy", // hooks/agy-stop.py の agent_kind (出来事の conv.by)
  agent: "agy", // 場所 herdr の生死・送る前の守りが agy の pane を数える
  owns: (e: Row) => !!e.agy || !!e.paneOnly,
  can: (e: Row) => e.paneOnly
    ? { can: { send: false, keys: false, images: false, media: false, model: false, commands: false, alive: false }, peer: kindName(String(e.kind ?? "")), delivery: null }
    : { can: { send: !!e.terminal && !!e.live, keys: false, images: false, media: false, model: false, commands: false, alive: true }, peer: "Antigravity", delivery: e.terminal && e.live ? "terminal" : null },
  marks: () => ({ agy: true }),
  ownsName: (name: string) => !!refOf(name),
  async body(name: string, req: Request) {
    const ref = refOf(name);
    if (!ref || req.method !== "GET") return null;
    const count = countRead(name, req);
    const res = await screenOf(ref, count?.got);
    count?.end(res.status);
    return res;
  },
  state: (items: HistItem[]) => new Map(items.filter((e) => e.agy && e.session).map((e) => [e.name, { pane: paneOfKey(e.session!) }])), // 送信先リストの行の pane 名が空の時に出す pane
  // 記録の外の行。agy の pane は、同じ場所の鍵 (既定の socket) に現在の会話の返事が出ている時は状態だけの行を出さない
  async rows(h: Promise<HistInput>): Promise<ListRow[]> {
    const panes = (await readHerdrPanes())?.map(paneOf).filter((p): p is PaneRef => p !== null) ?? [];
    if (!panes.length) return [];
    const said = await h.then(({ items }) => new Set(items.filter((e) => e.agy && e.live).map((e) => e.session)), () => new Set<string | undefined>());
    return panes.filter((p) => p.kind !== "agy" || !said.has(sessionKey({ herdr_pane: p.pane }))).map((p) => {
      const session = paneSession(p);
      return { name: session + ".md", session, paneOnly: true, kind: p.kind, repo: p.repo, head: "", label: p.label, title: "", status: p.status, live: true, terminal: false, ts: null, agent: null, perm: null, asking: null };
    });
  },
} satisfies Peer;
