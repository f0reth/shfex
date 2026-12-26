import Lean
import Shfex.Lexer
import Shfex.LexerProofs
import Shfex.LineIndex
import Shfex.Json
import Shfex.Backtick
import Shfex.Tree
import Shfex.Fix
import Shfex.Suppression
import Shfex.Crlf
import Shfex.Heredoc
import Shfex.Equivalence
import Shfex.Glob
import Shfex.Path
import Shfex.Jsonc
import Shfex.Config
import Shfex.Dialect
import Shfex.Rules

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
      ``Tree.parse_lossless,
      ``Fix.select_spec, ``Fix.apply_eq, ``Fix.fix_ok,
      ``Suppression.merge_spec, ``Suppression.inRegion_iff, ``Suppression.covers_result,
      ``Suppression.unused_spec, ``Suppression.targetSpan_spec, ``Suppression.removal_spec,
      ``Suppression.removals_ordered,
      ``Crlf.convert_output, ``Crlf.convert_no_cr, ``Crlf.convert_idempotent, ``Crlf.original_spec,
      ``Crlf.edits_ordered,
      ``Heredoc.isPending_iff,
      ``Equivalence.events_injective,
      ``Glob.glob_iff, ``Glob.star_segment, ``Glob.deep_directory, ``Glob.literal_iff,
      ``Glob.alternatives_join, ``Glob.matchesClass_iff, ``Glob.parseInteger_bound,
      ``Path.ascend_spec, ``Path.resolve_spec,
      ``Jsonc.scan_spec, ``Jsonc.strip_spec, ``Jsonc.strip_newlines,
      ``Config.resolve_precedence, ``Config.load_spec,
      ``Dialect.nextWord_spec, ``Dialect.detect_spec, ``Dialect.detect_range,
      ``Rules.quote_apply, ``Rules.replaceBacktick_apply, ``Rules.failIfEmpty_apply,
      ``Rules.limit_spec, ``Rules.following_start, ``Rules.startOfContinuations_spec] do
    for axiomName in ← collectAxioms theoremName do
      unless axiomName ∈ [``propext, ``Classical.choice, ``Quot.sound] do
        throwError "{theoremName} depends on {axiomName}"
