///|
/// 設定の解釈（20章）。ファイルは読み込まず、不足していれば呼び出し側に求める。

///|
/// ConfigRequest
pub(all) struct Request {
  target : String
  config_path : String?
  editor_config_paths : Array[String]
  /// 読み込み済みの内容。存在しないファイルは None。
  files : Map[String, String?]
  overrides : Values
  editor_defaults : Values
}

///|
/// ResolvedConfig
pub(all) struct Resolved {
  dialect : String
  select : Array[String]?
  ignore : Array[String]?
  indent_style : String
  indent_width : Int32
  line_ending : String
  is_included : Bool
  is_lint_excluded : Bool
  is_format_excluded : Bool
  respects_gitignore : Bool
}

///|
pub(all) struct ConfigError {
  path : String
  message : String
}

///|
/// ConfigResult
pub(all) enum Resolution {
  Resolved(Resolved)
  NeedsFiles(Array[String])
  Failed(Array[ConfigError])
}

///|
/// 1 つの設定ファイル。None の項目は継承元に従う。
priv struct Config {
  values : Values
  extend_include : Globs?
  exclude : Globs?
  lint_exclude : Globs?
  format_exclude : Globs?
  respects_gitignore : Bool?
  overrides : Array[(Globs, Values)]?
}

///|
let empty_config : Config = {
  values: no_values,
  extend_include: None,
  exclude: None,
  lint_exclude: None,
  format_exclude: None,
  respects_gitignore: None,
  overrides: None,
}

///|
/// `self` にない項目を `base` で補う。配列は連結しない。
fn Config::or(self : Config, base : Config) -> Config {
  {
    values: self.values.or(base.values),
    extend_include: first(self.extend_include, base.extend_include),
    exclude: first(self.exclude, base.exclude),
    lint_exclude: first(self.lint_exclude, base.lint_exclude),
    format_exclude: first(self.format_exclude, base.format_exclude),
    respects_gitignore: first(self.respects_gitignore, base.respects_gitignore),
    overrides: first(self.overrides, base.overrides),
  }
}

///|
/// `path` のオブジェクトに、`allowed` 以外の項目がないことを確認する。
fn check_keys(
  fields : Map[String, Json],
  prefix : String,
  allowed : Array[String],
) -> Unit raise InvalidInput {
  for key, _ in fields {
    guard allowed.contains(key) else {
      raise InvalidInput(
        "unknown key: \{to_json_text(Json::string(prefix + key))}",
      )
    }
  }
}

///|
/// 省略可能なオブジェクト。省略時は空とみなす。
fn section(
  fields : Map[String, Json],
  prefix : String,
  key : String,
  allowed : Array[String],
) -> Map[String, Json] raise InvalidInput {
  let section = optional(fields, prefix, key, object).unwrap_or(Map([]))
  check_keys(section, "\{prefix}\{key}.", allowed)
  section
}

///|
let format_keys : Array[String] = ["indentStyle", "indentWidth", "lineEnding"]

///|
/// 設定ファイルの内容と、`extends` に書かれたパス。
fn decode_config(
  directory : String,
  value : Json,
) -> (Config, Array[String]) raise InvalidInput {
  let fields = object(value, "the configuration")
  check_keys(fields, "", [
    "$schema", "extends", "dialect", "files", "lint", "format", "overrides",
  ])
  ignore(optional(fields, "", "$schema", string))
  let extended = match fields.get("extends") {
    None => []
    Some(String(path)) => [path]
    Some(value) => strings(value, "extends")
  }
  let globs = (value, path) => { directory, patterns: strings(value, path), }
  let files = section(fields, "", "files", [
    "extendInclude", "exclude", "respectGitignore",
  ])
  let lint = section(fields, "", "lint", ["select", "ignore", "exclude"])
  let format = section(fields, "", "format", [..format_keys, "exclude"])
  let overrides = optional(fields, "", "overrides", (value, path) => {
    guard value is Array(items) else {
      raise InvalidInput("\{path} must be an array")
    }
    let overrides = []
    for i, item in items {
      let prefix = "\{path}[\{i}]"
      let fields = object(item, prefix)
      let prefix = "\{prefix}."
      check_keys(fields, prefix, ["includes", "dialect", "lint", "format"])
      ignore(section(fields, prefix, "lint", ["select", "ignore"]))
      ignore(section(fields, prefix, "format", format_keys))
      guard optional(fields, prefix, "includes", globs) is Some(includes) else {
        raise InvalidInput("\{prefix}includes is required")
      }
      overrides.push((includes, Values::from_json(fields, prefix)))
    }
    overrides
  })
  (
    {
      values: Values::from_json(fields, ""),
      extend_include: optional(files, "files.", "extendInclude", globs),
      exclude: optional(files, "files.", "exclude", globs),
      lint_exclude: optional(lint, "lint.", "exclude", globs),
      format_exclude: optional(format, "format.", "exclude", globs),
      respects_gitignore: optional(files, "files.", "respectGitignore", boolean),
      overrides,
    },
    extended,
  )
}

///|
priv struct Loader {
  files : Map[String, String?]
  missing : Array[String]
  errors : Array[ConfigError]
  /// 継承元を反映した設定。複数の設定ファイルから継承されても、1 回だけ解析する。
  loaded : Map[String, Config]
}

///|
/// `path` の内容。まだ読み込まれていなければ記録し、存在しなければ `on_absent` を呼ぶ。
fn Loader::read(
  self : Loader,
  path : String,
  on_absent : () -> Unit,
) -> String? {
  match self.files.get(path) {
    Some(Some(text)) => return Some(text)
    Some(None) => on_absent()
    None => if !self.missing.contains(path) { self.missing.push(path) }
  }
  None
}

///|
/// 継承元を反映した設定。`chain` は、`path` を継承している設定ファイル。
fn Loader::load(self : Loader, path : String, chain : Array[String]) -> Config {
  let fail = (path, message) => self.errors.push({ path, message, })
  if chain.contains(path) {
    fail(chain[chain.length() - 1], "circular `extends`: \{path}")
    return empty_config
  }
  if self.loaded.get(path) is Some(config) {
    return config
  }
  let text = self.read(path, () => {
    match chain.last() {
      Some(parent) => fail(parent, "the extended file does not exist: \{path}")
      None => fail(path, "the configuration file does not exist")
    }
  })
  guard text is Some(text) else { return empty_config }
  let directory = parent(path)
  let (config, extended) = decode_config(directory, parse_jsonc(text)) catch {
    InvalidInput(message) => {
      fail(path, message)
      return empty_config
    }
  }
  let mut base = empty_config
  for parent in extended {
    let parent = resolve_path(directory, parent)
    base = self.load(parent, [..chain, path]).or(base)
  }
  let config = config.or(base)
  self.loaded[path] = config
  config
}

///|
/// 対象に近い順の `.editorconfig`。`root = true` より遠いものは使わない。
fn Loader::load_editor_configs(
  self : Loader,
  paths : Array[String],
) -> Array[EditorConfig] {
  let configs = []
  for path in paths {
    guard self.read(path, () => ()) is Some(text) else { continue }
    let config = EditorConfig::parse(path, text)
    configs.push(config)
    if config.is_root {
      break
    }
  }
  configs
}

///|
pub fn resolve(request : Request) -> Resolution {
  let { target, .. } = request
  let loader = {
    files: request.files,
    missing: [],
    errors: [],
    loaded: Map([]),
  }
  let config = match request.config_path {
    Some(path) => loader.load(path, [])
    None => empty_config
  }
  let editor_configs = loader.load_editor_configs(request.editor_config_paths)
  if !loader.errors.is_empty() {
    return Failed(loader.errors)
  }
  if !loader.missing.is_empty() {
    return NeedsFiles(loader.missing)
  }
  let mut values = config.values
  for entry in config.overrides.unwrap_or([]) {
    if entry.0.matches(target) {
      values = entry.1.or(values)
    }
  }
  let values = request.overrides
    .or(values)
    .or(editor_values(editor_configs, target))
    .or(request.editor_defaults)
  let matches = (globs : Globs?) => {
    globs is Some(globs) && globs.matches(target)
  }
  let is_excluded = matches(config.exclude)
  Resolved({
    dialect: values.dialect.unwrap_or("auto"),
    select: values.select,
    ignore: values.ignore,
    indent_style: values.indent_style.unwrap_or("tab"),
    indent_width: values.indent_width.unwrap_or(2),
    line_ending: values.line_ending.unwrap_or("preserve"),
    is_included: matches(config.extend_include),
    is_lint_excluded: is_excluded || matches(config.lint_exclude),
    is_format_excluded: is_excluded || matches(config.format_exclude),
    respects_gitignore: config.respects_gitignore.unwrap_or(true),
  })
}
