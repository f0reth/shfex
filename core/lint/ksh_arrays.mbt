///|
/// Zsh の `KSH_ARRAYS`。有効なら、添字のない `$a` は配列の先頭の要素だけになる。

///|
/// `node` が `KSH_ARRAYS` を有効にするか無効にするか。変更しなければ None。
fn ksh_arrays_option(source : String, node : @syntax.Node) -> Bool? {
  guard node.kind is SimpleCommand else { return None }
  let command = @ast.SimpleCommand(node)
  guard command.name() is Some(name) else { return None }
  let arguments = argument_texts(source, command)
  match name.literal(source) {
    Some("setopt" | "unsetopt" as name) => {
      let mut state = None
      for argument in arguments {
        if @semantic.is_option(argument, "ksharrays") {
          state = Some(name == "setopt")
        } else if @semantic.is_option(argument, "noksharrays") {
          state = Some(name == "unsetopt")
        }
      }
      state
    }
    Some("set") =>
      match @semantic.set_option(arguments, None, "ksharrays") {
        Some(is_enabled) => Some(is_enabled)
        None =>
          @semantic.set_option(arguments, None, "noksharrays").map(is_disabled => {
            !is_disabled
          })
      }
    // `-c` は、渡したコマンドの間だけ変更する。
    Some("emulate") if !arguments.contains("-c") =>
      match arguments.iter().find_first(argument => !argument.has_prefix("-")) {
        Some("sh" | "ksh") => Some(true)
        Some("zsh" | "csh") => Some(false)
        _ => None
      }
    _ => None
  }
}

///|
/// `node` の中のどこかで、`matches` を満たす `KSH_ARRAYS` の変更をする。
fn changes_ksh_arrays(
  source : String,
  node : @syntax.Node,
  matches : (Bool) -> Bool,
) -> Bool {
  (ksh_arrays_option(source, node) is Some(is_enabled) && matches(is_enabled)) ||
  node.children.any(child => {
    child is Node(child) && changes_ksh_arrays(source, child, matches)
  })
}

///|
/// `node` の子を走査する前に、`KSH_ARRAYS` の状態を更新する。
fn Context::enter_ksh_arrays(self : Context, node : @syntax.Node) -> Unit {
  guard self.uses_ksh_arrays else { return }
  if node.kind is FunctionDefinition {
    // 本体は、呼び出したときの状態で実行する。
    self.ksh_arrays = None
  } else if ksh_arrays_option(self.source, node) is Some(is_enabled) {
    self.ksh_arrays = Some(is_enabled)
  }
}

///|
/// `node` の子を走査した後に、`KSH_ARRAYS` の状態を更新する。`before` は、走査する前の状態。
fn Context::leave_ksh_arrays(
  self : Context,
  node : @syntax.Node,
  before : Bool?,
  is_subshell : Bool,
) -> Unit {
  guard self.uses_ksh_arrays else { return }
  if is_subshell ||
    (
      node.kind is FunctionDefinition &&
      !changes_ksh_arrays(self.source, node, _ => true)
    ) {
    self.ksh_arrays = before
  } else if !(node.kind is SimpleCommand) && self.ksh_arrays != before {
    // 条件分岐や関数の中の変更は、実行されるとは限らない。
    self.ksh_arrays = None
  }
}
