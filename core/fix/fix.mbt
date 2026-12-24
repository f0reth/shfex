///|
/// 修正候補の選択と適用（8章の適用規則）。

///|
/// 修正を適用する回数の上限。
const MAX_ROUNDS : Int32 = 10

///|
pub(all) struct Fixed {
  output : String
  applied_count : Int32
  /// 修正後に残る診断。
  remaining : Array[@diagnostic.Diagnostic]
}

///|
/// 適用できる候補がなくなるまで、修正と再解析を繰り返す。
///
/// `diagnose` は、構文エラーがあれば None を返す。
pub fn fix(
  source : String,
  allows_unsafe : Bool,
  diagnose : (String) -> Array[@diagnostic.Diagnostic]?,
) -> Fixed raise @diagnostic.InternalError {
  let seen = [source]
  let mut output = source
  let mut applied_count = 0
  for round in 0..<=MAX_ROUNDS {
    guard diagnose(output) is Some(remaining) else {
      raise @diagnostic.InternalError("a fix introduced a syntax error")
    }
    let (edits, count) = select(remaining, allows_unsafe)
    if count == 0 {
      return { output, applied_count, remaining, }
    }
    guard round < MAX_ROUNDS else { break }
    output = apply(output, edits)
    applied_count += count
    if seen.contains(output) {
      raise @diagnostic.InternalError("the fixes do not converge: cycle")
    }
    seen.push(output)
  }
  raise @diagnostic.InternalError(
    "the fixes do not converge after \{MAX_ROUNDS} rounds",
  )
}

///|
priv struct Candidate {
  diagnostic : @diagnostic.Diagnostic
  /// 位置の順。
  edits : Array[@diagnostic.Edit]
}

///|
/// 同時に適用する編集（位置の順）と、その候補の数。
fn select(
  diagnostics : Array[@diagnostic.Diagnostic],
  allows_unsafe : Bool,
) -> (Array[@diagnostic.Edit], Int32) raise @diagnostic.InternalError {
  let candidates = []
  for diagnostic in diagnostics {
    guard diagnostic.fixes is [fix, ..] && (fix.safe || allows_unsafe) else {
      continue
    }
    let edits = fix.edits.copy()
    edits.sort_by(compare_edits)
    for i in 1..<edits.length() {
      if conflicts(edits[i - 1], edits[i]) {
        raise @diagnostic.InternalError(
          "the edits of a fix for \{diagnostic.code} conflict",
        )
      }
    }
    if !edits.is_empty() {
      candidates.push({ diagnostic, edits, })
    }
  }
  candidates.sort_by(compare_candidates)
  let selected : Array[@diagnostic.Edit] = []
  let mut count = 0
  for candidate in candidates {
    if !candidate.edits.any(edit => conflicts_with_any(selected, edit)) {
      for edit in candidate.edits {
        selected.insert(first_ending_from(selected, edit.start), edit)
      }
      count += 1
    }
  }
  (selected, count)
}

///|
fn compare_edits(a : @diagnostic.Edit, b : @diagnostic.Edit) -> Int32 {
  match a.start.compare(b.start) {
    0 =>
      match a.end.compare(b.end) {
        // `String::compare` は長さを先に比べる。
        0 => a.text.lexical_compare(b.text)
        order => order
      }
    order => order
  }
}

///|
fn compare_candidates(a : Candidate, b : Candidate) -> Int32 {
  let orders = [
    a.edits[0].start.compare(b.edits[0].start),
    a.diagnostic.code.lexical_compare(b.diagnostic.code),
    a.diagnostic.start.compare(b.diagnostic.start),
    a.diagnostic.end.compare(b.diagnostic.end),
  ]
  for order in orders {
    if order != 0 {
      return order
    }
  }
  for i, edit in a.edits {
    guard b.edits.get(i) is Some(other) else { return 1 }
    let order = compare_edits(edit, other)
    if order != 0 {
      return order
    }
  }
  a.edits.length().compare(b.edits.length())
}

///|
/// 範囲の重複、同じ位置への挿入、置換範囲の両端または内部への挿入。
fn conflicts(a : @diagnostic.Edit, b : @diagnostic.Edit) -> Bool {
  if a.start == a.end || b.start == b.end {
    a.start <= b.end && b.start <= a.end
  } else {
    a.start < b.end && b.start < a.end
  }
}

///|
/// 終わりが `offset` 以降にある最初の編集の番号。
fn first_ending_from(edits : Array[@diagnostic.Edit], offset : Int32) -> Int32 {
  let mut low = 0
  let mut high = edits.length()
  while low < high {
    let middle = (low + high) / 2
    if edits[middle].end < offset {
      low = middle + 1
    } else {
      high = middle
    }
  }
  // 端が接する置換は、位置の順に並べる。
  while low < edits.length() && edits[low].start < offset {
    low += 1
  }
  low
}

///|
/// `selected` は位置の順で、互いに競合しない。
fn conflicts_with_any(
  selected : Array[@diagnostic.Edit],
  edit : @diagnostic.Edit,
) -> Bool {
  let next = first_ending_from(selected, edit.start)
  for i in (next - 1)..<selected.length() {
    if i >= 0 {
      if selected[i].start > edit.end {
        break
      }
      if conflicts(selected[i], edit) {
        return true
      }
    }
  }
  false
}

///|
fn apply(source : String, edits : Array[@diagnostic.Edit]) -> String {
  let output = StringBuilder()
  let mut copied = 0
  for edit in edits {
    output.write_view(source[copied:edit.start])
    output.write_string(edit.text)
    copied = edit.end
  }
  output.write_view(source[copied:])
  output.to_string()
}
