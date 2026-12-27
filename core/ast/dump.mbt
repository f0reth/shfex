///|
/// Golden Test 用に、AST を S 式で表す。

///|
priv struct Dumper {
  source : String
  heredocs : Map[Int32, @syntax.Node]
  output : StringBuilder
}

///|
/// 1 コマンドを 1 行で表す。リテラルは `'` で囲み、改行などをエスケープする。
pub fn dump(source : String, parsed : @parser.Parsed) -> String {
  let dumper = { source, heredocs: parsed.heredocs, output: StringBuilder(), }
  let lines = []
  for statement in List(parsed.root).statements() {
    dumper.statement(statement)
    lines.push(dumper.output.to_string())
    dumper.output.reset()
  }
  lines.join("\n")
}

///|
fn Dumper::write(self : Dumper, text : StringView) -> Unit {
  self.output.write_view(text)
}

///|
fn Dumper::quote(self : Dumper, text : StringView) -> Unit {
  self.write("'")
  for char in text {
    match char {
      '\n' => self.write("\\n")
      '\r' => self.write("\\r")
      '\t' => self.write("\\t")
      _ => self.output.write_char(char)
    }
  }
  self.write("'")
}

///|
fn Dumper::token(self : Dumper, token : @syntax.Token) -> Unit {
  self.write(@syntax.without_continuations(token.text(self.source)))
}

///|
fn Dumper::statement(self : Dumper, statement : Statement) -> Unit {
  if statement.background {
    self.write("(& ")
    self.command(statement.command)
    self.write(")")
  } else {
    self.command(statement.command)
  }
}

///|
/// ` [文1 文2]`
fn Dumper::list(self : Dumper, list : List) -> Unit {
  self.write(" [")
  for i, statement in list.statements() {
    if i > 0 {
      self.write(" ")
    }
    self.statement(statement)
  }
  self.write("]")
}

///|
fn Dumper::redirects(self : Dumper, redirects : Array[Redirect]) -> Unit {
  for redirect in redirects {
    self.write(" (")
    if redirect.descriptor() is Some(token) {
      self.token(token)
    }
    if redirect.operator() is Some(token) {
      self.token(token)
    }
    if redirect.target() is Some(word) {
      self.write(" ")
      self.word(word)
    }
    if self.heredocs.get(redirect.0.start) is Some(body) {
      self.write(" (body")
      self.parts(Word(body))
      self.write(")")
    }
    self.write(")")
  }
}

///|
fn Dumper::command(self : Dumper, command : Command) -> Unit {
  self.write("(")
  let redirects = match command {
    Simple(simple) => {
      self.write("cmd")
      for assignment in simple.assignments() {
        self.write(" ")
        self.assignment(assignment)
      }
      if simple.name() is Some(name) {
        self.write(" ")
        self.word(name)
      }
      for argument in simple.arguments() {
        self.write(" ")
        self.word_or_assignment(argument)
      }
      simple.redirects()
    }
    AndOr(and_or) => {
      self.write("and-or")
      self.joined(and_or.commands(), and_or.operators())
      []
    }
    Pipeline(pipeline) => {
      self.write("pipe")
      for prefix in pipeline.prefixes() {
        self.write(" ")
        self.token(prefix)
      }
      self.joined(pipeline.commands(), pipeline.operators())
      []
    }
    Subshell(block) => {
      self.write("subshell")
      self.list(block.body())
      block.redirects()
    }
    BraceGroup(block) => {
      self.write("group")
      self.list(block.body())
      block.redirects()
    }
    If(clause) => {
      self.write("if")
      for branch in clause.branches() {
        self.list(branch.0)
        self.list(branch.1)
      }
      if clause.else_body() is Some(body) {
        self.write(" else")
        self.list(body)
      }
      clause.redirects()
    }
    While(clause) | Until(clause) as command => {
      self.write(if command is While(_) { "while" } else { "until" })
      self.list(clause.condition())
      self.list(clause.body())
      clause.redirects()
    }
    For(clause) | Select(clause) as command => {
      self.write(if command is For(_) { "for" } else { "select" })
      for name in clause.names() {
        self.write(" ")
        self.word(name)
      }
      if clause.words() is Some(words) {
        self.write(" in")
        for word in words {
          self.write(" ")
          self.word(word)
        }
      }
      self.list(clause.body())
      clause.redirects()
    }
    Repeat(clause) => {
      self.write("repeat")
      if clause.count() is Some(count) {
        self.write(" ")
        self.word(count)
      }
      self.list(clause.body())
      clause.redirects()
    }
    Always(clause) => {
      self.write("always")
      for body in clause.bodies() {
        self.list(body)
      }
      clause.redirects()
    }
    ArithmeticFor(clause) => {
      self.write("arith-for")
      for range in clause.expressions() {
        self.write(" ")
        self.quote(self.source[range.0:range.1])
      }
      self.list(clause.body())
      clause.redirects()
    }
    Case(clause) => {
      self.write("case")
      if clause.subject() is Some(word) {
        self.write(" ")
        self.word(word)
      }
      for item in clause.items() {
        self.write(" (")
        for i, pattern in item.patterns() {
          if i > 0 {
            self.write(" | ")
          }
          self.word(pattern)
        }
        self.list(item.body())
        if item.terminator() is Some(token) {
          self.write(" ")
          self.token(token)
        }
        self.write(")")
      }
      clause.redirects()
    }
    Function(definition) => {
      self.write("function")
      for name in definition.names() {
        self.write(" ")
        self.word(name)
      }
      if definition.body() is Some(body) {
        self.write(" ")
        self.command(body)
      }
      let arguments = definition.arguments()
      if !arguments.is_empty() {
        self.write(" args")
        for argument in arguments {
          self.write(" ")
          self.word(argument)
        }
      }
      definition.redirects()
    }
    Test(definition) => {
      self.write("test")
      if definition.name() is Some(name) {
        self.write(" ")
        self.token(name)
      }
      if definition.body() is Some(body) {
        self.write(" ")
        self.command(body)
      }
      []
    }
    Coproc(coproc) => {
      self.write("coproc")
      if coproc.name() is Some(name) {
        self.write(" ")
        self.token(name)
      }
      if coproc.command() is Some(command) {
        self.write(" ")
        self.command(command)
      }
      []
    }
    Arithmetic(arithmetic) => {
      let (start, end) = arithmetic.expression()
      self.write("arith ")
      self.quote(self.source[start:end])
      arithmetic.redirects()
    }
    Conditional(conditional) => {
      self.write("cond")
      if conditional.expression() is Some(expression) {
        self.write(" ")
        self.conditional(expression)
      }
      conditional.redirects()
    }
  }
  self.redirects(redirects)
  self.write(")")
}

///|
fn Dumper::joined(
  self : Dumper,
  commands : Array[Command],
  operators : Array[@syntax.Token],
) -> Unit {
  for i, command in commands {
    self.write(" ")
    if i > 0 && operators.get(i - 1) is Some(operator) {
      self.token(operator)
      self.write(" ")
    }
    self.command(command)
  }
}

///|
fn Dumper::conditional(self : Dumper, node : @syntax.Node) -> Unit {
  if node.kind is Word {
    self.word(Word(node))
    return
  }
  self.write("(")
  let mut first = true
  for child in node.children {
    let is_trivia = child
      is Token(
        {
          kind: Blank
          | Newline
          | LineContinuation
          | Comment
          | LParen
          | RParen,
          ..
        },
      )
    if is_trivia {
      continue
    }
    if !first {
      self.write(" ")
    }
    first = false
    match child {
      Node(node) => self.conditional(node)
      Token(token) => self.token(token)
    }
  }
  self.write(")")
}

///|
fn Dumper::word_or_assignment(self : Dumper, node : @syntax.Node) -> Unit {
  if node.kind is Assignment {
    self.assignment(Assignment(node))
  } else {
    self.word(Word(node))
  }
}

///|
fn Dumper::assignment(self : Dumper, assignment : Assignment) -> Unit {
  self.write("(")
  if assignment.operator() is Some(operator) {
    self.write(@syntax.without_continuations(operator.text(self.source)))
  }
  self.write(" ")
  if assignment.name() is Some(name) {
    self.write(@syntax.without_continuations(name.text(self.source)))
  }
  if assignment.subscript() is Some(subscript) {
    self.write(self.source[subscript.start:subscript.end])
  }
  if assignment.value() is Some(value) {
    self.write(" ")
    self.word(value)
  }
  if assignment.elements() is Some(elements) {
    self.write(" (array")
    for element in elements {
      self.write(" ")
      self.word_or_assignment(element)
    }
    self.write(")")
  }
  self.write(")")
}

///|
/// 部品が 1 つならそのまま、複数なら `(word ...)`。
fn Dumper::word(self : Dumper, word : Word) -> Unit {
  let parts = word.parts()
  if parts is [part] {
    self.part(part)
  } else {
    self.write("(word")
    self.parts(word)
    self.write(")")
  }
}

///|
fn Dumper::parts(self : Dumper, word : Word) -> Unit {
  for part in word.parts() {
    self.write(" ")
    self.part(part)
  }
}

///|
fn Dumper::part(self : Dumper, part : WordPart) -> Unit {
  match part {
    Literal(token) => self.quote(token.text(self.source))
    Escape(token) => {
      self.write("(esc ")
      self.quote(token.text(self.source)[1:])
      self.write(")")
    }
    SingleQuoted(token) | AnsiQuoted(token) => {
      self.write("(sq ")
      self.quote(token.text(self.source))
      self.write(")")
    }
    DoubleQuoted(word) => {
      self.write("(dq")
      self.parts(word)
      self.write(")")
    }
    Variable(token) => self.token(token)
    Parameter(expansion) => self.parameter(expansion)
    Command(substitution) => self.substitution("$", substitution)
    Backtick(substitution) => self.substitution("`", substitution)
    BraceCommand(substitution) => self.substitution("${", substitution)
    Process(substitution) =>
      self.substitution(
        self.source[substitution.0.start:substitution.0.start + 1],
        substitution,
      )
    Arithmetic(node) => {
      self.write("(arith ")
      self.quote(self.source[node.start:node.end])
      self.write(")")
    }
    ExtendedGlob(node) => {
      self.write("(glob ")
      self.quote(self.source[node.start:node.end])
      self.write(")")
    }
    Bracket(node) => self.quote(self.source[node.start:node.end])
  }
}

///|
fn Dumper::substitution(
  self : Dumper,
  name : StringView,
  substitution : Substitution,
) -> Unit {
  self.write("(")
  self.write(name)
  self.list(substitution.body())
  self.write(")")
}

///|
fn Dumper::parameter(self : Dumper, expansion : ParameterExpansion) -> Unit {
  self.write("(param")
  if expansion.prefix() is Some(token) {
    self.write(" prefix")
    self.token(token)
  }
  if expansion.name() is Some(token) {
    self.write(" ")
    self.token(token)
  }
  if expansion.nested() is Some(node) {
    self.write(" ")
    self.quote(self.source[node.start:node.end])
  }
  if expansion.subscript() is Some(node) {
    self.write(self.source[node.start:node.end])
  }
  if expansion.operator() is Some(token) {
    self.write(" ")
    self.token(token)
  }
  if expansion.word() is Some(word) {
    self.write(" ")
    self.word(word)
  }
  self.write(")")
}
