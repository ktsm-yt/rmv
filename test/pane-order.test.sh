#!/usr/bin/env bash
# 並び順トグル: 送信先リストを herdr の pane の位置の順で固定する、端末ごとの切り替え (Manager item 569。例 1〜6 は user の OK 済み)。
# 例 1: 3 の会話へ返事が届いても行はどれも動かず、3 の行の時刻だけ変わる
# 例 2: 並びは workspace の番号順、tab の中は画面の位置の順 (上の行を左から、次に下の行)。pane list の順 (分割の木の順) ではない。Codex・Antigravity の pane の行も位置の順に混ぜる
# 例 3: 紫の Bot の行は一番上。herdr の pane に居ない会話 (Orca の端末・終わった会話) は herdr の行の下に、今と同じ新しい順
# 例 4: 3 に居て ↑ を 2 回押すと、いつも 1 に移る (押す前にほかの会話へ返事が届いても)
# 例 5: 切り替えを入れていない端末は今と同じ (server は位置を読まず行に pos を付けない。並びと ↓ の行き先は新しい順)
# 例 6: 答え待ちの会話を上に寄せない。上の帯のチップ・稼働リスト・サイドバーの並びは切り替えで変わらない
# server: 印 (x-rmv-order: pane) の無い要求の行に pos を付けない (同時に投げても) / 一部だけ読めない回は前の位置を丸ごと使い、log に 1 行。zoom 中でもその回の位置を使う (herdr は zoom 中も分割の rect を返す)
# 本物の herdr・Orca・state には繋がない (herdr・orca・ps は stub、state は一時領域)。規則 (docs/rebuild/rules.md): R-208
# 実行: bash test/pane-order.test.sh   (bun / uv / playwright の chromium が要る。SHOTS=<dir> で画面の絵を残す)
#   例 5 を前の版と比べる: DEFAULT_ONLY=1 DEFAULT_OUT=<file> RMV_DIR=<前の版の写し> bash test/pane-order.test.sh を両方で回して diff
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history"
echo 2 > "$TMP/nlive"
cat > "$TMP/herdr" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_TMP/calls"
exec python3 "$TEST_TMP/herdr.py" "$@"
STUB
cat > "$TMP/herdr.py" <<'PY'
import json, os, sys, time
from pathlib import Path
root = Path(os.environ["TEST_TMP"]); st = json.loads((root / "herdr.json").read_text()); a = sys.argv[1:]; cmd = " ".join(a[:2])
LISTS = ["workspace list", "tab list", "pane list"]
if cmd in LISTS and "failLists" in st:  # herdr の server が止まった形: 3 つとも落ち、回ごとに先に落ちる呼びが替わる
    if cmd != LISTS[st["failLists"] % 3]: time.sleep(0.3)
    sys.exit(1)
say = lambda v: print(json.dumps({"result": v}))
panes = st["panes"]
if cmd == "workspace list": say({"workspaces": st["workspaces"]})
elif cmd == "tab list": say({"tabs": st["tabs"]})
elif cmd == "pane list": say({"panes": panes})
elif cmd == "agent list": say({"agents": [dict(pane_id=p["pane_id"], agent=p["agent"], agent_status=p.get("agent_status", "idle"), terminal_title=p.get("terminal_title", ""), tab_id=p["tab_id"]) for p in panes if p.get("agent")]})
elif cmd == "pane layout":
    tab = next((p["tab_id"] for p in panes if p["pane_id"] == a[3]), None)
    if tab is None or tab in st.get("failLayout", []): sys.exit(1)
    say({"layout": dict(st["layouts"][tab], tab_id=tab)})
elif cmd == "pane get":
    p = next((p for p in panes if p["pane_id"] == a[2]), None)
    if not p: print(json.dumps({"error": {"code": "pane_not_found"}})); sys.exit(1)
    say({"pane": p})
elif cmd == "pane process-info":
    pid = 201 if a[3] == "w2:p1" else 501
    say({"process_info": dict(pane_id=a[3], foreground_processes=[dict(pid=pid, argv=["/opt/bin/agy"])])})
elif cmd == "agent read": print("画面の字")  # 状態だけの行を ↓ で選んだ時の本文
elif cmd in ("pane read", "status server"): sys.exit(1)
else:
    with open(root / "unexpected", "a") as f: f.write(" ".join(a) + "\n")
    sys.exit(1)
PY
# Orca の端末 term_201 〜 term_(200+nlive) がつながっていて、その数だけ claude が走っている
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "terminal list" ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1; out=
  while [ "$i" -le "$n" ]; do out="$out${out:+,}{\"handle\":\"term_$((200 + i))\",\"worktreePath\":\"/x/orca\",\"connected\":true,\"writable\":true}"; i=$((i + 1)); done
  echo "{\"result\":{\"terminals\":[$out]}}"; exit 0
fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1
  while [ "$i" -le "$n" ]; do echo "$((200 + i)) claude"; i=$((i + 1)); done
else
  for pid in "$@"; do :; done
  echo "claude ORCA_TERMINAL_HANDLE=term_$pid"
fi
STUB
chmod +x "$TMP/herdr" "$TMP/orca" "$TMP/ps"
python3 - "$TMP" <<'PY'
import json, sys
from pathlib import Path
tmp = Path(sys.argv[1]); h = tmp / "state" / "history"
SOCK = "/x/.config/herdr/herdr.sock"  # 既定の socket のパス (記録の herdr_socket は既定 session でもパスを持つ)
def put(stem, sid, ts, body, **meta):
    (h / f"{stem}.json").write_text(json.dumps(dict(dict(session_id=sid, cwd="/x/Ferment", ts=f"2026-12-14T{ts}:00+09:00", terminal=None), **meta)))
    (h / f"{stem}.md").write_text(body)
def herdr_rec(n, pane, ts, body, **kw): put(f"20261214T{ts.replace(':', '')}00000-a{n}", f"a{n:07d}-0000-4000-8000-000000000000", ts, body, herdr_pane=pane, herdr_socket=SOCK, **kw)
# Ferment (workspace 番号 1) の tab の 8 つの pane。時刻はわざとばらばら (新しい順と位置の順が違う)。5 は答え待ちで一番新しい
herdr_rec(1, "w3:p1V", "10:40", "1 の返事")
herdr_rec(2, "w3:p24", "10:30", "2 の返事")
herdr_rec(3, "w3:p1W", "10:50", "3 の返事")
herdr_rec(4, "w3:p27", "10:20", "4 の返事")
herdr_rec(5, "w3:p1X", "10:59", "5 の返事\n\n終了: NG (返事待ち: 決めること 1 つ)")
herdr_rec(7, "w3:p1Y", "10:45", "7 の返事")
herdr_rec(8, "w3:p26", "10:55", "確定申告の返事", herdr_label="確定申告")
# my-Vault (番号 3): Vlt1 = Antigravity の返事のある行 / Vlt2 = Ferment の 4 の pane で始まり Vlt2 で再開した会話 (前の pane の記録は 4 の会話より古い)
put("20261214T105700000-g1", "91111111-0000-4000-8000-000000000000", "10:57", "Vlt1 の agy の返事", cwd="/x/my-Vault", herdr_pane="w2:p1", herdr_socket=SOCK, agent_kind="agy")
put("20261214T101000000-m-old", "92222222-0000-4000-8000-000000000000", "10:10", "再開する前の返事", herdr_pane="w3:p27", herdr_socket=SOCK)
put("20261214T105200000-m-new", "92222222-0000-4000-8000-000000000000", "10:52", "Vlt2 で再開した返事", cwd="/x/my-Vault", herdr_pane="w2:p2", herdr_socket=SOCK)
# herdr に居ない会話: Orca の端末 2 つ、終わった会話 2 つ (どの pane・端末にも居ない。一番新しい)
put("20261214T105800000-o1", "93333333-0000-4000-8000-000000000000", "10:58", "Orca の端末 1 の返事", cwd="/x/orca", terminal="term_201")
put("20261214T103500000-o2", "94444444-0000-4000-8000-000000000000", "10:35", "Orca の端末 2 の返事", cwd="/x/orca", terminal="term_202")
put("20261214T115000000-d1", "95555555-0000-4000-8000-000000000000", "11:50", "終わった会話 1", herdr_pane="w3:p99", herdr_socket=SOCK)
put("20261214T114500000-d2", "96666666-0000-4000-8000-000000000000", "11:45", "終わった会話 2", cwd="/x/orca", terminal="term_299")
# 窓口役の Bot (紫の行)
put("20261214T105800000-usher", "97777777-0000-4000-8000-000000000000", "10:58", "Usher の返事", cwd="/x/usher", orca_bot={"id": "u1", "name": "Usher", "chat": "c1", "home": "/x/usher"})
# herdr の配置: pane list は分割の木の順 (1・2・5・6・3・4・7・確定申告)、workspace list と tab list は番号の順に並んでいない
def pane(pid, tab, agent, term, label=None, cwd="/x/Ferment", **kw): return dict(dict(pane_id=pid, tab_id=tab, workspace_id=tab.split(":")[0], agent=agent, agent_status="idle", terminal_id=term, label=label, cwd=cwd), **kw)
R = lambda x, y: {"x": x, "y": y, "width": 39, "height": 30}
st = {
    "workspaces": [{"workspace_id": "w5", "number": 5, "label": "rmv"}, {"workspace_id": "w3", "number": 1, "label": "Ferment"}, {"workspace_id": "w2", "number": 3, "label": "my-Vault"}],
    "tabs": [{"tab_id": "w2:t1", "workspace_id": "w2", "number": 1}, {"tab_id": "w3:tV", "workspace_id": "w3", "number": 27}, {"tab_id": "w5:t1", "workspace_id": "w5", "number": 1}],
    "panes": [pane("w3:p1V", "w3:tV", "claude", "term_1"), pane("w3:p24", "w3:tV", "claude", "term_2"), pane("w3:p1X", "w3:tV", "claude", "term_5"),
              pane("w3:p25", "w3:tV", "codex", "term_c6", label="6", terminal_title="codex"), pane("w3:p1W", "w3:tV", "claude", "term_3"), pane("w3:p27", "w3:tV", "claude", "term_4"),
              pane("w3:p1Y", "w3:tV", "claude", "term_7"), pane("w3:p26", "w3:tV", "claude", "term_8", label="確定申告"),
              pane("w2:p1", "w2:t1", "agy", "term_v1", label="Vlt1", cwd="/x/my-Vault"), pane("w2:p2", "w2:t1", "claude", "term_v2", label="Vlt2", cwd="/x/my-Vault"),
              pane("w5:p1", "w5:t1", "agy", "term_r1", label="rmv1", cwd="/x/rmv")],
    "layouts": {
        "w3:tV": {"zoomed": False, "panes": [{"pane_id": p, "rect": r} for p, r in [("w3:p1V", R(0, 0)), ("w3:p24", R(40, 0)), ("w3:p1X", R(0, 30)), ("w3:p25", R(40, 30)), ("w3:p1W", R(79, 0)), ("w3:p27", R(118, 0)), ("w3:p1Y", R(79, 30)), ("w3:p26", R(118, 30))]]},
        "w2:t1": {"zoomed": False, "panes": [{"pane_id": "w2:p1", "rect": R(0, 0)}, {"pane_id": "w2:p2", "rect": R(40, 0)}]},
        "w5:t1": {"zoomed": False, "panes": [{"pane_id": "w5:p1", "rect": R(0, 0)}]},
    },
}
(tmp / "herdr.json").write_text(json.dumps(st))
PY
cat > "$TMP/lsof" <<'STUB'
#!/bin/sh
[ "$4" = "201" ] || exit 1
printf 'p201\nf42\nn%s/91111111-0000-4000-8000-000000000000.lock\n' "$RMV_AGY_PRESENCE_DIR"
STUB
chmod +x "$TMP/lsof"
TEST_TMP="$TMP" RMV_LSOF_BIN="$TMP/lsof" RMV_AGY_PRESENCE_DIR="$TMP/presence" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_LIVE_TTL_MS=0 RMV_MAIN_BOTS=usher RMV_HERDR_BIN="$TMP/herdr" RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_CODEX_BIN=/usr/bin/false \
  RMV_OSASCRIPT_BIN=/usr/bin/false RMV_PBPASTE_BIN=/usr/bin/false RMV_PBCOPY_BIN=/usr/bin/false RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/claude-settings.json" \
  bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "${SHOTS:-}" "${DEFAULT_ONLY:-}" "${DEFAULT_OUT:-}" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import json, sys, threading
from pathlib import Path
from urllib.request import Request, urlopen
from playwright.sync_api import expect, sync_playwright
base, tmp, shots, default_only, default_out = sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
fail = 0
def check(label, got, want):
    global fail
    ok = got == want
    print(("ok   " if ok else "FAIL ") + label + ("" if ok else f"\n       got  {got!r}\n       want {want!r}"))
    fail += 0 if ok else 1
def hist(order=None):
    return json.load(urlopen(Request(base + "/history", headers={"x-rmv-order": order} if order is not None else {})))
def pos_of(rows): return {e["session"]: e["pos"] for e in rows if "pos" in e}
def herdr(fn):
    p = tmp / "herdr.json"; st = json.loads(p.read_text()); fn(st); q = p.with_suffix(".tmp"); q.write_text(json.dumps(st)); q.replace(p)
def keys(page, sel="#cchips .chip"): return page.locator(sel).evaluate_all("els => els.map(e => e.dataset.s)")
def shot(page, name):
    if not shots: return
    page.screenshot(path=f"{shots}/{name}.png")  # 赤い枠を付ける用に、並び順トグルと送信先リストの行の位置も残す
    Path(f"{shots}/{name}.json").write_text(json.dumps(page.evaluate("() => [...document.querySelectorAll('#porder, #cchips .chip')].map(e => { const r = e.getBoundingClientRect(); return {s: e.id || e.dataset.s, r: [r.left, r.top, r.width, r.height].map(Math.round)}; })")))
def reply(stem, sid, pane, ts, body):
    h = tmp / "state" / "history"
    (h / f"{stem}.md").write_text(body)
    (h / f"{stem}.json").write_text(json.dumps(dict(session_id=sid, cwd="/x/Ferment", ts=f"2026-12-14T{ts}:00+09:00", terminal=None, herdr_pane=pane, herdr_socket="/x/.config/herdr/herdr.sock")))
H = lambda p: "herdr__" + p.replace(":", "-")
CODEX, RMV1 = "codex-pane-w3-p25-term_c6", "agent-pane-w5-p1-term_r1"
O1, O2 = "term_201", "term_202"
# 位置の順 (例 2): Ferment の 1・2・3・4 (上の行)・5・6 (Codex)・7・確定申告 (下の行) → my-Vault の Vlt1 (Antigravity)・Vlt2 (再開した会話) → rmv の rmv1 (Antigravity の状態だけの行)
BY_PANE = [H("w3:p1V"), H("w3:p24"), H("w3:p1W"), H("w3:p27"), H("w3:p1X"), CODEX, H("w3:p1Y"), H("w3:p26"), H("w2:p1"), H("w2:p2"), RMV1]
USHER = next(e["session"] for e in hist() if e.get("bot") == "Usher")

def default_rows(page):
    """例 5: 切り替えを入れずに開いた送信先リストの並びと、先頭から ↓ を押し続けた時に 📌 が移る順"""
    page.wait_for_function("document.querySelectorAll('#cchips .chip').length >= 10")
    order = keys(page)
    shot(page, "ex5-default")
    page.locator("#cchips .chip").first.click()
    page.evaluate("document.activeElement?.blur()")
    walk = [page.locator("#cchips .chip.on").get_attribute("data-s")]
    for _ in range(len(order)):
        page.keyboard.press("ArrowDown")
        walk.append(page.locator("#cchips .chip.on").get_attribute("data-s"))
    return order, walk

with sync_playwright() as p:
    b = p.chromium.launch()
    PC = dict(viewport={"width": 1440, "height": 900}, timezone_id="Asia/Tokyo")
    def open_page(order=None, extra=""):
        ctx = b.new_context(**PC); pg = ctx.new_page()
        pg.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.projR', 'open'); localStorage.setItem('rmx.chat.lives', '1');" + (f"localStorage.setItem('rmx.chat.order', {json.dumps(order)});" if order else "") + extra)
        pg.goto(base)
        return ctx, pg

    if default_only:
        ctx, pg = open_page()
        order, walk = default_rows(pg)
        Path(default_out).write_text("order\n" + "\n".join(order) + "\nwalk\n" + "\n".join(walk) + "\n")
        print("wrote", default_out)
        sys.exit(0)

    # ---- server
    # 印の無い要求・値が pane でない要求では、herdr の位置 (tab list・workspace list・pane layout) を読まない
    calls = lambda: [l for l in (tmp / "calls").read_text().splitlines() if l.startswith(("tab list", "workspace list", "pane layout"))] if (tmp / "calls").exists() else []
    n0 = len(calls()); hist(); hist("Pane"); hist("")
    check("server: 印の無い要求では herdr の位置を読まない", calls()[n0:], [])
    # 1 度も読めていない時 (layout が読めない) は、印があってもどの行にも pos を付けない
    herdr(lambda st: st.update(failLayout=["w3:tV", "w2:t1", "w5:t1"]))
    check("server: 1 度も読めていない時は pos を付けない", pos_of(hist("pane")), {})
    herdr(lambda st: st.update(failLayout=[]))
    got = pos_of(hist("pane"))
    check("server: 印のある要求は位置の順の pos", sorted(got, key=got.get), BY_PANE)
    check("server: herdr に居ない行 (Orca の端末・終わった会話・Bot) に pos は無い", {k for k in got if k.startswith("term_") or k == USHER or "p99" in k}, set())
    # 例 5 の server 側: 印の無い要求・値が pane でない要求には付けない。印のある要求と同時に投げても付かない
    check("server: 印の無い要求に pos は無い", pos_of(hist()), {})
    check("server: 印が Pane なら pos は無い", pos_of(hist("Pane")), {})
    check("server: 印が空なら pos は無い", pos_of(hist("")), {})
    out = {}
    def get(k, order): out[k] = hist(order)
    ts = [threading.Thread(target=get, args=(f"{i}{o}", o)) for i in range(4) for o in ("pane", None)]
    [t.start() for t in ts]; [t.join() for t in ts]
    check("server: 同時に投げた印の無い要求 4 つに pos は無い", [pos_of(out[f"{i}None"]) for i in range(4)], [{}] * 4)
    check("server: 同時に投げた印のある要求 4 つに pos がある", [len(pos_of(out[f"{i}pane"])) for i in range(4)], [len(BY_PANE)] * 4)
    # 一部だけ読めない回 (my-Vault の tab の layout) は、その回の配置 (1 と 2 を入れ替えた) を混ぜずに前の位置を丸ごと使う
    def swap(st):
        L = st["layouts"]["w3:tV"]["panes"]; a, c = L[0]["rect"], L[1]["rect"]; L[0]["rect"], L[1]["rect"] = c, a
    herdr(lambda st: (swap(st), st.update(failLayout=["w2:t1"])))
    check("server: 一部だけ読めない回は前の位置を丸ごと使う", pos_of(hist("pane")), got)
    check("server: 読めない回は log に 1 行", "herdr の pane の位置を読めない" in (tmp / "server.log").read_text(), True)
    nlog = lambda: (tmp / "server.log").read_text().count("herdr pane layout --pane w2:p1 が読めない")
    n1 = nlog(); hist("pane"); hist("pane")
    check("server: 同じ失敗が続く間は log を出さない", nlog(), n1)
    herdr(lambda st: (st.update(failLayout=[]), st["layouts"]["w3:tV"].update(zoomed=True)))
    swapped = pos_of(hist("pane"))
    check("server: 全部読めた回は zoom 中でも新しい配置を使う (1 と 2 が入れ替わる)", (swapped[H("w3:p24")], swapped[H("w3:p1V")]), (0, 1))
    herdr(lambda st: st["layouts"]["w3:tV"].update(zoomed=False))
    herdr(swap)
    check("server: 配置を戻すと位置も戻る", pos_of(hist("pane")), got)
    herdr(lambda st: st.update(failLayout=["w2:t1"])); hist("pane"); herdr(lambda st: st.update(failLayout=[])); hist("pane")
    check("server: 読めた後にまた読めなくなると log をまた出す", nlog(), n1 + 1)
    # 例 2: 左右で上下の仕切りがずれても、上の行を左から右、次に下の行 (行の先頭と同じ y で始まる一番低い pane の高さの半分より上で始まる pane を同じ行にまとめる)。
    # 左の半分 (p1V・p24 の下に p1X・p25) の仕切りだけ動かす: 下の行だけ y31 / 10 行下げる / 14 行下げる (本物の herdr でも左下 y22・右下 y20 になった)
    for name, top_h in (("左下の行だけ y31", 31), ("左の仕切りを 10 行下げる", 40), ("左の仕切りを 14 行下げる", 44)):
        def move(st, h=top_h):
            for q in st["layouts"]["w3:tV"]["panes"]:
                if q["rect"]["x"] < 79: q["rect"].update(height=h) if q["rect"]["y"] == 0 else q["rect"].update(y=h, height=60 - h)
        def back(st):
            for q in st["layouts"]["w3:tV"]["panes"]:
                if q["rect"]["x"] < 79: q["rect"].update(height=30) if q["rect"]["y"] == 0 else q["rect"].update(y=30, height=30)
        herdr(move); at = pos_of(hist("pane")); herdr(back)
        check(f"例 2: 仕切りがずれても上の行 → 下の行 ({name})", sorted(at, key=at.get), BY_PANE)
    # 左に全高の pane (p1V)、右の 2 段は上 h27・下 y27 (右の仕切りを上げた形)。行の境目を左の全高の pane の半分で決めると列ごとの並びになる
    TALL = {"w3:p1V": (0, 0, 60), "w3:p24": (40, 0, 27), "w3:p1W": (79, 0, 27), "w3:p27": (118, 0, 27), "w3:p1X": (40, 27, 33), "w3:p25": (79, 27, 33), "w3:p1Y": (118, 27, 33), "w3:p26": (157, 27, 33)}
    def tall(st, put=True):
        for q in st["layouts"]["w3:tV"]["panes"]:
            q.setdefault("was", dict(q["rect"]))
            x, y, hh = TALL[q["pane_id"]]; q["rect"] = dict(q["was"]) if not put else {"x": x, "y": y, "width": 39, "height": hh}
            if not put: del q["was"]
    herdr(tall); at = pos_of(hist("pane")); herdr(lambda st: tall(st, False))
    check("例 2: 左に全高の pane があっても右は上の行 → 下の行", sorted(at, key=at.get), BY_PANE)
    nall = lambda: (tmp / "server.log").read_text().count("herdr の pane の位置を読めない")
    n2 = nall()
    for k in range(4): herdr(lambda st, k=k: st.update(failLists=k)); hist("pane")
    herdr(lambda st: st.pop("failLists")); hist("pane")
    check("server: 3 つの一覧が先に落ちる順を替えて落ち続けても log は 1 行", nall(), n2 + 1)

    # ---- 例 5: 切り替えを入れていない端末は新しい順 (Bot → 動いている行を新しい順)
    NEWEST = [USHER, H("w3:p1X"), O1, H("w2:p1"), H("w3:p26"), H("w2:p2"), H("w3:p1W"), H("w3:p1Y"), H("w3:p1V"), O2, H("w3:p24"), H("w3:p27"), CODEX, RMV1]
    ctx, pg = open_page()
    order, walk = default_rows(pg)
    check("例 5: 切り替えなしの並びは今の新しい順", order, NEWEST)
    check("例 5: 切り替えなしの ↓ の行き先は並びの順", walk, NEWEST + [NEWEST[-1]])
    check("例 5: 切り替えなしの端末は印を付けて頼まない", pg.evaluate("paneOrder"), False)
    no_order = {"chips": keys(pg, "#chips .chip"), "tstat": keys(pg, "#tstat [data-s]"), "plist": pg.locator("#plist .prow[data-r]").evaluate_all("els => els.map(e => e.dataset.r).sort()")}
    ctx.close()

    # ---- 例 2・3・6: 切り替えを入れた端末
    ctx, pg = open_page("pane")
    try: pg.wait_for_function(f"[...document.querySelectorAll('#cchips .chip')].map(e => e.dataset.s).join() === {json.dumps(','.join([USHER] + BY_PANE + [O1, O2]))}", timeout=10000)
    except Exception: pass  # 並びが違えば下の check が FAIL で中身を出す
    check("例 2・3: Bot → 位置の順 (Codex・Antigravity も混ぜる) → herdr に居ない行は新しい順", keys(pg), [USHER] + BY_PANE + [O1, O2])
    check("例 2: Vlt2 で再開した会話は 1 行で、Vlt2 の位置にある (4 の位置に残らない)", keys(pg).count(H("w2:p2")), 1)
    check("例 6: 答え待ちの 5 は上に寄らず 5 番目", keys(pg).index(H("w3:p1X")), 5)
    check("例 2: 並び順トグルの字 (固定中)", pg.locator("#porder").inner_text(), "送信先の並びを新しい順に")
    shot(pg, "ex2-pane-order")
    on = {"chips": keys(pg, "#chips .chip"), "tstat": keys(pg, "#tstat [data-s]"), "plist": pg.locator("#plist .prow[data-r]").evaluate_all("els => els.map(e => e.dataset.r).sort()")}
    check("例 6: 上の帯のチップ・稼働リスト・サイドバーのフォルダは切り替え前と同じ", on, no_order)

    # ---- 例 1: 3 に返事が届いても行は動かず、3 の行の時刻だけ変わる
    before = keys(pg)
    html = lambda: dict(zip(keys(pg), pg.locator("#cchips .chip").evaluate_all("els => els.map(e => e.innerHTML)")))
    h0 = html()
    reply("20261214T113000000-a3b", "a0000003-0000-4000-8000-000000000000", "w3:p1W", "11:30", "3 の新しい返事")
    expect(pg.locator(f'#cchips .chip[data-s="{H("w3:p1W")}"] time')).to_have_text("11:30", timeout=10000)
    check("例 1: 3 に返事が届いても並びは同じ", keys(pg), before)
    h1 = html()
    check("例 1: 3 以外の行の中身は同じ", {k: v for k, v in h1.items() if k != H("w3:p1W")}, {k: v for k, v in h0.items() if k != H("w3:p1W")})
    shot(pg, "ex1-after-reply")

    # ---- 例 4: 3 を選んで欄の外で ↑ を 2 回 → 1。7 に返事が届いた後も同じ
    def up2_from_3():
        pg.locator(f'#cchips .chip[data-s="{H("w3:p1W")}"]').click()
        expect(pg.locator("#cchips .chip.on")).to_have_attribute("data-s", H("w3:p1W"))
        pg.evaluate("document.activeElement?.blur()")
        pg.keyboard.press("ArrowUp"); pg.keyboard.press("ArrowUp")
        return pg.locator("#cchips .chip.on").get_attribute("data-s")
    check("例 4: 3 から ↑↑ で 1", up2_from_3(), H("w3:p1V"))
    pg.locator(f'#cchips .chip[data-s="{H("w3:p1W")}"]').click()
    reply("20261214T114000000-a7b", "a0000007-0000-4000-8000-000000000000", "w3:p1Y", "11:40", "7 の新しい返事")
    expect(pg.locator(f'#cchips .chip[data-s="{H("w3:p1Y")}"] time')).to_have_text("11:40", timeout=10000)
    check("例 4: 7 に返事が届いた後も 3 から ↑↑ で 1", up2_from_3(), H("w3:p1V"))

    # ---- 並び順トグルを押しても、サイドバーのほかの行と右パネルは動かない (ui-toggle-stable-position)。#pdead は前に置かないので動かない
    RECTS = "() => Object.fromEntries([...document.querySelectorAll('#phead [data-view], #pdead, #porder, #cchips, #ctext, #csend, #ctoggle')].map((e, i) => { const r = e.getBoundingClientRect(); return [(e.id || e.dataset.r || 'prow') + ':' + i, [Math.round(r.left), Math.round(r.top), e.id === 'porder' ? 0 : Math.round(r.width), Math.round(r.height)]]; }))"
    r0 = pg.evaluate(RECTS)
    check("並び順トグル: #pdead がある (終わった会話がある)", any(k.startswith("pdead") for k in r0), True)
    pg.click("#porder")
    expect(pg.locator("#porder")).to_have_text("送信先の並びを固定")
    check("並び順トグル: 押しても周りの部品は動かない (戻す)", pg.evaluate(RECTS), r0)
    check("並び順トグル: 戻すと送信先リストは新しい順", keys(pg)[:3], [USHER, H("w3:p1Y"), H("w3:p1W")])
    check("並び順トグル: 戻すと localStorage は new", pg.evaluate("localStorage.getItem('rmx.chat.order')"), "new")
    pg.click("#porder")
    expect(pg.locator("#porder")).to_have_text("送信先の並びを新しい順に")
    try: pg.wait_for_function(f"document.querySelectorAll('#cchips .chip')[1]?.dataset.s === {json.dumps(H('w3:p1V'))}", timeout=5000)
    except Exception: pass
    # 一覧の更新でボタンも差し替わる。表示中の要素の取得と計測を一度に済ませる。
    def order_rect():
        return pg.evaluate("""() => {
            const {x, width, height} = document.getElementById('porder').getBoundingClientRect();
            if (!width || !height) throw Error('並び順トグルが表示されていない');
            return [x, width];
        }""")
    p0 = order_rect()
    check("並び順トグル: 固定しても操作部の位置は変わらない", pg.evaluate(RECTS), r0)
    pg.click("#pdead")
    expect(pg.locator("#pdead")).to_have_text("終了したものを隠す")
    check("履歴を開いても並び順トグルの幅と横位置は変わらない", order_rect(), p0)
    pg.click("#pdead")
    shot(pg, "toggle-on")
    ctx.close()

    # ---- 例 3: 枠に入った終わった会話も herdr の行の下に新しい順。出る行の集まりは切り替えなしと同じ
    (tmp / "nlive").write_text("1")
    herdr(lambda st: st.update(panes=[p for p in st["panes"] if p["pane_id"] in ("w3:p1V", "w3:p1W")]))
    sets = {}
    for order in ("pane", None):
        ctx, pg = open_page(order, "localStorage.setItem('rmx.proj.dead', 'show');")
        pg.wait_for_function("document.querySelectorAll('#cchips .chip').length === 6", timeout=10000)
        pg.wait_for_timeout(2500)  # 次の poll でも同じ (位置を待ってから見る)
        sets[order] = keys(pg)
        if order: shot(pg, "ex3-pane-order")
        ctx.close()
    D1, D2 = H("w3:p99"), "term_299"
    check("例 3: 動いている 3 件 (herdr 2・Orca 1) と終わった 2 件、Bot が出る", sorted(sets["pane"]), sorted([USHER, H("w3:p1V"), H("w3:p1W"), O1, D1, D2]))
    check("例 3: Bot → herdr の行 → 終わった会話と Orca の端末を新しい順", sets["pane"], [USHER, H("w3:p1V"), H("w3:p1W"), D1, D2, O1])
    check("例 3: 出る行の集まりは切り替えなしと同じ", sorted(sets["pane"]), sorted(sets[None]))
    b.close()
unexpected = tmp / "unexpected"
check("herdr に想定外の呼びが無い", unexpected.read_text() if unexpected.exists() else "", "")
print("FAIL" if fail else "PASS", f"{fail} failed")
sys.exit(1 if fail else 0)
PY
