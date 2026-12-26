// 実際の配布物を新規の環境にインストールして確認する。
import { execSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { afterAll, expect, test } from "vitest";

const packageRoot = fileURLToPath(new URL("../../packages/shfex/", import.meta.url));
const plan = readFileSync(new URL("../../plan.md", import.meta.url), "utf8");
const root = mkdtempSync(join(tmpdir(), "shfex-package-"));
afterAll(() => rmSync(root, { recursive: true, force: true }));

const run = (command: string, cwd = root) => execSync(command, { cwd, encoding: "utf8" });

test("the packed package can be installed and run", { timeout: 120_000 }, () => {
  const [packed] = Object.values<any>(JSON.parse(run(`npm pack --json --pack-destination "${root}"`, packageRoot)));
  const files = packed.files.map(({ path }: { path: string }) => path);
  expect(files).toEqual(expect.arrayContaining(["schema.json", "dist/cli.js", "dist/core.js", "dist/core.wasm"]));

  writeFileSync(join(root, "package.json"), "{}");
  run(`npm install --offline --no-audit --no-fund "./${packed.filename}"`);

  // plan.md の 20章の設定例。
  const example = /```jsonc\n([\s\S]*?)```/.exec(plan)![1]!;
  writeFileSync(join(root, "shfex.jsonc"), example);
  const schema = /"\$schema": "(.*?)"/.exec(example)![1]!;
  expect(existsSync(join(root, schema))).toBe(true);

  writeFileSync(join(root, "a.sh"), "#!/bin/sh\nif a\nthen\nb\nfi\n");
  expect(run("npx --no-install shfex check .")).toBe("");
  expect(run("npx --no-install shfex format .")).toBe("a.sh\n");
  expect(readFileSync(join(root, "a.sh"), "utf8")).toBe("#!/bin/sh\nif a; then\n\tb\nfi\n");
});
