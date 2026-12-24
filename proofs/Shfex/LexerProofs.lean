import Shfex.Lexer
import Shfex.Slice

/-!
Lexer の証明。

- `next_bounds`: どの字句モードでも、トークンは空にならず範囲を越えない。
- `lex_lossless`: 字句モードをどう切り替えても、トークンをつなぐと元の文字列に戻る。
- `*_spec`: 各トークンの内容。
-/

namespace Shfex
namespace Lexer

variable {lx : Lexer} {o e : Nat} {c : Char} {mode : Mode}

theorem u_nonneg (c : Char) : 0 ≤ u c := by unfold u; omega

theorem lt_of_char_nonneg (h : 0 ≤ lx.char o) : o < lx.limit := by
  unfold char at h; split at h <;> omega

/-- 文字と一致した位置は範囲内にある。 -/
theorem lt_of_char (h : (lx.char o == u c) = true) : o < lx.limit :=
  lt_of_char_nonneg (by have := u_nonneg c; have := eq_of_beq h; omega)

theorem lt_of_oneOf {cs : List Char} (h : oneOf (lx.char o) cs = true) : o < lx.limit := by
  unfold oneOf at h
  obtain ⟨x, _, hx⟩ := List.any_eq_true.mp h
  exact lt_of_char hx

theorem lt_of_digit (h : isDigit (lx.char o) = true) : o < lx.limit := by
  simp only [isDigit, Bool.and_eq_true, decide_eq_true_eq] at h
  exact lt_of_char_nonneg (by have := u_nonneg '0'; omega)

theorem lt_of_nameStart (h : isNameStart (lx.char o) = true) : o < lx.limit := by
  simp only [isNameStart, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at h
  rcases h with (h | h) | h
  · exact lt_of_char_nonneg (by have := u_nonneg 'a'; omega)
  · exact lt_of_char_nonneg (by have := u_nonneg 'A'; omega)
  · exact lt_of_char h

/-! ### scan -/

theorem le_scan (p : Nat → Bool) (e : Nat) : e ≤ lx.scan p e := by
  fun_induction scan lx p e <;> omega

theorem scan_le (p : Nat → Bool) (h : e ≤ lx.limit) : lx.scan p e ≤ lx.limit := by
  fun_induction scan lx p e <;> omega

/-- 読み飛ばした位置はすべて条件を満たす。 -/
theorem scan_all (p : Nat → Bool) (e : Nat) : ∀ i, e ≤ i → i < lx.scan p e → p i = true := by
  fun_induction scan lx p e with
  | case1 e _ hp ih =>
    intro i h1 h2
    rcases Nat.eq_or_lt_of_le h1 with rfl | h
    · exact hp
    · exact ih i h h2
  | case2 => intro i _ _; omega
  | case3 => intro i _ _; omega

/-- 止まった位置は範囲の終端か、条件を満たさない。 -/
theorem scan_stop (p : Nat → Bool) (e : Nat) :
    lx.limit ≤ lx.scan p e ∨ p (lx.scan p e) = false := by
  fun_induction scan lx p e with
  | case1 _ _ _ ih => exact ih
  | case2 _ _ hp => right; simpa using hp
  | case3 => left; omega

theorem lt_scan (p : Nat → Bool) (h : e < lx.limit) (hp : p e = true) : e < lx.scan p e := by
  unfold scan; simp only [h, hp, ite_true]
  exact le_scan p (e + 1)

/-! ### トークンの範囲 -/

/-- 空でなく、範囲を越えない。 -/
def Within (lx : Lexer) (o e : Nat) : Prop := o < e ∧ e ≤ lx.limit

theorem within_scan (p : Nat → Bool) (h : o < lx.limit) : lx.Within o (lx.scan p (o + 1)) :=
  ⟨le_scan p (o + 1), scan_le p h⟩

theorem newlineLength_le (h : o ≤ lx.limit) : o + lx.newlineLength o ≤ lx.limit := by
  unfold newlineLength
  split
  · rename_i h1; exact lt_of_char h1
  · split
    · rename_i h1; simp only [Bool.and_eq_true] at h1; exact lt_of_char h1.2
    · omega

theorem nameEnd_le (h : o ≤ lx.limit) : lx.nameEnd o ≤ lx.limit := by
  unfold nameEnd; split
  · exact h
  · rename_i h1; exact scan_le _ (lt_of_nameStart (by simpa using h1))

theorem lt_nameEnd (h : isNameStart (lx.char o) = true) : o < lx.nameEnd o := by
  unfold nameEnd; simp only [h, Bool.not_true]; exact le_scan _ (o + 1)

theorem within_escapeEnd (h : o < lx.limit) : lx.Within o (lx.escapeEnd o) := by
  refine ⟨lx.lt_escapeEnd o, ?_⟩
  unfold escapeEnd; split
  · omega
  · split
    · rename_i h1
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
      have : o + 2 < lx.limit := lt_of_char_nonneg (by omega)
      omega
    · omega

theorem within_escape (h : o < lx.limit) : lx.Within o (lx.escape o).2 := by
  unfold escape; split
  · have := lx.newlineLength_le (o := o + 1) h
    exact ⟨by show o < o + 1 + _; omega, this⟩
  · split
    · exact ⟨Nat.lt_succ_self o, h⟩
    · exact within_escapeEnd h

theorem within_singleQuoted (h : o < lx.limit) : lx.Within o (lx.singleQuoted o).2 := by
  unfold singleQuoted; dsimp only; split
  · rename_i h1
    have := lx.le_scan (fun i => lx.char i != u '\'') (o + 1)
    exact ⟨by show o < _ + 1; omega, h1⟩
  · exact ⟨h, Nat.le_refl _⟩

theorem ansiLoop_bounds (h : e ≤ lx.limit) :
    e ≤ (lx.ansiLoop e).2 ∧ (lx.ansiLoop e).2 ≤ lx.limit := by
  fun_induction ansiLoop lx e with
  | case1 e h1 => exact ⟨Nat.le_succ e, h1⟩
  | case2 e h1 _ _ ih =>
    have := within_escapeEnd h1
    have := ih this.2
    exact ⟨by have := lx.lt_escapeEnd e; omega, this.2⟩
  | case3 e h1 _ _ ih => have := ih h1; exact ⟨by omega, this.2⟩
  | case4 => exact ⟨h, Nat.le_refl _⟩

theorem within_expansion {t : Kind × Nat} (h : lx.expansion o = some t) (ho : o < lx.limit) :
    lx.Within o t.2 := by
  unfold expansion at h
  dsimp only at h
  repeat' split at h
  all_goals first
    | (cases h; done)
    | skip
  all_goals injection h with h; subst h
  · exact ⟨Nat.lt_succ_self o, ho⟩
  · rename_i h3; exact ⟨by show o < o + 3; omega, lt_of_char h3⟩
  · rename_i h2 _; exact ⟨by show o < o + 2; omega, lt_of_char h2⟩
  · rename_i h2 _; exact ⟨by show o < o + 2; omega, lt_of_char h2⟩
  · rename_i h2 _; exact ⟨by show o < o + 2; omega, lt_of_char h2⟩
  · rename_i h2; simp only [Bool.and_eq_true] at h2
    exact ⟨by show o < o + 2; omega, lt_of_char h2.1⟩
  · rename_i h2; simp only [Bool.or_eq_true] at h2
    exact ⟨by show o < o + 2; omega, h2.elim lt_of_oneOf lt_of_digit⟩
  · rename_i h2
    have := lt_nameEnd h2
    exact ⟨by show o < lx.nameEnd _; omega, nameEnd_le (Nat.le_of_lt (lt_of_nameStart h2))⟩

theorem within_expansion_getD (h : o < lx.limit) :
    lx.Within o ((lx.expansion o).getD (.Literal, o + 1)).2 := by
  cases h1 : lx.expansion o with
  | none => exact ⟨Nat.lt_succ_self o, h⟩
  | some t => exact within_expansion h1 h

theorem within_dollar (h : o < lx.limit) : lx.Within o (lx.dollar o).2 := by
  unfold dollar; split
  · rename_i h1
    have := lx.ansiLoop_bounds (e := o + 2) (lt_of_char h1)
    exact ⟨by show o < (lx.ansiLoop _).2; omega, this.2⟩
  · split
    · rename_i h1; simp only [Bool.and_eq_true] at h1
      exact ⟨by show o < o + 2; omega, lt_of_char h1.1⟩
    · exact within_expansion_getD h

theorem within_operator (h : o < lx.limit) : lx.Within o (lx.operator o).2 := by
  have h1 : lx.Within o (o + 1) := ⟨Nat.lt_succ_self o, h⟩
  have h2 : ∀ {c : Char}, (lx.char (o + 1) == u c) = true → lx.Within o (o + 2) :=
    fun hc => ⟨by omega, lt_of_char hc⟩
  have h3 : ∀ {c : Char}, (lx.char (o + 2) == u c) = true → lx.Within o (o + 3) :=
    fun hc => ⟨by omega, lt_of_char hc⟩
  unfold operator
  dsimp only
  repeat' split
  all_goals
    simp only [Bool.and_eq_true] at *
    first
    | exact h1
    | (apply h3; assumption)
    | (apply h2; assumption)
    | (apply h2; exact And.left ‹_ ∧ _›)

theorem within_ioPrefix {t : Kind × Nat} (h : lx.ioPrefix o = some t)
    (ho : isDigit (lx.char o) = true ∨ (lx.char o == u '{') = true) : lx.Within o t.2 := by
  unfold ioPrefix at h
  dsimp only at h
  split at h
  · split at h
    · split at h
      · rename_i h2 _
        injection h with h; subst h
        simp only [Bool.and_eq_true, decide_eq_true_eq] at h2
        exact ⟨by show o < lx.nameEnd _ + 1; omega, lt_of_char h2.2⟩
      · cases h
    · cases h
  · rename_i h0
    split at h
    · injection h with h; subst h
      have hd := ho.resolve_right h0
      exact ⟨lt_scan _ (lt_of_digit hd) hd, scan_le _ (Nat.le_of_lt (lt_of_digit hd))⟩
    · cases h

theorem within_blank (h : oneOf (lx.char o) [' ', '\t'] = true) :
    lx.Within o (lx.blank o).2 := by
  have ho := lt_of_oneOf h
  refine ⟨lt_scan _ ho ?_, scan_le _ (Nat.le_of_lt ho)⟩
  simpa [oneOf] using h

theorem within_ite {p : Prop} [Decidable p] {x y : Kind × Nat}
    (hx : p → lx.Within o x.2) (hy : lx.Within o y.2) : lx.Within o (if p then x else y).2 := by
  by_cases h : p
  · rw [ite_eq_left h]; exact hx h
  · rw [ite_eq_right h]; exact hy

theorem within_unquoted (h : o < lx.limit) : lx.Within o (lx.unquoted o mode).2 := by
  have h1 : lx.Within o (o + 1) := ⟨Nat.lt_succ_self o, h⟩
  have h2 : ∀ {c : Char}, (lx.char (o + 1) == u c) = true → lx.Within o (o + 2) :=
    fun hc => ⟨by omega, lt_of_char hc⟩
  have hl : lx.Within o (lx.unquotedLiteral o mode).2 := within_scan _ h
  refine within_ite within_blank ?_
  refine within_ite (fun _ => h1) ?_
  refine within_ite (fun hc => h2 (Bool.and_eq_true_iff.mp hc).2) ?_
  refine within_ite (fun _ => within_singleQuoted h) ?_
  refine within_ite (fun _ => h1) ?_
  refine within_ite (fun _ => within_escape h) ?_
  refine within_ite (fun _ => within_dollar h) ?_
  refine within_ite (fun _ => h1) ?_
  refine within_ite (fun hc => h2 (Bool.and_eq_true_iff.mp hc).2) ?_
  refine within_ite (fun _ => within_operator h) ?_
  refine within_ite (fun hc => ?_) ?_
  · have hc := eq_of_beq (Bool.and_eq_true_iff.mp hc).1
    exact ⟨lt_scan _ h (by simp [newlineLength, hc, u]), scan_le _ (Nat.le_of_lt h)⟩
  refine within_ite (fun hc => ?_) ?_
  · simp only [Bool.and_eq_true, Bool.or_eq_true] at hc
    cases h3 : lx.ioPrefix o with
    | none => exact hl
    | some t => exact within_ioPrefix h3 hc.1
  refine within_ite (fun _ => h1) ?_
  refine within_ite (fun hc => ?_) hl
  simp only [Bool.and_eq_true, isExtglob] at hc
  exact h2 hc.2.1

theorem within_pattern (h : o < lx.limit) : lx.Within o (lx.pattern o mode).2 := by
  have h1 : lx.Within o (o + 1) := ⟨Nat.lt_succ_self o, h⟩
  have hle := lx.le_scan (fun e => !lx.isSpecial mode e) o
  have hge := scan_le (lx := lx) (fun e => !lx.isSpecial mode e) (Nat.le_of_lt h)
  have hstop := lx.scan_stop (fun e => !lx.isSpecial mode e) o
  unfold pattern
  dsimp only
  generalize lx.scan (fun e => !lx.isSpecial mode e) o = e at *
  split
  · rename_i hc
    simp only [Bool.or_eq_true, decide_eq_true_eq] at hc
    exact ⟨by show o < e; omega, hge⟩
  rename_i hc
  simp only [Bool.or_eq_true, decide_eq_true_eq, not_or] at hc
  obtain rfl : e = o := by omega
  have hsp : lx.isSpecial mode e = true := by
    rcases hstop with hs | hs
    · omega
    · simpa using hs
  split; · exact within_singleQuoted h
  split; · exact h1
  split; · exact within_escape h
  split; · exact within_dollar h
  split; · exact h1
  split; · exact within_blank ‹_›
  split
  · rename_i hn
    refine ⟨?_, newlineLength_le (Nat.le_of_lt h)⟩
    show e < e + lx.newlineLength e
    have : 0 < lx.newlineLength e := by
      simp only [oneOf, List.any_cons, List.any_nil, Bool.or_false, Bool.or_eq_true] at hn
      unfold newlineLength
      rcases hn with hn | hn
      · simp [hn]
      · have hc := eq_of_beq hn
        simp [isSpecial, oneOf, hc, u] at hsp
        simp [hc, u, hsp.2]
    omega
  · exact within_operator h

theorem within_quotedToken {t : Kind × Nat} (h : lx.quotedToken mode o = some t)
    (ho : o < lx.limit) : lx.Within o t.2 := by
  unfold quotedToken at h
  dsimp only at h
  repeat' split at h
  all_goals first
    | (cases h; done)
    | exact within_expansion h ho
    | (injection h with h; subst h
       first
       | exact ⟨Nat.lt_succ_self o, ho⟩
       | exact within_escape ho
       | (rename_i h2; exact ⟨by show o < o + 2; omega, lt_of_oneOf h2⟩)
       | (rename_i h2; simp only [Bool.and_eq_true] at h2
          exact ⟨by show o < o + 2; omega, lt_of_char h2.1⟩))

theorem within_quoted (h : o < lx.limit) : lx.Within o (lx.quoted o mode).2 := by
  have hle := lx.le_scan (fun e => (lx.quotedToken mode e).isNone) o
  have hge := scan_le (lx := lx) (fun e => (lx.quotedToken mode e).isNone) (Nat.le_of_lt h)
  have hstop := lx.scan_stop (fun e => (lx.quotedToken mode e).isNone) o
  unfold quoted
  dsimp only
  generalize lx.scan (fun e => (lx.quotedToken mode e).isNone) o = e at *
  split
  · rename_i hc
    simp only [Bool.or_eq_true, decide_eq_true_eq] at hc
    exact ⟨by show o < e; omega, hge⟩
  · rename_i hc
    simp only [Bool.or_eq_true, decide_eq_true_eq, not_or] at hc
    obtain rfl : e = o := by omega
    cases ht : lx.quotedToken mode e with
    | none => rw [ht] at hstop; simp at hstop; omega
    | some t => exact within_quotedToken ht h

theorem within_parameter (h : o < lx.limit) : lx.Within o (lx.parameter o mode).2 := by
  have h1 : lx.Within o (o + 1) := ⟨Nat.lt_succ_self o, h⟩
  unfold parameter
  dsimp only
  split; · exact h1
  split; · exact within_singleQuoted h
  split; · exact h1
  split; · exact within_escape h
  split; · exact within_dollar h
  split; · exact within_expansion_getD h
  exact within_scan _ h

theorem within_arithmetic (h : o < lx.limit) : lx.Within o (lx.arithmetic o).2 := by
  have h1 : lx.Within o (o + 1) := ⟨Nat.lt_succ_self o, h⟩
  unfold arithmetic
  dsimp only
  iterate 5 (split; · exact h1)
  split; · exact within_singleQuoted h
  split; · exact h1
  split; · exact within_escape h
  split; · exact within_dollar h
  split; · exact h1
  exact within_scan _ h

/-- どの字句モードでも、トークンは 1 文字以上進み、範囲を越えない。 -/
theorem next_bounds (lx : Lexer) (o : Nat) (mode : Mode) (h : o < lx.limit) :
    o < (lx.next o mode).2 ∧ (lx.next o mode).2 ≤ lx.limit := by
  unfold next
  rw [ite_eq_right (by omega)]
  cases mode
  all_goals first
    | exact within_unquoted h
    | exact within_pattern h
    | exact within_quoted h
    | exact within_parameter h
    | exact within_arithmetic h

/-! ### 復元 -/

/-- 位置ごとに任意の字句モードを選んで範囲の終端まで読んだときの、各トークンの範囲。 -/
def lex (lx : Lexer) (modeAt : Nat → Mode) (o : Nat) : List (Nat × Nat) :=
  if o < lx.limit then
    (o, (lx.next o (modeAt o)).2) :: lex lx modeAt (lx.next o (modeAt o)).2
  else []
termination_by lx.limit - o
decreasing_by have := lx.next_bounds o (modeAt o) ‹_›; omega

/-- 字句モードをどう選んでも、停止し、トークンをつなぐと元の範囲と一致する。 -/
theorem lex_lossless (lx : Lexer) (modeAt : Nat → Mode) (o : Nat) (h : o ≤ lx.limit) :
    (lx.lex modeAt o).flatMap (fun t => slice lx.text t.1 t.2) = slice lx.text o lx.limit := by
  fun_induction lex lx modeAt o with
  | case1 o h1 ih =>
    have hb := lx.next_bounds o (modeAt o) h1
    rw [List.flatMap_cons, ih hb.2]
    exact slice_append (Nat.le_of_lt hb.1) hb.2
  | case2 o h1 =>
    obtain rfl : o = lx.limit := by omega
    simp [slice]

/-! ### 各トークンの内容 -/

/-- 変数名は、先頭が数字でない英数字と `_` の最長の並び。 -/
theorem nameEnd_spec (lx : Lexer) (o : Nat) (h : isNameStart (lx.char o) = true) :
    (∀ i, o ≤ i → i < lx.nameEnd o →
      (isNameStart (lx.char i) || isDigit (lx.char i)) = true) ∧
    (isNameStart (lx.char (lx.nameEnd o)) || isDigit (lx.char (lx.nameEnd o))) = false := by
  unfold nameEnd
  simp only [h, Bool.not_true, Bool.false_eq_true, ite_false]
  constructor
  · intro i h1 h2
    rcases Nat.eq_or_lt_of_le h1 with rfl | h3
    · simp [h]
    · exact scan_all (fun e => isNameStart (lx.char e) || isDigit (lx.char e)) (o + 1) i h3 h2
  · rcases lx.scan_stop (fun e => isNameStart (lx.char e) || isDigit (lx.char e)) (o + 1)
      with h1 | h1
    · generalize lx.scan _ _ = e at *
      have : lx.char e = -1 := by unfold char; rw [ite_eq_right (by omega)]
      rw [this]; decide
    · exact h1

/-- `'...'` は最初の `'` で閉じ、`Unterminated` になるのは閉じる `'` がないときだけ。 -/
theorem singleQuoted_spec (lx : Lexer) (o : Nat) :
    (∃ e, lx.singleQuoted o = (.SingleQuoted, e + 1) ∧ o < e ∧ lx.char e = u '\'' ∧
      ∀ i, o < i → i < e → lx.char i ≠ u '\'') ∨
    (lx.singleQuoted o = (.Unterminated, lx.limit) ∧
      ∀ i, o < i → i < lx.limit → lx.char i ≠ u '\'') := by
  have hall := lx.scan_all (fun i => lx.char i != u '\'') (o + 1)
  have hstop := lx.scan_stop (fun i => lx.char i != u '\'') (o + 1)
  have hle := lx.le_scan (fun i => lx.char i != u '\'') (o + 1)
  unfold singleQuoted
  dsimp only
  generalize lx.scan (fun i => lx.char i != u '\'') (o + 1) = e at *
  split
  · left
    refine ⟨e, rfl, hle, ?_, fun i h1 h2 => by simpa using hall i h1 h2⟩
    rcases hstop with hs | hs
    · omega
    · simpa using hs
  · right
    exact ⟨rfl, fun i h1 h2 => by simpa using hall i h1 (by omega)⟩

/-- コメントは改行を含まず、改行の直前か範囲の終端まで続く。 -/
theorem comment_spec (lx : Lexer) (o : Nat) :
    (∀ i, o ≤ i → i < (lx.comment o).2 → lx.newlineLength i = 0) ∧
    (lx.limit ≤ (lx.comment o).2 ∨ 0 < lx.newlineLength (lx.comment o).2) := by
  constructor
  · intro i h1 h2
    simpa using lx.scan_all (fun e => lx.newlineLength e == 0) o i h1 h2
  · rcases lx.scan_stop (fun e => lx.newlineLength e == 0) o with h | h
    · exact .inl h
    · right
      have : lx.newlineLength (lx.scan (fun e => lx.newlineLength e == 0) o) ≠ 0 := by simpa using h
      show 0 < lx.newlineLength (lx.scan _ o)
      omega

/-- エスケープの終わりは、サロゲートペアの途中にならない。 -/
theorem escapeEnd_keeps_pairs (lx : Lexer) (o : Nat) (h : lx.escapeEnd o = o + 2) :
    ¬ (0xD800 ≤ lx.char (o + 1) ∧ lx.char (o + 1) ≤ 0xDBFF ∧
       0xDC00 ≤ lx.char (o + 2) ∧ lx.char (o + 2) ≤ 0xDFFF) := by
  intro ⟨h1, h2, h3, h4⟩
  unfold escapeEnd at h
  split at h
  · omega
  · simp [h1, h2, h3, h4] at h

end Lexer
end Shfex
