///|
/// 構文木を 1 回だけ走査し、有効なルールを各ノードに適用する。

///|
priv struct Context {
  source : String
  dialect : @syntax.Dialect
  diagnostics : Array[@diagnostic.Diagnostic]
}

///|
priv struct Rule {
  code : String
  check : (Context, @syntax.Node) -> Unit
}

///|
let rules : Array[Rule] = [
  { code: "SH001", check: unquoted_variable, },
  { code: "SH004", check: legacy_backtick, },
  { code: "SH009", check: posix_test_equality, },
]

///|
/// `is_enabled` はルール ID を受け取る。結果の順序は規定しない。
pub fn lint(
  source : String,
  parsed : @parser.Parsed,
  dialect : @syntax.Dialect,
  is_enabled : (String) -> Bool,
) -> Array[@diagnostic.Diagnostic] {
  let context = { source, dialect, diagnostics: [], }
  let enabled = rules.filter(rule => is_enabled(rule.code))
  visit(context, enabled, parsed.root)
  context.diagnostics
}

///|
fn visit(context : Context, rules : Array[Rule], node : @syntax.Node) -> Unit {
  // heredoc の終端の単語は、展開もコマンド置換もされない。
  if node.kind is Redirect &&
    @ast.Redirect(node).operator() is Some({ kind: DLess | DLessDash, .. }) {
    return
  }
  for rule in rules {
    (rule.check)(context, node)
  }
  for child in node.children {
    if child is Node(child) {
      visit(context, rules, child)
    }
  }
}
