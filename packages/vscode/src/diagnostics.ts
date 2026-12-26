// Lint の実行と、診断の表示。
import type { Diagnostic, LintOptions } from "shfex";
import * as vscode from "vscode";
import { StoppedError, type EngineClient } from "./client.js";
import { toRange } from "./edits.js";
import { Files } from "./files.js";
import { ConfigError, fileUri, type SettingsLoader } from "./settings.js";

/** 入力が止まってから Lint を始めるまでの時間。 */
const DEBOUNCE_MS = 150;

const SEVERITIES = {
  error: vscode.DiagnosticSeverity.Error,
  warning: vscode.DiagnosticSeverity.Warning,
  info: vscode.DiagnosticSeverity.Information,
};

const RULES_URL = "https://github.com/f0reth/shfex/blob/main/docs/rules";

export interface Finding { diagnostic: Diagnostic; shown: vscode.Diagnostic }
export interface LintedDocument {
  source: string;
  options: LintOptions;
  /** 構文エラーがなければ true。 */
  isValid: boolean;
  findings: Finding[];
}

/** 差分の表示や出力など、保存できない文書は対象外とする。 */
export function isSupported({ languageId, uri, isUntitled }: vscode.TextDocument): boolean {
  return languageId === "shellscript" && (isUntitled || vscode.workspace.fs.isWritableFileSystem(uri.scheme) === true);
}

/** `shfex.lint.run` の値。 */
export function lintRun(document: vscode.TextDocument): "onType" | "onSave" | "off" {
  return vscode.workspace.getConfiguration("shfex", document).get("lint.run", "onType");
}

function show({ code, message, severity, range }: Diagnostic): vscode.Diagnostic {
  const shown = new vscode.Diagnostic(toRange(range), message, SEVERITIES[severity]);
  // ルール以外の診断には、説明のページがない。
  shown.code = /^SH\d+$/.test(code)
    ? { value: code, target: vscode.Uri.parse(`${RULES_URL}/${code}.md`) }
    : code;
  shown.source = "shfex";
  return shown;
}

export class Linter implements vscode.Disposable {
  readonly #collection = vscode.languages.createDiagnosticCollection("shfex");
  readonly #timers = new Map<vscode.TextDocument, ReturnType<typeof setTimeout>>();
  /** 最後の版の結果。Quick Fix と共有する。 */
  readonly #results = new Map<
    vscode.TextDocument,
    { version: number; result: Promise<LintedDocument | undefined> }
  >();

  constructor(
    private readonly client: EngineClient,
    private readonly settings: SettingsLoader,
    private readonly log: vscode.LogOutputChannel,
  ) {}

  /** 対象外なら undefined。 */
  lint(document: vscode.TextDocument): Promise<LintedDocument | undefined> {
    const { version } = document;
    const known = this.#results.get(document);
    if (known?.version === version) return known.result;
    const result = this.#lint(document);
    this.#results.set(document, { version, result });
    return result;
  }

  async #lint(document: vscode.TextDocument): Promise<LintedDocument | undefined> {
    const source = document.getText();
    const config = await this.settings.get(document, "lint");
    if (!config) return undefined;
    const uri = fileUri(document);
    const files = new Files(uri);
    // `__proto__` という名前のファイルも、通常のキーとして扱う。
    const sources: Record<string, string | null> = Object.create(null);
    const options = { dialect: config.dialect, rules: config.rules, filename: uri.path, sources };
    let result = await this.client.call("lint", source, options);
    while (result.missingSources.length > 0) {
      const read = async (path: string) => {
        sources[path] = (await files.readIfExists(path).catch(() => undefined)) ?? null;
      };
      await Promise.all(result.missingSources.map(read));
      result = await this.client.call("lint", source, options);
    }
    const { dialect, syntaxValid, diagnostics } = result;
    // CLI の探索と同じく、未対応の方言のファイルは対象外とする。
    if (dialect === null) return undefined;
    const findings = diagnostics.map((diagnostic) => ({ diagnostic, shown: show(diagnostic) }));
    return { source, options, isValid: syntaxValid, findings };
  }

  /** `event` で Lint を実行する設定なら、結果を表示する。 */
  update(document: vscode.TextDocument, event: "change" | "save"): void {
    if (!isSupported(document)) return;
    const run = lintRun(document);
    if (run === "off") return this.#hide(document);
    if (run === "onSave" && event === "change") return;
    clearTimeout(this.#timers.get(document));
    this.#timers.set(document, setTimeout(() => void this.#publish(document), event === "change" ? DEBOUNCE_MS : 0));
  }

  /** `path` のファイルを `source` で読み込む文書をやり直す。 */
  async refreshSourcing(path: string): Promise<void> {
    for (const [document, { result }] of this.#results) {
      const linted = await result.catch(() => undefined);
      if (this.#results.get(document)?.result !== result || linted?.options.sources?.[path] === undefined) continue;
      this.#results.delete(document);
      this.update(document, "save");
    }
  }

  /** 設定やバックエンドが変わった場合に、すべての文書をやり直す。 */
  refresh(): void {
    this.settings.clear();
    this.#results.clear();
    for (const document of vscode.workspace.textDocuments) this.update(document, "save");
  }

  async #publish(document: vscode.TextDocument): Promise<void> {
    this.#timers.delete(document);
    const linting = this.lint(document);
    let shown: vscode.Diagnostic[];
    try {
      shown = (await linting)?.findings.map((finding) => finding.shown) ?? [];
    } catch (error) {
      if (error instanceof StoppedError) return;
      if (error instanceof ConfigError) {
        const diagnostic = new vscode.Diagnostic(new vscode.Range(0, 0, 0, 0), error.message);
        diagnostic.code = "invalid-config";
        diagnostic.source = "shfex";
        shown = [diagnostic];
      } else {
        this.log.error(error as Error);
        shown = [];
      }
    }
    // 待っている間に、文書が閉じられたか、新しい結果に置き換えられた。
    if (this.#results.get(document)?.result === linting) this.#collection.set(document.uri, shown);
  }

  #hide(document: vscode.TextDocument): void {
    clearTimeout(this.#timers.get(document));
    this.#timers.delete(document);
    this.#collection.delete(document.uri);
  }

  close(document: vscode.TextDocument): void {
    this.#hide(document);
    this.#results.delete(document);
  }

  dispose(): void {
    for (const timer of this.#timers.values()) clearTimeout(timer);
    this.#results.clear();
    this.#collection.dispose();
  }
}
