///|
/// SH001: 単語分割や glob 展開が起きる位置の、引用符のない変数。
///
/// コマンド名と `for` の単語は、分割を意図した使い方（`$CC`、`for x in $list`）が
/// 多いため対象外とする。
fn unquoted_variable(context : Context, node : @syntax.Node) -> Unit {
  match node.kind {
    SimpleCommand =>
      for argument in @ast.SimpleCommand(node).arguments() {
        if argument.kind is Word {
          check_unquoted(context, @ast.Word(argument))
        }
      }
    ArrayLiteral =>
      for child in node.children {
        if child is Node({ kind: Word, .. } as word) {
          check_unquoted(context, @ast.Word(word))
        }
      }
    _ => ()
  }
}

///|
fn check_unquoted(context : Context, word : @ast.Word) -> Unit {
  for part in word.parts() {
    match part {
      Variable(token) => {
        // 分割されない特殊変数と、個別のルールで扱う `$@`、`$*` は対象外。
        let is_special = unescaped(context, token)
          is ("$@" | "$*" | "$?" | "$#" | "$$" | "$!" | "$-")
        if !is_special {
          report_unquoted(
            context,
            token.text(context.source),
            token.start,
            token.end,
            true,
          )
        }
      }
      Parameter(expansion) =>
        if is_splittable(context, expansion) {
          let { start, end, .. } = expansion.0
          let text = context.source[start:end]
          // 全体を引用すると、内側の `'` は引用符として働かなくなる。
          report_unquoted(context, text, start, end, !text.contains("'"))
        }
      _ => ()
    }
  }
}

///|
/// バッククォートの内側では、`\$?` のように名前の前や途中にエスケープが残る。
fn unescaped(context : Context, token : @syntax.Token) -> String {
  token.text(context.source).to_owned().replace_all(old="\\", new="")
}

///|
fn is_splittable(
  context : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  guard expansion.name() is Some(name) else { return false }
  // `${#name}` は数値になる。
  if expansion.prefix() is Some(prefix) && prefix.text(context.source) == "#" {
    return false
  }
  if unescaped(context, name) is ("@" | "*" | "?" | "#" | "$" | "!" | "-") {
    return false
  }
  let is_list = expansion.subscript() is Some(subscript) &&
    context.source[subscript.start:subscript.end] is ("[@]" | "[*]")
  !is_list && !is_optional_argument(context, expansion)
}

///|
/// `${dir:+-C "$dir"}` のように、値があるときだけ引数を渡す書き方。引用すると壊れる。
fn is_optional_argument(
  context : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  guard expansion.operator() is Some(operator) &&
    operator.text(context.source) is (":+" | "+") &&
    expansion.word() is Some(word) else {
    return false
  }
  word.parts().any(part => part is (DoubleQuoted(_) | SingleQuoted(_)))
}

///|
fn report_unquoted(
  context : Context,
  text : StringView,
  start : Int32,
  end : Int32,
  fixable : Bool,
) -> Unit {
  let fixes : Array[@diagnostic.Fix] = if fixable {
    [
      {
        title: "Quote the variable",
        safe: false,
        edits: [
          { start, end: start, text: "\"", },
          { start: end, end, text: "\"", },
        ],
      },
    ]
  } else {
    []
  }
  context.diagnostics.push({
    code: "SH001",
    message: "`\{text}` is unquoted and undergoes word splitting and globbing",
    severity: Warning,
    start,
    end,
    fixes,
  })
}
