# lint・format・自動修正のバグ調査

2026-12-27 に `phase6-zsh` のコミット `8462106` を対象に、POSIX sh、Bash、Bats、Zsh を調査した。初回の 13 項目、追加の 10 項目、修正中に見つけた 2 項目のうち、項目 1、2、3、4、5、6、10、14、15、16、17、18、19 は修正済みで、残りは未修正。優先度は高 7 件、中 7 件、低 11 件。

**最優先は、書き換えに成功しても動作が変わる 4 件。** format では [Zsh の記述子](#bug-1)、[Bash・Bats の記述子](#bug-14)、[Zsh の出力プロセス置換](#bug-15) が該当する。Zsh の [SH004](#bug-16) は `check --fix` だけで引用された文字列が変わる。

## 一覧

番号 1〜13 は初回調査、14〜23 は追加調査、24 は番号 2 の修正中、25 は番号 15 と 16 の修正中に見つけたものに対応する。`⏎` は改行を表す。危険な削除を含む入力例は静的解析専用で、実行しないこと。

| 番号 | 優先度 | 対象 | 内容 |
| --- | --- | --- | --- |
| [1](#bug-1) | 高 | Zsh | 【修正済み】`cmd 1&>file` を整形すると動作が変わる |
| [2](#bug-2) | 高 | Zsh | 【修正済み】正しいスクリプトを構文エラーにする |
| [14](#bug-14) | 高 | Bash、Bats | 【修正済み】format が記述子を引数に変える |
| [15](#bug-15) | 高 | Zsh | 【修正済み】format が出力プロセス置換を壊す |
| [16](#bug-16) | 高 | Zsh | 【修正済み】check --fix が引用されたデータを変更する（SH004） |
| [17](#bug-17) | 高 | 全方言 | 【修正済み】SH013 がルート直下に展開される削除対象を見落とす |
| [18](#bug-18) | 高 | 全方言 | 【修正済み】SH005 が条件付き呼び出しでの cd 失敗を見落とす |
| [3](#bug-3) | 中 | Bash | 【修正済み】`a=\⏎(1 2)` を構文エラーにする |
| [4](#bug-4) | 中 | テスト | 【修正済み】`zsh -n` との比較が失敗している |
| [5](#bug-5) | 中 | Bash、POSIX sh、Bats | 【修正済み】`$*` の引用漏れを報告しない。Bash と Bats では配列展開も対象外 |
| [6](#bug-6) | 中 | Bash、POSIX sh、Bats、Zsh | 【修正済み】SH017 が動的な宣言コマンドによる代入を見落とす |
| [19](#bug-19) | 中 | Bash、Bats | 【修正済み】Bash 5.3 のコマンド置換を SH002・SH007 が見落とす |
| [20](#bug-20) | 中 | 全方言 | SH012 がパラメータ展開内の失敗を見落とす |
| [21](#bug-21) | 中 | Bash、POSIX sh | SH011 が最終的な標準エラーの行き先を誤る |
| [7](#bug-7) | 低 | Zsh | `time -p` をオプションとして読む |
| [8](#bug-8) | 低 | Zsh | SH021 の修正で内部エラーになる |
| [9](#bug-9) | 低 | Bash、POSIX sh、Bats | SH004 の修正で内部エラーになる |
| [10](#bug-10) | 低 | POSIX sh、Zsh | 【修正済み】まれな入力の整形で内部エラーになる |
| [11](#bug-11) | 低 | POSIX sh | `function f⏎{ a; }` の整形結果が dash で構文エラーになる |
| [12](#bug-12) | 低 | 全方言 | 抑制コメントが多いと lint が 2 乗で遅くなる |
| [13](#bug-13) | 低 | テスト | `toBash` の正規表現が改行をまたぐ |
| [22](#bug-22) | 低 | 全方言 | SH006 が引用済みの -r を見落とす |
| [23](#bug-23) | 低 | Zsh | SH020 が実際に実行される行を到達不能と判定する |
| [24](#bug-24) | 低 | Zsh | まれな書き方の正しいスクリプトを構文エラーにする |
| [25](#bug-25) | 低 | Zsh | リダイレクト先の誤りを構文エラーにしない |

## 優先度 高

<a id="bug-1"></a>

### 1. 【修正済み】Zsh: `cmd 1&>file` を整形すると動作が変わる

```zsh
perl -e 1&>/dev/null     # 入力
perl -e 1 &>/dev/null    # 整形結果
```

Zsh は `&>` の直前の 1 桁の数字を記述子として読むため、`1` は引数にならない。整形すると引数が 1 つ増える。関数で `$#` を表示し、1 から 2 に変わることを確認した。

- 原因: `core/lexer/lexer.mbt:302` の `io_prefix` が、数字の後の `<` と `>` だけを調べ、`&>` を調べていない。
- 等価性の判定は、整形の前後を同じ Parser で解析するため、この誤りを検出できない。
- 実例: oh-my-zsh の `plugins/urltools/urltools.plugin.zsh`

<a id="bug-2"></a>

### 2. 【修正済み】Zsh: 正しいスクリプトを構文エラーにする

該当するファイルは、整形と修正ができず、lint も構文エラーより後ろを報告しない。

| 書き方 | エラー | 実例 |
| --- | --- | --- |
| `case $x; in a) b ;; esac` | expected `` `in` `` | `_rm`、`_mv`、`_ln`、`_rmdir`、`_kdump`、`_ktrace`、`_ipset`、`_iptables`、`_darcs` |
| `case $x in; a) b ;; esac` | unexpected `;` | `_subversion` |
| `case x in (\|a) b ;; esac`、`(a\|)`、`\|a)`、`a\|)` | expected a pattern など | `_dkms` |
| `case x in ((#b)(a) ##(b)) c ;; esac` | expected `)` | `_lsusb` |
| `{ { a }}`、`if [[ a ]] { { b }}`、`{ for x (a) { b }}` | expected `}` to close this | なし（ファジングで発見） |
| `print 2<->`、`print 1<-10>` | expected a word after the redirection operator | なし（手書きの構文例で発見） |
| `_a[b() { c }` | expected `]` to close this | `_rust-coreutils` |

- `case`: `core/parser/command.mbt:671` の `case_clause` と、721 行の `case_item`。パターンの括弧の中では、空白の後の `#` をコメントとして読んでいる。
- `}}`: 空白の後の `}}` を、`}` という単語と閉じ括弧として読んでいる。逆に、Zsh が構文エラーにする `{ echo a }}` を受け付ける。
- 数値 glob: `io_prefix` が、`<` から始まる数値 glob の前の数字を記述子として読んでいる。
- `tests/compatibility/differences.mjs` は、`case x; in` を「実際のスクリプトではほぼ使われない」差として許容しているが、Zsh 標準の補完関数で使われている。

<a id="bug-14"></a>

### 14. 【修正済み】Bash・Bats の format が記述子を引数に変える

| 入力 | 整形結果 | Bash での影響 |
| --- | --- | --- |
| `echo hi 3>&-2>/dev/null` | `echo hi 3>&-2 >/dev/null` | 標準出力の `hi` が消える |
| `(echo hi) <&-2>/dev/null` | `(echo hi) <&-2 >/dev/null` | `bash -n` が成功から構文エラーに変わる |

Bash は `3>&-` で記述子 3 を閉じ、続く `2>` で標準エラーを切り替える。整形後は `2` が独立し、`>` が標準出力を切り替える。

`core/parser/command.mbt:1034` は複製元が数字のときだけ隣接を特別扱いする。`-` で閉じる場合は `-2` を一語として読み、`core/format/nodes.mbt:257` が次の `>` の前に空白を入れる。Bash 系では閉じる記号を単独で読み、次の記述子を解析する必要がある。

<a id="bug-15"></a>

### 15. 【修正済み】Zsh の format が出力プロセス置換を壊す

`echo hi >>(cat)` は `hi` を出力する。整形後の `echo hi >> (cat)` は Zsh 5.9 で `number expected`、終了コード 1。どちらも構文チェックを通る。

Zsh の関数定義を表示すると元の構造は `echo hi > >(cat)`。`core/lexer/zsh.mbt:46` では `>>` を追記として先に確定し、`core/format/nodes.mbt:280` が括弧の前に空白を入れる。`>>(` の 2 文字目からプロセス置換を読めるようにする。

<a id="bug-16"></a>

### 16. 【修正済み】Zsh の check --fix が引用されたデータを変更する（SH004）

次の入力を `node packages/shfex/dist/cli.js check --fix -` に標準入力で渡す。

```zsh
#!/bin/zsh
cat <<(true)
echo '`date`'
```

最後の行が `echo '$(date)'` に変わる。実行すると修正前は `` `date` ``、修正後は `$(date)` を文字どおり出力する。unsafe-fixes は指定していない。

Zsh は `< <(true)` として読む。shfex は `core/lexer/lexer.mbt:277` と `core/parser/command.mbt:1038` で heredoc として処理し、後続行を本文として扱う。次の行を `if` だけにすると、`zsh -fn` が拒否する入力でも shfex は構文エラーを報告しない。`cd /dev/null/x` と `echo    test` を続けても SH005 が出ず、空白も整形されない。[項目 15](#bug-15) と合わせて字句解析を直し、後続行も回帰テストする。

<a id="bug-17"></a>

### 17. 【修正済み】SH013 がルート直下に展開される削除対象を見落とす

次の各行は独立した**静的解析専用**の入力。実行しないこと。

| 入力 | 確認した方言 | 展開先 |
| --- | --- | --- |
| `set --; rm -rf "$@"/*` | 全 4 方言 | `/*` |
| `dir=; rm -rf "$dir"/./*` | 全 4 方言 | `/./*` |
| `dirs=(); rm -rf "${dirs[0]}"/*` | Bash・Bats | `/*` |

いずれも診断ゼロ。`core/lint/dangerous_rm.mbt:93` が `@` と添字付きを除外し、同 148 行で `/./` を正規化していない。削除コマンドを `set --` に置き換えて確認した。Bash で各 23 引数になり、先頭は `/bin` または `/./bin`。1 行目は dash と Zsh でも同じ件数。複数引数を取る展開には単純な自動修正を出さず、まず警告対象にする。

<a id="bug-18"></a>

### 18. 【修正済み】SH005 が条件付き呼び出しでの cd 失敗を見落とす

```sh
set -e
f() { cd /dev/null/x; echo continued; }
f || :
```

全 4 方言で警告なし。Bash、dash、Zsh では移動に失敗しても `continued` が表示される。`core/lint/unchecked_cd.mbt:102` は定義位置の祖先をたどるため、呼び出し側の `||` による errexit の無効化を認識できない。関数内で後続処理がある場合、定義時の `set -e` だけでは安全性を判断できない。

## 優先度 中

<a id="bug-3"></a>

### 3. 【修正済み】Bash: `a=\⏎(1 2)` を構文エラーにする

```bash
a=\
(1 2)
```

``unexpected `(` `` になっていた。Bash では有効。`a+=\⏎(1 2)` と `declare a=\⏎(1 2)` も同じ。

- 修正: 変数名の途中、代入演算子の前後、`+=` の途中の行継続を考慮して配列代入を判定する。Zsh では `=` の直後で行を継続すると括弧内の空白も値に含まれるため、この場合は配列として扱わない。
- 宣言コマンドと整数変数への代入でも、変数名の途中の行継続を取り除き、SH016 と SH017 の誤検知と見落としを防ぐ。
- Zsh の `a=\⏎(1 2` のように、代入の値で閉じない `(` は、Zsh と同じく通常の文字として読む。値は `;`、`&`、`<`、`>` かファイルの終わりまで続く。空白や改行を加えると値が変わるため、整形では直後を原文のまま出力する。引数の `echo a(b` は実行時に失敗するため、引き続き構文エラーにする。
- 実例: `/usr/bin/byobu-ulevel`

<a id="bug-4"></a>

### 4. 【修正済み】`zsh -n` との比較が失敗している

`npm test` の `tests/compatibility/shell.test.ts` の `syntax verdicts match zsh -n` が失敗する。コミット 9015435 が `cases.mjs` に加えた次の 8 件が、`differences.mjs` の Zsh 5.10 の構文の項目にない。

```text
echo "${ a; }"
echo "${|a;}b"
echo ${ a; }b${ c; }$d
echo ${ { a; }}
echo ${ (a)}b
echo ${ a & }b
echo ${ $({ a; }); }
echo ${ `a; }b`; }
```

CI も Zsh をインストールするため、同じく失敗すると考えられる（CI の結果は未確認）。

<a id="bug-5"></a>

### 5. 【修正済み】引用符のない `${arr[@]}`、`${arr[*]}`、`$*` を報告しない

```bash
#!/bin/bash
arr=("a b" c)
rm ${arr[@]} ${arr[*]} $*
```

Bash と Bats では、上の例で単語分割が起きるが、どのルールも警告しない。POSIX sh では配列構文に対して SH010 が出る。`rm $*` だけなら、3 方言とも警告しない。

`core/lint/lint_test.mbt:70` と `196` では、SH001 が `$*` と `${a[@]}` を、SH003 が `$*` を報告しないことをテストしていた。`core/lint/unquoted.mbt:62` のコメントは `$*` を個別のルールで扱うとしていたが、SH003 が扱うのは `$@` だけだった。

- 修正: SH003 の対象に `$*`、`${arr[@]}`、`${arr[*]}` と、`${arr[@]:1}` のように演算子が付いた展開を加える。`"$*"` は 1 つの引数に結合されるため、修正候補（unsafe）では `*` を `@` に置き換えて引用する。
- `${!arr[@]}` と `${!arr[*]}` は、連想配列でなければ数値だけになるため、`declare -A arr` などの宣言が届きうる場合だけ報告する。宣言と代入が別の関数や読み込むファイルにある場合や、条件付きの宣言も含む。
- `${*:-a\ b}` のように、引用すると値も変わる展開は、報告だけして修正しない。SH001 も同様。

<a id="bug-6"></a>

### 6. 【修正済み】SH017: 展開で決まる宣言コマンドの代入を認識しない

```bash
#!/bin/bash
kw=local
f() { $kw sfile="$HOME/x"; echo "$sfile"; }
f
```

`sfile` を未定義の変数として報告していた。

- 修正: コマンド名が展開で決まる場合は、`name`、`name=value`、`name+=value`、`name[...]` の形の引数を、代入か宣言かもしれないものとして扱う。SH016 と SH017 では報告せず、SH018 では代入と断定しない。展開の外に `/` がある `"$dir/tool"` などは、宣言コマンドになりえないため対象外。
- `$kw "$name=1"` のように、変数名も展開で決まる代入があれば、どの変数に代入するかわからないため、SH016 と SH017 を報告しない。`$kw "$name"` は、`kw` に宣言コマンドなどを代入している場合だけ同じ扱いにする。
- `cmd=dd; $cmd a=1` のように、コマンド名になる変数の値がすべて静的に決まり、どれも変数に代入しないコマンドなら、引数を代入とみなさない。`$cmd export "$name"` のように最初の引数が宣言コマンドでも、`cmd` の値が空でも `command` などでもなければ同じ。値が引数、環境変数、配列、エスケープを含む `$'...'` などから決まる場合は、宣言かもしれないものとして扱う。
- コマンド名になる変数の値は、半角スペース、タブ、改行で分割する。代入しないコマンドの引数（`k=echo; $k k=1`）は、`k` の値を変えるものとはみなさない。
- `printf` と `wait` は、`-v` と `-p` の値だけを代入の対象とする。`k=printf; $k "%s" "$x=1"` の引数は代入とみなさず、`$k -v "$n" foo` では、どの変数に代入するかわからないものとして扱う。

- 実例: `/etc/profile.d/Z99-cloudinit-warnings.sh`、`/etc/profile.d/Z99-cloud-locale-test.sh`

<a id="bug-19"></a>

### 19. 【修正済み】Bash 5.3 のコマンド置換を SH002・SH007 が見落とす

Bash・Bats で `set -- ${ echo "a b"; }; echo "$#"` に SH002 が出ない。Bash の実行結果は 2。`$(echo "a b")` にすると警告が出る。`${| REPLY="a b"; }` でも分割を確認した。

`for x in ${ ls; }; do echo "$x"; done` にも SH007 が出ない。`core/lint/unquoted.mbt` と `core/lint/for_in_ls.mbt` が `BraceCommandSubstitution` を対象に含めていなかった。

- 修正: SH002 は `${ cmd; }` と `${| cmd; }` を、SH007 は `${ ls; }` を報告する。`${| ls; }` は `ls` の出力ではなく `REPLY` の値になるため、SH007 の対象外。
- Zsh 5.10 にも同じ構文があるが、公式文書によると結果を分割しないため、Zsh では報告しない。

<a id="bug-20"></a>

### 20. SH012 がパラメータ展開内の失敗を見落とす

`unset y; export x=${y:-$(false)}` は全 4 方言で警告なし。Bash、dash、Zsh で直後の終了コードは 0。`export x=$(false)` では SH012 が出る。`core/lint/masked_exit_status.mbt:32` は二重引用の内側を再帰的に調べるが、パラメータ展開の代替値を調べない。

<a id="bug-21"></a>

### 21. SH011 が最終的な標準エラーの行き先を誤る

`sh -c "echo err >&2" 2>&1 >/dev/null 2>&1` で SH011 が出る。Bash と dash では最後の複製で標準エラーも /dev/null に向かい、画面には何も出ない。`core/lint/redirect_order.mbt:3` が途中の `>` で報告して走査を終了する。Zsh は MULTIOS の挙動が異なるためこの判定から除外した。

## 優先度 低

<a id="bug-7"></a>

### 7. Zsh: `time -p` をオプションとして読む

Zsh の `time` に `-p` はなく、`time -p ls` は `-p` というコマンドの実行になる。`time -p { a }` のような、Zsh では構文エラーになる入力も受け付ける。`--` も同じ処理になっている。

- 原因: `core/parser/command.mbt:305`

<a id="bug-8"></a>

### 8. Zsh: SH021 の修正で内部エラーになる

```zsh
$x=(a|b)
```

`check --fix --unsafe-fixes` が `a fix introduced a syntax error` で失敗する。`$` を除くと `(a|b)` が配列になり、`|` を置けないため。

<a id="bug-9"></a>

### 9. Bash、POSIX sh、Bats: SH004 の修正で内部エラーになる

```bash
echo ${`b}`}
```

`check --fix` が `a fix introduced a syntax error` で失敗する。置換後の `$(` の内側の `}` で、外側の `${` が閉じると考えられる。

修正前の入力は `bash -n` が受け付ける一方、`dash -n` はバッククォートの対応が取れないとして拒否する。POSIX sh では、shfex が入力を受け付ける段階でも dash と判定が異なる。

<a id="bug-10"></a>

### 10. 【修正済み】まれな入力の整形で内部エラーになる

ファイルは書き換わらない。

| 方言 | 入力 | エラー |
| --- | --- | --- |
| POSIX sh | `a[;#]=` | formatting changed the meaning |
| POSIX sh | `a[;#[[]]]=\|` | formatting introduced a syntax error |
| Zsh | `2<-> l a` | formatting changed the meaning（2 の数値 glob と同じ原因） |
| Zsh | `${ i} ()b` | formatting introduced a syntax error |
| Zsh | `if>}()h` | formatting introduced a syntax error |

上の 5 件のうち、`if>}()h` だけは整形前から `zsh -f -n`（Zsh 5.9）で構文エラーになる。shfex はこの入力を受け付け、整形後の再解析で内部エラーになる。

<a id="bug-11"></a>

### 11. POSIX sh: `function f⏎{ a; }` の整形結果が dash で構文エラーになる

`function f { a; }` に整形される。dash では、元の入力は `function` というコマンドとブロックとして有効だが、整形後は構文エラーになる。SH010 の対象となるコードだけで起きる。

<a id="bug-12"></a>

### 12. 抑制コメントが多いと lint が 2 乗で遅くなる

`echo $a # shfex-ignore SH001` を繰り返したファイルでの、lint の時間。

| 行数 | 初回調査 | 再測定（JS バックエンド、Bash） |
| --- | --- | --- |
| 5,000 | 396 ms | 290 ms |
| 10,000 | 1,090 ms | 713 ms |
| 20,000 | 4,246 ms | 2,793 ms |

再測定では、10,000 行から 20,000 行に増やすと処理時間が約 3.92 倍になった。

- 原因: `core/suppression/suppression.mbt` の `Suppressions::covers` が、診断ごとにすべての抑制コメントを調べるためと考えられる。

<a id="bug-13"></a>

### 13. `toBash` の正規表現が改行をまたぐ

`tests/compatibility/corpus.mjs:119` の `[^ \t]` が改行にも一致する。`@test` の行の次が、字下げした `{` で始まる行だと、誤った位置で変換し、正しい入力を Bash の構文エラーと判定する。`[^ \t\n]` にすると直る。

<a id="bug-22"></a>

### 22. SH006 が引用済みの -r を見落とす

`read "-r" x; echo "$x"` に全 4 方言で SH006。unsafe-fixes では `read -r "-r" x` に重複する。Bash、dash、Zsh では元の形でバックスラッシュが保持される。`core/lint/read_without_r.mbt:3` が引用符を含む原文を調べるため。静的に確定する引数には引用を除いた値を使う。

<a id="bug-23"></a>

### 23. Zsh の SH020 が実際に実行される行を到達不能と判定する

`f(){ set -- 1 2; return "$@"; echo hi; }; f` の `echo hi` に SH020。Zsh 5.9 は `return: too many arguments` の後に `hi` を出力する。`core/lint/unreachable_command.mbt:35` はソース上の単語数で引数を数え、引用した `"$@"` が複数の引数に展開される場合を考慮しない。

<a id="bug-24"></a>

### 24. Zsh: まれな書き方の正しいスクリプトを構文エラーにする

[項目 2](#bug-2) の修正中に、手書きの構文例で見つけた。次の入力は、どれも `zsh -fn`（Zsh 5.9）が受け付ける。

| 書き方 | エラー |
| --- | --- |
| `case x in ( ) b ;; esac` | expected a pattern |
| `case x in (a⏎b) c ;; esac` | expected `` `)` `` |
| `a[b] () { c }` | unexpected `` `(` `` |
| `a[(b() { c }` | expected `` `)` `` to close this |
| `>x()h` | unexpected `` `h` `` |
| `a>x()h` | unexpected `` `(` `` |

- `( )` は空のパターンになる。空白のない `()` は Zsh でも構文エラーなので、整形で空白を除いてはならない。
- `>x()h` は名前のない関数、`a>x()h` は関数 `a` の定義に、リダイレクト `>x` が付いたものになる。
- 項目 2 の修正後、`/usr/share/zsh` の 1,359 ファイルと OSS の 4,518 スクリプトには、これらが原因のエラーはなかった。

<a id="bug-25"></a>

### 25. Zsh: リダイレクト先の誤りを構文エラーにしない

[項目 15](#bug-15) と [項目 16](#bug-16) の修正中に見つけた。次の入力は、どれも `zsh -fn`（Zsh 5.9）が構文エラーにするが、shfex は受け付ける。

| 書き方 | 内容 |
| --- | --- |
| `a > <(b)`、`a >\| <(b)`、`a < >(b)` | リダイレクトとプロセス置換の向きが逆 |
| `a >> (b; c)`、`a &>>(b; c)`、`a > (b < c)` | リダイレクト先の glob の括弧に `;`、`&`、`<` がある |

- 整形しても、書き方の意味は変わらない。
- 2 行目は引数の `echo (a;b)` と同じ緩さで、`tests/compatibility/differences.mjs` は引数の場合だけを既知の差として許容している。

## 初回調査の方法と再検証

- 実スクリプト: 延べ約 8,800 ファイル（OSS の 18 リポジトリと、`/usr/share/zsh`、`/usr/bin` など。一部重複あり）。整形と safe な修正の前後を、Bash の `declare -f` と Zsh の `functions` の出力で比較した。整形で意味が変わったのは 1 の 1 ファイルだけだった。
- 文法から生成した入力: `bash -n`、`dash -n`、`zsh -n` の判定と、整形、修正の前後の構文木を比較した。
- ランダムな入力: 約 826 万件で内部エラーを探した。
- 手書きの構文例: Bash 344 件（POSIX sh としても確認）、Zsh 384 件。
- lint: 実スクリプトの検出結果を、SH016 から SH018 と件数の少ないルールを中心に確認した。SH001、SH002、SH004、SH012 は件数が多く、一部しか見ていない。

### 初回 13 項目の再検証

コミット `8462106` で全 13 項目の現象を再現した。`npm test` では MoonBit の JS と Wasm GC で各 130 件が成功した。Vitest は 266 件成功、1 件失敗、1 件スキップで、失敗は項目 4 の 8 件の差分によるものだった。

実スクリプトは記載された実例を確認した。延べ約 8,800 ファイルの全件調査と約 826 万件のランダム入力による調査は再実施していない。CI の実行結果も未確認。

## 追加調査の検証範囲

- Node.js 24.22.2、Bash 5.3.9、Zsh 5.9、dash を使用。Bats は shfex の方言指定で確認。Bats ランナーは未導入。
- `npm run build` 成功。`npm test` は MoonBit の JS・Wasm GC が各 130 件成功。Vitest は 266 件成功、1 件失敗、1 件スキップ。失敗は[項目 4](#bug-4) の Zsh 構文比較で、差分も同じ 8 入力。
- リダイレクトと隣接語を組み合わせ、整形差のある入力のうち Bash 26,751 組、Zsh 38,804 組を関数本体に入れてシェルの再表示を比較。差分は Bash 225 組、Zsh 485 組。類似例と既報を含む。代表例は個別に実行した。dash は一括比較が途中で停止し、個別の検証だけに使用した。
- 代表入力 15 件を 4 方言それぞれで JS と Wasm に渡し、診断コード、整形結果、既定の修正結果を比較して一致を確認。14〜16 は CLI でも出力を確認した。既報全件の再検証や CI の実行は行っていない。
