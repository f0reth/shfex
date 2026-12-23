///|
/// `lexer` の範囲の `offset` 以降にある heredoc の終端の文字列と、引用されているかどうか。
fn unquote(lexer : @lexer.Lexer, offset : Int32) -> (String, Bool) {
  let output = StringBuilder()
  let mut offset = offset
  let mut quoted = false
  let mut in_double_quotes = false
  while true {
    let mode : @lexer.Mode = if in_double_quotes {
      DoubleQuote
    } else {
      WordPart
    }
    let { kind, start, end, } = lexer.next(offset, mode)
    let text = lexer.text
    match kind {
      Eof => break
      LineContinuation => ()
      Escape => output.write_view(text[start + 1:end])
      SingleQuoted => output.write_view(text[start + 1:end - 1])
      AnsiQuoted => output.write_string(decode_ansi(text[start + 2:end - 1]))
      DoubleQuote | LocaleQuote => in_double_quotes = !in_double_quotes
      _ => output.write_view(text[start:end])
    }
    quoted = quoted ||
      kind is (Escape | SingleQuoted | AnsiQuoted | DoubleQuote | LocaleQuote)
    offset = end
  }
  (output.to_string(), quoted)
}

///|
/// `$'...'` の内側のエスケープを復元する。`\x` と 8 進数はバイトを表すため、
/// UTF-8 のバイト列を組み立ててから文字列に戻す。
fn decode_ansi(text : StringView) -> String {
  let output = @buffer.Buffer()
  let mut offset = 0
  while offset < text.length() {
    let mut end = offset
    while end < text.length() && text[end] != '\\' {
      end += 1
    }
    output.write_string_utf8(text[offset:end])
    guard end < text.length() else { break }
    let escape = end + 1
    let decoded = match text[escape] {
      '0'..<='7' => number(text, escape, 8, 3)
      'x' => number(text, escape + 1, 16, 2)
      'u' => number(text, escape + 1, 16, 4)
      'U' => number(text, escape + 1, 16, 8)
      'c' if escape + 1 < text.length() => {
        let char = text[escape + 1].to_int()
        // `\c\\` は、2 つの `\` で 1 つの文字を表す。
        let length = if char == '\\' { 3 } else { 2 }
        Some((if char == '?' { 0x7F } else { char & 0x1F }, escape + length))
      }
      'a' => Some((0x07, escape + 1))
      'b' => Some((0x08, escape + 1))
      't' => Some((0x09, escape + 1))
      'n' => Some((0x0A, escape + 1))
      'v' => Some((0x0B, escape + 1))
      'f' => Some((0x0C, escape + 1))
      'r' => Some((0x0D, escape + 1))
      'e' | 'E' => Some((0x1B, escape + 1))
      '\\' | '\'' | '"' | '?' => Some((text[escape].to_int(), escape + 1))
      _ => None
    }
    match decoded {
      Some((value, next)) => {
        let is_char = text[escape] is ('u' | 'U')
        let value = if is_char { value } else { value & 0xFF }
        // シェルの文字列は NUL で終わる。
        guard value != 0 else { break }
        if is_char {
          output.write_char_utf8(value.to_char().unwrap_or('\u{FFFD}'))
        } else {
          output.write_byte(value.to_byte())
        }
        offset = next
      }
      None => {
        // エスケープではない `\` は文字として残る。
        output.write_byte(b'\\')
        offset = escape
      }
    }
  }
  @utf8.decode_lossy(output.to_bytes())
}

///|
/// `offset` から始まる最大 `limit` 桁の数と、その終わり。数字がなければ None。
fn number(
  text : StringView,
  offset : Int32,
  base : Int32,
  limit : Int32,
) -> (Int32, Int32)? {
  let mut value = 0
  let mut end = offset
  while end < text.length() && end < offset + limit {
    let char = text[end].to_int()
    let digit = match char {
      '0'..<='9' => char - '0'
      'a'..<='f' => char - 'a' + 10
      'A'..<='F' => char - 'A' + 10
      _ => base
    }
    guard digit < base else { break }
    value = value * base + digit
    end += 1
  }
  if end > offset {
    Some((value, end))
  } else {
    None
  }
}

///|
/// heredoc の本文と終端。終端がなければ範囲の最後までを本文とする。
fn Parser::heredoc_body(self : Parser, heredoc : PendingHeredoc) -> Unit {
  let checkpoint = self.checkpoint()
  let (line, terminator) = self.find_heredoc_end(heredoc)
  if line > self.offset {
    if heredoc.quoted {
      self.push(Literal, line)
    } else {
      self.heredoc_text(line)
    }
  }
  if terminator is Some(end) {
    self.push(HeredocEnd, end)
  }
  self.shared.heredocs[heredoc.redirect] = self.wrap(checkpoint, HeredocBody)
}

///|
/// 本文の終わりと、終端の終わり。
fn Parser::find_heredoc_end(
  self : Parser,
  heredoc : PendingHeredoc,
) -> (Int32, Int32?) {
  let limit = self.lexer.limit
  let start = self.offset
  let search = {
    delimiter: heredoc.delimiter,
    quoted: heredoc.quoted,
    strip_tabs: heredoc.strip_tabs,
    substituted: self.substituted,
    limit,
  }
  // エスケープを外したバッククォートの内側は、別の文字列なので記録と比べられない。
  let is_comparable = self.origin is None &&
    (start == 0 || self.char(start - 1) == '\n')
  if is_comparable &&
    self.shared.unterminated.get(search) is Some(searched) &&
    start >= searched {
    return (limit, None)
  }
  let mut line = start
  // 引用のない heredoc では、行継続でつないだ行の先頭からだけ終端を探す。
  let mut continued = false
  let mut is_hidden = false
  while line < limit {
    // 行継続だけの行の結果は次の行と同じなので、記録のための照合を省く。
    let is_skipped = continued &&
      self.char(self.skip_tabs(line, heredoc)) == '\\'
    if !is_skipped && self.heredoc_end(line, heredoc) is Some(end) {
      if !continued {
        return (line, Some(end))
      }
      is_hidden = true
    }
    let mut end = line
    while end < limit && self.char(end) != '\n' {
      end += 1
    }
    continued = !heredoc.quoted && self.is_continued(line, end)
    line = if end < limit { end + 1 } else { limit }
  }
  // 行継続に隠れた終端は、その行から探し始めると見つかる。
  if is_comparable && !is_hidden {
    self.shared.unterminated[search] = start
  }
  (limit, None)
}

///|
/// `end` の改行が、奇数個の `\` の後にある。
fn Parser::is_continued(self : Parser, line : Int32, end : Int32) -> Bool {
  let mut start = end
  if start > line && self.char(start - 1) == '\r' {
    start -= 1
  }
  let last = start
  while start > line && self.char(start - 1) == '\\' {
    start -= 1
  }
  (last - start) % 2 == 1
}

///|
/// `offset` から続く行継続の終わり。引用された heredoc に行継続はない。
fn Parser::skip_continuations(
  self : Parser,
  offset : Int32,
  heredoc : PendingHeredoc,
) -> Int32 {
  let mut end = offset
  while !heredoc.quoted &&
        self.char(end) == '\\' &&
        self.lexer.newline_length(end + 1) > 0 {
    end += 1 + self.lexer.newline_length(end + 1)
  }
  end
}

///|
/// `<<-` で取り除かれる、行頭のタブの終わり。
fn Parser::skip_tabs(
  self : Parser,
  offset : Int32,
  heredoc : PendingHeredoc,
) -> Int32 {
  let mut end = offset
  while heredoc.strip_tabs && self.char(end) == '\t' {
    end += 1
  }
  end
}

///|
/// `line` から始まる行が終端なら、改行を含まないその終わり。行継続は取り除いて照合する。
fn Parser::heredoc_end(
  self : Parser,
  line : Int32,
  heredoc : PendingHeredoc,
) -> Int32? {
  let mut end = self.skip_continuations(line, heredoc)
  while heredoc.strip_tabs && self.char(end) == '\t' {
    end = self.skip_continuations(end + 1, heredoc)
  }
  for unit in heredoc.delimiter.code_units() {
    // Bash は 1 行ずつ照合するため、改行を含む終端は一致しない。
    guard self.char(end) == unit.to_int() && (unit != '\n' || self.is_posix()) else {
      return None
    }
    end = self.skip_continuations(end + 1, heredoc)
  }
  let is_end = end >= self.lexer.limit ||
    self.lexer.newline_length(end) > 0 ||
    // Bash は、コマンド置換を閉じる `)` が同じ行に続く終端も受け付ける。
    (self.substituted && !self.is_posix() && self.char(end) == ')')
  if is_end {
    Some(end)
  } else {
    None
  }
}

///|
/// `end` までの、展開を含む本文。
fn Parser::heredoc_text(self : Parser, end : Int32) -> Unit {
  let inner = Parser::new(
    { ..self.lexer, limit: end, },
    self.origin,
    self.shared,
    self.offset,
  )
  inner.quoted = true
  let truncated = self.shared.truncated
  while !(inner.peek(Heredoc).kind is Eof) {
    inner.part(inner.peek(Heredoc))
  }
  inner.flush()
  self.shared.truncated = truncated
  self.offset = end
}
