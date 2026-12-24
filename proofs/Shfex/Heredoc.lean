import Shfex.Search

/-!
`core/format/printer.mbt` の `is_heredoc_pending` のモデルと証明。

`isPending_iff`: 累積の最大値と二分探索による判定は、「`offset` より前に始まり、本文が `offset`
以降にある heredoc がある」ことと同じ。Formatter はこの判定が偽の位置でだけ改行を加える。
-/

namespace Shfex.Heredoc

/-- `Printer::new` のループ。各要素は heredoc の開始位置と本文の開始位置で、結果の 2 つ目は
それまでの本文の開始位置の最大値。 -/
def build (last : Nat) : List (Nat × Nat) → List (Nat × Nat)
  | [] => []
  | (redirect, body) :: rest =>
    let body := if last > body then last else body
    (redirect, body) :: build body rest

def isPending (pending : List (Nat × Nat)) (offset : Nat) : Bool :=
  let low := lowerBound (fun i => (pending.getD i (0, 0)).1 < offset) 0 pending.length
  low > 0 && (pending.getD (low - 1) (0, 0)).2 ≥ offset

theorem build_spec (last : Nat) (hs : List (Nat × Nat)) :
    (build last hs).length = hs.length ∧
    ∀ i, i < hs.length →
      ((build last hs).getD i (0, 0)).1 = (hs.getD i (0, 0)).1 ∧
      ∀ x, x ≤ ((build last hs).getD i (0, 0)).2 ↔
        x ≤ last ∨ ∃ k, k ≤ i ∧ x ≤ (hs.getD k (0, 0)).2 := by
  induction hs generalizing last with
  | nil => simp [build]
  | cons h hs ih =>
    obtain ⟨r, b⟩ := h
    simp only [build]
    generalize hm : (if last > b then last else b) = m
    have hm' : ∀ x, x ≤ m ↔ x ≤ last ∨ x ≤ b := by intro x; subst hm; split <;> omega
    obtain ⟨h1, h2⟩ := ih m
    refine ⟨by simp [h1], fun i hi => ?_⟩
    cases i with
    | zero =>
      refine ⟨rfl, fun x => ?_⟩
      simp only [List.getD_cons_zero, Nat.le_zero_eq, exists_eq_left]
      exact hm' x
    | succ i =>
      obtain ⟨a, c⟩ := h2 i (by simpa using hi)
      refine ⟨by simpa using a, fun x => ?_⟩
      simp only [List.getD_cons_succ]
      rw [c x, hm' x]
      constructor
      · rintro ((h | h) | ⟨k, hk, h⟩)
        · exact .inl h
        · exact .inr ⟨0, by omega, by simpa using h⟩
        · exact .inr ⟨k + 1, by omega, by simpa using h⟩
      · rintro (h | ⟨k, hk, h⟩)
        · exact .inl (.inl h)
        · cases k with
          | zero => exact .inl (.inr (by simpa using h))
          | succ k => exact .inr ⟨k, by omega, by simpa using h⟩

/-- 前提は、構文木を前から順にたどるので heredoc が開始位置の順に並ぶこと。 -/
theorem isPending_iff (hs : List (Nat × Nat)) (hsorted : hs.Pairwise (·.1 ≤ ·.1)) (offset : Nat)
    (h0 : 0 < offset) :
    isPending (build 0 hs) offset = true ↔ ∃ h ∈ hs, h.1 < offset ∧ offset ≤ h.2 := by
  obtain ⟨hl, hb⟩ := build_spec 0 hs
  have mono : ∀ i j, i ≤ j → j < hs.length → (hs.getD i (0, 0)).1 ≤ (hs.getD j (0, 0)).1 := by
    intro i j hij hj
    by_cases he : i = j
    · rw [he]; exact Nat.le_refl _
    · have := List.pairwise_iff_getElem.mp hsorted i j (by omega) hj (by omega)
      simpa [hj, show i < hs.length by omega] using this
  have hspec := lowerBound_full (n := (build 0 hs).length)
    (p := fun i => ((build 0 hs).getD i (0, 0)).1 < offset) (by
      intro i j hij hj hp
      simp only [decide_eq_true_eq] at *
      rw [(hb i (by omega)).1]; rw [(hb j (by omega)).1] at hp
      have := mono i j hij (by omega); omega)
  unfold isPending
  generalize lowerBound _ 0 (build 0 hs).length = low at *
  obtain ⟨h1, h2, h3⟩ := hspec
  simp only [decide_eq_true_eq, decide_eq_false_iff_not, Bool.and_eq_true, ge_iff_le] at *
  constructor
  · rintro ⟨hpos, hge⟩
    rcases ((hb (low - 1) (by omega)).2 offset).mp hge with h | ⟨k, hk, h⟩
    · omega
    · have hkl : k < hs.length := by omega
      have := h2 k (by omega)
      rw [(hb k hkl).1] at this
      refine ⟨hs[k], List.getElem_mem hkl, ?_, ?_⟩
      · simpa [hkl] using this
      · simpa [hkl] using h
  · rintro ⟨x, hx, hx1, hx2⟩
    obtain ⟨k, hk, rfl⟩ := List.getElem_of_mem hx
    have hkl : k < low := by
      by_cases h : k < low
      · exact h
      · have := h3 k (by omega) (by omega)
        rw [(hb k hk).1] at this
        simp [hk] at this; omega
    refine ⟨by omega, ((hb (low - 1) (by omega)).2 offset).mpr (.inr ⟨k, by omega, ?_⟩)⟩
    simpa [hk] using hx2

end Shfex.Heredoc
