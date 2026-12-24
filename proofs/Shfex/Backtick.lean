import Shfex.LexerProofs

/-!
`core/parser/word.mbt` の `backtick` と `unescaped_backtick` のモデルと証明。

`unescape_spec`: エスケープを外した文字列と、元のソースの位置への対応表は 1 文字ずつ対応し、
対応表は閉じる `` ` `` の位置でちょうど終わる。したがって内側の Parser が
対応表の範囲外を参照することはなく、内側のトークンも元のソースを隙間なく覆う。
-/

namespace Shfex.Backtick
open Lexer

variable {lx : Lexer} {quoted : Bool}

def isEscape (lx : Lexer) (quoted : Bool) (offset : Nat) : Bool :=
  oneOf (lx.char (offset + 1)) ['$', '`', '\\'] || (lx.char (offset + 1) == u '"' && quoted)

/-- 閉じる `` ` `` の位置。なければ範囲の終端。 -/
def findClose (lx : Lexer) (close : Nat) : Nat :=
  if close < lx.limit then
    if lx.char close == u '`' then close
    else if lx.char close == u '\\' && close + 1 < lx.limit then findClose lx (close + 2)
    else findClose lx (close + 1)
  else close
termination_by lx.limit - close

/-- 位置の対応表は、元のコードで `at` を適用する前の位置で表す。 -/
def unescape (lx : Lexer) (quoted : Bool) (close offset copied : Nat)
    (text : List UInt16) (origin : List Nat) : List UInt16 × List Nat :=
  if offset < close then
    if lx.char offset == u '\\' && isEscape lx quoted offset then
      unescape lx quoted close (offset + 2) (offset + 1)
        (text ++ slice lx.text copied offset) (origin ++ [offset])
    else unescape lx quoted close (offset + 1) copied text (origin ++ [offset])
  else (text ++ slice lx.text copied close, origin ++ [close])
termination_by close - offset

/-! ### 仕様 -/

/-- 残る各文字の、元のソースでの始まり。 -/
def starts (lx : Lexer) (quoted : Bool) (close offset : Nat) : List Nat :=
  if offset < close then
    offset :: starts lx quoted close
      (if lx.char offset == u '\\' && isEscape lx quoted offset then offset + 2 else offset + 1)
  else []
termination_by close - offset
decreasing_by split <;> omega

/-- `offset` から始まる文字。エスケープなら `\` の次。 -/
def unitAt (lx : Lexer) (quoted : Bool) (offset : Nat) : UInt16 :=
  if lx.char offset == u '\\' && isEscape lx quoted offset then lx.text.getD (offset + 1) 0
  else lx.text.getD offset 0

/-! ### 証明 -/

theorem findClose_bounds (h : o ≤ lx.limit) :
    o ≤ findClose lx o ∧ findClose lx o ≤ lx.limit := by
  fun_induction findClose lx o with
  | case1 => omega
  | case2 o _ _ h1 ih =>
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h1
    have := ih h1.2; omega
  | case3 o h1 _ _ ih => have := ih h1; omega
  | case4 => omega

theorem findClose_stop (o : Nat) :
    lx.limit ≤ findClose lx o ∨ (lx.char (findClose lx o) == u '`') = true := by
  fun_induction findClose lx o with
  | case1 _ _ h => exact .inr h
  | case2 _ _ _ _ ih => exact ih
  | case3 _ _ _ _ ih => exact ih
  | case4 => left; omega

theorem slice_getD {text : Array UInt16} {a b : Nat} (h1 : a ≤ b) (h2 : b < text.size) :
    slice text a (b + 1) = slice text a b ++ [text.getD b 0] := by
  rw [slice_succ h1 h2]; simp [Array.getD, h2]

theorem step_plain {close o : Nat} (h : o < close)
    (he : (lx.char o == u '\\' && isEscape lx quoted o) = false) :
    starts lx quoted close o = o :: starts lx quoted close (o + 1) ∧
    unitAt lx quoted o = lx.text.getD o 0 ∧
    ∀ copied text origin, unescape lx quoted close o copied text origin =
      unescape lx quoted close (o + 1) copied text (origin ++ [o]) := by
  refine ⟨?_, ?_, fun copied text origin => ?_⟩
  · rw [starts]; simp [h, he]
  · simp [unitAt, he]
  · rw [unescape]; simp [h, he]

theorem unescape_eq (hw : lx.limit ≤ lx.text.size) (o copied : Nat) (text : List UInt16)
    (origin : List Nat) (hc : copied ≤ o) (ho : o ≤ lx.limit) :
    unescape lx quoted (findClose lx o) o copied text origin =
      (text ++ slice lx.text copied o ++
          (starts lx quoted (findClose lx o) o).map (unitAt lx quoted),
        origin ++ starts lx quoted (findClose lx o) o ++ [findClose lx o]) := by
  have done : ∀ o copied text origin, unescape lx quoted o o copied text origin =
      (text ++ slice lx.text copied o ++ (starts lx quoted o o).map (unitAt lx quoted),
        origin ++ starts lx quoted o o ++ [o]) := by
    intro o copied text origin
    rw [unescape, starts]; simp
  fun_induction findClose lx o generalizing copied text origin with
  | case1 o => exact done o copied text origin
  | case4 o => exact done o copied text origin
  | case2 o h1 h2 h3 ih =>
    simp only [Bool.and_eq_true, decide_eq_true_eq] at h3
    have hb := findClose_bounds (lx := lx) (o := o + 2) h3.2
    generalize findClose lx (o + 2) = close at *
    cases he : isEscape lx quoted o with
    | true =>
      have hs : starts lx quoted close o = o :: starts lx quoted close (o + 2) := by
        rw [starts]; simp [show o < close by omega, h3.1, he]
      have hu : unitAt lx quoted o = lx.text.getD (o + 1) 0 := by simp [unitAt, h3.1, he]
      rw [unescape]
      simp only [show o < close by omega, h3.1, he, Bool.and_self, ite_true]
      rw [ih _ _ _ (by omega) h3.2, hs,
        slice_getD (a := o + 1) (b := o + 1) (Nat.le_refl _) (by omega), slice_self]
      simp [hu]
    | false =>
      -- `\` の次の文字は `` ` `` でも `\` でもないので、2 つの走査の位置は再び揃う。
      obtain ⟨s1, u1, e1⟩ := step_plain (lx := lx) (quoted := quoted) (close := close) (o := o)
        (by omega) (by simp [he])
      have hn : (lx.char (o + 1) == u '\\') = false := by
        simp only [isEscape, oneOf, List.any_cons, List.any_nil, Bool.or_false,
          Bool.or_eq_false_iff] at he
        exact he.1.2.2
      obtain ⟨s2, u2, e2⟩ := step_plain (lx := lx) (quoted := quoted) (close := close) (o := o + 1)
        (by omega) (by simp [hn])
      rw [e1, e2, ih _ _ _ (by omega) h3.2, s1, s2,
        slice_getD (b := o + 1) (by omega) (by omega), slice_getD hc (by omega)]
      simp [u1, u2]
  | case3 o h1 h2 h3 ih =>
    have hb := findClose_bounds (lx := lx) (o := o + 1) h1
    generalize findClose lx (o + 1) = close at *
    have he : (lx.char o == u '\\' && isEscape lx quoted o) = false := by
      cases hc : (lx.char o == u '\\') with
      | false => rfl
      | true =>
        have : ¬ o + 1 < lx.limit := by intro h; simp [hc, h] at h3
        have : lx.char (o + 1) = -1 := by unfold char; rw [ite_eq_right this]
        simp [isEscape, oneOf, this, u]
    obtain ⟨s1, u1, e1⟩ := step_plain (lx := lx) (quoted := quoted) (close := close) (o := o)
      (by omega) he
    rw [e1, ih _ _ _ (by omega) h1, s1, slice_getD hc (by omega)]
    simp [u1]

theorem starts_sorted (close o : Nat) :
    (∀ p ∈ starts lx quoted close o, o ≤ p ∧ p < close) ∧
    (starts lx quoted close o).Pairwise (· < ·) := by
  fun_induction starts lx quoted close o with
  | case1 o h ih =>
    have hstep : ∀ p ∈ starts lx quoted close
        (if (lx.char o == u '\\' && isEscape lx quoted o) = true then o + 2 else o + 1),
        o < p ∧ p < close := by
      intro p hp
      have := ih.1 p hp
      split at this <;> omega
    refine ⟨fun p hp => ?_, List.pairwise_cons.mpr ⟨fun p hp => (hstep p hp).1, ih.2⟩⟩
    rcases List.mem_cons.mp hp with rfl | hp
    · exact ⟨Nat.le_refl _, h⟩
    · have := hstep p hp; omega
  | case2 => simp

/-- `o` は開始の `` ` `` の直後の位置。 -/
theorem unescape_spec (hw : lx.limit ≤ lx.text.size) (o : Nat) (ho : o ≤ lx.limit) :
    let close := findClose lx o
    let (text, origin) := unescape lx quoted close o o [] []
    -- 対応表は文字列より 1 つだけ長く、文字列の終端も変換できる。
    origin.length = text.length + 1 ∧
    -- 最後は閉じる位置で、狭義単調増加。
    origin.getLast? = some close ∧
    origin.Pairwise (· < ·) ∧
    (∀ p ∈ origin, o ≤ p ∧ p ≤ close) ∧
    -- 各文字は、対応する位置の文字かエスケープされた文字。
    text = origin.dropLast.map (unitAt lx quoted) := by
  have hs := starts_sorted (lx := lx) (quoted := quoted) (findClose lx o) o
  have hb := findClose_bounds ho
  dsimp only
  rw [unescape_eq hw o o [] [] (Nat.le_refl _) ho]
  simp only [slice_self, List.nil_append]
  refine ⟨by simp, by simp, ?_, ?_, by simp⟩
  · rw [List.pairwise_append]
    refine ⟨hs.2, by simp, fun a ha b hb => ?_⟩
    rw [List.mem_singleton.mp hb]; exact (hs.1 a ha).2
  · intro p hp
    rcases List.mem_append.mp hp with hp | hp
    · have := hs.1 p hp; omega
    · rw [List.mem_singleton.mp hp]; omega

end Shfex.Backtick
