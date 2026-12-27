///|
/// 各ソースと、その AST を並べる。構文エラーがなく、ソースを復元できることも確認する。
fn golden(sources : Array[String], dialect : @syntax.Dialect) -> String raise {
  let output = StringBuilder()
  for source in sources {
    let parsed = @parser.parse(source, dialect)
    assert_eq(parsed.root.restore(source), source)
    assert_eq(parsed.errors, [])
    output.write_string("\{source.escape()}\n\{@ast.dump(source, parsed)}\n\n")
  }
  output.to_string()
}

///|
test "simple commands, words and quotes" {
  inspect(
    golden(
      [
        "echo a 'b c' \"d $e ${f}\" g\\ h", "a=1 b= c+=2 cmd d=3", "x=\"a\"'b'$c",
        "echo $'a\\'b' $\"loc\" $1 $10 $? $ \"$\"", "echo a\\\n  b c\\\nd", "echo a#b # comment",
        "echo é😀 \\😀", "echo a & b; c &",
      ],
      Bash,
    ),
    content=(
      #|"echo a 'b c' \"d $e ${f}\" g\\ h"
      #|(cmd 'echo' 'a' (sq ''b c'') (dq 'd ' $e ' ' (param f)) (word 'g' (esc ' ') 'h'))
      #|
      #|"a=1 b= c+=2 cmd d=3"
      #|(cmd (= a '1') (= b) (+= c '2') 'cmd' 'd=3')
      #|
      #|"x=\"a\"'b'$c"
      #|(cmd (= x (word (dq 'a') (sq ''b'') $c)))
      #|
      #|"echo $'a\\'b' $\"loc\" $1 $10 $? $ \"$\""
      #|(cmd 'echo' (sq '$'a\'b'') (dq 'loc') $1 (word $1 '0') $? '$' (dq '$'))
      #|
      #|"echo a\\\n  b c\\\nd"
      #|(cmd 'echo' 'a' 'b' (word 'c' 'd'))
      #|
      #|"echo a#b # comment"
      #|(cmd 'echo' 'a#b')
      #|
      #|"echo é😀 \\😀"
      #|(cmd 'echo' 'é😀' (esc '😀'))
      #|
      #|"echo a & b; c &"
      #|(& (cmd 'echo' 'a'))
      #|(cmd 'b')
      #|(& (cmd 'c'))
      #|
      #|
    ),
  )
}

///|
test "redirects" {
  inspect(
    golden(
      [
        "cat <in >out 2>&1 <>rw >|clob >>app", "2>&- cmd &>all &>>more", "exec {fd}<file 3<&-",
        "cmd 3>&-2>f", "cmd 2 >f a2>f", "cat <<<\"$x\" y", "{ a; } >f 2>g", "cmd < <(a | b) >(c)",
      ],
      Bash,
    ),
    content=(
      #|"cat <in >out 2>&1 <>rw >|clob >>app"
      #|(cmd 'cat' (< 'in') (> 'out') (2>& '1') (<> 'rw') (>| 'clob') (>> 'app'))
      #|
      #|"2>&- cmd &>all &>>more"
      #|(cmd 'cmd' (2>& '-') (&> 'all') (&>> 'more'))
      #|
      #|"exec {fd}<file 3<&-"
      #|(cmd 'exec' ({fd}< 'file') (3<& '-'))
      #|
      #|"cmd 3>&-2>f"
      #|(cmd 'cmd' (3>& '-') (2> 'f'))
      #|
      #|"cmd 2 >f a2>f"
      #|(cmd 'cmd' '2' 'a2' (> 'f') (> 'f'))
      #|
      #|"cat <<<\"$x\" y"
      #|(cmd 'cat' 'y' (<<< (dq $x)))
      #|
      #|"{ a; } >f 2>g"
      #|(group [(cmd 'a')] (> 'f') (2> 'g'))
      #|
      #|"cmd < <(a | b) >(c)"
      #|(cmd 'cmd' (> [(cmd 'c')]) (< (< [(pipe (cmd 'a') | (cmd 'b'))])))
      #|
      #|
    ),
  )
}

///|
test "lists and pipelines" {
  inspect(
    golden(
      [
        "a && b || c", "a |\n b |& c", "! a | b", "time -p a; time", "a &&\n\n# comment\nb",
        "!",
      ],
      Bash,
    ),
    content=(
      #|"a && b || c"
      #|(and-or (cmd 'a') && (cmd 'b') || (cmd 'c'))
      #|
      #|"a |\n b |& c"
      #|(pipe (cmd 'a') | (cmd 'b') |& (cmd 'c'))
      #|
      #|"! a | b"
      #|(pipe ! (cmd 'a') | (cmd 'b'))
      #|
      #|"time -p a; time"
      #|(pipe time -p (cmd 'a'))
      #|(pipe time)
      #|
      #|"a &&\n\n# comment\nb"
      #|(and-or (cmd 'a') && (cmd 'b'))
      #|
      #|"!"
      #|(pipe !)
      #|
      #|
    ),
  )
}

///|
test "compound commands" {
  inspect(
    golden(
      [
        "if a; then b; elif c; then d; else e; fi >f", "while a; do b; done", "until a\ndo b & done",
        "for x in a \"$b\" *; do c; done", "for x do a; done", "for x in; do a; done",
        "for ((i = 0; i < (3); i++)); do a; done", "select x in a; do b; done", "(a; b)",
        "{ a; (b) }", "((a + (b)))", "case $x in a | \"b\") c ;; (d) ;& [e-g]*) h ;;& *) esac",
        "case x in\nif) a;;\nesac",
      ],
      Bash,
    ),
    content=(
      #|"if a; then b; elif c; then d; else e; fi >f"
      #|(if [(cmd 'a')] [(cmd 'b')] [(cmd 'c')] [(cmd 'd')] else [(cmd 'e')] (> 'f'))
      #|
      #|"while a; do b; done"
      #|(while [(cmd 'a')] [(cmd 'b')])
      #|
      #|"until a\ndo b & done"
      #|(until [(cmd 'a')] [(& (cmd 'b'))])
      #|
      #|"for x in a \"$b\" *; do c; done"
      #|(for 'x' in 'a' (dq $b) '*' [(cmd 'c')])
      #|
      #|"for x do a; done"
      #|(for 'x' [(cmd 'a')])
      #|
      #|"for x in; do a; done"
      #|(for 'x' in [(cmd 'a')])
      #|
      #|"for ((i = 0; i < (3); i++)); do a; done"
      #|(arith-for 'i = 0' ' i < (3)' ' i++' [(cmd 'a')])
      #|
      #|"select x in a; do b; done"
      #|(select 'x' in 'a' [(cmd 'b')])
      #|
      #|"(a; b)"
      #|(subshell [(cmd 'a') (cmd 'b')])
      #|
      #|"{ a; (b) }"
      #|(group [(cmd 'a') (subshell [(cmd 'b')])])
      #|
      #|"((a + (b)))"
      #|(arith 'a + (b)')
      #|
      #|"case $x in a | \"b\") c ;; (d) ;& [e-g]*) h ;;& *) esac"
      #|(case $x ('a' | (dq 'b') [(cmd 'c')] ;;) ('d' [] ;&) ('[e-g]*' [(cmd 'h')] ;;&) ('*' []))
      #|
      #|"case x in\nif) a;;\nesac"
      #|(case 'x' ('if' [(cmd 'a')] ;;))
      #|
      #|
    ),
  )
}

///|
test "functions and coprocesses" {
  inspect(
    golden(
      [
        "f() { a; } >x", "f ()\n(a)", "function f-g { a; }", "function f() if a; then b; fi",
        "coproc a b", "coproc NAME { a; }",
      ],
      Bash,
    ),
    content=(
      #|"f() { a; } >x"
      #|(function 'f' (group [(cmd 'a')] (> 'x')))
      #|
      #|"f ()\n(a)"
      #|(function 'f' (subshell [(cmd 'a')]))
      #|
      #|"function f-g { a; }"
      #|(function 'f-g' (group [(cmd 'a')]))
      #|
      #|"function f() if a; then b; fi"
      #|(function 'f' (if [(cmd 'a')] [(cmd 'b')]))
      #|
      #|"coproc a b"
      #|(coproc (cmd 'a' 'b'))
      #|
      #|"coproc NAME { a; }"
      #|(coproc NAME (group [(cmd 'a')]))
      #|
      #|
    ),
  )
}

///|
test "conditional commands" {
  inspect(
    golden(
      [
        "[[ -f $a && ! b == c* || (d) ]]", "[[ $a =~ ^(b|c d)+$ && x ]]", "[[ a < b ]]",
        "[[ $a != @(b|c)\n&& -n d ]]", "[[ == ]]",
      ],
      Bash,
    ),
    content=(
      #|"[[ -f $a && ! b == c* || (d) ]]"
      #|(cond (((-f $a) && (! ('b' == 'c*'))) || ('d')))
      #|
      #|"[[ $a =~ ^(b|c d)+$ && x ]]"
      #|(cond (($a =~ (word '^' '(' 'b|c d' ')' '+' '$')) && 'x'))
      #|
      #|"[[ a < b ]]"
      #|(cond ('a' < 'b'))
      #|
      #|"[[ $a != @(b|c)\n&& -n d ]]"
      #|(cond (($a != (glob '@(b|c)')) && (-n 'd')))
      #|
      #|"[[ == ]]"
      #|(cond '==')
      #|
      #|
    ),
  )
}

///|
test "parameter expansions" {
  inspect(
    golden(
      [
        "echo ${a} ${#a} ${#} ${##} ${!a} ${!a*} ${!a[@]} ${a[1]}", "echo ${a:-b c} ${a:=\"d\"} ${a%%*.} ${a#'}'} ${a:?}",
        "echo ${a:1:$b} ${a//x/y} ${a/#x} ${a^^} ${a@Q}", "echo \"${a:-\"b\"}\" ${a:-${b:-c}}",
        "echo ${} ${a b} ${(f)a}",
      ],
      Bash,
    ),
    content=(
      #|"echo ${a} ${#a} ${#} ${##} ${!a} ${!a*} ${!a[@]} ${a[1]}"
      #|(cmd 'echo' (param a) (param prefix# a) (param #) (param prefix# #) (param prefix! a) (param prefix! a *) (param prefix! a[@]) (param a[1]))
      #|
      #|"echo ${a:-b c} ${a:=\"d\"} ${a%%*.} ${a#'}'} ${a:?}"
      #|(cmd 'echo' (param a :- 'b c') (param a := (dq 'd')) (param a %% '*.') (param a # (sq ''}'')) (param a :?))
      #|
      #|"echo ${a:1:$b} ${a//x/y} ${a/#x} ${a^^} ${a@Q}"
      #|(cmd 'echo' (param a : (word '1:' $b)) (param a // 'x/y') (param a /# 'x') (param a ^^) (param a @ 'Q'))
      #|
      #|"echo \"${a:-\"b\"}\" ${a:-${b:-c}}"
      #|(cmd 'echo' (dq (param a :- (dq 'b'))) (param a :- (param b :- 'c')))
      #|
      #|"echo ${} ${a b} ${(f)a}"
      #|(cmd 'echo' (param) (param a ' b') (param '(f)a'))
      #|
      #|
    ),
  )
}

///|
test "arrays" {
  inspect(
    golden(
      [
        "a=(b \"c\" [2]=d [k]+=e [a-z]*) f=()", "a[0]=x a[$i + 1]+=y cmd", "declare -a a=(b) c[1]=d",
        "a=(\n  b # comment\n\n  c\n)", "a=\\\n(b c) d+=\\\n\\\n(e)", "ab\\\n1c\\\n=(x) d+\\\n=(y)",
        "a[0]* b[c]",
      ],
      Bash,
    ),
    content=(
      #|"a=(b \"c\" [2]=d [k]+=e [a-z]*) f=()"
      #|(cmd (= a (array 'b' (dq 'c') (= [2] 'd') (+= [k] 'e') (word '[a-z]' '*'))) (= f (array)))
      #|
      #|"a[0]=x a[$i + 1]+=y cmd"
      #|(cmd (= a[0] 'x') (+= a[$i + 1] 'y') 'cmd')
      #|
      #|"declare -a a=(b) c[1]=d"
      #|(cmd 'declare' '-a' (= a (array 'b')) (= c[1] 'd'))
      #|
      #|"a=(\n  b # comment\n\n  c\n)"
      #|(cmd (= a (array 'b' 'c')))
      #|
      #|"a=\\\n(b c) d+=\\\n\\\n(e)"
      #|(cmd (= a (array 'b' 'c')) (+= d (array 'e')))
      #|
      #|"ab\\\n1c\\\n=(x) d+\\\n=(y)"
      #|(cmd (= ab1c (array 'x')) (+= d (array 'y')))
      #|
      #|"a[0]* b[c]"
      #|(cmd (word 'a' '[0]' '*') (word 'b' '[c]'))
      #|
      #|
    ),
  )
}

///|
test "substitutions" {
  inspect(
    golden(
      [
        "echo $(a $(b \"$(c)\")) `d`", "echo \"$(cmd \"$x\")\"", "echo `a \\`b \\$c\\` d`",
        "echo \"`a \\\"b\\\"`\"", "echo $(case x in a) b;; esac)", "echo $(a # )\n)",
        "echo $(<f)", "echo ${ a; } ${| b; }",
      ],
      Bash,
    ),
    content=(
      #|"echo $(a $(b \"$(c)\")) `d`"
      #|(cmd 'echo' ($ [(cmd 'a' ($ [(cmd 'b' (dq ($ [(cmd 'c')])))]))]) (` [(cmd 'd')]))
      #|
      #|"echo \"$(cmd \"$x\")\""
      #|(cmd 'echo' (dq ($ [(cmd 'cmd' (dq $x))])))
      #|
      #|"echo `a \\`b \\$c\\` d`"
      #|(cmd 'echo' (` [(cmd 'a' (` [(cmd 'b' \$c)]) 'd')]))
      #|
      #|"echo \"`a \\\"b\\\"`\""
      #|(cmd 'echo' (dq (` [(cmd 'a' (dq 'b'))])))
      #|
      #|"echo $(case x in a) b;; esac)"
      #|(cmd 'echo' ($ [(case 'x' ('a' [(cmd 'b')] ;;))]))
      #|
      #|"echo $(a # )\n)"
      #|(cmd 'echo' ($ [(cmd 'a')]))
      #|
      #|"echo $(<f)"
      #|(cmd 'echo' ($ [(cmd (< 'f'))]))
      #|
      #|"echo ${ a; } ${| b; }"
      #|(cmd 'echo' (${ [(cmd 'a')]) (${ [(cmd 'b')]))
      #|
      #|
    ),
  )
}

///|
test "arithmetic or command substitution" {
  inspect(
    golden(
      [
        "echo $((1 + 2)) $((a[1] + (b)))", "echo $((echo a); (echo b))", "echo $((a) )",
        "((a); (b))", "echo $[1 + a[2]]",
      ],
      Bash,
    ),
    content=(
      #|"echo $((1 + 2)) $((a[1] + (b)))"
      #|(cmd 'echo' (arith '$((1 + 2))') (arith '$((a[1] + (b)))'))
      #|
      #|"echo $((echo a); (echo b))"
      #|(cmd 'echo' ($ [(subshell [(cmd 'echo' 'a')]) (subshell [(cmd 'echo' 'b')])]))
      #|
      #|"echo $((a) )"
      #|(cmd 'echo' ($ [(subshell [(cmd 'a')])]))
      #|
      #|"((a); (b))"
      #|(subshell [(subshell [(cmd 'a')]) (subshell [(cmd 'b')])])
      #|
      #|"echo $[1 + a[2]]"
      #|(cmd 'echo' (arith '$[1 + a[2]]'))
      #|
      #|
    ),
  )
}

///|
test "extended globs" {
  inspect(
    golden(["ls !(a|b) x@(c|!(d)) +(e f)", "!(a)", "f+() { a; }"], Bash),
    content=(
      #|"ls !(a|b) x@(c|!(d)) +(e f)"
      #|(cmd 'ls' (glob '!(a|b)') (word 'x' (glob '@(c|!(d))')) (glob '+(e f)'))
      #|
      #|"!(a)"
      #|(pipe ! (subshell [(cmd 'a')]))
      #|
      #|"f+() { a; }"
      #|(function 'f+' (group [(cmd 'a')]))
      #|
      #|
    ),
  )
}

///|
test "heredocs" {
  inspect(
    golden(
      [
        "cat <<A <<-'B' | c\na $x $(d) \\$ \\a\nA\n\tb $x\n\tB\ne", "cat <<A && b\n1\nA\nc",
        "x=$(cat <<A\n$(cat <<B\n2\nB\n)\n1\nA\n)", "cat <<A $(cat <<B\nb\nB\n) c\na\nA\nd",
        "cat <<A\nx\\\nA\nA\nb", "cat <<A\nopen", "cat <<\"A B\"\n`\nA B\n", "cat $(cat <<A)\na\nA\nb",
        "f() {\n\tcat <<-A\n\ta\n\tA\n}",
      ],
      Bash,
    ),
    content=(
      #|"cat <<A <<-'B' | c\na $x $(d) \\$ \\a\nA\n\tb $x\n\tB\ne"
      #|(pipe (cmd 'cat' (<< 'A' (body 'a ' $x ' ' ($ [(cmd 'd')]) ' ' (esc '$') ' \a\n')) (<<- (sq ''B'') (body '\tb $x\n'))) | (cmd 'c'))
      #|(cmd 'e')
      #|
      #|"cat <<A && b\n1\nA\nc"
      #|(and-or (cmd 'cat' (<< 'A' (body '1\n'))) && (cmd 'b'))
      #|(cmd 'c')
      #|
      #|"x=$(cat <<A\n$(cat <<B\n2\nB\n)\n1\nA\n)"
      #|(cmd (= x ($ [(cmd 'cat' (<< 'A' (body ($ [(cmd 'cat' (<< 'B' (body '2\n')))]) '\n1\n')))])))
      #|
      #|"cat <<A $(cat <<B\nb\nB\n) c\na\nA\nd"
      #|(cmd 'cat' ($ [(cmd 'cat' (<< 'B' (body 'b\n')))]) 'c' (<< 'A' (body 'a\n')))
      #|(cmd 'd')
      #|
      #|"cat <<A\nx\\\nA\nA\nb"
      #|(cmd 'cat' (<< 'A' (body 'x' 'A\n')))
      #|(cmd 'b')
      #|
      #|"cat <<A\nopen"
      #|(cmd 'cat' (<< 'A' (body 'open')))
      #|
      #|"cat <<\"A B\"\n`\nA B\n"
      #|(cmd 'cat' (<< (dq 'A B') (body '`\n')))
      #|
      #|"cat $(cat <<A)\na\nA\nb"
      #|(cmd 'cat' ($ [(cmd 'cat' (<< 'A' (body 'a\n')))]))
      #|(cmd 'b')
      #|
      #|"f() {\n\tcat <<-A\n\ta\n\tA\n}"
      #|(function 'f' (group [(cmd 'cat' (<<- 'A' (body '\ta\n')))]))
      #|
      #|
    ),
  )
}

///|
test "constructs with a different meaning in POSIX sh" {
  inspect(
    golden(
      [
        "echo &>f", "echo a &>>f", "echo $\"a\" $[1]", "{fd}>f time a", "echo \"${a:-it's}\" $'b'",
        "a[ b", "a[1]=b c+=d",
      ],
      Posix,
    ),
    content=(
      #|"echo &>f"
      #|(& (cmd 'echo'))
      #|(cmd (> 'f'))
      #|
      #|"echo a &>>f"
      #|(& (cmd 'echo' 'a'))
      #|(cmd (>> 'f'))
      #|
      #|"echo $\"a\" $[1]"
      #|(cmd 'echo' (word '$' (dq 'a')) (word '$' '[1]'))
      #|
      #|"{fd}>f time a"
      #|(cmd '{fd}' 'time' 'a' (> 'f'))
      #|
      #|"echo \"${a:-it's}\" $'b'"
      #|(cmd 'echo' (dq (param a :- 'it's')) (sq '$'b''))
      #|
      #|"a[ b"
      #|(cmd 'a[' 'b')
      #|
      #|"a[1]=b c+=d"
      #|(cmd (= a[1] 'b') (+= c 'd'))
      #|
      #|
    ),
  )
}

///|
test "adjacent redirections, continued regular expressions, and empty globs" {
  inspect(
    golden(
      [
        "echo hi 2>&1>/dev/null", "echo hi 2>&1 >/dev/null", "[[ $x =~ ^abc\\\ndef$ ]]",
        "echo @() a?()b",
      ],
      Bash,
    ),
    content=(
      #|"echo hi 2>&1>/dev/null"
      #|(cmd 'echo' 'hi' (2>& '1') (> '/dev/null'))
      #|
      #|"echo hi 2>&1 >/dev/null"
      #|(cmd 'echo' 'hi' (2>& '1') (> '/dev/null'))
      #|
      #|"[[ $x =~ ^abc\\\ndef$ ]]"
      #|(cond ($x =~ (word '^abc' 'def' '$')))
      #|
      #|"echo @() a?()b"
      #|(cmd 'echo' (glob '@()') (word 'a' (glob '?()') 'b'))
      #|
      #|
    ),
  )
}

///|
test "Bats tests" {
  let source = "@test \"a b\" { c; }\n@test a b {\nc\n}\nd @test"
  inspect(
    golden([source], Bats),
    content=(
      #|"@test \"a b\" { c; }\n@test a b {\nc\n}\nd @test"
      #|(test "a b" (group [(cmd 'c')]))
      #|(test a b (group [(cmd 'c')]))
      #|(cmd 'd' '@test')
      #|
      #|
    ),
  )
  // Bash では通常のコマンド。
  inspect(
    golden(["@test a"], Bash),
    content=(
      #|"@test a"
      #|(cmd '@test' 'a')
      #|
      #|
    ),
  )
}

///|
test "Zsh words" {
  inspect(
    golden(
      [
        "echo $a[1] \"$a[(r)x y]\" $#a $+a[b] $=a a$", "echo ${(f)a[1][2]:#b} ${${a#b}:h}",
        "echo *(.) (a|b)*~c <1-10> a=(1 2)", "a=(*(.) $b) 1=c d==(e)", "typeset -A m=(a 1); integer n=1",
        "{ echo a}", "{a}", "echo {a,b} }x", "a=\\\n(1  2; b",
      ],
      Zsh,
    ),
    content=(
      #|"echo $a[1] \"$a[(r)x y]\" $#a $+a[b] $=a a$"
      #|(cmd 'echo' (word $a '[1]') (dq $a '[(r)x y]') $#a (word $+a '[b]') $=a (word 'a' '$'))
      #|
      #|"echo ${(f)a[1][2]:#b} ${${a#b}:h}"
      #|(cmd 'echo' (param prefix(f) a[1] :# 'b') (param '${a#b}' : 'h'))
      #|
      #|"echo *(.) (a|b)*~c <1-10> a=(1 2)"
      #|(cmd 'echo' (word '*' (glob '(.)')) (word (glob '(a|b)') '*~c') '<1-10>' (word 'a=' (glob '(1 2)')))
      #|
      #|"a=(*(.) $b) 1=c d==(e)"
      #|(cmd (= a (array (word '*' (glob '(.)')) $b)) (= 1 'c') (= d (= [(cmd 'e')])))
      #|
      #|"typeset -A m=(a 1); integer n=1"
      #|(cmd 'typeset' '-A' (= m (array 'a' '1')))
      #|(cmd 'integer' (= n '1'))
      #|
      #|"{ echo a}"
      #|(group [(cmd 'echo' 'a')])
      #|
      #|"{a}"
      #|(group [(cmd 'a')])
      #|
      #|"echo {a,b} }x"
      #|(cmd 'echo' '{a,b}' '}x')
      #|
      #|"a=\\\n(1  2; b"
      #|(cmd (= a (glob '(1  2')))
      #|(cmd 'b')
      #|
      #|
    ),
  )
}

///|
test "Zsh commands" {
  inspect(
    golden(
      [
        "if [[ a ]] { b } elif (( c )) { d } else { e }", "if (( a )) b && c", "for a b in 1 2; do c; done",
        "for a (1 2) b", "for a; { b }", "foreach a (1) b; end", "repeat 3 { a }",
        "while (a) b", "() { a } b >c", "function { a }", "f g () a", "{ a } always { b } >c",
        "case a { (b|c)*) d;| (e) f }", "case a in (not ok*) b;; esac", "a &! b &>>| c",
        "<a while b; do c; done", "a() { }", "[[ -prefix 1 a && b\n == (c|d) ]]",
      ],
      Zsh,
    ),
    content=(
      #|"if [[ a ]] { b } elif (( c )) { d } else { e }"
      #|(if [(cond 'a')] [(cmd 'b')] [(arith ' c ')] [(cmd 'd')] else [(cmd 'e')])
      #|
      #|"if (( a )) b && c"
      #|(if [(arith ' a ')] [(and-or (cmd 'b') && (cmd 'c'))])
      #|
      #|"for a b in 1 2; do c; done"
      #|(for 'a' 'b' in '1' '2' [(cmd 'c')])
      #|
      #|"for a (1 2) b"
      #|(for 'a' in '1' '2' [(cmd 'b')])
      #|
      #|"for a; { b }"
      #|(for 'a' [(cmd 'b')])
      #|
      #|"foreach a (1) b; end"
      #|(for 'a' in '1' [(cmd 'b')])
      #|
      #|"repeat 3 { a }"
      #|(repeat '3' [(cmd 'a')])
      #|
      #|"while (a) b"
      #|(while [(subshell [(cmd 'a')])] [(cmd 'b')])
      #|
      #|"() { a } b >c"
      #|(function (group [(cmd 'a')]) args 'b' (> 'c'))
      #|
      #|"function { a }"
      #|(function (group [(cmd 'a')]))
      #|
      #|"f g () a"
      #|(function 'f' 'g' (cmd 'a'))
      #|
      #|"{ a } always { b } >c"
      #|(always [(cmd 'a')] [(cmd 'b')] (> 'c'))
      #|
      #|"case a { (b|c)*) d;| (e) f }"
      #|(case 'a' ((word (glob '(b|c)') '*') [(cmd 'd')] ;|) ('e' [(cmd 'f')]))
      #|
      #|"case a in (not ok*) b;; esac"
      #|(case 'a' ((glob 'not ok*') [(cmd 'b')] ;;))
      #|
      #|"a &! b &>>| c"
      #|(& (cmd 'a'))
      #|(cmd 'b' (&>>| 'c'))
      #|
      #|"<a while b; do c; done"
      #|(while [(cmd 'b')] [(cmd 'c')] (< 'a'))
      #|
      #|"a() { }"
      #|(function 'a' (group []))
      #|
      #|"[[ -prefix 1 a && b\n == (c|d) ]]"
      #|(cond ((-prefix '1' 'a') && ('b' == (glob '(c|d)'))))
      #|
      #|
    ),
  )
}
