// 拡張機能を Node.js 用とブラウザ用にまとめ、npm パッケージの成果物とともに配置する。
import { copyFileSync, mkdirSync, rmSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const root = new URL("../", import.meta.url);
const extension = new URL("packages/vscode/", root);
const dist = new URL("dist/", extension);

rmSync(dist, { recursive: true, force: true });
mkdirSync(dist, { recursive: true });
await Promise.all(
  ["node", "browser"].map((platform) =>
    build({
      absWorkingDir: fileURLToPath(extension),
      entryPoints: ["src/extension.ts", "src/worker.ts"],
      outdir: `dist/${platform}`,
      platform,
      bundle: true,
      minify: true,
      format: "cjs",
      target: "es2022",
      external: ["vscode"],
      logLevel: "warning",
    }),
  ),
);
for (const file of ["dist/core.wasm", "schema.json", "THIRD_PARTY_LICENSES"]) {
  copyFileSync(new URL(`packages/shfex/${file}`, root), new URL(file.replace("dist/", ""), dist));
}
