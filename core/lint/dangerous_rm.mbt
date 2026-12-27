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
      Warning,
      path.start,
      path.end,
      "this deletes files directly under `/` if the variable is empty",
      // 複数の変数では、どれが空になりうるのかを判断できない。
      // 複数の引数になりうる展開では、`:?` を付けても、空の引数が残りうる。
      fixes=match variables {
        [(part, is_quoted)] if !(context.is_multiple(part, is_quoted)
          is Some(false)) => []
        [(Variable({ start, end, .. }), is_quoted)] =>
          [fix_empty(start, end, context.source[start + 1:end], is_quoted)]
        // 全体を引用すると、添字の中の `'` は引用符として働かなくなる。
        [(Parameter(expansion), is_quoted)] if expansion.operator() is None &&
          (is_quoted || !context.text(expansion.0).contains("'")) => {
          let { start, end, children, .. } = expansion.0
          // `$` と `{` の間には行継続を挟める。
          let name = context.source[children[0].end():end - 1]
          [fix_empty(start, end, name, is_quoted)]
        }
        _ => []
      },
    )
  }
}

///|
/// `start` から `end` までの展開を、`:?` を加えた `name` の展開に置き換える修正。
///
/// 引用しなければ、`:?` を付けても、値が空白で終わると `/*` が別の引数になる。
fn fix_empty(
  start : Int32,
  end : Int32,
  name : StringView,
  is_quoted : Bool,
) -> @diagnostic.Fix {
  let expansion = "${\{name}:?}"
  {
    title: "Fail if the variable is empty with `:?`",
    safe: false,
    edits: [
      {
        start,
        end,
        text: if is_quoted {
          expansion
        } else {
          "\"\{expansion}\""
        },
      },
    ],
  }
}

///|
/// 複数の引数に展開される。変数の型などによって変わり、判断できなければ None。
fn Context::is_multiple(
  self : Context,
  part : @ast.WordPart,
  is_quoted : Bool,
) -> Bool? {
  let (name, subscript, start) = match part {
    Variable(token) =>
      (
        @syntax.without_continuations(token.text(self.source))[1:],
        None,
        token.start,
      )
    Parameter(expansion) => {
      guard expansion.name() is Some(name) else { return None }
      (
        @syntax.without_continuations(name.text(self.source)),
        expansion
        .subscript()
        .map(subscript => @syntax.without_continuations(self.text(subscript))),
        name.start,
      )
    }
    _ => return None
  }
  let is_zsh_unquoted = self.options.dialect is Zsh && !is_quoted
  match (name, subscript) {
    (_, Some("[@]")) | ("@", None) => Some(true)
    // 引用すると、`IFS` の先頭の文字で 1 つに結合される。
    (_, Some("[*]")) | ("*", None) => if is_quoted { None } else { Some(true) }
    // `$1` などは、必ず文字列になる。
    (['0'..<='9', ..], None) => Some(false)
    (_, None) if is_zsh_unquoted && !(self.ksh_arrays is Some(true)) =>
      match self.shape(start) {
        Array | Associative | AnyArray if self.ksh_arrays is Some(false) =>
          Some(true)
        Scalar => Some(false)
        _ => None
      }
    // 配列では複数の要素、文字列では部分文字列、連想配列では 1 つのキーになる。
    (_, Some(subscript)) if is_zsh_unquoted && subscript.contains(",") =>
      match self.shape(start) {
        Array => Some(true)
        Scalar | Associative => Some(false)
        AnyArray | Unknown => None
      }
    _ => Some(false)
  }
}

///|
/// `start` にある参照での、変数の型。
fn Context::shape(self : Context, start : Int32) -> @semantic.Shape {
  if self.is_resolved() && self.variables.program is Some(program) {
    program.shape(start)
  } else {
    Unknown
  }
}

///|
/// 空になりうる変数だけの後ろに危険なパスが続くなら、その変数と、引用されているか。
fn Context::possibly_empty_prefix(
  self : Context,
  path : @syntax.Node,
) -> Array[(@ast.WordPart, Bool)]? {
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
        variables.push((part, is_quoted))
        self.can_be_empty(part, is_quoted)
      }
      // Zsh の `$a[1]`。`KSH_ARRAYS` が有効なら、添字ではなく glob になる。
      Bracket(_) if rest.is_empty() &&
        !variables.is_empty() &&
        !(self.ksh_arrays is Some(true)) => {
        variables.push((part, is_quoted))
        true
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
fn Context::can_be_empty(
  self : Context,
  part : @ast.WordPart,
  is_quoted : Bool,
) -> Bool {
  let name = match part {
    Variable(token) => {
      let text = @syntax.without_continuations(token.text(self.source))
      // バッククォートの内側では、`\$dir` のようにエスケープが残る。
      guard text.has_prefix("$") else { return false }
      text[1:]
    }
    Parameter(expansion) => {
      guard expansion.prefix() is None && expansion.name() is Some(name) else {
        return false
      }
      // 複数の引数になる展開では、`:?` などがあっても、空でない引数が
      // ほかにあれば、空の引数が残る。
      if expansion.operator() is Some(operator) &&
        !(self.is_multiple(part, is_quoted) is Some(true)) {
        match @syntax.without_continuations(operator.text(self.source)) {
          // `:` がなければ、設定済みの空の値はそのまま使われる。
          "%" | "%%" | "#" | "##" | "-" | "=" | "?" => ()
          ":-" | ":=" =>
            if expansion.word() is Some(word) &&
              !self.can_word_be_empty(word, is_quoted) {
              return false
            }
          // 変数が空なら、代替値にかかわらず空になる。
          ":+" | "+" => ()
          // `:?` などは、空の値を置き換えるか失敗する。
          _ => return false
        }
      }
      @syntax.without_continuations(name.text(self.source))
    }
    _ => return false
  }
  !(name is ("HOME" | "PWD" | "0" | "?" | "#" | "$" | "!" | "-"))
}

///|
fn Context::can_word_be_empty(
  self : Context,
  word : @ast.Word,
  is_quoted : Bool,
) -> Bool {
  word
  .parts()
  .all(part => {
    match part {
      SingleQuoted(token) => token.text(self.source) == "''"
      DoubleQuoted(word) => self.can_word_be_empty(word, true)
      // `pwd` を除き、コマンドは失敗すると何も出力しないことがある。
      Command(substitution)
      | Backtick(substitution)
      | BraceCommand(substitution) =>
        !(self.text(substitution.0) is ("$(pwd)" | "`pwd`"))
      part => self.can_be_empty(part, is_quoted)
    }
  })
}

///|
/// `/`、`/*`、`/usr` など。`/./*` や `/../*` のような書き方も含む。
fn is_system_path(path : String) -> Bool {
  guard path.has_prefix("/") else { return false }
  let names = path.split("/").filter(name => name != "").collect()
  // `rm` は、`.` と `..` で終わるパスを削除しない。
  guard !(names is [.., "." | ".."]) else { return false }
  let resolved = []
  for name in names {
    match name {
      "." => ()
      ".." => ignore(resolved.pop())
      _ => resolved.push(name)
    }
  }
  guard resolved is ([name] | [name, "*"]) else { return resolved.is_empty() }
  name
  is ("*"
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
