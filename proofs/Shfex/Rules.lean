import Shfex.Fix

/-!
`core/lint` のうち、ルールの判断以外の部分のモデルと証明。

- `quote_apply`、`replaceBacktick_apply`、`failIfEmpty_apply`: 複数の編集からなる修正は互いに
  競合せず、適用すると意図した文字列になる。1 つの編集だけの修正は `single_ordered` による。
- `limit_spec`: 構文エラーがあれば、報告するのは最初の構文エラーより前で終わる診断だけになる。
- `following_start`: `following` の二分探索は、探すノードを通り過ぎない。
- `startOfContinuations_spec`: 戻った範囲には行継続だけがあり、その前に行継続は残らない。

どのソースを報告すべきかという判断と、修正が意味を保つことは対象ではない。
-/

namespace Shfex.Rules
open Fix (Edit Ordered before_iff apply apply_eq replace)

theorem single_ordered (e : Edit) (h : e.start ≤ e.stop) : Ordered [e] := ⟨by simp, by simpa using h⟩

theorem pair_ordered {a b : Edit} (ha : a.start ≤ a.stop) (hb : b.start ≤ b.stop)
    (h : a.stop < b.start ∨ (a.stop = b.start ∧ a.start < a.stop ∧ b.start < b.stop)) :
    Ordered [a, b] := by
  refine ⟨?_, by simp [ha, hb]⟩
  rw [List.pairwise_pair, before_iff ha hb]; omega

/-- 2 つの編集の適用。 -/
theorem pair_apply {source : List Nat} {a b : Edit} (h : Ordered [a, b])
    (hr : b.stop ≤ source.length) :
    apply source [a, b] = source.take a.start ++ a.text ++
      (source.take b.start).drop a.stop ++ b.text ++ source.drop b.stop := by
  have h1 : a.stop ≤ b.start := (List.pairwise_pair.mp h.pairwise).1
  have ha : a.start ≤ a.stop := h.valid a (by simp)
  have hb : b.start ≤ b.stop := h.valid b (by simp)
  rw [apply_eq h (by simp; omega)]
  have hl : (source.take b.start).length = b.start := by simp; omega
  simp only [List.foldr_cons, List.foldr_nil, replace, List.append_assoc]
  rw [List.take_append_of_le_length (by omega), List.take_take, Nat.min_eq_left (by omega),
    List.drop_append_of_le_length (by omega)]

/-- `quote`。`"` で囲む。 -/
def quote (start stop : Nat) : List Edit := [⟨start, start, [34]⟩, ⟨stop, stop, [34]⟩]

theorem quote_apply {source : List Nat} {s e : Nat} (h : s < e) (hr : e ≤ source.length) :
    Ordered (quote s e) ∧ apply source (quote s e) =
      source.take s ++ [34] ++ (source.take e).drop s ++ [34] ++ source.drop e := by
  have ho : Ordered (quote s e) := pair_ordered (by simp) (by simp) (.inl h)
  exact ⟨ho, pair_apply ho hr⟩

/-- SH004。`` `...` `` を `$(...)` にする。 -/
def replaceBacktick (start stop : Nat) : List Edit :=
  [⟨start, start + 1, [36, 40]⟩, ⟨stop - 1, stop, [41]⟩]

/-- 中身が空の ``` `` ``` でも成り立つ。 -/
theorem replaceBacktick_apply {source : List Nat} {s e : Nat} (h : s + 2 ≤ e)
    (hr : e ≤ source.length) :
    Ordered (replaceBacktick s e) ∧ apply source (replaceBacktick s e) =
      source.take s ++ [36, 40] ++ (source.take (e - 1)).drop (s + 1) ++ [41] ++ source.drop e := by
  have ho : Ordered (replaceBacktick s e) :=
    pair_ordered (by simp) (by simp only; omega) (by simp only; omega)
  exact ⟨ho, pair_apply ho hr⟩

/-- SH013。`$name` を `${name:?}` にする。 -/
def failIfEmpty (start stop : Nat) : List Edit :=
  [⟨start + 1, start + 1, [123]⟩, ⟨stop, stop, [58, 63, 125]⟩]

theorem failIfEmpty_apply {source : List Nat} {s e : Nat} (h : s + 1 < e) (hr : e ≤ source.length) :
    Ordered (failIfEmpty s e) ∧ apply source (failIfEmpty s e) =
      source.take (s + 1) ++ [123] ++ (source.take e).drop (s + 1) ++ [58, 63, 125] ++
        source.drop e := by
  have ho : Ordered (failIfEmpty s e) := pair_ordered (by simp) (by simp) (.inl h)
  exact ⟨ho, pair_apply ho hr⟩

/-! ### 構文エラーより後ろの診断 -/

/-- `lint` の `limit`。 -/
def limit (length : Nat) (errors : List Nat) : Nat :=
  errors.foldl (fun limit start => if start < limit then start else limit) length

theorem limit_spec (length : Nat) (errors : List Nat) (stop : Nat) :
    stop ≤ limit length errors ↔ stop ≤ length ∧ ∀ start ∈ errors, stop ≤ start := by
  unfold limit
  induction errors generalizing length with
  | nil => simp
  | cons e es ih =>
    rw [List.foldl_cons, ih, List.forall_mem_cons, ← and_assoc]
    refine and_congr ?_ Iff.rfl
    split <;> omega

/-! ### 後続の要素の探索 -/

/-- 子の開始位置は減らないので、探索は `k` 番目の子より後ろには進まず、続く走査で必ず見つかる。 -/
theorem following_start (starts : List Nat) (hs : starts.Pairwise (· ≤ ·)) (k : Nat) :
    lowerBound (fun i => starts.getD i 0 < starts.getD k 0) 0 starts.length ≤ k := by
  have mono : ∀ i j, i ≤ j → j < starts.length → starts.getD i 0 ≤ starts.getD j 0 := by
    intro i j hij hj
    by_cases he : i = j
    · rw [he]; exact Nat.le_refl _
    · have := List.pairwise_iff_getElem.mp hs i j (by omega) hj (by omega)
      simpa [hj, show i < starts.length by omega] using this
  have := (lowerBound_full (n := starts.length) (p := fun i => starts.getD i 0 < starts.getD k 0) (by
    intro i j hij hj hp
    have := mono i j hij hj
    simp only [decide_eq_true_eq] at *; omega)).2.1 k
  by_cases h : lowerBound (fun i => starts.getD i 0 < starts.getD k 0) 0 starts.length ≤ k
  · exact h
  · have := this (by omega); simp at this

/-! ### 直前の行継続 -/

/-- `[start, stop)` が 1 つの行継続（`\` と改行）。 -/
def IsContinuation (source : Array Nat) (start stop : Nat) : Prop :=
  slice source start stop = [92, 10] ∧ stop = start + 2 ∨
  slice source start stop = [92, 13, 10] ∧ stop = start + 3

def startOfContinuations (source : Array Nat) (start : Nat) : Nat :=
  if 2 ≤ start ∧ slice source (start - 2) start = [92, 10] then startOfContinuations source (start - 2)
  else if 3 ≤ start ∧ slice source (start - 3) start = [92, 13, 10] then
    startOfContinuations source (start - 3)
  else start
termination_by start

inductive Continuations (source : Array Nat) : Nat → Nat → Prop
  | nil {a} : Continuations source a a
  | snoc {a b c} : Continuations source a b → IsContinuation source b c → Continuations source a c

theorem startOfContinuations_spec (source : Array Nat) (offset : Nat) :
    Continuations source (startOfContinuations source offset) offset ∧
    ∀ start, ¬ IsContinuation source start (startOfContinuations source offset) := by
  fun_induction startOfContinuations source offset with
  | case1 o h ih => exact ⟨ih.1.snoc (.inl ⟨h.2, by omega⟩), ih.2⟩
  | case2 o _ h ih => exact ⟨ih.1.snoc (.inr ⟨h.2, by omega⟩), ih.2⟩
  | case3 o h1 h2 =>
    refine ⟨.nil, ?_⟩
    rintro start (⟨h, e⟩ | ⟨h, e⟩)
    · exact h1 ⟨by omega, by rw [show o - 2 = start by omega]; exact h⟩
    · exact h2 ⟨by omega, by rw [show o - 3 = start by omega]; exact h⟩

end Shfex.Rules
