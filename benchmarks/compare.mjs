// 変更前のビルドと、同じプロセスで交互に計測し、方言とバックエンドごとの処理時間を比べる。
//
//   node benchmarks/compare.mjs <変更前の packages/shfex/dist のコピー>
import { execFileSync } from "node:child_process";
import { resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { fixtures } from "./fixtures.mjs";

const ROUNDS = 3;
const WARMUP = 50;
const SAMPLES = 200;

const script = fixtures["1,000 lines"]();
// 整形で変わらない入力では、等価性の判定が省略される。
const unformatted = script.replaceAll("\t", "  ");
/** Bats は、全体を 1 つのテストに入れる。 @param {string} source */
const toBats = (source) => `@test "a" {\n${source}}\n`;

const percentile = (sorted, p) => sorted[Math.ceil(sorted.length * p) - 1];
const median = (values) => values.toSorted((a, b) => a - b)[values.length >> 1];

async function measure(before, backend, dialect, operation, round) {
  const load = async (dist) => (await import(new URL("node.js", dist))).createEngine({ backend });
  const engines = [
    await load(pathToFileURL(`${resolve(before)}/`)),
    await load(new URL("../packages/shfex/dist/", import.meta.url)),
  ];
  const text = operation === "lint" ? script : unformatted;
  const source = dialect === "bats" ? toBats(text) : text;
  const run = (engine) => engine[operation](source, { dialect });
  const [expected, actual] = engines.map((engine) => JSON.stringify(run(engine)));
  if (expected !== actual) throw new Error(`the results differ: ${dialect}, ${operation}`);

  const samples = [[], []];
  for (let i = 0; i < WARMUP + SAMPLES; i++) {
    // 順序による偏りを避ける。
    for (const index of (i + round) % 2 === 0 ? [0, 1] : [1, 0]) {
      const start = performance.now();
      run(engines[index]);
      if (i >= WARMUP) samples[index].push(performance.now() - start);
    }
  }
  return samples.map((values) => {
    values.sort((a, b) => a - b);
    return [percentile(values, 0.5), percentile(values, 0.95)];
  });
}

const [before, ...condition] = process.argv.slice(2);
if (before === undefined) throw new Error("usage: node benchmarks/compare.mjs <dist before the change>");
if (condition.length > 0) {
  const [backend, dialect, operation, round] = condition;
  console.log(JSON.stringify(await measure(before, backend, dialect, operation, Number(round))));
} else {
  console.log("| 処理 (ms) | p50 変更前 | p50 変更後 | 差 | p95 変更前 | p95 変更後 | 差 |");
  console.log("| --- | --- | --- | --- | --- | --- | --- |");
  for (const operation of ["lint", "format"]) {
    for (const dialect of ["posix", "bash", "bats"]) {
      for (const backend of ["js", "wasm"]) {
        const rounds = Array.from({ length: ROUNDS }, (_, round) =>
          JSON.parse(
            execFileSync(
              process.execPath,
              [fileURLToPath(import.meta.url), before, backend, dialect, operation, String(round)],
              { encoding: "utf8" },
            ),
          ),
        );
        const cells = [0, 1].flatMap((p) => {
          const [old, current] = [0, 1].map((version) => median(rounds.map((round) => round[version][p])));
          // ラウンドごとの比の中央値。時間とともに変わる負荷の影響を受けにくい。
          const ratio = median(rounds.map((round) => round[1][p] / round[0][p]));
          return [old.toFixed(2), current.toFixed(2), `${ratio >= 1 ? "+" : ""}${((ratio - 1) * 100).toFixed(1)}%`];
        });
        console.log(`| ${operation}、${dialect}、${backend} | ${cells.join(" | ")} |`);
      }
    }
  }
}
