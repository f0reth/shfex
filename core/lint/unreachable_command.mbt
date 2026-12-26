///|
/// SH020: `exit` と、関数の中の `return` の後のコマンド。
fn unreachable_command(context : Context, node : @syntax.Node) -> Unit {
  guard node.kind is List else { return }
  let mut exits = false
  for child in node.children {
    guard child is Node(command) && @ast.Command::from_node(command) is Some(_) else {
      continue
    }
    if exits {
      context.report(
        "SH020",
        Warning,
        command.start,
        command.end,
        "this command is never executed",
      )
      return
    }
    let is_exit = match context.command_name(command) {
      Some("exit") => true
      Some("return") => context.is_in_function()
      _ => false
    }
    // `exit &` は、サブシェルだけを終了する。リダイレクトに失敗すると、終了しない。
    exits = is_exit &&
      @ast.SimpleCommand(command).redirects().is_empty() &&
      !context.has_extra_arguments(command) &&
      !is_background(node, command)
  }
}

///|
/// `exit 1 2` のように引数が多すぎると、Bash と Zsh はエラーを出して実行を続けることがある。
fn Context::has_extra_arguments(self : Context, node : @syntax.Node) -> Bool {
  let arguments = @ast.SimpleCommand(node).arguments()
  let count = arguments.length()
  let has_separator = arguments is [first, ..] && self.text(first) == "--"
  count > (if has_separator { 2 } else { 1 })
}
