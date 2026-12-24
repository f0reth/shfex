/-!
`core/config/glob.mbt` のモデルと証明。

- `glob` はどのパターンでも停止する。`{a,b}` の展開では、候補と残りをつないだパターンが元より短い。
- `glob_iff`: 照合の結果は、規則 `Matches` で導けることと同じ。
- `star_segment`、`deep_all`、`literal_iff`: `*` は `/` を越えず、`**` はすべてに一致し、特殊文字の
  ないパターンはそれ自身にだけ一致する。
- `alternatives_join`: `{...}` の候補を `,` でつなぐと元に戻る。
- `matchesClass_iff`: `[...]` は、いずれかの範囲に含まれる文字に一致する。
- 実装は、照合を始めたパターンと対象の組を記録し、2 回目からは計算を省く。モデルはこれを省略
  しており、結果が変わらないことは照合で確認する。
- `parseInteger_bound`: 数値は 9 桁に収まり、`Int32` を越えない。
-/

namespace Shfex.Glob

abbrev Text := List Nat

-- 停止性の証明でだけ使う仮定を、linter は未使用とみなす。
set_option linter.unusedVariables false

/-- `class_end` のループ。 -/
def findBracket (pattern : Text) (i : Nat) : Option Nat :=
  if i < pattern.length then
    if pattern.getD i 0 = 93 then some i else findBracket pattern (i + 1)
  else none
termination_by pattern.length - i

def classEnd (pattern : Text) : Option Nat :=
  findBracket pattern (if pattern.head? = some 33 then 2 else 1)

def classLoop (c : Nat) (expected : Bool) : Text → Bool
  | lo :: 45 :: hi :: rest => if lo ≤ c ∧ c ≤ hi then expected else classLoop c expected rest
  | x :: rest => if x = c then expected else classLoop c expected rest
  | [] => !expected

def matchesClass (cls : Text) (c : Nat) : Bool :=
  match cls with
  | 33 :: cls => classLoop c false cls
  | cls => classLoop c true cls

/-- `brace_end` のループ。`depth` は 1 以上。 -/
def braceLoop : Text → Nat → Nat → Option Nat
  | 92 :: _ :: rest, depth, i => braceLoop rest depth (i + 2)
  | 123 :: rest, depth, i => braceLoop rest (depth + 1) (i + 1)
  | 125 :: rest, depth, i => if depth = 1 then some i else braceLoop rest (depth - 1) (i + 1)
  | _ :: rest, depth, i => braceLoop rest depth (i + 1)
  | [], _, _ => none

def braceEnd (pattern : Text) : Option Nat := braceLoop pattern 1 0

/-- `alternatives` のループ。`current` は `body[start:i]`。 -/
def splitLoop : Text → Int → Text → List Text
  | 92 :: x :: rest, depth, current => splitLoop rest depth (current ++ [92, x])
  | 123 :: rest, depth, current => splitLoop rest (depth + 1) (current ++ [123])
  | 125 :: rest, depth, current => splitLoop rest (depth - 1) (current ++ [125])
  | 44 :: rest, depth, current =>
    if depth = 0 then current :: splitLoop rest depth [] else splitLoop rest depth (current ++ [44])
  | x :: rest, depth, current => splitLoop rest depth (current ++ [x])
  | [], _, current => [current]

def alternatives (body : Text) : List Text := splitLoop body 0 []

def parseInteger (text : Text) : Option Int :=
  let digits := if text.head? = some 45 then text.tail else text
  if digits.isEmpty || !digits.all (fun c => 48 ≤ c && c ≤ 57) then none
  else if digits.length > 9 then none
  else
    let number : Nat := digits.foldl (fun n c => n * 10 + (c - 48)) 0
    some (if text.head? = some 45 then -(number : Int) else number)

/-- `split_once("..")` -/
def splitDots : Text → Text → Option (Text × Text)
  | 46 :: 46 :: rest, before => some (before, rest)
  | x :: rest, before => splitDots rest (before ++ [x])
  | [], _ => none

def numericRange (body : Text) : Option (Int × Int) :=
  match splitDots body [] with
  | none => none
  | some (low, high) =>
    match parseInteger low, parseInteger high with
    | some low, some high => some (if low ≤ high then (low, high) else (high, low))
    | _, _ => none

/-- 先頭の要素の長さ。`*` のループは、最初の `/` の位置まで試す。 -/
def segmentLength (text : Text) : Nat := (text.takeWhile (· != 47)).length

theorem findBracket_lt (pattern : Text) (i e : Nat) (h : findBracket pattern i = some e) :
    e < pattern.length := by
  fun_induction findBracket pattern i with
  | case1 i hlt _ => cases h; exact hlt
  | case2 i hlt _ ih => exact ih h
  | case3 => cases h

theorem braceLoop_lt (pattern : Text) (depth i e : Nat) (h : braceLoop pattern depth i = some e) :
    e < i + pattern.length := by
  fun_induction braceLoop pattern depth i <;> simp_all <;> omega

theorem splitLoop_length (body : Text) (depth : Int) (current : Text) :
    ∀ c ∈ splitLoop body depth current, c.length ≤ current.length + body.length := by
  fun_induction splitLoop body depth current <;> intro c hc
  case case4 rest current ih =>
    rcases List.mem_cons.mp hc with rfl | hc
    · omega
    · have := ih c hc; simp at *; omega
  case case7 => simp at hc; simp [hc]
  all_goals (rename_i ih; have := ih c hc; simp at *; omega)

def glob (pattern text : Text) : Bool :=
  match pattern with
  | [] => text.isEmpty
  | 42 :: 42 :: rest =>
    (match rest with
      | 47 :: rest => glob rest text
      | _ => false) ||
    (List.range (text.length + 1)).any fun i => glob rest (text.drop i)
  | 42 :: rest => (List.range (segmentLength text + 1)).any fun i => glob rest (text.drop i)
  | 63 :: rest =>
    match text with
    | c :: text => c != 47 && glob rest text
    | [] => false
  | 92 :: x :: rest =>
    match text with
    | c :: text => c == x && glob rest text
    | [] => false
  | p :: rest =>
    if p = 91 ∧ (classEnd rest).isSome then
      match text with
      | c :: text =>
        c != 47 && matchesClass (rest.take ((classEnd rest).getD 0)) c &&
          glob (rest.drop ((classEnd rest).getD 0 + 1)) text
      | [] => false
    else if p = 123 then
      match he : braceEnd rest with
      | some e =>
        let choices := alternatives (rest.take e)
        if choices.length = 1 then
          match numericRange (rest.take e) with
          | some (low, high) =>
            (List.range text.length).any fun i =>
              match parseInteger (text.take (i + 1)) with
              | some n => low ≤ n && n ≤ high && glob (rest.drop (e + 1)) (text.drop (i + 1))
              | none => false
          | none =>
            match text with
            | c :: text => c == 123 && glob rest text
            | [] => false
        else choices.attach.any fun ⟨choice, _⟩ => glob (choice ++ rest.drop (e + 1)) text
      | none =>
        match text with
        | c :: text => c == 123 && glob rest text
        | [] => false
    else
      match text with
      | c :: text => c == p && glob rest text
      | [] => false
termination_by pattern.length
decreasing_by
  all_goals simp_wf
  all_goals try omega
  rename_i hm
  have h1 := splitLoop_length _ _ _ _ hm
  have h2 := braceLoop_lt _ _ _ _ he
  simp at h1; omega

/-! ### 仕様 -/

/-- 特別な意味を持たない文字。閉じていない `[` と `{` も文字として扱う。 -/
def Plain (p : Nat) (rest : Text) : Prop :=
  p ≠ 42 ∧ p ≠ 63 ∧ (p = 92 → rest = []) ∧ (p = 91 → classEnd rest = none) ∧
  (p = 123 → braceEnd rest = none)

inductive Matches : Text → Text → Prop
  | nil : Matches [] []
  /-- `**/` は 0 個以上のディレクトリ。1 個以上の場合は `deep` で導ける。 -/
  | noDirectory {rest text} : Matches rest text → Matches (42 :: 42 :: 47 :: rest) text
  | deep {rest text} (skipped) : Matches rest text → Matches (42 :: 42 :: rest) (skipped ++ text)
  | star {rest text skipped} : rest.head? ≠ some 42 → (∀ c ∈ skipped, c ≠ 47) →
      Matches rest text → Matches (42 :: rest) (skipped ++ text)
  | one {rest text c} : c ≠ 47 → Matches rest text → Matches (63 :: rest) (c :: text)
  | escape {rest text c} : Matches rest text → Matches (92 :: c :: rest) (c :: text)
  | cls {rest text c e} : classEnd rest = some e → c ≠ 47 → matchesClass (rest.take e) c = true →
      Matches (rest.drop (e + 1)) text → Matches (91 :: rest) (c :: text)
  | choice {rest text e choice} : braceEnd rest = some e →
      (alternatives (rest.take e)).length ≠ 1 → choice ∈ alternatives (rest.take e) →
      Matches (choice ++ rest.drop (e + 1)) text → Matches (123 :: rest) text
  | range {rest number text e low high n} : braceEnd rest = some e →
      (alternatives (rest.take e)).length = 1 → numericRange (rest.take e) = some (low, high) →
      parseInteger number = some n → low ≤ n → n ≤ high →
      Matches (rest.drop (e + 1)) text → Matches (123 :: rest) (number ++ text)
  /-- `{a}` は、中かっこも含めてそのままの文字列。 -/
  | single {rest text e} : braceEnd rest = some e →
      (alternatives (rest.take e)).length = 1 → numericRange (rest.take e) = none →
      Matches rest text → Matches (123 :: rest) (123 :: text)
  | plain {p rest text} : Plain p rest → Matches rest text → Matches (p :: rest) (p :: text)

/-! ### 証明 -/

theorem any_drop {f : Text → Bool} {text : Text} {n : Nat} :
    (List.range (n + 1)).any (fun i => f (text.drop i)) = true ↔ ∃ i, i ≤ n ∧ f (text.drop i) = true := by
  simp [List.any_eq_true, Nat.lt_succ_iff]

theorem segment_take (text : Text) (i : Nat) (h : i ≤ segmentLength text) :
    ∀ c ∈ text.take i, c ≠ 47 := by
  intro c hc
  have h1 : text.take i = (text.takeWhile (· != 47)).take i := by
    conv => lhs; rw [← List.takeWhile_append_dropWhile (p := (· != 47)) (l := text)]
    rw [List.take_append_of_le_length h]
  rw [h1] at hc
  have := List.all_eq_true.mp (List.all_takeWhile (p := (· != 47)) (l := text)) c (List.mem_of_mem_take hc)
  simpa using this

theorem segment_append (skipped text : Text) (h : ∀ c ∈ skipped, c ≠ 47) :
    skipped.length ≤ segmentLength (skipped ++ text) := by
  unfold segmentLength
  rw [List.takeWhile_append_of_pos (by simpa using h)]
  simp

theorem parseInteger_ne_nil {text : Text} {n : Int} (h : parseInteger text = some n) :
    0 < text.length := by
  cases text with
  | nil => simp [parseInteger] at h
  | cons => simp

theorem glob_sound (pattern text : Text) (h : glob pattern text = true) : Matches pattern text := by
  fun_induction glob pattern text
  case case1 text => cases text with | nil => exact .nil | cons => simp at h
  case case2 text rest ih1 ih2 =>
    rw [Bool.or_eq_true] at h
    rcases h with h | h
    · split at h
      · exact .noDirectory (ih1 h)
      · cases h
    · obtain ⟨i, _, h⟩ := any_drop.mp h
      have := Matches.deep (text.take i) (ih2 i h)
      rwa [List.take_append_drop] at this
  case case3 text rest hn ih =>
    obtain ⟨i, hi, h⟩ := any_drop.mp h
    have := Matches.star (rest := rest) (skipped := text.take i)
      (by intro h0; cases rest with
          | nil => cases h0
          | cons x xs => cases h0; exact hn xs rfl)
      (segment_take text i hi) (ih i h)
    rwa [List.take_append_drop] at this
  case case4 rest c text ih =>
    simp only [Bool.and_eq_true, bne_iff_ne] at h
    exact .one h.1 (ih h.2)
  case case6 x rest c text ih =>
    simp only [Bool.and_eq_true, beq_iff_eq] at h
    obtain ⟨rfl, h⟩ := h
    exact .escape (ih h)
  case case8 p rest _ _ _ _ hc c text ih =>
    obtain ⟨rfl, hc⟩ := hc
    obtain ⟨e, he⟩ := Option.isSome_iff_exists.mp hc
    simp only [he, Option.getD_some, Bool.and_eq_true, bne_iff_ne] at h ih
    exact .cls he h.1.1 h.1.2 (ih h.2)
  case case10 text rest e he choices hl low high hr _ _ _ _ _ ih =>
    obtain ⟨i, _, h⟩ := List.any_eq_true.mp h
    split at h
    · rename_i n hn
      simp only [Bool.and_eq_true, decide_eq_true_eq] at h
      have := Matches.range he hl hr hn h.1.1 h.1.2 (ih i h.2)
      rwa [List.take_append_drop] at this
    · cases h
  case case11 rest e he choices hl hr c text _ _ _ _ _ ih =>
    simp only [Bool.and_eq_true, beq_iff_eq] at h
    obtain ⟨rfl, h⟩ := h
    exact .single he hl hr (ih h)
  case case13 text rest e he choices hl _ _ _ _ _ ih =>
    obtain ⟨⟨choice, hm⟩, _, h⟩ := List.any_eq_true.mp h
    exact .choice he hl hm (ih choice hm h)
  case case14 rest he c text _ _ _ _ _ ih =>
    simp only [Bool.and_eq_true, beq_iff_eq] at h
    obtain ⟨rfl, h⟩ := h
    exact .plain ⟨by decide, by decide, by simp, by simp, fun _ => he⟩ (ih h)
  case case16 p rest h1 h2 h3 h4 h5 h6 c text ih =>
    simp only [Bool.and_eq_true, beq_iff_eq] at h
    obtain ⟨rfl, h⟩ := h
    refine .plain ⟨h2, h3, fun h0 => ?_, fun h0 => ?_, fun h0 => absurd h0 h6⟩ (ih h)
    · cases rest with
      | nil => rfl
      | cons x xs => exact (h4 x xs h0 rfl).elim
    · simpa [h0] using h5
  all_goals cases h

theorem glob_complete {pattern text : Text} (h : Matches pattern text) :
    glob pattern text = true := by
  induction h with
  | nil => simp [glob]
  | noDirectory _ ih => rw [glob, ih]; rfl
  | @deep rest text skipped _ ih =>
    rw [glob.eq_def]
    simp only [Bool.or_eq_true]
    exact .inr (any_drop.mpr ⟨skipped.length, by simp, by simpa using ih⟩)
  | @star rest text skipped hn hs _ ih =>
    rw [glob]
    · exact any_drop.mpr ⟨skipped.length, segment_append skipped text hs, by simpa using ih⟩
    · intro r hr; rw [hr] at hn; exact hn rfl
  | one hc _ ih => rw [glob]; simp [hc, ih]
  | escape _ ih => rw [glob]; simp [ih]
  | cls he hc hm _ ih => rw [glob.eq_def]; simp [he, hc, hm, ih]
  | @choice rest text e choice he hl hm _ ih =>
    rw [glob.eq_def]
    simp only [show ¬ (123 = 91 ∧ (classEnd rest).isSome = true) by simp, ite_false, ite_true]
    split
    · rename_i e' he'
      rw [he] at he'; cases he'
      simp only [hl, ite_false]
      exact List.any_eq_true.mpr ⟨⟨choice, hm⟩, List.mem_attach _ _, ih⟩
    · rename_i he'; rw [he] at he'; cases he'
  | @range rest number text e low high n he hl hr hn h1 h2 _ ih =>
    rw [glob.eq_def]
    simp only [show ¬ (123 = 91 ∧ (classEnd rest).isSome = true) by simp, ite_false, ite_true]
    split
    · rename_i e' he'
      rw [he] at he'; cases he'
      have h0 := parseInteger_ne_nil hn
      simp only [hl, ite_true, hr]
      refine List.any_eq_true.mpr ⟨number.length - 1, by simp; omega, ?_⟩
      rw [Nat.sub_add_cancel h0]
      simp [hn, h1, h2, ih]
    · rename_i he'; rw [he] at he'; cases he'
  | @single rest text e he hl hr _ ih =>
    rw [glob.eq_def]
    simp only [show ¬ (123 = 91 ∧ (classEnd rest).isSome = true) by simp, ite_false, ite_true]
    split
    · rename_i e' he'
      rw [he] at he'; cases he'
      simp [hl, hr, ih]
    · rename_i he'; rw [he] at he'; cases he'
  | @plain p rest text hp _ ih =>
    obtain ⟨h1, h2, h3, h4, h5⟩ := hp
    rw [glob.eq_def]
    split
    · rename_i h; cases h
    · rename_i h; cases h; exact absurd rfl h1
    · rename_i h; cases h; exact absurd rfl h1
    · rename_i h; cases h; exact absurd rfl h2
    · rename_i h; cases h; have := h3 rfl; simp at this
    · rename_i h; cases h
      split
      · rename_i h; rw [h4 h.1] at h; simp at h
      · split
        · rename_i h
          have hb := h5 h
          split
          · rename_i he; rw [hb] at he; cases he
          · simp [h, ih]
        · simp [ih]

theorem glob_iff (pattern text : Text) : glob pattern text = true ↔ Matches pattern text :=
  ⟨glob_sound pattern text, glob_complete⟩

/-- `*` は 1 つの要素の全体に一致し、`/` を越えない。 -/
theorem star_segment (text : Text) : glob [42] text = true ↔ ∀ c ∈ text, c ≠ 47 := by
  rw [glob_iff]
  constructor
  · intro h
    cases h with
    | star _ hs h => cases h; simpa using hs
    | plain h => exact absurd rfl h.1
  · intro h
    have := Matches.star (rest := []) (by simp) h .nil
    simpa using this

theorem deep_all (text : Text) : glob [42, 42] text = true := by
  have := Matches.deep text .nil
  rw [List.append_nil] at this
  exact (glob_iff _ _).mpr this

/-- `**/pattern` は、`pattern` に一致するものすべてに、どのディレクトリでも一致する。 -/
theorem deep_directory {pattern text : Text} (h : glob pattern text = true) (directory : Text) :
    glob (42 :: 42 :: 47 :: pattern) text = true ∧
    glob (42 :: 42 :: 47 :: pattern) (directory ++ 47 :: text) = true := by
  have h := (glob_iff _ _).mp h
  exact ⟨(glob_iff _ _).mpr (.noDirectory h), (glob_iff _ _).mpr (.deep directory
    (.plain ⟨by decide, by decide, by simp, by simp, by simp⟩ h))⟩

theorem literal_iff (pattern text : Text)
    (h : ∀ c ∈ pattern, c ≠ 42 ∧ c ≠ 63 ∧ c ≠ 92 ∧ c ≠ 91 ∧ c ≠ 123) :
    glob pattern text = true ↔ text = pattern := by
  rw [glob_iff]
  induction pattern generalizing text with
  | nil =>
    constructor
    · intro h; cases h; rfl
    · rintro rfl; exact .nil
  | cons p rest ih =>
    obtain ⟨h1, h2, h3, h4, h5⟩ := h p (List.mem_cons_self ..)
    have ih := fun text => ih text (fun c m => h c (List.mem_cons_of_mem _ m))
    constructor
    · intro h
      cases h <;> first | contradiction | (rename_i h _; rw [(ih _).mp h])
    · rintro rfl
      exact .plain ⟨h1, h2, fun h => absurd h h3, fun h => absurd h h4, fun h => absurd h h5⟩
        ((ih _).mpr rfl)

/-! ### `{...}` と `[...]` の中 -/

def joinComma : List Text → Text
  | [] => []
  | [x] => x
  | x :: xs => x ++ 44 :: joinComma xs

theorem splitLoop_ne_nil (body : Text) (depth : Int) (current : Text) :
    splitLoop body depth current ≠ [] := by
  fun_induction splitLoop body depth current <;> simp_all

theorem splitLoop_join (body : Text) (depth : Int) (current : Text) :
    joinComma (splitLoop body depth current) = current ++ body := by
  fun_induction splitLoop body depth current
  case case4 rest current ih =>
    have := splitLoop_ne_nil rest 0 []
    cases hs : splitLoop rest 0 [] with
    | nil => exact absurd hs this
    | cons y ys => rw [hs] at ih; simp [joinComma, ih]
  all_goals simp_all [joinComma]

/-- 候補を `,` でつなぐと、`{...}` の中身に戻る。候補は中身を失わず、重複もしない。 -/
theorem alternatives_join (body : Text) : joinComma (alternatives body) = body := by
  simpa [alternatives] using splitLoop_join body 0 []

/-- `[...]` の中の範囲。1 文字は、両端が等しい範囲とみなす。 -/
def ranges : Text → List (Nat × Nat)
  | lo :: 45 :: hi :: rest => (lo, hi) :: ranges rest
  | x :: rest => (x, x) :: ranges rest
  | [] => []

theorem classLoop_eq (c : Nat) (expected : Bool) (cls : Text) :
    classLoop c expected cls =
      if (ranges cls).any (fun r => r.1 ≤ c && c ≤ r.2) then expected else !expected := by
  fun_induction classLoop c expected cls
  case case1 lo hi rest h => simp [ranges, h]
  case case2 lo hi rest h ih => 
    have : (decide (lo ≤ c) && decide (c ≤ hi)) = false := by
      rw [Bool.eq_false_iff]; simpa using h
    rw [ih, ranges, List.any_cons, this, Bool.false_or]
  case case3 rest hn =>
    rw [ranges]
    · simp
    · exact hn
  case case4 x rest hn h ih =>
    have : (decide (x ≤ c) && decide (c ≤ x)) = false := by
      rw [Bool.eq_false_iff]; simp only [ne_eq, Bool.and_eq_true, decide_eq_true_eq]; omega
    rw [ih, ranges, List.any_cons, this, Bool.false_or]
    exact hn
  case case5 => rfl

theorem matchesClass_iff (cls : Text) (c : Nat) (h : cls.head? ≠ some 33) :
    (matchesClass cls c = true ↔ ∃ r ∈ ranges cls, r.1 ≤ c ∧ c ≤ r.2) ∧
    (matchesClass (33 :: cls) c = true ↔ ¬ ∃ r ∈ ranges cls, r.1 ≤ c ∧ c ≤ r.2) := by
  have h1 : matchesClass cls c = classLoop c true cls := by
    unfold matchesClass
    split
    · exact absurd rfl h
    · rfl
  have h2 : matchesClass (33 :: cls) c = classLoop c false cls := rfl
  rw [h1, h2, classLoop_eq, classLoop_eq]
  cases ha : (ranges cls).any (fun r => r.1 ≤ c && c ≤ r.2) with
  | true =>
    obtain ⟨r, m, hr⟩ := List.any_eq_true.mp ha
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hr
    simpa using ⟨r.1, r.2, m, hr⟩
  | false =>
    have hn : ¬ ∃ r ∈ ranges cls, r.1 ≤ c ∧ c ≤ r.2 := by
      rintro ⟨r, m, hr⟩
      have := List.any_eq_false.mp ha r m
      simp [hr] at this
    simpa using hn

theorem foldl_bound (digits : Text) (hd : ∀ c ∈ digits, 48 ≤ c ∧ c ≤ 57) (n : Nat) :
    digits.foldl (fun n c => n * 10 + (c - 48)) n < (n + 1) * 10 ^ digits.length := by
  induction digits generalizing n with
  | nil => simp
  | cons d ds ih =>
    have h1 := ih (fun c m => hd c (List.mem_cons_of_mem _ m)) (n * 10 + (d - 48))
    have h2 := hd d (List.mem_cons_self ..)
    have h3 : (n * 10 + (d - 48) + 1) * 10 ^ ds.length ≤ ((n + 1) * 10) * 10 ^ ds.length :=
      Nat.mul_le_mul_right _ (by omega)
    simp only [List.foldl_cons, List.length_cons, Nat.pow_succ]
    calc _ < _ := h1
      _ ≤ _ := h3
      _ = _ := by rw [Nat.mul_assoc, Nat.mul_comm 10]

theorem parseInteger_bound {text : Text} {n : Int} (h : parseInteger text = some n) :
    -1000000000 < n ∧ n < 1000000000 := by
  unfold parseInteger at h
  dsimp only at h
  generalize (if text.head? = some 45 then text.tail else text) = digits at h
  split at h
  · cases h
  · rename_i hd
    split at h
    · cases h
    · rename_i hl
      simp only [Bool.or_eq_true, not_or, Bool.not_eq_true', Bool.not_eq_true,
        Bool.not_eq_false, List.all_eq_true, Bool.and_eq_true, decide_eq_true_eq] at hd
      have hb := foldl_bound digits hd.2 0
      have : 10 ^ digits.length ≤ 10 ^ 9 := Nat.pow_le_pow_right (by omega) (by omega)
      generalize digits.foldl (fun n c => n * 10 + (c - 48)) 0 = v at *
      simp only [Option.some.injEq] at h
      split at h <;> omega

end Shfex.Glob
