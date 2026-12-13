#!/usr/bin/env python3
# 比べる道具 (一覧): 2 つの版 (作り替えの前と後) の server を別の port で同じ state/ に向けて立て、/history (x-rmv-notices の有り・無し)・/sessions・/now・/history/<名前> (記録の無い行の本文) を
# 同じ瞬間に 2 秒ごとに取り、時刻の欄を除いて比べる。CI では流さない (名前が .test.* でない)。読むだけの道具だが、server は一覧を作る時に state/ へ書く物がある
# (perm-orphan.jsonl・notice-seen.json・orca-workers.json・config の控え・file-seen.txt)。2 つの server が書いた物は test/write-log.ts (preload) が writes-{a,b}.tsv に残す。
# 始めと終わりに state/ の直下と 1 段下の一覧も控え、変わったファイルを state-writes.txt に出す (普段の server と hook が書いた分も入る)。
# 実行: python3 test/list-compare.py <前の版の dir> <後の版の dir> <出力 dir> [--minutes 30] [--state <state dir>]
# 2 つの server は ORCA_*・HERDR_*・RMV_* を消した env で、RMV_SIDE_LOOK_MS=1000000000000 (サイドの見回りを止める) だけを付けて起こす。本物の orca・herdr には読みに行く
# 出力: <出力 dir>/rounds.tsv (1 回 1 行: 時刻・行数・生きている行・x-rmv-live・違った口)、kinds.tsv (1 回 1 行: 行の種類の数と取った本文の口)、diffs/<回>-<口>.{a,b}.json (違った時だけ両方の生の本文)、state-writes.txt
import argparse, concurrent.futures as cf, hashlib, json, os, socket, subprocess, sys, time, urllib.request
from pathlib import Path

TIME_KEYS = {"ts", "lastOutputAt", "compactAt"}  # 時刻の欄 (取った瞬間で変わる)。ここだけ比べから外す


def free_port():
    s = socket.socket(); s.bind(("127.0.0.1", 0)); p = s.getsockname()[1]; s.close(); return p


def get(port, path, hdr=None):
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", headers=hdr or {})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, {k.lower(): v for k, v in r.headers.items() if k.lower().startswith("x-rmv-") and k.lower() != "x-rmv-page"}, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, {}, e.read().decode()
    except Exception as e:
        return 0, {}, repr(e)


def strip(v):
    if isinstance(v, dict): return {k: strip(x) for k, x in v.items() if k not in TIME_KEYS}
    if isinstance(v, list): return [strip(x) for x in v]
    return v


def norm(res):
    code, hdr, body = res
    try: body = strip(json.loads(body))
    except ValueError: pass
    return code, hdr, body


def snap(state):  # state/ の直下と 1 段下: 名前 → (大きさ, 更新時刻, 中身の md5 (1 MB まで))
    out = {}
    for p in [state, *[d for d in state.iterdir() if d.is_dir()]]:
        for f in p.iterdir():
            if f.is_file():
                st = f.stat(); out[str(f.relative_to(state))] = (st.st_size, st.st_mtime, hashlib.md5(f.read_bytes()).hexdigest()[:8] if st.st_size <= 1 << 20 else "")
    return out


# 起動した server は state/side.json の照らし合わせ (reconcileSide・waitBoot・waitHand・sweepKept) を走らせる。生きた・送る文の溜まった・Hand off Main を待つサイドチャットがあると、
# 比べ用の 2 つが同じ tab を閉じる・同じ文を 2 回打つので、その時は始めない (サイドチャットが閉じてから流し直す。閉じて通さない)。読めない side.json も止める
def side_busy(state):
    try: s = json.loads((state / "side.json").read_text())
    except FileNotFoundError: return []
    except ValueError as e: return [f"side.json が読めない: {e}"]
    return [f"{p} #{b.get('n')} {b.get('state')}" for p, bs in s.items() for b in bs if b.get("state") not in ("gone", "failed") or b.get("queue") or b.get("hand")]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("a"); ap.add_argument("b"); ap.add_argument("out")
    ap.add_argument("--minutes", type=float, default=30); ap.add_argument("--state", default="/Users/i/Dev/rmv/state")
    o = ap.parse_args()
    out = Path(o.out); (out / "diffs").mkdir(parents=True, exist_ok=True); state = Path(o.state)
    before = snap(state); t0 = time.time()
    env = {k: v for k, v in os.environ.items() if not k.startswith(("ORCA_", "HERDR_", "RMV_"))}
    env.update(RMV_STATE_DIR=str(state), RMV_SIDE_LOOK_MS="1000000000000", BUN_OPTIONS=f"--preload={Path(__file__).resolve().parent}/write-log.ts")
    ports, procs = {}, []
    try:
        for side, root in (("a", o.a), ("b", o.b)):  # 1 つずつ起こす: 2 つの照らし合わせが同じ ms に side.json を書き換えない (PR #179 で ENOENT が出た)
            if busy := side_busy(state): sys.exit("サイドチャットが動いているので比べない。サイドチャットが閉じるのを待ってから流し直す (自分で閉じない): " + "; ".join(busy))
            ports[side] = free_port()
            procs.append(subprocess.Popen(["bun", "run", f"{Path(root).resolve()}/server.ts"], env={**env, "RMV_PORT": str(ports[side]), "RMV_WRITE_LOG": str(out / f"writes-{side}.tsv")},
                                          cwd=out, stdout=open(out / f"server-{side}.log", "w"), stderr=subprocess.STDOUT))
            for _ in range(100):
                if get(ports[side], "/sessions")[0] == 200: break
                time.sleep(0.2)
            else: sys.exit(f"server {side} が起きない ({out}/server-{side}.log)")
            time.sleep(5)  # 起動の照らし合わせ (warmSide の後に裏で走る) が終わるのを待つ
        rounds = open(out / "rounds.tsv", "w")
        rounds.write("回\t時刻\t行(a/b)\t生きている行(a/b)\t知らせ付きの行(a/b)\tx-rmv-live(a/b)\t違った口\n")
        n = ndiff = 0; pool = cf.ThreadPoolExecutor(12); prev = []
        end = time.time() + o.minutes * 60
        while time.time() < end:
            tick = time.time(); n += 1
            hist = json.loads(get(ports["a"], "/history")[2] or "[]")
            names = [r["name"] for r in hist[:3]]  # /now は名前が要る。前の版の一覧の上から 3 つ (同じ名前を両方に聞く)
            paths = [("history", "/history", None), ("history+notices", "/history", {"x-rmv-notices": "1"}), ("sessions", "/sessions", None)]
            paths += [(f"now-{i}", f"/now?name={urllib.request.quote(nm)}", None) for i, nm in enumerate(names)]
            # 記録の無い行の本文 (相手の部品が作る): 前の回の知らせ付きの一覧から、Codex の pane・知らせ・窓口役の仮の行を 1 つずつ。GET だけ (POST /notice/seen は打たない)
            for k, pre in (("body-codex", "codex-pane-"), ("body-notice", "botitem-"), ("body-mainbot", "mainbot-")):
                nm = next((r["name"] for r in prev if r.get("name", "").startswith(pre)), None)
                if nm: paths.append((k, f"/history/{urllib.request.quote(nm)}", None))
            futs = {(k, side): pool.submit(get, ports[side], p, h) for k, p, h in paths for side in ports}  # 同じ瞬間に両方へ
            res = {key: f.result() for key, f in futs.items()}
            bad = []
            for k, _, _ in paths:
                if norm(res[(k, "a")]) != norm(res[(k, "b")]):
                    bad.append(k)
                    for side in ports: (out / "diffs" / f"{n:04d}-{k}.{side}.json").write_text(res[(k, side)][2])
            ndiff += bool(bad)
            try: prev = json.loads(res[("history+notices", "a")][2])
            except ValueError: prev = []
            with open(out / "kinds.tsv", "a") as kf:  # 回ごとの行の種類の数 (前の版の知らせ付きの一覧) と、取った本文の口
                kf.write("\t".join([str(n)] + [f"{pre}{sum(1 for r in prev if r.get('name', '').startswith(pre))}" for pre in ("codex-pane-", "botperm-", "mainbot-", "botitem-")]
                                    + [f"gen{sum(1 for r in prev if r.get('delivery') == 'command')}", f"bot{sum(1 for r in prev if r.get('peer') == 'Orca Bot')}", f"codex{sum(1 for r in prev if r.get('peer') == 'Codex')}", ",".join(k for k, _, _ in paths if k.startswith("body-"))]) + "\n")
            def rows(k, side, pred=lambda r: True):
                try: return str(sum(1 for r in json.loads(res[(k, side)][2]) if pred(r)))
                except ValueError: return "?"
            rounds.write("\t".join([str(n), time.strftime("%H:%M:%S"), f"{rows('history', 'a')}/{rows('history', 'b')}",
                                    f"{rows('history', 'a', lambda r: r.get('live'))}/{rows('history', 'b', lambda r: r.get('live'))}",
                                    f"{rows('history+notices', 'a')}/{rows('history+notices', 'b')}",
                                    f"{res[('history', 'a')][1].get('x-rmv-live')}/{res[('history', 'b')][1].get('x-rmv-live')}", ",".join(bad) or "-"]) + "\n")
            rounds.flush()
            time.sleep(max(0, 2 - (time.time() - tick)))
    finally:
        for p in procs: p.terminate()
        for p in procs: p.wait()
    after = snap(state)
    with open(out / "state-writes.txt", "w") as w:
        for k in sorted(set(before) | set(after)):
            if before.get(k) != after.get(k):
                b, a = before.get(k), after.get(k)
                same = "中身は同じ (更新時刻だけ)" if a and b and a[2] and a[2] == b[2] else ""
                w.write(f"{k}\t{'新しい' if not b else '消えた' if not a else '変わった'}\t大きさ {b and b[0]} → {a and a[0]}\t{same}\n")
    print(f"{n} 回取って違いがあった回 {ndiff}。{out}/rounds.tsv・{out}/state-writes.txt")
    sys.exit(1 if ndiff else 0)


main()
