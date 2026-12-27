///|
fn run(
  source : String,
  is_enabled : (String) -> Bool,
  dialect~ : @syntax.Dialect = Bash,
  is_dialect_known~ : Bool = true,
  filename? : String,
  sources~ : Map[String, String?] = Map([]),
) -> @lint.Report {
  @lint.lint(source, @parser.parse(source, dialect), {
    dialect,
    is_dialect_known,
    is_enabled,
    filename,
    sources,
  })
}

///|
/// `code` のルールの結果。`該当箇所` または `該当箇所 => 修正後のソース`（safe でなければ `?>`）。
fn check(
  code : String,
  source : String,
  dialect~ : @syntax.Dialect = Bash,
) -> Array[String] {
  // 無効なルールへの抑制は、未使用として報告されない。
  let diagnostics = run(
      source,
      enabled => enabled == code || code == "unused-suppression",
      dialect~,
    ).diagnostics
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
      // 引用すると、`\` が残り、`~` が展開されなくなる。
      "rm ${a:-b\\ c}": ["${a:-b\\ c}"],
      "rm ${a-~/b}": ["${a-~/b}"],
      "rm ${a:-\"b\\ c\"}": ["${a:-\"b\\ c\"}"],
      "rm ${a:-${b:-c\\ d}}": ["${a:-${b:-c\\ d}}"],
      "rm ${a:-<(b)}": ["${a:-<(b)}"],
      "rm ${a:->(b)}": ["${a:->(b)}"],
      "rm ${a:-<\\\n(b)}": ["${a:-<\\\n(b)}"],
      "rm ${a:-${b:-<(c)}}": ["${a:-${b:-<(c)}}"],
      "rm ${a:-\"<(b)\"}": ["${a:-\"<(b)\"} ?> rm \"${a:-\"<(b)\"}\""],
      "rm ${a:-<(echo })}": ["${a:-<(echo })}"],
      "rm ${a:-<(b $c)}": ["${a:-<(b $c)}", "$c ?> rm ${a:-<(b \"$c\")}"],
      // 引用符の内側の代替値では、`<(` は実行されない。
      "rm \"${a:-<(b $c)}\"": [],
      "rm \"${a:=<(b $c)}\"": [],
      "rm \"${a:+<(b $c)}\"": [],
      "rm \"${a:?<(b $c)}\"": ["$c ?> rm \"${a:?<(b \"$c\")}\""],
      "rm \"${a?<(b $c)}\"": ["$c ?> rm \"${a?<(b \"$c\")}\""],
      // 部分文字列の位置と長さは算術式なので、`<(` は比較になる。
      "rm \"${a:1<(2 + $b)}\" \"${a:0:1>(2 + $b)}\"": [],
      "rm ${a:1<(2 + $b)}": ["${a:1<(2 + $b)} ?> rm \"${a:1<(2 + $b)}\""],
      "rm \"${a/x/<(b $c)}\"": ["$c ?> rm \"${a/x/<(b \"$c\")}\""],
      // 名前と演算子の途中の行継続。
      "rm ${a:\\\n-b\\ c}": ["${a:\\\n-b\\ c}"],
      "rm ${1\\\n2:-<(:)}": ["${1\\\n2:-<(:)}"],
      "rm ${1\\\n2}": ["${1\\\n2} ?> rm \"${1\\\n2}\""],
      // 引用すると、複数の引数が結合される。
      "rm ${a:-\"b c\" \"d e\"}": ["${a:-\"b c\" \"d e\"}"],
      "rm ${a:-\"b c\"\n$d}": ["${a:-\"b c\"\n$d}"],
      "rm ${a:-${b:-\"c d\" e}}": ["${a:-${b:-\"c d\" e}}"],
      "rm ${a:-\"b c\"}": ["${a:-\"b c\"} ?> rm \"${a:-\"b c\"}\""],
      // 既定値の中の `*` は、引用すると 1 つの引数に結合される。
      "rm ${a:-$*}": ["${a:-$*} ?> rm \"${a:-$@}\""],
      "rm ${a-${b[*]}}": ["${a-${b[*]}} ?> rm \"${a-${b[@]}}\""],
      "rm ${a:=$*}": ["${a:=$*} ?> rm \"${a:=$*}\""],
      "rm ${a:--v $@}": ["${a:--v $@}"],
      "rm ${!a*}": ["${!a*} ?> rm \"${!a@}\""],
      "rm ${a:-b c}": ["${a:-b c} ?> rm \"${a:-b c}\""],
      "rm ${a\\\nb}": ["${a\\\nb} ?> rm \"${a\\\nb}\""],
      "rm $a\\\nb": ["$a\\\nb ?> rm \"$a\\\nb\""],
      "rm ${a\\\n:-b\\ c}": ["${a\\\n:-b\\ c}"],
      "rm ${a:-b\\$c}": ["${a:-b\\$c} ?> rm \"${a:-b\\$c}\""],
      // 名前の前の行継続。
      "rm $\\\na": ["$\\\na ?> rm \"$\\\na\""],
      "rm $\\\n{a}": ["$\\\n{a} ?> rm \"$\\\n{a}\""],
      "rm ${\\\na}": ["${\\\na} ?> rm \"${\\\na}\""],
      "rm ${a:+$@} ${a:+${b:+$@}}": [],
      "rm $\\\n(b $a)": ["$a ?> rm $\\\n(b \"$a\")"],
      "rm ${\\\n#a} ${#\\\na} $\\\n? \"$\\\n{a}\"": [],
      "rm ${a%\\ b}": ["${a%\\ b} ?> rm \"${a%\\ b}\""],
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
  check_all(
    "SH001",
    {
      "rm ${1\\\n2:-<(:)}": ["${1\\\n2:-<(:)}"],
      "rm ${a:-\"b c\" \"d e\"}": ["${a:-\"b c\" \"d e\"}"],
      "rm \"${a:?<(b $c)}\"": ["$c ?> rm \"${a:?<(b \"$c\")}\""],
    },
    dialect=Bats,
  )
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
      // `${ ...; }` の内側では、`$(a; }b)` は構文エラーになる。
      "echo ${ `a; }b`; }": ["`a; }b`"],
      "echo ${ `{ a; }`; }": ["`{ a; }` => echo ${ $({ a; }); }"],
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
  // Bash 5.3 の、現在のシェルで実行するコマンド置換。
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    check_all(
      "SH002",
      {
        "set -- ${ echo \"a b\"; }": [
          "${ echo \"a b\"; } ?> set -- \"${ echo \"a b\"; }\"",
        ],
        "rm ${| REPLY=\"a b\"; }": [
          "${| REPLY=\"a b\"; } ?> rm \"${| REPLY=\"a b\"; }\"",
        ],
        "rm x${\na\n}y": ["${\na\n} ?> rm x\"${\na\n}\"y"],
        "a=(${ b; })": ["${ b; } ?> a=(\"${ b; }\")"],
        "a \"${ rm ${ b; }; }\"": ["${ b; } ?> a \"${ rm \"${ b; }\"; }\""],
      },
      dialect~,
    )
    check_none(
      "SH002",
      [
        "rm \"${ a; }\" \"${| a; }\"", "a=${ b; }", "export a=${| b; }", "[[ ${ a; } == b ]]",
        "for x in ${ a; }; do b; done", "${ a; } b", "[ ${ a; } -gt 1 ]", "exit ${ a; }",
        "a <<A\n${ b; }\nA",
      ],
      dialect~,
    )
  }
  let messages = run("a $(b) ${ b; } ${| b; }", code => code == "SH002").diagnostics.map(diagnostic => {
      diagnostic.message
    },
  )
  assert_eq(messages, [
    "the result of `$(...)` is unquoted and undergoes word splitting and globbing",
    "the result of `${ ...; }` is unquoted and undergoes word splitting and globbing",
    "the result of `${| ...; }` is unquoted and undergoes word splitting and globbing",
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
    // `"$*"` は 1 つの引数になるため、`"$@"` に置き換える。
    "a $*": ["$* ?> a \"$@\""],
    "a x${*}y": ["${*} ?> a x\"${@}\"y"],
    "a ${*:2}": ["${*:2} ?> a \"${@:2}\""],
    "a ${*%.*}": ["${*%.*} ?> a \"${@%.*}\""],
    "for x in $*; do a; done": ["$* ?> for x in \"$@\"; do a; done"],
    "a=($*)": ["$* ?> a=(\"$@\")"],
    "$*": ["$* ?> \"$@\""],
    "a `b \\$*`": ["\\$* ?> a `b \"\\$@\"`"],
    // 代替値の中の一覧。引用するのは内側だけ。
    "a ${@:+$@}": ["$@ ?> a ${@:+\"$@\"}"],
    "a ${1+$*}": ["$* ?> a ${1+\"$@\"}"],
    "a ${b:+-v ${c:+$@}}": ["$@ ?> a ${b:+-v ${c:+\"$@\"}}"],
    "a ${b[@]+${b[*]}}": ["${b[*]} ?> a ${b[@]+\"${b[@]}\"}"],
    "for x in ${@+$@}; do a; done": ["$@ ?> for x in ${@+\"$@\"}; do a; done"],
    // 名前の前の行継続。
    "a $\\\n*": ["$\\\n* ?> a \"$\\\n@\""],
    "a ${\\\n*}": ["${\\\n*} ?> a \"${\\\n@}\""],
    "a $\\\r\n{\\\r\n*}": ["$\\\r\n{\\\r\n*} ?> a \"$\\\r\n{\\\r\n@}\""],
    // 全体を引用すると、`'` の意味が変わる。
    "a ${@:-'b'}": ["${@:-'b'}"],
    "a ${*:-b\\ c}": ["${*:-b\\ c}"],
    "a ${*:-<(b)}": ["${*:-<(b)}"],
    "a ${@:->(b)}": ["${@:->(b)}"],
    "a ${*:-\"b c\" \"d e\"}": ["${*:-\"b c\" \"d e\"}"],
    "a ${@:-\"b c\"}": ["${@:-\"b c\"} ?> a \"${@:-\"b c\"}\""],
    // 既定値の中の一覧も、引用すると 1 つの引数に結合される。
    "a ${*:-${b[*]}}": ["${*:-${b[*]}} ?> a \"${@:-${b[@]}}\""],
    "a ${@-${b:-$*}${!c[*]}}": [
      "${@-${b:-$*}${!c[*]}} ?> a \"${@-${b:-$@}${!c[@]}}\"",
    ],
    "a ${*:-${b:+${c[*]:1}}}": [
      "${*:-${b:+${c[*]:1}}} ?> a \"${@:-${b:+${c[@]:1}}}\"",
    ],
    "a ${*:-\"${b[*]}\"}": ["${*:-\"${b[*]}\"} ?> a \"${@:-\"${b[*]}\"}\""],
    "a ${*:-${#b[*]}}": ["${*:-${#b[*]}} ?> a \"${@:-${#b[*]}}\""],
    "a ${*:-${b[*]} c}": ["${*:-${b[*]} c}"],
    "a ${*%\\ b}": ["${*%\\ b} ?> a \"${@%\\ b}\""],
  })
  let arrays = {
    "rm ${a[@]}": ["${a[@]} ?> rm \"${a[@]}\""],
    "rm ${a[*]}": ["${a[*]} ?> rm \"${a[@]}\""],
    "rm ${a[@]:1:2}": ["${a[@]:1:2} ?> rm \"${a[@]:1:2}\""],
    "rm ${a[*]/x/*}": ["${a[*]/x/*} ?> rm \"${a[@]/x/*}\""],
    "rm ${a[@]/'x'/}": ["${a[@]/'x'/}"],
    "for x in ${a[@]}; do b; done": [
      "${a[@]} ?> for x in \"${a[@]}\"; do b; done",
    ],
    "b=(${a[*]})": ["${a[*]} ?> b=(\"${a[@]}\")"],
    "${a[@]} b": ["${a[@]} ?> \"${a[@]}\" b"],
    "rm ${a[\\\n*]}": ["${a[\\\n*]} ?> rm \"${a[\\\n@]}\""],
    "rm ${a[\\\r\n*\\\r\n]}": [
      "${a[\\\r\n*\\\r\n]} ?> rm \"${a[\\\r\n@\\\r\n]}\"",
    ],
    "rm ${a\\\n[*]}": ["${a\\\n[*]} ?> rm \"${a\\\n[@]}\""],
    "rm ${a\\\r\n[*]\\\r\n:1}": [
      "${a\\\r\n[*]\\\r\n:1} ?> rm \"${a\\\r\n[@]\\\r\n:1}\"",
    ],
    "rm ${a\\\nb[*]}": ["${a\\\nb[*]} ?> rm \"${a\\\nb[@]}\""],
    "rm ${\\\na[@]}": ["${\\\na[@]} ?> rm \"${\\\na[@]}\""],
    "declare -A a=([b]=1); rm ${!\\\na[@]}": [
      "${!\\\na[@]} ?> declare -A a=([b]=1); rm \"${!\\\na[@]}\"",
    ],
    "rm ${a[*]:-<(b)}": ["${a[*]:-<(b)}"],
    // 連想配列のキー。
    "declare -A a; a[\"b c\"]=1; rm ${!a[@]}": [
      "${!a[@]} ?> declare -A a; a[\"b c\"]=1; rm \"${!a[@]}\"",
    ],
    "declare -A a=([\"b c\"]=1); rm ${!a[*]}": [
      "${!a[*]} ?> declare -A a=([\"b c\"]=1); rm \"${!a[@]}\"",
    ],
    // 宣言と別の一括代入。
    "declare -A a\na=([\"b c\"]=1)\nrm ${!a[*]}": [
      "${!a[*]} ?> declare -A a\na=([\"b c\"]=1)\nrm \"${!a[@]}\"",
    ],
    "typeset -A a b; a=([c]=1) b+=([d]=1); rm ${!a[@]} ${!b[@]}": [
      "${!a[@]} ?> typeset -A a b; a=([c]=1) b+=([d]=1); rm \"${!a[@]}\" ${!b[@]}",
      "${!b[@]} ?> typeset -A a b; a=([c]=1) b+=([d]=1); rm ${!a[@]} \"${!b[@]}\"",
    ],
    "f() { local -A a; a=([b]=1); rm ${!a[@]}; }": [
      "${!a[@]} ?> f() { local -A a; a=([b]=1); rm \"${!a[@]}\"; }",
    ],
    "f() { local -A a=([b]=1); for x in ${!a[@]}; do c; done; }": [
      "${!a[@]} ?> f() { local -A a=([b]=1); for x in \"${!a[@]}\"; do c; done; }",
    ],
  }
  check_all("SH003", arrays)
  check_all("SH003", arrays, dialect=Bats)
  check_all("SH003", { "rm $*": ["$* ?> rm \"$@\""] }, dialect=Posix)
  check_all("SH003", { "rm $*": ["$* ?> rm \"$@\""] }, dialect=Bats)
  let continued = ["rm ${a[\\\n*]}", "rm ${a\\\n[*]}", "rm ${#a\\\n[*]}"]
  check_none("SH001", continued)
  check_none("SH001", continued, dialect=Bats)
  check_none(
    "SH003",
    ["rm $* $@ ${a[@]} ${a[*]}", "declare -A a; rm ${!a[@]}"],
    dialect=Zsh,
  )
  check_none("SH003", [
    "declare -a a=(b); rm ${!a[@]}", "a=(b); rm ${!a[@]}", "declare -A a; rm \"${!a[@]}\" ${#a[@]} ${!a[@]@Q}",
  ])
  let associative = [
    // 宣言と一括代入の間に、他のコマンドがある。
    "declare -A a b; a=([c]=1); b=([d]=1); rm ${!b[@]}", "declare -A b; echo c; d; b=([e]=1); rm ${!b[@]}",
    "declare -A b; while c; do b=([d]=1); done; rm ${!b[@]}", "declare -A b; b=([c]=1); rm ${!b[@]}; unset b",
    "declare -A b; unset 'b[d]'; b=([e]=1); rm ${!b[@]}", "unset b; declare -A b; b=([d]=1); rm ${!b[@]}",
    "declare -A b; (unset b); b=([d]=1); rm ${!b[@]}",
    // `@` か `*` というキーだけを削除する。
     "declare -A a=([\"b c\"]=1); unset 'a[@]'; rm ${!a[@]}", "declare -A a=([\"b c\"]=1); unset 'a[*]'; rm ${!a[@]}",
    // 宣言、代入、参照が、別の関数にある。
     "declare -A a; f() { a=([b]=1); }; f; rm ${!a[@]}", "f() { a=([b]=1); rm ${!a[@]}; }; declare -A a; f",
    "f() { declare -gA a; a=([b]=1); }; f; rm ${!a[@]}", "f() { local -A a; g; rm ${!a[@]}; }; g() { a=([b]=1); }",
    "f() { local -A a; g; }; g() { a=([b]=1); rm ${!a[@]}; }",
    // 条件付きの宣言。
     "declare -A a && a=([b]=1); rm ${!a[@]}", "if b; then declare -A a; fi; a=([c]=1); rm ${!a[@]}",
    "(declare -A a; a=([b]=1); rm ${!a[@]})", "b | { declare -A a; a=([c]=1); rm ${!a[@]}; }",
    // 条件付きの `unset`。
     "declare -A a; if b; then unset a; fi; a=([c]=1); rm ${!a[@]}", "declare -A a; if b; then unset a; else rm ${!a[@]}; fi",
    "declare -A a; b && unset a; rm ${!a[@]}", "declare -A a; b && unset a || rm ${!a[@]}",
    "declare -A a; while b; do unset a; done; rm ${!a[@]}", "declare -A a; for b in $c; do unset a; done; rm ${!a[@]}",
    "declare -A a; for ((;b;)); do unset a; done; rm ${!a[@]}", "declare -A a; case b in c) unset a ;; esac; rm ${!a[@]}",
    "declare -A a; case b in c) unset a ;; d) rm ${!a[@]} ;; esac",
    // 内容がわからないファイルの読み込み。
     "declare -A a; . \"$b\"; rm ${!a[@]}", "declare -A a; eval \"$b\"; rm ${!a[@]}",
  ]
  // 連想配列の宣言が届かない。
  let indexed = [
    "(declare -A a); a=(c); rm ${!a[@]}", "declare -A a & a=(c); rm ${!a[@]}", "declare -A a | b; a=(c); rm ${!a[@]}",
    "declare -A a; unset a; a=(c); rm ${!a[@]}", "declare -A a; a=([b]=1); unset a; a=(c); rm ${!a[@]}",
    "declare -A a; if b; then unset a; a=(c); rm ${!a[@]}; fi", "declare -A a; { unset a; }; a=(c); rm ${!a[@]}",
    "declare -A a; unset a; if b; then a=(c); rm ${!a[@]}; fi", "declare -a a; a=(c); rm ${!a[@]}",
    "declare -A b; a=(c); rm ${!a[@]}", "f() { local -A a; }; f; a=(c); rm ${!a[@]}",
    "declare -A a; f() { local a=(c); rm ${!a[@]}; }; f", "declare -pA a; a=(c); rm ${!a[@]}",
  ]
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    for source in associative {
      assert_eq(check("SH003", source, dialect~).length(), 1, msg=source)
    }
    check_none("SH003", indexed, dialect~)
  }
  // 宣言と一括代入の一方だけが、読み込むファイルにある。
  for
    source, content in (
      {
        ". ./x.sh; a=([b]=1); rm ${!a[@]}": "declare -A a",
        "declare -A a; . ./x.sh; rm ${!a[@]}": "a=([b]=1)",
        "# shellcheck source=x.sh\n. \"$b\"; rm ${!a[@]}": "declare -A a",
        ". ./x.sh; f; rm ${!a[@]}": "f() { declare -gA a; a=([b]=1); }",
      } : Map[String, String]) {
    let sources : Map[String, String?] = { "bin/x.sh": Some(content) }
    let report = run(
      source,
      code => code == "SH003",
      filename="bin/main.sh",
      sources~,
    )
    assert_eq(report.diagnostics.length(), 1, msg=source)
  }
  // 引用すると値が変わる場合は、引用した例を勧めない。
  let messages = ["a ${@:-'b'}", "a ${@:-<(b)}", "a ${@:-\"b\" \"c\"}", "a $@"].map(source => {
      run(source, code => code == "SH003").diagnostics[0].message
    },
  )
  assert_eq(messages, [
    "unquoted `${@:-'b'}` splits the arguments again", "unquoted `${@:-<(b)}` splits the arguments again",
    "unquoted `${@:-\"b\" \"c\"}` splits the arguments again", "unquoted `$@` splits the arguments again; use `\"$@\"`",
  ])
  check_none("SH003", [
    "a \"$*\" \"${a[@]}\" \"${a[*]}\"", "a ${#*} ${#a[@]} ${#a[*]} ${!a[@]}", "a ${a[0]} ${a[i]}",
    "b=$*", "b=${a[*]}", "[[ $* == ${a[*]} ]]", "case $* in a) ;; esac", "a ${a[@]+\"${a[@]}\"}",
    // 代替値だけに展開される。
     "a ${*:+-v} ${@+-v} ${@:\\\n+-v}", "a ${a[@]:+-v} ${a[*]+-v}", "a \"$@\"", "a ${1+\"$@\"}",
    "a ${#@}", "a='$@'", "[[ $@ ]]", "b=$@", "a ${@:+\"$@\"}",
  ])
}

///|
/// 有効な構文は、事故につながりやすくても warning にする。
test "severities" {
  for
    source, expected in {
      "a $@": ("SH003", @diagnostic.Severity::Warning),
      "a ${@:-'b'}": ("SH003", Warning),
      "rm -r \"$a/\"*": ("SH013", Warning),
      "$a=1": ("SH021", Error),
    } {
    let (code, severity) = expected
    let diagnostics = run(source, enabled => enabled == code).diagnostics
    assert_true(diagnostics is [_])
    assert_true(diagnostics[0].severity == severity)
  }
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
    "set x -e\ncd a\nb": ["cd a ?> set x -e\ncd a || exit\nb"],
    "set -e +e\ncd a\nb": ["cd a ?> set -e +e\ncd a || exit\nb"],
    // 長いオプションは、文字ごとのオプションではない。
    "#!/bin/bash --noprofile\ncd a\nb": [
      "cd a ?> #!/bin/bash --noprofile\ncd a || exit\nb",
    ],
    // サブシェルの内側では、無効にした状態に従う。
    "set -e\n(set +e; cd a; b)": ["cd a ?> set -e\n(set +e; cd a || exit; b)"],
    "set -e\nshopt -s inherit_errexit\n(shopt -u inherit_errexit; x=$(cd a; b))": [
      "cd a ?> set -e\nshopt -s inherit_errexit\n(shopt -u inherit_errexit; x=$(cd a || exit; b))",
    ],
    // パイプラインの最後のコマンドは、現在のシェルで実行することがある。
    "set -e\na | set +e\ncd b\nc": [
      "cd b ?> set -e\na | set +e\ncd b || exit\nc",
    ],
    // バックグラウンドでの変更は、サブシェルだけに影響する。
    "set -e &\ncd a\nb": ["cd a ?> set -e &\ncd a || exit\nb"],
    "x=$(set -e & cd a; b)": ["cd a ?> x=$(set -e & cd a || exit; b)"],
    "set -e\nshopt -s inherit_errexit &\nx=$(cd a; b)": [
      "cd a ?> set -e\nshopt -s inherit_errexit &\nx=$(cd a || exit; b)",
    ],
    "set -e\nshopt -s inherit_errexit\nshopt -u inherit_errexit\nx=$(cd a; b)": [
      "cd a ?> set -e\nshopt -s inherit_errexit\nshopt -u inherit_errexit\nx=$(cd a || exit; b)",
    ],
    "x=$(set -e; set +e; cd a; b)": [
      "cd a ?> x=$(set -e; set +e; cd a || exit; b)",
    ],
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
    "set -o errexit\ncd a\nb", "set '-e'\ncd a\nb", "#!/bin/sh -e\ncd a\nb", "#!/usr/bin/env -S bash -eu\ncd a\nb",
    "echo cd a\nb", "set -e\n(cd a; b)\nc", "set -e\na && { cd b; c; }", "set -e\nif a; then cd b; c; fi",
    "set -e\nwhile a; do cd b; c; done", "x=$(set -e; cd a; b)", "set -e\nshopt -s inherit_errexit\nx=$(cd a; b)",
    "set -o pipefail -e\ncd a\nb", "set +e -e\ncd a\nb", "set -o -e\ncd a\nb", "set -e\nset +e &\ncd a\nb",
    "#!/usr/bin/env -S bash --noprofile -e\ncd a\nb", "set -e\n(set +e)\ncd a\nb",
    "set -e\nx=$(set +e; a)\ncd b\nc", "set -e\nset +e | a\ncd b\nc", "set -e\n{ set +e; a; } &\ncd b\nc",
    "set -e\nshopt -s inherit_errexit\n(shopt -u inherit_errexit)\nx=$(cd a; b)",
  ])
  assert_eq(check("SH005", "set -e\nx=$(cd a; b)", dialect=Posix), [])
}

///|
test "SH005 function calls without errexit" {
  // 関数の `cd` は、errexit の効果がない場所から呼び出すと、失敗しても後続のコマンドに進む。
  let definition = "set -e\nf() { cd a; b; }\n"
  let fixed = ["cd a ?> set -e\nf() { cd a || return; b; }\n"]
  let unguarded = [
    "f || :", "f && c", "! f", "if f; then c; fi", "if c; then d; elif f; then e; fi",
    "while f; do c; done", "until f; do c; done", "{ f; } || :", "(f) || :", "x=1 f || :",
    "if c; then f; fi || :",
    // 他の関数を通した呼び出し。
     "g() { f; }\ng || :", "g() { f || :; }\ng", "g() { h; }\nh() { f; }\nif g; then c; fi",
    "g() { f; g; }\ng || :",
    // 1 つでも効果がない呼び出しがあればよい。
     "f\nf || :", "set +e\nf",
    // 引用符とエスケープは、呼び出す関数を変えない。
     "\"f\" || :", "'f' || :", "\\f || :", "f\"\" || :", "g() { \"f\"; }\n\"g\" || :",
  ]
  let guarded = [
    "", "f", "c || f", "c && f", "if c; then f; fi", "while c; do f; done", "(f)",
    "f | c", "g() { f; }\ng", "g() { f; }\nh || :", "g() { g; f; }\ng", "c f || :",
    "f\ng() { c; }\ng || :", "\"f\"", "\"c f\" || :",
  ]
  for dialect in ([Posix, Bash, Bats, Zsh] : Array[@syntax.Dialect]) {
    for call in unguarded {
      assert_eq(
        check("SH005", definition + call, dialect~),
        fixed.map(expected => expected + call),
      )
    }
    for call in guarded {
      assert_eq(check("SH005", definition + call, dialect~), [])
    }
    // `set -e` より前で定義した関数からの呼び出し。
    assert_eq(check("SH005", "g() { f; }\n\{definition}g", dialect~), [])
    // 後続のコマンドがないか、失敗を処理している。
    for body in ["cd a", "cd a || return; b", "cd a && b", "cd /; b"] {
      assert_eq(check("SH005", "set -e\nf() { \{body}; }\nf || :", dialect~), [])
    }
  }
  // Bash のコマンド置換は errexit を引き継がない。
  assert_eq(
    check("SH005", definition + "x=$(f)"),
    fixed.map(it => it + "x=$(f)"),
  )
  assert_eq(check("SH005", definition + "x=$(f)", dialect=Posix), [])
  check_none("SH005", [
    definition + "x=$(set -e; f)",
    definition + "shopt -s inherit_errexit\nx=$(f)",
  ])
  // コマンド置換で解除された errexit は、関数の `set -e` で再び有効になる。条件の内側では効果がない。
  let enabling = "f() { set -e; cd a; b; }\n"
  let indirect = "g() { set -e; f; }\nf() { cd a; b; }\n"
  check_none("SH005", [
    "set -e\n\{enabling}x=$(f)",
    "set -e\n\{enabling}g() { f; }\nx=$(g)",
    "set -e\n\{indirect}x=$(g)",
    "set -e\nf() (set -e; cd a; b)\nx=$(f)",
    "\{enabling}f",
  ])
  for
    source in [
      "\{enabling}f || :",
      "\{enabling}x=$(f) || :",
      "\{enabling}x=$(f || :)",
      "\{enabling}x=$(f)\nf || :",
      "\{indirect}g || :",
      "\{indirect}x=$(g)\ny=$(f)",
      "f() { set -e & cd a; b; }\nx=$(f)",
      "f() { c && set -e; cd a; b; }\nx=$(f)",
      "f() { cd a; set -e; b; }\nx=$(f)",
      "f() { set -e; x=$(cd a; b); }\ny=$(f)",
      "x=$(set -e; f() { cd a; b; }; y=$(f))",
    ] {
    assert_eq(check("SH005", "set -e\n\{source}").length(), 1)
  }
  assert_eq(
    check("SH005", "@test \"t\" {\n  run f\n}\n\{enabling}", dialect=Bats).length(),
    1,
  )
  // 抑制コメントは、使用済みとして扱う。
  let source = "set -e\nf() {\n  # shfex-ignore SH005\n  cd a\n  b\n}\nf || :"
  assert_eq(run(source, code => code == "SH005").diagnostics.length(), 0)
  // Bats の `run` は errexit を無効にする。
  for command in ["run f", "run -1 f", "run ! f", "run --separate-stderr f x"] {
    let test_case = "f() { cd a; b; }\n@test \"t\" {\n  \{command}\n}"
    assert_eq(check("SH005", test_case, dialect=Bats).length(), 1)
  }
  for command in ["f", "run c f"] {
    let test_case = "f() { cd a; b; }\n@test \"t\" {\n  \{command}\n}"
    assert_eq(check("SH005", test_case, dialect=Bats), [])
  }
  // その場で実行する名前のない関数は、外側の一部になる。
  assert_eq(
    check("SH005", "set -e\nf() { () { cd a; b }; c }\nf || :", dialect=Zsh).length(),
    1,
  )
}

///|
test "SH005 inherit_errexit in functions" {
  let enable = "shopt -s inherit_errexit\n"
  let disable = "shopt -u inherit_errexit\n"
  // コマンド置換が errexit を引き継ぐかは、関数を呼び出すときの状態で決まる。
  for
    functions in [
      "f() { cd a; b; }\ng() { x=$(f); }\n", "g() { x=$(cd a; b); }\n", "h() { x=$(cd a; b); }\ng() { h; }\n",
      "g() { x=$(f); }\nf() { cd a; b; }\n",
    ] {
    for
      source in [
        "\{functions}g",
        "\{enable}\{functions}\{disable}g",
        "\{functions}g\n\{enable}g",
        "\{functions}\{enable}g\n\{disable}g",
        "\{functions}\{enable}g || :",
        // 呼び出しが見つからない関数。
        functions,
      ] {
      for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
        assert_eq(check("SH005", "set -e\n\{source}", dialect~).length(), 1)
      }
    }
    for
      source in [
        "\{functions}\{enable}g",
        "\{enable}\{functions}g",
        "\{enable}\{functions}g\n\{disable}",
        "\{enable}\{functions}",
      ] {
      for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
        assert_eq(check("SH005", "set -e\n\{source}", dialect~), [])
      }
    }
    // 他の方言では、常に引き継ぐ。
    for dialect in ([Posix, Zsh] : Array[@syntax.Dialect]) {
      assert_eq(check("SH005", "set -e\n\{functions}g", dialect~), [])
    }
  }
  // 関数の中での変更は、その関数の以降のコマンドと、そこから呼び出す関数に影響する。
  check_none("SH005", [
    "set -e\nf() { shopt -s inherit_errexit; x=$(cd a; b); }\nf", "set -e\ng() { x=$(cd a; b); }\nf() { shopt -s inherit_errexit; g; }\nf",
  ])
  for
    source in [
      "f() { shopt -u inherit_errexit; x=$(cd a; b); }\nf", "g() { x=$(cd a; b); }\nf() { shopt -u inherit_errexit; g; }\nf",
      "f() { if c; then shopt -s inherit_errexit; fi; x=$(cd a; b); }\nshopt -u inherit_errexit\nf",
    ] {
    assert_eq(check("SH005", "set -e\n\{enable}\{source}").length(), 1)
  }
}

///|
/// `inherit_errexit` を関数で変更した後の、コマンド置換の中の `cd`。
test "SH005 inherit_errexit changed by functions" {
  let functions = "enable() { shopt -s inherit_errexit; }\ndisable() { shopt -u inherit_errexit; }\n"
  let substitution = "x=$(cd a; b)"
  let reports = (is_enabled, source) => {
    let initial = if is_enabled { "shopt -s inherit_errexit\n" } else { "" }
    let counts = ([Bash, Bats] : Array[@syntax.Dialect]).map(dialect => {
      check("SH005", "set -e\n\{functions}\{initial}\{source}", dialect~).length()
    })
    assert_eq(counts[0], counts[1])
    counts[0]
  }
  // 必ず有効になる。
  for
    source in [
      "enable", "\"enable\"", "enable || :", "enable && :", "! enable", "{ enable; }",
      "wrap() { enable; }\nwrap", "a() { wrap; }\nwrap() { enable; }\na", "wrap() { disable; enable; }\nwrap",
      "if enable; then :; fi", "if a; then enable; else enable; fi", "while enable; do a; done",
      "f() { enable; return; }\nf", "f() { (return); enable; }\nf", "f() { if a; then enable; else f; fi; }\nf",
      "f() { g() { :; }; g; enable; }\nf", ": ${ enable; }", "shopt -s inherit_errexit || :",
    ] {
    assert_eq(reports(false, "\{source}\n\{substitution}"), 0)
  }
  // 有効になるとは限らない。
  for
    source in [
      "", "(enable)", "enable & wait", "a | enable", "enable | a", "a && enable",
      "if a; then enable; fi", "if a; then enable; elif b; then enable; fi", "if a; then enable; else b; fi",
      "for i in a; do enable; done", "while a; do enable; done", "case a in b) enable ;; esac",
      "f() { return; enable; }\nf", "f() { a || return; enable; }\nf", "f() (enable)\nf",
      "y=$(enable)", "enable; disable", "f() { enable; }\nf() { a; }\nf", "@test \"t\" { enable; }",
    ] {
    // `@test` は、Bash では構文エラーになる。
    let source = "set -e\n\{functions}\{source}\n\{substitution}"
    assert_eq(check("SH005", source, dialect=Bats).length(), 1)
  }
  // 無効になりうる。
  for
    source in [
      "disable", "disable || :", "a && disable", "wrap() { disable; }\nwrap", "if a; then disable; fi",
      "while disable; do a; done", "for i in a; do disable; break; enable; done",
      "for i in a; do disable; continue; enable; done", "f() { disable; return; enable; }\nf",
      "f() { while a; do disable; return; done; enable; }\nf", "f() { if a; then disable; else f; fi; }\nf",
      "case a in a) disable ;& b) : ;; esac",
    ] {
    assert_eq(reports(true, "\{source}\n\{substitution}"), 1)
  }
  // 有効なまま変わらない。
  for
    source in [
      "", "(disable)", "disable & wait", "disable | a", "y=$(disable)", "f() { disable; }",
      "f() { if a; then f; fi; }\nf", "a() { b; }\nb() { a; }\na", "case a in a) disable; enable ;; esac",
    ] {
    assert_eq(reports(true, "\{source}\n\{substitution}"), 0)
  }
  // 定義済みとは限らない関数は、有効にするとはみなさない。
  let definition = "true() { shopt -s inherit_errexit; }"
  for
    source in [
      "true\n\{definition}",
      "if a; then \{definition}; fi\ntrue",
      "(\{definition})\ntrue",
      "a && { \{definition}; }\ntrue",
      "while a; do \{definition}; done\ntrue",
      "case a in a) \{definition} ;; esac\ntrue",
      "if a; then \{definition}; else b; fi\ntrue",
      "\{definition} &\ntrue",
    ] {
    assert_eq(reports(false, "\{source}\n\{substitution}"), 1)
    assert_eq(reports(true, "\{source}\n\{substitution}"), 0)
  }
  for
    source in [
      "\{definition}\ntrue",
      "{ \{definition}; }\ntrue",
      "if a; then \{definition}; true; else \{definition}; true; fi",
      "if a; then \{definition}; else \{definition}; fi\ntrue",
      "f() { true; }\n\{definition}\nf",
      "true\n\{definition}\ntrue",
    ] {
    assert_eq(reports(false, "\{source}\n\{substitution}"), 0)
  }
  // 関数の中からの呼び出しも、関数を呼び出した時点で定義済みとは限らない。
  let install = "install() { \{definition}; }"
  for
    source in [
      "f() { true; }\nf\n\{definition}",
      "f() { true; }\ng() { f; }\ng\n\{definition}",
      "f() { if a; then f; else true; fi; }\nf\n\{definition}",
      "f() { true; }\nif a; then \{definition}; fi\nf",
      "\{install}\ntrue\ninstall",
      "\{install}\n(install)\ntrue",
      "\{install}\ninstall &\ntrue",
      "\{install}\ny=$(install)\ntrue",
      "\{install}\nif a; then install; fi\ntrue",
      "\{install}\na && install\ntrue",
      "install() { return; \{definition}; }\ninstall\ntrue",
      "install() { a || return; \{definition}; }\ninstall\ntrue",
      "install() { if a; then \{definition}; fi; }\ninstall\ntrue",
      "install() { while a; do break; \{definition}; done; }\ninstall\ntrue",
      "install() (\{definition})\ninstall\ntrue",
      "\{install}\ninstall() { a; }\ninstall\ntrue",
      "if a; then \{install}; fi\ninstall\ntrue",
    ] {
    assert_eq(reports(false, "\{source}\n\{substitution}"), 1)
    assert_eq(reports(true, "\{source}\n\{substitution}"), 0)
  }
  for
    source in [
      "\{install}\ninstall\ntrue",
      "\{install}\nf() { install; }\nf\ntrue",
      "\{install}\nf() { true; }\ninstall\nf",
      "\{install}\nf() { install; true; }\nf",
      "\{install}\nif a; then install; else \{definition}; fi\ntrue",
      "install() { if a; then \{definition}; return; fi; \{definition}; }\ninstall\ntrue",
      "install() { if a; then install; else \{definition}; fi; }\ninstall\ntrue",
      "outer() { \{install}; }\nouter\ninstall\ntrue",
    ] {
    assert_eq(reports(false, "\{source}\n\{substitution}"), 0)
  }
  // 同じ関数でも、呼び出すときに定義済みの関数によって影響が変わる。
  let first = "f() { true; }\nf\nx=$(cd a; b)"
  let second = "\{definition}\nf\ny=$(cd c; d)"
  assert_eq(reports(false, first), 1)
  assert_eq(reports(false, "\{first}\n\{second}"), 1)
  assert_eq(check("SH005", "set -e\n\{first}\n\{second}"), [
    "cd a ?> set -e\n\{first.replace(old="cd a", new="cd a || exit")}\n\{second}",
  ])
  // `@test` は、すべての関数を定義した後に実行する。
  assert_eq(
    check(
      "SH005",
      "@test \"t\" {\n  true\n  \{substitution}\n}\n\{definition}",
      dialect=Bats,
    ),
    [],
  )
  // 定義の組み合わせが指数関数的に増えても、解析が終わる。
  let chain = StringBuilder()
  for i in 0..<40 {
    chain.write_string(
      "f\{i}() { if a; then d\{i}() { enable; }; f\{i + 1}; else f\{i + 1}; fi; d\{i}; }\n",
    )
  }
  chain.write_string("f40() { true; }\nf0\n")
  assert_eq(reports(false, "\{chain}\{definition}\n\{substitution}"), 1)
  // 定義と呼び出しが交互に並んでも、関数の数の 3 乗に比例する時間はかからない。
  let interleaved = StringBuilder()
  for i in 0..<500 {
    let previous = if i == 0 { ":" } else { "f\{i - 1}" }
    interleaved.write_string("f\{i}() { \{previous}; enable; }\nf\{i}\n")
  }
  assert_eq(reports(false, "\{interleaved}\{substitution}"), 0)
  // 相互に再帰する関数の影響は、定義の順序によらない。
  for
    source in [
      "f() { if a; then g; fi; }\ng() { if a; then f; else disable; fi; }", "g() { if a; then f; else disable; fi; }\nf() { if a; then g; fi; }",
    ] {
    for call in ["f", "g"] {
      assert_eq(reports(true, "\{source}\n\{call}\n\{substitution}"), 1)
    }
  }
  // 引数は、関数の実行より先に展開する。
  assert_eq(reports(false, "enable \"$(cd a; b)\""), 1)
  assert_eq(reports(true, "disable \"$(cd a; b)\""), 0)
  // 本体での変更は、次の繰り返しに影響する。
  assert_eq(reports(true, "for i in a; do x=$(cd a; b); disable; done"), 1)
  // 入れ子のループは、段数に比例する時間で解析する。指数関数的に増えると、テストが終わらない。
  for
    inner, expected in {
      "x=$(cd a; b)": 0,
      "disable; x=$(cd a; b)": 1,
      "x=$(cd a; b); disable; continue": 0,
    } {
    let mut source = inner
    for _ in 0..<60 {
      source = "while a; do\nenable\n\{source}\ndisable\ndone"
    }
    assert_eq(reports(true, source), expected)
  }
  // 同じループに、異なる状態で入る。
  assert_eq(
    reports(
      true, "for i in a; do for j in a; do x=$(cd a; b); done; disable; done",
    ),
    1,
  )
  // 内側のループの `return` は、2 回目の走査でも外側に伝わる。
  assert_eq(
    reports(
      true, "f() { for i in a; do enable; for j in a; do disable; return; done; enable; done; enable; }\nf\nx=$(cd a; b)",
    ),
    1,
  )
  // 関数の本体は、呼び出したときの状態に従う。
  for body in ["f() { x=$(cd a; b); }", "f() { x=$(g); }\ng() { cd a; b; }"] {
    assert_eq(reports(false, "\{body}\nenable\nf"), 0)
    assert_eq(reports(true, "\{body}\ndisable\nf"), 1)
  }
  // コマンド置換が errexit を引き継ぐかは、置換を始めるときに決まる。
  assert_eq(reports(true, "x=$(disable; cd a; b)"), 0)
  assert_eq(reports(false, "x=$(enable; cd a; b)"), 1)
  assert_eq(reports(true, "x=$(disable; y=$(cd a; b))"), 1)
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
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    check_all(
      "SH007",
      {
        "for x in ${ ls; }; do a; done": ["${ ls; }"],
        "for x in ${\nls *.c | grep a\n}; do a; done": [
          "${\nls *.c | grep a\n}",
        ],
        "select x in ${ ls; }; do a; done": ["${ ls; }"],
      },
      dialect~,
    )
    // `${| ...; }` は、`ls` の出力ではなく `REPLY` の値になる。
    check_none(
      "SH007",
      [
        "for x in ${| ls; }; do a; done", "for x in ${ a ls; }; do b; done", "a ${ ls; }",
      ],
      dialect~,
    )
  }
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
  let diagnostics = run(source, code => code == "SH008").diagnostics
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
  // 最終的な行き先で判断する。
  for dialect in ([Posix, Bash, Bats] : Array[@syntax.Dialect]) {
    for
      source, expected in {
        "a 2>&1 >b 2>&1": [],
        "a 2>&1 >b 2>&\"1\"": [],
        "a 2>&1 >b 2>c": [],
        "a 2>&1 >b 2>>c": [],
        "a 2>&1 >b 2>&-": [],
        "a 2>&1 >b 2>&3": [],
        "a 2>&1 >b 2<>c": [],
        "a 2>&1 2>c >b": [],
        "a 2>&1 >b >&2": [],
        "a 2>&1 >b 2>&1 >c": [],
        "a 2>&1 >b >c": ["2>&1 >b >c"],
        "a 2>c 2>&1 >b": ["2>&1 >b"],
        "a 2>&1 >&2 >b": ["2>&1 >&2 >b"],
        "a 2>&1 >b 3>&1 <c": ["2>&1 >b"],
        "a 2>&1 >b 2>&2": ["2>&1 >b"],
        "a 2>&1 >b 2<&2": ["2>&1 >b"],
        "a 2>&1 >b >&1": ["2>&1 >b"],
        "a 2>&1 >b 1>&1": ["2>&1 >b"],
        "a 2>&1 >b 2>-": [],
        "a >c 2>&1 >b": [],
        // 別の記述子に保存した行き先に戻す。
        "a 2>&1 >b 3>&2 2>&3": ["2>&1 >b"],
        "a 2>&1 >b 3>&1 >&3": ["2>&1 >b"],
        "a 2>&1 >b 3>&2 2>c 2>&3": ["2>&1 >b"],
        "a 2>&1 >b 3>&1 2>&3": [],
      } {
      assert_eq(check("SH011", source, dialect~), expected, msg=source)
    }
  }
  check_none("SH011", [
    "a 2>&1 >b &>c", "a 2>&1 >b &>>c", "a 2>&1 >b >&c", "a 2>&1 &>c >b", "a 2>&1 >&c >b",
  ])
  // 記述子の移動は、複製元を閉じる。
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    for
      source, expected in {
        "a 2>&1 >b 3>&2-": [],
        "a 2>&1 >b <&2-": [],
        "a 2>&1 >b >&2-": [],
        "a 2>&1 >b 2>&1-": [],
        "a 2>&1 3>&2- >b": [],
        "a 2>&1 >b 2>&2-": ["2>&1 >b"],
        "a 2>&1 >b 4>&3-": ["2>&1 >b"],
        "a 2>&1- >b": ["2>&1- >b"],
        "a 2>&1 >b 3>&2- 2>&3": ["2>&1 >b"],
        // `02` は `2` と同じ記述子を表す。
        "a 2>&1 >b 02>c": [],
        "a 2>&1 >b 2>&02": ["2>&1 >b"],
        "a 02>&01 >b": ["02>&01 >b"],
        // `1-2` はファイル名になる。
        "a 2>&1 >&1-2 >b": [],
        "a 2>&1 >b 1>&1-2": [],
      } {
      assert_eq(check("SH011", source, dialect~), expected, msg=source)
    }
  }
  // Zsh の MULTIOS では、標準エラーは元の標準出力にも残る。
  for
    source, expected in {
      "a 2>&1 >b 2>&1": ["2>&1 >b"],
      "a 2>&1 >b 2>c": ["2>&1 >b"],
      "a 2>&1 2>c >b": ["2>&1 2>c >b"],
      "a 2>&1 >b &>c": ["2>&1 >b"],
      "a 2>&1 >b 2>&2": ["2>&1 >b"],
      "a 2>&1 >b >&1": ["2>&1 >b"],
      "a 2>&1 >b 3>&2-": ["2>&1 >b"],
      "a 2>&1 >b 2>-": ["2>&1 >b"],
      "a 2>&1 >b 2>&-": [],
      "a 2>&1 2>&- >b": [],
      "a 2>&1 >b 2>&- 2>&1": [],
      "a 2>&1 >b 3>&2 2>&3": ["2>&1 >b"],
      "a 2>&1 >&1-2 >b": ["2>&1 >&1-2"],
      "a >b 2>&1": [],
    } {
    assert_eq(check("SH011", source, dialect=Zsh), expected, msg=source)
  }
}

///|
test "SH012 masked-exit-status" {
  check_all("SH012", {
    "local x=$(a)": ["x=$(a)"],
    "export x=\"b$(a)\" y=`c` z": ["x=\"b$(a)\"", "y=`c`"],
    "declare -r x=$(a)": ["x=$(a)"],
  })
  // 展開の内側での失敗も隠れる。
  for dialect in ([Posix, Bash, Bats, Zsh] : Array[@syntax.Dialect]) {
    for
      value in [
        "${y:-$(a)}", "${y-`a`}", "${y:=$(a)}", "${y:+$(a)}", "\"${y:-$(a)}\"", "${y:-\"b$(a)\"}",
        "${y:-${z:-$(a)}}", "${y#$(a)}", "${y:?b}$(a)", "$((1 + $(a)))", "${y:-$((1 + $(a)))}",
      ] {
      let source = "export x=\{value}"
      assert_eq(check("SH012", source, dialect~), ["x=\{value}"], msg=source)
    }
    for
      value in [
        "${y:-b}", "${y:-$z}", "${y:-'$(a)'}", "${y:-\\$(a\\)}", "$((y + 1))",
        // 代替値を評価すると、シェルが終了する。
         "${y:?$(a)}", "${y?`a`}", "\"${y:\\\n?$(a)}\"",
      ] {
      let source = "export x=\{value}"
      assert_eq(check("SH012", source, dialect~), [], msg=source)
    }
  }
  check_all("SH012", {
    "local x=${y[$(a)]}": ["x=${y[$(a)]}"],
    "local x=${y[$(a)]:?b}": ["x=${y[$(a)]:?b}"],
    "local x=${y/$(a)/b}": ["x=${y/$(a)/b}"],
    "local x=${y/b/$(a)}": ["x=${y/b/$(a)}"],
    "local x=${y:$(a)}": ["x=${y:$(a)}"],
    "local x=${y:-${ a; }}": ["x=${y:-${ a; }}"],
  })
  // 二重引用符の内側の代替値では、`'` は文字になり、内側も展開される。
  for dialect in ([Posix, Bash, Bats, Zsh] : Array[@syntax.Dialect]) {
    for
      value in [
        "\"${y:-'$(a)'}\"", "\"${y='b`a`'}\"", "\"b${y:+${z-'$(a)'}}\"", "\"${y:-'${z:-'$(a)'}'}\"",
      ] {
      let source = "export x=\{value}"
      assert_eq(check("SH012", source, dialect~), ["x=\{value}"], msg=source)
    }
    let source = "export x=\"${y:-'\\$(a)'}\""
    assert_eq(check("SH012", source, dialect~), [], msg=source)
  }
  // Bash では、`'...'` の終わりをまたぐ展開も実行される。
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    for
      value in [
        "\"${y:-'$(a 'b'; c)'}\"", "\"${y:-'`a 'b'; c`'}\"", "\"${y:-'$((1 + $(a '2'; b)))'}\"",
        "\"${y:-'${z:-$(a 'b')}'}\"", "\"${y:-'$z' '}' '$(a 'b' \"c\")' \"d\" 'e'}\"",
        "\"${y:-$'\\t' '$(a 'b')'}\"", "\"${y:-'$(a '\"}\"')'}\"",
      ] {
      let source = "export x=\{value}"
      assert_eq(check("SH012", source, dialect~), ["x=\{value}"], msg=source)
    }
  }
  check_none("SH012", [
    "export x=\"${y:-'${z:-'b'}'}\"", "export x=\"${y:-'$(a 'b'}\"", "export x=\"${y#'$(a 'b')'}\"",
  ])
  // Bash の `$'...'` は、エスケープを復元してから展開される。
  check_all("SH012", {
    "export x=\"${y:-$'$(a)'}\"": ["x=\"${y:-$'$(a)'}\""],
    "export x=\"${y:-$'\\t$(a \\'b\\')\\n'}\"": [
      "x=\"${y:-$'\\t$(a \\'b\\')\\n'}\"",
    ],
    "export x=\"${y:-$'\\\\\\$(a)'}\"": ["x=\"${y:-$'\\\\\\$(a)'}\""],
  })
  check_none("SH012", [
    "export x=${y:-$'$(a)'}", "export x=\"${y#$'$(a)'}\"", "export x=\"${y:-$'\\$(a)'}\"",
    "export x=\"${y:-$'\\\\$(a)'}\"",
  ])
  // 番号で表した `$` は後ろの `$(` と結合するため、展開として読まない。
  check_none("SH004", [
    "export x=\"${y:-$'\\44`a`'}\"", "export x=\"${y:-$'\\444`a`'}\"", "export x=\"${y:-$'\\x24`a`'}\"",
    "export x=\"${y:-$'\\x{24}`a`'}\"", "export x=\"${y:-$'\\x{124`a`'}\"", "export x=\"${y:-$'\\u0024`a`'}\"",
  ])
  // heredoc の本文では、`$` と `'...'` になる。
  check_all("SH004", {
    "cat <<A\n${y:-$'\\\\`a`'}\nA\n": ["`a` => cat <<A\n${y:-$'\\\\$(a)'}\nA\n"],
  })
  // Bash のパターンの中では、代替値の `'` も引用符になる。
  check_none("SH012", [
    "export x=\"${y#'$(a)'}\"", "export x=\"${y#${z:-'$(a)'}}\"",
  ])
  // プロセス置換の終了コードは、分けて代入しても得られない。
  check_none("SH012", ["local x=<(a)", "local x=${y:-<(a $(b))}"])
  check_none("SH012", [
    "x=$(a)", "local x=$a", "local x; x=$(a)", "export x='$(a)'", "a x=$(b)",
  ])
}

///|
test "SH013 dangerous-rm" {
  check_all("SH013", {
    "rm -rf $\\\n{a}/*": ["$\\\n{a}/* ?> rm -rf \"${a:?}\"/*"],
    "rm -rf $\\\na/*": ["$\\\na/* ?> rm -rf \"${\\\na:?}\"/*"],
  })
  check_all("SH013", {
    "rm -r \"$a/\"*": ["\"$a/\"* ?> rm -r \"${a:?}/\"*"],
    "rm -fR $a/": ["$a/ ?> rm -fR \"${a:?}\"/"],
    "rm --recursive ${a}/*": ["${a}/* ?> rm --recursive \"${a:?}\"/*"],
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
    // 変数が空なら、代替値があっても空になる。
    "rm -r \"${a:+/b}/\"*": ["\"${a:+/b}/\"*"],
    "rm -r ${a+b}/": ["${a+b}/"],
    // コマンドは、何も出力しないことがある。
    "rm -r \"${a:-$(b)}/\"*": ["\"${a:-$(b)}/\"*"],
    "rm -r ${a:-`b`}/": ["${a:-`b`}/"],
    // 引数や要素がなければ空になる。複数の引数になる展開は、自動修正しない。
    "rm -rf \"$@\"/*": ["\"$@\"/*"],
    "rm -rf $*/": ["$*/"],
    "rm -rf \"${@}\"/*": ["\"${@}\"/*"],
    "rm -rf \"${@%/}\"/*": ["\"${@%/}\"/*"],
    "rm -rf \"${a[@]}\"/*": ["\"${a[@]}\"/*"],
    "rm -rf \"${a[*]}/usr\"": ["\"${a[*]}/usr\""],
    "rm -rf \"${a[0]}\"/*": ["\"${a[0]}\"/* ?> rm -rf \"${a[0]:?}\"/*"],
    "rm -rf ${a[$i]}/": ["${a[$i]}/ ?> rm -rf \"${a[$i]:?}\"/"],
    "rm -rf \"${a[0]:-}\"/*": ["\"${a[0]:-}\"/*"],
    "rm -rf \"${a:-$@}\"/*": ["\"${a:-$@}\"/*"],
    // ほかに空でない引数があれば、`:?` などは失敗せず、空の引数が残る。
    "rm -rf \"${@:?}\"/*": ["\"${@:?}\"/*"],
    "rm -rf \"${a[@]:?}\"/*": ["\"${a[@]:?}\"/*"],
    "rm -rf ${*:?}/*": ["${*:?}/*"],
    "rm -rf \"${@:-b}\"/*": ["\"${@:-b}\"/*"],
    "rm -rf \"${@:2}\"/*": ["\"${@:2}\"/*"],
    // 全体を引用すると、`'` の意味が変わる。
    "rm -rf ${a['b']}/*": ["${a['b']}/*"],
    // Zsh と異なり、1 つの要素を指す。
    "rm -rf ${a[1,2]}/*": ["${a[1,2]}/* ?> rm -rf \"${a[1,2]:?}\"/*"],
    // `.`、`..`、連続する `/` を除くと、ルート直下になる。
    "rm -rf \"$a\"/./*": ["\"$a\"/./* ?> rm -rf \"${a:?}\"/./*"],
    "rm -rf $a//.//usr/": ["$a//.//usr/ ?> rm -rf \"${a:?}\"//.//usr/"],
    "rm -rf $a/../*": ["$a/../* ?> rm -rf \"${a:?}\"/../*"],
    "rm -rf $a/b/../usr/*": ["$a/b/../usr/* ?> rm -rf \"${a:?}\"/b/../usr/*"],
  })
  check_none("SH013", [
    "rm \"$a/\"*", "rm -r \"$a\"", "rm -r \"$a/b\"", "rm -r \"${a:?}/\"*", "rm -r \"${a:-b}/\"*",
    "rm -r ${a:-b$c}/", "rm -r ${a:=\"b\"}/", "rm -r ${a:-$HOME}/", "rm -r x$a/*",
    "rm -r ${a:-$(pwd)}/", "rm -r ${a:-b$(c)}/", "rm -r ${a:+$a/}*", "rm -r \"$HOME/\"*",
    "rm -r \"$a/*\"", "rm -- -r $a/", "echo rm -r $a/", "rm -r \"$@\"", "rm -r \"$@/b\"",
    "rm -r \"${*:?}\"/*", "rm -r \"${a[*]:?}\"/*", "rm -r \"${a[@]}\"", "rm -r \"${a[0]:?}\"/*",
    "rm -r \"${a[0]}/b\"", "rm -r ${#a[@]}/*", "rm -r ${!a[@]}/*", "rm -r \"$a\"/./b",
    "rm -r $a/usr/../b/*",
    // `rm` が拒否する。
     "rm -r $a/.", "rm -r $a/usr/../",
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
    run(source, code => code == "SH015", is_dialect_known~).diagnostics.length()
  }
  assert_eq(count("a", false), 1)
  assert_eq(count("a", true), 0)
  assert_eq(count("# a\n", false), 0)
}

///|
/// 変数の解析を除く、すべてのルールの結果を `行:コード` で表す。
fn codes(source : String, ignore~ : String = "") -> String {
  let diagnostics = run(source, code => {
      code != ignore && !(code is ("SH016" | "SH017"))
    }).diagnostics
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
  let diagnostics = run(source, code => code != "SH017").diagnostics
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

///|
/// SH016 から SH018 の該当箇所。`sources` は、`source` で読み込むファイル。
fn variables(
  code : String,
  source : String,
  sources~ : Map[String, String?] = Map([]),
  dialect~ : @syntax.Dialect = Bash,
) -> Array[String] {
  run(
    source,
    enabled => enabled == code,
    dialect~,
    filename="bin/main.sh",
    sources~,
  ).diagnostics.map(diagnostic => {
    source[diagnostic.start:diagnostic.end].to_owned()
  })
}

///|
test "SH016 unused-variable" {
  for
    source, expected in {
      "a=1; run": ["a"],
      "a=1; a=2; run": ["a"],
      "f() { local a=1; run; }": ["a"],
      "f() { local a; run; }": ["a"],
      "a=1; trap 'a=2' INT; run": ["a"],
      "a=1; unset -f a; run": ["a"],
      "a=1; \"$K/tool\" a; run": ["a"],
      "k=dd; a=1; $k a=2; run": ["a"],
      "declare -A map; run": ["map"],
      "a=(1 2); run": ["a"],
      "readonly a=1; run": ["a"],
      "((a = 1)); run": ["a"],
      "printf -v a x; run": [],
      // 別の関数の変数は、呼び出していなければ見えない。
      "f() { local a=1; run; }; g() { local a=2; echo $a; }; f; g": ["a"],
      // ローカル変数の参照は、同名のグローバル変数の参照ではない。
      "a=1; f() { local a=2; echo $a; }; f": ["a"],
      "set -- --abc; a=1; run": ["a"],
      "set b -a; a=1; run": ["a"],
      // 変数名の途中の行継続は、名前に含まれない。
      "export a\\\nb=1; run": [],
      "declare -x a\\\nb=1; run": [],
      "f() { local a\\\nb=1; }; f; echo $ab": ["a\\\nb"],
      "ab=1; echo $a\\\nb": [],
      "a=1; b=1; echo $\\\na ${\\\nb}": [],
      "ab=1; echo ${a\\\nb}": [],
      "x=1; declare -i a\\\nb=0; ab=x; echo $ab": [],
      "x=1; declare -i ab; a\\\nb=x; echo $ab": [],
      "set +a; a=1; run": ["a"],
      "set +o allexport; a=1; run": ["a"],
      "set -o pipefail; a=1; run": ["a"],
      "a=1; f() { local a; a=2; (echo $((a + 1))); }; f": ["a"],
    } {
    assert_eq(variables("SH016", source), expected, msg=source)
  }
  for
    source in [
      "a=1; echo $a", "a=1; echo \"${a[0]}\"", "a=1; echo $((a + 1))", "a=1; ((a > 0)) && run",
      "a=1; echo ${b:a:1}", "a=1; [[ $x -eq a ]]", "a=1; [ -v a ]", "a=1; trap 'rm $a' EXIT",
      "a=1; [[ -v \"a\" ]]", "a=1; unset a", "a=${| REPLY=1; }; echo $a", "TEXTDOMAIN=a; histchars=; run",
      "a=1; sh -c \"echo \\${a}\"", "a=1; cat <<E\n$a\nE", "a=1; echo `echo \\$a`",
      "a=1 run", "export a=1; run", "a=1; export a; run", "declare -x a=1; run",
      "set -a; a=1; run", "set -eu -o pipefail -o allexport; a=1; run", "set +e -ua -- b; a=1; run",
      "PATH=/bin; run", "IFS=,; run", "_a=1; run", "a=1; run a", "read -r a b; echo $a",
      "for a in 1 2; do run; done", "local_a=1; eval \"$x\"; run", "a=1; echo ${!b}",
      "f() { local -n r=$1; r=1; }; f a; run",
      // コマンド名が展開で決まれば、宣言かもしれない。
       "k=export; a=1; $k a; run", "k=export; $k a=1; a=2; run", "k=dd; a=1; $k a; run",
      // 呼び出し先では、ローカル変数が見える。
       "f() { local a=1; g; }; g() { echo $a; }; f", "f() { local a=1; run g; }; g() { echo $a; }; f",
      "f() { local a=1; trap 'g 1' EXIT; }; g() { echo $a; }; f", "f() { local a=1; \"$1\"; }; g() { echo $a; }; f g",
      "f() { local a; g; echo $a; }; g() { a=1; }; f", "f() { local a rest; read -r a rest; echo $a; }; f",
      // 定義だけのファイルは、他のファイルから読み込まれる。
       "a=1", "a=1\nif [ -z \"$b\" ]; then b=2; fi\nf() { echo $b; }", "a=1; . ./unknown.sh; run",
      "a=1; \\. ./unknown.sh; run",
      // ローカル変数の宣言より前か、宣言されるとは限らなければ、グローバル変数を参照しうる。
       "a=1; f() { local a=$a; echo $a; }; f", "a=1; f() { local a=2 b=$a; echo $a $b; }; f",
      "a=1; f() { local a=2 & echo $a; }; f", "a=1; f() { echo $a; local a=2; }; f",
      "a=1; f() { if run; then local a=2; fi; echo $a; }; f", "a=1; f() { if run; then local a=2; else echo $a; fi; }; f",
      "a=1; f() { run && local a=2; echo $a; }; f", "a=1; f() { local a=2; trap 'echo $a' EXIT; }; f",
      "a=1; f() { local a=2; g; }; g() { echo $a; }; f", "g() { a=1; }; f() { local a; g; echo $a; }; f",
      // 算術式の値。
       "a=1; let b=a+1; echo $b", "a=1; let b+=a; echo $b", "a=1; let 'b=a+1'; echo $b",
      "a=1; declare -i b=a+1; echo $b", "f() { local a=1; local -i b=\"a + 1\"; echo $b; }; f",
    ] {
    assert_eq(variables("SH016", source), [], msg=source)
  }
  for
    source in [
      "declare -i b; a=1; b=a+1; echo $b", "declare -i b; a=1; b+=a; echo $b", "f() { b=a+1; }; declare -i b; a=1; f; echo $b",
      "f() { local -i b; local a=1; b=a+1; echo $b; }; f",
    ] {
    assert_eq(variables("SH016", source), [], msg=source)
  }
  assert_eq(
    variables("SH016", "integer b; a=1; b=a+1; echo $b; run", dialect=Zsh),
    [],
  )
  assert_eq(variables("SH016", "a=1; declare b=a; echo $b"), ["a"])
  assert_eq(variables("SH016", "declare -i c=1; a=1; b=a; echo $b $c"), ["a"])
  // dash の `local a` は、外側の値を引き継ぐ。
  let inherited = "a=1; f() { local a; echo $a; }; f"
  assert_eq(variables("SH016", inherited), ["a"])
  assert_eq(variables("SH016", inherited, dialect=Posix), [])
}

///|
test "SH017 undefined-variable" {
  for
    source, expected in {
      "echo $a": ["$a"],
      "echo $a $a": ["$a"],
      "echo ${a%x}": ["a"],
      "((a > 1)); run": ["a"],
      "echo `echo \\$a`": ["\\$a"],
      "f() { local a=1; echo $a; }; f; echo $a": ["$a"],
      "f() { local a=1; echo $a; }; g() { echo $a; }; f; g": ["$a"],
      "a=x true; echo $a": ["$a"],
      "a=x export b; echo $a": ["$a"],
      "f() { a=x true; echo $a; }; f": ["$a"],
      "f() { a=x true; }; f; echo $a": ["$a"],
      "f() { echo $a; }; a=x true; f": ["$a"],
      "f() { echo $a; }; g() { :; }; a=x g; f": ["$a"],
      "a=x \"$b\"; echo $a; b=1": ["$a"],
      "echo $output": ["$output"],
      "mapfile -d a <x; echo $a": ["$a"],
      "read -p a b; echo $a $b": ["$a"],
      "trap 'echo $a' INT; echo $a": ["$a"],
      "trap 'echo --a a b=1' EXIT; echo $a $b": ["$a", "$b"],
      "trap 'a=1 b' EXIT; echo $a": ["$a"],
      // 引用したオプションは、変数の名前ではない。
      "mapfile \"-t\" b; echo $a": ["$a"],
      "read '-r' -\"p\" x b; echo $a": ["$a"],
      "declare \"-A\" b; echo $a": ["$a"],
      "coproc a b; echo $a": ["$a"],
    } {
    assert_eq(variables("SH017", source), expected, msg=source)
  }
  for
    source in [
      "a=1; echo $a", "echo $HOME $1 $? $@", "echo ${a:-1}", "echo ${a+x}", "[ -n \"${a-}\" ] && echo $a",
      ": ${a:=1}; echo $a", "read -r a; echo $a", "while getopts x a; do echo $a; done",
      "for a in 1; do echo $a; done", "for ((a = 0; a < 1; a++)); do echo $a; done",
      "mapfile -t a <x; echo ${a[0]}", "run | readarray a; echo $a", "printf -v a x; echo $a",
      "exec {a}>x; echo $a", "a+=1; echo $a", "a[0]=1; echo $a", "((a[0] = 1)); echo $a",
      "read -raa; echo $a", "read -r -a \"a\" -d x; echo $a", "printf -va x; echo $a",
      "mapfile -t \"a\" <x; echo $a", "mapfile -t \"$1\" <x; echo $a", "mapfile -d '' a <x; echo $a",
      "trap 'a=1' INT; echo $a", "trap \"((a++))\" INT; echo $a", "trap -- 'b; read -r a' INT; echo $a",
      "trap \"a=\\$b; c=$d\" INT; d=1; echo $a $c", "trap $'a=1' INT; echo $a", "trap 'eval \"$b\"' INT; echo $a",
      "f() { trap 'a=1' INT; }; echo $a", "read \"-raa\"; echo $a", "read -r \"a[0]\"; echo $a",
      "declare \"a\"; echo $a", "coproc a { b; }; echo ${a[0]} $a_PID", "wait -n -p a; echo $a",
      "wait -np \"a\" 1; echo $a", "[[ -v \"a\" ]] && echo $a", "[ -v 'a' ] && echo $a",
      "let a=1; echo $a", "wait -p a; echo $a", "echo $http_proxy", "eval a=1; echo $a",
      "awk '{ print $a }'; run", "map[key]=1; echo ${map[key]}", "echo $((16#ff + 0xff))",
      "read -r \"$1\"; echo $a", "export \"$1=x\"; echo $a", ". ./unknown.sh; echo $a",
      "f() { local a=1; g; }; g() { echo $a; }; f", "f() { a=1; }; f; echo $a", "local a; echo $a",
      "cat <<'E'\n$a\nE\nrun", "cat <<$a\n$a\nrun", "f() { echo $a; }", "unset a; run",
      "f() { echo $a; }; g() { f; }; a=x g", "f() { echo $a; }; a=x run f", "f() { echo $a; }; a=x \"$1\"",
      "f() { echo $a; }; a=x . ./lib.sh", "declare -p a; run", "f() { echo $a; }; a=x f",
      "f() { echo $a; }; g() { a=x f; }; g", "ab\\\n1c=(x y); echo $ab1c", "a+\\\n=(x); echo $a",
      // コマンド名が展開で決まれば、引数は代入か宣言かもしれない。
       "k=local; f() { $k a=\"$HOME/x\" b; echo $a $b; }; f", "k=export; \"$k\" \"a=1\" b+=2; echo $a $b",
      "k=declare; command ${k} a[0]=1; echo $a", "$(k) -r a=1; echo $a", "\"local\" a=1; echo $a",
      "k=export; $k a\\\nb=1; echo $ab", "k=local; f() { $k a=1; g; }; g() { echo $a; }; f",
      "k=read; $k -r a; echo $a",
      // 変数の名前も展開で決まれば、どの変数に代入するかわからない。
       "k=export; $k \"$n=1\"; echo $a", "$K ${n}_x+=1; echo $a", "k=declare; $k \"$n[0]\"=1; echo $a",
      "$K \"$n\"=1; echo $a", "k=declare; $k \"${n}[$i]=1\"; echo $a", "k=local; f() { $k \"$n\"; echo $a; }; f",
      "k=read; $k -r \"$n\"; echo $a", "$K export \"$n\"; echo $a", "$K \"local\" a=1; echo $a",
      // コマンド名になる変数の値が、1 つでも宣言か、静的に決まらない。
       "k=dd; k=local; $k a=1; echo $a", "$k a=1; k=local; echo $a", "k=dd; k=$1; $k a=1; echo $a",
      "for k in dd; do $k a=1; done; echo $a", "k=dd; k+=x; $k a=1; echo $a", "k=(dd); $k a=1; echo $a",
      "k='command export'; $k a=1; echo $a", "k=${K:-dd}; $k a=1; echo $a", "k=dd; ${k:-local} a=1; echo $a",
      // 最初の引数の宣言は、コマンド名が空か `command` なら実行される。
       "k=; $k export \"$n\"; echo $a", "k=dd; k=; $k export a=1; echo $a", "k=command; $k export \"$n\"; echo $a",
      "\"command\" export \"$n\"; echo $a",
      // 展開の中の `/` は、パスの区切りではない。
       "k=export; ${k//z/} a=1; echo $a", "k=export; \"${k/z/}\" a=1; echo $a", "$(run /x) a=1; echo $a",
      // `$'...'` の中のエスケープは、復号しない。
       "k=$'ex\\x70ort'; $k a=1; echo $a", "$'ex\\x70ort' a=1; echo $a", "k=$'export'; $k a=1; echo $a",
      "$K $'a=x\\ty'; echo $a",
      // `printf -v` と `wait -p` は、オプションの値の変数に代入する。
       "k=printf; $k -v \"$n\" x; echo $a", "k=printf; $k -v\"$n\" x; echo $a", "k=printf; $k -v a x; echo $a",
      "k=printf; $k -va x; echo $a", "k='printf -v'; $k a x; echo $a", "k=command; $k printf -v \"$n\" x; echo $a",
      "\"printf\" -v \"$n\" x; echo $a", "k=wait; $k -np \"$n\"; echo $a", "k=wait; $k -p a; echo $a",
      // コマンド名になる変数を、別の宣言かもしれないコマンドが変える。
       "k=echo; $K k=1; $k a=1; echo $a", "j=export; k=echo; $k a=1; $j k=local; echo $a",
      "i=export; j=echo; k=echo; $k a=1; $j k=1; $i j=1; echo $a",
      // 値は、タブと改行でも分割される。
       "k=\"export\tb=1\"; $k a=1; echo $a", "k='command\nexport'; $k a=1; echo $a",
      "k=command; $k \"$C\" a=1; echo $a", "k='command -p'; $k export a=1; echo $a",
    ] {
    assert_eq(variables("SH017", source), [], msg=source)
  }
  for
    source in [
      "k=local; f() { $k b=$a; }; f", "$K --a=1 -a 1a=1 a-b=1 a.b; echo $a", "\"$K/tool\" a=1; echo $a",
      "run a=1; echo $a",
      // コマンド名になる変数の値が、すべて宣言ではない。
       "k=dd; $k a=1; echo $a", "k='sudo dd'; \"${k}\" a; echo $a", "$k a=1; k=dd; echo $a",
      "f() { local k; k=\"dd\"; $k a=1; echo $a; }; f", "k=dd; $k \"$N=1\" \"$N\"; echo $a",
      "\"dd\" a=1; echo $a", "k=printf; $k \"$N\"; echo $a", "k=dd; $\\\nk a=1; echo $a",
      "k=echo; $k export \"$N\" \"$N=1\" a=1; echo $a", "\"echo\" export \"$N\" a=1; echo $a",
      "k=$'dd'; $k a=1; echo $a", "${K//z/}/tool a=1; echo $a", "$K'/tool' a=1; echo $a",
      // `printf` と `wait` の、オプションの値ではない引数。
       "k=printf; $k '%s' \"$N=1\"; echo $a", "k=printf; $k a=1; echo $a", "k=printf; $k -v b \"$N=1\" a; echo $a",
      "k=printf; $k -- -v a; echo $a", "k=wait; $k \"$N\" a; echo $a", "k=command; $k printf \"$N=1\"; echo $a",
      // 代入しないコマンドの引数は、コマンド名になる変数も変えない。
       "k=echo; $k k=1; $k a=1; echo $a", "j=echo; k=echo; $j k=1; $k j=1; $k a=1; echo $a",
      // 変数の名前になりえないか、宣言とは考えにくい引数。
       "$K \"$N\" \"$N:b=1\" \"--b=$N\" \"$N[b]\"; echo $a",
    ] {
    assert_eq(variables("SH017", source), ["$a"], msg=source)
  }
  for dialect in ([Posix, Bats, Zsh] : Array[@syntax.Dialect]) {
    // shebang のない Zsh のファイルは、読み込まれるものとみなされる。
    let source = "#!/bin/zsh\nk=local; f() { $k a=1; echo $a $b; }; f"
    assert_eq(variables("SH017", source, dialect~), ["$b"])
  }
  assert_eq(variables("SH017", "f() { local a\\\nb=1; }; f; echo $ab"), ["$ab"])
  // 特殊組み込みコマンドの前の代入は、POSIX では後に残る。
  assert_eq(variables("SH017", "a=x export b; echo $a", dialect=Posix), [])
  assert_eq(variables("SH017", "a=x true; echo $a", dialect=Posix), ["$a"])
}

///|
test "SH018 lost-assignment" {
  for
    source, expected in {
      "a=0; run | while read -r x; do a=$((a + 1)); done; echo $a": ["a"],
      "run | read -r a; echo $a": ["a"],
      "run | read -r a; [ -v a ]": ["a"],
      "run | read -r a; trap 'a=1' EXIT; echo $a": ["a"],
      "run | read -r a; trap 'unset a' EXIT; echo $a": ["a"],
      "run | read -r a; unset -f a; echo $a": ["a"],
      "run | read -r a; unset \"-f\" a; echo $a": ["a"],
      "trap 'shopt -s lastpipe' EXIT; run | read -r a; echo $a": ["a"],
      "run | read -r \"a\"; echo $a": ["\"a\""],
      "run | while read -r x; do ((a++)); done; echo $a": ["a"],
      "f() { run | read -r a; echo $a; }": ["a"],
      "{ run | read -r a; echo $a; } | cat": ["a"],
      "shopt -s lastpipe; shopt -u lastpipe; run | read -r a; echo $a": ["a"],
      "run | read -r a; echo $a; shopt -s lastpipe; run | read -r b; echo $b": [
        "a",
      ],
      "(shopt -s lastpipe); run | read -r a; echo $a": ["a"],
      "f() { shopt -s lastpipe; }; run | read -r a; echo $a": ["a"],
      "f() { shopt -s lastpipe; }; run | read -r a; echo $a; f": ["a"],
      "f() { shopt -s lastpipe; }; (f); run | read -r a; echo $a": ["a"],
      "f() (shopt -s lastpipe); f; run | read -r a; echo $a": ["a"],
      "shopt -s lastpipe; a=1 | cat; echo $a": ["a"],
      "shopt -s lastpipe; a=1 | b=1 | cat; echo $a $b": ["a", "b"],
      "shopt -s lastpipe; run | { a=1 | cat; echo $a; }": ["a"],
      "shopt -s lastpipe; a=1 | echo $a; echo $a": ["a"],
      // 他のサブシェルの中の代入では、上書きされない。
      "run | a=1; (a=2); echo $a": ["a"],
      "run | a=1; (a=2; echo $a); echo $a": ["a"],
      "run | a=1; b=$(a=2); echo $a": ["a"],
      "run | a=1; run <(a=2); echo $a": ["a"],
      "{ run | a=1; (a=2); echo $a; } | cat": ["a"],
      "run | a=1; a=2 & echo $a": ["a"],
      "run | a=1; b && a=2 \\\n& echo $a": ["a"],
      "run | a=1; { a=2; echo $a; } & echo $a": ["a"],
      "run | a=1; coproc { a=2; }; echo $a": ["a"],
      "run | a=1 & echo $a": ["a"],
      "shopt -s lastpipe & run | read -r a; echo $a": ["a"],
      "(run | a=1; (a=2); echo $a)": ["a"],
      // ジョブ制御が有効なら、`lastpipe` は効果がない。
      "set -m; shopt -s lastpipe; run | read -r a; echo $a": ["a"],
      "shopt -s lastpipe; set -o monitor; run | read -r a; echo $a": ["a"],
      "shopt -s lastpipe; set -m; (set +m); run | read -r a; echo $a": ["a"],
      "shopt -s lastpipe; set -m; f() { set +m; }; run | read -r a; echo $a": [
        "a",
      ],
      // `lastpipe` が有効なら、最後のコマンドでの変更は以降にも影響する。
      "shopt -s lastpipe; b | set -m; run | read -r a; echo $a": ["a"],
      "shopt -s lastpipe; b | shopt -u lastpipe; run | read -r a; echo $a": [
        "a",
      ],
      // コマンド置換は、ジョブ制御を引き継ぐ。
      "shopt -s lastpipe; set -m; b=$(run | read -r a; echo $a)": ["a"],
    } {
    assert_eq(variables("SH018", source), expected, msg=source)
  }
  for option in ["-u lastpipe", "lastpipe", "-s extglob"] {
    let source = "shopt \{option}; run | read -r a; echo $a"
    assert_eq(variables("SH018", source), ["a"], msg=source)
  }
  for
    source in [
      "run | while read -r a; do echo $a; done", "run | { read -r a; echo $a; }",
      "run | a=1; (a=2; echo $a)", "(run | a=1; a=2; echo $a)", "run | a=1; b & a=2; echo $a",
      "run | a=1; { a=2; echo $a; } &", "{ run | a=1; a=2; echo $a; } &", "run | a=1; (a=2); a=3; echo $a",
      "run | read -r a; a=1; echo $a", "run | read -r a; unset a", "run | read -r a; unset a; echo $a",
      "run | read -r a; unset -v \"a\"; echo $a", "a=1; echo $a", "while read -r a; do :; done < <(run); echo $a",
      "shopt -s lastpipe; run | read -r a; echo $a", "shopt -s lastpipe; (shopt -u lastpipe); run | read -r a; echo $a",
      "f() { run | read -r a; echo $a; }; shopt -s lastpipe; f", "f() { shopt -s lastpipe; }; f; run | read -r a; echo $a",
      "f() { g; }; g() { shopt -s lastpipe; }; f; run | read -r a; echo $a", "shopt -s lastpipe; a=1 | read -r a; echo $a",
      "run | read -r a; for a in 1; do echo $a; done", "run | f; f() { a=1; }; echo $a",
      "! a=1; echo $a", "a=1; run | while read -r a; do :; done; echo $a", "a=1 run | b; echo $a",
      // コマンド名が展開で決まれば、代入とは限らない。
       "a=1; f() { run | $k a; echo $a; }; f", "run | $k a=1; echo $a", "run | read -r a; $k a=1; echo $a",
      "shopt -s lastpipe; set -m; set +m; run | read -r a; echo $a", "shopt -s lastpipe; set x -m; run | read -r a; echo $a",
      "shopt -s lastpipe; f() { set +m; }; set -m; f; run | read -r a; echo $a",
      "set -m; f() { set +m; }; f; shopt -s lastpipe; run | read -r a; echo $a",
      "shopt -s lastpipe; set -m | b; run | read -r a; echo $a", "shopt -s lastpipe; b | (set -m); run | read -r a; echo $a",
      // サブシェルでは、ジョブ制御が無効になる。
       "shopt -s lastpipe; set -m; (run | read -r a; echo $a)", "shopt -s lastpipe; set -m; run | { b | read -r a; echo $a; }",
      "shopt -s lastpipe; set -m; { run | read -r a; echo $a; } &",
    ] {
    assert_eq(variables("SH018", source), [], msg=source)
  }
}

///|
test "variables in sourced files" {
  let main = "#!/bin/bash\n. \"$(dirname \"$0\")/../lib/a.sh\"\nunused=1\nused=1\necho $a $b $c\n"
  let sources : Map[String, String?] = {
    "lib/a.sh": Some("a=1; source ./b.sh\nf() { echo $used; }"),
    "lib/b.sh": Some("b=1; source a.sh"),
  }
  assert_eq(variables("SH016", main, sources~), ["unused"])
  assert_eq(variables("SH017", main, sources~), ["$c"])
  for
    lines, expected in {
      ". ./x.sh": ["bin/x.sh"],
      ". lib/x.sh; . \"$dir\"/y.sh; . \"${BASH_SOURCE%/*}/../../../z.sh\"": [
        "bin/lib/x.sh", "bin/y.sh", "../../z.sh",
      ],
      "# shellcheck source=../x.sh\n. \"$x\"": ["x.sh"],
      "# shellcheck source=/dev/null\n. ./x.sh": [],
      ". /etc/x; . \"$x\"; . <(run); . ~/x; . \"a$x\"; . \"$x.sh\"": [],
      ". ./main.sh": [],
    } {
    let source = "\{lines}\necho $a"
    let missing = run(source, _ => true, filename="bin/main.sh").missing_sources
    assert_eq(missing, expected, msg=lines)
  }
  for
    filename, expected in {
      "//server/share/main.sh": ["//server/share/lib.sh"],
      "/share/main.sh": ["/share/lib.sh"],
      "C:/share/main.sh": ["C:/share/lib.sh"],
      "C:/main.sh": ["C:/lib.sh"],
    } {
    let source = ". ./lib.sh; . ./main.sh; echo $a"
    let missing = run(source, _ => true, filename~).missing_sources
    assert_eq(missing, expected, msg=filename)
  }
  // ルートの親は、それ自身とする。
  for
    filename, expected in {
      "/share/main.sh": ["/lib.sh"],
      "C:/share/main.sh": ["C:/lib.sh"],
      "share/main.sh": ["../lib.sh"],
    } {
    let source = ". ../../lib.sh; echo $a"
    let missing = run(source, _ => true, filename~).missing_sources
    assert_eq(missing, expected, msg=filename)
  }
  // SH018 と SH022 の結果も、読み込むファイルによって変わる。
  for
    code, source in {
      "SH018": ". ./x.sh; run | read -r a; echo $a",
      "SH022": ". ./x.sh; a = 1; echo $a",
    } {
    // 他の理由で変数の有無を断定できない場合を含む。
    for source in [source, "eval b; \{source}"] {
      let lint = sources => {
        run(
          source,
          enabled => enabled == code,
          filename="bin/main.sh",
          sources~,
        )
      }
      let report = lint(Map([]))
      assert_eq(report.diagnostics.length(), 0, msg=source)
      assert_eq(report.missing_sources, ["bin/x.sh"], msg=source)
      for content, expected in { "shopt -s lastpipe; a() { :; }": 0, "b=1": 1 } {
        let report = lint(Map([("bin/x.sh", Some(content))]))
        assert_eq(report.diagnostics.length(), expected, msg=source)
        assert_eq(report.missing_sources, [], msg=source)
      }
    }
  }
  // `lastpipe` を無効にするかもしれないファイルも要求する。
  let source = "shopt -s lastpipe; . ./x.sh; run | read -r a; echo $a"
  let report = run(source, code => code == "SH018", filename="bin/main.sh")
  assert_eq(report.diagnostics.length(), 0)
  assert_eq(report.missing_sources, ["bin/x.sh"])
  for
    content, expected in {
      "shopt -u lastpipe": ["a"],
      "f() { shopt -u lastpipe; }": [],
      "b=1": [],
    } {
    let sources : Map[String, String?] = { "bin/x.sh": Some(content) }
    assert_eq(variables("SH018", source, sources~), expected, msg=content)
  }
  // 読み込むファイルでの代入は、`source` の位置で行われる。
  for
    content, cases in {
      "a=2": {
        "run | read -r a; . ./x.sh; echo $a": [],
        "run | read -r a; echo $a; . ./x.sh": ["a"],
        "run | read -r a; . ./x.sh | cat; echo $a": ["a"],
        "{ run | read -r a; . ./x.sh; echo $a; } | cat": [],
        ". ./x.sh; run | a=1; echo $a": ["a"],
        ". ./x.sh; run | a=1; . ./x.sh; echo $a": [],
        ". ./x.sh; run | a=1; (. ./x.sh); echo $a": ["a"],
        "run | a=1; . ./x.sh & echo $a": ["a"],
        "f() { . ./x.sh; }; run | read -r a; echo $a": ["a"],
      },
      ". ./y.sh": { "run | read -r a; . ./x.sh; echo $a": [] },
      "(. ./y.sh); . ./y.sh; . ./x.sh": {
        ". ./x.sh; run | a=1; . ./x.sh; echo $a": [],
      },
      "(a=2)": { "run | a=1; . ./x.sh; echo $a": ["a"] },
      "run | a=2": { "run | read -r a; . ./x.sh; echo $a": ["a"] },
      "f() { a=2; }": { "run | read -r a; . ./x.sh; echo $a": ["a"] },
      "run | read -r a; echo $a": { ". ./x.sh": [] },
    } {
    let sources : Map[String, String?] = {
      "bin/x.sh": Some(content),
      "bin/y.sh": Some("a=2"),
    }
    for source, expected in cases {
      let message = "\{content} / \{source}"
      assert_eq(variables("SH018", source, sources~), expected, msg=message)
    }
  }
  // 同じファイルの 2 回目からの読み込みも、その位置での状態に従う。
  for
    content, cases in {
      "shopt -u lastpipe": {
        ". ./x.sh; shopt -s lastpipe; . ./x.sh; run | read -r a; echo $a": ["a"],
      },
      "f": {
        ". ./x.sh; f() { shopt -s lastpipe; }; . ./x.sh; run | read -r a; echo $a": [],
      },
      "b | read -r a": {
        ". ./x.sh; shopt -s lastpipe; c | a=1 | d; . ./x.sh; echo $a": [],
        ". ./x.sh; c | a=1; . ./x.sh; echo $a": ["a"],
      },
    } {
    let sources : Map[String, String?] = { "bin/x.sh": Some(content) }
    for source, expected in cases {
      let message = "\{content} / \{source}"
      assert_eq(variables("SH018", source, sources~), expected, msg=message)
    }
  }
  // 読み込む関数ごとに、ローカル変数が作られる。
  let sources : Map[String, String?] = {
    "bin/x.sh": Some("local a=1; . ./y.sh; h() { . ./x.sh; }"),
    "bin/y.sh": Some("local b=1; . ./x.sh"),
  }
  let load = ". ./x.sh; echo $a $b"
  assert_eq(
    variables("SH017", "f() { \{load}; }; g() { \{load}; }; f; g", sources~),
    [],
  )
  assert_eq(
    variables("SH017", "f() { \{load}; }; g() { echo $a; }; f; g", sources~),
    ["$a"],
  )
  // 存在しないか、構文エラーのあるファイルに何があるかは判断できない。
  for content in [None, Some("if")] {
    let sources = Map([("bin/x.sh", content)])
    assert_eq(variables("SH017", ". ./x.sh\necho $a", sources~), [])
  }
}

///|
test "SH019 local-outside-function" {
  assert_eq(check("SH019", "local a=1"), ["local a=1"])
  assert_eq(check("SH019", "if a; then local b; fi"), ["local b"])
  assert_eq(check("SH019", "f() { local a; if b; then local c; fi; }"), [])
}

///|
test "SH020 unreachable-command" {
  for
    source, expected in {
      "exit 1; a; b": ["a"],
      "f() { return; a; }": ["a"],
      "if a; then exit; b; fi": ["b"],
      "exit; f() { a; }": ["f() { a; }"],
      "exit -- 1; a": ["a"],
    } {
    assert_eq(check("SH020", source), expected)
  }
  for
    source in [
      "a || exit 1; b", "if a; then exit; fi; b", "return; a", "(exit 1); a", "exit & a",
      "case a in b) exit ;; c) d ;; esac", "a; exit", "exit 1 2\na", "exit -- 1 2\na",
      "f() { return 1 2; a; }", "exit 0 < b\na", "f() { return > b; a; }",
    ] {
    assert_eq(check("SH020", source), [], msg=source)
  }
}

///|
test "SH021 dollar-assignment" {
  assert_eq(check("SH021", "$a=1"), ["$a ?> a=1"])
  assert_eq(check("SH021", "$a=\"$b\""), ["$a ?> a=\"$b\""])
  for
    source in ["a=1", "$a", "$a b=1", "echo $a=1", "$1=2", "\"$a\"=1", "$a==1"] {
    assert_eq(check("SH021", source), [], msg=source)
  }
}

///|
test "SH022 spaced-assignment" {
  assert_eq(check("SH022", "a = 1; echo $a"), ["a ="])
  assert_eq(check("SH022", "a =1; echo ${a:-}"), ["a =1"])
  for
    source in [
      "a=1; echo $a", "[ a = b ]", "test = b", "a == b; echo $a", "a b = c; echo $a",
      "./a = b; echo $a", "[[ a = b ]]; echo $a", "count = 1 file; echo $count",
      "grep = input.txt", "a() { :; }; a = 1; echo $a",
    ] {
    assert_eq(check("SH022", source), [], msg=source)
  }
}

///|
test "Bats tests" {
  let source = "@test \"a b\" {\n  local x=1\n  cd /tmp\n  run f\n  echo $status $y\n}\nf() { :; }"
  assert_eq(check("SH019", source, dialect=Bats), [])
  assert_eq(check("SH005", source, dialect=Bats), [])
  assert_eq(variables("SH016", source, dialect=Bats), ["x"])
  assert_eq(variables("SH017", source, dialect=Bats), ["$y"])
  let sources : Map[String, String?] = { "bin/helper.bash": Some("y=1") }
  assert_eq(
    variables("SH017", "load helper\n\{source}", dialect=Bats, sources~),
    [],
  )
}

///|
test "Zsh" {
  // 変数の値は分割されない。コマンド置換の結果は分割される。
  for code in ["SH001", "SH003", "SH018", "SH019"] {
    let source = "a $b $@ ${c[@]}; local d; e | read -r d; echo $d"
    assert_eq(check(code, source, dialect=Zsh), [])
  }
  for
    code, cases in {
      "SH002": {
        "a $(b)": ["$(b) ?> a \"$(b)\""],
        // Zsh 5.10 の `${ ...; }` の結果は、`$(...)` と違って分割されない。
        "a ${ b; } ${| b; }": [],
        "a=($(b))": [],
        "a=($(b)c)": ["$(b) ?> a=(\"$(b)\"c)"],
        "a=(b $(c))": ["$(c) ?> a=(b \"$(c)\")"],
        "compadd -- $(a)": [],
        "compadd a$(b)": ["$(b) ?> compadd a\"$(b)\""],
      },
      "SH005": {
        "cd a\nb": ["cd a ?> cd a || return\nb"],
        "#!/bin/zsh\ncd a\nb": ["cd a ?> #!/bin/zsh\ncd a || exit\nb"],
        "if [[ a ]] {\ncd b\nc\n}": [
          "cd b ?> if [[ a ]] {\ncd b || return\nc\n}",
        ],
        "if (cd a) b; c": [],
        "while { cd a } { b }": [],
        "setopt err_exit\ncd a\nb": [],
        "set -e\na=$(cd b; c)": [],
        "cd -q /\na": [],
      },
      "SH006": {
        "read a": ["read ?> read -r a"],
        "read -A a": ["read ?> read -r -A a"],
        "read -q": [],
        "read -k1 a": [],
        "read -rs \"a?b\"": [],
      },
      "SH007": {
        "for x in $(ls); do a; done": ["$(ls)"],
        "for x in ${ ls; }; do a; done": [],
      },
      "SH009": {
        "[ a == b ]": ["== => [ a = b ]"],
        "[[ a == b ]]": [],
        "[ a \"==\" b ]": [],
      },
      "SH012": {
        "integer a=$(b)": ["a=$(b)"],
        "local a=$b": [],
        "local a=${$(b)}": ["a=${$(b)}"],
        "local a=${${c:-$(b)}%d}": ["a=${${c:-$(b)}%d}"],
        "local a=$c[$(b)]": ["a=$c[$(b)]"],
        "local a==(b)": [],
      },
      "SH013": {
        "rm -rf $a/*": ["$a/*"],
        "rm -rf $1/*": ["$1/* ?> rm -rf \"${1:?}\"/*"],
        "rm -rf \"$a\"/*": ["\"$a\"/* ?> rm -rf \"${a:?}\"/*"],
        "rm -rf $@/*": ["$@/*"],
        "rm -rf \"${a[1]}\"/*": ["\"${a[1]}\"/* ?> rm -rf \"${a[1]:?}\"/*"],
        "rm -rf ${a[1,2]}/*": ["${a[1,2]}/*"],
        "rm -rf \"${@:?}\"/*": ["\"${@:?}\"/*"],
        "rm -rf $a[1]/*": ["$a[1]/*"],
        "rm -rf $a[@]/*": ["$a[@]/*"],
      },
      "SH020": { "() { return\na }": ["a"] },
      "SH021": { "$a=1": ["$a ?> a=1"] },
      "SH022": { "a = 1; echo $a": ["a ="], "a =b; echo $a": [] },
    } {
    for source, expected in cases {
      assert_eq(check(code, source, dialect=Zsh), expected, msg=source)
    }
  }
}

///|
/// 引用しない `$a` が複数の引数になるのは、配列のときだけ。
test "SH013 Zsh shapes" {
  let paths = ["$a/*", "${a}/*", "${a:?}/*", "${a[1,2]}/*", "${a[1,2]:?}/*"]
  // 報告しない、`:?` への修正を付ける、診断だけ。
  let scalar = ["$a/* fix", "${a}/* fix", "${a[1,2]}/* fix"]
  let array = paths
  let associative = ["$a/*", "${a}/*", "${a:?}/*", "${a[1,2]}/* fix"]
  let any_array = ["$a/*", "${a}/*", "${a:?}/*", "${a[1,2]}/*"]
  let unknown = ["$a/*", "${a}/*", "${a[1,2]}/*"]
  for
    source, expected in {
      "a=(b \"\"); @": array,
      "a=(); a+=(b); @": array,
      "typeset -a a; @": array,
      "local -Ua a=(b); @": array,
      "set -A a b c; @": array,
      "typeset -A a; @": associative,
      "typeset -A a=(b c); @": associative,
      "typeset -A a; a=(b c); @": any_array,
      "a=(b \"\"); @; unset a; typeset -A a": any_array,
      "typeset -A a; a=(b c); a=(d e); @": any_array,
      "typeset -A a; a=(b c); a=d; @": unknown,
      "a=b; @": scalar,
      "a=$1; a+=b; @": scalar,
      "typeset a=b; @": scalar,
      "for a in b; do @; done": scalar,
      "f() { local a; a=$1; @ }": scalar,
      "@": unknown,
      "a+=b; @": unknown,
      "a[1]=b; @": unknown,
      "read a; @": unknown,
      "a=b; eval c; @": unknown,
      "a=b; a=(c); @": unknown,
      "typeset -a a; a=b; @": unknown,
      "if b; then a=c; else a=(d); fi; @": unknown,
      // 他の関数のローカル変数は、呼び出す関数でだけ見える。
      "f() { local a=(b) }; g() { local a=c; @ }": scalar,
      "f() { local -a a }; a=c; @": scalar,
      "f() { local a=(b); g }; g() { @ }": array,
      "f() { local a=(b); g }; g() { @ }; a=c": unknown,
      "f() { a=(b) }; a=c; @": unknown,
    } {
    let actual = []
    for path in paths {
      let code = source.replace(old="@", new="rm -rf \{path}")
      for diagnostic in check("SH013", code, dialect=Zsh) {
        actual.push(
          if diagnostic.contains(" ?> ") {
            "\{path} fix"
          } else {
            path
          },
        )
      }
    }
    assert_eq(actual, expected, msg=source)
  }
  // 引用すると、1 つの引数に結合される。
  for path in ["\"${a:?}\"/*", "\"${a[1,2]:?}\"/*"] {
    assert_eq(check("SH013", "a=(b); rm -rf \{path}", dialect=Zsh), [])
  }
  // 読み込むファイルの代入も調べる。
  let source = "source ./x.zsh; rm -rf ${a:?}/*"
  let lint = sources => {
    run(
      source,
      code => code == "SH013",
      dialect=Zsh,
      filename="bin/main.zsh",
      sources~,
    )
  }
  assert_eq(lint(Map([])).missing_sources, ["bin/x.zsh"])
  assert_eq(lint({ "bin/x.zsh": Some("a=(b)") }).diagnostics.length(), 1)
  assert_eq(lint({ "bin/x.zsh": Some("a=b") }).diagnostics.length(), 0)
}

///|
/// `KSH_ARRAYS` が有効なら、引用も添字もない `$a` は先頭の要素だけになる。
test "SH013 Zsh KSH_ARRAYS" {
  let paths = [
    "$a/*", "${a}/*", "${a:?}/*", "${a[@]:?}/*", "${a[0,1]:?}/*", "${a[0]:?}/*",
    "$a[1]/*", "$@/*",
  ]
  let all = ["${a[@]:?}/*", "${a[0,1]:?}/*"]
  let on = ["$a/* fix", "${a}/* fix", ..all, "$@/*"]
  let off = ["$a/*", "${a}/*", "${a:?}/*", ..all, "$a[1]/*", "$@/*"]
  let unknown = ["$a/*", "${a}/*", ..all, "$a[1]/*", "$@/*"]
  for
    source, expected in {
      "@": off,
      "setopt KSH_ARRAYS; @": on,
      "setopt err_exit ksharrays; @": on,
      "set -o ksharrays; @": on,
      "unsetopt NO_KSH_ARRAYS; @": on,
      "emulate -L ksh; @": on,
      "emulate ksh -c b; @": off,
      "@; setopt KSH_ARRAYS": off,
      "setopt KSH_ARRAYS; unsetopt KSH_ARRAYS; @": off,
      "setopt KSH_ARRAYS; setopt NO_KSH_ARRAYS; @": off,
      "setopt KSH_ARRAYS; set +o ksharrays; @": off,
      "setopt KSH_ARRAYS; set -o noksharrays; @": off,
      "setopt KSH_ARRAYS; emulate zsh; @": off,
      // 引用した名前。
      "setopt KSH_ARRAYS; unsetopt 'KSH_ARRAYS'; @": off,
      "setopt KSH_ARRAYS; unsetopt \"KSH\"_\\ARRAYS; @": off,
      "setopt KSH_ARRAYS; set '+o' \"ksharrays\"; @": off,
      "setopt KSH_ARRAYS; emulate 'zsh'; @": off,
      // サブシェルの中の変更は、外側に影響しない。
      "(setopt KSH_ARRAYS); @": off,
      "(setopt KSH_ARRAYS; @)": on,
      "setopt KSH_ARRAYS; (unsetopt KSH_ARRAYS); @": on,
      // 実行されるとは限らない。
      "if b; then setopt KSH_ARRAYS; fi; @": unknown,
      "if b; then setopt KSH_ARRAYS; @; fi": on,
      "b && setopt KSH_ARRAYS; @": unknown,
      "f() { setopt KSH_ARRAYS }; f; @": unknown,
      // 関数は、呼び出したときの状態で実行する。
      "f() { @ }; setopt KSH_ARRAYS; f": unknown,
      "f() { emulate -L zsh; @ }; setopt KSH_ARRAYS; f": off,
      "setopt KSH_ARRAYS; f() { b }; @": on,
    } {
    let actual = []
    for path in paths {
      let code = "a=(b); " + source.replace(old="@", new="rm -rf \{path}")
      for diagnostic in check("SH013", code, dialect=Zsh) {
        actual.push(
          if diagnostic.contains(" ?> ") {
            "\{path} fix"
          } else {
            path
          },
        )
      }
    }
    assert_eq(actual, expected, msg=source)
  }
  // 文字列は、状態がわからなくても 1 つの引数になる。
  let source = "a=b; if c; then setopt KSH_ARRAYS; fi; rm -rf $a/*"
  assert_true(check("SH013", source, dialect=Zsh)[0].contains(" ?> "))
}

///|
test "Zsh variables" {
  let unused = source => variables("SH016", source, dialect=Zsh)
  let undefined = source => variables("SH017", source, dialect=Zsh)
  let body = source => "#!/bin/zsh\nf() { \{source} }\nf"
  for
    source, expected in {
      "local a=1 b": ["a", "b"],
      "local a=1; echo $#a": [],
      "local a=1; (( $+a ))": [],
      "local a=1; echo ${(f)a[1]}": [],
      "local a=1; () { echo $a }": [],
      "local a=1; >b function g { echo $a }": ["a"],
      "local a=1; >b function g { echo $a }; g": [],
      "local a=1; echo ${(P)b}": [],
      "local a; zstyle -s x y a": [],
      "local -a words reply; integer n=1": ["n"],
      "for a b in 1 2; { :; }": [],
      "1=a": [],
    } {
    assert_eq(unused(body(source)), expected, msg=source)
  }
  for
    source, expected in {
      "echo $a": ["$a"],
      "echo $+a ${+b} $path $commands[x]": [],
      "echo $((ceil(1.5)))": [],
      "read \"a?b\"; read -A c; echo $a $c": [],
      "zparseopts -D a=b; echo $b": [],
      "for a b (1 2) echo $a $b": [],
    } {
    assert_eq(undefined(body(source)), expected, msg=source)
  }
  // shebang がなければ、他のシェルから読み込まれるファイルとみなす。
  assert_eq(undefined("echo $a"), [])
  assert_eq(unused("a=1; f() { local b }"), ["b"])
}

///|
test "startup files are sourced by the shell" {
  let codes = (source : String, filename) => {
    let dialect = if source.has_prefix("#!/bin/zsh") {
      @syntax.Zsh
    } else {
      Bash
    }
    run(source, _ => true, dialect~, filename~).diagnostics.map(diagnostic => {
      diagnostic.code
    })
  }
  assert_eq(codes("echo \"$a\"", ".bashrc"), [])
  assert_eq(codes("echo \"$a\"", "bashrc"), ["SH017"])
  let source = "#!/bin/zsh\necho \"$a\""
  assert_eq(codes(source, "a.zsh"), ["SH017"])
  assert_eq(codes(source, "a.plugin.zsh"), [])
  assert_eq(codes(source, "a.zsh-theme"), [])
  let { diagnostics, .. } = run("cd a\nb", _ => true, filename="/a/.bashrc")
  assert_eq(diagnostics[0].fixes[0].title, "Add `|| return`")
}
