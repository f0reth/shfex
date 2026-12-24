///|
/// 等価性の判定（19章）。整形で変えてよい空白、改行、`;` を除いた構造と値を比較する。

///|
#derive(Eq)
priv enum Event {
  Open(@syntax.NodeKind)
  Close
  Token(@syntax.TokenKind, StringView)
  /// 内側を整形しないノード。
  Raw(@syntax.NodeKind, StringView)
}

///|
priv struct Signature {
  source : String
  events : Array[Event]
  /// `Token` と `Raw` の開始位置。
  starts : Array[Int32]
  /// コメントと、それより前にある要素の数。
  comments : Array[(StringView, Int32)]
  /// heredoc の本文と終端。
  heredocs : Array[StringView]
}

///|
fn Document::signature(self : Document) -> Signature {
  let signature = {
    source: self.source,
    events: [],
    starts: [],
    comments: [],
    heredocs: [],
  }
  signature.visit(self.parsed.root)
  signature
}

///|
fn Signature::visit(self : Signature, node : @syntax.Node) -> Unit {
  let text = self.source[node.start:node.end]
  if is_raw(node.kind) {
    self.starts.push(node.start)
    self.events.push(Raw(node.kind, text))
    return
  }
  if node.kind is HeredocBody {
    self.heredocs.push(text)
    return
  }
  self.events.push(Open(node.kind))
  let mut in_arithmetic = false
  for child in node.children {
    match child {
      Node(child) => self.visit(child)
      Token(token) => {
        in_arithmetic = (in_arithmetic || token.kind is ArithmeticOpen) &&
          !(token.kind is ArithmeticClose)
        let text = token.text(self.source)
        if token.kind is Comment {
          self.comments.push((text, self.events.length()))
        } else if in_arithmetic || node.kind is Word || !is_trivia(child) {
          self.starts.push(token.start)
          self.events.push(Token(token.kind, text))
        }
      }
    }
  }
  self.events.push(Close)
}

///|
/// 抑制コメントの範囲を、トークンの番号で表したもの。
fn Signature::scopes(
  self : Signature,
  suppressions : @suppression.Suppressions,
) -> Array[(Int32, Int32)] {
  let count = offset => {
    let Ok(index) | Err(index) = self.starts.binary_search(offset)
    index
  }
  suppressions.directives
  .iter()
  .flat_map(directive => directive.ranges.iter())
  .map(range => (count(range.0), count(range.1)))
  .to_array()
}

///|
fn Document::raw_texts(self : Document) -> Array[StringView] {
  self.suppressions.raw_regions.map(region => self.source[region.0:region.1])
}

///|
/// `before` と `output` が等価でなければ内部エラーにする。
fn verify(
  before : Document,
  output : String,
  dialect : @syntax.Dialect,
) -> Unit raise @diagnostic.InternalError {
  guard output != before.source else { return }
  let parsed = @parser.parse(output, dialect)
  if !parsed.errors.is_empty() {
    raise @diagnostic.InternalError("formatting introduced a syntax error")
  }
  let after = Document::new(output, parsed)
  let old = before.signature()
  let new = after.signature()
  let constructs = (document : Document) => {
    document.parsed.extensions.map(extension => extension.construct)
  }
  let is_equivalent = old.events == new.events &&
    old.comments == new.comments &&
    old.heredocs == new.heredocs &&
    old.scopes(before.suppressions) == new.scopes(after.suppressions) &&
    before.raw_texts() == after.raw_texts() &&
    constructs(before) == constructs(after) &&
    before.source.has_prefix("#!") == output.has_prefix("#!")
  if !is_equivalent {
    raise @diagnostic.InternalError("formatting changed the meaning")
  }
}
