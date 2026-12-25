// Quick Fix と Fix All。
import type { Diagnostic, TextEdit } from "shfex";
import * as vscode from "vscode";
import { StoppedError, type EngineClient } from "./client.js";
import { isSupported, lintRun, type Finding, type LintedDocument, type Linter } from "./diagnostics.js";
import { applyEdits, toTextEdits } from "./edits.js";
import { ConfigError } from "./settings.js";

const { QuickFix, SourceFixAll } = vscode.CodeActionKind;
const FIX_ALL = SourceFixAll.append("shfex");

function insertion(line: number, character: number, newText: string): TextEdit {
  const position = { line, character };
  return { range: { start: position, end: position }, newText };
}

/** `finding` を抑制するコメントを置ける可能性がある位置。適用範囲の狭い順。 */
function suppressions(source: string, { code, range }: Diagnostic): { title: string; edit: TextEdit }[] {
  const lines = source.split("\n").map((line) => line.replace(/\r$/, ""));
  const eol = source.includes("\r\n") ? "\r\n" : "\n";
  const { line } = range.start;
  // 行継続の途中には、コメントを置けない。
  const isContinued = (at: number) => lines[at]!.endsWith("\\");
  let first = line;
  while (first > 0 && isContinued(first - 1)) first--;
  const indent = /^[ \t]*/.exec(lines[first]!)![0];
  const comment = `# shfex-ignore ${code}`;
  const command = { title: "this command", edit: insertion(first, 0, `${indent}${comment}${eol}`) };
  if (isContinued(line)) return [command];
  return [{ title: "this line", edit: insertion(line, lines[line]!.length, ` ${comment}`) }, command];
}

const countSyntaxErrors = (diagnostics: Diagnostic[]) =>
  diagnostics.filter(({ code }) => code === "syntax-error").length;

export class CodeActions implements vscode.CodeActionProvider {
  static readonly metadata = { providedCodeActionKinds: [QuickFix, FIX_ALL] };

  constructor(
    private readonly client: EngineClient,
    private readonly linter: Linter,
  ) {}

  async provideCodeActions(
    document: vscode.TextDocument,
    range: vscode.Range,
    { only }: vscode.CodeActionContext,
  ): Promise<vscode.CodeAction[]> {
    if (!isSupported(document)) return [];
    try {
      const linted = await this.linter.lint(document);
      if (!linted) return [];
      // Fix All は、明示的に要求された場合だけ返す。
      if (only?.contains(FIX_ALL)) return await this.#fixAll(document.uri, linted);
      if (only && !only.contains(QuickFix)) return [];
      if (lintRun(document) === "off") return [];
      const findings = linted.findings.filter(({ shown }) => shown.range.intersection(range));
      const actions = findings.flatMap((finding) => this.#fixes(document.uri, linted, finding));
      // 抑制コメントの位置は Lint で確かめるため、範囲選択では候補を出さない。
      if (!range.isSingleLine) return actions;
      const ignores = findings.map((finding) => this.#suppress(document.uri, linted, finding));
      return [...actions, ...(await Promise.all(ignores)).flat()];
    } catch (error) {
      if (error instanceof ConfigError || error instanceof StoppedError) return [];
      throw error;
    }
  }

  #action(title: string, kind: vscode.CodeActionKind, uri: vscode.Uri, source: string, output: string) {
    const edits = toTextEdits(source, output);
    if (edits.length === 0) return undefined;
    const action = new vscode.CodeAction(title, kind);
    action.edit = new vscode.WorkspaceEdit();
    action.edit.set(uri, edits);
    return action;
  }

  #fixes(uri: vscode.Uri, { source }: LintedDocument, { diagnostic, shown }: Finding): vscode.CodeAction[] {
    return diagnostic.fixes.flatMap(({ title, safety, edits }, index) => {
      const label = safety === "safe" ? title : `${title} (may change behavior)`;
      const action = this.#action(label, QuickFix, uri, source, applyEdits(source, edits));
      if (!action) return [];
      action.diagnostics = [shown];
      action.isPreferred = index === 0 && safety === "safe";
      return [action];
    });
  }

  /** 実際に抑制できる最も狭い範囲と、ファイル全体。 */
  async #suppress(
    uri: vscode.Uri,
    { source, options, findings }: LintedDocument,
    { diagnostic, shown }: Finding,
  ): Promise<vscode.CodeAction[]> {
    const { code, range } = diagnostic;
    if (!/^SH\d+$/.test(code)) return [];
    const create = (scope: string, output: string) => {
      const action = this.#action(`Ignore ${code} for ${scope}`, QuickFix, uri, source, output);
      if (action) action.diagnostics = [shown];
      return action ? [action] : [];
    };
    const syntaxErrors = countSyntaxErrors(findings.map((finding) => finding.diagnostic));
    /** コメントが文字列の一部になった場合や、置けない位置だった場合は、診断が減らないか、構文エラーが増える。 */
    const works = async (output: string, addedLines: number) => {
      const { diagnostics } = await this.client.call("lint", output, options);
      const isLeft = diagnostics.some(
        (other) =>
          other.code === code &&
          other.range.start.line === range.start.line + addedLines &&
          other.range.start.character === range.start.character,
      );
      return !isLeft && diagnostics.length < findings.length && countSyntaxErrors(diagnostics) <= syntaxErrors;
    };
    const actions: vscode.CodeAction[] = [];
    for (const { title, edit } of suppressions(source, diagnostic)) {
      const output = applyEdits(source, [edit]);
      if (await works(output, edit.newText.endsWith("\n") ? 1 : 0)) {
        actions.push(...create(title, output));
        break;
      }
    }
    const eol = source.includes("\r\n") ? "\r\n" : "\n";
    const top = source.startsWith("#!") && source.includes("\n") ? 1 : 0;
    const output = applyEdits(source, [insertion(top, 0, `# shfex-ignore-file ${code}${eol}`)]);
    if (await works(output, 1)) actions.push(...create("this file", output));
    return actions;
  }

  /** CLI の `check --fix` と同じく、安全な修正だけを適用する。 */
  async #fixAll(uri: vscode.Uri, { source, options, isValid }: LintedDocument): Promise<vscode.CodeAction[]> {
    if (!isValid) return [];
    const result = await this.client.call("fix", source, options);
    if (!result.ok) return [];
    const action = this.#action("Fix all auto-fixable problems", FIX_ALL, uri, source, result.output);
    return action ? [action] : [];
  }
}
