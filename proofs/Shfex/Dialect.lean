import Shfex.Slice
import Shfex.Scan

/-!
`core/dialect/dialect.mbt` のモデルと証明。

- どの入力でも停止する。`env` のオプションを読むたびに、必ず先へ進む。
- `nextWord_spec`: 語は空白を含まず、前後は空白か行の端になる。
- `detect_spec`: 結果はソースにある語から決まり、`shell=` の直後か、`#!` の行にあるパスの
  最後の要素になる。報告する範囲はソースを越えない。
-/

namespace Shfex.Dialect

abbrev Text := Array Nat

-- 停止性の証明でだけ使う仮定を、linter は未使用とみなす。
set_option linter.unusedVariables false

def char (text : Text) (i : Nat) : Nat := text.getD i 0

def isBlank (text : Text) (i : Nat) : Bool :=
  char text i == 32 || char text i == 9 || char text i == 13

def word (s : String) : List Nat := s.toList.map Char.toNat

inductive Detected where
  | posix
  | bash
  | bats
  | zsh
  | unsupported (start stop : Nat)
  deriving DecidableEq, Repr

def classify (text : Text) (start stop : Nat) : Detected :=
  let name := slice text start stop
  if name = word "sh" ∨ name = word "dash" ∨ name = word "ash" then .posix
  else if name = word "bash" then .bash
  else if name = word "bats" then .bats
  else if name = word "zsh" then .zsh
  else .unsupported start stop

def nextWord (text : Text) (offset limit : Nat) : Option (Nat × Nat) :=
  let start := scanUp (isBlank text) limit offset
  let stop := scanUp (fun i => !isBlank text i) limit start
  if stop > start then some (start, stop) else none

def lineEnd (text : Text) (offset : Nat) : Nat :=
  scanUp (fun i => char text i != 10) text.size offset

def basename (text : Text) (start stop : Nat) : Nat :=
  scanDown (fun i => char text i != 47) start stop

/-- `env_option_end` のループ。`-S` ならその直後の位置、それ以外なら次の語を引数にするか。 -/
def optionLoop (text : Text) (stop i : Nat) : Nat ⊕ Bool :=
  if i < stop then
    let c := char text i
    if c = 83 then .inl (i + 1)
    else if c = 117 ∨ c = 67 ∨ c = 97 ∨ c = 80 then .inr (i + 1 == stop)
    else optionLoop text stop (i + 1)
  else .inr false
termination_by stop - i

def envOptionEnd (text : Text) (start stop limit : Nat) : Nat :=
  let name := slice text start stop
  let finish := fun takesNext : Bool =>
    if takesNext then match nextWord text stop limit with
      | some (_, next) => next
      | none => stop
    else stop
  if (word "--").isPrefixOf name then
    finish (name = word "--unset" ∨ name = word "--chdir" ∨ name = word "--argv0")
  else match optionLoop text stop (start + 1) with
    | .inl next => next
    | .inr takesNext => finish takesNext

/-! ### 語 -/

theorem nextWord_spec {text : Text} {offset limit s e : Nat} (h : offset ≤ limit)
    (hw : nextWord text offset limit = some (s, e)) :
    offset ≤ s ∧ s < e ∧ e ≤ limit ∧
    (∀ i, offset ≤ i → i < s → isBlank text i = true) ∧
    (∀ i, s ≤ i → i < e → isBlank text i = false) ∧
    (e < limit → isBlank text e = true) := by
  unfold nextWord at hw
  dsimp only at hw
  have h1 := scanUp_spec (isBlank text) limit offset h
  generalize scanUp (isBlank text) limit offset = a at *
  have h2 := scanUp_spec (fun i => !isBlank text i) limit a h1.2.1
  generalize scanUp (fun i => !isBlank text i) limit a = b at *
  split at hw
  · cases hw
    exact ⟨h1.1, by omega, h2.2.1, h1.2.2.1, fun i hi hie => by simpa using h2.2.2.1 i hi hie,
      fun hl => by simpa using h2.2.2.2 hl⟩
  · cases hw

/-- 語が見つからないのは、残りがすべて空白のとき。 -/
theorem nextWord_none {text : Text} {offset limit : Nat} (h : offset ≤ limit)
    (hw : nextWord text offset limit = none) :
    ∀ i, offset ≤ i → i < limit → isBlank text i = true := by
  unfold nextWord at hw
  dsimp only at hw
  have h1 := scanUp_spec (isBlank text) limit offset h
  generalize scanUp (isBlank text) limit offset = a at *
  have h2 := scanUp_spec (fun i => !isBlank text i) limit a h1.2.1
  have h3 : a = limit := by
    by_cases ha : a < limit
    · exfalso
      have : scanUp (fun i => !isBlank text i) limit a ≥ a + 1 := by
        rw [scanUp]; simp only [ha, h1.2.2.2 ha, ite_true, Bool.not_false]
        exact (scanUp_spec _ _ _ (by omega)).1
      simp only [reduceCtorEq, ite_eq_right_iff] at hw
      exact hw (by omega)
    · omega
  intro i hi hil
  exact h1.2.2.1 i hi (by omega)

theorem lineEnd_spec (text : Text) (offset : Nat) (h : offset ≤ text.size) :
    offset ≤ lineEnd text offset ∧ lineEnd text offset ≤ text.size ∧
    ∀ i, offset ≤ i → i < lineEnd text offset → char text i ≠ 10 := by
  have := scanUp_spec (fun i => char text i != 10) text.size offset h
  exact ⟨this.1, this.2.1, fun i hi hie => by simpa using this.2.2.1 i hi hie⟩

theorem optionLoop_gt (text : Text) (stop i next : Nat) (h : optionLoop text stop i = .inl next) :
    i < next ∧ next ≤ stop := by
  fun_induction optionLoop text stop i with
  | case1 i hlt c hc => cases h; omega
  | case2 => cases h
  | case3 i hlt c h1 h2 ih => have := ih h; omega
  | case4 => cases h

/-- オプションを読むと、必ず先へ進み、行を越えない。 -/
theorem envOptionEnd_spec (text : Text) {start stop limit : Nat} (h : start < stop)
    (hl : stop ≤ limit) :
    start < envOptionEnd text start stop limit ∧ envOptionEnd text start stop limit ≤ limit := by
  have hf : ∀ takesNext : Bool, start < (if takesNext then match nextWord text stop limit with
      | some (_, next) => next
      | none => stop
      else stop) ∧ (if takesNext then match nextWord text stop limit with
      | some (_, next) => next
      | none => stop
      else stop) ≤ limit := by
    intro takesNext
    split
    · split
      · rename_i hw; have := nextWord_spec hl hw; omega
      · omega
    · omega
  unfold envOptionEnd
  dsimp only
  split
  · exact hf _
  · split
    · rename_i hn; have := optionLoop_gt text stop _ _ hn; omega
    · exact hf _

/-! ### shebang -/

/-- `shell_name` のループ。 -/
def shellLoop (text : Text) (limit offset : Nat) (shell : Option (Nat × Nat)) : Option (Nat × Nat) :=
  if hl : offset ≤ limit then
    match h : nextWord text offset limit with
    | none => shell
    | some (start, stop) =>
      if char text start = 45 then
        shellLoop text limit (envOptionEnd text start stop limit) shell
      else if 61 ∈ slice text start stop then shellLoop text limit stop shell
      else
        let name := basename text start stop
        if slice text name stop = word "env" ∨ slice text name stop = word "busybox" then
          shellLoop text limit stop (some (name, stop))
        else some (name, stop)
  else shell
termination_by limit - offset
decreasing_by
  all_goals have hs := nextWord_spec hl h
  · have := envOptionEnd_spec text hs.2.1 hs.2.2.1; omega
  · omega
  · omega

def shellName (text : Text) : Option (Nat × Nat) :=
  if slice text 0 2 = word "#!" then shellLoop text (lineEnd text 0) 2 none else none

/-- `shebang_options` のループ。 -/
def optionsLoop (text : Text) (limit offset : Nat) : List (Nat × Nat) :=
  if hl : offset ≤ limit then
    match h : nextWord text offset limit with
    | some (start, stop) =>
      if char text start = 45 then (start, stop) :: optionsLoop text limit stop else []
    | none => []
  else []
termination_by limit - offset
decreasing_by have hs := nextWord_spec hl h; omega

def shebangOptions (text : Text) : List (Nat × Nat) :=
  match shellName text with
  | some (_, stop) => optionsLoop text (lineEnd text 0) stop
  | none => []

/-! ### `# shellcheck shell=...` -/

/-- `shell=` で始まる語を探すループ。 -/
def shellOption (text : Text) (limit offset : Nat) : Option Detected :=
  if hl : offset ≤ limit then
    match h : nextWord text offset limit with
    | none => none
    | some (start, stop) =>
      if (word "shell=").isPrefixOf (slice text start stop) then some (classify text (start + 6) stop)
      else shellOption text limit stop
  else none
termination_by limit - offset
decreasing_by have hs := nextWord_spec hl h; omega

def directiveLoop (text : Text) (line : Nat) : Option Detected :=
  if h : line < text.size then
    let limit := lineEnd text line
    match nextWord text line limit with
    | none => directiveLoop text (limit + 1)
    | some (start, _) =>
      if char text start ≠ 35 then none
      else match nextWord text (start + 1) limit with
        | none => directiveLoop text (limit + 1)
        | some (name, stop) =>
          if slice text name stop = word "shellcheck" then
            match shellOption text limit stop with
            | some detected => some detected
            | none => directiveLoop text (limit + 1)
          else directiveLoop text (limit + 1)
  else none
termination_by text.size - line
decreasing_by all_goals (have := (lineEnd_spec text line (by omega)).1; omega)

/-- Zsh の補完関数の先頭にある `#compdef` か `#autoload`。 -/
def isCompletion (text : Text) : Bool :=
  (word "#compdef").isPrefixOf text.toList || (word "#autoload").isPrefixOf text.toList

def detect (text : Text) : Option Detected :=
  match directiveLoop text 0 with
  | some detected => some detected
  | none =>
    if isCompletion text then some .zsh
    else (shellName text).map fun (start, stop) => classify text start stop

/-! ### 仕様と証明 -/

/-- シェルの名前。パスの最後の要素で、空白、`/`、`=` を含まない。 -/
structure IsName (text : Text) (start stop : Nat) : Prop where
  le : start ≤ stop
  bound : stop ≤ text.size
  plain : ∀ i, start ≤ i → i < stop →
    isBlank text i = false ∧ char text i ≠ 47 ∧ char text i ≠ 61

theorem basename_spec (text : Text) {start stop : Nat} (h : start ≤ stop) :
    start ≤ basename text start stop ∧ basename text start stop ≤ stop ∧
    (∀ i, basename text start stop ≤ i → i < stop → char text i ≠ 47) ∧
    (start < basename text start stop → char text (basename text start stop - 1) = 47) := by
  have := scanDown_spec (fun i => char text i != 47) start stop h
  exact ⟨this.1, this.2.1, fun i hi hie => by simpa using this.2.2.1 i hi hie,
    fun hl => by have := this.2.2.2 hl; simp only [bne_eq_false_iff_eq] at this; exact this⟩

theorem mem_slice {text : Text} {a b i : Nat} (h1 : a ≤ i) (h2 : i < b) (h3 : b ≤ text.size) :
    char text i ∈ slice text a b := by
  have h4 : i < text.size := by omega
  rw [← slice_append (b := i) h1 (by omega), ← slice_append (a := i) (b := i + 1) (by omega) h2,
    slice_one h4]
  simp [char, Array.getD, h4]

theorem shellLoop_spec (text : Text) (limit offset : Nat) (shell : Option (Nat × Nat))
    (hl : limit ≤ text.size) (hs : ∀ s e, shell = some (s, e) → IsName text s e) :
    ∀ s e, shellLoop text limit offset shell = some (s, e) → IsName text s e := by
  have name : ∀ {offset start stop}, offset ≤ limit → nextWord text offset limit = some (start, stop) →
      61 ∉ slice text start stop → IsName text (basename text start stop) stop := by
    intro offset start stop ho hw hn
    have h1 := nextWord_spec ho hw
    have h2 := basename_spec text (Nat.le_of_lt h1.2.1)
    refine ⟨h2.2.1, by omega, fun i hi hie => ⟨h1.2.2.2.2.1 i (by omega) hie, h2.2.2.1 i hi hie, ?_⟩⟩
    intro h0
    exact hn (h0 ▸ mem_slice (by omega) hie (by omega))
  fun_induction shellLoop text limit offset shell with
  | case1 => exact hs
  | case2 offset shell ho start stop hw _ ih => exact ih hs
  | case3 offset shell ho start stop hw _ _ ih => exact ih hs
  | case4 offset shell ho start stop hw _ hn _ _ ih =>
    exact ih (fun s e h => by cases h; exact name ho hw hn)
  | case5 offset shell ho start stop hw _ hn => intro s e h; cases h; exact name ho hw hn
  | case6 => exact hs

/-- `shell=` の直後から語の終わりまで。 -/
def IsOption (text : Text) (d : Detected) : Prop :=
  ∃ s e, 6 ≤ s ∧ s ≤ e ∧ e ≤ text.size ∧ slice text (s - 6) s = word "shell=" ∧ d = classify text s e

theorem shellOption_spec (text : Text) (limit offset : Nat) (hl : limit ≤ text.size) (d : Detected)
    (h : shellOption text limit offset = some d) : IsOption text d := by
  fun_induction shellOption text limit offset with
  | case1 => cases h
  | case2 offset ho start stop hw hp =>
    have h1 := nextWord_spec ho hw
    obtain ⟨t, ht⟩ := List.isPrefixOf_iff_prefix.mp hp
    have h6 : (word "shell=").length = 6 := by decide
    have hlen : (slice text start stop).length = stop - start := by simp [slice]; omega
    have : start + 6 ≤ stop := by
      rw [← ht, List.length_append, h6] at hlen; omega
    cases h
    refine ⟨start + 6, stop, by omega, this, by omega, ?_, rfl⟩
    rw [Nat.add_sub_cancel]
    rw [← slice_append (b := start + 6) (by omega) this] at ht
    exact (List.append_inj ht (by rw [h6]; simp [slice]; omega)).1.symm
  | case3 offset ho start stop hw _ ih => exact ih h
  | case4 => cases h

theorem directiveLoop_spec (text : Text) (line : Nat) (d : Detected)
    (h : directiveLoop text line = some d) : IsOption text d := by
  fun_induction directiveLoop text line
  all_goals first
    | (rename_i ih; exact ih h)
    | (cases h; done)
    | (rename_i hlt limit _ _ _ _ _ _ _ _ _ hs
       cases h
       exact shellOption_spec text _ _ (lineEnd_spec text _ (Nat.le_of_lt hlt)).2.1 _ hs)

/-- 方言は `shell=`、`#compdef` か `#autoload`、`#!` の行のシェルの名前だけから決まる。未対応と報告する範囲もその語になる。 -/
theorem detect_spec (text : Text) (d : Detected) (h : detect text = some d) :
    IsOption text d ∨ (isCompletion text = true ∧ d = .zsh) ∨
    (slice text 0 2 = word "#!" ∧ ∃ s e, IsName text s e ∧ d = classify text s e) := by
  unfold detect at h
  split at h
  · rename_i hd
    cases h
    exact .inl (directiveLoop_spec text 0 _ hd)
  · split at h
    · rename_i hc
      cases h
      exact .inr (.inl ⟨hc, rfl⟩)
    · simp only [Option.map_eq_some_iff, Prod.exists] at h
      obtain ⟨s, e, hn, rfl⟩ := h
      unfold shellName at hn
      split at hn
      · rename_i hb
        exact .inr (.inr ⟨hb, s, e, shellLoop_spec text _ _ none
          (lineEnd_spec text 0 (Nat.zero_le _)).2.1 (by simp) s e hn, rfl⟩)
      · cases hn

theorem detect_range (text : Text) (s e : Nat) (h : detect text = some (.unsupported s e)) :
    s ≤ e ∧ e ≤ text.size := by
  have hc : ∀ a b, Detected.unsupported s e = classify text a b → s = a ∧ e = b := by
    intro a b h
    unfold classify at h
    dsimp only at h
    split at h
    · cases h
    · split at h
      · cases h
      · split at h
        · cases h
        · split at h
          · cases h
          · cases h; exact ⟨rfl, rfl⟩
  rcases detect_spec text _ h with ⟨a, b, _, h1, h2, _, h3⟩ | ⟨_, h3⟩ | ⟨_, a, b, hn, h3⟩
  · obtain ⟨rfl, rfl⟩ := hc a b h3; exact ⟨h1, h2⟩
  · cases h3
  · obtain ⟨rfl, rfl⟩ := hc a b h3; exact ⟨hn.le, hn.bound⟩

end Shfex.Dialect
