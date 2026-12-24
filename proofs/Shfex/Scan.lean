/-! `while` による前後への走査のモデルと証明。 -/

namespace Shfex

/-- `while i < limit && p(i) { i += 1 }` -/
def scanUp (p : Nat → Bool) (limit i : Nat) : Nat :=
  if i < limit then if p i then scanUp p limit (i + 1) else i else i
termination_by limit - i

/-- `while i > low && p(i - 1) { i -= 1 }` -/
def scanDown (p : Nat → Bool) (low : Nat) : Nat → Nat
  | 0 => 0
  | i + 1 => if i + 1 > low then if p i then scanDown p low i else i + 1 else i + 1

theorem scanUp_spec (p : Nat → Bool) (limit i : Nat) (h : i ≤ limit) :
    i ≤ scanUp p limit i ∧ scanUp p limit i ≤ limit ∧
    (∀ j, i ≤ j → j < scanUp p limit i → p j = true) ∧
    (scanUp p limit i < limit → p (scanUp p limit i) = false) := by
  fun_induction scanUp p limit i with
  | case1 i hlt hp ih =>
    obtain ⟨a, b, c, d⟩ := ih hlt
    refine ⟨by omega, b, fun j hj hjr => ?_, d⟩
    by_cases he : j = i
    · rw [he]; exact hp
    · exact c j (by omega) hjr
  | case2 i hlt hp => exact ⟨Nat.le_refl _, h, by omega, fun _ => by simpa using hp⟩
  | case3 i hge => exact ⟨Nat.le_refl _, h, by omega, by omega⟩

theorem scanDown_spec (p : Nat → Bool) (low i : Nat) (h : low ≤ i) :
    low ≤ scanDown p low i ∧ scanDown p low i ≤ i ∧
    (∀ j, scanDown p low i ≤ j → j < i → p j = true) ∧
    (low < scanDown p low i → p (scanDown p low i - 1) = false) := by
  fun_induction scanDown p low i with
  | case1 => exact ⟨h, Nat.le_refl _, by omega, by omega⟩
  | case2 i hlt hp ih =>
    obtain ⟨a, b, c, d⟩ := ih (by omega)
    refine ⟨a, by omega, fun j hj hjr => ?_, d⟩
    by_cases he : j = i
    · rw [he]; exact hp
    · exact c j hj (by omega)
  | case3 i hlt hp => exact ⟨h, Nat.le_refl _, by omega, fun _ => by simpa using hp⟩
  | case4 i hge => exact ⟨h, Nat.le_refl _, by omega, by omega⟩

end Shfex
