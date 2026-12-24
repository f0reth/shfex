/-! 半開区間の部分列。`source[start:end]` にあたる。 -/

namespace Shfex

def slice (text : Array α) (s e : Nat) : List α := (text.toList.take e).drop s

theorem slice_self (text : Array α) (a : Nat) : slice text a a = [] := by
  simp [slice]

theorem slice_append {text : Array α} {a b c : Nat} (h1 : a ≤ b) (h2 : b ≤ c) :
    slice text a b ++ slice text b c = slice text a c := by
  unfold slice
  have : text.toList.take b = (text.toList.take c).take b := by
    rw [List.take_take, Nat.min_eq_left h2]
  rw [this]
  generalize text.toList.take c = l
  rw [List.drop_take]
  have h3 : l.drop b = (l.drop a).drop (b - a) := by rw [List.drop_drop]; congr 1; omega
  rw [h3, List.take_append_drop]

theorem slice_one {text : Array α} {a : Nat} (h : a < text.size) :
    slice text a (a + 1) = [text[a]] := by
  unfold slice
  rw [List.drop_take, Nat.add_sub_cancel_left,
    List.drop_eq_getElem_cons (by simpa using h)]
  simp

theorem slice_succ {text : Array α} {a b : Nat} (h1 : a ≤ b) (h2 : b < text.size) :
    slice text a (b + 1) = slice text a b ++ [text[b]] := by
  rw [← slice_append h1 (Nat.le_succ b), slice_one h2]

theorem slice_full (text : Array α) : slice text 0 text.size = text.toList := by
  rw [slice, List.drop_zero]
  exact List.take_of_length_le (Nat.le_of_eq Array.length_toList)

end Shfex
