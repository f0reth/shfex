///|
/// SH010: POSIX sh での Bash 固有構文。Parser が構文の完結を確認して記録したもの。
fn posix_bashism(context : Context, _node : @syntax.Node) -> Unit {
  guard context.ancestors.is_empty() else { return }
  for extension in context.parsed.extensions {
    let { construct, start, end, } = extension
    context.report(
      "SH010",
      Error,
      start,
      end,
      "not defined in POSIX sh: \{construct}",
    )
  }
}
