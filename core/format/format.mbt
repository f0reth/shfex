///|
/// Formatter（19章）。CST を走査して構文上の空白だけを書き直し、最後に等価性を確認する。
/// スタイルは 1 つだけで、インデントはタブ、改行は LF とする。

///|
/// 改行コードを LF に統一したソース。
pub struct Normalized {
  source : String
  /// 除いた CR の、変換後の位置。
  priv removed : Array[Int32]
}

///|
/// LF の直前に連続する CR を除き、それ以外の CR を 1 文字ずつ LF に置き換える。
pub fn convert_to_lf(source : String) -> Normalized {
  let removed = []
  guard source.contains("\r") else { return { source, removed, } }
  let output = StringBuilder()
  let mut copied = 0
  let mut i = 0
  while i < source.length() {
    guard source[i] == '\r' else {
      i += 1
      continue
    }
    output.write_view(source[copied:i])
    let start = i
    while i < source.length() && source[i] == '\r' {
      i += 1
    }
    let is_before_lf = i < source.length() && source[i] == '\n'
    for cr in start..<i {
      if is_before_lf {
        removed.push(cr - removed.length())
      } else {
        output.write_char('\n')
      }
    }
    copied = i
  }
  output.write_view(source[copied:])
  { source: output.to_string(), removed, }
}

///|
/// 変換後の位置に対応する、元のソースの位置。
pub fn Normalized::original(self : Normalized, offset : Int32) -> Int32 {
  offset + self.removed.iter().filter(position => position < offset).count()
}

///|
/// 構文エラーのないソース。
priv struct Document {
  source : String
  parsed : @parser.Parsed
  suppressions : @suppression.Suppressions
}

///|
fn Document::new(source : String, parsed : @parser.Parsed) -> Document {
  { source, parsed, suppressions: @suppression.analyze(source, parsed), }
}

///|
/// `source` は改行コードを LF に統一したもので、`parsed` はその解析結果。構文エラーを含まない。
/// ファイル全体の整形が抑制されていれば None。
pub fn format(
  source : String,
  parsed : @parser.Parsed,
  dialect : @syntax.Dialect,
) -> String? raise {
  let document = Document::new(source, parsed)
  guard !document.suppressions.is_raw_file else { return None }
  let output = Printer::new(document, dialect).print()
  verify(document, output, dialect)
  Some(output)
}
