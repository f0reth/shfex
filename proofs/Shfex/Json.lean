import Shfex.Slice

/-!
`core/config/json_text.mbt` の `write_json_string` のモデルと証明。

`decode_encode`: 出力を JSON の文字列（RFC 8259）として読むと、元の文字列に戻る。
単独のサロゲートも含め、どのコードユニットの列でも成り立つ。
-/

namespace Shfex.Json

def hexDigit (d : Nat) : Nat := if d < 10 then 48 + d else 87 + d

def isPlain (x : Nat) : Bool := x ≥ 0x20 && x != 34 && x != 92

def escapeUnit (x : Nat) : List Nat :=
  if x = 34 then [92, 34]
  else if x = 92 then [92, 92]
  else if x = 10 then [92, 110]
  else if x = 13 then [92, 114]
  else if x = 9 then [92, 116]
  else [92, 117, 48, 48, hexDigit (x / 16), hexDigit (x % 16)]

/-- 元のコードと同じく、エスケープしない部分は `copied` からまとめて写す。 -/
def write (text : Array Nat) (i copied : Nat) (output : List Nat) : List Nat :=
  if h : i < text.size then
    if isPlain text[i] then write text (i + 1) copied output
    else write text (i + 1) (i + 1) (output ++ slice text copied i ++ escapeUnit text[i])
  else output ++ slice text copied text.size
termination_by text.size - i

def encode (text : Array Nat) : List Nat := write text 0 0 [34] ++ [34]

/-! ### 仕様: JSON の文字列の読み取り -/

def hexValue (c : Nat) : Option Nat :=
  if 48 ≤ c ∧ c ≤ 57 then some (c - 48)
  else if 97 ≤ c ∧ c ≤ 102 then some (c - 87)
  else if 65 ≤ c ∧ c ≤ 70 then some (c - 55)
  else none

def simpleEscape (c : Nat) : Option Nat :=
  match c with
  | 34 => some 34 | 92 => some 92 | 47 => some 47 | 98 => some 8
  | 102 => some 12 | 110 => some 10 | 114 => some 13 | 116 => some 9
  | _ => none

/-- 開始の `"` より後ろ。終わりの `"` の後に続きがあれば失敗する。 -/
def decodeRest : List Nat → Option (List Nat)
  | [] => none
  | 34 :: rest => if rest = [] then some [] else none
  | 92 :: 117 :: a :: b :: c :: d :: rest => do
    let a ← hexValue a
    let b ← hexValue b
    let c ← hexValue c
    let d ← hexValue d
    let tail ← decodeRest rest
    some ((a * 4096 + b * 256 + c * 16 + d) :: tail)
  | 92 :: x :: rest => do
    let x ← simpleEscape x
    let tail ← decodeRest rest
    some (x :: tail)
  | x :: rest => if x < 0x20 ∨ x = 92 then none else (decodeRest rest).map (x :: ·)

def decode : List Nat → Option (List Nat)
  | 34 :: rest => decodeRest rest
  | _ => none

/-! ### 証明 -/

def encodeUnit (x : Nat) : List Nat := if isPlain x then [x] else escapeUnit x

theorem write_eq (text : Array Nat) (i copied : Nat) (output : List Nat)
    (h1 : copied ≤ i) (h2 : i ≤ text.size) :
    write text i copied output =
      output ++ slice text copied i ++ (slice text i text.size).flatMap encodeUnit := by
  fun_induction write text i copied output with
  | case1 i copied output hlt hp ih =>
    rw [ih (by omega) hlt, slice_succ h1 hlt,
      ← slice_append (Nat.le_succ i) hlt, slice_one hlt]
    simp [encodeUnit, hp]
  | case2 i copied output hlt hp ih =>
    rw [ih (Nat.le_refl _) hlt, slice_self,
      ← slice_append (Nat.le_succ i) hlt, slice_one hlt]
    simp [encodeUnit, hp]
  | case3 i copied output hge =>
    obtain rfl : i = text.size := by omega
    simp [slice_self]

theorem encode_eq (text : Array Nat) :
    encode text = 34 :: (text.toList.flatMap encodeUnit ++ [34]) := by
  unfold encode
  rw [write_eq text 0 0 [34] (Nat.le_refl _) (Nat.zero_le _), slice_self, slice_full]
  simp

theorem hexValue_hexDigit : ∀ d, d < 16 → hexValue (hexDigit d) = some d := by decide

theorem decodeRest_unit (x : Nat) (rest : List Nat) :
    decodeRest (encodeUnit x ++ rest) = (decodeRest rest).map (x :: ·) := by
  unfold encodeUnit
  split
  · rename_i h
    simp only [isPlain, ge_iff_le, Bool.and_eq_true, decide_eq_true_eq, bne_iff_ne] at h
    rw [List.singleton_append, decodeRest.eq_def]
    split <;> simp_all <;> omega
  · rename_i h
    unfold escapeUnit
    have simple : ∀ y v, y ≠ 117 → simpleEscape y = some v →
        decodeRest ([92, y] ++ rest) = (decodeRest rest).map (v :: ·) := by
      intro y v hy hv
      simp [decodeRest, hy, hv, Option.map_eq_bind, Function.comp_def]
    split; · subst x; exact simple 34 34 (by decide) rfl
    split; · subst x; exact simple 92 92 (by decide) rfl
    split; · subst x; exact simple 110 10 (by decide) rfl
    split; · subst x; exact simple 114 13 (by decide) rfl
    split; · subst x; exact simple 116 9 (by decide) rfl
    have hx : x < 32 := by simp [isPlain] at h; omega
    have e0 : hexValue 48 = some 0 := rfl
    simp only [List.cons_append, List.nil_append, decodeRest, e0,
      hexValue_hexDigit (x / 16) (by omega), hexValue_hexDigit (x % 16) (by omega)]
    cases decodeRest rest <;> simp
    omega

/-- 書き出した JSON を読むと、元の文字列に戻る。 -/
theorem decode_encode (text : Array Nat) : decode (encode text) = some text.toList := by
  rw [encode_eq]
  show decodeRest _ = _
  induction text.toList with
  | nil => rfl
  | cons x xs ih => rw [List.flatMap_cons, List.append_assoc, decodeRest_unit, ih]; rfl

end Shfex.Json
