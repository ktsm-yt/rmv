# Windows に入れる手順（Claude Code が読む用）

rmv は Windows では WSL（Windows の中で動く Linux）の中で動かします。この文書は、導入を頼まれた Claude Code が上から順に進めるための手順です。使う人向けの説明は [README の Windows の節](../README.md#windowsで使う) にあります。

## 進め方の決まり

- 相手は Linux も WSL も知らない前提で話す。人に頼むのは下の 4 つだけで、頼む時は 1 つずつ、押す場所と画面に出る文字を添える。
  1. 管理者の許可を押す
  2. 再起動する
  3. Linux のユーザー名とパスワードを決める
  4. WSL の中の Claude Code にログインする
- 各ステップは先に『確かめる』を実行し、済んでいれば飛ばす。途中で切れても、最初からやり直せば続きになる。
- パスワードは聞かない。管理者の権限が要る Linux のコマンドは `wsl -d <名前> -u root -e …` で実行する（パスワードなしで通る）。
- 今ある WSL・Linux・Claude Code の設定は消さない。`wsl --unregister` は中のファイルが全部消えるので使わない。`~/.claude/settings.json` は上書きせず、足りない項目だけを足す。
- 失敗したら先へ進まず、出た文をそのまま見せて、下の『困った時』を見る。

コマンドは、断りが無ければ Windows の PowerShell で実行します。Linux のコマンドを渡す時は `-e` を使います。`--` だと間にシェルが 1 つ入り、`$` の付いた所が先に書き換わります。Git Bash から実行する時は、`/home/…` のようなパスが書き換えられないように、頭に `MSYS_NO_PATHCONV=1` を付けます。

## 0. 今どちら側にいるか

`uname -r` に `microsoft` が含まれていれば、もう WSL の中にいます。3 へ進み、以降の `wsl -d <名前> -e` は付けずに実行します。

## 1. WSL を入れる

確かめる:

```powershell
$env:WSL_UTF8 = 1
wsl --list --verbose
```

`Ubuntu` の行があり、`VERSION` が `2` なら 2 へ進みます。別の名前の Ubuntu（`Ubuntu-24.04` など）がある時は、それを使います。以降の `Ubuntu` はその名前に読み替えます。`docker-desktop` は使えません。

無い時は、使う人に「『このアプリがデバイスに変更を加えることを許可しますか?』と出たら『はい』を押してください」と伝えてから実行します。

```powershell
Start-Process wsl -ArgumentList '--install','-d','Ubuntu' -Verb RunAs -Wait
```

終わったら再起動を頼みます。再起動すると今の会話は閉じるので、先に次の文を見せて、控えてもらいます。

> 再起動したら、同じように Claude Code を開いて「`https://github.com/ktsm-yt/rmv` を入れて使えるようにして」ともう一度頼んでください。続きから進めます。

## 2. Linux のユーザー名とパスワード

確かめる:

```powershell
wsl -d Ubuntu -e whoami
```

`root` 以外の名前が返れば済んでいます。

済んでいなければ、スタートメニューから『Ubuntu』を開いてもらいます。聞かれるのは次の 2 つです。

- `username`: 半角の小文字で好きな名前。Windows の名前と違ってよい
- `password`: 2 回同じ物を打つ。**打っても画面には何も出ない**が、入力はできている

## 3. systemd を確かめる

rmv の自動起動に使います。

```powershell
wsl -d Ubuntu -e ps -p 1 -o comm=
```

`systemd` と返れば次へ進みます。違う時は `/etc/wsl.conf` の `[boot]` に `systemd=true` を足し（今ある行は残す）、`wsl --shutdown` で WSL を閉じてから確かめ直します。`wsl --shutdown` は開いている Linux の作業を全部閉じるので、先に使う人に聞きます。

## 4. 必要な物を入れる

確かめる:

```powershell
wsl -d Ubuntu -e bash -lic 'for c in git python3 unzip curl bun herdr claude; do command -v $c || echo 無い:$c; done'
```

`/mnt/c/` で始まるパスが出た物は Windows 側の物なので、『無い』として扱います。足りない物だけを入れます。

```powershell
wsl -d Ubuntu -u root -e apt-get update
wsl -d Ubuntu -u root -e apt-get install -y git python3 unzip curl
wsl -d Ubuntu -e bash -lc 'curl -fsSL https://bun.com/install | bash'
wsl -d Ubuntu -e bash -lc 'curl -fsSL https://herdr.dev/install.sh | sh'
wsl -d Ubuntu -e bash -lc 'curl -fsSL https://claude.ai/install.sh | bash'
```

入れ終わったら、確かめるコマンドをもう一度実行します。

## 5. rmv を入れて自動起動にする

```powershell
wsl -d Ubuntu -e bash -lc 'test -d ~/rmv/.git || git clone https://github.com/ktsm-yt/rmv.git ~/rmv'
wsl -d Ubuntu -e bash -lic 'cd ~/rmv && bash systemd/install.sh'
```

## 6. Claude Code の設定に hook を足す

足す先は **WSL の中の** `~/.claude/settings.json` です。Windows 側の `C:\Users\…\.claude` ではありません。足す中身は [README の手順 2](../README.md#手順) の JSON です。ファイルがあれば、今ある hook を残して並べます。Windows からは `\\wsl.localhost\Ubuntu\home\<名前>\.claude\settings.json` で同じファイルを開けます。

書いた後に、JSON として読めるかを確かめます。

```powershell
wsl -d Ubuntu -e bash -lc 'python3 -m json.tool ~/.claude/settings.json > /dev/null && echo OK'
```

返事をカードやボタンで見やすく出す Low-Load の出力スタイルは好みなので、入れるかを使う人に聞きます（[README の説明](../README.md#low-load-出力スタイルと組み合わせる)）。

## 7. デスクトップにアイコンを作る

```powershell
wsl -d Ubuntu -e bash -lic 'cd ~/rmv && bash windows/make-shortcut.sh'
```

デスクトップに『rmv』ができます。押すと、ブラウザで rmv が開き、黒い画面で herdr が始まります。

## 8. ログインして動くのを確かめる

先に、Windows から rmv が見えるかを確かめます。

```powershell
curl.exe -s -o NUL -w "%{http_code}" http://localhost:4310/
```

`200` が出たら、使う人に次の順で頼みます。

1. デスクトップの『rmv』を押す
2. 黒い画面に `claude` と打って Enter を押す
3. 初回はログインの案内が出るので、ブラウザでログインする（Windows 側でログイン済みでも、もう一度要る）
4. 「こんにちは」と送る

返事がブラウザの rmv に出たら、その段落を押してひとことを書き、送ってもらいます。黒い画面の Claude Code に届けば完了です。

最後に、毎日の使い方を伝えます。

- 始める時は、デスクトップの『rmv』を押して `claude` と打つ。**いつもの PowerShell で `claude` を起動した会話は、rmv に出ない**
- ブラウザの rmv では、送信は `Ctrl+Enter`、画像の貼り付けは `Ctrl+V`（Mac の ⌘ は Ctrl に読み替える）。`Ctrl+N` はブラウザの新しいウィンドウが開くので、新しい会話は右端のサイドバーの `＋` から始める
- Windows 側の Claude Code の設定と過去の会話は、WSL の側には出てこない
- 新しい作業フォルダは Linux の中（`~/` の下）に作ると速い。Windows の `C:\Users\<名前>\…` は、Linux からは `/mnt/c/Users/<名前>/…` で開ける

## 困った時

| 出る物 | すること |
| :-- | :-- |
| `0x80370102`、仮想化が無効 | PC の設定画面（BIOS / UEFI）で仮想化を有効にする。機種で場所が違うので、PC の型番を聞いて調べる |
| `wsl --install` が 0.0% で止まる | `wsl --install --web-download -d Ubuntu` を管理者の権限で実行する |
| `localhost:4310` が開かない | `wsl -d Ubuntu -e systemctl --user status harness-rmv` で動いているかを見る。動いていれば、ブラウザの URL を `http://127.0.0.1:4310` に替える |
| 送信先リストに会話が出ない | herdr の中で `claude` を起動したか、hook を WSL の中の設定に足したかを見る |
| `herdr: command not found` | `~/.local/bin` が PATH に無い。`bash -lic 'command -v herdr'` で確かめる |
