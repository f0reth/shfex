///|
/// SH021、SH022: 代入にならず、コマンドとして実行される書き方。

///|
/// SH021: `$x=1`
fn dollar_assignment(context : Context, node : @syntax.Node) -> Unit {
  guard node.kind is SimpleCommand &&
    @ast.SimpleCommand(node).name() is Some(name) &&
    name.parts() is [Variable(variable), Literal(value), ..] &&
    value.text(context.source).has_prefix("=") &&
    !value.text(context.source).has_prefix("==") &&
    is_identifier(
      @syntax.without_continuations(variable.text(context.source))[1:],
    ) else {
    return
  }
  let { start, end, .. } = variable
  context.report(
    "SH021",
    Error,
    start,
    end,
    "this runs a command instead of assigning a variable; remove the `$`",
    fixes=[
      {
        title: "Remove the `$`",
        safe: false,
        edits: [{ start, end: start + 1, text: "", }],
      },
    ],
  )
}

///|
/// SH022: `x = 1` と `x =1`
///
/// `grep = file` のような有効なコマンドと区別するため、変数として参照する名前に限る。
fn spaced_assignment(context : Context, node : @syntax.Node) -> Unit {
  guard context.command_name(node) is Some(name) &&
    is_identifier(name) &&
    @ast.SimpleCommand(node).arguments() is [argument, .. rest] else {
    return
  }
  let text = context.text(argument)
  // `assert_count = 1 file` のように、演算子を引数に取る関数もある。
  guard rest.length() <= (if text == "=" { 1 } else { 0 }) else { return }
  // Zsh では、`=cmd` はコマンドのパスになる。
  let is_path = context.options.dialect is Zsh && text != "="
  if text.has_prefix("=") &&
    !text.has_prefix("==") &&
    !is_path &&
    context.variables.program is Some(program) &&
    program.is_variable(name.to_owned()) &&
    context.is_resolved() {
    context.report(
      "SH022",
      Error,
      node.start,
      argument.end,
      "this runs `\{name}` as a command; remove the spaces around `=` to assign a variable",
    )
  }
}

///|
fn is_identifier(text : StringView) -> Bool {
  text != "" &&
  !(text[0] is ('0'..<='9')) &&
  text.iter().all(char => char is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_'))
}
