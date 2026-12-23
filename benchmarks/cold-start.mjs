// 子プロセスで起動と初期化だけを計測し、結果を JSON で標準出力に書き出す。
// 他のモジュールを静的に import すると、その読み込みが計測に影響するため、ここでは行わない。
const start = performance.now();
const { createEngine } = await import("../packages/shfex/dist/node.js");
const engine = await createEngine({ backend: process.argv[2] });
const initMs = performance.now() - start;
engine.lint("echo hi\n");
// maxRSS は全 OS で KiB 単位。
console.log(JSON.stringify({ initMs, peakRssKiB: process.resourceUsage().maxRSS }));
