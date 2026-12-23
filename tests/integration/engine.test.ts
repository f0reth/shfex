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
  loneSurrogates: "a\ud800b\udc00c",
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

  test("resolves the configuration", () => {
    expect(engine.resolveConfig({ target: "/a.sh", files: {} })).toMatchObject({
      status: "resolved",
      config: { dialect: "auto", format: { indentStyle: "tab", lineEnding: "preserve" } },
    });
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
    Object.values(sources).map((source) => [
      engine.lint(source),
      engine.format(source),
      engine.fix(source),
    ]);
  const [js, wasm] = engines as [Engine, Engine];
  expect([js.backend, wasm.backend]).toEqual(["js", "wasm"]);
  expect(run(wasm)).toEqual(run(js));
});
