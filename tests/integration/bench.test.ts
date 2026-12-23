import { expect, test } from "vitest";
import { loadBench } from "../../benchmarks/backend.mjs";
import { fixtures } from "../../benchmarks/fixtures.mjs";

const js = await loadBench("js");
const wasm = await loadBench("wasm");

test.each(Object.entries(fixtures))("backends agree on %s", (_name, load) => {
  const source = load();
  for (const workload of ["identity", "scan", "build", "stringify", "tokenize"]) {
    expect(wasm[workload](source)).toBe(js[workload](source));
  }
  expect(wasm.build(source)).toBe(source);
  expect(wasm.stringify(source)).toBe(JSON.stringify(source));
});
