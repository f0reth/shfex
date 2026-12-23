import { readFile } from "node:fs/promises";
import { toEngine } from "./engine.js";
import { loadCore } from "./loader.js";
import type { Engine, EngineOptions } from "./types.js";

export type * from "./types.js";

export async function createEngine({ backend = "auto" }: EngineOptions = {}): Promise<Engine> {
  return toEngine(
    await loadCore(backend, () => readFile(new URL("./core.wasm", import.meta.url))),
  );
}
