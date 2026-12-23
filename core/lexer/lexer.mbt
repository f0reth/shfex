///|
/// 小規模なロスレス Lexer。バックエンドの性能比較に使う。
///
/// 字句モードを持たないため、`"$(cmd "$x")"` のような入れ子や heredoc は区別しない。
/// Phase 2 で Parser が字句モードを制御する Lexer に置き換える。

///|
#derive(Eq, Debug)
pub(all) enum TokenKind {
  /// 空白とタブの連続。
  Blank
  /// LF または CRLF。
  Newline
  /// `\` と改行による行継続。
  LineContinuation
  Comment
  /// 引用符のない文字の連続。`a"b"c` は 3 つのトークンになる。
  Word
  /// 閉じ引用符がなければソースの末尾まで。
  SingleQuoted
  DoubleQuoted
  Operator
}

///|
/// 位置は UTF-16 コードユニット単位で、`end` は範囲に含まない。
#derive(Eq, Debug)
pub(all) struct Token {
  kind : TokenKind
  start : Int32
  end : Int32
}

///|
/// `offset` のコードユニット。ソースの終端では -1。
fn peek(source : String, offset : Int32) -> Int32 {
  if offset < source.length() {
    source.code_unit_at(offset).to_int()
  } else {
    -1
  }
}

///|
/// `offset` にある改行の長さ。改行でなければ 0。単独の CR は改行とみなさない。
fn newline_length(source : String, offset : Int32) -> Int32 {
  match peek(source, offset) {
    '\n' => 1
    '\r' if peek(source, offset + 1) == '\n' => 2
    _ => 0
  }
}

///|
/// `offset` にある最長の演算子の長さ。演算子でなければ 0。
fn operator_length(source : String, offset : Int32) -> Int32 {
  let second = peek(source, offset + 1)
  let third = peek(source, offset + 2)
  match (peek(source, offset), second, third) {
    (';', ';', '&') | ('<', '<', '-' | '<') | ('&', '>', '>') => 3
    ('&', '&' | '>', _)
    | ('|', '|' | '&', _)
    | (';', ';' | '&', _)
    | ('<', '<' | '&' | '>', _)
    | ('>', '>' | '&' | '|', _) => 2
    ('&' | '|' | ';' | '<' | '>' | '(' | ')', _, _) => 1
    _ => 0
  }
}

///|
fn blank_end(source : String, start : Int32) -> Int32 {
  let mut offset = start
  while peek(source, offset) is (' ' | '\t') {
    offset += 1
  }
  offset
}

///|
fn comment_end(source : String, start : Int32) -> Int32 {
  let mut offset = start
  while offset < source.length() && newline_length(source, offset) == 0 {
    offset += 1
  }
  offset
}

///|
fn single_quoted_end(source : String, start : Int32) -> Int32 {
  let mut offset = start + 1
  while offset < source.length() {
    if peek(source, offset) == '\'' {
      return offset + 1
    }
    offset += 1
  }
  offset
}

///|
fn double_quoted_end(source : String, start : Int32) -> Int32 {
  let mut offset = start + 1
  while offset < source.length() {
    match peek(source, offset) {
      '"' => return offset + 1
      '\\' if offset + 1 < source.length() => offset += 2
      _ => offset += 1
    }
  }
  offset
}

///|
fn word_end(source : String, start : Int32) -> Int32 {
  let mut offset = start
  while offset < source.length() {
    match peek(source, offset) {
      ' ' | '\t' | '\'' | '"' => break
      '\\' =>
        if newline_length(source, offset + 1) > 0 {
          break
        } else if offset + 1 < source.length() {
          offset += 2
        } else {
          offset += 1
        }
      _ =>
        if newline_length(source, offset) > 0 ||
          operator_length(source, offset) > 0 {
          break
        } else {
          offset += 1
        }
    }
  }
  offset
}

///|
/// ソース全体をトークンに分割する。全トークンの範囲をつなぐと元のソースと一致する。
pub fn tokenize(source : String) -> Array[Token] {
  let tokens = []
  let mut offset = 0
  // `#` は単語の途中ではコメントにならない。
  let mut in_word = false
  while offset < source.length() {
    let start = offset
    let (kind, end) = match peek(source, start) {
      ' ' | '\t' => (Blank, blank_end(source, start))
      '\'' => (SingleQuoted, single_quoted_end(source, start))
      '"' => (DoubleQuoted, double_quoted_end(source, start))
      '#' if !in_word => (Comment, comment_end(source, start))
      '\\' if newline_length(source, start + 1) > 0 =>
        (LineContinuation, start + 1 + newline_length(source, start + 1))
      _ => {
        let newline = newline_length(source, start)
        let operator = operator_length(source, start)
        if newline > 0 {
          (Newline, start + newline)
        } else if operator > 0 {
          (Operator, start + operator)
        } else {
          (Word, word_end(source, start))
        }
      }
    }
    in_word = match kind {
      Word | SingleQuoted | DoubleQuoted => true
      LineContinuation => in_word
      Blank | Newline | Comment | Operator => false
    }
    tokens.push({ kind, start, end, })
    offset = end
  }
  tokens
}
