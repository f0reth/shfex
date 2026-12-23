///|
/// オフセットを 0 始まりの行と桁に変換する。改行は LF と CRLF。
struct LineIndex {
  starts : Array[Int32]
}

///|
pub fn LineIndex::new(source : String) -> LineIndex {
  let starts = [0]
  for i in 0..<source.length() {
    if source.code_unit_at(i) == '\n' {
      starts.push(i + 1)
    }
  }
  { starts, }
}

///|
/// 行と桁。桁は UTF-16 コードユニット単位。
pub fn LineIndex::position(self : LineIndex, offset : Int32) -> (Int32, Int32) {
  let mut low = 0
  let mut high = self.starts.length()
  while high - low > 1 {
    let middle = (low + high) / 2
    if self.starts[middle] <= offset {
      low = middle
    } else {
      high = middle
    }
  }
  (low, offset - self.starts[low])
}
