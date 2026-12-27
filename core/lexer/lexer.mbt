///|
/// Parser が字句モードを指定して 1 トークンずつ取得する Lexer。
///
/// 状態を持たず、同じ位置でも字句モードによって区切りが変わる。モードの入れ子は
/// Parser の再帰呼び出しが管理する。

///|
#derive(Eq, Debug)
pub(all) enum Mode {
  /// コマンドの先頭。`!(` は否定とサブシェルとして読む。
  Command
  /// 引数、リダイレクト先、`case` のパターンなど、単語が始まりうる位置。
  Word
  /// 単語の途中。`#` はコメントにならず、数字は IoNumber にならない。
  WordPart
  /// `[[ ... ]]` の単語と演算子。
  Conditional
  /// `=~` の右辺。`|` は単語の一部。
  Regex
  /// `=~` の右辺や extglob の括弧の内側。空白や演算子も単語の一部。
  Group
  /// Zsh の代入の値にある括弧の内側。`Group` と異なり、`;`、`&`、`<`、`>` で単語が終わる。
  ValueGroup
  DoubleQuote
  /// `${...}` の演算子より後ろ。
  Parameter
  /// 二重引用符内の `${...}` で、`'` が引用符にならない場合。
  QuotedParameter
  /// `$((...))`、`((...))`、`$[...]`、添字。
  Arithmetic
  Heredoc
}

///|
/// `text` の `limit` より前だけを読む。
pub(all) struct Lexer {
  text : String
  limit : Int32
  dialect : @syntax.Dialect
}

///|
/// `offset` のコードユニット。範囲の終端では -1。
pub fn Lexer::char(self : Lexer, offset : Int32) -> Int32 {
  if offset < self.limit {
    self.text.code_unit_at(offset).to_int()
  } else {
    -1
  }
}

///|
/// `offset` にある改行の長さ。改行でなければ 0。
pub fn Lexer::newline_length(self : Lexer, offset : Int32) -> Int32 {
  match self.char(offset) {
    '\n' => 1
    '\r' if self.char(offset + 1) == '\n' => 2
    _ => 0
  }
}

///|
pub fn Lexer::next(self : Lexer, offset : Int32, mode : Mode) -> @syntax.Token {
  let (kind, end) = if offset >= self.limit {
    (@syntax.Eof, offset)
  } else {
    match mode {
      Command | Word | WordPart | Conditional => self.unquoted(offset, mode)
      Regex | Group | ValueGroup => self.pattern(offset, mode)
      DoubleQuote | Heredoc => self.quoted(offset, mode)
      Parameter | QuotedParameter => self.parameter(offset, mode)
      Arithmetic => self.arithmetic(offset)
    }
  }
  { kind, start: offset, end, }
}

///|
fn is_name_start(char : Int32) -> Bool {
  char is ('a'..<='z' | 'A'..<='Z' | '_')
}

///|
fn is_digit(char : Int32) -> Bool {
  char is ('0'..<='9')
}

///|
/// `offset` から始まる変数名の終わり。変数名がなければ `offset`。
pub fn Lexer::name_end(self : Lexer, offset : Int32) -> Int32 {
  if !is_name_start(self.char(offset)) {
    return offset
  }
  let mut end = offset + 1
  while is_name_start(self.char(end)) || is_digit(self.char(end)) {
    end += 1
  }
  end
}

///|
/// 代入の左辺の名前の終わり。Zsh では、`1=a` のように位置パラメータにも代入できる。
pub fn Lexer::assignment_name_end(self : Lexer, offset : Int32) -> Int32 {
  if self.dialect is Zsh && is_digit(self.char(offset)) {
    return self.digits_end(offset)
  }
  self.continued_name_end(offset)
}

///|
/// 途中に行継続を挟める変数名の終わり。名前の後の行継続は含めない。
fn Lexer::continued_name_end(self : Lexer, offset : Int32) -> Int32 {
  guard is_name_start(self.char(offset)) else { return offset }
  self.continued_end(offset, char => is_name_start(char) || is_digit(char))
}

///|
/// `offset` から続く、`is_part` を満たす文字の終わり。文字の間には行継続を挟める。
fn Lexer::continued_end(
  self : Lexer,
  offset : Int32,
  is_part : (Int32) -> Bool,
) -> Int32 {
  let mut end = offset
  let mut next = offset
  while is_part(self.char(next)) {
    end = next + 1
    next = self.continuations_end(end)
  }
  end
}

///|
/// 行継続だけを読み飛ばす。
pub fn Lexer::continuations_end(self : Lexer, offset : Int32) -> Int32 {
  let mut end = offset
  while self.char(end) == '\\' {
    let len = self.newline_length(end + 1)
    if len == 0 {
      break
    }
    end += 1 + len
  }
  end
}

///|
fn Lexer::digits_end(self : Lexer, offset : Int32) -> Int32 {
  let mut end = offset
  while is_digit(self.char(end)) {
    end += 1
  }
  end
}

///|
/// `${` の内側のパラメータ名の終わり。なければ `offset`。名前と番号の途中には行継続を挟める。
pub fn Lexer::parameter_name_end(self : Lexer, offset : Int32) -> Int32 {
  match self.char(offset) {
    '@' | '*' | '#' | '?' | '-' | '$' | '!' => offset + 1
    char if is_digit(char) => self.continued_end(offset, is_digit)
    _ => self.continued_name_end(offset)
  }
}

///|
/// `${name` に続く演算子の終わり。なければ `offset`。2 文字の間には行継続を挟める。
pub fn Lexer::parameter_operator_end(self : Lexer, offset : Int32) -> Int32 {
  let next = self.continuations_end(offset + 1)
  match (self.char(offset), self.char(next)) {
    (':', '-' | '=' | '?' | '+')
    | ('%', '%')
    | ('#', '#')
    | ('/', '/' | '#' | '%')
    | ('^', '^')
    | (',', ',') => next + 1
    (':' | '-' | '=' | '?' | '+' | '%' | '#' | '/' | '^' | ',' | '@' | '*', _) =>
      offset + 1
    _ => offset
  }
}

///|
/// `\` に続く 1 文字を含む範囲の終わり。サロゲートペアは分割しない。
fn Lexer::escape_end(self : Lexer, offset : Int32) -> Int32 {
  if offset + 1 >= self.limit {
    return offset + 1
  }
  let is_pair = self.char(offset + 1) is (0xD800..<=0xDBFF) &&
    self.char(offset + 2) is (0xDC00..<=0xDFFF)
  if is_pair {
    offset + 3
  } else {
    offset + 2
  }
}

///|
fn Lexer::escape(self : Lexer, offset : Int32) -> (@syntax.TokenKind, Int32) {
  let newline = self.newline_length(offset + 1)
  if newline > 0 {
    (LineContinuation, offset + 1 + newline)
  } else if offset + 1 >= self.limit {
    // 終端の `\` は文字として扱われる。
    (Literal, offset + 1)
  } else {
    (Escape, self.escape_end(offset))
  }
}

///|
fn Lexer::blank(self : Lexer, offset : Int32) -> (@syntax.TokenKind, Int32) {
  let mut end = offset
  while self.char(end) is (' ' | '\t') {
    end += 1
  }
  (Blank, end)
}

///|
fn Lexer::comment(self : Lexer, offset : Int32) -> (@syntax.TokenKind, Int32) {
  let mut end = offset
  while end < self.limit && self.newline_length(end) == 0 {
    end += 1
  }
  (Comment, end)
}

///|
fn Lexer::single_quoted(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32) {
  for i in (offset + 1)..<self.limit {
    if self.char(i) == '\'' {
      return (SingleQuoted, i + 1)
    }
  }
  (Unterminated, self.limit)
}

///|
fn Lexer::ansi_quoted(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32) {
  let mut end = offset + 2
  while end < self.limit {
    match self.char(end) {
      '\'' => return (AnsiQuoted, end + 1)
      '\\' => end = self.escape_end(end)
      _ => end += 1
    }
  }
  (Unterminated, self.limit)
}

///|
/// どのモードでも展開になる `$` と `` ` ``。展開でなければ None。`$` の直後には行継続を挟める。
fn Lexer::expansion(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32)? {
  if self.char(offset) == '`' {
    return Some((Backtick, offset + 1))
  }
  let next = self.continuations_end(offset + 1)
  if self.dialect is Zsh && self.zsh_variable_end(next) is Some(end) {
    return Some((Variable, end))
  }
  match self.char(next) {
    '(' =>
      if self.char(next + 1) == '(' {
        Some((ArithmeticOpen, next + 2))
      } else {
        Some((CommandOpen, next + 1))
      }
    '{' =>
      match self.char(next + 1) {
        ' ' | '\t' | '\r' | '\n' | '|' => Some((BraceCommandOpen, next + 1))
        _ => Some((ParameterOpen, next + 1))
      }
    '[' if self.dialect.is_extended() => Some((LegacyArithmeticOpen, next + 1))
    '@' | '*' | '#' | '?' | '-' | '$' | '!' | '0'..<='9' =>
      Some((Variable, next + 1))
    char if is_name_start(char) =>
      Some((Variable, self.continued_name_end(next)))
    _ => None
  }
}

///|
/// 二重引用符の内側での `$` と `` ` ``。
fn Lexer::quoted_expansion(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32)? {
  // Zsh では、`"$\⏎{a}"` や `"$\⏎(a)"` は文字列になる。
  if self.dialect is Zsh &&
    self.char(self.continuations_end(offset + 1)) is ('{' | '(' | '[') &&
    self.char(offset + 1) == '\\' {
    return None
  }
  self.expansion(offset)
}

///|
/// 引用符のない位置での `$`。`$'...'` と `$"..."` は引用符のない位置だけで有効。
fn Lexer::dollar(self : Lexer, offset : Int32) -> (@syntax.TokenKind, Int32) {
  match self.char(offset + 1) {
    '\'' => self.ansi_quoted(offset)
    '"' if self.dialect.is_extended() => (LocaleQuote, offset + 2)
    _ => self.expansion(offset).unwrap_or((Literal, offset + 1))
  }
}

///|
/// `offset` にある最長の演算子。
fn Lexer::operator(self : Lexer, offset : Int32) -> (@syntax.TokenKind, Int32) {
  let second = self.char(offset + 1)
  let third = self.char(offset + 2)
  let (kind, length) : (@syntax.TokenKind, Int32) = match
    (self.char(offset), second, third) {
    _ if self.dialect is Zsh && self.zsh_operator(offset) is Some(operator) =>
      operator
    (';', ';', '&') => (SemiSemiAnd, 3)
    (';', ';', _) => (SemiSemi, 2)
    (';', '&', _) => (SemiAnd, 2)
    (';', _, _) => (Semi, 1)
    ('&', '&', _) => (AndAnd, 2)
    // POSIX sh では `echo &>f` は「`echo &` と `>f`」になる。
    ('&', '>', '>') if self.dialect.is_extended() => (AndDGreat, 3)
    ('&', '>', _) if self.dialect.is_extended() => (AndGreat, 2)
    ('&', _, _) => (And, 1)
    ('|', '|', _) => (PipePipe, 2)
    ('|', '&', _) => (PipeAnd, 2)
    ('|', _, _) => (Pipe, 1)
    ('<', '<', '-') => (DLessDash, 3)
    ('<', '<', '<') => (TLess, 3)
    ('<', '<', _) => (DLess, 2)
    ('<', '&', _) => (LessAnd, 2)
    ('<', '>', _) => (LessGreat, 2)
    ('<', _, _) => (Less, 1)
    ('>', '>', _) => (DGreat, 2)
    ('>', '&', _) => (GreatAnd, 2)
    ('>', '|', _) => (GreatPipe, 2)
    ('>', _, _) => (Great, 1)
    ('(', _, _) => (LParen, 1)
    _ => (RParen, 1)
  }
  (kind, offset + length)
}

///|
/// extglob の開始。コマンドの先頭では、`f+()` のような関数名と区別するため、
/// 直後が `)` なら含めない。
fn Lexer::is_extglob(self : Lexer, offset : Int32, mode : Mode) -> Bool {
  !(self.dialect is Zsh) &&
  self.char(offset + 1) == '(' &&
  !(mode is Command && self.char(offset + 2) == ')')
}

///|
/// リダイレクトの直前にあるファイル記述子。
fn Lexer::io_prefix(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32)? {
  let (kind, end) : (@syntax.TokenKind, Int32) = if self.char(offset) == '{' {
    let name = self.name_end(offset + 1)
    guard self.dialect.is_extended() &&
      name > offset + 1 &&
      self.char(name) == '}' else {
      return None
    }
    (IoVariable, name + 1)
  } else if self.dialect is Zsh {
    // Zsh の記述子は 1 桁だけ。`12>f` の `12` は引数になる。
    (IoNumber, offset + 1)
  } else {
    (IoNumber, self.digits_end(offset))
  }
  // Zsh の `2<1-10>` は、数値 glob を含む単語。
  guard !(self.dialect is Zsh && self.numeric_glob_end(end) is Some(_)) else {
    return None
  }
  match (self.char(end), self.char(end + 1)) {
    // `2<(cmd)` はプロセス置換を含む単語。
    ('<' | '>', '(') => None
    ('<' | '>', _) => Some((kind, end))
    // Bash では、`1&>f` の `1` は引数になる。
    ('&', '>') if self.dialect is Zsh => Some((kind, end))
    _ => None
  }
}

///|
fn Lexer::unquoted(
  self : Lexer,
  offset : Int32,
  mode : Mode,
) -> (@syntax.TokenKind, Int32) {
  if self.dialect is Zsh && self.zsh_unquoted(offset, mode) is Some(token) {
    return token
  }
  match self.char(offset) {
    ' ' | '\t' => return self.blank(offset)
    '\n' => return (Newline, offset + 1)
    '\r' if self.char(offset + 1) == '\n' => return (Newline, offset + 2)
    '\'' => return self.single_quoted(offset)
    '"' => return (DoubleQuote, offset + 1)
    '\\' => return self.escape(offset)
    '$' => return self.dollar(offset)
    '`' => return (Backtick, offset + 1)
    '<' | '>' if self.char(offset + 1) == '(' =>
      return (ProcessOpen, offset + 2)
    '<' if self.dialect is Zsh && self.numeric_glob_end(offset) is Some(_) => ()
    '<' | '>' | ';' | '&' | '|' | '(' | ')' => return self.operator(offset)
    '#' if !(mode is WordPart) => return self.comment(offset)
    '0'..<='9' | '{' if mode is (Command | Word) =>
      if self.io_prefix(offset) is Some(token) {
        return token
      }
    // `!()` は、`[[ ]]` では空の extglob としてだけ有効。
    '!' if self.char(offset + 1) == '(' &&
      (mode is Command || (mode is Conditional && self.char(offset + 2) != ')')) =>
      return (Literal, offset + 1)
    '?' | '*' | '+' | '@' | '!' if self.is_extglob(offset, mode) =>
      return (ExtglobOpen, offset + 2)
    _ => ()
  }
  let mut end = if self.dialect is Zsh {
    self.numeric_glob_end(offset).unwrap_or(offset + 1)
  } else {
    offset + 1
  }
  while end < self.limit {
    match self.char(end) {
      '<' if self.dialect is Zsh && self.numeric_glob_end(end) is Some(glob) =>
        end = glob
      ' '
      | '\t'
      | '\n'
      | '\''
      | '"'
      | '\\'
      | '$'
      | '`'
      | '<'
      | '>'
      | ';'
      | '&'
      | '|'
      | '('
      | ')' => break
      '\r' if self.char(end + 1) == '\n' => break
      '?' | '*' | '+' | '@' | '!' if self.is_extglob(end, mode) => break
      _ => end += 1
    }
  }
  if self.dialect is Zsh && mode is (Command | Conditional) {
    end = self.before_closing_brace(offset, end)
  }
  (Literal, end)
}

///|
fn Lexer::pattern(
  self : Lexer,
  offset : Int32,
  mode : Mode,
) -> (@syntax.TokenKind, Int32) {
  let mut end = offset
  while end < self.limit {
    let char = self.char(end)
    let is_special = match char {
      '\'' | '"' | '\\' | '$' | '`' | '(' | ')' => true
      ' ' | '\t' | '\n' => mode is Regex
      '<' if mode is ValueGroup && self.numeric_glob_end(end) is Some(glob) => {
        end = glob
        continue
      }
      ';' | '&' | '<' | '>' => mode is (Regex | ValueGroup)
      '\r' => mode is Regex && self.char(end + 1) == '\n'
      _ => false
    }
    if !is_special {
      end += 1
      continue
    }
    if end > offset {
      break
    }
    return match char {
      '\'' => self.single_quoted(offset)
      '"' => (DoubleQuote, offset + 1)
      '\\' => self.escape(offset)
      '$' => self.dollar(offset)
      '`' => (Backtick, offset + 1)
      ' ' | '\t' => self.blank(offset)
      '\n' | '\r' => (Newline, offset + self.newline_length(offset))
      '<' | '>' if mode is ValueGroup && self.char(offset + 1) == '(' =>
        (ProcessOpen, offset + 2)
      _ => self.operator(offset)
    }
  }
  (Literal, end)
}

///|
fn Lexer::quoted(
  self : Lexer,
  offset : Int32,
  mode : Mode,
) -> (@syntax.TokenKind, Int32) {
  let mut end = offset
  while end < self.limit {
    let token : (@syntax.TokenKind, Int32)? = match self.char(end) {
      '"' if mode is DoubleQuote => Some((DoubleQuote, end + 1))
      '\\' =>
        match self.char(end + 1) {
          '$' | '`' | '\\' => Some((Escape, end + 2))
          '"' if mode is DoubleQuote => Some((Escape, end + 2))
          _ if self.newline_length(end + 1) > 0 => Some(self.escape(end))
          _ => None
        }
      '$' | '`' if mode is DoubleQuote => self.quoted_expansion(end)
      '$' | '`' => self.expansion(end)
      _ => None
    }
    if token is Some(token) {
      if end == offset {
        return token
      }
      break
    }
    end += 1
  }
  (Literal, end)
}

///|
fn Lexer::parameter(
  self : Lexer,
  offset : Int32,
  mode : Mode,
) -> (@syntax.TokenKind, Int32) {
  match self.char(offset) {
    '}' => return (RBrace, offset + 1)
    '\'' if mode is Parameter => return self.single_quoted(offset)
    '"' => return (DoubleQuote, offset + 1)
    '\\' => return self.escape(offset)
    '$' if mode is Parameter => return self.dollar(offset)
    '$' | '`' if mode is QuotedParameter =>
      return self.quoted_expansion(offset).unwrap_or((Literal, offset + 1))
    '`' => return (Backtick, offset + 1)
    '<' | '>' if mode is Parameter &&
      self.parameter_process_end(offset) is Some(end) =>
      return (ProcessOpen, end)
    _ => ()
  }
  let mut end = offset + 1
  while end < self.limit {
    match self.char(end) {
      '}' | '"' | '\\' | '$' | '`' => break
      '\'' if mode is Parameter => break
      '<' | '>' if mode is Parameter &&
        self.parameter_process_end(end) is Some(_) => break
      _ => end += 1
    }
  }
  (Literal, end)
}

///|
/// `${...}` の内側の `<(` か `>(` の終わり。間に行継続を挟める。
///
/// POSIX sh では通常の文字になる。Zsh では、`}` が括弧の内側でも `${...}` を閉じる。
fn Lexer::parameter_process_end(self : Lexer, offset : Int32) -> Int32? {
  guard self.dialect is (Bash | Bats) else { return None }
  let open = self.continuations_end(offset + 1)
  if self.char(open) == '(' {
    Some(open + 1)
  } else {
    None
  }
}

///|
fn Lexer::arithmetic(
  self : Lexer,
  offset : Int32,
) -> (@syntax.TokenKind, Int32) {
  match self.char(offset) {
    '(' => return (LParen, offset + 1)
    ')' => return (RParen, offset + 1)
    '[' => return (LBracket, offset + 1)
    ']' => return (RBracket, offset + 1)
    ';' => return (Semi, offset + 1)
    '\'' => return self.single_quoted(offset)
    '"' => return (DoubleQuote, offset + 1)
    '\\' => return self.escape(offset)
    '$' => return self.dollar(offset)
    '`' => return (Backtick, offset + 1)
    _ => ()
  }
  let mut end = offset + 1
  while end < self.limit &&
        !(self.char(end)
        is ('(' | ')' | '[' | ']' | ';' | '\'' | '"' | '\\' | '$' | '`')) {
    end += 1
  }
  (Literal, end)
}
