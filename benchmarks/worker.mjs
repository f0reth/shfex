// 子プロセスで Warm Execution の 1 条件だけを計測し、結果を JSON で標準出力に書き出す。
import { createHash } from "node:crypto";
import { performance } from "node:perf_hooks";
import { loadBench } from "./backend.mjs";
import { fixtures, unformatted } from "./fixtures.mjs";

const WARMUP_MS = 200;
const MEASURE_MS = 350;
const MIN_SAMPLES = 30;
// タイマーの分解能の影響を避けるため、1 サンプルがこの時間以上になるように繰り返す。
const MIN_SAMPLE_MS = 0.1;
const KEPT_RESULTS = 16;

const now = () => performance.now();
const percentile = (sorted, p) => sorted[Math.max(0, Math.ceil(sorted.length * p) - 1)];

async function loadWorkload(backend, workload) {
  // 計測ループ自体のコスト。
  if (workload === "baseline") return (source) => source;
  if (!workload.startsWith("engine.")) {
    const core = await loadBench(backend);
    return workload === "parse" ? (source) => core.parse(source, "bash") : core[workload];
  }
  const { createEngine } = await import("../packages/shfex/dist/node.js");
  const engine = await createEngine({ backend });
  if (workload === "engine.lint") return (source) => engine.lint(source).diagnostics.length;
  return workload === "engine.format"
    ? (source) => engine.format(source).output
    : (source) => engine.fix(source, { unsafeFixes: true }).output;
}

async function warm(backend, workload, fixture) {
  const run = await loadWorkload(backend, workload);
  const source = { ...fixtures, ...unformatted }[fixture]();
  const expected = run(source);

  // 呼び出しが最適化で省略されないよう、直近の結果を保持して最後に検証する。
  const results = Array(KEPT_RESULTS).fill(expected);
  const runBatch = (batch) => {
    const start = now();
    for (let i = 0; i < batch; i++) results[i % KEPT_RESULTS] = run(source);
    return now() - start;
  };

  let batch = 1;
  const warmupStart = now();
  while (now() - warmupStart < WARMUP_MS) {
    if (runBatch(batch) < MIN_SAMPLE_MS) batch *= 2;
  }

  const samples = [];
  const measureStart = now();
  while (samples.length < MIN_SAMPLES || now() - measureStart < MEASURE_MS) {
    samples.push(runBatch(batch) / batch);
  }
  if (results.some((result) => result !== expected)) {
    throw new Error(`results changed between calls: ${workload}, ${fixture}`);
  }
  samples.sort((a, b) => a - b);

  return {
    digest: createHash("sha256").update(String(expected)).digest("hex"),
    bytes: Buffer.byteLength(source),
    p50: percentile(samples, 0.5),
    p95: percentile(samples, 0.95),
    p99: samples.length >= 1000 ? percentile(samples, 0.99) : null,
  };
}

const [backend, workload, fixture] = process.argv.slice(2);
const result = await warm(backend, workload, fixture);
// maxRSS は全 OS で KiB 単位。
console.log(JSON.stringify({ ...result, peakRssKiB: process.resourceUsage().maxRSS }));
