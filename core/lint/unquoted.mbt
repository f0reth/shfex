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
          // 分割されない特殊変数と、SH003 で扱う `$@`、`$*` は対象外。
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
      context.report(
        "SH001",
        Warning,
        start,
        end,
        "`\{context.source[start:end]}` is unquoted and undergoes word splitting and globbing",
        fixes=match context.quote_part(part, start, end) {
          Some(edits) => [{ title: "Quote the variable", safe: false, edits, }]
          None => []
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
/// SH002。Zsh は、`${ ...; }` と `${| ...; }` の結果を分割しない。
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
      let (substitution, form) = match part {
        Command(substitution) => (substitution, "$(...)")
        BraceCommand(substitution) if !(context.options.dialect is Zsh) =>
          if substitution.is_reply() {
            (substitution, "${| ...; }")
          } else {
            (substitution, "${ ...; }")
          }
        _ => continue
      }
      let { start, end, .. } = substitution.0
      context.report(
        "SH002",
        Warning,
        start,
        end,
        "the result of `\{form}` is unquoted and undergoes word splitting and globbing",
        fixes=[quote("Quote the command substitution", start, end)],
      )
    }
  }
}

///|
/// SH003。`$@`、`$*` と、配列のすべての要素、連想配列のすべてのキー。Zsh は分割しない。
/// 引数の境界が失われるのは、コマンド名と `for` の単語でも同じ。
fn unquoted_arguments(context : Context, node : @syntax.Node) -> Unit {
  guard !(context.options.dialect is Zsh) &&
    node.kind is (SimpleCommand | ForClause | SelectClause | ArrayLiteral) else {
    return
  }
  for child in node.children {
    guard child is Node({ kind: Word, .. } as word) else { continue }
    for part in context.lists(@ast.Word(word)) {
      guard context.list(part) is Some(noun) else { continue }
      let (start, end) = match part {
        Variable(token) => (token.start, token.end)
        Parameter(expansion) => (expansion.0.start, expansion.0.end)
        _ => continue
      }
      let problem = "unquoted `\{context.source[start:end]}` splits the \{noun} again"
      guard context.quote_part(part, start, end) is Some(edits) else {
        context.report("SH003", Warning, start, end, problem)
        continue
      }
      let text = StringBuilder()
      let mut offset = start
      for edit in edits {
        text.write_view(context.source[offset:edit.start])
        text.write_string(edit.text)
        offset = edit.end
      }
      context.report(
        "SH003",
        Warning,
        start,
        end,
        "\{problem}; use `\{text}`",
        // `$*` では `*` の置換と閉じ引用符の挿入が隣り合い、競合するため、1 つの編集にする。
        fixes=[
          {
            title: "Quote the \{noun}",
            safe: false,
            edits: [{ start, end, text: text.to_string(), }],
          },
        ],
      )
    }
  }
}

///|
/// 引用符の外側で一覧に展開される部分。`${a:+$@}` では、代替値の `$@` になる。
fn Context::lists(self : Context, word : @ast.Word) -> Array[@ast.WordPart] {
  let lists = []
  for part in word.parts() {
    if part is Parameter(expansion) && self.has_alternative(expansion) {
      if expansion.word() is Some(word) {
        lists.append(self.lists(word))
      }
    } else if self.list(part) is Some(_) {
      lists.push(part)
    }
  }
  lists
}

///|
/// すべての引数、要素、キーのどれかに展開されるなら、その種類。
fn Context::list(self : Context, part : @ast.WordPart) -> String? {
  match part {
    Variable(token) if self.unescaped(token) is ("$@" | "$*") =>
      Some("arguments")
    Parameter(expansion) if expansion.name() is Some(name) =>
      match (expansion.prefix(), self.list_selector(expansion)) {
        (None, Some(_)) => Some("elements")
        (None, None) if self.unescaped(name) is ("@" | "*") => Some("arguments")
        // 連想配列でなければ、`${!a[@]}` は数値だけになり、引用しても変わらない。演算子があれば、間接参照になる。
        (Some(prefix), Some(_)) if prefix.text(self.source) == "!" &&
          expansion.operator() is None &&
          self.options.dialect is (Bash | Bats) &&
          self.may_be_associative(name.start) => Some("keys")
        _ => None
      }
    _ => None
  }
}

///|
fn Context::may_be_associative(self : Context, start : Int32) -> Bool {
  self.is_resolved() &&
  self.variables.program is Some(program) &&
  program.may_be_associative(start)
}

///|
/// 添字が `[@]` か `[*]` なら、その `@` か `*` の位置。
fn Context::list_selector(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Int32? {
  guard expansion.subscript() is Some(subscript) &&
    @syntax.without_continuations(self.text(subscript)) is ("[@]" | "[*]") else {
    return None
  }
  let { start, end, .. } = subscript
  for i in start..<end {
    if self.source[i] is ('@' | '*') {
      return Some(i)
    }
  }
  None
}

///|
/// 全体を二重引用符で囲む編集。値が変わるなら None。
/// `*` のまま引用すると 1 つの引数に結合されるため、既定値の中も含めて `@` に置き換える。
fn Context::quote_part(
  self : Context,
  part : @ast.WordPart,
  start : Int32,
  end : Int32,
) -> Array[@diagnostic.Edit]? {
  if part is Parameter(expansion) && !self.is_quotable(expansion) {
    return None
  }
  let edits : Array[@diagnostic.Edit] = [{ start, end: start, text: "\"", }]
  for selector in self.selectors(part) {
    if self.source[selector] == '*' {
      edits.push({ start: selector, end: selector + 1, text: "@", })
    }
  }
  edits.push({ start: end, end, text: "\"", })
  Some(edits)
}

///|
/// 引用符の外側で複数の引数になりうる展開の、`@` か `*` の位置。
fn Context::selectors(self : Context, part : @ast.WordPart) -> Array[Int32] {
  match part {
    Variable(token) if self.unescaped(token) is ("$@" | "$*") => [token.end - 1]
    Parameter(expansion) if expansion.name() is Some(name) => {
      let prefix = expansion.prefix().map(token => token.text(self.source))
      let operator = match expansion.operator() {
        Some(token) => @syntax.without_continuations(token.text(self.source))
        None => ""
      }
      let selectors = []
      // `${#a[*]}` は数値になり、`${a[*]:+b}` は `b` だけになる。
      if !(prefix is Some("#")) && !(operator is (":+" | "+")) {
        if self.list_selector(expansion) is Some(selector) {
          selectors.push(selector)
        } else if self.unescaped(name) is ("@" | "*") {
          selectors.push(name.end - 1)
        } else if prefix is Some("!") &&
          operator is ("@" | "*") &&
          expansion.operator() is Some({ start, .. }) {
          // `${!prefix*}` は、変数名の一覧になる。
          selectors.push(start)
        }
      }
      // `:=` では、代入する値が 1 つの文字列に結合される。
      if operator is (":-" | "-" | ":+" | "+") && expansion.word() is Some(word) {
        for part in word.parts() {
          selectors.append(self.selectors(part))
        }
      }
      selectors
    }
    _ => []
  }
}

///|
/// 全体を二重引用符で囲んでも、分割と glob 展開のほかは変わらない。
fn Context::is_quotable(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  // 内側の `'` は、引用符として働かなくなる。
  !self.text(expansion.0).contains("'") && !self.is_value_changed(expansion)
}

///|
/// 二重引用符の内側では、`${a:-b\ c}` の `\` が残り、`${a:-~}` の `~` は展開されず、
/// `${a:-<(b)}` のプロセス置換は文字列になり、`${a:-"b c" "d e"}` の 2 つの引数は結合される。
/// `${a:-b $@}` の `b` も、引数の 1 つと結合される。
/// `${a#b\ c}` などのパターンは、引用しても変わらない。
fn Context::is_value_changed(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  guard expansion.operator() is Some(operator) &&
    @syntax.without_continuations(operator.text(self.source))
    is (":-" | "-" | ":=" | "=" | ":+" | "+") &&
    expansion.word() is Some(word) else {
    return false
  }
  let parts = word.parts()
  (parts is [Literal(token), ..] && token.text(self.source).has_prefix("~")) ||
  parts.any(part => part is Process(_) || self.has_changed_escape(part)) ||
  (
    parts.any(part => self.has_blank(part)) &&
    (
      self.text(word.0).contains("\"") ||
      parts.any(part => !self.selectors(part).is_empty())
    )
  )
}

///|
/// 引用符の外側に空白がある。
fn Context::has_blank(self : Context, part : @ast.WordPart) -> Bool {
  part is Literal(token) &&
  token.text(self.source).iter().any(char => char is (' ' | '\t' | '\n' | '\r'))
}

///|
fn Context::has_changed_escape(self : Context, part : @ast.WordPart) -> Bool {
  match part {
    // バッククォートの内側では `\\` が重なるため、最後の文字を調べる。
    Escape(token) =>
      !(self.source[token.end - 1] is ('$' | '`' | '"' | '\\' | '}'))
    // `"a\ b"` の `\`。外側も引用すると、内側は引用されていない扱いになり、取り除かれる。
    Literal(token) => token.text(self.source).contains("\\")
    DoubleQuoted(word) =>
      word.parts().any(part => self.has_changed_escape(part))
    Parameter(expansion) => self.is_value_changed(expansion)
    _ => false
  }
}

///|
/// バッククォートの内側では、`\$?` のように名前の前や途中にエスケープが残る。
fn Context::unescaped(self : Context, token : @syntax.Token) -> String {
  @syntax.without_continuations(token.text(self.source)).replace_all(
    old="\\",
    new="",
  )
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
  self.list_selector(expansion) is None && !self.is_optional_argument(expansion)
}

///|
/// `${dir:+-C "$dir"}` のように、値があるときだけ引数を渡す書き方。引用すると壊れる。
/// `${dir:+$@}` の `$@` は、SH003 で扱う。
fn Context::is_optional_argument(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  self.has_alternative(expansion) &&
  expansion.word() is Some(word) &&
  (
    word.parts().any(part => part is (DoubleQuoted(_) | SingleQuoted(_))) ||
    !self.lists(word).is_empty()
  )
}

///|
/// 演算子が `:+` か `+`。
fn Context::has_alternative(
  self : Context,
  expansion : @ast.ParameterExpansion,
) -> Bool {
  expansion.operator() is Some(operator) &&
  @syntax.without_continuations(operator.text(self.source)) is (":+" | "+")
}
