///|
/// JS / Wasm GC 共通の FFI 境界。引数と戻り値はすべて JSON 文字列。
///
/// 整形、修正の適用、設定の解釈は未実装で、`format` と `fix` は入力をそのまま返す。
/// 呼び出し側の誤りは `{"error": "..."}` で返し、Runtime Layer が例外に変換する。

///|
priv suberror InvalidInput {
  InvalidInput(String)
}

///|
fn respond(run : () -> Json raise InvalidInput) -> String {
  let response = run() catch { InvalidInput(message) => { "error": message } }
  to_json_text(response)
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
      "\{path} must be \"auto\", \"posix\" or \"bash\": \{to_json_text(value)}",
    )
  }
}

///|
fn check_indent_style(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is ("space" | "tab") else {
    raise InvalidInput(
      "\{path} must be \"space\" or \"tab\": \{to_json_text(value)}",
    )
  }
}

///|
fn check_line_ending(value : Json, path : String) -> Unit raise InvalidInput {
  guard value is ("preserve" | "lf") else {
    raise InvalidInput(
      "\{path} must be \"preserve\" or \"lf\": \{to_json_text(value)}",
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
        "files[\{to_json_text(Json::string(path))}] must be a string or null",
      )
    }
  }
  optional(request, "", "configPath", check_string)
  optional(request, "", "editorConfigPaths", check_strings)
  optional(request, "", "overrides", check_config_values)
  optional(request, "", "editorDefaults", check_config_values)
}

///|
priv enum Analysis {
  /// 未対応の方言。ソースは解析しない。
  Unsupported(@diagnostic.Diagnostic)
  Analyzed(@syntax.Dialect, @parser.Parsed)
}

///|
fn analyze(source : String, options : Map[String, Json]) -> Analysis {
  let dialect : @syntax.Dialect = match options.get("dialect") {
    Some("posix") => Posix
    Some("bash") => Bash
    _ =>
      match @dialect.detect(source) {
        Supported(dialect) => dialect
        Unsupported(start, end) =>
          return Unsupported({
            code: "unsupported-dialect",
            message: "unsupported shell dialect: `\{source[start:end]}`",
            severity: Error,
            start,
            end,
            fixes: [],
          })
      }
  }
  Analyzed(dialect, @parser.parse(source, dialect))
}

///|
fn syntax_errors(parsed : @parser.Parsed) -> Array[@diagnostic.Diagnostic] {
  parsed.errors.map(error => {
    code: "syntax-error",
    message: error.message,
    severity: Error,
    start: error.start,
    end: error.end,
    fixes: [],
  })
}

///|
/// `rules` に従って、ルールが有効かどうかを判定する関数を返す。
fn rule_filter(options : Map[String, Json]) -> (String) -> Bool {
  let rules : Map[String, Json] = match options.get("rules") {
    Some(Object(rules)) => rules
    _ => Map([])
  }
  let contains = (key : String, code : String) => {
    match rules.get(key) {
      Some(Array(codes)) => Some(codes.contains(Json::string(code)))
      _ => None
    }
  }
  code => {
    contains("select", code).unwrap_or(true) &&
    !contains("ignore", code).unwrap_or(false)
  }
}

///|
/// 構文エラーとルールの診断。開始位置、コードの順に並べる。
fn diagnose(
  source : String,
  parsed : @parser.Parsed,
  dialect : @syntax.Dialect,
  options : Map[String, Json],
) -> Json {
  let diagnostics = syntax_errors(parsed)
  diagnostics.append(
    @linter.lint(source, parsed, dialect, rule_filter(options)),
  )
  diagnostics.sort_by_key(diagnostic => (diagnostic.start, diagnostic.code))
  @diagnostic.to_json(diagnostics, source)
}

///|
#export_name("lint")
pub fn lint(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_lint_options(options)
    match analyze(source, options) {
      Unsupported(diagnostic) =>
        {
          "dialect": Json::null(),
          "syntaxValid": false,
          "diagnostics": @diagnostic.to_json([diagnostic], source),
        }
      Analyzed(dialect, parsed) =>
        {
          "dialect": if dialect is Posix {
            "posix"
          } else {
            "bash"
          },
          "syntaxValid": Json::boolean(parsed.errors.is_empty()),
          "diagnostics": diagnose(source, parsed, dialect, options),
        }
    }
  })
}

///|
/// 構文エラーと未対応の方言では、ソースを変換せずに診断だけを返す。
fn transform(
  source : String,
  options : Map[String, Json],
  run : (@syntax.Dialect, @parser.Parsed) -> Json,
) -> Json {
  let diagnostics = match analyze(source, options) {
    Unsupported(diagnostic) => [diagnostic]
    Analyzed(dialect, parsed) =>
      if parsed.errors.is_empty() {
        return run(dialect, parsed)
      } else {
        syntax_errors(parsed)
      }
  }
  { "ok": false, "diagnostics": @diagnostic.to_json(diagnostics, source) }
}

///|
#export_name("format")
pub fn format(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_source_options(options)
    check_format_values(options, "")
    transform(source, options, (_, _) => {
      "ok": true,
      "output": Json::string(source),
      "changed": false,
    })
  })
}

///|
#export_name("fix")
pub fn fix(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    check_lint_options(options)
    optional(options, "", "unsafeFixes", check_boolean)
    transform(source, options, (dialect, parsed) => {
      "ok": true,
      "output": Json::string(source),
      "appliedCount": 0,
      "remaining": diagnose(source, parsed, dialect, options),
    })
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
