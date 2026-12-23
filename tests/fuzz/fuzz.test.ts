import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { expect, test } from "vitest";

const script = fileURLToPath(new URL("./fuzz.mjs", import.meta.url));

test("a short fuzz run finds no problem", { timeout: 60_000 }, () => {
  const { status, stderr } = spawnSync(process.execPath, [script, "--seconds", "3"], {
    encoding: "utf8",
  });
  expect(stderr).toBe("");
  expect(status).toBe(0);
});
