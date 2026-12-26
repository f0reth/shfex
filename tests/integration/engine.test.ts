import { createEngine, type Engine } from "shfex";
import { describe, expect, test } from "vitest";
import { fixtures } from "../../benchmarks/fixtures.mjs";
import { cases, zshCases } from "../compatibility/cases.mjs";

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
    expect(engine.fix(source, { rules: { select: [] } })).toEqual({
      ok: true,
      output: source,
      appliedCount: 0,
      remaining: [],
    });
  });

  test("formats sources", () => {
    const source = "{\r\necho  'é 日本語 😀'  \ud800\r\n}\r\n";
    expect(engine.format(source)).toEqual({
      ok: true,
      output: "{\r\n\techo 'é 日本語 😀' \ud800\r\n}\r\n",
      changed: true,
    });
    const options = { indentStyle: "space", indentWidth: 4, lineEnding: "lf" } as const;
    const output = "{\n    echo 'é 日本語 😀' \ud800\n}\n";
    expect(engine.format(source, options)).toEqual({ ok: true, output, changed: true });
    expect(engine.format(output, options)).toEqual({ ok: true, output, changed: false });
  });

  test("applies fixes and reports the remaining diagnostics", () => {
    const source = "#!/bin/sh\n[ $a == `b` ]\n";
    expect(engine.fix(source)).toMatchObject({
      ok: true,
      output: "#!/bin/sh\n[ $a = $(b) ]\n",
      appliedCount: 2,
      remaining: [{ code: "SH001" }, { code: "SH002" }],
    });
    expect(engine.fix(source, { unsafeFixes: true })).toEqual({
      ok: true,
      output: '#!/bin/sh\n[ "$a" = "$(b)" ]\n',
      appliedCount: 4,
      remaining: [],
    });
  });

  test("passes options to the core", () => {
    expect(engine.lint("echo", { dialect: "posix", filename: "日本語.sh" })).toEqual({
      dialect: "posix",
      syntaxValid: true,
      diagnostics: [],
      missingSources: [],
    });
    expect(engine.lint("echo").dialect).toBe("bash");
  });

  test("reports diagnostics with positions and fixes", () => {
    expect(engine.lint("#!/bin/sh\r\necho '😀' $1", { rules: { ignore: ["SH014"] } })).toEqual({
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
      missingSources: [],
    });
  });

  test("asks for sourced files", () => {
    const source = "#!/bin/sh\n. ./lib.sh\necho \"$a\"\n";
    const lint = (sources: Record<string, string | null>) => {
      const { diagnostics, missingSources } = engine.lint(source, { filename: "x/a.sh", sources });
      return [diagnostics.map(({ code }) => code), missingSources];
    };
    expect(lint({})).toEqual([[], ["x/lib.sh"]]);
    expect(lint({ "x/lib.sh": "b=1" })).toEqual([["SH017"], []]);
    expect(lint({ "x/lib.sh": "a=1" })).toEqual([[], []]);
    expect(lint({ "x/lib.sh": null })).toEqual([[], []]);
    expect(engine.fix(source, { filename: "x/a.sh", sources: { "x/lib.sh": "b=1" } })).toMatchObject({
      remaining: [{ code: "SH017" }],
    });
    // ファイル名がなければ、パスを決められない。
    expect(engine.lint(source)).toMatchObject({ diagnostics: [], missingSources: [] });
  });

  test("*.bats is Bats regardless of the shebang", () => {
    const source = '#!/usr/bin/env bash\n@test "a" { b; }\n';
    expect(engine.lint(source, { filename: "a.bats" })).toMatchObject({ dialect: "bats", syntaxValid: true });
    expect(engine.lint(source, { filename: "a.sh" })).toMatchObject({ dialect: "bash", syntaxValid: false });
    expect(engine.lint(source, { filename: "a.bats", dialect: "bash" }).dialect).toBe("bash");
    expect(engine.lint("#!/usr/bin/env bats\n").dialect).toBe("bats");
  });

  test("does not transform invalid or unsupported sources", () => {
    for (const [source, code] of [
      ["if true", "syntax-error"],
      ["#!/bin/ksh\n", "unsupported-dialect"],
    ] as const) {
      const failure = { ok: false, diagnostics: [expect.objectContaining({ code })] };
      expect(engine.format(source)).toEqual(failure);
      expect(engine.fix(source)).toEqual(failure);
    }
    expect(engine.lint("if true").syntaxValid).toBe(false);
    expect(engine.lint("#!/bin/ksh\n").dialect).toBe(null);
  });

  test("resolves the configuration", () => {
    expect(engine.resolveConfig({ target: "/a.sh", files: {} })).toMatchObject({
      status: "resolved",
      config: { dialect: "auto", format: { indentStyle: "tab", lineEnding: "preserve" } },
    });
    const files = { "/shfex.json": '{ "extends": "./base.json" }' };
    const request = { target: "/a.sh", configPath: "/shfex.json" };
    expect(engine.resolveConfig({ ...request, files })).toEqual({
      status: "needs-files",
      paths: ["/base.json"],
    });
    const base = '{ "dialect": "posix" }';
    expect(engine.resolveConfig({ ...request, files: { ...files, "/base.json": base } })).toMatchObject({
      status: "resolved",
      config: { dialect: "posix" },
    });
    expect(engine.resolveConfig({ ...request, files: { ...files, "/base.json": null } })).toMatchObject({
      status: "error",
      errors: [{ path: "/shfex.json" }],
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
    ["unknown rule", (e) => e.fix("", { rules: { ignore: ["SH999"] } }), "unknown rule"],
    ["lineEnding", (e) => e.format("", { lineEnding: "crlf" }), "lineEnding must be"],
    ["indentWidth", (e) => e.format("", { indentWidth: NaN }), "indentWidth must be"],
    ["unsafeFixes", (e) => e.fix("", { unsafeFixes: "false" }), "unsafeFixes must be a boolean"],
    ["sources", (e) => e.lint("", { sources: { a: 1 } }), 'sources["a"] must be a string or null'],
    ["missing files", (e) => e.resolveConfig({ target: "/a.sh" }), "files must be an object"],
  ])("throws a TypeError on invalid input: %s", (_name, call, message) => {
    expect(() => call(engine)).toThrow(TypeError);
    expect(() => call(engine)).toThrow(message);
  });
});

test("backends return the same results", () => {
  const run = (engine: Engine) =>
    [
      ...Object.values(sources),
      ...Object.values(fixtures).map((load) => load()),
      ...cases,
      ...zshCases.map((source) => `# shellcheck shell=zsh\n${source}`),
      "a $b `c`; fi",
      "cd  a\r\nread b # shfex-ignore SH006\r\n",
      "#!/bin/ksh",
      "#!/bin/zsh\nif [[ $a == b ]] { echo ${(f)a} $(b) }",
    ].map((source) => [
      engine.lint(source),
      engine.lint(source, { dialect: "bats", filename: "a", sources: { "x.sh": source } }),
      engine.format(source),
      engine.format(source, { lineEnding: "lf", dialect: "posix" }),
      engine.fix(source),
      engine.fix(source, { unsafeFixes: true }),
    ]);
  const [js, wasm] = engines as [Engine, Engine];
  expect([js.backend, wasm.backend]).toEqual(["js", "wasm"]);
  expect(run(wasm)).toEqual(run(js));
});
