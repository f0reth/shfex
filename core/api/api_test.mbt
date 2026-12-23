///|
test "lint resolves the dialect" {
  for
    source, dialect in {
      "echo hi": "bash",
      "#!/bin/sh\n": "posix",
      "#!/bin/sh\n# shellcheck shell=bash\n": "bash",
    } {
    assert_eq(
      @api.lint(source, "{\"filename\":\"a.bash\"}"),
      "{\"dialect\":\"\{dialect}\",\"syntaxValid\":true,\"diagnostics\":[]}",
    )
  }
  // 明示指定は、ソースの記述より優先する。
  assert_eq(
    @api.lint("#!/bin/zsh\n", "{\"dialect\":\"posix\"}"),
    "{\"dialect\":\"posix\",\"syntaxValid\":true,\"diagnostics\":[]}",
  )
}

///|
test "unsupported dialects are not parsed" {
  let diagnostics = "[{\"code\":\"unsupported-dialect\",\"message\":\"unsupported shell dialect: `zsh`\",\"severity\":\"error\",\"range\":{\"start\":{\"line\":0,\"character\":7},\"end\":{\"line\":0,\"character\":10}},\"fixes\":[]}]"
  let source = "#!/bin/zsh\nif `\n"
  assert_eq(
    @api.lint(source, "{}"),
    "{\"dialect\":null,\"syntaxValid\":false,\"diagnostics\":\{diagnostics}}",
  )
  let failure = "{\"ok\":false,\"diagnostics\":\{diagnostics}}"
  assert_eq(@api.format(source, "{}"), failure)
  assert_eq(@api.fix(source, "{}"), failure)
}

///|
test "syntax errors and lint results are sorted by position" {
  json_inspect(@json.parse(@api.lint("echo $a\r\n`b`;; $c", "{}")), content={
    "dialect": "bash",
    "syntaxValid": false,
    "diagnostics": [
      {
        "code": "SH001",
        "message": "`$a` is unquoted and undergoes word splitting and globbing",
        "severity": "warning",
        "range": {
          "start": { "line": 0, "character": 5 },
          "end": { "line": 0, "character": 7 },
        },
        "fixes": [
          {
            "title": "Quote the variable",
            "safety": "unsafe",
            "edits": [
              {
                "range": {
                  "start": { "line": 0, "character": 5 },
                  "end": { "line": 0, "character": 5 },
                },
                "newText": "\"",
              },
              {
                "range": {
                  "start": { "line": 0, "character": 7 },
                  "end": { "line": 0, "character": 7 },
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
          "start": { "line": 1, "character": 0 },
          "end": { "line": 1, "character": 3 },
        },
        "fixes": [
          {
            "title": "Replace the backticks with `$(...)`",
            "safety": "safe",
            "edits": [
              {
                "range": {
                  "start": { "line": 1, "character": 0 },
                  "end": { "line": 1, "character": 1 },
                },
                "newText": "$(",
              },
              {
                "range": {
                  "start": { "line": 1, "character": 2 },
                  "end": { "line": 1, "character": 3 },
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
          "start": { "line": 1, "character": 3 },
          "end": { "line": 1, "character": 5 },
        },
        "fixes": [],
      },
    ],
  })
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
test "format and fix return the source unchanged" {
  assert_eq(
    @api.format("echo \"é\"\n", "{}"),
    "{\"ok\":true,\"output\":\"echo \\\"é\\\"\\n\",\"changed\":false}",
  )
  assert_eq(
    @api.fix("echo\r\n", "{}"),
    "{\"ok\":true,\"output\":\"echo\\r\\n\",\"appliedCount\":0,\"remaining\":[]}",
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
    "{\"error\":\"dialect must be \\\"auto\\\", \\\"posix\\\" or \\\"bash\\\": \\\"fish\\\"\"}",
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
      "{\"dialect\":null}": "dialect must be \"auto\", \"posix\" or \"bash\": null",
      "{\"filename\":42}": "filename must be a string",
      "{\"rules\":[]}": "rules must be an object",
      "{\"rules\":{\"select\":2}}": "rules.select must be an array of strings",
      "{\"rules\":{\"ignore\":[\"SH001\",1]}}": "rules.ignore must be an array of strings",
    } {
    assert_eq(@api.lint("", options), error(message))
    assert_eq(@api.fix("", options), error(message))
  }
  assert_eq(
    @api.fix("", "{\"unsafeFixes\":\"false\"}"),
    error("unsafeFixes must be a boolean"),
  )
  for
    options, message in {
      "{\"filename\":42}": "filename must be a string",
      "{\"indentStyle\":\"tabs\"}": "indentStyle must be \"space\" or \"tab\": \"tabs\"",
      "{\"indentWidth\":\"2\"}": "indentWidth must be a positive integer",
      "{\"indentWidth\":0}": "indentWidth must be a positive integer",
      "{\"indentWidth\":1.5}": "indentWidth must be a positive integer",
      "{\"lineEnding\":\"crlf\"}": "lineEnding must be \"preserve\" or \"lf\": \"crlf\"",
    } {
    assert_eq(@api.format("", options), error(message))
  }
}

///|
test "config requests are validated against the public types" {
  for
    request, message in {
      "{}": "target must be a string",
      "{\"target\":\"/a.sh\"}": "files must be an object",
      "{\"target\":\"/a.sh\",\"files\":{\"/b\":1}}": "files[\"/b\"] must be a string or null",
      "{\"target\":\"/a.sh\",\"files\":{},\"configPath\":null}": "configPath must be a string",
      "{\"target\":\"/a.sh\",\"files\":{},\"editorConfigPaths\":\"/b\"}": "editorConfigPaths must be an array of strings",
      "{\"target\":\"/a.sh\",\"files\":{},\"overrides\":{\"lint\":{\"select\":2}}}": "overrides.lint.select must be an array of strings",
      "{\"target\":\"/a.sh\",\"files\":{},\"editorDefaults\":{\"format\":{\"indentWidth\":-1}}}": "editorDefaults.format.indentWidth must be a positive integer",
    } {
    assert_eq(@api.resolve_config(request), error(message))
  }
}

///|
test "valid options and config requests are accepted" {
  let source_options = "\"dialect\":\"auto\",\"filename\":\"a.sh\""
  let rules = "{\"select\":[\"SH001\"],\"ignore\":[]}"
  let format = "\"indentStyle\":\"space\",\"indentWidth\":4,\"lineEnding\":\"lf\""
  let values = "{\"dialect\":\"posix\",\"lint\":\{rules},\"format\":{\{format}}}"
  assert_eq(
    @api.fix("", "{\{source_options},\"rules\":\{rules},\"unsafeFixes\":true}"),
    @api.fix("", "{}"),
  )
  assert_eq(
    @api.format("", "{\{source_options},\{format}}"),
    @api.format("", "{}"),
  )
  assert_eq(
    @api.resolve_config(
      "{\"target\":\"/a.sh\",\"configPath\":\"/b\",\"editorConfigPaths\":[\"/c\"],\"files\":{\"/b\":\"{}\",\"/c\":null},\"overrides\":\{values},\"editorDefaults\":\{values}}",
    ),
    @api.resolve_config("{\"target\":\"/a.sh\",\"files\":{}}"),
  )
}
