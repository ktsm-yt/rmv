#!/usr/bin/env bash
# Orca は stub。RMV_HOOK / RMV_SERVER で旧版を指定すると対照試験になる。
set -eu
A="$(cd "$(dirname "$0")/.." && pwd)"
python3 - "$A" <<'PY'
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

root = Path(sys.argv[1])
hook = os.environ.get("RMV_HOOK", root / "hooks/stop-to-fragment.py")
server = os.environ.get("RMV_SERVER", root / "server.ts")
bot_id = "b07613b6-c790-414d-a5aa-bcac0be2e6d0"
chat = "bb9bd976-9668-4632-8f52-1c0b1c662c2c"
sid = "e6095c13-c7af-45fd-b01b-6462b4c86909"


def write_json(path, value):
    path.write_text(json.dumps(value), encoding="utf-8")


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


with tempfile.TemporaryDirectory(prefix="rmv-orca-bot-") as tmp:
    tmp = Path(tmp)
    state = tmp / "state"
    hist = state / "history"
    prompt = state / "prompt"
    paste = state / "paste"
    for path in (hist, prompt, paste):
        path.mkdir(parents=True)
    bot = tmp / "bots" / "manager"
    bot.mkdir(parents=True)
    write_json(bot / "bot.json", {"id": bot_id, "name": "Manager"})
    project = re.sub(r"[^A-Za-z0-9]", "-", str(bot))
    transcript = str(tmp / "projects" / project / f"{sid}.jsonl")
    request = {"hook_event_name": "Stop", "session_id": sid, "transcript_path": transcript,
               "cwd": "/repo/after-cd", "last_assistant_message": "Bot の返事"}
    env = {"PATH": os.environ["PATH"], "HOME": str(tmp), "CODEX_HOME": str(tmp / "codex"), "RMV_STATE_DIR": str(state),
           "RMV_ORCA_BOTS_DIR": str(bot.parent), "RMV_SESSIONS_DIR": str(tmp / "sessions"),
           "RMV_HERDR_BIN": "/usr/bin/false", "RMV_PS_BIN": "/usr/bin/false"}
    structured = {"ORCA_STRUCTURED_SESSION": "1", "ORCA_AGENT_SESSION_ID": chat,
                  "CLAUDE_CODE_ENTRYPOINT": "orca"}

    def stop(changes=None, extra_env=structured):
        subprocess.run([sys.executable, hook], input=json.dumps({**request, **(changes or {})}),
                       text=True, env={**env, **extra_env}, check=True)

    stop(extra_env={"ORCA_AGENT_SESSION_ID": chat})
    stop({"transcript_path": str(tmp / "other" / "transcript.jsonl")})
    stop({"hook_event_name": "SubagentStop", "agent_type": "worker"})
    stop(extra_env={**structured, "ORCA_AGENT_SESSION_ID": "invalid"})
    assert not list(hist.iterdir()), "非 Bot と SubagentStop が記録された"
    print("ok   hook: Bot の条件を満たさない返事は記録しない", flush=True)

    pending = prompt / f"{sid}.json"
    # Claude 端末のメタデータは 4c59e45 のキー・値を維持する。
    stop(extra_env={**structured, "ORCA_TERMINAL_HANDLE": "term_a"})
    terminal = next(hist.glob("*.json"))
    terminal_meta = read_json(terminal)
    assert {k: v for k, v in terminal_meta.items() if k not in ("ts", "name")} == {
        "cwd": request["cwd"], "session_id": sid, "terminal": "term_a", "herdr_pane": None,
        "herdr_socket": None, "herdr_label": None, "herdr_tab": None,
    }, terminal_meta
    latest = [(state / name).read_bytes() for name in ("latest.json", "latest.html")]
    write_json(pending, {"prompt": "依頼"})
    stop()
    bot_entries = list(hist.glob("*-bot.md"))
    assert len(bot_entries) == 1, f"Bot の履歴が 1 件必要: {bot_entries}"
    entry = bot_entries[0]
    meta_path = entry.with_suffix(".json")
    meta = read_json(meta_path)
    assert meta["orca_bot"] == {"id": bot_id, "name": "Manager", "chat": chat, "home": str(bot)}, meta
    assert meta["cwd"] == str(bot) and meta["terminal"] is None and meta["herdr_pane"] is None
    assert meta["prompt"] == "依頼" and not pending.exists()
    assert entry.read_text() == request["last_assistant_message"]
    assert latest == [(state / name).read_bytes() for name in ("latest.json", "latest.html")]
    print("ok   hook: cd 後の Bot の返事と宛先が残る。端末のメタデータと latest は従来どおり", flush=True)

    write_json(pending, {"prompt": "依頼"})
    stop({"last_assistant_message": "手紙で回答済み\n\nNO_REPLY\n"})
    assert not pending.exists() and list(hist.glob("*-bot.md")) == bot_entries
    print("ok   hook: NO_REPLY を記録せず依頼文を消す", flush=True)

    asked = prompt / "77777777-7777-4777-8777-777777777777.json"
    subprocess.run([sys.executable, root / "hooks/prompt-state.py"], text=True, env={**env, **structured}, check=True,
                   input=json.dumps({**request, "hook_event_name": "UserPromptSubmit", "session_id": asked.stem, "prompt": "依頼"}))
    assert read_json(asked)["orca_bot"] == meta["orca_bot"], read_json(asked)
    asked.unlink()
    print("ok   hook: Bot の依頼の記録に、返事の記録と同じ Bot の印を書く", flush=True)

    calls = tmp / "calls.jsonl"
    mode = tmp / "mode"
    stub = tmp / "orca"
    stub.write_text(f"#!{sys.executable}\n" + r'''
import json, sys, time
from pathlib import Path
directory = Path(__file__).parent
argv = sys.argv[1:]
if argv[:2] == ["bot", "item"]:
    print(json.dumps({"ok": True, "result": {"items": [], "events": []}}))
    sys.exit(0)
if argv[:2] == ["orchestration", "worker-list"]:
    print('{"ok":true,"result":{"workers":[]}}')
    sys.exit(0)
if argv[:2] == ["terminal", "list"]:
    print('{"ok":true,"result":{"terminals":[]}}')
    sys.exit(0)
if argv[:2] == ["bot", "chats"]:  # chats.json が無い = 読めない
    with (directory / "chats.log").open("a") as f:
        f.write(json.dumps(argv) + "\n")
    chats = directory / "chats.json"
    if not chats.exists():
        sys.exit(1)
    print(chats.read_text())
    sys.exit(0)
with (directory / "calls.jsonl").open("a") as f:
    f.write(json.dumps({"argv": argv, "stdin": sys.stdin.read() if argv[-2:] == ["--body-file", "-"] else "", "orca_env": sorted(k for k in __import__("os").environ if k.startswith("ORCA_"))}) + "\n")
mode = directory / "mode"
if mode.exists():
    if mode.read_text() == "exit":
        sys.exit("Bot の会話が見つかりません")
    time.sleep(40)
print('{"ok":true}')
''', encoding="utf-8")
    stub.chmod(0o700)

    # 接続の競合なしで「fetch を受けた時点で中断済み」の Request を渡す。
    preload = tmp / "abort.ts"
    preload.write_text('''
const realServe = Bun.serve;
Bun.serve = (options) => realServe({ ...options, fetch(req, server) {
  if (req.headers.get("x-test-aborted") === "1") {
    const controller = new AbortController();
    controller.abort();
    req = new Request(req, { signal: controller.signal });
  }
  return options.fetch(req, server);
}});
''', encoding="utf-8")
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    ext_origin = "http://example.invalid"

    def http(path, data=None, origin=url, headers=None):
        body = None if data is None else json.dumps(data).encode()
        req = Request(url + path, data=body, headers={"Origin": origin, "Content-Type": "application/json", **(headers or {})})
        try:
            with urlopen(req, timeout=38) as res:
                return res.status, res.read().decode()
        except HTTPError as err:
            with err:
                return err.code, err.read().decode()

    def send(text, headers=None, **options):
        return http("/send", {"name": entry.name, "text": text, **options}, headers=headers)

    def records():
        if not calls.exists(): return []
        return [row for row in map(json.loads, calls.read_text().splitlines()) if row["argv"][:2] == ["orchestration", "send"]]

    with (tmp / "server.log").open("w+") as log, subprocess.Popen(
        ["bun", "run", "--preload", str(preload), server], stdout=log, stderr=log,
        env={**env, "RMV_ORCA_BIN": str(stub), "RMV_PORT": str(port), "RMV_EXT_ORIGINS": ext_origin, "RMV_MAIN_BOTS": " mAnAgEr ", "RMV_CODEX_QUEUE_TIMEOUT_MS": "2000", "ORCA_AGENT_SESSION_ID": chat, "ORCA_TERMINAL_HANDLE": "term_x"},
    ) as proc:
        try:
            for _ in range(100):
                try:
                    if http("/keys")[0] == 200:
                        break
                except OSError:
                    if proc.poll() is not None:
                        break
                time.sleep(0.05)
            else:
                raise AssertionError("server 起動待ちが時間切れ")
            assert proc.poll() is None, "server が起動しなかった"

            args = ["orchestration", "send", "--to", f"bot:{bot_id}", "--chat", chat, "--type", "handoff", "--from", "rmv"]
            S = "\n(rmv から送っています。返事は手紙 (orchestration reply) でなく、この会話の最後の発話に書いてください。rmv はそれを読みます)"
            B = ["--body-file", "-"]
            response = send("A", reset=True, bot="ignored", chat="ignored")
            assert response[0] == 200, response
            assert records() == [{"argv": [*args, "--subject=A", *B], "stdin": S[1:], "orca_env": []}], records()
            print("ok   /send: 数字キーは題名 + 結びの 1 行。--from rmv、ORCA_* は渡さない", flush=True)

            worker = hist / "20261122T000000000-reviewer-bot.md"
            worker_meta = worker.with_suffix(".json")
            worker.write_text("隠した Bot の返事", encoding="utf-8")
            write_json(worker_meta, {**meta, "session_id": "44444444-4444-4444-8444-444444444444", "name": worker.name,
                                     "orca_bot": {**meta["orca_bot"], "name": "Reviewer", "id": "66383e77-ea45-4f17-9bd6-5b6698528645"}})
            explore = hist / "20261122T000000000-explore.md"
            explore.write_text("subagent の報告", encoding="utf-8")
            write_json(explore.with_suffix(".json"), {"cwd": "/x/demo", "session_id": "55555555-5555-4555-8555-555555555555", "ts": meta["ts"], "terminal": None, "agent": {"type": "Explore", "id": "x1"}})
            write_json(state / "keys.json", {"9": "/help"})
            # 返事がまだ無い会話の依頼 (仮の行)。窓口役でない Reviewer の分が一番新しい
            replied = datetime.fromisoformat(meta["ts"])
            asks = {"Reviewer": "88888888-8888-4888-8888-888888888888", "Manager": "99999999-9999-4999-8999-999999999999"}
            for name, ask_sid in asks.items():
                write_json(prompt / f"{ask_sid}.json", {"prompt": f"{name} への依頼", "session_id": ask_sid, "cwd": str(tmp / "bots" / name.lower()),
                    "ts": (datetime.now().astimezone() if name == "Reviewer" else replied - timedelta(minutes=1)).isoformat(timespec="seconds"),
                    "terminal": None, "herdr_pane": None, "orca_bot": {**meta["orca_bot"], "name": name, "id": bot_id if name == "Manager" else "66383e77-ea45-4f17-9bd6-5b6698528645"}})
            entries = {row["name"]: row for row in json.loads(http("/history")[1])}
            hidden, shown = (entries[f"asking-{asks[name]}.md"] for name in ("Reviewer", "Manager"))
            assert hidden["agent"]["type"] == hidden["bot"] == hidden["repo"] == "Reviewer" and hidden["live"] is False, hidden
            assert shown["agent"] is None and shown["bot"] is None, shown
            assert f"asking-{asks['Reviewer']}.md" not in [row.get("name") for row in json.loads(http("/sessions")[1])]
            assert entries[entry.name]["bot"] == entries[entry.name]["repo"] == "Manager"
            assert entries[entry.name]["terminal"] and not entries[entry.name]["live"] and entries[entry.name]["agent"] is None
            assert entries[worker.name]["agent"]["type"] == "Reviewer"
            assert all(row.get("name") not in (entry.name, worker.name) for row in json.loads(http("/sessions")[1]))
            subprocess.run(["uv", "run", "--with", "playwright", "python", "-", url], check=True, text=True, input='''
from playwright.sync_api import sync_playwright, expect
import re, sys
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page()
    page.goto(sys.argv[1], wait_until="domcontentloaded")
    expect(page.locator("#stamp")).to_contain_text("Manager:")
    expect(page.locator("#cto")).to_contain_text("Manager")
    expect(page.locator('#plist [data-r="Reviewer"]')).to_have_count(0)
    # 送信のキーの案内は、ブラウザの動く OS のキーボードに合わせる (Windows に ⌘ は無い)
    for plat, key in (("MacIntel", "⌘+Enter"), ("Win32", "Ctrl+Enter")):
        o = browser.new_context(); o.add_init_script(f"Object.defineProperty(Navigator.prototype, 'platform', {{ get: () => '{plat}' }})"); o = o.new_page()
        o.goto(sys.argv[1], wait_until="domcontentloaded")
        expect(o.locator("#ctext")).to_have_attribute("placeholder", f"メッセージを入力 ({key})")
        o.context.close()
    expect(page.locator("#cact > .q:enabled")).to_have_count(5)
    expect(page.locator('#copt [data-k="9"]')).to_be_disabled()
    expect(page.locator("#cact .cpick:disabled")).to_have_count(2)
    page.add_init_script("localStorage.setItem('rmx.projR', 'open')")  # PC はプロジェクト列が既定で閉じている
    page.goto(sys.argv[1], wait_until="domcontentloaded")
    expect(page.locator(".ptabs .prow")).to_have_text(["メイン", "Bot", "Agent"])
    page.locator("#phead [data-view=bot]").click()
    expect(page).to_have_url(re.compile(r"[?&]mode=bots"))
    expect(page.locator("#stamp")).to_contain_text("🤖 Reviewer:")
    page.goto(sys.argv[1] + "/?mode=bots", wait_until="domcontentloaded")
    expect(page.locator('.ptabs [data-m="bots"].on')).to_have_count(1)
    expect(page.locator("#stamp")).to_contain_text("🤖 Reviewer:")
    expect(page.locator('#plist [data-r="Manager"]')).to_have_count(0)
    page.goto(sys.argv[1] + "/?mode=agents", wait_until="domcontentloaded")
    expect(page.locator("#stamp")).to_contain_text("🤖 Explore:")
    expect(page.locator("#stamp")).not_to_contain_text("Reviewer")
    expect(page.locator('#plist [data-r="Reviewer"]')).to_have_count(0)
    page.goto(sys.argv[1] + "/?mode=xyz", wait_until="domcontentloaded")
    expect(page.locator('.ptabs [data-m=""].on')).to_have_count(1)
    expect(page.locator("#stamp")).to_contain_text("Manager:")
    # タブの行: PC の列 (200px) とスマホの ☰ の一覧で、3 つが 1 行に並び列の右端から 4px 以上内側
    TABS = "(() => { const p = document.querySelector('#plist').getBoundingClientRect(), b = [...document.querySelectorAll('.ptabs .prow')].map((e) => e.getBoundingClientRect()); return { n: b.length, right: b.at(-1)?.right, max: p.right - 4, tops: b.map((r) => Math.round(r.top)) }; })()"
    page.set_viewport_size({"width": 1280, "height": 800})
    page.goto(sys.argv[1], wait_until="domcontentloaded")
    expect(page.locator(".ptabs .prow")).to_have_count(3)
    g = page.evaluate(TABS)
    assert g["right"] <= g["max"] and len(set(g["tops"])) == 1, g
    print("     PC 1280x800 のタブの行:", g, flush=True)
    ANDROID = "Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36"
    m = browser.new_context(viewport={"width": 384, "height": 800}, user_agent=ANDROID, is_mobile=True, has_touch=True, device_scale_factor=2).new_page()
    m.goto(sys.argv[1], wait_until="domcontentloaded")
    expect(m.locator(".ptabs .prow")).to_have_count(3)
    m.locator("#ptoggle").tap()
    expect(m.locator("#proj")).to_be_visible()
    g = m.evaluate(TABS)
    assert g["right"] <= g["max"] and len(set(g["tops"])) == 1, g
    print("     スマホ 384x800 のタブの行:", g, flush=True)
    browser.close()
''')
            worker.unlink()
            worker_meta.unlink()
            explore.unlink()
            explore.with_suffix(".json").unlink()
            for ask_sid in asks.values():
                (prompt / f"{ask_sid}.json").unlink()
            print("ok   画面: メインは窓口役、他は Bot タブ (返事待ちも)。Bot では 1〜5 だけ有効", flush=True)

            annotation = "-先頭の指摘\n\n2 行目の指摘"
            response = send(annotation)
            assert response[0] == 200, response
            assert records()[-1] == {"argv": [*args, "--subject=-先頭の指摘", *B], "stdin": annotation + S, "orca_env": []}
            attachment = paste / "123-abcdef12.png"
            attachment.touch()
            response = send(annotation, images=[str(attachment)])
            assert response[0] == 200, response
            assert records()[-1]["stdin"] == f"{annotation}\n{attachment}{S}"
            response = send("", images=[str(attachment)])
            assert response[0] == 200, response
            assert records()[-1] == {"argv": [*args, "--subject=画像", *B], "stdin": str(attachment) + S, "orca_env": []}
            response = send("😀" * 81)
            assert response[0] == 200, response
            assert records()[-1] == {"argv": [*args, "--subject=" + "😀" * 80, *B], "stdin": "😀" * 81 + S, "orca_env": []}
            audit = [json.loads(line) for line in (state / "send.jsonl").read_text().splitlines()]
            assert len(audit) == len(records()) and all(row["bot"] == bot_id and row["chat"] == chat and row["name"] == entry.name for row in audit)
            print("ok   /send: 赤ペンの全文・添付パスを stdin に渡し、送信先を記録する", flush=True)

            before = len(records())
            response = http("/switch", {"name": entry.name, "cmd": "model", "value": "sonnet"})
            assert response[0] == 409, response
            response = http("/ext/deliver", {"sid": sid, "ticket": "20261122-000000-000000"}, origin=ext_origin)
            assert response[0] == 409, response
            response = send("bad\0text")
            assert response[0] == 400, response
            write_json(meta_path, {**meta, "orca_bot": {**meta["orca_bot"], "chat": "invalid"}})
            response = send("ok")
            assert response[0] == 409, response
            write_json(meta_path, meta)
            response = send("A", headers={"X-Test-Aborted": "1"})
            assert response[0] == 499, response
            entry.unlink()
            response = send("A")
            assert response[0] == 404, response
            entry.write_text(request["last_assistant_message"], encoding="utf-8")
            assert len(records()) == before
            print("ok   /send: 切替・外部配送・不正宛先・NUL・中断・削除済みで CLI を呼ばない", flush=True)

            mode.write_text("exit")
            response = send("A")
            assert response[0] == 502 and "Bot の会話が見つかりません" in response[1], response
            mode.write_text("slow")
            response = send("A")
            assert response[0] == 504 and "届いたか不明" in response[1], response
            assert len(records()) == before + 2, records()
            print("ok   /send: 終了コード 1 は 502、時間切れ (試験は 2 秒) は 504。再送しない", flush=True)

            # Look around の回 (Orca が読むだけにする会話) の返事の行は、その Bot の Home の会話へ回す (item 295)
            mode.unlink()
            look_chat = "1b2c3d4e-5f60-4718-8a9b-0c1d2e3f4a5b"
            home_chat = "2c3d4e5f-6071-4829-9bac-1d2e3f4a5b6c"
            look = hist / "20261122T000000001-look-bot.md"
            look.write_text("Look around の返事", encoding="utf-8")
            look_meta = {**meta, "name": look.name, "session_title": "Look around", "orca_bot": {**meta["orca_bot"], "chat": look_chat}}
            write_json(look.with_suffix(".json"), look_meta)
            listed = lambda *chats: write_json(tmp / "chats.json", {"ok": True, "result": {"chats": [{"id": c, "title": t, "home": h, "closed": False, "lastActivityAt": int(time.time() * 1000)} for c, t, h in chats]}})
            listed((chat, "作業の会話", False), (home_chat, "Home", True))
            chats_log = tmp / "chats.log"
            asked = lambda: chats_log.read_text().count("\n") if chats_log.exists() else 0
            note = f"(この文は Manager の会話『Look around』の返事への返事です。その会話は読むだけなので Home に送りました。元の返事: {hist}/{look.name})"
            home_args = [*args[:5], home_chat, *args[6:]]
            def send_look(text, **options):
                return http("/send", {"name": look.name, "text": text, **options})
            response = send_look("A")
            assert response[0] == 200 and json.loads(response[1]).get("home") is True, response
            assert records()[-1] == {"argv": [*home_args, "--subject=A", *B], "stdin": f"A\n{note}{S}", "orca_env": []}, records()[-1]
            response = send_look("", images=[str(attachment)])
            assert response[0] == 200, response
            assert records()[-1] == {"argv": [*home_args, "--subject=画像", *B], "stdin": f"{note}\n{attachment}{S}", "orca_env": []}, records()[-1]
            audit = json.loads((state / "send.jsonl").read_text().splitlines()[-1])
            assert {k: audit.get(k) for k in ("name", "chat", "home", "from")} == {"name": look.name, "chat": home_chat, "home": True, "from": look_chat}, audit
            print("ok   /send: Look around の返事の行は Home の会話へ、元の文・案内の 1 行・結びの順で送る", flush=True)

            def plain(why):  # 今までどおり行の会話へ送る (案内の 1 行なし、home の印なし)
                response = send_look("A")
                assert response[0] == 200 and "home" not in json.loads(response[1]), (why, response)
                assert records()[-1] == {"argv": [*args[:5], look_meta["orca_bot"]["chat"], *args[6:], "--subject=A", *B], "stdin": S[1:], "orca_env": []}, (why, records()[-1])
                assert "home" not in json.loads((state / "send.jsonl").read_text().splitlines()[-1]), why
            listed((look_chat, "Look around", False), (home_chat, "Home", True))
            plain("行の会話が一覧にある")
            listed((chat, "作業の会話", False), (home_chat, "Home", False))
            plain("一覧に Home が無い")
            listed()
            plain("一覧が空")
            (tmp / "chats.json").unlink()
            plain("一覧が読めない")
            listed((chat, "作業の会話", False), (home_chat, "Home", True))
            n = asked()
            write_json(look.with_suffix(".json"), {**look_meta, "session_title": "留守中の見回り"})
            plain("題が Look around でない")
            assert asked() == n + 1, "題が違う行で Look around のために一覧を読んだ (窓口役の行は冷えたかを見るために 1 回だけ読む)"
            write_json(look.with_suffix(".json"), {**look_meta, "orca_bot": {**look_meta["orca_bot"], "chat": "invalid"}})
            before = len(records())
            response = send_look("A")
            assert response[0] == 409 and len(records()) == before and asked() == n + 1, response
            look.unlink()
            look.with_suffix(".json").unlink()
            print("ok   /send: 題・一覧の有無・Home の有無・一覧が読めないのどれかが欠けたら今までどおり。宛先が UUID でなければ 409", flush=True)
            # Codex の題は hook の記録でなく、隔離した session_index.jsonl から引く。
            codex_home = Path(env["CODEX_HOME"])
            codex_home.mkdir()
            index = codex_home / "session_index.jsonl"
            row_sid = "3d4e5f60-7182-493a-8bcd-2e3f4a5b6c7d"
            codex_row = f"20261122T000000002-{row_sid}-{'1' * 32}-bot.md"
            claude_row = f"20261122T000000003-{row_sid[:8]}-bot.md"
            index_row = lambda title: json.dumps({"id": row_sid, "thread_name": title}) + "\n"
            listed((home_chat, "Home", True))
            failures = []
            def check_codex(label, destination, *, row=codex_row, bot_name="Other", home=False):
                path = hist / row
                path.write_text("見回りの見本", encoding="utf-8")
                value = {k: v for k, v in look_meta.items() if k != "session_title"}
                value.update(name=row, session_id=row_sid, orca_bot={**look_meta["orca_bot"], "name": bot_name})
                write_json(path.with_suffix(".json"), value)
                n = len(records())
                response = http("/send", {"name": row, "text": "見本"})
                calls = records()[n:]
                targets = [rec["argv"][rec["argv"].index("--chat") + 1] for rec in calls]
                body = json.loads(response[1]) if response[0] == 200 else {}
                ok = response[0] == 200 and targets == [destination]
                ok = ok and (body.get("home") is True if home else "home" not in body)
                ok = ok and all(("会話『Look around』" in rec["stdin"]) == home for rec in calls)
                print(("ok   " if ok else "FAIL ") + f"{label}: chat={targets}, status={response[0]}, home={body.get('home')}", flush=True)
                if not ok: failures.append(label)
                path.unlink()
                path.with_suffix(".json").unlink()

            index.write_text(index_row("Look around"))
            check_codex("5-a 窓口役", home_chat, bot_name="Manager", home=True)
            check_codex("5-a 窓口役でない Bot", home_chat, home=True)
            index.write_text("壊れた行\n" + index_row("Look around") + index_row("後から付いた題"))
            check_codex("5-b 後から題が替わっても Look around", home_chat, home=True)
            check_codex("5-f 題の無い Claude の記録", look_chat, row=claude_row)
            listed((home_chat, "Home", True), (look_chat, "会話", False))
            check_codex("5-c 行の会話が一覧にある", look_chat)
            listed((chat, "作業の会話", False))
            check_codex("5-c Home が無い", look_chat)
            listed((home_chat, "Home", True))
            for label, contents in (("題が違う", index_row("作業")), ("壊れた行だけ", "壊れた行\n"), ("ファイルが無い", None)):
                if contents is None: index.unlink()
                else: index.write_text(contents)
                check_codex(f"5-c {label}", look_chat)
            check_codex("5-e 窓口役で題を引けず、会話が一覧に無い", look_chat, bot_name="Manager")
            assert not failures, failures
        except BaseException:
            log.seek(0)
            print(log.read(), file=sys.stderr)
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)

    for prefix, count, start in (("terminal", 204, 0), ("codex", 3, 205), ("bot", 119, 0)):
        for index in range(start, start + count):
            path = hist / (f"20000101T{index:09d}-seed-{prefix}.md")
            path.touch()
            write_json(path.with_suffix(".json"), {"agent_kind": "codex"} if prefix == "codex" else {})
    # 先の配送に使った Bot 1 件を除き、次の Stop で 120 件にして prune を通す。
    entry.unlink()
    meta_path.unlink()
    stop()
    kept = set(hist.glob("*.md"))
    assert len(kept) == 300 and sum(p.name.endswith("-bot.md") for p in kept) == 100
    assert sum(p.name.endswith("-codex.md") for p in kept) == 3
    assert {p.with_suffix(".json") for p in kept} == set(hist.glob("*.json"))
    print("ok   prune: Bot 100 件、その他 200 件（Codex を含む）。すべての .md に .json がある")

    # Bot ごとの新しい 5 件: 別の空の state で。Stop 1 回が Bot A (bot_id) の返事を 1 件書くので、A は 119 件置いて 120 件にする
    state2 = tmp / "state2"
    hist2 = state2 / "history"
    hist2.mkdir(parents=True)
    other_id = "c1d2e3f4-a5b6-4c7d-8e9f-0a1b2c3d4e5f"
    seeds = [("a", 119, {"orca_bot": {"id": bot_id, "name": "Manager"}}, "20010101"),
             ("b", 7, None, "20000102"), ("c", 7, {"peer": {"name": "Front", "chat": "x"}}, "20000103"), ("n", 4, {}, "20000101")]
    for prefix, count, meta, day in seeds:
        for index in range(count):
            path = hist2 / f"{day}T{index:09d}-seed-{prefix}-bot.md"
            path.touch()
            # B は id の大文字・小文字を混ぜる (同じ Bot に数える)
            value = {"orca_bot": {"id": other_id.upper() if index % 2 else other_id, "name": "Other"}} if meta is None else meta
            write_json(path.with_suffix(".json"), value)
    stop(extra_env={**structured, "RMV_STATE_DIR": str(state2)})
    left = lambda prefix: sorted(p.name for p in hist2.glob(f"*-seed-{prefix}-bot.md"))
    assert len(left("a")) == 99 and len(list(hist2.glob("*-bot.md"))) == 100 + 5 + 5, len(list(hist2.glob("*-bot.md")))
    assert left("b") == [f"20000102T{i:09d}-seed-b-bot.md" for i in range(2, 7)], left("b")
    assert not (hist2 / "20000102T000000000-seed-b-bot.json").exists() and not (hist2 / "20000102T000000001-seed-b-bot.json").exists()
    assert left("c") == [f"20000103T{i:09d}-seed-c-bot.md" for i in range(2, 7)], left("c")
    assert left("n") == [], left("n")
    assert {p.with_suffix(".json") for p in hist2.glob("*.md")} == set(hist2.glob("*.json"))
    print("ok   prune: 100 件の外でも Bot ごと (汎用の口の相手ごと) に新しい 5 件を残す。見分けの無い記録は残さない")
PY
