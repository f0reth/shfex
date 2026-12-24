/-!
二分探索のモデルと証明。`core/fix` の `first_ending_from`、`core/format` の `first_region` と
`is_heredoc_pending`、`core/lint` の `following` が同じ形のループを使う。
-/

namespace Shfex

/-- `while low < high` のループ。`p` は「`low = middle + 1` に進む」条件。 -/
def lowerBound (p : Nat → Bool) (low high : Nat) : Nat :=
  if low < high then
    if p ((low + high) / 2) then lowerBound p ((low + high) / 2 + 1) high
    else lowerBound p low ((low + high) / 2)
  else low
termination_by high - low

/-- `p` が先頭側でだけ真なら、結果は `p` が偽になる最初の番号。 -/
theorem lowerBound_spec {p : Nat → Bool} {n : Nat}
    (mono : ∀ i j, i ≤ j → j < n → p j = true → p i = true)
    (low high : Nat) (hle : low ≤ high) (hn : high ≤ n)
    (hlow : ∀ i, i < low → p i = true) (hhigh : ∀ i, high ≤ i → i < n → p i = false) :
    lowerBound p low high ≤ n ∧
    (∀ i, i < lowerBound p low high → p i = true) ∧
    (∀ i, lowerBound p low high ≤ i → i < n → p i = false) := by
  fun_induction lowerBound p low high with
  | case1 low high hlt hp ih =>
    exact ih (by omega) hn (fun i hi => mono i _ (by omega) (by omega) hp) hhigh
  | case2 low high hlt hp ih =>
    refine ih (by omega) (by omega) hlow (fun i hi hin => ?_)
    cases h : p i with
    | false => rfl
    | true => exact absurd (mono _ i hi hin h) hp
  | case3 low high hge =>
    obtain rfl : low = high := by omega
    exact ⟨hn, hlow, hhigh⟩

theorem lowerBound_full {p : Nat → Bool} {n : Nat}
    (mono : ∀ i j, i ≤ j → j < n → p j = true → p i = true) :
    lowerBound p 0 n ≤ n ∧ (∀ i, i < lowerBound p 0 n → p i = true) ∧
    (∀ i, lowerBound p 0 n ≤ i → i < n → p i = false) :=
  lowerBound_spec mono 0 n (Nat.zero_le _) (Nat.le_refl _) (by omega) (by omega)

end Shfex
