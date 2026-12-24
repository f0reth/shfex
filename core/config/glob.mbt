///|
/// 設定ファイルと EditorConfig で共通の glob。
///
/// `*` と `?` は `/` 以外、`**` はすべての文字に一致する。`**/` は 0 個以上のディレクトリに、
/// `[...]` と `[!...]` は 1 文字に、`{a,b}` と `{1..3}` は候補のどれかに一致する。
fn glob(pattern : StringView, text : StringView) -> Bool {
  matches(pattern, text, Set([]))
}

///|
/// `visited` は、照合を始めたパターンの残りと、対象の残りの長さ。照合は一致した時点で
/// 終わるため、同じ組が再び現れたら一致しない。候補が分かれる `*` と `{` でだけ記録する。
fn matches(
  pattern : StringView,
  text : StringView,
  visited : Set[(StringView, Int32)],
) -> Bool {
  guard pattern.length() > 0 else { return text.is_empty() }
  if pattern[0] is ('*' | '{') {
    let state = (pattern, text.length())
    if visited.contains(state) {
      return false
    }
    visited.insert(state)
  }
  let rest = pattern[1:]
  match pattern[0] {
    '*' => {
      if rest.has_prefix("*") {
        if rest.has_prefix("*/") && matches(rest[2:], text, visited) {
          return true
        }
        let rest = rest[1:]
        for i in 0..<=text.length() {
          if matches(rest, text[i:], visited) {
            return true
          }
        }
        return false
      }
      for i in 0..<=text.length() {
        if matches(rest, text[i:], visited) {
          return true
        }
        if i < text.length() && text[i] == '/' {
          break
        }
      }
      false
    }
    '?' =>
      text.length() > 0 && text[0] != '/' && matches(rest, text[1:], visited)
    '[' if class_end(rest) is Some(end) =>
      text.length() > 0 &&
      text[0] != '/' &&
      matches_class(rest[:end], text[0]) &&
      matches(rest[end + 1:], text[1:], visited)
    '{' if brace_end(rest) is Some(end) => {
      let after = rest[end + 1:]
      match alternatives(rest[:end]) {
        [single] =>
          if numeric_range(single) is Some((low, high)) {
            for i in 1..<=text.length() {
              if parse_integer(text[:i]) is Some(number) &&
                low <= number &&
                number <= high &&
                matches(after, text[i:], visited) {
                return true
              }
            }
            false
          } else {
            text.has_prefix("{") && matches(rest, text[1:], visited)
          }
        choices =>
          choices.any(choice => {
            matches(choice.to_owned() + after.to_owned(), text, visited)
          })
      }
    }
    '\\' if rest.length() > 0 =>
      text.length() > 0 &&
      text[0] == rest[0] &&
      matches(rest[1:], text[1:], visited)
    char =>
      text.length() > 0 && text[0] == char && matches(rest, text[1:], visited)
  }
}

///|
/// `[` の後の、対応する `]` の位置。
fn class_end(pattern : StringView) -> Int32? {
  let start = if pattern.has_prefix("!") { 2 } else { 1 }
  for i in start..<pattern.length() {
    if pattern[i] == ']' {
      return Some(i)
    }
  }
  None
}

///|
fn matches_class(class : StringView, char : UInt16) -> Bool {
  let (class, expected) = match class.strip_prefix("!") {
    Some(class) => (class, false)
    None => (class, true)
  }
  let mut i = 0
  while i < class.length() {
    if i + 2 < class.length() && class[i + 1] == '-' {
      if class[i] <= char && char <= class[i + 2] {
        return expected
      }
      i += 3
    } else {
      if class[i] == char {
        return expected
      }
      i += 1
    }
  }
  !expected
}

///|
/// `{` の後の、対応する `}` の位置。
fn brace_end(pattern : StringView) -> Int32? {
  let mut depth = 1
  let mut i = 0
  while i < pattern.length() {
    match pattern[i] {
      '\\' => i += 1
      '{' => depth += 1
      '}' => {
        depth -= 1
        if depth == 0 {
          return Some(i)
        }
      }
      _ => ()
    }
    i += 1
  }
  None
}

///|
/// 入れ子の外側にある `,` で分ける。
fn alternatives(body : StringView) -> Array[StringView] {
  let choices = []
  let mut depth = 0
  let mut start = 0
  let mut i = 0
  while i < body.length() {
    match body[i] {
      '\\' => i += 1
      '{' => depth += 1
      '}' => depth -= 1
      ',' if depth == 0 => {
        choices.push(body[start:i])
        start = i + 1
      }
      _ => ()
    }
    i += 1
  }
  choices.push(body[start:])
  choices
}

///|
fn numeric_range(body : StringView) -> (Int32, Int32)? {
  guard body.split_once("..") is Some((low, high)) &&
    parse_integer(low) is Some(low) &&
    parse_integer(high) is Some(high) else {
    return None
  }
  Some(if low <= high { (low, high) } else { (high, low) })
}

///|
fn parse_integer(text : StringView) -> Int32? {
  let digits = text.strip_prefix("-").unwrap_or(text)
  guard !digits.is_empty() && digits.all(char => char is ('0'..<='9')) else {
    return None
  }
  // 実際には使われない大きな数は、数として扱わない。
  guard digits.length() <= 9 else { return None }
  let mut number = 0
  for digit in digits.code_units() {
    number = number * 10 + (digit.to_int() - '0')
  }
  Some(if text.has_prefix("-") { -number } else { number })
}
