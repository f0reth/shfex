///|
/// 単語、展開、代入。

///|
fn is_word_part(kind : @syntax.TokenKind) -> Bool {
  kind
  is (Literal
  | Escape
  | SingleQuoted
  | AnsiQuoted
  | Unterminated
  | DoubleQuote
  | LocaleQuote
  | Variable
  | Backtick
  | ParameterOpen
  | CommandOpen
  | BraceCommandOpen
  | ArithmeticOpen
  | LegacyArithmeticOpen
  | ProcessOpen
  | ExtglobOpen)
}

///|
/// 何も読まなければ false。`mode` は単語の先頭の字句モード。
fn Parser::word(self : Parser, mode : @lexer.Mode) -> Bool {
  let token = self.peek(mode)
  guard is_word_part(token.kind) else { return false }
  let checkpoint = self.checkpoint()
  if self.is_zsh() {
    self.zsh_word(token, checkpoint)
  } else {
    self.part(token)
    self.word_rest(checkpoint)
  }
  true
}

///|
/// 単語の 2 つ目以降の部品を読み、`checkpoint` 以降をまとめる。`is_value` なら代入の値。
fn Parser::word_rest(
  self : Parser,
  checkpoint : Int32,
  is_value~ : Bool = false,
) -> Unit {
  while true {
    let token = self.peek(WordPart)
    if is_value && self.is_zsh() && token.kind is ExtglobOpen {
      self.value_glob(token)
    } else if is_word_part(token.kind) {
      self.part(token)
    } else if token.kind is LineContinuation {
      // 行継続の後に単語の続きがなければ、次の単語の前の空白として扱う。
      let next = self.after_continuations(token, WordPart)
      guard is_word_part(next.kind) else { break }
      while self.offset < next.start {
        self.bump(self.peek(WordPart))
      }
    } else {
      break
    }
  }
  ignore(self.wrap(checkpoint, Word))
}

///|
/// 単語、引用文字列、算術式などに共通する 1 つの部品。
fn Parser::part(self : Parser, token : @syntax.Token) -> Unit {
  match token.kind {
    Unterminated => {
      self.bump(token)
      self.unclosed("`'`", self.last_token())
    }
    DoubleQuote | LocaleQuote => self.double_quoted(token)
    Backtick => self.backtick(token)
    Variable if self.is_zsh() => {
      self.bump(token)
      if self.char(self.offset) == '[' && self.is_subscript() {
        self.subscript()
      }
    }
    ArithmeticOpen =>
      if !self.arithmetic(token.end - token.start) {
        // `$((a); (b))` のように、サブシェルで始まるコマンド置換。
        self.substitution(CommandOpen, token.end - 1)
      }
    ParameterOpen
    | CommandOpen
    | BraceCommandOpen
    | LegacyArithmeticOpen
    | ProcessOpen
    | ExtglobOpen => {
      guard self.enter() else { return }
      match token.kind {
        ParameterOpen =>
          if self.is_zsh() {
            self.zsh_parameter(token)
          } else {
            self.parameter(token)
          }
        LegacyArithmeticOpen => self.legacy_arithmetic(token)
        ExtglobOpen => self.extended_glob(token)
        _ => self.substitution(token.kind, token.end)
      }
      self.leave()
    }
    _ => self.bump(token)
  }
}

///|
fn Parser::double_quoted(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  self.bump(token)
  let opener = self.last_token()
  let quoted = self.quoted
  self.quoted = true
  while true {
    let token = self.peek(DoubleQuote)
    match token.kind {
      Eof => {
        self.unclosed("`\"`", opener)
        break
      }
      DoubleQuote => {
        self.bump(token)
        break
      }
      _ => self.part(token)
    }
  }
  self.quoted = quoted
  ignore(self.wrap(checkpoint, DoubleQuoted))
}

///|
/// `$(...)`、`<(...)`、`${ ...; }`。
fn Parser::substitution(
  self : Parser,
  open : @syntax.TokenKind,
  end : Int32,
) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  self.push(open, end)
  let opener = self.last_token()
  let { pending_start, quoted, in_heredoc, substituted, braced, .. } = self
  self.pending_start = self.pending.length()
  self.quoted = false
  self.in_heredoc = false
  self.substituted = true
  self.braced = braced || open is BraceCommandOpen
  let kind : @syntax.NodeKind = if open is BraceCommandOpen {
    if self.char(self.offset) == '|' {
      // `${| cmd; }` の `|` は、展開の種類を示す。
      self.push(ParameterOperator, self.offset + 1)
    }
    ignore(self.list(RBRACE))
    self.close(RBRACE, "`}`", opener)
    self.extension("`${ cmd; }`", start)
    BraceCommandSubstitution
  } else {
    ignore(self.list(RPAREN))
    self.close_paren(opener)
    if open is ProcessOpen {
      self.extension("process substitution", start)
      ProcessSubstitution
    } else {
      CommandSubstitution
    }
  }
  // 閉じ括弧までに改行がなければ、heredoc の本文は外側の改行の後にある。
  self.pending_start = pending_start
  self.quoted = quoted
  self.in_heredoc = in_heredoc
  self.substituted = substituted
  self.braced = braced
  ignore(self.wrap(checkpoint, kind))
}

///|
/// `` `...` ``。閉じる `` ` `` を先に決め、エスケープを外した内側を別の Parser で解析する。
fn Parser::backtick(self : Parser, token : @syntax.Token) -> Unit {
  guard self.enter() else { return }
  let checkpoint = self.checkpoint()
  self.bump(token)
  let opener = self.last_token()
  let mut close = self.offset
  let mut escaped = false
  while !(self.char(close) is ('`' | -1)) {
    if self.char(close) == '\\' && close + 1 < self.lexer.limit {
      escaped = escaped || self.is_backtick_escape(close)
      close += 1
    }
    close += 1
  }
  let inner = if escaped {
    self.unescaped_backtick(close)
  } else {
    Parser::new(
      { ..self.lexer, limit: close, },
      self.origin,
      self.shared,
      self.offset,
    )
  }
  let truncated = self.shared.truncated
  ignore(inner.list(0))
  inner.flush()
  self.shared.truncated = truncated
  self.offset = close
  if self.char(close) == '`' {
    self.push(Backtick, close + 1)
  } else {
    self.unclosed("`` ` ``", opener)
  }
  ignore(self.wrap(checkpoint, BacktickSubstitution))
  self.leave()
}

///|
/// `offset` の `\` は、バッククォートの内側を解析する前に取り除かれる。
fn Parser::is_backtick_escape(self : Parser, offset : Int32) -> Bool {
  match self.char(offset + 1) {
    '$' | '`' | '\\' => true
    '"' => self.quoted
    _ => false
  }
}

///|
/// 現在位置から `close` までのエスケープを外した文字列の Parser。
fn Parser::unescaped_backtick(self : Parser, close : Int32) -> Parser {
  let text = StringBuilder()
  let origin = []
  let mut offset = self.offset
  // エスケープ以外の部分はまとめて写す。
  let mut copied = offset
  while offset < close {
    origin.push(self.at(offset))
    if self.char(offset) == '\\' && self.is_backtick_escape(offset) {
      text.write_view(self.lexer.text[copied:offset])
      copied = offset + 1
      offset += 2
    } else {
      offset += 1
    }
  }
  text.write_view(self.lexer.text[copied:close])
  origin.push(self.at(close))
  let text = text.to_string()
  Parser::new(
    { ..self.lexer, text, limit: text.length(), },
    Some(origin),
    self.shared,
    0,
  )
}

///|
/// `((...))` と `$((...))`。`open` は開始トークンの長さ。対応する `))` で閉じなければ、
/// 開始位置まで戻して false を返す。
fn Parser::arithmetic(self : Parser, open : Int32) -> Bool {
  let shared = self.shared
  let start = self.offset
  let key = (self.at(start), self.at(self.lexer.limit))
  let decision = shared.arithmetic.get(key)
  if decision is Some(false) || shared.retry_budget < 0 {
    return false
  }
  let is_final = decision is Some(true) || shared.attempts >= MAX_ATTEMPTS
  guard self.enter() else { return true }
  let checkpoint = self.checkpoint()
  let errors = shared.errors.length()
  let extensions = shared.extensions.length()
  let truncated = shared.truncated
  let pending = self.pending.length()
  if !is_final {
    shared.attempts += 1
  }
  self.push(ArithmeticOpen, start + open)
  let opener = self.last_token()
  let is_closed = self.arithmetic_rest()
  if !is_final {
    shared.attempts -= 1
  }
  self.leave()
  let result = is_closed || is_final
  shared.arithmetic[key] = result
  if result {
    if !is_closed {
      self.unclosed("`))`", opener)
    }
    // `$((` では、間に行継続があれば 3 より長くなる。
    if open > 2 {
      ignore(self.wrap(checkpoint, ArithmeticExpansion))
    }
  } else {
    shared.retry_budget -= self.offset - start
    shared.elements.truncate(checkpoint)
    shared.errors.truncate(errors)
    shared.extensions.truncate(extensions)
    shared.truncated = truncated
    self.trivia.clear()
    self.pending.truncate(pending)
    self.offset = start
  }
  result
}

///|
/// 算術式の開始トークンより後ろ。`))` で閉じれば true。
fn Parser::arithmetic_rest(self : Parser) -> Bool {
  let mut parens = 0
  while true {
    let token = self.peek(Arithmetic)
    match token.kind {
      Eof => return false
      LParen => {
        parens += 1
        self.bump(token)
      }
      RParen if parens > 0 => {
        parens -= 1
        self.bump(token)
      }
      RParen => {
        guard self.char(token.end) == ')' else { return false }
        self.push(ArithmeticClose, token.end + 1)
        return true
      }
      _ => self.part(token)
    }
  }
  false
}

///|
/// `[` から対応する `]` までの、算術式または連想配列のキー。
fn Parser::brackets(self : Parser, opener : @syntax.Token) -> Unit {
  let mut depth = 1
  while depth > 0 {
    let token = self.peek(Arithmetic)
    match token.kind {
      Eof => {
        self.unclosed("`]`", opener)
        return
      }
      LBracket => {
        depth += 1
        self.bump(token)
      }
      RBracket => {
        depth -= 1
        self.bump(token)
      }
      _ => self.part(token)
    }
  }
}

///|
/// Bash の古い算術展開 `$[...]`。
fn Parser::legacy_arithmetic(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  self.bump(token)
  self.brackets(self.last_token())
  ignore(self.wrap(checkpoint, ArithmeticExpansion))
}

///|
fn Parser::subscript(self : Parser) -> Unit {
  guard self.enter() else { return }
  let checkpoint = self.checkpoint()
  self.push(LBracket, self.offset + 1)
  self.brackets(self.last_token())
  ignore(self.wrap(checkpoint, Subscript))
  self.leave()
}

///|
/// 括弧の内側は構文木に分けず、引用と展開だけを区別する。
fn Parser::extended_glob(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  self.bump(token)
  self.group(self.last_token())
  self.extension("extended glob", start)
  ignore(self.wrap(checkpoint, ExtendedGlob))
}

///|
/// Zsh の代入の値にある括弧。値は glob として展開されないため、閉じない `(` も通常の文字になる。
fn Parser::value_glob(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  self.bump(token)
  let mut depth = 1
  while depth > 0 {
    let token = self.peek(ValueGroup)
    match token.kind {
      LParen => {
        depth += 1
        self.push(Literal, token.end)
      }
      RParen => {
        depth -= 1
        self.push(if depth == 0 { RParen } else { Literal }, token.end)
      }
      kind if is_word_part(kind) || kind is LineContinuation => self.part(token)
      _ => break
    }
  }
  ignore(self.wrap(checkpoint, ExtendedGlob))
}

///|
/// 開始済みの括弧に対応する `)` まで。括弧はパターンの一部なので Literal とする。
fn Parser::group(self : Parser, opener : @syntax.Token) -> Unit {
  let mut depth = 1
  while depth > 0 {
    let token = self.peek(Group)
    match token.kind {
      Eof => {
        self.unclosed("`)`", opener)
        return
      }
      LParen => {
        depth += 1
        self.push(Literal, token.end)
      }
      RParen => {
        depth -= 1
        self.push(if depth == 0 { RParen } else { Literal }, token.end)
      }
      _ => self.part(token)
    }
  }
}

///|
/// `${...}`。名前や演算子として読めない内容は、シェルと同じく構文エラーにはせず
/// （実行時に bad substitution になる）、残りを単語として保持する。
fn Parser::parameter(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  self.bump(token)
  let opener = self.last_token()
  self.consume_continuations(self.lexer.continuations_end(self.offset))
  let mut extended = false
  let mut indirect = false
  // `#` か `!` の後の名前の始まり。
  let next = self.lexer.continuations_end(self.offset + 1)
  if self.char(self.offset) == '#' {
    let name = self.lexer.parameter_name_end(next)
    if name > next &&
      self.char(self.lexer.continuations_end(name)) is ('}' | '[') {
      self.push(ParameterOperator, self.offset + 1)
      self.consume_continuations(next)
    }
  } else if self.char(self.offset) == '!' {
    if self.char(next) is ('0'..<='9') || self.lexer.name_end(next) > next {
      self.push(ParameterOperator, self.offset + 1)
      self.consume_continuations(next)
      extended = true
      indirect = true
    }
  }
  let name = self.lexer.parameter_name_end(self.offset)
  let quoted = self.quoted
  let mut literal_quotes = false
  let mut expanded_quotes = false
  let mut literal_process = false
  if name > self.offset {
    self.push(Name, name)
    self.consume_continuations(self.lexer.continuations_end(name))
    if self.char(self.offset) == '[' {
      self.subscript()
      self.consume_continuations(self.lexer.continuations_end(self.offset))
      extended = true
    }
    let end = self.lexer.parameter_operator_end(self.offset)
    let operator = @syntax.without_continuations(
      self.lexer.text[self.offset:end],
    )
    let is_standard = operator
      is (":-"
      | "-"
      | ":="
      | "="
      | ":?"
      | "?"
      | ":+"
      | "+"
      | "%"
      | "%%"
      | "#"
      | "##")
    if end > self.offset && (indirect || operator != "*") {
      // 引用符の内側の代替値では、`<(` は通常の文字になる。`:?` と `?` では実行される。
      let is_value = operator is (":-" | "-" | ":=" | "=" | ":+" | "+")
      if self.is_posix() {
        literal_quotes = quoted && (is_value || operator is (":?" | "?"))
      } else {
        // Bash では、パターンや `:?` の単語の中は、引用符の外と同じになる。
        self.quoted = quoted && (is_value || operator == ":")
        expanded_quotes = quoted && is_value
      }
      // `${a:1<(2)}` の `<` は、算術式の比較になる。
      literal_process = (quoted && is_value) || operator == ":"
      extended = extended || !is_standard
      self.push(ParameterOperator, end)
    }
  }
  let mode : @lexer.Mode = if literal_quotes {
    QuotedParameter
  } else {
    Parameter
  }
  if !(self.peek(mode).kind is (RBrace | Eof)) {
    let checkpoint = self.checkpoint()
    if expanded_quotes {
      self.quoted_value()
    } else {
      while !(self.peek(mode).kind is (RBrace | Eof)) {
        let token = self.peek(mode)
        if token.kind is ProcessOpen && literal_process {
          self.push(Literal, token.end)
        } else {
          self.part(token)
        }
      }
    }
    ignore(self.wrap(checkpoint, Word))
  }
  self.quoted = quoted
  if self.peek(mode).kind is RBrace {
    self.bump(self.peek(mode))
    if extended {
      self.extension("this parameter expansion", start)
    }
  } else {
    self.unclosed("`}`", opener)
  }
  ignore(self.wrap(checkpoint, ParameterExpansion))
}

///|
/// 二重引用符または heredoc の内側にある、Bash の代替値。`}` の手前まで読む。
///
/// `'...'` と `$'...'` の内側の `}` は `${...}` を閉じないが、内側は展開される。`'...'` の `'` は
/// 文字として残り、`$'...'` は、エスケープを復元した内容を二重引用符で囲んだものと同じになる。
fn Parser::quoted_value(self : Parser) -> Unit {
  let checkpoint = self.checkpoint()
  let start = self.offset
  let quotes = []
  let mut is_spanning = false
  while !(self.peek(Parameter).kind is (RBrace | Eof)) {
    let token = self.peek(Parameter)
    if self.is_literal_open(token) {
      self.push(Literal, token.start + 1)
    } else if token.kind is (SingleQuoted | AnsiQuoted) {
      quotes.push(token)
      if !self.expanded_quotes(token) {
        is_spanning = is_spanning || token.kind is SingleQuoted
        self.bump(token)
      }
    } else {
      self.part(token)
    }
  }
  if is_spanning && self.peek(Parameter).kind is RBrace {
    self.spanning_quotes(checkpoint, start, quotes)
  }
}

///|
/// `<(` と、heredoc の本文での `$'...'` の `$` は、代替値では通常の文字になる。
fn Parser::is_literal_open(self : Parser, token : @syntax.Token) -> Bool {
  match token.kind {
    ProcessOpen => true
    AnsiQuoted | Unterminated =>
      self.in_heredoc && self.char(token.start) == '$'
    _ => false
  }
}

///|
/// 代替値の `'...'` か `$'...'` の内側を展開として読む。展開が内側だけでは閉じない場合と、
/// `$'...'` を展開として読めない場合は、何も読まずに false を返す。
fn Parser::expanded_quotes(self : Parser, token : @syntax.Token) -> Bool {
  let { elements, errors, .. } = self.shared
  let checkpoint = self.checkpoint()
  let error_count = errors.length()
  let is_expanded = if token.kind is AnsiQuoted {
    self.expanded_ansi(token)
  } else {
    self.push(Literal, token.start + 1)
    self.expanded_text(token.end - 1)
    self.push(Literal, token.end)
    true
  }
  if is_expanded && errors.length() == error_count {
    return true
  }
  elements.truncate(checkpoint)
  errors.truncate(error_count)
  self.offset = token.start
  false
}

///|
/// `'$(echo 'a')'` のように、展開が `'...'` の終わりをまたぐ代替値を読み直す。`start` は代替値の
/// 始まりで、現在位置がその終わり。`quotes` は、代替値の直下にある `'...'` と `$'...'`。
///
/// `'$('` のように、読み直しても閉じない展開は、`bash -n` では構文エラーにならないため、
/// 元の結果のまま残す。
fn Parser::spanning_quotes(
  self : Parser,
  checkpoint : Int32,
  start : Int32,
  quotes : Array[@syntax.Token],
) -> Unit {
  let shared = self.shared
  let end = self.offset
  guard shared.retry_budget >= 0 else { return }
  shared.retry_budget -= end - start
  let { elements, errors, truncated, .. } = shared
  let error_count = errors.length()
  let original = elements[checkpoint:].to_owned()
  elements.truncate(checkpoint)
  let inner = Parser::new(
    { ..self.lexer, limit: end, },
    self.origin,
    shared,
    start,
  )
  inner.quoted = true
  let is_closed = inner.spanning_rest(quotes, self.in_heredoc, self.braced)
  shared.truncated = truncated
  if !is_closed || errors.length() > error_count {
    elements.truncate(checkpoint)
    elements.append(original)
    errors.truncate(error_count)
  }
}

///|
/// 範囲の終わりまで読む。展開の終わりが `quotes` の区切りと合わなければ、false を返す。
fn Parser::spanning_rest(
  self : Parser,
  quotes : Array[@syntax.Token],
  in_heredoc : Bool,
  braced : Bool,
) -> Bool {
  let mut index = 0
  while self.offset < self.lexer.limit {
    while index < quotes.length() && quotes[index].end <= self.offset {
      index += 1
    }
    let is_quoted = index < quotes.length() &&
      quotes[index].start <= self.offset
    let is_ansi = is_quoted && quotes[index].kind is AnsiQuoted
    // `'...'` の内側は、heredoc の本文と同じ方法で読む。
    self.in_heredoc = in_heredoc || (is_quoted && !is_ansi)
    self.braced = braced && !is_quoted
    if is_ansi {
      let token = quotes[index]
      guard token.start == self.offset else { return false }
      if !self.expanded_quotes(token) {
        self.bump(token)
      }
    } else if is_quoted {
      let token = self.peek(Heredoc)
      if token.kind is Literal {
        self.push(Literal, token.end.min(quotes[index].end))
      } else {
        self.part(token)
      }
    } else {
      let token = self.peek(Parameter)
      if self.is_literal_open(token) {
        self.push(Literal, token.start + 1)
      } else if token.kind
        is (SingleQuoted | AnsiQuoted | Unterminated | RBrace) {
        return false
      } else {
        self.part(token)
      }
    }
  }
  true
}

///|
/// 展開を含む `$'...'` を、二重引用符の文字列として読む。展開がなければ false を返す。
fn Parser::expanded_ansi(self : Parser, token : @syntax.Token) -> Bool {
  guard self.unescaped_ansi(token.start + 2, token.end - 1) is Some(inner) else {
    return false
  }
  let checkpoint = self.checkpoint()
  self.push(DoubleQuote, token.start + 2)
  inner.expanded_rest()
  self.offset = token.end - 1
  self.push(DoubleQuote, token.end)
  let node = self.wrap(checkpoint, DoubleQuoted)
  node.children.any(child => child is (Node(_) | Token({ kind: Variable, .. })))
}

///|
/// `$'...'` の内側のエスケープを復元した文字列の Parser。`\x24` のように、元の表記から
/// 文字がわからないものを含む場合と、NUL で途切れる場合は None。
fn Parser::unescaped_ansi(self : Parser, start : Int32, end : Int32) -> Parser? {
  let source = self.lexer.text[:end]
  let text = StringBuilder()
  let origin = []
  let mut offset = start
  while offset < end {
    origin.push(self.at(offset))
    if self.char(offset) == '\\' &&
      ansi_escape(source, offset + 1) is Some((value, next)) {
      let is_same = value == self.char(offset + 1)
      guard value != 0 && (is_same || !(value is (' '..<='~'))) else {
        return None
      }
      // ASCII 以外の文字は、構文に影響しない。
      text.write_char(
        if value is (1..<=0x7F) {
          value.unsafe_to_char()
        } else {
          '\u{FFFD}'
        },
      )
      offset = next
    } else {
      text.write_view(source[offset:offset + 1])
      offset += 1
    }
  }
  origin.push(self.at(end))
  let text = text.to_string()
  Some(
    Parser::new(
      { ..self.lexer, text, limit: text.length(), },
      Some(origin),
      self.shared,
      0,
    ),
  )
}

///|
/// 代入、または代入と同じ形で始まる単語。どちらでもなければ何も読まずに false を返す。
fn Parser::assignment(self : Parser) -> Bool {
  let name = self.lexer.assignment_name_end(self.offset)
  guard name > self.offset && self.peek(Word).kind is Literal else {
    return false
  }
  let mut op = self.lexer.continuations_end(name)
  let is_subscript = self.is_assignment_subscript(op)
  let mut end = self.assignment_operator_end(op)
  guard is_subscript || end > op else { return false }
  let checkpoint = self.checkpoint()
  let start = self.at(self.offset)
  self.push(Name, name)
  self.consume_continuations(op)
  if is_subscript {
    self.subscript()
    op = self.lexer.continuations_end(self.offset)
    end = self.assignment_operator_end(op)
    if end == op {
      // `a[0]` のような glob を含む通常の単語。
      self.rename_to_literal(checkpoint)
      self.word_rest(checkpoint)
      return true
    }
    self.consume_continuations(op)
  }
  let mut extended = is_subscript || self.char(op) == '+'
  self.push(AssignmentOperator, end)
  // Zsh では、行継続の後の `(` は配列ではなく glob の括弧になる。
  let value_start = if self.is_zsh() {
    self.offset
  } else {
    self.lexer.continuations_end(self.offset)
  }
  if self.char(value_start) == '(' {
    self.consume_continuations(value_start)
    self.array()
    extended = true
  } else {
    self.assignment_value()
  }
  if extended {
    self.extension("this assignment", start)
  }
  ignore(self.wrap(checkpoint, Assignment))
  true
}

///|
fn Parser::rename_to_literal(self : Parser, index : Int32) -> Unit {
  guard self.shared.elements[index] is Token(token) else { return }
  self.shared.elements[index] = Token({ ..token, kind: Literal, })
}

///|
fn Parser::consume_continuations(self : Parser, end : Int32) -> Unit {
  while self.offset < end {
    self.bump(self.peek(WordPart))
  }
}

///|
/// `=` または `+=` の終わり。なければ `offset`。
fn Parser::assignment_operator_end(self : Parser, offset : Int32) -> Int32 {
  match self.char(offset) {
    '=' => offset + 1
    '+' => {
      let equal = self.lexer.continuations_end(offset + 1)
      if self.char(equal) == '=' {
        equal + 1
      } else {
        offset
      }
    }
    _ => offset
  }
}

///|
/// 代入の対象に続く `[` が添字の始まり。
fn Parser::is_assignment_subscript(self : Parser, offset : Int32) -> Bool {
  guard self.char(offset) == '[' else { return false }
  match self.lexer.dialect {
    // `a[` も通常の単語なので、`]` の直後に `=` か `+=` が続く場合だけ添字とみなす。
    Posix => {
      guard self.subscript_end(offset) is Some(end) else { return false }
      let op = self.lexer.continuations_end(end)
      self.assignment_operator_end(op) > op
    }
    // `a[b() { ... }` のように、閉じない `[` は通常の文字になる。
    Zsh => self.subscript_end(offset) is Some(_)
    _ => true
  }
}

///|
/// `[` に対応する `]` の直後。引用符、括弧、`${...}` の外では、改行、`;`、コメントを越えて探さない。
fn Parser::subscript_end(self : Parser, offset : Int32) -> Int32? {
  // 不正な入力で同じ範囲を繰り返し調べないよう、算術式の読み直しと同じ上限を使う。
  guard self.shared.retry_budget >= 0 else { return None }
  let mut end = offset
  let mut brackets = 0
  // 開いている `(` と `${` を閉じる文字。
  let closers : Array[Int32] = []
  let mut quote = -1
  let close = while true {
    let char = self.char(end)
    match char {
      -1 => break None
      '\\' if quote != '\'' => end += 1
      _ if quote == char => quote = -1
      _ if quote != -1 => ()
      '\'' | '"' | '`' => quote = char
      '$' if self.char(end + 1) == '{' => {
        closers.push('}')
        end += 1
      }
      // `${a//(/}` の `(` は通常の文字だが、`${a:-$(b)}` の `$(` は括弧を開く。
      '(' if closers.last() != Some('}') || self.char(end - 1) == '$' =>
        closers.push(')')
      _ if closers.last() == Some(char) => ignore(closers.pop())
      _ if !closers.is_empty() => ()
      '\n' | ';' => break None
      ' ' | '\t' if self.char(end + 1) == '#' => break None
      '[' => brackets += 1
      ']' => {
        brackets -= 1
        if brackets == 0 {
          break Some(end + 1)
        }
      }
      _ => ()
    }
    end += 1
  } nobreak {
    None
  }
  self.shared.retry_budget -= end - offset
  close
}

///|
/// 配列の値 `(...)`。
fn Parser::array(self : Parser) -> Unit {
  let checkpoint = self.checkpoint()
  self.push(LParen, self.offset + 1)
  let opener = self.last_token()
  while true {
    self.skip_newlines()
    let token = self.peek(Word)
    if token.kind is RParen {
      self.bump(token)
      break
    } else if token.kind is Eof {
      self.unclosed("`)`", opener)
      break
    } else if self.char(self.offset) == '[' {
      self.array_element()
    } else if !self.word(Word) {
      self.unexpected()
      self.bump_error(Word)
    }
  }
  ignore(self.wrap(checkpoint, ArrayLiteral))
}

///|
/// `[key]=value`、または `[a-z]*` のような単語。
fn Parser::array_element(self : Parser) -> Unit {
  let checkpoint = self.checkpoint()
  self.subscript()
  let op = self.lexer.continuations_end(self.offset)
  let end = self.assignment_operator_end(op)
  if end == op {
    self.word_rest(checkpoint)
    return
  }
  self.consume_continuations(op)
  self.push(AssignmentOperator, end)
  self.assignment_value()
  ignore(self.wrap(checkpoint, Assignment))
}

///|
/// 代入の演算子に続く値。演算子の直後の行継続の後に続く単語も含む。
fn Parser::assignment_value(self : Parser) -> Unit {
  let next = self.after_continuations(self.peek(WordPart), WordPart)
  if self.is_zsh() &&
    self.char(self.offset) == '=' &&
    self.char(self.offset + 1) == '(' {
    let checkpoint = self.checkpoint()
    self.part({ kind: ProcessOpen, start: self.offset, end: self.offset + 2, })
    self.word_rest(checkpoint, is_value=true)
  } else if is_word_part(next.kind) {
    let checkpoint = self.checkpoint()
    self.consume_continuations(next.start)
    self.word_rest(checkpoint, is_value=true)
  }
}
