import { display, FileError } from "./files.js";
import type { ErrorCode } from "./files.js";

/** 設定・探索・入力・実行時のエラー。JSON 出力の `errors` の要素。 */
export interface ReportedError { path: string; code: ErrorCode; message: string }

export class Report {
  /** 同じ設定ファイルの誤りは、使うファイルの数だけ見つかるため、重複を除く。 */
  readonly #errors = new Map<string, ReportedError>();

  get errors(): ReportedError[] {
    return [...this.#errors.values()].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  }

  /** `path` は表示用のパス。 */
  add(path: string, error: unknown): void {
    const code = error instanceof FileError ? error.code : "internal-error";
    const entry = { path, code, message: (error as Error).message };
    this.#errors.set(JSON.stringify(entry), entry);
  }

  addAt(path: string, error: unknown): void {
    this.add(display(path), error);
  }

  render(): string {
    return this.errors.map(({ path, message }) => `${path}: ${message}\n`).join("");
  }
}
