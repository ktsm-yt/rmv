#!/usr/bin/env bash
# herdr の pane の Codex の model・effort を、右パネルのプルダウンから切り替える (item 553・rmv-uca)。
#   規則 (docs/rebuild/rules.md): R-025 Codex の pane の行 / R-166 Codex の返事の行へのモデル切り替えは 409
#   例 1 model を選ぶと Codex の画面の下とプルダウンがその名前に / 例 2 effort も同じ / 例 3 作業中・許可待ち・書きかけは『今は切り替えられません』で元の値に戻る / 例 4 pane に結べない Codex (返事の行) は薄いまま
#   6〜0 のクイックボタンは Codex の pane の行で薄いまま・Claude Code の行で押せる
# 偽の herdr は Codex 0.177.4 の実物の画面 (test/codex-switch-screens/*.ansi、`herdr pane read --format ansi` で取った加工なしの物) を返し、
# `agent prompt` で打った 1 行を prompt.jsonl に書いて after.json の対応で画面を差し替える。Codex の一覧は同じ所の models_cache.json (実物から要る欄だけ残した物) を CODEX_HOME に置く
# 実行: bash test/codex-switch.test.sh (bun / uv / playwright の chromium が要る)。RMV_DIR=<写し> で壊した写しに当てる
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
SCR="$A/test/codex-switch-screens"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/codex-home" "$TMP/state/history"
cp "$SCR/models_cache.json" "$TMP/codex-home/"
cat > "$TMP/herdr" <<'STUB'
#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
T, a = Path(os.environ["TEST_TMP"]), sys.argv[1:]
def log(name, x):
    with (T / name).open("a") as f: f.write(json.dumps(x, ensure_ascii=False) + "\n")
def load(name, default):
    p = T / name
    return json.loads(p.read_text()) if p.exists() else default
if a[:2] == ["pane", "list"]: print((T / "panes.json").read_text())
elif a[:2] == ["pane", "get"]:
    p = next((p for p in load("panes.json", {})["result"]["panes"] if p["pane_id"] == a[2]), None)
    print(json.dumps({"result": {"pane": p}}))
elif a[:2] == ["pane", "read"]:
    log("reads.jsonl", a)
    queue, screens = load("queue.json", []), load("screens.json", {})
    if queue: name = queue.pop(0); (T / "queue.json").write_text(json.dumps(queue))  # 読むたびに先頭の画面 (1 回目と 2 回目で違う画面)
    else: name = screens.get(a[2])
    if not name: sys.exit(1)
    f = T / f"{name}.ansi"  # 試験の中で作った画面 (実物の写しを 1 か所だけ変えた物) を先に見る
    sys.stdout.write((f if f.exists() else Path(os.environ["SCR"]) / f"{name}.ansi").read_text())
elif a[:2] == ["agent", "prompt"]:
    log("prompt.jsonl", a[2:])
    if (T / "swap-pane").exists(): (T / "panes.json").write_text((T / "swap-pane").read_text())  # 打った直後に pane が入れ替わる
    after = load("after.json", {})
    if a[3] in after:
        screens = load("screens.json", {}); screens[a[2]] = after[a[3]]; (T / "screens.json").write_text(json.dumps(screens))
elif a[:2] == ["agent", "list"]: print(json.dumps({"result": {"agents": [{"pane_id": "wF:pH", "agent": "claude", "agent_status": "idle", "tab_id": "wF:t1"}]}}))
elif a[:2] == ["tab", "list"]: print('{"result":{"tabs":[]}}')
else:
    if a[:2] != ["workspace", "list"]: log("unexpected", a)
    sys.exit(1)
STUB
chmod +x "$TMP/herdr"
TEST_TMP="$TMP" SCR="$SCR" CODEX_HOME="$TMP/codex-home" RMV_CODEX_SWITCH_WAIT_MS=1000 RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_LIVE_TTL_MS=0 RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_CODEX_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "$SCR" <<'PY'
import json, sys
from datetime import datetime, timedelta, timezone
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

base, tmp = sys.argv[1], Path(sys.argv[2])
fails = []
def check(name, ok, got=""):
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f"  got={got!r}"))
    if not ok: fails.append(name)
def put(name, data): (tmp / name).write_text(json.dumps(data))
SID = "01a1edc0-a35a-7e11-ac64-09ebd9ae1a2c"  # 題名で pane A に結ぶ会話
OTHER = "02b2fed1-b46b-7f22-bd75-1afce0bf2b3d"  # どの pane にも結ばない会話 (返事の行だけ)
A_ = dict(agent="codex", pane_id="wF:pA", terminal_id="term_a", label="試験", cwd="/x/rmv", agent_status="idle", terminal_title=f"rmv | {SID[:29]}...")
B_ = dict(agent="codex", pane_id="wF:pB", terminal_id="term_b", label="作業中の試験", cwd="/x/rmv", agent_status="working")
C_ = dict(agent="codex", pane_id="wF:pC", terminal_id="term_c", label="許可待ちの試験", cwd="/x/rmv", agent_status="blocked")
H_ = dict(agent="claude", pane_id="wF:pH", terminal_id="term_h", label="Claude", cwd="/x/rmv", agent_status="idle")
NA, NB, NC = "codex-pane-wF-pA-term_a.md", "codex-pane-wF-pB-term_b.md", "codex-pane-wF-pC-term_c.md"
def panes(*rows): put("panes.json", {"result": {"panes": list(rows)}})
def screens(**kw): put("screens.json", {k.replace("_", ":"): v for k, v in kw.items()})
def prompts(): p = tmp / "prompt.jsonl"; return [json.loads(l) for l in p.read_text().splitlines()] if p.exists() else []
def reset(): (tmp / "prompt.jsonl").unlink(missing_ok=True); (tmp / "queue.json").unlink(missing_ok=True)
h = tmp / "state" / "history"
ts = (datetime.now(timezone.utc) - timedelta(minutes=5)).isoformat()
for n, sid, kind, extra in (("20261214T090000000-codexa.md", SID, "codex", {}), ("20261214T090100000-codexo.md", OTHER, "codex", {}),
                            ("20261214T090200000-claude.md", "8d0f3a52-1111-4222-8333-944455556666", "claude", {"herdr_pane": "wF:pH", "herdr_socket": None})):
    (h / n).write_text("返事の本文")
    (h / n.replace(".md", ".json")).write_text(json.dumps({"cwd": "/x/rmv", "session_id": sid, "ts": ts, "terminal": None, "herdr_pane": None, "agent_kind": kind, **extra}))
panes(A_, B_, C_, H_)
screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
put("after.json", {"/model gpt-6.2-sol --reasoning=high": "after-sol-high", "/model --reasoning=xhigh": "after-astra-xhigh",
                   "/model --reasoning=persistent": "reject-persistent"})

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1440, "height": 900})
    def sw(name, cmd, value, **extra):
        r = page.request.post(f"{base}/switch", headers={"Origin": base}, data={"name": name, "cmd": cmd, "value": value, **extra})
        return r.status, (r.json() if r.ok else r.text())
    # ---- /history の can.model: pane の行だけ真 (例 4)
    hist = {e["name"]: e for e in page.request.get(f"{base}/history").json()}
    check("history: Codex の pane の行は can.model が真・commands は偽", hist[NA]["can"]["model"] and not hist[NA]["can"]["commands"], hist[NA]["can"])
    codex_reply = next(e for e in hist.values() if e.get("sid") == OTHER)
    check("history: pane に結べない Codex の返事の行は can.model が偽 (例 4)", not codex_reply["can"]["model"], codex_reply["can"])
    check("history: pane A は題名で会話に結べている (liveThread を送る行)", hist[NA]["sid"] == SID, hist[NA].get("sid"))
    # ---- GET /now: 画面の下の行から今の値、Codex の一覧から候補
    now = page.request.get(f"{base}/now?name={NA}").json()
    check("now: 画面の下『GPT-6.3-Astra high』→ gpt-6.3-astra・high", (now["model"], now["effort"]) == ("gpt-6.3-astra", "high"), now)
    check("now: model の候補は一覧の visibility list の 9 つを priority の順", now["models"] == ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.1-sol", "gpt-6-astra", "gpt-6-sol", "gpt-6-luna", "gpt-5.6-luna"], now["models"])
    check("now: effort の候補は今の model の物 (persistent まで 7 つ)", now["efforts"] == ["low", "medium", "high", "xhigh", "max", "ultra", "persistent"], now["efforts"])
    # ---- 例 1: model を選ぶ → `/model <slug> --reasoning=<今の effort>`、答えは新しい組と effort の候補
    reset()
    st, body = sw(NA, "model", "gpt-6.2-sol", liveThread=SID)
    check("例1: 打った 1 行は /model gpt-6.2-sol --reasoning=high", prompts() == [["wF:pA", "/model gpt-6.2-sol --reasoning=high"]], prompts())
    check("例1: 200 で {gpt-6.2-sol, high}、effort の候補から persistent が消える", st == 200 and (body["model"], body["effort"]) == ("gpt-6.2-sol", "high") and "persistent" not in body["efforts"], (st, body))
    # ---- 例 2: effort を選ぶ → `/model --reasoning=<値>` (model はそのまま)
    reset(); screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
    st, body = sw(NA, "effort", "xhigh", liveThread=SID)
    check("例2: 打った 1 行は /model --reasoning=xhigh", prompts() == [["wF:pA", "/model --reasoning=xhigh"]], prompts())
    check("例2: 200 で {gpt-6.3-astra, xhigh}", st == 200 and (body["model"], body["effort"]) == ("gpt-6.3-astra", "xhigh"), (st, body))
    # ---- 例 3: 作業中・許可待ち・書きかけは打たずに 409
    reset(); screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
    got = [sw(NB, "model", "gpt-6.2-sol"), sw(NC, "model", "gpt-6.2-sol")]
    screens(wF_pA="draft"); got.append(sw(NA, "model", "gpt-6.2-sol", liveThread=SID))
    screens(wF_pA="empty-astra-high"); put("queue.json", ["empty-astra-high", "draft"])  # 1 回目の確かめの後に書きかけが出る
    got.append(sw(NA, "model", "gpt-6.2-sol", liveThread=SID))
    check("例3: 作業中・許可待ち・書きかけ・2 回目に書きかけ → 409 と理由", [g[0] for g in got] == [409] * 4 and [g[1] for g in got] == [
        "今は切り替えられません: 作業中", "今は切り替えられません: 許可待ち", "今は切り替えられません: 入力欄に書きかけがあります", "今は切り替えられません: 入力欄に書きかけがあります"], got)
    check("例3: どれも打った数 0", prompts() == [], prompts())
    # ---- 打った後の判定と、打つ前に断る形
    reset(); screens(wF_pA="reject-persistent")  # ① 古い ■ の行が残る画面でも footer が頼んだ組なら成功
    put("after.json", {"/model --reasoning=xhigh": "after-sol-xhigh"})
    st, body = sw(NA, "effort", "xhigh", liveThread=SID)
    check("打った後①: 古い ■ の行が残っても footer が {gpt-6.2-sol, xhigh} なら 200", st == 200 and (body["model"], body["effort"]) == ("gpt-6.2-sol", "xhigh"), (st, body))
    reset(); screens(wF_pA="after-sol-high"); put("after.json", {"/model --reasoning=persistent": "reject-persistent"})  # ② Codex の断り
    st, body = sw(NA, "effort", "persistent", liveThread=SID)
    check("打った後②: 新しい ■ の行 → 409 で Codex の字のまま", st == 409 and body == "Reasoning level 'persistent' is unavailable for gpt-6.2-sol. Available: low, medium, high, xhigh, max, ultra.", (st, body))
    reset(); screens(wF_pA="empty-astra-high"); put("after.json", {})  # ③ 画面が変わらない
    st, body = sw(NA, "model", "gpt-6.2-sol", liveThread=SID)
    check("打った後③: 待っても変わらない → 502", st == 502 and "確かめられません" in body and len(prompts()) == 1, (st, body))
    reset(); put("after.json", {"/model gpt-6.2-sol --reasoning=high": "after-sol-high"})  # ④ 打った直後に pane が入れ替わる
    put("swap-pane", {"result": {"panes": [dict(A_, terminal_id="term_changed"), B_, C_, H_]}})
    st, body = sw(NA, "model", "gpt-6.2-sol", liveThread=SID)
    check("打った後④: 確かめの間に pane が入れ替わる → 502", st == 502 and len(prompts()) == 1, (st, body))
    (tmp / "swap-pane").unlink(); panes(A_, B_, C_, H_); reset(); screens(wF_pA="empty-astra-high")
    st, body = sw(NA, "model", "gpt-6.2-sol", liveThread=OTHER)
    check("打つ前⑤: 送った会話 ID が pane の会話と違う → 409・打った数 0", st == 409 and prompts() == [], (st, body))
    # ⑥ footer の先頭に effort が無い (status_line を並べ替えた時など): model を選んでも打たない
    (tmp / "noeffort.ansi").write_text((Path(sys.argv[3]) / "empty-astra-high.ansi").read_text().replace("GPT-6.3-Astra high", "GPT-6.3-Astra"))
    screens(wF_pA="noeffort")
    st, body = sw(NA, "model", "gpt-6.2-sol", liveThread=SID)
    check("打つ前⑥: 今の effort が読めない → 409『画面から読めません』・打った数 0", st == 409 and "画面から読めません" in body and prompts() == [], (st, body))
    # ⑦ 値の検査: cmd が foo・value が数・空白や - で始まる値は打たない。一覧の slug に空白がある項目は候補に出さない
    screens(wF_pA="empty-astra-high")
    got = [sw(NA, "foo", "x")[0], sw(NA, "model", 5)[0], sw(NA, "model", "gpt-6.2-sol --reasoning=max")[0], sw(NA, "effort", "-x")[0], sw(NA, "model", "gpt 6")[0]]
    check("打つ前⑦: cmd foo・value が数・空白・- で始まる → どれも 400・打った数 0", got == [400] * 5 and prompts() == [], (got, prompts()))
    cache = tmp / "codex-home" / "models_cache.json"; good = cache.read_text()
    j = json.loads(good); j["models"][1]["slug"] = "gpt 6.2 sol"; cache.write_text(json.dumps(j))
    now = page.request.get(f"{base}/now?name={NA}").json()
    check("打つ前⑦: 一覧の slug に空白がある項目は候補に出ない", "gpt 6.2 sol" not in now["models"] and len(now["models"]) == 8, now["models"])
    cache.write_text(good)
    # ⑧ 下の行の先頭が会話の題 (『fix the bug』) や、その model が受け付けない effort: 一覧と照らして読まず、打たない
    scr = (Path(sys.argv[3]) / "empty-astra-high.ansi").read_text()
    def head(txt): (tmp / "head.ansi").write_text(scr.replace("GPT-6.3-Astra high", txt)); screens(wF_pA="head")
    def nowpair(): n = page.request.get(f"{base}/now?name={NA}").json(); return n["model"], n["effort"]
    for txt in ("fix the bug", "GPT-6.2-Sol persistent"):
        head(txt); reset()
        got = [nowpair(), sw(NA, "model", "gpt-6.2-sol", liveThread=SID), sw(NA, "effort", "xhigh", liveThread=SID)]
        check(f"打つ前⑧: 下の行の先頭が『{txt}』→ /now は空・model も effort も 409『画面から読めません』・打った数 0",
              got[0] == (None, None) and all(g[0] == 409 and "画面から読めません" in g[1] for g in got[1:]) and prompts() == [], (got, prompts()))
    cache.write_text("not json")  # 一覧が読めない時は GPT- か o<数字> で始まる表示名だけ読む
    got = []
    for txt in ("GPT-6.3-Astra high", "fix the bug"): head(txt); got.append(nowpair())
    check("打つ前⑧: 一覧が読めない時は『GPT-6.3-Astra high』だけ読み、『fix the bug』は読まない", got == [("gpt-6.3-astra", "high"), (None, None)], got)
    cache.write_text(good); reset()
    # ---- 画面 (右パネル)
    reset(); screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
    put("after.json", {"/model gpt-6.2-sol --reasoning=high": "after-sol-high", "/model --reasoning=xhigh": "after-sol-xhigh"})
    page.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    calls = []
    page.on("request", lambda r: calls.append(r.url) if "/now?" in r.url else None)
    page.goto(base)
    model, effort = page.locator('#cact .cpick[data-cmd="model"]'), page.locator('#cact .cpick[data-cmd="effort"]')
    row = lambda n: page.locator(f'#cchips button[data-s="{n[:-3]}"]')
    row(NA).click()
    expect(model).to_have_value("gpt-6.3-astra")
    check("画面: pane の行を選ぶと /now が 1 回呼ばれる", sum(NA in u for u in calls) == 1, calls)
    check("画面: プルダウンは押せて、model は 9 つ・effort は persistent まで", model.is_enabled() and model.locator("option").count() == 10 and effort.locator("option[value=persistent]").count() == 1, model.locator("option").count())
    check("画面: 6〜0 は Codex の pane の行で薄い", page.locator("#copt .q").count() > 0 and all(b.is_disabled() for b in page.locator("#copt .q").all()))
    page.evaluate("renderKeys({})")  # 読み込みの後から送り先を選んだ時の 6〜0 の作り直し (ui/chat.js renderKeys)
    check("画面: 作り直した 6〜0 も Codex の pane の行で薄い", all(b.is_disabled() for b in page.locator("#copt .q").all()))
    with page.expect_response(lambda r: r.url.endswith("/switch")) as sent:
        model.select_option("gpt-6.2-sol")
    expect(model).to_have_value("gpt-6.2-sol")
    check("例1 画面: /switch に送信と同じく会話 ID (liveThread) を添える", sent.value.request.post_data_json == {"name": NA, "cmd": "model", "value": "gpt-6.2-sol", "liveThread": SID}, sent.value.request.post_data_json)
    expect(effort.locator("option[value=persistent]")).to_have_count(0)
    check("例1 画面: model を選ぶと /model gpt-6.2-sol --reasoning=high を打ち、プルダウンが gpt-6.2-sol に・effort は high のまま", prompts()[-1] == ["wF:pA", "/model gpt-6.2-sol --reasoning=high"] and effort.input_value() == "high", prompts())
    with page.expect_response(lambda r: r.url.endswith("/switch")):
        effort.select_option("xhigh")
    expect(effort).to_have_value("xhigh")
    check("例2 画面: effort を選ぶと /model --reasoning=xhigh を打ち、プルダウンが xhigh に", prompts()[-1] == ["wF:pA", "/model --reasoning=xhigh"], prompts())
    row(NB).click()
    expect(model).to_have_value("gpt-6.3-astra")
    expect(model).to_be_enabled()
    model.select_option("gpt-6.2-sol")
    expect(page.locator("#cmsg")).to_have_text("今は切り替えられません: 作業中")
    expect(model).to_have_value("gpt-6.3-astra")
    check("例3 画面: 作業中の行でも選べ、断りが出て元の値に戻る・打った数は 2 のまま", len(prompts()) == 2, prompts())
    reply = page.locator(f'#cchips button[data-s]').filter(has_text="Codex:")
    reply.first.click()
    expect(model).to_be_disabled()
    check("例4 画面: pane に結べない Codex の返事の行はプルダウンが薄い", model.is_disabled() and effort.is_disabled())
    page.locator('#cchips button[data-s]').filter(has_text="返事の本文").filter(has_not_text="Codex").first.click()
    expect(page.locator("#csend")).to_be_enabled()
    check("画面: 6〜0 は Claude Code の行で押せる", page.locator("#copt .q").count() > 0 and all(b.is_enabled() for b in page.locator("#copt .q").all()))
    # 行を移った直後で、移った先の /now がまだの間に前の行の候補を選んでも /switch を送らない (Codex → Claude・Claude → Codex・Codex → 別の Codex)
    CL = page.locator('#cchips button[data-s]').filter(has_text="返事の本文").filter(has_not_text="Codex").first.get_attribute("data-s") + ".md"
    screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
    sent = []; page.on("request", lambda r: sent.append(r.post_data_json) if r.url.endswith("/switch") else None)
    for frm, to_, stale, back in ((NA, CL, "gpt-6.2-sol", "opus"), (CL, NA, "opus", "gpt-6.3-astra"), (NA, NB, "gpt-6.2-sol", "gpt-6.3-astra")):
        row(frm).click()
        expect(model.locator(f"option[value='{stale}']")).to_have_count(1)
        held = []; page.route(lambda u, t=to_: "/now?" in u and (t in u if t.startswith("codex-pane") else "codex-pane" not in u), lambda r: held.append(r))
        row(to_).click()
        for _ in range(40):
            if held: break
            page.wait_for_timeout(50)
        n0 = len(sent); model.select_option(stale); page.wait_for_timeout(500)
        check(f"画面: {'Codex → Claude' if to_ == CL else 'Codex → 別の Codex' if to_ == NB else 'Claude → Codex'} の行に移って /now がまだの間に前の候補 {stale} を選んでも /switch を送らない",
              len(held) == 1 and len(sent) == n0, (len(held), sent[n0:]))
        page.unroute("**/*"); [r.continue_() for r in held]
        expect(model.locator(f"option[value='{back}']")).to_have_count(1)
    # スマホ: 最下段 (📎・model・effort・送り先・送信) が Codex の一番長い組でも 1 行 (略し方は gpt- を外した残り)
    ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
    screens(wF_pA="empty-astra-high", wF_pB="empty-astra-high", wF_pC="empty-astra-high")
    for w, h in ((412, 915), (360, 780)):
        c = browser.new_context(viewport={"width": w, "height": h}, user_agent=ANDROID, has_touch=True, is_mobile=True, device_scale_factor=2)
        m = c.new_page(); m.goto(base)
        m.locator("#ptoggle").tap()
        m.locator(f'#cchips button[data-s="{NA[:-3]}"]').click()
        mm = m.locator('#cact .cpick[data-cmd="model"]')
        expect(mm).to_have_value("gpt-6.3-astra")
        m.locator("#cto").tap()  # 行を選ぶと畳まれるので、送信欄を開いてから測る (畳んだままだと幅 0 で測れない)
        expect(m.locator("#csend")).to_be_visible()
        m.evaluate("""() => { for (const [c, v] of [["model", "gpt-6.3-astra"], ["effort", "persistent"]]) { const s = document.querySelector(`#cact .cpick[data-cmd=${c}]`); s.value = v; } }""")
        g = m.evaluate("""() => { const r = (q) => document.querySelector(q).getBoundingClientRect(); return { at: r('#cattach').top, sel: r('#cact .cpick').top, eff: r('#cact .cpick[data-cmd=effort]').top, send: r('#csend').top, w: [...document.querySelectorAll('#cattach, #cact .cpick, #csend')].map((e) => e.getBoundingClientRect().width),
          txt: [...document.querySelectorAll('#cact .cpick')].map((e) => e.selectedOptions[0]?.text), over: document.documentElement.scrollWidth - innerWidth }; }""")
        check(f"スマホ {w}×{h}: Codex の最長の組 (6.3-astra・persistent) でも最下段は 1 行・横にはみ出さない", all(abs(g[k] - g["send"]) <= 2 for k in ("at", "sel", "eff")) and min(g["w"]) > 0 and g["txt"] == ["6.3-astra", "persistent"] and g["over"] <= 0, g)
        c.close()
    browser.close()
if fails:
    print(f"FAILED {len(fails)}"); sys.exit(1)
print("all ok")
PY
