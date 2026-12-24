import Shfex.Slice
import Shfex.Search

/-!
`core/fix/fix.mbt` のモデルと証明。

- `select_spec`: 選んだ編集は位置の順に並び、互いに競合しない。1 つの候補の編集は、すべて
  選ばれるか、すでに選んだ編集と競合するかのどちらかになる。
- `apply_eq`: 競合しない編集をまとめて適用した結果は、後ろから 1 つずつ適用した結果に等しい。
- `fix_ok`: 成功した結果には構文エラーがなく、適用できる候補も残っていない。
-/

namespace Shfex.Fix

structure Edit where
  start : Nat
  stop : Nat
  text : List Nat
  deriving DecidableEq, Repr

structure Diagnostic where
  code : List Nat
  start : Nat
  stop : Nat
  /-- 推奨する修正候補の `safe` と `edits`。 -/
  fix : Option (Bool × List Edit)
  deriving DecidableEq, Repr

def conflicts (a b : Edit) : Bool :=
  if a.start = a.stop ∨ b.start = b.stop then a.start ≤ b.stop && b.start ≤ a.stop
  else a.start < b.stop && b.start < a.stop

def at' (edits : List Edit) (i : Nat) : Edit := edits.getD i ⟨0, 0, []⟩

/-- `first_ending_from` の 2 つ目のループ。 -/
def skipBefore (edits : List Edit) (offset low : Nat) : Nat :=
  if low < edits.length ∧ (at' edits low).start < offset then skipBefore edits offset (low + 1)
  else low
termination_by edits.length - low

def firstEndingFrom (edits : List Edit) (offset : Nat) : Nat :=
  skipBefore edits offset (lowerBound (fun i => (at' edits i).stop < offset) 0 edits.length)

def conflictLoop (edit : Edit) : List Edit → Bool
  | [] => false
  | x :: xs => if x.start > edit.stop then false else conflicts x edit || conflictLoop edit xs

/-- 元のコードは `next - 1` が負なら 0 から始めるので、`Nat` の引き算と一致する。 -/
def conflictsWithAny (selected : List Edit) (edit : Edit) : Bool :=
  conflictLoop edit (selected.drop (firstEndingFrom selected edit.start - 1))

def insert (selected : List Edit) (edit : Edit) : List Edit :=
  let i := firstEndingFrom selected edit.start
  selected.take i ++ edit :: selected.drop i

def compareEdits : Edit → Edit → Ordering :=
  compareLex (compareOn (·.start)) (compareLex (compareOn (·.stop)) (compareOn (·.text)))

instance : Std.TransCmp compareEdits :=
  inferInstanceAs (Std.TransCmp
    (compareLex (compareOn (fun e : Edit => e.start))
      (compareLex (compareOn (fun e : Edit => e.stop)) (compareOn (fun e : Edit => e.text)))))

/-- 1 つの候補の編集。競合していれば内部エラー。 -/
def sortEdits (edits : List Edit) : Option (List Edit) :=
  let sorted := edits.mergeSort (fun a b => (compareEdits a b).isLE)
  if (sorted.zip sorted.tail).any (fun (a, b) => conflicts a b) then none else some sorted

def compareAll : List Edit → List Edit → Ordering
  | [], [] => .eq
  | [], _ => .lt
  | _, [] => .gt
  | a :: as, b :: bs => (compareEdits a b).then (compareAll as bs)

def compareCandidates (a b : Diagnostic × List Edit) : Ordering :=
  (compare (at' a.2 0).start (at' b.2 0).start).then <|
  (compare a.1.code b.1.code).then <|
  (compare a.1.start b.1.start).then <|
  (compare a.1.stop b.1.stop).then <|
  compareAll a.2 b.2

/-- 適用できる候補と、その編集。 -/
def candidates (diagnostics : List Diagnostic) (allowsUnsafe : Bool) :
    Option (List (Diagnostic × List Edit)) :=
  match diagnostics with
  | [] => some []
  | d :: ds =>
    match d.fix with
    | some (safe, edits) =>
      if safe || allowsUnsafe then do
        let sorted ← sortEdits edits
        let rest ← candidates ds allowsUnsafe
        some (if sorted.isEmpty then rest else (d, sorted) :: rest)
      else candidates ds allowsUnsafe
    | none => candidates ds allowsUnsafe

def step (state : List Edit × Nat) (edits : List Edit) : List Edit × Nat :=
  if edits.any (conflictsWithAny state.1) then state
  else (edits.foldl insert state.1, state.2 + 1)

def greedy (candidates : List (List Edit)) : List Edit × Nat := candidates.foldl step ([], 0)

def select (diagnostics : List Diagnostic) (allowsUnsafe : Bool) : Option (List Edit × Nat) := do
  let cs ← candidates diagnostics allowsUnsafe
  some (greedy ((cs.mergeSort (fun a b => (compareCandidates a b).isLE)).map (·.2)))

/-- `apply` のループ。 -/
def applyLoop (source : Array Nat) (copied : Nat) (output : List Nat) : List Edit → List Nat
  | [] => output ++ slice source copied source.size
  | e :: es => applyLoop source e.stop (output ++ slice source copied e.start ++ e.text) es

def apply (source : List Nat) (edits : List Edit) : List Nat := applyLoop source.toArray 0 [] edits

inductive Failure where
  | syntaxError | conflict | cycle | rounds
  deriving DecidableEq, Repr

structure Fixed where
  output : List Nat
  count : Nat
  remaining : List Diagnostic
  deriving DecidableEq, Repr

/-- `fix` のループ。`fuel` は、適用できる残りの回数。 -/
def loop (allowsUnsafe : Bool) (diagnose : List Nat → Option (List Diagnostic)) :
    Nat → List (List Nat) → List Nat → Nat → Except Failure Fixed
  | fuel, seen, output, count =>
    match diagnose output with
    | none => .error .syntaxError
    | some remaining =>
      match select remaining allowsUnsafe with
      | none => .error .conflict
      | some (edits, n) =>
        if n = 0 then .ok ⟨output, count, remaining⟩
        else match fuel with
          | 0 => .error .rounds
          | fuel + 1 =>
            let next := apply output edits
            if seen.contains next then .error .cycle
            else loop allowsUnsafe diagnose fuel (seen ++ [next]) next (count + n)

def fix (source : List Nat) (allowsUnsafe : Bool)
    (diagnose : List Nat → Option (List Diagnostic)) : Except Failure Fixed :=
  loop allowsUnsafe diagnose 10 [source] source 0

/-! ### 仕様 -/

/-- `a` は `b` より前にあり、競合しない。 -/
def Before (a b : Edit) : Prop := a.stop ≤ b.start ∧ conflicts a b = false

/-- 範囲が正しく、位置の順に並び、どの 2 つも競合しない。 -/
structure Ordered (edits : List Edit) : Prop where
  pairwise : edits.Pairwise Before
  valid : ∀ e ∈ edits, e.start ≤ e.stop

/-- 1 つの編集の適用。 -/
def replace (e : Edit) (source : List Nat) : List Nat :=
  source.take e.start ++ e.text ++ source.drop e.stop

/-! ### 競合の判定 -/

theorem conflicts_comm (a b : Edit) : conflicts a b = conflicts b a := by
  unfold conflicts
  by_cases h : a.start = a.stop ∨ b.start = b.stop
  · rw [ite_eq_left h, ite_eq_left (Or.symm h), Bool.and_comm]
  · rw [ite_eq_right h, ite_eq_right (fun h' => h (Or.symm h')), Bool.and_comm]

theorem conflicts_false_iff {a b : Edit} :
    conflicts a b = false ↔ Before a b ∨ Before b a := by
  rw [Before, Before, conflicts_comm b a]
  constructor
  · intro h
    simp only [h, and_true]
    unfold conflicts at h
    split at h <;> simp at h <;> omega
  · rintro (h | h) <;> exact h.2

theorem before_of {a b : Edit} (h : a.stop < b.start) : Before a b := by
  refine ⟨by omega, ?_⟩
  unfold conflicts
  split <;> simp <;> omega

theorem before_iff {a b : Edit} (ha : a.start ≤ a.stop) (hb : b.start ≤ b.stop) :
    Before a b ↔ a.stop ≤ b.start ∧ (a.stop = b.start → a.start < a.stop ∧ b.start < b.stop) := by
  unfold Before conflicts
  split <;> simp <;> omega

theorem Before.trans {a b c : Edit} (ha : a.start ≤ a.stop) (hb : b.start ≤ b.stop)
    (hc : c.start ≤ c.stop) (h1 : Before a b) (h2 : Before b c) : Before a c := by
  rw [before_iff ha hb] at h1
  rw [before_iff hb hc] at h2
  rw [before_iff ha hc]
  omega

theorem at'_eq {edits : List Edit} {i : Nat} (h : i < edits.length) : at' edits i = edits[i] := by
  simp [at', h]

theorem Ordered.get {edits : List Edit} (h : Ordered edits) {i j : Nat} (hij : i < j)
    (hj : j < edits.length) : Before (at' edits i) (at' edits j) := by
  rw [at'_eq hj, at'_eq (by omega)]
  exact List.pairwise_iff_getElem.mp h.pairwise i j (by omega) hj hij

theorem Ordered.valid_at {edits : List Edit} (h : Ordered edits) {i : Nat} (hi : i < edits.length) :
    (at' edits i).start ≤ (at' edits i).stop := by
  rw [at'_eq hi]; exact h.valid _ (List.getElem_mem hi)

theorem skipBefore_spec {edits : List Edit} (h : Ordered edits) (offset low : Nat)
    (hl : low ≤ edits.length) (hlow : ∀ i, i < low → (at' edits i).start < offset) :
    skipBefore edits offset low ≤ edits.length ∧
    (∀ i, i < skipBefore edits offset low → (at' edits i).start < offset) ∧
    (∀ i, skipBefore edits offset low ≤ i → i < edits.length → offset ≤ (at' edits i).start) := by
  fun_induction skipBefore edits offset low with
  | case1 low hc ih =>
    refine ih (by omega) (fun i hi => ?_)
    by_cases he : i = low
    · rw [he]; exact hc.2
    · exact hlow i (by omega)
  | case2 low hc =>
    refine ⟨hl, hlow, fun i hi hin => ?_⟩
    have h0 : offset ≤ (at' edits low).start := by
      have : low < edits.length := by omega
      simp only [this, true_and] at hc; omega
    by_cases he : i = low
    · rw [he]; exact h0
    · have h1 := (h.get (i := low) (j := i) (by omega) hin).1
      have h2 := h.valid_at (i := low) (by omega)
      omega

/-- 二分探索と、それに続く 1 文字ずつの走査で、`offset` より前に始まる編集の数が求まる。 -/
theorem firstEndingFrom_spec {edits : List Edit} (h : Ordered edits) (offset : Nat) :
    firstEndingFrom edits offset ≤ edits.length ∧
    (∀ i, i < firstEndingFrom edits offset → (at' edits i).start < offset) ∧
    (∀ i, firstEndingFrom edits offset ≤ i → i < edits.length → offset ≤ (at' edits i).start) := by
  have hs := lowerBound_full (n := edits.length) (p := fun i => (at' edits i).stop < offset) (by
    intro i j hij hj hp
    simp only [decide_eq_true_eq] at *
    by_cases he : i = j
    · rw [he]; exact hp
    · have h1 := (h.get (i := i) (j := j) (by omega) hj).1
      have h2 := h.valid_at hj
      omega)
  refine skipBefore_spec h offset _ hs.1 (fun i hi => ?_)
  have h1 := hs.2.1 i hi
  have h2 := h.valid_at (i := i) (by omega)
  simp only [decide_eq_true_eq] at h1
  omega

theorem conflictLoop_eq (edit : Edit) {edits : List Edit}
    (h : Ordered edits) : conflictLoop edit edits = edits.any (conflicts · edit) := by
  induction edits with
  | nil => rfl
  | cons x xs ih =>
    have hp := List.pairwise_cons.mp h.pairwise
    have ih := ih ⟨hp.2, fun e m => h.valid e (List.mem_cons_of_mem _ m)⟩
    unfold conflictLoop
    split
    · rename_i hgt
      symm
      rw [List.any_eq_false]
      intro y hy
      have hx := h.valid x (List.mem_cons_self ..)
      have : edit.stop < y.start := by
        rcases List.mem_cons.mp hy with rfl | hy
        · exact hgt
        · have := (hp.1 y hy).1; omega
      rw [conflicts_comm, (before_of this).2]; simp
    · rw [ih, List.any_cons]

/-- 近くの編集だけを調べる判定は、すべての編集との比較と同じ結果になる。 -/
theorem conflictsWithAny_eq {selected : List Edit} (h : Ordered selected) (edit : Edit) :
    conflictsWithAny selected edit = selected.any (conflicts · edit) := by
  unfold conflictsWithAny
  have hs := firstEndingFrom_spec h edit.start
  generalize firstEndingFrom selected edit.start = r at *
  rw [conflictLoop_eq edit ⟨h.pairwise.drop, fun e m => h.valid e (List.mem_of_mem_drop m)⟩]
  conv => rhs; rw [← List.take_append_drop (r - 1) selected, List.any_append]
  have : (selected.take (r - 1)).any (conflicts · edit) = false := by
    rw [List.any_eq_false]
    intro x hx
    obtain ⟨i, hi, rfl⟩ := List.mem_take_iff_getElem.mp hx
    have h1 := (h.get (i := i) (j := r - 1) (by omega) (by omega)).1
    have h2 := hs.2.1 (r - 1) (by omega)
    rw [at'_eq (by omega)] at h1
    rw [(before_of (b := edit) (by omega)).2]; simp
  rw [this, Bool.false_or]

theorem insert_ordered {selected : List Edit} (h : Ordered selected) {edit : Edit}
    (he : edit.start ≤ edit.stop) (hc : ∀ x ∈ selected, conflicts x edit = false) :
    Ordered (insert selected edit) := by
  unfold insert
  have hs := firstEndingFrom_spec h edit.start
  generalize firstEndingFrom selected edit.start = r at *
  have hleft : ∀ x ∈ selected.take r, Before x edit := by
    intro x hx
    have hm := List.mem_of_mem_take hx
    obtain ⟨i, hi, rfl⟩ := List.mem_take_iff_getElem.mp hx
    have h1 := hs.2.1 i (by omega)
    rw [at'_eq (by omega)] at h1
    rcases conflicts_false_iff.mp (hc _ hm) with h2 | h2
    · exact h2
    · have := h2.1; have := h.valid _ hm; omega
  have hright : ∀ x ∈ selected.drop r, Before edit x := by
    intro x hx
    have hm := List.mem_of_mem_drop hx
    obtain ⟨i, hi, rfl⟩ := List.mem_drop_iff_getElem.mp hx
    have h1 := hs.2.2 (r + i) (by omega) (by omega)
    rw [at'_eq (by omega)] at h1
    have hv := h.valid _ hm
    rcases conflicts_false_iff.mp (hc _ hm) with h2 | h2
    · rw [before_iff hv he] at h2; omega
    · exact h2
  constructor
  · rw [List.pairwise_append, List.pairwise_cons]
    refine ⟨h.pairwise.take, ⟨hright, h.pairwise.drop⟩, ?_⟩
    intro a ha b hb
    rcases List.mem_cons.mp hb with rfl | hb
    · exact hleft a ha
    · exact Before.trans (h.valid _ (List.mem_of_mem_take ha)) he
        (h.valid _ (List.mem_of_mem_drop hb)) (hleft a ha) (hright b hb)
  · intro x hx
    rcases List.mem_append.mp hx with hx | hx
    · exact h.valid _ (List.mem_of_mem_take hx)
    · rcases List.mem_cons.mp hx with rfl | hx
      · exact he
      · exact h.valid _ (List.mem_of_mem_drop hx)

theorem insert_perm (selected : List Edit) (edit : Edit) :
    (insert selected edit).Perm (edit :: selected) := by
  unfold insert
  refine List.perm_middle.trans ?_
  rw [List.take_append_drop]

/-! ### 候補の選択 -/

theorem foldl_insert {edits : List Edit} (hc : Ordered edits) :
    ∀ {selected : List Edit}, Ordered selected →
      (∀ e ∈ edits, ∀ x ∈ selected, conflicts x e = false) →
      Ordered (edits.foldl insert selected) ∧
        (edits.foldl insert selected).Perm (edits ++ selected) := by
  induction edits with
  | nil => intro s hs _; exact ⟨hs, .refl _⟩
  | cons e es ih =>
    intro s hs hn
    have hp := List.pairwise_cons.mp hc.pairwise
    have ho := insert_ordered hs (hc.valid e (List.mem_cons_self ..))
      (hn e (List.mem_cons_self ..))
    have := ih ⟨hp.2, fun x m => hc.valid x (List.mem_cons_of_mem _ m)⟩ ho (by
      intro x hx y hy
      rcases List.mem_cons.mp ((insert_perm s e).mem_iff.mp hy) with rfl | hy
      · exact (hp.1 x hx).2
      · exact hn x (List.mem_cons_of_mem _ hx) y hy)
    refine ⟨this.1, this.2.trans ?_⟩
    refine ((insert_perm s e).append_left es).trans ?_
    exact List.perm_middle

/-- 選択の途中で成り立つ条件。`chosen` は選んだ候補。 -/
structure Selection (seen : List (List Edit)) (state : List Edit × Nat)
    (chosen : List (List Edit)) : Prop where
  ordered : Ordered state.1
  sublist : chosen.Sublist seen
  perm : state.1.Perm chosen.flatten
  count : state.2 = chosen.length
  maximal : ∀ c ∈ seen, c ∈ chosen ∨ ∃ e ∈ c, ∃ x ∈ state.1, conflicts x e = true
  progress : seen ≠ [] → 0 < state.2

theorem step_selection {seen : List (List Edit)} {state : List Edit × Nat}
    {chosen : List (List Edit)} (h : Selection seen state chosen) {c : List Edit}
    (hc : Ordered c) : ∃ chosen', Selection (seen ++ [c]) (step state c) chosen' := by
  have heq : c.any (conflictsWithAny state.1) = c.any (fun e => state.1.any (conflicts · e)) := by
    rw [Bool.eq_iff_iff, List.any_eq_true, List.any_eq_true]
    exact ⟨fun ⟨e, m, he⟩ => ⟨e, m, by rwa [← conflictsWithAny_eq h.ordered e]⟩,
      fun ⟨e, m, he⟩ => ⟨e, m, by rwa [conflictsWithAny_eq h.ordered e]⟩⟩
  unfold step
  rw [heq]
  split
  · rename_i hany
    obtain ⟨e, he, hx⟩ := List.any_eq_true.mp hany
    obtain ⟨x, hx, hxe⟩ := List.any_eq_true.mp hx
    refine ⟨chosen, h.ordered, h.sublist.trans (List.sublist_append_left ..), h.perm, h.count, ?_, ?_⟩
    · intro d hd
      rcases List.mem_append.mp hd with hd | hd
      · exact h.maximal d hd
      · rw [List.mem_singleton.mp hd]; exact .inr ⟨e, he, x, hx, hxe⟩
    · intro _
      have : chosen.flatten ≠ [] := by
        intro h0; have := h.perm; rw [h0] at this; rw [this.eq_nil] at hx; cases hx
      rw [h.count]
      cases chosen with
      | nil => exact absurd rfl this
      | cons => simp
  · rename_i hany
    have hn : ∀ e ∈ c, ∀ x ∈ state.1, conflicts x e = false := by
      intro e he x hx
      cases hxe : conflicts x e with
      | false => rfl
      | true => exact absurd (List.any_eq_true.mpr ⟨e, he, List.any_eq_true.mpr ⟨x, hx, hxe⟩⟩) hany
    obtain ⟨h1, h2⟩ := foldl_insert hc h.ordered hn
    refine ⟨chosen ++ [c], h1, h.sublist.append (.refl _), ?_, by simp [h.count], ?_, by simp⟩
    · refine h2.trans (List.perm_append_comm.trans ?_)
      simpa using h.perm.append_right c
    · intro d hd
      rcases List.mem_append.mp hd with hd | hd
      · rcases h.maximal d hd with h3 | ⟨e, he, x, hx, hxe⟩
        · exact .inl (List.mem_append_left _ h3)
        · exact .inr ⟨e, he, x, h2.mem_iff.mpr (List.mem_append_right _ hx), hxe⟩
      · exact .inl (List.mem_append_right _ hd)

theorem greedy_selection (cs : List (List Edit)) (hc : ∀ c ∈ cs, Ordered c) :
    ∃ chosen, Selection cs (greedy cs) chosen := by
  unfold greedy
  suffices ∀ cs, (∀ c ∈ cs, Ordered c) → ∀ seen state chosen, Selection seen state chosen →
      ∃ chosen', Selection (seen ++ cs) (cs.foldl step state) chosen' by
    simpa using this cs hc [] ([], 0) []
      ⟨⟨.nil, by simp⟩, .refl _, .refl _, rfl, by simp, by simp⟩
  intro cs
  induction cs with
  | nil => intro _ seen state chosen h; exact ⟨chosen, by simpa using h⟩
  | cons c cs ih =>
    intro hc seen state chosen h
    obtain ⟨chosen', h'⟩ := step_selection h (hc c (List.mem_cons_self ..))
    simpa using ih (fun d m => hc d (List.mem_cons_of_mem _ m)) _ _ _ h'

theorem adjacent {edits : List Edit} (hv : ∀ e ∈ edits, e.start ≤ e.stop)
    (hs : edits.Pairwise (·.start ≤ ·.start))
    (hn : (edits.zip edits.tail).any (fun (a, b) => conflicts a b) = false) : Ordered edits := by
  refine ⟨?_, hv⟩
  induction edits with
  | nil => exact .nil
  | cons x xs ih =>
    have hp := List.pairwise_cons.mp hs
    cases xs with
    | nil => simp
    | cons y ys =>
      simp only [List.tail_cons, List.zip_cons_cons, List.any_cons, Bool.or_eq_false_iff] at hn
      have hx := hv x (by simp)
      have hy := hv y (by simp)
      have ih := ih (fun e m => hv e (List.mem_cons_of_mem _ m)) hp.2 (by simpa using hn.2)
      have hxy : Before x y := by
        rcases conflicts_false_iff.mp hn.1 with h | h
        · exact h
        · have := hp.1 y (by simp)
          rw [before_iff hy hx] at h
          rw [before_iff hx hy]; omega
      refine List.pairwise_cons.mpr ⟨fun z hz => ?_, ih⟩
      rcases List.mem_cons.mp hz with rfl | hz
      · exact hxy
      · exact Before.trans hx hy (hv z (by simp [hz])) hxy ((List.pairwise_cons.mp ih).1 z hz)

/-- 並べ替えて隣どうしだけを比べれば、どの 2 つも競合しないことがわかる。 -/
theorem sortEdits_spec {edits sorted : List Edit} (hv : ∀ e ∈ edits, e.start ≤ e.stop)
    (h : sortEdits edits = some sorted) : Ordered sorted ∧ sorted.Perm edits := by
  unfold sortEdits at h
  simp only [Option.ite_none_left_eq_some, Option.some.injEq, Bool.not_eq_true] at h
  obtain ⟨hn, rfl⟩ := h
  have hp := List.mergeSort_perm edits (fun a b => (compareEdits a b).isLE)
  refine ⟨adjacent (fun e m => hv e (hp.mem_iff.mp m)) ?_ hn, hp⟩
  have hsorted := List.pairwise_mergeSort (le := fun a b => (compareEdits a b).isLE)
    (fun a b c h1 h2 => Std.TransCmp.isLE_trans h1 h2)
    (fun a b => by
      rw [Std.OrientedCmp.eq_swap (cmp := compareEdits) (a := b)]
      cases compareEdits a b <;> rfl) edits
  refine hsorted.imp (fun {a b} h => ?_)
  simp only [compareEdits, compareLex, compareOn] at h
  by_cases hlt : b.start < a.start
  · rw [Nat.compare_eq_gt.mpr hlt] at h; cases h
  · omega

/-- 適用できる候補がある診断。 -/
def Applicable (allowsUnsafe : Bool) (d : Diagnostic) (edits : List Edit) : Prop :=
  ∃ safe, d.fix = some (safe, edits) ∧ (safe || allowsUnsafe) = true ∧ edits ≠ []

/-- すべての修正候補の範囲が正しい。各ルールが満たすべき条件。 -/
def ValidFixes (diagnostics : List Diagnostic) : Prop :=
  ∀ d ∈ diagnostics, ∀ safe edits, d.fix = some (safe, edits) → ∀ e ∈ edits, e.start ≤ e.stop

/-- `cs` は、適用できるすべての候補とその編集を並べたもの。 -/
def Collected (allowsUnsafe : Bool) (diagnostics : List Diagnostic)
    (cs : List (Diagnostic × List Edit)) : Prop :=
    (∀ c ∈ cs, Ordered c.2) ∧
    (∀ c ∈ cs, ∃ edits, c.1 ∈ diagnostics ∧ Applicable allowsUnsafe c.1 edits ∧ c.2.Perm edits) ∧
    (∀ d ∈ diagnostics, ∀ edits, Applicable allowsUnsafe d edits →
      ∃ c ∈ cs, c.1 = d ∧ c.2.Perm edits)

theorem candidates_spec {allowsUnsafe : Bool} {diagnostics : List Diagnostic}
    (hv : ValidFixes diagnostics) {cs : List (Diagnostic × List Edit)}
    (h : candidates diagnostics allowsUnsafe = some cs) :
    Collected allowsUnsafe diagnostics cs := by
  induction diagnostics generalizing cs with
  | nil => simp only [candidates, Option.some.injEq] at h; subst h; simp [Collected]
  | cons d ds ih =>
    have ih := fun cs h => ih (cs := cs) (fun d m => hv d (List.mem_cons_of_mem _ m)) h
    have skip : candidates ds allowsUnsafe = some cs → (∀ edits, ¬ Applicable allowsUnsafe d edits) →
        Collected allowsUnsafe (d :: ds) cs := fun h hn => by
      obtain ⟨h1, h2, h3⟩ := ih cs h
      refine ⟨h1, fun c m => ?_, fun d' m edits ha => ?_⟩
      · obtain ⟨edits, a, b⟩ := h2 c m
        exact ⟨edits, List.mem_cons_of_mem _ a, b⟩
      · rcases List.mem_cons.mp m with rfl | m
        · exact absurd ha (hn edits)
        · exact h3 d' m edits ha
    unfold candidates at h
    split at h
    · rename_i safe edits hf
      split at h
      · rename_i hs
        simp only [Option.bind_eq_bind, Option.bind_eq_some_iff, Option.some.injEq] at h
        obtain ⟨sorted, hsort, rest, hrest, rfl⟩ := h
        obtain ⟨ho, hp⟩ := sortEdits_spec (hv d (List.mem_cons_self ..) safe edits hf) hsort
        obtain ⟨h1, h2, h3⟩ := ih rest hrest
        cases sorted with
        | nil =>
          have : edits = [] := hp.symm.eq_nil
          subst this
          refine ⟨h1, fun c m => ?_, fun d' m edits' ha => ?_⟩
          · obtain ⟨edits, a, b⟩ := h2 c m
            exact ⟨edits, List.mem_cons_of_mem _ a, b⟩
          · rcases List.mem_cons.mp m with rfl | m
            · obtain ⟨_, a, _, b⟩ := ha
              rw [hf] at a; cases a; exact absurd rfl b
            · exact h3 d' m edits' ha
        | cons s ss =>
          have hne : edits ≠ [] := by intro h0; rw [h0] at hp; cases hp.eq_nil
          simp only [List.isEmpty_cons, Bool.false_eq_true, ite_false]
          refine ⟨?_, ?_, ?_⟩
          · intro c m
            rcases List.mem_cons.mp m with rfl | m
            · exact ho
            · exact h1 c m
          · intro c m
            rcases List.mem_cons.mp m with rfl | m
            · exact ⟨edits, List.mem_cons_self .., ⟨safe, hf, hs, hne⟩, hp⟩
            · obtain ⟨edits, a, b⟩ := h2 c m
              exact ⟨edits, List.mem_cons_of_mem _ a, b⟩
          · intro d' m edits' ha
            rcases List.mem_cons.mp m with rfl | m
            · obtain ⟨_, a, _, _⟩ := ha
              rw [hf] at a; cases a
              exact ⟨_, List.mem_cons_self .., rfl, hp⟩
            · obtain ⟨c, a, b⟩ := h3 d' m edits' ha
              exact ⟨c, List.mem_cons_of_mem _ a, b⟩
      · rename_i hs
        exact skip h (fun _ ⟨_, a, b, _⟩ => by rw [hf] at a; cases a; exact hs b)
    · rename_i hf
      exact skip h (fun _ ⟨_, a, _⟩ => by rw [hf] at a; cases a)

theorem select_spec {allowsUnsafe : Bool} {diagnostics : List Diagnostic}
    (hv : ValidFixes diagnostics) {edits : List Edit} {count : Nat}
    (h : select diagnostics allowsUnsafe = some (edits, count)) :
    Ordered edits ∧
    -- どの編集も、適用できる候補の一部。
    (∀ e ∈ edits, ∃ d ∈ diagnostics, ∃ es, Applicable allowsUnsafe d es ∧ e ∈ es) ∧
    -- 候補の一部だけを適用することも、競合しない候補を残すこともない。
    (∀ d ∈ diagnostics, ∀ es, Applicable allowsUnsafe d es →
      (∀ e ∈ es, e ∈ edits) ∨ ∃ e ∈ es, ∃ x ∈ edits, conflicts x e = true) ∧
    -- 適用できる候補があれば、少なくとも 1 つは選ぶ。
    (count = 0 ↔ ∀ d ∈ diagnostics, ∀ es, ¬ Applicable allowsUnsafe d es) := by
  simp only [select, Option.bind_eq_bind, Option.bind_eq_some_iff, Option.some.injEq] at h
  obtain ⟨cs, hcs, hg⟩ := h
  obtain ⟨h1, h2, h3⟩ := candidates_spec hv hcs
  generalize hsorted : cs.mergeSort _ = sorted at hg
  have hp : sorted.Perm cs := hsorted ▸ List.mergeSort_perm ..
  obtain ⟨chosen, hsel⟩ := greedy_selection (sorted.map (·.2)) (by
    intro c m
    obtain ⟨x, hx, rfl⟩ := List.mem_map.mp m
    exact h1 x (hp.mem_iff.mp hx))
  rw [hg] at hsel
  refine ⟨hsel.ordered, ?_, ?_, ?_⟩
  · intro e he
    obtain ⟨c, hc, hec⟩ := List.mem_flatten.mp (hsel.perm.mem_iff.mp he)
    obtain ⟨c, m, rfl⟩ := List.mem_map.mp (hsel.sublist.subset hc)
    obtain ⟨es, a, b, p⟩ := h2 c (hp.mem_iff.mp m)
    exact ⟨c.1, a, es, b, p.mem_iff.mp hec⟩
  · intro d hd es ha
    obtain ⟨c, hc, _, p⟩ := h3 d hd es ha
    rcases hsel.maximal c.2 (List.mem_map_of_mem (hp.mem_iff.mpr hc)) with h | ⟨e, he, r⟩
    · exact .inl fun e he =>
        hsel.perm.mem_iff.mpr (List.mem_flatten.mpr ⟨c.2, h, p.mem_iff.mpr he⟩)
    · exact .inr ⟨e, p.mem_iff.mp he, r⟩
  · constructor
    · intro h0 d hd es ha
      obtain ⟨c, hc, _⟩ := h3 d hd es ha
      have := hsel.progress (List.ne_nil_of_mem (List.mem_map_of_mem (hp.mem_iff.mpr hc)))
      simp only at this; omega
    · intro hn
      have : cs = [] := by
        cases cs with
        | nil => rfl
        | cons c cs =>
          obtain ⟨es, a, b, _⟩ := h2 c (List.mem_cons_self ..)
          exact absurd b (hn _ a _)
      subst this
      have : sorted = [] := hp.eq_nil
      subst this
      simp [greedy] at hg
      exact hg.2.symm

/-! ### 適用 -/

theorem applyLoop_eq (source : Array Nat) {edits : List Edit} (h : Ordered edits)
    (hr : ∀ e ∈ edits, e.stop ≤ source.size) :
    ∀ copied output, copied ≤ source.size → (∀ e ∈ edits, copied ≤ e.start) →
      applyLoop source copied output edits =
        output ++ (edits.foldr replace source.toList).drop copied ∧
      (edits.foldr replace source.toList).take copied = source.toList.take copied := by
  induction edits with
  | nil =>
    intro copied output hc _
    refine ⟨?_, rfl⟩
    simp only [applyLoop, List.foldr_nil, slice]
    rw [List.take_of_length_le (by simp)]
  | cons e es ih =>
    intro copied output hc hl
    have hp := List.pairwise_cons.mp h.pairwise
    have hv := h.valid e (List.mem_cons_self ..)
    have hs := hr e (List.mem_cons_self ..)
    have h0 := hl e (List.mem_cons_self ..)
    obtain ⟨h1, h2⟩ := ih ⟨hp.2, fun x m => h.valid x (List.mem_cons_of_mem _ m)⟩
      (fun x m => hr x (List.mem_cons_of_mem _ m)) e.stop
      (output ++ slice source copied e.start ++ e.text) hs (fun x m => (hp.1 x m).1)
    simp only [applyLoop, List.foldr_cons]
    rw [h1]
    generalize es.foldr replace source.toList = r at *
    have ht : r.take e.start = source.toList.take e.start := by
      have := congrArg (List.take e.start) h2
      simpa [List.take_take, Nat.min_eq_left hv] using this
    have hlen : (source.toList.take e.start).length = e.start := by simp; omega
    unfold replace
    rw [ht, List.append_assoc (source.toList.take e.start)]
    constructor
    · rw [List.drop_append_of_le_length (by omega)]
      simp [slice]
    · rw [List.take_append_of_le_length (by omega), List.take_take, Nat.min_eq_left h0]

/-- まとめて適用した結果は、後ろの編集から 1 つずつ適用した結果に等しい。後ろから適用すれば、
前の編集の位置はずれない。 -/
theorem apply_eq {source : List Nat} {edits : List Edit} (h : Ordered edits)
    (hr : ∀ e ∈ edits, e.stop ≤ source.length) : apply source edits = edits.foldr replace source := by
  have := (applyLoop_eq source.toArray h (by simpa using hr) 0 [] (Nat.zero_le _) (by simp)).1
  simpa [apply] using this

/-! ### 繰り返し -/

theorem loop_ok {allowsUnsafe : Bool} {diagnose : List Nat → Option (List Diagnostic)}
    {fuel : Nat} {seen : List (List Nat)} {output : List Nat} {count : Nat} {r : Fixed}
    (h : loop allowsUnsafe diagnose fuel seen output count = .ok r) :
    diagnose r.output = some r.remaining ∧
    ∃ edits, select r.remaining allowsUnsafe = some (edits, 0) := by
  induction fuel generalizing seen output count with
  | zero =>
    unfold loop at h
    split at h <;> try contradiction
    split at h <;> try contradiction
    split at h <;> try contradiction
    cases h
    rename_i hd _ edits n hs hn
    exact ⟨hd, edits, hn ▸ hs⟩
  | succ fuel ih =>
    unfold loop at h
    split at h <;> try contradiction
    split at h <;> try contradiction
    split at h
    · cases h
      rename_i hd _ edits n hs hn
      exact ⟨hd, edits, hn ▸ hs⟩
    · dsimp only at h
      split at h
      · contradiction
      · exact ih h

/-- 成功した結果は構文エラーを含まず、`remaining` はその診断で、適用できる候補は残っていない。
したがって、結果をもう一度修正しても何も変わらない。 -/
theorem fix_ok {source : List Nat} {allowsUnsafe : Bool}
    {diagnose : List Nat → Option (List Diagnostic)} {r : Fixed}
    (h : fix source allowsUnsafe diagnose = .ok r) (hv : ValidFixes r.remaining) :
    diagnose r.output = some r.remaining ∧
    (∀ d ∈ r.remaining, ∀ es, ¬ Applicable allowsUnsafe d es) ∧
    fix r.output allowsUnsafe diagnose = .ok ⟨r.output, 0, r.remaining⟩ := by
  obtain ⟨hd, edits, hs⟩ := loop_ok h
  refine ⟨hd, (select_spec hv hs).2.2.2.mp rfl, ?_⟩
  unfold fix loop
  simp [hd, hs]

end Shfex.Fix
