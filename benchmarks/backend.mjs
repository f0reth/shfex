// ベンチマーク用コア（core/bench）を、npm パッケージと同じローダーで読み込む。
import { readFile } from "node:fs/promises";
import { instantiateWasm } from "../packages/shfex/dist/loader.js";

/**
 * @typedef {import("shfex").ResolvedDialect} ResolvedDialect
 * @param {"js" | "wasm"} backend
 * @returns {Promise<{
 *   identity(source: string): string,
 *   scan(source: string): number,
 *   build(source: string): string,
 *   stringify(source: string): string,
 *   parse(source: string, dialect: ResolvedDialect): number,
 *   restore(source: string, dialect: ResolvedDialect): string,
 *   verdict(source: string, dialect: ResolvedDialect): string,
 *   tokens(source: string, dialect: ResolvedDialect): string,
 *   positions(source: string): string,
 *   detect(source: string): string,
 *   applyFixes(request: string): string,
 * }>}
 */
export async function loadBench(backend) {
  const core =
    backend === "js"
      ? await import("./dist/bench.js")
      : await instantiateWasm(await readFile(new URL("./dist/bench.wasm", import.meta.url)));
  return /** @type {any} */ (core);
}
