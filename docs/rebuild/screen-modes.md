# 画面の型 (html / body の状態 class)

基点: 444395d (2026-12-01 の main)。item 209 の段 1 で CSS は `ui/*.css`、本体の script は `ui/*.js` に移し、class の付け外しは `ui/mode.js` 1 か所に寄せた。
1 節 (表・class を読む所・class でなく画面を決めている物) の ui/*.js の場所は、行番号でなく関数名・出来事の名前 (screenStep の case)・定数名で指す (行がずれても直さずに済むように)。2 節から後ろと、1 節に残る数字 (CSS の行と、名前で指していない JS の行) は、移す前の 444395d の index.html の行のまま。

画面が `<html>` と `<body>` に付け外しする状態の class と、その組み合わせで画面がどう変わるか。作り替えはせず、今のコードがしている事を書く。

付け外しの形: 押した・測ったなどの出来事を `rmvScreen({ type: "<出来事>", … })` (ui/mode.js の rmvScreen) に渡す。rmvScreen は今の class を DOM から読み、`screenStep` (ui/mode.js、DOM も localStorage も読まない純粋な関数) が次の class を決め、変わった class だけを 2 つの並び (`HTML_CLASSES`・`BODY_CLASSES`、ui/mode.js の頭) の順に付け外しする。保存した設定 (`rmx.side`・`rmx.projR`・`rmx.chat.open`) の読み書きも ui/mode.js (rmvScreen の後半・applyWidth・rmvBoot が、好みの保存値の一覧 `PREFS` を通す `setPref`・`getPref` を呼ぶ)。単体の試験は test/ui-mode.test.ts。

## 一覧を出すコマンド (照合の要)

repo の頂上で流す。**1 本目の出力 = 下の表 1 の class (19 個)**、2 本目は 0 行。

```sh
rg -oP '^const (HTML|BODY)_CLASSES = \[\K[^\]]+' ui/mode.js | rg -oP '"\K[\w-]+' | sort -u
rg -n --pcre2 '((documentElement|body)\.classList|(?<![\w.$])[hb])\.(add|remove|toggle)\("[\w-]+"' index.html ui/ --glob '!ui/mode.js'
```

- 1 本目: ui/mode.js の 2 つの並び (html 10 個・body 9 個)。付け外しはこの並びを回す 2 行 (ui/mode.js の rmvScreen の中の `h.toggle`・`b.toggle`) だけで、class の名前を字で書いて付け外しする所は無い
- 2 本目: ほかのファイルで html / body の classList に class の名前を書いて付け外しする所 (別名 `h.X("…"` `b.X("…"` も拾う)。0 行。`rg` は当たりが無いと終了コード 1 を返す。名前の字 `("…"` を条件に入れるのは、ui/list.js の openZoom の `forEach((b) => b.remove())` (要素を外す) に当てないため
- 読むだけの別名: `h` (ui/mode.js の applyWidth) / `b` (ui/nav.js の backDepth・popstate の受け手)。別名に見えて違う物: `at` (ui/dock.js の placeNav、要素 #dock か #cbar) / `b` (ui/list.js の openZoom、forEach の引数の要素)
- `className =` の代入、`setAttribute("class")` で html / body に書く所は無い (`className` の代入は `#ddot`・`#cctx` など別の要素だけ)

CSS 側の照合 (注釈を除いたセレクタに出る `html.x` / `body.x`、`:not()` `:where()` `:is()` の中も拾う)。出力は 19 個 (1 本目と同じ):

```sh
cat ui/*.css | perl -0777 -pe 's{/\*.*?\*/}{}gs' \
  | rg -oP '\b(html|body)(\.[\w-]+|:(?:not|where|is|has)\((?:[^()]|\([^()]*\))*\))+' \
  | rg -o '\.[\w-]+' | tr -d . | sort -u
```

- JS 側だけ: 無し
- CSS 側だけ: 無し

## 1. class の一覧

『PC』『スマホ』は UA で分ける (mobile UA = `/Android|iPhone|iPad|Mobile/`、ui/mode.js の `isMobileUA`)。幅は `pageWidth()` = innerWidth ÷ rmv 自前の拡大率 (ui/mode.js)。

| class | 要素 | 意味 | 出来事 (screenStep の case、ui/mode.js) ← 渡す所 (ファイルの関数・受け手) | 何が決める |
|---|---|---|---|---|
| mob | html | スマホの並び・大きさ | `boot` ← rmvBoot (mode.js、起動時 1 回) | UA |
| proj-left | html | プロジェクトの列を左に置く | `boot` ← rmvBoot / `pside` ← ⇆ (#pside) の click (nav.js の `#pside` の onclick)。保存は mode.js の rmvScreen (`rmx.side`) | 保存した設定 `rmx.side` = left + 操作 ⇆。スマホは起動時も ⇆ でも付けず、`rmx.side` も PC の時だけ保存する (mode.js の `boot`・`pside` の case と rmvScreen の保存) |
| narrow | html | 狭い幅の並び (列を返事の上に重ねて開く) | `narrow` ← applyWidth (mode.js、`type: "narrow"` を渡す所) | 幅: スマホ または pageWidth < 700。起動時と判定が変わった時だけ決め直す (mode.js の `narrow` の case の `ev.force`) |
| wide | html | 3 列 (返事・送信欄・列を横に並べる) | `width` ← applyWidth (mode.js、`type: "width"` を渡す所) | 幅: PC かつ pageWidth >= 900 |
| xs | html | 余白・字を詰める | `width` ← applyWidth (同上) | 幅: スマホ または pageWidth < 600 |
| split | html | スマホの 2 列 (左に返事、右に送信欄) | `width` ← applyWidth (同上) | 幅: スマホ かつ pageWidth >= 720 (`MOB_SPLIT_MIN`、mode.js)。変わった時に chat-closed・to-open も替え (mode.js の `width` の case)、placeNav を呼び `rmx-split` を出す (mode.js の applyWidth の中の split が変わった時) |
| zoomed | html | ページがピンチで拡大されたまま | `vv` ← fit (mode.js の rmvBoot の中、visualViewport の resize と起動時) | スマホ かつ `visualViewport.scale > 1.02` |
| kbd | html | キーボードが出ている | `vv` ← fit (同上) | スマホ かつ 見えている高さ < この幅で見た最大 − 120 かつ 焦点が textarea / input。焦点の出入りだけでは測り直さない |
| hid | html | タブが隠れている (待ちの明滅を止める) | `hidden` ← onVis (chat.js、visibilitychange と起動時) | `document.hidden` |
| sswap | html | 広い幅でサイドを余白に重ねず、中・狭い幅と同じく返事の場所と入れ替える (item 257) | `side` ← renderSide (redpen.js) | wide かつ 余白 (main の幅から計算) < 360 (`SIDE_MIN`、mode.js) |
| proj-closed | body | プロジェクトの列を畳む (細帯) | `narrow` ← applyWidth / `plist-row` ← 列の行の click (nav.js の `#plist` の click、narrow の時 add) / `ptoggle` ← ☰ (nav.js の `#ptoggle` の onclick) toggle / `outside` ← スマホで列の外の click (nav.js の document の click) add / `newbtn` ← ＋ (nav.js の `#newbtn` の onclick) スマホで add / `back-proj` ← popstate (nav.js の popstate の受け手) add | 幅 (narrow は畳む) + 保存した設定 `rmx.projR` (open 以外は畳む。☰ は narrow でない時だけ保存) + 操作 |
| proj-peek | body | 畳んだ列をマウスで重ねて開く | `pointer` ← pointerover (mode.js の rmvBoot の中、#phead で add・列の外で remove) / `pointer-leave` ← ページの外 (mode.js の rmvBoot の中の pointerleave) / `plist-row`・`ptoggle`・`new-pick` ← 列の行・☰・＋ の行の click (nav.js の `#plist` の click・`#ptoggle` の onclick・`#newpop` の click) remove | マウスの位置 (タッチは対象外) |
| chat-closed | body | 送信欄を畳む | `chat-init` ← rmvBoot (mode.js) / `width` (split が変わった時 = split でない) / `pin-open` ← openPin (redpen.js、スマホ 1 列で add) / `chead` ← #chead の click (chat.js の `#chead` の onclick、スマホで閉じていたら remove・▼ で toggle) / `dto` ← #dto の click (chat.js の `#dto` の click) remove / `pick` ← 送り先の一覧の行の click (chat.js の `cchips` の click、スマホ 1 列で別の会話を選んだ時に add) / `back-chat` ← popstate (nav.js の popstate の受け手) add | 起動時: スマホは split でない時、PC は保存した設定 `rmx.chat.open` = "0"。保存は PC の操作だけ (mode.js の rmvScreen の `rmx.chat.open`) |
| to-open | body | スマホで送り先の一覧 (#cchips) を開く | `width` remove / `pin-open` remove / `chead` add・toggle (split でない時)・remove / `dto` add (split でない時) / `pick` remove (1 列で別の会話を選んだ時) / `back-chat` remove | 操作だけ (保存なし)。付ける経路はスマホだけ |
| side-open | body | サイドのタブを見ている (広い幅: 余白の赤ペンカードを隠す / 中・狭い幅・スマホ: 返事 (#reply) をサイドの欄と入れ替える、狭い幅は #ask も隠す) | `side` ← renderSide (redpen.js)。出せるか (`sideOn`、#side.on の元) も同じ case が決める | `sideTab > 0` (サイドはいつも出せる。wide で余白 < 360 = `SIDE_MIN` の時は html.sswap が付き、中・狭い幅と同じ入れ替えの形になる。余白は main の幅から計算、mode.js) |
| rp-margin | body | 赤ペンのピンが全部余白に置けた (赤ペン欄を 1 行に縮める) | `margin` ← layoutMargin (redpen.js) | wide で、ピンがあり、余白に置けなかったピン (fallback) が 0 (mode.js の `margin` の case) |
| pen | body | スマホで赤ペン欄を開いている | `tray` ← renderTray (redpen.js、スマホの枝だけ) | ピンがあり `penFold` でない |
| dsend | body | スマホ 1 列で下の帯に『送信』を出している | `tray` ← renderTray (同上) | ピンがあり `penFold` で split でない |
| new-open | body | ＋ の一覧 (#newpop) を開いている | `new-open` ← openNew (nav.js) / `new-close` ← closeNew (nav.js) | 操作 ＋ |

依頼で名前が挙がった候補 (mob・narrow・split・kbd・wide・proj-left・pen・chat-closed・proj-closed・proj-peek・rp-margin・new-open・to-open・xs・zoomed・side-open・dsend・embedded・hid) は 19 個とも html / body に付いていた。embedded は誰も読まないので rmv-9e7 で外し、表は残る 18 個 (item 257 で sswap を足し 19 個)。

### class を読む所 (JS)

- ui/mode.js: rmvScreen (頭の 2 つの for、19 個を全部読んで screenStep に渡す) / applyWidth (split・wide が変わったか) / sendDbg (html の className をまるごと送る)
- ほかのファイル (読むだけ。書くのは出来事を渡す rmvScreen): placeNav (dock.js の `split`・`at`・`to`) / layoutMargin (redpen.js の `desktop` = wide かつ narrow でない・`inline` = スマホ 1 列で畳んだ赤ペン) / renderTray (redpen.js、ピンが無くなった時の penFold) / openPin (redpen.js、penFold) / 返事の字の大きさを替える 2 本指のピンチ (list.js の touchstart。zoomed の間は受けない) / noteRows (chat.js、split) / `rmx-split` の受け手 (chat.js) / backDepth・popstate の受け手 (nav.js)
- body の class の変化を MutationObserver で見る所が 2 つ (スマホだけ): placeNav (dock.js の buildDock の中) / backSync (nav.js)。変わった class だけを書くので、同じ値の書き直しでは知らせが出ない (今は付いている class を add しても出ていた。どちらも同じ状態で何度呼んでも結果が同じ)

### html / body 以外に付く状態 class (近所だけ)

| 要素.class | 行 | 意味 |
|---|---|---|
| #side.on | redpen.js の renderSide | サイドのタブの列を出す (side-open の前提) |
| #ptoggle.unread | 2582 | 畳んだ列の ☰ に未読の印 |
| #ctoggle.unread | 2110 | パネル展開トグルに知らせの印。`html:not(.mob) body.chat-closed` の時だけ枠が出る (119) |
| #ctoggle.perm | chat.js の renderChat | パネル展開トグルに許可待ちの印。`html:not(.mob) body.chat-closed` の時だけ赤い枠が出て、字も赤くなる (ui/base.css)。unread と両方ある時は赤 |
| #mmzoom.drag / #zbar.solo | 1387・1417 / 1353 | 図の拡大の中の状態 |

### class でなく画面を決めている物

- `penFold` (redpen.js の `let penFold`): スマホの赤ペン欄を畳んでいるか。pen / dsend / chat-closed の元 (rmvScreen に渡す)。書く所 redpen.js の renderTray・openPin、chat.js の `#pfold`・`#dpen`・`#dsend` の onclick と `rmx-split` の受け手、nav.js の popstate の受け手
- `sideTab` (redpen.js の `sideTab` の宣言): side-open の元 (rmvScreen に渡す)
- hidden 属性: #tray (ピンが無い時、1770) / #margin (1728・1762) / #newpop / 帯の #dpen・#dsend (1774・1776)
- CSS 変数・style: `--vvh` (見えている高さ、mode.js の rmvBoot の中の fit) / `--z` と `style.zoom` (rmv 自前の拡大率、mode.js の setPageZoom)
- 拡大率で割らない生の @media: 359px / 360px (帯の詰め、537-538) / 400px (間隔、459・513) / 900px (2 列の画像の一覧、619)。PC 用の @media の幅判定は無い (幅は全部 class)
- DOM の置き場所: スマホは起動時に #dock を作り ☰ ＋ と赤ペン欄 #tray を #chat の中へ移す (dock.js の buildDock、index.html の #chat の後ろで呼ぶ)。placeNav が #chead と ◀ ▶ を split / chat-closed / pen に応じて移す (dock.js)

## 2. 一緒に成り立つ組み合わせ

### 2-1. 幅の型 (html の幅の class はこの 6 通りだけ)

| 幅の型 | 条件 | html に付く幅の class |
|---|---|---|
| PC-細 | PC、pageWidth < 600 | narrow xs |
| PC-狭 | PC、600〜699 | narrow |
| PC-中 | PC、700〜899 | 無し。新しい見た目では `html[data-look="new"]:not(.mob, .wide)` が効く |
| PC-広 | PC、>= 900 | wide |
| SP-1 列 | スマホ、< 720 | mob narrow xs |
| SP-2 列 | スマホ、>= 720 | mob narrow xs split |

新しい見た目の PC では、幅 900px 未満で右パネルが本文エリアの上に移る。サイドバータブは端の 46px に残り、サイドバーを開くと本文エリアに重なる。幅 900px 以上では、本文エリア・右パネル・サイドバーが横に並ぶ。サイドバーは左右の端を切り替えられる (`ui/look-new.css`)。

スマホでは新しい見た目でも幅 720px が境目。1 列では右パネルを画面下部に、2 列では右側に置く。どちらも同じスマホ下部バーを使う。新しい見た目のスマホと Fold では、フォルダで絞るときにリポジトリ名、開始時のフォルダ名、worktree の親フォルダ名を照合する。PC から開いた URL の会話や固定した送信先も同じ条件で扱う (`ui/list.js` の `matchesRepo`)。

### 2-2. 前提・排他

| 関係 | 中身 | 根拠 |
|---|---|---|
| 前提 | mob ⇒ narrow かつ xs | 640・653 |
| 前提 | xs ⇒ narrow | 600 < 700 |
| 排他 | wide と mob / narrow / xs | 652 (900 > 700) |
| 前提 | split・kbd・zoomed・pen・dsend ⇒ mob | 651 / 695 の if の中 / 1771 の if の中 |
| 前提 | to-open ⇒ mob | 付ける 2480・2481・2488 はスマホの経路。#dto はスマホだけ作る (772) |
| 排他 | proj-left と mob | 起動時 (mode.js の `boot` の case) も ⇆ (`pside` の case) もスマホでは付けない。スマホは #phead が `display: none` (501) で ⇆ も見えない |
| 排他 | pen と dsend | 1773・1775-1776 (`penFold` の真偽で分かれる) |
| 前提 | dsend ⇒ split でない | 1775 |
| 前提 | rp-margin ⇒ wide | mode.js の `margin` の case が wide を見る。CSS が効くのも wide の時だけ (396-401) |
| 操作では作れない | split と chat-closed | split の時 656 で外し、#ctoggle は `display: none` (604)。1835・2706 は split でない時だけ。作れるのは試験が隠れた ▼ (#ctoggle) を JS で押した時だけ (test/orca-notice.test.sh の 2 列、test/ui-mode.test.ts の『#chead (送信欄の 1 行目)』)。画面の JS で作る所は無い |
| 操作では作れない | split と to-open | 657 で外す。#dto は `pointer-events: none` (603) で、キーボードで入って押しても mode.js の `dto` の case が split では何もしない。2481 は split で toggle しない |
| 起動時・幅の変化時 | narrow ⇒ proj-closed | 643 |
| 効く組 | proj-peek は proj-closed と一緒の時だけ効く | 57-58 |
| 効く組 | new-open は proj-closed と一緒なら列を広げたまま (PC)、スマホは幕を出す | 36-41・503 |
| 独立 | hid | 他を見ない |

## 3. 型ごとに何がどこに出るか

絞り方: 幅の型 6 つを軸にし、そのほかの class は『足すと何が変わるか』の差分で書く。CSS が組で規則を持つ所 (proj-left × wide × proj-closed × chat-closed、mob × split × pen × kbd) だけ組で書く。19 個の掛け合わせは作らない。

### 3-1. 幅の型ごとの基本

下表のスマホの行は従来の見た目。新しい見た目（`?look=new`）では次のように変わる。

- 1 列と 2 列で同じスマホ下部バー（`#chat > #dock`）を使う。左から画像、履歴、鉛筆と件数、パネル展開トグルと送り先、ハンバーガーメニューを並べる。開閉や行メモの件数で位置は動かさない。前後の答えへ移る山形はヘッダートップ（`#bar`）の答えの番号の両隣に置く。
- 画像と履歴はスマホ下部バーから直接開き、同じボタンで閉じる。履歴は終了した会話の表示を切り替える。ハンバーガーメニューでサイドバーを開いた時だけ、その真上に＋が出る。
- 幅 720px 未満ではサイドバーが画面の下から開く。上の『送信先リスト』『フォルダ』で表示を切り替え、送信先リストを開いている時は下の『会話』『Bot』『Agent』で絞る。会話を選ぶまで送り先は変わらない。会話チップはスマホ下部バーのすぐ上に並び、入力する時は隠れる。
- 幅 720px 以上ではサイドバーを右パネルの送信先リストに重ねる。下のパネル入力欄やまとめ送信枠はそのまま使える。
- 鉛筆でまとめ送信枠を開く。行メモがない時は書き方の案内を表示する。送り先の名前かパネル展開トグルを押すとパネル入力欄に戻る。右パネルを開閉する場合や、まとめ送信枠を開いて元の会話名を表示する場合も、同じ送り先の枠（`#chead`）を使う。

| 幅の型 | プロジェクトの列 (#proj) | 返事 (main) | 送信欄 (#chat) | 赤ペン | ◀ ▶ | サイド (#side) |
|---|---|---|---|---|---|---|
| PC-広 | 右端の列 200px。畳むと 32px の細帯 (既定は畳む) | 左 | 返事の右の列 300px | ピンのカードは返事の右の余白 (#margin)。置けない分は返事の下端の赤ペン欄 (#tray、sticky) の一覧 | 返事の上の行 (#bar) | 出る (#side の幅が 360 以上の時) |
| PC-中 | 右端の列 200px (2 行に通し)。畳むと 32px | 2 行目 | 返事の上の帯 (1 行目)。▲ ▼ で開閉 | 赤ペン欄 (#tray) が返事の下端に出る。余白には出さない | #bar | 出ない |
| PC-狭 | 常に 32px の細帯。開くと返事の上に重ねる (280px) | 2 行目 | 上の帯。帯の行 (#chead) 全体が押せる。📎 (#cattach) を出す | PC-中 と同じ + 赤ペン欄に 📎 (#fattach) | #bar | 出ない |
| PC-細 | PC-狭 と同じ | PC-狭 + 余白・字を詰める (402-418) | PC-狭 と同じ | PC-狭 と同じ | #bar | 出ない |
| SP-1 列 | 出さない (☰ ＋ は下の帯へ)。☰ で返事の上に重ね、後ろに幕 | 全幅 | 画面の下端。既定は畳んだ 1 本の帯 #dock (◀ ▶ / 赤N / 送信 / 送り先 / ☰、＋ は列を開いた時だけ)。開くと 送り先の行・定型キー・入力欄・最下段 | 段を押すと段の本文の末尾にひとこと欄 (penFold)。帯の『赤N』で下の欄を赤ペン欄に替える (pen) | 帯の左端 (pen の時は赤ペン欄の最下段) | 出ない |
| SP-2 列 | SP-1 列 と同じ (☰ ＋ は右の列の上の行) | 左 | 右の列 (224〜320px) で出したまま。上から 待ちの数・＋・☰ / 許可待ち・Bot の知らせ (判断待ち 3 件まで + 残りを 1 行に畳む) / 送り先の一覧 / 画像の一覧 (幅 900 以上) / 送り先の行 / 定型キー / 入力欄 (2 行ぶん) / 最下段 (モデル・エフォート・📎・送信の 1 行。送信は列の一番下)。送り先の一覧は 3 行ぶんを先に取り、足りない分は画像の一覧が縮む | ピンを付けると右の列ごと赤ペン欄 (pen)。▼ (#pfold) で畳むと右の列は送信欄に戻り、上の行に『赤N』(帯の送信は出さない) | #bar | 出ない |

### 3-2. 足すと変わること

| class | 効く型 | 変わること |
|---|---|---|
| proj-left | PC | PC-広: 列 → 返事 → 送信欄 の順 (191-194)。PC-中・狭・細: 列が左、送信欄の帯は 2 列目 (186-190)。重ねて開く向きも左 (185) |
| proj-closed | 全部 | 新しい見た目の PC ではサイドバータブだけ残る。従来の PC-広・中では幅 32px (52-54・179・181)。従来の PC-狭・細とスマホではサイドバーを隠す (62・501) |
| proj-peek | 従来の PC (proj-closed と一緒) | 畳んだ列を 240px で重ねて開く (57-58) |
| new-open | 全部 | PC で proj-closed と一緒: 列を 240px で広げたまま (40-41)。スマホ: 幕を出す (503)、＋ の一覧は帯の上 (593) / 2 列は上 (620) |
| chat-closed | 全部 | PC-広: 送信欄が 32px の ◀ だけ (180・181)。PC-中・狭・細: ▼ だけの帯 (狭・細は送り先名も、176)。SP-1 列: 下の帯 #dock (505-508) |
| to-open | SP-1 列 | 送り先の一覧 (#cchips) を出す、▾ が ▴ (505・555)。高さは 3 件と 4 件目の頭まで (170px、38vh が小さければ 38vh)、残りは一覧の中でスクロールし、バーは細く薄い (mobile.css の `html.mob:not(.split) #cchips`)。固定先が下に隠れていれば、開いた時に一覧の中だけを送って見せる (chat.js `showPin`) |
| kbd | スマホ | SP-1 列: 定型キーと送り先の一覧を隠し、入力欄 112px 以上 (576-577)。SP-2 列: 帯と一覧を隠し、入力欄を伸ばす、画像の一覧を隠す (602・613・619) |
| zoomed | スマホ | ブラウザのピンチを通す (494) |
| pen | スマホ | SP-1 列: 下の欄を赤ペン欄だけにし (許可待ち・知らせは残す)、高さは 62% まで (509-510・518)。SP-2 列: 右の列を赤ペン欄に (599) |
| dsend | SP-1 列 | 帯の送り先を縮めて『送信』を入れる (461) |
| rp-margin | PC-広 | 赤ペン欄を ひとこと + ボタンの 1 行に縮める (396-401) |
| side-open | PC-広 | 余白の赤ペンカードを隠す (388)。余白が 360 未満 (html.sswap) は PC-中と同じく返事と入れ替える |
| side-open | PC-中・PC-狭・スマホ | 返事 (#reply) を隠し、帯の下のサイドの欄を返事の場所に出す。狭い幅とスマホは #ask も隠す (タブの列の下なので列は動かない) |
| hid | 全部 | 待ちの明滅を止める (127) |

## 4. 試験が見ている組み合わせ

画面を開く試験は test/ の 46 本のうち 25 本 (`rg -l 'new_page|new_context|newPage' test/`)。下はその 25 本から拾った。

3 つに分ける: (a) 試験が class を直接触る・読む / (b) 試験が型を作って、その型でだけ成り立つ事を確かめる / (c) その幅で走るだけ。『見ている』は (a) と (b)。幅の型は試験の viewport と UA から上の規則で導いた (class を実際に読んだのは (a) だけ)。

### 4-1. (a) class を直接触る・読む

`rg -no "(documentElement|body)\.classList\.(add|remove|toggle|contains)\(['\"][\w-]+" test/` で 19 か所。

| 試験 | 行 | 触る class |
|---|---|---|
| narrow-hover | 58・84 / 101 | proj-closed を add (PC-広・iframe) / narrow を読む (950px × 150%) |
| new-close | 34 / 41 | proj-closed を add / new-open を読む |
| new-order | 58 | proj-closed を add |
| chat-esc | 31 | chat-closed を remove |
| mobile-dock | 219 / 439・447・453・515・521・537 / 472 / 525 / 537 / 656 | zoomed / pen / kbd (got に記録するだけで判定に使わない) / chat-closed を remove / chat-closed・proj-closed (戻るの状態) / mob (PC で付かない) |

### 4-2. (b) 型を作って確かめる

| 型・組み合わせ | 試験 | 確かめる事 |
|---|---|---|
| PC-広 + proj-closed + proj-peek | narrow-hover | ☰ に乗ると右端に重ねて開く、帯を横切っても開かない |
| PC-広 + iframe の中 (900px) + proj-closed + proj-peek | narrow-hover | 同上 |
| PC-細 (400px) + proj-closed + proj-peek | narrow-hover | 同上 |
| PC-狭 (950px × 150%) | narrow-hover | 3 列にしない、narrow になる、戻すと 3 列 |
| PC-広 + proj-left + proj-closed | narrow-hover | 列・返事・送信欄の順、読み直しで残る |
| PC-広 + 列を開く (`rmx.projR` = open) | orca-bot | 列のタブの行 |
| PC-広 + proj-closed + new-open | new-close / new-order | 押すと閉じる / 一覧の並び |
| PC-広 + chat-closed | orca-notice (1280) | ◀ に知らせの枠 |
| PC-広 + side-open | side-tabs | 余白のカードを隠す |
| PC-広 + 余白のカード / 余白に置けない時 | margin-zoom (拡大率 0.9・1.2) / topic-band (1600) / pin-attach (1440) / side-tabs (余白 159px は赤ペン欄へ) | カードの位置 / 赤ペン欄に落ちる (rp-margin の class と赤ペン欄の縮みは見ない) |
| PC-中・狭・細 の話題の行 | topic-band (820・640・360) | 帯と下の行の出し分け |
| PC-細 + hid | bg-blink (420) | 隠れた間は明滅を止める |
| SP-1 列 + chat-closed / 開く / to-open | mobile-dock | 下の帯、送信欄、送り先の一覧 |
| SP-1 列 + penFold (段の下) + dsend / pen | mobile-dock / pin-attach (360) | 段の下の欄、帯の送信、赤N で赤ペン欄 |
| SP-1 列 + kbd / zoomed | mobile-dock (360×480 / ピンチ) | 定型キーを隠す / ピンチを通す |
| SP-1 列 + 列を開く / new-open / 戻る | mobile-dock | 重ねた列、＋ の一覧、戻るで 1 つずつ閉じる |
| SP-1 列 + 保存した `rmx.side` = left | mobile-dock (343) | 列は出ず下の帯 |
| SP-2 列 (720・820・1000) + kbd / pen / new-open | mobile-dock | 2 列の並び / 入力中 (820×420) / 赤ペン中 (820×505) / ＋ の一覧 |
| SP-2 列 + pen を ▼ で畳む (penFold) | mobile-dock (820) | 『赤N』が出て、帯の送信は出ない |
| SP-1 列 ⇄ SP-2 列 の行き来 | mobile-dock (360 ⇄ 820) | 赤ペン欄の移動、帯へ戻る |
| SP-2 列 + chat-closed (試験だけで作る組) | orca-notice (820) | 隠れた ▼ を JS で押して作り、枠が付かない事を見る |
| PC-狭 (640)・SP-1 列 (360) + side-open | side-tabs | タブの列・帯・札 (スマホは下の帯も) が メイン ⇄ 💬 で動かない、返事とサイドの欄が入れ替わる |
| PC の UA で mob が付かない | mobile-dock (360・1280) | スマホ用の印が付かない |

(c) その幅で走るだけ: PC-広 は bot-chips・codex-chat・herdr-codex-panes・mainbot-slot・para-pins・choice-chips・end-wait・path-links・topic-line・orca-worker・generic-peer (後ろ 4 つは viewport の指定なし = playwright の既定 1280×720)。PC-中 は viewer-scroll (700×400)。SP-1 列 は choice-chips (360)・orca-bot (384)・bot-perm (iPhone 13)・end-wait (400)。

### 4-3. 見ていない組み合わせ (上の判定で見つからなかった物)

- PC-中 + 列を開く (200px で返事を押す) / PC-中 + chat-closed (▼ だけの帯)
- PC-狭・細 + ☰ で開いた重ねた列 (proj-closed を外す方。ホバーの proj-peek は見ている) / PC-狭・細 + chat-closed (送り先名の出る帯)
- proj-left + PC-中・狭・細 (186-190 の `:not(.wide)` と `.narrow` の規則)
- proj-left + PC-広 + chat-closed、proj-closed + chat-closed (32px が 2 本、181・193-194)
- PC-広 + chat-closed の並び (列の幅)。orca-notice は枠の色だけ
- proj-peek + PC-中・狭
- hid + スマホ
- rp-margin で赤ペン欄が 1 行に縮む事 (396-401)。test/ に rp-margin・#free の判定が無い
- ⇆ (#pside) を押すのは narrow-hover の PC-広 だけ。☰ (#ptoggle) を押すのは PC-広 (mobile-dock 1280) とスマホだけ
- kbd + zoomed、kbd + pen (SP-1 列)
- 生の @media の境目 (359 / 360・400) は試験の幅 (320・344・360・554) が両側に入るだけで、境目を狙った判定は無い

## 5. 気づき (直した方がよい所。作り替えはしない)

- rmv-9e7 で直した: 誰も読まない embedded を外す / `.hid` を `html.hid` と書く / rp-margin を wide の時だけ付ける / `html:where(.wide):not(.narrow)` を `html.wide` にし、redpen.js の `desktop` から `!narrow` を消す (詳細度はどちらも同じ) / ui/base.css の @media 版を指す古い注釈 / ⇆ (`pside`) をスマホで付けない / 2 列で #dto を押しても to-open を付けない
- 画面の型を決める所が散っている: head の script (applyWidth・applyProjDefault・fit)、renderTray、layoutMargin、renderSide、いくつもの click の受け手、popstate。さらに `penFold`・`sideTab`・hidden 属性・生の @media も型を決める
- 『chat-closed を足して to-open を外す』組が 656-657・1835・2483-2484・2706 に 4 回ある
- pen と dsend は `penFold`・ピンの有無・split から決まる 1 つの状態を 2 つの class に分けて持つ
- 幅の境目が class で 4 つ (600 / 700 / 720 / 900)、ほかに拡大率で割らない生の @media が 359・360・400・900。生の @media は rmv 自前の拡大率を見ない
- split + chat-closed は利用者の操作では作れない。作るのは試験が隠れた ▼ (#ctoggle) を JS で押した時だけ (orca-notice の 2 列、ui-mode.test.ts の『#chead (送信欄の 1 行目)』)。mode.js で禁じると 2 つの試験の確かめ方も変わり、利用者に得が無いのでそのまま
- to-open は split の時に付かないので、`html.mob.split body:not(.to-open) #cchips` (609) は常に当たる。`:not(.to-open)` は 1 列の `display: none` の規則より詳細度を上げるためにある (ui/mobile.css に注釈)
- mobile-dock の 472 は kbd を読むが判定に使わない
