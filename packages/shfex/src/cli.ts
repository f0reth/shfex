#!/usr/bin/env node
import { readFile } from "node:fs/promises";
import { parseArgs } from "node:util";
import { check, format } from "./cli/commands.js";
import { absolute } from "./cli/files.js";
import { toEngine } from "./engine.js";
import { loadCore, WasmUnsupportedError } from "./loader.js";
import type { ConfigValues, Engine } from "./types.js";

const USAGE = `Usage:
  shfex check [options] [path]...    Lint files
  shfex format [options] [path]...   Format files in place

Directories are searched recursively. The default path is the current directory;
"-" reads from standard input.

Options for check:
  --fix                         Apply safe fixes
  --unsafe-fixes                With --fix, also apply fixes that may change behavior
  --output-format <text|json>   Output format (default: text)

Options for format:
  --check                       List files that would change, without writing them
  --diff                        Print the changes, without writing them
  --line-ending <preserve|lf>   Keep CRLF, or convert it to LF

Common options:
  --config <path>               Use this configuration file for all files
  --dialect <auto|posix|bash|bats|zsh>
                                Shell dialect
  --stdin-filename <path>       File name that standard input is treated as
  --force-exclude               Apply exclusions to files given as arguments
  --backend <auto|js|wasm>      Backend (default: auto)
  --help                        Print this message
  --version                     Print the version
`;

/** 引数の誤り。 */
class UsageError extends Error {}

const FLAG = { type: "boolean", default: false } as const;
const VALUE = { type: "string" } as const;
const COMMON = {
  config: VALUE,
  dialect: VALUE,
  "stdin-filename": VALUE,
  "force-exclude": FLAG,
  backend: VALUE,
  help: FLAG,
} as const;
const CHECK = { ...COMMON, fix: FLAG, "unsafe-fixes": FLAG, "output-format": VALUE } as const;
const FORMAT = { ...COMMON, check: FLAG, diff: FLAG, "line-ending": VALUE } as const;

function choice<const T extends string>(
  name: string,
  value: string | undefined,
  choices: readonly T[],
): T | undefined {
  if (value === undefined || (choices as readonly string[]).includes(value)) return value as T;
  throw new UsageError(`--${name} must be one of ${choices.join(", ")}: ${value}`);
}

type CommonValues = ReturnType<typeof parseArgs<{ options: typeof COMMON }>>["values"];

function commonOptions(values: CommonValues, positionals: string[], format?: ConfigValues["format"]) {
  const paths = positionals.length > 0 ? positionals : ["."];
  const stdinFilename = values["stdin-filename"];
  if (paths.includes("-") && paths.length > 1) {
    throw new UsageError("standard input cannot be combined with other paths");
  }
  if (stdinFilename !== undefined && paths[0] !== "-") {
    throw new UsageError('--stdin-filename requires the path "-"');
  }
  return {
    paths,
    stdinFilename,
    configPath: values.config === undefined ? undefined : absolute(values.config),
    forceExclude: values["force-exclude"],
    overrides: { dialect: choice("dialect", values.dialect, ["auto", "posix", "bash", "bats", "zsh"]), format },
  };
}

/** `auto` は Wasm GC を優先する。根拠は benchmarks/results/2026-12-24-phase4.md。 */
async function loadEngine(value = "auto"): Promise<Engine> {
  const backend = choice("backend", value, ["auto", "js", "wasm"])!;
  const readWasm = () => readFile(new URL("./core.wasm", import.meta.url));
  return toEngine(await loadCore(backend, readWasm, "wasm"));
}

async function runCheck(args: string[]): Promise<number> {
  const { values, positionals } = parseArgs({ args, options: CHECK, allowPositionals: true });
  if (values.help) return usage();
  const { fix, "unsafe-fixes": unsafeFixes } = values;
  const json = choice("output-format", values["output-format"], ["text", "json"]) === "json";
  const options = commonOptions(values, positionals);
  if (unsafeFixes && !fix) throw new UsageError("--unsafe-fixes requires --fix");
  if (fix && json && options.paths[0] === "-") {
    throw new UsageError("--fix and --output-format json both write to standard output");
  }
  return check(await loadEngine(values.backend), { ...options, fix, unsafeFixes, json });
}

async function runFormat(args: string[]): Promise<number> {
  const { values, positionals } = parseArgs({ args, options: FORMAT, allowPositionals: true });
  if (values.help) return usage();
  const lineEnding = choice("line-ending", values["line-ending"], ["preserve", "lf"]);
  const options = commonOptions(values, positionals, { lineEnding });
  const { check, diff } = values;
  return format(await loadEngine(values.backend), { ...options, check, diff });
}

function usage(): number {
  process.stdout.write(USAGE);
  return 0;
}

async function version(): Promise<number> {
  const text = await readFile(new URL("../package.json", import.meta.url), "utf8");
  console.log((JSON.parse(text) as { version: string }).version);
  return 0;
}

function main([command, ...args]: string[]): Promise<number> | number {
  switch (command) {
    case "check":
      return runCheck(args);
    case "format":
      return runFormat(args);
    case "--version":
      return version();
    case "--help":
      return usage();
    case undefined:
      throw new UsageError("no command specified");
    default:
      throw new UsageError(`unknown command: ${command}`);
  }
}

// `shfex check . | head` のように、読み手が先に終了した場合。
process.stdout.on("error", (error: NodeJS.ErrnoException) => {
  if (error.code !== "EPIPE") throw error;
  process.exit();
});

try {
  process.exitCode = await main(process.argv.slice(2));
} catch (error) {
  const { code } = error as NodeJS.ErrnoException;
  if (error instanceof UsageError || code?.startsWith("ERR_PARSE_ARGS")) {
    console.error(`${(error as Error).message}\nRun "shfex --help" for usage.`);
  } else {
    console.error(error instanceof WasmUnsupportedError ? error.message : error);
  }
  process.exitCode = 2;
}
