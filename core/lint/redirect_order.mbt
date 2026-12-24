///|
/// SH011: `2>&1 >file` の順序のリダイレクト。標準エラーはファイルに書き込まれない。
fn redirect_order(context : Context, node : @syntax.Node) -> Unit {
  let mut duplicated = None
  for child in node.children {
    guard child is Node({ kind: Redirect, .. } as child) else { continue }
    let redirect = @ast.Redirect(child)
    guard redirect.operator() is Some(operator) else { continue }
    let descriptor = redirect
      .descriptor()
      .map(token => token.text(context.source))
    match operator.kind {
      GreatAnd if descriptor is Some("2") &&
        redirect.target() is Some(target) &&
        target.literal(context.source) is Some("1") =>
        duplicated = Some(child.start)
      Great | DGreat | GreatPipe if descriptor is (None | Some("1")) &&
        duplicated is Some(start) => {
        if !context.is_output_captured(node) {
          context.report(
            "SH011",
            Warning,
            start,
            child.end,
            "`2>&1` before the redirection leaves stderr on the original stdout",
          )
        }
        return
      }
      _ => ()
    }
  }
}

///|
/// 標準出力がパイプやコマンド置換につながる。標準エラーだけを渡すために、
/// 意図してこの順序で書くことが多い。
fn Context::is_output_captured(self : Context, node : @syntax.Node) -> Bool {
  let mut child = node
  for ancestor in self.ancestors.rev_iter() {
    match ancestor.kind {
      CommandSubstitution
      | BacktickSubstitution
      | BraceCommandSubstitution
      | ProcessSubstitution => return true
      Pipeline if has_following_command(ancestor, child) => return true
      _ => child = ancestor
    }
  }
  false
}
