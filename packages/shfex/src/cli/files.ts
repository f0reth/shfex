// ファイルとパスの共通処理。パスは "/" 区切りの絶対パスで扱う。
// ディレクトリは末尾の "/" を含まない（ルートは空文字列、ドライブのルートは "C:"）。
import { readFileSync, realpathSync, statSync, writeFileSync } from "node:fs";
import { relative, resolve, sep } from "node:path";

export type ErrorCode =
  | "not-found"
  | "read-error"
  | "write-error"
  | "invalid-utf8"
  | "invalid-config"
  | "unsupported-dialect"
  | "internal-error";

/** 1 つのファイルの処理だけを中止するエラー。 */
export class FileError extends Error {
  constructor(readonly code: ErrorCode, message: string) {
    super(message);
  }
}

const toSlashes = (path: string) => (sep === "\\" ? path.replaceAll("\\", "/") : path);

export function absolute(path: string): string {
  return toSlashes(resolve(path)).replace(/\/$/, "");
}

/**
 * 大文字と小文字の違いやシンボリックリンクを解決した、同じファイルなら同じになるパス。
 * パイプ（`<(...)`）など、解決できないものはそのまま返す。
 */
export function canonical(path: string): string {
  try {
    return absolute(realpathSync.native(path.includes("/") ? path : `${path}/`));
  } catch {
    return path;
  }
}

/** 作業ディレクトリからの相対パス。別のドライブなら絶対パス。 */
export function display(path: string): string {
  return toSlashes(relative("", `${path}/`)) || ".";
}

/** ルートなら undefined。 */
export function parent(path: string): string | undefined {
  const slash = path.lastIndexOf("/");
  return slash === -1 ? undefined : path.slice(0, slash);
}

export function isMissing(error: unknown): boolean {
  return ["ENOENT", "ENOTDIR"].includes((error as NodeJS.ErrnoException).code ?? "");
}

/** ファイルシステムのエラーを読み取りのエラーにする。それ以外はそのまま返す。 */
export function toFileError(error: unknown): unknown {
  if (isMissing(error)) return new FileError("not-found", "no such file or directory");
  const { code, message } = error as NodeJS.ErrnoException;
  return code === undefined || error instanceof FileError ? error : new FileError("read-error", message);
}

/** 先頭の BOM と、残りの内容に分ける。BOM がなければ空文字列。 */
export function splitBom(text: string): { bom: string; source: string } {
  const length = text.startsWith("\ufeff") ? 1 : 0;
  return { bom: text.slice(0, length), source: text.slice(length) };
}

/** 不正な UTF-8 はエラーにする。書き戻しても残るように、BOM は保持する。 */
export function decode(bytes: Uint8Array): string {
  try {
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    throw new FileError("invalid-utf8", "the file is not valid UTF-8");
  }
}

export function readText(path: string): string {
  let bytes;
  try {
    bytes = readFileSync(path);
  } catch (error) {
    throw toFileError(error);
  }
  return decode(bytes);
}

/** 通常のファイルでないか、読み取れなければ null。名前付きパイプなどは、読み取りが終わらないことがある。 */
export function readIfPossible(path: string): string | null {
  try {
    if (!statSync(path).isFile()) return null;
    return splitBom(readText(path)).source;
  } catch {
    return null;
  }
}

export function writeText(path: string, text: string): void {
  try {
    writeFileSync(path, text);
  } catch (error) {
    throw new FileError("write-error", (error as Error).message);
  }
}
