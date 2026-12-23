///|
test "positions are zero-based UTF-16 code units" {
  let index = @syntax.LineIndex::new("a\n😀b\r\n\rc")
  let offsets = [0, 1, 2, 4, 5, 6, 7, 8, 9]
  assert_eq(offsets.map(offset => index.position(offset)), [
    (0, 0),
    (0, 1),
    (1, 0),
    (1, 2),
    (1, 3),
    (1, 4),
    (2, 0),
    // 単独の CR は改行ではない。
    (2, 1),
    (2, 2),
  ])
}
