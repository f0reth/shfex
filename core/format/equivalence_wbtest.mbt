///|
fn is_accepted(before : String, after : String) -> Bool {
  let document = Document::new(before, @parser.parse(before, Bash))
  try verify(document, after, Bash) catch {
    _ => false
  } noraise {
    _ => true
  }
}

///|
test "only syntactic spaces may change" {
  for
    before, after in {
      "a  b;c\n": "a b\nc\n",
      "if a\nthen b; fi": "if a; then\n\tb\nfi\n",
      "a \\\n&& b": "a &&\n\tb\n",
    } {
    assert_true(is_accepted(before, after))
  }
  for
    before, after in {
      "echo one\necho two\n": "echo one echo two\n",
      "a b": "a  c",
      "a": "a &",
      "a 'b  c'": "a 'b c'",
      "a \"$(b  c)\"": "a \"$(b c)\"",
      "a $b": "a \"$b\"",
      "a >b 2>&1": "a 2>&1 >b",
      "a # b": "a # c",
      "a # b\nc": "a\n# b\nc # d",
      "a # b\nc\n": "a\nc # b\n",
      "cat <<A\n b\nA\n": "cat <<A\nb\nA\n",
      " #!/bin/sh": "#!/bin/sh",
      "if a; then b; fi": "if a; then b",
      "# shfex-ignore format\na  b": "# shfex-ignore format\na b",
      "a $b\nc # shfex-ignore SH001": "a $b; c # shfex-ignore SH001",
    } {
    assert_false(is_accepted(before, after))
  }
}

///|
test "syntax errors after the conversion refer to the original source" {
  // Bash では有効で、POSIX sh では構文エラーになる変数名。
  let source = "a\r\n\r\nfor 1x in b; do c; done"
  let document = Document::new(source, @parser.parse(source, Bash))
  assert_eq(
    document.convert_to_lf(Bash).source,
    source.replace_all(old="\r", new=""),
  )
  try document.convert_to_lf(Posix) catch {
    ConversionError(errors) =>
      assert_eq(errors.map(error => source[error.start:error.end].to_owned()), [
        "1x",
      ])
  } noraise {
    _ => fail("a syntax error is expected")
  }
}
