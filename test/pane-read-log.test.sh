#!/usr/bin/env bash
# 長い待ちは手元と夜だけ。新しい試験は nightly-only に載せても PR で一度回る。
set -eu
cd "${RMV_DIR:-$(dirname "$0")/..}"
tmp=$(mktemp -d)
export HOME="$tmp" RMV_STATE_DIR="$tmp"
export RMV_PORT=18431
export RMV_ORIGINS=https://relay.test
unset RMX_PANE_COUNT RMV_PANE_COUNT
bun -e 'import "./pane-read-log.ts"'
RMX_PANE_COUNT=1 RMV_PANE_COUNT=1 bun -e 'import "./pane-read-log.ts"'
test ! -e "$tmp/pane-read.jsonl"

RMV_PANE_COUNT=1 bun -e '
import assert from "node:assert/strict";
import { readFileSync, statSync } from "node:fs";
import { countRead, listSeen } from "./pane-read-log.ts";
const file = process.env.RMV_STATE_DIR + "/pane-read.jsonl";
const events = () => readFileSync(file, "utf8").trim().split("\n").map(s => JSON.parse(s));
const session = "agent-pane-w1-p2-term_secret";
const req = new Request("http://localhost:18431/history", { headers: { referer: "https://relay.test/?s=" + session, "x-rmv-notices": "1" } });
const row = { session, repo: "secret", paneOnly: true, status: "working" };
listSeen(req)([row]);
const read = countRead(session + ".md", req);
read.got(0);
read.end(200);
assert.equal(statSync(file).mode & 0o777, 0o600);
assert.deepEqual(events().map(x => x.e), ["boot", "start", "end"]);
assert.equal(events()[2].gc, 0);
assert.equal(events()[2].s, 200);
listSeen(new Request(req.url, { headers: { "x-rmv-notices": "1" } }));
assert.equal(events().at(-1).e, "uncertain");
if (!process.env.CI || process.env.GITHUB_EVENT_NAME === "schedule") {
  const slow = countRead(session + ".md", req);
  await Bun.sleep(15500);
  assert.deepEqual(events().slice(-2).map(x => x.e), ["start", "wait"]);
  slow.got(0);
  slow.end(200);
  assert.equal(events().at(-1).ms >= 15000, true);
}
assert(!readFileSync(file, "utf8").includes("secret"));
console.log("pane-read-log ok", events().length);
'
cp "$tmp/pane-read.jsonl" "$tmp/before"
chmod 0644 "$tmp/pane-read.jsonl"
RMV_PANE_COUNT=1 bun -e 'import "./pane-read-log.ts"'
cmp "$tmp/before" "$tmp/pane-read.jsonl"
