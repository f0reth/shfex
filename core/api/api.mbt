///|
/// JS / Wasm GC 共通の FFI 境界。引数と戻り値はすべて JSON 文字列。
///
/// 呼び出し側の誤りは `{"error": "..."}`、実装の誤りは `{"internalError": "..."}` で返し、
/// Runtime Layer が例外に変換する。

///|
fn respond(run : () -> Json raise) -> String {
  let response : Json = run() catch {
    @config.InvalidInput(message) => { "error": message }
    @diagnostic.InternalError(message) => { "internalError": message }
    _ => { "internalError": "unexpected error" }
  }
  @config.to_json_text(response)
}

///|
fn parse_object(input : String) -> Map[String, Json] raise @config.InvalidInput {
  let json = @json.parse(input) catch {
    _ => raise @config.InvalidInput("input must be valid JSON")
  }
  guard json is Object(fields) else {
    raise @config.InvalidInput("input must be a JSON object")
  }
  fields
}

///|
priv enum Analysis {
  /// 未対応の方言。ソースは解析しない。
  Unsupported(@diagnostic.Diagnostic)
  /// `is_known` は、方言がオプションかソースの記述で決まったかどうか。
  Analyzed(
    @syntax.Dialect,
    @parser.Parsed,
    is_known~ : Bool,
    filename~ : String?,
  )
}

///|
/// SourceOptions を検証し、方言を決めて解析する。
fn analyze(
  source : String,
  options : Map[String, Json],
) -> Analysis raise @config.InvalidInput {
  let specified = @config.dialect(options, "")
  let filename = @config.optional(options, "", "filename", @config.string)
  let named = filename.bind(@dialect.from_filename)
  let (dialect, is_known) : (@syntax.Dialect, Bool) = match
    specified.bind(@syntax.Dialect::from_name) {
    Some(dialect) => (dialect, true)
    // Bats は、shebang にかかわらず `@test` を変換してから Bash で実行する。
    None if named is Some(Bats) => (Bats, true)
    None =>
      match @dialect.detect(source) {
        Some(Supported(dialect)) => (dialect, true)
        Some(Unsupported(start, end)) =>
          return Unsupported({
            code: "unsupported-dialect",
            message: "unsupported shell dialect: `\{source[start:end]}`",
            severity: Error,
            start,
            end,
            fixes: [],
          })
        // `.bash` のファイルにも、実行するシェルを示す shebang は必要。
        None =>
          match named {
            Some(Zsh) => (Zsh, true)
            Some(dialect) =>
              (
                dialect,
                filename is Some(name) && @dialect.is_startup_file(name),
              )
            None => (Bash, false)
          }
      }
  }
  Analyzed(dialect, @parser.parse(source, dialect), is_known~, filename~)
}

///|
/// `rules` に従って、ルールが有効かどうかを判定する関数を返す。
fn rule_filter(
  options : Map[String, Json],
) -> ((String) -> Bool) raise @config.InvalidInput {
  let rules = @config.optional(options, "", "rules", @config.object).unwrap_or(
    Map([]),
  )
  let { select, ignore, .. } = @config.Values::empty().with_rules(
    rules, "rules.",
  )
  code => {
    (select is None || (select is Some(codes) && codes.contains(code))) &&
    !(ignore is Some(codes) && codes.contains(code))
  }
}

///|
/// パスごとの内容。存在しないファイルは null。
fn file_contents(
  fields : Map[String, Json],
  key : String,
) -> Map[String, String?] raise @config.InvalidInput {
  let files : Map[String, String?] = Map([])
  for
    path, content in @config.object(
      fields.get(key).unwrap_or(Json::null()),
      key,
    ) {
    files[path] = match content {
      String(text) => Some(text)
      Null => None
      _ =>
        raise @config.InvalidInput(
          "\{key}[\{@config.to_json_text(Json::string(path))}] must be a string or null",
        )
    }
  }
  files
}

///|
fn sources(
  options : Map[String, Json],
) -> Map[String, String?] raise @config.InvalidInput {
  if options.contains("sources") {
    file_contents(options, "sources")
  } else {
    Map([])
  }
}

///|
#export_name("lint")
pub fn lint(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    let is_enabled = rule_filter(options)
    let sources = sources(options)
    match analyze(source, options) {
      Unsupported(diagnostic) =>
        {
          "dialect": Json::null(),
          "syntaxValid": false,
          "diagnostics": @diagnostic.to_json([diagnostic], source),
          "missingSources": [],
        }
      Analyzed(dialect, parsed, is_known~, filename~) => {
        let report = @linter.lint(source, parsed, {
          dialect,
          is_dialect_known: is_known,
          is_enabled,
          filename,
          sources,
        })
        {
          "dialect": Json::string(dialect.name()),
          "syntaxValid": Json::boolean(parsed.errors.is_empty()),
          "diagnostics": @diagnostic.to_json(report.diagnostics, source),
          "missingSources": string_array(report.missing_sources),
        }
      }
    }
  })
}

///|
/// ソースを変換せずに診断だけを返す。
fn failure(
  source : String,
  diagnostics : Array[@diagnostic.Diagnostic],
) -> Json {
  { "ok": false, "diagnostics": @diagnostic.to_json(diagnostics, source) }
}

///|
#export_name("format")
pub fn format(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    let values = @config.Values::empty().with_format(options, "")
    match analyze(source, options) {
      Unsupported(diagnostic) => failure(source, [diagnostic])
      Analyzed(_, parsed, ..) if !parsed.errors.is_empty() =>
        failure(source, @linter.syntax_errors(parsed))
      Analyzed(dialect, parsed, ..) => {
        let output = @formatter.format(source, parsed, {
          dialect,
          indent: if values.indent_style is Some("space") {
            " ".repeat(values.indent_width.unwrap_or(2))
          } else {
            "\t"
          },
          converts_to_lf: values.line_ending is Some("lf"),
        }) catch {
          @formatter.ConversionError(errors) =>
            return failure(source, @linter.syntax_errors({ ..parsed, errors, }))
          error => raise error
        }
        {
          "ok": true,
          "output": Json::string(output),
          "changed": Json::boolean(output != source),
        }
      }
    }
  })
}

///|
#export_name("fix")
pub fn fix(source : String, options : String) -> String {
  respond(() => {
    let options = parse_object(options)
    let is_enabled = rule_filter(options)
    let allows_unsafe = @config.optional(
      options, "", "unsafeFixes", @config.boolean,
    ).unwrap_or(false)
    let sources = sources(options)
    match analyze(source, options) {
      Unsupported(diagnostic) => failure(source, [diagnostic])
      Analyzed(_, parsed, ..) if !parsed.errors.is_empty() =>
        failure(source, @linter.syntax_errors(parsed))
      Analyzed(dialect, first, is_known~, filename~) => {
        let options : @linter.Options = {
          dialect,
          is_dialect_known: is_known,
          is_enabled,
          filename,
          sources,
        }
        let { output, applied_count, remaining, } = @fixer.fix(
          source,
          allows_unsafe,
          output => {
            // 最初の解析結果は使い回す。
            let parsed = if output == source {
              first
            } else {
              @parser.parse(output, dialect)
            }
            if parsed.errors.is_empty() {
              Some(@linter.lint(output, parsed, options).diagnostics)
            } else {
              None
            }
          },
        )
        {
          "ok": true,
          "output": Json::string(output),
          "appliedCount": Json::number(applied_count.to_double()),
          "remaining": @diagnostic.to_json(remaining, output),
        }
      }
    }
  })
}

///|
fn config_values(
  request : Map[String, Json],
  key : String,
) -> @config.Values raise @config.InvalidInput {
  match @config.optional(request, "", key, @config.object) {
    Some(fields) => @config.Values::from_json(fields, "\{key}.")
    None => @config.Values::empty()
  }
}

///|
fn config_request(
  request : Map[String, Json],
) -> @config.Request raise @config.InvalidInput {
  // 必須項目の欠落は、型の誤りと同じエラーにする。
  let required = key => request.get(key).unwrap_or(Json::null())
  let target = @config.string(required("target"), "target")
  let files = file_contents(request, "files")
  {
    target,
    config_path: @config.optional(request, "", "configPath", @config.string),
    editor_config_paths: @config.optional(
      request, "", "editorConfigPaths", @config.strings,
    ).unwrap_or([]),
    files,
    overrides: config_values(request, "overrides"),
    editor_defaults: config_values(request, "editorDefaults"),
  }
}

///|
fn string_array(items : Array[String]) -> Json {
  Json::array(items.map(item => Json::string(item)))
}

///|
#export_name("resolveConfig")
pub fn resolve_config(request : String) -> String {
  respond(() => {
    match @config.resolve(config_request(parse_object(request))) {
      Resolved(config) => {
        let rules : Map[String, Json] = Map([])
        if config.select is Some(codes) {
          rules["select"] = string_array(codes)
        }
        if config.ignore is Some(codes) {
          rules["ignore"] = string_array(codes)
        }
        {
          "status": "resolved",
          "config": {
            "dialect": Json::string(config.dialect),
            "rules": Json::object(rules),
            "format": {
              "indentStyle": Json::string(config.indent_style),
              "indentWidth": Json::number(config.indent_width.to_double()),
              "lineEnding": Json::string(config.line_ending),
            },
            "included": Json::boolean(config.is_included),
            "excluded": {
              "lint": Json::boolean(config.is_lint_excluded),
              "format": Json::boolean(config.is_format_excluded),
            },
            "respectGitignore": Json::boolean(config.respects_gitignore),
          },
        }
      }
      NeedsFiles(paths) =>
        { "status": "needs-files", "paths": string_array(paths) }
      Failed(errors) =>
        {
          "status": "error",
          "errors": Json::array(
            errors.map(error => {
              (
                {
                  "path": Json::string(error.path),
                  "message": Json::string(error.message),
                } : Json)
            }),
          ),
        }
    }
  })
}
