///|
/// `.editorconfig` のうち、整形に関係する項目。

///|
priv struct EditorConfig {
  directory : String
  is_root : Bool
  /// セクションの glob と、その項目。
  sections : Array[(String, Map[String, String])]
}

///|
fn EditorConfig::parse(path : String, text : String) -> EditorConfig {
  let sections = []
  let mut is_root = false
  for line in text.split("\n") {
    let line = line.trim(chars=" \t\r\u{FEFF}")
    if line.is_empty() || line.has_prefix("#") || line.has_prefix(";") {
      continue
    }
    if line.has_prefix("[") && line.has_suffix("]") {
      sections.push((line[1:line.length() - 1].to_owned(), Map([])))
    } else if line.split_once("=") is Some((key, value)) {
      let key = key.trim(chars=" \t").to_lower().to_owned()
      let value = value.trim(chars=" \t").to_lower().to_owned()
      match sections.last() {
        Some((_, properties)) => properties[key] = value
        None => if key == "root" { is_root = value == "true" }
      }
    }
  }
  { directory: parent(path), is_root, sections, }
}

///|
/// `/` を含まないパターンは、下位のどのディレクトリのファイル名にも一致する。
fn EditorConfig::matches(
  self : EditorConfig,
  pattern : String,
  target : String,
) -> Bool {
  guard target.strip_prefix("\{self.directory}/") is Some(path) else {
    return false
  }
  if pattern.contains("/") {
    glob(pattern.strip_prefix("/").unwrap_or(pattern), path)
  } else {
    glob("**/\{pattern}", path)
  }
}

///|
/// 対象に近い順の `.editorconfig` から、`target` に適用する値を決める。
fn editor_values(configs : Array[EditorConfig], target : String) -> Values {
  let properties : Map[String, String] = Map([])
  for config in configs.rev_iter() {
    for section in config.sections {
      if config.matches(section.0, target) {
        for key, value in section.1 {
          properties[key] = value
        }
      }
    }
  }
  let width = key => {
    match properties.get(key) {
      Some(value) =>
        match parse_integer(value) {
          Some(width) if width >= 1 => Some(width)
          _ => None
        }
      None => None
    }
  }
  {
    ..no_values,
    indent_style: match properties.get("indent_style") {
      Some("tab" | "space" as style) => Some(style)
      _ => None
    },
    // `indent_size = tab` は `tab_width` に従う。
    indent_width: first(width("indent_size"), width("tab_width")),
    // `crlf` と `cr` には対応しない。
    line_ending: if properties.get("end_of_line") is Some("lf") {
      Some("lf")
    } else {
      None
    },
  }
}
