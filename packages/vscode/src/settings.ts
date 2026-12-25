// 文書に適用する設定。探索と除外の規則は、CLI でファイルを直接指定し、`--force-exclude` を付けた場合と同じ。
import type { ConfigValues, ResolvedConfig } from "shfex";
import * as vscode from "vscode";
import type { EngineClient } from "./client.js";
import { ancestors, Files, parent, withDrive } from "./files.js";
import { isIgnored, isInExcludedDirectory } from "./ignore.js";

/** 設定に誤りがあり、文書を処理できない。 */
export class ConfigError extends Error {}

/** VS Code では Zsh や Fish なども "shellscript" になるが、方言は名前からは判定されない。 */
const OTHER_SHELL =
  /\.(?:zsh(?:rc|env|-theme)?|z(?:profile|login|logout)|fish|[a-z]*ksh(?:rc)?|t?csh(?:rc)?|yashrc|yash_profile)$/i;

/** 文書のファイル。無題の文書は、ワークスペースフォルダーの直下にあるものとする。 */
function fileUri({ uri, isUntitled }: vscode.TextDocument): vscode.Uri {
  if (!isUntitled) return uri;
  const folder = vscode.workspace.workspaceFolders?.[0]?.uri;
  // 保存先が決まっている文書は、絶対パスを持つ。
  const path = uri.path.startsWith("/") ? uri.path : `${folder?.path ?? ""}/${uri.path}`;
  return (folder ?? uri).with({ path });
}

export class SettingsLoader {
  readonly #cache = new Map<string, Promise<ResolvedConfig | undefined>>();

  constructor(private readonly client: EngineClient) {}

  /**
   * `operation` の対象外なら undefined。誤りがあれば `ConfigError`。
   * `editorDefaults` は、設定ファイルと `.editorconfig` にない項目だけに使う。
   */
  async get(
    document: vscode.TextDocument,
    operation: "lint" | "format",
    editorDefaults: ConfigValues = {},
  ): Promise<ResolvedConfig | undefined> {
    const key = JSON.stringify([document.uri.toString(), editorDefaults]);
    let settings = this.#cache.get(key);
    if (!settings) {
      settings = this.#load(fileUri(document), editorDefaults);
      this.#cache.set(key, settings);
      // 一時的な失敗を残さない。
      settings.catch(() => this.#cache.get(key) === settings && this.#cache.delete(key));
    }
    const config = await settings;
    return config?.excluded[operation] ? undefined : config;
  }

  clear(): void {
    this.#cache.clear();
  }

  async #load(uri: vscode.Uri, editorDefaults: ConfigValues): Promise<ResolvedConfig | undefined> {
    const files = new Files(uri);
    const { path } = uri;
    const top = vscode.workspace.getWorkspaceFolder(uri)?.uri.path.replace(/\/$/, "") ?? parent(path)!;
    if (isInExcludedDirectory(path, top)) return undefined;
    const config = await this.#resolve(files, withDrive(path), editorDefaults);
    if (config.dialect === "auto" && !config.included && OTHER_SHELL.test(path)) return undefined;
    if (config.respectGitignore && (await isIgnored(files, path, top))) return undefined;
    return config;
  }

  async #resolve(files: Files, target: string, editorDefaults: ConfigValues): Promise<ResolvedConfig> {
    const located = await Promise.all(
      ancestors(parent(target)!).map(async (directory) => {
        const paths = ["shfex.json", "shfex.jsonc", ".editorconfig"].map((name) => `${directory}/${name}`);
        const exists = await Promise.all(paths.map((path) => files.isFile(path)));
        const found = paths.filter((_, i) => exists[i]);
        return {
          configs: found.filter((path) => path !== paths[2]),
          editorConfigs: found.filter((path) => path === paths[2]),
        };
      }),
    );
    const configs = located.find(({ configs }) => configs.length > 0)?.configs ?? [];
    if (configs.length > 1) {
      throw new ConfigError(`${configs[0]}: shfex.json and shfex.jsonc are in the same directory`);
    }
    const request = {
      target,
      configPath: configs[0],
      editorConfigPaths: located.flatMap(({ editorConfigs }) => editorConfigs),
      files: {} as Record<string, string | null>,
      editorDefaults,
    };
    for (;;) {
      const result = await this.client.call("resolveConfig", request);
      switch (result.status) {
        case "resolved":
          return result.config;
        case "error":
          throw new ConfigError(result.errors.map(({ path, message }) => `${path}: ${message}`).join("\n"));
        case "needs-files":
          await Promise.all(
            result.paths.map(async (path) => {
              request.files[path] = await this.#read(files, path);
            }),
          );
      }
    }
  }

  async #read(files: Files, path: string): Promise<string | null> {
    if (!(await files.isFile(path))) return null;
    try {
      return new TextDecoder("utf-8", { fatal: true }).decode(await files.readBytes(path));
    } catch (error) {
      throw new ConfigError(`${path}: ${error instanceof TypeError ? "the file is not valid UTF-8" : (error as Error).message}`);
    }
  }
}
