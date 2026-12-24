import Shfex.Suppression

/-!
CRLF を LF にする処理のモデルと証明。`core/format/format.mbt` の `convert_to_lf` と、
`core/lint/crlf_line_ending.mbt` の修正（SH014）を対象とする。

- `convert_output`: 取り除くのは、整形の抑制範囲の外にある CRLF の CR だけ。
- `no_new_crlf`: CR を取り除いても、離れていた CR と LF が新しい CRLF になることはない。
- `original_spec`: 変換後の位置は、元の位置に正しく戻る。
- `edits_ordered`: SH014 の編集は互いに競合しない。
-/

namespace Shfex.Crlf
open Suppression (Region regionAt Separated)

def char (text : Array Nat) (i : Nat) : Nat := text.getD i 0

/-- `j` から始まる CRLF があり、その直前は CR ではない。 -/
def isCrlf (text : Array Nat) (j : Nat) : Bool :=
  j + 1 < text.size && char text (j + 1) == 10 && char text j == 13 &&
    (j == 0 || char text (j - 1) != 13)

/-- 範囲の番号を進める `while`。 -/
def advance (regions : List Region) (j region : Nat) : Nat :=
  if region < regions.length ∧ (regionAt regions region).2 < j then advance regions j (region + 1)
  else region
termination_by regions.length - region

/-- 元のコードの `i` は、この `j` より 1 つ大きい。 -/
def loop (text : Array Nat) (regions : List Region) (j region copied : Nat)
    (output removed : List Nat) : List Nat × List Nat :=
  if j + 1 < text.size then
    if isCrlf text j then
      let region := advance regions j region
      if region < regions.length ∧ (regionAt regions region).1 ≤ j then
        loop text regions (j + 1) region copied output removed
      else loop text regions (j + 1) region (j + 1) (output ++ slice text copied j)
        (removed ++ [j - removed.length])
    else loop text regions (j + 1) region copied output removed
  else (output ++ slice text copied text.size, removed)
termination_by text.size - j

/-- 変換後の文字列と、除いた CR の変換後の位置。 -/
def convert (text : Array Nat) (regions : List Region) : List Nat × List Nat :=
  loop text regions 0 0 0 [] []

/-- `original` -/
def original (removed : List Nat) (offset : Nat) : Nat := offset + removed.countP (· < offset)

/-! ### 仕様 -/

/-- 取り除く CR。範囲の最後の行の改行も残すため、範囲の終わりの位置も含めて比べる。 -/
def isRemoved (text : Array Nat) (regions : List Region) (j : Nat) : Bool :=
  isCrlf text j && !regions.any (fun r => r.1 ≤ j && j ≤ r.2)

/-- `[0, n)` のうち取り除く位置。 -/
def deleted (text : Array Nat) (regions : List Region) (n : Nat) : List Nat :=
  (List.range n).filter (isRemoved text regions)

/-- `[0, n)` のうち残る文字。 -/
def kept (text : Array Nat) (regions : List Region) (n : Nat) : List Nat :=
  ((List.range n).filter (fun j => !isRemoved text regions j)).map (char text)

/-- 除いた各位置の、変換後の位置。`n` はそれまでに除いた数。 -/
def shifted (n : Nat) : List Nat → List Nat
  | [] => []
  | j :: js => (j - n) :: shifted (n + 1) js

/-! ### 証明 -/

theorem advance_spec {regions : List Region} (h : Separated regions) (j region : Nat)
    (hr : ∀ i, i < region → i < regions.length → (regionAt regions i).2 < j) :
    (∀ i, i < advance regions j region → i < regions.length → (regionAt regions i).2 < j) ∧
    ((advance regions j region < regions.length ∧
        (regionAt regions (advance regions j region)).1 ≤ j) ↔
      regions.any (fun r => r.1 ≤ j && j ≤ r.2) = true) := by
  fun_induction advance regions j region with
  | case1 region hc ih =>
    refine ih (fun i hi hin => ?_)
    by_cases he : i = region
    · rw [he]; exact hc.2
    · exact hr i (by omega) hin
  | case2 region hc =>
    refine ⟨hr, ?_⟩
    rw [List.any_eq_true]
    simp only [Bool.and_eq_true, decide_eq_true_eq]
    constructor
    · rintro ⟨h1, h2⟩
      have : regionAt regions region = regions[region] := by simp [regionAt, h1]
      refine ⟨regions[region], List.getElem_mem h1, ?_, ?_⟩ <;> rw [← this]
      · exact h2
      · simp only [h1, true_and] at hc; omega
    · rintro ⟨x, hx, h1, h2⟩
      obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hx
      have he : regionAt regions i = regions[i] := by simp [regionAt, hi]
      rw [← he] at h1 h2
      by_cases hir : i < region
      · have := hr i hir hi; omega
      · refine ⟨by omega, ?_⟩
        by_cases heq : i = region
        · rw [← heq]; exact h1
        · have := h.get (i := region) (j := i) (by omega) hi
          have := h.valid_at (i := region) (by omega)
          omega

theorem kept_succ (text : Array Nat) (regions : List Region) (n : Nat) :
    kept text regions (n + 1) =
      kept text regions n ++ if isRemoved text regions n then [] else [char text n] := by
  unfold kept
  rw [List.range_succ, List.filter_append, List.map_append]
  cases h : isRemoved text regions n <;> simp [h]

theorem deleted_succ (text : Array Nat) (regions : List Region) (n : Nat) :
    deleted text regions (n + 1) =
      deleted text regions n ++ if isRemoved text regions n then [n] else [] := by
  unfold deleted
  rw [List.range_succ, List.filter_append]
  cases h : isRemoved text regions n <;> simp [h]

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

theorem loop_eq (text : Array Nat) {regions : List Region} (h : Separated regions)
    (j region copied : Nat) (output removed : List Nat) (hj : j ≤ text.size) (hc : copied ≤ j)
    (hr : ∀ i, i < region → i < regions.length → (regionAt regions i).2 < j)
    (ho : output ++ slice text copied j = kept text regions j)
    (hd : removed = shifted 0 (deleted text regions j)) :
    loop text regions j region copied output removed =
      (kept text regions text.size, shifted 0 (deleted text regions text.size)) := by
  fun_induction loop text regions j region copied output removed with
  | case1 j region copied output removed hlt hcr region' hin ih =>
    obtain ⟨a1, a2⟩ := advance_spec h j region hr
    have hn : isRemoved text regions j = false := by
      rw [isRemoved, a2.mp hin]; simp
    refine ih (by omega) (by omega) (fun i hi hin => ?_) ?_ ?_
    · have := a1 i hi hin; omega
    · rw [slice_char hc (by omega), ← List.append_assoc, ho, kept_succ, hn]; simp
    · rw [deleted_succ, hn, hd]; simp
  | case2 j region copied output removed hlt hcr region' hin ih =>
    obtain ⟨a1, a2⟩ := advance_spec h j region hr
    have hn : isRemoved text regions j = true := by
      rw [isRemoved, hcr, Bool.eq_false_iff.mpr (fun h => hin (a2.mpr h))]; rfl
    refine ih (by omega) (Nat.le_refl _) (fun i hi hin => ?_) ?_ ?_
    · have := a1 i hi hin; omega
    · rw [slice_self, ho, kept_succ, hn]; simp
    · rw [deleted_succ, hn, hd, shifted_length]; simp [shifted_append]
  | case3 j region copied output removed hlt hcr ih =>
    have hn : isRemoved text regions j = false := by
      rw [isRemoved, Bool.eq_false_iff.mpr hcr]; rfl
    refine ih (by omega) (by omega) (fun i hi hin => ?_) ?_ ?_
    · have := hr i hi hin; omega
    · rw [slice_char hc (by omega), ← List.append_assoc, ho, kept_succ, hn]; simp
    · rw [deleted_succ, hn, hd]; simp
  | case4 j region copied output removed hge =>
    by_cases he : j = text.size
    · rw [← he, ho, hd]
    · obtain he : text.size = j + 1 := by omega
      have hn : isRemoved text regions j = false := by simp [isRemoved, isCrlf, he]
      rw [he, slice_char hc (by omega), ← List.append_assoc, ho, hd, kept_succ, deleted_succ, hn]
      simp

/-- 変換後の文字列は、取り除く CR のほかをすべて元の順に並べたもの。 -/
theorem convert_output (text : Array Nat) {regions : List Region} (h : Separated regions) :
    convert text regions =
      (kept text regions text.size, shifted 0 (deleted text regions text.size)) :=
  loop_eq text h 0 0 0 [] [] (Nat.zero_le _) (Nat.le_refl _) (by omega)
    (by simp [slice_self, kept]) (by simp [deleted, shifted])

/-- 変換後に隣り合う 2 文字 `a`、`b` の前が CR なら、元のソースでも隣り合っていた。したがって、
変換後の CRLF はどれも元のソースにあった CRLF である。 -/
theorem no_new_crlf (text : Array Nat) (regions : List Region) {a b : Nat} (hab : a < b)
    (hbetween : ∀ c, a < c → c < b → isRemoved text regions c = true)
    (ha : char text a = 13) : b = a + 1 := by
  by_cases h : b = a + 1
  · exact h
  · have h1 := hbetween (a + 1) (by omega) (by omega)
    simp [isRemoved, isCrlf, ha] at h1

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

/-- `original` が返す位置より前に残る文字は、ちょうど `p` 個。構文エラーの位置は、変換後と同じ
文字を指す。 -/
theorem original_spec (text : Array Nat) {regions : List Region} (h : Separated regions) (p : Nat) :
    let q := original (convert text regions).2 p
    q = p + (deleted text regions text.size).countP (· < q) := by
  rw [convert_output text h]
  dsimp only [original]
  have := original_shifted p (deleted text regions text.size) 0
    (List.pairwise_lt_range.filter _) (by simp)
  rw [Nat.add_zero] at this
  rw [this]

/-! ### SH014 -/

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
