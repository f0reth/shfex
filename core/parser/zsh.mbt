///|
/// Bash と規則が異なる Zsh の構文。

///|
/// 改行と、Zsh では `;`。
fn Parser::skip_separators(self : Parser) -> Unit {
  self.skip_newlines()
  while self.is_zsh() && self.peek(Command).kind is Semi {
    self.bump(self.peek(Command))
    self.skip_newlines()
  }
}

///|
/// `if` と `while` の条件。`[[ a ]] { ... }` のように、区切らずに本体が続いてもよい。
fn Parser::condition(self : Parser, stop : Int32) -> Unit {
  if !self.list(stop | ADJACENT) && !(self.peek(Command).kind is Eof) {
    self.expected("a command")
  }
}

///|
fn Parser::brace_body(self : Parser, stop : Int32) -> Unit {
  let checkpoint = self.checkpoint()
  self.brace_group(stop)
  ignore(self.wrap(checkpoint, BraceGroup))
}

///|
/// 予約語にも `{` にも囲まれない、1 つの本体。
fn Parser::short_body(
  self : Parser,
  stop : Int32,
  name : String,
  opener : @syntax.Token,
) -> Unit {
  let checkpoint = self.checkpoint()
  if self.closer() == 0 && self.and_or(stop) {
    ignore(self.wrap(checkpoint, List))
  } else {
    self.unclosed(name, opener)
  }
}

///|
/// ループの本体。`do ... done`、`{ ... }`、1 つのコマンドのいずれか。
fn Parser::zsh_body(
  self : Parser,
  stop : Int32,
  name : String,
  opener : @syntax.Token,
) -> Unit {
  self.skip_blanks()
  if self.closer() == DO {
    self.do_group(stop, opener)
  } else if self.keyword(Command) is Some(LBrace) {
    self.brace_body(stop)
  } else {
    self.short_body(stop, name, opener)
  }
}

///|
fn Parser::zsh_if_clause(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  let branch = stop | ELIF | ELSE | FI
  let mut is_braced = false
  while true {
    self.condition(branch | THEN)
    self.skip_blanks()
    if self.closer() == THEN {
      is_braced = false
      ignore(self.bump_keyword())
      self.block(branch)
    } else if self.keyword(Command) is Some(LBrace) {
      is_braced = true
      self.brace_body(stop)
    } else {
      self.short_body(stop, "`then`", opener)
      return
    }
    self.skip_blanks()
    guard self.closer() == ELIF else { break }
    ignore(self.bump_keyword())
  }
  if self.closer() == ELSE {
    ignore(self.bump_keyword())
    if is_braced {
      self.skip_separators()
      if self.keyword(Command) is Some(LBrace) {
        self.brace_body(stop)
        return
      }
    }
    self.block(stop | FI)
  } else if is_braced {
    return
  }
  self.close(FI, "`fi`", opener)
}

///|
/// 次の単語が、変数名か位置パラメータの番号。
fn Parser::at_target(self : Parser) -> Bool {
  let end = self.lexer.zsh_target_end(self.offset)
  end > self.offset && end == self.peek(Word).end
}

///|
/// `for`、`select`、`foreach` の、変数名から本体まで。
fn Parser::zsh_for_words(
  self : Parser,
  stop : Int32,
  opener : @syntax.Token,
  is_foreach~ : Bool,
) -> Unit {
  self.skip_blanks()
  // `for 1 2 in ...` のように、位置パラメータにも設定できる。
  if !(self.at_target() && self.word(Word)) {
    self.expected("a variable name")
  }
  self.skip_blanks()
  // `for key value in ...` のように、複数の変数を取れる。
  // `3<a` の `3` は、変数名ではなくファイル記述子。
  while self.at_target() &&
        !(self.keyword(Command) is Some(In | Do)) &&
        self.word(Word) {
    self.skip_blanks()
  }
  if self.peek(Command).kind is LParen {
    self.bump(self.peek(Command))
    let paren = self.last_token()
    self.skip_newlines()
    while self.word(Word) {
      self.skip_newlines()
    }
    self.close_paren(paren)
  } else {
    // `;` で区切ると、`in` は続かない。
    self.skip_newlines()
    if self.keyword(Command) is Some(In) {
      ignore(self.bump_keyword())
      self.skip_blanks()
      while self.word(Word) {
        self.skip_blanks()
      }
      if !(self.peek(Command).kind is (Semi | Newline)) {
        self.expected("`;` or a newline")
      }
    }
  }
  self.skip_separators()
  if is_foreach &&
    self.closer() != DO &&
    !(self.keyword(Command) is Some(LBrace)) {
    let checkpoint = self.checkpoint()
    self.block(stop | END)
    self.close(END, "`end`", opener)
    ignore(self.wrap(checkpoint, DoGroup))
  } else {
    self.zsh_body(stop, "`do`", opener)
  }
}

///|
/// `repeat 3 ...`
fn Parser::repeat_clause(self : Parser, stop : Int32) -> Unit {
  let opener = self.bump_keyword()
  self.skip_blanks()
  if !self.word(Word) {
    self.expected("a count")
  }
  self.skip_separators()
  self.zsh_body(stop, "`do`", opener)
}

///|
/// `{ ... }` に続く `always { ... }`。なければ何も読まずに false を返す。
fn Parser::always(self : Parser, checkpoint : Int32, stop : Int32) -> Bool {
  self.skip_blanks()
  guard self.literal_word(Command) is Some("always") else { return false }
  // 直前の空白は、`{ ... }` には含めない。
  ignore(self.wrap(checkpoint, BraceGroup))
  ignore(self.bump_keyword())
  self.skip_newlines()
  if self.keyword(Command) is Some(LBrace) {
    self.brace_body(stop)
  } else {
    self.expected("`{`")
  }
  true
}

///|
/// `function` で始まる定義。名前は 0 個以上で、なければその場で実行する。`checkpoint` 以降には、
/// 前に置いたリダイレクトがある。
fn Parser::zsh_function_keyword(
  self : Parser,
  checkpoint : Int32,
  stop : Int32,
) -> Unit {
  ignore(self.bump_keyword())
  self.skip_blanks()
  while !(self.literal_word(Word) is Some("{")) &&
        !(self.peek(Command).kind is LParen) &&
        self.word(Word) {
    self.skip_blanks()
  }
  self.zsh_function(checkpoint, stop)
}

///|
/// 関数の名前より後ろ。`checkpoint` 以降をまとめる。
fn Parser::zsh_function(
  self : Parser,
  checkpoint : Int32,
  stop : Int32,
) -> Unit {
  let has_name = self.shared.elements[checkpoint:]
    .iter()
    .any(element => element is Node({ kind: Word, .. }))
  if self.at_empty_parens() {
    self.empty_parens()
  }
  self.skip_separators()
  if self.closer() != 0 || !self.command(stop) {
    self.expected("a function body")
  }
  if !has_name {
    // その場で実行する関数の引数。
    self.skip_blanks()
    while self.redirect(Word) || self.word(Word) {
      self.skip_blanks()
    }
  }
  ignore(self.wrap(checkpoint, FunctionDefinition))
}

///|
/// `case` の項目の先頭にある `(`。`(a|b)*)` のように、パターンの一部なら true。
fn Parser::is_pattern_group(self : Parser) -> Bool {
  guard self.shared.retry_budget >= 0 else { return false }
  let mut end = self.offset + 1
  let mut depth = 1
  let mut quote = -1
  // `'...'` の内側では、`\` はエスケープではない。
  let mut has_escapes = true
  while depth > 0 {
    match self.char(end) {
      -1 => break
      '\\' if has_escapes => end += 1
      char if quote == char => {
        quote = -1
        has_escapes = true
      }
      _ if quote != -1 => ()
      '"' => quote = '"'
      '\'' => {
        quote = '\''
        has_escapes = self.char(end - 1) == '$'
      }
      '(' => depth += 1
      ')' => depth -= 1
      _ => ()
    }
    end += 1
  }
  self.shared.retry_budget -= end - self.offset
  let mut next = end
  while self.char(next) is (' ' | '\t') {
    next += 1
  }
  match self.char(next) {
    ')' | '|' => true
    -1 | '\n' | '\r' | ';' | '&' => false
    _ => next == end
  }
}

///|
/// 単語。`{ echo a}` のように、対応する `{` のない末尾の `}` は含めない。
fn Parser::zsh_word(
  self : Parser,
  first : @syntax.Token,
  checkpoint : Int32,
) -> Unit {
  let mut token = first
  let mut depth = 0
  while true {
    if token.kind is Literal {
      let mut is_unbalanced = false
      for i in token.start..<token.end {
        is_unbalanced = false
        match self.char(i) {
          '{' => depth += 1
          '}' if depth > 0 => depth -= 1
          '}' => is_unbalanced = true
          _ => ()
        }
      }
      if is_unbalanced && self.lexer.at_closing_brace(token.end - 1) {
        if token.end - 1 > token.start {
          self.push(Literal, token.end - 1)
        }
        break
      }
    }
    self.part(token)
    let next = self.after_continuations(self.peek(WordPart), WordPart)
    // ブロックを閉じる `}` の前の行継続は、単語に含めない。
    let is_closed = depth == 0 &&
      next.end == next.start + 1 &&
      self.lexer.at_closing_brace(next.start)
    guard is_word_part(next.kind) && !is_closed else { break }
    while self.offset < next.start {
      self.bump(self.peek(WordPart))
    }
    token = next
  }
  ignore(self.wrap(checkpoint, Word))
}

///|
/// `$name` に続く `[` が添字の始まり。対応する `]` がなければ、通常の文字として扱う。
fn Parser::is_subscript(self : Parser) -> Bool {
  let { shared, quoted, .. } = self
  guard shared.retry_budget >= 0 &&
    !(self.char(self.offset - 1) is ('?' | '$' | '!' | '-' | '#')) else {
    return false
  }
  let mut end = self.offset
  let mut brackets = 0
  // `(...)`、`${...}`、`$(...)` の深さ。
  let mut groups = 0
  let mut quote = -1
  let is_closed = while true {
    let char = self.char(end)
    match char {
      -1 | '\n' => break false
      '\\' => end += 1
      _ if quote == char => quote = -1
      _ if quote != -1 => ()
      '"' if quoted && groups == 0 => break false
      '"' | '\'' => quote = char
      '(' | '{' => groups += 1
      ')' | '}' if groups > 0 => groups -= 1
      ')' | '}' if !quoted => break false
      _ if groups > 0 => ()
      ' ' | '\t' | ';' | '&' | '|' | '<' | '>' if !quoted => break false
      '[' => brackets += 1
      ']' => {
        brackets -= 1
        if brackets == 0 {
          break true
        }
      }
      _ => ()
    }
    end += 1
  } nobreak {
    false
  }
  shared.retry_budget -= end - self.offset
  is_closed
}

///|
/// `${(flags)name[...]:operator}`。`${${name}...}` のように、名前の代わりに展開も置ける。
fn Parser::zsh_parameter(self : Parser, token : @syntax.Token) -> Unit {
  let checkpoint = self.checkpoint()
  self.bump(token)
  let opener = self.last_token()
  let flags = self.lexer.parameter_flags_end(self.offset)
  if flags > self.offset {
    self.push(ParameterOperator, flags)
  }
  let prefix = self.lexer.parameter_prefix_end(self.offset)
  if prefix > self.offset {
    self.push(ParameterOperator, prefix)
  }
  let mode : @lexer.Mode = if self.quoted { QuotedParameter } else { Parameter }
  let name = self.lexer.parameter_name_end(self.offset)
  let mut has_target = true
  if self.char(self.offset) == '"' ||
    (self.char(self.offset) == '$' && self.char(self.offset + 1) is ('{' | '(')) {
    self.part(self.peek(mode))
  } else if name > self.offset {
    self.push(Name, name)
  } else {
    has_target = false
  }
  while has_target && self.char(self.offset) == '[' {
    self.subscript()
  }
  let operator = self.lexer.zsh_parameter_operator_end(self.offset)
  if operator > self.offset {
    self.push(ParameterOperator, operator)
  }
  if !(self.peek(mode).kind is (RBrace | Eof)) {
    let checkpoint = self.checkpoint()
    let mut depth = 0
    while true {
      let token = self.peek(mode)
      match token.kind {
        Eof => break
        RBrace => {
          guard depth > 0 else { break }
          depth -= 1
          self.push(Literal, token.end)
        }
        kind => {
          // 引用符の外では、`{` と `}` の対応を取る。
          if kind is Literal && !self.quoted {
            for i in token.start..<token.end {
              if self.char(i) == '{' {
                depth += 1
              }
            }
          }
          self.part(token)
        }
      }
    }
    ignore(self.wrap(checkpoint, Word))
  }
  if self.peek(mode).kind is RBrace {
    self.bump(self.peek(mode))
  } else {
    self.unclosed("`}`", opener)
  }
  ignore(self.wrap(checkpoint, ParameterExpansion))
}

///|
/// `-f file` や `-prefix 1 pattern`。演算子でなければ、何も読まずに false を返す。
fn Parser::zsh_condition(self : Parser) -> Bool {
  guard self.literal_word(Conditional) is Some(word) &&
    self.is_zsh_operator(word) else {
    return false
  }
  let token = self.peek(Conditional)
  let mut next = self.lexer.next(token.end, Conditional)
  while next.kind is (Blank | LineContinuation | Comment | Newline) {
    next = self.lexer.next(next.end, Conditional)
  }
  // `[[ -n ]]` は、文字列の検査になる。
  guard is_word_part(next.kind) && self.lexer.text[next.start:next.end] != "]]" else {
    return false
  }
  // モジュールが加える条件は、複数の引数を取れる。
  let is_module = word.length() > 2
  self.push(ConditionalOperator, token.end)
  self.skip_blanks()
  self.conditional_word(Word)
  self.skip_blanks()
  while is_module && !self.at_conditional_end() && self.word(Word) {
    self.skip_blanks()
  }
  true
}

///|
/// `-n`、`-regex-match` など。
fn Parser::is_zsh_operator(self : Parser, word : StringView) -> Bool {
  self.is_zsh() &&
  word.length() > 1 &&
  word[0] == '-' &&
  word[1:].iter().all(char => char is ('a'..<='z' | 'A'..<='Z' | '-'))
}
