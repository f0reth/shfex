///|
/// SH005: 失敗時の処理がない `cd`。
fn unchecked_cd(context : Context, node : @syntax.Node) -> Unit {
  if context.ancestors.is_empty() {
    // `--noprofile` のような長いオプションは、`set` の引数にはない。
    let options = @dialect.shebang_options(context.source).filter(option => {
      option == "--" || !option.has_prefix("--")
    })
    context.errexit = Some(
      // Bats は、テストとその準備を errexit が有効な状態で実行する。
      context.options.dialect is Bats || errexit_option(options) is Some(true),
    )
  }
  match context.command_name(node) {
    Some("set") => context.track_errexit(node)
    Some("setopt" | "unsetopt" as name) if context.options.dialect is Zsh => {
      let has_errexit = argument_texts(context.source, node).any(argument => {
        @semantic.is_option(argument, "errexit")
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
    Some("shopt") =>
      match
        @semantic.shopt_option(
          argument_texts(context.source, node),
          "inherit_errexit",
        ) {
        Some(true) =>
          if context.ancestors.length() == 1 {
            context.inherits_errexit = true
          }
        Some(false) => context.inherits_errexit = false
        None => ()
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
/// `node` をサブシェルで実行する。内側での設定の変更は、外側に影響しない。
fn Context::is_subshell(self : Context, node : @syntax.Node) -> Bool {
  node.kind
  is (Subshell
  | CommandSubstitution
  | BacktickSubstitution
  | ProcessSubstitution
  | Coproc) ||
  (match self.ancestors.last() {
    Some({ kind: List, .. } as list) => is_background(list, node)
    // 最後のコマンドは、Zsh や `lastpipe` では現在のシェルで実行する。
    Some({ kind: Pipeline, .. } as pipeline) =>
      has_following_command(pipeline, node)
    _ => false
  })
}

///|
/// `set` の引数が errexit を有効にするか無効にするか。変更しなければ None。
fn errexit_option(arguments : Array[StringView]) -> Bool? {
  @semantic.set_option(arguments, Some('e'), "errexit")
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
      substituted = self.errexit_before(parent, child)
      if substituted is None && !self.inherits_errexit {
        substituted = Some(false)
      }
    }
    child = parent
  }
  substituted.unwrap_or(is_enabled)
}

///|
/// `list` の `node` より前で、`set` が無条件に決める errexit の状態。
fn Context::errexit_before(
  self : Context,
  list : @syntax.Node,
  node : @syntax.Node,
) -> Bool? {
  let mut state = None
  for child in list.children {
    if child is Node(command) {
      if physical_equal(command, node) {
        break
      }
      if self.command_name(command) is Some("set") &&
        !is_background(list, command) &&
        errexit_option(argument_texts(self.source, command)) is Some(is_enabled) {
        state = Some(is_enabled)
      }
    }
  }
  state
}

///|
/// `set` による errexit の変更を記録する。一度でも無効化されたら、以降は判断できないとみなす。
fn Context::track_errexit(self : Context, node : @syntax.Node) -> Unit {
  match errexit_option(argument_texts(self.source, node)) {
    Some(false) => self.errexit = None
    Some(true) =>
      if self.errexit is Some(false) && self.ancestors.length() == 1 {
        self.errexit = Some(true)
      }
    None => ()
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
