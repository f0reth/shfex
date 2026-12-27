///|
/// CST を参照する型付きビュー。値を複製せず、必要になったときに CST から取り出す。
///
/// 構文エラーのあるソースでは子が欠けうるため、必須の要素も Option や空配列で表す。

///|
pub(all) enum Command {
  Simple(SimpleCommand)
  AndOr(AndOr)
  Pipeline(Pipeline)
  Subshell(Block)
  BraceGroup(Block)
  If(IfClause)
  While(Loop)
  Until(Loop)
  For(ForClause)
  Select(ForClause)
  ArithmeticFor(ArithmeticFor)
  Case(CaseClause)
  Function(FunctionDefinition)
  Test(TestDefinition)
  Coproc(Coproc)
  Repeat(RepeatClause)
  Always(AlwaysClause)
  Arithmetic(ArithmeticCommand)
  Conditional(ConditionalCommand)
}

///|
/// リスト内の 1 つのコマンド。
pub(all) struct Statement {
  command : Command
  /// `&` で終わる。
  background : Bool
}

///|
pub(all) struct List(@syntax.Node)

///|
pub(all) struct SimpleCommand(@syntax.Node)

///|
pub(all) struct AndOr(@syntax.Node)

///|
pub(all) struct Pipeline(@syntax.Node)

///|
/// `( ... )` と `{ ...; }`。
pub(all) struct Block(@syntax.Node)

///|
pub(all) struct IfClause(@syntax.Node)

///|
pub(all) struct Loop(@syntax.Node)

///|
pub(all) struct ForClause(@syntax.Node)

///|
pub(all) struct RepeatClause(@syntax.Node)

///|
pub(all) struct AlwaysClause(@syntax.Node)

///|
pub(all) struct ArithmeticFor(@syntax.Node)

///|
pub(all) struct CaseClause(@syntax.Node)

///|
pub(all) struct CaseItem(@syntax.Node)

///|
pub(all) struct FunctionDefinition(@syntax.Node)

///|
pub(all) struct TestDefinition(@syntax.Node)

///|
pub(all) struct Coproc(@syntax.Node)

///|
pub(all) struct ArithmeticCommand(@syntax.Node)

///|
pub(all) struct ConditionalCommand(@syntax.Node)

///|
pub(all) struct Redirect(@syntax.Node)

///|
pub(all) struct Assignment(@syntax.Node)

///|
pub(all) struct Word(@syntax.Node)

///|
pub(all) struct ParameterExpansion(@syntax.Node)

///|
/// `$(...)`、`` `...` ``、`${ ...; }`、`<(...)`。
pub(all) struct Substitution(@syntax.Node)

///|
/// 単語と二重引用符の内側に現れる要素。
pub(all) enum WordPart {
  Literal(@syntax.Token)
  /// `\x`
  Escape(@syntax.Token)
  /// `'...'`
  SingleQuoted(@syntax.Token)
  /// `$'...'`
  AnsiQuoted(@syntax.Token)
  DoubleQuoted(Word)
  /// `$name`
  Variable(@syntax.Token)
  Parameter(ParameterExpansion)
  Command(Substitution)
  Backtick(Substitution)
  /// `${ ...; }`
  BraceCommand(Substitution)
  /// `$((...))` と `$[...]`
  Arithmetic(@syntax.Node)
  Process(Substitution)
  ExtendedGlob(@syntax.Node)
  /// `a[0]*` のように代入ではなかった角括弧。
  Bracket(@syntax.Node)
}

///|
fn nodes(node : @syntax.Node, kind : @syntax.NodeKind) -> Array[@syntax.Node] {
  node.children.filter_map(child => {
    match child {
      Node(node) if node.kind == kind => Some(node)
      _ => None
    }
  })
}

///|
fn first_node(node : @syntax.Node, kind : @syntax.NodeKind) -> @syntax.Node? {
  for child in node.children {
    if child is Node(node) && node.kind == kind {
      return Some(node)
    }
  }
  None
}

///|
fn first_token(
  node : @syntax.Node,
  matches : (@syntax.TokenKind) -> Bool,
) -> @syntax.Token? {
  for child in node.children {
    if child is Token(token) && matches(token.kind) {
      return Some(token)
    }
  }
  None
}

///|
fn first_list(node : @syntax.Node) -> List {
  match first_node(node, List) {
    Some(node) => List(node)
    None => List({ kind: List, start: node.end, end: node.end, children: [], })
  }
}

///|
/// コマンドのノードでなければ None。
pub fn Command::from_node(node : @syntax.Node) -> Command? {
  match node.kind {
    SimpleCommand => Some(Simple(SimpleCommand(node)))
    AndOr => Some(AndOr(AndOr(node)))
    Pipeline => Some(Pipeline(Pipeline(node)))
    Subshell => Some(Subshell(Block(node)))
    BraceGroup => Some(BraceGroup(Block(node)))
    IfClause => Some(If(IfClause(node)))
    WhileClause => Some(While(Loop(node)))
    UntilClause => Some(Until(Loop(node)))
    ForClause => Some(For(ForClause(node)))
    SelectClause => Some(Select(ForClause(node)))
    ArithmeticForClause => Some(ArithmeticFor(ArithmeticFor(node)))
    RepeatClause => Some(Repeat(RepeatClause(node)))
    AlwaysClause => Some(Always(AlwaysClause(node)))
    CaseClause => Some(Case(CaseClause(node)))
    FunctionDefinition => Some(Function(FunctionDefinition(node)))
    TestDefinition => Some(Test(TestDefinition(node)))
    Coproc => Some(Coproc(Coproc(node)))
    ArithmeticCommand => Some(Arithmetic(ArithmeticCommand(node)))
    ConditionalCommand => Some(Conditional(ConditionalCommand(node)))
    _ => None
  }
}

///|
fn commands(node : @syntax.Node) -> Array[Command] {
  node.children.filter_map(child => {
    match child {
      Node(node) => Command::from_node(node)
      Token(_) => None
    }
  })
}

///|
/// 複合コマンドの後ろも含むリダイレクト。
fn redirects(node : @syntax.Node) -> Array[Redirect] {
  nodes(node, Redirect).map(node => Redirect(node))
}

///|
fn words(node : @syntax.Node) -> Array[Word] {
  nodes(node, Word).map(node => Word(node))
}

///|
pub fn List::statements(self : List) -> Array[Statement] {
  let statements : Array[Statement] = []
  for child in self.0.children {
    match child {
      Node(node) =>
        if Command::from_node(node) is Some(command) {
          statements.push({ command, background: false, })
        }
      Token({ kind: And, .. }) =>
        if statements.pop() is Some(last) {
          statements.push({ ..last, background: true, })
        }
      Token(_) => ()
    }
  }
  statements
}

///|
/// 先頭の代入。宣言系コマンドの引数の代入は含めない。
pub fn SimpleCommand::assignments(self : SimpleCommand) -> Array[Assignment] {
  let assignments = []
  for child in self.0.children {
    match child {
      Node({ kind: Assignment, .. } as node) =>
        assignments.push(Assignment(node))
      Node({ kind: Word, .. }) => break
      _ => ()
    }
  }
  assignments
}

///|
pub fn SimpleCommand::name(self : SimpleCommand) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
/// コマンド名より後ろの単語と代入（`export a=b` の `a=b` など）。
pub fn SimpleCommand::arguments(self : SimpleCommand) -> Array[@syntax.Node] {
  let arguments = []
  let mut named = false
  for child in self.0.children {
    if child is Node({ kind: Word | Assignment as kind, .. } as node) {
      if named {
        arguments.push(node)
      } else {
        named = kind is Word
      }
    }
  }
  arguments
}

///|
pub fn SimpleCommand::redirects(self : SimpleCommand) -> Array[Redirect] {
  redirects(self.0)
}

///|
pub fn AndOr::commands(self : AndOr) -> Array[Command] {
  commands(self.0)
}

///|
/// 各コマンドの間の `&&` または `||`。
pub fn AndOr::operators(self : AndOr) -> Array[@syntax.Token] {
  self.0.children.filter_map(child => {
    match child {
      Token({ kind: AndAnd | PipePipe, .. } as token) => Some(token)
      _ => None
    }
  })
}

///|
pub fn Pipeline::commands(self : Pipeline) -> Array[Command] {
  commands(self.0)
}

///|
/// 各コマンドの間の `|` または `|&`。
pub fn Pipeline::operators(self : Pipeline) -> Array[@syntax.Token] {
  self.0.children.filter_map(child => {
    match child {
      Token({ kind: Pipe | PipeAnd, .. } as token) => Some(token)
      _ => None
    }
  })
}

///|
/// 先頭の `!`、`time` とそのオプション。
pub fn Pipeline::prefixes(self : Pipeline) -> Array[@syntax.Token] {
  self.0.children.filter_map(child => {
    match child {
      Token({ kind: Keyword, .. } as token) => Some(token)
      _ => None
    }
  })
}

///|
pub fn Block::body(self : Block) -> List {
  first_list(self.0)
}

///|
pub fn Block::redirects(self : Block) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 条件と本体。Zsh では、本体が `{ ... }` のこともある。
fn blocks(node : @syntax.Node) -> Array[List] {
  node.children.filter_map(child => {
    match child {
      Node({ kind: List, .. } as node) => Some(List(node))
      Node({ kind: DoGroup | BraceGroup, .. } as node) => Some(first_list(node))
      _ => None
    }
  })
}

///|
/// `if` と `elif` の条件と本体。
pub fn IfClause::branches(self : IfClause) -> Array[(List, List)] {
  let lists = blocks(self.0)
  let branches = []
  for i = 0; i + 1 < lists.length(); i = i + 2 {
    branches.push((lists[i], lists[i + 1]))
  }
  branches
}

///|
pub fn IfClause::else_body(self : IfClause) -> List? {
  let lists = blocks(self.0)
  if lists.length() % 2 == 1 {
    lists.last()
  } else {
    None
  }
}

///|
pub fn IfClause::redirects(self : IfClause) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// `do ... done`、`{ ...; }`、または Zsh の 1 つのコマンドの内側。
fn loop_body(node : @syntax.Node) -> List {
  blocks(node).last().unwrap_or(first_list(node))
}

///|
pub fn Loop::condition(self : Loop) -> List {
  first_list(self.0)
}

///|
pub fn Loop::body(self : Loop) -> List {
  loop_body(self.0)
}

///|
pub fn Loop::redirects(self : Loop) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 変数名。Zsh では複数になりうる。
pub fn ForClause::names(self : ForClause) -> Array[Word] {
  let names = []
  for child in self.0.children {
    match child {
      Node({ kind: Word, .. } as word) => names.push(Word(word))
      Token({ kind: Keyword | LParen, .. }) if !names.is_empty() => break
      _ => ()
    }
  }
  names
}

///|
/// `in` か `(` に続く単語。どちらもなければ None。
pub fn ForClause::words(self : ForClause) -> Array[Word]? {
  let markers = self.0.children.filter(child => {
    child is Token({ kind: Keyword | LParen, .. })
  })
  // 先頭は `for` か `select`。
  let has_words = markers.length() > 1
  if has_words {
    Some(words(self.0)[self.names().length():].to_owned())
  } else {
    None
  }
}

///|
pub fn ForClause::body(self : ForClause) -> List {
  loop_body(self.0)
}

///|
pub fn ForClause::redirects(self : ForClause) -> Array[Redirect] {
  redirects(self.0)
}

///|
pub fn RepeatClause::count(self : RepeatClause) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
pub fn RepeatClause::body(self : RepeatClause) -> List {
  loop_body(self.0)
}

///|
pub fn RepeatClause::redirects(self : RepeatClause) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 本体と、`always` の後のブロック。
pub fn AlwaysClause::bodies(self : AlwaysClause) -> Array[List] {
  blocks(self.0)
}

///|
pub fn AlwaysClause::redirects(self : AlwaysClause) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 3 つの式の範囲。前後の空白を含む。
pub fn ArithmeticFor::expressions(
  self : ArithmeticFor,
) -> Array[(Int32, Int32)] {
  let ranges = []
  let mut start = 0
  for child in self.0.children {
    match child {
      Token({ kind: ArithmeticOpen, end, .. }) => start = end
      Token({ kind: Semi, start: end, end: next, }) => {
        ranges.push((start, end))
        start = next
      }
      Token({ kind: ArithmeticClose, start: end, .. }) => {
        ranges.push((start, end))
        break
      }
      _ => ()
    }
  }
  ranges
}

///|
pub fn ArithmeticFor::body(self : ArithmeticFor) -> List {
  loop_body(self.0)
}

///|
pub fn ArithmeticFor::redirects(self : ArithmeticFor) -> Array[Redirect] {
  redirects(self.0)
}

///|
pub fn CaseClause::subject(self : CaseClause) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
pub fn CaseClause::items(self : CaseClause) -> Array[CaseItem] {
  nodes(self.0, CaseItem).map(node => CaseItem(node))
}

///|
pub fn CaseClause::redirects(self : CaseClause) -> Array[Redirect] {
  redirects(self.0)
}

///|
pub fn CaseItem::patterns(self : CaseItem) -> Array[Word] {
  words(self.0)
}

///|
pub fn CaseItem::body(self : CaseItem) -> List {
  first_list(self.0)
}

///|
/// `;;`、`;&`、`;;&`。最後の項目では省略できる。
pub fn CaseItem::terminator(self : CaseItem) -> @syntax.Token? {
  first_token(self.0, kind => kind is (SemiSemi | SemiAnd | SemiSemiAnd))
}

///|
/// 名前。Zsh では複数のことも、その場で実行する関数で 1 つもないこともある。
pub fn FunctionDefinition::names(self : FunctionDefinition) -> Array[Word] {
  let names = []
  for child in self.0.children {
    match child {
      Node({ kind: Word, .. } as word) => names.push(Word(word))
      // Zsh では、`function` の前にもリダイレクトを置ける。
      Node({ kind: Redirect, .. }) | Token(_) => ()
      // 本体の後ろの単語は、その場で実行する関数の引数。
      Node(_) => break
    }
  }
  names
}

///|
pub fn FunctionDefinition::body(self : FunctionDefinition) -> Command? {
  commands(self.0).last()
}

///|
/// その場で実行する Zsh の関数の引数。
pub fn FunctionDefinition::arguments(self : FunctionDefinition) -> Array[Word] {
  words(self.0)[self.names().length():].to_owned()
}

///|
/// その場で実行する Zsh の関数のリダイレクト。
pub fn FunctionDefinition::redirects(
  self : FunctionDefinition,
) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 引用符を含む、原文のままの名前。
pub fn TestDefinition::name(self : TestDefinition) -> @syntax.Token? {
  first_token(self.0, kind => kind is Name)
}

///|
pub fn TestDefinition::body(self : TestDefinition) -> Command? {
  commands(self.0).last()
}

///|
pub fn Coproc::name(self : Coproc) -> @syntax.Token? {
  first_token(self.0, kind => kind is Name)
}

///|
pub fn Coproc::command(self : Coproc) -> Command? {
  commands(self.0).last()
}

///|
/// 式の範囲。前後の空白を含む。
pub fn ArithmeticCommand::expression(
  self : ArithmeticCommand,
) -> (Int32, Int32) {
  let start = first_token(self.0, kind => kind is ArithmeticOpen)
  let end = first_token(self.0, kind => kind is ArithmeticClose)
  (
    start.map(token => token.end).unwrap_or(self.0.start),
    end.map(token => token.start).unwrap_or(self.0.end),
  )
}

///|
pub fn ArithmeticCommand::redirects(
  self : ArithmeticCommand,
) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 式のノード。種類は Word または Conditional で始まるもの。
pub fn ConditionalCommand::expression(
  self : ConditionalCommand,
) -> @syntax.Node? {
  for child in self.0.children {
    if child is Node(node) && !(node.kind is Redirect) {
      return Some(node)
    }
  }
  None
}

///|
pub fn ConditionalCommand::redirects(
  self : ConditionalCommand,
) -> Array[Redirect] {
  redirects(self.0)
}

///|
/// 演算子の前にある数字または `{fd}`。
pub fn Redirect::descriptor(self : Redirect) -> @syntax.Token? {
  first_token(self.0, kind => kind is (IoNumber | IoVariable))
}

///|
pub fn Redirect::operator(self : Redirect) -> @syntax.Token? {
  first_token(self.0, kind => {
    !(kind is (IoNumber | IoVariable | Blank | LineContinuation))
  })
}

///|
pub fn Redirect::target(self : Redirect) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
/// 配列の `[key]=value` では None。
pub fn Assignment::name(self : Assignment) -> @syntax.Token? {
  first_token(self.0, kind => kind is Name)
}

///|
pub fn Assignment::subscript(self : Assignment) -> @syntax.Node? {
  first_node(self.0, Subscript)
}

///|
pub fn Assignment::operator(self : Assignment) -> @syntax.Token? {
  first_token(self.0, kind => kind is AssignmentOperator)
}

///|
/// 単純な値。空の値と配列では None。
pub fn Assignment::value(self : Assignment) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
/// 配列の要素（単語または代入）。配列でなければ None。
pub fn Assignment::elements(self : Assignment) -> Array[@syntax.Node]? {
  guard first_node(self.0, ArrayLiteral) is Some(array) else { return None }
  Some(
    array.children.filter_map(child => {
      match child {
        Node({ kind: Word | Assignment, .. } as node) => Some(node)
        _ => None
      }
    }),
  )
}

///|
pub fn Word::parts(self : Word) -> Array[WordPart] {
  self.0.children.filter_map(child => {
    match child {
      Token(token) =>
        match token.kind {
          Literal | Unterminated => Some(Literal(token))
          Escape => Some(Escape(token))
          SingleQuoted => Some(SingleQuoted(token))
          AnsiQuoted => Some(AnsiQuoted(token))
          Variable => Some(Variable(token))
          _ => None
        }
      Node(node) =>
        match node.kind {
          DoubleQuoted => Some(DoubleQuoted(Word(node)))
          ParameterExpansion => Some(Parameter(ParameterExpansion(node)))
          CommandSubstitution => Some(Command(Substitution(node)))
          BacktickSubstitution => Some(Backtick(Substitution(node)))
          BraceCommandSubstitution => Some(BraceCommand(Substitution(node)))
          ArithmeticExpansion => Some(Arithmetic(node))
          ProcessSubstitution => Some(Process(Substitution(node)))
          ExtendedGlob => Some(ExtendedGlob(node))
          Subscript => Some(Bracket(node))
          _ => None
        }
    }
  })
}

///|
/// 引用も展開も含まない単語なら、その内容。
pub fn Word::literal(self : Word, source : String) -> StringView? {
  if self.parts() is [Literal(token)] {
    Some(token.text(source))
  } else {
    None
  }
}

///|
/// 引用符とエスケープを除いた内容。展開は書かれたまま残す。
pub fn Word::unquoted(self : Word, source : String) -> String {
  let text = StringBuilder()
  fn write(node : @syntax.Node) {
    for child in node.children {
      match child {
        Token({ kind: SingleQuoted, start, end, }) =>
          text.write_view(source[start + 1:end - 1])
        // `$'...'` の中のエスケープは、そのまま残す。
        Token({ kind: AnsiQuoted, start, end, }) =>
          text.write_view(source[start + 2:end - 1])
        Token({ kind: Escape, start, end, }) =>
          text.write_view(source[start + 1:end])
        Token({ kind: DoubleQuote | LineContinuation, .. }) => ()
        Node({ kind: DoubleQuoted, .. } as node) => write(node)
        _ => text.write_view(source[child.start():child.end()])
      }
    }
  }

  write(self.0)
  text.to_string()
}

///|
/// 展開も、`$'...'` の中のエスケープも含まなければ、引用符とエスケープを除いた内容。
pub fn Word::static_text(self : Word, source : String) -> String? {
  fn is_static(node : @syntax.Node) -> Bool {
    node.children.all(child => {
      match child {
        Token({ kind: AnsiQuoted, .. } as token) =>
          !token.text(source).contains("\\")
        Token({ kind, .. }) =>
          kind
          is (Literal | Escape | SingleQuoted | DoubleQuote | LineContinuation)
        Node(node) => node.kind is DoubleQuoted && is_static(node)
      }
    })
  }

  if is_static(self.0) {
    Some(self.unquoted(source))
  } else {
    None
  }
}

///|
/// 名前の前の `#`（長さ）または `!`（間接参照）。
pub fn ParameterExpansion::prefix(self : ParameterExpansion) -> @syntax.Token? {
  for child in self.0.children {
    match child {
      Token({ kind: ParameterOperator, .. } as token) => return Some(token)
      Token({ kind: Name, .. }) | Node(_) => return None
      _ => ()
    }
  }
  None
}

///|
/// 不正な展開（実行時の bad substitution）では None。
pub fn ParameterExpansion::name(self : ParameterExpansion) -> @syntax.Token? {
  first_token(self.0, kind => kind is Name)
}

///|
/// Zsh の `${${name}...}` のように、名前の代わりに置かれた展開。
pub fn ParameterExpansion::nested(self : ParameterExpansion) -> @syntax.Node? {
  for child in self.0.children {
    match child {
      Token({ kind: ParameterOpen | ParameterOperator, .. }) => ()
      Node(node) if !(node.kind is (Word | Subscript)) => return Some(node)
      _ => break
    }
  }
  None
}

///|
pub fn ParameterExpansion::subscript(
  self : ParameterExpansion,
) -> @syntax.Node? {
  first_node(self.0, Subscript)
}

///|
/// 名前より後ろの演算子。
pub fn ParameterExpansion::operator(
  self : ParameterExpansion,
) -> @syntax.Token? {
  let mut named = false
  for child in self.0.children {
    match child {
      Token({ kind: ParameterOperator, .. } as token) if named =>
        return Some(token)
      Token({ kind: Name, .. }) | Node(_) => named = true
      _ => ()
    }
  }
  None
}

///|
pub fn ParameterExpansion::word(self : ParameterExpansion) -> Word? {
  first_node(self.0, Word).map(node => Word(node))
}

///|
pub fn Substitution::body(self : Substitution) -> List {
  first_list(self.0)
}

///|
/// 出力ではなく `REPLY` の値になる `${| ...; }`。
pub fn Substitution::is_reply(self : Substitution) -> Bool {
  self.0.children.get(1) is Some(Token({ kind: ParameterOperator, .. }))
}
