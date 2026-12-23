///|
/// ロスレス CST。空白、コメント、改行、行継続、エラー部分も含めて全ソースを保持する。
///
/// 位置はすべて元のソースの UTF-16 コードユニット単位で、`end` は範囲に含まない。
/// 隣り合う要素の範囲は連続し、全トークンをつなぐと元のソースと一致する。

///|
/// 解析に使う方言。
#derive(Eq, Debug)
pub(all) enum Dialect {
  Posix
  Bash
}

///|
#derive(Eq, Debug)
pub(all) enum TokenKind {
  /// 範囲の終端。CST には含めない。
  Eof
  /// 読み飛ばした不正な部分。
  Error
  // 空白など
  Blank
  /// LF または CRLF。単独の CR は文字として扱う。
  Newline
  LineContinuation
  Comment
  // 単語の部品
  Literal
  /// `\x`
  Escape
  /// `'...'`
  SingleQuoted
  /// `$'...'`
  AnsiQuoted
  /// 閉じていない `'...'` または `$'...`
  Unterminated
  DoubleQuote
  /// `$"`
  LocaleQuote
  /// `$name`、`$1`、`$?` など
  Variable
  Backtick
  /// `${`
  ParameterOpen
  /// `$(`
  CommandOpen
  /// `${ ` と `${|` の `${`
  BraceCommandOpen
  /// `$((` または `((`
  ArithmeticOpen
  /// `))`
  ArithmeticClose
  /// `$[`
  LegacyArithmeticOpen
  /// `<(` または `>(`
  ProcessOpen
  /// `?(`、`*(`、`+(`、`@(`、`!(`
  ExtglobOpen
  LBracket
  RBracket
  RBrace
  // 構文上の役割を Parser が決めるもの
  /// 予約語、`{`、`}`、`!`、`[[`、`]]`
  Keyword
  /// 変数名とパラメータ名
  Name
  /// `=` または `+=`
  AssignmentOperator
  /// `${...}` 内の演算子
  ParameterOperator
  /// `[[ ... ]]` 内の演算子
  ConditionalOperator
  // Command の演算子
  LParen
  RParen
  Semi
  SemiSemi
  SemiAnd
  SemiSemiAnd
  And
  AndAnd
  Pipe
  PipePipe
  PipeAnd
  // リダイレクト
  /// リダイレクトの直前の数字
  IoNumber
  /// `{fd}>file` の `{fd}`
  IoVariable
  Less
  Great
  DLess
  DLessDash
  TLess
  LessAnd
  LessGreat
  DGreat
  GreatAnd
  GreatPipe
  AndGreat
  AndDGreat
  /// heredoc の終端。`<<-` で取り除かれるタブと、途中の行継続を含む。
  HeredocEnd
}

///|
#derive(Eq, Debug)
pub(all) enum NodeKind {
  List
  AndOr
  Pipeline
  SimpleCommand
  Subshell
  BraceGroup
  IfClause
  WhileClause
  UntilClause
  ForClause
  ArithmeticForClause
  SelectClause
  /// `do ... done`
  DoGroup
  CaseClause
  CaseItem
  FunctionDefinition
  Coproc
  ArithmeticCommand
  ConditionalCommand
  ConditionalOr
  ConditionalAnd
  ConditionalNot
  ConditionalGroup
  ConditionalUnary
  ConditionalBinary
  Redirect
  HeredocBody
  Assignment
  Subscript
  ArrayLiteral
  Word
  DoubleQuoted
  ParameterExpansion
  CommandSubstitution
  BacktickSubstitution
  BraceCommandSubstitution
  ArithmeticExpansion
  ProcessSubstitution
  ExtendedGlob
}

///|
#derive(Eq, Debug)
pub(all) struct Token {
  kind : TokenKind
  start : Int32
  end : Int32
}

///|
#derive(Debug)
pub(all) struct Node {
  kind : NodeKind
  start : Int32
  end : Int32
  children : Array[Element]
}

///|
#derive(Debug)
pub(all) enum Element {
  Node(Node)
  Token(Token)
}

///|
pub fn Element::start(self : Element) -> Int32 {
  match self {
    Node(node) => node.start
    Token(token) => token.start
  }
}

///|
pub fn Element::end(self : Element) -> Int32 {
  match self {
    Node(node) => node.end
    Token(token) => token.end
  }
}

///|
pub fn Token::text(self : Token, source : String) -> StringView {
  source[self.start:self.end]
}

///|
/// 自身を含む全ノードを前順で処理する。
pub fn Node::each(self : Node, visit : (Node) -> Unit) -> Unit {
  visit(self)
  for child in self.children {
    if child is Node(node) {
      node.each(visit)
    }
  }
}

///|
/// 全トークンを出現順に処理する。
pub fn Node::each_token(self : Node, visit : (Token) -> Unit) -> Unit {
  for child in self.children {
    match child {
      Node(node) => node.each_token(visit)
      Token(token) => visit(token)
    }
  }
}

///|
/// 全トークンを連結し、元のソースを復元する。
pub fn Node::restore(self : Node, source : String) -> String {
  let output = StringBuilder()
  self.each_token(token => output.write_view(token.text(source)))
  output.to_string()
}
