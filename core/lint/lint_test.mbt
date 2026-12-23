///|
/// `該当箇所` または `該当箇所 => 修正後のソース`（safe でなければ `?>`）。
fn check(
  code : String,
  source : String,
  dialect~ : @syntax.Dialect = Bash,
) -> Array[String] {
  let parsed = @parser.parse(source, dialect)
  @lint.lint(source, parsed, dialect, enabled => enabled == code).map(diagnostic => {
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
    } {
    assert_eq(check("SH001", source), expected)
  }
  for
    source in [
      "rm \"$a\" \"${b}\"", "git ${a:+-C \"$a\"} b", "a=$b", "export a=$b", "[[ $a == $b ]]",
      "case $a in $b) ;; esac", "echo $? $# $$ $! $- $@ $* ${#a} ${a[@]}", "echo $((a + $b))",
      "$CC x", "for x in $a; do b; done", "cat <<A\n$a\nA", "echo '$a' \\$a # $a",
      "cat <<<$a", "echo `echo \\$? \\$@ \\${#}`", "cat <<$a\n$a\n",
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
      "echo `a": ["`a"],
      // 構文エラーがあり、置換後に外側の構造が変わりうる。
      "echo `a )`": ["`a )`"],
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
