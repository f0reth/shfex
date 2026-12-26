///|
/// 設定ファイル `/p/shfex.json` を使った、`target` の設定。
fn resolve(
  files : Map[String, String?],
  target~ : String = "/p/a/b.sh",
  config_path~ : String? = Some("/p/shfex.json"),
  editor_config_paths~ : Array[String] = [],
  overrides~ : @config.Values = @config.Values::empty(),
  editor_defaults~ : @config.Values = @config.Values::empty(),
) -> @config.Resolution {
  @config.resolve({
    target,
    config_path,
    editor_config_paths,
    files,
    overrides,
    editor_defaults,
  })
}

///|
fn describe(resolution : @config.Resolution) -> String {
  match resolution {
    Resolved(config) => {
      let list = (codes : Array[String]?) => {
        codes.map(codes => codes.join(",")).unwrap_or("-")
      }
      let excluded = match
        (config.is_lint_excluded, config.is_format_excluded) {
        (true, true) => " excluded"
        (true, false) => " lint-excluded"
        (false, true) => " format-excluded"
        _ => ""
      }
      "\{config.dialect} \{list(config.select)} \{list(config.ignore)} \{config.indent_style} \{config.indent_width} \{config.line_ending}\{if config.is_included { " included" } else { "" }}\{excluded}\{if config.respects_gitignore { "" } else { " no-gitignore" }}"
    }
    NeedsFiles(paths) => "needs \{paths.join(" ")}"
    Failed(errors) =>
      errors.map(error => "\{error.path}: \{error.message}").join("\n")
  }
}

///|
fn resolve_text(text : String, target~ : String = "/p/a/b.sh") -> String {
  describe(resolve({ "/p/shfex.json": Some(text) }, target~))
}

///|
test "defaults" {
  assert_eq(
    describe(resolve(Map([]), config_path=None)),
    "auto - - tab 2 preserve",
  )
  assert_eq(resolve_text("{}"), "auto - - tab 2 preserve")
}

///|
test "all values" {
  let text =
    #|{
    #|  // コメント
    #|  "$schema": "./node_modules/shfex/schema.json", /* "x": 1 */
    #|  "dialect": "posix",
    #|  "files": { "extendInclude": ["a/b.sh"], "exclude": [], "respectGitignore": false },
    #|  "lint": { "select": ["SH001", "SH002"], "ignore": ["SH002",], "exclude": ["a/**"] },
    #|  "format": { "indentStyle": "space", "indentWidth": 4, "lineEnding": "lf" },
    #|}
  assert_eq(
    resolve_text(text),
    "posix SH001,SH002 SH002 space 4 lf included lint-excluded no-gitignore",
  )
}

///|
test "invalid values" {
  for
    text, message in {
      "[]": "the configuration must be an object",
      "{\"a\":1}": "unknown key: \"a\"",
      "{\"lint\":{\"a\":1}}": "unknown key: \"lint.a\"",
      "{\"dialect\":\"ksh\"}": "dialect must be \"auto\", \"posix\", \"bash\", \"bats\" or \"zsh\": \"ksh\"",
      "{\"$schema\":1}": "$schema must be a string",
      "{\"extends\":1}": "extends must be an array of strings",
      "{\"lint\":{\"ignore\":[\"SH999\"]}}": "lint.ignore contains an unknown rule: \"SH999\"",
      "{\"format\":{\"indentWidth\":0}}": "format.indentWidth must be a positive integer",
      "{\"files\":{\"respectGitignore\":1}}": "files.respectGitignore must be a boolean",
      "{\"overrides\":{}}": "overrides must be an array",
      "{\"overrides\":[{}]}": "overrides[0].includes is required",
      "{\"overrides\":[{\"includes\":[],\"files\":{}}]}": "unknown key: \"overrides[0].files\"",
      "{\"overrides\":[{\"includes\":[],\"lint\":{\"exclude\":[]}}]}": "unknown key: \"overrides[0].lint.exclude\"",
    } {
    assert_eq(resolve_text(text), "/p/shfex.json: \{message}")
  }
  for
    text in [
      "", "{", "{,}", "{\"extends\":[,]}", "{\"extends\":[\"a\",,]}", "{\"dialect\":\"posix\",\"dialect\":\"bash\"}",
    ] {
    assert_true(resolve_text(text).has_prefix("/p/shfex.json: invalid JSON: "))
  }
}

///|
test "the parent of a drive root is itself" {
  assert_eq(
    describe(
      resolve(
        { "C:/shfex.json": Some("{\"extends\":\"../../x.json\"}") },
        target="C:/a.sh",
        config_path=Some("C:/shfex.json"),
      ),
    ),
    "needs C:/x.json",
  )
}

///|
test "extends" {
  let files : Map[String, String?] = {
    "/p/shfex.json": Some(
      "{\"extends\":[\"../base.json\",\"./x/more.json\"],\"lint\":{\"ignore\":[\"SH001\"]}}",
    ),
  }
  // 不足するファイルをまとめて求める。
  assert_eq(describe(resolve(files)), "needs /base.json /p/x/more.json")
  files["/base.json"] = Some(
    "{\"dialect\":\"bash\",\"lint\":{\"select\":[\"SH001\"],\"ignore\":[\"SH002\"]},\"format\":{\"indentWidth\":8}}",
  )
  // glob は、記述した設定ファイルのディレクトリを基準とする。
  files["/p/x/more.json"] = Some(
    "{\"dialect\":\"posix\",\"files\":{\"exclude\":[\"../a/*.sh\"]}}",
  )
  assert_eq(
    describe(resolve(files)),
    "posix SH001 SH001 tab 8 preserve excluded",
  )
  files["/base.json"] = None
  assert_eq(
    describe(resolve(files)),
    "/p/shfex.json: the extended file does not exist: /base.json",
  )
  files["/base.json"] = Some("{\"extends\":\"p/shfex.json\"}")
  assert_eq(
    describe(resolve(files)),
    "/base.json: circular `extends`: /p/shfex.json",
  )
  assert_eq(
    describe(resolve({ "/p/shfex.json": None })),
    "/p/shfex.json: the configuration file does not exist",
  )
}

///|
test "a configuration extended many times is loaded once" {
  let files : Map[String, String?] = {
    "/p/shfex.json": Some("{\"extends\":[\"0.json\",\"0.json\"]}"),
    "/p/40.json": Some("{\"dialect\":\"posix\"}"),
  }
  for i in 0..<40 {
    let next = "\"\{i + 1}.json\""
    files["/p/\{i}.json"] = Some("{\"extends\":[\{next},\{next}]}")
  }
  assert_eq(describe(resolve(files)), "posix - - tab 2 preserve")
}

///|
test "overrides are applied in order" {
  let text =
    #|{
    #|  "dialect": "bash",
    #|  "lint": { "ignore": ["SH001"] },
    #|  "overrides": [
    #|    { "includes": ["a/**"], "dialect": "posix", "lint": { "ignore": ["SH002"] } },
    #|    { "includes": ["**/b.sh"], "lint": { "ignore": ["SH003"] }, "format": { "indentStyle": "space" } }
    #|  ]
    #|}
  assert_eq(resolve_text(text), "posix - SH003 space 2 preserve")
  assert_eq(
    resolve_text(text, target="/p/a/c.sh"),
    "posix - SH002 tab 2 preserve",
  )
  assert_eq(resolve_text(text, target="/p/c.sh"), "bash - SH001 tab 2 preserve")
}

///|
test "globs" {
  for
    entry in [
      ("*.sh", "/p/a.sh", true),
      ("*.sh", "/p/a/b.sh", false),
      ("**/*.sh", "/p/a.sh", true),
      ("**/*.sh", "/p/a/b/c.sh", true),
      ("a/**", "/p/a/b/c", true),
      ("a/**", "/p/ab/c", false),
      ("a/**/b", "/p/a/b", true),
      ("./a?", "/p/ab", true),
      ("a?b", "/p/a/b", false),
      ("[a-c]x", "/p/bx", true),
      ("[!a-c]x", "/p/bx", false),
      ("*.{sh,bash}", "/p/a.bash", true),
      ("a{b,c{d,e}}", "/p/ace", true),
      ("\\*", "/p/a", false),
      ("a", "/q/a", false),
      ("../q/a", "/q/a", true),
    ] {
    let (pattern, target, expected) = entry
    let text = "{\"files\":{\"exclude\":[\{pattern.escape()}]}}"
    assert_eq(
      resolve_text(text, target~).has_suffix("excluded"),
      expected,
      msg="\{pattern} \{target}",
    )
  }
}

///|
/// `/p/a/.editorconfig` と `/p/.editorconfig` を使った設定。
fn resolve_editor(near : String, far : String) -> String {
  describe(
    resolve(
      { "/p/a/.editorconfig": Some(near), "/p/.editorconfig": Some(far) },
      config_path=None,
      editor_config_paths=["/p/a/.editorconfig", "/p/.editorconfig"],
    ),
  )
}

///|
test "globs with many candidates are matched in a reasonable time" {
  for
    pattern in [
      "*a".repeat(30) + "b",
      "**a".repeat(30) + "b",
      "{a,a}".repeat(30) + "b",
    ] {
    let text = "{\"files\":{\"exclude\":[\"\{pattern}\"]}}"
    assert_eq(
      resolve_text(text, target="/p/" + "a".repeat(100)),
      "auto - - tab 2 preserve",
    )
  }
}

///|
test "editorconfig" {
  for
    entry in [
      ("[*]\nindent_style = space\nindent_size = 4", "", "space 4 preserve"),
      ("", "[*.{sh,bash}]\r\nIndent_Style=SPACE\r\n", "space 2 preserve"),
      (
        "[*.py]\nindent_style=space", "[a/*.sh]\nindent_size=3", "tab 3 preserve",
      ),
      ("[*]\nindent_size=tab\ntab_width=8", "", "tab 8 preserve"),
      // 近いファイルと、後ろのセクションを優先する。
      (
        "[*]\nindent_size=4\n[b.sh]\nindent_size=6", "[*]\nindent_size=8", "tab 6 preserve",
      ),
      ("root=true", "[*]\nindent_size=8", "tab 2 preserve"),
      (
        "[b{1..3}.sh]\nindent_size=8", "[b[a-c].sh]\nindent_size=8", "tab 2 preserve",
      ),
      ("# x\n; y\n[*]\nend_of_line = lf", "", "tab 2 lf"),
      // 対応しない値は無視するが、遠いファイルの値も使わない。
      ("[*]\nend_of_line=crlf", "[*]\nend_of_line=lf", "tab 2 preserve"),
      ("[*]\nend_of_line=cr\nindent_size=x", "", "tab 2 preserve"),
    ] {
    let (near, far, expected) = entry
    assert_eq(resolve_editor(near, far), "auto - - \{expected}", msg=near)
  }
  // 存在しないファイルは無視し、`root` より遠いファイルは求めない。
  let paths = ["/p/a/.editorconfig", "/p/.editorconfig"]
  assert_eq(
    describe(
      resolve(
        { "/p/a/.editorconfig": None },
        config_path=None,
        editor_config_paths=paths,
      ),
    ),
    "needs /p/.editorconfig",
  )
  assert_eq(
    describe(
      resolve(
        { "/p/a/.editorconfig": Some("root = true") },
        config_path=None,
        editor_config_paths=paths,
      ),
    ),
    "auto - - tab 2 preserve",
  )
}

///|
test "precedence of the line ending and the indentation" {
  let values = (width, line_ending) => {
    ..@config.Values::empty(),
    indent_width: Some(width),
    line_ending,
  }
  let all : Map[String, String?] = {
    "/p/shfex.json": Some(
      "{\"format\":{\"indentWidth\":3,\"lineEnding\":\"preserve\"}}",
    ),
    "/p/.editorconfig": Some("[*]\nindent_size=4\nend_of_line=lf"),
  }
  let editor_config_paths = ["/p/.editorconfig"]
  let editor_defaults = values(5, None)
  assert_eq(
    describe(
      resolve(
        all,
        editor_config_paths~,
        editor_defaults~,
        overrides=values(6, Some("lf")),
      ),
    ),
    "auto - - tab 6 lf",
  )
  assert_eq(
    describe(resolve(all, editor_config_paths~, editor_defaults~)),
    "auto - - tab 3 preserve",
  )
  assert_eq(
    describe(
      resolve(all, config_path=None, editor_config_paths~, editor_defaults~),
    ),
    "auto - - tab 4 lf",
  )
  assert_eq(
    describe(resolve(all, config_path=None, editor_defaults~)),
    "auto - - tab 5 preserve",
  )
}
