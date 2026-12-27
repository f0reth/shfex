// `check` と `format`。結果を書き出し、終了コードを返す。
import type { ConfigValues, Diagnostic, Engine, LintOptions, LintResult, ResolvedConfig } from "../types.js";
import { ConfigLoader } from "./config.js";
import { unifiedDiff } from "./diff.js";
import { Discovery } from "./discover.js";
import { absolute, decode, display, FileError, readIfPossible, readText, splitBom, writeText } from "./files.js";
import { Report } from "./report.js";

export interface CommonOptions {
  /** `["-"]` なら標準入力。 */
  paths: string[];
  stdinFilename?: string;
  /** 絶対パス。 */
  configPath?: string;
  forceExclude: boolean;
  overrides: ConfigValues;
}
export interface CheckOptions extends CommonOptions {
  fix: boolean;
  unsafeFixes: boolean;
  /** warning だけでも終了コード 1 を返す。 */
  errorOnWarnings: boolean;
  json: boolean;
}
export interface FormatOptions extends CommonOptions { check: boolean; diff: boolean }

interface Input {
  /** 表示に使うパス。標準入力なら、指定されたまま。 */
  path: string;
  /** Engine に渡すパス。"/" で区切る。 */
  filename: string;
  /** 未対応の方言をエラーにするか。探索で見つかったファイルなら対象外とする。 */
  isExplicit: boolean;
  config: ResolvedConfig;
  /** `source` より前にあり、書き出すときに戻す BOM。なければ空文字列。 */
  bom: string;
  source: string;
}
interface Job {
  operation: "lint" | "format";
  /** 標準入力を変換した結果を、標準出力に書き出すか。 */
  isFilter: boolean;
  /** 終了コードを返す。対象外なら undefined。 */
  handle(input: Input): number | undefined;
}

const print = (text: string) => void process.stdout.write(text);
const printError = (text: string) => void process.stderr.write(text);
const isStdin = ({ paths }: CommonOptions) => paths[0] === "-";

function render(path: string, { code, message, severity, range }: Diagnostic): string {
  const { line, character } = range.start;
  return `${path}:${line + 1}:${character + 1}: ${severity} ${code} ${message}\n`;
}

async function readStdin(): Promise<string> {
  const chunks: Buffer[] = [];
  for await (const chunk of process.stdin) chunks.push(chunk as Buffer);
  return decode(Buffer.concat(chunks));
}

/**
 * 対象を順に処理し、最も大きい終了コードを返す。
 * 1 つのファイルで失敗しても `report` に記録し、残りの処理は続ける。
 */
async function run(
  engine: Engine,
  options: CommonOptions,
  report: Report,
  { operation, isFilter, handle }: Job,
): Promise<number> {
  const configs = new ConfigLoader(engine, report, options.overrides, options.configPath);
  const discovery = new Discovery(engine, configs, report, operation, options.forceExclude);
  // 対象のファイルがなければ undefined。
  let exitCode: number | undefined;
  const add = (status: number) => (exitCode = Math.max(exitCode ?? 0, status));

  if (isStdin(options)) {
    const path = options.stdinFilename ?? "-";
    try {
      const file = absolute(path);
      const config = configs.resolve(file);
      if (config) {
        const text = await readStdin();
        if (!discovery.isExcluded(file, config)) {
          add(handle({ path, filename: display(file), isExplicit: true, config, ...splitBom(text) }) ?? 0);
        } else if (isFilter) {
          // エディターなどは出力で内容を置き換えるため、入力をそのまま返す。
          print(text);
        }
      }
    } catch (error) {
      report.add(path, error);
    }
  } else {
    for (const { path: file, isExplicit, config } of discovery.run(options.paths)) {
      const path = display(file);
      try {
        const status = handle({ path, filename: path, isExplicit, config, ...splitBom(readText(file)) });
        if (status !== undefined) add(status);
      } catch (error) {
        report.add(path, error);
      }
    }
    if (exitCode === undefined && report.errors.length === 0) {
      printError("warning: no shell scripts found\n");
    }
  }
  return report.errors.length > 0 ? 2 : (exitCode ?? 0);
}

/** 直接指定されたファイルならエラーにし、探索で見つかったファイルなら対象外とする。 */
function rejectDialect({ isExplicit }: Input, [diagnostic]: Diagnostic[]): undefined {
  if (isExplicit) throw new FileError("unsupported-dialect", diagnostic!.message);
}

/** `source` で読み込むファイルを、すべて読み込んでから検査する。`options.sources` に加える。 */
function lintWithSources(
  engine: Engine,
  source: string,
  options: LintOptions & Required<Pick<LintOptions, "sources">>,
  read: (path: string) => string | null,
): Omit<LintResult, "missingSources"> {
  for (;;) {
    const { missingSources, ...result } = engine.lint(source, options);
    if (missingSources.length === 0) return result;
    for (const path of missingSources) options.sources[path] = read(path);
  }
}

export async function check(engine: Engine, options: CheckOptions): Promise<number> {
  const { fix, unsafeFixes, errorOnWarnings, json } = options;
  const isFilter = fix && isStdin(options);
  const report = new Report();
  // 共通のファイルは、多くのスクリプトから読み込まれる。
  const texts = new Map<string, string | null>();
  const readSource = (path: string) => {
    let text = texts.get(path);
    if (text === undefined) texts.set(path, (text = readIfPossible(path)));
    return text;
  };
  const files: (Omit<LintResult, "missingSources"> & { path: string; appliedCount: number })[] = [];

  const exitCode = await run(engine, options, report, {
    operation: "lint",
    isFilter,
    handle(input) {
      const { path, filename, config, bom, source } = input;
      // `__proto__` という名前のファイルも、通常のキーとして扱う。
      const sources: Record<string, string | null> = Object.create(null);
      const lintOptions = { dialect: config.dialect, rules: config.rules, filename, sources };
      const result = lintWithSources(engine, source, lintOptions, readSource);
      if (result.dialect === null) return rejectDialect(input, result.diagnostics);

      let { diagnostics } = result;
      let appliedCount = 0;
      if (fix && result.syntaxValid) {
        let output = source;
        if (diagnostics.some(({ fixes }) => fixes.length > 0)) {
          const fixed = engine.fix(source, { ...lintOptions, unsafeFixes });
          if (!fixed.ok) throw new Error("internal error: a valid script could not be fixed");
          ({ output, appliedCount, remaining: diagnostics } = fixed);
        }
        if (isFilter) print(bom + output);
        else if (output !== source) {
          writeText(path, bom + output);
          texts.delete(path);
        }
      }

      if (json) {
        files.push({ path, ...result, appliedCount, diagnostics });
      } else {
        const text = diagnostics.map((diagnostic) => render(path, diagnostic)).join("");
        if (isFilter) {
          printError(text);
        } else {
          print(text);
          if (appliedCount > 0) print(`${path}: applied ${appliedCount} fix${appliedCount > 1 ? "es" : ""}\n`);
        }
      }
      if (fix && !result.syntaxValid) return 2;
      const isFailure = ({ severity }: Diagnostic) =>
        severity === "error" || (errorOnWarnings && severity === "warning");
      return diagnostics.some(isFailure) ? 1 : 0;
    },
  });

  if (json) print(`${JSON.stringify({ version: 1, files, errors: report.errors }, null, 2)}\n`);
  else printError(report.render());
  return exitCode;
}

export async function format(engine: Engine, options: FormatOptions): Promise<number> {
  const { check, diff } = options;
  const isFilter = isStdin(options) && !check && !diff;
  const report = new Report();

  const exitCode = await run(engine, options, report, {
    operation: "format",
    isFilter,
    handle(input) {
      const { path, filename, config, bom, source } = input;
      const result = engine.format(source, { dialect: config.dialect, filename });
      if (!result.ok) {
        const { diagnostics } = result;
        if (diagnostics[0]?.code === "unsupported-dialect") return rejectDialect(input, diagnostics);
        printError(diagnostics.map((diagnostic) => render(path, diagnostic)).join(""));
        return 2;
      }
      const { output, changed } = result;
      if (isFilter) {
        print(bom + output);
        return 0;
      }
      if (!changed) return 0;
      if (diff) {
        print(unifiedDiff(path, bom + source, bom + output));
        return 1;
      }
      if (!check) writeText(path, bom + output);
      print(`${path}\n`);
      return check ? 1 : 0;
    },
  });

  printError(report.render());
  return exitCode;
}
