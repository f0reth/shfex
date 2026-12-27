///|
/// SH007: `for x in $(ls ...)`。空白や glob 文字を含むファイル名が分割される。
fn for_in_ls(context : Context, node : @syntax.Node) -> Unit {
  guard node.kind is (ForClause | SelectClause) &&
    @ast.ForClause(node).words() is Some(words) else {
    return
  }
  for word in words {
    for part in word.parts() {
      let substitution = match part {
        Command(substitution) | Backtick(substitution) => substitution
        // `${| ls; }` は `ls` の出力ではなく `REPLY` の値になる。Zsh は `${ ls; }` の結果を分割しない。
        BraceCommand(substitution) if !substitution.is_reply() &&
          !(context.options.dialect is Zsh) => substitution
        _ => continue
      }
      guard substitution.body().statements() is [{ command, .. }, ..] else {
        continue
      }
      let command = match command {
        Pipeline(pipeline) => pipeline.commands().get(0)
        command => Some(command)
      }
      if command is Some(Simple(@ast.SimpleCommand(command))) &&
        context.command_name(command) is Some("ls") {
        let { start, end, .. } = substitution.0
        context.report(
          "SH007",
          Warning,
          start,
          end,
          "iterating over the output of `ls` breaks on special file names; use a glob",
        )
      }
    }
  }
}
