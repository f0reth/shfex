import Shfex.Slice

/-!
`core/parser/parser.mbt` の CST 構築の証明。

Parser が要素のスタックを変更する手段は、`push`、`skip_blanks`、`flush`、`checkpoint` と
`wrap`、`arithmetic` の巻き戻し、`rename_to_literal` だけである。文法の処理は、これらを
呼ぶ順序だけを決める。そこで任意の順序の呼び出しを `Run` とし、そのすべてについて
ロスレス性を示す。個々の文法規則の正しさは対象ではない。

位置はすべて元のソースのもの（`Parser::at` の適用後）。バッククォートと heredoc の内側の
Parser は同じスタックを使うので、同じ `Run` の一部になる。
-/

namespace Shfex.Tree

/-- 種類は証明に関わらないため省く。 -/
inductive Element where
  | token (start stop : Nat)
  | node (start stop : Nat) (children : List Element)

namespace Element

def start : Element → Nat
  | token s _ => s
  | node s _ _ => s

def stop : Element → Nat
  | token _ e => e
  | node _ e _ => e

end Element

/-! ### ロスレスな木 -/

mutual
/-- 子が親の範囲を隙間も重複もなく覆う。 -/
inductive Good : Element → Prop
  | token {s e} : s ≤ e → Good (.token s e)
  | node {s e cs} : Chain s e cs → Good (.node s e cs)

/-- 要素の列が `a` から `b` までを隙間も重複もなく覆う。 -/
inductive Chain : Nat → Nat → List Element → Prop
  | nil {a} : Chain a a []
  | cons {a b x xs} : Good x → x.start = a → Chain x.stop b xs → Chain a b (x :: xs)
end

mutual
/-- `Node::restore` -/
def restore (text : Array UInt16) : Element → List UInt16
  | .token s e => slice text s e
  | .node _ _ cs => restoreAll text cs

def restoreAll (text : Array UInt16) : List Element → List UInt16
  | [] => []
  | x :: xs => restore text x ++ restoreAll text xs
end

mutual
theorem Good.le : {x : Element} → Good x → x.start ≤ x.stop
  | _, .token h => h
  | _, .node h => h.le

theorem Chain.le {a b : Nat} : {xs : List Element} → Chain a b xs → a ≤ b
  | _, .nil => Nat.le_refl _
  | _, .cons h e t => e ▸ Nat.le_trans h.le t.le
end

mutual
theorem Good.restore (text : Array UInt16) :
    {x : Element} → Good x → restore text x = slice text x.start x.stop
  | _, .token _ => by simp [Tree.restore, Element.start, Element.stop]
  | _, .node h => by simp only [Tree.restore, Element.start, Element.stop]; exact h.restore text

/-- 隙間なく並んだ要素の全トークンをつなぐと、その範囲のソースになる。 -/
theorem Chain.restore (text : Array UInt16) {a b : Nat} :
    {xs : List Element} → Chain a b xs → restoreAll text xs = slice text a b
  | _, .nil => by simp [restoreAll, slice_self]
  | _, .cons h e t => by
    subst e
    simp only [restoreAll]
    rw [h.restore text, t.restore text]
    exact slice_append h.le t.le
end

theorem Chain.append {a b c : Nat} {xs ys : List Element}
    (h1 : Chain a b xs) (h2 : Chain b c ys) : Chain a c (xs ++ ys) := by
  induction xs generalizing a with
  | nil => cases h1; exact h2
  | cons x xs ih => cases h1 with | cons h e t => exact .cons h e (ih t)

theorem Chain.split {a c : Nat} {xs ys : List Element} (h : Chain a c (xs ++ ys)) :
    ∃ b, Chain a b xs ∧ Chain b c ys := by
  induction xs generalizing a with
  | nil => exact ⟨a, .nil, h⟩
  | cons x xs ih =>
    cases h with
    | cons h e t => obtain ⟨b, h1, h2⟩ := ih t; exact ⟨b, .cons h e h1, h2⟩

theorem Chain.head {a b : Nat} {x : Element} {xs : List Element} (h : Chain a b (x :: xs)) :
    x.start = a := by cases h; assumption

theorem Chain.last {a b : Nat} {xs : List Element} (h : Chain a b xs) (hn : xs ≠ []) :
    (xs.getLast hn).stop = b := by
  induction xs generalizing a with
  | nil => exact absurd rfl hn
  | cons x xs ih =>
    cases h with
    | cons h _ t =>
      cases xs with
      | nil => cases t; rfl
      | cons y ys => rw [List.getLast_cons (by simp)]; exact ih t (by simp)

/-! ### Parser の状態と操作 -/

structure State where
  elements : List Element
  trivia : List Element
  offset : Nat

def flush (s : State) : State := ⟨s.elements ++ s.trivia, [], s.offset⟩

def push (s : State) (stop : Nat) : State :=
  ⟨(flush s).elements ++ [.token s.offset stop], [], stop⟩

/-- `skip_blanks` が 1 トークンを保留する操作。 -/
def skip (s : State) (stop : Nat) : State :=
  ⟨s.elements, s.trivia ++ [.token s.offset stop], stop⟩

/-- `wrap` が付ける範囲。 -/
def wrapSpan (children trivia : List Element) (offset : Nat) : Nat × Nat :=
  match children, trivia with
  | first :: rest, _ => (first.start, ((first :: rest).getLast (by simp)).stop)
  | [], first :: _ => (first.start, first.start)
  | [], [] => (offset, offset)

def wrap (s : State) (checkpoint : Nat) : State :=
  let children := s.elements.drop checkpoint
  let span := wrapSpan children s.trivia s.offset
  ⟨s.elements.take checkpoint ++ [.node span.1 span.2 children], s.trivia, s.offset⟩

/-- `arithmetic` が失敗したときの巻き戻し。 -/
def rollback (s : State) (checkpoint start : Nat) : State :=
  ⟨s.elements.take checkpoint, [], start⟩

/-- `rename_to_literal` は種類だけを変えるので、このモデルでは何も変えない。

`Run limit base s t` は、`base` を最も新しいチェックポイントとして `s` から `t` に至る、
任意の回数と順序の操作。`push` と `skip` の前提は、トークンが後戻りせず範囲を越えないことで、
Lexer のトークンについては `Lexer.next_bounds` が保証する。 -/
inductive Run (limit : Nat) : Nat → State → State → Prop
  | refl {base s} : Run limit base s s
  | trans {base s t r} : Run limit base s t → Run limit base t r → Run limit base s r
  | flush {base s} : Run limit base s (flush s)
  | push {base s stop} : s.offset ≤ stop → stop ≤ limit → Run limit base s (push s stop)
  | skip {base s stop} : s.offset ≤ stop → stop ≤ limit → Run limit base s (skip s stop)
  | wrap {base s} : Run limit base s (wrap s base)
  /-- `checkpoint` を取り、それを使う処理を呼ぶ。 -/
  | scope {base s t} : Run limit (Tree.flush s).elements.length (Tree.flush s) t → Run limit base s t
  /-- 試し読みをして、開始位置まで戻す。 -/
  | attempt {base s t} : Run limit (Tree.flush s).elements.length (Tree.flush s) t →
      Run limit base s (rollback t (Tree.flush s).elements.length s.offset)

/-- 要素のスタックと保留中の空白が、`origin` から現在の位置までを覆う。 -/
def Inv (limit origin : Nat) (s : State) : Prop :=
  Chain origin s.offset (s.elements ++ s.trivia) ∧ s.offset ≤ limit

theorem Inv.flush {limit origin : Nat} {s : State} (h : Inv limit origin s) :
    Inv limit origin (flush s) := by
  unfold Inv at *; simpa [Tree.flush] using h

theorem Inv.wrap {limit origin : Nat} {s : State} (h : Inv limit origin s) (cp : Nat) :
    Inv limit origin (wrap s cp) := by
  obtain ⟨hc, hl⟩ := h
  rw [← List.take_append_drop cp s.elements, List.append_assoc] at hc
  obtain ⟨b, h1, h2⟩ := hc.split
  obtain ⟨c, h3, h4⟩ := h2.split
  have hspan : wrapSpan (s.elements.drop cp) s.trivia s.offset = (b, c) := by
    generalize s.elements.drop cp = children at *
    cases children with
    | cons x xs =>
      have a1 := h3.head
      have a2 := h3.last (by simp)
      simp only [wrapSpan, a1, a2]
    | nil =>
      cases h3
      cases ht : s.trivia with
      | cons x xs => rw [ht] at h4; simp only [wrapSpan, h4.head]
      | nil => rw [ht] at h4; cases h4; rfl
  refine ⟨?_, hl⟩
  simp only [Tree.wrap, hspan, List.append_assoc]
  exact h1.append (.cons (x := .node b c _) (.node h3) rfl h4)

/-- `base` より前の要素は変わらず、スタックは `base` より短くならない。
したがって `wrap` と巻き戻しに渡すチェックポイントは常に有効。 -/
theorem Run.prefix {limit base : Nat} {s t : State} (r : Run limit base s t) :
    base ≤ s.elements.length →
      base ≤ t.elements.length ∧ t.elements.take base = s.elements.take base := by
  induction r with
  | refl => intro h; exact ⟨h, rfl⟩
  | trans _ _ ih1 ih2 =>
    intro h
    obtain ⟨a1, a2⟩ := ih1 h
    obtain ⟨b1, b2⟩ := ih2 a1
    exact ⟨b1, b2.trans a2⟩
  | flush =>
    intro h
    exact ⟨by simp [Tree.flush]; omega, by simp [Tree.flush, List.take_append_of_le_length h]⟩
  | push _ _ =>
    intro h
    exact ⟨by simp [Tree.push, Tree.flush]; omega,
      by simp [Tree.push, Tree.flush, List.take_append_of_le_length h]⟩
  | skip _ _ => intro h; exact ⟨h, rfl⟩
  | wrap =>
    intro h
    refine ⟨by simp [Tree.wrap]; omega, ?_⟩
    simp only [Tree.wrap]
    rw [List.take_append_of_le_length (by simp; omega), List.take_take, Nat.min_self]
  | @scope base s t _ ih =>
    intro h
    obtain ⟨a1, a2⟩ := ih (Nat.le_refl _)
    have hle : base ≤ (Tree.flush s).elements.length := by simp [Tree.flush]; omega
    refine ⟨Nat.le_trans hle a1, ?_⟩
    have := congrArg (List.take base) a2
    rw [List.take_take, List.take_take, Nat.min_eq_left hle] at this
    rw [this]; simp [Tree.flush, List.take_append_of_le_length h]
  | @attempt base s t _ ih =>
    intro h
    obtain ⟨_, a2⟩ := ih (Nat.le_refl _)
    have hle : base ≤ (Tree.flush s).elements.length := by simp [Tree.flush]; omega
    simp only [rollback, a2, List.take_length]
    exact ⟨hle, by simp [Tree.flush, List.take_append_of_le_length h]⟩

/-- 巻き戻しは、試し読みの前の状態を正確に復元する。 -/
theorem rollback_restores {limit : Nat} {s t : State}
    (r : Run limit (flush s).elements.length (flush s) t) :
    rollback t (flush s).elements.length s.offset = flush s := by
  have h := (r.prefix (Nat.le_refl _)).2
  unfold rollback
  rw [h, List.take_length]
  rfl

theorem Run.inv {limit base origin : Nat} {s t : State} (r : Run limit base s t) :
    Inv limit origin s → Inv limit origin t := by
  induction r with
  | refl => exact id
  | trans _ _ ih1 ih2 => exact ih2 ∘ ih1
  | flush => exact Inv.flush
  | push h1 h2 =>
    intro h
    refine ⟨?_, h2⟩
    simp only [Tree.push, Tree.flush, List.append_nil]
    exact h.1.append (.cons (x := .token _ _) (.token h1) rfl .nil)
  | skip h1 h2 =>
    intro h
    refine ⟨?_, h2⟩
    simp only [Tree.skip, ← List.append_assoc]
    exact h.1.append (.cons (x := .token _ _) (.token h1) rfl .nil)
  | wrap => intro h; exact h.wrap _
  | scope _ ih => intro h; exact ih h.flush
  | attempt r _ => intro h; rw [rollback_restores r]; exact h.flush

/-- `parse` の最後に作る根。最初のノードの子と、残りの要素をまとめる。 -/
def root (s : State) (length : Nat) : Element :=
  let children := match s.elements with
    | .node _ _ cs :: rest => cs ++ rest
    | _ :: rest => rest
    | [] => []
  .node 0 length children

/-- ソース全体を読み終えたどの解析でも、CST は隙間も重複もなくソースを覆い、復元できる。

`t` は `list(0)` が最後の `wrap` を呼ぶ直前の状態。`hend` は、`list(0)` がソースの終端でだけ
止まることを表す。 -/
theorem parse_lossless (text : Array UInt16) (t : State)
    (r : Run text.size 0 ⟨[], [], 0⟩ t) (hend : t.offset = text.size) :
    Good (root (flush (wrap t 0)) text.size) ∧
    restore text (root (flush (wrap t 0)) text.size) = text.toList := by
  have h0 : Inv text.size 0 ⟨[], [], 0⟩ := ⟨.nil, Nat.zero_le _⟩
  have h := ((r.inv h0).wrap 0).flush.1
  obtain ⟨a, b, cs, rest, he⟩ : ∃ a b cs rest,
      (flush (wrap t 0)).elements = .node a b cs :: rest := ⟨_, _, _, _, rfl⟩
  have hoff : (flush (wrap t 0)).offset = text.size := hend
  have htr : (flush (wrap t 0)).trivia = [] := rfl
  rw [he, hoff, htr, List.append_nil] at h
  have hgood : Good (root (flush (wrap t 0)) text.size) := by
    simp only [root, he]
    refine .node ?_
    generalize text.size = length at h ⊢
    cases h with
    | cons hg hs ht =>
      cases hg with
      | node hc =>
        simp only [Element.start] at hs
        subst hs
        exact hc.append ht
  refine ⟨hgood, ?_⟩
  rw [hgood.restore text]
  exact slice_full text

end Shfex.Tree
