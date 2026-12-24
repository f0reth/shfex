///|
fn diagnostic(
  code : String,
  start : Int32,
  edits : Array[(Int32, Int32, String)],
  safe~ : Bool = true,
) -> @diagnostic.Diagnostic {
  {
    code,
    message: "",
    severity: Warning,
    start,
    end: start,
    fixes: [
      {
        title: "",
        safe,
        edits: edits.map(edit => { start: edit.0, end: edit.1, text: edit.2, }),
      },
    ],
  }
}

///|
/// 1 回目だけ `diagnostics` を返す。
fn fix_once(
  source : String,
  diagnostics : Array[@diagnostic.Diagnostic],
  allows_unsafe~ : Bool = false,
) -> String raise {
  let fixed = @fix.fix(source, allows_unsafe, text => {
    Some(if text == source { diagnostics } else { [] })
  })
  "\{fixed.output} \{fixed.applied_count}"
}

///|
fn failure(
  source : String,
  diagnose : (String) -> Array[@diagnostic.Diagnostic]?,
) -> String {
  @fix.fix(source, false, diagnose).output catch {
    InternalError(message) => message
  }
}

///|
test "only the first fix of each diagnostic is used" {
  let safe = diagnostic("A", 0, [(0, 1, "x")])
  let unsafe_ = diagnostic("B", 1, [(1, 2, "y")], safe=false)
  assert_eq(fix_once("ab", [safe, unsafe_]), "xb 1")
  assert_eq(fix_once("ab", [safe, unsafe_], allows_unsafe=true), "xy 2")
  let second = { ..unsafe_, fixes: unsafe_.fixes + safe.fixes, }
  assert_eq(fix_once("ab", [second]), "ab 0")
}

///|
test "conflicting fixes are deferred as a whole regardless of the order" {
  for
    entry in [
      // 範囲の重複。A の残りの編集も適用しない。
      ([(0, 2, "x")], [(1, 3, "y"), (4, 5, "z")], "xcde 1"),
      // 同じ位置への挿入。
      ([(1, 1, "x")], [(1, 1, "y")], "axbcde 1"),
      // 置換範囲の両端と内部への挿入。
      ([(1, 3, "x")], [(3, 3, "y")], "axde 1"),
      ([(1, 3, "x")], [(2, 2, "y")], "axde 1"),
      ([(1, 1, "x")], [(1, 3, "y")], "axbcde 1"),
      // 接するだけの置換は競合しない。
      ([(0, 2, "x")], [(2, 3, "y")], "xyde 2"),
      ([(0, 1, "x"), (4, 5, "z")], [(1, 2, "y")], "xycdz 2"),
    ] {
    let a = diagnostic("A", 0, entry.0)
    let b = diagnostic("B", 0, entry.1)
    assert_eq(fix_once("abcde", [a, b]), entry.2)
    assert_eq(fix_once("abcde", [b, a]), entry.2)
  }
}

///|
test "ties are broken by the code, the range and the edits" {
  let a = diagnostic("SH1", 1, [(0, 1, "bb")])
  let b = diagnostic("SH1", 1, [(0, 1, "c")])
  assert_eq(fix_once("x", [b, a]), "bb 1")
  assert_eq(fix_once("x", [diagnostic("SH0", 9, [(0, 1, "z")]), a]), "z 1")
  assert_eq(fix_once("x", [a, diagnostic("SH1", 0, [(0, 1, "z")])]), "z 1")
}

///|
test "deferred fixes are recomputed in the next round" {
  let fixed = @fix.fix("aa", false, text => {
    Some(
      match text.find("a") {
        Some(start) => [diagnostic("A", start, [(start, start + 1, "b")])]
        None => []
      },
    )
  })
  assert_eq(fixed.output, "bb")
  assert_eq(fixed.applied_count, 2)
}

///|
/// `limit` 文字になるまで 1 文字ずつ加える。
fn grow(limit : Int32) -> (String) -> Array[@diagnostic.Diagnostic]? {
  text => {
    Some(
      if text.length() < limit {
        [diagnostic("A", 0, [(0, 0, "a")])]
      } else {
        []
      },
    )
  }
}

///|
test "failures never return a partial result" {
  // 10 回目で収束する場合は成功する。
  assert_eq(failure("", grow(10)), "aaaaaaaaaa")
  assert_eq(failure("", grow(11)), "the fixes do not converge after 10 rounds")
  assert_eq(
    failure("a", text => {
      Some([diagnostic("A", 0, [(0, 1, if text == "a" { "b" } else { "a" })])])
    }),
    "the fixes do not converge: cycle",
  )
  assert_eq(
    failure("a", text => {
      if text == "a" {
        Some([diagnostic("A", 0, [(0, 1, "(")])])
      } else {
        None
      }
    }),
    "a fix introduced a syntax error",
  )
  assert_eq(
    failure("ab", _ => Some([diagnostic("A", 0, [(0, 2, "x"), (1, 1, "y")])])),
    "the edits of a fix for A conflict",
  )
}
