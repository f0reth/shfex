///|
test "lint resolves the dialect" {
  assert_eq(
    @api.lint("echo hi", "{}"),
    "{\"dialect\":\"bash\",\"syntaxValid\":true,\"diagnostics\":[]}",
  )
  assert_eq(
    @api.lint("echo hi", "{\"dialect\":\"posix\"}"),
    "{\"dialect\":\"posix\",\"syntaxValid\":true,\"diagnostics\":[]}",
  )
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
