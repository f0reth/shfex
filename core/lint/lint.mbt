///|
/// 構文木を 1 回だけ走査し、有効なルールを各ノードに適用する。

///|
pub(all) struct Options {
  dialect : @syntax.Dialect
  /// 方言が明示指定、設定、`# shellcheck shell=...`、shebang のいずれかで決まった。
  is_dialect_known : Bool
  /// ルール ID を受け取る。
  is_enabled : (String) -> Bool
  /// `source` のパスの解決に使う。
  filename : String?
  /// `source` で読み込むファイルの内容。存在しなければ None。
  sources : Map[String, String?]
}

///|
pub(all) struct Report {
  /// 開始位置、コードの順。
  diagnostics : Array[@diagnostic.Diagnostic]
  /// 変数の診断を確定するのに必要で、`Options::sources` にないファイル。
  missing_sources : Array[String]
}

///|
priv struct Context {
  source : String
  parsed : @parser.Parsed
  options : Options
  suppressions : @suppression.Suppressions
  diagnostics : Array[@diagnostic.Diagnostic]
  variables : Variables
  /// 変数の診断を確定するのに、`source` で読み込むファイルが必要。
  mut needs_sources : Bool
  /// 処理中のノードの祖先。最後が親。
  ancestors : Array[@syntax.Node]
  /// 他のシェルから読み込まれるファイル。
  is_sourced : Bool
  /// errexit が有効だと判断できる（SH005）。
  mut errexit : Bool?
  /// コマンド置換が errexit を引き継ぐか（SH005）。
  mut inheritance : Inheritance
  /// 関数の呼び出し（SH005）。
  calls : Calls
  /// Zsh の `KSH_ARRAYS` をどこかで有効にする。
  uses_ksh_arrays : Bool
  /// `KSH_ARRAYS` が有効か。判断できなければ None。
  mut ksh_arrays : Bool?
}

///|
priv struct Rule {
  code : String
  check : (Context, @syntax.Node) -> Unit
}

///|
let rules : Array[Rule] = [
  { code: "SH001", check: unquoted_variable, },
  { code: "SH002", check: unquoted_command_substitution, },
  { code: "SH003", check: unquoted_arguments, },
  { code: "SH004", check: legacy_backtick, },
  { code: "SH005", check: unchecked_cd, },
  { code: "SH006", check: read_without_r, },
  { code: "SH007", check: for_in_ls, },
  { code: "SH008", check: test_missing_spaces, },
  { code: "SH009", check: posix_test_equality, },
  { code: "SH010", check: posix_bashism, },
  { code: "SH011", check: redirect_order, },
  { code: "SH012", check: masked_exit_status, },
  { code: "SH013", check: dangerous_rm, },
  { code: "SH014", check: crlf_line_ending, },
  { code: "SH015", check: missing_shebang, },
  { code: "SH016", check: unused_variable, },
  { code: "SH017", check: undefined_variable, },
  { code: "SH018", check: lost_assignment, },
  { code: "SH019", check: local_outside_function, },
  { code: "SH020", check: unreachable_command, },
  { code: "SH021", check: dollar_assignment, },
  { code: "SH022", check: spaced_assignment, },
]

///|
/// 報告する構文エラーの上限。シェルではないファイルでは、1 つの誤りから数百件が連鎖する。
const MAX_SYNTAX_ERRORS : Int32 = 20

///|
/// 構文エラー、ルール、抑制コメントの診断。
///
/// 構文エラーより後ろは回復後の構造が実際と異なりうるため、構文エラー以外は報告しない。
pub fn lint(
  source : String,
  parsed : @parser.Parsed,
  options : Options,
) -> Report {
  let suppressions = @suppression.analyze(source, parsed)
  let is_sourced = is_sourced(source, options)
  let variables = Variables::analyze(source, parsed, options, is_sourced)
  let context = {
    source,
    parsed,
    options,
    suppressions,
    diagnostics: suppressions.problems.copy(),
    variables,
    needs_sources: false,
    ancestors: [],
    is_sourced,
    errexit: Some(false),
    inheritance: Inheritance::constant(true),
    calls: Calls::new(),
    uses_ksh_arrays: options.dialect is Zsh &&
    changes_ksh_arrays(source, parsed.root, is_enabled => is_enabled),
    ksh_arrays: Some(false),
  }
  let enabled = rules.filter(rule => (options.is_enabled)(rule.code))
  context.visit(enabled, parsed.root)
  context.report_unchecked_cds()
  let diagnostics = syntax_errors(parsed)
  let limit = parsed.errors
    .iter()
    .fold(init=source.length(), (limit, error) => {
      if error.start < limit {
        error.start
      } else {
        limit
      }
    })
  for diagnostic in context.diagnostics {
    if diagnostic.end <= limit {
      diagnostics.push(diagnostic)
    }
  }
  if parsed.errors.is_empty() {
    diagnostics.append(suppressions.unused(source, options.is_enabled))
  }
  diagnostics.sort_by_key(diagnostic => (diagnostic.start, diagnostic.code))
  let missing_sources = match variables.program {
    Some(program) if context.needs_sources => program.missing
    _ => []
  }
  { diagnostics, missing_sources, }
}

///|
/// シェルの起動時の設定、プラグイン、補完関数。
fn is_sourced(source : String, options : Options) -> Bool {
  let filename = options.filename.unwrap_or("")
  // Zsh のプラグインとテーマは、shebang があっても、実行されずに読み込まれる。
  if options.dialect is Zsh &&
    (filename.has_suffix(".plugin.zsh") || filename.has_suffix(".zsh-theme")) {
    return true
  }
  !source.has_prefix("#!") &&
  (options.dialect is Zsh || @dialect.is_startup_file(filename))
}

///|
pub fn syntax_errors(parsed : @parser.Parsed) -> Array[@diagnostic.Diagnostic] {
  let errors = parsed.errors.copy()
  errors.sort_by_key(error => error.start)
  errors.truncate(MAX_SYNTAX_ERRORS)
  errors.map(error => {
    code: "syntax-error",
    message: error.message,
    severity: Error,
    start: error.start,
    end: error.end,
    fixes: [],
  })
}

///|
fn Context::visit(
  self : Context,
  rules : Array[Rule],
  node : @syntax.Node,
) -> Unit {
  // heredoc の終端の単語は、展開もコマンド置換もされない。
  if node.kind is Redirect &&
    @ast.Redirect(node).operator() is Some({ kind: DLess | DLessDash, .. }) {
    return
  }
  let is_subshell = is_subshell(self.ancestors.last(), node)
  let { errexit, ksh_arrays, .. } = self
  self.enter_ksh_arrays(node)
  for rule in rules {
    (rule.check)(self, node)
  }
  self.ancestors.push(node)
  for child in node.children {
    if child is Node(child) {
      self.visit(rules, child)
    }
  }
  ignore(self.ancestors.pop())
  if is_subshell {
    self.errexit = errexit
  }
  self.leave_ksh_arrays(node, ksh_arrays, is_subshell)
}

///|
/// 抑制されていなければ報告する。
fn Context::report(
  self : Context,
  code : String,
  severity : @diagnostic.Severity,
  start : Int32,
  end : Int32,
  message : String,
  fixes~ : Array[@diagnostic.Fix] = [],
) -> Unit {
  if !self.suppressions.covers(code, start) {
    self.diagnostics.push({ code, message, severity, start, end, fixes, })
  }
}

///|
/// `start` から `end` までを二重引用符で囲む修正。
fn quote(title : String, start : Int32, end : Int32) -> @diagnostic.Fix {
  {
    title,
    safe: false,
    edits: [
      { start, end: start, text: "\"", },
      { start: end, end, text: "\"", },
    ],
  }
}

///|
/// 引用も展開も含まないコマンド名。
fn Context::command_name(self : Context, node : @syntax.Node) -> StringView? {
  guard node.kind is SimpleCommand else { return None }
  match @ast.SimpleCommand(node).name() {
    Some(name) => name.literal(self.source)
    None => None
  }
}

///|
fn Context::text(self : Context, node : @syntax.Node) -> StringView {
  self.source[node.start:node.end]
}

///|
/// 引用符とエスケープを除いた引数。
fn argument_texts(
  source : String,
  command : @ast.SimpleCommand,
) -> Array[StringView] {
  command.arguments().map(word => @ast.Word(word).unquoted(source)[:])
}
