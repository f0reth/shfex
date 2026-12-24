import Shfex.Suppression

/-!
`core/config/jsonc.mbt` の `strip_comments` のモデルと証明。

- `strip_spec`: 結果は元と同じ長さで、選んだ範囲の文字だけが空白になる。LF は残るので、
  JSON の構文エラーの行と桁は元のファイルのものになる。
- `scan_spec`: 選ぶ範囲は、文字列の外にあるコメントと、後ろに空白とコメントだけを挟んで
  閉じ括弧が続くカンマに限る。文字列の外にあるコメントは、すべて選ぶ。
-/

namespace Shfex.Jsonc
open Suppression (Region regionLe)

abbrev Text := Array Nat

-- 停止性の証明でだけ使う仮定を、linter は未使用とみなす。
set_option linter.unusedVariables false

def char (text : Text) (i : Nat) : Nat := text.getD i 0

/-- 文字列の終わりの `"`。 -/
def closeQuote (text : Text) (i : Nat) : Nat :=
  if i < text.size ∧ char text i ≠ 34 then
    closeQuote text (i + if char text i = 92 then 2 else 1)
  else i
termination_by text.size - i
decreasing_by split <;> omega

inductive Kind where
  | string | comment | blank | comma | close
  /-- 直後にカンマを置けない `{`、`[`、`:`。 -/
  | opening
  | other
  deriving DecidableEq, Repr

/-- `match text[i]` の分岐と、その要素の終わり。 -/
def lexeme (text : Text) (i : Nat) : Kind × Nat :=
  let c := char text i
  if c = 34 then (.string, closeQuote text (i + 1) + 1)
  else if c = 47 ∧ char text (i + 1) = 47 then
    (.comment, scanUp (fun j => char text j != 10) text.size i)
  else if c = 47 ∧ char text (i + 1) = 42 then
    let stop := scanUp (fun j => !(char text j == 42 && char text (j + 1) == 47)) text.size (i + 2)
    (.comment, if stop < text.size then stop + 2 else text.size)
  else if c = 32 ∨ c = 9 ∨ c = 13 ∨ c = 10 then (.blank, i + 1)
  else if c = 44 then (.comma, i + 1)
  else if c = 125 ∨ c = 93 then (.close, i + 1)
  else if c = 123 ∨ c = 91 ∨ c = 58 then (.opening, i + 1)
  else (.other, i + 1)

theorem char_lt {text : Text} {i : Nat} (h : char text i ≠ 0) : i < text.size := by
  by_cases hi : i < text.size
  · exact hi
  · exact absurd (by simp [char, Array.getD, hi]) h

theorem closeQuote_ge (text : Text) (i : Nat) : i ≤ closeQuote text i := by
  fun_induction closeQuote text i with
  | case1 i _ ih => exact Nat.le_trans (Nat.le_add_right _ _) ih
  | case2 => exact Nat.le_refl _

theorem lexeme_spec (text : Text) (i : Nat) (h : i < text.size) :
    i < (lexeme text i).2 ∧ ((lexeme text i).1 = .comment → (lexeme text i).2 ≤ text.size) ∧
    ((lexeme text i).1 = .comma → (lexeme text i).2 = i + 1 ∧ char text i = 44) := by
  unfold lexeme
  dsimp only
  split
  · have := closeQuote_ge text (i + 1); simp; omega
  split
  · rename_i hc
    have h1 := scanUp_spec (fun j => char text j != 10) text.size i (by omega)
    have h2 : scanUp (fun j => char text j != 10) text.size i ≥ i + 1 := by
      rw [scanUp]; simp only [h, hc.1, ite_true]
      exact (scanUp_spec _ _ _ (by omega)).1
    simp; omega
  split
  · rename_i hc
    have := char_lt (text := text) (i := i + 1) (by omega)
    have h1 := scanUp_spec (fun j => !(char text j == 42 && char text (j + 1) == 47)) text.size
      (i + 2) (by omega)
    generalize scanUp _ text.size (i + 2) = stop at *
    refine ⟨?_, fun _ => ?_, by simp⟩
    · dsimp only; split <;> omega
    · dsimp only
      split
      · rename_i hs
        have h2 := h1.2.2.2 hs
        simp only [Bool.not_eq_false', Bool.and_eq_true, beq_iff_eq] at h2
        have := char_lt (text := text) (i := stop + 1) (by omega)
        omega
      · omega
  split
  · simp
  split
  · rename_i hc; simp [hc]
  split
  · simp
  split <;> simp

structure State where
  /-- 閉じ括弧が続けば取り除く、直前のカンマ。 -/
  comma : Option Nat
  afterValue : Bool
  commas : List Region
  comments : List Region

def step (state : State) (kind : Kind) (start stop : Nat) : State :=
  match kind with
  | .string => { state with comma := none, afterValue := true }
  | .comment => { state with comments := state.comments ++ [(start, stop)] }
  | .blank => state
  | .comma => { state with comma := if state.afterValue then some start else none, afterValue := false }
  | .close => { state with
      comma := none, afterValue := true
      commas := match state.comma with
        | some comma => state.commas ++ [(comma, comma + 1)]
        | none => state.commas }
  | .opening => { state with comma := none, afterValue := false }
  | .other => { state with comma := none, afterValue := true }

def scan (text : Text) (i : Nat) (state : State) : State :=
  if h : i < text.size then
    scan text (lexeme text i).2 (step state (lexeme text i).1 i (lexeme text i).2)
  else state
termination_by text.size - i
decreasing_by have := (lexeme_spec text i h).1; omega

/-- 空白に置き換える範囲。 -/
def ranges (text : Text) : List Region :=
  let state := scan text 0 ⟨none, false, [], []⟩
  (state.commas ++ state.comments).mergeSort regionLe

def blank (text : Text) (i : Nat) : Nat := if char text i = 10 then 10 else 32

def blankLoop (text : Text) (copied : Nat) (output : List Nat) : List Region → List Nat
  | [] => output ++ slice text copied text.size
  | r :: rs => blankLoop text r.2
      (output ++ slice text copied r.1 ++ (List.range' r.1 (r.2 - r.1)).map (blank text)) rs

def strip (text : Text) : List Nat := blankLoop text 0 [] (ranges text)

/-! ### 仕様 -/

/-- `i` から要素を順に読むと、`k` が要素の始まりになる。文字列とコメントの途中の位置は含まない。 -/
inductive Reach (text : Text) : Nat → Nat → Prop
  | refl {i} : Reach text i i
  | next {i k} : i < text.size → Reach text (lexeme text i).2 k → Reach text i k

/-- `i` から `k` までに、空白とコメントだけがある。 -/
inductive Skip (text : Text) : Nat → Nat → Prop
  | refl {i} : Skip text i i
  | next {i k} : Skip text i k → k < text.size →
      ((lexeme text k).1 = .blank ∨ (lexeme text k).1 = .comment) → Skip text i (lexeme text k).2

def IsComment (text : Text) (r : Region) : Prop :=
  Reach text 0 r.1 ∧ r.1 < text.size ∧ lexeme text r.1 = (.comment, r.2)

/-- 後ろに閉じ括弧が続くカンマ。 -/
def IsTrailingComma (text : Text) (r : Region) : Prop :=
  Reach text 0 r.1 ∧ r.1 < text.size ∧ lexeme text r.1 = (.comma, r.2) ∧
  ∃ k, Skip text r.2 k ∧ k < text.size ∧ (lexeme text k).1 = .close

/-! ### 範囲の選択 -/

theorem Reach.snoc {text : Text} {i k : Nat} (h : Reach text i k) (hk : k < text.size) :
    Reach text i (lexeme text k).2 := by
  induction h with
  | refl => exact .next hk .refl
  | next hi _ ih => exact .next hi (ih hk)

def Apart (a b : Region) : Prop := a.2 ≤ b.1 ∨ b.2 ≤ a.1

structure Inv (text : Text) (i : Nat) (s : State) : Prop where
  reach : Reach text 0 i
  comments : ∀ r ∈ s.comments, IsComment text r ∧ r.2 ≤ i
  commas : ∀ r ∈ s.commas, IsTrailingComma text r ∧ r.2 ≤ i
  apartComments : s.comments.Pairwise Apart
  apartCommas : s.commas.Pairwise Apart
  apart : ∀ a ∈ s.commas, ∀ b ∈ s.comments, Apart a b
  pending : ∀ c, s.comma = some c → Reach text 0 c ∧ c < text.size ∧
    lexeme text c = (.comma, c + 1) ∧ Skip text (c + 1) i ∧ c + 1 ≤ i ∧
    (∀ r ∈ s.commas, Apart r (c, c + 1)) ∧ (∀ r ∈ s.comments, Apart (c, c + 1) r)

theorem step_inv {text : Text} {i : Nat} {s : State} (h : Inv text i s) (hi : i < text.size) :
    Inv text (lexeme text i).2 (step s (lexeme text i).1 i (lexeme text i).2) := by
  obtain ⟨h1, _, h3⟩ := lexeme_spec text i hi
  have hr := h.reach.snoc hi
  have hc : ∀ r ∈ s.comments, IsComment text r ∧ r.2 ≤ (lexeme text i).2 :=
    fun r m => ⟨(h.comments r m).1, by have := (h.comments r m).2; omega⟩
  have hm : ∀ r ∈ s.commas, IsTrailingComma text r ∧ r.2 ≤ (lexeme text i).2 :=
    fun r m => ⟨(h.commas r m).1, by have := (h.commas r m).2; omega⟩
  have hskip : (lexeme text i).1 = .blank ∨ (lexeme text i).1 = .comment →
      ∀ c, s.comma = some c → Skip text (c + 1) (lexeme text i).2 ∧ c + 1 ≤ (lexeme text i).2 := by
    intro hk c hcc
    obtain ⟨_, _, _, a, b, _⟩ := h.pending c hcc
    exact ⟨a.next hi hk, by omega⟩
  -- カンマの扱いだけが変わる場合。
  have simple : ∀ v, Inv text (lexeme text i).2 { s with comma := none, afterValue := v } :=
    fun v => ⟨hr, hc, hm, h.apartComments, h.apartCommas, h.apart, by simp⟩
  cases hk : (lexeme text i).1 with
  | string => exact simple true
  | opening => exact simple false
  | other => exact simple true
  | blank =>
    refine ⟨hr, hc, hm, h.apartComments, h.apartCommas, h.apart, fun c hcc => ?_⟩
    obtain ⟨a1, a2, a3, _, _, a6, a7⟩ := h.pending c hcc
    obtain ⟨b1, b2⟩ := hskip (.inl hk) c hcc
    exact ⟨a1, a2, a3, b1, b2, a6, a7⟩
  | comment =>
    have hle : ∀ a, a ∈ s.comments ∨ a ∈ s.commas → a.2 ≤ i := by
      rintro a (m | m)
      · exact (h.comments a m).2
      · exact (h.commas a m).2
    refine ⟨hr, ?_, hm, ?_, h.apartCommas, ?_, fun c hcc => ?_⟩
    · intro r m
      rcases List.mem_append.mp m with m | m
      · exact hc r m
      · rw [List.mem_singleton.mp m]
        exact ⟨⟨h.reach, hi, by rw [← hk]⟩, Nat.le_refl _⟩
    · simp only [step, List.pairwise_append]
      refine ⟨h.apartComments, by simp, fun a ha b hb => ?_⟩
      rw [List.mem_singleton.mp hb]; exact .inl (hle a (.inl ha))
    · intro a ha b hb
      rcases List.mem_append.mp hb with hb | hb
      · exact h.apart a ha b hb
      · rw [List.mem_singleton.mp hb]; exact .inl (hle a (.inr ha))
    · obtain ⟨a1, a2, a3, _, a5, a6, a7⟩ := h.pending c hcc
      obtain ⟨b1, b2⟩ := hskip (.inr hk) c hcc
      refine ⟨a1, a2, a3, b1, b2, a6, fun r m => ?_⟩
      rcases List.mem_append.mp m with m | m
      · exact a7 r m
      · rw [List.mem_singleton.mp m]; exact .inl a5
  | comma =>
    obtain ⟨e, _⟩ := h3 hk
    refine ⟨hr, hc, hm, h.apartComments, h.apartCommas, h.apart, fun c hcc => ?_⟩
    simp only [step] at hcc
    split at hcc <;> cases hcc
    refine ⟨h.reach, hi, by rw [← hk, ← e], by rw [e]; exact .refl, by omega,
      fun r m => .inl (h.commas r m).2, fun r m => .inr (h.comments r m).2⟩
  | close =>
    cases hcc : s.comma with
    | none => simp only [step, hcc]; exact simple true
    | some c =>
      obtain ⟨a1, a2, a3, a4, a5, a6, a7⟩ := h.pending c hcc
      simp only [step, hcc]
      refine ⟨hr, hc, ?_, h.apartComments, ?_, ?_, by simp⟩
      · intro r m
        rcases List.mem_append.mp m with m | m
        · exact hm r m
        · rw [List.mem_singleton.mp m]
          exact ⟨⟨a1, a2, a3, i, a4, hi, hk⟩, by simp only; omega⟩
      · simp only [List.pairwise_append]
        refine ⟨h.apartCommas, by simp, fun a ha b hb => ?_⟩
        rw [List.mem_singleton.mp hb]; exact a6 a ha
      · intro a ha b hb
        rcases List.mem_append.mp ha with ha | ha
        · exact h.apart a ha b hb
        · rw [List.mem_singleton.mp ha]; exact a7 b hb

theorem step_comments (s : State) (k : Kind) (a b : Nat) :
    ∀ r ∈ s.comments, r ∈ (step s k a b).comments := by
  intro r m; cases k <;> simp [step, m]

theorem scan_inv {text : Text} {i : Nat} {s : State} (h : Inv text i s) :
    (∃ j, Inv text j (scan text i s)) ∧
    (∀ r ∈ s.comments, r ∈ (scan text i s).comments) ∧
    ∀ k e, Reach text i k → k < text.size → lexeme text k = (.comment, e) →
      (k, e) ∈ (scan text i s).comments := by
  fun_induction scan text i s with
  | case1 i s hi ih =>
    obtain ⟨h1, h2, h3⟩ := ih (step_inv h hi)
    refine ⟨h1, fun r m => h2 r (step_comments _ _ _ _ r m), fun k e hr hk he => ?_⟩
    cases hr with
    | refl => exact h2 _ (by rw [he]; simp [step])
    | next _ hr => exact h3 k e hr hk he
  | case2 i s hi =>
    refine ⟨⟨i, h⟩, fun r m => m, fun k e hr hk _ => ?_⟩
    cases hr with
    | refl => exact absurd hk hi
    | next hi' _ => exact absurd hi' hi

theorem scan_spec (text : Text) :
    (∀ r ∈ ranges text, IsComment text r ∨ IsTrailingComma text r) ∧
    (∀ r, IsComment text r → r ∈ ranges text) ∧
    -- 範囲は昇順で、重ならず、ソースを越えない。
    (ranges text).Pairwise (·.2 ≤ ·.1) ∧ ∀ r ∈ ranges text, r.1 < r.2 ∧ r.2 ≤ text.size := by
  have h0 : Inv text 0 ⟨none, false, [], []⟩ :=
    ⟨.refl, by simp, by simp, .nil, .nil, by simp, by simp⟩
  obtain ⟨⟨j, h⟩, _, hc⟩ := scan_inv h0
  unfold ranges
  dsimp only
  generalize scan text 0 _ = s at *
  have hp := List.mergeSort_perm (s.commas ++ s.comments) regionLe
  have hs := List.pairwise_mergeSort (le := regionLe)
    (by intro a b c; simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq,
          beq_iff_eq]; omega)
    (by intro a b; simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq,
          beq_iff_eq]; omega) (s.commas ++ s.comments)
  have hall : ∀ r ∈ s.commas ++ s.comments, IsComment text r ∨ IsTrailingComma text r := by
    intro r m
    rcases List.mem_append.mp m with m | m
    · exact .inr (h.commas r m).1
    · exact .inl (h.comments r m).1
  have hvalid : ∀ r ∈ s.commas ++ s.comments, r.1 < r.2 ∧ r.2 ≤ text.size := by
    intro r m
    rcases hall r m with ⟨_, a, b⟩ | ⟨_, a, b, _⟩ <;>
      have := lexeme_spec text r.1 a <;> rw [b] at this
    · exact ⟨this.1, this.2.1 rfl⟩
    · have h2 := (this.2.2 rfl).1; simp only at h2; exact ⟨this.1, by omega⟩
  have hapart : (s.commas ++ s.comments).Pairwise Apart :=
    List.pairwise_append.mpr ⟨h.apartCommas, h.apartComments, h.apart⟩
  have hapart := (hp.pairwise_iff (R := Apart) (fun {a b} h => Or.symm h)).mpr hapart
  refine ⟨fun r m => hall r (hp.mem_iff.mp m), fun r ⟨a, b, c⟩ => ?_, ?_,
    fun r m => hvalid r (hp.mem_iff.mp m)⟩
  · exact hp.mem_iff.mpr (List.mem_append_right _ (hc r.1 r.2 a b c))
  · have := (hs.and hapart).imp_of_mem (S := fun a b : Region => a.2 ≤ b.1) (fun {a b} ha hb h => by
      have h1 := hvalid a (hp.mem_iff.mp ha)
      have h2 := hvalid b (hp.mem_iff.mp hb)
      obtain ⟨h3, h4⟩ := h
      simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h3
      unfold Apart at h4
      omega)
    exact this

/-! ### 置き換え -/

/-- 範囲 `rs` を空白にした文字。 -/
def masked (text : Text) (rs : List Region) (i : Nat) : Nat :=
  if rs.any (fun r => r.1 ≤ i && i < r.2) then blank text i else char text i

theorem slice_range {text : Text} {a b : Nat} (h1 : a ≤ b) (h2 : b ≤ text.size) :
    slice text a b = (List.range' a (b - a)).map (char text) := by
  induction b with
  | zero => obtain rfl : a = 0 := by omega
            simp [slice]
  | succ b ih =>
    by_cases h : a = b + 1
    · subst h; simp [slice_self]
    · rw [slice_succ (by omega) (by omega), ih (by omega) (by omega),
        show b + 1 - a = (b - a) + 1 by omega, List.range'_concat, List.map_append]
      have : a + (b - a) = b := by omega
      simp [this, char, Array.getD, show b < text.size by omega]

theorem blankLoop_eq (text : Text) (rs : List Region) (hs : rs.Pairwise (·.2 ≤ ·.1))
    (hv : ∀ r ∈ rs, r.1 < r.2 ∧ r.2 ≤ text.size) (copied : Nat) (output : List Nat)
    (hc : copied ≤ text.size) (hle : ∀ r ∈ rs, copied ≤ r.1) :
    blankLoop text copied output rs =
      output ++ (List.range' copied (text.size - copied)).map (masked text rs) := by
  induction rs generalizing copied output with
  | nil =>
    rw [blankLoop, slice_range hc (Nat.le_refl _)]
    rfl
  | cons r rs ih =>
    obtain ⟨h1, h2⟩ := List.pairwise_cons.mp hs
    have h3 := hv r (List.mem_cons_self ..)
    have h4 := hle r (List.mem_cons_self ..)
    rw [blankLoop, ih h2 (fun x m => hv x (List.mem_cons_of_mem _ m)) _ _ h3.2 h1,
      slice_range h4 (by omega)]
    have e : List.range' copied (text.size - copied) = List.range' copied (r.1 - copied) ++
        List.range' r.1 (r.2 - r.1) ++ List.range' r.2 (text.size - r.2) := by
      have a1 := List.range'_append (s := copied) (m := r.1 - copied) (n := r.2 - r.1) (step := 1)
      have a2 := List.range'_append (s := copied) (m := r.2 - copied) (n := text.size - r.2) (step := 1)
      rw [show copied + 1 * (r.1 - copied) = r.1 by omega,
        show r.1 - copied + (r.2 - r.1) = r.2 - copied by omega] at a1
      rw [show copied + 1 * (r.2 - copied) = r.2 by omega,
        show r.2 - copied + (text.size - r.2) = text.size - copied by omega] at a2
      rw [a1, a2]
    rw [e, List.map_append, List.map_append]
    simp only [List.append_assoc]
    congr 1
    congr 1
    · refine List.map_congr_left (fun i hi => ?_)
      have hi := List.mem_range'_1.mp hi
      have : (r :: rs).any (fun r => r.1 ≤ i && i < r.2) = false := by
        rw [List.any_eq_false]
        intro x m
        have : i < x.1 := by
          rcases List.mem_cons.mp m with rfl | m
          · omega
          · have := h1 x m; omega
        simp; omega
      simp [masked, this]
    congr 1
    · refine List.map_congr_left (fun i hi => ?_)
      have hi := List.mem_range'_1.mp hi
      have : (r :: rs).any (fun r => r.1 ≤ i && i < r.2) = true := by
        rw [List.any_cons]; simp; omega
      simp [masked, this]
    · refine List.map_congr_left (fun i hi => ?_)
      have hi := List.mem_range'_1.mp hi
      have : (decide (r.1 ≤ i) && decide (i < r.2)) = false := by simp; omega
      simp only [masked, List.any_cons, this, Bool.false_or]

theorem strip_spec (text : Text) :
    strip text = (List.range text.size).map (masked text (ranges text)) := by
  obtain ⟨_, _, h1, h2⟩ := scan_spec text
  rw [strip, blankLoop_eq text _ h1 h2 0 [] (Nat.zero_le _) (by simp), List.range_eq_range']
  simp

theorem strip_length (text : Text) : (strip text).length = text.size := by simp [strip_spec]

/-- LF の位置は変わらない。 -/
theorem strip_newlines (text : Text) (i : Nat) (h : i < text.size) :
    (strip text).getD i 0 = 10 ↔ char text i = 10 := by
  simp only [strip_spec, List.getD_eq_getElem?_getD, List.getElem?_map, List.getElem?_range h,
    Option.map_some, Option.getD_some, masked, blank]
  split
  · split <;> simp_all
  · rfl

end Shfex.Jsonc
