#!/usr/bin/env bash
# Codex の Bot の振り分けと、最後の返事から 24 時間後の画面。検査ごとに会話・state・server を分ける。
set -eu
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
cat > "$TMP/orca" <<'STUB'
#!/usr/bin/env python3
import json, os, sys, time
from pathlib import Path
root, args = Path(os.environ["HOME"]), sys.argv[1:]
result = dict(items=[], events=[], workers=[], terminals=[], chats=[])
if args[:2] == ["bot", "chats"]:
    result["chats"] = [dict(id=os.environ["CHAT"], title="作業", home=True, closed=False, lastActivityAt=int(time.time()*1000))]
if args[:2] == ["orchestration", "send"]:
    with (root/"sent").open("a") as f:
        print(json.dumps([args, sys.stdin.read() if args[-2:] == ["--body-file", "-"] else ""]), file=f)
print(json.dumps(dict(ok=True, result=result)))
STUB
cat > "$TMP/herdr" <<'STUB'
#!/bin/sh
echo "$*" >> "$HOME/herdr.log"
case "$1 $2" in
  'pane list') cat "$HOME/panes" ;;
  'pane get') python3 -c 'import json,os,sys; print(json.dumps({"result":{"pane":next((p for p in json.load(open(os.environ["HOME"]+"/panes"))["result"]["panes"] if p["pane_id"]==sys.argv[1]),None)}}))' "$3" ;;
  'agent list') echo '{"result":{"agents":[]}}' ;;
  'tab list') echo '{"result":{"tabs":[]}}' ;;
  *) exit 1 ;;
esac
STUB
cat > "$TMP/codex" <<'STUB'
#!/bin/sh
python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@" >> "$HOME/queue"
echo "Queued message x for thread y."
STUB
chmod +x "$TMP"/{orca,herdr,codex}
uv run --with playwright python - "$TMP" <<'PY'
import json, os, re, socket, subprocess, sys, time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from uuid import uuid4
from urllib.request import urlopen
from playwright.sync_api import expect, sync_playwright

tmp = Path(sys.argv[1]).resolve()
day = 86400
silent = "確認済み\n NO_REPLY  \n"
def uid(): return str(uuid4())
def put(path, value): path.write_text(json.dumps(value))
def read(path): return json.loads(path.read_text())
def lines(path): return [json.loads(s) for s in path.read_text().splitlines() if s.strip()] if path.exists() else []
def equal(got, want):
    if got != want: raise AssertionError(f"want {want!r}, got {got!r}")

def hook(script, data, extra):
    subprocess.run([sys.executable, "hooks/"+script+".py"], input=json.dumps(data), text=True,
                   env={**env, **extra}, stdout=subprocess.PIPE, check=True, timeout=2)

def stop(text="通常の返事", *, changes=None, extra=None, missing=False, thread=None):
    thread = thread or sid
    rollout = root / (uid()+".jsonl")
    meta = dict(id=thread, source="vscode", thread_source="user", originator="orca_desktop", cwd=str(home))
    if not missing: put(rollout, dict(type="session_meta", payload={**meta, **(changes or {})}))
    hook("codex-stop", dict(hook_event_name="Stop", session_id=thread, transcript_path=str(rollout),
         cwd="/x/Usher", last_assistant_message=text), structured if extra is None else extra)

def age(path, seconds):
    ts = datetime.now(timezone.utc) - timedelta(seconds=seconds)
    put(path, dict(read(path), ts=ts.isoformat()))

def history():
    with urlopen(base+"/history", timeout=2) as res: return json.load(res)

def events():
    return [r["kind"] for f in (state/"events").glob("*.jsonl") for r in lines(f)]

def show(p, bots=False):
    p.goto(base + ("/?mode=bots" if bots else ""))
    p.wait_for_function("liveState !== null")
    if bots: expect(p.locator('.ptabs [data-m="bots"].on')).to_have_count(1)

def send(p, text):
    p.locator("#ctext").fill(text)
    with p.expect_response(lambda r: r.url.endswith("/send")) as sent:
        p.locator("#csend").click()
    equal(sent.value.status, 200)

def queued(thread, text):
    equal(lines(root/"queue"), [["queue", "--thread", thread, "--message="+text]])

def check(number, title, run):
    global total, failed, root, state, hist, sid, home, bot, structured, env, base, page, rows, row
    total += 1
    root = tmp / str(total)
    state, home = root/"state", root/"bots"/"manager"
    hist = state/"history"
    for path in (hist, home/"work"): path.mkdir(parents=True)
    sid = uid()
    bot = dict(id=uid(), name="Manager", chat=uid(), home=str(home))
    put(home/"bot.json", dict(id=bot["id"], name=bot["name"]))
    put(root/"panes", dict(result=dict(panes=[])))
    structured = dict(ORCA_STRUCTURED_SESSION="1", ORCA_AGENT_SESSION_ID=bot["chat"])
    env = dict(PATH=os.environ["PATH"], HOME=str(root), RMV_STATE_DIR=str(state), CODEX_HOME=str(root/"codex"),
               RMV_ORCA_BOTS_DIR=str(home.parent), RMV_MAIN_BOTS="", RMV_LIVE_TTL_MS="0", RMV_PS_BIN="/usr/bin/false",
               RMV_ORCA_BIN=str(tmp/"orca"), RMV_HERDR_BIN=str(tmp/"herdr"), RMV_CODEX_BIN=str(tmp/"codex"))
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    context = browser.new_context(viewport=dict(width=1440,height=900))
    context.add_init_script("localStorage.setItem('rmx.chat.open','1'); localStorage.setItem('rmx.projR','open')")
    context.set_default_timeout(2500)
    page = context.new_page()
    rows = page.locator("#cchips button")
    row = page.locator(f'#cchips [data-s="{sid}"]')
    with (root/"server.log").open("w") as log:
        proc = subprocess.Popen(["bun", "server.ts"], env=dict(env, RMV_PORT=str(port), CHAT=bot["chat"]), stdout=log, stderr=log)
        try:
            for _ in range(40):
                try:
                    history()
                    break
                except OSError:
                    if proc.poll() is not None: raise
                    time.sleep(.04)
            run()
            print(f"ok   {number} {title}", flush=True)
        except Exception as e:
            failed += 1
            detail = str(e).strip().replace("\n", " ")[:350]
            if not detail.startswith("want "): detail = f"want {title}, got {type(e).__name__} {detail}"
            print(f"FAIL {number} {title} ({detail})", flush=True)
        finally:
            context.close()
            proc.terminate()
            proc.wait()

def no_reply(screen):
    stop(silent)
    show(page)
    if screen:
        equal(rows.count(), 0)
        show(page, True)
        equal(rows.count(), 0)
    else:
        equal((len(list(hist.iterdir())), len(history()), events()), (0, 0, ["reply-none"]))

def normal(text="通常の返事"):
    stop(text)
    show(page, True)
    equal(len(list(hist.glob("*.md"))), 1)
    (file,) = hist.glob("*.json")
    m = read(file)
    equal((m.get("orca_bot"), m["cwd"], "agent_kind" in m, "session_title" in m), (bot, str(home), False, False))
    equal(bool(re.fullmatch(r"\d+T\d+-"+sid+r"-[a-f0-9]{32}-bot.md", m["name"])), True)
    equal((hist/m["name"]).read_text(), text)

def tabs():
    stop()
    show(page)
    equal(rows.count(), 0)
    page.locator("#phead [data-view=bot]").click()
    expect(page.locator("#stamp")).to_contain_text("🤖 Manager:")
    expect(rows).to_have_count(1)

def letter():
    stop()
    show(page, True)
    rows.click()
    send_letter()

def send_letter():
    body = "件名の確認\n本文の確認"
    send(page, body)
    calls = lines(root/"sent")
    equal(len(calls), 1)
    args, stdin = calls[0]
    equal(args[:6], ["orchestration","send","--to","bot:"+bot["id"],"--chat",bot["chat"]])
    equal([a for a in args if a.startswith("--subject=")], ["--subject=件名の確認"])
    equal(stdin.splitlines()[:2], body.splitlines())
    equal(lines(root/"queue"), [])

def ordinary(reason, text="通常の返事"):
    extra, changes = structured.copy(), {}
    if reason == "印なし": del extra["ORCA_STRUCTURED_SESSION"]
    if reason == "不正な ID": extra["ORCA_AGENT_SESSION_ID"] = "invalid"
    if reason == "別の repo": changes["cwd"] = str(root)
    if reason == "下の階層": changes["cwd"] = str(home/"work")
    if reason == "codex-tui": changes["originator"] = reason
    if reason == "bot.json": (home/"bot.json").write_text("{")
    stop(text, changes=changes, extra=extra)
    show(page)
    (file,) = hist.glob("*.json")
    m = read(file)
    equal((m.get("agent_kind"), "orca_bot" in m, file.with_suffix(".md").read_text()), ("codex", False, text))
    equal(([r["sid"] for r in history()], row.count()), ([sid], 1))

def excluded(reason):
    changes, extra = {}, structured.copy()
    if reason == "subagent": changes["thread_source"] = "subagent"
    if reason == "exec": changes["source"] = "exec"
    if reason == "companion":
        changes.update(originator="Claude Code", thread_source=None)
        extra["ORCA_BOT_TOOLS_TOKEN"] = "test"
    stop(changes=changes, extra=extra, missing=reason=="rollout なし")
    show(page)
    equal((list(hist.iterdir()), events(), history(), rows.count()), ([], [], [], 0))

def mixed_thread():
    stop("以前の返事", extra={})
    old = read(next(hist.glob("*.json")))["name"]
    stop("新しい返事")
    return old

def transition():
    mixed_thread()
    show(page)
    expect(row).to_contain_text("以前の返事")
    row.click()
    send_letter()
    show(page, True)
    expect(rows).to_contain_text("新しい返事")

def named_record():
    old = mixed_thread()
    res = page.request.post(base+"/send", headers={"Origin":base}, data=dict(name=old, text="続き"))
    equal(res.status, 200)
    queued(sid, "続き")
    equal(lines(root/"sent"), [])

def idle(number, seconds=day):
    stop("時間の確認", extra={})
    file = next(hist.glob("*.json"))
    age(file, seconds)
    stop("別の会話", extra={}, thread=uid())
    show(page)
    expect(rows.filter(has_text="別の会話")).to_have_count(1)
    if number == "3-a":
        equal(page.evaluate("liveState"), "ok")
        equal([page.locator(s).count() for s in [f'#cchips [data-s="{sid}"]', f'#chips [data-s="{sid}"]',
              f'#plist [data-session="{sid}"]']], [0,0,0])
        equal(file.with_suffix(".md").read_text(), "時間の確認")
        equal(read(file)["session_id"], sid)
    elif number == "3-b":
        page.locator("#pdead").evaluate("el => el.click()")
        row.click()
        expect(page.locator("#reply")).to_contain_text("時間の確認")
    elif number == "3-c":
        equal(row.count(), 0)
        stop("会話の続き", extra={})
        expect(row).to_contain_text("会話の続き", timeout=5500)
        equal([r.get("closed", False) for r in history() if r["sid"] == sid], [False,False])
    elif number == "3-d":
        equal(row.count(), 1)
        expect(row).to_have_count(0, timeout=7000)
    else:
        row.click()
        send(page, "境目")
        queued(sid, "境目")

def pin():
    def compare(thread, exit):
        stop("表示中の返事", extra={}, thread=thread)
        file = next(hist.glob(f"*-{thread}-*.json"))
        p = page.context.new_page()
        show(p)
        target = p.locator(f'#cchips [data-s="{thread}"]')
        chip = p.locator(f'#chips [data-s="{thread}"].on')
        target.click()
        expect(p.locator("#chead.dest-pin")).to_have_count(1)  # 送り先ハイライト
        expect(chip).to_have_count(1)
        expect(p.locator("#reply")).to_contain_text("表示中の返事")
        if exit:
            res = p.request.post(base+"/send", headers={"Origin":base}, data=dict(name=read(file)["name"], text="/exit"))
            equal(res.status, 200)
        else: age(file, day)
        expect(target).to_have_count(0, timeout=4000)
        return (p.locator("#chead.dest-pin").count(), chip.count(), "表示中の返事" in p.locator("#reply").inner_text(),
                p.evaluate("JSON.parse(localStorage.getItem('rmx.chat.pin'))['']") == thread)
    equal(compare(sid, False), compare(uid(), True))

def pane(agent):
    item = dict(agent=agent, pane_id="wF:pA", terminal_id="term_a", label="依頼A", cwd="/x/Usher",
                agent_status="done", terminal_title=f"作業 | Usher | {sid[:29]}...")
    put(root/"panes", dict(result=dict(panes=[item])))

def joined():
    pane("codex")
    stop("古い返事\n\n次の段落", extra={})
    age(next(hist.glob("*.json")), 25*3600)
    show(page)
    expect(rows).to_have_count(1)
    expect(rows).to_contain_text("Codex · 依頼A · 完了")
    expect(rows).to_contain_text("古い返事")
    rows.click()
    expect(page.locator("#reply")).to_contain_text("古い返事")
    send(page, "一行だけ")
    page.locator("#reply [data-pin]").first.click()
    page.wait_for_function("document.activeElement?.matches('#tray textarea, #margin textarea') && document.activeElement.id !== 'free'")
    page.locator("#free").fill("赤ペン")
    page.locator("#send").click()
    expect(page.locator("#sent")).to_contain_text("キューに登録")
    equal([(a[:3], a[3].splitlines()[-1]) for a in lines(root/"queue")],
          [(["queue","--thread",sid], text) for text in ("--message=一行だけ", "赤ペン")])

def others():
    pane("agy")
    transcript = root/"agy.jsonl"
    put(transcript, dict(type="PLANNER_RESPONSE", step_index=1, content="別の返事"))
    hook("agy-stop", dict(hookEventName="Stop", conversationId=sid, rootConversationId=sid,
         transcriptPath=str(transcript), cwd="/x/Usher"), dict(HERDR_ENV="1", HERDR_PANE_ID="wF:pA"))
    terminal, detached, manager = uid(), uid(), uid()
    for thread in (terminal, detached, manager):
        path = root/re.sub("[^A-Za-z0-9]", "-", str(home))/(thread+".jsonl")
        hook("stop-to-fragment", dict(hook_event_name="Stop", session_id=thread, transcript_path=str(path),
             cwd="/x/demo", last_assistant_message="Claude の返事"),
             structured if thread == manager else dict(ORCA_TERMINAL_HANDLE="term_a"))
        if thread == detached:
            file = next(hist.glob("*"+thread[:8]+"*.json"))
            put(file, dict(read(file), terminal=None))
    for file in hist.glob("*.json"): age(file, 25*3600)
    show(page)
    equal({r["sid"]:(r["peer"], "closed" in r, r["can"]["alive"]) for r in history() if r.get("sid")},
          {terminal:("Claude Code",False,True), detached:("Claude Code",False,True),
           sid:("Antigravity",False,True), manager:("Orca Bot",False,False)})

total = failed = 0
expect.set_options(timeout=2500)
with sync_playwright() as p:
    browser = p.chromium.launch()
    check("1-a", "NO_REPLY は reply-none だけ", lambda: no_reply(False))
    check("1-b", "メインにも Bot にも行なし", lambda: no_reply(True))
    check("1-c", "NO_REPLY の後に本文が続けば通常の記録 1 件", lambda: normal("NO_REPLY\n本文の続き"))
    check("2-a", "Bot の記録と送り先", normal)
    check("2-b", "Bot だけに 🤖 Manager:", tabs)
    check("2-c", "同じ会話へ手紙 1 回", letter)
    for reason in ["印なし", "不正な ID", "別の repo", "下の階層", "codex-tui", "bot.json"]:
        check("2-d", reason, lambda: ordinary(reason))
    check("2-e", "通常の NO_REPLY は残す", lambda: ordinary("印なし", silent))
    for reason in ["subagent", "exec", "rollout なし", "companion"]:
        check("2-g", reason, lambda: excluded(reason))
    check("2-f", "同じ thread の古い行からも同じ Bot の会話へ 1 回", transition)
    check("2-h", "古い記録の名指しはキュー", named_record)
    check("3-a", "24 時間で 3 か所から消えて記録は残る", lambda: idle("3-a"))
    check("3-b", "終了したものも表示で開く", lambda: idle("3-b"))
    check("3-c", "新しい返事で会話が戻る", lambda: idle("3-c"))
    check("3-d", "開いたまま 3 秒後に終了扱い", lambda: idle("3-d", day-3))
    check("3-e", "📌 と表示中の会話は /exit と同じ", pin)
    check("4-a", "23 時間 59 分でキューに登録", lambda: idle("4-a", day-60))
    check("4-b", "25 時間後も pane の行から送信と赤ペン", joined)
    check("4-c", "Claude・Antigravity・Bot の終了扱いは変わらない", others)
    browser.close()
print(f"{total} checks, {failed} failed")
sys.exit(int(failed != 0))
PY
