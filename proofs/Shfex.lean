import Lean
import Shfex.Lexer
import Shfex.LexerProofs
import Shfex.LineIndex
import Shfex.Json
import Shfex.Backtick
import Shfex.Tree

/-! 主要な定理が `sorry` や独自の公理に依存していれば、ビルドを失敗させる。 -/

open Lean Shfex in
run_cmd
  for theoremName in [
      ``Lexer.next_bounds,
      ``Lexer.lex_lossless,
      ``Lexer.nameEnd_spec,
      ``Lexer.singleQuoted_spec,
      ``Lexer.comment_spec,
      ``Lexer.escapeEnd_keeps_pairs,
      ``LineIndex.position_spec,
      ``Json.decode_encode,
      ``Backtick.unescape_spec,
      ``Backtick.findClose_stop,
      ``Tree.rollback_restores,
      ``Tree.Run.prefix,
      ``Tree.parse_lossless] do
    for axiomName in ← collectAxioms theoremName do
      unless axiomName ∈ [``propext, ``Classical.choice, ``Quot.sound] do
        throwError "{theoremName} depends on {axiomName}"
