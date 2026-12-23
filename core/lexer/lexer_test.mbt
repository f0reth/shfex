///|
fn lex(source : String) -> Array[(@lexer.TokenKind, String)] {
  @lexer.tokenize(source).map(token => {
    (token.kind, source[token.start:token.end].to_owned())
  })
}

///|
test "words, blanks and quotes" {
  assert_eq(lex("a=b'c d' \t\"$x \\\" y\"z"), [
    (Word, "a=b"),
    (SingleQuoted, "'c d'"),
    (Blank, " \t"),
    (DoubleQuoted, "\"$x \\\" y\""),
    (Word, "z"),
  ])
}

///|
test "escapes" {
  assert_eq(lex("a\\ b\\;c"), [(Word, "a\\ b\\;c")])
  assert_eq(lex("a\\\nb \\\r\n"), [
    (Word, "a"),
    (LineContinuation, "\\\n"),
    (Word, "b"),
    (Blank, " "),
    (LineContinuation, "\\\r\n"),
  ])
}

///|
test "newlines" {
  assert_eq(lex("a\nb\r\nc\rd"), [
    (Word, "a"),
    (Newline, "\n"),
    (Word, "b"),
    (Newline, "\r\n"),
    (Word, "c\rd"),
  ])
}

///|
test "comments start only at a word boundary" {
  assert_eq(lex("#!/bin/sh\r\na#b \"c\"#d $# ;#e"), [
    (Comment, "#!/bin/sh"),
    (Newline, "\r\n"),
    (Word, "a#b"),
    (Blank, " "),
    (DoubleQuoted, "\"c\""),
    (Word, "#d"),
    (Blank, " "),
    (Word, "$#"),
    (Blank, " "),
    (Operator, ";"),
    (Comment, "#e"),
  ])
  assert_eq(lex("a\\\n#b"), [
    (Word, "a"),
    (LineContinuation, "\\\n"),
    (Word, "#b"),
  ])
}

///|
test "longest operator wins" {
  let operators = [
    "&", "&&", "&>", "&>>", "|", "||", "|&", ";", ";;", ";&", ";;&", "<", "<<", "<<-",
    "<<<", "<&", "<>", ">", ">>", ">&", ">|", "(", ")",
  ]
  for operator in operators {
    assert_eq(lex("a\{operator}b"), [
      (Word, "a"),
      (Operator, operator),
      (Word, "b"),
    ])
  }
}

///|
test "tokens cover the whole source" {
  let sources = [
    "", "'open", "\"open\\", "\\", "echo 'é😀' # 日本語\n", "\r", "a\r\r\n",
    "\"$(cmd \"$x\")\"", "cat <<EOF\nit's\nEOF\n",
  ]
  for source in sources {
    let mut end = 0
    for token in @lexer.tokenize(source) {
      assert_eq(token.start, end)
      assert_true(token.end > token.start)
      end = token.end
    }
    assert_eq(end, source.length())
  }
}
