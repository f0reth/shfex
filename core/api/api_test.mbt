///|
test "lint resolves the dialect" {
  for
    source, dialect in {
      "": "bash",
      "#!/bin/sh\n": "posix",
      "#!/bin/sh\n# shellcheck shell=bash\n": "bash",
      "#!/bin/zsh\n": "zsh",
    } {
    assert_eq(
      @api.lint(source, "{\"filename\":\"a.bash\"}"),
      "{\"dialect\":\"\{dialect}\",\"syntaxValid\":true,\"diagnostics\":[],\"missingSources\":[]}",
    )
  }
  // 明示指定は、ソースの記述より優先する。
  assert_eq(
    @api.lint("#!/bin/zsh\n", "{\"dialect\":\"posix\"}"),
    "{\"dialect\":\"posix\",\"syntaxValid\":true,\"diagnostics\":[],\"missingSources\":[]}",
  )
}

///|
test "the name of the file decides the dialect without a shebang" {
  for
    filename, dialect in {
      "a": "bash",
      "zshrc": "bash",
      "a.zsh": "zsh",
      "/a/b.zsh-theme": "zsh",
      "C:/.zshrc": "zsh",
      ".zprofile": "zsh",
      ".bashrc": "bash",
      "a.bats": "bats",
    } {
    let options = "{\"filename\":\"\{filename}\"}"
    let result = @api.lint("", options)
    assert_eq(
      result,
      "{\"dialect\":\"\{dialect}\",\"syntaxValid\":true,\"diagnostics\":[],\"missingSources\":[]}",
    )
    // `.bats` 以外は、shebang を優先する。
    let result = @api.lint("#!/bin/sh\n", options)
    let dialect = if dialect == "bats" { "bats" } else { "posix" }
    assert_true(result.has_prefix("{\"dialect\":\"\{dialect}\""))
  }
}

///|
test "unsupported dialects are not parsed" {
  let diagnostics = "[{\"code\":\"unsupported-dialect\",\"message\":\"unsupported shell dialect: `ksh`\",\"severity\":\"error\",\"range\":{\"start\":{\"line\":0,\"character\":7},\"end\":{\"line\":0,\"character\":10}},\"fixes\":[]}]"
  let source = "#!/bin/ksh\nif `\n"
  assert_eq(
    @api.lint(source, "{}"),
    "{\"dialect\":null,\"syntaxValid\":false,\"diagnostics\":\{diagnostics},\"missingSources\":[]}",
  )
  let failure = "{\"ok\":false,\"diagnostics\":\{diagnostics}}"
  assert_eq(@api.format(source, "{}"), failure)
  assert_eq(@api.fix(source, "{}"), failure)
}

///|
test "syntax errors and lint results are sorted by position" {
  json_inspect(
    @json.parse(
      @api.lint(
        "#!/bin/bash\necho $a\r\n`b` ;; $c", "{\"rules\":{\"ignore\":[\"SH014\"]}}",
      ),
    ),
    content={
      "dialect": "bash",
      "syntaxValid": false,
      "diagnostics": [
        {
          "code": "SH001",
          "message": "`$a` is unquoted and undergoes word splitting and globbing",
          "severity": "warning",
          "range": {
            "start": { "line": 1, "character": 5 },
            "end": { "line": 1, "character": 7 },
          },
          "fixes": [
            {
              "title": "Quote the variable",
              "safety": "unsafe",
              "edits": [
                {
                  "range": {
                    "start": { "line": 1, "character": 5 },
                    "end": { "line": 1, "character": 5 },
                  },
                  "newText": "\"",
                },
                {
                  "range": {
                    "start": { "line": 1, "character": 7 },
                    "end": { "line": 1, "character": 7 },
                  },
                  "newText": "\"",
                },
              ],
            },
          ],
        },
        {
          "code": "SH004",
          "message": "backticks are a legacy form of command substitution; use `$(...)`",
          "severity": "info",
          "range": {
            "start": { "line": 2, "character": 0 },
            "end": { "line": 2, "character": 3 },
          },
          "fixes": [
            {
              "title": "Replace the backticks with `$(...)`",
              "safety": "safe",
              "edits": [
                {
                  "range": {
                    "start": { "line": 2, "character": 0 },
                    "end": { "line": 2, "character": 1 },
                  },
                  "newText": "$(",
                },
                {
                  "range": {
                    "start": { "line": 2, "character": 2 },
                    "end": { "line": 2, "character": 3 },
                  },
                  "newText": ")",
                },
              ],
            },
          ],
        },
        {
          "code": "syntax-error",
          "message": "unexpected `;;`",
          "severity": "error",
          "range": {
            "start": { "line": 2, "character": 4 },
            "end": { "line": 2, "character": 6 },
          },
          "fixes": [],
        },
      ],
      "missingSources": [],
    },
  )
  json_inspect(@json.parse(@api.format("echo $a; fi", "{}")), content={
    "ok": false,
    "diagnostics": [
      {
        "code": "syntax-error",
        "message": "unexpected `fi`",
        "severity": "error",
        "range": {
          "start": { "line": 0, "character": 9 },
          "end": { "line": 0, "character": 11 },
        },
        "fixes": [],
      },
    ],
  })
}

///|
test "rules are selected and ignored" {
  for
    options, codes in {
      "{}": ["SH001", "SH004"],
      "{\"rules\":{\"select\":[\"SH004\"]}}": ["SH004"],
      "{\"rules\":{\"ignore\":[\"SH004\"]}}": ["SH001"],
      "{\"rules\":{\"select\":[\"SH004\"],\"ignore\":[\"SH004\"]}}": [],
    } {
    let output = @api.lint("echo $a `b`", options)
    for code in ["SH001", "SH004"] {
      assert_eq(output.contains(code), codes.contains(code))
    }
  }
}

///|
test "format" {
  assert_eq(
    @api.format("echo  \"é\"", "{}"),
    "{\"ok\":true,\"output\":\"echo \\\"é\\\"\\n\",\"changed\":true}",
  )
  // 改行コードだけの変更も含む。
  assert_eq(
    @api.format("a\r\n", "{}"),
    "{\"ok\":true,\"output\":\"a\\n\",\"changed\":true}",
  )
  assert_eq(
    @api.format("a\n", "{}"),
    "{\"ok\":true,\"output\":\"a\\n\",\"changed\":false}",
  )
}

///|
test "format resolves the dialect and parses after the conversion to LF" {
  assert_eq(
    @api.format("#!/bin/zsh\rif [[ a ]] {\rb  c\r}\r", "{}"),
    "{\"ok\":true,\"output\":\"#!/bin/zsh\\nif [[ a ]] {\\n\\tb c\\n}\\n\",\"changed\":true}",
  )
}

///|
test "format does not change suppressed files" {
  for source in ["a  b\r\nc\rd\r\r\n", "a  b"] {
    let source = "# shfex-ignore-file format\n\{source}"
    assert_eq(
      @api.format(source, "{}"),
      ({ "ok": true, "output": Json::string(source), "changed": false } : Json).stringify(),
    )
  }
}

///|
test "format reports positions in the original source" {
  let failure = (code, message, start, end) => {
    "{\"ok\":false,\"diagnostics\":[{\"code\":\"\{code}\",\"message\":\"\{message}\",\"severity\":\"error\",\"range\":{\"start\":{\"line\":0,\"character\":\{start}},\"end\":{\"line\":0,\"character\":\{end}}},\"fixes\":[]}]}"
  }
  // 行は LF で区切る。
  assert_eq(
    @api.format("a\rfi\r\r\n", "{}"),
    failure("syntax-error", "unexpected `fi`", 2, 4),
  )
  assert_eq(
    @api.format("#!/bin/ksh\ra", "{}"),
    failure("unsupported-dialect", "unsupported shell dialect: `ksh`", 7, 10),
  )
  // 単独の CR も改行になるため、`;` が行頭に来る。
  let result = @api.format("{ a\nb\r; }", "{}")
  assert_true(
    result.contains("\"range\":{\"start\":{\"line\":1,\"character\":2}"),
  )
  // 除いた CR より後ろの位置。
  let result = @api.format("a\r\r\nb; fi\r\n", "{}")
  assert_true(
    result.contains("\"range\":{\"start\":{\"line\":1,\"character\":3}"),
  )
}

///|
test "fix" {
  let source = "#!/bin/sh\r\n[ $a == `b` ]\r\n"
  let result = options => {
    guard @json.parse(@api.fix(source, options))
      is Object(
        {
          "ok": True,
          "output": String(output),
          "appliedCount": Number(count, ..),
          "remaining": Array(remaining),
          ..
        },
      ) else {
      fail("fix must succeed")
    }
    let codes = remaining.map(diagnostic => {
      guard diagnostic is Object({ "code": String(code), .. }) else {
        fail("a code is expected")
      }
      code
    })
    "\{output} \{count} \{codes.join(" ")}"
  }
  assert_eq(result("{}"), "#!/bin/sh\r\n[ $a = $(b) ]\r\n 2 SH014 SH001 SH002")
  assert_eq(
    result("{\"unsafeFixes\":true}"),
    "#!/bin/sh\n[ \"$a\" = \"$(b)\" ]\n 5 ",
  )
  // 無効なルールと抑制された診断は修正しない。
  assert_eq(
    result("{\"unsafeFixes\":true,\"rules\":{\"select\":[\"SH009\"]}}"),
    "#!/bin/sh\r\n[ $a = `b` ]\r\n 1 ",
  )
}

///|
test "invalid input is reported as an error" {
  assert_eq(@api.lint("", "{"), "{\"error\":\"input must be valid JSON\"}")
  assert_eq(
    @api.format("", "[]"),
    "{\"error\":\"input must be a JSON object\"}",
  )
  assert_eq(
    @api.fix("", "{\"dialect\":\"fish\"}"),
    "{\"error\":\"dialect must be \\\"auto\\\", \\\"posix\\\", \\\"bash\\\", \\\"bats\\\" or \\\"zsh\\\": \\\"fish\\\"\"}",
  )
}

///|
fn error(message : String) -> String {
  ({ "error": message } : Json).stringify()
}

///|
test "options are validated against the public types" {
  for
    options, message in {
      "{\"dialect\":null}": "dialect must be \"auto\", \"posix\", \"bash\", \"bats\" or \"zsh\": null",
      "{\"filename\":42}": "filename must be a string",
      "{\"rules\":[]}": "rules must be an object",
      "{\"rules\":{\"select\":2}}": "rules.select must be an array of strings",
      "{\"rules\":{\"ignore\":[\"SH001\",1]}}": "rules.ignore must be an array of strings",
      "{\"rules\":{\"select\":[\"SH999\"]}}": "rules.select contains an unknown rule: \"SH999\"",
    } {
    assert_eq(@api.lint("", options), error(message))
    assert_eq(@api.fix("", options), error(message))
  }
  assert_eq(
    @api.fix("", "{\"unsafeFixes\":\"false\"}"),
    error("unsafeFixes must be a boolean"),
  )
  assert_eq(
    @api.format("", "{\"filename\":42}"),
    error("filename must be a string"),
  )
}

///|
test "config requests are validated against the public types" {
  for
    request, message in {
      "{}": "target must be a string",
      "{\"target\":\"/a.sh\"}": "files must be an object",
      "{\"target\":\"/a.sh\",\"files\":{\"/b\":1}}": "files[\"/b\"] must be a string or null",
      "{\"target\":\"/a.sh\",\"files\":{},\"configPath\":null}": "configPath must be a string",
      "{\"target\":\"/a.sh\",\"files\":{},\"overrides\":{\"lint\":{\"select\":2}}}": "overrides.lint.select must be an array of strings",
    } {
    assert_eq(@api.resolve_config(request), error(message))
  }
}

///|
test "valid options and config requests are accepted" {
  let source_options = "\"dialect\":\"auto\",\"filename\":\"a.sh\""
  let rules = "{\"select\":[\"SH001\"],\"ignore\":[]}"
  let values = "{\"dialect\":\"posix\",\"lint\":\{rules}}"
  assert_eq(
    @api.fix("", "{\{source_options},\"rules\":\{rules},\"unsafeFixes\":true}"),
    @api.fix("", "{}"),
  )
  assert_eq(@api.format("", "{\{source_options}}"), @api.format("", "{}"))
  assert_eq(
    @api.resolve_config(
      "{\"target\":\"/a.sh\",\"files\":{\"/b\":null},\"overrides\":\{values}}",
    ),
    "{\"status\":\"resolved\",\"config\":{\"dialect\":\"posix\",\"rules\":\{rules},\"included\":false,\"excluded\":{\"lint\":false,\"format\":false},\"respectGitignore\":true}}",
  )
}

///|
test "config results" {
  assert_eq(
    @api.resolve_config(
      "{\"target\":\"/a.sh\",\"files\":{},\"configPath\":\"/b\"}",
    ),
    "{\"status\":\"needs-files\",\"paths\":[\"/b\"]}",
  )
  assert_eq(
    @api.resolve_config(
      "{\"target\":\"/a.sh\",\"files\":{\"/b\":null},\"configPath\":\"/b\"}",
    ),
    "{\"status\":\"error\",\"errors\":[{\"path\":\"/b\",\"message\":\"the configuration file does not exist\"}]}",
  )
}
