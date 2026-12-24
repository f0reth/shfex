/-!
`core/syntax/line_index.mbt` のモデルと証明。

`position_spec`: 二分探索の結果は、行が「位置より前の LF の数」、桁が「その行の先頭からの距離」になる。
-/

namespace Shfex.LineIndex

/-- `new` のループ。 -/
def build (text : Array UInt16) (i : Nat) (starts : Array Nat) : Array Nat :=
  if h : i < text.size then
    build text (i + 1) (if text[i] == 10 then starts.push (i + 1) else starts)
  else starts
termination_by text.size - i

def new (text : Array UInt16) : Array Nat := build text 0 #[0]

/-- `position` の二分探索。 -/
def search (starts : Array Nat) (offset low high : Nat) : Nat :=
  if high - low > 1 then
    if starts.getD ((low + high) / 2) 0 ≤ offset then
      search starts offset ((low + high) / 2) high
    else search starts offset low ((low + high) / 2)
  else low
termination_by high - low

def position (starts : Array Nat) (offset : Nat) : Nat × Nat :=
  let line := search starts offset 0 starts.size
  (line, offset - starts.getD line 0)

/-! ### 仕様 -/

def isLf (text : Array UInt16) (i : Nat) : Bool := text.getD i 0 == 10

/-- `offset` より前にある LF の数。 -/
def lines (text : Array UInt16) : Nat → Nat
  | 0 => 0
  | i + 1 => lines text i + if isLf text i then 1 else 0

theorem lines_mono (text : Array UInt16) {a b : Nat} (h : a ≤ b) : lines text a ≤ lines text b := by
  induction h with
  | refl => exact Nat.le_refl _
  | step _ ih => exact Nat.le_trans ih (Nat.le_add_right _ _)

/-- `starts` は `i` までの各行の先頭を順に並べたもの。 -/
structure Valid (text : Array UInt16) (i : Nat) (starts : Array Nat) : Prop where
  size : starts.size = lines text i + 1
  index : ∀ k, k < starts.size → lines text (starts.getD k 0) = k
  head : ∀ k, k < starts.size → starts.getD k 0 = 0 ∨
    ∃ j, j < i ∧ starts.getD k 0 = j + 1 ∧ isLf text j = true

theorem build_valid (text : Array UInt16) (i : Nat) (starts : Array Nat)
    (hi : i ≤ text.size) (h : Valid text i starts) :
    Valid text text.size (build text i starts) := by
  fun_induction build text i starts with
  | case1 i starts hlt ih =>
    apply ih hlt
    have hlf : isLf text i = (text[i] == 10) := by simp [isLf, Array.getD, hlt]
    cases hc : (text[i] == 10) with
    | false =>
      simp only [Bool.false_eq_true, ↓reduceDIte]
      refine ⟨by simp [lines, hlf, hc, h.size], h.index, fun k hk => ?_⟩
      rcases h.head k hk with h0 | ⟨j, h1, h2⟩
      · exact .inl h0
      · exact .inr ⟨j, by omega, h2⟩
    | true =>
      simp only [↓reduceDIte]
      have hold : ∀ k, k < starts.size → (starts.push (i + 1)).getD k 0 = starts.getD k 0 := by
        intro k hk; simp [Array.getD, hk, Nat.lt_succ_of_lt hk, Array.getElem_push_lt]
      have hnew : (starts.push (i + 1)).getD starts.size 0 = i + 1 := by simp [Array.getD]
      refine ⟨by simp [lines, hlf, hc, h.size], fun k hk => ?_, fun k hk => ?_⟩
      · rw [Array.size_push] at hk
        rcases Nat.lt_succ_iff_lt_or_eq.mp hk with hk | rfl
        · rw [hold k hk]; exact h.index k hk
        · rw [hnew]; simp [lines, hlf, hc, h.size]
      · rw [Array.size_push] at hk
        rcases Nat.lt_succ_iff_lt_or_eq.mp hk with hk | rfl
        · rw [hold k hk]
          rcases h.head k hk with h0 | ⟨j, h1, h2⟩
          · exact .inl h0
          · exact .inr ⟨j, by omega, h2⟩
        · exact .inr ⟨i, Nat.lt_succ_self i, hnew, by rw [hlf, hc]⟩
  | case2 i starts hge =>
    obtain rfl : i = text.size := by omega
    exact h

theorem new_valid (text : Array UInt16) : Valid text text.size (new text) := by
  refine build_valid text 0 #[0] (Nat.zero_le _) ⟨rfl, ?_, ?_⟩
  · intro k hk; obtain rfl : k = 0 := by simpa using hk
    rfl
  · intro k hk; obtain rfl : k = 0 := by simpa using hk
    exact .inl rfl

/-- 二分探索が保つ条件。添字は常に配列の範囲内にある。 -/
theorem search_spec (starts : Array Nat) (offset low high : Nat)
    (h1 : low < high) (h2 : high ≤ starts.size) (h3 : starts.getD low 0 ≤ offset)
    (h4 : high = starts.size ∨ offset < starts.getD high 0) :
    search starts offset low high < starts.size ∧
    starts.getD (search starts offset low high) 0 ≤ offset ∧
    (search starts offset low high + 1 = starts.size ∨
      offset < starts.getD (search starts offset low high + 1) 0) := by
  fun_induction search starts offset low high with
  | case1 low high hgt hle ih => exact ih (by omega) h2 hle h4
  | case2 low high hgt hle ih => exact ih (by omega) (by omega) h3 (.inr (by omega))
  | case3 low high hgt =>
    obtain rfl : high = low + 1 := by omega
    exact ⟨by omega, h3, h4⟩

theorem position_spec (text : Array UInt16) (offset : Nat) (h : offset ≤ text.size) :
    let (line, column) := position (new text) offset
    line = lines text offset ∧
    column ≤ offset ∧
    -- 行の先頭は、ソースの先頭か LF の直後。
    (offset - column = 0 ∨ isLf text (offset - column - 1) = true) ∧
    -- 行の先頭から位置までに LF はない。
    ∀ i, offset - column ≤ i → i < offset → isLf text i = false := by
  have hv := new_valid text
  have h0 : (new text).getD 0 0 = 0 := by
    rcases hv.head 0 (by have := hv.size; omega) with h | ⟨j, _, hj, hlf⟩
    · exact h
    · have := hv.index 0 (by have := hv.size; omega)
      rw [hj] at this; simp [lines, hlf] at this
  obtain ⟨s1, s2, s3⟩ := search_spec (new text) offset 0 (new text).size
    (by have := hv.size; omega) (Nat.le_refl _) (by omega) (.inl rfl)
  unfold position
  dsimp only
  generalize search (new text) offset 0 (new text).size = k at *
  have hk := hv.index k s1
  have hline : k = lines text offset := by
    apply Nat.le_antisymm
    · have := lines_mono text s2; omega
    · rcases s3 with s3 | s3
      · have := lines_mono text h; have := hv.size; omega
      · have hlt : k + 1 < (new text).size := by
          apply Nat.lt_of_not_le; intro hge
          simp [Array.getD, Nat.not_lt.mpr hge] at s3
        have hn := hv.index (k + 1) hlt
        rcases hv.head (k + 1) hlt with h' | ⟨j, _, hj, hlf⟩
        · omega
        · rw [hj] at hn s3
          have := lines_mono text (Nat.le_of_lt_succ s3)
          simp only [lines, hlf, ite_true] at hn
          omega
  have hsub : offset - (offset - (new text).getD k 0) = (new text).getD k 0 := by omega
  rw [hsub]
  refine ⟨hline, Nat.sub_le _ _, ?_, ?_⟩
  · rcases hv.head k s1 with h' | ⟨j, _, hj, hlf⟩
    · exact .inl h'
    · right; rw [hj]; exact hlf
  · intro i h1 h2
    cases hc : isLf text i with
    | false => rfl
    | true =>
      have a := lines_mono text h1
      have b := lines_mono text (Nat.succ_le_of_lt h2)
      simp only [lines, hc, ite_true] at b
      omega

end Shfex.LineIndex
