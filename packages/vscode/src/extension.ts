import * as vscode from "vscode";
import { CodeActions } from "./actions.js";
import { EngineClient } from "./client.js";
import { Linter } from "./diagnostics.js";
import { Formatter } from "./formatter.js";
import { SettingsLoader } from "./settings.js";

/** 内容が変わると、他の文書の結果も変わりうるファイル。 */
const CONFIG_FILES = "**/{shfex.json,shfex.jsonc,.editorconfig,.gitignore,.ignore,info/exclude}";
/** 保存した場合に、監視の対象外でも反映するファイル。`extends` で参照されるファイルの名前は決まっていない。 */
const SAVED_CONFIG_FILES = /\.jsonc?$|\/(?:\.editorconfig|\.gitignore|\.ignore|info\/exclude)$/;

/** 戻り値はテストと計測で使う。 */
export function activate({ extensionUri, subscriptions }: vscode.ExtensionContext): EngineClient {
  const log = vscode.window.createOutputChannel("shfex", { log: true });
  const client = new EngineClient(extensionUri, log);
  const settings = new SettingsLoader(client);
  const linter = new Linter(client, settings, log);
  const refresh = () => linter.refresh();
  const watcher = vscode.workspace.createFileSystemWatcher(CONFIG_FILES);

  subscriptions.push(
    log,
    client,
    linter,
    watcher,
    watcher.onDidCreate(refresh),
    watcher.onDidChange(refresh),
    watcher.onDidDelete(refresh),
    vscode.workspace.onDidOpenTextDocument((document) => linter.update(document, "save")),
    vscode.workspace.onDidChangeTextDocument(({ document }) => linter.update(document, "change")),
    vscode.workspace.onDidSaveTextDocument((document) => {
      if (SAVED_CONFIG_FILES.test(document.uri.path)) refresh();
      else {
        linter.update(document, "save");
        void linter.refreshSourcing(document.uri.path);
      }
    }),
    vscode.workspace.onDidCloseTextDocument((document) => linter.close(document)),
    vscode.workspace.onDidChangeWorkspaceFolders(refresh),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration("shfex.backend")) client.dispose();
      if (event.affectsConfiguration("shfex")) refresh();
    }),
    // 監視の対象外にある設定ファイルの変更を反映する。
    vscode.window.onDidChangeWindowState(({ focused }) => {
      if (focused) refresh();
    }),
    vscode.languages.registerDocumentFormattingEditProvider("shellscript", new Formatter(client, settings)),
    vscode.languages.registerCodeActionsProvider(
      "shellscript",
      new CodeActions(client, linter),
      CodeActions.metadata,
    ),
  );
  refresh();
  return client;
}
