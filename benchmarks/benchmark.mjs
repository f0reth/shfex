// JS / Wasm GC を比較し、結果を Markdown で標準出力に書き出す。
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { arch, cpus, release, totalmem, type } from "node:os";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";
import { fixtures, unformatted } from "./fixtures.mjs";

const BACKENDS = ["js", "wasm"];
const WARM_ROUNDS = 3;
const COLD_ROUNDS = 20;
const STRING_WORKLOADS = ["baseline", "identity", "scan", "build", "stringify"];
const STRING_FIXTURE = "1,000 lines";

function runWorker(script, ...args) {
  const worker = fileURLToPath(new URL(script, import.meta.url));
  const start = performance.now();
  const output = execFileSync(process.execPath, [worker, ...args], { encoding: "utf8" });
  return { ...JSON.parse(output), totalMs: performance.now() - start };
}

function median(values) {
  const sorted = values.toSorted((a, b) => a - b);
  const middle = sorted.length >> 1;
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
}

/** バックエンドの順序を毎回入れ替えて計測し、全ラウンドの結果を返す。 */
function measure(rounds, script, ...args) {
  const results = { js: [], wasm: [] };
  for (let round = 0; round < rounds; round++) {
    for (const backend of round % 2 === 0 ? BACKENDS : BACKENDS.toReversed()) {
      results[backend].push(runWorker(script, backend, ...args));
    }
  }
  return results;
}

/** ラウンドごとの値の中央値。計測できなかった値があれば null。 */
function summarize(results, key) {
  const values = results.map((result) => result[key]);
  return values.includes(null) ? null : median(values);
}

function table(header, rows) {
  const line = (cells) => `| ${cells.join(" | ")} |`;
  return [line(header), line(header.map(() => "---")), ...rows.map(line)].join("\n");
}

const ms = (value) => (value === null ? "-" : value.toPrecision(3));
const mib = (kib) => (kib / 1024).toFixed(1);
const version = (command) => execFileSync(command, ["version"], { encoding: "utf8" }).trim();

function warmRow(workload, fixture) {
  console.error(`${workload}: ${fixture}`);
  const results = measure(WARM_ROUNDS, "./worker.mjs", workload, fixture);
  const all = [...results.js, ...results.wasm];
  if (new Set(all.map(({ digest }) => digest)).size !== 1) {
    throw new Error(`backends returned different results: ${workload}, ${fixture}`);
  }
  const p50 = BACKENDS.map((backend) => summarize(results[backend], "p50"));
  return {
    cells: [
      workload,
      fixture,
      ...["p50", "p95", "p99"].flatMap((key) =>
        BACKENDS.map((backend) => ms(summarize(results[backend], key))),
      ),
      (p50[1] / p50[0]).toFixed(2),
      // baseline と identity は入力を読まないため、処理量に意味がない。
      ...p50.map((value) =>
        ["baseline", "identity"].includes(workload) ? "-" : (all[0].bytes / value / 1000).toFixed(0),
      ),
    ],
    peakRss: BACKENDS.map((backend) => mib(summarize(results[backend], "peakRssKiB"))),
  };
}

function sizeRow(label, directory, name) {
  return [
    label,
    ...["js", "wasm"].flatMap((extension) => {
      const bytes = readFileSync(new URL(`${directory}/${name}.${extension}`, import.meta.url));
      return [bytes.length, gzipSync(bytes).length].map((size) => (size / 1024).toFixed(1));
    }),
  ];
}

console.error("cold start");
const cold = measure(COLD_ROUNDS, "./cold-start.mjs");
const [parser, linter] = ["parse", "engine.lint"].map((workload) =>
  Object.keys(fixtures).map((fixture) => warmRow(workload, fixture)),
);
const transforms = ["engine.format", "engine.fix"].flatMap((workload) =>
  Object.keys(unformatted).map((fixture) => warmRow(workload, fixture)),
);
const strings = STRING_WORKLOADS.map((workload) => warmRow(workload, STRING_FIXTURE));
const largest = linter[Object.keys(fixtures).indexOf("10,000 lines")];
const warmHeader = [
  "処理", "入力", "p50 js", "p50 wasm", "p95 js", "p95 wasm", "p99 js", "p99 wasm",
  "p50 の比 (wasm / js)", "MB/s js", "MB/s wasm",
];

console.log(`## 環境

- OS: ${type()} ${release()} ${arch()}
- CPU: ${cpus()[0].model.trim()}
- メモリ: ${(totalmem() / 1024 ** 3).toFixed(0)} GiB
- Node.js: ${process.version}（V8 ${process.versions.v8}）
- MoonBit: ${version("moon")}、${execFileSync("moonc", ["-v"], { encoding: "utf8" }).trim()}

## 起動とメモリ

${table(
  ["項目", "js", "wasm"],
  [
    ["Cold Start (ms)", ...BACKENDS.map((backend) => ms(summarize(cold[backend], "totalMs")))],
    ["Initialization (ms)", ...BACKENDS.map((backend) => ms(summarize(cold[backend], "initMs")))],
    ["Peak RSS、起動のみ (MiB)", ...BACKENDS.map((backend) => mib(summarize(cold[backend], "peakRssKiB")))],
    ["Peak RSS、10,000 行の lint (MiB)", ...largest.peakRss],
  ],
)}

## Parser (ms)

${table(warmHeader, parser.map(({ cells }) => cells))}

## Lint (ms)

${table(warmHeader, linter.map(({ cells }) => cells))}

## Format / Fix (ms)

${table(warmHeader, transforms.map(({ cells }) => cells))}

## 文字列処理と FFI (ms)

${table(warmHeader, strings.map(({ cells }) => cells))}

## 成果物のサイズ (KiB)

${table(
  ["成果物", "js", "js (gzip)", "wasm", "wasm (gzip)"],
  [
    sizeRow("core（npm に同梱）", "../packages/shfex/dist", "core"),
    sizeRow("bench（Parser と文字列処理）", "./dist", "bench"),
  ],
)}`);
