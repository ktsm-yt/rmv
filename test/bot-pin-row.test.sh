#!/usr/bin/env bash
# サイドバータブ『Bot』の送信先リスト (#cchips) は新しい 5 件で切る。枠の外の会話を 📌 にした時だけ、その 1 行を足して塗りつぶしで出す (rmv-ruu)。
# 例 1: 枠の外の 📌 の行が 1 行だけ足される (枠の中の行は置き換えない・重ねない) / 例 2: 📌 を外すと消える
# 例 3: 選んでいない枠の外の Bot の行は出ない。『会話』タブの窓口役の Bot の行・端末の行は、中身も並びも 📌 の前と同じ
# 場面: PC で会話 3・6・7 件 (端末 11 件) / PC で 7 件 (端末 0 件) / スマホ 384px で 7 件 (端末 0 件)。例ごとに最後まで見て、1 つでも NG なら exit 1。
# 本物の state・Orca・herdr・Rex には繋がない (server は空の環境変数 + 一時の HOME で起動し、外のコマンドは stub か /usr/bin/false)。
# 規則 (docs/rebuild/rules.md): R-043 送信先リストの枠
# 実行: bash test/bot-pin-row.test.sh   (bun / uv / playwright の chromium が要る)
#   直す前の版で落ちるのを見る: RMV_DIR=<直す前の checkout> bash test/bot-pin-row.test.sh
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
mkdir -p "$TMP/state/history" "$TMP/home" "$TMP/bots"
echo 11 > "$TMP/nlive"
# stub: 端末 term_101 〜 term_(100+nlive) がつながっていて、その数だけ claude が走っている
cat > "$TMP/orca" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "terminal list" ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1; out=
  while [ "$i" -le "$n" ]; do out="$out${out:+,}{\"handle\":\"term_$((100 + i))\",\"worktreePath\":\"/x/demo\",\"connected\":true,\"writable\":true}"; i=$((i + 1)); done
  echo "{\"result\":{\"terminals\":[$out]}}"; exit 0
fi
echo '{}'
STUB
cat > "$TMP/ps" <<'STUB'
#!/bin/sh
if [ "$1" = -axo ]; then
  n=$(cat "$TEST_TMP/nlive"); i=1
  while [ "$i" -le "$n" ]; do echo "$((100 + i)) claude"; i=$((i + 1)); done
else
  for pid in "$@"; do :; done
  echo "claude ORCA_TERMINAL_HANDLE=term_$pid"
fi
STUB
chmod +x "$TMP/orca" "$TMP/ps"
NO=/usr/bin/false
env -i PATH=/usr/bin:/bin HOME="$TMP/home" LANG=en_US.UTF-8 TEST_TMP="$TMP" RMV_STATE_DIR="$TMP/state" RMV_PORT="$PORT" RMV_LIVE_TTL_MS=200 RMV_MAIN_BOTS=Front \
  RMV_ORCA_BIN="$TMP/orca" RMV_PS_BIN="$TMP/ps" RMV_ORCA_BOTS_DIR="$TMP/bots" RMV_PROJECTS_DIR="$TMP/projects" RMV_SESSIONS_DIR="$TMP/sessions" RMV_CC_SETTINGS="$TMP/cc.json" \
  RMV_AGY_PRESENCE_DIR="$TMP/agy" RMV_GHOSTEX_STATUS_DIR="$TMP/ghostex" CODEX_HOME="$TMP/codex" RMV_HERDR_BIN=$NO RMV_REX_BIN=$NO RMV_CODEX_BIN=$NO RMV_OPEN_BIN=$NO RMV_LSOF_BIN=$NO \
  RMV_OSASCRIPT_BIN=$NO RMV_PBPASTE_BIN=$NO RMV_PBCOPY_BIN=$NO "$(command -v bun)" "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill "$SV" 2>/dev/null || true; wait "$SV" 2>/dev/null || true; rm -r "$TMP"' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "$TMP" "$A/test/cdn" <<'PY' || { cat "$TMP/server.log" >&2; exit 1; }
import json, sys
from pathlib import Path
from playwright.sync_api import expect, sync_playwright
base, tmp = sys.argv[1], Path(sys.argv[2])
def put(stem, meta, body):
    (tmp / "state/history" / f"{stem}.md").write_text(body); (tmp / "state/history" / f"{stem}.json").write_text(json.dumps(meta))
S = lambda n: f"b{n:07d}-0000-4000-8000-000000000000"
def bot(n, name, uid):  # n が大きいほど新しい
    put(f"20261122T07{n:02d}00000-b{n:07d}-bot", {"cwd": f"/x/{name}", "session_id": S(n), "ts": f"2026-11-22T07:{n:02d}:00+09:00", "terminal": None,
        "orca_bot": {"id": uid, "name": name, "chat": f"bdfc8e14-4270-4eec-888d-b1071f1ce{n:03d}", "home": f"/x/{name}"}}, f"{name} の返事 {n}")
def workers(a, b):
    for n in range(a, b + 1): bot(n, "Worker", "d1d6349c-821c-4acf-82fc-673acd8d48df")
def live(n): (tmp / "nlive").write_text(str(n))
for n in range(1, 12):
    put(f"20261122T09{n:02d}00000-a{n:07d}", {"cwd": "/x/demo", "session_id": f"a{n:07d}-0000-4000-8000-000000000000", "ts": f"2026-11-22T09:{n:02d}:00+09:00", "terminal": f"term_{100 + n}"}, f"端末 {n} の返事")
bot(41, "Front", "f0000000-0000-4000-8000-00000000000f")  # 窓口役
workers(1, 3)
bad = []
def check(name, ok, detail):
    print(f"ok   {name}" if ok else f"NG   {name}: {detail}", flush=True)
    if not ok: bad.append(name)
ROWS = "(sel) => [...document.querySelectorAll('#cchips .chip' + sel)].map((b) => b.dataset.s)"
MOB = dict(viewport={"width": 384, "height": 800}, user_agent="Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36", is_mobile=True, has_touch=True)
with sync_playwright() as p:
    br = p.chromium.launch()

    def scene(title, total, terms, mob=False):
        """サイドバーから一番古い会話 (S(1)) を 📌 にして外す。前後は、一覧を取り直して描き直した後に見る"""
        ctx = br.new_context(**(MOB if mob else {"viewport": {"width": 1440, "height": 800}}))
        ctx.add_init_script("localStorage.setItem('rmx.chat.open', '1'); localStorage.setItem('rmx.projR', 'open')")
        ctx.route("https://cdn.jsdelivr.net/**", lambda r: r.fulfill(path=f"{sys.argv[3]}/{r.request.url.split('/npm/')[1]}") if Path(sys.argv[3], r.request.url.split("/npm/")[1]).exists() else r.abort())
        pg, errs = ctx.new_page(), []; pg.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errs.append(m.text)); pg.goto(base)
        tab = lambda m: pg.locator(f"#phead [data-view={'bot' if m else 'main'}]").click()
        def rows(sel=""):  # 画面の 2 秒ごとの取り直しと同じ poll() を 1 周待つ。poll() は失敗しても黙って終わるので、一覧 (all) が入れ替わり、catch の console.error も無いのを見る
            assert pg.evaluate("async () => { const old = all; await poll(); return all !== old; }") and not errs, f"一覧を取り直せていない: {errs}"
            pg.wait_for_function("shownName === (cur?.name ?? null)")  # 選んだ返事が出て、その描き直しも済むまで
            return pg.evaluate(ROWS, sel)
        expect(pg.locator("#cchips .chip:not(.mbot)")).to_have_count(terms, timeout=20000)
        expect(pg.locator(f"#cchips .mbot[data-s='{S(41)}']")).to_have_count(1)  # 端末 0 件の場面で、一覧が出る前の空を拾わない
        frame = [S(n) for n in range(total, max(0, total - 5), -1)]  # 📌 の無い時の行 = 新しい 5 件
        if mob:
            pg.locator("#ptoggle").tap(); pg.locator("#plist .ptabs [data-m=bots]").tap()
            pg.locator(f"#member-list [data-peer='{S(1)}']").tap()
        else:
            rows(); main = pg.locator("#cchips").inner_html()
            tab("bots"); pg.wait_for_function("MODE === 'bots'"); before = rows()
            check(f"{title}: 📌 の前は新しい {len(frame)} 件だけ", before == frame, before)
            pg.locator(f"#plist .tree-session[data-session='{S(1)}']").click()
        pg.wait_for_function("(s) => MODE === 'bots' && chatPin() === s", arg=S(1))
        got, on = rows(), pg.evaluate(ROWS, ".on")
        check(f"例 1 {title}: 選んだ会話が 1 行だけ塗りつぶしで出て、新しい {len(frame)} 件はそのまま", got.count(S(1)) == 1 and on == [S(1)] and [s for s in got if s in frame] == frame, (got, on))
        rest = [s for s in got if s not in frame and s != S(1)]
        check(f"例 3 {title}: 選んでいない枠の外の Bot の行は増えない", not rest, rest)
        if not mob:
            tab(""); pg.wait_for_function("MODE === ''")
            keys, now = rows(), pg.locator("#cchips").inner_html()
            check(f"例 3 {title}: 『会話』タブは 窓口役の Bot → 端末 {terms} 件の順で、📌 の前と 1 字も変わらない", now == main and keys == [S(41)] + [f"term_{100 + n}" for n in range(terms, 0, -1)], keys)
            tab("bots"); pg.wait_for_function("MODE === 'bots'")
            pg.locator(f"#cchips [data-s='{frame[0]}']").click()  # PC は別の行を選ぶと 📌 がそちらへ移る
        else:
            pg.locator("#chips [data-s='']").tap()  # スマホは会話チップの『最新』で外す
        pg.wait_for_function("(s) => chatPin() !== s", arg=S(1))
        after = rows()
        check(f"例 2 {title}: 📌 を外すと元の {len(frame)} 行に戻る (枠の中の行を選んでも増えない)", after == frame, after)
        ctx.close()

    scene("PC 会話 3 件・端末 11 件", 3, 11)
    workers(4, 6); scene("PC 会話 6 件・端末 11 件", 6, 11)
    workers(7, 7); scene("PC 会話 7 件・端末 11 件", 7, 11)
    live(0); scene("PC 会話 7 件・端末 0 件", 7, 0)
    scene("スマホ 384px 会話 7 件・端末 0 件", 7, 0, mob=True)
    br.close()
print(f"NG {len(bad)} 件" if bad else "全部 ok")
sys.exit(bool(bad))
PY
