///|
/// 変数とスコープの解析。`source` で読み込むファイルも含めて、変数の参照と代入を集める。
///
/// シェルの変数は動的スコープで、関数のローカル変数は、そこから呼び出す関数でも見える。
/// 静的に決まらない書き方があれば `is_opaque` とし、変数の有無を断定しない。

///|
#derive(Eq, Hash)
enum Access {
  Read
  /// 未設定でもよい参照（`${x:-}` など）。
  Optional
  /// `unset` の対象。値は参照しない。
  Unset
  /// `unset 'a[k]'` の対象。変数は残る。
  UnsetElement
  /// 参照かもしれない名前（単一引用符の中の `$x` や、引数に渡した `x` など）。
  Mention
  Write
  /// 使わないこともある代入（`read` と `for` の変数など）。
  Placeholder
  /// 代入か宣言かもしれない引数（`$keyword x=1` など）。SH018 では、代入とは断定しない。
  /// 値は `Collector::dynamic_arguments` の番号。
  Possible(Int32)
  /// 値のない宣言（`local x`）。
  Declare
  /// コマンドに渡す環境変数（`x=1 cmd`）。
  Environment
}

///|
/// 変数の型。Zsh では、引用しない `$name` が展開される引数の数を左右する。
#derive(Eq, Hash)
pub(all) enum Shape {
  Scalar
  Array
  Associative
  /// `Array` か `Associative`。どちらかは、実行順によって決まる。
  AnyArray
  Unknown
}

///|
pub struct Reference {
  name : String
  /// 読み込んだファイルの参照では、対象のファイルで読み込むコマンドの範囲。
  start : Int32
  end : Int32
  priv access : Access
  /// 代入か宣言が決める型。型を変えなければ None。
  priv shape : Shape?
  /// 代入する文字列。静的に決まらなければ None。
  priv value : String?
  /// 属する関数。`Program::routines` の番号。
  priv routine : Int32
  /// 同じ関数の中で、これを含む最も内側のパイプラインの終わり。なければ -1。
  /// `lastpipe` が有効なら、最後のコマンドはパイプラインに含めない。
  priv pipeline_end : Int32
  /// 同じ関数の中で、これを含む最も内側の `( )`、置換、バックグラウンドのコマンドの範囲。
  priv subshell : (Int32, Int32)?
  /// 同じ関数の中で、これを含む最も内側の、条件分岐、ループ、`&&` と `||` のコマンドの範囲。
  /// 範囲の外側では、実行済みとは限らない。
  priv branch : (Int32, Int32)?
  /// `routine` で宣言済みのローカル変数を必ず指し、外側の同名の変数を指さない。
  priv is_local : Bool
  /// `source` で読み込んだファイルの参照。報告の対象ではない。
  priv is_included : Bool
}

///|
/// 関数、Bats のテスト、ファイルの最上位、または環境変数を渡すコマンド（`x=1 cmd`）。
priv struct Routine {
  /// ローカル変数。コマンドでは、渡す環境変数。
  locals : Set[String]
  /// 走査中の位置で、必ず宣言済みのローカル変数。
  declared : Array[String]
  /// 呼び出す可能性がある名前。関数ではないものも含む。最上位では集めない。
  calls : Set[String]
  /// コマンド名が展開で決まるため、どの関数も呼び出しうる。
  mut calls_anything : Bool
  /// 本体を実行すると、`lastpipe` が有効になる。呼び出す関数の効果は含まない。
  mut enables_lastpipe : Bool
  /// 本体を実行すると、ジョブ制御が無効になる。呼び出す関数の効果は含まない。
  mut disables_monitor : Bool
}

///|
/// パイプラインの最後のコマンドを、現在のシェルで実行するかを決めるオプション。
#derive(Eq, Hash)
priv struct ShellOptions {
  is_lastpipe : Bool
  /// ジョブ制御。有効なら、`lastpipe` は効果がない。
  is_monitor : Bool
}

///|
pub struct Program {
  priv dialect : @syntax.Dialect
  /// 先頭は最上位。
  priv routines : Array[Routine]
  priv functions : Map[String, Array[Int32]]
  /// これまでに走査した関数の定義の数。
  priv mut definitions : Int32
  /// 読み込むファイルも含む参照。ほぼ実行順で、代入は値の中の参照より後に置く。
  priv references : Array[Reference]
  priv exported : Set[String]
  priv mut exports_all : Bool
  /// 走査中の位置での状態。
  priv mut options : ShellOptions
  /// どこかで `lastpipe` を有効にしている。
  priv mut has_lastpipe : Bool
  priv mut is_opaque : Bool
  /// 内容がまだ渡されていないファイル。加えると、結果は減りうる。
  missing : Array[String]
  /// 最上位に定義と設定しかなく、他のファイルから読み込まれるとみなせる。
  is_library : Bool
}

///|
/// `caller` から呼び出される可能性がある関数。最上位は呼び出されない。
fn Program::reachable(self : Program, caller : Routine) -> Array[Bool] {
  let reached = Array::make(self.routines.length(), false)
  let queue = [caller]
  while queue.pop() is Some({ calls, calls_anything, .. }) {
    if calls_anything {
      return Array::makei(reached.length(), index => index != GLOBAL)
    }
    for name in calls {
      for callee in self.functions.get(name).unwrap_or([]) {
        if !reached[callee] {
          reached[callee] = true
          queue.push(self.routines[callee])
        }
      }
    }
  }
  reached
}

///|
/// 最上位を表す、変数の持ち主。
const GLOBAL : Int32 = 0

///|
/// 変数がローカル変数ならその関数、そうでなければ `GLOBAL`。
fn Program::owner(self : Program, reference : Reference) -> Int32 {
  if self.routines[reference.routine].locals.contains(reference.name) {
    reference.routine
  } else {
    GLOBAL
  }
}

///|
/// 変数の持ち主から見える関数。同じ持ち主の探索は 1 回だけにする。
fn Program::visibility(self : Program) -> (Int32, Int32) -> Bool {
  let known : Map[Int32, Array[Bool]] = Map([])
  (owner, routine) => {
    owner == GLOBAL ||
    owner == routine ||
    known.get_or_init(owner, () => self.reachable(self.routines[owner]))[routine]
  }
}

///|
/// `definition` での代入か宣言が、同じ名前の `read` の値になりうる。
fn Program::reaches(
  self : Program,
  is_visible : (Int32, Int32) -> Bool,
  definition : Reference,
  read : Reference,
) -> Bool {
  let owner = self.owner(definition)
  if read.is_local && read.routine != owner {
    // 呼び出し先での代入は、呼び出し元のローカル変数に届く。
    owner == GLOBAL && is_visible(read.routine, definition.routine)
  } else {
    is_visible(owner, read.routine)
  }
}

///|
/// 対象のファイルの `start` にある参照。
fn Program::read_at(self : Program, start : Int32) -> Reference? {
  self.references
  .iter()
  .find_first(reference => {
    !reference.is_included &&
    reference.start == start &&
    reference.access is (Read | Optional)
  })
}

///|
/// 対象のファイルの `start` にある参照で、変数が連想配列かもしれない。
///
/// 参照から見える `declare -A` などがあれば、条件分岐や呼び出しの順序を問わず true を返す。
/// 静的に決まらない書き方がほかにあっても、宣言の効果は残るとみなす。
pub fn Program::may_be_associative(self : Program, start : Int32) -> Bool {
  guard self.read_at(start) is Some(read) else { return false }
  let is_visible = self.visibility()
  let contains = (range : (Int32, Int32)) => {
    range.0 <= read.start && read.start < range.1
  }
  // 同じ関数の中で、`read` を含まないサブシェルの中にある。
  let is_isolated = (reference : Reference) => {
    reference.routine == read.routine &&
    (
      (reference.subshell is Some(range) && !contains(range)) ||
      (reference.pipeline_end != -1 && read.start >= reference.pipeline_end)
    )
  }
  // `read` より前に、必ず実行済みの `unset`。
  let unsets = self.references.filter(reference => {
    reference.access is Unset &&
    reference.name == read.name &&
    reference.routine == read.routine &&
    reference.start < read.start &&
    !is_isolated(reference) &&
    (
      reference.branch is None ||
      (reference.branch is Some(range) && contains(range))
    )
  })
  self.references.any(declaration => {
    declaration.name == read.name &&
    declaration.shape is Some(Associative) &&
    self.reaches(is_visible, declaration, read) &&
    !is_isolated(declaration) &&
    !(declaration.routine == read.routine &&
    unsets.any(unset => declaration.start < unset.start))
  })
}

///|
/// 対象のファイルの `start` にある参照での、変数の型。実行順は追わず、値になりうる代入の型が
/// すべて同じときだけ確定する。
pub fn Program::shape(self : Program, start : Int32) -> Shape {
  guard !self.is_opaque &&
    self.read_at(start) is Some(read) &&
    // `path` などの型は、代入しても変わらない。
    !self.is_predefined(read.name) else {
    return Unknown
  }
  let is_visible = self.visibility()
  let mut result : Shape? = None
  for reference in self.references {
    guard reference.name == read.name &&
      reference.shape is Some(shape) &&
      self.reaches(is_visible, reference, read) else {
      continue
    }
    result = match (result, shape) {
      (None, shape) => Some(shape)
      (Some(known), shape) if known == shape => Some(known)
      // `name=(...)` は、連想配列として宣言した後なら連想配列、そうでなければ配列になる。
      (Some(Array | Associative | AnyArray), Array | Associative) =>
        Some(AnyArray)
      _ => return Unknown
    }
  }
  result.unwrap_or(Unknown)
}

///|
/// 名前ごとの、`access` を満たす参照。
fn Program::index(
  self : Program,
  matches : (Reference) -> Bool,
) -> Map[String, Array[Reference]] {
  let index : Map[String, Array[Reference]] = Map([])
  for reference in self.references {
    if matches(reference) {
      index.get_or_init(reference.name, () => []).push(reference)
    }
  }
  index
}

///|
/// 対象のファイルが `$name` などで参照する変数で、同じ名前の関数がない。
pub fn Program::is_variable(self : Program, name : String) -> Bool {
  !self.functions.contains(name) &&
  self.references.any(reference => {
    !reference.is_included &&
    reference.name == name &&
    reference.access is (Read | Optional | Unset | UnsetElement)
  })
}

///|
/// どこからも参照されない変数の、最初の代入か宣言。
///
/// `reports_globals` が false なら、ローカル変数だけを調べる。
pub fn Program::unused(
  self : Program,
  reports_globals : Bool,
) -> Array[Reference] {
  if self.is_opaque || self.exports_all {
    return []
  }
  let reads = self.index(reference => {
    reference.access is (Read | Optional | Unset | UnsetElement | Mention)
  })
  let placeholders = self.index(reference => {
    reference.access is (Placeholder | Possible(_))
  })
  let is_visible = self.visibility()
  let seen : Set[(Int32, String)] = Set([])
  let unused = []
  for reference in self.references {
    let { name, access, .. } = reference
    guard !reference.is_included &&
      access is (Write | Declare) &&
      !name.has_prefix("_") &&
      !is_special(name) &&
      !self.is_predefined(name) &&
      !self.exported.contains(name) &&
      !placeholders.contains(name) else {
      continue
    }
    let owner = self.owner(reference)
    guard (owner != GLOBAL || reports_globals) &&
      seen.insert_and_check((owner, name)) else {
      continue
    }
    let is_used = reads
      .get(name)
      .unwrap_or([])
      .any(read => self.reaches(is_visible, reference, read))
    if !is_used {
      unused.push(reference)
    }
  }
  unused
}

///|
/// どこでも代入されない変数の、最初の参照。大文字だけの名前は、環境変数とみなして除く。
pub fn Program::undefined(self : Program) -> Array[Reference] {
  if self.is_opaque {
    return []
  }
  let definitions = self.index(reference => {
    reference.access
    is (Write | Placeholder | Possible(_) | Declare | Environment)
  })
  let guards = self.index(reference => {
    reference.access is (Optional | Unset | UnsetElement)
  })
  let is_visible = self.visibility()
  let reported : Set[String] = Set([])
  // 同じ関数の中の参照は、結果も同じになる。
  let checked : Set[(String, Int32)] = Set([])
  let undefined = []
  for reference in self.references {
    let { name, access, routine, .. } = reference
    guard !reference.is_included &&
      access is Read &&
      name.iter().any(char => char is ('a'..<='z')) &&
      !self.is_predefined(name) &&
      !guards.contains(name) &&
      !reported.contains(name) &&
      checked.insert_and_check((name, routine)) else {
      continue
    }
    let is_defined = definitions
      .get(name)
      .unwrap_or([])
      .any(definition => is_visible(self.owner(definition), routine))
    if !is_defined {
      reported.insert(name)
      undefined.push(reference)
    }
  }
  undefined
}

///|
/// パイプラインの中の代入で、サブシェルとともに失われた値が、後で参照されるもの。
pub fn Program::lost(self : Program) -> Array[Reference] {
  // Zsh は、パイプラインの最後のコマンドを現在のシェルで実行する。
  if self.dialect is Zsh {
    return []
  }
  let names : Map[(Int32, String), Array[Reference]] = Map([])
  for reference in self.references {
    // 関数がいつ呼び出されるかは追わないため、`lastpipe` が有効かもしれなければ除く。
    if !(reference.access is (Mention | Environment)) &&
      !(self.has_lastpipe && reference.routine != GLOBAL) {
      names
      .get_or_init((reference.routine, reference.name), () => [])
      .push(reference)
    }
  }
  let lost = []
  for references in names.values() {
    // 同じパイプラインの中の代入は、最初の 1 つだけを調べる。
    let mut checked = -1
    for i, reference in references {
      let { access, pipeline_end, .. } = reference
      guard access is (Write | Placeholder) && pipeline_end > checked else {
        continue
      }
      checked = pipeline_end
      // 先に使っている変数を `read` などで上書きした場合は、元の値を参照する意図とみなす。
      guard !reference.is_included && (access is Write || i == 0) else {
        continue
      }
      // ここまでの参照は、この代入か、他のサブシェルの中の代入の値を使う。
      let mut hidden_end = pipeline_end
      for next in references[i + 1:] {
        if next.access is (Read | Optional) {
          if !next.is_included && next.start >= hidden_end {
            lost.push(reference)
            break
          }
        } else if next.subshell is Some((start, end)) && start > reference.start {
          // この代入を含まないサブシェルの中の代入は、その外側に影響しない。
          if end > hidden_end {
            hidden_end = end
          }
        } else if next.pipeline_end == -1 ||
          (next.start >= pipeline_end && !next.is_included) {
          break
        } else if next.pipeline_end > hidden_end {
          hidden_end = next.pipeline_end
        }
      }
    }
  }
  lost
}

///|
/// シェルか、よく使われるコマンドが読み取る変数。
fn is_special(name : String) -> Bool {
  name.has_prefix("BASH") ||
  name.has_prefix("BATS_") ||
  name.has_prefix("COMP_") ||
  name.has_prefix("HIST") ||
  name.has_prefix("LC_") ||
  (name.has_prefix("PS") && name.length() == 3) ||
  name
  is ("CDPATH"
  | "CHILD_MAX"
  | "COLUMNS"
  | "COMPREPLY"
  | "DIRSTACK"
  | "EDITOR"
  | "EMACS"
  | "ENV"
  | "EXECIGNORE"
  | "FCEDIT"
  | "FIGNORE"
  | "FUNCNEST"
  | "GLOBIGNORE"
  | "GLOBSORT"
  | "HOME"
  | "HOSTFILE"
  | "IFS"
  | "IGNOREEOF"
  | "INPUTRC"
  | "INSIDE_EMACS"
  | "LANG"
  | "LINENO"
  | "LINES"
  | "MAIL"
  | "MAILCHECK"
  | "MAILPATH"
  | "OPTERR"
  | "OPTIND"
  | "PATH"
  | "POSIXLY_CORRECT"
  | "PROMPT_COMMAND"
  | "PROMPT_DIRTRIM"
  | "RANDOM"
  | "READLINE_ARGUMENT"
  | "READLINE_LINE"
  | "READLINE_MARK"
  | "READLINE_POINT"
  | "SECONDS"
  | "SHELL"
  | "SRANDOM"
  | "TERM"
  | "TEXTDOMAIN"
  | "TEXTDOMAINDIR"
  | "TIMEFORMAT"
  | "TMOUT"
  | "TMPDIR"
  | "TZ"
  | "auto_resume"
  | "histchars")
}

///|
/// 代入しなくても値があり、代入するだけでも効果がある変数。
fn Program::is_predefined(self : Program, name : String) -> Bool {
  // 小文字を含む環境変数。
  name.has_suffix("_proxy") ||
  name.has_prefix("npm_") ||
  (match self.dialect {
    Zsh => is_zsh_parameter(name)
    // `run` が設定する変数。
    Bats => name is ("status" | "output" | "lines" | "stderr" | "stderr_lines")
    Posix | Bash => false
  })
}
