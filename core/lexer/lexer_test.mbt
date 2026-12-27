///|
/// `mode` だけで最後まで読んだトークン。
fn lex(
  source : String,
  mode : @lexer.Mode,
  dialect~ : @syntax.Dialect = Bash,
) -> Array[(@syntax.TokenKind, String)] {
  let lexer : @lexer.Lexer = { text: source, limit: source.length(), dialect, }
  let tokens = []
  let mut offset = 0
  while lexer.next(offset, mode) is token && !(token.kind is Eof) {
    tokens.push((token.kind, source[token.start:token.end].to_owned()))
    offset = token.end
  }
  tokens
}

///|
test "the mode decides how the same text is split" {
  let source = "a |b}"
  assert_eq(lex(source, Word), [
    (Literal, "a"),
    (Blank, " "),
    (Pipe, "|"),
    (Literal, "b}"),
  ])
  assert_eq(lex(source, DoubleQuote), [(Literal, "a |b}")])
  assert_eq(lex(source, Parameter), [(Literal, "a |b"), (RBrace, "}")])
  assert_eq(lex(source, Regex), [(Literal, "a"), (Blank, " "), (Literal, "|b}")])
  assert_eq(lex(source, Group), [(Literal, "a |b}")])
  assert_eq(lex("a[1];'b'", Arithmetic), [
    (Literal, "a"),
    (LBracket, "["),
    (Literal, "1"),
    (RBracket, "]"),
    (Semi, ";"),
    (SingleQuoted, "'b'"),
  ])
  assert_eq(lex("'\"\\\"\\a", Heredoc), [(Literal, "'\"\\\"\\a")])
  assert_eq(lex("a'}", QuotedParameter), [(Literal, "a'"), (RBrace, "}")])
  assert_eq(lex("a<b<(", Parameter), [(Literal, "a<b"), (ProcessOpen, "<(")])
  assert_eq(lex(">\\\n(", Parameter), [(ProcessOpen, ">\\\n(")])
  assert_eq(lex("$\\\n*", DoubleQuote), [(Variable, "$\\\n*")])
  assert_eq(lex("$\\\na\\\nb", Word), [(Variable, "$\\\na\\\nb")])
  assert_eq(lex("$\\\n{", DoubleQuote), [(ParameterOpen, "$\\\n{")])
  assert_eq(lex("$\\\n(", Word), [(CommandOpen, "$\\\n(")])
  assert_eq(lex("$\\\n(", Word, dialect=Zsh), [(CommandOpen, "$\\\n(")])
  assert_eq(lex("$\\\n((", Word), [(ArithmeticOpen, "$\\\n((")])
  assert_eq(lex("$\\\n[", Word), [(LegacyArithmeticOpen, "$\\\n[")])
  assert_eq(lex("$\\\n{", DoubleQuote, dialect=Zsh), [
    (Literal, "$"),
    (LineContinuation, "\\\n"),
    (Literal, "{"),
  ])
  assert_eq(lex("a<(", Parameter, dialect=Posix), [(Literal, "a<(")])
  assert_eq(lex("a<(", Parameter, dialect=Zsh), [(Literal, "a<(")])
}

///|
test "comments start only at a word boundary" {
  assert_eq(lex("#a\r\n#b", Word), [
    (Comment, "#a"),
    (Newline, "\r\n"),
    (Comment, "#b"),
  ])
  assert_eq(lex("a#b", Word), [(Literal, "a#b")])
  assert_eq(lex("#b", WordPart), [(Literal, "#b")])
}

///|
test "file descriptors must touch the operator" {
  assert_eq(lex("2>", Word), [(IoNumber, "2"), (Great, ">")])
  assert_eq(lex("2 >", Word), [(Literal, "2"), (Blank, " "), (Great, ">")])
  assert_eq(lex("{fd}<", Word), [(IoVariable, "{fd}"), (Less, "<")])
  assert_eq(lex("{fd}<", Word, dialect=Posix), [(Literal, "{fd}"), (Less, "<")])
  assert_eq(lex("2<(", Word), [(Literal, "2"), (ProcessOpen, "<(")])
  assert_eq(lex("1&>", Word), [(Literal, "1"), (AndGreat, "&>")])
}

///|
test "file descriptors in Zsh" {
  assert_eq(lex("1&>", Word, dialect=Zsh), [(IoNumber, "1"), (AndGreat, "&>")])
  assert_eq(lex("1&>>", Word, dialect=Zsh), [
    (IoNumber, "1"),
    (AndDGreat, "&>>"),
  ])
  assert_eq(lex("{fd}&>", Word, dialect=Zsh), [
    (IoVariable, "{fd}"),
    (AndGreat, "&>"),
  ])
  assert_eq(lex("1&", Word, dialect=Zsh), [(Literal, "1"), (And, "&")])
  assert_eq(lex("12&>", Word, dialect=Zsh), [(Literal, "12"), (AndGreat, "&>")])
  assert_eq(lex("12>", Word, dialect=Zsh), [(Literal, "12"), (Great, ">")])
}

///|
test "`<<(` and `>>(` in Zsh are `<` or `>` and a process substitution" {
  assert_eq(lex("<<(", Word, dialect=Zsh), [(Less, "<"), (ProcessOpen, "<(")])
  assert_eq(lex("<<<(", Word, dialect=Zsh), [(TLess, "<<<"), (ExtglobOpen, "(")])
  assert_eq(lex("<<-(", Word, dialect=Zsh), [
    (DLessDash, "<<-"),
    (ExtglobOpen, "("),
  ])
  assert_eq(lex("<<(", Word), [(DLess, "<<"), (LParen, "(")])
  assert_eq(lex(">>(", Word, dialect=Zsh), [(Great, ">"), (ProcessOpen, ">(")])
  assert_eq(lex("2>>(", Word, dialect=Zsh), [
    (IoNumber, "2"),
    (Great, ">"),
    (ProcessOpen, ">("),
  ])
  assert_eq(lex(">>>(", Word, dialect=Zsh), [
    (DGreat, ">>"),
    (ProcessOpen, ">("),
  ])
  assert_eq(lex(">>(", Word), [(DGreat, ">>"), (LParen, "(")])
}

///|
test "longest operator wins" {
  let operators : Array[(@syntax.TokenKind, String)] = [
    (And, "&"),
    (AndAnd, "&&"),
    (AndGreat, "&>"),
    (AndDGreat, "&>>"),
    (Pipe, "|"),
    (PipePipe, "||"),
    (PipeAnd, "|&"),
    (Semi, ";"),
    (SemiSemi, ";;"),
    (SemiAnd, ";&"),
    (SemiSemiAnd, ";;&"),
    (Less, "<"),
    (DLess, "<<"),
    (DLessDash, "<<-"),
    (TLess, "<<<"),
    (LessAnd, "<&"),
    (LessGreat, "<>"),
    (Great, ">"),
    (DGreat, ">>"),
    (GreatAnd, ">&"),
    (GreatPipe, ">|"),
    (LParen, "("),
    (RParen, ")"),
  ]
  for operator in operators {
    assert_eq(lex("a\{operator.1}b", Word), [
      (Literal, "a"),
      operator,
      (Literal, "b"),
    ])
  }
  assert_eq(lex("&>>", Word, dialect=Posix), [(And, "&"), (DGreat, ">>")])
}

///|
test "surrogate pairs are not split" {
  assert_eq(lex("\\😀é", Word), [(Escape, "\\😀"), (Literal, "é")])
}
