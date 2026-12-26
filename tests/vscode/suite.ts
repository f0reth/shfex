// VS Code の Extension Host で動くテスト。Desktop と Web で共通。
import type { Diagnostic } from "shfex";
import * as vscode from "vscode";
import type { EngineClient } from "../../packages/vscode/src/client.js";
import { applyEdits, toTextEdits } from "../../packages/vscode/src/edits.js";

interface Expected { path: string; diagnostics: Diagnostic[]; formatted: string; fixed: string }

const root = vscode.workspace.workspaceFolders![0]!.uri;
const at = (path: string) => vscode.Uri.joinPath(root, path);
const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
const read = async (path: string) => new TextDecoder().decode(await vscode.workspace.fs.readFile(at(path)));

function equal(actual: unknown, expected: unknown, label = "value"): void {
  const [a, b] = [JSON.stringify(actual, null, 1), JSON.stringify(expected, null, 1)];
  if (a !== b) throw new Error(`${label}\nactual: ${a}\nexpected: ${b}`);
}

/** `check` が例外を投げなくなるまで待つ。 */
async function eventually(check: () => void | PromiseLike<void>): Promise<void> {
  const deadline = Date.now() + 10_000;
  for (;;) {
    try {
      return await check();
    } catch (error) {
      if (Date.now() > deadline) throw error;
      await sleep(20);
    }
  }
}

/** Windows では、他のプロセスが読み取っている間は書き込めない。 */
const write = (path: string, text: string) =>
  eventually(() => vscode.workspace.fs.writeFile(at(path), new TextEncoder().encode(text)));

async function open(path: string): Promise<vscode.TextDocument> {
  const document = await vscode.workspace.openTextDocument(at(path));
  await vscode.window.showTextDocument(document);
  return document;
}

/** エディターのコマンドを、`check` を満たすまで実行する。エディターの準備ができるまでは何も起きない。 */
async function command(document: vscode.TextDocument, id: string, args: object | undefined, check: () => void) {
  await eventually(async () => {
    await vscode.window.showTextDocument(document);
    await vscode.commands.executeCommand(id, args);
    check();
  });
}
const lines = (text: string) => text.split(/\r?\n/);

const SEVERITIES = ["error", "warning", "info"];
const shown = (uri: vscode.Uri) =>
  vscode.languages
    .getDiagnostics(uri)
    .filter(({ source }) => source === "shfex")
    .map(({ code, message, severity, range: { start, end } }) => [
      typeof code === "object" ? code.value : code, message, SEVERITIES[severity], start.line, start.character, end.line, end.character,
    ]);
const codes = (document: vscode.TextDocument) => shown(document.uri).map(([code]) => code);

/**
 * VS Code は、待っている間に他の拡張機能が Code Action を登録すると、要求を取り消して空の結果を返す。
 * 起動の直後に起こるため、候補があるはずなら、得られるまでやり直す。
 */
async function actions(document: vscode.TextDocument, range: vscode.Range, kind: string, isExpected = true) {
  let list: vscode.CodeAction[] = [];
  await eventually(async () => {
    list = await vscode.commands.executeCommand("vscode.executeCodeActionProvider", document.uri, range, kind);
    if (isExpected) equal(list.length > 0, true, `${document.uri.path}: ${kind}`);
  });
  return list;
}
const all = (document: vscode.TextDocument) => new vscode.Range(0, 0, document.lineCount, 0);
const point = (line: number, character: number) => new vscode.Range(line, character, line, character);

async function apply(list: vscode.CodeAction[], title: string): Promise<void> {
  const action = list.find((action) => action.title === title);
  if (!action) throw new Error(`no action "${title}" in ${JSON.stringify(list.map((action) => action.title))}`);
  equal(await vscode.workspace.applyEdit(action.edit!), true, "applyEdit");
}

async function set(section: string, key: string, value: unknown): Promise<void> {
  await vscode.workspace.getConfiguration(section).update(key, value, vscode.ConfigurationTarget.Global);
}

const tests: Record<string, () => Promise<void>> = {
  async "the results match the CLI"() {
    for (const { path, diagnostics, formatted, fixed } of JSON.parse(await read("expected.json")) as Expected[]) {
      const original = await read(path);
      const document = await open(path);
      const expected = diagnostics.map(({ code, message, severity, range: { start, end } }) => [
        code, message, severity, start.line, start.character, end.line, end.character,
      ]);
      if (expected.length === 0) await sleep(300);
      await eventually(() => equal(shown(document.uri), expected, `${path}: diagnostics`));

      await command(document, "editor.action.formatDocument", undefined, () =>
        equal(lines(document.getText()), lines(formatted), `${path}: format`),
      );
      const eol = formatted.includes("\r\n") ? vscode.EndOfLine.CRLF : vscode.EndOfLine.LF;
      equal(document.eol, eol, `${path}: eol`);
      await document.save();
      equal(await read(path), formatted, `${path}: format`);

      await write(path, original);
      await eventually(() => equal(document.getText(), original, `${path}: revert`));
      for (const { edit } of await actions(document, all(document), "source.fixAll.shfex", fixed !== original)) {
        await vscode.workspace.applyEdit(edit!);
      }
      await document.save();
      equal(await read(path), fixed, `${path}: fix`);
    }
  },

  async "edits replace only the changed part"() {
    for (const [source, output, expected] of [
      ["a\nb\nc\n", "a\nx\nc\n", [1, 0, 1, 1, "x"]],
      ["a\n\nb\n", "a\nb\n", [1, 0, 2, 0, ""]],
      ["a\r\nb\r\n", "a\r\n\r\nb\r\n", [1, 0, 1, 0, "\r\n"]],
      // 一部の CRLF が残る、Lint の修正。
      ["a \r\nb\r\n", "a\nb\r\n", [0, 1, 0, 2, ""]],
      // 前半か後半だけが同じサロゲートペア。
      ["x😀y", "x😁y", [0, 1, 0, 3, "😁"]],
      ["x\u{1F600}y", "x\u{1FA00}y", [0, 1, 0, 3, "\u{1FA00}"]],
      ["x\u{1F600}y", "x\u{1F600}\u{1F600}y", [0, 3, 0, 3, "\u{1F600}"]],
      ["", "a\n", [0, 0, 0, 0, "a\n"]],
      ["a\n", "", [0, 0, 1, 0, ""]],
    ] as [string, string, unknown[]][]) {
      const [edit, ...rest] = toTextEdits(source, output);
      const { start, end } = edit!.range;
      equal([start.line, start.character, end.line, end.character, edit!.newText], expected, JSON.stringify(source));
      equal(rest.length, 0);
      equal(applyEdits(source, [edit!]).replaceAll("\r", ""), output.replaceAll("\r", ""));
    }
    equal(toTextEdits("a\r\n", "a\n").map(({ newEol }) => newEol), [vscode.EndOfLine.LF]);
    equal(toTextEdits("a\r\nb\r\n", "a\nb\r\n"), []);
  },

  async "lints while typing, and clears the result on close"() {
    const document = await open("defaults/typing.sh");
    const edit = new vscode.WorkspaceEdit();
    edit.insert(document.uri, new vscode.Position(1, 0), "echo $1\n");
    await vscode.workspace.applyEdit(edit);
    await eventually(() => equal(codes(document), ["SH001"]));
    const code = vscode.languages.getDiagnostics(document.uri).find(({ source }) => source === "shfex")?.code;
    const target = typeof code === "object" ? code.target.toString() : undefined;
    equal(target, "https://github.com/f0reth/shfex/blob/main/docs/rules/SH001.md");
    await vscode.commands.executeCommand("workbench.action.files.revert");
    await eventually(() => equal(codes(document), []));
  },

  async "quick fixes"() {
    const document = await open("defaults/crlf.sh");
    vscode.window.activeTextEditor!.selection = new vscode.Selection(0, 9, 0, 9);
    // `executeCodeActionProvider` の戻り値は改行コードの変更を含まないため、エディターのコマンドで適用する。
    await vscode.commands.executeCommand("editor.action.codeAction", { kind: "quickfix", apply: "first" });
    await eventually(() => equal([document.eol], [vscode.EndOfLine.LF], "eol"));
    await document.save();
    equal(await read("defaults/crlf.sh"), "#!/bin/sh\necho hi\n");

    const script = await open("defaults/a.sh");
    await eventually(() => equal(codes(script).includes("SH004"), true));
    const list = await actions(script, point(2, 6), "quickfix");
    equal(list.find(({ isPreferred }) => isPreferred)?.title.includes("behavior"), false, "preferred");
    await apply(list, list.find(({ isPreferred }) => isPreferred)!.title);
    equal(script.lineAt(2).text, "name=$(date)");
    // 絵文字の後ろの位置。
    const quote = await actions(script, point(5, 18), "quickfix");
    await apply(quote, quote.find(({ title }) => title.includes("behavior"))!.title);
    equal(script.lineAt(5).text, '  echo $name 😀 "$name"');
  },

  async "suppression comments"() {
    const document = await vscode.workspace.openTextDocument({
      language: "shellscript",
      content: "#!/bin/sh\necho $1\nrun \\\n  $2 \\\n  c\ncat <<EOF\n$(echo $3)\nEOF\n",
    });
    await vscode.window.showTextDocument(document);
    await eventually(() => equal(codes(document), ["SH001", "SH001", "SH001"]));
    // 下から順に適用し、位置を変えない。
    equal(
      (await actions(document, point(6, 8), "quickfix")).map(({ title }) => title).filter((title) => title.startsWith("Ignore")),
      ["Ignore SH001 for this file"],
    );
    await apply(await actions(document, point(3, 3), "quickfix"), "Ignore SH001 for this command");
    await apply(await actions(document, point(1, 6), "quickfix"), "Ignore SH001 for this line");
    equal(
      document.getText(),
      "#!/bin/sh\necho $1 # shfex-ignore SH001\n# shfex-ignore SH001\nrun \\\n  $2 \\\n  c\ncat <<EOF\n$(echo $3)\nEOF\n",
    );
    await eventually(() => equal(codes(document), ["SH001"]));
    await apply(await actions(document, point(7, 8), "quickfix"), "Ignore SH001 for this file");
    equal(document.lineAt(1).text, "# shfex-ignore-file SH001");
  },

  async "suppression comments do not break line continuations"() {
    for (const [content, code, at, titles] of [
      // 行末に置くと構文エラーになる。
      ["[[ $a == $b \\\n ]] && echo $b $c $d $e $f\n", "SH015", point(0, 0), ["this file"]],
      // 行末に置くと、構文は正しいまま別のコマンドに分かれる。
      ["#!/bin/sh\n[ $a == $b \\\n ] && echo $b\n", "SH009", point(1, 6), ["this command", "this file"]],
    ] as [string, string, vscode.Range, string[]][]) {
      const document = await vscode.workspace.openTextDocument({ language: "shellscript", content });
      await vscode.window.showTextDocument(document);
      await eventually(() => equal(codes(document).includes(code), true, code));
      equal(
        (await actions(document, at, "quickfix"))
          .map(({ title }) => title)
          .filter((title) => title.startsWith(`Ignore ${code}`)),
        titles.map((title) => `Ignore ${code} for ${title}`),
      );
    }
  },

  async "format on save does not depend on the indentation of the editor"() {
    const document = await open("defaults/on-save.sh");
    await set("editor", "formatOnSave", true);
    try {
      vscode.window.activeTextEditor!.options = { insertSpaces: true, tabSize: 6 };
      const edit = new vscode.WorkspaceEdit();
      edit.insert(document.uri, new vscode.Position(document.lineCount, 0), "echo end\n");
      await vscode.workspace.applyEdit(edit);
      await document.save();
      equal((await read("defaults/on-save.sh")).includes("\n\techo $name"), true, document.getText());
    } finally {
      await set("editor", "formatOnSave", undefined);
    }
  },

  async "new scripts use tabs and LF"() {
    // 言語を限定しない設定より、拡張機能の既定値を優先する。
    await set("editor", "insertSpaces", true);
    await set("files", "eol", "\r\n");
    try {
      const untitled = await vscode.workspace.openTextDocument({ language: "shellscript" });
      for (const document of [untitled, await open("defaults/empty.sh")]) {
        const editor = await vscode.window.showTextDocument(document);
        await eventually(() => equal(editor.options.insertSpaces, false, `${document.uri}: insertSpaces`));
        await command(document, "tab", undefined, () => equal(document.getText().startsWith("\t"), true, "tab"));
        await editor.edit((edit) => edit.insert(new vscode.Position(0, 0), "a\n"));
        equal(document.eol, vscode.EndOfLine.LF, `${document.uri}: eol`);
      }
    } finally {
      await set("editor", "insertSpaces", undefined);
      await set("files", "eol", undefined);
      await vscode.commands.executeCommand("workbench.action.files.revert");
    }
  },

  async "scripts of other shells are skipped"() {
    const document = await open("defaults/a.fish");
    equal(document.languageId, "shellscript");
    await sleep(300);
    equal(codes(document), []);
  },

  async "configuration changes and errors are reflected"() {
    const document = await open("config/a.sh");
    await eventually(() => equal(codes(document), ["SH001"]));
    await write("config/shfex.json", '{ "lint": { "ignore": ["SH001"] } }');
    await eventually(() => equal(codes(document), []));
    await write("config/shfex.json", '{ "unknown": 1 }');
    await eventually(() => equal(codes(document), ["invalid-config"]));
    await write("config/shfex.json", "{}");
    await eventually(() => equal(codes(document), ["SH001"]));
  },

  async "changes to .git/info/exclude are reflected"() {
    const document = await open("config/a.sh");
    await eventually(() => equal(codes(document), ["SH001"]));
    const original = await read(".git/info/exclude");
    await write(".git/info/exclude", "config/a.sh\n");
    await eventually(() => equal(codes(document), []));
    await write(".git/info/exclude", original);
    await eventually(() => equal(codes(document), ["SH001"]));
  },

  async "absolute paths in extends"() {
    // Windows では、CLI の作業ディレクトリと同じく "C:/..." と書く。
    const base = at("config/base.json").path.replace(/^\/([a-z]):/i, (_, drive: string) => `${drive.toUpperCase()}:`);
    const document = await open("config/a.sh");
    await eventually(() => equal(codes(document), ["SH001"]));
    await write("config/base.json", '{ "files": { "exclude": ["a.sh"] } }');
    await write("config/shfex.json", JSON.stringify({ extends: base }));
    await eventually(() => equal(codes(document), []));
    await write("config/shfex.json", "{}");
    await eventually(() => equal(codes(document), ["SH001"]));
  },

  async "changes to sourced files are reflected"() {
    const document = await open("sourcing/a.sh");
    await sleep(300);
    equal(codes(document), []);
    const library = await open("sourcing/lib.sh");
    const edit = new vscode.WorkspaceEdit();
    edit.replace(library.uri, new vscode.Range(1, 0, 1, 4), "other");
    await vscode.workspace.applyEdit(edit);
    await library.save();
    await eventually(() => equal(codes(document), ["SH017"]));
  },

  async "lint.run"() {
    const document = await open("config/a.sh");
    try {
      await set("shfex", "lint.run", "off");
      await eventually(() => equal(codes(document), []));
      equal((await actions(document, point(1, 6), "quickfix", false)).length, 0);
      await set("shfex", "lint.run", "onSave");
      await eventually(() => equal(codes(document), ["SH001"]));
      const edit = new vscode.WorkspaceEdit();
      edit.insert(document.uri, new vscode.Position(2, 0), "echo $2\n");
      await vscode.workspace.applyEdit(edit);
      await sleep(400);
      equal(codes(document), ["SH001"]);
      await document.save();
      await eventually(() => equal(codes(document), ["SH001", "SH001"]));
    } finally {
      await set("shfex", "lint.run", undefined);
    }
  },

  async "backends can be selected"() {
    const client = vscode.extensions.getExtension<EngineClient>("f0reth.shfex-vscode")!.exports;
    const document = await open("config/a.sh");
    console.log(`auto: ${await client.backend()}`);
    try {
      for (const backend of ["js", "wasm"]) {
        await set("shfex", "backend", backend);
        await eventually(async () => equal(await client.backend(), backend));
        await eventually(() => equal(codes(document).includes("SH001"), true));
      }
    } finally {
      await set("shfex", "backend", undefined);
    }
  },
};

export async function run(): Promise<void> {
  const failures: string[] = [];
  for (const [name, test] of Object.entries(tests)) {
    try {
      await test();
      console.log(`ok: ${name}`);
    } catch (error) {
      failures.push(name);
      console.error(`FAILED: ${name}\n${(error as Error).stack}`);
    }
    await vscode.commands.executeCommand("workbench.action.closeAllEditors");
  }
  if (failures.length > 0) throw new Error(`${failures.length} tests failed: ${failures.join(", ")}`);
}
