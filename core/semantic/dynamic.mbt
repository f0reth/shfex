///|
/// コマンド名が展開で決まるコマンド（`$keyword x=1` など）。どの引数が代入か宣言になりうるかを、
/// コマンド名になる変数の値から調べる。

///|
/// 展開で決まる部分を表す文字。
const EXPANSION : Char = '\u{0}'

///|
/// 代入か宣言かもしれない引数。
priv struct DynamicArgument {
  /// コマンド名を決める変数。変数だけで決まらなければ None。
  variable : String?
  /// コマンド名と引数の `Collector::content`。
  words : Array[String]
  /// `words` の中の、この引数の番号。
  index : Int32
  target : DynamicTarget
}

///|
/// 引数が表す変数。
#derive(Eq)
priv enum DynamicTarget {
  /// 静的に決まる名前。`Possible` の参照がある。
  Static
  /// `"$name"`。
  Name
  /// `"$name=value"`、`"$name+=value"`、`"$name[key]=value"`。
  Assignment
}

///|
fn Collector::dynamic_command(
  self : Collector,
  name : @syntax.Node,
  arguments : ArrayView[@syntax.Node],
  scope : Scope,
) -> Unit {
  let variable = self.command_variable(name)
  let words = [name, ..arguments].map(word => self.content(word))
  for i, word in arguments {
    let argument = self.argument(word)
    let index = i + 1
    let content = words[index]
    let text = if content.has_prefix("-") {
      // `-vname` のような、`printf` と `wait` のオプションの値。
      match content.find_by(char => char is ('v' | 'p')) {
        Some(at) => content[at + 1:]
        None => ""
      }
    } else {
      content[:]
    }
    let id = self.dynamic_arguments.length()
    // `$'name=\n'` の名前は、`content` では決まらない。
    let name = match assigned_name(text) {
      None => assigned_name(argument.text)
      name => name
    }
    if name is Some(name) {
      self.dynamic_arguments.push({ variable, words, index, target: Static, })
      self.add(scope, Possible(id), name, word.start, word.end)
    } else if dynamic_target(text) is Some(target) {
      self.dynamic_arguments.push({ variable, words, index, target, })
    }
    if is_name(self.source[word.start:word.end]) {
      self.mention(argument, scope)
    }
  }
}

///|
/// `name`、`name=value`、`name+=value`、`name[...]` の名前。
fn assigned_name(text : StringView) -> String? {
  let name = text[:name_end(text, 0)]
  let rest = text[name.length():]
  if name != "" &&
    (
      rest == "" ||
      rest.has_prefix("=") ||
      rest.has_prefix("+=") ||
      rest.has_prefix("[")
    ) {
    Some(name.to_owned())
  } else {
    None
  }
}

///|
/// 変数の名前が展開で決まるなら、その形。
fn dynamic_target(text : StringView) -> DynamicTarget? {
  let mut end = 0
  while end < text.length() &&
        (is_name_start(text[end]) || text[end] is ('0'..<='9' | '\u{0}')) {
    end += 1
  }
  let rest = text[end:]
  if !text[:end].contains_char(EXPANSION) {
    None
  } else if rest == "" {
    Some(Name)
  } else if rest.has_prefix("=") ||
    rest.has_prefix("+=") ||
    (rest.has_prefix("[") && (rest.contains("]=") || rest.contains("]+="))) {
    Some(Assignment)
  } else {
    None
  }
}

///|
/// 引用符を除き、静的に決まらない部分を `EXPANSION` に置き換えた内容。
fn Collector::content(self : Collector, word : @syntax.Node) -> String {
  if @ast.Word(word).static_text(self.source) is Some(text) {
    return text
  }
  let content = StringBuilder()
  fn write(node : @syntax.Node) {
    for child in node.children {
      match child {
        Token({ kind: DoubleQuote | LineContinuation, .. }) => ()
        Token({ kind: Literal | Escape | SingleQuoted, .. } as token) =>
          content.write_view(token.text(self.source).trim(chars="\\'"))
        Node({ kind: DoubleQuoted, .. } as node) => write(node)
        _ => content.write_char(EXPANSION)
      }
    }
  }

  write(word)
  content.to_string()
}

///|
/// `$name`、`${name}`、`"$name"` のように、1 つの変数の値だけで決まる単語の、変数の名前。
fn Collector::command_variable(
  self : Collector,
  word : @syntax.Node,
) -> String? {
  let children = word.children.filter(child => {
    !(child is Token({ kind: DoubleQuote | LineContinuation, .. }))
  })
  let name = match children {
    [Node({ kind: DoubleQuoted, .. } as word)] =>
      return self.command_variable(word)
    [Token({ kind: Variable, .. } as token)] => token.text(self.source)
    [Node({ kind: ParameterExpansion, .. } as node)] => {
      let expansion = @ast.ParameterExpansion(node)
      guard expansion.prefix() is None &&
        expansion.operator() is None &&
        expansion.subscript() is None &&
        expansion.name() is Some(name) else {
        return None
      }
      name.text(self.source)
    }
    _ => return None
  }
  // バッククォートの内側では、`\$x` のようにエスケープが残る。
  let name = @syntax.without_continuations(name)
    .trim_start(chars="\\$")
    .to_owned()
  if is_name(name) {
    Some(name)
  } else {
    None
  }
}

///|
/// 代入か宣言になりえない引数の参照を除き、対象が決まらない代入があれば `is_opaque` とする。
fn Collector::resolve_commands(self : Collector) -> Unit {
  let { program, dynamic_arguments, .. } = self
  let values = program.command_values(dynamic_arguments)
  let mut is_assignment = []
  // 代入かもしれない引数は、別のコマンドの名前になる変数も変えうる。
  while true {
    is_assignment = dynamic_arguments.map(argument => {
      argument.may_assign(values)
    })
    let mut is_changed = false
    for reference in program.references {
      if reference.access is Possible(id) &&
        is_assignment[id] &&
        values.contains(reference.name) {
        values.remove(reference.name)
        is_changed = true
      }
    }
    if !is_changed {
      break
    }
  }
  for i, argument in dynamic_arguments {
    if is_assignment[i] && argument.target != Static {
      program.is_opaque = true
    }
  }
  program.references.retain(reference => {
    match reference.access {
      Possible(id) => is_assignment[id]
      _ => true
    }
  })
}

///|
/// コマンド名になる変数の、`Possible` を除く代入の値を、単語に分割したもの。静的に決まらない代入が
/// あるか、代入がない変数は含まない。
fn Program::command_values(
  self : Program,
  arguments : Array[DynamicArgument],
) -> Map[String, Array[Array[String]]] {
  let values : Map[String, Array[Array[String]]] = Map([])
  for argument in arguments {
    if argument.variable is Some(variable) {
      values.set(variable, [])
    }
  }
  for reference in self.references {
    if reference.access is (Write | Placeholder | Environment) &&
      values.get(reference.name) is Some(known) {
      match reference.value {
        Some(value) => known.push(split_fields(value))
        None => values.remove(reference.name)
      }
    }
  }
  values.retain((_, known) => !known.is_empty())
  values
}

///|
/// `IFS` の既定値での単語分割。
fn split_fields(value : String) -> Array[String] {
  value
  .replace_all(old="\t", new=" ")
  .replace_all(old="\n", new=" ")
  .split(" ")
  .filter(field => field != "")
  .map(field => field.to_owned())
  .collect()
}

///|
/// コマンド名になる変数の値が `values` のどれかなら、引数の変数に代入しうる。
fn DynamicArgument::may_assign(
  self : DynamicArgument,
  values : Map[String, Array[Array[String]]],
) -> Bool {
  let { variable, words, index, target, } = self
  if variable is Some(variable) && values.get(variable) is Some(known) {
    known.any(fields => {
      may_assign([..fields, ..words[1:]], fields.length() + index - 1, target)
    })
  } else {
    may_assign(words, index, target)
  }
}

///|
/// コマンド `words` が、`index` 番目の引数の変数に代入しうる。
fn may_assign(
  words : Array[String],
  index : Int32,
  target : DynamicTarget,
) -> Bool {
  let mut head = 0
  while head < index && words[head] is ("command" | "builtin" | "-p" | "--") {
    head += 1
  }
  // 引数自身がコマンド名になる。
  guard head < index else { return false }
  let name = words[head]
  if name == "printf" {
    return is_option_value(words[head + 1:], index - head - 1, "v")
  }
  if name == "wait" {
    return is_option_value(words[head + 1:], index - head - 1, "p")
  }
  if words[index].has_prefix("-") {
    return false
  }
  if name.contains_char(EXPANSION) {
    // `"$command" "$file"` のほとんどは、宣言ではない。
    return target != Name || is_declaration_keyword(words[head + 1])
  }
  takes_names(name) || (target != Name && name is ("let" | "set" | "unset"))
}

///|
/// `index` 番目の引数が、`option` の値か、値を続けて書いた `option`。
fn is_option_value(
  arguments : ArrayView[String],
  index : Int32,
  option : String,
) -> Bool {
  let mut i = 0
  while i <= index {
    let argument = arguments[i]
    guard argument.has_prefix("-") && !(argument is ("-" | "--")) else { break }
    match argument.find(option) {
      Some(at) => {
        let value = if at + 1 < argument.length() { i } else { i + 1 }
        if value == index {
          return true
        }
        i = value + 1
      }
      None => i += 1
    }
  }
  false
}

///|
fn is_declaration_keyword(name : String) -> Bool {
  name is ("local" | "declare" | "typeset" | "readonly" | "export")
}

///|
/// 引数のほとんどを、変数の名前として受け取るコマンド。
fn takes_names(name : String) -> Bool {
  is_declaration_keyword(name) ||
  name
  is ("integer"
  | "float"
  | "eval"
  | "read"
  | "getopts"
  | "mapfile"
  | "readarray")
}
