///|
/// SH019: 関数の外の `local`。Zsh 以外では実行時エラーになる。
fn local_outside_function(context : Context, node : @syntax.Node) -> Unit {
  // shebang のないファイルは、関数の中から `source` で読み込まれることがある。
  if !(context.options.dialect is Zsh) &&
    context.options.is_dialect_known &&
    context.command_name(node) is Some("local") &&
    !context.is_in_function() {
    context.report(
      "SH019",
      Error,
      node.start,
      node.end,
      "`local` can only be used in a function",
    )
  }
}

///|
fn Context::is_in_function(self : Context) -> Bool {
  self.ancestors.any(node => node.kind is (FunctionDefinition | TestDefinition))
}
