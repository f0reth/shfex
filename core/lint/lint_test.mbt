///|
/// `code` のルールの結果。`該当箇所` または `該当箇所 => 修正後のソース`（safe でなければ `?>`）。
fn check(
  code : String,
  source : String,
  dialect~ : @syntax.Dialect = Bash,
) -> Array[String] {
  let diagnostics = @lint.lint(source, @parser.parse(source, dialect), {
    dialect,
    is_dialect_known: true,
    // 無効なルールへの抑制は、未使用として報告されない。
    is_enabled: enabled => enabled == code || code == "unused-suppression",
  })
  diagnostics
  .filter(diagnostic => diagnostic.code == code)
  .map(diagnostic => {
    let text = source[diagnostic.start:diagnostic.end].to_owned()
    match diagnostic.fixes {
      [] => text
      [fix, ..] => {
        let output = StringBuilder()
        let mut offset = 0
        for edit in fix.edits {
          output.write_view(source[offset:edit.start])
          output.write_string(edit.text)
          offset = edit.end
        }
        output.write_view(source[offset:])
        "\{text} \{if fix.safe { "=>" } else { "?>" }} \{output}"
      }
    }
  })
}

///|
test "SH001 unquoted-variable" {
  for
    source, expected in {
      "rm $a": ["$a ?> rm \"$a\""],
      "rm x$1/${b}": ["$1 ?> rm x\"$1\"/${b}", "${b} ?> rm x$1/\"${b}\""],
      "a=($b)": ["$b ?> a=(\"$b\")"],
      "echo \"$(rm $a)\"": ["$a ?> echo \"$(rm \"$a\")\""],
      "rm ${a:-'b'}": ["${a:-'b'}"],
      "[ $a = b ]": ["$a ?> [ \"$a\" = b ]"],
      "[ $a -eq 1 -a $b = c ]": ["$b ?> [ $a -eq 1 -a \"$b\" = c ]"],
    } {
    assert_eq(check("SH001", source), expected)
  }
  for
    source in [
      "rm \"$a\" \"${b}\"", "git ${a:+-C \"$a\"} b", "a=$b", "export a=$b", "[[ $a == $b ]]",
      "case $a in $b) ;; esac", "echo $? $# $$ $! $- $@ $* ${#a} ${a[@]}", "echo $((a + $b))",
      "$CC x", "for x in $a; do b; done", "cat <<A\n$a\nA", "echo '$a' \\$a # $a",
      "[ $a -ge 1 ]", "test 1 -eq ${a}", "exit $a", "return $a", "shift $a", "cat <<<$a",
      "echo `echo \\$? \\$@ \\${#}`", "cat <<$a\n$a\n",
    ] {
    assert_eq(check("SH001", source), [], msg=source)
  }
}

///|
test "SH004 legacy-backtick" {
  for
    source, expected in {
      "echo `a b`": ["`a b` => echo $(a b)"],
      "echo \"x`a \"$b\"`y\"": ["`a \"$b\"` => echo \"x$(a \"$b\")y\""],
      "a=``": ["`` => a=$()"],
      // 直前の `$` と結合する。
      "printf '%s\\n' \"$`printf x`\"": ["`printf x`"],
      "echo $\\\n`printf x`": ["`printf x`"],
      "echo $\\\r\n\\\n`printf x`": ["`printf x`"],
      "echo a\\\n`b`": ["`b` => echo a\\\n$(b)"],
      "echo `a \\$b`": ["`a \\$b`"],
      "echo `a # b`": ["`a # b`"],
      "echo `(a)`": ["`(a)`"],
      "echo `cat <<A\nA\n`": ["`cat <<A\nA\n`"],
      // 構文エラーと重なる範囲は報告しない。
      "echo `a": [],
      "echo `a )`": [],
    } {
    assert_eq(check("SH004", source), expected, msg=source)
  }
  for
    source in [
      "echo $(a)", "echo '`a`' \\`a\\`", "echo a # `b`", "cat <<`a b`\n`a b`\n",
    ] {
    assert_eq(check("SH004", source), [], msg=source)
  }
  // 入れ子では、外側にエスケープが残るため両方とも置換しない。
  assert_eq(check("SH004", "`a \\`b\\``"), ["`a \\`b\\``", "\\`b\\`"])
}

///|
test "SH009 posix-test-equality" {
  assert_eq(check("SH009", "[ \"$a\" == b ]", dialect=Posix), [
    "== => [ \"$a\" = b ]",
  ])
  assert_eq(check("SH009", "[ ! a == b ]", dialect=Posix), ["== => [ ! a = b ]"])
  // 引数が 3 つなら、先頭の `!` は否定ではなく左辺になる。
  assert_eq(check("SH009", "[ ! == b ]", dialect=Posix), ["== => [ ! = b ]"])
  assert_eq(check("SH009", "[ ! == == b ]", dialect=Posix), [
    "== => [ ! == = b ]",
  ])
  // 複合式では、演算子と比較対象の文字列を確実には区別できない。
  for
    source in [
      "[ a = b -o \"$c\" == d ]", "[ \\( a == b \\) ]", "[ a == b -a c ]",
    ] {
    assert_eq(check("SH009", source, dialect=Posix), ["=="], msg=source)
  }
  for
    source in [
      "[ a = b ]", "[ \"$a\" = == ]", "[ == = a ]", "[ -n == ]", "echo a == b", "[ a \"==\" b ]",
      "[ \"$s\" \"=\" == -o a = b ]", "[ a == ]", "[ ! == = == ]", "[ a = b -a ! == = == ]",
    ] {
    assert_eq(check("SH009", source, dialect=Posix), [], msg=source)
  }
  assert_eq(check("SH009", "[ a == b ]"), [])
}

///|
test "heredoc bodies and commands around the delimiter are still checked" {
  assert_eq(check("SH004", "cat <<A `b`\n`c`\nA\n").length(), 2)
  assert_eq(check("SH001", "cat <<A\n$(rm $a)\nA\n").length(), 1)
  assert_eq(check("SH001", "echo `rm \\$a`").length(), 1)
}

///|
/// `code` のルールが何も報告しないことを確認する。
fn check_none(
  code : String,
  sources : Array[String],
  dialect~ : @syntax.Dialect = Bash,
) -> Unit raise {
  for source in sources {
    assert_eq(check(code, source, dialect~), [], msg=source)
  }
}

///|
fn check_all(
  code : String,
  cases : Map[String, Array[String]],
  dialect~ : @syntax.Dialect = Bash,
) -> Unit raise {
  for source, expected in cases {
    assert_eq(check(code, source, dialect~), expected, msg=source)
  }
}

///|
test "SH002 unquoted-command-substitution" {
  check_all("SH002", {
    "rm $(a b)": ["$(a b) ?> rm \"$(a b)\""],
    "rm x$(a)": ["$(a) ?> rm x\"$(a)\""],
    "a=($(b))": ["$(b) ?> a=(\"$(b)\")"],
  })
  check_none("SH002", [
    "rm \"$(a)\"", "a=$(b)", "export a=$(b)", "[[ $(a) == b ]]", "for x in $(a); do b; done",
    "$(a) b", "[ $(a) -gt 1 ]", "exit $(a)", "echo '$(a)' # $(b)", "a <<A\n$(b)\nA",
  ])
}

///|
test "SH003 unquoted-arguments" {
  check_all("SH003", {
    "a $@": ["$@ ?> a \"$@\""],
    "a ${@}": ["${@} ?> a \"${@}\""],
    "a ${@:2}": ["${@:2} ?> a \"${@:2}\""],
    "for x in $@; do a; done": ["$@ ?> for x in \"$@\"; do a; done"],
    "$@": ["$@ ?> \"$@\""],
    "a=($@)": ["$@ ?> a=(\"$@\")"],
  })
  check_none("SH003", [
    "a \"$@\"", "a ${1+\"$@\"}", "a $* ${#@}", "a='$@'", "[[ $@ ]]", "b=$@", "a ${@:+\"$@\"}",
  ])
}

///|
test "SH005 unchecked-cd" {
  check_all("SH005", {
    "cd a\nb": ["cd a ?> cd a || exit\nb"],
    "f() { cd a; b; }": ["cd a ?> f() { cd a || return; b; }"],
    "f() { (cd a; b); }": ["cd a ?> f() { (cd a || exit; b); }"],
    "if a; then cd b; fi\nc": ["cd b ?> if a; then cd b || exit; fi\nc"],
    "for x in a; do cd b; done": ["cd b ?> for x in a; do cd b || exit; done"],
    "if cd a; b; then c; fi": ["cd a ?> if cd a || exit; b; then c; fi"],
    // `a` の失敗でも終了してしまう。
    "a && cd b\nc": ["cd b"],
    // errexit が有効だと判断できない。
    "f() { set -e; }\ncd a\nb": ["cd a ?> f() { set -e; }\ncd a || exit\nb"],
    "cd a\nset -e": ["cd a ?> cd a || exit\nset -e"],
    "set -e\nset +e\ncd a\nb": ["cd a ?> set -e\nset +e\ncd a || exit\nb"],
    "set -- -e\ncd a\nb": ["cd a ?> set -- -e\ncd a || exit\nb"],
    // Bash のコマンド置換は errexit を引き継がない。
    "set -e\nx=$(cd a; b)": ["cd a ?> set -e\nx=$(cd a || exit; b)"],
    "set -e\nx=\"`cd a; b`\"": ["cd a ?> set -e\nx=\"`cd a || exit; b`\""],
    "x=$(set -e; y=$(cd a; b))": ["cd a ?> x=$(set -e; y=$(cd a || exit; b))"],
    // 終了ステータスを使うコマンドの内側では、errexit の効果がない。
    "set -e\nif cd a; b; then c; fi": [
      "cd a ?> set -e\nif cd a || exit; b; then c; fi",
    ],
    "set -e\nwhile cd a; b; do c; done": [
      "cd a ?> set -e\nwhile cd a || exit; b; do c; done",
    ],
    "set -e\n(cd a; b) || c": ["cd a ?> set -e\n(cd a || exit; b) || c"],
    "set -e\n! { cd a; b; }": ["cd a ?> set -e\n! { cd a || exit; b; }"],
    "if x=$(set -e; cd a; b); then c; fi": [
      "cd a ?> if x=$(set -e; cd a || exit; b); then c; fi",
    ],
  })
  check_none("SH005", [
    "cd a || exit\nb", "cd a && b\nc", "if cd a; then b; fi", "while ! cd a; do b; done",
    "cd a", "f() { cd a; }\nb", "x=$(cd a)\nb", "(cd a) && b", "{ cd a; } || b\nc",
    "cd a | b\nc", "cd a & b", "cd /\nb", "set -e\ncd a\nb", "set -euo pipefail\ncd a\nb",
    "set -o errexit\ncd a\nb", "#!/bin/sh -e\ncd a\nb", "#!/usr/bin/env -S bash -eu\ncd a\nb",
    "echo cd a\nb", "set -e\n(cd a; b)\nc", "set -e\na && { cd b; c; }", "set -e\nif a; then cd b; c; fi",
    "set -e\nwhile a; do cd b; c; done", "x=$(set -e; cd a; b)", "set -e\nshopt -s inherit_errexit\nx=$(cd a; b)",
  ])
  assert_eq(check("SH005", "set -e\nx=$(cd a; b)", dialect=Posix), [])
}

///|
test "SH006 read-without-r" {
  check_all("SH006", {
    "read a": ["read ?> read -r a"],
    "while IFS= read a; do b; done": [
      "read ?> while IFS= read -r a; do b; done",
    ],
    "read -p -r a": ["read ?> read -r -p -r a"],
    "read -pr a": ["read ?> read -r -pr a"],
    "read -- -r": ["read ?> read -r -- -r"],
  })
  check_none("SH006", [
    "read -r a", "read -er a", "read -p x -r a", "read -t 1 -n1 -r a", "read $opts a",
    "echo read a",
  ])
}

///|
test "SH007 for-in-ls" {
  check_all("SH007", {
    "for x in $(ls *.c); do a; done": ["$(ls *.c)"],
    "for x in a `ls`; do a; done": ["`ls`"],
    "for x in $(ls | grep a); do a; done": ["$(ls | grep a)"],
  })
  check_none("SH007", [
    "for x in *.c; do a; done", "for x in $(a ls); do a; done", "for x; do ls; done",
    "a $(ls)",
  ])
}

///|
test "SH008 test-missing-spaces" {
  check_all("SH008", {
    "[ $a=b ]": ["$a=b"],
    "[ \"$a\"==\"b\" ]": ["\"$a\"==\"b\""],
    "[ ! $a!=b ]": ["$a!=b"],
    "test a=b": ["a=b"],
    "[ $a= b ]": ["$a= b"],
    "[ $a =b ]": ["$a =b"],
    "[[ $a=b && c ]]": ["$a=b"],
  })
  // `a='! '` なら `[ ! =b ]` となり偽になるため、常に真とは断定しない。
  let source = "[ $a=b ]"
  let diagnostics = @lint.lint(source, @parser.parse(source, Bash), {
    dialect: Bash,
    is_dialect_known: true,
    is_enabled: code => code == "SH008",
  })
  assert_eq(diagnostics.map(diagnostic => diagnostic.message), [
    "this may be a comparison without spaces around the operator",
  ])
  check_none("SH008", [
    "[ $a = b ]", "[ -n a=b ]", "[ \"a=b\" ]", "[ $a ]", "[[ $a == b=c ]]", "[[ -n a=b ]]",
    "a $b=c", "[ -z = ]", "[ a = b=c ]",
  ])
}

///|
test "SH010 posix-bashism" {
  check_all(
    "SH010",
    {
      "[[ a ]]": ["[[ a ]]"],
      "a=(b); c+=d": ["a=(b)", "c+=d"],
      "echo ${a//b/c} <<<d": ["${a//b/c}", "<<<d"],
      "echo &>f": ["&>"],
      // 未完成の構文は構文エラーとする。
      "a=(one two": [],
    },
    dialect=Posix,
  )
  check_none(
    "SH010",
    ["a=$'b'", "local a", "source a", "case a in b) ;& c) ;; esac", "a >&1 >b"],
    dialect=Posix,
  )
  check_none("SH010", ["[[ a ]]", "a=(b)"])
}

///|
test "SH011 redirect-order" {
  check_all("SH011", {
    "a 2>&1 >b": ["2>&1 >b"],
    "a 2>&1 1>>b": ["2>&1 1>>b"],
    "{ a; } 2>&1 >b": ["2>&1 >b"],
    "a | b 2>&1 >c": ["2>&1 >c"],
  })
  check_none("SH011", [
    "a >b 2>&1", "a 2>&1", "a 2>&1 >b | c", "{ a 2>&1 >b; } | c", "x=$(a 2>&1 >b)",
    "a 3>&1 >b", "a 2>&1 3>b", "a 2>&1 <b",
  ])
}

///|
test "SH012 masked-exit-status" {
  check_all("SH012", {
    "local x=$(a)": ["x=$(a)"],
    "export x=\"b$(a)\" y=`c` z": ["x=\"b$(a)\"", "y=`c`"],
    "declare -r x=$(a)": ["x=$(a)"],
  })
  check_none("SH012", [
    "x=$(a)", "local x=$a", "local x; x=$(a)", "export x='$(a)'", "a x=$(b)",
  ])
}

///|
test "SH013 dangerous-rm" {
  check_all("SH013", {
    "rm -r \"$a/\"*": ["\"$a/\"* ?> rm -r \"${a:?}/\"*"],
    "rm -fR $a/": ["$a/ ?> rm -fR ${a:?}/"],
    "rm --recursive ${a}/*": ["${a}/* ?> rm --recursive ${a:?}/*"],
    "rm -rf -- \"$1/usr\"": ["\"$1/usr\" ?> rm -rf -- \"${1:?}/usr\""],
    "rm -r $a$b/*": ["$a$b/*"],
    "rm -r ${a%/}/*": ["${a%/}/*"],
    // 代替値も空になりうる。
    "rm -r \"${a:-}/\"*": ["\"${a:-}/\"*"],
    "rm -r \"${a-}/\"*": ["\"${a-}/\"*"],
    "rm -r ${a:=\"\"}/": ["${a:=\"\"}/"],
    "rm -r ${a:-''}/": ["${a:-''}/"],
    "rm -r ${a:-$b}/": ["${a:-$b}/"],
    // 空の値が設定されていれば、代替値は使われない。
    "rm -r ${a-b}/": ["${a-b}/"],
    "rm -r ${a?}/": ["${a?}/"],
  })
  check_none("SH013", [
    "rm \"$a/\"*", "rm -r \"$a\"", "rm -r \"$a/b\"", "rm -r \"${a:?}/\"*", "rm -r \"${a:-b}/\"*",
    "rm -r ${a:-b$c}/", "rm -r ${a:=\"b\"}/", "rm -r ${a:-$HOME}/", "rm -r x$a/*",
    "rm -r \"$HOME/\"*", "rm -r \"$a/*\"", "rm -- -r $a/", "echo rm -r $a/",
  ])
}

///|
test "SH014 crlf-line-ending" {
  check_all("SH014", {
    "a\r\nb 'c\r\nd'\r\n": ["\r\n ?> a\nb 'c\nd'\n"],
    // 単独の CR は除かない。
    "a\r\r\nb": ["\r\n"],
    // 抑制されていない CRLF だけを報告し、変換する。
    "# shfex-ignore SH014\r\na\r\nb\r\n": [
      "\r\n ?> # shfex-ignore SH014\na\r\nb\n",
    ],
    "# shfex-ignore-file SH014\r\na\r\n": [],
  })
  check_none("SH014", ["a\nb\n", "a\rb\n", "a\r"])
}

///|
test "SH015 missing-shebang" {
  let count = (source, is_dialect_known) => {
    @lint.lint(source, @parser.parse(source, Bash), {
      dialect: Bash,
      is_dialect_known,
      is_enabled: code => code == "SH015",
    }).length()
  }
  assert_eq(count("a", false), 1)
  assert_eq(count("a", true), 0)
  assert_eq(count("# a\n", false), 0)
}

///|
/// すべてのルールの結果を `行:コード` で表す。
fn codes(source : String, ignore~ : String = "") -> String {
  let diagnostics = @lint.lint(source, @parser.parse(source, Bash), {
    dialect: Bash,
    is_dialect_known: true,
    is_enabled: code => code != ignore,
  })
  let index = @syntax.LineIndex::new(source)
  diagnostics
  .map(diagnostic => {
    "\{index.position(diagnostic.start).0 + 1}:\{diagnostic.code}"
  })
  .join(" ")
}

///|
test "nothing is reported after the first syntax error except for syntax errors" {
  assert_eq(codes("rm $a\n)\nrm $b"), "1:SH001 2:syntax-error")
  assert_eq(codes("if a\nrm $b"), "1:syntax-error")
  // 上限を超える構文エラーは省く。
  assert_eq(codes(")\n".repeat(100)).split(" ").count(), 20)
}

///|
test "suppressions" {
  for
    source, expected in {
      // 直後のコマンド全体。
      "# shfex-ignore SH001: 理由\nrm $a\nrm $b": "3:SH001",
      "# shfex-ignore SH001\nif a; then\nrm $b\nfi && rm $c; rm $d": "4:SH001",
      "# shfex-ignore SH001, SH002\nrm $a $(b)": "",
      "# shfex-ignore lint\nrm $a $(b)": "",
      "# shfex-ignore SH004\n# shfex-ignore SH001\nrm $a `b`": "",
      "# shfex-ignore SH002\ncat <<A\n$(rm $(b))\nA": "",
      "a &&\n# shfex-ignore SH001\nrm $b && rm $c": "3:SH001",
      // heredoc の本文は含み、同じ行の別のコマンドは含まない。
      "# shfex-ignore SH001\ncat $a <<A; rm $x\na\nA": "2:SH001",
      "# shfex-ignore SH002\ncat <<A; b\n$(rm $(b))\nA": "",
      // 行末のコメント。行継続でつないだ行も含む。
      "rm $a # shfex-ignore SH001\nrm $b": "2:SH001",
      "rm $a \\\n$b # shfex-ignore SH001": "",
      // 開始と終了。
      "# shfex-ignore-start SH001\nrm $a\nrm $b\n# shfex-ignore-end SH001\nrm $c": "5:SH001",
      // ファイル全体。
      "#!/bin/bash\n# shfex-ignore-file SH001\nrm $a\nrm $b": "",
    } {
    assert_eq(codes(source), expected, msg=source)
  }
}

///|
test "invalid suppressions" {
  for
    source, expected in {
      "# shfex-ignore\na": "1:invalid-suppression",
      "# shfex-ignore : a\na": "1:invalid-suppression",
      "# shfex-ignore SH999\na": "1:invalid-suppression",
      "# shfex-ignore SH001 SH002\na": "1:invalid-suppression",
      "# shfex-ignore-next SH001\nrm $a": "1:invalid-suppression 2:SH001",
      // コマンドが続かない位置。
      "a\n# shfex-ignore SH001": "2:invalid-suppression",
      "if a; then\nb\n# shfex-ignore SH001\nelse\nc\nfi": "3:invalid-suppression",
      "case a in\n# shfex-ignore SH001\nb) ;;\nesac": "2:invalid-suppression",
      "a # shfex-ignore format": "1:invalid-suppression",
      "a\n# shfex-ignore-file SH001": "2:invalid-suppression",
      "a # shfex-ignore-start SH001\n# shfex-ignore-end SH001": "1:invalid-suppression 2:invalid-suppression",
      // 対応する終了がない、対象が異なる、ブロックが異なる。
      "# shfex-ignore-start SH001\na": "1:invalid-suppression",
      "# shfex-ignore-start SH001\n# shfex-ignore-end SH002": "1:invalid-suppression 2:invalid-suppression",
      "# shfex-ignore-start SH001\n{\n# shfex-ignore-end SH001\na; }": "1:invalid-suppression 3:invalid-suppression",
      // これらの診断は抑制できない。
      "# shfex-ignore-file lint\n# shfex-ignore x\nrm $a": "2:invalid-suppression",
      "echo \"# shfex-ignore\"": "",
    } {
    assert_eq(codes(source), expected, msg=source)
  }
}

///|
test "unused suppressions" {
  check_all("unused-suppression", {
    "# shfex-ignore SH001\na": ["# shfex-ignore SH001 => a"],
    "a # shfex-ignore SH001\n": ["# shfex-ignore SH001 => a\n"],
    "{\n  # shfex-ignore lint\n  a\n}": ["# shfex-ignore lint => {\n  a\n}"],
    // エスケープした空白は残す。
    "a\\  # shfex-ignore SH001\nb": ["# shfex-ignore SH001 => a\\ \nb"],
    "a\\\\  # shfex-ignore SH001\nb": ["# shfex-ignore SH001 => a\\\\\nb"],
    // `#!` がファイルの先頭に移ると、shebang になる。
    "# shfex-ignore-file SH001\n#!/bin/sh\na": ["# shfex-ignore-file SH001"],
    "# shfex-ignore-start SH001\n# shfex-ignore-end SH001\n#!/bin/sh\na": [
      "# shfex-ignore-start SH001",
    ],
    // CR が `a` の一部になりうる。
    "a # shfex-ignore SH001\r\n": ["# shfex-ignore SH001 ?> a\r\n"],
    "# shfex-ignore-start SH001\na\n# shfex-ignore-end SH001\nb": [
      "# shfex-ignore-start SH001 => a\nb",
    ],
  })
  // 一部の対象だけが使われていない。
  let source = "# shfex-ignore SH002, SH001 , SH004: 理由\nrm $a"
  let diagnostics = @lint.lint(source, @parser.parse(source, Bash), {
    dialect: Bash,
    is_dialect_known: true,
    is_enabled: _ => true,
  })
  assert_eq(diagnostics.map(diagnostic => diagnostic.message), [
    "nothing is suppressed for `SH002`, `SH004`",
  ])
  guard diagnostics[0].fixes[0].edits is [edit] else { fail("one edit") }
  assert_eq(
    "\{source[:edit.start]}\{edit.text}\{source[edit.end:]}",
    "# shfex-ignore SH001: 理由\nrm $a",
  )
  // 無効なルール、`format`、構文エラーのあるファイルでは報告しない。
  assert_eq(codes("# shfex-ignore SH001\na", ignore="SH001"), "")
  assert_eq(codes("# shfex-ignore format\na"), "")
  assert_eq(codes("# shfex-ignore SH001\na\n)"), "3:syntax-error")
}
