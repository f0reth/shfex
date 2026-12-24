/-!
`core/config` の設定の優先順位と継承のモデルと証明。

値はどの項目も「ある」か「ない」かだけで扱うため、1 つの項目を `Option α` で表す。

- `resolve_precedence`: 値は、CLI、後に書かれた `overrides`、設定ファイル、EditorConfig、
  エディターの既定値の順で最初に見つかったものになる。
- `editor_precedence`: EditorConfig では、対象に近いファイルの、後に書かれたセクションが優先する。
- `load_spec`: `extends` をたどる処理は循環していても停止する。エラーも不足もなければ、継承に
  循環はなく、値は自身、後に書かれた継承元の順で最初に見つかったものになる。

実装は、解決済みの設定を再利用する。モデルはこれを省略し、継承されるたびに計算する。
-/

namespace Shfex.Config

variable {α : Type}

-- 停止性の証明でだけ使う仮定を、linter は未使用とみなす。
set_option linter.unusedVariables false

/-- `first`。`Values::or` と `Config::or` は、これを各項目に適用する。 -/
def first (value fallback : Option α) : Option α :=
  match value with
  | none => fallback
  | some _ => value

theorem first_eq (a b : Option α) : first a b = a.or b := by cases a <;> rfl

/-- 優先する順に並べた値のうち、最初に見つかるもの。 -/
def pick (values : List (Option α)) : Option α := values.findSome? id

theorem pick_cons (a : Option α) (as : List (Option α)) : pick (a :: as) = a.or (pick as) := by
  cases a <;> simp [pick]

theorem pick_append (as bs : List (Option α)) : pick (as ++ bs) = (pick as).or (pick bs) := by
  simp [pick, List.findSome?_append]

/-- 順に上書きするループの結果。 -/
theorem overwrite (values : List (Option α)) (base : Option α) :
    values.foldl (fun value entry => first entry value) base = pick (values.reverse ++ [base]) := by
  induction values generalizing base with
  | nil => simp [pick]
  | cons v vs ih =>
    rw [List.foldl_cons, ih, first_eq]
    simp only [List.reverse_cons, pick_append, pick_cons, Option.or_assoc]
    simp [pick]

/-- `resolve` での 1 つの項目の値。`entries` は対象に一致する `overrides`。 -/
def resolve (cli : Option α) (entries : List (Option α)) (config editor default : Option α) :
    Option α :=
  first (first (first cli (entries.foldl (fun value entry => first entry value) config)) editor) default

theorem resolve_precedence (cli : Option α) (entries : List (Option α))
    (config editor default : Option α) :
    resolve cli entries config editor default =
      pick (cli :: entries.reverse ++ [config, editor, default]) := by
  unfold resolve
  rw [overwrite]
  simp only [first_eq, List.cons_append, pick_cons, pick_append, Option.or_assoc]
  simp [pick]

/-! ### EditorConfig -/

/-- `load_editor_configs`。`is_root` のファイルまでを使う。 -/
def untilRoot (isRoot : β → Bool) : List β → List β
  | [] => []
  | c :: cs => if isRoot c then [c] else c :: untilRoot isRoot cs

/-- `editor_values` での 1 つの項目。`configs` は、対象に近い順のファイルごとの、一致する
セクションの値。 -/
def editorValue (configs : List (List (Option α))) : Option α :=
  configs.reverse.foldl
    (fun value sections => sections.foldl (fun value entry => first entry value) value) none

theorem editor_precedence (configs : List (List (Option α))) :
    editorValue configs = pick (configs.flatMap List.reverse) := by
  have h : ∀ (cs : List (List (Option α))) (base : Option α),
      cs.foldl (fun value sections => sections.foldl (fun value entry => first entry value) value) base
        = (pick (cs.reverse.flatMap List.reverse)).or base := by
    intro cs
    induction cs with
    | nil => intro base; simp [pick]
    | cons c cs ih =>
      intro base
      rw [List.foldl_cons, ih, overwrite]
      simp [pick, Option.or_assoc]
  rw [editorValue, h]; simp

/-! ### 継承 -/

/-- 読み込んだファイル。 -/
inductive File (α : Type) where
  | absent
  | invalid
  /-- 自身の値と、`extends` に書かれたパス。 -/
  | valid (value : Option α) (parents : List Nat)

/-- 報告するエラーか、不足しているファイル。 -/
inductive Issue where
  | missing (path : Nat)
  | failed (path : Nat)
  | cycle (path : Nat)

abbrev Files (α : Type) := List (Nat × File α)

/-- まだたどっていないファイルの数。 -/
def remaining (files : Files α) (chain : List Nat) : Nat :=
  (files.filter fun f => !chain.contains f.1).length

theorem remaining_lt {files : Files α} {chain : List Nat} {path : Nat} {file : File α}
    (hc : path ∉ chain) (h : files.lookup path = some file) :
    remaining files (path :: chain) < remaining files chain := by
  unfold remaining
  induction files with
  | nil => cases h
  | cons f fs ih =>
    have hle : ∀ l : Files α, (l.filter fun f => !(path :: chain).contains f.1).length ≤
        (l.filter fun f => !chain.contains f.1).length := by
      intro l
      induction l with
      | nil => exact Nat.le_refl _
      | cons x xs ih =>
        simp only [List.filter_cons, List.contains_cons, Bool.not_or]
        by_cases h1 : chain.contains x.1 <;> by_cases h2 : x.1 == path <;>
          simp only [h1, h2, Bool.not_true, Bool.not_false, Bool.and_true, Bool.and_false,
            Bool.false_eq_true, ite_true, ite_false,
            List.length_cons] <;> simp only [List.contains_cons, Bool.not_or] at ih <;> omega
    obtain ⟨k, v⟩ := f
    rw [List.lookup_cons] at h
    by_cases hk : path == k
    · have hk := beq_iff_eq.mp hk
      subst hk
      have h1 : (!chain.contains path) = true := by simpa using hc
      have h2 : (!(path :: chain).contains path) = false := by simp
      rw [List.filter_cons_of_neg (by simp), List.filter_cons_of_pos (a := (path, v)) (p := fun f => !chain.contains f.1) h1]
      exact Nat.lt_succ_of_le (hle fs)
    · simp only [hk] at h
      have ih := ih h
      by_cases h1 : chain.contains k
      · rw [List.filter_cons_of_neg (by simp at h1 ⊢; exact fun _ => h1),
          List.filter_cons_of_neg (by simpa using h1)]
        exact ih
      · have hk' : ¬ k = path := fun h => hk (by simp [h])
        rw [List.filter_cons_of_pos (by simp at h1 ⊢; exact ⟨hk', h1⟩),
          List.filter_cons_of_pos (by simpa using h1)]
        exact Nat.succ_lt_succ ih

mutual
/-- `Loader::load`。`errors` と `missing` は、元のコードと違って戻り値で返す。 -/
def load (files : Files α) (path : Nat) (chain : List Nat) : Option α × List Issue :=
  if hc : path ∈ chain then (none, [.cycle path])
  else match h : files.lookup path with
    | none => (none, [.missing path])
    | some .absent => (none, [.failed path])
    | some .invalid => (none, [.failed path])
    | some (.valid value parents) =>
      let (base, issues) := loadAll files parents (path :: chain) none
      (first value base, issues)
termination_by (remaining files chain, 0)
decreasing_by exact Prod.Lex.left _ _ (remaining_lt hc h)

/-- 継承元のループ。`base` は、それまでの継承元の値。 -/
def loadAll (files : Files α) (parents : List Nat) (chain : List Nat) (base : Option α) :
    Option α × List Issue :=
  match parents with
  | [] => (base, [])
  | p :: ps =>
    let (value, issues) := load files p chain
    let (result, rest) := loadAll files ps chain (first value base)
    (result, issues ++ rest)
termination_by (remaining files chain, parents.length + 1)
decreasing_by
  · exact Prod.Lex.right _ (by omega)
  · exact Prod.Lex.right _ (by simp)
end

mutual
/-- `path` の値が、優先する順に `values` になる。導出は有限なので、継承に循環がないことも表す。 -/
inductive Order (files : Files α) : Nat → List (Option α) → Prop
  | file {path value parents values} : files.lookup path = some (.valid value parents) →
      Orders files parents values → Order files path (value :: values)

/-- 継承元の並び。後に書かれたものが優先する。 -/
inductive Orders (files : Files α) : List Nat → List (Option α) → Prop
  | nil : Orders files [] []
  | cons {p ps values rest} : Order files p values → Orders files ps rest →
      Orders files (p :: ps) (rest ++ values)
end

mutual
theorem load_spec (files : Files α) (path : Nat) (chain : List Nat)
    (h : (load files path chain).2 = []) :
    ∃ values, Order files path values ∧ (load files path chain).1 = pick values := by
  unfold load at h ⊢
  split at h
  · cases h
  · rename_i hc
    rw [dite_eq_right hc]
    split at h <;> try cases h
    rename_i value parents hl
    have hlt := remaining_lt hc hl
    obtain ⟨values, a, b⟩ := loadAll_spec files parents (path :: chain) none h
    refine ⟨value :: values, .file hl a, ?_⟩
    split
    rename_i hl'
    rw [hl'] at b
    simp only [Option.or_none] at b
    rw [first_eq, pick_cons, b]
termination_by (remaining files chain, 0)
decreasing_by exact Prod.Lex.left _ _ (by assumption)

theorem loadAll_spec (files : Files α) (parents : List Nat) (chain : List Nat) (base : Option α)
    (h : (loadAll files parents chain base).2 = []) :
    ∃ values, Orders files parents values ∧
      (loadAll files parents chain base).1 = (pick values).or base := by
  match parents, h with
  | [], _ => exact ⟨[], .nil, by simp [loadAll, pick]⟩
  | p :: ps, h =>
    unfold loadAll at h ⊢
    simp only [List.append_eq_nil_iff] at h
    obtain ⟨values, a, b⟩ := load_spec files p chain h.1
    obtain ⟨rest, c, d⟩ := loadAll_spec files ps chain _ h.2
    refine ⟨rest ++ values, .cons a c, ?_⟩
    simp only
    rw [d, first_eq, b, pick_append, Option.or_assoc]
termination_by (remaining files chain, parents.length + 1)
decreasing_by
  · exact Prod.Lex.right _ (by omega)
  · exact Prod.Lex.right _ (by simp)
end

end Shfex.Config
