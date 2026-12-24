import Shfex.Fix
import Shfex.Scan

/-!
`core/suppression/suppression.mbt` の範囲と文字列の処理のモデルと証明。

- `merge_spec`: まとめた範囲は昇順で、互いに離れていて、元の範囲と同じ位置を覆う。
- `inRegion_iff`: `core/format/printer.mbt` の `is_in_raw_region` の二分探索は、いずれかの範囲に
  含まれることと同じ。
- `covers_result`、`run_used`: 診断を抑制するのは、範囲と対象が合うコメントがあるとき、かつ
  そのときに限る。使用済みとして記録される対象は、実際に診断を抑制したものと一致する。
- `targetSpan_spec`、`removal_spec`、`removals_ordered`: 不要なコメントを取り除く修正は、
  コメントと前後の空白だけを削除し、開始と終了のコメントの修正は互いに競合しない。
-/

namespace Shfex.Suppression

abbrev Region := Nat × Nat

/-! ### 範囲をまとめる -/

def regionLe (a b : Region) : Bool := a.1 < b.1 || (a.1 == b.1 && a.2 ≤ b.2)

/-- `merged` は末尾を先頭にして持つ。 -/
def mergeLoop : List Region → List Region → List Region
  | merged, [] => merged.reverse
  | [], r :: rs => mergeLoop [r] rs
  | (s, e) :: merged, r :: rs =>
    if r.1 ≤ e then mergeLoop ((s, if r.2 > e then r.2 else e) :: merged) rs
    else mergeLoop (r :: (s, e) :: merged) rs

def merge (regions : List Region) : List Region := mergeLoop [] (regions.mergeSort regionLe)

def Covers (regions : List Region) (x : Nat) : Prop := ∃ r ∈ regions, r.1 ≤ x ∧ x < r.2

/-- 昇順で、互いに離れている。 -/
structure Separated (regions : List Region) : Prop where
  pairwise : regions.Pairwise (·.2 < ·.1)
  valid : ∀ r ∈ regions, r.1 ≤ r.2

/-- 最後の範囲だけに注目した `mergeLoop`。 -/
def absorb (c : Region) : List Region → List Region
  | [] => [c]
  | r :: rs => if r.1 ≤ c.2 then absorb (c.1, if r.2 > c.2 then r.2 else c.2) rs else c :: absorb r rs

theorem mergeLoop_eq (rs : List Region) (c : Region) (merged : List Region) :
    mergeLoop (c :: merged) rs = merged.reverse ++ absorb c rs := by
  induction rs generalizing c merged with
  | nil => simp [mergeLoop, absorb]
  | cons r rs ih =>
    obtain ⟨s, e⟩ := c
    simp only [mergeLoop, absorb]
    split <;> rw [ih] <;> simp

theorem absorb_spec (rs : List Region) (c : Region) (hc : c.1 ≤ c.2)
    (hv : ∀ r ∈ rs, r.1 ≤ r.2) (hs : (c :: rs).Pairwise (·.1 ≤ ·.1)) :
    Separated (absorb c rs) ∧ (∀ r ∈ absorb c rs, c.1 ≤ r.1) ∧
    (∀ x, Covers (absorb c rs) x ↔ Covers (c :: rs) x) ∧
    (∀ r ∈ absorb c rs, (∃ a ∈ c :: rs, a.1 = r.1) ∧ (∃ a ∈ c :: rs, a.2 = r.2)) := by
  induction rs generalizing c with
  | nil => exact ⟨⟨by simp [absorb], by simpa [absorb] using hc⟩, by simp [absorb], by simp [absorb],
      by simp [absorb]⟩
  | cons r rs ih =>
    obtain ⟨h1, h2⟩ := List.pairwise_cons.mp hs
    obtain ⟨h3, h4⟩ := List.pairwise_cons.mp h2
    have hr := hv r (List.mem_cons_self ..)
    have hcr := h1 r (List.mem_cons_self ..)
    have hv := fun x m => hv x (List.mem_cons_of_mem _ m)
    unfold absorb
    split
    · rename_i hle
      generalize hm : (if r.2 > c.2 then r.2 else c.2) = m
      have hm' : (m = r.2 ∨ m = c.2) ∧ r.2 ≤ m ∧ c.2 ≤ m := by subst hm; split <;> omega
      obtain ⟨a, b, d, e⟩ := ih (c.1, m) (by simp only; omega) hv
        (List.pairwise_cons.mpr ⟨fun x hx => h1 x (List.mem_cons_of_mem _ hx), h4⟩)
      refine ⟨a, b, fun x => (d x).trans ?_, fun x hx => ?_⟩
      · simp only [Covers, List.mem_cons, exists_eq_or_imp]
        constructor
        · rintro (h | h)
          · by_cases hx : x < c.2
            · exact .inl (by omega)
            · exact .inr (.inl (by omega))
          · exact .inr (.inr h)
        · rintro (h | h | h)
          · exact .inl (by omega)
          · exact .inl (by omega)
          · exact .inr h
      · obtain ⟨⟨a1, m1, e1⟩, ⟨a2, m2, e2⟩⟩ := e x hx
        constructor
        · rcases List.mem_cons.mp m1 with rfl | m1
          · exact ⟨c, by simp, e1⟩
          · exact ⟨a1, by simp [m1], e1⟩
        · rcases List.mem_cons.mp m2 with rfl | m2
          · rcases hm'.1 with h | h
            · exact ⟨r, by simp, by rw [← e2]; exact h.symm⟩
            · exact ⟨c, by simp, by rw [← e2]; exact h.symm⟩
          · exact ⟨a2, by simp [m2], e2⟩
    · rename_i hgt
      obtain ⟨a, b, d, e⟩ := ih r hr hv h2
      refine ⟨⟨List.pairwise_cons.mpr ⟨fun x hx => ?_, a.pairwise⟩, ?_⟩, ?_, ?_, ?_⟩
      · have := b x hx; omega
      · intro x hx
        rcases List.mem_cons.mp hx with rfl | hx
        · exact hc
        · exact a.valid x hx
      · intro x hx
        rcases List.mem_cons.mp hx with rfl | hx
        · exact Nat.le_refl _
        · have := b x hx; omega
      · intro x
        have := d x
        simp only [Covers, List.mem_cons, exists_eq_or_imp] at *
        rw [this]
      · intro x hx
        rcases List.mem_cons.mp hx with rfl | hx
        · exact ⟨⟨x, by simp, rfl⟩, ⟨x, by simp, rfl⟩⟩
        · obtain ⟨⟨a1, m1, e1⟩, ⟨a2, m2, e2⟩⟩ := e x hx
          exact ⟨⟨a1, List.mem_cons_of_mem _ m1, e1⟩, ⟨a2, List.mem_cons_of_mem _ m2, e2⟩⟩

theorem merge_spec (regions : List Region) (hv : ∀ r ∈ regions, r.1 ≤ r.2) :
    Separated (merge regions) ∧
    (∀ x, Covers (merge regions) x ↔ Covers regions x) ∧
    -- 両端は、元のいずれかの範囲の端。行の先頭から始まり、行の終わりで終わる性質も保たれる。
    (∀ r ∈ merge regions, (∃ a ∈ regions, a.1 = r.1) ∧ (∃ a ∈ regions, a.2 = r.2)) := by
  have hp := List.mergeSort_perm regions regionLe
  have hs := List.pairwise_mergeSort (le := regionLe)
    (by intro a b c; simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq,
          beq_iff_eq]; omega)
    (by intro a b; simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq,
          beq_iff_eq]; omega) regions
  unfold merge
  generalize regions.mergeSort regionLe = sorted at *
  have hmem : ∀ x, x ∈ sorted ↔ x ∈ regions := fun x => hp.mem_iff
  have hcov : ∀ x, Covers sorted x ↔ Covers regions x := fun x => by simp only [Covers, hmem]
  cases sorted with
  | nil =>
    obtain rfl := hp.symm.eq_nil
    exact ⟨⟨by simp [mergeLoop], by simp [mergeLoop]⟩, by simp [mergeLoop], by simp [mergeLoop]⟩
  | cons c rs =>
    have hv := fun r m => hv r ((hmem r).mp m)
    obtain ⟨a, _, d, e⟩ := absorb_spec rs c (hv c (by simp)) (fun r m => hv r (by simp [m]))
      (hs.imp (fun {a b} h => by
        simp only [regionLe, Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at h
        omega))
    simp only [mergeLoop, mergeLoop_eq, List.reverse_nil, List.nil_append]
    refine ⟨a, fun x => (d x).trans (hcov x), fun r m => ?_⟩
    simpa only [hmem] using e r m

/-! ### 範囲の検索 -/

def regionAt (regions : List Region) (i : Nat) : Region := regions.getD i (0, 0)

/-- `core/format/printer.mbt` の `first_region`。 -/
def firstRegion (regions : List Region) (offset : Nat) : Nat :=
  lowerBound (fun i => (regionAt regions i).2 ≤ offset) 0 regions.length

/-- `is_in_raw_region` -/
def inRegion (regions : List Region) (offset : Nat) : Bool :=
  match regions[firstRegion regions offset]? with
  | some (start, _) => start ≤ offset
  | none => false

theorem Separated.get {regions : List Region} (h : Separated regions) {i j : Nat} (hij : i < j)
    (hj : j < regions.length) : (regionAt regions i).2 < (regionAt regions j).1 := by
  simp only [regionAt, List.getD_eq_getElem?_getD, List.getElem?_eq_getElem hj,
    List.getElem?_eq_getElem (Nat.lt_trans hij hj), Option.getD_some]
  exact List.pairwise_iff_getElem.mp h.pairwise i j (by omega) hj hij

theorem Separated.valid_at {regions : List Region} (h : Separated regions) {i : Nat}
    (hi : i < regions.length) : (regionAt regions i).1 ≤ (regionAt regions i).2 := by
  simp only [regionAt, List.getD_eq_getElem?_getD, List.getElem?_eq_getElem hi, Option.getD_some]
  exact h.valid _ (List.getElem_mem hi)

theorem firstRegion_spec {regions : List Region} (h : Separated regions) (offset : Nat) :
    firstRegion regions offset ≤ regions.length ∧
    (∀ i, i < firstRegion regions offset → (regionAt regions i).2 ≤ offset) ∧
    (∀ i, firstRegion regions offset ≤ i → i < regions.length → offset < (regionAt regions i).2) := by
  have := lowerBound_full (n := regions.length) (p := fun i => (regionAt regions i).2 ≤ offset) (by
    intro i j hij hj hp
    simp only [decide_eq_true_eq] at *
    by_cases he : i = j
    · rw [he]; exact hp
    · have := h.get (i := i) (j := j) (by omega) hj
      have := h.valid_at hj
      omega)
  unfold firstRegion
  simpa only [decide_eq_true_eq, decide_eq_false_iff_not, Nat.not_le] using this

theorem inRegion_iff {regions : List Region} (h : Separated regions) (offset : Nat) :
    inRegion regions offset = true ↔ Covers regions offset := by
  obtain ⟨h1, h2, h3⟩ := firstRegion_spec h offset
  unfold inRegion
  generalize firstRegion regions offset = r at *
  by_cases hr : r < regions.length
  · have ha : regionAt regions r = regions[r] := by simp [regionAt, hr]
    have h3r := h3 r (Nat.le_refl _) hr
    rw [List.getElem?_eq_getElem hr]
    simp only [decide_eq_true_eq]
    rw [ha] at h3r
    constructor
    · intro hle; exact ⟨regions[r], List.getElem_mem hr, hle, h3r⟩
    · rintro ⟨x, hx, hx1, hx2⟩
      obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hx
      have hai : regionAt regions i = regions[i] := by simp [regionAt, hi]
      by_cases hir : i < r
      · have := h2 i hir; rw [hai] at this; omega
      · by_cases he : i = r
        · subst he; exact hx1
        · have := h.get (i := r) (j := i) (by omega) hi
          have := h.valid_at hr
          rw [ha, hai] at *; omega
  · rw [List.getElem?_eq_none (by omega)]
    simp only [Bool.false_eq_true, false_iff]
    rintro ⟨x, hx, hx1, hx2⟩
    obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hx
    have := h2 i (by omega)
    simp [regionAt, hi] at this; omega

/-! ### 抑制の判定 -/

/-- ルールの ID と `lint`、`format` は番号で表す。 -/
structure Directive where
  targets : List Nat
  ranges : List Region
  used : List Nat

/-- `lint` を表す番号。 -/
def lint : Nat := 0
/-- `format` を表す番号。 -/
def format : Nat := 1

/-- `covers` の内側のループ。 -/
def mark (code : Nat) : List Nat → List Nat × Bool → List Nat × Bool
  | [], state => state
  | t :: ts, (used, covered) =>
    if t = code ∨ t = lint then mark code ts (if used.contains t then used else used ++ [t], true)
    else mark code ts (used, covered)

def Directive.cover (d : Directive) (code offset : Nat) : Directive × Bool :=
  if d.ranges.any (fun r => r.1 ≤ offset && offset < r.2) then
    let (used, covered) := mark code d.targets (d.used, false)
    ({ d with used }, covered)
  else (d, false)

def covers (directives : List Directive) (code offset : Nat) : List Directive × Bool :=
  (directives.map (·.cover code offset |>.1), directives.any (·.cover code offset |>.2))

/-- `unused` が不要とみなす対象。 -/
def unused (isEnabled : Nat → Bool) (d : Directive) : List Nat :=
  d.targets.filter fun t => !d.used.contains t && t != format && (t == lint || isEnabled t)

/-- 対象 `t` が、`offset` から始まる `code` の診断を抑制する。 -/
def Matches (d : Directive) (t code offset : Nat) : Prop :=
  Covers d.ranges offset ∧ t ∈ d.targets ∧ (t = code ∨ t = lint)

theorem mark_spec (code : Nat) (ts used : List Nat) (covered : Bool) :
    ((mark code ts (used, covered)).2 = true ↔
      covered = true ∨ ∃ t ∈ ts, t = code ∨ t = lint) ∧
    ∀ x, x ∈ (mark code ts (used, covered)).1 ↔ x ∈ used ∨ (x ∈ ts ∧ (x = code ∨ x = lint)) := by
  induction ts generalizing used covered with
  | nil => simp [mark]
  | cons t ts ih =>
    unfold mark
    split
    · rename_i h
      obtain ⟨h1, h2⟩ := ih (if used.contains t then used else used ++ [t]) true
      refine ⟨by rw [h1]; simp [h], fun x => (h2 x).trans ?_⟩
      have : (x ∈ if used.contains t = true then used else used ++ [t]) ↔ x ∈ used ∨ x = t := by
        split
        · rename_i hc
          constructor
          · exact .inl
          · rintro (h | rfl)
            · exact h
            · simpa using hc
        · simp
      rw [this, List.mem_cons]
      constructor
      · rintro ((h' | rfl) | h')
        · exact .inl h'
        · exact .inr ⟨.inl rfl, h⟩
        · exact .inr ⟨.inr h'.1, h'.2⟩
      · rintro (h' | ⟨rfl | h', h''⟩)
        · exact .inl (.inl h')
        · exact .inl (.inr rfl)
        · exact .inr ⟨h', h''⟩
    · rename_i h
      obtain ⟨h1, h2⟩ := ih used covered
      refine ⟨by rw [h1]; simp [h], fun x => (h2 x).trans ?_⟩
      rw [List.mem_cons]
      constructor
      · rintro (h' | h')
        · exact .inl h'
        · exact .inr ⟨.inr h'.1, h'.2⟩
      · rintro (h' | ⟨rfl | h', h''⟩)
        · exact .inl h'
        · exact absurd h'' h
        · exact .inr ⟨h', h''⟩

theorem cover_spec (d : Directive) (code offset : Nat) :
    ((d.cover code offset).2 = true ↔ ∃ t, Matches d t code offset) ∧
    (d.cover code offset).1.targets = d.targets ∧
    (d.cover code offset).1.ranges = d.ranges ∧
    ∀ x, x ∈ (d.cover code offset).1.used ↔ x ∈ d.used ∨ Matches d x code offset := by
  have hr : d.ranges.any (fun r => r.1 ≤ offset && offset < r.2) = true ↔ Covers d.ranges offset := by
    simp [Covers, List.any_eq_true]
  unfold Directive.cover Matches
  rw [← hr]
  split
  · rename_i h
    obtain ⟨h1, h2⟩ := mark_spec code d.targets d.used false
    refine ⟨h1.trans ?_, rfl, rfl, fun x => (h2 x).trans ?_⟩ <;> simp [h]
  · rename_i h
    refine ⟨?_, rfl, rfl, fun x => ?_⟩
    · simp only [Bool.false_eq_true, false_iff]
      rintro ⟨t, a, _⟩; exact h a
    · constructor
      · exact .inl
      · rintro (h' | ⟨a, _⟩)
        · exact h'
        · exact absurd a h

/-- 診断を抑制するのは、範囲と対象が合うコメントがあるとき、かつそのときに限る。 -/
theorem covers_result (directives : List Directive) (code offset : Nat) :
    (covers directives code offset).2 = true ↔ ∃ d ∈ directives, ∃ t, Matches d t code offset := by
  simp only [covers, List.any_eq_true, (cover_spec _ _ _).1]

/-- 報告された診断（コードと位置）を順に調べた後のコメント。 -/
def run (d : Directive) (calls : List (Nat × Nat)) : Directive :=
  calls.foldl (fun d call => (d.cover call.1 call.2).1) d

theorem run_used (d : Directive) (calls : List (Nat × Nat)) (x : Nat) :
    x ∈ (run d calls).used ↔ x ∈ d.used ∨ ∃ call ∈ calls, Matches d x call.1 call.2 := by
  induction calls generalizing d with
  | nil => simp [run]
  | cons call calls ih =>
    obtain ⟨_, h1, h2, h3⟩ := cover_spec d call.1 call.2
    have : run d (call :: calls) = run (d.cover call.1 call.2).1 calls := rfl
    rw [this, ih, h3]
    simp only [Matches, h1, h2, List.mem_cons, exists_eq_or_imp, or_assoc]

theorem run_targets (d : Directive) (calls : List (Nat × Nat)) :
    (run d calls).targets = d.targets := by
  induction calls generalizing d with
  | nil => rfl
  | cons call calls ih => exact (ih _).trans (cover_spec d call.1 call.2).2.1

/-- 不要と報告するのは、有効なルールと `lint` のうち、どの診断も抑制しなかった対象だけ。 -/
theorem unused_spec (isEnabled : Nat → Bool) (d : Directive) (h : d.used = [])
    (calls : List (Nat × Nat)) (t : Nat) :
    t ∈ unused isEnabled (run d calls) ↔
      t ∈ d.targets ∧ t ≠ format ∧ (t = lint ∨ isEnabled t = true) ∧
      ∀ call ∈ calls, ¬ Matches d t call.1 call.2 := by
  have hu := run_used d calls t
  rw [h] at hu
  simp only [List.not_mem_nil, false_or] at hu
  have hn : (run d calls).used.contains t = false ↔ ∀ call ∈ calls, ¬ Matches d t call.1 call.2 := by
    rw [← Bool.not_eq_true, List.contains_iff_mem, hu]; simp
  simp only [unused, List.mem_filter, run_targets, Bool.and_eq_true, Bool.not_eq_true', hn,
    bne_iff_ne, Bool.or_eq_true, beq_iff_eq]
  constructor
  · rintro ⟨a, ⟨b, c⟩, d⟩; exact ⟨a, c, d, b⟩
  · rintro ⟨a, c, d, b⟩; exact ⟨a, ⟨b, c⟩, d⟩

/-! ### コメントの範囲 -/

def isBlank (c : Nat) : Bool := c == 32 || c == 9

/-- `target_span`。`name` は `shfex-ignore` の位置。結果はコメントの中での位置。 -/
def targetSpan (text : Array Nat) (name : Nat) : Nat × Nat :=
  let c := fun i => text.getD i 0
  let start := scanUp (fun i => !(isBlank (c i) || c i == 58)) text.size name
  let stop := scanUp (fun i => c i != 58) text.size start
  let start := scanUp (fun i => isBlank (c i)) stop start
  (start, scanDown (fun i => isBlank (c i)) start stop)

theorem targetSpan_spec (text : Array Nat) (name : Nat) (h : name ≤ text.size) :
    let (start, stop) := targetSpan text name
    name ≤ start ∧ start ≤ stop ∧ stop ≤ text.size ∧
    -- `:` を含まない。
    (∀ i, start ≤ i → i < stop → text.getD i 0 ≠ 58) ∧
    -- 両端は空白ではない。
    (start < stop → isBlank (text.getD start 0) = false ∧ isBlank (text.getD (stop - 1) 0) = false) := by
  unfold targetSpan
  dsimp only
  have h1 := scanUp_spec (fun i => !(isBlank (text.getD i 0) || text.getD i 0 == 58)) _ _ h
  generalize scanUp (fun i => !(isBlank (text.getD i 0) || text.getD i 0 == 58)) _ _ = a at *
  have h2 := scanUp_spec (fun i => text.getD i 0 != 58) _ _ h1.2.1
  generalize scanUp (fun i => text.getD i 0 != 58) _ _ = b at *
  have h3 := scanUp_spec (fun i => isBlank (text.getD i 0)) _ _ h2.1
  generalize scanUp (fun i => isBlank (text.getD i 0)) _ _ = c at *
  have h4 := scanDown_spec (fun i => isBlank (text.getD i 0)) _ _ h3.2.1
  generalize scanDown (fun i => isBlank (text.getD i 0)) _ _ = d at *
  refine ⟨by omega, by omega, by omega, fun i hi hid => ?_, fun hlt => ⟨?_, h4.2.2.2 hlt⟩⟩
  · simpa using h2.2.2.1 i (by omega) (by omega)
  · exact h3.2.2.2 (by omega)

/-- `next_line` -/
def nextLine (source : Array Nat) (offset : Nat) : Nat :=
  scanUp (fun i => source.getD i 0 != 10) source.size offset + 1

/-- `removal`。`blank` は、コメントの直前にある `Blank` のトークンの開始位置。 -/
def removal (source : Array Nat) (blank stop : Nat) (standalone : Bool) : Nat × Nat :=
  let e := if standalone then
      let next := nextLine source stop
      if next > source.size then source.size else next
    else stop
  (blank, e)

/-- コメントとその前の `Blank` のほかに削除するのは、単独行のコメントに続く、最初の LF までの
文字だけ。 -/
theorem removal_spec (source : Array Nat) (blank stop : Nat) (standalone : Bool)
    (h : stop ≤ source.size) :
    let (s, e) := removal source blank stop standalone
    s = blank ∧ stop ≤ e ∧ e ≤ source.size ∧
    (∀ i, stop ≤ i → i + 1 < e → source.getD i 0 ≠ 10) ∧
    (standalone = false → e = stop) := by
  unfold removal nextLine
  dsimp only
  have h4 := scanUp_spec (fun i => source.getD i 0 != 10) source.size stop h
  generalize scanUp (fun i => source.getD i 0 != 10) source.size stop = e at *
  refine ⟨rfl, ?_, ?_, fun i hi hie => ?_, ?_⟩
  · split
    · split <;> omega
    · omega
  · split
    · split <;> omega
    · omega
  · have : i < e := by split at hie <;> (try split at hie) <;> omega
    simpa using h4.2.2.1 i hi this
  · intro h; simp [h]

/-- 単独行の開始コメントと終了コメントを取り除く 2 つの編集は、競合しない。`k` は、2 つの
コメントの間の改行。 -/
theorem removals_ordered (source : Array Nat) {b1 e1 b2 e2 k : Nat}
    (h1 : b1 < e1) (h2 : b2 < e2) (h3 : e2 ≤ source.size)
    (hk : e1 ≤ k) (hk2 : k < b2) (hlf : source.getD k 0 = 10) :
    let a := removal source b1 e1 true
    let b := removal source b2 e2 true
    Fix.Ordered [⟨a.1, a.2, []⟩, ⟨b.1, b.2, []⟩] := by
  have ha := removal_spec source b1 e1 true (by omega)
  have hb := removal_spec source b2 e2 true h3
  dsimp only at *
  generalize removal source b1 e1 true = a at *
  generalize removal source b2 e2 true = b at *
  have h5 : a.2 ≤ k + 1 := by
    by_cases h : a.2 ≤ k + 1
    · exact h
    · exact absurd hlf (ha.2.2.2.1 k hk (by omega))
  refine ⟨by simp [Fix.before_iff (a := ⟨a.1, a.2, []⟩) (b := ⟨b.1, b.2, []⟩)
    (by simp only; omega) (by simp only; omega)]; omega, ?_⟩
  intro e he
  simp only [List.mem_cons, List.not_mem_nil, or_false] at he
  rcases he with rfl | rfl <;> simp only <;> omega

end Shfex.Suppression
