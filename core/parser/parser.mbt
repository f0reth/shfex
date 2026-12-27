///|
/// 再帰下降 Parser。字句モードを指定して Lexer からトークンを取得し、ロスレス CST を作る。
///
/// 完成した要素は 1 本のスタックに積み、ノードの終わりで開始位置以降をまとめる。
/// 空白とコメントは次のトークンを積むまで保留し、ノードの末尾に含めない。

///|
/// 位置は元のソースのもの。
#derive(Eq, Debug)
pub(all) struct SyntaxError {
  message : String
  start : Int32
  end : Int32
}

///|
/// POSIX sh モードで見つかった、構文が完結した Bash 固有構文。
#derive(Eq, Debug)
pub(all) struct BashExtension {
  construct : String
  start : Int32
  end : Int32
}

///|
pub(all) struct Parsed {
  /// 種類は List。
  root : @syntax.Node
  errors : Array[SyntaxError]
  extensions : Array[BashExtension]
  /// heredoc の本文。キーはリダイレクトの開始位置。
  heredocs : Map[Int32, @syntax.Node]
}

///|
/// 呼び出しスタックの枯渇を防ぐための、構文の入れ子の上限。
const MAX_DEPTH : Int32 = 200

///|
/// 算術式の試し読みの入れ子の上限。これより内側は、閉じていなくても算術式とみなす。
const MAX_ATTEMPTS : Int32 = 8

///|
priv struct PendingHeredoc {
  redirect : Int32
  delimiter : String
  quoted : Bool
  strip_tabs : Bool
}

///|
/// heredoc の終端の有無を決める条件。
#derive(Eq, Hash)
priv struct HeredocSearch {
  delimiter : String
  quoted : Bool
  strip_tabs : Bool
  substituted : Bool
  limit : Int32
}

///|
/// 1 回の解析の全体で共有する状態。
priv struct Shared {
  elements : Array[@syntax.Element]
  errors : Array[SyntaxError]
  extensions : Array[BashExtension]
  heredocs : Map[Int32, @syntax.Node]
  /// `((` と `$((` の位置と、読む範囲の終わりごとの、算術式かどうかの判定結果。
  /// 読み直しを繰り返さないために使う。
  arithmetic : Map[(Int32, Int32), Bool]
  /// 算術式ではないかもしれないまま読んでいる `((` と `$((` の入れ子の深さ。
  mut attempts : Int32
  /// 算術式と引用符の読み直し、添字の先読みに使える残りの文字数。不正な入力で時間が 2 乗に増えるのを防ぐ。
  mut retry_budget : Int32
  mut depth : Int32
  /// 終端が見つからなかった heredoc の探索条件と、探索を始めた位置。
  /// 入れ子の各段で、同じ終端を範囲の最後まで探し直さないために使う。
  unterminated : Map[HeredocSearch, Int32]
  /// 閉じていない構文を報告済み。終端での連鎖的なエラーを省く。
  mut truncated : Bool
}

///|
priv struct Parser {
  lexer : @lexer.Lexer
  /// `lexer.text` の位置から元のソースの位置への対応。None なら同じ。
  origin : Array[Int32]?
  shared : Shared
  mut offset : Int32
  mut peeked : @syntax.Token
  mut peeked_mode : @lexer.Mode
  /// 次のトークンの前に置く空白とコメント。
  trivia : Array[@syntax.Element]
  /// 改行の後に本文を読む heredoc。次の改行で読むのは `pending_start` 以降で、
  /// それより前は、閉じていないコマンド置換の外側にある。
  pending : Array[PendingHeredoc]
  mut pending_start : Int32
  /// 二重引用符または heredoc の内側。
  mut quoted : Bool
  /// heredoc の本文の内側。間に二重引用符があってもよいが、コマンド置換の内側は含まない。
  mut in_heredoc : Bool
  /// `$(...)` の内側。
  mut substituted : Bool
  /// `${ ...; }` の内側。間に `$(...)` があってもよい。コマンドの先頭の `}` は、直後に文字が
  /// 続いても閉じる。
  mut braced : Bool
}

///|
pub fn parse(source : String, dialect : @syntax.Dialect) -> Parsed {
  let shared = {
    elements: [],
    errors: [],
    extensions: [],
    heredocs: Map([]),
    arithmetic: Map([]),
    attempts: 0,
    retry_budget: 10_000 + 8 * source.length(),
    depth: 0,
    unterminated: Map([]),
    truncated: false,
  }
  let parser = Parser::new(
    { text: source, limit: source.length(), dialect, },
    None,
    shared,
    0,
  )
  ignore(parser.list(0))
  parser.flush()
  // 末尾の空白やコメントも含めて、1 つのノードにまとめる。
  let children = match shared.elements[0] {
    Node(list) => list.children
    Token(_) => []
  }
  for element in shared.elements[1:] {
    children.push(element)
  }
  {
    root: { kind: List, start: 0, end: source.length(), children, },
    errors: shared.errors,
    extensions: shared.extensions,
    heredocs: shared.heredocs,
  }
}

///|
fn Parser::new(
  lexer : @lexer.Lexer,
  origin : Array[Int32]?,
  shared : Shared,
  offset : Int32,
) -> Parser {
  {
    lexer,
    origin,
    shared,
    offset,
    peeked: { kind: Eof, start: -1, end: -1, },
    peeked_mode: Command,
    trivia: [],
    pending: [],
    pending_start: 0,
    quoted: false,
    in_heredoc: false,
    substituted: false,
    braced: false,
  }
}

///|
/// `lexer.text` の位置を元のソースの位置に変換する。
fn Parser::at(self : Parser, offset : Int32) -> Int32 {
  match self.origin {
    None => offset
    Some(origin) => origin[offset]
  }
}

///|
/// `token` から続く行継続の後の、最初のトークン。
fn Parser::after_continuations(
  self : Parser,
  token : @syntax.Token,
  mode : @lexer.Mode,
) -> @syntax.Token {
  let mut next = token
  while next.kind is LineContinuation {
    next = self.lexer.next(next.end, mode)
  }
  next
}

///|
fn Parser::is_posix(self : Parser) -> Bool {
  !self.lexer.dialect.is_extended()
}

///|
fn Parser::is_zsh(self : Parser) -> Bool {
  self.lexer.dialect is Zsh
}

///|
fn Parser::char(self : Parser, offset : Int32) -> Int32 {
  self.lexer.char(offset)
}

///|
fn Parser::peek(self : Parser, mode : @lexer.Mode) -> @syntax.Token {
  if self.peeked.start != self.offset || self.peeked_mode != mode {
    self.peeked = self.lexer.next(self.offset, mode)
    self.peeked_mode = mode
  }
  self.peeked
}

///|
/// 保留中の空白とコメントを確定する。
fn Parser::flush(self : Parser) -> Unit {
  for element in self.trivia {
    self.shared.elements.push(element)
  }
  self.trivia.clear()
}

///|
/// 現在の位置から `end` までを 1 トークンとして積む。
fn Parser::push(self : Parser, kind : @syntax.TokenKind, end : Int32) -> Unit {
  self.flush()
  self.shared.elements.push(
    Token({ kind, start: self.at(self.offset), end: self.at(end), }),
  )
  self.offset = end
}

///|
fn Parser::bump(self : Parser, token : @syntax.Token) -> Unit {
  self.push(token.kind, token.end)
}

///|
/// ノードの開始位置。保留中の空白は親に属する。
fn Parser::checkpoint(self : Parser) -> Int32 {
  self.flush()
  self.shared.elements.length()
}

///|
/// `checkpoint` 以降の要素を 1 つのノードにまとめる。
fn Parser::wrap(
  self : Parser,
  checkpoint : Int32,
  kind : @syntax.NodeKind,
) -> @syntax.Node {
  let elements = self.shared.elements
  let children = elements[checkpoint:].to_owned()
  elements.truncate(checkpoint)
  let (start, end) = match (children, self.trivia) {
    ([first, ..], _) => (first.start(), children[children.length() - 1].end())
    ([], [first, ..]) => (first.start(), first.start())
    _ => (self.at(self.offset), self.at(self.offset))
  }
  let node : @syntax.Node = { kind, start, end, children, }
  elements.push(Node(node))
  node
}

///|
fn Parser::error(
  self : Parser,
  message : String,
  start : Int32,
  end : Int32,
) -> Unit {
  // 同じ位置のエラーは、最初の 1 件だけが原因を示す。
  if self.shared.errors.last() is Some(last) && last.start == start {
    return
  }
  self.shared.errors.push({ message, start, end, })
}

///|
fn Parser::unexpected(self : Parser) -> Unit {
  let token = self.peek(Command)
  let text = match token.kind {
    Newline => "newline"
    Eof => "end of file"
    _ => "`\{self.lexer.text[token.start:token.end]}`"
  }
  self.error("unexpected \{text}", self.at(token.start), self.at(token.end))
}

///|
fn Parser::bump_error(self : Parser, mode : @lexer.Mode) -> Unit {
  self.push(Error, self.peek(mode).end)
}

///|
fn Parser::expected(self : Parser, what : String) -> Unit {
  let token = self.peek(Command)
  if token.kind is Eof {
    if self.shared.truncated {
      return
    }
    self.shared.truncated = true
  }
  self.error("expected \{what}", self.at(token.start), self.at(token.end))
}

///|
/// 閉じるトークンの欠落。ソースの終端なら、対応する開始トークンの位置で報告する。
fn Parser::unclosed(
  self : Parser,
  what : String,
  opener : @syntax.Token,
) -> Unit {
  if !(self.peek(Command).kind is Eof) {
    self.expected(what)
  } else if !self.shared.truncated {
    self.shared.truncated = true
    self.error("expected \{what} to close this", opener.start, opener.end)
  }
}

///|
/// 直前に積んだトークン。
fn Parser::last_token(self : Parser) -> @syntax.Token {
  match self.shared.elements.last() {
    Some(Token(token)) => token
    _ => abort("the last element must be a token")
  }
}

///|
/// `start` から直前のトークンまでを、POSIX sh にない構文として記録する。
/// 内側にエラーがあれば、未完成の構文なので記録しない。
fn Parser::extension(self : Parser, construct : String, start : Int32) -> Unit {
  let is_complete = match self.shared.errors.last() {
    Some(error) => error.start < start
    None => true
  }
  if self.is_posix() && is_complete {
    let end = self.at(self.offset)
    self.shared.extensions.push({ construct, start, end, })
  }
}

///|
/// 入れ子を 1 段深くする。上限を超えたら残りをすべて読み飛ばし、false を返す。
fn Parser::enter(self : Parser) -> Bool {
  if self.shared.depth >= MAX_DEPTH {
    let start = self.at(self.offset)
    if self.offset < self.lexer.limit {
      self.push(Error, self.lexer.limit)
    }
    self.error("too many levels of nesting", start, start)
    self.shared.truncated = true
    return false
  }
  self.shared.depth += 1
  true
}

///|
fn Parser::leave(self : Parser) -> Unit {
  self.shared.depth -= 1
}

///|
/// 空白、行継続、コメントを読み飛ばす。`comments` が false なら、`#` の手前で止まる。
fn Parser::skip_blanks(self : Parser, comments~ : Bool = true) -> Unit {
  // コメントは行末まで走査されるので、読み飛ばさない場合は字句解析もしない。
  while comments || self.char(self.offset) != '#' {
    let token = self.peek(Command)
    guard token.kind is (Blank | LineContinuation | Comment) else { break }
    self.trivia.push(
      Token({
        kind: token.kind,
        start: self.at(token.start),
        end: self.at(token.end),
      }),
    )
    self.offset = token.end
  }
}

///|
fn Parser::skip_newlines(self : Parser) -> Unit {
  self.skip_blanks()
  while self.peek(Command).kind is Newline {
    self.newline()
    self.skip_blanks()
  }
}

///|
/// 改行を読み、保留中の heredoc があれば続けて本文を読む。
fn Parser::newline(self : Parser) -> Unit {
  self.bump(self.peek(Command))
  let pending = self.pending[self.pending_start:].to_owned()
  self.pending.truncate(self.pending_start)
  for i, heredoc in pending {
    // 前の heredoc の終端の行を終える。
    if i > 0 && self.peek(Command).kind is Newline {
      self.bump(self.peek(Command))
    }
    self.heredoc_body(heredoc)
  }
}
