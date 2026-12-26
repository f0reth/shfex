///|
/// 構文木から、変数の参照と代入、関数の定義と呼び出しを集める。

///|
/// 1 つのファイルの走査。`program` と、`loaded` から `values` までは、読み込むファイルと共有する。
priv struct Collector {
  program : Program
  source : String
  dialect : @syntax.Dialect
  /// ファイルのディレクトリ。ファイル名がわからなければ None。
  directory : String?
  /// 読み込むファイルの内容。存在しなければ None。
  sources : Map[String, String?]
  /// 解析の対象のファイル。
  main : String?
  /// 読み込んだ位置、対象のファイルで読み込むコマンドの開始位置、ファイル。
  loaded : Set[(Scope, Int32, String)]
  /// 対象のファイルから読み込んだ結果。
  loads : Map[LoadKey, Load]
  /// 読み込んだファイルの構文木。
  parsed : Map[String, @parser.Parsed]
  /// `declare -i` などで整数とした変数。スコープは区別しない。
  integers : Set[String]
  /// 代入する変数の名前と、値を算術式として調べる処理。宣言が代入より後にあることもあるため、
  /// 走査を終えてから、`integers` にあるものだけを行う。
  values : Array[(String, () -> Unit)]
  /// 読み込んだことがあるファイルの走査。
  is_reloaded : Bool
  /// 読み込んだファイルの走査なら、対象のファイルで読み込むコマンド。
  site : @syntax.Node?
}

///|
/// 走査中の位置。
#derive(Eq, Hash)
priv struct Scope {
  routine : Int32
  pipeline_end : Int32
  subshell : (Int32, Int32)?
}

///|
/// 読み込むファイルの走査の結果を左右する状態。
#derive(Eq, Hash)
priv struct LoadKey {
  path : String
  routine : Int32
  declared : Array[String]
  options : ShellOptions
  /// 関数の呼び出しで `options` が変わりうるため、`Program::definitions` も区別する。
  definitions : Int32
  /// 読み込むコマンドと範囲が一致する、外側のパイプラインとサブシェルがある。
  is_pipeline_end : Bool
  is_subshell : Bool
}

///|
/// ファイルを読み込んだ結果のうち、読み込む位置ごとに反映するもの。
priv struct Load {
  assignments : Set[LoadedAssignment]
  /// 読み込んだ後の状態。
  options : ShellOptions
}

///|
/// 読み込むファイルの中の代入。位置はすべて読み込むコマンドになるため、重複を除ける。
#derive(Eq, Hash)
priv struct LoadedAssignment {
  name : String
  access : Access
  /// 読み込むファイルの中のパイプラインとサブシェルに含まれる。
  is_in_pipeline : Bool
  is_in_subshell : Bool
}

///|
/// `parsed` に構文エラーがないものとする。
///
/// `filename` は `source` のパスの解決に使う。`sources` のキーは解決したパスで、なければ
/// `missing` に加える。
pub fn analyze(
  source : String,
  parsed : @parser.Parsed,
  dialect : @syntax.Dialect,
  filename : String?,
  sources : Map[String, String?],
) -> Program {
  let program = {
    dialect,
    routines: [Routine::new()],
    functions: Map([]),
    definitions: 0,
    references: [],
    exported: Set([]),
    exports_all: false,
    options: { is_lastpipe: false, is_monitor: false, },
    has_lastpipe: false,
    is_opaque: false,
    missing: [],
    is_library: !has_action(source, parsed.root),
  }
  let collector = {
    program,
    source,
    dialect,
    directory: filename.map(directory_of),
    sources,
    main: filename.map(filename => join(filename, "")),
    loaded: Set([]),
    loads: Map([]),
    parsed: Map([]),
    integers: Set([]),
    values: [],
    is_reloaded: false,
    site: None,
  }
  collector.visit(parsed.root, {
    routine: GLOBAL,
    pipeline_end: -1,
    subshell: None,
  })
  for value in collector.values {
    let (name, collect) = value
    if collector.integers.contains(name) {
      collect()
    }
  }
  program
}

///|
fn Routine::new() -> Routine {
  {
    locals: Set([]),
    declared: [],
    calls: Set([]),
    calls_anything: false,
    enables_lastpipe: false,
    disables_monitor: false,
  }
}

///|
/// 関数の外に、定義と設定以外のコマンドがある。
fn has_action(source : String, node : @syntax.Node) -> Bool {
  match node.kind {
    FunctionDefinition | Word | Assignment | Redirect => false
    TestDefinition => true
    SimpleCommand =>
      match @ast.SimpleCommand(node).name() {
        None => false
        Some(name) =>
          !(name.literal(source)
          is Some(
            "declare"
            | "typeset"
            | "readonly"
            | "export"
            | "unset"
            | "source"
            | "."
            | "shopt"
            | "set"
            | "alias"
            | "complete"
            | "return"
            | "["
            | "test"
            | "true"
            | ":",
          ))
      }
    _ =>
      node.children.any(child => {
        child is Node(child) && has_action(source, child)
      })
  }
}

///|
/// 対象のファイルでの `node` の範囲。読み込んだファイルの中なら、読み込むコマンドの範囲。
fn Collector::range(self : Collector, node : @syntax.Node) -> (Int32, Int32) {
  let { start, end, .. } = self.site.unwrap_or(node)
  (start, end)
}

///|
fn Collector::add(
  self : Collector,
  scope : Scope,
  access : Access,
  name : String,
  start : Int32,
  end : Int32,
) -> Unit {
  let { routine, pipeline_end, subshell, } = scope
  // 文字列の中の参照は、関数を抜けた後に評価されることがある。
  let is_local = access is (Read | Optional) &&
    self.program.routines[routine].declared.contains(name)
  let (start, end) = match self.site {
    Some(site) => (site.start, site.end)
    None => (start, end)
  }
  self.program.references.push({
    name,
    start,
    end,
    access,
    routine,
    pipeline_end,
    subshell,
    is_local,
    is_included: self.site is Some(_),
  })
}

///|
fn Collector::visit(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  match node.kind {
    FunctionDefinition | TestDefinition => self.routine(node, scope)
    Pipeline if @ast.Pipeline::Pipeline(node).commands().length() > 1 =>
      self.pipeline(node, scope)
    Subshell
    | CommandSubstitution
    | BacktickSubstitution
    | ProcessSubstitution
    | Coproc => self.subshell(node, scope, scope => self.children(node, scope))
    List => self.list(node, scope)
    SimpleCommand => self.simple_command(node, scope)
    ForClause | SelectClause => {
      for name in @ast.ForClause(node).names() {
        self.target(name.0, scope)
      }
      self.children(node, scope)
    }
    ParameterExpansion => self.parameter(node, scope)
    ArithmeticExpansion | ArithmeticCommand | ArithmeticForClause =>
      self.arithmetic(node, scope, is_variable=true)
    // 連想配列のキーは変数ではない。
    Subscript => self.arithmetic(node, scope, is_variable=false)
    ConditionalUnary | ConditionalBinary => {
      let mut access : Access? = None
      for child in node.children {
        if child is Token(token) {
          match token.text(self.source) {
            "-v" => access = Some(Optional)
            "-eq" | "-ne" | "-lt" | "-le" | "-gt" | "-ge" =>
              access = Some(Mention)
            _ => ()
          }
        }
      }
      if access is Some(access) {
        for child in node.children {
          if child is Node({ kind: Word, .. } as word) {
            ignore(self.operand(word, scope, access))
          }
        }
      }
      self.children(node, scope)
    }
    Redirect => {
      let redirect = @ast.Redirect(node)
      if redirect.descriptor() is Some({ kind: IoVariable, start, end, }) {
        let name = self.source[start + 1:end - 1].to_owned()
        self.add(scope, Placeholder, name, start + 1, end - 1)
      }
      // heredoc の終端の単語は展開されない。
      if !(redirect.operator() is Some({ kind: DLess | DLessDash, .. })) {
        self.children(node, scope)
      }
    }
    Assignment => self.assignment(node, scope, Write)
    _ => self.children(node, scope)
  }
}

///|
/// 2 つ以上のコマンドのパイプライン。`lastpipe` が有効でジョブ制御が無効なら、最後のコマンドだけは
/// 現在のシェルで実行する。
fn Collector::pipeline(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let { program, .. } = self
  let { declared, .. } = program.routines[scope.routine]
  let outer = declared.length()
  let options = program.options
  let is_last_current = options.is_lastpipe && !options.is_monitor
  let commands = node.children.filter_map(child => {
    if child is Node(command) {
      Some(command)
    } else {
      None
    }
  })
  let inner = { ..scope, pipeline_end: self.range(node).1, }
  for i, command in commands {
    let is_current = is_last_current && i == commands.length() - 1
    // サブシェルでは、ジョブ制御が無効になる。
    program.options = { ..options, is_monitor: false, }
    self.visit(command, if is_current { scope } else { inner })
    declared.truncate(outer)
  }
  // 現在のシェルで実行する最後のコマンドを除き、変更は外側に影響しない。
  if !is_last_current {
    program.options = options
  }
}

///|
/// `node` をサブシェルとして走査する。内側での宣言、代入、オプションの変更は、外側に影響しない。
fn Collector::subshell(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
  visit : (Scope) -> Unit,
) -> Unit {
  let { program, .. } = self
  let { declared, .. } = program.routines[scope.routine]
  let outer = declared.length()
  let options = program.options
  // コマンド置換だけは、ジョブ制御を引き継ぐ。
  if !(node.kind is (CommandSubstitution | BacktickSubstitution)) {
    program.options = { ..options, is_monitor: false, }
  }
  visit({ ..scope, subshell: Some(self.range(node)), })
  program.options = options
  declared.truncate(outer)
}

///|
/// コマンドのリスト。`&` で終わるコマンドは、サブシェルで実行する。
fn Collector::list(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let { declared, .. } = self.program.routines[scope.routine]
  let outer = declared.length()
  for i, child in node.children {
    if child is Node(command) {
      if is_background(node.children[i + 1:]) {
        self.subshell(command, scope, scope => self.visit(command, scope))
      } else {
        self.visit(command, scope)
      }
    }
  }
  declared.truncate(outer)
}

///|
/// `following` は、リストの中でコマンドより後ろにあるもの。
fn is_background(following : ArrayView[@syntax.Element]) -> Bool {
  for child in following {
    match child {
      Token({ kind: And, .. }) => return true
      Token({ kind: Semi | Newline, .. }) | Node(_) => return false
      Token(_) => ()
    }
  }
  false
}

///|
fn Collector::children(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let { declared, .. } = self.program.routines[scope.routine]
  let outer = declared.length()
  for i, child in node.children {
    match child {
      Node(child) => self.visit(child, scope)
      Token({ kind: Variable, .. } as token) => self.variable(token, scope)
      // `trap 'rm "$tmp"' EXIT` のように、後で評価されることがある。
      Token({ kind: SingleQuoted | AnsiQuoted, .. } as token) =>
        self.embedded(token.start, token.end, scope)
      Token({ kind: Escape, start, end, }) =>
        if self.source[start:end] == "\\$" &&
          node.children.get(i + 1) is Some(Token({ kind: Literal, end, .. })) {
          self.embedded(start, end, scope)
        }
      Token(_) => ()
    }
  }
  // 条件分岐などの内側の宣言は、実行されるとは限らない。
  declared.truncate(outer)
}

///|
fn Collector::routine(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let { program, .. } = self
  let { routines, functions, .. } = program
  let names = if node.kind is FunctionDefinition {
    let names = @ast.FunctionDefinition(node)
      .names()
      .map(name => self.source[name.0.start:name.0.end].to_owned())
    if names.is_empty() {
      // その場で実行する関数は、外側の関数から呼び出される。
      routines[scope.routine].calls.insert("()")
      ["()"]
    } else {
      names
    }
  } else {
    []
  }
  // 関数の内側は、最初に読み込んだときに集めている。
  guard !self.is_reloaded else { return }
  let routine = routines.length()
  routines.push(Routine::new())
  for name in names {
    functions.get_or_init(name, () => []).push(routine)
  }
  program.definitions += 1
  // 定義するだけでは、オプションは変わらない。本体で変わるかを調べる。
  let options = program.options
  program.options = { is_lastpipe: false, is_monitor: true, }
  self.children(node, { routine, pipeline_end: -1, subshell: None, })
  routines[routine].enables_lastpipe = program.options.is_lastpipe
  routines[routine].disables_monitor = !program.options.is_monitor
  program.options = options
}

///|
fn is_name(text : StringView) -> Bool {
  text != "" && name_end(text, 0) == text.length()
}

///|
fn is_name_start(unit : UInt16) -> Bool {
  unit is ('a'..<='z' | 'A'..<='Z' | '_')
}

///|
/// `offset` から始まる変数名の終わり。なければ `offset`。
fn name_end(text : StringView, offset : Int32) -> Int32 {
  let mut end = offset
  while end < text.length() &&
        (
          is_name_start(text[end]) ||
          (end > offset && text[end] is ('0'..<='9'))
        ) {
    end += 1
  }
  end
}

///|
fn Collector::variable(
  self : Collector,
  token : @syntax.Token,
  scope : Scope,
) -> Unit {
  // バッククォートの内側では、`\$x` のようにエスケープが残る。
  let text = token.text(self.source).to_owned().replace_all(old="\\", new="")
  // Zsh では、`$#x` や `$=x` のように記号が続くことがある。
  let name = text.trim_start(chars="$#+=~^")
  if is_name(name) {
    let access : Access = if text.has_prefix("$+") { Optional } else { Read }
    self.add(scope, access, name.to_owned(), token.start, token.end)
  }
}

///|
/// 引用された文字列の中の `$name` と `${name`。展開されるとは限らない。
fn Collector::embedded(
  self : Collector,
  start : Int32,
  end : Int32,
  scope : Scope,
) -> Unit {
  let text = self.source[start:end]
  for i in 0..<text.length() {
    if text[i] == '$' {
      let from = if i + 1 < text.length() && text[i + 1] == '{' {
        i + 2
      } else {
        i + 1
      }
      let to = name_end(text, from)
      if to > from {
        let name = text[from:to].to_owned()
        self.add(scope, Mention, name, start + from, start + to)
      }
    }
  }
}

///|
fn Collector::parameter(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let expansion = @ast.ParameterExpansion(node)
  let operator = match expansion.operator() {
    Some(token) => token.text(self.source)
    None => ""
  }
  self.children(node, scope)
  let prefix = if self.dialect is Zsh { self.zsh_prefix(expansion) } else { "" }
  if is_indirect(prefix) {
    self.program.is_opaque = true
  }
  guard expansion.name() is Some({ start, end, .. }) else { return }
  let name = self.source[start:end].to_owned().replace_all(old="\\", new="")
  if expansion.prefix() is Some(prefix) &&
    prefix.text(self.source) == "!" &&
    expansion.subscript() is None {
    // どの変数を参照するかは、実行するまで決まらない。
    self.program.is_opaque = true
  }
  guard is_name(name) else { return }
  let has_default = operator
    is (":-" | "-" | ":=" | "=" | "::=" | ":?" | "?" | ":+" | "+") ||
    prefix.has_suffix("+")
  self.add(scope, if has_default { Optional } else { Read }, name, start, end)
  if operator is (":=" | "=" | "::=") {
    self.add(scope, Placeholder, name, start, end)
  }
  if operator == ":" && expansion.word() is Some(word) {
    self.arithmetic(word.0, scope, is_variable=false)
  }
}

///|
/// 算術式。`$` のない名前も変数になる。`is_variable` が false なら、変数とは限らない。
fn Collector::arithmetic(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
  is_variable~ : Bool,
) -> Unit {
  for i, child in node.children {
    if child is Token({ kind: Literal, start, end, }) {
      let next = node.children.get(i + 1)
      let is_indexed = next is Some(Token({ kind: LBracket, .. }))
      // Zsh の `ceil(x)` などは関数。
      let end = if self.dialect is Zsh &&
        next is Some(Token({ kind: LParen, .. })) {
        start_of_name(self.source, start, end)
      } else {
        end
      }
      self.expression(start, end, scope, is_variable~, is_indexed~)
    }
  }
  self.children(node, scope)
}

///|
/// `end` で終わる変数名の始まり。なければ `end`。
fn start_of_name(source : String, start : Int32, end : Int32) -> Int32 {
  let mut name = end
  while name > start &&
        source.code_unit_at(name - 1)
        is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '_') {
    name -= 1
  }
  name
}

///|
/// `start` から `end` までの算術式。`is_indexed` なら、直後に添字が続く。
fn Collector::expression(
  self : Collector,
  start : Int32,
  end : Int32,
  scope : Scope,
  is_variable~ : Bool,
  is_indexed~ : Bool = false,
) -> Unit {
  let text = self.source[start:end]
  let mut i = 0
  while i < text.length() {
    if text[i] is ('0'..<='9') {
      // `0xff` や `16#ff` の英字は変数ではない。
      while i < text.length() &&
            (is_name_start(text[i]) || text[i] is ('0'..<='9' | '#' | '@')) {
        i += 1
      }
      continue
    }
    let to = name_end(text, i)
    if to == i {
      i += 1
      continue
    }
    let name = text[i:to].to_owned()
    let is_target = is_indexed && to == text.length()
    let operator = text[to:].trim_start()
    let is_assigned = operator.has_prefix("=") && !operator.has_prefix("==")
    let is_updated = is_target ||
      operator.has_prefix("++") ||
      operator.has_prefix("--") ||
      text[:i].trim_end().has_suffix("++") ||
      text[:i].trim_end().has_suffix("--") ||
      ["+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="].any(symbol => {
        operator.has_prefix(symbol)
      })
    let from = start + i
    let is_certain = is_variable && !is_target
    if !is_assigned {
      let access : Access = if is_certain { Read } else { Mention }
      self.add(scope, access, name, from, start + to)
    }
    if is_assigned || is_updated {
      let access : Access = if is_certain { Write } else { Placeholder }
      self.add(scope, access, name, from, start + to)
    }
    i = to
  }
}

///|
/// 引数の `name` か `name[...]`。変数名の形でなければ false を返す。
fn Collector::operand(
  self : Collector,
  word : @syntax.Node,
  scope : Scope,
  access : Access,
) -> Bool {
  let text = self.source[word.start:word.end]
  let end = name_end(text, 0)
  // Zsh の `read "name?prompt"` は、引用しなければ `?` で終わる。
  guard end > 0 &&
    (
      end == text.length() ||
      text[end] == '[' ||
      (text[end] == '?' && self.dialect is Zsh)
    ) else {
    return false
  }
  self.add(scope, access, text[:end].to_owned(), word.start, word.start + end)
  true
}

///|
/// 値を設定する変数の名前を受け取る引数。`$name` のような引数なら、対象は決まらない。
fn Collector::target(
  self : Collector,
  word : @syntax.Node,
  scope : Scope,
) -> Unit {
  if !self.operand(word, scope, Placeholder) {
    self.program.is_opaque = true
  }
}

///|
/// `is_arithmetic` なら、値は算術式（`let` の引数など）。
fn Collector::assignment(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
  access : Access,
  is_arithmetic~ : Bool = false,
) -> Unit {
  self.children(node, scope)
  if is_arithmetic && @ast.Assignment(node).name() is Some({ end, .. }) {
    self.expression(end, node.end, scope, is_variable=false)
  }
  self.assigned(node, scope, access)
}

///|
/// 代入の左辺。
fn Collector::assigned(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
  access : Access,
) -> Unit {
  if @ast.Assignment(node).name() is Some(name) {
    let text = name.text(self.source).to_owned()
    // Zsh では、位置パラメータにも代入できる。
    if is_name(text) {
      self.add(scope, access, text, name.start, name.end)
    }
  }
}

///|
fn Collector::simple_command(
  self : Collector,
  node : @syntax.Node,
  scope : Scope,
) -> Unit {
  let command = @ast.SimpleCommand(node)
  let words = match command.name() {
    Some(name) => [name.0, ..command.arguments()]
    None => []
  }
  let access : Access = match words {
    [] => Write
    // POSIX の特殊組み込みコマンドでは、代入が後に残る。
    [name, ..] if self.dialect is Posix &&
      self.command_name(name) is Some(name) &&
      is_special_builtin(name) => Placeholder
    _ => Environment
  }
  // コマンドに渡す環境変数は、そのコマンドが呼び出す関数でだけ見える。
  let target = if access is Environment && !command.assignments().is_empty() {
    { ..scope, routine: self.environment(command, words), }
  } else {
    scope
  }
  let mut is_prefix = true
  for child in node.children {
    match child {
      // コマンドに渡す環境変数か、シェルの変数への代入。
      Node({ kind: Assignment, .. } as child) if is_prefix => {
        self.children(child, scope)
        self.assigned(child, target, access)
        if @ast.Assignment(child).name() is Some(name) {
          self.values.push(
            (
              name.text(self.source).to_owned(),
              () => {
                self.expression(name.end, child.end, scope, is_variable=false)
              },
            ),
          )
        }
      }
      // 宣言系コマンドの引数の代入は、`command` で扱う。
      Node({ kind: Assignment, .. }) => ()
      Node(child) => {
        is_prefix = is_prefix && !(child.kind is Word)
        self.visit(child, scope)
      }
      Token(_) => ()
    }
  }
  if !words.is_empty() {
    self.command(node, words, scope)
  }
}

///|
/// 環境変数を渡すコマンドを `Program::routines` に加え、その番号を返す。
fn Collector::environment(
  self : Collector,
  command : @ast.SimpleCommand,
  words : Array[@syntax.Node],
) -> Int32 {
  let { routines, .. } = self.program
  let calls_anything = match self.command_name(words[0]) {
    None => true
    // 読み込むファイルが、どの関数を呼び出すかは調べない。
    Some(name) => name is ("source" | "." | "load")
  }
  let routine = { ..Routine::new(), calls_anything, }
  for word in words {
    self.calls(word, routine)
  }
  for assignment in command.assignments() {
    if assignment.name() is Some(name) {
      routine.locals.insert(name.text(self.source).to_owned())
    }
  }
  routines.push(routine)
  routines.length() - 1
}

///|
fn is_special_builtin(name : String) -> Bool {
  name
  is ("."
  | ":"
  | "break"
  | "continue"
  | "eval"
  | "exec"
  | "exit"
  | "export"
  | "readonly"
  | "return"
  | "set"
  | "shift"
  | "times"
  | "trap"
  | "unset")
}

///|
/// 引用も展開も含まないコマンド名。別名を避ける `\\.` のような書き方は、`\\` を取り除く。
fn Collector::command_name(self : Collector, word : @syntax.Node) -> String? {
  let is_static = word.children.all(child => {
    child is Token({ kind: Literal | Escape, .. })
  })
  if is_static {
    let text = self.source[word.start:word.end].to_owned()
    Some(text.replace_all(old="\\", new=""))
  } else {
    None
  }
}

///|
/// コマンド名と引数。引数の中の展開は、すでに集めている。
fn Collector::command(
  self : Collector,
  node : @syntax.Node,
  words : Array[@syntax.Node],
  scope : Scope,
) -> Unit {
  let { program, source, .. } = self
  let mut words = words[:]
  while words is [name, _, ..] &&
        self.command_name(name) is Some("command" | "builtin") {
    words = words[1:]
  }
  let name = words[0]
  let arguments = words[1:]
  let routine = program.routines[scope.routine]
  for word in words {
    if scope.routine != GLOBAL {
      self.calls(word, routine)
    }
  }
  let text = (word : @syntax.Node) => source[word.start:word.end]
  if scope.routine == GLOBAL && program.calls_may_change_options() {
    self.apply_called_options(words)
  }
  match self.command_name(name) {
    // `"$dir/tool"` は関数ではない。
    None => if !text(name).contains("/") { routine.calls_anything = true }
    Some(
      "eval"
      | "bats_load_library"
      | "_init_completion"
      | "_get_comp_words_by_ref",
    ) => program.is_opaque = true
    Some("local" | "declare" | "typeset" | "readonly" | "export" as keyword) =>
      self.declaration(keyword, arguments, scope)
    Some("source" | ".") =>
      if arguments is [argument, ..] {
        self.load(node, self.source_target(node, argument), scope)
      }
    Some("load") if self.dialect is Bats =>
      if arguments is [argument, ..] {
        let target = match self.source_target(node, argument) {
          File(path) if !path.has_suffix(".bash") && !path.has_suffix(".sh") =>
            File("\{path}.bash")
          target => target
        }
        self.load(node, target, scope)
      }
    Some("set") => {
      let arguments = arguments.map(text)
      if set_option(arguments, 'a', "allexport") is Some(true) {
        program.exports_all = true
      }
      if set_option(arguments, 'm', "monitor") is Some(is_monitor) {
        program.options = { ..program.options, is_monitor, }
      }
    }
    Some("shopt") =>
      if shopt_option(arguments.map(text), "lastpipe") is Some(is_lastpipe) {
        program.options = { ..program.options, is_lastpipe, }
        program.has_lastpipe = program.has_lastpipe || is_lastpipe
      }
    Some("unset") =>
      for argument in arguments {
        ignore(self.operand(argument, scope, Optional))
      }
    Some("let") =>
      for argument in arguments {
        match argument {
          { kind: Assignment, .. } =>
            self.assignment(argument, scope, Write, is_arithmetic=true)
          { start, end, .. } =>
            self.expression(start, end, scope, is_variable=false)
        }
      }
    Some("[" | "test") =>
      for i in 1..<arguments.length() {
        if text(arguments[i - 1]) == "-v" {
          ignore(self.operand(arguments[i], scope, Optional))
        }
      }
    Some("read") => self.read(arguments, scope)
    Some("getopts") =>
      if arguments is [_, name, ..] {
        self.target(name, scope)
      }
    Some("printf") =>
      if arguments is [option, name, ..] && text(option) == "-v" {
        self.target(name, scope)
      }
    Some("wait") =>
      if arguments is [option, name, ..] && text(option) == "-p" {
        self.target(name, scope)
      }
    Some("mapfile" | "readarray") =>
      // 省略すると `MAPFILE` に設定する。オプションの値は、変数名とみなしても害がない。
      if arguments.last() is Some(name) && !text(name).has_prefix("-") {
        if is_name(text(name)) || text(name).has_prefix("$") {
          self.target(name, scope)
        }
      }
    Some(name) if self.dialect is Zsh &&
      self.zsh_command(name, arguments, scope) => ()
    Some(_) =>
      for argument in arguments {
        if argument.kind is Assignment {
          // `alias a="$b"` など。
          self.children(argument, scope)
        } else if is_name(text(argument)) {
          // 変数名を受け取る関数かもしれない。
          ignore(self.operand(argument, scope, Mention))
          if self.dialect is Zsh {
            // `zstyle -s` や `vared` のように、変数を設定する組み込みコマンドが多い。
            ignore(self.operand(argument, scope, Placeholder))
          }
        }
      }
  }
}

///|
/// 関数の呼び出しで、`options` が変わりうる。
fn Program::calls_may_change_options(self : Program) -> Bool {
  self.options.is_monitor || (self.has_lastpipe && !self.options.is_lastpipe)
}

///|
/// 単語に現れる、関数名かもしれない文字列。`run f` や `trap 'f; g' EXIT` のように、引数の
/// 関数を呼び出すコマンドがある。
fn Collector::calls(
  self : Collector,
  word : @syntax.Node,
  routine : Routine,
) -> Unit {
  for child in word.children {
    match child {
      Token({ kind: Literal | SingleQuoted, start, end, }) => {
        let mut from = start
        for i in start..<=end {
          if i == end ||
            self.source.code_unit_at(i)
            is (' ' | '\t' | '\n' | '\'' | '"' | ';' | '&' | '|' | '(' | ')') {
            if i > from {
              routine.calls.insert(self.source[from:i].to_owned())
            }
            from = i + 1
          }
        }
      }
      Node({ kind: DoubleQuoted, .. } as word) => self.calls(word, routine)
      _ => ()
    }
  }
}

///|
/// コマンドが呼び出す可能性がある関数による、オプションの変更を反映する。
///
/// 誤って報告しないよう、パイプラインの最後のコマンドを現在のシェルで実行する方向の変更だけを扱う。
fn Collector::apply_called_options(
  self : Collector,
  words : ArrayView[@syntax.Node],
) -> Unit {
  let { program, .. } = self
  let name = words[0]
  let caller = {
    ..Routine::new(),
    calls_anything: self.command_name(name) is None &&
    !self.source[name.start:name.end].contains("/"),
  }
  for word in words {
    self.calls(word, caller)
  }
  let mut is_lastpipe = program.options.is_lastpipe
  let mut is_monitor = program.options.is_monitor
  for i, is_reached in program.reachable(caller) {
    if is_reached {
      let { enables_lastpipe, disables_monitor, .. } = program.routines[i]
      is_lastpipe = is_lastpipe || enables_lastpipe
      is_monitor = is_monitor && !disables_monitor
    }
  }
  program.options = { is_lastpipe, is_monitor, }
}

///|
/// `local`、`declare`、`typeset`、`readonly`、`export`。
fn Collector::declaration(
  self : Collector,
  keyword : StringView,
  arguments : ArrayView[@syntax.Node],
  scope : Scope,
) -> Unit {
  let program = self.program
  let declared = []
  let mut flags = ""
  for argument in arguments {
    let text = self.source[argument.start:argument.end]
    if text.has_prefix("-") || text.has_prefix("+") {
      flags = "\{flags}\{text}"
      if self.dialect is Zsh && text.contains("T") {
        // `typeset -T PATH path` は、2 つの変数を結び付ける。
        program.is_opaque = true
      }
      continue
    }
    if flags.contains("f") || flags.contains("F") || flags.contains("p") {
      continue
    }
    let name = match argument.kind {
      Assignment => @ast.Assignment(argument).name()
      _ => None
    }
    let (name, start, end) = match name {
      Some({ start, end, .. }) =>
        (self.source[start:end].to_owned(), start, end)
      None if is_name(text) => (text.to_owned(), argument.start, argument.end)
      None => {
        // `export "$name=$value"` では、対象が決まらない。
        program.is_opaque = true
        continue
      }
    }
    if flags.contains("n") && keyword != "export" && !(self.dialect is Zsh) {
      // 名前参照の先の変数は決まらない。
      program.is_opaque = true
    }
    if keyword == "export" || flags.contains("x") {
      program.exported.insert(name)
    }
    let is_local = keyword == "local" ||
      (
        keyword is ("declare" | "typeset" | "integer" | "float") &&
        !flags.contains("g")
      )
    if is_local && scope.routine != GLOBAL {
      program.routines[scope.routine].locals.insert(name)
      // dash では、値のない `local x` は外側の値を引き継ぐ。
      if argument.kind is Assignment || !(self.dialect is Posix) {
        declared.push(name)
      }
    }
    let is_arithmetic = keyword is ("integer" | "float") || flags.contains("i")
    if is_arithmetic {
      self.integers.insert(name)
    }
    if argument.kind is Assignment {
      self.assignment(argument, scope, Write, is_arithmetic~)
    } else if !(keyword is ("export" | "readonly")) {
      self.add(scope, Declare, name, start, end)
    }
  }
  // `local x=1 y=$x` の `$x` は、宣言より先に展開される。
  program.routines[scope.routine].declared.append(declared)
}

///|
fn Collector::read(
  self : Collector,
  arguments : ArrayView[@syntax.Node],
  scope : Scope,
) -> Unit {
  let mut is_value = false
  let mut is_option = true
  for argument in arguments {
    if is_value {
      is_value = false
      continue
    }
    let text = self.source[argument.start:argument.end]
    if is_option && text.has_prefix("-") && text != "--" {
      for i in 1..<text.length() {
        match text[i] {
          'a' | 'i' | 'n' | 'N' | 'p' if self.dialect is Zsh => ()
          // 次の引数の配列名は、変数名と同じく扱う。
          'a' => break
          'd' | 'i' | 'n' | 'N' | 'p' | 't' | 'u' => {
            is_value = i + 1 == text.length()
            break
          }
          _ => ()
        }
      }
      continue
    }
    if text != "--" {
      is_option = false
      self.target(argument, scope)
    }
  }
}

///|
/// `source` で読み込むファイルを、その場所に書かれているものとして走査する。
///
/// 循環を防ぐため、対象のファイルの 1 つのコマンドからは、同じスコープで 1 回だけにする。
fn Collector::load(
  self : Collector,
  command : @syntax.Node,
  target : SourceTarget,
  scope : Scope,
) -> Unit {
  let program = self.program
  let path = match target {
    Ignored => return
    Unknown => {
      program.is_opaque = true
      return
    }
    File(path) => path
  }
  guard self.main != Some(path) &&
    self.loaded.insert_and_check((scope, self.range(command).0, path)) else {
    return
  }
  match self.sources.get(path) {
    Some(Some(source)) => {
      let is_reloaded = self.parsed.contains(path)
      let parsed = self.parsed.get_or_init(path, () => {
        @parser.parse(source, self.dialect)
      })
      if parsed.errors.is_empty() {
        let collector = {
          ..self,
          source,
          directory: Some(directory_of(path)),
          is_reloaded,
          site: Some(self.site.unwrap_or(command)),
        }
        if self.site is None {
          collector.visit_once(parsed.root, path, scope)
        } else {
          collector.visit(parsed.root, scope)
        }
      } else {
        program.is_opaque = true
      }
    }
    Some(None) => program.is_opaque = true
    None => {
      // 無効にするかもしれないため、SH018 の候補を残す。
      program.options = { ..program.options, is_lastpipe: false, }
      if !program.missing.contains(path) {
        program.missing.push(path)
      }
    }
  }
}

///|
/// 対象のファイルから直接読み込むファイルを走査する。
///
/// 同じ状態で 2 回目からは走査せず、代入とオプションの変更だけを反映する。他の結果は、最初の走査で
/// 集めたものと重複する。
fn Collector::visit_once(
  self : Collector,
  root : @syntax.Node,
  path : String,
  scope : Scope,
) -> Unit {
  let { program, .. } = self
  let { references, .. } = program
  let { routine, pipeline_end, subshell, } = scope
  let (start, end) = self.range(root)
  let key = {
    path,
    routine,
    declared: program.routines[routine].declared.copy(),
    options: program.options,
    definitions: program.definitions,
    is_pipeline_end: pipeline_end == end,
    is_subshell: subshell == Some((start, end)),
  }
  if self.loads.get(key) is Some({ assignments, options, }) {
    for assignment in assignments {
      let { name, access, is_in_pipeline, is_in_subshell, } = assignment
      let scope = {
        routine,
        pipeline_end: if is_in_pipeline {
          end
        } else {
          pipeline_end
        },
        subshell: if is_in_subshell {
          Some((start, end))
        } else {
          subshell
        },
      }
      self.add(scope, access, name, start, end)
    }
    program.options = options
    return
  }
  let first = references.length()
  self.visit(root, scope)
  let assignments = Set([])
  for reference in references[first:] {
    if reference.routine == routine &&
      reference.access is (Write | Placeholder | Declare) {
      assignments.insert({
        name: reference.name,
        access: reference.access,
        is_in_pipeline: reference.pipeline_end != pipeline_end,
        is_in_subshell: reference.subshell != subshell,
      })
    }
  }
  self.loads.set(key, { assignments, options: program.options, })
}
