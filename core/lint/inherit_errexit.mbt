///|
/// Bash の `inherit_errexit`。無効なら、コマンド置換は errexit を引き継がない。
///
/// 実行順に状態を追い、関数の呼び出しには、その関数が戻った後に残る変更を反映する。関数が未定義なら
/// 同じ名前のコマンドを実行するため、定義済みとは限らない関数も追う。`inherit_errexit` の状態は
/// 次の 3 つで、実行の経路によって異なるときは、最も下のものとする。
///
/// - `Some(true)`: 必ず有効。
/// - `None`: 関数を呼び出したときの状態のまま。
/// - `Some(false)`: 無効か、判断できない。

///|
priv struct Inheritance {
  /// 記録がない位置の状態。
  default : Bool?
  /// 単純なコマンドを実行するときと、関数を定義するときの状態。キーは開始位置。
  commands : Map[Int32, Bool?]
  /// コマンド置換を始めるときの状態。キーは開始位置。
  substitutions : Map[Int32, Bool?]
}

///|
/// どこでも変更しなければ、状態は常に `is_inherited`。
fn Inheritance::constant(is_inherited : Bool) -> Inheritance {
  { default: Some(is_inherited), commands: Map([]), substitutions: Map([]), }
}

///|
fn Inheritance::at_command(self : Inheritance, node : @syntax.Node) -> Bool? {
  self.commands.get(node.start).unwrap_or(self.default)
}

///|
fn Inheritance::at_substitution(
  self : Inheritance,
  node : @syntax.Node,
) -> Bool? {
  self.substitutions.get(node.start).unwrap_or(self.default)
}

///|
/// `functions` は、ファイルで定義するすべての関数の名前。
fn Inheritance::analyze(
  source : String,
  root : @syntax.Node,
  dialect : @syntax.Dialect,
  functions : Set[String],
) -> Inheritance {
  // 他の方言では、常に引き継ぐ。
  guard dialect is (Bash | Bats) else { return Inheritance::constant(true) }
  guard changes_inheritance(source, root) else {
    return Inheritance::constant(false)
  }
  let bodies = collect_bodies(source, root, functions)
  let relevant = relevant_functions(bodies)
  let walker = {
    source,
    bodies,
    relevant,
    reachable: Map([]),
    summaries: Map([]),
    queue: [],
    queued: Set([]),
    is_recording: false,
    result: Inheritance::constant(false),
    loops: Map([]),
    context: { name: None, undefined: relevant, },
    state: State::no_path(),
    jumped: State::no_path(),
  }
  walker.summarize(root)
  walker.record_states(root)
  walker.result
}

///|
/// `node` が `inherit_errexit` を有効にするか無効にするか。変更しなければ None。
fn inheritance_option(source : String, node : @syntax.Node) -> Bool? {
  guard called_name(source, node) is Some("shopt") else { return None }
  @semantic.shopt_option(argument_texts(source, node), "inherit_errexit")
}

///|
fn changes_inheritance(source : String, node : @syntax.Node) -> Bool {
  inheritance_option(source, node) is Some(_) ||
  node.children.any(child => {
    child is Node(child) && changes_inheritance(source, child)
  })
}

///|
fn lower_option(a : Bool?, b : Bool?) -> Bool? {
  match (a, b) {
    (Some(false), _) | (_, Some(false)) => Some(false)
    (None, _) | (_, None) => None
    _ => Some(true)
  }
}

///|
/// 走査中の位置での状態。
#derive(Eq, Hash)
priv struct State {
  /// `inherit_errexit` の状態。
  option : Bool?
  /// 定義済みとは限らない関数。
  undefined : @sorted_set.SortedSet[String]
}

///|
/// どの経路も通らない位置の状態。合流しても、相手の状態を変えない。
fn State::no_path() -> State {
  { option: Some(true), undefined: @sorted_set.empty(), }
}

///|
/// 2 つの経路が合流した後の状態。
fn State::lower(self : State, other : State) -> State {
  {
    option: lower_option(self.option, other.option),
    undefined: self.undefined.union(other.undefined),
  }
}

///|
/// 走査の単位。同じ関数でも、呼び出すときに未定義の関数が違えば、影響も異なる。
#derive(Eq, Hash)
priv struct CallContext {
  /// 最上位は None。
  name : String?
  /// 呼び出すときに、定義済みとは限らない関数。関数の本体では、`reachable` のものに限る。
  undefined : @sorted_set.SortedSet[String]
}

///|
priv struct Summary {
  /// 関数から戻った後の状態。
  mut after : State
  /// 結果を使う呼び出し元。
  callers : Set[CallContext]
}

///|
/// 1 つの関数を区別して走査する数の上限。超えた分は、すべての関数が定義済みとは限らないとみなす。
/// 条件分岐での定義の組み合わせによって、走査する回数が指数関数的に増えないようにする。
const MAX_CONTEXTS = 16

///|
priv struct InheritanceWalker {
  source : String
  bodies : Map[String, FunctionBodies]
  /// 呼び出しが状態を変えうる関数。
  relevant : @sorted_set.SortedSet[String]
  /// `relevant` の関数から、直接か間接に呼び出すか定義する `relevant` の関数。
  reachable : Map[String, @sorted_set.SortedSet[String]]
  /// `relevant` の関数の影響。キーは、名前と、呼び出すときに定義済みとは限らない関数。
  summaries : Map[String, Map[@sorted_set.SortedSet[String], Summary]]
  /// これから走査するもの。
  queue : Array[CallContext]
  queued : Set[CallContext]
  /// 影響がすべて決まり、`result` に記録する。
  mut is_recording : Bool
  result : Inheritance
  /// ループの開始位置と入るときの状態ごとの、抜けるときの `state` と `jumped`。入れ子のループを
  /// 走査する回数が、段数に対して指数関数的に増えないようにする。
  loops : Map[(Int32, State), (State, State)]
  mut context : CallContext
  mut state : State
  /// 走査中の関数かループを、`return`、`break`、`continue` で抜けるときの状態。
  mut jumped : State
}

///|
fn InheritanceWalker::record(
  self : InheritanceWalker,
  states : Map[Int32, Bool?],
  node : @syntax.Node,
) -> Unit {
  if self.is_recording {
    // ループと関数の中は、繰り返し走査する。
    states[node.start] = lower_option(
      states.get(node.start).unwrap_or(Some(true)),
      self.state.option,
    )
  }
}

///|
fn InheritanceWalker::walk(
  self : InheritanceWalker,
  parent : @syntax.Node?,
  node : @syntax.Node,
) -> Unit {
  let { state, jumped, .. } = self
  match node.kind {
    CommandSubstitution | BacktickSubstitution | BraceCommandSubstitution =>
      self.record(self.result.substitutions, node)
    _ => ()
  }
  match node.kind {
    SimpleCommand => self.walk_simple_command(node)
    AndOr => self.walk_alternatives(node)
    // 最後のコマンドを現在のシェルで実行するかは、`lastpipe` で決まる。
    Pipeline => self.walk_alternatives(node)
    IfClause => self.walk_if(node)
    CaseClause => self.walk_case(node)
    ForClause
    | SelectClause
    | ArithmeticForClause
    | WhileClause
    | UntilClause => self.walk_loop(node)
    // 本体は、呼び出しごとに走査する。
    FunctionDefinition => {
      self.record(self.result.commands, node)
      self.state = {
        ..state,
        undefined: function_names(self.source, node).fold(
          init=state.undefined,
          (undefined, name) => undefined.remove(name),
        ),
      }
    }
    // テストは、ファイル全体を読み込んだ後に実行する。
    TestDefinition => {
      self.state = { ..state, undefined: @sorted_set.empty(), }
      self.walk_children(node)
    }
    _ => self.walk_children(node)
  }
  // Bats は、テストを別のプロセスで実行する。
  if is_subshell(parent, node) || node.kind is TestDefinition {
    self.state = state
    self.jumped = jumped
  }
}

///|
fn InheritanceWalker::walk_children(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  for child in node.children {
    if child is Node(child) {
      self.walk(Some(node), child)
    }
  }
}

///|
fn InheritanceWalker::walk_simple_command(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  // 引数の展開は、コマンドの実行より先に終わる。
  self.walk_children(node)
  self.record(self.result.commands, node)
  guard called_name(self.source, node) is Some(name) else { return }
  let called = if self.relevant.contains(name) {
    Some(self.call(name))
  } else {
    None
  }
  if called is Some(after) && !self.state.undefined.contains(name) {
    self.state = after
    return
  }
  if name is ("return" | "break" | "continue") {
    self.jumped = self.jumped.lower(self.state)
  } else if inheritance_option(self.source, node) is Some(is_enabled) {
    self.state = { ..self.state, option: Some(is_enabled), }
  }
  if called is Some(after) {
    // 関数が未定義なら、同じ名前のコマンドを実行する。
    self.state = self.state.lower(after)
  }
}

///|
/// 定義済みの関数 `name` を現在の状態で呼び出し、戻った後の状態を返す。影響が決まっていなければ、
/// 走査を予約する。
fn InheritanceWalker::call(self : InheritanceWalker, name : String) -> State {
  // 本体を実行するなら、その関数は定義済み。
  let reachable = self.reachable[name].remove(name)
  let undefined = self.state.undefined.intersection(reachable)
  let summaries = self.summaries[name]
  let key = if summaries.contains(undefined) ||
    summaries.length() < MAX_CONTEXTS {
    undefined
  } else {
    reachable
  }
  let context = { name: Some(name), undefined: key, }
  if self.is_recording || !summaries.contains(key) {
    self.enqueue(context)
  }
  let summary = summaries.get_or_init(key, () => {
    after: State::no_path(),
    callers: Set([]),
  })
  summary.callers.insert(self.context)
  let { option, undefined: remaining, } = summary.after
  {
    option: if option is Some(_) {
      option
    } else {
      self.state.option
    },
    undefined: self.state.undefined
    .remove(name)
    .difference(undefined.difference(remaining)),
  }
}

///|
/// 最初のコマンドは必ず実行し、残りは実行するとは限らない。
fn InheritanceWalker::walk_alternatives(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  let mut is_first = true
  for child in node.children {
    if child is Node(child) {
      let before = self.state
      self.walk(Some(node), child)
      if !is_first {
        self.state = before.lower(self.state)
      }
      is_first = false
    }
  }
}

///|
fn InheritanceWalker::walk_if(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  let mut after = State::no_path()
  for child in node.children {
    guard child is Node(child) else { continue }
    if is_condition(node.children, child) {
      self.walk(Some(node), child)
    } else if is_block(child) {
      let before = self.state
      self.walk(Some(node), child)
      after = after.lower(self.state)
      self.state = before
    } else {
      self.walk(Some(node), child)
    }
  }
  let has_else = @ast.IfClause(node).else_body() is Some(_)
  self.state = if has_else { after } else { after.lower(self.state) }
}

///|
fn InheritanceWalker::walk_case(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  let mut after = self.state
  let mut before = self.state
  let mut has_items = false
  for child in node.children {
    guard child is Node(child) else { continue }
    if child.kind is CaseItem {
      if !has_items {
        // どの項目にも一致しないこともある。
        before = self.state
        after = before
        has_items = true
      }
      self.walk(Some(node), child)
      after = after.lower(self.state)
      // `;&` と `;;&` は、次の項目に続く。
      self.state = if @ast.CaseItem(child).terminator()
        is Some({ kind: SemiAnd | SemiSemiAnd, .. }) {
        before.lower(self.state)
      } else {
        before
      }
    } else {
      self.walk(Some(node), child)
    }
  }
  if has_items {
    self.state = after
  }
}

///|
fn InheritanceWalker::walk_loop(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> Unit {
  let { jumped, .. } = self
  let key = (node.start, self.state)
  let (state, inner_jumped) = match self.loops.get(key) {
    Some(result) => result
    None => {
      let result = self.converge_loop(node)
      self.loops[key] = result
      result
    }
  }
  self.state = state
  // `return` と `break 2` は、外側も抜ける。
  self.jumped = jumped.lower(inner_jumped)
}

///|
/// 状態が変わらなくなるまでループを走査し、抜けるときの `state` と `jumped` を返す。
fn InheritanceWalker::converge_loop(
  self : InheritanceWalker,
  node : @syntax.Node,
) -> (State, State) {
  let body = node.children
    .rev_iter()
    .find_first(child => child is Node(child) && is_block(child))
  for ;; {
    let before = self.state
    let mut after = before
    self.jumped = State::no_path()
    for child in node.children {
      guard child is Node(node_child) else { continue }
      if body is Some(Node(body)) && physical_equal(body, node_child) {
        // 条件か単語の一覧を評価した後に、ループを終える。
        after = self.state
      }
      self.walk(Some(node), node_child)
    }
    // 本体での変更は、次の繰り返しに影響する。
    let next = before.lower(self.state).lower(self.jumped)
    if next == before {
      return (after.lower(self.jumped), self.jumped)
    }
    self.state = next
  }
}

///|
/// 同じ名前の関数の定義。どの定義を呼び出すかは追わず、すべてを合流させる。
priv struct FunctionBodies {
  nodes : Array[@syntax.Node]
  /// 本体で呼び出すか、定義する関数の名前。
  links : Set[String]
  /// 本体に `inherit_errexit` を変更するコマンドがある。
  mut changes_option : Bool
}

///|
fn collect_bodies(
  source : String,
  root : @syntax.Node,
  functions : Set[String],
) -> Map[String, FunctionBodies] {
  let result : Map[String, FunctionBodies] = Map([])
  fn collect(node : @syntax.Node, enclosing : Array[FunctionBodies]) {
    let mut inner = enclosing
    if node.kind is FunctionDefinition {
      inner = []
      for name in function_names(source, node) {
        let bodies = result.get_or_init(name, () => {
          nodes: [],
          links: Set([]),
          changes_option: false,
        })
        bodies.nodes.push(node)
        inner.push(bodies)
        for outer in enclosing {
          outer.links.insert(name)
        }
      }
    } else if called_name(source, node) is Some(name) {
      let is_function = functions.contains(name)
      let changes_option = inheritance_option(source, node) is Some(_)
      for bodies in enclosing {
        if is_function {
          bodies.links.insert(name)
        }
        if changes_option {
          bodies.changes_option = true
        }
      }
    }
    for child in node.children {
      if child is Node(child) {
        collect(child, inner)
      }
    }
  }

  collect(root, [])
  result
}

///|
/// 呼び出しが状態を変えうる関数。`inherit_errexit` を変更するか、状態に影響するコマンドと同じ名前の
/// 関数と、それらを直接か間接に、呼び出すか定義する関数。
fn relevant_functions(
  bodies : Map[String, FunctionBodies],
) -> @sorted_set.SortedSet[String] {
  let users : Map[String, Array[String]] = Map([])
  let stack = []
  for name, body in bodies {
    if body.changes_option ||
      name is ("shopt" | "return" | "break" | "continue") {
      stack.push(name)
    }
    for link in body.links {
      users.get_or_init(link, () => []).push(name)
    }
  }
  let relevant = Set([])
  while stack.pop() is Some(name) {
    if relevant.insert_and_check(name) {
      stack.append(users.get(name).unwrap_or([]))
    }
  }
  @sorted_set.from_iter(relevant.iter())
}

///|
fn InheritanceWalker::enqueue(
  self : InheritanceWalker,
  context : CallContext,
) -> Unit {
  if self.queued.insert_and_check(context) {
    self.queue.push(context)
  }
}

///|
/// `reachable` を求める。`order` は呼び出し先から順に並ぶため、再帰がなければ 2 周で終わる。
fn InheritanceWalker::collect_reachable(
  self : InheritanceWalker,
  order : Array[String],
) -> Unit {
  let mut is_changed = true
  while is_changed {
    is_changed = false
    for name in order {
      let before = self.reachable.get(name).unwrap_or(@sorted_set.empty())
      let mut after = before
      for link in self.bodies[name].links {
        if self.relevant.contains(link) {
          after = self.reachable
            .get(link)
            .unwrap_or(@sorted_set.empty())
            .union(after)
            .insert(link)
        }
      }
      self.reachable[name] = after
      is_changed = is_changed || after.length() != before.length()
    }
  }
}

///|
/// すべての呼び出しの影響を求める。影響が変わった関数の呼び出し元だけを走査し直す。呼び出し先から
/// 順に始めるため、すべての関数が定義済みで再帰もなければ、本体の走査は 1 回で済む。
fn InheritanceWalker::summarize(
  self : InheritanceWalker,
  root : @syntax.Node,
) -> Unit {
  let order = callees_first(self.bodies).filter(name => {
    self.relevant.contains(name)
  })
  self.collect_reachable(order)
  for name in order {
    let undefined = @sorted_set.empty()
    self.summaries[name] = Map([
      (undefined, { after: State::no_path(), callers: Set([]), }),
    ])
    self.enqueue({ name: Some(name), undefined, })
  }
  self.enqueue({ name: None, undefined: self.relevant, })
  for head = 0; head < self.queue.length(); head = head + 1 {
    let context = self.queue[head]
    self.queued.remove(context)
    let after = self.walk_context(root, context)
    guard context.name is Some(name) else { continue }
    let summary = self.summaries[name][context.undefined]
    let next = summary.after.lower(after)
    if next != summary.after {
      summary.after = next
      for caller in summary.callers {
        self.enqueue(caller)
      }
    }
  }
}

///|
/// 最上位から実際に呼び出しうるものを走査し、状態を記録する。
fn InheritanceWalker::record_states(
  self : InheritanceWalker,
  root : @syntax.Node,
) -> Unit {
  self.is_recording = true
  self.queue.clear()
  self.queued.clear()
  let recorded = Set([])
  let mut head = 0
  let drain = () => {
    while head < self.queue.length() {
      let context = self.queue[head]
      head += 1
      ignore(self.walk_context(root, context))
      if context.name is Some(name) {
        recorded.insert(name)
      }
    }
  }
  self.enqueue({ name: None, undefined: self.relevant, })
  drain()
  // 最上位からの呼び出しが見つからない関数は、すべての関数を定義した後に呼び出すものとする。
  for name in self.bodies.keys() {
    if !recorded.contains(name) {
      self.enqueue({ name: Some(name), undefined: @sorted_set.empty(), })
      drain()
    }
  }
}

///|
/// 再帰を除いて、呼び出し先が呼び出し元より先になる順序。呼び出しが長く連なってもスタックが
/// あふれないよう、再帰せずに求める。
fn callees_first(bodies : Map[String, FunctionBodies]) -> Array[String] {
  let order = []
  let visited = Set([])
  for name in bodies.keys() {
    let stack = [(name, false)]
    while stack.pop() is Some((name, is_done)) {
      if is_done {
        order.push(name)
      } else if visited.insert_and_check(name) {
        stack.push((name, true))
        for link in bodies[name].links {
          stack.push((link, false))
        }
      }
    }
  }
  order
}

///|
/// 最上位か関数の本体を走査し、終えた後の状態を返す。関数の本体は、呼び出したときの状態から始まる。
fn InheritanceWalker::walk_context(
  self : InheritanceWalker,
  root : @syntax.Node,
  context : CallContext,
) -> State {
  // 前回の結果は、呼び出す関数の影響が変わると使えない。
  self.loops.clear()
  self.context = context
  let { name, undefined, } = context
  let mut after = State::no_path()
  let walk = (option, visit : () -> Unit) => {
    self.state = { option, undefined, }
    self.jumped = State::no_path()
    visit()
    after = after.lower(self.state).lower(self.jumped)
  }
  match name {
    None => walk(Some(false), () => self.walk(None, root))
    Some(name) =>
      for node in self.bodies[name].nodes {
        walk(None, () => self.walk_children(node))
      }
  }
  after
}
