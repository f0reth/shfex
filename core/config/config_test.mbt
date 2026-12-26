///|
/// 設定ファイル `/p/shfex.json` を使った、`target` の設定。
fn resolve(
  files : Map[String, String?],
  target~ : String = "/p/a/b.sh",
  config_path~ : String? = Some("/p/shfex.json"),
  overrides~ : @config.Values = @config.Values::empty(),
) -> @config.Resolution {
  @config.resolve({ target, config_path, files, overrides, })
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
      "\{config.dialect} \{list(config.select)} \{list(config.ignore)}\{if config.is_included { " included" } else { "" }}\{excluded}\{if config.respects_gitignore { "" } else { " no-gitignore" }}"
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
  assert_eq(describe(resolve(Map([]), config_path=None)), "auto - -")
  assert_eq(resolve_text("{}"), "auto - -")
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
    #|  "format": { "exclude": ["a/*.sh"] },
    #|}
  assert_eq(
    resolve_text(text),
    "posix SH001,SH002 SH002 included excluded no-gitignore",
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
      "{\"format\":{\"indentStyle\":\"tab\"}}": "unknown key: \"format.indentStyle\"",
      "{\"format\":{\"indentWidth\":2}}": "unknown key: \"format.indentWidth\"",
      "{\"format\":{\"lineEnding\":\"lf\"}}": "unknown key: \"format.lineEnding\"",
      "{\"overrides\":[{\"includes\":[],\"format\":{}}]}": "unknown key: \"overrides[0].format\"",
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
    "{\"dialect\":\"bash\",\"lint\":{\"select\":[\"SH001\"],\"ignore\":[\"SH002\"]}}",
  )
  // glob は、記述した設定ファイルのディレクトリを基準とする。
  files["/p/x/more.json"] = Some(
    "{\"dialect\":\"posix\",\"files\":{\"exclude\":[\"../a/*.sh\"]}}",
  )
  assert_eq(describe(resolve(files)), "posix SH001 SH001 excluded")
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
  assert_eq(describe(resolve(files)), "posix - -")
}

///|
test "overrides are applied in order" {
  let text =
    #|{
    #|  "dialect": "bash",
    #|  "lint": { "ignore": ["SH001"] },
    #|  "overrides": [
    #|    { "includes": ["a/**"], "dialect": "posix", "lint": { "ignore": ["SH002"] } },
    #|    { "includes": ["**/b.sh"], "lint": { "ignore": ["SH003"] } }
    #|  ]
    #|}
  assert_eq(resolve_text(text), "posix - SH003")
  assert_eq(resolve_text(text, target="/p/a/c.sh"), "posix - SH002")
  assert_eq(resolve_text(text, target="/p/c.sh"), "bash - SH001")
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
test "globs with many candidates are matched in a reasonable time" {
  for
    pattern in [
      "*a".repeat(30) + "b",
      "**a".repeat(30) + "b",
      "{a,a}".repeat(30) + "b",
    ] {
    let text = "{\"files\":{\"exclude\":[\"\{pattern}\"]}}"
    assert_eq(resolve_text(text, target="/p/" + "a".repeat(100)), "auto - -")
  }
}

///|
test "CLI options take precedence over the configuration file" {
  let files : Map[String, String?] = {
    "/p/shfex.json": Some(
      "{\"dialect\":\"bash\",\"lint\":{\"ignore\":[\"SH001\"]},\"overrides\":[{\"includes\":[\"a/**\"],\"dialect\":\"zsh\"}]}",
    ),
  }
  let overrides = { ..@config.Values::empty(), dialect: Some("posix"), }
  assert_eq(describe(resolve(files, overrides~)), "posix - SH001")
  assert_eq(describe(resolve(files)), "zsh - SH001")
}
