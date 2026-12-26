import Shfex

/-!
証明の対象のモデルを実行し、MoonBit の実装と比べるための入出力。

1 行に 1 つの要求を `種類 コードユニット...` の形で読み、結果を 1 行で返す。
-/

open Shfex

def modes : List Mode :=
  [.Command, .Word, .WordPart, .Conditional, .Regex, .Group,
    .DoubleQuote, .Parameter, .QuotedParameter, .Arithmetic, .Heredoc]

def kindName (kind : Kind) : String :=
  ((toString (repr kind)).splitOn ".").getLast!

/-- すべての位置と字句モードでのトークン。 -/
def tokens (text : Array UInt16) (dialect : Dialect) : String :=
  let lexer : Lexer := ⟨text, text.size, dialect⟩
  " ".intercalate <| (List.range (text.size + 1)).flatMap fun offset =>
    modes.map fun mode =>
      let (kind, stop) := lexer.next offset mode
      s!"{kindName kind}:{stop}"

/-- すべての位置の行と桁。 -/
def positions (text : Array UInt16) : String :=
  let starts := LineIndex.new text
  " ".intercalate <| (List.range (text.size + 1)).map fun offset =>
    let (line, column) := LineIndex.position starts offset
    s!"{line}:{column}"

/-- 先頭の長さの分だけ取り出す。 -/
def takeText : List Nat → List Nat × List Nat
  | length :: rest => rest.splitAt length
  | [] => ([], [])

/-- `core/bench` の `apply_fixes` への要求。次の順に並ぶ。

`allows_unsafe 長さ ソース... (長さ コード... 開始 終了 safe 編集の数 (開始 終了 長さ 文字列...)...)...` -/
partial def diagnostics (units : List Nat) : List Fix.Diagnostic :=
  let rec edits : Nat → List Nat → List Fix.Edit × List Nat
    | count + 1, start :: stop :: rest =>
      let (text, rest) := takeText rest
      let (others, rest) := edits count rest
      (⟨start, stop, text⟩ :: others, rest)
    | _, rest => ([], rest)
  if units.isEmpty then []
  else match takeText units with
    | (code, start :: stop :: safe :: count :: rest) =>
      let (edits, rest) := edits count rest
      ⟨code, start, stop, some (safe == 1, edits)⟩ :: diagnostics rest
    | _ => panic! "invalid request"

def unitsText (units : List Nat) : String := " ".intercalate (units.map toString)

/-- 修正を 1 回適用すると、候補はなくなるものとする。 -/
def fix (units : List Nat) : String :=
  let (source, rest) := takeText units.tail
  match Fix.fix source (units.head? == some 1)
      (fun output => some (if output == source then diagnostics rest else [])) with
  | .ok result => s!"{result.count} {unitsText result.output}"
  | .error .cycle => "cycle"
  | .error _ => "conflict"

def detect (text : Array Nat) : String :=
  let detected := match Dialect.detect text with
    | none => "none"
    | some .posix => "posix"
    | some .bash => "bash"
    | some .bats => "bats"
    | some .zsh => "zsh"
    | some (.unsupported start stop) => s!"{start}:{stop}"
  "|".intercalate (detected ::
    (Dialect.shebangOptions text).map fun (start, stop) => unitsText (slice text start stop))

/-- `Globs::matches`。要求は `長さ ディレクトリ... 長さ パターン... 対象のパス...`。 -/
def globs (units : List Nat) : String :=
  let (directory, rest) := takeText units
  let (pattern, target) := takeText rest
  let (directory, segments) := Path.ascend directory pattern
  let start := directory ++ [47]
  toString (start.isPrefixOf target && Glob.glob (Path.join segments) (target.drop start.length))

def respond (kind : String) (units : List Nat) : String :=
  let text := (units.map Nat.toUInt16).toArray
  match kind with
  | "bash" => tokens text .bash
  | "posix" => tokens text .posix
  | "positions" => positions text
  | "json" => " ".intercalate ((Json.encode units.toArray).map toString)
  | "fix" => fix units
  | "detect" => detect units.toArray
  | "crlf" => unitsText (Fix.apply units (Crlf.edits units.toArray fun _ => false))
  | "globs" => globs units
  | "path" => let (directory, path) := takeText units; unitsText (Path.resolve directory path)
  | "jsonc" => unitsText (Jsonc.strip units.toArray)
  | _ => panic! s!"unknown request: {kind}"

partial def loop (input output : IO.FS.Stream) : IO Unit := do
  let line ← input.getLine
  if line.isEmpty then return
  match (line.trimAscii.toString.splitOn " ").filter (!·.isEmpty) with
  | kind :: units => output.putStr (respond kind (units.map String.toNat!) ++ "\n")
  | [] => pure ()
  loop input output

def main : IO Unit := do loop (← IO.getStdin) (← IO.getStdout)
