#!/usr/bin/env node
import { readFile } from "node:fs/promises";
import { parseArgs } from "node:util";
import { createEngine } from "./node.js";
import type { Diagnostic } from "./types.js";

const USAGE = `Usage: shfex check <file>...

Options:
  --version   Print the version
  --help      Print this message`;

/** 終了コード 2 になる、使い方と入力の誤り。 */
class CliError extends Error {}

async function version(): Promise<string> {
  const text = await readFile(new URL("../package.json", import.meta.url), "utf8");
  return (JSON.parse(text) as { version: string }).version;
}

/** 不正な UTF-8 はエラーにする。BOM は位置がずれないように残す。 */
async function readSource(path: string): Promise<string> {
  try {
    const bytes = await readFile(path);
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch (error) {
    throw new CliError(`${path}: ${(error as Error).message}`);
  }
}

function render(path: string, { code, message, severity, range }: Diagnostic): string {
  const { line, character } = range.start;
  return `${path}:${line + 1}:${character + 1}: ${severity} ${code} ${message}`;
}

/** 警告以上の診断があれば 1、処理できないファイルがあれば 2。 */
async function check(paths: string[]): Promise<number> {
  if (paths.length === 0) throw new CliError("no files specified");
  const engine = await createEngine();
  let exitCode = 0;
  for (const path of paths) {
    let source: string;
    try {
      source = await readSource(path);
    } catch (error) {
      console.error((error as Error).message);
      exitCode = 2;
      continue;
    }
    const { dialect, diagnostics } = engine.lint(source, { filename: path });
    if (dialect === null) {
      for (const diagnostic of diagnostics) console.error(render(path, diagnostic));
      exitCode = 2;
      continue;
    }
    for (const diagnostic of diagnostics) console.log(render(path, diagnostic));
    if (diagnostics.some(({ severity }) => severity !== "info")) exitCode = Math.max(exitCode, 1);
  }
  return exitCode;
}

async function main(args: string[]): Promise<number> {
  let parsed;
  try {
    parsed = parseArgs({
      args,
      allowPositionals: true,
      options: { version: { type: "boolean" }, help: { type: "boolean" } },
    });
  } catch (error) {
    throw new CliError((error as Error).message);
  }
  const { values, positionals } = parsed;
  if (values.version) {
    console.log(await version());
    return 0;
  }
  if (values.help) {
    console.log(USAGE);
    return 0;
  }
  const [command, ...paths] = positionals;
  if (command !== "check") throw new CliError(USAGE);
  return check(paths);
}

try {
  process.exitCode = await main(process.argv.slice(2));
} catch (error) {
  console.error(error instanceof CliError ? error.message : error);
  process.exitCode = 2;
}
