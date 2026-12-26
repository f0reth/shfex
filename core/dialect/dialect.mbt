///|
/// ソースからの方言の判定。明示指定の扱いは呼び出し側が担う。

///|
#derive(Eq, Debug)
pub(all) enum Detected {
  Supported(@syntax.Dialect)
  /// 未対応の方言を示す記述の範囲。
  Unsupported(Int32, Int32)
}

///|
/// `# shellcheck shell=...`、shebang の順に判定する。どちらもなければ None で、ファイル名か
/// 既定の方言を使う。Zsh の補完関数の `#compdef` と `#autoload` は、shebang と同じに扱う。
///
/// ファイル名で決まる方言は含まない。
pub fn detect(source : String) -> Detected? {
  if directive(source) is Some(detected) {
    return Some(detected)
  }
  if source.has_prefix("#compdef") || source.has_prefix("#autoload") {
    return Some(Supported(Zsh))
  }
  shell_name(source).map(name => classify(source, name.0, name.1))
}

///|
/// ファイル名だけで決まる方言。
pub fn from_filename(filename : String) -> @syntax.Dialect? {
  let name = filename[basename(filename, 0, filename.length()):]
  if is_startup_file(filename) {
    Some(if name.has_prefix(".z") { Zsh } else { Bash })
  } else if name.has_suffix(".zsh") || name.has_suffix(".zsh-theme") {
    Some(Zsh)
  } else if name.has_suffix(".bats") {
    Some(Bats)
  } else if name.has_suffix(".bash") {
    Some(Bash)
  } else {
    None
  }
}

///|
/// シェルが起動時に読み込むファイル。
pub fn is_startup_file(filename : String) -> Bool {
  filename[basename(filename, 0, filename.length()):]
  is (".bashrc"
  | ".bash_profile"
  | ".bash_login"
  | ".bash_logout"
  | ".bash_aliases"
  | ".zshrc"
  | ".zshenv"
  | ".zprofile"
  | ".zlogin"
  | ".zlogout")
}

///|
/// shebang でシェルに渡すオプション。
pub fn shebang_options(source : String) -> Array[StringView] {
  let options = []
  if shell_name(source) is Some((_, end)) {
    let limit = line_end(source, 0)
    let mut offset = end
    while next_word(source, offset, limit) is Some((start, end)) {
      guard source[start:end].has_prefix("-") else { break }
      options.push(source[start:end])
      offset = end
    }
  }
  options
}

///|
fn classify(source : String, start : Int32, end : Int32) -> Detected {
  match source[start:end] {
    "sh" | "dash" | "ash" => Supported(Posix)
    "bash" => Supported(Bash)
    "bats" => Supported(Bats)
    "zsh" => Supported(Zsh)
    _ => Unsupported(start, end)
  }
}

///|
/// `offset` 以降で最初の、空白を含まない語の範囲。`limit` までになければ None。
fn next_word(source : String, offset : Int32, limit : Int32) -> (Int32, Int32)? {
  let is_blank = i => source.code_unit_at(i) is (' ' | '\t' | '\r')
  let mut start = offset
  while start < limit && is_blank(start) {
    start += 1
  }
  let mut end = start
  while end < limit && !is_blank(end) {
    end += 1
  }
  if end > start {
    Some((start, end))
  } else {
    None
  }
}

///|
fn line_end(source : String, offset : Int32) -> Int32 {
  let mut end = offset
  while end < source.length() && source.code_unit_at(end) != '\n' {
    end += 1
  }
  end
}

///|
/// 最初のコマンドより前のコメントにある `# shellcheck shell=...`。
fn directive(source : String) -> Detected? {
  let mut line = 0
  while line < source.length() {
    let limit = line_end(source, line)
    if next_word(source, line, limit) is Some((start, _)) {
      guard source.code_unit_at(start) == '#' else { return None }
      if next_word(source, start + 1, limit) is Some((name, end)) &&
        source[name:end] == "shellcheck" {
        let mut offset = end
        while next_word(source, offset, limit) is Some((start, end)) {
          if source[start:end].has_prefix("shell=") {
            return Some(classify(source, start + "shell=".length(), end))
          }
          offset = end
        }
      }
    }
    line = limit + 1
  }
  None
}

///|
/// shebang にあるシェルの名前の範囲。
fn shell_name(source : String) -> (Int32, Int32)? {
  guard source.has_prefix("#!") else { return None }
  let limit = line_end(source, 0)
  let mut offset = 2
  let mut shell = None
  // `env` のオプションと変数の設定、`busybox` は、実際のシェルの名前の前に置かれる。
  while next_word(source, offset, limit) is Some((start, end)) {
    offset = end
    let word = source[start:end]
    if word.has_prefix("-") {
      offset = env_option_end(source, start, end, limit)
      continue
    }
    if word.contains("=") {
      continue
    }
    let name = basename(source, start, end)
    shell = Some((name, end))
    guard source[name:end] is ("env" | "busybox") else { break }
  }
  shell
}

///|
/// `start` から始まる `env` のオプションの終わり。次の語が引数ならそれも含む。
/// `-S` の引数は続きのコマンドラインなので含めない。
fn env_option_end(
  source : String,
  start : Int32,
  end : Int32,
  limit : Int32,
) -> Int32 {
  let mut takes_next = source[start:end] is ("--unset" | "--chdir" | "--argv0")
  if !source[start:end].has_prefix("--") {
    // `-iu NAME` のように、1 文字のオプションはまとめて書ける。
    for i in (start + 1)..<end {
      match source.code_unit_at(i) {
        'S' => return i + 1
        'u' | 'C' | 'a' | 'P' => {
          takes_next = i + 1 == end
          break
        }
        _ => ()
      }
    }
  }
  if takes_next && next_word(source, end, limit) is Some((_, next)) {
    next
  } else {
    end
  }
}

///|
/// パスの最後の要素の開始位置。
fn basename(source : String, start : Int32, end : Int32) -> Int32 {
  let mut name = end
  while name > start && source.code_unit_at(name - 1) != '/' {
    name -= 1
  }
  name
}
