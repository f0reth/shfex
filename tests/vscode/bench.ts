// VS Code の Extension Host から Worker を呼び出す時間を計測し、結果を Markdown で出力する。
import type { Engine } from "shfex";
import * as vscode from "vscode";
import type { EngineClient } from "../../packages/vscode/src/client.js";

const BACKENDS = ["js", "wasm"] as const;
const ROUNDS = 4;
const STARTS = 10;
const WARMUP_MS = 300;
const MEASURE_MS = 500;
const MIN_SAMPLES = 30;
const EDITS = 20;
const CASES: [name: string, method: "lint" | "format", file: string][] = [
  ["100 行の Lint", "lint", "100.sh"],
  ["1,000 行の Lint", "lint", "1000.sh"],
  ["不完全な 1,000 行の Lint", "lint", "incomplete.sh"],
  ["100 行の Format", "format", "unformatted-100.sh"],
  ["1,000 行の Format", "format", "unformatted-1000.sh"],
];

const at = (file: string) => vscode.Uri.joinPath(vscode.workspace.workspaceFolders![0]!.uri, "bench", file);
function percentile(values: number[], p: number): number {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.max(0, Math.ceil(sorted.length * p) - 1)]!;
}
async function time(run: () => PromiseLike<unknown>): Promise<number> {
  const start = performance.now();
  await run();
  return performance.now() - start;
}

type Results = Record<Engine["backend"], number[]>;
const empty = (): Results => ({ js: [], wasm: [] });

function row(name: string, p50: Results, p95: Results): string {
  // ラウンドごとの値の中央値。
  const [a, b] = [p50, p95].map((values) => BACKENDS.map((backend) => percentile(values[backend], 0.5)));
  const saving = `${((1 - b![1]! / b![0]!) * 100).toFixed(0)}%`;
  return `| ${[name, ...a!, ...b!].map((value) => (typeof value === "number" ? value.toFixed(2) : value)).join(" | ")} | ${saving} |`;
}

export async function run(): Promise<void> {
  const extension = vscode.extensions.getExtension<EngineClient>("f0reth.shfex-vscode")!;
  const activation = await time(() => extension.activate());
  const client = extension.exports;
  const first = await time(() => client.backend());
  const configuration = () => vscode.workspace.getConfiguration("shfex");
  const sources = new Map<string, string>();
  for (const [, , file] of CASES) {
    sources.set(file, new TextDecoder().decode(await vscode.workspace.fs.readFile(at(file))));
  }

  const starts = empty();
  const edits = empty();
  const results = CASES.map(() => ({ p50: empty(), p95: empty() }));
  for (let round = 0; round < ROUNDS; round++) {
    for (const backend of round % 2 === 0 ? BACKENDS : [...BACKENDS].reverse()) {
      await configuration().update("backend", backend, vscode.ConfigurationTarget.Global);
      while ((await client.backend().catch(() => undefined)) !== backend) await new Promise((r) => setTimeout(r, 20));
      if (round < 2) {
        for (let i = 0; i < STARTS; i++) {
          client.dispose();
          starts[backend].push(await time(() => client.backend()));
        }
      }
      for (const [i, [, method, file]] of CASES.entries()) {
        const source = sources.get(file)!;
        const call = () => client.call(method, source);
        for (const end = performance.now() + WARMUP_MS; performance.now() < end; ) await call();
        const samples: number[] = [];
        for (const end = performance.now() + MEASURE_MS; samples.length < MIN_SAMPLES || performance.now() < end; ) {
          samples.push(await time(call));
        }
        results[i]!.p50[backend].push(percentile(samples, 0.5));
        results[i]!.p95[backend].push(percentile(samples, 0.95));
      }
      if (round < 2) edits[backend].push(...(await measureEdits()));
    }
  }
  await configuration().update("backend", undefined, vscode.ConfigurationTarget.Global);

  const report = [
    `- VS Code: ${vscode.version}（${vscode.env.uiKind === vscode.UIKind.Web ? "Web" : "Desktop"}）`,
    `- 拡張機能の activate: ${activation.toFixed(1)} ms、続く最初の Worker の起動: ${first.toFixed(1)} ms`,
    "",
    "| 処理 (ms) | p50 js | p50 wasm | p95 js | p95 wasm | wasm による p95 の短縮 |",
    "| --- | --- | --- | --- | --- | --- |",
    row("Worker の起動", ...summarize(starts)),
    ...CASES.map(([name], i) => row(name, results[i]!.p50, results[i]!.p95)),
    row("1,000 行での入力から診断まで（待ち時間 150 ms を含む）", ...summarize(edits)),
  ];
  for (const line of report) console.log(`bench: ${line}`);
}

function summarize(samples: Results): [Results, Results] {
  const at = (p: number): Results => ({ js: [percentile(samples.js, p)], wasm: [percentile(samples.wasm, p)] });
  return [at(0.5), at(0.95)];
}

/** 末尾の行を追加、削除して、診断が更新されるまでの時間。 */
async function measureEdits(): Promise<number[]> {
  const document = await vscode.workspace.openTextDocument(at("1000.sh"));
  await vscode.window.showTextDocument(document);
  await new Promise((resolve) => setTimeout(resolve, 500));
  const samples: number[] = [];
  for (let i = 0; i < EDITS; i++) {
    const updated = new Promise<void>((resolve) => {
      const subscription = vscode.languages.onDidChangeDiagnostics(({ uris }) => {
        if (!uris.some((uri) => uri.toString() === document.uri.toString())) return;
        subscription.dispose();
        resolve();
      });
    });
    const edit = new vscode.WorkspaceEdit();
    const last = document.lineCount - 1;
    if (i % 2 === 0) edit.insert(document.uri, new vscode.Position(last, 0), "echo $added\n");
    else edit.delete(document.uri, new vscode.Range(last - 1, 0, last, 0));
    const start = performance.now();
    await vscode.workspace.applyEdit(edit);
    await updated;
    samples.push(performance.now() - start);
  }
  await vscode.commands.executeCommand("workbench.action.revertAndCloseActiveEditor");
  return samples;
}
