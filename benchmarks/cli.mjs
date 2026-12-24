// CLI の総実行時間を JS / Wasm GC で比較し、結果を Markdown で標準出力に書き出す。
import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { cpus, release, tmpdir, type } from "node:os";
import { join } from "node:path";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { fixtures, unformatted } from "./fixtures.mjs";

const ROUNDS = 40;
const RSS_ROUNDS = 5;
const BACKENDS = ["js", "wasm"];
const cli = fileURLToPath(new URL("../packages/shfex/dist/cli.js", import.meta.url));
// 終了時に最大常駐メモリを標準エラーに書き出す。時間の計測には使わない。
const reportRss = `data:text/javascript,process.on("exit",()=>process.stderr.write("RSS="+process.resourceUsage().maxRSS))`;

const root = mkdtempSync(join(tmpdir(), "shfex-bench-"));
const files = (directory, count, source) => {
  mkdirSync(join(root, directory));
  for (let i = 0; i < count; i++) writeFileSync(join(root, directory, `${i}.sh`), source);
};
files("small", 1, fixtures["10 lines"]());
files("project", 20, unformatted["unformatted, 100 lines"]());
files("large", 300, unformatted["unformatted, 100 lines"]());

const cases = [
  ["10 行 1 件の check", ["check", "small/0.sh"]],
  ["100 行 20 件の check", ["check", "project"]],
  ["100 行 20 件の format --check", ["format", "--check", "project"]],
  ["100 行 300 件の check", ["check", "large"]],
  ["100 行 300 件の format --check", ["format", "--check", "large"]],
];

function run(backend, args, nodeArgs = []) {
  const start = performance.now();
  const { status, stdout, stderr } = spawnSync(
    process.execPath,
    [...nodeArgs, cli, ...args, "--backend", backend],
    { cwd: root, encoding: "utf8", maxBuffer: 2 ** 28 },
  );
  const elapsed = performance.now() - start;
  if (status !== 0 && status !== 1) throw new Error(`failed: ${args.join(" ")}\n${stderr}`);
  return { elapsed, stdout, stderr };
}

function percentile(values, p) {
  const sorted = values.toSorted((a, b) => a - b);
  return sorted[Math.max(0, Math.ceil(sorted.length * p) - 1)];
}

const rows = [];
try {
  for (const [name, args] of cases) {
    console.error(name);
    if (run("js", args).stdout !== run("wasm", args).stdout) throw new Error(`outputs differ: ${name}`);
    const times = { js: [], wasm: [] };
    for (let round = 0; round < ROUNDS; round++) {
      for (const backend of round % 2 === 0 ? BACKENDS : BACKENDS.toReversed()) {
        times[backend].push(run(backend, args).elapsed);
      }
    }
    const [js, wasm] = BACKENDS.map((backend) => percentile(times[backend], 0.5));
    const rss = BACKENDS.map((backend) =>
      percentile(
        Array.from({ length: RSS_ROUNDS }, () =>
          Number(/RSS=(\d+)/.exec(run(backend, args, ["--import", reportRss]).stderr)[1]),
        ),
        0.5,
      ),
    );
    rows.push([
      name,
      js.toFixed(1),
      wasm.toFixed(1),
      `${((1 - wasm / js) * 100).toFixed(0)}%`,
      ...BACKENDS.map((backend) => percentile(times[backend], 0.95).toFixed(1)),
      ...rss.map((kib) => (kib / 1024).toFixed(1)),
    ]);
  }
} finally {
  rmSync(root, { recursive: true, force: true });
}

const header = [
  "処理", "p50 js", "p50 wasm", "wasm による短縮", "p95 js", "p95 wasm", "Peak RSS js (MiB)", "Peak RSS wasm (MiB)",
];
console.log(`- OS: ${type()} ${release()}
- CPU: ${cpus()[0].model.trim()}
- Node.js: ${process.version}

${[header, header.map(() => "---"), ...rows].map((cells) => `| ${cells.join(" | ")} |`).join("\n")}`);
