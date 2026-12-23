import { toEngine } from "./engine.js";
import { loadCore } from "./loader.js";
import type { Engine, EngineOptions } from "./types.js";

export type * from "./types.js";

async function fetchWasm(): Promise<ArrayBuffer> {
  const response = await fetch(new URL("./core.wasm", import.meta.url));
  if (!response.ok) throw new Error(`failed to fetch core.wasm: ${response.status}`);
  return response.arrayBuffer();
}

export async function createEngine({ backend = "auto" }: EngineOptions = {}): Promise<Engine> {
  return toEngine(await loadCore(backend, fetchWasm));
}
