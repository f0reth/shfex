/-!
`core/config/path.mbt` のモデルと証明。

`ascend_spec`: パスの要素を先頭から順にたどって求めた位置と、`directory/rest` は一致する。
`rest` に `.`、`..`、空の要素は残らないので、glob と設定ファイルの照合は正規化したパスで行われる。
-/

namespace Shfex.Path

abbrev Text := List Nat

/-- `rev_find("/")` より前。`/` がなければ全体。 -/
def parent (path : Text) : Text :=
  if 47 ∈ path then (path.reverse.dropWhile (· != 47)).tail.reverse else path

/-- `split("/")` -/
def split : Text → List Text
  | [] => [[]]
  | 47 :: rest => [] :: split rest
  | c :: rest => match split rest with
    | [] => [[c]]
    | s :: ss => (c :: s) :: ss

/-- `ascend` のループ。結果の 2 つ目は、`/` でつなぐ前の要素。 -/
def loop : Text → List Text → List Text → Text × List Text
  | directory, segments, [] => (directory, segments)
  | directory, segments, s :: ss =>
    if s = [] ∨ s = [46] then loop directory segments ss
    else if s = [46, 46] then
      if segments = [] then loop (parent directory) segments ss
      else loop directory segments.dropLast ss
    else loop directory (segments ++ [s]) ss

def ascend (directory path : Text) : Text × List Text := loop directory [] (split path)

def join : List Text → Text
  | [] => []
  | [s] => s
  | s :: ss => s ++ 47 :: join ss

def isAbsolute (path : Text) : Bool :=
  path.head? = some 47 || (path.length > 2 && (path.drop 1).take 2 = [58, 47])

def resolve (directory path : Text) : Text :=
  if isAbsolute path then path
  else let (directory, rest) := ascend directory path; directory ++ 47 :: join rest

/-! ### 仕様 -/

/-- 各要素の前に `/` を置いたもの。 -/
def render (segments : List Text) : Text := segments.flatMap (47 :: ·)

/-- パスの要素を 1 つたどる。ルートの親はルート。 -/
def step (segments : List Text) (s : Text) : List Text :=
  if s = [] ∨ s = [46] then segments
  else if s = [46, 46] then segments.dropLast
  else segments ++ [s]

def Normal (s : Text) : Prop := s ≠ [] ∧ s ≠ [46] ∧ s ≠ [46, 46] ∧ 47 ∉ s

/-! ### 証明 -/

theorem parent_root {root : Text} (h : 47 ∉ root) : parent root = root := by simp [parent, h]

theorem parent_append (p s : Text) (h : 47 ∉ s) : parent (p ++ 47 :: s) = p := by
  unfold parent
  rw [ite_eq_left (by simp)]
  have : (p ++ 47 :: s).reverse = s.reverse ++ 47 :: p.reverse := by simp
  rw [this, List.dropWhile_append_of_pos (by
    intro c hc
    have : c ∈ s := List.mem_reverse.mp hc
    simp only [bne_iff_ne]; rintro rfl; exact h this)]
  simp

theorem parent_render {root : Text} (hr : 47 ∉ root) (ds : List Text) (hd : ∀ d ∈ ds, 47 ∉ d) :
    parent (root ++ render ds) = root ++ render ds.dropLast := by
  rcases List.eq_nil_or_concat ds with rfl | ⟨init, last, rfl⟩
  · simpa [render] using parent_root hr
  · have : root ++ render (init ++ [last]) = (root ++ render init) ++ 47 :: last := by simp [render]
    rw [List.concat_eq_append, this, parent_append _ _ (hd last (by simp)), List.dropLast_concat]

theorem split_slash (path : Text) : ∀ s ∈ split path, 47 ∉ s := by
  fun_induction split path with
  | case1 => simp
  | case2 rest ih => simpa using ih
  | case3 c rest hc hs ih => simp; intro h; exact hc h.symm
  | case4 c rest hc s ss hs ih =>
    rw [hs] at ih
    intro x hx
    rcases List.mem_cons.mp hx with rfl | hx
    · have := ih s (by simp)
      simp only [List.mem_cons, not_or]
      exact ⟨fun h => hc h.symm, this⟩
    · exact ih x (by simp [hx])

theorem loop_spec {root : Text} (hr : 47 ∉ root) (ss : List Text) (hs : ∀ s ∈ ss, 47 ∉ s) :
    ∀ (ds segments : List Text), (∀ d ∈ ds, 47 ∉ d) → (∀ s ∈ segments, Normal s) →
      ∃ ds', (loop (root ++ render ds) segments ss).1 = root ++ render ds' ∧
        ds' <+: ds ∧
        ds' ++ (loop (root ++ render ds) segments ss).2 = ss.foldl step (ds ++ segments) ∧
        ∀ s ∈ (loop (root ++ render ds) segments ss).2, Normal s := by
  induction ss with
  | nil => intro ds segments _ h; exact ⟨ds, rfl, List.prefix_refl _, rfl, h⟩
  | cons s ss ih =>
    intro ds segments hd hn
    have ih := ih (fun x m => hs x (List.mem_cons_of_mem _ m))
    have hslash := hs s (List.mem_cons_self ..)
    rw [List.foldl_cons]
    have hstep : ∀ xs, step xs s = if s = [] ∨ s = [46] then xs
        else if s = [46, 46] then xs.dropLast else xs ++ [s] := fun _ => rfl
    rw [hstep]
    unfold loop
    split
    · exact ih ds segments hd hn
    · rename_i h1
      split
      · split
        · rename_i h3
          subst h3
          rw [parent_render hr ds hd]
          obtain ⟨ds', a, b, c, d⟩ := ih ds.dropLast [] (fun x m => hd x (List.dropLast_subset _ m)) hn
          exact ⟨ds', a, b.trans (List.dropLast_prefix ds), by simp only [List.append_nil] at c ⊢; exact c, d⟩
        · rename_i h3
          obtain ⟨ds', a, b, c, d⟩ := ih ds segments.dropLast hd
            (fun x m => hn x (List.dropLast_subset _ m))
          exact ⟨ds', a, b, by rw [List.dropLast_append_of_ne_nil h3]; exact c, d⟩
      · rename_i h2
        obtain ⟨ds', a, b, c, d⟩ := ih ds (segments ++ [s]) hd (by
          intro x hx
          rcases List.mem_append.mp hx with hx | hx
          · exact hn x hx
          · rw [List.mem_singleton.mp hx]
            exact ⟨fun h => h1 (.inl h), fun h => h1 (.inr h), h2, hslash⟩)
        exact ⟨ds', a, b, by rw [List.append_assoc]; exact c, d⟩

/-- `root` は空か、`C:` のようなドライブ。`ds` はディレクトリの要素。 -/
theorem ascend_spec {root : Text} (hr : 47 ∉ root) (ds : List Text) (hd : ∀ d ∈ ds, 47 ∉ d)
    (path : Text) :
    ∃ ds', (ascend (root ++ render ds) path).1 = root ++ render ds' ∧
      -- 基準のディレクトリは、元のディレクトリかその祖先。
      ds' <+: ds ∧
      ds' ++ (ascend (root ++ render ds) path).2 = (split path).foldl step ds ∧
      ∀ s ∈ (ascend (root ++ render ds) path).2, Normal s := by
  have := loop_spec hr (split path) (split_slash path) ds [] hd (by simp)
  rw [List.append_nil] at this
  exact this

theorem render_join (ss : List Text) (h : ss ≠ []) : 47 :: join ss = render ss := by
  induction ss with
  | nil => exact absurd rfl h
  | cons s ss ih =>
    cases ss with
    | nil => simp [join, render]
    | cons t ts =>
      have := ih (by simp)
      simp only [join, render, List.flatMap_cons, List.cons_append] at *
      rw [this]

/-- 相対パスの解決は、要素を順にたどった結果を並べたものになる。 -/
theorem resolve_spec {root : Text} (hr : 47 ∉ root) (ds : List Text) (hd : ∀ d ∈ ds, 47 ∉ d)
    (path : Text) (hp : isAbsolute path = false)
    (hne : (ascend (root ++ render ds) path).2 ≠ []) :
    resolve (root ++ render ds) path = root ++ render ((split path).foldl step ds) := by
  obtain ⟨ds', a, _, c, _⟩ := ascend_spec hr ds hd path
  rw [resolve, hp, ← c]
  simp only [Bool.false_eq_true, ite_false]
  rw [a, render_join _ hne]
  simp [render]

end Shfex.Path
