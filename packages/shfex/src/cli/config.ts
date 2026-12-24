// 設定ファイルと `.editorconfig` の探索と読み込み。解釈はコアの `resolveConfig` が担う。
import { statSync } from "node:fs";
import type { ConfigValues, Engine, ResolvedConfig } from "../types.js";
import { FileError, parent, readText } from "./files.js";
import type { Report } from "./report.js";

/** あるディレクトリの直下のファイルに適用する設定ファイル。 */
interface Located {
  configPath?: string;
  /** 最も近いディレクトリに、設定ファイルが 2 つある。 */
  isAmbiguous?: boolean;
  /** 近い順。 */
  editorConfigPaths: string[];
  /** コアが必要とした内容。 */
  files: Record<string, string | null>;
}

const isFile = (path: string) => statSync(path, { throwIfNoEntry: false })?.isFile() ?? false;

export class ConfigLoader {
  readonly #located = new Map<string, Located>();
  readonly #texts = new Map<string, string | null>();

  constructor(
    private readonly engine: Engine,
    private readonly report: Report,
    private readonly overrides: ConfigValues,
    /** `--config` のパス。 */
    private readonly configPath?: string,
  ) {}

  #locate(directory: string): Located {
    const known = this.#located.get(directory);
    if (known) return known;
    const above = parent(directory);
    const outer: Partial<Located> = above === undefined ? {} : this.#locate(above);
    const configs =
      this.configPath === undefined
        ? ["shfex.json", "shfex.jsonc"].map((name) => `${directory}/${name}`).filter(isFile)
        : [this.configPath];
    const editorConfig = `${directory}/.editorconfig`;
    const located: Located = {
      configPath: configs[0] ?? outer.configPath,
      isAmbiguous: configs.length > 0 ? configs.length > 1 : outer.isAmbiguous,
      editorConfigPaths: [
        ...(isFile(editorConfig) ? [editorConfig] : []),
        ...(outer.editorConfigPaths ?? []),
      ],
      files: {},
    };
    this.#located.set(directory, located);
    return located;
  }

  #read(path: string): string | null {
    let text = this.#texts.get(path);
    if (text === undefined) {
      try {
        text = readText(path).replace(/^\ufeff/, "");
      } catch (error) {
        if (!(error instanceof FileError && error.code === "not-found")) throw error;
        text = null;
      }
      this.#texts.set(path, text);
    }
    return text;
  }

  hasConfig(directory: string): boolean {
    return this.#locate(directory).configPath !== undefined;
  }

  /** `path` に適用する設定。誤りがあれば報告して undefined を返す。 */
  resolve(path: string): ResolvedConfig | undefined {
    const { isAmbiguous, ...located } = this.#locate(parent(path)!);
    const fail = (at: string, message: string) => {
      this.report.addAt(at, new FileError("invalid-config", message));
      return undefined;
    };
    if (isAmbiguous) {
      return fail(located.configPath!, "shfex.json and shfex.jsonc are in the same directory");
    }
    for (;;) {
      const result = this.engine.resolveConfig({
        target: path,
        overrides: this.overrides,
        ...located,
      });
      switch (result.status) {
        case "resolved":
          return result.config;
        case "error":
          for (const error of result.errors) fail(error.path, error.message);
          return undefined;
        case "needs-files":
          for (const needed of result.paths) {
            try {
              located.files[needed] = this.#read(needed);
            } catch (error) {
              return fail(needed, (error as Error).message);
            }
          }
      }
    }
  }
}
