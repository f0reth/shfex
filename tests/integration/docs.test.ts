import { readFileSync, readdirSync } from "node:fs";
import { createEngine } from "shfex";
import { expect, test } from "vitest";

const read = (path: string) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8").replaceAll("\r\n", "\n");
const rules: string[] = JSON.parse(read("packages/shfex/schema.json")).definitions.rules.items.enum;
const engine = await createEngine();

test("every rule has a page", () => {
  expect(readdirSync(new URL("../../docs/rules", import.meta.url)).sort()).toEqual(rules.map((rule) => `${rule}.md`));
});

test.each(rules)("the examples of %s are accurate", (rule) => {
  const page = read(`docs/rules/${rule}.md`);
  expect(page.startsWith(`# ${rule}: `)).toBe(true);
  const example = (heading: string) =>
    page.split(`\n## ${heading}\n`)[1]?.split("\n## ")[0].match(/^```bash\n(.*?)^```$/ms)?.[1];
  const codes = (source: string) => engine.lint(source).diagnostics.map(({ code }) => code);

  const problem = example("Problem")!;
  // CRLF は Markdown では表せない。
  const isCrlf = rule === "SH014";
  expect(codes(isCrlf ? problem.replaceAll("\n", "\r\n") : problem)).toEqual([rule]);
  expect(codes(isCrlf ? problem : example("Fix")!)).toEqual([]);
});

test("the README links to every page", () => {
  const links = read("packages/shfex/README.md").matchAll(/^\| \[(SH\d+)\]\((.*?)\) \|/gm);
  expect([...links].map(([, rule, url]) => [rule, url])).toEqual(
    rules.map((rule) => [rule, `https://github.com/f0reth/shfex/blob/main/docs/rules/${rule}.md`]),
  );
});

test("a CR written as data survives formatting", () => {
  const source = /^```sh\n(.*?)^```$/ms.exec(read("docs/rules/SH014.md"))![1]!;
  for (const dialect of ["posix", "bash", "zsh"] as const) {
    expect(engine.format(source, { dialect })).toEqual({ ok: true, output: source, changed: false });
    expect(engine.lint(source, { dialect }).diagnostics).toEqual([]);
  }
});
