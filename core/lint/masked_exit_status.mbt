///|
/// SH012: `local x=$(cmd)` のように、宣言の終了コードがコマンドの終了コードを隠す代入。
fn masked_exit_status(context : Context, node : @syntax.Node) -> Unit {
  guard context.command_name(node)
    is Some(
      "local"
      | "export"
      | "declare"
      | "typeset"
      | "readonly"
      | "integer"
      | "float" as name,
    ) else {
    return
  }
  for argument in @ast.SimpleCommand(node).arguments() {
    if argument.kind is Assignment &&
      @ast.Assignment(argument).value() is Some(value) &&
      context.has_command_substitution(value.0) {
      context.report(
        "SH012",
        Warning,
        argument.start,
        argument.end,
        "`\{name}` hides the exit status of the command; assign the value separately",
      )
    }
  }
}

///|
/// `${a:-$(b)}` や `$((1 + $(b)))` のように、展開の内側にあるものも含む。
/// プロセス置換の終了コードは、分けて代入しても得られないため除く。
fn Context::has_command_substitution(
  self : Context,
  node : @syntax.Node,
) -> Bool {
  match node.kind {
    CommandSubstitution | BacktickSubstitution | BraceCommandSubstitution =>
      true
    ProcessSubstitution => false
    kind => {
      let exits = kind is ParameterExpansion &&
        self.exits_if_unset(ParameterExpansion(node))
      node.children.any(child => {
        child is Node(child) &&
        !(exits && child.kind is Word) &&
        self.has_command_substitution(child)
      })
    }
  }
}

///|
/// 演算子が `:?` か `?`。後ろの単語を評価すると、シェルが終了する。
fn Context::exits_if_unset(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  expansion.operator() is Some(operator) &&
  @syntax.without_continuations(operator.text(self.source)) is (":?" | "?")
}
