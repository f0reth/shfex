import { readFileSync } from "node:fs";
import { Ajv } from "ajv";
import { expect, test } from "vitest";
import { createEngine } from "../../packages/shfex/dist/node.js";

const schema = JSON.parse(readFileSync(new URL("../../packages/shfex/schema.json", import.meta.url), "utf8"));
const validate = new Ajv({ strict: false }).compile(schema);
const engine = await createEngine();

function accepts(config: unknown): boolean {
  const files = { "/shfex.json": JSON.stringify(config), "/base.json": "{}" };
  return engine.resolveConfig({ target: "/a.sh", configPath: "/shfex.json", files }).status === "resolved";
}

const format = { indentStyle: "space", indentWidth: 4, lineEnding: "lf" };
const rules = { select: schema.definitions.rules.items.enum, ignore: ["SH015"] };

test.each<[boolean, unknown]>([
  [true, {}],
  [
    true,
    {
      $schema: "./node_modules/shfex/schema.json",
      extends: ["./base.json"],
      dialect: "auto",
      files: { extendInclude: ["a"], exclude: ["b"], respectGitignore: false },
      lint: { ...rules, exclude: ["c"] },
      format: { ...format, exclude: ["d"] },
      overrides: [{ includes: ["e"], dialect: "posix", lint: rules, format }],
    },
  ],
  [true, { extends: "./base.json" }],
  [false, []],
  [false, { unknown: 1 }],
  [false, { $schema: 1 }],
  [false, { extends: [1] }],
  [true, { dialect: "zsh" }],
  [false, { dialect: "fish" }],
  [false, { files: { include: [] } }],
  [false, { files: { respectGitignore: "yes" } }],
  [false, { lint: { select: ["SH999"] } }],
  [false, { lint: { select: "SH001" } }],
  [false, { format: { indentWidth: 0 } }],
  [false, { format: { indentWidth: 1.5 } }],
  [false, { format: { indentWidth: 2147483648 } }],
  [false, { format: { lineEnding: "crlf" } }],
  [false, { overrides: [{}] }],
  [false, { overrides: [{ includes: [], files: {} }] }],
  [false, { overrides: [{ includes: [], lint: { exclude: [] } }] }],
  [false, { overrides: [{ includes: [], format: { exclude: [] } }] }],
])("the schema agrees with the core: %s %j", (valid, config) => {
  expect(accepts(config)).toBe(valid);
  expect(validate(config)).toBe(valid);
});

test("the schema lists every rule", () => {
  const source = readFileSync(new URL("../../core/diagnostic/rules.mbt", import.meta.url), "utf8");
  expect(rules.select).toEqual([...source.matchAll(/"(SH\d+)"/g)].map(([, code]) => code));
});
