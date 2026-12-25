// ファイルの読み込みとパスの共通処理。`vscode.workspace.fs` だけを使う。
// パスは、設定の解決（`withDrive`）を除いて URI のパス（Windows では "/c:/a.sh"）で扱い、ディレクトリは末尾の "/" を含まない。
import * as vscode from "vscode";

/** ルートとドライブのルートなら undefined。 */
export function parent(path: string): string | undefined {
  const slash = path.lastIndexOf("/");
  return slash === -1 || /^\/[a-z]:$/i.test(path) ? undefined : path.slice(0, slash);
}

/** `path` 自身から、ルートまで。 */
export function ancestors(path: string): string[] {
  const above = parent(path);
  return above === undefined ? [path] : [path, ...ancestors(above)];
}

/** Windows の "/c:/a.sh" を、CLI が扱う絶対パスや設定ファイルでの表記と同じ "C:/a.sh" にする。 */
export function withDrive(path: string): string {
  return path.replace(/^\/([a-z]:)/i, (_, drive: string) => drive.toUpperCase());
}

/** 文書と同じファイルシステムのファイル。 */
export class Files {
  constructor(private readonly base: vscode.Uri) {}

  uri(path: string): vscode.Uri {
    // 設定ファイルには "C:/a.json" と書かれていることもある。
    return this.base.with({ path: path.startsWith("/") ? path : `/${path}`, query: "", fragment: "" });
  }

  /** 存在しないか、参照できなければ undefined。 */
  async type(path: string): Promise<vscode.FileType | undefined> {
    try {
      return (await vscode.workspace.fs.stat(this.uri(path))).type;
    } catch {
      return undefined;
    }
  }

  async isFile(path: string): Promise<boolean> {
    // シンボリックリンクは、リンク先の種類とともに `SymbolicLink` のビットを持つ。
    return (((await this.type(path)) ?? 0) & vscode.FileType.File) !== 0;
  }

  async readBytes(path: string): Promise<Uint8Array> {
    return vscode.workspace.fs.readFile(this.uri(path));
  }

  /** ファイルでなければ undefined。 */
  async readIfExists(path: string): Promise<string | undefined> {
    return (await this.isFile(path)) ? new TextDecoder().decode(await this.readBytes(path)) : undefined;
  }
}
