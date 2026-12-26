///|
/// 設定ファイルと API で共通の項目と、その検証。

///|
/// 利用者が渡した値の誤り。
pub(all) suberror InvalidInput {
  InvalidInput(String)
}

///|
/// ConfigValues。None の項目は下位の指定に従う。
pub(all) struct Values {
  dialect : String?
  select : Array[String]?
  ignore : Array[String]?
  indent_style : String?
  indent_width : Int32?
  line_ending : String?
}

///|
let no_values : Values = {
  dialect: None,
  select: None,
  ignore: None,
  indent_style: None,
  indent_width: None,
  line_ending: None,
}

///|
/// `self` にない項目を `lower` で補う。
fn Values::or(self : Values, lower : Values) -> Values {
  {
    dialect: first(self.dialect, lower.dialect),
    select: first(self.select, lower.select),
    ignore: first(self.ignore, lower.ignore),
    indent_style: first(self.indent_style, lower.indent_style),
    indent_width: first(self.indent_width, lower.indent_width),
    line_ending: first(self.line_ending, lower.line_ending),
  }
}

///|
fn[T] first(value : T?, fallback : T?) -> T? {
  if value is None {
    fallback
  } else {
    value
  }
}

///|
/// 省略可能な項目。`decode` の第 2 引数は、エラーメッセージに使う項目の位置。
pub fn[T] optional(
  fields : Map[String, Json],
  prefix : String,
  key : String,
  decode : (Json, String) -> T raise InvalidInput,
) -> T? raise InvalidInput {
  match fields.get(key) {
    Some(value) => Some(decode(value, prefix + key))
    None => None
  }
}

///|
pub fn string(value : Json, path : String) -> String raise InvalidInput {
  guard value is String(text) else {
    raise InvalidInput("\{path} must be a string")
  }
  text
}

///|
pub fn boolean(value : Json, path : String) -> Bool raise InvalidInput {
  match value {
    True => true
    False => false
    _ => raise InvalidInput("\{path} must be a boolean")
  }
}

///|
pub fn strings(value : Json, path : String) -> Array[String] raise InvalidInput {
  guard value is Array(items) && items.all(item => item is String(_)) else {
    raise InvalidInput("\{path} must be an array of strings")
  }
  items.map(item => string(item, path))
}

///|
pub fn object(
  value : Json,
  path : String,
) -> Map[String, Json] raise InvalidInput {
  guard value is Object(fields) else {
    raise InvalidInput("\{path} must be an object")
  }
  fields
}

///|
fn positive_integer(value : Json, path : String) -> Int32 raise InvalidInput {
  guard value is Number(number, ..) &&
    number >= 1 &&
    number <= 2147483647.0 &&
    number.floor() == number else {
    raise InvalidInput("\{path} must be a positive integer")
  }
  number.to_int()
}

///|
/// 2 つ以上の選択肢のうちの 1 つ。
fn choice(
  options : Array[String],
) -> (Json, String) -> String raise InvalidInput {
  (value, path) => {
    if value is String(text) && options.contains(text) {
      return text
    }
    let quoted = options.map(option => "\"\{option}\"")
    let last = quoted.unsafe_pop()
    raise InvalidInput(
      "\{path} must be \{quoted.join(", ")} or \{last}: \{to_json_text(value)}",
    )
  }
}

///|
fn rules(value : Json, path : String) -> Array[String] raise InvalidInput {
  let codes = strings(value, path)
  for code in codes {
    guard @diagnostic.rule_codes.contains(code) else {
      raise InvalidInput(
        "\{path} contains an unknown rule: \{to_json_text(Json::string(code))}",
      )
    }
  }
  codes
}

///|
pub fn dialect(
  fields : Map[String, Json],
  prefix : String,
) -> String? raise InvalidInput {
  optional(
    fields,
    prefix,
    "dialect",
    choice(["auto", "posix", "bash", "bats", "zsh"]),
  )
}

///|
/// `select` と `ignore` を `values` に加える。
pub fn Values::with_rules(
  self : Values,
  fields : Map[String, Json],
  prefix : String,
) -> Values raise InvalidInput {
  {
    ..self,
    select: optional(fields, prefix, "select", rules),
    ignore: optional(fields, prefix, "ignore", rules),
  }
}

///|
/// 整形の項目を `values` に加える。
pub fn Values::with_format(
  self : Values,
  fields : Map[String, Json],
  prefix : String,
) -> Values raise InvalidInput {
  {
    ..self,
    indent_style: optional(
      fields,
      prefix,
      "indentStyle",
      choice(["space", "tab"]),
    ),
    indent_width: optional(fields, prefix, "indentWidth", positive_integer),
    line_ending: optional(
      fields,
      prefix,
      "lineEnding",
      choice(["preserve", "lf"]),
    ),
  }
}

///|
/// ConfigValues と同じ構造のオブジェクト。
pub fn Values::from_json(
  fields : Map[String, Json],
  prefix : String,
) -> Values raise InvalidInput {
  let mut values = { ..no_values, dialect: dialect(fields, prefix), }
  if optional(fields, prefix, "lint", object) is Some(lint) {
    values = values.with_rules(lint, "\{prefix}lint.")
  }
  if optional(fields, prefix, "format", object) is Some(format) {
    values = values.with_format(format, "\{prefix}format.")
  }
  values
}

///|
pub fn Values::empty() -> Values {
  no_values
}
