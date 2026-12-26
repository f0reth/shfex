///|
/// SH013: 変数が空のとき `/` やその直下のシステムのディレクトリを削除しうる `rm -r`。
fn dangerous_rm(context : Context, node : @syntax.Node) -> Unit {
  guard context.command_name(node) is Some("rm") else { return }
  let paths = []
  let mut is_recursive = false
  let mut has_options = true
  for argument in @ast.SimpleCommand(node).arguments() {
    let text = context.text(argument)
    if has_options && text == "--" {
      has_options = false
    } else if has_options && text.has_prefix("-") {
      is_recursive = is_recursive ||
        text == "--recursive" ||
        (!text.has_prefix("--") && text.contains_any(chars="rR"))
    } else {
      paths.push(argument)
    }
  }
  guard is_recursive else { return }
  for path in paths {
    guard context.possibly_empty_prefix(path) is Some(variables) else {
      continue
    }
    context.report(
      "SH013",
      Error,
      path.start,
      path.end,
      "this deletes files directly under `/` if the variable is empty",
      // 複数の変数では、どれが空になりうるのかを判断できない。
      fixes=match variables {
        [Variable({ start, end, .. })] =>
          [
            fix_empty([
              { start: start + 1, end: start + 1, text: "{", },
              { start: end, end, text: ":?}", },
            ]),
          ]
        [Parameter(expansion)] if expansion.operator() is None => {
          let end = expansion.0.end - 1
          [fix_empty([{ start: end, end, text: ":?", }])]
        }
        _ => []
      },
    )
  }
}

///|
fn fix_empty(edits : Array[@diagnostic.Edit]) -> @diagnostic.Fix {
  { title: "Fail if the variable is empty with `:?`", safe: false, edits, }
}

///|
/// 空になりうる変数だけの後ろに危険なパスが続くなら、その変数。
fn Context::possibly_empty_prefix(
  self : Context,
  path : @syntax.Node,
) -> Array[@ast.WordPart]? {
  let variables = []
  let rest = StringBuilder()
  let visit = (part : @ast.WordPart, is_quoted) => {
    match part {
      Literal(token) => {
        let text = token.text(self.source)
        rest.write_view(text)
        // 引用された `*` は、その名前のファイルだけを指す。
        !text.is_empty() && !(is_quoted && text.contains("*"))
      }
      Variable(_) | Parameter(_) if rest.is_empty() => {
        variables.push(part)
        self.can_be_empty(part)
      }
      _ => false
    }
  }
  for part in @ast.Word(path).parts() {
    let is_simple = match part {
      DoubleQuoted(word) => word.parts().all(part => visit(part, true))
      part => visit(part, false)
    }
    guard is_simple else { return None }
  }
  if !variables.is_empty() && is_system_path(rest.to_string()) {
    Some(variables)
  } else {
    None
  }
}

///|
fn Context::can_be_empty(self : Context, part : @ast.WordPart) -> Bool {
  let name = match part {
    Variable(token) => {
      let text = token.text(self.source)
      // バッククォートの内側では、`\$dir` のようにエスケープが残る。
      guard text.has_prefix("$") else { return false }
      text[1:]
    }
    Parameter(expansion) => {
      guard expansion.prefix() is None &&
        expansion.name() is Some(name) &&
        expansion.subscript() is None else {
        return false
      }
      if expansion.operator() is Some(operator) {
        match operator.text(self.source) {
          // `:` がなければ、設定済みの空の値はそのまま使われる。
          "%" | "%%" | "#" | "##" | "-" | "=" | "?" => ()
          ":-" | ":=" =>
            if expansion.word() is Some(word) && !self.can_word_be_empty(word) {
              return false
            }
          // 変数が空なら、代替値にかかわらず空になる。
          ":+" | "+" => ()
          // `:?` などは、空の値を置き換えるか失敗する。
          _ => return false
        }
      }
      name.text(self.source)
    }
    _ => return false
  }
  !(name is ("HOME" | "PWD" | "0" | "@" | "*" | "?" | "#" | "$" | "!" | "-"))
}

///|
fn Context::can_word_be_empty(self : Context, word : @ast.Word) -> Bool {
  word
  .parts()
  .all(part => {
    match part {
      SingleQuoted(token) => token.text(self.source) == "''"
      DoubleQuoted(word) => self.can_word_be_empty(word)
      // `pwd` を除き、コマンドは失敗すると何も出力しないことがある。
      Command(substitution)
      | Backtick(substitution)
      | BraceCommand(substitution) =>
        !(self.text(substitution.0) is ("$(pwd)" | "`pwd`"))
      part => self.can_be_empty(part)
    }
  })
}

///|
/// `/`、`/*`、`/usr` など。
fn is_system_path(path : String) -> Bool {
  guard path.has_prefix("/") else { return false }
  let name = path.trim(chars="/")
  let name = name.strip_suffix("/*").unwrap_or(name)
  name
  is (""
  | "*"
  | ".*"
  | "bin"
  | "boot"
  | "dev"
  | "etc"
  | "home"
  | "lib"
  | "lib64"
  | "opt"
  | "proc"
  | "root"
  | "sbin"
  | "srv"
  | "sys"
  | "usr"
  | "var")
}
