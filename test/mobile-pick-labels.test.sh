#!/usr/bin/env bash
# スマホの model・effortプルダウン: 略さない名前 (opus / high。Codex は先頭の gpt- だけ外した 6.3-astra) が、閉じた Fold (幅 360) と開いた Fold (幅 821) の 1 行に欠けずに入る。
# 本物の state・herdr・Orca・走っている Claude は見ない (RMV_STATE_DIR を一時領域へ、orca / herdr / ps は差し替え、/now と /switch は見本の答え)。
# 実行: bash test/mobile-pick-labels.test.sh   (bun / uv / playwright の chromium が要る。firefox は任意: 無ければ SKIP)
#   RMV_DIR=<dir> で server.ts + index.html の置き場を差し替えられる (旧版に当てると FAIL = negative control)
#   SHOTS=<dir> で各状態の画面を保存する
set -u
A="$(cd "$(dirname "$0")/.." && pwd)"
RMV_DIR="${RMV_DIR:-$A}"
TMP="$(mktemp -d)"
STATE="$TMP/state"
mkdir -p "$STATE/history" "$STATE/perm"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
BASE="http://127.0.0.1:$PORT"
N="20261219T100000000-aaaaaaaa"
printf '1\\. 見本の返事です。\n\n終了: OK\n' > "$STATE/history/$N.md"
printf '{"cwd":"/tmp/rmv-fixture/alpha","session_id":"aaaaaaaa","ts":"2026-12-19T10:00:00+09:00","name":"%s.md","terminal":"term_a","prompt":"見本"}\n' "$N" > "$STATE/history/$N.json"
cp "$STATE/history/$N.md" "$STATE/latest.html"; cp "$STATE/history/$N.json" "$STATE/latest.json"

RMV_STATE_DIR="$STATE" RMV_PORT="$PORT" RMV_ORCA_BIN=/usr/bin/true RMV_HERDR_BIN=/usr/bin/false RMV_PS_BIN=/usr/bin/false RMV_LIVE_TTL_MS=0 RMV_CC_SETTINGS="$TMP/none.json" RMV_PROJECTS_DIR="$TMP/projects" bun "$RMV_DIR/server.ts" >"$TMP/server.log" 2>&1 &
SV=$!
trap 'kill $SV 2>/dev/null' EXIT
for _ in $(seq 1 50); do curl -sf "$BASE/history" >/dev/null 2>&1 && break; sleep 0.1; done

uv run --with playwright python - "$BASE" "${SHOTS:-}" <<'PY'
import json, re, sys
from playwright.sync_api import sync_playwright
base, shots = sys.argv[1], sys.argv[2]
UA = {"chromium": "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36",
      "firefox": "Mozilla/5.0 (Android 16; Mobile; rv:140.0) Gecko/140.0 Firefox/140.0"}
DEFAULT_MODELS = ["fable", "opus", "sonnet", "haiku"]
CLAUDE = {"model": "opus", "effort": "high"}
CODEX = {"model": "gpt-6.3-astra", "effort": "medium", "models": ["gpt-6.3-astra", "gpt-6.2-sol", "gpt-6-luna"], "efforts": ["low", "medium", "high", "xhigh", "max", "ultra"]}
LONG = {**CODEX, "model": "gpt-6.3-astra-extended-preview-with-a-very-long-name-2026-12-19"}
n = fail = 0
def check(label, cond, got=""):
    global n, fail
    n += 1
    print(("ok   " if cond else "FAIL ") + label + ("" if cond else f" (got {got})"))
    fail += 0 if cond else 1
# 一覧に Codex の pane の行を足す (Codex の候補を選んで送れるのは、この行だけ。形は peer-codex.ts)
CX = "codex-pane-wF-pA-term_a"
def with_codex(r):
    d = r.fetch().json()
    row = {**d[0], "name": CX + ".md", "session": CX, "sid": "bbbbbbbb", "codex": True, "codexPane": True, "label": "見本", "status": "idle", "live": True, "can": {**d[0]["can"], "send": True, "keys": False, "images": False, "media": False, "model": True, "commands": False}, "peer": "Codex", "delivery": "queue"}
    row.pop("terminal", None)
    r.fulfill(status=200, body=json.dumps([row, *d]), content_type="application/json")
def page(b, name, w, now, mobile=True, css=""):
    opt = {"user_agent": UA[name], "has_touch": True} if mobile else {}
    if mobile and name == "chromium": opt["is_mobile"] = True  # firefox は is_mobile を受けない。rmv は UA だけでスマホの並びにする
    c = b.new_context(viewport={"width": w, "height": 860}, device_scale_factor=2, color_scheme="dark", **opt)
    if not mobile: c.add_init_script("localStorage.setItem('rmx.chat.open', '1')")
    pg = c.new_page()
    pg.sent = []
    pg.route(re.compile(r"/now\?"), lambda r: r.fulfill(status=200, body=json.dumps(now), content_type="application/json"))
    def switch(r):
        j = r.request.post_data_json; pg.sent.append(j)
        r.fulfill(status=200, body=json.dumps({"model": now["model"], "effort": now["effort"], j["cmd"]: j["value"]} if "models" in now else {}), content_type="application/json")
    pg.route("**/switch", switch)
    if "models" in now: pg.route(re.compile(r"/history(\?|$)"), with_codex)
    pg.goto(base + (f"/?s={CX}" if "models" in now else ""))
    if css: pg.add_style_tag(content=css)
    pg.wait_for_function("v => document.querySelector('#cact .cpick[data-cmd=model]').value === v", arg=now["model"], timeout=10000)
    if mobile and w < 720: pg.locator("#cto").tap()
    pg.locator("#csend").wait_for(state="visible")
    pg.evaluate("document.fonts.ready")
    return pg
# need = 同じ字体で測った字の幅、room = 選んだ値を出せる幅 (字が切れても箱の幅だけでは分からない)
STATE = """() => {
  const one = (e) => { const b = e.getBoundingClientRect(), s = getComputedStyle(e); return { l: b.left, r: b.right, t: b.top, b: b.bottom, w: b.width, h: b.height, mid: b.top + b.height / 2, font: s.fontSize, over: s.textOverflow,
    hit: document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2) === e,
    ...(e.tagName === 'SELECT' && (() => { const x = document.createElement('canvas').getContext('2d'); x.font = `${s.fontWeight} ${s.fontSize} ${s.fontFamily}`;
      const text = e.selectedOptions[0].text;
      return { text, need: x.measureText(text).width, room: e.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight), opts: [...e.options].slice(1).map((o) => o.text), values: [...e.options].slice(1).map((o) => o.value) }; })()) }; };
  const q = (s) => one(document.querySelector(s)), bar = q('#cbar');
  return { model: q('#cact .cpick[data-cmd=model]'), effort: q('#cact .cpick[data-cmd=effort]'), clip: q('#cattach'), send: q('#csend'), bar, pageOver: document.documentElement.scrollWidth - innerWidth };
}"""
def one_row(g): # 1 行・左から model effort 📎 送信の順で重ならない・横にはみ出さない・どれも 44px 以上で押せる
    row = [g[k] for k in ("model", "effort", "clip", "send")]
    return (all(a["r"] <= b["l"] + .5 for a, b in zip(row, row[1:])) and all(abs(a["mid"] - row[0]["mid"]) <= 2 for a in row)
            and row[0]["l"] >= g["bar"]["l"] - .5 and row[-1]["r"] <= g["bar"]["r"] + .5 and g["pageOver"] <= 0
            and all(a["w"] >= 43.99 and a["h"] >= 43.99 and a["hit"] for a in row))
fits = lambda s: s["need"] <= s["room"] + .5
brief = lambda g: {**{k: {x: (round(v, 1) if isinstance(v, float) else v) for x, v in g[k].items() if x in ("text", "l", "r", "w", "h", "need", "room", "font")} for k in ("model", "effort", "clip", "send")}, "pageOver": g["pageOver"]}
def shot(pg, name):
    if shots: pg.screenshot(path=f"{shots}/{name}.png")
def check_configured(pg, at):
    models = ["haiku", "sonnet", "opus"]
    pg.evaluate("models => renderKeys({models})", models)
    m = pg.evaluate(STATE)["model"]
    check(f"例B {at}: models の指定順を優先し、今の opus を維持", m["opts"] == m["values"] == models and m["text"] == "opus", m)
def mobile_tests(b, name):
    has = None
    # 既定 と、中身の幅に縮む CSS (field-sizing) が無いブラウザの代わり (一番長い候補の幅になる)
    for css, tag in (("", ""), ("select { field-sizing: fixed !important; }", "・field-sizing 無効")):
        for w in (360, 821):
            at = f"{name} {b.version} 幅 {w}{tag}"
            pg = page(b, name, w, CLAUDE, css=css); g = pg.evaluate(STATE); shot(pg, f"{name}-{w}-claude{'-fixed' if css else ''}")
            print("     " + at, json.dumps(brief(g), ensure_ascii=False))
            check(f"例1 {at}: opus・high をそのまま出し、候補も略さない", (g["model"]["text"], g["effort"]["text"]) == ("opus", "high") and g["model"]["opts"] == g["model"]["values"] == DEFAULT_MODELS and g["effort"]["opts"] == ["low", "medium", "high", "xhigh", "max"], (g["model"], g["effort"]))
            check(f"例1 {at}: 欠けずに 1 行、字 12px", fits(g["model"]) and fits(g["effort"]) and one_row(g) and g["model"]["font"] == g["effort"]["font"] == "12px", brief(g))
            if not css: check_configured(pg, at)
            pg.context.close()
            pg = page(b, name, w, CODEX, css=css); g = pg.evaluate(STATE); shot(pg, f"{name}-{w}-codex{'-fixed' if css else ''}")
            print("     " + at, json.dumps(brief(g), ensure_ascii=False))
            check(f"例2 {at}: Codex は先頭の gpt- だけ外して出し、値は gpt- 付きのまま", g["model"]["text"] == "6.3-astra" and g["model"]["opts"] == ["6.3-astra", "6.2-sol", "6-luna"] and g["model"]["values"] == CODEX["models"], g["model"])
            check(f"例C {at}: Codex の effort は指定順のまま", g["effort"]["opts"] == g["effort"]["values"] == CODEX["efforts"], g["effort"])
            check(f"例3 {at}: 6.3-astra・medium が欠けず、📎・送信と重ならず 1 行", g["effort"]["text"] == "medium" and fits(g["model"]) and fits(g["effort"]) and one_row(g), brief(g))
            send = g["send"]
            pg.locator("#cact .cpick[data-cmd=model]:not(:disabled)").select_option(label="6.2-sol" if "6.2-sol" in g["model"]["opts"] else "gpt-6.2-sol")
            pg.wait_for_function("!document.querySelector('#cact .cpick[data-cmd=model]').disabled")  # 送る間だけ薄い
            m = {"value": pg.locator("#cact .cpick[data-cmd=model]").input_value(), "text": pg.evaluate(STATE)["model"]["text"]}
            check(f"例2 {at}: 6.2-sol を選ぶと gpt-6.2-sol を送り、選んだ後も 6.2-sol と出す", [(x["cmd"], x["value"]) for x in pg.sent] == [("model", "gpt-6.2-sol")] and m == {"value": "gpt-6.2-sol", "text": "6.2-sol"}, (pg.sent, m))
            pg.context.close()
            pg = page(b, name, w, LONG, css=css); g = pg.evaluate(STATE); shot(pg, f"{name}-{w}-long{'-fixed' if css else ''}")
            check(f"例3 {at}: もっと長い名前は model 側だけ … になり、送信ボタンは動かない", not fits(g["model"]) and g["model"]["over"] == "ellipsis" and fits(g["effort"]) and one_row(g) and abs(g["send"]["l"] - send["l"]) <= .5, brief(g))
            pg.context.close()
            pg = page(b, name, w, {"model": "fable[1m]", "effort": "low"}, css=css); g = pg.evaluate(STATE)
            check(f"例4 {at}: [1m] は出さず、値は fable[1m] のまま。短い low も幅 44px 以上", g["model"]["text"] == "fable" and g["model"]["values"][0] == "fable[1m]" and fits(g["model"]) and one_row(g), brief(g))
            if not css:
                pg.locator("#cact .cpick[data-cmd=effort]").select_option("xhigh"); pg.locator("#cact .cpick[data-cmd=model]:not(:disabled)").select_option("sonnet")
                pg.wait_for_function("document.querySelector('#cact .cpick[data-cmd=model]').value === 'sonnet'")
                check(f"例4 {at}: 選んで打つ値は xhigh・sonnet", [(s["cmd"], s["value"]) for s in pg.sent] == [("effort", "xhigh"), ("model", "sonnet")], pg.sent)
            pg.context.close()
            pg = page(b, name, w, {"model": "opus[1m]", "effort": "high"}, css=css); g = pg.evaluate(STATE)
            check(f"例5 {at}: 今の値が opus[1m] なら候補の opus は 1 つで、値は opus[1m]", list(zip(g["model"]["opts"], g["model"]["values"])) == [("opus", "opus[1m]"), ("fable", "fable"), ("sonnet", "sonnet"), ("haiku", "haiku")], g["model"])
            if name == "chromium" and not css:
                sel = pg.locator("#cact .cpick[data-cmd=model]"); sel.click(); pg.wait_for_function("document.querySelector('#cact .cpick[data-cmd=model]').matches(':open')")
                sel.click(force=True); pg.wait_for_function("!document.querySelector('#cact .cpick[data-cmd=model]').matches(':open')")
                check(f"例5 {at}: 開いて閉じるだけでは opus[1m] のまま、何も送らない", sel.input_value() == "opus[1m]" and pg.sent == [], (sel.input_value(), pg.sent))
            pg.context.close()
with sync_playwright() as p:
    b = p.chromium.launch()
    mobile_tests(b, "chromium")
    pg = page(b, "chromium", 1440, {"model": "fable[1m]", "effort": "medium"}, mobile=False); g = pg.evaluate(STATE); shot(pg, "pc-1440")
    print("     PC 1440", json.dumps(brief(g), ensure_ascii=False))
    check("例4 PC: [1m] を付けたまま出す", (g["model"]["text"], g["effort"]["text"]) == ("fable[1m]", "medium"), (g["model"], g["effort"]))
    pg.context.close(); pg = page(b, "chromium", 1440, CODEX, mobile=False); g = pg.evaluate(STATE); shot(pg, "pc-1440-codex")
    check("例2 PC: Codex は gpt- を付けたまま出す", g["model"]["text"] == "gpt-6.3-astra" and g["model"]["opts"] == g["model"]["values"] == CODEX["models"], g["model"])
    check("例C PC: Codex の effort は指定順のまま", g["effort"]["opts"] == g["effort"]["values"] == CODEX["efforts"], g["effort"])
    pg.context.close(); pg = page(b, "chromium", 1440, {"model": "opus[1m]", "effort": "high"}, mobile=False); g = pg.evaluate(STATE)
    check("例5 PC: [1m] を隠さないので、候補は opus[1m] と opus の両方", g["model"]["opts"] == g["model"]["values"] == ["opus[1m]", *DEFAULT_MODELS], g["model"])
    for who, now in (("Claude", CLAUDE), ("Codex", CODEX)):
        pg.context.close(); pg = page(b, "chromium", 1440, now, mobile=False)
        t = pg.evaluate("[...document.querySelectorAll('#cact .cpick')].map((e) => e.title)")
        check(f"例6 PC {who}: hover の説明は相手によらず同じ", t == ["モデルを切り替える", "エフォートを切り替える"], t)
        if who == "Claude":
            g = pg.evaluate(STATE)
            check("例A PC: Claude の既定順", g["model"]["opts"] == g["model"]["values"] == DEFAULT_MODELS, g["model"])
            check_configured(pg, "PC")
    b.close()
    try: fb = p.firefox.launch()
    except Exception as e: fb = None; print(f"SKIP firefox ({str(e).splitlines()[0][:80]})")
    if fb: mobile_tests(fb, "firefox"); fb.close()
print(f"checked {n} cases, failed {fail}")
sys.exit(1 if fail or n == 0 else 0)
PY
rc=$?
[ $rc -ne 0 ] && { echo "--- server.log"; tail -5 "$TMP/server.log"; }
exit $rc
