/-!
`core/lexer/lexer.mbt` のモデル。関数の構成と判定の順序は元のコードに合わせる。

文字列は UTF-16 コードユニットの配列、位置は `Nat` で表す。
-/

namespace Shfex

/-- 文字リテラルのコードユニット。 -/
def u (c : Char) : Int := c.toNat

inductive Dialect where
  | posix | bash
  deriving DecidableEq, Repr

inductive Mode where
  | Command | Word | WordPart | Conditional | Regex | Group
  | DoubleQuote | Parameter | QuotedParameter | Arithmetic | Heredoc
  deriving DecidableEq, Repr

/-- `TokenKind` のうち Lexer が返すもの。 -/
inductive Kind where
  | Eof | Blank | Newline | LineContinuation | Comment
  | Literal | Escape | SingleQuoted | AnsiQuoted | Unterminated
  | DoubleQuote | LocaleQuote | Variable | Backtick
  | ParameterOpen | CommandOpen | BraceCommandOpen | ArithmeticOpen
  | LegacyArithmeticOpen | ProcessOpen | ExtglobOpen
  | LBracket | RBracket | RBrace | LParen | RParen
  | Semi | SemiSemi | SemiAnd | SemiSemiAnd
  | And | AndAnd | Pipe | PipePipe | PipeAnd
  | IoNumber | IoVariable
  | Less | Great | DLess | DLessDash | TLess | LessAnd | LessGreat
  | DGreat | GreatAnd | GreatPipe | AndGreat | AndDGreat
  deriving DecidableEq, Repr

structure Lexer where
  text : Array UInt16
  limit : Nat
  dialect : Dialect

namespace Lexer

/-- 範囲の終端では -1。`limit ≤ text.size` なら `getD` の既定値は使われない。 -/
def char (lx : Lexer) (offset : Nat) : Int :=
  if offset < lx.limit then (lx.text.getD offset 0).toNat else -1

def newlineLength (lx : Lexer) (offset : Nat) : Nat :=
  if lx.char offset == u '\n' then 1
  else if lx.char offset == u '\r' && lx.char (offset + 1) == u '\n' then 2
  else 0

def isNameStart (c : Int) : Bool :=
  (u 'a' ≤ c && c ≤ u 'z') || (u 'A' ≤ c && c ≤ u 'Z') || c == u '_'

def isDigit (c : Int) : Bool := u '0' ≤ c && c ≤ u '9'

/-- `while p(end) { end += 1 }`。`p` は範囲の終端で偽になるものだけを渡すか、
元のコードにも `end < limit` の条件がある。 -/
def scan (lx : Lexer) (p : Nat → Bool) (e : Nat) : Nat :=
  if e < lx.limit then
    if p e then scan lx p (e + 1) else e
  else e
termination_by lx.limit - e

def nameEnd (lx : Lexer) (offset : Nat) : Nat :=
  if !isNameStart (lx.char offset) then offset
  else lx.scan (fun e => isNameStart (lx.char e) || isDigit (lx.char e)) (offset + 1)

def digitsEnd (lx : Lexer) (offset : Nat) : Nat :=
  lx.scan (fun e => isDigit (lx.char e)) offset

def escapeEnd (lx : Lexer) (offset : Nat) : Nat :=
  if offset + 1 ≥ lx.limit then offset + 1
  else if (0xD800 ≤ lx.char (offset + 1) && lx.char (offset + 1) ≤ 0xDBFF) &&
      (0xDC00 ≤ lx.char (offset + 2) && lx.char (offset + 2) ≤ 0xDFFF) then offset + 3
  else offset + 2

def escape (lx : Lexer) (offset : Nat) : Kind × Nat :=
  if lx.newlineLength (offset + 1) > 0 then
    (.LineContinuation, offset + 1 + lx.newlineLength (offset + 1))
  else if offset + 1 ≥ lx.limit then (.Literal, offset + 1)
  else (.Escape, lx.escapeEnd offset)

def blank (lx : Lexer) (offset : Nat) : Kind × Nat :=
  (.Blank, lx.scan (fun e => lx.char e == u ' ' || lx.char e == u '\t') offset)

def comment (lx : Lexer) (offset : Nat) : Kind × Nat :=
  (.Comment, lx.scan (fun e => lx.newlineLength e == 0) offset)

def singleQuoted (lx : Lexer) (offset : Nat) : Kind × Nat :=
  let i := lx.scan (fun i => lx.char i != u '\'') (offset + 1)
  if i < lx.limit then (.SingleQuoted, i + 1) else (.Unterminated, lx.limit)

theorem lt_escapeEnd (lx : Lexer) (o : Nat) : o < lx.escapeEnd o := by
  unfold escapeEnd; split
  · omega
  · split <;> omega

def ansiLoop (lx : Lexer) (e : Nat) : Kind × Nat :=
  if e < lx.limit then
    if lx.char e == u '\'' then (.AnsiQuoted, e + 1)
    else if lx.char e == u '\\' then ansiLoop lx (lx.escapeEnd e)
    else ansiLoop lx (e + 1)
  else (.Unterminated, lx.limit)
termination_by lx.limit - e
decreasing_by
  · have := lx.lt_escapeEnd e; omega
  · omega

def ansiQuoted (lx : Lexer) (offset : Nat) : Kind × Nat := lx.ansiLoop (offset + 2)

def oneOf (c : Int) (cs : List Char) : Bool := cs.any (fun x => c == u x)

def expansion (lx : Lexer) (offset : Nat) : Option (Kind × Nat) :=
  let next := lx.char (offset + 1)
  let third := lx.char (offset + 2)
  if lx.char offset == u '`' then some (.Backtick, offset + 1)
  else if next == u '(' then
    if third == u '(' then some (.ArithmeticOpen, offset + 3)
    else some (.CommandOpen, offset + 2)
  else if next == u '{' then
    if oneOf third [' ', '\t', '\r', '\n', '|'] then some (.BraceCommandOpen, offset + 2)
    else some (.ParameterOpen, offset + 2)
  else if next == u '[' && lx.dialect == .bash then some (.LegacyArithmeticOpen, offset + 2)
  else if oneOf next ['@', '*', '#', '?', '-', '$', '!'] || isDigit next then
    some (.Variable, offset + 2)
  else if isNameStart next then some (.Variable, lx.nameEnd (offset + 1))
  else none

def dollar (lx : Lexer) (offset : Nat) : Kind × Nat :=
  if lx.char (offset + 1) == u '\'' then lx.ansiQuoted offset
  else if lx.char (offset + 1) == u '"' && lx.dialect == .bash then (.LocaleQuote, offset + 2)
  else (lx.expansion offset).getD (.Literal, offset + 1)

def operator (lx : Lexer) (offset : Nat) : Kind × Nat :=
  let first := lx.char offset
  let second := lx.char (offset + 1)
  let third := lx.char (offset + 2)
  let bash := lx.dialect == .bash
  if first == u ';' then
    if second == u ';' then
      if third == u '&' then (.SemiSemiAnd, offset + 3) else (.SemiSemi, offset + 2)
    else if second == u '&' then (.SemiAnd, offset + 2)
    else (.Semi, offset + 1)
  else if first == u '&' then
    if second == u '&' then (.AndAnd, offset + 2)
    else if second == u '>' && bash then
      if third == u '>' then (.AndDGreat, offset + 3) else (.AndGreat, offset + 2)
    else (.And, offset + 1)
  else if first == u '|' then
    if second == u '|' then (.PipePipe, offset + 2)
    else if second == u '&' then (.PipeAnd, offset + 2)
    else (.Pipe, offset + 1)
  else if first == u '<' then
    if second == u '<' then
      if third == u '-' then (.DLessDash, offset + 3)
      else if third == u '<' then (.TLess, offset + 3)
      else (.DLess, offset + 2)
    else if second == u '&' then (.LessAnd, offset + 2)
    else if second == u '>' then (.LessGreat, offset + 2)
    else (.Less, offset + 1)
  else if first == u '>' then
    if second == u '>' then (.DGreat, offset + 2)
    else if second == u '&' then (.GreatAnd, offset + 2)
    else if second == u '|' then (.GreatPipe, offset + 2)
    else (.Great, offset + 1)
  else if first == u '(' then (.LParen, offset + 1)
  else (.RParen, offset + 1)

def isExtglob (lx : Lexer) (offset : Nat) (mode : Mode) : Bool :=
  lx.char (offset + 1) == u '(' && !(mode == .Command && lx.char (offset + 2) == u ')')

/-- 記述子の後がリダイレクトの演算子で、プロセス置換ではない。 -/
def beforeRedirect (lx : Lexer) (e : Nat) : Bool :=
  oneOf (lx.char e) ['<', '>'] && lx.char (e + 1) != u '('

def ioPrefix (lx : Lexer) (offset : Nat) : Option (Kind × Nat) :=
  if lx.char offset == u '{' then
    let name := lx.nameEnd (offset + 1)
    if lx.dialect == .bash && name > offset + 1 && lx.char name == u '}' then
      if lx.beforeRedirect (name + 1) then some (.IoVariable, name + 1) else none
    else none
  else if lx.beforeRedirect (lx.digitsEnd offset) then some (.IoNumber, lx.digitsEnd offset)
  else none

/-- `unquoted` の後半のループが止まる位置。 -/
def endsLiteral (lx : Lexer) (mode : Mode) (e : Nat) : Bool :=
  let c := lx.char e
  oneOf c [' ', '\t', '\n', '\'', '"', '\\', '$', '`', '<', '>', ';', '&', '|', '(', ')'] ||
  (c == u '\r' && lx.char (e + 1) == u '\n') ||
  (oneOf c ['?', '*', '+', '@', '!'] && lx.isExtglob e mode)

def unquotedLiteral (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  (.Literal, lx.scan (fun e => !lx.endsLiteral mode e) (offset + 1))

def unquoted (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  let c := lx.char offset
  let next := lx.char (offset + 1)
  if oneOf c [' ', '\t'] then lx.blank offset
  else if c == u '\n' then (.Newline, offset + 1)
  else if c == u '\r' && next == u '\n' then (.Newline, offset + 2)
  else if c == u '\'' then lx.singleQuoted offset
  else if c == u '"' then (.DoubleQuote, offset + 1)
  else if c == u '\\' then lx.escape offset
  else if c == u '$' then lx.dollar offset
  else if c == u '`' then (.Backtick, offset + 1)
  else if oneOf c ['<', '>'] && next == u '(' then (.ProcessOpen, offset + 2)
  else if oneOf c ['<', '>', ';', '&', '|', '(', ')'] then lx.operator offset
  else if c == u '#' && mode != .WordPart then lx.comment offset
  else if (isDigit c || c == u '{') && (mode == .Command || mode == .Word) then
    (lx.ioPrefix offset).getD (lx.unquotedLiteral offset mode)
  else if c == u '!' && next == u '(' &&
      (mode == .Command || (mode == .Conditional && lx.char (offset + 2) != u ')')) then
    (.Literal, offset + 1)
  else if oneOf c ['?', '*', '+', '@', '!'] && lx.isExtglob offset mode then
    (.ExtglobOpen, offset + 2)
  else lx.unquotedLiteral offset mode

def isSpecial (lx : Lexer) (mode : Mode) (e : Nat) : Bool :=
  let c := lx.char e
  if oneOf c ['\'', '"', '\\', '$', '`', '(', ')'] then true
  else if oneOf c [' ', '\t', '\n', ';', '&', '<', '>'] then mode == .Regex
  else if c == u '\r' then mode == .Regex && lx.char (e + 1) == u '\n'
  else false

def pattern (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  let e := lx.scan (fun e => !lx.isSpecial mode e) offset
  let c := lx.char e
  if e ≥ lx.limit || e > offset then (.Literal, e)
  else if c == u '\'' then lx.singleQuoted offset
  else if c == u '"' then (.DoubleQuote, offset + 1)
  else if c == u '\\' then lx.escape offset
  else if c == u '$' then lx.dollar offset
  else if c == u '`' then (.Backtick, offset + 1)
  else if oneOf c [' ', '\t'] then lx.blank offset
  else if oneOf c ['\n', '\r'] then (.Newline, offset + lx.newlineLength offset)
  else lx.operator offset

/-- `quoted` のループ内で、`e` から始まるリテラル以外のトークン。 -/
def quotedToken (lx : Lexer) (mode : Mode) (e : Nat) : Option (Kind × Nat) :=
  let c := lx.char e
  let next := lx.char (e + 1)
  if c == u '"' && mode == .DoubleQuote then some (.DoubleQuote, e + 1)
  else if c == u '\\' then
    if oneOf next ['$', '`', '\\'] then some (.Escape, e + 2)
    else if next == u '"' && mode == .DoubleQuote then some (.Escape, e + 2)
    else if lx.newlineLength (e + 1) > 0 then some (lx.escape e)
    else none
  else if oneOf c ['$', '`'] then lx.expansion e
  else none

def quoted (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  let e := lx.scan (fun e => (lx.quotedToken mode e).isNone) offset
  if e ≥ lx.limit || e > offset then (.Literal, e)
  else (lx.quotedToken mode offset).getD (.Literal, e)

def parameter (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  let c := lx.char offset
  if c == u '}' then (.RBrace, offset + 1)
  else if c == u '\'' && mode == .Parameter then lx.singleQuoted offset
  else if c == u '"' then (.DoubleQuote, offset + 1)
  else if c == u '\\' then lx.escape offset
  else if c == u '$' && mode == .Parameter then lx.dollar offset
  else if oneOf c ['$', '`'] then (lx.expansion offset).getD (.Literal, offset + 1)
  else (.Literal, lx.scan (fun e =>
    !(oneOf (lx.char e) ['}', '"', '\\', '$', '`'] ||
      (lx.char e == u '\'' && mode == .Parameter))) (offset + 1))

def arithmetic (lx : Lexer) (offset : Nat) : Kind × Nat :=
  let c := lx.char offset
  if c == u '(' then (.LParen, offset + 1)
  else if c == u ')' then (.RParen, offset + 1)
  else if c == u '[' then (.LBracket, offset + 1)
  else if c == u ']' then (.RBracket, offset + 1)
  else if c == u ';' then (.Semi, offset + 1)
  else if c == u '\'' then lx.singleQuoted offset
  else if c == u '"' then (.DoubleQuote, offset + 1)
  else if c == u '\\' then lx.escape offset
  else if c == u '$' then lx.dollar offset
  else if c == u '`' then (.Backtick, offset + 1)
  else (.Literal, lx.scan (fun e =>
    !oneOf (lx.char e) ['(', ')', '[', ']', ';', '\'', '"', '\\', '$', '`']) (offset + 1))

/-- 種類と終わりの位置。始まりは常に `offset`。 -/
def next (lx : Lexer) (offset : Nat) (mode : Mode) : Kind × Nat :=
  if offset ≥ lx.limit then (.Eof, offset)
  else match mode with
    | .Command | .Word | .WordPart | .Conditional => lx.unquoted offset mode
    | .Regex | .Group => lx.pattern offset mode
    | .DoubleQuote | .Heredoc => lx.quoted offset mode
    | .Parameter | .QuotedParameter => lx.parameter offset mode
    | .Arithmetic => lx.arithmetic offset

end Lexer
end Shfex
