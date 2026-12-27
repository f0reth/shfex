///|
/// 整形結果。もう一度整形しても変わらないことも確認する。
fn format(source : String, dialect~ : @syntax.Dialect = Bash) -> String raise {
  let once = source => {
    let source = @format.convert_to_lf(source).source
    @format.format(source, @parser.parse(source, dialect), dialect).unwrap_or(
      source,
    )
  }
  let output = once(source)
  assert_eq(once(output), output, msg="not idempotent: \{output}")
  assert_false(output.contains("\r"))
  output
}

///|
fn check(cases : Map[String, String]) -> Unit raise {
  for source, expected in cases {
    assert_eq(format(source), expected, msg=source)
  }
}

///|
test "the example in the plan" {
  let expected =
    #|deploy() {
    #|	if [ -f "$config" ]; then
    #|		case "$mode" in
    #|		fast) run --fast ;;
    #|		*)
    #|			prepare
    #|			run
    #|			;;
    #|		esac
    #|	fi
    #|}
    #|
  let source =
    #|deploy ()
    #|{
    #|  if [ -f "$config"  ]
    #|  then
    #|      case "$mode"
    #|      in
    #|        fast) run   --fast;;
    #|        *) prepare
    #|           run ;;
    #|      esac
    #|  fi
    #|}
  assert_eq(format(source), expected)
}

///|
test "spaces and separators" {
  check({
    "": "",
    "\n\n": "",
    " a  b\t c  ;  d;\n": "a b c; d\n",
    "a&b&": "a & b &\n",
    "a\\ \nb\\": "a\\ \nb\\",
    "a\n\n\n\nb\n\n": "a\n\nb\n",
    "\n\n\na": "\na\n",
    "( a;b )": "(a; b)\n",
    "( (a);b)": "( (a); b)\n",
    "(a&)": "(a &)\n",
    "{ a;b&}": "{ a; b & }\n",
    "!  a|b": "! a | b\n",
    "a=1  b=(  c   d ) e": "a=1 b=(c d) e\n",
    "((  a+b ))  >c": "((  a+b )) >c\n",
    "[[  a   ==  b&&!  c ]]": "[[ a == b&&! c ]]\n",
    "coproc   a  b": "coproc a b\n",
  })
}

///|
test "redirects" {
  check({
    "a  >  b 2> c<d": "a >b 2>c <d\n",
    "a 2>& 1 &>  b": "a 2>&1 &>b\n",
    "a <  <(b  c) >  >(d)": "a < <(b c) > >(d)\n",
    "a <<<  \"b\"": "a <<<\"b\"\n",
    "a << -b\n-b": "a << -b\n-b\n",
    "{ a; }>b": "{ a; } >b\n",
    "a2>b": "a2 >b\n",
    "a 2\\\n>b": "a 2\\\n>b\n",
  })
}

///|
test "redirections and words right after `>&-`" {
  for dialect in ([Bash, Bats] : Array[@syntax.Dialect]) {
    for
      source, expected in {
        "a  3>&-2>/dev/null": "a 3>&- 2>/dev/null\n",
        "(a) <&-2>b": "(a) <&- 2>b\n",
        "a 3>& -22>b": "a 3>&- 22>b\n",
        "a 3>&-{b}>c": "a 3>&- {b}>c\n",
        "a 3>&-\\\n2>b": "a 3>&-\\\n2>b\n",
        "a 3>&-b": "a 3>&- b\n",
        "a 3>&-$b": "a 3>&- $b\n",
        "a 3>&--": "a 3>&- -\n",
        "a 3>&-#b": "a 3>&- #b\n",
        // `-` で始まらなければ、続きも複製元に含まれる。
        "a 3>&1-2>b": "a 3>&1-2 >b\n",
        "a &>-2>b": "a &>-2 >b\n",
      } {
      assert_eq(format(source, dialect~), expected, msg=source)
    }
  }
  // Zsh は `-2` を 1 つの単語として読む。
  assert_eq(format("a 3>&-2>b", dialect=Zsh), "a 3>&-2 >b\n")
}

///|
test "process substitutions right after `<` and `>` in Zsh" {
  for
    source, expected in {
      "a  >>(b  c)": "a > >(b c)\n",
      "a 2>>(b)": "a 2> >(b)\n",
      "a {b}>>(c)": "a {b}> >(c)\n",
      "a>>(b)c d": "a > >(b)c d\n",
      ">>(a) b": "> >(a) b\n",
      "{ a }>>(b)": "{ a; } > >(b)\n",
      "a >>>(b)": "a >> >(b)\n",
      "a  <<(b  c)\necho    d": "a < <(b c)\necho d\n",
      "a 3<<(b)": "a 3< <(b)\n",
      "a {b}<<(c)d": "a {b}< <(c)d\n",
      "{ a }<<(b)": "{ a; } < <(b)\n",
      "a <<<(b)": "a <<< (b)\n",
      "a <<<<(b)": "a <<< <(b)\n",
      // 空白か `-` があれば、`(b)` はヒアドキュメントの区切りになる。
      "a  <<  (b)\nc   d\n(b)": "a << (b)\nc   d\n(b)\n",
      "a  <<\\\n(b)\nc   d\n(b)": "a <<\\\n(b)\nc   d\n(b)\n",
      "a  <<- (b)\nc   d\n(b)": "a <<-(b)\nc   d\n(b)\n",
      // 次の `(b)` は、追記先のファイル名になる glob。
      "a >> (b)": "a >> (b)\n",
      "a >>|(b)": "a >>| (b)\n",
      "a &>>(b)": "a &>> (b)\n",
    } {
    assert_eq(format(source, dialect=Zsh), expected, msg=source)
  }
}

///|
test "compound commands" {
  check({
    "if a;then b;elif c;then d;else e;fi": "if a; then b; elif c; then d; else e; fi\n",
    "if a\nthen b\nelse\nc;fi": "if a; then\n\tb\nelse\n\tc\nfi\n",
    "if a\nb\nthen c;fi": "if\n\ta\n\tb\nthen c; fi\n",
    "if a&then b;fi": "if a & then b; fi\n",
    "while a\ndo\nb\ndone  <c": "while a; do\n\tb\ndone <c\n",
    "until a;do b;done": "until a; do b; done\n",
    "for x\nin a  b\ndo c;done": "for x in a b; do c; done\n",
    "for x do a;done": "for x; do a; done\n",
    "for x in a \\\n b;{ c;}": "for x in a \\\n\tb; { c; }\n",
    "for((a;b;c))\ndo d;done": "for ((a;b;c)); do d; done\n",
    "for ((;;)){ a;}": "for ((;;)) { a; }\n",
    "select x in a;do b;done": "select x in a; do b; done\n",
    "function  f\n{ a;}": "function f { a; }\n",
    "function f  if a;then b;fi": "function f if a; then b; fi\n",
    "function f\n((1))": "function f ((1))\n",
    "function f\n(a)": "function f (a)\n",
    "f  ( ) (a)": "f() (a)\n",
    "$ () { a;}": "$ () { a; }\n",
    "{ a\nb;}": "{\n\ta\n\tb\n}\n",
    "{ a &&\nb;}": "{ a &&\n\tb; }\n",
  })
}

///|
test "`!` and `time` alone keep their separators" {
  check({
    "(  time;  )": "(time;)\n",
    "(a &&  !  ;)": "(a && !;)\n",
    "a $(time  -p ;)": "a $(time -p;)\n",
    "(time\n)": "(\n\ttime\n)\n",
    "(time a;)": "(time a)\n",
    "case a in b) time; ;; esac": "case a in b) time; ;; esac\n",
  })
}

///|
test "case" {
  check({
    "case a in b)c;;esac": "case a in b) c ;; esac\n",
    "case a in b)c;esac": "case a in b) c; esac\n",
    "case a in b)(c\n)esac": "case a in\nb)\n\t(\n\t\tc\n\t)\nesac\n",
    "case a in b)esac": "case a in b) esac\n",
    "case a in\n(b|c)d;;\ne);&\n# f\nesac": "case a in\n(b | c) d ;;\ne) ;&\n# f\nesac\n",
    "case a in b)c;;\nd)e\nesac": "case a in\nb) c ;;\nd) e\nesac\n",
    "case a in\nb) if c;then\nd;fi;;\nesac": "case a in\nb)\n\tif c; then\n\t\td\n\tfi\n\t;;\nesac\n",
    "case a in\nb) cat <<A;;\nc\nA\nesac": "case a in\nb) cat <<A ;;\nc\nA\nesac\n",
  })
}

///|
test "chains" {
  check({
    "a|b&&c||d": "a | b && c || d\n",
    "a \\\n| b \\\n|| c": "a |\n\tb ||\n\tc\n",
    "a &&\n\nb |\nc": "a &&\n\n\tb |\n\tc\n",
    "a && \\\nb": "a &&\n\tb\n",
    "a && # b\n# c\nd": "a && # b\n\t# c\n\td\n",
    "a |\nwhile b;do\nc;done": "a |\n\twhile b; do\n\t\tc\n\tdone\n",
    "a && {\nb\n} || c": "a && {\n\tb\n} || c\n",
    "a b \\\n  c \\\n d": "a b \\\n\tc \\\n\td\n",
    // 演算子を移すと、次の行が heredoc の本文になってしまう。
    "a <<A \\\n&& b\nA\n": "a <<A \\\n\t&& b\nA\n",
  })
}

///|
test "command substitutions are formatted outside of quotes" {
  check({
    "a=$( b  c )": "a=$(b c)\n",
    "a=$((b); c)": "a=$( (b); c)\n",
    "a=$(b\nc )": "a=$(\n\tb\n\tc\n)\n",
    "a \"$( b  c )\" `d  e` $((  f )) ${g:-$( h )}": "a \"$( b  c )\" `d  e` $((  f )) ${g:-$( h )}\n",
    "a=$(cat <<A\n b\nA\n)": "a=$(\n\tcat <<A\n b\nA\n)\n",
    "a=\\\n$(b)": "a=\\\n$(b)\n",
  })
}

///|
test "arrays and conditions keep their line breaks" {
  check({
    "a=(\n1   2\n  3 # c\n)": "a=(\n\t1 2\n\t3 # c\n)\n",
    "[[ a &&\nb ]]": "[[ a &&\n\tb ]]\n",
    "[[ a =~ (b  c)$ ]]": "[[ a =~ (b  c)$ ]]\n",
  })
}

///|
test "arrays after a line continuation" {
  for dialect in ([Bash, Bats, Posix] : Array[@syntax.Dialect]) {
    for
      source, expected in {
        "a=\\\n(1   2)": "a=\\\n(1 2)\n",
        "a+=\\\n\\\n(1   2)": "a+=\\\n\\\n(1 2)\n",
        "a[0]=\\\n(1   2)": "a[0]=\\\n(1 2)\n",
        "declare  a=\\\n(1   2)": "declare a=\\\n(1 2)\n",
        "a=\\\n(\n1   2\n)": "a=\\\n(\n\t1 2\n)\n",
      } {
      assert_eq(format(source, dialect~), expected, msg=source)
    }
  }
  for dialect in ([Bash, Bats, Posix, Zsh] : Array[@syntax.Dialect]) {
    for target in ["a\\\n=", "a+\\\n=", "ab\\\n1c\\\n\\\n+\\\n="] {
      assert_eq(format(target + "(1   2)", dialect~), target + "(1 2)\n")
    }
  }
  // Zsh では glob の括弧なので、空白も値に含まれる。
  assert_eq(format("a=\\\n(1   2)", dialect=Zsh), "a=\\\n(1   2)\n")
  assert_eq(format("a=(1   2)", dialect=Zsh), "a=(1 2)\n")
}

///|
test "comments" {
  check({
    "#!/bin/sh\n  #a \n b#c   #d ": "#!/bin/sh\n#a \nb#c #d \n",
    " #!/bin/sh\n": " #!/bin/sh\n",
    "{ # a\nb;# c\n# d\n}": "{ # a\n\tb # c\n\t# d\n}\n",
    "if a # b\nthen c;fi": "if a # b\nthen c; fi\n",
    "!;# a": "! # a\n",
    "for x in a; # b\ndo c;done": "for x in a # b\ndo c; done\n",
  })
}

///|
test "heredocs are kept as they are" {
  check({
    "cat  <<A;b\n  $( c  d ) \nA\ne": "cat <<A; b\n  $( c  d ) \nA\ne\n",
    "if a;then\n cat  <<-A\n\t  b\n\t\tA\nfi": "if a; then\n\tcat <<-A\n\t  b\n\t\tA\nfi\n",
    // 閉じていない heredoc では、改行を加えると本文が変わる。
    "cat <<A": "cat <<A",
    "cat <<A\nb": "cat <<A\nb",
    "cat <<A\nb\nA": "cat <<A\nb\nA\n",
  })
}

///|
test "format suppressions keep the original text" {
  check({
    "{\n  # shfex-ignore format\n  a   b   ; c  d  # e\n  f   g\n}": "{\n\t# shfex-ignore format\n  a   b   ; c  d  # e\n\tf g\n}\n",
    "# shfex-ignore-start format\n a  b\n\n\n  # c\n# shfex-ignore-end format\nd  e": "# shfex-ignore-start format\n a  b\n\n\n  # c\n# shfex-ignore-end format\nd e\n",
    "a  b # shfex-ignore-file format\n": "a b # shfex-ignore-file format\n",
    "# shfex-ignore-file format\na  b": "# shfex-ignore-file format\na  b",
    // 改行のない最後の行。
    "# shfex-ignore format\na  b # c": "# shfex-ignore format\na  b # c\n",
    "# shfex-ignore format\na  b ;  ": "# shfex-ignore format\na  b ;  \n",
    "# shfex-ignore format\ncat  <<A;  b\n c\nA\nd  e": "# shfex-ignore format\ncat  <<A;  b\n c\nA\nd e\n",
  })
}

///|
test "suppressions apply to the same commands after formatting" {
  check({
    "case x in\na)\n# shfex-ignore SH001\nb $c ;;\nesac": "case x in\na)\n\t# shfex-ignore SH001\n\tb $c\n\t;;\nesac\n",
    "case x in\na)\n# shfex-ignore SH001\nb $c;&\nd) ;;\nesac": "case x in\na)\n\t# shfex-ignore SH001\n\tb $c\n\t;&\nd) ;;\nesac\n",
    "case x in\na)\n# shfex-ignore format\nb  c & ;;\nesac": "case x in\na)\n\t# shfex-ignore format\nb  c &\n\t;;\nesac\n",
    "{\n# shfex-ignore SH001\na $b & }": "{\n\t# shfex-ignore SH001\n\ta $b &\n}\n",
    "(\n# shfex-ignore SH001\na $b \\\n& )": "(\n\t# shfex-ignore SH001\n\ta $b &\n)\n",
    "a &&\n# shfex-ignore SH001\nb $c &&\nd": "a &&\n\t# shfex-ignore SH001\n\tb $c &&\n\td\n",
  })
  for
    source, expected in {
      "; # shfex-ignore SH004\na": "# shfex-ignore SH004\na\n",
      "; # shfex-ignore format\na  b": "# shfex-ignore format\na  b\n",
      "case x in\na)\n# shfex-ignore SH004\nb;|\nesac": "case x in\na)\n\t# shfex-ignore SH004\n\tb\n\t;|\nesac\n",
      // 条件の直後に置く本体。
      "if\n# shfex-ignore format\n[[  a ]]   {  b }": "if\n# shfex-ignore format\n[[  a ]] { b; }\n",
      "if\n# shfex-ignore format\n[[  a ]] {\nb\n} elif [[  c ]] { d }": "if\n# shfex-ignore format\n[[  a ]] {\n\tb\n} elif [[ c ]] { d; }\n",
      "if\n# shfex-ignore format\n((  a ))  b  c": "if\n# shfex-ignore format\n((  a )) b c\n",
      "while\n# shfex-ignore format\n[[  a ]] \\\n{ b }": "while\n# shfex-ignore format\n[[  a ]] { b; }\n",
      "if\n# shfex-ignore format\na  b; then c; fi": "if\n\t# shfex-ignore format\na  b\nthen c; fi\n",
      "{\n# shfex-ignore SH004\na &! }": "{\n\t# shfex-ignore SH004\n\ta &!\n}\n",
    } {
    assert_eq(format(source, dialect=Zsh), expected, msg=source)
  }
}

///|
test "lines with a trailing suppression keep their contents" {
  check({
    "if $a\nthen # shfex-ignore SH001\nb;fi": "if $a\nthen # shfex-ignore SH001\n\tb\nfi\n",
    "a $b \\\n&& c # shfex-ignore SH001": "a $b \\\n\t&& c # shfex-ignore SH001\n",
  })
}

///|
test "constructs reported by SH010 are not hidden" {
  for
    command in [
      "a", "{ a; }", "(a)", "if a; then b; fi", "while a; do b; done", "for x in a; do b; done",
      "case a in b) ;; esac", "((a))", "[[ a ]]",
    ] {
    let source = "\{command} >&1>b\n"
    assert_eq(format(source, dialect=Posix), source)
  }
  assert_eq(format("a &>b", dialect=Posix), "a &>b\n")
}

///|
test "line endings are converted to LF" {
  for
    source, expected in {
      "": "",
      "a\r\nb\n": "a\nb\n",
      "a\r\r\n\r\r\r\nb": "a\n\nb",
      "a\rb\r\rc": "a\nb\n\nc",
      "\r": "\n",
      "\r\ra\r\n\r": "\n\na\n\n",
      "é\r😀": "é\n😀",
    } {
    assert_eq(@format.convert_to_lf(source).source, expected, msg=source)
  }
}

///|
test "offsets refer to the source before the conversion" {
  let source = "ab\r\r\nc\rd\r\ne"
  let converted = @format.convert_to_lf(source)
  assert_eq(converted.source, "ab\nc\nd\ne")
  assert_eq(
    Array::makei(converted.source.length() + 1, offset => {
      converted.original(offset)
    }),
    // 除いた CR の直後の LF は、CR の位置から始まる。
    [0, 1, 2, 5, 6, 7, 8, 10, 11],
  )
}

///|
test "no CR is left" {
  check({
    "a  b >c \r\nd ;\r\n": "a b >c\nd\n",
    "a\r\n\r\n\r\nb": "a\n\nb\n",
    "if a\r\nthen\r\nb\r\nfi\r\n": "if a; then\n\tb\nfi\n",
    "{ a\r\nb; }\nc": "{\n\ta\n\tb\n}\nc\n",
    "a 'b\r\nc\rd\r\r\n' \"e\r\" \\\r\n f\r\n": "a 'b\nc\nd\n' \"e\n\" \\\n\tf\n",
    "a \\\r  b\r": "a \\\n\tb\n",
    "a  \\\r\n": "a\n",
    "cat <<A\r\n b\rc\r\nA\r\n": "cat <<A\n b\nc\nA\n",
    "a\r \nb\r": "a\n\nb\n",
    "# shfex-ignore format\r\na=(\r\n1  2\r)\r\nb  c\r\n": "# shfex-ignore format\na=(\n1  2\n)\nb c\n",
    "# shfex-ignore-start format\r\n a  b\r# shfex-ignore-end format\rc  d": "# shfex-ignore-start format\n a  b\n# shfex-ignore-end format\nc d\n",
  })
}

///|
test "Bats tests" {
  assert_eq(
    format("@test  \"a b\"   {\na\n  }\n@test c d { e;}", dialect=Bats),
    "@test \"a b\" {\n\ta\n}\n@test c d { e; }\n",
  )
  for
    source, expected in {
      // 名前の空白は、テストの関数名に含まれる。
      "@test  a   b  { c;}": "@test a   b { c; }\n",
      "@test a (b) # 'c {d;}": "@test a (b) # 'c { d; }\n",
      "@test a {}": "@test a { }\n",
      "@test a {   }": "@test a { }\n",
      "@test a { # }\n}": "@test a { # }\n}\n",
      // `@test` の行に ` {` を加えると、名前が変わる。
      "@test a  { f(){ b;}; }": "@test a { f(){ b;}; }\n",
      "@test a { f()\n{ b;}; }": "@test a { f()\n{ b;}; }\n",
      "@test a {{b,c}; }": "@test a {{b,c}; }\n",
      "@test a { b  ${c}; }": "@test a { b ${c}; }\n",
      "@test a {\nf(){ b;}\n}": "@test a {\n\tf() { b; }\n}\n",
    } {
    assert_eq(format(source, dialect=Bats), expected, msg=source)
  }
}

///|
test "Zsh" {
  for
    source, expected in {
      "if [[ a ]] {\nb\nc } elif (( d ))   {e}   else { f\n}": "if [[ a ]] {\n\tb\n\tc\n} elif (( d )) { e; } else {\n\tf\n}\n",
      "if (( a ))   b": "if (( a )) b\n",
      "if (a) then b; fi": "if (a); then b; fi\n",
      "{ a }  always  {\nb }": "{ a; } always {\n\tb\n}\n",
      "for a ( 1   2 )   { b }": "for a (1 2) { b; }\n",
      "for a (1 2);  do\nb;done": "for a (1 2); do\n\tb\ndone\n",
      "for a in 1 2\n b": "for a in 1 2\n\tb\n",
      "for a in 1 2\n{ b\n}": "for a in 1 2; {\n\tb\n}\n",
      "foreach a (1)\nb\nend": "foreach a (1)\n\tb\nend\n",
      "foreach a (1);b;  end": "foreach a (1); b; end\n",
      "repeat 3 {a}": "repeat 3 { a; }\n",
      "repeat 3 do a; done": "repeat 3; do a; done\n",
      "()\n{ a\n}  b >  c": "() {\n\ta\n} b >c\n",
      "function  { a }  b": "function { a; } b\n",
      ">a  function  f  { b }": ">a function f { b; }\n",
      ">a  function  () { b }  c": ">a function () { b; } c\n",
      "function   f () {a}": "function f() { a; }\n",
      "f   g ()   a": "f g() a\n",
      "case a {\nb) c;|\n  (d|e)f) g\n}": "case a {\nb) c ;|\n(d|e)f) g\n}\n",
      "case a in (not  ok*)  b;; esac": "case a in (not  ok*) b ;; esac\n",
      "a  &!\nb >>|  c": "a &!\nb >>|c\n",
      "a  1&>  b": "a 1&>b\n",
      "a  1  &>b": "a 1 &>b\n",
      "a  {b}&>>c": "a {b}&>>c\n",
      "a 12&>b": "a 12 &>b\n",
      "a >{b}&>c": "a >{b} &>c\n",
      "a >&{b}>c": "a >&{b} >c\n",
      "<1-2>a  b": "<1-2>a b\n",
      ">a  <->b  c": ">a <->b c\n",
      "{a}>b": "{ a; } >b\n",
      "{a}&>b": "{ a; } &>b\n",
      // 空白を除くと、プロセス置換や別の演算子になる。
      "a >  (b)": "a > (b)\n",
      "a >  !b": "a > !b\n",
      "a <  =(b)": "a < =(b)\n",
      "a <  <1-10>.txt": "a < <1-10>.txt\n",
      "a >  <->": "a > <->\n",
      "<a  while b; do c; done": "<a while b; do c; done\n",
      "a=(  *(.)  ${(s: :)b} )": "a=(*(.) ${(s: :)b})\n",
      "echo   $a[1]  $( b  c )": "echo $a[1] $(b c)\n",
      "{ echo a}": "{ echo a; }\n",
      "{ echo a\\\n}": "{ echo a\\\n}\n",
      "{ echo a}}": "{ echo a}}\n",
      "case a {  b) c d}}": "case a { b) c d}}\n",
      "{ case a {  b) c }}": "{ case a { b) c; }}\n",
      "{ { a }}": "{ { a; }}\n",
      "{ for x (a) { b }}": "{ for x (a) { b; }}\n",
      "case a; in b) c ;; esac": "case a in b) c ;; esac\n",
      "case a in; b) c ;; ; d) e ;; esac": "case a in b) c ;; d) e ;; esac\n",
      "case a in (|b) c ;; esac": "case a in (| b) c ;; esac\n",
      "case a in b|) c ;; esac": "case a in b |) c ;; esac\n",
      "case a in b||c) d ;; esac": "case a in b || c) d ;; esac\n",
      "case a in ((#b)(c)  ##(d))  e ;; esac": "case a in ((#b)(c)  ##(d)) e ;; esac\n",
      "case a in (b | #c)  d ;; esac": "case a in (b | #c) d ;; esac\n",
      "a  2<->": "a 2<->\n",
      "2<1-2>a  b": "2<1-2>a b\n",
      "a  {b}<1-2>": "a {b}<1-2>\n",
      "_a[b()  { c }": "_a[b() { c; }\n",
      "a[b;c]=d": "a[b; c]=d\n",
      "a[${x//;/}]=(b  c)": "a[${x//;/}]=(b c)\n",
      "a[${x//[/}]=(b  c)": "a[${x//[/}]=(b c)\n",
      "a[$(b ${x//)/})]=(c  d)": "a[$(b ${x//)/})]=(c d)\n",
      "${ a} ()b": "${ a}() b\n",
      "{ if a; then b; fi}": "{ if a; then b; fi; }\n",
      "{ [[ a ]]}": "{ [[ a ]]; }\n",
      "( )": "( )\n",
      "function f\na": "function f; a\n",
      ">a  ((1;2))  >b": ">a ((1;2)) >b\n",
      ">a \\\n((1))": ">a \\\n\t((1))\n",
      "function f;  (a)": "function f; (a)\n",
      "function f\n(a)": "function f; (a)\n",
      "function;  (a)": "function; (a)\n",
      "function f  (a)": "function f (a)\n",
      "function f () ; (a)": "function f() (a)\n",
      "a() { }": "a() { }\n",
    } {
    assert_eq(format(source, dialect=Zsh), expected, msg=source)
  }
}

///|
test "process substitutions in parentheses of Zsh assignments" {
  for
    source, expected in {
      // 括弧の内側は原文のまま出力する。
      "a=x(<(echo one; echo  two));  b": "a=x(<(echo one; echo  two)); b\n",
      "a=x(>(cat  >/dev/null))  b": "a=x(>(cat  >/dev/null)) b\n",
      "a=x(1  (<(b;c)));  d": "a=x(1  (<(b;c))); d\n",
      // 外側の括弧が閉じないため、直後の空白も変えない。
      "a=x(1  <(b;c);  d": "a=x(1  <(b;c);  d\n",
    } {
    assert_eq(format(source, dialect=Zsh), expected, msg=source)
    assert_eq(format(expected, dialect=Zsh), expected, msg=expected)
  }
}

///|
test "unclosed parentheses in Zsh assignments" {
  for
    source, expected in {
      // 値はファイルの終わりまで続くため、末尾の改行も加えない。
      "b  c\na=\\\n(1  2": "b c\na=\\\n(1  2",
      "a=\\\n(1  2\nb  c\n\n": "a=\\\n(1  2\nb  c\n\n",
      "a=b(1  $(c   d)": "a=b(1  $(c   d)",
      "local  a=\\\n(1  2": "local a=\\\n(1  2",
      // 直後に空白や改行を加えると、値に含まれてしまう。
      "a=\\\n(1  2;  b  c": "a=\\\n(1  2;  b c\n",
      "a=\\\n(1;\n\nb  c": "a=\\\n(1;\n\nb c\n",
      "a=\\\n(1;": "a=\\\n(1;",
      "a=\\\n(1  2&&b  c": "a=\\\n(1  2&& b c\n",
      "a=\\\n(1  2>b  c": "a=\\\n(1  2>b c\n",
      "a=\\\n(1<2-3>  <(b)": "a=\\\n(1<2-3>  <(b)",
      "if a=\\\n(1;  then  b; fi": "if a=\\\n(1;  then b; fi\n",
      "{ a=\\\n(1;  }": "{ a=\\\n(1;  }\n",
      "a=\\\n((1  2);  b  c": "a=\\\n((1  2);  b c\n",
    } {
    assert_eq(format(source, dialect=Zsh), expected, msg=source)
    assert_eq(format(expected, dialect=Zsh), expected, msg=expected)
  }
}

///|
test "comments after an unclosed `[` in POSIX sh" {
  assert_eq(format("a[;#]=", dialect=Posix), "a[ #]=\n")
  assert_eq(format("a[;#[[]]]=|", dialect=Posix), "a[ #[[]]]=|\n")
}

///|
test "a heredoc delimited by `!`" {
  let source = "cat <<!\na\n!\n"
  assert_eq(format(source), source)
  assert_eq(format(source, dialect=Zsh), source)
}
