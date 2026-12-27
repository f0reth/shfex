///|
/// `内容 @ 該当箇所` の形にしたエラー。
fn errors(source : String, dialect : @syntax.Dialect) -> Array[String] raise {
  let parsed = @parser.parse(source, dialect)
  assert_eq(parsed.root.restore(source), source)
  parsed.errors.map(error => {
    "\{error.message} @\{error.start} \{source[error.start:error.end].to_owned().escape()}"
  })
}

///|
test "each mistake is reported once, where it can be fixed" {
  for
    source, expected in {
      // 閉じていない構文は、開始位置で報告する。
      "if a; then b": ["expected `fi` to close this @0 \"if\""],
      "while a; do\n  if b; then\n": ["expected `fi` to close this @14 \"if\""],
      "f() { a": ["expected `}` to close this @4 \"{\""],
      "echo $(a": ["expected `)` to close this @5 \"$(\""],
      "echo \"$(a \"b)": ["expected `\"` to close this @10 \"\\\"\""],
      "echo 'a": ["expected `'` to close this @5 \"'a\""],
      "echo `a": ["expected `` ` `` to close this @5 \"`\""],
      "echo ${a:-b": ["expected `}` to close this @5 \"${\""],
      "a=(b\nc": ["expected `)` to close this @2 \"(\""],
      "a[1": ["expected `]` to close this @1 \"[\""],
      "[[ a": ["expected `]]` to close this @0 \"[[\""],
      "ls @(a": ["expected `)` to close this @3 \"@(\""],
      // 予期しないトークンは、その位置で報告する。
      "fi": ["unexpected `fi` @0 \"fi\""],
      "a;; b": ["unexpected `;;` @1 \";;\""],
      "; a": ["unexpected `;` @0 \";\""],
      "a &&\n| b": ["expected a command @5 \"|\""],
      "(a) b": ["unexpected `b` @4 \"b\""],
      "if a; then fi": ["expected a command @11 \"fi\""],
      "if a\nb; fi": ["expected `then` @8 \"fi\""],
      "a >\nb": ["expected a word after the redirection operator @3 \"\\n\""],
      "f() a": ["expected a compound command as the function body @4 \"a\""],
      "for ((a; b)); do c; done": [
        "expected three expressions separated by `;` @0 \"for ((a; b))\"",
      ],
      "for x { a; }": ["expected `;` or a newline @6 \"{\""],
      "case x in a) b; ) c;; esac": ["unexpected `)` @16 \")\""],
      "[[ a b ]]": ["expected `]]` @5 \"b\""],
      "[[ -f ]]": ["expected an operand @6 \"]]\""],
    } {
    assert_eq(errors(source, Bash), expected, msg=source)
  }
}

///|
test "parsing continues after an error" {
  let cases = [
    // 内側の閉じ忘れは、外側を閉じるトークンで回復する。
    ("while a; do if b; then c; done\nd", 1),
    ("(if a; then b)\nc", 1),
    ("echo $(if a; then b)\nc", 1),
    ("fi\na\n)\nb", 2),
    ("[[ a b ]] && c\nd", 1),
    ("echo `if` b\nc", 1),
    ("cat <<A\n$(b\nA\nc", 1),
  ]
  let output = StringBuilder()
  for item in cases {
    let (source, count) = item
    let parsed = @parser.parse(source, Bash)
    assert_eq(parsed.root.restore(source), source)
    assert_eq(parsed.errors.length(), count, msg=source)
    output.write_string("\{source.escape()}\n\{@ast.dump(source, parsed)}\n\n")
  }
  inspect(
    output,
    content=(
      #|"while a; do if b; then c; done\nd"
      #|(while [(cmd 'a')] [(if [(cmd 'b')] [(cmd 'c')])])
      #|(cmd 'd')
      #|
      #|"(if a; then b)\nc"
      #|(subshell [(if [(cmd 'a')] [(cmd 'b')])])
      #|(cmd 'c')
      #|
      #|"echo $(if a; then b)\nc"
      #|(cmd 'echo' ($ [(if [(cmd 'a')] [(cmd 'b')])]))
      #|(cmd 'c')
      #|
      #|"fi\na\n)\nb"
      #|(cmd 'a')
      #|(cmd 'b')
      #|
      #|"[[ a b ]] && c\nd"
      #|(and-or (cond 'a') && (cmd 'c'))
      #|(cmd 'd')
      #|
      #|"echo `if` b\nc"
      #|(cmd 'echo' (` [(if [] [])]) 'b')
      #|(cmd 'c')
      #|
      #|"cat <<A\n$(b\nA\nc"
      #|(cmd 'cat' (<< 'A' (body ($ [(cmd 'b')]))))
      #|(cmd 'c')
      #|
      #|
    ),
  )
}

///|
/// POSIX sh モードで記録した Bash 固有構文。
fn extensions(source : String) -> Array[String] raise {
  let parsed = @parser.parse(source, Posix)
  assert_eq(parsed.root.restore(source), source)
  assert_eq(parsed.errors, [], msg=source)
  // Bash モードでは記録しない。
  assert_eq(@parser.parse(source, Bash).extensions, [])
  parsed.extensions.map(extension => {
    "\{extension.construct}: \{source[extension.start:extension.end]}"
  })
}

///|
test "Bash constructs are not syntax errors in POSIX sh" {
  for
    source, expected in {
      "[[ a ]] >f": ["`[[ ]]`: [[ a ]]"],
      "((a))": ["`((...))`: ((a))"],
      "for ((;;)); do a; done": ["`for ((;;))`: for ((;;)); do a; done"],
      "select x; do a; done": ["`select`: select x; do a; done"],
      "coproc a": ["`coproc`: coproc a"],
      "function f { a; }": ["`function`: function f { a; }"],
      "f-g() { a; }": ["function names other than identifiers: f-g() { a; }"],
      "for x in a; { b; }": ["`{ }` as a loop body: { b; }"],
      "! ! a": ["repeated `!`: ! !"],
      "a=(one two)": ["this assignment: a=(one two)"],
      "a+=(b)": ["this assignment: a+=(b)"],
      "a[0]=x": ["this assignment: a[0]=x"],
      "a+=b": ["this assignment: a+=b"],
      "a ${b[0]}": ["this parameter expansion: ${b[0]}"],
      "a ${b//x/y}": ["this parameter expansion: ${b//x/y}"],
      "a ${b:0:1}": ["this parameter expansion: ${b:0:1}"],
      "a ${!b}": ["this parameter expansion: ${!b}"],
      "a ${b^^}": ["this parameter expansion: ${b^^}"],
      "a ${ b; }": ["`${ cmd; }`: ${ b; }"],
      "a <<<b": ["`<<<`: <<<b"],
      "a <(b)": ["process substitution: <(b)"],
      "a |& b": ["`|&`: |&"],
      "case a in b) c ;;& esac": ["`;;&`: ;;&"],
      "a !(b|c)": ["extended glob: !(b|c)"],
      "a &>f": ["`&>`: &>"],
      "a &>>f": ["`&>>`: &>>"],
    } {
    assert_eq(extensions(source), expected, msg=source)
  }
}

///|
test "constructs that are not reported in POSIX sh" {
  for
    source in [
      "echo $'a'", "case a in b) c ;& d) e;; esac", "local a=b", "declare a", "source a",
      "shopt -s b", "echo {a,b}", "time a", "echo $\"a\" $[1]", "{fd}>f", "echo ${a:-b} ${#a} ${a%%b}",
      "echo $((a ** 2))", "a[ b", "]] a", "!(a)",
    ] {
    assert_eq(extensions(source), [], msg=source)
  }
}

///|
test "incomplete Bash constructs are syntax errors in POSIX sh" {
  for
    source in [
      "a=(one two", "[[ a", "a ${b//x", "a <(b", "a !(b", "function f {", "for ((;;)); do a",
      "coproc", "a[$(b]=c",
    ] {
    let parsed = @parser.parse(source, Posix)
    assert_true(!parsed.errors.is_empty(), msg=source)
    assert_eq(parsed.extensions, [], msg=source)
  }
}

///|
test "lone CR is a character and CRLF is a newline" {
  let parsed = @parser.parse("if a\r\nthen b\rc \\\r\nd\r\nfi", Bash)
  assert_eq(parsed.errors, [])
  let kinds = []
  parsed.root.each_token(token => kinds.push(token.kind))
  assert_eq(kinds.filter(kind => kind is Newline).length(), 2)
  assert_eq(kinds.filter(kind => kind is LineContinuation).length(), 1)
  assert_eq(errors("cat <<A\r\nif\r\nA\r\nb", Bash), [])
}

///|
test "deep nesting ends with an error instead of a stack overflow" {
  let depth = 20_000
  for
    open in [
      "(", "((", "$((", "$(", "`", "\"$(", "${a:-", "\"${a:-", "${a:-<(", "{ ", "if ",
      "[[ (", "[[ ! ", "a=(b[", "@(", "$[", "<(", "f() ", "case a in b) ", "a[$(",
      "! ", "coproc ", "cat <<A $(", "${ ", "while ", "function f ", "$((<<A\na[",
      "a=($((<<-A\n", "$((`", "<<-A\n<<-A\n$(", "%%then))a[",
    ] {
    for dialect in [@syntax.Dialect::Bash, Posix] {
      let source = open.repeat(depth)
      let parsed = @parser.parse(source, dialect)
      assert_eq(parsed.root.restore(source), source)
      parsed.root.each(_ => ())
    }
  }
}

///|
test "nesting within the limit is accepted" {
  for
    item in [
      ("(", "a", ")"),
      ("$(", "a", ")"),
      ("$((", "1", "))"),
      ("((", "1", "))"),
    ] {
    let (open, body, close) = item
    let source = open.repeat(60) + body + close.repeat(60)
    assert_eq(errors(source, Bash), [], msg=open)
  }
}

///|
test "blanks and heredocs survive rewinding and nested parsers" {
  assert_eq(errors("$(($((  ", Bash).length(), 1)
  assert_eq(errors("<<A\n$(#", Bash).length(), 1)
  let source = "a $((b $(cat <<A) ) )\n1\nA\nc"
  assert_eq(errors(source, Bash), [])
  assert_eq(@parser.parse(source, Bash).root.children.length(), 5)
}

///|
/// 終端のない外側の heredoc の探索結果を、内側の heredoc の終端の有無に流用しない。
test "an unterminated heredoc does not hide the terminator of a nested one" {
  let heredoc_ends = source => {
    let ends = []
    for _, body in @parser.parse(source, Bash).heredocs {
      if body.children.last() is Some(Token({ kind: HeredocEnd, start, .. })) {
        ends.push(start)
      }
    }
    ends
  }
  assert_eq(heredoc_ends("cat <<A\n$(cat <<A\nx\n)\n"), [])
  assert_eq(heredoc_ends("cat <<B\n$(cat <<A\nx\nA\n)\n"), [20])
  // 外側の本文では `A` の行は行継続の続きだが、内側ではコメントの次の行で、終端になる。
  assert_eq(heredoc_ends("$(cat <<A\n$(cat <<A # \\\nA\n)\n)"), [24])
}

///|
test "an arithmetic for left open inside nested attempts is an error" {
  for dialect in [@syntax.Dialect::Bash, Posix] {
    let source = "$((".repeat(8) + "$(for ((\""
    assert_eq(errors(source, dialect).is_empty(), false)
  }
}

///|
/// 先読みを部品ごとに繰り返すと、時間が 2 乗に増えて終わらない。
test "long runs of line continuations are read once" {
  let run = "\\\n".repeat(200_000)
  for source in ["echo a\{run}b", "echo a\{run} b", "echo a\{run}"] {
    let parsed = @parser.parse(source, Bash)
    assert_eq(parsed.errors.length(), 0)
    assert_eq(parsed.root.restore(source), source)
  }
}

///|
test "heredoc delimiters are compared after quote and line continuation removal" {
  for
    source in [
      "cat <<$'EOF'\nx\nEOF\n", "cat <<$\"EOF\"\nx\nEOF\n", "cat <<E$'O'F\nx\nEOF\n",
      "cat <<EOF\nx\nEO\\\nF\n", "cat <<EOF\n\\\nEOF\n", "cat <<EOF\nEOF\\\n\n",
      "cat <<-EOF\n\t\\\n\tEO\\\nF\n", "cat <<EOF\r\nEO\\\r\nF\r\n", "cat <<E\\\nOF\nEOF\n",
      "cat <<E\\\r\nOF\r\nEOF\r\n", "cat <<\"E\\\r\nOF\"\r\nEOF\r\n", "cat <<$'\\x45OF'\nEOF\n",
      "cat <<$'\\105\\u004f\\U00000046'\nEOF\n", "cat <<$'\\xe3\\x81\\x82\\u3042'\nああ\n",
      "cat <<$'a\\tb\\'\\z\\x'\na\tb'\\z\\x\n", "cat <<$'a\\0b'c\nac\n", "cat <<$'\\c[\\c\\\\a'\n\u{1b}\u{1c}a\n",
    ] {
    assert_eq(errors(source + "if", Bash).length(), 1, msg=source)
  }
  for
    source in [
      "cat <<'EOF'\nEO\\\nF\n", "cat <<EOF\nx\\\nEOF\n", "cat <<-EOF\nEO\\\n\tF\n",
      "cat <<\"$'EOF'\"\nEOF\n", "cat <<$'a\\nb'\na\nb\n", "cat <<'E\\\nOF'\nEOF\n",
    ] {
    assert_eq(errors(source + "if", Bash), [], msg=source)
  }
}

///|
test "subscript assignments are recognized as extensions in POSIX sh" {
  let count = source => @parser.parse(source, Posix).extensions.length()
  for
    source in [
      "a[0]=b", "a[1 + 2]=b", "a[\"x y\"]=b", "a['x ]']+=b", "a[b[0]]=c", "a[$(b; c)]=d",
    ] {
    assert_eq(count(source), 1, msg=source)
  }
  for
    source in [
      "a[ b", "a[b] c=d", "a[bc]*", "a[b; c]=d", "a[b\nc]=d", "echo a[1 + 2]=b",
      "a[\"]=b\"",
    ] {
    assert_eq(count(source), 0, msg=source)
  }
}

///|
/// 閉じるたびに外側の待ち行列を写すと、時間が 2 乗に増えて終わらない。
test "heredocs before many command substitutions are queued once" {
  let count = 50_000
  let source = "<<A $() ".repeat(count) + "\n" + "A\n".repeat(count)
  let parsed = @parser.parse(source, Bash)
  assert_eq(parsed.errors.length(), 0)
  assert_eq(parsed.heredocs.length(), count)
  assert_eq(parsed.root.restore(source), source)
}

///|
test "rereading an arithmetic expansion does not queue heredocs twice" {
  let source = "<<A echo $(($(<<B) ); (b))\nA\nB\nfi"
  assert_eq(errors(source, Bash).length(), 1)
  assert_eq(@parser.parse(source, Bash).heredocs.length(), 2)
}

///|
test "`${ cmd; }` ends at a brace followed by other characters" {
  for
    source in [
      "a \"${ b; }\"", "a \"${| b; }c\"", "a ${ b; }c${ d; }$e", "a ${ b\n}c", "a ${ b & }c",
      "a ${ (b) }c", "a ${ { b; }}", "a ${ { b; }; }c", "a ${ b }; }c", "a ${ b=${ c; }d; }e",
      "a <<A\n${ b; }c\nA\n", "a ${ `b; }c`; }",
    ] {
    assert_eq(errors(source, Bash), [], msg=source)
  }
  for
    source, expected in {
      "a ${ { b; }c; }": ["unexpected `c` @11 \"c\""],
      "a ${ $(b; }c); }": ["unexpected `}c` @10 \"}c\""],
      "a ${ $({ b; }c); }": ["unexpected `c` @13 \"c\""],
      "a \"${ b }\"": ["expected `\"` to close this @9 \"\\\"\""],
    } {
    assert_eq(errors(source, Bash), expected, msg=source)
  }
}

///|
test "Bats tests need a name and a body" {
  for
    source, expected in {
      "@test { a; }": ["expected a test name @6 \"{\""],
      "@test a\n{ b; }": ["expected `{` @7 \"\\n\""],
      "@test a { b": ["expected `}` to close this @8 \"{\""],
      "@test a {\n}": ["expected a command @10 \"}\""],
      "@test a (b) 'c { d; }": [],
      "@test a { }": [],
      "@test a {}": [],
      "@test # a {b; } >c": [],
      // 最後の `{` より前は、すべて名前になる。
      "@test a { f() { b; }; }": ["unexpected `}` @22 \"}\""],
    } {
    assert_eq(errors(source, Bats), expected)
  }
}

///|
test "Zsh errors" {
  for
    source, expected in {
      "if [[ a ]] { b": ["expected `}` to close this @11 \"{\""],
      "[[ -t # c\n-t 1 ]]": ["expected `]]` @13 \"1\""],
      "[[ -t # c\n]]": [],
      "if a; { b }": ["expected `then` to close this @0 \"if\""],
      "{ a } }": ["unexpected `}` @6 \"}\""],
      "echo a)": ["unexpected `)` @6 \")\""],
      "echo a(b": ["expected `)` to close this @6 \"(\""],
      "echo ${(f)a": ["expected `}` to close this @5 \"${\""],
      "foreach a (1) b": ["expected `end` to close this @0 \"foreach\""],
      "a=1 () { b }": ["unexpected `(` @4 \"(\""],
      "for a 3<&0(b) c": [],
      "coproc repeat 3 { a }": [],
      "coproc foreach a (b) c; end": [],
      "case a in (')') b;; esac": [],
      "case a in (\")\") b;; esac": [],
      "case a in ('\\') b;; esac": [],
      "case a in ($'\\')') b;; esac": [],
    } {
    assert_eq(errors(source, Zsh), expected, msg=source)
  }
}
