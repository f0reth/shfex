// ベンチマーク用コア（core/bench）を、npm パッケージと同じローダーで読み込む。
import { readFile } from "node:fs/promises";
import { instantiateWasm } from "../packages/shfex/dist/loader.js";

/**
 * @param {"js" | "wasm"} backend
 * @returns {Promise<Record<string, (source: string) => string | number>>}
 */
export async function loadBench(backend) {
  if (backend === "js") return import("./dist/bench.js");
  return instantiateWasm(await readFile(new URL("./dist/bench.wasm", import.meta.url)));
}
