import type { Backend, Engine } from "./types.js";

/** MoonBit コアの FFI。引数と戻り値は JSON 文字列。 */
export type Core = typeof import("./core.js");
export type ReadWasm = () => Promise<BufferSource>;
export interface LoadedCore {
  backend: Engine["backend"];
  core: Core;
}

/** 実行環境が Wasm GC または JS String Builtins に対応していない。 */
export class WasmUnsupportedError extends Error {
  override name = "WasmUnsupportedError";
}

/** Wasm GC の構造体型だけを定義した最小のモジュール。 */
const GC_PROBE = new Uint8Array([0, 0x61, 0x73, 0x6d, 1, 0, 0, 0, 1, 5, 1, 0x5f, 1, 0x78, 0]);

/** 成果物の破損と区別するため、成果物とは別のモジュールで実行環境の対応を確認する。 */
async function checkWasmGc(): Promise<void> {
  if (typeof WebAssembly === "undefined") {
    throw new WasmUnsupportedError("WebAssembly is not available");
  }
  try {
    // validate と異なり、CSP による Wasm の禁止も検出できる。
    await WebAssembly.compile(GC_PROBE);
  } catch (error) {
    throw new WasmUnsupportedError("Wasm GC is not supported", { cause: error });
  }
}

export async function instantiateWasm(bytes: BufferSource): Promise<WebAssembly.Exports> {
  const options = { builtins: ["js-string"], importedStringConstants: "_" };
  const module = await WebAssembly.compile(bytes, options);
  // JS String Builtins 非対応の環境では compile のオプションが無視され、組み込みの import が残る。
  if (WebAssembly.Module.imports(module).length > 0) {
    throw new WasmUnsupportedError("JS String Builtins are not supported");
  }
  // import がなくても、JavaScriptCore は importObject の省略をエラーにする。
  return (await WebAssembly.instantiate(module, {})).exports;
}

async function loadJs(): Promise<LoadedCore> {
  return { backend: "js", core: await import("./core.js") };
}

async function loadWasm(readWasm: ReadWasm): Promise<LoadedCore> {
  await checkWasmGc();
  const exports = await instantiateWasm(await readWasm());
  return { backend: "wasm", core: exports as unknown as Core };
}

/**
 * `autoBackend` は `auto` で優先するバックエンド。計測で条件を満たした用途だけ wasm にする。
 * フォールバックするのは、`auto` で Wasm GC に対応していない場合だけ。
 */
export async function loadCore(
  backend: Backend,
  readWasm: ReadWasm,
  autoBackend: Engine["backend"] = "js",
): Promise<LoadedCore> {
  switch (backend) {
    case "js":
      return loadJs();
    case "wasm":
      return loadWasm(readWasm);
    case "auto":
      if (autoBackend === "js") return loadJs();
      try {
        return await loadWasm(readWasm);
      } catch (error) {
        if (error instanceof WasmUnsupportedError) return loadJs();
        throw error;
      }
    default:
      throw new TypeError(`backend must be "auto", "js" or "wasm": ${String(backend)}`);
  }
}
