///|
/// Zsh だけの字句。

///|
/// `<1-10>`、`<->` の終わり。
fn Lexer::numeric_glob_end(self : Lexer, offset : Int32) -> Int32? {
  guard self.char(offset) == '<' else { return None }
  let dash = self.digits_end(offset + 1)
  guard self.char(dash) == '-' else { return None }
  let end = self.digits_end(dash + 1)
  if self.char(end) == '>' {
    Some(end + 1)
  } else {
    None
  }
}

///|
/// `$#name`、`$+name`、`$=name`、`$~name`、`$^name`、`$10` の終わり。`offset` は `$` の後の位置。
fn Lexer::zsh_variable_end(self : Lexer, offset : Int32) -> Int32? {
  let mut name = offset
  while self.char(name) is ('#' | '+' | '=' | '~' | '^') {
    name += 1
  }
  match self.char(name) {
    '@' | '*' if name > offset => Some(name + 1)
    '0'..<='9' => Some(self.digits_end(name))
    char if is_name_start(char) => Some(self.name_end(name))
    _ => None
  }
}

///|
/// Bash にない演算子と、その長さ。
fn Lexer::zsh_operator(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32)? {
  let char = i => self.char(offset + i)
  let (kind, length) : (@syntax.TokenKind, Int32) = match (char(0), char(1)) {
    (';', ';') => (SemiSemi, 2)
    (';', '|') => (SemiSemiAnd, 2)
    // `&!` と `&|` は、ジョブの管理から外して実行する。
    ('&', '!' | '|') => (And, 2)
    ('&', '>') => if char(2) == '>' { (AndDGreat, 3) } else { (AndGreat, 2) }
    // `<<(cmd)` と `>>(cmd)` は、`<` か `>` と、プロセス置換になる。
    ('<', '<') if char(2) == '(' => (Less, 1)
    ('>', '>') if char(2) == '(' => (Great, 1)
    ('>', '>') => if char(2) == '&' { (AndDGreat, 3) } else { (DGreat, 2) }
    ('>', '&') => (GreatAnd, 2)
    ('>', '!') => (GreatPipe, 2)
    _ => return None
  }
  // `>>!` や `&>|` は、noclobber を無視して書き込む。
  let is_forced = kind is (AndDGreat | AndGreat | DGreat | GreatAnd) &&
    char(length) is ('!' | '|')
  Some((kind, if is_forced { length + 1 } else { length }))
}

///|
/// Bash と区切りが異なる、引用符のない位置のトークン。
fn Lexer::zsh_unquoted(
  self : Lexer,
  offset : Int32,
  mode : Mode,
) -> (@syntax.TokenKind, Int32)? {
  match self.char(offset) {
    // `=(cmd)` は、出力を書き込んだ一時ファイルの名前になる。
    '=' if !(mode is WordPart) && self.char(offset + 1) == '(' =>
      Some((ProcessOpen, offset + 2))
    '(' if mode is (Word | WordPart) && self.char(offset + 1) != ')' =>
      Some((ExtglobOpen, offset + 1))
    // コマンドの先頭では、`{a}` も `{a}>f` もブロックになる。
    '{' if mode is Command => Some((Literal, offset + 1))
    // 単独の `}` は、引数の位置でもブロックを閉じる。
    // `{ { a }}` の `}}` は 2 つのブロックを閉じる。
    '}' if mode is (Command | Word) &&
      (
        self.at_closing_brace(offset) ||
        (self.char(offset + 1) == '}' && self.at_closing_brace(offset + 1))
      ) => Some((RBrace, offset + 1))
    _ => None
  }
}

///|
/// `{ if a; then b; fi}` のように、予約語にもブロックを閉じる `}` が続くことがある。`start` から
/// `end` までの文字列の末尾が、対応する `{` のない `}` なら、その前の位置。
fn Lexer::before_closing_brace(
  self : Lexer,
  start : Int32,
  end : Int32,
) -> Int32 {
  if end - 1 > start &&
    self.at_closing_brace(end - 1) &&
    !self.text[start:end].contains("{") {
    end - 1
  } else {
    end
  }
}

///|
/// 単語の末尾の `}`。
pub fn Lexer::at_closing_brace(self : Lexer, offset : Int32) -> Bool {
  self.char(offset) == '}' && self.is_word_end(offset + 1)
}

///|
fn Lexer::is_word_end(self : Lexer, offset : Int32) -> Bool {
  let mut offset = offset
  while self.char(offset) == '\\' && self.newline_length(offset + 1) > 0 {
    offset += 1 + self.newline_length(offset + 1)
  }
  self.char(offset)
  is (-1 | ' ' | '\t' | '\n' | ';' | '&' | '|' | '<' | '>' | ')') ||
  self.newline_length(offset) > 0 ||
  // `f()` の `()` は、単語に含まれない。
  (self.char(offset) == '(' && self.char(offset + 1) == ')')
}

///|
/// `${` の直後にある `(flags)` の終わり。なければ `offset`。
pub fn Lexer::parameter_flags_end(self : Lexer, offset : Int32) -> Int32 {
  guard self.char(offset) == '(' else { return offset }
  let mut end = offset + 1
  while true {
    match self.char(end) {
      -1 | '}' | '\n' => return offset
      ')' => return end + 1
      // 区切り文字で囲んだ引数を取る。`l` と `r` では 3 つまで続く。
      'j' | 's' | 'l' | 'r' | 'g' | 'I' | 'Z' | '_' => {
        let open = self.char(end + 1)
        let close : Int32 = match open {
          '(' => ')'
          '[' => ']'
          '{' => '}'
          '<' => '>'
          _ => open
        }
        end += 1
        while !(open is (-1 | ')' | '}')) && self.char(end) == open {
          end += 1
          while self.char(end) != close {
            if self.char(end) == -1 {
              return offset
            }
            end += 1
          }
          end += 1
        }
      }
      _ => end += 1
    }
  }
  offset
}

///|
/// `${` とフラグに続く `#`、`+`、`=`、`~`、`^` の終わり。なければ `offset`。
pub fn Lexer::parameter_prefix_end(self : Lexer, offset : Int32) -> Int32 {
  let mut end = offset
  while self.char(end) is ('#' | '+' | '=' | '~' | '^') {
    end += 1
  }
  // `${#}` や `${+}` では、記号そのものが名前か演算子になる。
  if self.char(end) is ('$' | '"' | '@' | '*' | '?' | '!' | '0'..<='9') ||
    is_name_start(self.char(end)) {
    end
  } else {
    offset
  }
}

///|
/// `${name` に続く Zsh の演算子の終わり。なければ `offset`。
pub fn Lexer::zsh_parameter_operator_end(self : Lexer, offset : Int32) -> Int32 {
  match (self.char(offset), self.char(offset + 1), self.char(offset + 2)) {
    (':', ':', '=') | (':', '^', '^') => offset + 3
    (':', '#' | '|' | '*' | '^', _) => offset + 2
    ('^' | ',' | '@' | '*', _, _) => offset
    _ => self.parameter_operator_end(offset)
  }
}

///|
/// 代入の対象の終わり。`1=a` や `0=a` のように、位置パラメータにも代入できる。
pub fn Lexer::zsh_target_end(self : Lexer, offset : Int32) -> Int32 {
  if is_digit(self.char(offset)) {
    self.digits_end(offset)
  } else {
    self.name_end(offset)
  }
}
