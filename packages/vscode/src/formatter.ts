// Format Document と Format on Save。
import * as vscode from "vscode";
import { StoppedError, type EngineClient } from "./client.js";
import { isSupported } from "./diagnostics.js";
import { toTextEdits } from "./edits.js";
import { ConfigError, type SettingsLoader } from "./settings.js";

export class Formatter implements vscode.DocumentFormattingEditProvider {
  constructor(
    private readonly client: EngineClient,
    private readonly settings: SettingsLoader,
  ) {}

  /** スタイルは 1 つだけなので、エディターのインデントの設定は使わない。 */
  async provideDocumentFormattingEdits(document: vscode.TextDocument): Promise<vscode.TextEdit[]> {
    if (!isSupported(document)) return [];
    const source = document.getText();
    try {
      const config = await this.settings.get(document, "format");
      if (!config) return [];
      const result = await this.client.call("format", source, {
        dialect: config.dialect,
        filename: document.uri.path,
      });
      // 構文エラーは診断として表示される。
      return result.ok ? toTextEdits(source, result.output) : [];
    } catch (error) {
      // 設定の誤りは診断として表示される。
      if (error instanceof ConfigError || error instanceof StoppedError) return [];
      throw error;
    }
  }
}
