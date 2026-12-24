import { createEngine, type Engine } from "shfex";
import { describe, expect, test } from "vitest";

const engines = await Promise.all(
  (["js", "wasm"] as const).map((backend) => createEngine({ backend })),
);

const sources = {
  empty: "",
  ascii: 'echo "$name"\n',
  crlf: "echo hi \r\nls\r",
  unicode: "echo 'é 日本語 😀' # e\u0301\n",
  control: "\0\u0001\b\t\u007f\u2028\u2029\\\"/",
  loneSurrogates: "a\ud800b\udc00c\\\ud800",
  loneSurrogatesAfterEscapes: "\\\udc00 ''\n\udc00\t\udc00\u0001\udc00",
  large: "echo 日本語 😀\n".repeat(10_000),
};

describe.each(engines.map((engine) => [engine.backend, engine] as const))("%s", (_, engine) => {
  test.each(Object.entries(sources))("round-trips %s source", (_name, source) => {
    expect(engine.format(source)).toEqual({ ok: true, output: source, changed: false });
    expect(engine.fix(source)).toEqual({
      ok: true,
      output: source,
      appliedCount: 0,
      remaining: [],
    });
  });

  test("passes options to the core", () => {
    expect(engine.lint("echo", { dialect: "posix", filename: "日本語.sh" })).toEqual({
      dialect: "posix",
      syntaxValid: true,
      diagnostics: [],
    });
    expect(engine.lint("echo").dialect).toBe("bash");
  });

  test("reports diagnostics with positions and fixes", () => {
    expect(engine.lint("#!/bin/sh\r\necho '😀' $a")).toEqual({
      dialect: "posix",
      syntaxValid: true,
      diagnostics: [
        {
          code: "SH001",
          message: expect.any(String),
          severity: "warning",
          range: { start: { line: 1, character: 10 }, end: { line: 1, character: 12 } },
          fixes: [
            {
              title: expect.any(String),
              safety: "unsafe",
              edits: [
                {
                  range: { start: { line: 1, character: 10 }, end: { line: 1, character: 10 } },
                  newText: '"',
                },
                {
                  range: { start: { line: 1, character: 12 }, end: { line: 1, character: 12 } },
                  newText: '"',
                },
              ],
            },
          ],
        },
      ],
    });
  });

  test("does not transform invalid or unsupported sources", () => {
    for (const [source, code] of [
      ["if true", "syntax-error"],
      ["#!/bin/zsh\n", "unsupported-dialect"],
    ] as const) {
      const failure = { ok: false, diagnostics: [expect.objectContaining({ code })] };
      expect(engine.format(source)).toEqual(failure);
      expect(engine.fix(source)).toEqual(failure);
    }
    expect(engine.lint("if true").syntaxValid).toBe(false);
    expect(engine.lint("#!/bin/zsh\n").dialect).toBe(null);
  });

  test("resolves the configuration", () => {
    expect(engine.resolveConfig({ target: "/a.sh", files: {} })).toMatchObject({
      status: "resolved",
      config: { dialect: "auto", format: { indentStyle: "tab", lineEnding: "preserve" } },
    });
  });

  test.each([
    ["high surrogate", "a\ud800"],
    ["low surrogate", "\udc00a"],
    ["reversed pair", "\udc00\ud800"],
    ["surrogate after a backslash", "\\\ud800"],
    ["surrogate pair", "😀"],
    ["text that looks like an escape", "\\ud800"],
  ])("passes strings to the core unchanged: %s", (_name, text) => {
    expect(engine.lint("", { filename: text }).syntaxValid).toBe(true);
    expect(engine.resolveConfig({ target: text, files: { [text]: text } }).status).toBe("resolved");
    // エラーメッセージは、受け取った値とキーを JSON の文字列で含む。
    const quoted = `"${text.replaceAll("\\", "\\\\")}"`;
    expect(() => engine.lint("", { dialect: text as any })).toThrow(`: ${quoted}`);
    expect(() => engine.resolveConfig({ target: "", files: { [text]: 1 as any } })).toThrow(
      `files[${quoted}] must be`,
    );
  });

  // `JSON.rawJSON` は、エスケープの表記をそのまま出力する。
  test.each([
    ["lowercase then uppercase", "\\ud800\\uDC00"],
    ["uppercase then lowercase", "\\uD800\\udc00"],
    ["lone uppercase", "\\uD800"],
  ])("accepts surrogate escapes in any case: %s", (_name, escaped) => {
    const metadata = (JSON as any).rawJSON(`"${escaped}"`);
    const options = { filename: "a.sh", metadata } as any;
    expect(engine.lint("", options).syntaxValid).toBe(true);
  });

  test.each<[string, (engine: any) => unknown, string]>([
    ["non-string source", (e) => e.format(42), "source must be a string"],
    ["missing source", (e) => e.format(), "source must be a string"],
    ["missing request", (e) => e.resolveConfig(), "input must be a JSON object"],
    ["function options", (e) => e.lint("", () => {}), "input must be a JSON object"],
    ["null options", (e) => e.lint("", null), "input must be a JSON object"],
    ["dialect", (e) => e.lint("", { dialect: "fish" }), "dialect must be"],
    ["filename", (e) => e.lint("", { filename: 42 }), "filename must be a string"],
    ["rules", (e) => e.lint("", { rules: { select: 2 } }), "rules.select must be"],
    ["lineEnding", (e) => e.format("", { lineEnding: "crlf" }), "lineEnding must be"],
    ["indentWidth", (e) => e.format("", { indentWidth: NaN }), "indentWidth must be"],
    ["unsafeFixes", (e) => e.fix("", { unsafeFixes: "false" }), "unsafeFixes must be a boolean"],
    ["missing files", (e) => e.resolveConfig({ target: "/a.sh" }), "files must be an object"],
  ])("throws a TypeError on invalid input: %s", (_name, call, message) => {
    expect(() => call(engine)).toThrow(TypeError);
    expect(() => call(engine)).toThrow(message);
  });
});

test("backends return the same results", () => {
  const run = (engine: Engine) =>
    [...Object.values(sources), "a $b `c`; fi", "[[ $a", "#!/bin/zsh"].map((source) => [
      engine.lint(source),
      engine.format(source),
      engine.fix(source),
    ]);
  const [js, wasm] = engines as [Engine, Engine];
  expect([js.backend, wasm.backend]).toEqual(["js", "wasm"]);
  expect(run(wasm)).toEqual(run(js));
});
