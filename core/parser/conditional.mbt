///|
/// `[[ ... ]]`。

///|
fn Parser::conditional(self : Parser) -> Unit {
  let opener = self.bump_keyword()
  self.conditional_or()
  self.skip_blanks()
  if !self.at_conditional_end() {
    self.unclosed("`]]`", opener)
    while !self.at_conditional_end() &&
          !(self.peek(Conditional).kind is (Eof | Newline)) {
      self.bump_error(Conditional)
      self.skip_blanks()
    }
  }
  if self.at_conditional_end() {
    self.push(Keyword, self.peek(Conditional).end)
  }
}

///|
fn Parser::at_conditional_end(self : Parser) -> Bool {
  self.keyword(Conditional) is Some(DoubleRBracket)
}

///|
fn Parser::conditional_or(self : Parser) -> Unit {
  self.skip_newlines()
  let checkpoint = self.checkpoint()
  self.conditional_and()
  if self.peek(Conditional).kind is PipePipe {
    while self.peek(Conditional).kind is PipePipe {
      self.bump(self.peek(Conditional))
      self.skip_newlines()
      self.conditional_and()
    }
    ignore(self.wrap(checkpoint, ConditionalOr))
  }
}

///|
fn Parser::conditional_and(self : Parser) -> Unit {
  let checkpoint = self.checkpoint()
  self.conditional_primary()
  if self.peek(Conditional).kind is AndAnd {
    while self.peek(Conditional).kind is AndAnd {
      self.bump(self.peek(Conditional))
      self.skip_newlines()
      self.conditional_primary()
    }
    ignore(self.wrap(checkpoint, ConditionalAnd))
  }
}

///|
fn Parser::conditional_primary(self : Parser) -> Unit {
  guard self.enter() else { return }
  let checkpoint = self.checkpoint()
  let token = self.peek(Conditional)
  if self.keyword(Conditional) is Some(Bang) {
    self.push(Keyword, token.end)
    self.skip_newlines()
    self.conditional_primary()
    ignore(self.wrap(checkpoint, ConditionalNot))
  } else if token.kind is LParen {
    self.bump(token)
    let opener = self.last_token()
    self.conditional_or()
    self.skip_blanks()
    self.close_paren(opener)
    ignore(self.wrap(checkpoint, ConditionalGroup))
    self.skip_newlines()
  } else if self.is_zsh() && self.zsh_condition() {
    ignore(self.wrap(checkpoint, ConditionalUnary))
    self.skip_newlines()
  } else if self.literal_word(Conditional) is Some(word) &&
    !self.is_zsh() &&
    is_unary_operator(word) {
    self.push(ConditionalOperator, token.end)
    self.skip_blanks()
    self.conditional_word(Word)
    ignore(self.wrap(checkpoint, ConditionalUnary))
    self.skip_newlines()
  } else {
    self.conditional_word(Conditional)
    self.skip_blanks()
    self.conditional_binary(checkpoint)
  }
  self.leave()
}

///|
/// 左辺を読んだ後の演算子と右辺。演算子がなければ何もしない。
fn Parser::conditional_binary(self : Parser, checkpoint : Int32) -> Unit {
  let token = self.peek(Conditional)
  let is_operator = token.kind is (Less | Great) ||
    (
      self.literal_word(Conditional) is Some(word) &&
      (
        is_binary_operator(word) ||
        (self.is_zsh_operator(word) && !(word is ("-a" | "-o")))
      )
    )
  guard is_operator else { return }
  let is_regex = self.lexer.text[token.start:token.end] == "=~"
  self.push(ConditionalOperator, token.end)
  self.skip_blanks()
  // Zsh では、右辺も通常の単語と同じく区切る。
  if is_regex && !self.is_zsh() && !self.at_conditional_end() {
    self.regex()
  } else {
    self.conditional_word(Word)
  }
  ignore(self.wrap(checkpoint, ConditionalBinary))
  self.skip_newlines()
}

///|
/// 演算子の後では、`!(` は否定ではなく extglob になる。
fn Parser::conditional_word(self : Parser, mode : @lexer.Mode) -> Unit {
  if self.is_zsh() {
    self.skip_newlines()
  }
  if self.at_conditional_end() || !self.word(mode) {
    self.expected("an operand")
  }
  if self.is_zsh() {
    self.skip_newlines()
  }
}

///|
/// `=~` の右辺。括弧の内側では空白や演算子も単語の一部になる。
fn Parser::regex(self : Parser) -> Unit {
  let checkpoint = self.checkpoint()
  let mut empty = true
  // 閉じていない `(` のトークン。
  let parens = []
  while true {
    let mode : @lexer.Mode = if parens.is_empty() { Regex } else { Group }
    let token = self.peek(mode)
    match token.kind {
      LParen => {
        self.push(Literal, token.end)
        parens.push(self.last_token())
      }
      RParen if !parens.is_empty() => {
        self.push(Literal, token.end)
        ignore(parens.pop())
      }
      LineContinuation => {
        // 括弧の外では、続きがなければ単語の後の空白として扱う。
        let next = self.after_continuations(token, mode)
        guard !parens.is_empty() ||
          next.kind is LParen ||
          is_word_part(next.kind) else {
          break
        }
        while self.offset < next.start {
          self.bump(self.peek(mode))
        }
      }
      kind => {
        guard is_word_part(kind) else { break }
        self.part(token)
      }
    }
    empty = false
  }
  if parens.last() is Some(paren) {
    self.unclosed("`)`", paren)
  }
  if empty {
    self.expected("a regular expression")
  } else {
    ignore(self.wrap(checkpoint, Word))
  }
}

///|
fn is_unary_operator(word : StringView) -> Bool {
  word.length() == 2 &&
  word[0] == '-' &&
  "abcdefghknoprstuvwxzGLNORS".contains_code_unit(word[1])
}

///|
fn is_binary_operator(word : StringView) -> Bool {
  word
  is ("="
  | "=="
  | "!="
  | "=~"
  | "-eq"
  | "-ne"
  | "-lt"
  | "-le"
  | "-gt"
  | "-ge"
  | "-nt"
  | "-ot"
  | "-ef")
}
