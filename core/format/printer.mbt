///|
/// トークンの間の空白、改行、コメントの出力。

///|
/// 構文上の意味を持つトークンの間にある要素。
priv enum Trivia {
  Token(@syntax.Token)
  /// heredoc の本文と終端。原文のまま出力する。
  Heredoc(@syntax.Node)
  /// 整形の抑制範囲。原文のまま出力する。
  Raw(Int32, Int32)
}

///|
fn Trivia::start(self : Trivia) -> Int32 {
  match self {
    Token(token) => token.start
    Heredoc(node) => node.start
    Raw(start, _) => start
  }
}

///|
/// 次のトークンとの間の改行の扱い。コメントや heredoc があれば、どの場合も改行する。
/// 整形の抑制範囲の後では、`Join` も `Keep` と同じく元の改行を保持する。
priv enum Break {
  /// 改行を除く。
  Join
  /// 元の改行と行継続を保持する。
  Keep
  /// 改行する。
  Split
}

///|
/// heredoc の開始位置と、本文の開始位置。
priv struct Pending {
  redirect : Int32
  /// これより前にあるすべての heredoc の、本文の開始位置の最大値。
  body : Int32
}

///|
priv struct Printer {
  source : String
  dialect : @syntax.Dialect
  root : @syntax.Node
  heredocs : Map[Int32, @syntax.Node]
  output : StringBuilder
  /// 位置の順。`cursor` より前は出力済み。
  trivia : Array[Trivia]
  mut cursor : Int32
  /// 最後に出力した要素の、ソースでの終わり。
  mut last_end : Int32
  /// 最後に出力した `>&` か `<&` のリダイレクトの、ソースでの終わり。
  mut duplication_end : Int32
  mut indent : Int32
  raw_regions : Array[(Int32, Int32)]
  /// 行末の抑制コメントがある行。適用先が変わらないよう、行の内容を変えない。
  pinned_lines : Array[(Int32, Int32)]
  pending : Array[Pending]
  /// Zsh の代入の値にある、閉じない `(` の終わり。直後に加えた空白や改行は値に含まれる。
  open_globs : Set[Int32]
}

///|
fn Printer::new(document : Document, dialect : @syntax.Dialect) -> Printer {
  let { source, parsed, suppressions, } = document
  let trivia = []
  collect_trivia(parsed.root, suppressions.raw_regions, trivia)
  let pending : Array[Pending] = []
  let open_globs : Set[Int32] = Set([])
  parsed.root.each(node => {
    if node.kind is ExtendedGlob &&
      node.children[0] is Token({ kind: ExtglobOpen, .. }) &&
      !(node.children.last() is Some(Token({ kind: RParen, .. }))) {
      open_globs.insert(node.end)
    }
    if node.kind is Redirect &&
      @ast.Redirect(node).operator() is Some({ kind: DLess | DLessDash, .. }) {
      let mut body = match parsed.heredocs.get(node.start) {
        Some(body) => body.start
        // 本文がないまま終わるソース。
        None => INT32_MAX
      }
      if pending.last() is Some(last) && last.body > body {
        body = last.body
      }
      pending.push({ redirect: node.start, body, })
    }
  })
  {
    source,
    dialect,
    root: parsed.root,
    heredocs: parsed.heredocs,
    output: StringBuilder(),
    trivia,
    cursor: 0,
    last_end: 0,
    duplication_end: -1,
    indent: 0,
    raw_regions: suppressions.raw_regions,
    pinned_lines: suppressions.directives
    .iter()
    .filter(directive => !directive.is_standalone)
    .flat_map(directive => directive.ranges.iter())
    .to_array(),
    pending,
    open_globs,
  }
}

///|
const INT32_MAX : Int32 = 0x7FFFFFFF

///|
/// 内側を整形せず、原文のまま出力するノード。
fn is_raw(kind : @syntax.NodeKind) -> Bool {
  kind
  is (DoubleQuoted
  | ParameterExpansion
  | BacktickSubstitution
  | BraceCommandSubstitution
  | ArithmeticExpansion
  | ExtendedGlob
  | Subscript)
}

///|
fn is_trivia(child : @syntax.Element) -> Bool {
  child
  is (Token({ kind: Blank | Newline | LineContinuation | Comment | Semi, .. })
  | Node({ kind: HeredocBody, .. }))
}

///|
/// 空白やコメントを除いた子。
fn significant(node : @syntax.Node) -> Array[@syntax.Element] {
  node.children.filter(child => !is_trivia(child))
}

///|
fn collect_trivia(
  node : @syntax.Node,
  regions : Array[(Int32, Int32)],
  output : Array[Trivia],
) -> Unit {
  // 算術式の内側の `;` は区切りではない。
  let mut in_arithmetic = false
  let mut region = if node.kind is List {
    first_region(regions, node.start)
  } else {
    regions.length()
  }
  for child in node.children {
    while region < regions.length() && regions[region].1 <= child.start() {
      region += 1
    }
    if region < regions.length() && regions[region].0 <= child.start() {
      let (start, end) = regions[region]
      if !(output.last() is Some(Raw(last, _)) && last == start) {
        output.push(Raw(start, end))
      }
      continue
    }
    match child {
      Node(child) =>
        if child.kind is HeredocBody {
          output.push(Heredoc(child))
        } else if !is_raw(child.kind) {
          collect_trivia(child, regions, output)
        }
      Token(token) =>
        match token.kind {
          ArithmeticOpen => in_arithmetic = true
          ArithmeticClose => in_arithmetic = false
          _ =>
            // 単語の途中の行継続は、単語の一部として出力する。
            if !in_arithmetic && !(node.kind is Word) && is_trivia(child) {
              output.push(Token(token))
            }
        }
    }
  }
}

///|
/// `offset` より後ろで終わる最初の範囲の番号。
fn first_region(regions : Array[(Int32, Int32)], offset : Int32) -> Int32 {
  let mut low = 0
  let mut high = regions.length()
  while low < high {
    let middle = (low + high) / 2
    if regions[middle].1 <= offset {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low
}

///|
fn Printer::is_in_raw_region(self : Printer, offset : Int32) -> Bool {
  self.raw_regions.get(first_region(self.raw_regions, offset))
  is Some((start, _)) &&
  start <= offset
}

///|
/// `offset` より前に始まった heredoc の本文が、`offset` 以降にある。ここで改行すると、
/// 次の行が本文になってしまう。
fn Printer::is_heredoc_pending(self : Printer, offset : Int32) -> Bool {
  let mut low = 0
  let mut high = self.pending.length()
  while low < high {
    let middle = (low + high) / 2
    if self.pending[middle].redirect < offset {
      low = middle + 1
    } else {
      high = middle
    }
  }
  low > 0 && self.pending[low - 1].body >= offset
}

///|
/// 最後に出力した要素から `next` までに、内容を変えられない行がある。
fn Printer::is_pinned(self : Printer, next : Int32) -> Bool {
  self.pinned_lines.any(line => line.0 <= next && self.last_end <= line.1)
}

///|
/// `next` より前にある未出力の要素。
fn Printer::upcoming(self : Printer, next : Int32) -> ArrayView[Trivia] {
  let mut end = self.cursor
  while end < self.trivia.length() && self.trivia[end].start() < next {
    end += 1
  }
  self.trivia[self.cursor:end]
}

///|
/// ソースの `start` から `end` までを出力する。
fn Printer::raw(self : Printer, start : Int32, end : Int32) -> Unit {
  self.output.write_view(self.source[start:end])
  self.last_end = end
  while self.cursor < self.trivia.length() &&
        self.trivia[self.cursor].start() < end {
    self.cursor += 1
  }
}

///|
fn Printer::token(self : Printer, token : @syntax.Token) -> Unit {
  self.raw(token.start, token.end)
}

///|
fn Printer::write_indent(self : Printer, indent : Int32) -> Unit {
  for _ in 0..<indent {
    self.output.write_char('\t')
  }
}

///|
fn has_continuation(items : ArrayView[Trivia]) -> Bool {
  items.any(item => item is Token({ kind: LineContinuation, .. }))
}

///|
/// 空白のない行継続。`2\` と `>file` のように、シェルは前後を 1 つの字句として読みうるため、
/// 空白を加えない。
fn is_glued(items : ArrayView[Trivia]) -> Bool {
  !items.is_empty() &&
  items.all(item => item is Token({ kind: LineContinuation, .. }))
}

///|
/// 元の改行を出力する。連続する空行は 1 行にまとめる。
fn Printer::newlines(self : Printer, newlines : Array[@syntax.Token]) -> Unit {
  let limit = if self.output.is_empty() { 1 } else { 2 }
  for i, newline in newlines {
    if i < limit {
      self.output.write_char('\n')
    }
    self.last_end = newline.end
  }
  newlines.clear()
}

///|
/// `next` から始まるトークンとの間を出力する。改行しなければ `glue` を出力する。
/// 改行したら true。`indent` は `next` の行のもので、コメントには `self.indent` を使う。
fn Printer::gap(
  self : Printer,
  next : Int32,
  glue : String,
  break_ : Break,
  indent~ : Int32 = self.indent,
) -> Bool {
  let items = self.upcoming(next)
  let has_newline = items.any(item => item is Token({ kind: Newline, .. }))
  if self.open_globs.contains(self.last_end) {
    self.raw(self.last_end, next)
    return has_newline
  }
  let is_forced = items.any(item => {
    item is (Token({ kind: Comment, .. }) | Heredoc(_) | Raw(_, _))
  })
  let breaks = is_forced ||
    (match break_ {
      Join => has_newline && self.is_pinned(next)
      Keep => has_newline
      Split =>
        has_newline || !(self.is_heredoc_pending(next) || self.is_pinned(next))
    })
  if breaks {
    self.lines(items, next, glue, break_, indent)
    self.cursor += items.length()
    return true
  }
  self.cursor += items.length()
  if is_glued(items) {
    self.output.write_view(self.source[self.last_end:next])
    return true
  }
  if has_continuation(items) && !(break_ is Join) {
    self.output.write_view(glue.trim_end(chars=" "))
    self.output.write_string(" \\\n")
  } else {
    self.output.write_string(glue)
    return false
  }
  self.write_indent(indent)
  true
}

///|
fn Printer::lines(
  self : Printer,
  items : ArrayView[Trivia],
  next : Int32,
  glue : String,
  break_ : Break,
  indent : Int32,
) -> Unit {
  let newlines = self.contents(items)
  if !newlines.is_empty() {
    self.newlines(newlines)
  } else if !(break_ is Split) || self.is_heredoc_pending(next) {
    // 整形の抑制範囲の後ろに、同じ行のトークンが続く。Zsh の `if [[ a ]] { b }` の本体は、
    // 改行すると構文エラーになる。
    self.output.write_string(glue)
    return
  } else {
    self.output.write_char('\n')
  }
  self.write_indent(indent)
}

///|
/// コメント、heredoc の本文、整形の抑制範囲を出力し、その後ろにある未出力の改行を返す。
fn Printer::contents(
  self : Printer,
  items : ArrayView[Trivia],
) -> Array[@syntax.Token] {
  let newlines = []
  for item in items {
    match item {
      Token({ kind: Newline, .. } as token) => newlines.push(token)
      Token({ kind: Comment, start, end, }) => {
        if !newlines.is_empty() {
          self.newlines(newlines)
          self.write_indent(self.indent)
        } else if !self.output.is_empty() {
          self.output.write_string(" ")
        } else if self.source[start:].has_prefix("#!") {
          // 先頭の空白を除くと、コメントが shebang になってしまう。
          self.output.write_view(self.source[:start])
        }
        self.output.write_view(self.source[start:end])
        self.last_end = end
      }
      Heredoc({ start, end, .. }) | Raw(start, end) => {
        self.newlines(newlines)
        self.output.write_view(self.source[start:end])
        self.last_end = end
      }
      Token(_) => ()
    }
  }
  newlines
}

///|
fn Printer::print(self : Printer) -> String {
  ignore(self.statements(self.root, "", Keep))
  if self.open_globs.contains(self.last_end) {
    self.raw(self.last_end, self.source.length())
    return self.output.to_string()
  }
  // 最後のコマンドより後ろ。ファイルの末尾は改行 1 つにする。
  let items = self.trivia[self.cursor:]
  let newlines = self.contents(items)
  if !self.output.is_empty() {
    newlines.truncate(1)
    if !newlines.is_empty() {
      self.newlines(newlines)
    } else if self.can_append_newline() {
      self.output.write_string("\n")
    }
  }
  self.output.to_string()
}

///|
/// 改行で終わらないソースの末尾に、改行を加えても意味が変わらない。
fn Printer::can_append_newline(self : Printer) -> Bool {
  let length = self.source.length()
  // 終端のない heredoc では、改行が本文に加わる。
  let is_in_heredoc = self.is_heredoc_pending(length) ||
    self.heredocs
    .values()
    .any(body => {
      body.end == length &&
      !(body.children.last() is Some(Token({ kind: HeredocEnd, .. })))
    })
  let mut last = None
  self.root.each_token(token => last = Some(token))
  // 末尾の `\` は文字だが、改行を加えると行継続になる。
  let is_backslash = last is Some({ kind: Literal, .. } as token) &&
    token.text(self.source).has_suffix("\\")
  !is_in_heredoc && !is_backslash
}
