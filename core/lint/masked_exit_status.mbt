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
      has_command_substitution(value) {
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
fn has_command_substitution(word : @ast.Word) -> Bool {
  word
  .parts()
  .any(part => {
    match part {
      Command(_) | Backtick(_) | BraceCommand(_) => true
      DoubleQuoted(word) => has_command_substitution(word)
      _ => false
    }
  })
}
