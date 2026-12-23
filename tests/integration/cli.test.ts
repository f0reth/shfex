import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const cli = fileURLToPath(new URL("../../packages/shfex/dist/cli.js", import.meta.url));
const cwd = fileURLToPath(new URL("../fixtures/", import.meta.url));

function run(...args: string[]) {
  const { status, stdout, stderr } = spawnSync(process.execPath, [cli, ...args], {
    cwd,
    encoding: "utf8",
  });
  return { status, stdout, stderr };
}

test("check prints one-based positions and fails on warnings", () => {
  expect(run("check", "lint.sh")).toEqual({
    status: 1,
    stdout: [
      "lint.sh:3:11: error SH009 `==` is not defined for `[` in POSIX sh; use `=`",
      "lint.sh:3:26: warning SH001 `$name` is unquoted and undergoes word splitting and globbing",
      "",
    ].join("\n"),
    stderr: "",
  });
});

test.each([
  ["no diagnostics", ["clean.sh"], 0],
  ["info only", ["info.sh"], 0],
  ["syntax errors", ["syntax-error.sh"], 1],
  ["an unsupported dialect", ["unsupported.sh"], 2],
  ["invalid UTF-8", ["invalid-utf8.sh"], 2],
  ["a missing file", ["missing.sh"], 2],
  ["a directory", ["."], 2],
  ["no files", [], 2],
])("check exits according to the result: %s", (_name, files, status) => {
  expect(run("check", ...files).status).toBe(status);
});

test("the remaining files are checked after an input error", () => {
  const { status, stdout, stderr } = run("check", "missing.sh", "lint.sh");
  expect(status).toBe(2);
  expect(stderr).toContain("missing.sh");
  expect(stdout).toContain("SH009");
});

test("usage", () => {
  expect(run("--version")).toMatchObject({ status: 0, stdout: expect.stringMatching(/^\d+\.\d+\.\d+/) });
  expect(run("--help")).toMatchObject({ status: 0, stdout: expect.stringContaining("Usage") });
  expect(run().status).toBe(2);
  expect(run("format", "clean.sh").status).toBe(2);
  expect(run("check", "--fix", "clean.sh").status).toBe(2);
});
