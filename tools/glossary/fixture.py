"""見本データの rmv を、別の port・一時の state・偽の orca / herdr で立てる (tools/screens/screens.py と同じ立て方。偽の herdr は test/side-tabs.test.sh の中の物を抜き出して使う)。本物の rmv・herdr・Orca には触らない。"""
import contextlib, datetime as dt, io, json, os, re, signal, socket, subprocess, sys, tempfile, time, urllib.parse, urllib.request
from pathlib import Path
from PIL import Image, ImageDraw
ROOT = Path(__file__).resolve().parents[2]
NOW = dt.datetime.now().astimezone()
signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
MAIN = "aaaaaaaa-0000-4000-8000-000000000001"

REPLY = """1\\. 🟢 設定画面の色を 2 案作る依頼でした。どちらも試験は通っています。

2\\. 🟡 違いは見出しの色と字の大きさだけです。

| 案 | 内容 | 手軽さ | 効果 | Tier | 理由 |
|---|---|---|---|---|---|
| A | 濃い見出し | ■■■■□ | ■■■■□ | S | 暗い背景で読める |
| B | 薄い見出し | ■■■■■ | ■■□□□ | B | 明るい背景向け |

3\\. 流れは次のとおりです。

ⅰ 🟢 試験 12 件は通過
ⅱ 🟡 スマホの幅は未確認

**残タスク**
ⅰ スマホで色を見る

**決めること**
ⅰ 設定画面の色: 濃い見出し (推奨) / 薄い見出し / 今のまま
ⅱ 字の大きさ: 大きくする (推奨) / 今のまま

話題: 見本アプリの設定画面の色を決める
終了: NG (返事待ち: 決めること 2 つ)"""

PICS = """1\\. 見出しの色を 2 案、絵にしました。

1-A: 濃い見出し
/tmp/sample-app/a.png
1-B: 薄い見出し
/tmp/sample-app/b.png

2\\. 直した画面は次の 2 枚です。

ⅰ 直す前の画面
/tmp/sample-app/before.png
ⅱ 直した後の画面
/tmp/sample-app/after.png

**決めること**
ⅰ 見出しの色: 1-A 濃い見出し (推奨) / 1-B 薄い見出し

話題: 見出しの色を絵で見比べる
終了: NG (返事待ち: 決めること 1 つ)"""

# (pane, cwd, 依頼, 題, 終了, herdr の状態)
SESS = [("wS:p1", MAIN, "/work/sample-app", "設定画面の色を 2 案作って", "idle"),
        ("wS:p2", "bbbbbbbb", "/work/sample-app", "帳票の順番を日付順に直して", "idle"),
        ("wS:p3", "cccccccc", "/work/sample-site", "トップの文言を見直して", "working"),
        ("wS:p4", "dddddddd", "/work/sample-site", "問い合わせの宛先を替えて", "idle"),
        ("wS:p5", "eeeeeeee", "/work/notes", "議事録をまとめて", "idle"),
        ("wS:p6", "ffffffff", "/work/tools", "バックアップの時刻を替えて", "working")]
ENDS = {"bbbbbbbb": "OK", "cccccccc": "OK", "dddddddd": "NG (返事待ち: 宛先)", "eeeeeeee": "OK", "ffffffff": "NG (結果待ち: 写し)"}

def picture(p):
    """/file の代わりに返す見本の絵 (名前で色を変える)"""
    base = Path(p).stem
    col = {"a": "#1d4ed8", "b": "#93c5fd", "before": "#6b7280", "after": "#15803d", "shot-1": "#b45309", "shot-2": "#0f766e", "memo": "#7c3aed"}.get(base, "#475569")
    im = Image.new("RGB", (640, 400), "#111827"); d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 640, 80), fill=col)
    for i in range(4): d.rounded_rectangle((40, 120 + i * 65, 600 - i * 60, 160 + i * 65), 8, fill="#374151")
    b = io.BytesIO(); im.save(b, "PNG"); return b.getvalue()

@contextlib.contextmanager
def server():
    with tempfile.TemporaryDirectory(prefix="rmv-parts-") as tmp:
        T = Path(tmp); S = T / "state"; H = S / "history"
        for d in (H, S / "prompt", S / "perm"): d.mkdir(parents=True)
        def put(m, sid, pane, cwd, body, prompt=None, **extra):
            t = NOW - dt.timedelta(minutes=m) if m else dt.datetime.now().astimezone(); name = f"{t.strftime('%Y%m%dT%H%M%S000')}-{sid[:8]}.md"
            (H / name).write_text(body)
            (H / (name[:-3] + ".json")).write_text(json.dumps({"session_id": sid, "ts": t.isoformat(timespec="seconds"), "name": name, "cwd": cwd, "terminal": None,
                **({"herdr_pane": pane, "herdr_tab": pane.replace(":p", ":t")} if pane else {}), **({"prompt": prompt} if prompt else {}), **extra}))
            return name
        for i, (pane, sid, cwd, prompt, _) in enumerate(SESS):
            if i: put(40 + i * 9, sid, pane, cwd, f"{prompt}、の途中の報告です。\n\n話題: {prompt}\n終了: {ENDS[sid]}", prompt)
        put(25, MAIN, "wS:p1", "/work/sample-app", PICS, "見出しの色を絵で見せて")
        put(8, MAIN, "wS:p1", "/work/sample-app", REPLY, SESS[0][3])
        put(12, "99999999-0000-4000-8000-000000000009", None, "/work/bot", "今日の予定をまとめました。\n\n話題: 今日の予定\n終了: NG (返事待ち: 時刻)", "予定を見せて",
            orca_bot={"id": "11111111-1111-4111-8111-111111111111", "name": "見本の秘書", "chat": "20000001-2222-4222-8222-222222222222", "home": "/work/bot"})
        put(33, MAIN, "wS:p1", "/work/sample-app", "色の定義を 2 か所で見つけました。\n\n話題: 色の置き場を調べる\n終了: OK", "色の置き場を調べて", agent={"id": "ag1", "type": "worker"}, agent_id="ag1", agent_type="worker")
        (S / "notice-seen.json").write_text(json.dumps({"since": 0, "seen": {}}))
        (S / "config.json").write_text(json.dumps({"sideCommand": "fakeclaude --resume {session} --fork-session"}))
        hs = T / "herdr.json"
        hs.write_text(json.dumps({"next": 20, "panes": {p: {"tab": p.replace(":p", ":t"), "ws": "wS", "agent": "claude", "status": st} for p, _, _, _, st in SESS}}))
        src = (ROOT / "test/side-tabs.test.sh").read_text()
        stub = re.search(r"<<'STUB'\n(.*?)\nSTUB\n", src, re.S).group(1).replace('"agent_status": "idle"', '"agent_status": p.get("status", "idle")')
        (T / "herdr").write_text(stub); (T / "herdr").chmod(0o700)
        with socket.socket() as s: s.bind(("127.0.0.1", 0)); port = s.getsockname()[1]
        assert port not in (4310, 4311)
        env = {"PATH": os.environ["PATH"], "HOME": tmp, "HS": str(hs), "HLOG": str(T / "herdr.log"), "RMV_STATE_DIR": str(S), "RMV_PORT": str(port), "RMV_ORCA_BIN": "/usr/bin/false", "RMV_HERDR_BIN": str(T / "herdr"),
               "RMV_PROJECTS_DIR": f"{tmp}/p", "RMV_SESSIONS_DIR": f"{tmp}/s", "RMV_CC_SETTINGS": f"{tmp}/n.json", "RMV_ORCA_BOTS_DIR": f"{tmp}/bots", "RMV_MAIN_BOTS": "見本の秘書",
               "RMV_TTS_KEYCHAIN_SERVICE": "rmv-screens-none", "RMV_VOICEVOX_URL": "http://127.0.0.1:9", "RMV_GHOSTEX_STATUS_DIR": f"{tmp}/g", "RMV_LIVE_TTL_MS": "0", "RMV_ENTER_WAIT_MS": "0", "CLAUDE_CODE_ENTRYPOINT": "cli",
               **{f"RMV_{k}_BIN": "/usr/bin/false" for k in ("CODEX", "OPEN", "OSASCRIPT", "PBCOPY", "PBPASTE", "PS", "REX")}}
        log = open(T / "log", "w"); p = subprocess.Popen(["bun", "run", str(ROOT / "server.ts")], env=env, cwd=tmp, stdout=log, stderr=log, start_new_session=True)
        B = f"http://127.0.0.1:{port}"
        try:
            for _ in range(100):
                if p.poll() is not None: sys.exit((T / "log").read_text()[-600:])
                try: urllib.request.urlopen(B + "/history", timeout=5).read(); break
                except OSError: time.sleep(.1)
            yield B, S, put
        finally:
            # 一時フォルダを片付ける前に、鍵ファイルを書き込む見本用の herdr も一緒に止める。
            with contextlib.suppress(ProcessLookupError):
                os.killpg(p.pid, signal.SIGTERM)
            p.wait()
            log.close()

def rows_extra(rows, worker=True):
    """/history に足す行: 許可待ち 3 種・Rex の質問と Bot の知らせ (本物では Orca から来る物)。形は test/worker-approve・bot-perm・orca-notice の行と同じ"""
    ts = lambda m: (NOW - dt.timedelta(minutes=m)).isoformat(timespec="seconds")
    base = next(r for r in rows if r["repo"] == "sample-site" and not r.get("agent")); off = {"asking": None, "bg": None, "agent": None, "owed": False, "prompt": None, "title": None, "status": None}
    for r in rows:
        if r.get("sid") == "bbbbbbbb": r["perm"] = {"id": "p1", "tool": "Bash", "detail": "bun test --filter report", "ts": ts(1)}
    out = []
    if worker: out.append({**base, **off, "name": "asking-structworker_s1.md", "session": "structworker_s1", "sid": "sw1", "repo": "sample-app", "label": None, "head": "", "live": True, "terminal": True, "ts": ts(2),
        "perm": {"id": "p2", "tool": "Bash", "detail": "git push origin color", "ts": ts(2), "orca": True, "worker": "sample-app", "approval": {"dispatchId": "ctx_s1", "approvalId": "ap1"}}})
    # Rex の会話が質問で止まった行 (回答ボタン)。形は test/rex-ask-ui の行と同じ
    if worker: out.append({**base, **off, "name": "asking-rex_01a2aaaa-0000-7000-8000-00000000000a.md", "session": "rex_01a2aaaa-0000-7000-8000-00000000000a", "sid": "rx1", "label": None, "head": "", "live": True, "terminal": True, "ts": ts(3),
        "perm": {"id": "p3", "tool": "AskUserQuestion", "detail": "", "ts": ts(3), "ask": {"kind": "question", "q": "見出しの色はどれにしますか？", "choices": ["赤", "青", "緑"]}}})
    note = lambda k, kind, head, m, seen, lead="", asks=(): {**base, **off, "name": f"botitem-{k}.md", "session": f"botitem-{k}", "sid": None, "bot": "見本の係", "repo": "見本の係", "label": None, "head": head, "ts": ts(m), "live": False, "terminal": False, "perm": None, "notice": {"kind": kind, "number": k, "seen": seen, "lead": lead, "asks": list(asks)}}
    return rows + out + [note(1, "ask", "色はどちらにするか", 6, False, "設定画面の色を 2 案作りました。どちらも試験は通っています。", [{"q": "色はどちらにしますか?", "picks": ["案 1"]}]), note(2, "done", "表の順番を直した", 30, False), note(3, "done", "写しを取った", 50, True)]
