///|
/// SH008: `[ $a=b ]` のように、比較演算子の前後の空白が欠けていると疑われる式。
fn test_missing_spaces(context : Context, node : @syntax.Node) -> Unit {
  match node.kind {
    SimpleCommand => {
      let operands = @ast.SimpleCommand(node).arguments()
      match context.command_name(node) {
        Some("[") => {
          guard operands.pop() is Some(last) && context.text(last) == "]" else {
            return
          }
        }
        Some("test") => ()
        _ => return
      }
      if operands is [first, _, ..] && context.text(first) == "!" {
        ignore(operands.remove(0))
      }
      match operands {
        [operand] => context.check_operand(operand)
        // `[ $a= b ]` と `[ $a =b ]`。`[ -n a=b ]` は文字列の検査として正しい。
        [left, right] =>
          if ends_with_operator(context, left) ||
            (
              context.text(right).has_prefix("=") &&
              !context.text(left).has_prefix("-")
            ) {
            context.report_missing_spaces(left.start, right.end)
          }
        _ => ()
      }
    }
    ConditionalCommand
    | ConditionalOr
    | ConditionalAnd
    | ConditionalNot
    | ConditionalGroup =>
      for child in node.children {
        if child is Node({ kind: Word, .. } as word) {
          context.check_operand(word)
        }
      }
    _ => ()
  }
}

///|
/// 引用されていない `=` を含む、単独の単語。
fn Context::check_operand(self : Context, word : @syntax.Node) -> Unit {
  let has_operator = @ast.Word(word)
    .parts()
    .any(part => part is Literal(token) && token.text(self.source).contains("="))
  if has_operator {
    self.report_missing_spaces(word.start, word.end)
  }
}

///|
fn ends_with_operator(context : Context, word : @syntax.Node) -> Bool {
  @ast.Word(word).parts() is [.., Literal(token)] &&
  token.text(context.source).has_suffix("=") &&
  // `[ = b ]` は、空の変数などで左辺が欠けた比較とみなす。
  word.children.length() > 1
}

///|
fn Context::report_missing_spaces(
  self : Context,
  start : Int32,
  end : Int32,
) -> Unit {
  self.report(
    "SH008",
    Warning,
    start,
    end,
    "this may be a comparison without spaces around the operator",
  )
}
