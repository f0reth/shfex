import { readFile } from "node:fs/promises";
import { createEngine } from "shfex";
import { afterEach, expect, test, vi } from "vitest";
import { loadCore, WasmUnsupportedError } from "../../packages/shfex/dist/loader.js";

const readWasm = () =>
  readFile(new URL("../../packages/shfex/dist/core.wasm", import.meta.url));

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
});

/** JS String Builtins 非対応の環境と同じく、compile のオプションを無視する。 */
function ignoreCompileOptions() {
  const compile = WebAssembly.compile;
  vi.spyOn(WebAssembly, "compile").mockImplementation((bytes) => compile(bytes as BufferSource));
}

test("auto currently selects js", async () => {
  expect((await createEngine()).backend).toBe("js");
  expect((await createEngine({ backend: "auto" })).backend).toBe("js");
});

test("auto uses the preferred wasm backend when it is supported", async () => {
  expect((await loadCore("auto", readWasm, "wasm")).backend).toBe("wasm");
});

test("falls back to js only for auto when builtins are unsupported", async () => {
  ignoreCompileOptions();
  expect((await loadCore("auto", readWasm, "wasm")).backend).toBe("js");
  await expect(loadCore("wasm", readWasm)).rejects.toThrow(WasmUnsupportedError);
});

test("falls back to js when Wasm GC is unsupported", async () => {
  vi.spyOn(WebAssembly, "compile").mockRejectedValue(new WebAssembly.CompileError());
  expect((await loadCore("auto", readWasm, "wasm")).backend).toBe("js");
  await expect(loadCore("wasm", readWasm)).rejects.toThrow(WasmUnsupportedError);
});

test("does not fall back when the artifact is broken", async () => {
  const readBroken = async () => (await readWasm()).subarray(0, -1);
  for (const backend of ["auto", "wasm"] as const) {
    await expect(loadCore(backend, readBroken, "wasm")).rejects.toThrow(WebAssembly.CompileError);
  }
});

test("falls back to js when WebAssembly is unavailable", async () => {
  vi.stubGlobal("WebAssembly", undefined);
  expect((await loadCore("auto", readWasm, "wasm")).backend).toBe("js");
  await expect(loadCore("wasm", readWasm)).rejects.toThrow(WasmUnsupportedError);
});

test("does not hide failures other than missing support", async () => {
  const fail = () => Promise.reject(new Error("read failed"));
  await expect(loadCore("auto", fail, "wasm")).rejects.toThrow("read failed");
});

test("rejects an unknown backend", async () => {
  await expect(createEngine({ backend: "native" as "js" })).rejects.toThrow(TypeError);
});
