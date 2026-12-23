///|
/// SH009: POSIX sh の `[ ... ]` での `==`。
fn posix_test_equality(context : Context, node : @syntax.Node) -> Unit {
  guard context.dialect is Posix && node.kind is SimpleCommand else { return }
  let command = @ast.SimpleCommand(node)
  guard command.name() is Some(name) &&
    name.literal(context.source) is Some("[") else {
    return
  }
  let arguments = command.arguments()
  let texts = arguments.map(argument => {
    context.source[argument.start:argument.end]
  })
  guard texts is [.. operands, "]"] else { return }
  for i in 1..<(operands.length() - 1) {
    guard operands[i] == "==" && is_expression_start(operands, i - 1) else {
      continue
    }
    let { start, end, .. } = arguments[i]
    // `-o` や `(` は比較対象の文字列でもありうるため、複合式では演算子と断定できない。
    let is_certain = operands is ([_, _, _] | ["!", _, _, _])
    context.diagnostics.push({
      code: "SH009",
      message: "`==` is not defined for `[` in POSIX sh; use `=`",
      severity: Error,
      start,
      end,
      fixes: if is_certain {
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
    })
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
