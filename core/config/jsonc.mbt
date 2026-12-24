///|
/// コメントと末尾のカンマを認める JSON。

///|
/// 位置が変わらないよう、コメントと末尾のカンマを同じ長さの空白に置き換える。
fn strip_comments(text : String) -> String {
  let output = StringBuilder()
  let mut copied = 0
  // 閉じ括弧が続けば取り除く、直前のカンマ。
  let mut comma : Int32? = None
  // 直前の要素が値なら、カンマを置ける。
  let mut is_after_value = false
  let mut i = 0
  let blank = (start, end) => {
    output.write_view(text[copied:start])
    for i in start..<end {
      output.write_char(if text[i] == '\n' { '\n' } else { ' ' })
    }
    copied = end
  }
  let commas = []
  let comments = []
  while i < text.length() {
    let start = i
    match text[i] {
      '"' => {
        i += 1
        while i < text.length() && text[i] != '"' {
          i += if text[i] == '\\' { 2 } else { 1 }
        }
        i += 1
        comma = None
        is_after_value = true
      }
      '/' if text[i + 1:].has_prefix("/") => {
        while i < text.length() && text[i] != '\n' {
          i += 1
        }
        comments.push((start, i))
      }
      '/' if text[i + 1:].has_prefix("*") => {
        i = match text[i + 2:].find("*/") {
          Some(length) => i + 2 + length + 2
          None => text.length()
        }
        comments.push((start, i))
      }
      ' ' | '\t' | '\r' | '\n' => i += 1
      ',' => {
        comma = if is_after_value { Some(i) } else { None }
        is_after_value = false
        i += 1
      }
      '}' | ']' => {
        if comma is Some(comma) {
          commas.push((comma, comma + 1))
        }
        comma = None
        is_after_value = true
        i += 1
      }
      c => {
        comma = None
        is_after_value = !(c is ('{' | '[' | ':'))
        i += 1
      }
    }
  }
  let ranges = commas + comments
  ranges.sort()
  for range in ranges {
    blank(range.0, range.1)
  }
  output.write_view(text[copied:])
  output.to_string()
}

///|
fn parse_jsonc(text : String) -> Json raise InvalidInput {
  // BOM は無視する。
  let text = text.strip_prefix("\u{FEFF}").unwrap_or(text).to_owned()
  @json.parse(strip_comments(text), reject_duplicate_keys=true) catch {
    error => raise InvalidInput("invalid JSON: \{error}")
  }
}
