// Playground を、静的なファイルとして packages/playground/dist に出力する。
import { copyFileSync, mkdirSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const root = new URL("../", import.meta.url);
const playground = new URL("packages/playground/", root);
const dist = new URL("dist/", playground);

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });
await build({
  absWorkingDir: fileURLToPath(playground),
  entryPoints: ["src/main.ts"],
  outdir: "dist",
  bundle: true,
  minify: true,
  format: "esm",
  target: "es2022",
  logLevel: "warning",
});
for (const file of ["index.html", "style.css"]) copyFileSync(new URL(file, playground), new URL(file, dist));
for (const file of ["dist/core.wasm", "THIRD_PARTY_LICENSES"]) {
  copyFileSync(new URL(`packages/shfex/${file}`, root), new URL(file.replace("dist/", ""), dist));
}
