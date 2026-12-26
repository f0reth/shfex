import { expect, test } from "vitest";
import { loadBench } from "../../benchmarks/backend.mjs";
import { fixtures } from "../../benchmarks/fixtures.mjs";

const js = await loadBench("js");
const wasm = await loadBench("wasm");

test.each(Object.entries(fixtures))("backends agree on %s", (_name, load) => {
  const source = load();
  for (const workload of ["identity", "scan", "build", "stringify"] as const) {
    expect(wasm[workload](source)).toBe(js[workload](source));
  }
  for (const dialect of ["bash", "posix", "zsh"] as const) {
    expect(wasm.verdict(source, dialect)).toBe(js.verdict(source, dialect));
    expect(js.restore(source, dialect)).toBe(source);
    expect(wasm.restore(source, dialect)).toBe(source);
  }
  expect(wasm.build(source)).toBe(source);
  expect(wasm.stringify(source)).toBe(JSON.stringify(source));
});

test("repeated `#` in a Zsh case pattern takes linear time", () => {
  const fastest = (word: string) => {
    const source = `case x in (${`${word} `.repeat(16_000)}) b ;; esac`;
    const times = Array.from({ length: 3 }, () => {
      const start = performance.now();
      expect(js.verdict(source, "zsh")).toBe("ok");
      return performance.now() - start;
    });
    return Math.min(...times);
  };
  // 実行環境の速さに左右されないよう、`#` のない同じ長さの入力と比べる。二乗の場合は数十倍になる。
  expect(fastest("#a")).toBeLessThan(fastest("ba") * 10);
});
