///|
/// `source` の引数から、読み込むファイルのパスを決める。

///|
priv enum SourceTarget {
  File(String)
  /// `# shellcheck source=/dev/null` で、解析から除かれている。
  Ignored
  Unknown
}

///|
/// 相対パスは、`source` を書いたファイルのディレクトリを基準とする。実際の基準は作業
/// ディレクトリだが、静的には決まらない。絶対パスは、結果が環境に依存するため読み込まない。
fn Collector::source_target(
  self : Collector,
  command : @syntax.Node,
  argument : @syntax.Node,
) -> SourceTarget {
  let path = match self.source_directive(command.start) {
    Some("/dev/null") => return Ignored
    Some(path) => Some(path)
    None => self.static_path(@ast.Word(argument))
  }
  match (self.directory, path) {
    (Some(directory), Some(path)) if !path.has_prefix("/") =>
      File(join(directory, path))
    _ => Unknown
  }
}

///|
/// 直前のコメントにある `# shellcheck source=...`。
fn Collector::source_directive(self : Collector, start : Int32) -> String? {
  let mut end = line_start(self.source, start)
  while end > 0 {
    let start = line_start(self.source, end - 1)
    let line = self.source[start:end].trim()
    guard line.has_prefix("#") else { break }
    if line.contains("shellcheck") {
      for word in line.split(" ") {
        if word.strip_prefix("source=") is Some(path) {
          return Some(path.to_owned())
        }
      }
    }
    end = start
  }
  None
}

///|
fn line_start(source : String, offset : Int32) -> Int32 {
  let mut start = offset
  while start > 0 && source.code_unit_at(start - 1) != '\n' {
    start -= 1
  }
  start
}

///|
/// 展開を含まないパスか、`"$DIR/lib.sh"` のように展開の後に続くパス。
/// 先頭の展開は、スクリプトのディレクトリを表すものとみなす。
fn Collector::static_path(self : Collector, word : @ast.Word) -> String? {
  let output = StringBuilder()
  let mut is_dynamic = false
  let mut is_static = false
  let mut is_unknown = false
  fn visit(word : @ast.Word) {
    for part in word.parts() {
      match part {
        Literal(token) => {
          is_static = true
          output.write_view(token.text(self.source))
        }
        SingleQuoted(token) => {
          is_static = true
          output.write_view(self.source[token.start + 1:token.end - 1])
        }
        Escape(token) => {
          is_static = true
          output.write_view(self.source[token.start + 1:token.end])
        }
        DoubleQuoted(word) => visit(word)
        _ => {
          is_unknown = is_unknown || is_static
          is_dynamic = true
        }
      }
    }
  }
  visit(word)
  let path = output.to_string()
  guard !is_unknown &&
    path != "" &&
    !path.has_prefix("~") &&
    !path.iter().any(char => char is ('*' | '?' | '[')) else {
    return None
  }
  if is_dynamic {
    path.strip_prefix("/").map(path => path.to_owned())
  } else {
    Some(path)
  }
}

///|
/// 末尾の `/` を含まないディレクトリ。`/` を含まなければ空文字列。
fn directory_of(path : String) -> String {
  match path.rev_find("/") {
    Some(0) => "/"
    Some(slash) => path[:slash].to_owned()
    None => ""
  }
}

///|
/// `directory` を基準に `path` を解決し、`.` と `..` を取り除く。`directory` は相対パスでもよい。
///
/// Windows のネットワーク共有を表す先頭の `//` と、`C:` のようなドライブは保持する。
fn join(directory : String, path : String) -> String {
  let root = if directory.has_prefix("//") {
    "//"
  } else if directory.has_prefix("/") {
    "/"
  } else {
    ""
  }
  let segments : Array[StringView] = []
  for part in [directory, path] {
    for segment in part.split("/") {
      match segment {
        "" | "." => ()
        ".." =>
          match segments.last() {
            None => if root == "" { segments.push(segment) }
            Some("..") => segments.push(segment)
            Some(drive) if root == "" &&
              segments.length() == 1 &&
              is_drive(drive) => ()
            Some(_) => ignore(segments.pop())
          }
        _ => segments.push(segment)
      }
    }
  }
  "\{root}\{segments.join("/")}"
}

///|
fn is_drive(segment : StringView) -> Bool {
  segment.length() == 2 &&
  segment[0] is ('a'..<='z' | 'A'..<='Z') &&
  segment[1] == ':'
}
