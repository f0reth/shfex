///|
/// SH004: `` `...` `` によるコマンド置換。
fn legacy_backtick(context : Context, node : @syntax.Node) -> Unit {
  guard node.kind is BacktickSubstitution else { return }
  context.report(
    "SH004",
    Info,
    node.start,
    node.end,
    "backticks are a legacy form of command substitution; use `$(...)`",
    fixes=if can_replace_backtick(context, node) {
      [
        {
          title: "Replace the backticks with `$(...)`",
          safe: true,
          edits: [
            { start: node.start, end: node.start + 1, text: "$(", },
            { start: node.end - 1, end: node.end, text: ")", },
          ],
        },
      ]
    } else {
      []
    },
  )
}

///|
/// 置換後も前後の字句と内側の構造が変わらないと確認できた場合だけ true。
fn can_replace_backtick(context : Context, node : @syntax.Node) -> Bool {
  let { source, .. } = context
  // `` \`...\` `` は、外側のバッククォートの内側にある。閉じていない場合も含めない。
  guard node.children
    is [
      Token({ kind: Backtick, start, end: inner_start, }),
      ..,
      Token({ kind: Backtick, start: inner_end, .. }),
    ] &&
    inner_start == start + 1 else {
    return false
  }
  let inner = source[inner_start:inner_end]
  // 直前の `$` は、間に行継続があっても、置換後の `$(` と結合して `$$` になる。
  if inner.contains("\\") ||
    inner.has_prefix("(") ||
    source[:start_of_continuations(source, start)].has_suffix("$") {
    return false
  }
  let mut replaceable = true
  node.each_token(token => if token.kind is Comment { replaceable = false })
  node.each(child => {
    if child.kind is Redirect &&
      @ast.Redirect(child).operator() is Some({ kind: DLess | DLessDash, .. }) {
      replaceable = false
    }
  })
  replaceable && is_same_after_replacement(context, node, inner)
}

///|
/// `offset` の直前に連続する行継続の始まり。
fn start_of_continuations(source : String, offset : Int32) -> Int32 {
  let mut start = offset
  while true {
    let before = source[:start]
    if before.has_suffix("\\\n") {
      start -= 2
    } else if before.has_suffix("\\\r\n") {
      start -= 3
    } else {
      break
    }
  }
  start
}

///|
/// `$(...)` に置き換えて解析し直しても、全体が 1 つのコマンド置換で、内側のトークンが一致する。
fn is_same_after_replacement(
  context : Context,
  node : @syntax.Node,
  inner : StringView,
) -> Bool {
  let source = "$(\{inner})"
  let { dialect, .. } = context.options
  // `${ ...; }` の内側の `$(...)` では、`}x` も `}` で閉じる。
  if inner.contains("}") &&
    !@parser.parse("${ \{source}; }", dialect).errors.is_empty() {
    return false
  }
  let parsed = @parser.parse(source, dialect)
  guard parsed.errors.is_empty() &&
    parsed.root.children is [Node({ kind: SimpleCommand, .. } as command)] &&
    command.children is [Node({ kind: Word, .. } as word)] &&
    word.children is [Node({ kind: CommandSubstitution, .. } as replaced)] else {
    return false
  }
  // 開始トークンの直後を 0 として比較する。
  tokens_inside(node, node.start + 1) == tokens_inside(replaced, 2)
}

///|
fn tokens_inside(node : @syntax.Node, origin : Int32) -> Array[@syntax.Token] {
  let tokens = []
  node.each_token(token => {
    tokens.push({
      ..token,
      start: token.start - origin,
      end: token.end - origin,
    })
  })
  tokens[1:tokens.length() - 1].to_owned()
}
