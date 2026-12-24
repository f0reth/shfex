///|
/// Formatter（19章）。CST を走査して構文上の空白だけを書き直し、最後に等価性を確認する。

///|
pub(all) struct Options {
  dialect : @syntax.Dialect
  /// 1 段分のインデント。
  indent : String
  /// CRLF を LF に変換する。false なら既存の改行コードを保持する。
  converts_to_lf : Bool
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
/// 改行を LF に変換した後に見つかった構文エラー。位置は元の入力のもの。
pub(all) suberror ConversionError {
  ConversionError(Array[@parser.SyntaxError])
}

///|
/// `parsed` は `source` の解析結果で、構文エラーを含まない。
pub fn format(
  source : String,
  parsed : @parser.Parsed,
  options : Options,
) -> String raise {
  let document = Document::new(source, parsed)
  guard !document.suppressions.is_raw_file else { return source }
  let document = if options.converts_to_lf && source.contains("\r\n") {
    document.convert_to_lf(options.dialect)
  } else {
    document
  }
  let output = Printer::new(document, options).print()
  verify(document, output, options.dialect)
  output
}

///|
/// 整形の抑制範囲を除いて CRLF を LF に変換し、解析し直す。
fn Document::convert_to_lf(
  self : Document,
  dialect : @syntax.Dialect,
) -> Document raise ConversionError {
  let { source, suppressions, .. } = self
  let output = StringBuilder()
  // 除いた CR の、変換後の位置。
  let removed = []
  let mut copied = 0
  let mut region = 0
  for i in 1..<source.length() {
    guard source[i] == '\n' && source[i - 1] == '\r' else { continue }
    // 直前にある単独の CR が、新しい LF と結合して CRLF になる。
    guard i < 2 || source[i - 2] != '\r' else { continue }
    while region < suppressions.raw_regions.length() &&
          suppressions.raw_regions[region].1 < i - 1 {
      region += 1
    }
    // 範囲の最後の行の改行も保持する。
    if suppressions.raw_regions.get(region) is Some((start, _)) &&
      start <= i - 1 {
      continue
    }
    output.write_view(source[copied:i - 1])
    copied = i
    removed.push(i - 1 - removed.length())
  }
  output.write_view(source[copied:])
  let converted = output.to_string()
  let parsed = @parser.parse(converted, dialect)
  if !parsed.errors.is_empty() {
    let original = offset => {
      offset + removed.iter().filter(position => position < offset).count()
    }
    raise ConversionError(
      parsed.errors.map(error => {
        ..error,
        start: original(error.start),
        end: original(error.end),
      }),
    )
  }
  Document::new(converted, parsed)
}
