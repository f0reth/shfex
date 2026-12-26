///|
/// 抑制コメント（21章）の解釈。Linter と Formatter が共有する。

///|
/// 形式と位置が正しい抑制コメント。
pub(all) struct Directive {
  /// コメント自身と、`shfex-ignore-start` では対応する `shfex-ignore-end`。
  comments : Array[@syntax.Token]
  /// `comments` のそれぞれを取り除くときに削除する範囲。
  removals : Array[(Int32, Int32)]
  targets : Array[String]
  /// 適用範囲。いずれかの範囲から始まる診断を抑制する。
  ranges : Array[(Int32, Int32)]
  /// 単独行のコメント。
  is_standalone : Bool
  /// 実際に診断を抑制した対象。
  used : Array[String]
}

///|
pub(all) struct Suppressions {
  directives : Array[Directive]
  /// invalid-suppression
  problems : Array[@diagnostic.Diagnostic]
  /// 原文のまま出力する範囲。行の先頭から始まり、最後の行の改行を含まない。
  /// 昇順で、重ならない。
  raw_regions : Array[(Int32, Int32)]
  /// ファイル全体を整形しない。
  is_raw_file : Bool
}

///|
priv enum Form {
  Next
  Start
  End
  File
}

///|
priv struct Comment {
  token : @syntax.Token
  removal : (Int32, Int32)
  form : Form
  targets : Array[String]
  is_standalone : Bool
}

///|
priv struct Analyzer {
  source : String
  parsed : @parser.Parsed
  directives : Array[Directive]
  problems : Array[@diagnostic.Diagnostic]
  raw_regions : Array[(Int32, Int32)]
  mut is_raw_file : Bool
  /// 最初のコマンドの位置。
  first_command : Int32
  /// 現在の行の先頭。行継続と引用文字列の中の改行では、行は変わらない。
  mut line_start : Int32
  /// 現在の行に、空白以外のトークンがある。
  mut is_line_used : Bool
  /// 処理中のトークンの直前にある空白の開始位置。空白がなければトークンの開始位置。
  mut blank_start : Int32
}

///|
pub fn analyze(source : String, parsed : @parser.Parsed) -> Suppressions {
  let first_command = match
    parsed.root.children.iter().find_first(child => child is Node(_)) {
    Some(child) => child.start()
    None => source.length()
  }
  let analyzer = {
    source,
    parsed,
    directives: [],
    problems: [],
    raw_regions: [],
    is_raw_file: false,
    first_command,
    line_start: 0,
    is_line_used: false,
    blank_start: 0,
  }
  if source.contains("shfex-ignore") {
    analyzer.visit(parsed.root)
  }
  {
    directives: analyzer.directives,
    problems: analyzer.problems,
    raw_regions: merge(analyzer.raw_regions),
    is_raw_file: analyzer.is_raw_file,
  }
}

///|
fn merge(regions : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  regions.sort()
  let merged : Array[(Int32, Int32)] = []
  for region in regions {
    match merged.last() {
      Some((start, end)) if region.0 <= end =>
        merged[merged.length() - 1] = (
          start,
          if region.1 > end {
            region.1
          } else {
            end
          },
        )
      _ => merged.push(region)
    }
  }
  merged
}

///|
fn Analyzer::visit(self : Analyzer, node : @syntax.Node) -> Unit {
  // 対応する終了コメントを待つ開始コメントと、`children` での位置。
  let open : Array[(Comment, Int32)] = []
  for i, child in node.children {
    match child {
      Node(child) => self.visit(child)
      Token(token) => {
        match token.kind {
          // Zsh では、行の先頭にも `;` を置ける。整形すると除かれる。
          Blank | LineContinuation | Semi => ()
          Newline => {
            self.line_start = token.end
            self.is_line_used = false
          }
          _ => {
            if token.kind is Comment && self.parse(token) is Some(comment) {
              self.apply(node, i, comment, open)
            }
            self.is_line_used = true
          }
        }
        if !(token.kind is Blank) {
          self.blank_start = token.end
        }
      }
    }
  }
  for entry in open {
    self.report(
      entry.0.token,
      "no matching `shfex-ignore-end` in the same block",
    )
  }
}

///|
fn Analyzer::report(
  self : Analyzer,
  token : @syntax.Token,
  message : String,
) -> Unit {
  self.problems.push({
    code: "invalid-suppression",
    message,
    severity: Warning,
    start: token.start,
    end: token.end,
    fixes: [],
  })
}

///|
/// コメントの中で対象を並べた部分。前後の空白を含まない。
fn target_span(source : String, comment : @syntax.Token) -> (Int32, Int32) {
  let text = comment.text(source)
  let mut start = text.find("shfex-ignore").unwrap_or(0)
  while start < text.length() && !(text[start] is (' ' | '\t' | ':')) {
    start += 1
  }
  let mut end = start
  while end < text.length() && text[end] != ':' {
    end += 1
  }
  while start < end && text[start] is (' ' | '\t') {
    start += 1
  }
  while start < end && text[end - 1] is (' ' | '\t') {
    end -= 1
  }
  (comment.start + start, comment.start + end)
}

///|
/// 抑制コメントでないか、形式に誤りがあれば None。
fn Analyzer::parse(self : Analyzer, token : @syntax.Token) -> Comment? {
  let text = token.text(self.source)[1:].trim(chars=" \t")
  guard text.has_prefix("shfex-ignore") else { return None }
  let mut end = 0
  while end < text.length() && !(text[end] is (' ' | '\t' | ':')) {
    end += 1
  }
  let form = match text[:end] {
    "shfex-ignore" => Next
    "shfex-ignore-start" => Start
    "shfex-ignore-end" => End
    "shfex-ignore-file" => File
    name => {
      self.report(token, "unknown suppression comment: `\{name}`")
      return None
    }
  }
  let span = target_span(self.source, token)
  if span.0 == span.1 {
    self.report(token, "specify the rules to suppress, `lint` or `format`")
    return None
  }
  let targets = []
  for target in self.source[span.0:span.1].split(",") {
    let target = target.trim(chars=" \t").to_owned()
    guard target is ("lint" | "format") ||
      @diagnostic.rule_codes.contains(target) else {
      self.report(token, "unknown suppression target: `\{target}`")
      return None
    }
    targets.push(target)
  }
  let is_standalone = !self.is_line_used
  let removal = removal(self.source, self.blank_start, token, is_standalone)
  Some({ token, removal, form, targets, is_standalone, })
}

///|
fn Analyzer::apply(
  self : Analyzer,
  node : @syntax.Node,
  index : Int32,
  comment : Comment,
  open : Array[(Comment, Int32)],
) -> Unit {
  let { token, removal, targets, form, is_standalone, } = comment
  let is_format = targets.contains("format")
  let push = ranges => {
    self.directives.push({
      comments: [token],
      removals: [removal],
      targets,
      ranges,
      is_standalone,
      used: [],
    })
  }
  if !is_standalone && !(form is Next) {
    self.report(token, "this suppression comment must be on its own line")
    return
  }
  match form {
    File =>
      if token.start < self.first_command {
        push([(0, self.source.length() + 1)])
        self.is_raw_file = self.is_raw_file || is_format
      } else {
        self.report(token, "`shfex-ignore-file` must precede the first command")
      }
    Next if !is_standalone =>
      if is_format {
        self.report(token, "`format` cannot be suppressed at the end of a line")
      } else {
        let end = next_line(self.source, token.end)
        push([(self.line_start, end)])
      }
    Next => {
      let following = node.children[index + 1:].search_by(child => {
        child is Node(_)
      })
      guard following is Some(offset) &&
        node.children[index + 1 + offset] is Node(command) &&
        @ast.Command::from_node(command) is Some(_) &&
        (node.kind is List || !is_format) else {
        self.report(token, "no command follows this suppression comment")
        return
      }
      push(self.command_ranges(command))
      if is_format {
        self.raw_regions.push(
          self.raw_command(node.children, index + 1 + offset),
        )
      }
    }
    Start =>
      if node.kind is List {
        open.push((comment, index))
      } else {
        self.report(token, "a suppression cannot start here")
      }
    End => {
      let mut matching = None
      for i, entry in open {
        if is_same_set(entry.0.targets, targets) {
          matching = Some(i)
        }
      }
      guard matching is Some(i) else {
        self.report(token, "no matching `shfex-ignore-start` in the same block")
        return
      }
      let (opening, start) = open.remove(i)
      self.directives.push({
        comments: [opening.token, token],
        removals: [opening.removal, removal],
        targets: opening.targets,
        ranges: [(opening.token.start, token.end)],
        is_standalone: true,
        used: [],
      })
      // 開始コメントの改行の後から、終了コメントの行の直前の改行まで。
      if is_format {
        let first = node.children[start + 1:index].search_by(is_newline)
        let last = node.children[start + 1:index]
          .iter()
          .fold(init=0, (last, child) => {
            if is_newline(child) {
              child.start()
            } else {
              last
            }
          })
        if first is Some(first) && node.children[start + 1 + first].end() < last {
          self.raw_regions.push((node.children[start + 1 + first].end(), last))
        }
      }
    }
  }
}

///|
fn is_newline(child : @syntax.Element) -> Bool {
  child is Token({ kind: Newline, .. })
}

///|
fn is_same_set(a : Array[String], b : Array[String]) -> Bool {
  a.all(target => b.contains(target)) && b.all(target => a.contains(target))
}

///|
/// `offset` より後ろで最初の行の先頭。
fn next_line(source : String, offset : Int32) -> Int32 {
  match source[offset:].find("\n") {
    Some(length) => offset + length + 1
    None => source.length() + 1
  }
}

///|
/// `offset` から続く空白と行継続の終わり。
fn skip_blanks(source : String, offset : Int32) -> Int32 {
  let mut end = offset
  while end < source.length() {
    match source[end:] {
      [' ' | '\t' | '\r', ..] => end += 1
      ['\\', '\n', ..] => end += 2
      _ => break
    }
  }
  end
}

///|
/// コマンドの適用範囲。直後の `;` か `&` を含み、その後ろに何もなければ改行も含む。
/// heredoc の本文は、同じ行に続く別のコマンドより後ろにあるため、別の範囲とする。
fn Analyzer::command_ranges(
  self : Analyzer,
  command : @syntax.Node,
) -> Array[(Int32, Int32)] {
  let { source, .. } = self
  let separator = skip_blanks(source, command.end)
  let mut end = match source[separator:] {
    // `;;` や `&&` は、コマンドの区切りではない。
    [';', ';' | '&' | '|', ..] | ['&', '&', ..] => command.end
    [';' | '&', ..] => separator + 1
    _ => command.end
  }
  let next = skip_blanks(source, end)
  if next >= source.length() || source[next] is ('\n' | '#') {
    end = next_line(source, next)
  }
  let ranges = [(command.start, end)]
  command.each(node => {
    if node.kind is Redirect &&
      self.parsed.heredocs.get(node.start) is Some(body) {
      ranges.push((body.start, body.end))
    }
  })
  ranges
}

///|
/// `children[index]` のコマンドを含む行全体。改行の直後にある heredoc の本文も含む。
/// 改行のない最後の行では、ソースの末尾までとする。
fn Analyzer::raw_command(
  self : Analyzer,
  children : Array[@syntax.Element],
  index : Int32,
) -> (Int32, Int32) {
  let start = match self.source[:children[index].start()].rev_find("\n") {
    Some(newline) => newline + 1
    None => 0
  }
  let length = self.source.length()
  let mut end = if children[children.length() - 1].end() == length {
    length
  } else {
    children[index].end()
  }
  for i = index + 1; i < children.length(); i = i + 1 {
    match children[i] {
      Token({ kind: Newline, start, .. }) => {
        end = start
        let mut next = i + 1
        while next < children.length() &&
              children[next] is Node({ kind: HeredocBody, end: body_end, .. }) {
          end = body_end
          next += 2
        }
        break
      }
      Node({ end: next, .. }) | Token({ kind: And, end: next, .. }) if end <
        next => end = next
      _ => ()
    }
  }
  (start, end)
}

///|
/// `offset` から始まる診断を抑制するか。抑制したコメントを使用済みとして記録する。
pub fn Suppressions::covers(
  self : Suppressions,
  code : String,
  offset : Int32,
) -> Bool {
  let mut covered = false
  for directive in self.directives {
    if directive.ranges.any(range => range.0 <= offset && offset < range.1) {
      for target in directive.targets {
        if target == code || target == "lint" {
          covered = true
          if !directive.used.contains(target) {
            directive.used.push(target)
          }
        }
      }
    }
  }
  covered
}

///|
/// 何も抑制しなかったコメント。すべてのルールを実行した後に呼び出す。
pub fn Suppressions::unused(
  self : Suppressions,
  source : String,
  is_enabled : (String) -> Bool,
) -> Array[@diagnostic.Diagnostic] {
  self.directives.filter_map(directive => {
    let { comments, removals, targets, used, .. } = directive
    let comment = comments[0]
    let is_unused = target => {
      !used.contains(target) &&
      target != "format" &&
      (target == "lint" || is_enabled(target))
    }
    let unused = targets.filter(is_unused)
    guard !unused.is_empty() else { return None }
    let kept = targets.filter(target => !is_unused(target))
    let edits : Array[@diagnostic.Edit] = if kept.is_empty() {
      removals.map(range => { start: range.0, end: range.1, text: "", })
    } else {
      comments.map(comment => {
        let (start, end) = target_span(source, comment)
        { start, end, text: kept.join(", "), }
      })
    }
    // 次の行の `#!` がファイルの先頭に移ると、shebang として有効になる。
    let enables_shebang = kept.is_empty() &&
      removals.any(range => source[range.1:].has_prefix("#!"))
    // CRLF の直前にあるコメントを除くと、CR が直前の単語の一部になりうる。
    let safe = directive.is_standalone ||
      !kept.is_empty() ||
      !source[comment.end:].has_prefix("\r\n")
    Some({
      code: "unused-suppression",
      message: "nothing is suppressed for \{unused.map(target => "`\{target}`").join(", ")}",
      severity: Warning,
      start: comment.start,
      end: comment.end,
      fixes: if enables_shebang {
        []
      } else {
        [{ title: "Remove the unused suppression", safe, edits, }]
      },
    })
  })
}

///|
/// 単独行なら行ごと、行末なら `blank_start` から始まる直前の空白とともに削除する範囲。
fn removal(
  source : String,
  blank_start : Int32,
  comment : @syntax.Token,
  is_standalone : Bool,
) -> (Int32, Int32) {
  let end = if is_standalone {
    let next = next_line(source, comment.end)
    if next > source.length() {
      source.length()
    } else {
      next
    }
  } else {
    comment.end
  }
  (blank_start, end)
}
