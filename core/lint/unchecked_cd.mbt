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
    collect_functions(context.source, node, context.calls.functions)
    context.inheritance = Inheritance::analyze(
      context.source,
      node,
      context.options.dialect,
      context.calls.functions,
    )
  }
  if node.kind is FunctionDefinition {
    context.track_definition(node)
  }
  context.track_call(node)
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
    Some("cd") => {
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
      let report = () => {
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
                edits: [
                  { start: node.end, end: node.end, text: " || \{exit}", },
                ],
              },
            ]
          },
        )
      }
      let is_enabled = context.errexit is Some(true)
      context.calls.reports.push(context.site(node, is_enabled, report))
    }
    _ => ()
  }
}

///|
/// errexit の状態。
#derive(Eq, Hash)
priv enum Errexit {
  /// 条件などで終了ステータスを使うため、`set -e` を実行しても効果がない。
  Ignored
  /// 無効だが、`set -e` を実行すれば有効になる。
  Disabled
  Enabled
}

///|
/// 関数の本体を実行し始めるときの状態。
#derive(Eq, Hash)
priv struct CallState {
  errexit : Errexit
  /// コマンド置換が errexit を引き継ぐ。
  inherits : Bool
}

///|
/// 関数の呼び出しか `cd`。errexit の状態は、関数を呼び出したときの状態のままなら None。
priv struct Site[T] {
  /// これを含む関数の名前。最上位は None。
  callers : Array[String?]
  /// 関数を呼び出すときに、コマンド置換が errexit を引き継ぐ場合の状態。
  inherited : Errexit?
  /// 引き継がない場合の状態。
  isolated : Errexit?
  /// 呼び出す関数の名前と `Inheritance` の状態か、`cd` を報告する処理。
  target : T
}

///|
/// 関数の呼び出し方。本体での errexit の効果は、呼び出すときの状態で決まる。
priv struct Calls {
  /// ファイルで定義するすべての関数。
  functions : Set[String]
  /// 走査した関数と、定義したときにコマンド置換が errexit を引き継ぐか。
  definitions : Array[(String, Bool)]
  /// 呼び出し元ごとの、関数の呼び出し。
  calls : Map[String?, Array[Site[(String, Bool?)]]]
  reports : Array[Site[() -> Unit]]
  /// リストの開始位置ごとの、直下の `set` が最後に決めた errexit の状態。
  lists : Map[Int32, Bool]
}

///|
fn Calls::new() -> Calls {
  {
    functions: Set([]),
    definitions: [],
    calls: Map([]),
    reports: [],
    lists: Map([]),
  }
}

///|
/// 関数を `caller` の状態で呼び出したときの errexit の状態。
fn[T] Site::errexit(self : Site[T], caller : CallState) -> Errexit {
  if caller.errexit is Ignored {
    return Ignored
  }
  let errexit = if caller.inherits { self.inherited } else { self.isolated }
  errexit.unwrap_or(caller.errexit)
}

///|
/// 引用符とエスケープを除いたコマンド名。
fn called_name(source : String, node : @syntax.Node) -> String? {
  guard node.kind is SimpleCommand else { return None }
  @ast.SimpleCommand(node).name().map(name => name.unquoted(source))
}

///|
fn function_names(source : String, node : @syntax.Node) -> Array[String] {
  @ast.FunctionDefinition(node).names().map(name => name.unquoted(source))
}

///|
fn collect_functions(
  source : String,
  node : @syntax.Node,
  functions : Set[String],
) -> Unit {
  if node.kind is FunctionDefinition {
    for name in function_names(source, node) {
      functions.insert(name)
    }
  }
  for child in node.children {
    if child is Node(child) {
      collect_functions(source, child, functions)
    }
  }
}

///|
/// 処理中のノードを含む、最も内側の関数の名前。最上位は None。その場で実行する名前のない関数は、外側の一部とみなす。
fn Context::enclosing_functions(self : Context) -> Array[String?] {
  for ancestor in self.ancestors.rev_iter() {
    if ancestor.kind is FunctionDefinition {
      let names = function_names(self.source, ancestor)
      if !names.is_empty() {
        return names.map(name => Some(name))
      }
    }
  }
  [None]
}

///|
fn Context::track_definition(self : Context, node : @syntax.Node) -> Unit {
  let inherits = self.inheritance.at_command(node) is Some(true)
  for name in function_names(self.source, node) {
    self.calls.definitions.push((name, inherits))
  }
}

///|
/// 関数の呼び出しなら記録する。
fn Context::track_call(self : Context, node : @syntax.Node) -> Unit {
  guard called_name(self.source, node) is Some(name) else { return }
  // Bats の `run` は、errexit を無効にして引数のコマンドを実行する。
  let is_run = self.options.dialect is Bats && name == "run"
  let callee = if is_run {
    argument_texts(self.source, node)
    .iter()
    .find_first(argument => !argument.has_prefix("-") && argument != "!")
    .map(argument => argument.to_owned())
  } else {
    Some(name)
  }
  guard callee is Some(callee) && self.calls.functions.contains(callee) else {
    return
  }
  // `set -e` より前で定義した関数からも、`set -e` の後で呼び出しうる。そのため、無効だと
  // 断定するのは、解除した可能性があるときだけにする。
  let target = (callee, self.inheritance.at_command(node))
  let site = self.site(node, self.errexit is Some(_), target)
  let site = if is_run {
    { ..site, inherited: Some(Ignored), isolated: Some(Ignored), }
  } else {
    site
  }
  for caller in site.callers {
    self.calls.calls.get_or_init(caller, () => []).push(site)
  }
}

///|
/// 呼び出し元から順に errexit の状態を求め、効果がないことがある `cd` を報告する。
fn Context::report_unchecked_cds(self : Context) -> Unit {
  let { definitions, calls, reports, .. } = self.calls
  let states : Map[String?, Set[CallState]] = Map([])
  let trace = (caller : String?, state : CallState) => {
    let queue = [(caller, state)]
    while queue.pop() is Some((caller, state)) {
      if states.get_or_init(caller, () => Set([])).insert_and_check(state) {
        for call in calls.get(caller).unwrap_or([]) {
          let (callee, inherits) = call.target
          let next = {
            errexit: call.errexit(state),
            inherits: inherits.unwrap_or(state.inherits),
          }
          queue.push((Some(callee), next))
        }
      }
    }
  }
  trace(None, { errexit: Enabled, inherits: true, })
  // 呼び出しが見つからない関数は、定義したときの状態で呼び出すものとする。
  for definition in definitions {
    let (name, inherits) = definition
    if !states.contains(Some(name)) {
      trace(Some(name), { errexit: Enabled, inherits, })
    }
  }
  for site in reports {
    let is_unchecked = site.callers.any(caller => {
      states
      .get(caller)
      .unwrap_or(Set([]))
      .iter()
      .any(state => !(site.errexit(state) is Enabled))
    })
    if is_unchecked {
      (site.target)()
    }
  }
}

///|
/// `node` をサブシェルで実行する。内側での設定の変更は、外側に影響しない。
fn is_subshell(parent : @syntax.Node?, node : @syntax.Node) -> Bool {
  node.kind
  is (Subshell
  | CommandSubstitution
  | BacktickSubstitution
  | ProcessSubstitution
  | Coproc) ||
  (match parent {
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
/// `node` での errexit の状態を求める。`is_enabled` が false なら、`node` までに有効になったとは
/// 判断できない。
fn[T] Context::site(
  self : Context,
  node : @syntax.Node,
  is_enabled : Bool,
  target : T,
) -> Site[T] {
  let state = inherits => {
    match self.local_errexit(node, inherits) {
      None if !is_enabled => Some(Disabled)
      // 以前の `set +e` が、条件分岐などを通して影響しうる。
      Some(Enabled) if self.errexit is None => Some(Disabled)
      errexit => errexit
    }
  }
  {
    callers: self.enclosing_functions(),
    inherited: state(true),
    isolated: state(false),
    target,
  }
}

///|
/// `node` を含む関数の中で決まる errexit の状態。`inherits` は、関数を呼び出すときの
/// `inherit_errexit` の状態。関数を呼び出したときの状態のままなら None。
fn Context::local_errexit(
  self : Context,
  node : @syntax.Node,
  inherits : Bool,
) -> Errexit? {
  // 最も内側のコマンド置換か、関数の本体で決まった状態。
  let mut errexit = None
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
      // その場で実行する名前のない関数は、外側の一部とみなす。
      FunctionDefinition if !function_names(self.source, parent).is_empty() =>
        break
      _ => false
    }
    // 終了ステータスを使うコマンドの内側では、`set -e` を実行しても効果がない。
    if is_status_used {
      return Some(Ignored)
    }
    if errexit is None && parent.kind is List {
      let is_enabled = match self.ancestors[:i] {
        [
          ..,
          {
            kind: CommandSubstitution
            | BacktickSubstitution
            | BraceCommandSubstitution,
            ..
          } as substitution,
        ] =>
          match self.calls.lists.get(parent.start) {
            None if !self.inheritance
              .at_substitution(substitution)
              .unwrap_or(inherits) => Some(false)
            is_enabled => is_enabled
          }
        [.., { kind: FunctionDefinition, .. }, _] =>
          self.calls.lists.get(parent.start)
        _ => None
      }
      errexit = is_enabled.map(is_enabled => {
        if is_enabled {
          Enabled
        } else {
          Disabled
        }
      })
    }
    child = parent
  }
  errexit
}

///|
/// `set` による errexit の変更を記録する。一度でも無効化されたら、以降は判断できないとみなす。
fn Context::track_errexit(self : Context, node : @syntax.Node) -> Unit {
  let option = errexit_option(argument_texts(self.source, node))
  if option is Some(is_enabled) &&
    self.ancestors.last() is Some({ kind: List, .. } as list) &&
    !is_background(list, node) {
    self.calls.lists[list.start] = is_enabled
  }
  match option {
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
/// 制御構文の条件か本体。
fn is_block(node : @syntax.Node) -> Bool {
  node.kind is (List | DoGroup | BraceGroup)
}

///|
/// `if`、`elif`、`while`、`until` の条件。後ろに本体が続く。
fn is_condition(children : Array[@syntax.Element], list : @syntax.Node) -> Bool {
  let lists = children.filter(child => child is Node(child) && is_block(child))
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
