// 今の試験 (table.test.ts・ps-env.test.ts・side-tabs-server.test.sh) が Claude のプロセスと pid ごとの記録を読む口。中身は peer-claude.ts (Orca の端末の部品は place-orca.ts)。
// ponytail: 試験の import 先を変えないためだけに残す。試験を peer-claude.ts へ向け直したら消す
export { claudeElsewhere, claudeProcs, claudeTerminals, envOf } from "./peer-claude.ts";
