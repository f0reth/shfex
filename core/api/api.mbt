///|
/// JS / Wasm GC 共通の FFI 境界。引数と戻り値はすべて JSON 文字列。
///
/// Phase 1 では境界の検証だけを目的とし、解析・整形・設定の解釈は行わない。
/// 呼び出し側の誤りは `{"error": "..."}` で返し、Runtime Layer が例外に変換する。

///|
priv suberror InvalidInput {
  InvalidInput(String)
}

///|
fn respond(run : () -> Json raise InvalidInput) -> String {
  let response = run() catch { InvalidInput(message) => { "error": message } }
  response.stringify()
}

///|
fn parse_object(input : String) -> Map[String, Json] raise InvalidInput {
  let json = @json.parse(input) catch {
    _ => raise InvalidInput("input must be valid JSON")
  }
  guard json is Object(fields) else {
    raise InvalidInput("input must be a JSON object")
  }
  fields
}

///|
/// 省略可能な項目を検証する。`check` の第 2 引数は、エラーメッセージに使う項目の位置。
fn optional(
  fields : Map[String, Json],
  prefix : String,
  key : String,
  check : (Json, String) -> Unit raise InvalidInput,
) -> Unit raise InvalidInput {
  if fields.get(key) is Some(value) {
    check(value, prefix + key)
  }
}

///|
fn check_string(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is String(_) else {
    raise InvalidInput("\{path} must be a string")
  }
}

///|
fn check_boolean(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is (True | False) else {
    raise InvalidInput("\{path} must be a boolean")
  }
}

///|
fn check_positive_integer(
  value : Json,
  path : String,
) -> Unit raise InvalidInput {
  guard value is Number(number, ..) && number >= 1 && number.floor() == number else {
    raise InvalidInput("\{path} must be a positive integer")
  }
}

///|
fn check_strings(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is Array(items) && items.all(item => item is String(_)) else {
    raise InvalidInput("\{path} must be an array of strings")
  }
}

///|
fn check_object(
  value : Json,
  path : String,
) -> Map[String, Json] raise InvalidInput {
  guard value is Object(fields) else {
    raise InvalidInput("\{path} must be an object")
  }
  fields
}

///|
fn check_dialect(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is ("auto" | "posix" | "bash") else {
    raise InvalidInput(
      "\{path} must be \"auto\", \"posix\" or \"bash\": \{value.stringify()}",
    )
  }
}

///|
fn check_indent_style(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is ("space" | "tab") else {
    raise InvalidInput(
      "\{path} must be \"space\" or \"tab\": \{value.stringify()}",
    )
  }
}

///|
fn check_line_ending(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is ("preserve" | "lf") else {
    raise InvalidInput(
      "\{path} must be \"preserve\" or \"lf\": \{value.stringify()}",
    )
  }
}

///|
/// RuleSelection
fn check_rules(value : Json, path : String) -> Unit raise InvalidInput {
  let fields = check_object(value, path)
  optional(fields, "\{path}.", "select", check_strings)
  optional(fields, "\{path}.", "ignore", check_strings)
}

///|
/// FormatOptions と ConfigValues.format に共通する項目。
fn check_format_values(
  fields : Map[String, Json],
  prefix : String,
) -> Unit raise InvalidInput {
  optional(fields, prefix, "indentStyle", check_indent_style)
  optional(fields, prefix, "indentWidth", check_positive_integer)
  optional(fields, prefix, "lineEnding", check_line_ending)
}

///|
/// SourceOptions
fn check_source_options(options : Map[String, Json]) -> Unit raise InvalidInput {
  optional(options, "", "dialect", check_dialect)
  optional(options, "", "filename", check_string)
}

///|
/// LintOptions
fn check_lint_options(options : Map[String, Json]) -> Unit raise InvalidInput {
  check_source_options(options)
  optional(options, "", "rules", check_rules)
}

///|
/// ConfigValues
fn check_config_values(value : Json, path : String) -> Unit raise InvalidInput {
  let fields = check_object(value, path)
  optional(fields, "\{path}.", "dialect", check_dialect)
  optional(fields, "\{path}.", "lint", check_rules)
  optional(fields, "\{path}.", "format", (value, path) => {
    check_format_values(check_object(value, path), "\{path}.")
  })
}

///|
/// ConfigRequest
fn check_config_request(request : Map[String, Json]) -> Unit raise InvalidInput {
  // 必須項目の欠落は、型の誤りと同じエラーにする。
  check_string(request.get("target").unwrap_or(Json::null()), "target")
  let files = check_object(
    request.get("files").unwrap_or(Json::null()),
    "files",
  )
  for path, content in files {
    guard content is (String(_) | Null) else {
      raise InvalidInput(
        "files[\{Json::string(path).stringify()}] must be a string or null",
      )
    }
  }
  optional(request, "", "configPath", check_string)
  optional(request, "", "editorConfigPaths", check_strings)
  optional(request, "", "overrides", check_config_values)
  optional(request, "", "editorDefaults", check_config_values)
}

///|
/// 明示指定された方言を返す。ソースからの判定は Phase 2 で実装し、それまでは既定の Bash とする。
fn resolve_dialect(options : Map[String, Json]) -> String {
  if options.get("dialect") is Some("posix") {
    "posix"
  } else {
    "bash"
  }
}

///|
#export_name("lint")
pub fn lint(_source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_lint_options(options)
    {
      "dialect": resolve_dialect(options),
      "syntaxValid": true,
      "diagnostics": [],
    }
  })
}

///|
#export_name("format")
pub fn format(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_source_options(options)
    check_format_values(options, "")
    { "ok": true, "output": source, "changed": false }
  })
}

///|
#export_name("fix")
pub fn fix(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_lint_options(options)
    optional(options, "", "unsafeFixes", check_boolean)
    { "ok": true, "output": source, "appliedCount": 0, "remaining": [] }
  })
}

///|
#export_name("resolveConfig")
pub fn resolve_config(request : String) -> String {
  respond(() => {
    check_config_request(parse_object(request))
    {
      "status": "resolved",
      "config": {
        "dialect": "auto",
        "rules": {},
        "format": {
          "indentStyle": "tab",
          "indentWidth": 2,
          "lineEnding": "preserve",
        },
        "included": false,
        "excluded": { "lint": false, "format": false },
        "respectGitignore": true,
      },
    }
  })
}
