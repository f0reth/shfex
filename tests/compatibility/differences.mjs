// 意図した判定の差と、その理由。ここにない差はテストの失敗になる。
//
// 次の差は件数が多いため、ここには含めず `shell.test.ts` で一律に扱う。
// - dash が構文エラーにする Bash 固有構文は、POSIX sh モードでは SH010 の対象として記録する（17章）。

/**
 * `optional` は、シェルのバージョンによって差がない場合もあるもの。
 * @type {{ shells: ("bash" | "dash")[], reason: string, optional?: boolean, cases: string[] }[]}
 */
export const differences = [
  {
    shells: ["bash"],
    reason: "heredoc の本文の展開は、Bash では実行時まで検査されない。実行すれば必ず失敗するため、構文エラーとして報告する。",
    cases: [
      "echo $(cat <<EOF)\nbody $( \nEOF\necho",
      "cat <<EOF\n$(foo\nEOF\n",
      "cat <<EOF\n`a\nEOF\n",
      "cat <<EOF\n${a\nEOF\n",
      "cat <<EOF\n$(if)\nEOF\n",
      "cat <<EOF\n$((1+)\nEOF\n",
      "cat <<A\n\"${a:-\"}\"\nA\n",
      "cat <<A\n${a:-\"b}\nA\n",
      "cat <<A\n${a:-it's}\nA\n",
      "cat <<A\n${a#it's}\nA\n",
    ],
  },
  {
    shells: ["bash"],
    reason: "バッククォートの内側は、Bash では実行時まで検査されない。実行すれば必ず失敗するため、構文エラーとして報告する。",
    cases: [
      "echo `;`",
      "echo `if`",
    ],
  },
  {
    shells: ["bash", "dash"],
    reason: "予約語や演算子の途中の行継続は、実際のスクリプトではほぼ使われないため対応しない。",
    cases: [
      "i\\\nf a; then b; fi",
      "echo a &\\\n& b",
    ],
  },
  {
    shells: ["dash"],
    reason: "POSIX sh では `[[` も通常のコマンド名だが、Bash の条件式として解析し、式の誤りを構文エラーにする（17章）。",
    cases: [
      "[[ a b ]]",
      "[[ a == b c ]]",
      "[[ ]]",
      "[[ -z a -a b ]]",
      "[[ -f a b ]]",
      "[[ a -foo b ]]",
      "[[ -f ]]",
      "[[ a\n == b ]]",
      "[[ a\n ]]",
      "[[ a ==\n b ]]",
      "[[ a =~ b c ]]",
      "[[ a =~ a&b ]]",
      "[[ a =~ a;b ]]",
      "[[ a =~ a<b ]]",
      "[[ a =~ #x ]]",
      "[[ a >= b ]]",
      "[[ a ; b ]]",
      "[[ a | b ]]",
      "[[ a -a b ]]",
      "[[ a]]",
      "[[ -f && a ]]",
      "[[ -f == b ]]",
      "[[ a \"==\" b ]]",
      "[[ \"-f\" a ]]",
      "[[ a $op b ]]",
      "[[ a == ]] ]]",
      "[[ a && ]]",
      "[[ && a ]]",
      "[[ ]] ]]",
      "[[ -t 1>2 ]]",
      "[[ -n ]]",
      "[[ a =~ b|| c ]]",
      "[[ a =~ \n b ]]",
      "[[ a b=c ]]",
      "[[ a ]] ]]",
      "[[ -y b ]]",
      "[[ $x =~ ^abc\\\n def$ ]]",
      "[[ $x =~ a\\\n]]",
    ],
  },
  {
    shells: ["dash"],
    reason: "POSIX sh では `function`、`select`、`coproc` も通常のコマンド名だが、Bash の構文として解析する（17章）。",
    cases: [
      "function f echo",
      "coproc",
      "select() { a; }",
      "function f; { a; }",
      "function",
    ],
  },
  {
    shells: ["dash"],
    reason: "`))` で閉じない `$((` は、コマンド置換として読み直す（4章）。",
    cases: [
      "echo $((echo a); (echo b))",
      "echo $((1 + 2) )",
    ],
  },
  {
    shells: ["dash"],
    reason: "算術式の中の引用符は、Bash と同じく対応を取る。",
    cases: [
      "echo $(( \" )) \" ))",
      "echo $(( 'a )) ' ))",
    ],
  },
  {
    shells: ["dash"],
    reason: "dash は関数の本体に単純コマンドを認めるが、POSIX の文法は複合コマンドだけを認める。",
    cases: [
      "f() echo",
      "a() b() { c; }",
    ],
  },
  {
    shells: ["dash"],
    reason: "dash は改行の後の `;` を認めるが、POSIX の文法は認めない。",
    cases: [
      "for x\n;do c; done",
    ],
  },
  {
    shells: ["bash"],
    reason: "extglob の有無は静的に決まらないため、`+()` のような空の括弧は関数定義とみなす。",
    cases: ["f+() { a; }"],
  },
  {
    shells: ["dash"],
    reason: "heredoc の終端は、POSIX の規定どおり行継続を取り除いて探す。dash は取り除かずに探す。",
    cases: [
      "cat <<EOF\nEO\\\nF\nif",
      "cat <<EOF\nEOF\\\n\nif",
      "cat <<-EOF\n\t\\\n\tEOF\nif",
    ],
  },
  {
    shells: ["dash"],
    reason: "dash 0.5.12 は、POSIX.1-2024 の `$'...'` と、heredoc の終端に書いた展開に対応していない。",
    optional: true,
    cases: [
      "echo $'a\\'b'",
      "cat <<$(x)\na\n$(x)\n",
      "cat <<$'EOF'\nbody\nEOF\nif",
      "cat <<$'\\x45OF'\nEOF\nfi",
    ],
  },
];
