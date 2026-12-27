///|
/// SH001、SH002、SH003: 単語分割や glob 展開が起きる位置の、引用符のない展開。

///|
/// 引数と配列の要素。数値だけが意味を持ち、引用しても結果が変わらない位置は除く。
///
/// コマンド名と `for` の単語は、分割を意図した使い方（`$CC`、`for x in $list`）が
/// 多いため含めない。
fn Context::split_words(
  self : Context,
  node : @syntax.Node,
) -> Array[@ast.Word] {
  match node.kind {
    SimpleCommand => {
      let arguments = @ast.SimpleCommand(node).arguments()
      let is_numeric = match self.command_name(node) {
        Some("exit" | "return" | "shift") => return []
        Some("[" | "test") =>
          i => {
            (i > 0 && is_numeric_operator(self.text(arguments[i - 1]))) ||
            (
              i + 1 < arguments.length() &&
              is_numeric_operator(self.text(arguments[i + 1]))
            )
          }
        _ => _ => false
      }
      let words = []
      for i, argument in arguments {
        if argument.kind is Word && !is_numeric(i) {
          words.push(@ast.Word(argument))
        }
      }
      words
    }
    ArrayLiteral =>
      node.children.filter_map(child => {
        match child {
          Node({ kind: Word, .. } as word) => Some(@ast.Word(word))
          _ => None
        }
      })
    _ => []
  }
}

///|
fn is_numeric_operator(text : StringView) -> Bool {
  text is ("-eq" | "-ne" | "-lt" | "-le" | "-gt" | "-ge")
}

///|
/// SH001。Zsh は、変数の値を分割しない。
fn unquoted_variable(context : Context, node : @syntax.Node) -> Unit {
  if context.options.dialect is Zsh {
    return
  }
  for word in context.split_words(node) {
    for part in word.parts() {
      let (start, end) = match part {
        Variable(token) => {
          // 分割されない特殊変数と、個別のルールで扱う `$@`、`$*` は対象外。
          let name = context.unescaped(token)
          guard !(name is ("$@" | "$*" | "$?" | "$#" | "$$" | "$!" | "$-")) else {
            continue
          }
          (token.start, token.end)
        }
        Parameter(expansion) => {
          guard context.is_splittable(expansion) else { continue }
          (expansion.0.start, expansion.0.end)
        }
        _ => continue
      }
      let text = context.source[start:end]
      context.report(
        "SH001",
        Warning,
        start,
        end,
        "`\{text}` is unquoted and undergoes word splitting and globbing",
        // 全体を引用すると、内側の `'` は引用符として働かなくなる。
        fixes=if text.contains("'") {
          []
        } else {
          [quote("Quote the variable", start, end)]
        },
      )
    }
  }
}

///|
/// Zsh は変数の値を分割しないため、リストを作るには、コマンド置換の分割を使う。
/// `a=($(b))` と `compadd $(b)` では、引用すると要素が 1 つになり、壊れる。
fn Context::takes_list(self : Context, node : @syntax.Node) -> Bool {
  guard self.options.dialect is Zsh else { return false }
  match node.kind {
    ArrayLiteral =>
      node.children.filter(child => child is Node({ kind: Word, .. })).length() ==
      1
    // 補完の候補か指定を、複数の引数で受け取る。
    _ =>
      self.command_name(node)
      is Some("compadd" | "_arguments" | "_values" | "_wanted")
  }
}

///|
/// SH002
fn unquoted_command_substitution(
  context : Context,
  node : @syntax.Node,
) -> Unit {
  let takes_list = context.takes_list(node)
  for word in context.split_words(node) {
    let parts = word.parts()
    if takes_list && parts is [Command(_)] {
      continue
    }
    for part in parts {
      if part is Command(@ast.Substitution({ start, end, .. })) {
        context.report(
          "SH002",
          Warning,
          start,
          end,
          "the result of `$(...)` is unquoted and undergoes word splitting and globbing",
          fixes=[quote("Quote the command substitution", start, end)],
        )
      }
    }
  }
}

///|
/// SH003。Zsh は分割しない。引数の境界が失われるのは、コマンド名と `for` の単語でも同じ。
fn unquoted_arguments(context : Context, node : @syntax.Node) -> Unit {
  guard !(context.options.dialect is Zsh) &&
    node.kind is (SimpleCommand | ForClause | SelectClause | ArrayLiteral) else {
    return
  }
  for child in node.children {
    guard child is Node({ kind: Word, .. } as word) else { continue }
    for part in @ast.Word(word).parts() {
      let (start, end) = match part {
        Variable(token) if context.unescaped(token) == "$@" =>
          (token.start, token.end)
        Parameter(expansion) if expansion.prefix() is None &&
          expansion.name() is Some(name) &&
          context.unescaped(name) == "@" &&
          !context.is_optional_argument(expansion) =>
          (expansion.0.start, expansion.0.end)
        _ => continue
      }
      context.report(
        "SH003",
        Warning,
        start,
        end,
        "unquoted `$@` splits the arguments again; use `\"$@\"`",
        fixes=[quote("Quote the arguments", start, end)],
      )
    }
  }
}

///|
/// バッククォートの内側では、`\$?` のように名前の前や途中にエスケープが残る。
fn Context::unescaped(self : Context, token : @syntax.Token) -> String {
  token.text(self.source).to_owned().replace_all(old="\\", new="")
}

///|
fn Context::is_splittable(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  guard expansion.name() is Some(name) else { return false }
  // `${#name}` は数値になる。
  if expansion.prefix() is Some(prefix) && prefix.text(self.source) == "#" {
    return false
  }
  if self.unescaped(name) is ("@" | "*" | "?" | "#" | "$" | "!" | "-") {
    return false
  }
  let is_list = expansion.subscript() is Some(subscript) &&
    self.text(subscript) is ("[@]" | "[*]")
  !is_list && !self.is_optional_argument(expansion)
}

///|
/// `${dir:+-C "$dir"}` のように、値があるときだけ引数を渡す書き方。引用すると壊れる。
fn Context::is_optional_argument(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  guard expansion.operator() is Some(operator) &&
    operator.text(self.source) is (":+" | "+") &&
    expansion.word() is Some(word) else {
    return false
  }
  word.parts().any(part => part is (DoubleQuoted(_) | SingleQuoted(_)))
}
