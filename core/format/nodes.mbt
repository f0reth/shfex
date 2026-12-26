///|
/// ノードの種類ごとの配置。
///
/// 各関数は最初のトークンから出力する。その前の空白は、呼び出し側が `gap` で出力する。

///|
fn Printer::node(self : Printer, node : @syntax.Node) -> Unit {
  match node.kind {
    SimpleCommand => self.simple_command(node)
    AndOr | Pipeline => {
      let outer = self.indent
      self.chain(node, outer + 1)
      self.indent = outer
    }
    CaseClause => self.case_clause(node)
    FunctionDefinition => self.function_definition(node)
    TestDefinition => self.test_definition(node)
    ForClause | SelectClause | ArithmeticForClause | RepeatClause =>
      self.for_clause(node)
    ArithmeticCommand => self.arithmetic_command(node)
    ConditionalCommand => self.conditional_command(node)
    Coproc =>
      for i, child in significant(node) {
        if i > 0 {
          ignore(self.gap(child.start(), " ", Join))
        }
        self.element(child)
      }
    Redirect => self.redirect(node)
    Word | Assignment => self.word(node)
    ArrayLiteral => self.array(node)
    kind if is_raw(kind) => self.raw(node.start, node.end)
    // 予約語または括弧と、コマンドのリストが交互に並ぶ。
    _ => self.compound(node)
  }
}

///|
fn Printer::element(self : Printer, element : @syntax.Element) -> Unit {
  match element {
    Node(node) => self.node(node)
    Token(token) => self.token(token)
  }
}

///|
fn is_background(token : @syntax.Element) -> Bool {
  token is Token({ kind: And, .. })
}

///|
/// リストの全コマンド。最後のコマンドが `;` か改行の区切りを必要とするなら true。
fn Printer::statements(
  self : Printer,
  list : @syntax.Node,
  glue : String,
  break_ : Break,
) -> Bool {
  let mut glue = glue
  let mut break_ = break_
  for child in significant(list) {
    // 抑制範囲は `gap` がまとめて出力する。
    if self.is_in_raw_region(child.start()) {
      glue = if is_background(child) { " " } else { "; " }
      break_ = Keep
      continue
    }
    match child {
      Node(node) => {
        ignore(self.gap(node.start, glue, break_))
        self.node(node)
        glue = "; "
      }
      Token(token) => {
        ignore(self.gap(token.start, " ", Join))
        self.token(token)
        // POSIX sh の `&>` は `&` と `>` だが、Bash では意味が変わるため、空白を加えて
        // 方言違反を隠さない。
        glue = if self.dialect is Posix &&
          self.source.get(token.end) == Some('>') {
          ""
        } else {
          " "
        }
      }
    }
    break_ = Keep
  }
  glue == "; "
}

///|
/// 開始トークンと `close` の間にあるリスト。`close` の直前の空白まで出力する。
///
/// 内側に改行があれば、開始トークンの後と `close` の前でも改行する。`glue` は開始トークンの
/// 後の空白で、`is_list` なら `close` の前に区切りが必要。
fn Printer::block(
  self : Printer,
  list : @syntax.Node,
  close : @syntax.Element,
  glue~ : String,
  is_list~ : Bool,
) -> Unit {
  let has_newline = list.children.any(child => {
    child is Token({ kind: Newline, .. })
  })
  let is_condition = is_condition_end(self.source, close)
  let is_block = has_newline && (!is_condition || is_multiline_condition(list))
  let outer = self.indent
  if is_block {
    self.indent += 1
  }
  let break_ : Break = if is_block { Split } else { Join }
  let needs_separator = self.statements(list, glue, break_)
  let is_attached = is_list && self.is_attached_brace(close.start())
  let glue = if is_attached {
    ""
  } else if !is_list {
    if needs_separator && ends_with_prefix(list) {
      ";"
    } else {
      ""
    }
  } else if needs_separator {
    "; "
  } else {
    " "
  }
  let break_ : Break = if is_attached { Join } else { break_ }
  ignore(self.gap(close.start(), glue, break_, indent=outer))
  self.indent = outer
}

///|
/// Zsh の `{ echo a}}` は `a}` を出力する。空白を加えると、`a` の後で閉じてしまう。
fn Printer::is_attached_brace(self : Printer, close : Int32) -> Bool {
  self.dialect is Zsh && self.last_end == close && self.source[close - 1] == '}'
}

///|
/// 最後のパイプラインが `!` か `time` だけなら true。直後に `)` や `;;` は置けない。
fn ends_with_prefix(node : @syntax.Node) -> Bool {
  match significant(node).last() {
    Some(Node({ kind: AndOr | Pipeline, .. } as node)) => ends_with_prefix(node)
    Some(Token({ kind: Keyword, .. })) => node.kind is Pipeline
    _ => false
  }
}

///|
/// `then` と `do`。
fn is_condition_end(source : String, close : @syntax.Element) -> Bool {
  match close {
    Node(node) => node.kind is DoGroup
    Token(token) => token.text(source) is "then"
  }
}

///|
/// 複数のコマンドか、先頭にコメントがある条件。
fn is_multiline_condition(list : @syntax.Node) -> Bool {
  let mut commands = 0
  for child in list.children {
    match child {
      Node({ kind, .. }) if !(kind is HeredocBody) => commands += 1
      Token({ kind: Comment, .. }) if commands == 0 => return true
      _ => ()
    }
  }
  commands > 1
}

///|
fn Printer::compound(self : Printer, node : @syntax.Node) -> Unit {
  let children = significant(node)
  for i, child in children {
    match child {
      Node({ kind: List, .. } as list) => {
        // Zsh では、区切りのない `if (( a )) b` や `if [[ a ]] { b }` も書ける。
        guard children.get(i + 1) is Some(close) &&
          !(close is Node({ kind: List | BraceGroup, .. })) else {
          ignore(self.statements(list, " ", Keep))
          continue
        }
        let is_parenthesized = close is Token({ kind: RParen, .. })
        if node.kind is Subshell && significant(list).is_empty() {
          // Zsh では、`()` は関数の始まりになる。
          ignore(self.gap(close.start(), " ", Join))
          continue
        }
        // `((` は算術式の始まりと区別できない。
        let starts_with_paren = significant(list) is [first, ..] &&
          self.source[first.start()] == '('
        self.block(
          list,
          close,
          glue=if i == 0 {
            // Zsh の `foreach x in a b; c; end`
            "; "
          } else if is_parenthesized && !starts_with_paren {
            ""
          } else {
            " "
          },
          is_list=!is_parenthesized,
        )
      }
      Node({ kind: Redirect, .. }) if i > 0 => {
        ignore(
          self.gap(
            child.start(),
            self.element_glue(child.start()),
            Keep,
            indent=self.indent + 1,
          ),
        )
        self.element(child)
      }
      _ => {
        // リストの後ろの空白は出力済み。
        if i > 0 &&
          (
            child is Node({ kind: BraceGroup, .. }) ||
            !(children[i - 1] is Node({ kind: List, .. }))
          ) {
          ignore(self.gap(child.start(), " ", Join))
        }
        self.element(child)
      }
    }
  }
}

///|
fn Printer::simple_command(self : Printer, node : @syntax.Node) -> Unit {
  let base = self.indent
  for i, child in significant(node) {
    if i > 0 {
      let is_broken = self.gap(
        child.start(),
        self.element_glue(child.start()),
        Keep,
        indent=base + 1,
      )
      if is_broken {
        self.indent = base + 1
      }
    }
    self.element(child)
  }
  self.indent = base
}

///|
/// コマンドの要素の前の空白。POSIX sh の `>&1>file` に空白を加えると方言違反ではなくなるため、
/// 複製の直後に続くリダイレクトの前には加えない。
fn Printer::element_glue(self : Printer, start : Int32) -> String {
  if self.dialect is Posix && start == self.duplication_end {
    ""
  } else {
    " "
  }
}

///|
fn Printer::redirect(self : Printer, node : @syntax.Node) -> Unit {
  let mut operator = None
  for child in significant(node) {
    match child {
      Token(token) => {
        self.token(token)
        operator = Some(token.kind)
      }
      Node(target) => {
        let text = self.source[target.start:target.end]
        // 空白を除くと、`<<(` や `<<-`、Zsh の `<<1-10>` のような別の演算子になる。
        let needs_space = text.has_prefix("<") ||
          text.has_prefix(">(") ||
          (operator is Some(DLess) && text.has_prefix("-")) ||
          // Zsh では、`>(`、`<<(`、`<=(`、`>!` になる。
          (
            self.dialect is Zsh &&
            (match operator {
              Some(DLess) => text.has_prefix("(")
              Some(DLessDash) => false
              _ => ["(", "=(", "!"].any(prefix => text.has_prefix(prefix))
            })
          )
        let glue = if needs_space { " " } else { "" }
        ignore(self.gap(target.start, glue, Join))
        self.node(target)
      }
    }
  }
  if operator is Some(GreatAnd | LessAnd) {
    self.duplication_end = node.end
  }
}

///|
/// 単語と代入。コマンド置換の内側だけを整形する。
fn Printer::word(self : Printer, node : @syntax.Node) -> Unit {
  for child in node.children {
    self.element(child)
  }
}

///|
fn Printer::array(self : Printer, node : @syntax.Node) -> Unit {
  let outer = self.indent
  self.indent = outer + 1
  for i, child in significant(node) {
    match child {
      Token({ kind: RParen, start, .. }) =>
        ignore(self.gap(start, "", Keep, indent=outer))
      _ =>
        if i > 0 {
          ignore(self.gap(child.start(), if i == 1 { "" } else { " " }, Keep))
        }
    }
    self.element(child)
  }
  self.indent = outer
}

///|
/// パイプラインと `&&`、`||`。複数行なら演算子を行末に置き、続きを `inner` まで下げる。
/// `self.indent` は、最後の行の深さになる。
fn Printer::chain(self : Printer, node : @syntax.Node, inner : Int32) -> Unit {
  let mut break_ : Break = Join
  for i, child in significant(node) {
    match child {
      Token({ kind: Keyword, .. } as token) => {
        if i > 0 {
          ignore(self.gap(token.start, " ", Join))
        }
        self.token(token)
      }
      Token(operator) => {
        let items = self.upcoming(operator.start)
        // `\\` の後の行頭にある演算子を、前の行の末尾に移す。
        let moves = has_continuation(items) &&
          !is_glued(items) &&
          !self.is_heredoc_pending(operator.start) &&
          !self.is_pinned(operator.start)
        if self.gap(
            operator.start,
            " ",
            if moves {
              Join
            } else {
              Keep
            },
            indent=inner,
          ) {
          self.indent = inner
        }
        self.token(operator)
        break_ = if moves { Split } else { Keep }
      }
      Node(command) => {
        if i > 0 {
          let items = self.upcoming(command.start)
          if break_ is Keep && has_continuation(items) && !is_glued(items) {
            break_ = Split
          }
          // 演算子の後のコメントも、続きの行と同じ深さにする。
          let outer = self.indent
          if !(break_ is Join) {
            self.indent = inner
          }
          if !self.gap(command.start, " ", break_, indent=self.indent) {
            self.indent = outer
          }
        }
        if command.kind is Pipeline {
          self.chain(command, inner)
        } else {
          self.node(command)
        }
      }
    }
  }
}

///|
/// 本体の直前の空白を出力する。`do` と `{` は前の行の末尾に置く。
///
/// Zsh では、`for x (a b) { ... }` のように、本体の前に区切りがなくてもよい。
fn Printer::for_clause(self : Printer, node : @syntax.Node) -> Unit {
  let is_arithmetic = node.kind is ArithmeticForClause
  let children = significant(node)
  let mut i = 0
  while i < children.length() {
    match children[i] {
      Token({ kind: ArithmeticOpen, start, .. }) => {
        ignore(self.gap(start, " ", Join))
        while !(children[i] is Token({ kind: ArithmeticClose, .. })) {
          i += 1
        }
        self.raw(start, children[i].end())
      }
      Node({ kind: DoGroup | BraceGroup as kind, .. } as body) => {
        let is_foreach = kind is DoGroup &&
          body.children is [Node({ kind: List, .. }), ..]
        if !is_foreach {
          let is_separated = kind is DoGroup ||
            (!is_arithmetic && self.is_separated(body.start))
          let glue = if is_separated { "; " } else { " " }
          ignore(self.gap(body.start, glue, Join))
        }
        self.node(body)
      }
      Node({ kind: List, .. } as body) => {
        let outer = self.indent
        self.indent = outer + 1
        let glue = if self.is_separated(body.start) { "; " } else { " " }
        ignore(self.statements(body, glue, Keep))
        self.indent = outer
      }
      Token({ kind: RParen, start, .. }) as child => {
        ignore(self.gap(start, "", Keep))
        self.element(child)
      }
      child => {
        if i > 0 {
          let break_ : Break = if child is Node(_) { Keep } else { Join }
          let glue = if children[i - 1] is Token({ kind: LParen, .. }) {
            ""
          } else {
            self.element_glue(child.start())
          }
          ignore(self.gap(child.start(), glue, break_, indent=self.indent + 1))
        }
        self.element(child)
      }
    }
    i += 1
  }
}

///|
/// 未出力の範囲のうち、`next` より前に `;` か改行がある。
fn Printer::is_separated(self : Printer, next : Int32) -> Bool {
  self.upcoming(next).any(item => item is Token({ kind: Semi | Newline, .. }))
}

///|
fn Printer::arithmetic_command(self : Printer, node : @syntax.Node) -> Unit {
  let mut opener = node.start
  for child in significant(node) {
    match child {
      // Zsh では、`>a ((1))` のように前にも置ける。
      Node({ kind: Redirect, start, .. } as redirect) => {
        if start > node.start {
          ignore(
            self.gap(
              start,
              self.element_glue(start),
              Keep,
              indent=self.indent + 1,
            ),
          )
        }
        self.node(redirect)
      }
      Token({ kind: ArithmeticOpen, start, .. }) => {
        if start > node.start {
          ignore(self.gap(start, " ", Keep, indent=self.indent + 1))
        }
        opener = start
      }
      Token({ kind: ArithmeticClose, end, .. }) => self.raw(opener, end)
      _ => ()
    }
  }
}

///|
/// 空白の有無で意味が変わりうるため、あれば 1 つにまとめ、なければ加えない。
fn Printer::conditional_command(self : Printer, node : @syntax.Node) -> Unit {
  let outer = self.indent
  for child in significant(node) {
    match child {
      Token({ kind: Keyword, start, .. } as token) => {
        if start > node.start {
          ignore(self.gap(start, " ", Keep, indent=outer))
          self.indent = outer
        }
        self.token(token)
        self.indent = outer + 1
      }
      Node({ kind: Redirect, start, .. } as redirect) => {
        self.indent = outer
        ignore(
          self.gap(start, self.element_glue(start), Keep, indent=outer + 1),
        )
        self.node(redirect)
      }
      child => self.conditional(child)
    }
  }
  self.indent = outer
}

///|
fn Printer::conditional(self : Printer, element : @syntax.Element) -> Unit {
  match element {
    Node(node) if !(node.kind is Word) =>
      for child in significant(node) {
        self.conditional(child)
      }
    element => {
      let glue = if self.last_end < element.start() { " " } else { "" }
      ignore(self.gap(element.start(), glue, Keep))
      self.element(element)
    }
  }
}

///|
fn Printer::function_definition(self : Printer, node : @syntax.Node) -> Unit {
  let mut previous : @syntax.Element? = None
  for child in significant(node) {
    if previous is Some(previous) {
      let glue = match child {
        // `$ ()` の空白を除くと、コマンド置換になる。
        Token({ kind: LParen, .. }) =>
          if self.source[previous.end() - 1] == '$' ||
            previous is Token({ kind: Keyword, .. }) {
            " "
          } else {
            ""
          }
        Token({ kind: RParen, .. }) => ""
        Node({ kind: Word | Redirect | BraceGroup, .. }) => " "
        // Zsh の `function f; a` や `function f; (a)` で、本体が 2 つ目の名前にならないようにする。
        // Bash では、ここに `;` を置けない。
        Node({ start, .. }) if self.dialect is Zsh &&
          !(previous is Token({ kind: RParen, .. })) &&
          self.is_separated(start) => "; "
        _ => " "
      }
      ignore(self.gap(child.start(), glue, Join))
    }
    self.element(child)
    previous = Some(child)
  }
}

///|
/// Bats は、行内で最後の、空白に続く `{` を本体の始まりとみなす。`@test` の行にそのような `{` を
/// 加えないよう、本体が同じ行から始まり、ほかにも `{` を含むなら、原文のまま出力する。
fn Printer::test_definition(self : Printer, node : @syntax.Node) -> Unit {
  for i, child in significant(node) {
    if i > 0 {
      ignore(self.gap(child.start(), " ", Join))
    }
    if child is Node(body) && self.has_inline_brace(body) {
      self.raw(body.start, body.end)
    } else {
      self.element(child)
    }
  }
}

///|
/// `{` と同じ行から始まるテストの本体に、`${` 以外の `{` がある。
fn Printer::has_inline_brace(self : Printer, body : @syntax.Node) -> Bool {
  guard body.children is [Token(opener), Node(list), ..] &&
    significant(list) is [first, ..] &&
    !self.source[opener.end:first.start()].contains("\n") else {
    return false
  }
  for i in opener.end..<body.end {
    if self.source[i] == '{' && self.source[i - 1] != '$' {
      return true
    }
  }
  false
}

///|
/// パターンは `case` と同じ深さにする。
fn Printer::case_clause(self : Printer, node : @syntax.Node) -> Unit {
  let children = significant(node)
  let has_newline = fn(node : @syntax.Node) {
    node.children.any(child => child is Token({ kind: Newline, .. }))
  }
  let is_multiline = has_newline(node) ||
    children.any(child => {
      child is Node({ kind: CaseItem, .. } as item) &&
      (
        has_multiline_body(self.source, item) ||
        item.children.any(child => {
          child is Node({ kind: List, .. } as list) && has_newline(list)
        })
      )
    })
  let break_ : Break = if is_multiline { Split } else { Join }
  let mut glue = " "
  // `case`、`in`、`esac` の順に現れる。Zsh では `{` と `}` のこともある。
  let mut keywords = 0
  for i, child in children {
    match child {
      Node({ kind: CaseItem, .. } as item) => {
        ignore(self.gap(item.start, " ", break_))
        glue = if self.case_item(item) { "; " } else { " " }
      }
      Node({ kind: Redirect, .. }) => {
        ignore(
          self.gap(
            child.start(),
            self.element_glue(child.start()),
            Keep,
            indent=self.indent + 1,
          ),
        )
        self.element(child)
      }
      Token({ kind: Keyword, start, .. }) => {
        keywords += 1
        if keywords == 3 {
          if !self.is_attached_brace(start) {
            ignore(self.gap(start, glue, break_))
          }
        } else if i > 0 {
          ignore(self.gap(start, " ", Join))
        }
        self.element(child)
      }
      _ => {
        ignore(self.gap(child.start(), " ", Join))
        self.element(child)
      }
    }
  }
}

///|
/// 本体が複数行にわたる。1 行に収まっていれば、`;;` まで同じ行に置く。
fn has_multiline_body(source : String, node : @syntax.Node) -> Bool {
  let item = @ast.CaseItem(node)
  let list = item.body().0
  let body = significant(list)
  guard body.last() is Some(last) else { return false }
  let end = match item.terminator() {
    Some(token) => token.start
    None => last.end()
  }
  source[list.start:end].contains("\n")
}

///|
/// `esac` の前に区切りが必要なら true。
fn Printer::case_item(self : Printer, node : @syntax.Node) -> Bool {
  let item = @ast.CaseItem(node)
  let outer = self.indent
  for child in significant(node) {
    match child {
      Node({ kind: List, .. }) => break
      Token({ kind: LParen, .. }) => ()
      Token({ kind: RParen, start, .. }) => ignore(self.gap(start, "", Join))
      _ => {
        let is_first = self.last_end <= node.start ||
          self.source[node.start:self.last_end] == "("
        ignore(
          self.gap(
            child.start(),
            if is_first {
              ""
            } else {
              " "
            },
            Keep,
            indent=outer + 1,
          ),
        )
      }
    }
    self.element(child)
  }
  let list = item.body().0
  let terminator = item.terminator()
  let is_multiline = has_multiline_body(self.source, node)
  let break_ : Break = if is_multiline { Split } else { Join }
  self.indent = outer + 1
  let needs_separator = self.statements(list, " ", break_)
  if terminator is Some(token) {
    let glue = if needs_separator && ends_with_prefix(list) {
      "; "
    } else {
      " "
    }
    ignore(self.gap(token.start, glue, break_))
    self.token(token)
  }
  self.indent = outer
  terminator is None && needs_separator
}
