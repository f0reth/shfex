///|
/// `/` 区切りの絶対パス。ディレクトリは末尾の `/` を含まず、ルートは空文字列になる。

///|
/// `C:` のようなドライブのルートの親は、それ自身とする。
fn parent(path : String) -> String {
  match path.rev_find("/") {
    Some(slash) => path[:slash].to_owned()
    None => path
  }
}

///|
fn is_absolute(path : String) -> Bool {
  path.has_prefix("/") || (path.length() > 2 && path[1:].has_prefix(":/"))
}

///|
/// `directory` を基準に相対パスを解決する。
fn resolve_path(directory : String, path : String) -> String {
  guard !is_absolute(path) else { return path }
  let (directory, rest) = ascend(directory, path)
  "\{directory}/\{rest}"
}

///|
/// `path` の `.` と `..` を取り除き、基準のディレクトリに反映する。
fn ascend(directory : String, path : StringView) -> (String, String) {
  let mut directory = directory
  let segments : Array[StringView] = []
  for segment in path.split("/") {
    match segment {
      "" | "." => ()
      ".." => if segments.pop() is None { directory = parent(directory) }
      _ => segments.push(segment)
    }
  }
  (directory, segments.join("/"))
}

///|
/// 記述した設定ファイルのディレクトリを基準とする glob。
priv struct Globs {
  directory : String
  patterns : Array[String]
}

///|
/// ディレクトリの名前に含まれる特殊文字は、glob として扱わない。
fn Globs::matches(self : Globs, target : String) -> Bool {
  self.patterns.any(pattern => {
    let (directory, pattern) = ascend(self.directory, pattern)
    target.strip_prefix("\{directory}/") is Some(path) && glob(pattern, path)
  })
}
