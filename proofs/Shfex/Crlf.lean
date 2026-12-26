import Shfex.Fix

/-!
改行コードを LF にする処理のモデルと証明。`core/format/format.mbt` の `convert_to_lf` と、
`core/lint/crlf_line_ending.mbt` の修正（SH014）を対象とする。

- `convert_output`: 取り除くのは LF の直前に連続する CR だけで、ほかの CR は LF になり、残りの文字は
  変わらない。
- `convert_no_cr`、`convert_idempotent`: 変換後に CR は残らず、もう一度変換しても変わらない。
- `original_spec`: 変換後の位置は、元の位置に正しく戻る。
- `edits_ordered`: SH014 の編集は互いに競合しない。
-/

namespace Shfex.Crlf

def char (text : Array Nat) (i : Nat) : Nat := text.getD i 0

/-- `i` から連続する CR の終わり。内側の `while`。 -/
def runEnd (text : Array Nat) (i : Nat) : Nat :=
  if i < text.size ∧ char text i = 13 then runEnd text (i + 1) else i
termination_by text.size - i

theorem le_runEnd (text : Array Nat) (i : Nat) : i ≤ runEnd text i := by
  fun_induction runEnd text i <;> omega

theorem lt_runEnd {text : Array Nat} {i : Nat} (h : i < text.size) (hc : char text i = 13) :
    i < runEnd text i := by
  rw [runEnd, ite_eq_left ⟨h, hc⟩]
  exact le_runEnd text (i + 1)

theorem runEnd_le {text : Array Nat} {i : Nat} (h : i ≤ text.size) : runEnd text i ≤ text.size := by
  fun_induction runEnd text i with
  | case1 i hc ih => exact ih hc.1
  | case2 i hc => exact h

/-- `i` から `n` 個の、取り除く CR の位置を加える。 -/
def push (removed : List Nat) (i : Nat) : Nat → List Nat
  | 0 => removed
  | n + 1 => push (removed ++ [i - removed.length]) (i + 1) n

def loop (text : Array Nat) (i copied : Nat) (output removed : List Nat) : List Nat × List Nat :=
  if h : i < text.size then
    if hc : char text i = 13 then
      if runEnd text i < text.size ∧ char text (runEnd text i) = 10 then
        loop text (runEnd text i) (runEnd text i) (output ++ slice text copied i)
          (push removed i (runEnd text i - i))
      else
        loop text (runEnd text i) (runEnd text i)
          (output ++ slice text copied i ++ List.replicate (runEnd text i - i) 10) removed
    else loop text (i + 1) copied output removed
  else (output ++ slice text copied text.size, removed)
termination_by text.size - i
decreasing_by
  · have := lt_runEnd h hc; omega
  · have := lt_runEnd h hc; omega
  · omega

/-- 変換後の文字列と、除いた CR の変換後の位置。CR がなければ省略する分岐は、
`loop_clean` のとおり結果を変えない。 -/
def convert (text : Array Nat) : List Nat × List Nat := loop text 0 0 [] []

/-- `original` -/
def original (removed : List Nat) (offset : Nat) : Nat := offset + removed.countP (· < offset)

/-! ### 仕様 -/

/-- 取り除く CR。連続する CR の直後に LF がある。 -/
def isRemoved (text : Array Nat) (j : Nat) : Bool :=
  char text j == 13 && decide (runEnd text j < text.size ∧ char text (runEnd text j) = 10)

/-- 残る文字の、変換後の値。 -/
def value (text : Array Nat) (j : Nat) : Nat := if char text j = 13 then 10 else char text j

/-- `[0, n)` のうち取り除く位置。 -/
def deleted (text : Array Nat) (n : Nat) : List Nat := (List.range n).filter (isRemoved text)

/-- `[0, n)` のうち残る文字。 -/
def kept (text : Array Nat) (n : Nat) : List Nat :=
  ((List.range n).filter (fun j => !isRemoved text j)).map (value text)

/-- 除いた各位置の、変換後の位置。`n` はそれまでに除いた数。 -/
def shifted (n : Nat) : List Nat → List Nat
  | [] => []
  | j :: js => (j - n) :: shifted (n + 1) js

/-! ### 証明 -/

theorem kept_succ (text : Array Nat) (n : Nat) :
    kept text (n + 1) = kept text n ++ if isRemoved text n then [] else [value text n] := by
  unfold kept
  rw [List.range_succ, List.filter_append, List.map_append]
  cases h : isRemoved text n <;> simp [h]

theorem deleted_succ (text : Array Nat) (n : Nat) :
    deleted text (n + 1) = deleted text n ++ if isRemoved text n then [n] else [] := by
  unfold deleted
  rw [List.range_succ, List.filter_append]
  cases h : isRemoved text n <;> simp [h]

theorem shifted_append (n : Nat) (xs : List Nat) (j : Nat) :
    shifted n (xs ++ [j]) = shifted n xs ++ [j - (n + xs.length)] := by
  induction xs generalizing n with
  | nil => simp [shifted]
  | cons x xs ih =>
    simp only [List.cons_append, shifted, ih, List.length_cons]
    congr 4; omega

theorem shifted_length (n : Nat) (xs : List Nat) : (shifted n xs).length = xs.length := by
  induction xs generalizing n with
  | nil => rfl
  | cons x xs ih => simp [shifted, ih]

theorem slice_char {text : Array Nat} {a b : Nat} (h1 : a ≤ b) (h2 : b < text.size) :
    slice text a (b + 1) = slice text a b ++ [char text b] := by
  rw [slice_succ h1 h2]; simp [char, Array.getD, h2]

/-- 連続する CR は、どれも同じ終わりを持つ。 -/
theorem run_spec (text : Array Nat) (i : Nat) :
    ∀ j, i ≤ j → j < runEnd text i → char text j = 13 ∧ runEnd text j = runEnd text i := by
  fun_induction runEnd text i with
  | case1 i hc ih =>
    intro j h1 h2
    by_cases h : j = i
    · subst h
      exact ⟨hc.2, by rw [runEnd, ite_eq_left hc]⟩
    · exact ih j (by omega) h2
  | case2 i hc => intro j h1 h2; omega

theorem run_removed {text : Array Nat} {i n : Nat}
    (h : ∀ j, i ≤ j → j < i + n → isRemoved text j = true) :
    kept text (i + n) = kept text i ∧
      push (shifted 0 (deleted text i)) i n = shifted 0 (deleted text (i + n)) := by
  induction n generalizing i with
  | zero => exact ⟨rfl, rfl⟩
  | succ n ih =>
    have hi := h i (Nat.le_refl _) (by omega)
    obtain ⟨h1, h2⟩ := ih (i := i + 1) (fun j a b => h j (by omega) (by omega))
    rw [show i + (n + 1) = i + 1 + n by omega]
    constructor
    · rw [h1, kept_succ, hi]; simp
    · rw [← h2, push, deleted_succ, hi, shifted_length]; simp [shifted_append]

theorem run_replaced {text : Array Nat} {i n : Nat}
    (h : ∀ j, i ≤ j → j < i + n → isRemoved text j = false ∧ char text j = 13) :
    kept text (i + n) = kept text i ++ List.replicate n 10 ∧
      deleted text (i + n) = deleted text i := by
  induction n with
  | zero => simp
  | succ n ih =>
    obtain ⟨h1, h2⟩ := ih (fun j a b => h j a (by omega))
    obtain ⟨a, b⟩ := h (i + n) (by omega) (by omega)
    constructor
    · rw [← Nat.add_assoc, kept_succ, h1, a, List.replicate_succ']; simp [value, b]
    · rw [← Nat.add_assoc, deleted_succ, h2, a]; simp

theorem loop_eq (text : Array Nat) (i copied : Nat) (output removed : List Nat)
    (hi : i ≤ text.size) (hc : copied ≤ i) (ho : output ++ slice text copied i = kept text i)
    (hd : removed = shifted 0 (deleted text i)) :
    loop text i copied output removed =
      (kept text text.size, shifted 0 (deleted text text.size)) := by
  fun_induction loop text i copied output removed with
  | case1 i copied output removed hlt hcr hlf ih =>
    have hle := le_runEnd text i
    obtain ⟨h1, h2⟩ := run_removed (text := text) (i := i) (n := runEnd text i - i)
      (fun j a b => by
        obtain ⟨c, e⟩ := run_spec text i j a (by omega)
        simp [isRemoved, c, e, hlf])
    rw [Nat.add_sub_cancel' hle] at h1 h2
    exact ih (runEnd_le hi) (Nat.le_refl _) (by rw [slice_self, ho, h1]; simp) (by rw [hd, h2])
  | case2 i copied output removed hlt hcr hlf ih =>
    have hle := le_runEnd text i
    obtain ⟨h1, h2⟩ := run_replaced (text := text) (i := i) (n := runEnd text i - i)
      (fun j a b => by
        obtain ⟨c, e⟩ := run_spec text i j a (by omega)
        refine ⟨?_, c⟩
        rw [isRemoved, e, decide_eq_false hlf, Bool.and_false])
    rw [Nat.add_sub_cancel' hle] at h1 h2
    exact ih (runEnd_le hi) (Nat.le_refl _) (by rw [slice_self, ho, h1]; simp) (by rw [hd, h2])
  | case3 i copied output removed hlt hcr ih =>
    have hn : isRemoved text i = false := by simp [isRemoved, hcr]
    refine ih hlt (by omega) ?_ ?_
    · rw [slice_char hc hlt, ← List.append_assoc, ho, kept_succ, hn]; simp [value, hcr]
    · rw [deleted_succ, hn, hd]; simp
  | case4 i copied output removed hge =>
    obtain rfl : i = text.size := by omega
    rw [ho, hd]

/-- 変換後の文字列は、取り除く CR のほかをすべて元の順に並べ、残った CR を LF にしたもの。 -/
theorem convert_output (text : Array Nat) :
    convert text = (kept text text.size, shifted 0 (deleted text text.size)) :=
  loop_eq text 0 0 [] [] (Nat.zero_le _) (Nat.le_refl _) (by simp [slice_self, kept])
    (by simp [deleted, shifted])

theorem convert_no_cr (text : Array Nat) : 13 ∉ (convert text).1 := by
  rw [convert_output]
  intro h
  obtain ⟨j, _, h⟩ := List.mem_map.mp h
  unfold value at h
  split at h
  · cases h
  · contradiction

/-- CR がなければ、何も変えない。 -/
theorem loop_clean (text : Array Nat) (h : ∀ i, char text i ≠ 13) (i copied : Nat)
    (output removed : List Nat) :
    loop text i copied output removed = (output ++ slice text copied text.size, removed) := by
  fun_induction loop text i copied output removed with
  | case1 i _ _ _ _ hcr => exact absurd hcr (h i)
  | case2 i _ _ _ _ hcr => exact absurd hcr (h i)
  | case3 _ _ _ _ _ _ ih => exact ih
  | case4 => rfl

theorem convert_idempotent (text : Array Nat) :
    convert (convert text).1.toArray = ((convert text).1, []) := by
  have hn := convert_no_cr text
  generalize (convert text).1 = output at hn
  rw [convert, loop_clean, slice_full]
  · simp
  · intro i h
    unfold char at h
    by_cases hi : i < output.length
    · simp only [Array.getD, List.size_toArray, hi, dite_true] at h
      exact hn (h ▸ List.getElem_mem hi)
    · simp [Array.getD, hi] at h

theorem original_shifted (p : Nat) (js : List Nat) (n : Nat) (hs : js.Pairwise (· < ·))
    (hn : ∀ j ∈ js, n ≤ j) :
    js.countP (· < p + n + (shifted n js).countP (· < p)) = (shifted n js).countP (· < p) := by
  induction js generalizing n with
  | nil => rfl
  | cons j js ih =>
    obtain ⟨h1, h2⟩ := List.pairwise_cons.mp hs
    have h0 := hn j (List.mem_cons_self ..)
    have ih := ih (n + 1) h2 (fun x m => by have := h1 x m; omega)
    by_cases h : j - n < p
    · have e : (shifted n (j :: js)).countP (· < p) = (shifted (n + 1) js).countP (· < p) + 1 := by
        simp [shifted, h]
      rw [e, List.countP_cons_of_pos (by simp; omega)]
      congr 1
      rw [← ih]
      congr 1
      funext x; congr 1; rw [ih]; simp only [eq_iff_iff]; omega
    · have hz : ∀ (js : List Nat) (n : Nat), js.Pairwise (· < ·) → (∀ x ∈ js, p + n ≤ x) →
          (shifted n js).countP (· < p) = 0 := by
        intro js
        induction js with
        | nil => intros; rfl
        | cons y ys ih =>
          intro n hs hy
          obtain ⟨k1, k2⟩ := List.pairwise_cons.mp hs
          have := hy y (List.mem_cons_self ..)
          rw [shifted, List.countP_cons_of_neg (by simp; omega)]
          exact ih (n + 1) k2 (fun x m => by have := k1 x m; omega)
      have hall : ∀ x ∈ j :: js, p + n ≤ x := by
        intro x m
        rcases List.mem_cons.mp m with rfl | m
        · omega
        · have := h1 x m; omega
      rw [hz _ n hs hall, List.countP_eq_zero]
      intro x m
      have := hall x m
      simp; omega

/-- `original` が返す位置より前に残る文字は、ちょうど `p` 個。診断の位置は、変換後と同じ文字を
指す。 -/
theorem original_spec (text : Array Nat) (p : Nat) :
    let q := original (convert text).2 p
    q = p + (deleted text text.size).countP (· < q) := by
  rw [convert_output text]
  dsimp only [original]
  have := original_shifted p (deleted text text.size) 0
    (List.pairwise_lt_range.filter _) (by simp)
  rw [Nat.add_zero] at this
  rw [this]

/-! ### SH014 -/

/-- `j` から始まる CRLF があり、その直前は CR ではない。 -/
def isCrlf (text : Array Nat) (j : Nat) : Bool :=
  j + 1 < text.size && char text (j + 1) == 10 && char text j == 13 &&
    (j == 0 || char text (j - 1) != 13)

/-- 修正の編集。`isCovered` は、その位置の診断が抑制されているかどうか。 -/
def edits (text : Array Nat) (isCovered : Nat → Bool) : List Fix.Edit :=
  ((List.range (text.size - 1)).filter (fun j => isCrlf text j && !isCovered j)).map
    fun j => ⟨j, j + 1, []⟩

theorem edits_ordered (text : Array Nat) (isCovered : Nat → Bool) :
    Fix.Ordered (edits text isCovered) ∧ ∀ e ∈ edits text isCovered, e.stop ≤ text.size := by
  unfold edits
  refine ⟨⟨?_, ?_⟩, ?_⟩
  · rw [List.pairwise_map]
    refine (List.pairwise_lt_range.filter _).imp (fun {a b} h => ?_)
    rw [Fix.before_iff (by simp) (by simp)]
    simp only; omega
  · intro e he
    obtain ⟨j, _, rfl⟩ := List.mem_map.mp he
    simp
  · intro e he
    obtain ⟨j, hj, rfl⟩ := List.mem_map.mp he
    have := List.mem_range.mp (List.mem_filter.mp hj).1
    simp only; omega

end Shfex.Crlf
