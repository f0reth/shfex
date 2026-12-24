/-!
`core/format/equivalence.mbt` の `Signature::visit` のモデルと証明。

`events_injective`: 2 つの構文木の `events` が等しければ、空白、改行、行継続、区切りの `;`、
コメント、heredoc の本文を除いた木は、構造も文字列も完全に一致する。`verify` は `events` を
比べるので、Formatter の出力はそれ以外を変えない。コメントと heredoc の本文は `verify` が別に比べる。
-/

namespace Shfex.Equivalence

/-- `is_trivia` と `in_arithmetic` の判定に関わる種類だけを区別する。 -/
inductive TokenKind where
  | Comment
  /-- `Blank`、`Newline`、`LineContinuation`、`Semi` -/
  | Separator (kind : Nat)
  | ArithmeticOpen
  | ArithmeticClose
  | Other (kind : Nat)
  deriving DecidableEq

inductive NodeKind where
  /-- `is_raw` が真の種類。 -/
  | Raw (kind : Nat)
  | HeredocBody
  | Word
  | Other (kind : Nat)
  deriving DecidableEq

abbrev Text := List Nat

inductive Element where
  | token (kind : TokenKind) (text : Text)
  | node (kind : NodeKind) (text : Text) (children : List Element)

inductive Event where
  | Open (kind : NodeKind)
  | Close
  | Token (kind : TokenKind) (text : Text)
  | Raw (kind : NodeKind) (text : Text)
  deriving DecidableEq

/-- `visit` でのトークンの扱い。次の `in_arithmetic` と、比較の対象にするかどうか。 -/
def classify (parent : NodeKind) (arithmetic : Bool) (kind : TokenKind) : Bool × Bool :=
  let arithmetic := (arithmetic || kind = .ArithmeticOpen) && kind ≠ .ArithmeticClose
  let isTrivia := match kind with | .Comment | .Separator _ => true | _ => false
  (arithmetic, kind ≠ .Comment && (arithmetic || parent = .Word || !isTrivia))

mutual
/-- `Signature::visit` の `events`。 -/
def events : Element → List Event
  | .token _ _ => []
  | .node (.Raw k) text _ => [.Raw (.Raw k) text]
  | .node .HeredocBody _ _ => []
  | .node .Word _ children => .Open .Word :: eventsAll .Word false children ++ [.Close]
  | .node (.Other k) _ children => .Open (.Other k) :: eventsAll (.Other k) false children ++ [.Close]

def eventsAll (parent : NodeKind) (arithmetic : Bool) : List Element → List Event
  | [] => []
  | .token kind text :: rest =>
    (if (classify parent arithmetic kind).2 then [.Token kind text] else []) ++
      eventsAll parent (classify parent arithmetic kind).1 rest
  | .node kind text children :: rest =>
    events (.node kind text children) ++ eventsAll parent arithmetic rest
end

/-! ### 仕様: 空白などを除いた木 -/

inductive Shape where
  | token (kind : TokenKind) (text : Text)
  | raw (kind : NodeKind) (text : Text)
  | node (kind : NodeKind) (children : List Shape)

mutual
/-- heredoc の本文は、比較の対象にしないので空になる。 -/
def strip : Element → List Shape
  | .token _ _ => []
  | .node (.Raw k) text _ => [.raw (.Raw k) text]
  | .node .HeredocBody _ _ => []
  | .node .Word _ children => [.node .Word (stripAll .Word false children)]
  | .node (.Other k) _ children => [.node (.Other k) (stripAll (.Other k) false children)]

def stripAll (parent : NodeKind) (arithmetic : Bool) : List Element → List Shape
  | [] => []
  | .token kind text :: rest =>
    (if (classify parent arithmetic kind).2 then [.token kind text] else []) ++
      stripAll parent (classify parent arithmetic kind).1 rest
  | .node kind text children :: rest =>
    strip (.node kind text children) ++ stripAll parent arithmetic rest
end

/-! ### 証明 -/

mutual
def write : Shape → List Event
  | .token kind text => [.Token kind text]
  | .raw kind text => [.Raw kind text]
  | .node kind children => .Open kind :: writeAll children ++ [.Close]

def writeAll : List Shape → List Event
  | [] => []
  | x :: xs => write x ++ writeAll xs
end

theorem writeAll_append (xs ys : List Shape) : writeAll (xs ++ ys) = writeAll xs ++ writeAll ys := by
  induction xs with
  | nil => rfl
  | cons x xs ih => simp [writeAll, ih]

mutual
theorem events_eq : ∀ x : Element, events x = writeAll (strip x)
  | .token _ _ => rfl
  | .node (.Raw _) _ _ => rfl
  | .node .HeredocBody _ _ => rfl
  | .node .Word _ children => by
    simp [events, strip, writeAll, write, eventsAll_eq .Word false children]
  | .node (.Other k) _ children => by
    simp [events, strip, writeAll, write, eventsAll_eq (.Other k) false children]

theorem eventsAll_eq (parent : NodeKind) (arithmetic : Bool) :
    ∀ xs : List Element, eventsAll parent arithmetic xs = writeAll (stripAll parent arithmetic xs)
  | [] => rfl
  | .token kind text :: rest => by
    rw [eventsAll, stripAll, writeAll_append, eventsAll_eq parent _ rest]
    split <;> rfl
  | .node kind text children :: rest => by
    rw [eventsAll, stripAll, writeAll_append, eventsAll_eq parent _ rest,
      events_eq (.node kind text children)]
end

mutual
/-- 1 つの木を書き出した列は、後ろに何が続いても一意に読み取れる。 -/
theorem write_injective : ∀ (x y : Shape) (r s : List Event),
    write x ++ r = write y ++ s → x = y ∧ r = s
  | .token _ _, y, r, s, h => by cases y <;> simp_all [write]
  | .raw _ _, y, r, s, h => by cases y <;> simp_all [write]
  | .node k xs, y, r, s, h => by
    cases y with
    | token | raw => simp [write] at h
    | node k' ys =>
      simp only [write, List.cons_append, List.append_assoc, List.cons.injEq, Event.Open.injEq,
        List.nil_append] at h
      obtain ⟨h1, h2⟩ := writeAll_injective xs ys r s h.2
      exact ⟨by rw [h.1, h1], h2⟩

theorem writeAll_injective : ∀ (xs ys : List Shape) (r s : List Event),
    writeAll xs ++ .Close :: r = writeAll ys ++ .Close :: s → xs = ys ∧ r = s
  | [], [], r, s, h => by simpa [writeAll] using h
  | [], y :: ys, r, s, h => by cases y <;> simp [writeAll, write] at h
  | x :: xs, [], r, s, h => by cases x <;> simp [writeAll, write] at h
  | x :: xs, y :: ys, r, s, h => by
    simp only [writeAll, List.append_assoc] at h
    obtain ⟨h1, h2⟩ := write_injective x y _ _ h
    obtain ⟨h3, h4⟩ := writeAll_injective xs ys r s h2
    exact ⟨by rw [h1, h3], h4⟩
end

theorem events_injective (x y : Element) (h : events x = events y) : strip x = strip y := by
  rw [events_eq, events_eq] at h
  exact (writeAll_injective _ _ [] [] (by rw [h])).1

end Shfex.Equivalence
