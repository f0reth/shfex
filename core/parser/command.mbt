///|
/// コマンド、リスト、複合コマンド。

///|
priv enum Keyword {
  If
  Then
  Elif
  Else
  Fi
  While
  Until
  For
  Foreach
  Repeat
  End
  Select
  Do
  Done
  Case
  Esac
  In
  Function
  Coproc
  Test
  Time
  Bang
  LBrace
  RBrace
  DoubleLBracket
  DoubleRBracket
}

///|
/// リストを終わらせるトークンの集合。外側の構文を閉じるトークンも含め、内側の閉じ忘れから
/// 回復できるようにする。
const THEN : Int32 = 0x1

///|
const ELIF : Int32 = 0x2

///|
const ELSE : Int32 = 0x4

///|
const FI : Int32 = 0x8

///|
const DO : Int32 = 0x10

///|
const DONE : Int32 = 0x20

///|
const ESAC : Int32 = 0x40

///|
const RBRACE : Int32 = 0x80

///|
const RPAREN : Int32 = 0x100

///|
const CASE_END : Int32 = 0x200

///|
/// どのリストも終わらせない、コマンドの先頭に置けないトークン。
const RESERVED : Int32 = 0x400

///|
/// Zsh の `foreach` を閉じる `end`。
const END : Int32 = 0x800

///|
/// Zsh の `if [[ a ]] { ... }` のように、区切りのない次のコマンドの前でも終わる。
const ADJACENT : Int32 = 0x1000

///|
/// 現在のトークンが、引用や展開を含まない 1 つの単語ならその内容。
fn Parser::literal_word(self : Parser, mode : @lexer.Mode) -> StringView? {
  let token = self.peek(mode)
  guard token.kind is Literal else { return None }
  if self.is_zsh() && mode is Command && self.char(token.start) == '{' {
    return Some("{")
  }
  let next = self.after_continuations(
    self.lexer.next(token.end, WordPart),
    WordPart,
  )
  // `fi}` の `}` は、単語の続きではない。
  let is_closed = self.is_zsh() &&
    mode is (Command | Conditional) &&
    self.lexer.at_closing_brace(token.end)
  if is_word_part(next.kind) && !is_closed {
    None
  } else {
    Some(self.lexer.text[token.start:token.end])
  }
}

///|
fn Parser::keyword(self : Parser, mode : @lexer.Mode) -> Keyword? {
  guard self.literal_word(mode) is Some(word) else { return None }
  match word {
    "if" => Some(If)
    "then" => Some(Then)
    "elif" => Some(Elif)
    "else" => Some(Else)
    "fi" => Some(Fi)
    "while" => Some(While)
    "until" => Some(Until)
    "for" => Some(For)
    "select" => Some(Select)
    "do" => Some(Do)
    "done" => Some(Done)
    "case" => Some(Case)
    "esac" => Some(Esac)
    "in" => Some(In)
    "function" => Some(Function)
    "coproc" => Some(Coproc)
    "foreach" if self.is_zsh() => Some(Foreach)
    "repeat" if self.is_zsh() => Some(Repeat)
    "end" if self.is_zsh() => Some(End)
    "@test" if self.lexer.dialect is Bats => Some(Test)
    "!" => Some(Bang)
    "{" => Some(LBrace)
    "}" => Some(RBrace)
    "[[" => Some(DoubleLBracket)
    // POSIX sh では、`time` はユーティリティ、`]]` は通常の単語。
    "time" if !self.is_posix() => Some(Time)
    "]]" if !self.is_posix() || mode is Conditional => Some(DoubleRBracket)
    _ => None
  }
}

///|
/// 現在のトークンが閉じるトークンなら対応するビット、そうでなければ 0。
fn Parser::closer(self : Parser) -> Int32 {
  match self.peek(Command).kind {
    RParen => RPAREN
    RBrace => RBRACE
    Literal if self.at_attached_brace() => RBRACE
    SemiSemi | SemiAnd | SemiSemiAnd => CASE_END
    Literal =>
      match self.keyword(Command) {
        Some(Then) => THEN
        Some(Elif) => ELIF
        Some(Else) => ELSE
        Some(Fi) => FI
        Some(Do) => DO
        Some(Done) => DONE
        Some(Esac) => ESAC
        Some(RBrace) => RBRACE
        Some(End) => END
        Some(In | DoubleRBracket) => RESERVED
        _ => 0
      }
    _ => 0
  }
}

///|
/// 現在の単語を予約語として積む。
fn Parser::bump_keyword(self : Parser) -> @syntax.Token {
  let end = if self.at_attached_brace() {
    self.offset + 1
  } else {
    self.peek(Command).end
  }
  self.push(Keyword, end)
  self.last_token()
}

///|
/// `"${ a; }"` のように、直後に文字が続くこともある `}`。
fn Parser::at_attached_brace(self : Parser) -> Bool {
  self.braced && self.char(self.offset) == '}'
}

///|
/// `closer` のビットに対応する予約語を読む。なければ報告する。
fn Parser::close(
  self : Parser,
  closer : Int32,
  name : String,
  opener : @syntax.Token,
) -> Unit {
  self.skip_blanks()
  if self.closer() == closer {
    ignore(self.bump_keyword())
  } else {
    self.unclosed(name, opener)
  }
}

///|
/// コマンドのリスト。`stop` のトークンかソースの終端で終わる。コマンドがあれば true。
fn Parser::list(self : Parser, stop : Int32) -> Bool {
  let checkpoint = self.checkpoint()
  let mut found = false
  // 直前のコマンドがまだ区切られていない。
  let mut open = false
  // 直前のトークンを読み飛ばした。何が続いても、新しいエラーとはみなさない。
  let mut skipped = false
  while true {
    self.skip_blanks()
    let token = self.peek(Command)
    let closer = self.closer()
    if token.kind is Eof || (closer & stop) != 0 {
      break
    } else if token.kind is Newline {
      self.newline()
      open = false
    } else if token.kind is (Semi | And) &&
      (open || skipped || (token.kind is Semi && self.is_zsh())) {
      self.separator(token)
      open = false
    } else {
      if open {
        if (stop & ADJACENT) != 0 {
          break
        }
        self.unexpected()
      }
      open = closer == 0 && self.and_or(stop & ADJACENT.lnot())
      if open {
        found = true
      } else {
        self.unexpected()
        self.bump_error(Command)
        skipped = true
        continue
      }
    }
    skipped = false
  }
  ignore(self.wrap(checkpoint, List))
  found
}

///|
fn Parser::separator(self : Parser, token : @syntax.Token) -> Unit {
  let start = self.at(token.start)
  self.bump(token)
  if token.kind is And && self.is_posix() && self.char(token.end) == '>' {
    // POSIX sh では有効だが、Bash と意味が異なる。
    let length = if self.char(token.end + 1) == '>' { 2 } else { 1 }
    self.shared.extensions.push({
      construct: if length == 2 {
        "`&>>`"
      } else {
        "`&>`"
      },
      start,
      end: self.at(token.end + length),
    })
  }
}

///|
/// 1 つ以上のコマンドが必要なリスト。Zsh では空でもよい。ソースの終端では、続く閉じるトークンの欠落だけを報告する。
fn Parser::block(self : Parser, stop : Int32) -> Unit {
  if !self.list(stop) && !(self.peek(Command).kind is Eof) && !self.is_zsh() {
    self.expected("a command")
  }
}

///|
/// `&&` と `||` で連結したパイプライン。何も読まなければ false。
fn Parser::and_or(self : Parser, stop : Int32) -> Bool {
  let checkpoint = self.checkpoint()
  guard self.pipeline(stop) else { return false }
  self.skip_blanks()
  if self.peek(Command).kind is (AndAnd | PipePipe) {
    while self.peek(Command).kind is (AndAnd | PipePipe) {
      self.bump(self.peek(Command))
      self.skip_newlines()
      if !self.pipeline(stop) {
        self.expected("a command")
      }
      self.skip_blanks()
    }
    ignore(self.wrap(checkpoint, AndOr))
  }
  true
}

///|
fn Parser::pipeline(self : Parser, stop : Int32) -> Bool {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  let mut bangs = 0
  let mut prefixed = false
  while self.keyword(Command) is Some(Bang | Time as keyword) {
    prefixed = true
    ignore(self.bump_keyword())
    if keyword is Bang {
      bangs += 1
      if bangs == 2 {
        self.extension("repeated `!`", start)
      }
    }
    self.skip_blanks()
    if keyword is Time {
      while self.literal_word(Word) is Some("-p" | "--") {
        ignore(self.bump_keyword())
        self.skip_blanks()
      }
    }
  }
  // Bash では `!` と `time` だけのパイプラインも有効。後ろのコメントは含まない。
  if prefixed &&
    !self.is_posix() &&
    self.peek(Command).kind is (Semi | And | Newline | Eof) {
    ignore(self.wrap(checkpoint, Pipeline))
    return true
  }
  if !self.command(stop) {
    guard prefixed else { return false }
    self.expected("a command")
    ignore(self.wrap(checkpoint, Pipeline))
    return true
  }
  self.skip_blanks()
  let piped = self.peek(Command).kind is (Pipe | PipeAnd)
  while self.peek(Command).kind is (Pipe | PipeAnd as kind) {
    let start = self.at(self.offset)
    self.bump(self.peek(Command))
    if kind is PipeAnd {
      self.extension("`|&`", start)
    }
    self.skip_newlines()
    // `!` はパイプラインの先頭だけに置ける。
    if !self.command(stop) {
      self.expected("a command")
    }
    self.skip_blanks()
  }
  if prefixed || piped {
    ignore(self.wrap(checkpoint, Pipeline))
  }
  true
}

///|
/// 1 つのコマンド。何も読まなければ false。
fn Parser::command(self : Parser, stop : Int32) -> Bool {
  guard self.enter() else { return true }
  let checkpoint = self.checkpoint()
  if self.is_zsh() && self.at_empty_parens() {
    // `() { ... }`
    self.zsh_function(checkpoint, stop)
    self.leave()
    return true
  }
  // `<file while read x; do ...` のように、Zsh では複合コマンドの前にも置ける。
  let mut has_redirect = false
  while self.is_zsh() && self.redirect(Command) {
    has_redirect = true
    self.skip_blanks()
  }
  let found = match self.compound(stop) {
    Some(kind) => {
      self.skip_blanks()
      while self.redirect(Word) {
        self.skip_blanks()
      }
      ignore(self.wrap(checkpoint, kind))
      true
    }
    None =>
      match self.keyword(Command) {
        Some(Function) => {
          if self.is_zsh() {
            self.zsh_function_keyword(checkpoint, stop)
          } else {
            self.function_keyword(stop)
          }
          true
        }
        // Zsh でも、リダイレクトの後には置けない。
        Some(Coproc) if !has_redirect => {
          self.coproc(stop)
          true
        }
        Some(Test) => {
          self.bats_test(stop)
          true
        }
        // `|` の後の `time` は通常の単語。
        Some(Time) | None => self.simple_command(stop, checkpoint, has_redirect)
        Some(_) => false
      }
  }
  self.leave()
  found
}

///|
/// リダイレクトを除く複合コマンド。複合コマンドの先頭でなければ、何も読まずに None を返す。
fn Parser::compound(self : Parser, stop : Int32) -> @syntax.NodeKind? {
  let start = self.at(self.offset)
  if self.peek(Command).kind is LParen {
    if self.char(self.offset + 1) == '(' && self.arithmetic(2) {
      self.extension("`((...))`", start)
      return Some(ArithmeticCommand)
    }
    self.subshell(stop)
    return Some(Subshell)
  }
  let kind : @syntax.NodeKind = match self.keyword(Command) {
    Some(If) => {
      if self.is_zsh() {
        self.zsh_if_clause(stop)
      } else {
        self.if_clause(stop)
      }
      IfClause
    }
    Some(While) => {
      self.loop_clause(stop)
      WhileClause
    }
    Some(Until) => {
      self.loop_clause(stop)
      UntilClause
    }
    Some(For) => self.for_clause(stop)
    Some(Foreach) => {
      self.zsh_for_words(stop, self.bump_keyword(), is_foreach=true)
      ForClause
    }
    Some(Repeat) => {
      self.repeat_clause(stop)
      RepeatClause
    }
    Some(Select) => {
      self.for_words(stop, self.bump_keyword())
      self.extension("`select`", start)
      SelectClause
    }
    Some(Case) => {
      self.case_clause(stop)
      CaseClause
    }
    Some(LBrace) => {
      let checkpoint = self.checkpoint()
      self.brace_group(stop)
      if self.is_zsh() && self.always(checkpoint, stop) {
        AlwaysClause
      } else {
        BraceGroup
      }
    }
    Some(DoubleLBracket) => {
      self.conditional()
      self.extension("`[[ ]]`", start)
      ConditionalCommand
    }
    _ => return None
  }
  Some(kind)
}

///|
fn Parser::subshell(self : Parser, stop : Int32) -> Unit {
  self.bump(self.peek(Command))
  let opener = self.last_token()
  self.block(stop | RPAREN)
  self.close_paren(opener)
}

///|
fn Parser::close_paren(self : Parser, opener : @syntax.Token) -> Unit {
  self.skip_blanks()
  let token = self.peek(Command)
  if token.kind is RParen {
    self.bump(token)
  } else {
    self.unclosed("`)`", opener)
  }
}

///|
fn Parser::brace_group(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  self.block(stop | RBRACE)
  self.close(RBRACE, "`}`", opener)
}

///|
fn Parser::if_clause(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  let branch = stop | ELIF | ELSE | FI
  self.block(branch | THEN)
  self.close(THEN, "`then`", opener)
  self.block(branch)
  self.skip_blanks()
  while self.closer() == ELIF {
    let opener = self.bump_keyword()
    self.block(branch | THEN)
    self.close(THEN, "`then`", opener)
    self.block(branch)
    self.skip_blanks()
  }
  if self.closer() == ELSE {
    ignore(self.bump_keyword())
    self.block(stop | FI)
  }
  self.close(FI, "`fi`", opener)
}

///|
fn Parser::loop_clause(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  if self.is_zsh() {
    self.condition(stop | DO | DONE)
    self.zsh_body(stop, "`do`", opener)
  } else {
    self.block(stop | DO | DONE)
    self.do_group(stop, opener)
  }
}

///|
fn Parser::do_group(
  self : Parser,
  stop : Int32,
  opener : @syntax.Token,
) -> Unit {
  self.skip_blanks()
  let checkpoint = self.checkpoint()
  self.close(DO, "`do`", opener)
  self.block(stop | DONE)
  self.close(DONE, "`done`", opener)
  ignore(self.wrap(checkpoint, DoGroup))
}

///|
/// `for` と `select` の本体。Bash では `{ ...; }` も使える。
fn Parser::for_body(
  self : Parser,
  stop : Int32,
  opener : @syntax.Token,
) -> Unit {
  if self.is_zsh() {
    self.zsh_body(stop, "`do`", opener)
  } else if self.keyword(Command) is Some(LBrace) {
    let checkpoint = self.checkpoint()
    let start = self.at(self.offset)
    self.brace_group(stop)
    self.extension("`{ }` as a loop body", start)
    ignore(self.wrap(checkpoint, BraceGroup))
  } else {
    self.do_group(stop, opener)
  }
}

///|
fn Parser::for_clause(self : Parser, stop : Int32) -> @syntax.NodeKind {
  let start = self.at(self.offset)
  let opener = self.bump_keyword()
  self.skip_blanks()
  if self.peek(Command).kind is LParen && self.char(self.offset + 1) == '(' {
    self.arithmetic_for(stop, opener)
    self.extension("`for ((;;))`", start)
    ArithmeticForClause
  } else {
    self.for_words(stop, opener)
    ForClause
  }
}

///|
fn Parser::arithmetic_for(
  self : Parser,
  stop : Int32,
  opener : @syntax.Token,
) -> Unit {
  let checkpoint = self.checkpoint()
  if self.arithmetic(2) {
    let mut separators = 0
    for element in self.shared.elements[checkpoint:] {
      if element is Token({ kind: Semi, .. }) {
        separators += 1
      }
    }
    // 閉じていない場合は、すでに報告している。
    if separators != 2 &&
      self.shared.elements.last()
      is Some(Token({ kind: ArithmeticClose, end, .. })) {
      self.error(
        "expected three expressions separated by `;`",
        opener.start,
        end,
      )
    }
  } else {
    // 算術式でなければ括弧の終わりがわからないため、行末まで読み飛ばす。
    self.error(
      "expected `((...))`",
      self.at(self.offset),
      self.at(self.offset + 2),
    )
    while !(self.peek(Command).kind is (Newline | Eof)) {
      self.bump_error(Command)
    }
  }
  self.skip_blanks()
  if self.peek(Command).kind is Semi {
    self.bump(self.peek(Command))
  }
  self.skip_newlines()
  self.for_body(stop, opener)
}

///|
/// `for` と `select` の、変数名から本体まで。
fn Parser::for_words(
  self : Parser,
  stop : Int32,
  opener : @syntax.Token,
) -> Unit {
  if self.is_zsh() {
    self.zsh_for_words(stop, opener, is_foreach=false)
    return
  }
  self.skip_blanks()
  let start = self.at(self.offset)
  // `for in in in` のように、変数名には予約語も使える。
  let is_name = self.at_name()
  if !self.word(Word) {
    self.expected("a variable name")
  } else if self.is_posix() && !is_name {
    self.error("expected a variable name", start, self.at(self.offset))
  }
  self.skip_blanks()
  let separator = self.offset
  if self.peek(Command).kind is Semi {
    self.bump(self.peek(Command))
  } else {
    self.skip_newlines()
    if self.keyword(Command) is Some(In) {
      ignore(self.bump_keyword())
      self.skip_blanks()
      while self.word(Word) {
        self.skip_blanks()
      }
      if self.peek(Command).kind is Semi {
        self.bump(self.peek(Command))
      } else if !(self.peek(Command).kind is Newline) {
        self.expected("`;` or a newline")
      }
    }
  }
  self.skip_newlines()
  if self.offset == separator && self.keyword(Command) is Some(LBrace) {
    self.expected("`;` or a newline")
  }
  self.for_body(stop, opener)
}

///|
/// 現在の単語が変数名だけでできている。
fn Parser::at_name(self : Parser) -> Bool {
  self.literal_word(Word) is Some(_) &&
  self.lexer.name_end(self.offset) == self.peek(Word).end
}

///|
fn Parser::case_clause(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  self.skip_blanks()
  if !self.word(Word) {
    self.expected("a word")
  }
  self.skip_separators()
  let mut end = ESAC
  let mut end_name = "`esac`"
  match self.keyword(Command) {
    Some(In) => ignore(self.bump_keyword())
    Some(LBrace) if self.is_zsh() => {
      ignore(self.bump_keyword())
      end = RBRACE
      end_name = "`}`"
    }
    _ => self.unclosed("`in`", opener)
  }
  self.skip_separators()
  while !self.at_case_end(stop, end) {
    if !self.case_item(stop | CASE_END, end) {
      self.unexpected()
      self.bump_error(Command)
    }
    self.skip_separators()
  }
  self.close(end, end_name, opener)
}

///|
/// `end` か、外側の構文を閉じるトークン。`fi)` のように、`esac` 以外の予約語はパターンにもなる。
fn Parser::at_case_end(self : Parser, stop : Int32, end : Int32) -> Bool {
  let token = self.peek(Command)
  let closer = self.closer()
  if token.kind is Eof || closer == end {
    return true
  }
  guard (closer & stop) != 0 else { return false }
  if !(token.kind is Literal) {
    return true
  }
  let mut next = self.lexer.next(token.end, Command)
  if next.kind is Blank {
    next = self.lexer.next(next.end, Command)
  }
  !(next.kind is (RParen | Pipe))
}

///|
/// `case` のパターンの単語。何も読まなければ false。
fn Parser::pattern_word(self : Parser) -> Bool {
  // Zsh の `(#b)` や `(a ##)` の `#` は、コメントではない。
  let is_hash = self.is_zsh() && self.char(self.offset) == '#'
  self.word(if is_hash { WordPart } else { Word })
}

///|
/// `case` のパターンの区切り。Zsh の `a||b` は、空のパターンを挟む 2 つの `|` になる。
fn Parser::at_pattern_separator(self : Parser) -> Bool {
  let kind = self.peek(Word).kind
  kind is Pipe || (self.is_zsh() && kind is PipePipe)
}

///|
/// `end` は `case` を閉じるトークン。何も読まなければ false。
fn Parser::case_item(self : Parser, stop : Int32, end : Int32) -> Bool {
  let first = self.peek(Word).kind
  guard first is LParen ||
    is_word_part(first) ||
    (self.is_zsh() && self.at_pattern_separator()) else {
    return false
  }
  let checkpoint = self.checkpoint()
  let is_parenthesized = self.char(self.offset) == '(' &&
    !(self.is_zsh() && self.is_pattern_group())
  // Zsh の括弧の中では、空白も `#` もパターンの一部になる。
  let is_zsh_group = self.is_zsh() && is_parenthesized
  if is_parenthesized {
    self.push(LParen, self.offset + 1)
    self.skip_blanks(comments=!is_zsh_group)
  }
  let mut has_separator = false
  while true {
    let checkpoint = self.checkpoint()
    if self.pattern_word() {
      self.skip_blanks(comments=!is_zsh_group)
      if is_zsh_group && self.pattern_word() {
        // `(not ok*)`
        self.skip_blanks(comments=false)
        while self.pattern_word() {
          self.skip_blanks(comments=false)
        }
        ignore(self.wrap(checkpoint, ExtendedGlob))
        ignore(self.wrap(checkpoint, Word))
      }
    } else if !(self.is_zsh() &&
      (
        self.at_pattern_separator() ||
        (has_separator && self.peek(Word).kind is RParen)
      )) {
      // Zsh では、`(|a)` や `a|)` のように空のパターンも書ける。
      self.expected("a pattern")
    }
    guard self.at_pattern_separator() else { break }
    has_separator = true
    self.bump(self.peek(Word))
    self.skip_blanks(comments=!is_zsh_group)
  }
  if self.peek(Word).kind is RParen {
    self.bump(self.peek(Word))
  } else {
    self.expected("`)`")
  }
  ignore(self.list(stop | end))
  self.skip_blanks()
  if self.peek(Command).kind is (SemiSemi | SemiAnd | SemiSemiAnd as kind) {
    let start = self.at(self.offset)
    self.bump(self.peek(Command))
    if kind is SemiSemiAnd {
      self.extension("`;;&`", start)
    }
  } else if self.closer() != end {
    self.expected(if end == ESAC { "`;;` or `esac`" } else { "`;;` or `}`" })
  }
  ignore(self.wrap(checkpoint, CaseItem))
  true
}

///|
/// 複合コマンドの先頭。
fn Parser::at_compound(self : Parser) -> Bool {
  self.peek(Command).kind is LParen ||
  self.keyword(Command)
  is Some(
    If
    | While
    | Until
    | For
    | Foreach
    | Repeat
    | Select
    | Case
    | LBrace
    | DoubleLBracket,
  )
}

///|
fn Parser::function_body(self : Parser, stop : Int32) -> Unit {
  self.skip_newlines()
  if self.at_compound() {
    ignore(self.command(stop))
  } else {
    self.expected("a compound command as the function body")
  }
}

///|
/// 現在位置の `(` の後が、空白を挟んで `)` なら true。
fn Parser::at_empty_parens(self : Parser) -> Bool {
  guard self.peek(Command).kind is LParen else { return false }
  if self.is_zsh() {
    return self.char(self.offset + 1) == ')'
  }
  let mut next = self.lexer.next(self.offset + 1, Command)
  while next.kind is (Blank | LineContinuation) {
    next = self.lexer.next(next.end, Command)
  }
  next.kind is RParen
}

///|
fn Parser::empty_parens(self : Parser) -> Unit {
  self.bump(self.peek(Command))
  self.skip_blanks()
  self.bump(self.peek(Command))
}

///|
fn Parser::function_keyword(self : Parser, stop : Int32) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  ignore(self.bump_keyword())
  self.skip_blanks()
  if !self.word(Command) {
    self.expected("a function name")
  }
  self.skip_blanks()
  if self.at_empty_parens() {
    self.empty_parens()
  }
  self.function_body(stop)
  self.extension("`function`", start)
  ignore(self.wrap(checkpoint, FunctionDefinition))
}

///|
/// `@test 名前 { ... }`。Bats は行ごとの正規表現で `@test` を変換するため、行内で最後の、空白に
/// 続く `{` が本体の始まりになる。名前はその前までの文字列で、シェルの単語としては読まれない。
fn Parser::bats_test(self : Parser, stop : Int32) -> Unit {
  let checkpoint = self.checkpoint()
  ignore(self.bump_keyword())
  // `#` で始まる名前は、コメントではない。
  if self.peek(Command) is { kind: Blank, end, .. } {
    self.trivia.push(
      Token({ kind: Blank, start: self.at(self.offset), end: self.at(end), }),
    )
    self.offset = end
  }
  let mut opener = None
  let mut has_closer = false
  let mut end = self.offset
  while self.char(end) != -1 && self.lexer.newline_length(end) == 0 {
    match self.char(end) {
      '{' if end > self.offset && self.char(end - 1) is (' ' | '\t') => {
        opener = Some(end)
        has_closer = false
      }
      '}' => has_closer = true
      _ => ()
    }
    end += 1
  }
  if opener is None && self.keyword(Command) is Some(LBrace) {
    self.expected("a test name")
    opener = Some(self.offset)
  }
  let mut name = opener.unwrap_or(end)
  while name > self.offset && self.char(name - 1) is (' ' | '\t') {
    name -= 1
  }
  if name > self.offset {
    self.push(Name, name)
    self.skip_blanks()
  }
  if opener is None {
    self.expected("`{`")
  } else {
    // `{` の直後に空白がなくてもよい。
    let body = self.checkpoint()
    self.push(Keyword, self.offset + 1)
    let opener = self.last_token()
    if has_closer {
      // 同じ行に `}` があれば、Bats が `:;` を補うため、空でもよい。
      ignore(self.list(stop | RBRACE))
    } else {
      self.block(stop | RBRACE)
    }
    self.close(RBRACE, "`}`", opener)
    self.skip_blanks()
    while self.redirect(Word) {
      self.skip_blanks()
    }
    ignore(self.wrap(body, BraceGroup))
  }
  ignore(self.wrap(checkpoint, TestDefinition))
}

///|
fn Parser::coproc(self : Parser, stop : Int32) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  ignore(self.bump_keyword())
  self.skip_blanks()
  if !self.is_zsh() && self.at_coproc_name() {
    self.push(Name, self.peek(Command).end)
    self.skip_blanks()
  }
  let found = if self.at_compound() {
    self.command(stop)
  } else {
    self.simple_command(stop, self.checkpoint(), false)
  }
  if !found {
    self.expected("a command")
  }
  self.extension("`coproc`", start)
  ignore(self.wrap(checkpoint, Coproc))
}

///|
/// 名前は、直後に複合コマンドが続く場合だけ指定できる。
fn Parser::at_coproc_name(self : Parser) -> Bool {
  guard !self.at_compound() && self.at_name() else { return false }
  let offset = self.offset
  let mut next = self.lexer.next(self.peek(Command).end, Command)
  while next.kind is (Blank | LineContinuation) {
    next = self.lexer.next(next.end, Command)
  }
  self.offset = next.start
  let result = self.at_compound()
  self.offset = offset
  result
}

///|
/// 代入、単語、リダイレクトの並び、または `name()` 形式の関数定義。何も読まなければ false。
fn Parser::simple_command(
  self : Parser,
  stop : Int32,
  checkpoint : Int32,
  has_redirect : Bool,
) -> Bool {
  let start = self.at(self.offset)
  let mut words = 0
  let mut empty = !has_redirect
  let mut declares = false
  // 代入もリダイレクトもない。
  let mut is_definable = !has_redirect
  while true {
    // 関数名になりうるのは最初の単語だけ。
    let mode : @lexer.Mode = if empty { Command } else { Word }
    if self.redirect(mode) {
      empty = false
      is_definable = false
      self.skip_blanks()
      continue
    }
    // Zsh でも、コマンド名の前の `(` は glob のグループではない。
    guard is_word_part(self.peek(mode).kind) &&
      !(words == 0 && self.peek(Command).kind is LParen) else {
      break
    }
    if words == 0 {
      declares = self.literal_word(mode)
        is Some(
          "declare"
          | "typeset"
          | "local"
          | "export"
          | "readonly"
          | "eval"
          | "let"
          | "alias",
        ) ||
        (self.is_zsh() && self.literal_word(mode) is Some("integer" | "float"))
    }
    let is_name = words == 0 && self.at_name()
    if (words == 0 || declares) && self.assignment() {
      empty = false
      is_definable = false
      self.skip_blanks()
      continue
    }
    ignore(self.word(mode))
    words += 1
    self.skip_blanks()
    if self.is_zsh() {
      // `f g () { ... }` は、同じ内容の関数を 2 つ定義する。
      if is_definable && self.at_empty_parens() {
        self.zsh_function(checkpoint, stop)
        return true
      }
    } else if empty && self.at_empty_parens() {
      self.empty_parens()
      self.function_body(stop)
      if !is_name {
        self.extension("function names other than identifiers", start)
      }
      ignore(self.wrap(checkpoint, FunctionDefinition))
      return true
    }
    empty = false
  }
  if empty {
    return false
  }
  ignore(self.wrap(checkpoint, SimpleCommand))
  true
}

///|
/// 何も読まなければ false。
fn Parser::redirect(self : Parser, mode : @lexer.Mode) -> Bool {
  let first = self.peek(mode)
  let has_descriptor = first.kind is (IoNumber | IoVariable)
  guard has_descriptor || is_redirect(first.kind) else { return false }
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  if has_descriptor {
    self.bump(first)
  }
  let operator = self.peek(Word)
  self.bump(operator)
  self.skip_blanks()
  let word_start = self.offset
  let is_adjacent = match self.peek(Word).kind {
    // `>&1>f` の `1` は、次のリダイレクトの記述子ではなく複製元。
    IoNumber => operator.kind is (LessAnd | GreatAnd)
    // Zsh では、`>{a}>f` の `{a}` はファイル名。
    IoVariable => self.is_zsh()
    _ => false
  }
  if operator.kind is (LessAnd | GreatAnd) &&
    self.lexer.dialect is (Bash | Bats) &&
    self.char(word_start) == '-' {
    // Bash の `>&-` は 1 つの演算子で、`>&-2>f` の `2` は次のリダイレクトの記述子になる。
    let target = self.checkpoint()
    self.push(Literal, word_start + 1)
    ignore(self.wrap(target, Word))
  } else if !self.word(if is_adjacent { WordPart } else { Word }) {
    self.expected("a word after the redirection operator")
  } else if operator.kind is (DLess | DLessDash) {
    let (delimiter, quoted) = unquote(
      { ..self.lexer, limit: self.offset, },
      word_start,
    )
    self.pending.push({
      redirect: start,
      delimiter,
      quoted,
      strip_tabs: operator.kind is DLessDash,
    })
  } else if operator.kind is TLess {
    self.extension("`<<<`", start)
  } else if is_adjacent {
    // POSIX の文法では、`<` か `>` の直前の数字は常に次のリダイレクトの記述子になる。
    self.extension("a redirection right after a duplicated descriptor", start)
  }
  ignore(self.wrap(checkpoint, Redirect))
  true
}

///|
fn is_redirect(kind : @syntax.TokenKind) -> Bool {
  kind
  is (Less
  | Great
  | DLess
  | DLessDash
  | TLess
  | LessAnd
  | LessGreat
  | DGreat
  | GreatAnd
  | GreatPipe
  | AndGreat
  | AndDGreat)
}
