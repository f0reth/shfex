///|
/// SH005: 失敗時の処理がない `cd`。
fn unchecked_cd(context : Context, node : @syntax.Node) -> Unit {
  if context.ancestors.is_empty() {
    context.errexit = Some(
      // Bats は、テストとその準備を errexit が有効な状態で実行する。
      context.options.dialect is Bats ||
      @dialect.shebang_options(context.source).any(option => {
        is_errexit(option, '-')
      }),
    )
  }
  match context.command_name(node) {
    Some("set") => context.track_errexit(node)
    Some("setopt" | "unsetopt" as name) if context.options.dialect is Zsh => {
      let has_errexit = @ast.SimpleCommand(node)
        .arguments()
        .any(word => {
          let option = context.text(word).to_owned().to_lower()
          option.replace_all(old="_", new="") == "errexit"
        })
      if has_errexit {
        // 関数の中などで変更すると、以降の状態は判断できない。
        context.errexit = if name == "setopt" &&
          context.errexit is Some(_) &&
          context.ancestors.length() == 1 {
          Some(true)
        } else {
          None
        }
      }
    }
    // Bash は、これがなければコマンド置換の中で errexit を解除する。
    Some("shopt") if context.ancestors.length() == 1 => {
      let texts = @ast.SimpleCommand(node)
        .arguments()
        .map(word => context.text(word))
      if texts is ["-s", ..] && texts.contains("inherit_errexit") {
        context.inherits_errexit = true
      }
    }
    Some("cd") if !context.exits_on_failure(node) => {
      let arguments = @ast.SimpleCommand(node).arguments()
      // `cd /` は失敗しない。
      if arguments is [.. options, argument] &&
        context.text(argument) == "/" &&
        options.all(option => context.text(option).has_prefix("-")) {
        return
      }
      guard context.unhandled_exit(node) is Some(exit) else { return }
      // `a && cd b` に `||` を加えると、`a` の失敗でも終了してしまう。
      let is_chained = context.ancestors.last() is Some({ kind: AndOr, .. })
      context.report(
        "SH005",
        Warning,
        node.start,
        node.end,
        "the following commands run in the wrong directory if `cd` fails",
        fixes=if is_chained {
          []
        } else {
          [
            {
              title: "Add `|| \{exit}`",
              safe: false,
              edits: [{ start: node.end, end: node.end, text: " || \{exit}", }],
            },
          ]
        },
      )
    }
    _ => ()
  }
}

///|
/// `-e` のような 1 文字のオプションの並びが errexit を含む。`sign` は `-` か `+`。
fn is_errexit(option : StringView, sign : UInt16) -> Bool {
  option.length() > 1 &&
  option[0] == sign &&
  option[1] != sign &&
  option.contains("e")
}

///|
/// `node` が失敗すると、errexit によって後続のコマンドが実行されないと判断できる。
fn Context::exits_on_failure(self : Context, node : @syntax.Node) -> Bool {
  guard self.errexit is Some(is_enabled) else { return false }
  // 最も内側のコマンド置換で決まった状態。
  let mut substituted = None
  let mut child = node
  for i = self.ancestors.length() - 1; i >= 0; i = i - 1 {
    let parent = self.ancestors[i]
    let is_status_used = match parent.kind {
      AndOr => has_following_command(parent, child)
      Pipeline =>
        @ast.Pipeline::Pipeline(parent)
        .prefixes()
        .any(token => token.text(self.source) == "!")
      IfClause | WhileClause | UntilClause =>
        is_condition(parent.children, child)
      _ => false
    }
    // 終了ステータスを使うコマンドの内側では、`set -e` を実行しても効果がない。
    if is_status_used {
      return false
    }
    if substituted is None &&
      parent.kind is List &&
      i > 0 &&
      self.ancestors[i - 1].kind
      is (CommandSubstitution | BacktickSubstitution | BraceCommandSubstitution) {
      if self.sets_errexit_before(parent, child) {
        substituted = Some(true)
      } else if !self.inherits_errexit {
        substituted = Some(false)
      }
    }
    child = parent
  }
  substituted.unwrap_or(is_enabled)
}

///|
/// `list` の `node` より前で、`set -e` が無条件に実行される。
fn Context::sets_errexit_before(
  self : Context,
  list : @syntax.Node,
  node : @syntax.Node,
) -> Bool {
  for child in list.children {
    if child is Node(command) {
      if physical_equal(command, node) {
        break
      }
      if self.command_name(command) is Some("set") &&
        self.changes_errexit(command, '-') {
        return true
      }
    }
  }
  false
}

///|
/// `set` の引数が errexit を変更する。`sign` は、有効化なら `-`、無効化なら `+`。
fn Context::changes_errexit(
  self : Context,
  node : @syntax.Node,
  sign : UInt16,
) -> Bool {
  let texts = @ast.SimpleCommand(node).arguments().map(word => self.text(word))
  for i, text in texts {
    if text == "--" {
      break
    }
    let is_named = text == "errexit" &&
      i > 0 &&
      texts[i - 1].has_suffix("o") &&
      texts[i - 1][0] == sign
    if is_errexit(text, sign) || is_named {
      return true
    }
  }
  false
}

///|
/// `set` による errexit の変更を記録する。一度でも無効化されたら、以降は判断できないとみなす。
fn Context::track_errexit(self : Context, node : @syntax.Node) -> Unit {
  if self.changes_errexit(node, '+') {
    self.errexit = None
  } else if self.errexit is Some(false) &&
    self.ancestors.length() == 1 &&
    self.changes_errexit(node, '-') {
    self.errexit = Some(true)
  }
}

///|
/// 失敗しても後続のコマンドが実行されるなら、処理を中止するコマンド。
///
/// `||` や `&&`、条件式などで終了ステータスを使う場合と、最後のコマンドとして呼び出し側に
/// 返す場合は None。
fn Context::unhandled_exit(self : Context, node : @syntax.Node) -> String? {
  let mut child = node
  for i = self.ancestors.length() - 1; i >= 0; i = i - 1 {
    let parent = self.ancestors[i]
    let is_last = !has_following_command(parent, child)
    match parent.kind {
      // パイプラインの各コマンドはサブシェルで動き、`!` は終了ステータスを使う。
      Pipeline | Coproc => return None
      AndOr if !is_last => return None
      List => {
        if is_background(parent, child) {
          return None
        }
        if !is_last {
          return Some(self.exit_command())
        }
        let is_result_used = match self.ancestors[:i] {
          [
            ..,
            { kind: FunctionDefinition | TestDefinition, .. },
            { kind: BraceGroup, .. },
          ] => true
          [.., { kind, children, .. }] =>
            match kind {
              Subshell
              | CommandSubstitution
              | BacktickSubstitution
              | BraceCommandSubstitution
              | ProcessSubstitution
              | WhileClause
              | UntilClause => true
              IfClause => is_condition(children, parent)
              // ループの本体では、次の繰り返しが続く。
              DoGroup => return Some(self.exit_command())
              _ => false
            }
          [] => true
        }
        if is_result_used {
          return None
        }
      }
      _ => ()
    }
    child = parent
  }
  None
}

///|
fn is_same(child : @syntax.Element, node : @syntax.Node) -> Bool {
  child is Node(child) && physical_equal(child, node)
}

///|
/// `parent` の子のうち `node` より後ろのもの。子が多いリストでも遅くならないよう、位置で探す。
fn following(
  parent : @syntax.Node,
  node : @syntax.Node,
) -> ArrayView[@syntax.Element] {
  let children = parent.children
  let mut low = 0
  let mut high = children.length()
  while low < high {
    let middle = (low + high) / 2
    if children[middle].start() < node.start {
      low = middle + 1
    } else {
      high = middle
    }
  }
  // 空のノードは、次の要素と開始位置が同じになる。
  while !is_same(children[low], node) {
    low += 1
  }
  children[low + 1:]
}

///|
fn has_following_command(parent : @syntax.Node, node : @syntax.Node) -> Bool {
  following(parent, node).any(child => {
    child is Node(child) && @ast.Command::from_node(child) is Some(_)
  })
}

///|
fn is_background(list : @syntax.Node, node : @syntax.Node) -> Bool {
  for child in following(list, node) {
    match child {
      Token({ kind: And, .. }) => return true
      Token({ kind: Semi | Newline, .. }) | Node(_) => return false
      _ => ()
    }
  }
  false
}

///|
/// `if`、`elif`、`while`、`until` の条件。後ろに本体が続く。
fn is_condition(children : Array[@syntax.Element], list : @syntax.Node) -> Bool {
  let lists = children.filter(child => {
    child is Node({ kind: List | DoGroup | BraceGroup, .. })
  })
  match lists.search_by(child => is_same(child, list)) {
    Some(i) => i % 2 == 0 && i + 1 < lists.length()
    None => false
  }
}

///|
/// 関数と、他のシェルから読み込まれるファイルなら `return`、それ以外なら `exit`。
fn Context::exit_command(self : Context) -> String {
  for ancestor in self.ancestors.rev_iter() {
    match ancestor.kind {
      FunctionDefinition | TestDefinition => return "return"
      Subshell
      | CommandSubstitution
      | BacktickSubstitution
      | ProcessSubstitution => return "exit"
      _ => ()
    }
  }
  if self.is_sourced {
    "return"
  } else {
    "exit"
  }
}
