///|
/// SH009: POSIX sh と Zsh の `[ ... ]` での `==`。
fn posix_test_equality(context : Context, node : @syntax.Node) -> Unit {
  let message = match context.options.dialect {
    Posix => "`==` is not defined for `[` in POSIX sh; use `=`"
    // `=cmd` は、コマンドのパスに展開される。
    Zsh => "Zsh expands an unquoted `==` as a command path and fails; use `=`"
    Bash | Bats => return
  }
  guard context.command_name(node) is Some("[") else { return }
  let arguments = @ast.SimpleCommand(node).arguments()
  let texts = arguments.map(argument => context.text(argument))
  guard texts is [.. operands, "]"] else { return }
  for i in 1..<(operands.length() - 1) {
    guard operands[i] == "==" && is_expression_start(operands, i - 1) else {
      continue
    }
    let { start, end, .. } = arguments[i]
    // `-o` や `(` は比較対象の文字列でもありうるため、複合式では演算子と断定できない。
    let is_certain = operands is ([_, _, _] | ["!", _, _, _])
    context.report(
      "SH009",
      Error,
      start,
      end,
      message,
      fixes=if is_certain {
        [
          {
            title: "Replace `==` with `=`",
            safe: true,
            edits: [{ start, end, text: "=", }],
          },
        ]
      } else {
        []
      },
    )
  }
}

///|
/// `==` の左辺は式の先頭にある。`[ "$x" = == ]` の `==` は右辺なので、演算子とみなさない。
fn is_expression_start(operands : ArrayView[StringView], index : Int32) -> Bool {
  // 引数が 3 つなら必ず二項演算なので、先頭の `!` も左辺になる。それ以外の `!` は否定。
  if operands[index] == "!" && operands.length() != 3 {
    return false
  }
  index == 0 ||
  operands[index - 1] is ("!" | "-a" | "-o" | "\\(" | "'('" | "\"(\"")
}
