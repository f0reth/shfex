///|
/// SH015: 方言を判断する手がかりがないファイル。
fn missing_shebang(context : Context, node : @syntax.Node) -> Unit {
  if context.ancestors.is_empty() &&
    !context.options.is_dialect_known &&
    node.children.any(child => child is Node(_)) {
    context.report(
      "SH015",
      Info,
      0,
      0,
      "add a shebang or `# shellcheck shell=...` to specify the shell",
    )
  }
}
