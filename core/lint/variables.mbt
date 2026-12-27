///|
/// 変数の解析と、SH016、SH017、SH018。ファイル全体を先に解析し、最上位の List で報告する。

///|
priv struct Variables {
  /// 構文エラーがあるか、使うルールがすべて無効なら None。
  program : @semantic.Program?
  unused : Array[@semantic.Reference]
  undefined : Array[@semantic.Reference]
  lost : Array[@semantic.Reference]
}

///|
/// 有効なルールだけを調べる。
fn Variables::analyze(
  source : String,
  parsed : @parser.Parsed,
  options : Options,
  is_sourced : Bool,
) -> Variables {
  let { dialect, is_enabled, is_dialect_known, filename, sources, } = options
  let is_unused_enabled = is_enabled("SH016")
  let is_undefined_enabled = is_enabled("SH017")
  let is_lost_enabled = is_enabled("SH018")
  // 構文エラーがあると、見落とした参照や代入がありうる。
  guard parsed.errors.is_empty() &&
    (
      is_unused_enabled ||
      is_undefined_enabled ||
      is_lost_enabled ||
      is_enabled("SH022") ||
      (dialect is Zsh && is_enabled("SH013")) ||
      (dialect is (Bash | Bats) && is_enabled("SH003"))
    ) else {
    return { program: None, unused: [], undefined: [], lost: [], }
  }
  let program = @semantic.analyze(source, parsed, dialect, filename, sources)
  // 他のファイルから読み込まれるファイルでは、ローカル変数だけを調べる。
  let is_standalone = is_dialect_known && !is_sourced && !program.is_library
  let unused = if is_unused_enabled {
    program.unused(is_standalone)
  } else {
    []
  }
  let undefined = if is_undefined_enabled && is_standalone {
    program.undefined()
  } else {
    []
  }
  let lost = if is_lost_enabled { program.lost() } else { [] }
  { program: Some(program), unused, undefined, lost, }
}

///|
/// 変数の診断を報告できる。内容がまだ渡されていないファイルがあれば、結果が変わりうるため、
/// 報告する代わりに要求する。
fn Context::is_resolved(self : Context) -> Bool {
  guard self.variables.program is Some(program) else { return false }
  if program.missing.is_empty() {
    return true
  }
  self.needs_sources = true
  false
}

///|
/// `node` が最上位なら、`variables` のそれぞれを報告する。
fn Context::report_variables(
  self : Context,
  node : @syntax.Node,
  code : String,
  variables : Array[@semantic.Reference],
  message : String,
) -> Unit {
  if physical_equal(node, self.parsed.root) &&
    !variables.is_empty() &&
    self.is_resolved() {
    for variable in variables {
      let { name, start, end, } = variable
      self.report(code, Warning, start, end, "`\{name}` \{message}")
    }
  }
}

///|
/// SH016
fn unused_variable(context : Context, node : @syntax.Node) -> Unit {
  context.report_variables(
    node,
    "SH016",
    context.variables.unused,
    "is never used",
  )
}

///|
/// SH017
fn undefined_variable(context : Context, node : @syntax.Node) -> Unit {
  context.report_variables(
    node,
    "SH017",
    context.variables.undefined,
    "is not assigned in this scope",
  )
}

///|
/// SH018
fn lost_assignment(context : Context, node : @syntax.Node) -> Unit {
  context.report_variables(
    node,
    "SH018",
    context.variables.lost,
    "is assigned in a pipeline, which runs in a subshell; the value is lost afterwards",
  )
}
