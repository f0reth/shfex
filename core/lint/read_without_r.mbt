///|
/// SH006: `-r` のない `read`。バックスラッシュがエスケープとして取り除かれる。
fn read_without_r(context : Context, node : @syntax.Node) -> Unit {
  guard context.command_name(node) is Some("read") else { return }
  let command = @ast.SimpleCommand(node)
  let is_zsh = context.options.dialect is Zsh
  let mut is_value = false
  for argument in command.arguments() {
    if is_value {
      is_value = false
      continue
    }
    let text = context.text(argument)
    // `$options` に `-r` が含まれるかどうかは判断できない。
    if text.has_prefix("$") {
      return
    }
    guard text.has_prefix("-") && text != "--" else { break }
    for i in 1..<text.length() {
      match text[i] {
        'r' => return
        // Zsh では、`-q` と `-k` は 1 文字を読み、`-c` と `-l` は補完の情報を読む。
        'q' | 'k' | 'c' | 'l' if is_zsh => return
        'a' | 'i' | 'n' | 'N' | 'p' if is_zsh => ()
        // 残りか次の引数が値になる。
        'a' | 'd' | 'i' | 'n' | 'N' | 'p' | 't' | 'u' => {
          is_value = i + 1 == text.length()
          break
        }
        _ => ()
      }
    }
  }
  guard command.name() is Some(@ast.Word({ start, end, .. })) else { return }
  context.report(
    "SH006",
    Warning,
    start,
    end,
    "`read` without `-r` removes backslashes from the input",
    fixes=[
      {
        title: "Add `-r`",
        safe: false,
        edits: [{ start: end, end, text: " -r", }],
      },
    ],
  )
}
