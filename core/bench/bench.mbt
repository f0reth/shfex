///|
/// ベンチマーク専用の FFI。npm パッケージには含めない。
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
/// 字句解析。戻り値は全トークンの種類と範囲から求めたハッシュ。
#export_name("tokenize")
pub fn tokenize(source : String) -> Int32 {
  let mut hash = 0
  for token in @lexer.tokenize(source) {
    let kind = match token.kind {
      Blank => 0
      Newline => 1
      LineContinuation => 2
      Comment => 3
      Word => 4
      SingleQuoted => 5
      DoubleQuoted => 6
      Operator => 7
    }
    hash = (hash * 31 + kind) * 31 + token.end
  }
  hash
}
