#!/usr/bin/env python3
"""Claude Code Stop hook: 最後の assistant text を rmv/state/ に書く。
  latest.html  返事の markdown 生 (変換はブラウザ側 index.html)
  latest.json  {cwd, session_id, ts, name, terminal, herdr_pane, herdr_socket, herdr_label, herdr_tab} (本体の返事は session_title・prompt も): どのセッションの返事か。
               terminal = Orca 端末の ORCA_TERMINAL_HANDLE (赤ペンの送り先、Orca 外なら null。herdr だけなら herdr_pane が送り先。bg session は terminal_handle が映している端末に直す)
               herdr_pane = herdr 配下 (HERDR_ENV=1) の HERDR_PANE_ID。ある時、赤ペンは Orca でなくこの pane へ直接届く (terminal は herdr 全体で共有され pane を区別できない)
               herdr_socket = その pane の HERDR_SOCKET_PATH (名前付き session は session ごとに別。herdr CLI をこの socket に向けて pane を操作する。pane 無しなら null)
               rex_block / rex_server = Orca の端末も herdr の pane も無い時、Rex (端末アプリ) の block の REX_BLOCK / REX_SERVER (赤ペンは rex CLI でこの block へ届く。rex_ids を参照。無ければ null)
  history/<ts>-<session_id 先頭 8>.md (+ 同名 .json に同じメタ)。Bot 以外は直近 KEEP 件、Bot の返事は直近 KEEP_BOTS 件と Bot ごとに新しい KEEP_PER_BOT 件を残す
Orca の端末も herdr の pane も Rex の block も無い返事は記録しない。例外は Orca の Bot の返事 (~/.orca/bots の bot.json で引ける) で、history にだけ <名前>-bot.md で書く (latest.* は触らない)
SubagentStop でも同じ script を配線する: meta に agent {type, id} を足し、history にだけ書く
  (latest.* は本体の返事を subagent の報告で上書きしないため触らない)。本文は先頭 AGENT_MAX 字まで。
  SubagentStop ではそのサブエージェントが残した許可待ち state/perm/<key>.json も消す (drop_agent_perm)。
hook 5 本は、今のファイルを書いた・消した後に、同じ事を出来事としても state/events/<日付>.jsonl に 1 行足す (event)。
本体の返事には、prompt-state.py (UserPromptSubmit) が置いた依頼文 state/prompt/<key>.json (key は session_key: herdr の pane ごと) を meta.prompt として載せ、そのファイルを消す。
stdout には何も出さない (hook 出力は user 画面に出る)。exit 0 固定。
"""
import json
import os
for _k, _v in list(os.environ.items()):  # 旧名 RMX_* も読む (v0.19.0 で RMV_ に改名)
    if _k.startswith("RMX_"): os.environ.setdefault("RMV_" + _k[4:], _v)

import re
import shutil
import subprocess
import sys
import time
from datetime import datetime, timedelta

# RMV_STATE_DIR はテストが本物の rmv/state を触らないための上書き口
STATE = os.environ.get("RMV_STATE_DIR") or os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "state")
HIST = os.path.join(STATE, "history")
KEEP = 200  # 静かなプロジェクトも左のサイドバーから落ちないだけ残す
KEEP_BOTS = 100
KEEP_PER_BOT = 5  # 100 件の外でも Bot ごと (汎用の口の相手ごと) に新しい分を残す。返事の多い Bot がほかの Bot の記録を全部押し出さないため
BOT_SUFFIX = "-bot.md"
UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", re.IGNORECASE | re.ASCII)
AGENT_MAX = 4000  # subagent の報告は長いので切る
EVENT_DAYS = 7  # 出来事の記録を残す日数。events.ts と同じ (片方だけ直さない)
PLACE_REF = ("terminal", "herdr_pane", "herdr_socket", "herdr_label", "herdr_tab", "rex_block", "rex_server")
TITLE_TAIL = 256 * 1024  # 会話記録の末尾だけ読む (題名の行は末尾の近くに繰り返し書かれる。全部読むと 95MB で 0.2 秒)


def last_assistant_text(path):
    last = None
    with open(path, encoding="utf-8") as f:
        for line in f:
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            if rec.get("type") != "assistant":
                continue
            content = (rec.get("message") or {}).get("content")
            if isinstance(content, str):
                texts = [content]
            elif isinstance(content, list):
                texts = [c.get("text", "") for c in content if isinstance(c, dict) and c.get("type") == "text"]
            else:
                texts = []
            text = "\n".join(t for t in texts if t)
            # tool_use だけの assistant 行は飛ばし、直前の text を保持する
            if text.strip():
                last = text
    return last


def session_title(path):
    """会話記録の題名。手で付けた題名 (custom-title) → Claude Code が付けた題名 (ai-title) の順。公開された形式ではないので、読めない・形が違う・無い時は ""。"""
    title = {}
    try:
        with open(path, "rb") as f:
            f.seek(max(0, os.fstat(f.fileno()).st_size - TITLE_TAIL))
            for line in f.read(TITLE_TAIL).split(b"\n"):
                if b'-title"' not in line:
                    continue
                try:
                    rec = json.loads(line)
                except ValueError:
                    continue  # 途中で切れた先頭の行
                for kind, key in (("custom-title", "customTitle"), ("ai-title", "aiTitle")):
                    if isinstance(rec, dict) and rec.get("type") == kind and isinstance(rec.get(key), str):
                        title[key] = " ".join(rec[key].encode("utf-8", "ignore").decode().split())[:200]  # 片割れのサロゲートは落とす (残すと返事の記録が書けない)
    except Exception:
        pass  # 題名が取れなくても返事は保存する
    return title.get("customTitle") or title.get("aiTitle") or ""


def write(path, s):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(s)
    os.replace(tmp, path)


def event(kind, now, key, meta, **more):
    """出来事を state/events/<書いた日>.jsonl に 1 行足す。型は events.ts の RmvEvent (片方だけ直さない)。
    呼ぶのは今のファイルを書いた・消した後。now はそのファイルの ts と同じ値、key は行のまとめ目印 (session_key)、meta は今のファイルと同じ名前の項目を持つ dict。
    書けなくても何も出さない (欠けた分は、読む側が今のファイルから補う)。ほかの hook から呼ぶ時は、この file だけ古くても元の動きが変わらないよう、呼ぶ側でも try に入れる。
    改行 + JSON + 改行を 1 回の write で足す: 同時に書いても混ざらず、途中で切れた行があっても次の行は読める"""
    try:
        bot, sid = meta.get("orca_bot"), meta.get("session_id") or None
        row = {"v": 1, "at": now.isoformat(timespec="milliseconds"), "wrote": time.time() * 1000,
               "conv": {"by": "orca-bot" if bot else meta.get("agent_kind") or "claude", "id": bot["chat"] if bot else sid or "", "session": sid,
                        "who": {"id": bot["id"], "name": bot["name"]} if bot else None},
               "place": {"key": key, "cwd": meta.get("cwd"), "ref": {k: meta[k] for k in PLACE_REF if k in meta}},
               "kind": kind, **more}
        line = ("\n" + json.dumps(row, ensure_ascii=False) + "\n").encode("utf-8")
        events = os.path.join(STATE, "events")
        os.makedirs(events, exist_ok=True)
        today = datetime.now()
        path = os.path.join(events, today.strftime("%Y-%m-%d") + ".jsonl")
        flags = os.O_WRONLY | os.O_APPEND | os.O_CREAT
        try:
            fd, first = os.open(path, flags | os.O_EXCL, 0o600), True  # 依頼文が入るので本人だけが読める
        except FileExistsError:
            fd, first = os.open(path, flags, 0o600), False
        try:
            os.write(fd, line)
        finally:
            os.close(fd)
        if first:  # 古い日の掃除は、その日の最初の 1 行を書いた時だけ
            oldest = (today - timedelta(days=EVENT_DAYS)).strftime("%Y-%m-%d")
            for n in os.listdir(events):
                if re.fullmatch(r"\d{4}-\d{2}-\d{2}\.jsonl", n) and n[:10] < oldest:
                    os.remove(os.path.join(events, n))
    except Exception:
        pass


def prune():
    names = sorted(n for n in os.listdir(HIST) if n.endswith(".md"))  # 先頭の ts が固定幅なので辞書順 = 時刻順
    bots = [n for n in names if n.endswith(BOT_SUFFIX)]
    others = [n for n in names if not n.endswith(BOT_SUFFIX)]
    count, drop = {}, []
    for i, n in enumerate(reversed(bots)):  # 新しい順。100 件の中の分も Bot ごとの 5 件に数える
        who = bot_key(n)
        if who is not None:
            count[who] = count.get(who, 0) + 1
        if i >= KEEP_BOTS and (who is None or count[who] > KEEP_PER_BOT):
            drop.append(n)
    for n in others[:-KEEP] + drop:
        for p in (n, n[:-3] + ".json"):
            try:
                os.remove(os.path.join(HIST, p))
            except FileNotFoundError:
                pass


def bot_key(name):
    """記録の Bot の見分け: orca:<小文字の id> か peer:<名前>。読めない・どちらも無い記録は None (100 件の枠だけで扱う)"""
    try:
        with open(os.path.join(HIST, name[:-3] + ".json"), encoding="utf-8") as f:
            meta = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(meta, dict):
        return None
    bot, peer = meta.get("orca_bot"), meta.get("peer")
    if isinstance(bot, dict) and isinstance(bot.get("id"), str):
        return "orca:" + bot["id"].lower()
    if isinstance(peer, dict) and isinstance(peer.get("name"), str):
        return "peer:" + peer["name"]
    return None


def orca_bot(transcript_path):
    if not isinstance(transcript_path, str) or not os.path.isabs(transcript_path):
        return None
    project = os.path.basename(os.path.dirname(transcript_path))
    return bot_at(lambda path: re.sub(r"[^A-Za-z0-9]", "-", path) == project)


def no_reply(text):
    return text.rstrip().splitlines()[-1].strip() == "NO_REPLY"


def bot_at(matches):
    chat = os.environ.get("ORCA_AGENT_SESSION_ID", "")
    if os.environ.get("ORCA_STRUCTURED_SESSION") != "1" or not UUID.fullmatch(chat):
        return None
    bots_dir = os.path.abspath(os.environ.get("RMV_ORCA_BOTS_DIR") or os.path.expanduser("~/.orca/bots"))
    try:
        with os.scandir(bots_dir) as entries:
            homes = [entry.path for entry in entries if entry.is_dir() and matches(entry.path)]
        if len(homes) != 1:
            return None
        home = homes[0]
        with open(os.path.join(home, "bot.json"), encoding="utf-8") as f:
            bot = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(bot, dict):
        return None
    bot_id, name = bot.get("id"), bot.get("name")
    if not isinstance(bot_id, str) or not UUID.fullmatch(bot_id) or not isinstance(name, str) or not name.strip():
        return None
    return {"id": bot_id, "name": name, "chat": chat, "home": home}


def parent_claude_args():
    """hook の直接の親が claude ならその argv、違えば None。
    hook は claude の直下で動く (2.1.285 実測: -p は `claude -p …`、--bg は `claude bg-spare …` が親)。"""
    try:
        args = subprocess.run(["ps", "-ww", "-o", "args=", "-p", str(os.getppid())],
                              capture_output=True, text=True, timeout=2).stdout.split()
    except Exception:
        return None
    return args if args and os.path.basename(args[0]) == "claude" else None


def is_interactive():
    # 第 1 信号は親 claude の argv。-p / --print / --sdk-url 付きなら雑音、無ければ対話 (env より優先)。
    # env だけだと 2 型を取りこぼす (harness-rmx.9、2.1.285 で再現):
    #   bg daemon を -p 配下から起こすと以後の bg 対話 session が sdk-cli を継承して消える /
    #   claude-vscode・claude-desktop 配下の -p は親の値のまま残り記録される
    # ponytail: argv は空白 split なので、prompt 本文に単独の "-p" があると雑音側に倒れる。困ったら sysctl KERN_PROCARGS2 で正確に読む
    args = parent_claude_args()
    if args is not None:
        return not any(a in ("-p", "--print", "--sdk-url") or a.startswith("--sdk-url=") for a in args[1:])
    # 親が claude でない (テスト・手動実行・将来 hook がシェル経由になった時) は env で判定する。
    # 判定は CLAUDE_CODE_ENTRYPOINT。claude -p は親から "cli" を継承しても "sdk-cli" で上書きする
    # (2.1.283 で実測。transcript の entrypoint も既存 history 31 session で cli 6 / sdk-cli 25 と完全分離)。
    # ORCA_TERMINAL_HANDLE は -p 子にも継承され、SESSION_ATTENDED は bg 対話 session で 0 になるので使わない。
    # 除外は "sdk" 始まりだけ: 欠落・未知の値 (IDE / desktop 等) は記録側へ倒す (fail open)。
    # 天井: 対話 TUI は継承値を上書きしないので、-p / SDK 配下から起動した対話 claude は落ちる。CC の版で値が変わると素通しに戻る
    # 上書きは継承値が cli か未設定の時だけ: claude-desktop / claude-vscode 配下の -p は親の値のまま残り素通しになる (反証実測)
    # 判定は env 読み 1 回で例外の余地が無い。失敗様式は「値が無い / 読めない」だけで、それは記録側に倒れる
    return not os.environ.get("CLAUDE_CODE_ENTRYPOINT", "").startswith("sdk")


def herdr_bin():
    """herdr の CLI。RMV_HERDR_BIN → PATH の herdr → /opt/homebrew/bin/herdr の順 (Intel Mac の brew は /usr/local/bin)。無ければ呼んだ先で失敗し、pane 名だけ失う"""
    return os.environ.get("RMV_HERDR_BIN") or shutil.which("herdr") or "/opt/homebrew/bin/herdr"


def pane_info(pane, sock):
    """herdr の pane の名前と tab ({label, tab})。名前は foyer runner が立てた sub なら "foyer"、tab は "wF:t1" の形。herdr 配下でない・取れない時はどちらも None。
    server が /history で sub (名前が設定 workerLabels にある pane) の返事をメインから外す印。tab は記録に残すだけで、メインかどうかは決めない。記録自体は残す (foyer runner がこの記録を読んで返事にする)"""
    if not pane:
        return {"label": None, "tab": None}
    try:
        env = dict(os.environ, HERDR_SOCKET_PATH=sock) if sock else None
        out = subprocess.run([herdr_bin(), "pane", "get", pane],
                             capture_output=True, text=True, timeout=3, env=env).stdout
        info = (json.loads(out).get("result") or {}).get("pane", {})
        pick = lambda k: info.get(k) if isinstance(info.get(k), str) and info.get(k) else None
        return {"label": pick("label"), "tab": pick("tab_id")}
    except Exception:
        return {"label": None, "tab": None}


def terminal_ids(session_id):
    """(ORCA_TERMINAL_HANDLE, HERDR_PANE_ID, HERDR_SOCKET_PATH) の組。pane と socket は herdr 配下 (HERDR_ENV=1) の時だけ、無ければ None。
    socket は herdr の session (名前付きは session ごとに別) の見分け: pane id は session ごとに w1:p1 から振られて重なる。"""
    env_handle = os.environ.get("ORCA_TERMINAL_HANDLE")
    env_pane = os.environ.get("HERDR_PANE_ID") if os.environ.get("HERDR_ENV") == "1" else None
    env = (env_handle, env_pane or None, (os.environ.get("HERDR_SOCKET_PATH") or None) if env_pane else None)
    try:
        recs = session_recs()
        me = next((r for r in recs if session_id and r.get("sessionId") == session_id), None)
        if not me or me.get("kind") != "bg" or not me.get("jobId"):
            return env
        peer = next((r for r in recs if r.get("parkedJobId") == me["jobId"]), None)
        if not peer:
            return env
        # 生死は ps に任せる (終了済みの pid は exit 1)。テストは server と同じ RMV_PS_BIN で stub に差し替える
        # 環境変数も出す印は Mac が -E、Linux は頭に - の無い e (peer-orca-term.ts の PS_ENV と同じ。片方だけ直さない)
        ps_env = "-Eww" if (os.environ.get("RMV_PLATFORM") or sys.platform) == "darwin" else "eww"
        p = subprocess.run([os.environ.get("RMV_PS_BIN") or "ps", ps_env, "-o", "command=", "-p", str(int(peer["pid"]))],
                           capture_output=True, text=True, timeout=2)
        # 相手が claude の時だけ使う: 消え残った sessions/<pid>.json の pid が素のシェルに再利用されていると、赤ペンの文がコマンドとして走る
        ok = p.returncode == 0 and re.match(r"\S*claude", p.stdout.lstrip())
        m = re.search(r"(?:^|\s)ORCA_TERMINAL_HANDLE=(\S+)", p.stdout) if ok else None
        # pane も相手の env から取る (daemon の env の pane は別の Claude のもの)。相手が herdr 配下でなければ None
        pane = re.search(r"(?:^|\s)HERDR_PANE_ID=(\S+)", p.stdout) if ok and re.search(r"(?:^|\s)HERDR_ENV=1(?:\s|$)", p.stdout) else None
        sock = re.search(r"(?:^|\s)HERDR_SOCKET_PATH=(\S+)", p.stdout) if pane else None
        if not m and not pane:  # Orca も herdr も無い相手は env のまま。herdr だけ (Orca 無し) の相手は handle なしの pane として使う
            return env
        return (m.group(1) if m else None, pane.group(1) if pane else None, sock.group(1) if sock else None)
    except Exception:
        return env


def session_recs():
    """Claude Code の pid ごとの記録 (<CLAUDE_CONFIG_DIR>/sessions/*.json) の dict の一覧。読めない dir は例外 (呼ぶ側で受ける)。"""
    d = os.environ.get("RMV_SESSIONS_DIR") or os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude"), "sessions")
    recs = []
    for n in os.listdir(d):
        if not n.endswith(".json"):
            continue
        try:
            with open(os.path.join(d, n), encoding="utf-8") as f:
                rec = json.load(f)
        except (OSError, ValueError):
            continue  # 壊れた 1 本で他を巻き込まない
        if isinstance(rec, dict):  # active.json は {} なので照合に掛からない
            recs.append(rec)
    return recs


REX_BLOCK = re.compile(r"block:[0-9a-f-]{36}", re.ASCII)


def rex_ids(handle, pane, session_id, transcript_path=None):
    """(REX_BLOCK, REX_SERVER) の組。Rex (端末アプリ) の block で動く会話の送り先。使わない時は (None, None)。
    使うのは Orca の端末も herdr の pane も無い時だけ (REX_BLOCK は子の process に継がれるので、Rex の中の herdr・Orca はそちらが勝つ)。
    形が違う値は使わない: block は `block:<UUID>`、server は unix:// で始まる時だけ (無ければ None で、server.ts は -S を付けずに呼ぶ)。
    REX_BLOCK を継いでいても使わない: Orca の Bot の会話 (Bot として記録する) と、claude --bg の会話 (今までどおり記録しない)。
    server.ts の rexOf と同じ見分け (片方だけ直さない)。REX_BIN_DIR は記録しない (server が state から読んだパスを実行しないため)"""
    block = os.environ.get("REX_BLOCK") or ""
    if handle or pane or not REX_BLOCK.fullmatch(block):
        return (None, None)
    server = os.environ.get("REX_SERVER") or None
    if server is not None and not server.startswith("unix://"):
        return (None, None)
    if orca_bot(transcript_path):
        return (None, None)
    try:
        if any(r.get("sessionId") == session_id and r.get("kind") == "bg" for r in session_recs()):
            return (None, None)
    except Exception:
        pass  # 記録の dir が読めない時は bg と見分けられないが、対話として扱う (bg の判定は terminal_ids と同じく記録だけが頼り)
    return (block, server)


def terminal_handle(session_id):
    """返事・依頼文・許可待ちの key になる端末 handle (prompt-state.py / perm-state.py もこれを読み込んで使う)。
    普段は env の ORCA_TERMINAL_HANDLE。bg session (daemon の fork) は daemon を起こした端末 (閉じていることが多い) の値を継ぐので、
    その job を画面に映している対話プロセスの env から取り直す。手がかりは sessions/<pid>.json (2.1.288 実測):
      bg 側 {sessionId, kind: "bg", jobId} / 映している対話側 {pid, kind: "interactive", parkedJobId: jobId}
    Claude Code の非公開形式なので、読めない・形が違う・相手が死んでいる時は env の値のまま (修正前と同じ結果)。"""
    return terminal_ids(session_id)[0]


def herdr_session_name(sock):
    """名前付き herdr session (`herdr --session <name>`) の socket = <config>/sessions/<name>/herdr.sock から name を取る。既定 session (herdr.sock 直下) や socket 無しは None。"""
    m = re.search(r"/sessions/([^/]+)/herdr\.sock$", sock or "")
    return re.sub(r"[^A-Za-z0-9_-]", "", m.group(1)) or None if m else None


def session_key(handle, pane, session_id, sock=None, rex=None):
    """返事・依頼文・許可待ちの state ファイル名 = server の item.session (sessionKey in core.ts と同じ式。片方だけ直さない)。
    herdr 配下の pane は Orca 端末 handle を共有するので、pane があれば `<handle>__<pane>` にして pane ごとに分ける。
    Orca 無し (handle なし) の herdr だけの環境は handle の代わりに固定の "herdr" を置く (`herdr__<pane>`)。
    名前付き herdr session の pane は pane id が既定 session と重なるので末尾に `__<session 名>` を足す (既定 session の key は変えない)。
    pane の ":" は "-" にし、残りの記号は捨てる (state ファイル名・URL・dataset に安全な [A-Za-z0-9_-] だけ。handle に "__" は現れない)。
    Rex の block (rex = rex_ids の block) は handle も pane も無い時だけ `rex_<block の UUID>`。"__" も "term_" も含めない (herdr・Orca の作業役の枝に入れない)。"""
    if rex and not handle and not pane:
        return "rex_" + re.sub(r"[^A-Za-z0-9_-]", "", str(rex).split(":", 1)[-1])
    key = re.sub(r"[^A-Za-z0-9_-]", "", handle or ("herdr" if pane else str(session_id or "")))
    if pane:
        key += "__" + re.sub(r"[^A-Za-z0-9_-]", "", str(pane).replace(":", "-"))
        if herdr_session_name(sock):
            key += "__" + herdr_session_name(sock)
    return key


def bg_state(data):
    """Stop の stdin の background_tasks (裏で走る shell / monitor / subagent) を state/bg/<key>.json に置く ({tasks: [{id, type, description}], ts, session_id})。
    形は 2026-10-15 実測: [{id, type, status, description, command}]。status が running の物だけ残し、無ければファイルを消す。
    server の /history が『裏で待ち』として稼働リストに出す (herdr は Monitor で寝ている画面を idle と返し、画面の文字 "1 monitor" は hook に来ないので、ここが唯一の出所)。
    hook が走らなかった分 (強制終了) は 24 時間で掃除する。pane の使い回しは server が session_id で見分ける。"""
    sid = str(data.get("session_id") or "")
    terminal, pane, sock = terminal_ids(sid)
    rex_block, rex_server = rex_ids(terminal, pane, sid, data.get("transcript_path"))
    key = session_key(terminal, pane, sid, sock, rex_block)
    if not key:
        return
    tasks = [{"id": t.get("id"), "type": t.get("type"), "description": str(t.get("description") or t.get("command") or "")[:120]}
             for t in (data.get("background_tasks") or []) if isinstance(t, dict) and t.get("status") == "running"]
    now = datetime.now().astimezone()

    def log():  # main の try の中で呼ばれる。今のファイルの操作を終えた後にだけ呼ぶ
        event("bg", now, key, {"session_id": sid, "cwd": data.get("cwd"), "terminal": terminal, "herdr_pane": pane, "herdr_socket": sock,
                               "rex_block": rex_block, "rex_server": rex_server,
                               "orca_bot": None if terminal or pane else orca_bot(data.get("transcript_path"))}, tasks=tasks)

    bg = os.path.join(STATE, "bg")
    path = os.path.join(bg, key + ".json")
    if not tasks:
        try:
            os.remove(path)
        except OSError:
            return
        log()
        return
    os.makedirs(bg, exist_ok=True)
    write(path, json.dumps({"tasks": tasks, "ts": now.isoformat(timespec="seconds"), "session_id": sid}, ensure_ascii=False))
    for n in os.listdir(bg):
        try:
            if n.endswith(".json") and time.time() - os.path.getmtime(os.path.join(bg, n)) > 24 * 3600:
                os.remove(os.path.join(bg, n))
        except OSError:
            pass
    log()


def drop_agent_perm(data):
    """SubagentStop: そのサブエージェントが残した許可待ち state/perm/<key>.json を消す (記録の agent_id が同じ時だけ。消す規則は perm-state.py と同じ)。
    許可ダイアログの Deny では PostToolUse 等が来ず、記録は本体の Stop (agent_id 違い) でも消えないので、作業役の行に『Bot許可』が出続けた (item 276)。
    perm-state.py を SubagentStop に配線しなくて済むよう、既に SubagentStop に配線してあるこの script で消す。本体 (agent_id なし) と別のサブエージェントの記録は残す"""
    aid = data.get("agent_id")
    if not aid:
        return
    sid = data.get("session_id")
    handle, pane, sock = terminal_ids(sid)
    key = session_key(handle, pane, sid, sock, rex_ids(handle, pane, sid, data.get("transcript_path"))[0])
    if not key:
        return
    path = os.path.join(STATE, "perm", key + ".json")
    try:
        with open(path, encoding="utf-8") as f:
            rec = json.load(f)
            if rec.get("agent_id") != aid:
                return
        os.remove(path)
    except (OSError, ValueError):
        return
    event("perm-clear", datetime.now().astimezone(), key, rec, id=rec.get("id"), by="SubagentStop")


def main():
    if not is_interactive():
        return  # 他の hook / script が起動した claude -p の返事は viewer に載せない
    try:
        data = json.load(sys.stdin)
        # Stop の stdin は last_assistant_message / cwd / session_id を直接持つ (2026-09-28 実測)。
        # transcript は Stop 時点で最終行が未 flush のことがあるので、stdin を正、transcript を予備にする
        sub = data.get("hook_event_name") == "SubagentStop"
        if sub:
            drop_agent_perm(data)
        else:
            try:
                bg_state(data)  # 返事の有無に関わらず裏タスクの状態は更新する
            except Exception:
                pass
        if sub and not data.get("agent_type"):
            return  # agent_type 空の SubagentStop は Claude Code 内部の裏作業 (要約・候補文)。transcript に無い文を subagent の返事として積んでいた (2026-10-13 実測 121 件 / 日)
        text = data.get("last_assistant_message")
        if not (isinstance(text, str) and text.strip()):
            tp = data.get("agent_transcript_path" if sub else "transcript_path")  # subagent の transcript_path は親の会話
            if not tp or not os.path.exists(tp):
                return
            text = last_assistant_text(tp)
        if not text:
            return
        if sub and len(text) > AGENT_MAX:
            text = text[:AGENT_MAX] + "\n\n(以下略)"
        now = datetime.now().astimezone()
        sid = str(data.get("session_id") or "")
        sid8 = re.sub(r"[^A-Za-z0-9-]", "", sid)[:8] or "nosess"
        name = f"{now.strftime('%Y%m%dT%H%M%S')}{now.microsecond // 1000:03d}-{sid8}.md"
        cwd = data.get("cwd") or ""
        if sub:  # worker は一時 worktree (<repo>/.harness-worktrees/<id>) で動く。返事は親の repo に寄せる (別 project として並ばないように)
            cwd = re.sub(r"/\.(harness-)?worktrees/.*$", "", cwd)
        terminal, herdr_pane, herdr_socket = terminal_ids(sid)
        bot = None
        rex_block = rex_server = None
        if terminal is None and not herdr_pane:
            bot = orca_bot(data.get("transcript_path"))
            if bot:
                if sub:
                    return
                cwd = bot["home"]
                name = name[:-3] + BOT_SUFFIX
            else:  # Bot でなく Rex の block の会話なら Rex の行として記録する (subagent も Orca の端末の時と同じく記録する)
                rex_block, rex_server = rex_ids(terminal, herdr_pane, sid, data.get("transcript_path"))
                if not rex_block:
                    return
        pane = pane_info(herdr_pane, herdr_socket)
        meta = {"cwd": cwd, "session_id": sid, "ts": now.isoformat(timespec="seconds"), "name": name,
                "terminal": terminal, "herdr_pane": herdr_pane, "herdr_socket": herdr_socket, "herdr_label": pane["label"], "herdr_tab": pane["tab"]}
        if rex_block:  # Rex の時だけ足す (Orca・herdr・Bot の記録の形は変えない)
            meta.update(rex_block=rex_block, rex_server=rex_server)
        key = session_key(terminal, herdr_pane, sid, herdr_socket, rex_block)
        if sub:
            meta["agent"] = {"type": data.get("agent_type"), "id": data.get("agent_id")}
        else:  # 本体の返事には prompt-state.py が置いた依頼文を載せて、ファイルは消す
            title = session_title(data.get("transcript_path"))
            if title:
                meta["session_title"] = title
            pf = os.path.join(STATE, "prompt", key + ".json")
            if bot and no_reply(text):
                os.unlink(pf)
                event("reply-none", now, key, dict(meta, orca_bot=bot))
                return
            try:
                with open(pf, encoding="utf-8") as f:
                    rec = json.load(f)
                if not rec.get("waiting"):  # session-wait.py の待機中 (依頼なし) は prompt に載せず、ファイルだけ消す
                    meta["prompt"] = rec.get("prompt")
                if not bot:
                    os.remove(pf)
            except (OSError, ValueError, AttributeError):
                pass  # 依頼文が無い返事 (自動通知が起こした turn 等) は prompt を載せない
        os.makedirs(HIST, exist_ok=True)
        reply = {"record": name, "prompt": meta.get("prompt"), "title": meta.get("session_title"), "sub": meta.get("agent")}
        if bot:
            meta["orca_bot"] = bot
            write(os.path.join(HIST, name[:-3] + ".json"), json.dumps(meta, ensure_ascii=False))
            write(os.path.join(HIST, name), text)
            try:
                os.unlink(pf)
            except FileNotFoundError:
                pass
            prune()
            event("reply", now, key, meta, **reply)
            return
        dump = json.dumps(meta, ensure_ascii=False)
        write(os.path.join(HIST, name), text)
        write(os.path.join(HIST, name[:-3] + ".json"), dump)
        if not sub:
            write(os.path.join(STATE, "latest.html"), text)
            write(os.path.join(STATE, "latest.json"), dump)
        prune()
        event("reply", now, key, meta, **reply)
    except Exception:
        pass  # hook の失敗で会話を止めない


if __name__ == "__main__":
    main()
    sys.exit(0)
