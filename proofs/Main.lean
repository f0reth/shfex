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

def respond (kind : String) (units : List Nat) : String :=
  let text := (units.map Nat.toUInt16).toArray
  match kind with
  | "bash" => tokens text .bash
  | "posix" => tokens text .posix
  | "positions" => positions text
  | "json" => " ".intercalate ((Json.encode units.toArray).map toString)
  | _ => panic! s!"unknown request: {kind}"

partial def loop (input output : IO.FS.Stream) : IO Unit := do
  let line ← input.getLine
  if line.isEmpty then return
  match (line.trimAscii.toString.splitOn " ").filter (!·.isEmpty) with
  | kind :: units => output.putStr (respond kind (units.map String.toNat!) ++ "\n")
  | [] => pure ()
  loop input output

def main : IO Unit := do loop (← IO.getStdin) (← IO.getStdout)
