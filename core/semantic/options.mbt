///|
/// `set` と `shopt` の引数の解釈。

///|
/// `set` の引数が、1 文字では `flag`（なければ None）、`-o` では `name` で表すオプションを有効にするか無効にするか。
/// 変更しなければ None。オプションでない引数からは、位置パラメータになる。
pub fn set_option(
  arguments : ArrayView[StringView],
  flag : UInt16?,
  name : String,
) -> Bool? {
  let mut state = None
  let mut i = 0
  while i < arguments.length() {
    let option = arguments[i]
    guard is_flags(option) && option != "--" else { break }
    i += 1
    let is_enabled = option[0] == '-'
    for unit in option[1:].code_units() {
      if Some(unit) == flag {
        state = Some(is_enabled)
      } else if unit == 'o' && i < arguments.length() && !is_flags(arguments[i]) {
        // `-o` と `+o` は、次の引数の名前を使う。
        if is_option(arguments[i], name) {
          state = Some(is_enabled)
        }
        i += 1
      }
    }
  }
  state
}

///|
fn is_flags(argument : StringView) -> Bool {
  argument.length() > 1 && argument[0] is ('-' | '+')
}

///|
/// Zsh のオプションの名前は、大文字と小文字、`_` の有無を区別しない。
pub fn is_option(argument : StringView, name : String) -> Bool {
  argument.to_owned().to_lower().replace_all(old="_", new="") == name
}

///|
/// `shopt` の引数が `name` を有効にするか無効にするか。変更しなければ None。
pub fn shopt_option(arguments : ArrayView[StringView], name : String) -> Bool? {
  guard arguments.contains(name) else { return None }
  let has_flag = flag => {
    arguments.any(argument => {
      argument.has_prefix("-") && argument.contains(flag)
    })
  }
  // どちらもなければ、状態を表示するだけ。
  if has_flag("s") {
    Some(true)
  } else if has_flag("u") {
    Some(false)
  } else {
    None
  }
}
