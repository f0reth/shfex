///|
/// SH014: CRLF 改行。抑制されていない最初の CRLF だけを報告し、修正はすべてを対象とする。
fn crlf_line_ending(context : Context, _node : @syntax.Node) -> Unit {
  guard context.ancestors.is_empty() else { return }
  let { source, suppressions, .. } = context
  let mut first : Int32? = None
  let edits : Array[@diagnostic.Edit] = []
  for i in 1..<source.length() {
    if source[i] == '\n' &&
      source[i - 1] == '\r' &&
      !suppressions.covers("SH014", i - 1) {
      if first is None {
        first = Some(i - 1)
      }
      // 直前にも CR があれば、それが LF と結合して新しい CRLF になる。
      if i < 2 || source[i - 2] != '\r' {
        edits.push({ start: i - 1, end: i, text: "", })
      }
    }
  }
  if first is Some(start) {
    context.diagnostics.push({
      code: "SH014",
      message: "CRLF line endings make the carriage return part of the command",
      severity: Error,
      start,
      end: start + 2,
      fixes: if edits.is_empty() {
        []
      } else {
        [{ title: "Convert CRLF to LF", safe: false, edits, }]
      },
    })
  }
}
