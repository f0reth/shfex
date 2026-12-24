///|
/// ベンチマークと Fuzz Test 専用の FFI。npm パッケージには含めない。
/// 各関数の戻り値は、両バックエンドの出力の一致を確認するためにも使う。

///|
/// FFI の往復だけのコスト。
#export_name("identity")
pub fn identity(source : String) -> String {
  source
}

///|
/// コードユニットの逐次読み取り。
#export_name("scan")
pub fn scan(source : String) -> Int32 {
  let mut hash = 0
  for i in 0..<source.length() {
    hash = hash * 31 + source.code_unit_at(i).to_int()
  }
  hash
}

///|
/// 1 文字ずつの文字列の構築。
#export_name("build")
pub fn build(source : String) -> String {
  let output = StringBuilder()
  for char in source {
    output.write_char(char)
  }
  output.to_string()
}

///|
/// JSON 文字列へのシリアライズ。
#export_name("stringify")
pub fn stringify(source : String) -> String {
  Json::string(source).stringify()
}

///|
fn dialect(posix : Bool) -> @syntax.Dialect {
  if posix {
    Posix
  } else {
    Bash
  }
}

///|
/// 構文解析。戻り値は構文エラーの数。
#export_name("parse")
pub fn parse(source : String, posix : Bool) -> Int32 {
  @parser.parse(source, dialect(posix)).errors.length()
}

///|
/// 構文解析し、CST からソースを復元する。
#export_name("restore")
pub fn restore(source : String, posix : Bool) -> String {
  @parser.parse(source, dialect(posix)).root.restore(source)
}

///|
/// シェルとの比較に使う判定。`ok`、`extension <構文>`、`error <開始位置> <内容>` のいずれか。
#export_name("verdict")
pub fn verdict(source : String, posix : Bool) -> String {
  let parsed = @parser.parse(source, dialect(posix))
  match (parsed.errors, parsed.extensions) {
    ([error, ..], _) => "error \{error.start} \{error.message}"
    (_, [extension, ..]) => "extension \{extension.construct}"
    _ => "ok"
  }
}

///|
/// すべての位置と字句モードでのトークン。`proofs` のモデルとの比較に使う。
#export_name("tokens")
pub fn tokens(source : String, posix : Bool) -> String {
  let lexer : @lexer.Lexer = {
    text: source,
    limit: source.length(),
    dialect: dialect(posix),
  }
  let modes : Array[@lexer.Mode] = [
    Command,
    Word,
    WordPart,
    Conditional,
    Regex,
    Group,
    DoubleQuote,
    Parameter,
    QuotedParameter,
    Arithmetic,
    Heredoc,
  ]
  let output = []
  for offset in 0..<=source.length() {
    for mode in modes {
      let { kind, end, .. } = lexer.next(offset, mode)
      output.push("\{@debug.to_string(kind)}:\{end}")
    }
  }
  output.join(" ")
}

///|
/// すべての位置の行と桁。`proofs` のモデルとの比較に使う。
#export_name("positions")
pub fn positions(source : String) -> String {
  let index = @syntax.LineIndex::new(source)
  let output = []
  for offset in 0..<=source.length() {
    let (line, column) = index.position(offset)
    output.push("\{line}:\{column}")
  }
  output.join(" ")
}
