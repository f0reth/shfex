///|
/// 構文木を 1 回だけ走査し、有効なルールを各ノードに適用する。

///|
pub(all) struct Options {
  dialect : @syntax.Dialect
  /// 方言が明示指定、設定、`# shellcheck shell=...`、shebang のいずれかで決まった。
  is_dialect_known : Bool
  /// ルール ID を受け取る。
  is_enabled : (String) -> Bool
}

///|
priv struct Context {
  source : String
  parsed : @parser.Parsed
  options : Options
  suppressions : @suppression.Suppressions
  diagnostics : Array[@diagnostic.Diagnostic]
  /// 処理中のノードの祖先。最後が親。
  ancestors : Array[@syntax.Node]
  /// errexit が有効だと判断できる（SH005）。
  mut errexit : Bool?
  /// コマンド置換が errexit を引き継ぐ（SH005）。
  mut inherits_errexit : Bool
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
]

///|
/// 報告する構文エラーの上限。シェルではないファイルでは、1 つの誤りから数百件が連鎖する。
const MAX_SYNTAX_ERRORS : Int32 = 20

///|
/// 構文エラー、ルール、抑制コメントの診断。開始位置、コードの順に並べる。
///
/// 構文エラーより後ろは回復後の構造が実際と異なりうるため、構文エラー以外は報告しない。
pub fn lint(
  source : String,
  parsed : @parser.Parsed,
  options : Options,
) -> Array[@diagnostic.Diagnostic] {
  let suppressions = @suppression.analyze(source, parsed)
  let context = {
    source,
    parsed,
    options,
    suppressions,
    diagnostics: suppressions.problems.copy(),
    ancestors: [],
    errexit: Some(false),
    inherits_errexit: options.dialect is Posix,
  }
  let enabled = rules.filter(rule => (options.is_enabled)(rule.code))
  context.visit(enabled, parsed.root)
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
  diagnostics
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
