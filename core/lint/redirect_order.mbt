///|
/// 記述子の行き先。
#derive(Eq)
priv enum Destination {
  /// コマンドに渡される前に、その番号の記述子が指していた先。
  Original(String)
  /// ファイル。値は、開いたリダイレクトの終わり。
  File(Int32)
}

///|
/// SH011: `2>&1 >file` の順序のリダイレクト。標準エラーはファイルに書き込まれない。
/// 後のリダイレクトが行き先を変えることがあるため、すべて適用した後の状態で判断する。
fn redirect_order(context : Context, node : @syntax.Node) -> Unit {
  // 変更した記述子の行き先。Zsh の MULTIOS では複数になる。閉じた記述子は空になる。
  let table : Map[String, Array[Destination]] = Map([])
  let destinations = descriptor => {
    table.get_or_default(descriptor, [Original(descriptor)])
  }
  // 標準エラーを元の標準出力の複製にしたリダイレクトの位置。
  let mut duplicated = None
  for child in node.children {
    guard child is Node({ kind: Redirect, .. } as child) else { continue }
    let redirect = @ast.Redirect(child)
    guard redirect.operator() is Some(operator) else { continue }
    let target = redirect
      .target()
      .map_or("", target => target.unquoted(context.source))
    let descriptor = match redirect.descriptor() {
      Some(token) => normalize_descriptor(token.text(context.source))
      None =>
        match operator.kind {
          Less | LessAnd | LessGreat | DLess | DLessDash | TLess => "0"
          _ => "1"
        }
    }
    let is_duplication = operator.kind is (GreatAnd | LessAnd)
    if is_duplication && target == "-" {
      table[descriptor] = []
      continue
    }
    // Bash の `3>&2-` は、2 を 3 に複製してから 2 を閉じる。
    let (digits, is_move) = match target {
      [.. digits, '-'] if context.options.dialect is (Bash | Bats) =>
        (digits, true)
      _ => (target[:], false)
    }
    let origin = if is_duplication &&
      digits != "" &&
      digits.iter().all(c => c.is_ascii_digit()) {
      Some(normalize_descriptor(digits))
    } else {
      None
    }
    // `2>&2` や `>&1` は行き先を変えない。
    if origin == Some(descriptor) {
      continue
    }
    if descriptor == "2" &&
      origin == Some("1") &&
      destinations("1").contains(Original("1")) {
      duplicated = Some(child.start)
    }
    let added = origin.map_or([File(child.end)], destinations)
    let changed = match operator.kind {
      AndGreat | AndDGreat => ["1", "2"]
      // `>&file` は `&>file` と同じ。
      GreatAnd if origin is None && descriptor == "1" => ["1", "2"]
      _ => [descriptor]
    }
    for descriptor in changed {
      // Zsh の MULTIOS は、2 回目以降のリダイレクトを前の行き先に追加する。
      let result = if context.options.dialect is Zsh {
        table.get_or_default(descriptor, []).copy()
      } else {
        []
      }
      for destination in added {
        if !result.contains(destination) {
          result.push(destination)
        }
      }
      table[descriptor] = result
    }
    if is_move && origin is Some(origin) {
      table[origin] = []
    }
  }
  guard duplicated is Some(start) &&
    destinations("2").contains(Original("1")) &&
    !context.is_output_captured(node) else {
    return
  }
  for destination in destinations("1") {
    if destination is File(end) && end > start {
      context.report(
        "SH011",
        Warning,
        start,
        end,
        "`2>&1` before the redirection leaves stderr on the original stdout",
      )
      break
    }
  }
}

///|
/// `02` は `2` と同じ記述子を表す。
fn normalize_descriptor(text : StringView) -> String {
  match text.trim_start(chars="0") {
    "" => "0"
    digits => digits.to_owned()
  }
}

///|
/// 標準出力がパイプやコマンド置換につながる。標準エラーだけを渡すために、
/// 意図してこの順序で書くことが多い。
fn Context::is_output_captured(self : Context, node : @syntax.Node) -> Bool {
  let mut child = node
  for ancestor in self.ancestors.rev_iter() {
    match ancestor.kind {
      CommandSubstitution
      | BacktickSubstitution
      | BraceCommandSubstitution
      | ProcessSubstitution => return true
      Pipeline if has_following_command(ancestor, child) => return true
      _ => child = ancestor
    }
  }
  false
}
