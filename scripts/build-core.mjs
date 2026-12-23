// MoonBit を JS / Wasm GC にビルドし、成果物を各 dist に配置する。
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";

const root = new URL("../", import.meta.url);
const outputs = [
  ["api", new URL("packages/shfex/dist/", root), "core"],
  ["bench", new URL("benchmarks/dist/", root), "bench"],
];

for (const [, dist] of outputs) {
  rmSync(dist, { recursive: true, force: true });
  mkdirSync(dist, { recursive: true });
}
for (const [target, extension] of [["js", "js"], ["wasm-gc", "wasm"]]) {
  execFileSync("moon", ["build", "--target", target, "--release", "--deny-warn"], {
    cwd: fileURLToPath(root),
    stdio: "inherit",
  });
  for (const [name, dist, output] of outputs) {
    copyFileSync(
      new URL(`_build/${target}/release/build/${name}/${name}.${extension}`, root),
      new URL(`${output}.${extension}`, dist),
    );
  }
}
