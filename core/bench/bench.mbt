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
fn dialect(name : String) -> @syntax.Dialect {
  @syntax.Dialect::from_name(name).unwrap()
}

///|
/// 構文解析。戻り値は構文エラーの数。
#export_name("parse")
pub fn parse(source : String, dialect_name : String) -> Int32 {
  @parser.parse(source, dialect(dialect_name)).errors.length()
}

///|
/// 構文解析し、CST からソースを復元する。
#export_name("restore")
pub fn restore(source : String, dialect_name : String) -> String {
  @parser.parse(source, dialect(dialect_name)).root.restore(source)
}

///|
/// シェルとの比較に使う判定。`ok`、`extension <構文>`、`error <開始位置> <内容>` のいずれか。
#export_name("verdict")
pub fn verdict(source : String, dialect_name : String) -> String {
  let parsed = @parser.parse(source, dialect(dialect_name))
  match (parsed.errors, parsed.extensions) {
    ([error, ..], _) => "error \{error.start} \{error.message}"
    (_, [extension, ..]) => "extension \{extension.construct}"
    _ => "ok"
  }
}

///|
/// すべての位置と字句モードでのトークン。`proofs` のモデルとの比較に使う。
#export_name("tokens")
pub fn tokens(source : String, dialect_name : String) -> String {
  let lexer : @lexer.Lexer = {
    text: source,
    limit: source.length(),
    dialect: dialect(dialect_name),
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

///|
fn code_units(text : StringView) -> String {
  text.code_units().map(unit => unit.to_int().to_string()).join(" ")
}

///|
/// 方言の判定と、shebang のオプション。`proofs` のモデルとの比較に使う。
#export_name("detect")
pub fn detect(source : String) -> String {
  let detected = match @dialect.detect(source) {
    None => "none"
    Some(Supported(dialect)) => dialect.name()
    Some(Unsupported(start, end)) => "\{start}:\{end}"
  }
  let output = [detected]
  for option in @dialect.shebang_options(source) {
    output.push(code_units(option))
  }
  output.join("|")
}

///|
/// 任意の修正候補の選択と適用。`proofs` のモデルとの比較に使う。
///
/// `request` は、コードユニットを数値とみなした列で、形式は `proofs/Main.lean` の `fix` と同じ。
#export_name("applyFixes")
pub fn apply_fixes(request : String) -> String {
  let mut offset = 0
  let number = () => {
    offset += 1
    request.code_unit_at(offset - 1).to_int()
  }
  let text = () => {
    let length = number()
    offset += length
    request[offset - length:offset].to_owned()
  }
  let allows_unsafe = number() == 1
  let source = text()
  let diagnostics : Array[@diagnostic.Diagnostic] = []
  while offset < request.length() {
    let code = text()
    let start = number()
    let end = number()
    let safe = number() == 1
    let edits : Array[@diagnostic.Edit] = []
    for _ in 0..<number() {
      let start = number()
      let end = number()
      edits.push({ start, end, text: text(), })
    }
    diagnostics.push({
      code,
      message: "",
      severity: Info,
      start,
      end,
      fixes: [{ title: "", safe, edits, }],
    })
  }
  let { output, applied_count, .. } = @fixer.fix(source, allows_unsafe, output => {
    Some(if output == source { diagnostics } else { [] })
  }) catch {
    @diagnostic.InternalError(message) =>
      return if message.contains("cycle") { "cycle" } else { "conflict" }
  }
  "\{applied_count} \{code_units(output)}"
}
