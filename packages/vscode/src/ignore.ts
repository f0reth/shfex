// 無視ファイルの読み込み。解釈と判定は CLI と共通。
import { FileType } from "vscode";
import { EXCLUDED_DIRECTORIES, Ignores, type IgnoreTexts } from "../../shfex/dist/ignore.js";
import { ancestors, parent, type Files } from "./files.js";

function resolvePath(base: string, path: string): string {
  if (/^[a-z]:\//i.test(path)) return `/${path}`;
  const segments: string[] = [];
  for (const segment of (path.startsWith("/") ? path : `${base}/${path}`).split("/")) {
    if (segment === "..") segments.pop();
    else if (segment !== "" && segment !== ".") segments.push(segment);
  }
  return `/${segments.join("/")}`;
}

/** リポジトリのルートでなければ undefined。 */
async function readRepository(files: Files, directory: string): Promise<IgnoreTexts["repository"]> {
  let git = `${directory}/.git`;
  const type = await files.type(git);
  if (type === undefined) return undefined;
  if (type & FileType.File) {
    // worktree とサブモジュールの `.git` は、実際のディレクトリの場所を書いたファイル。
    const link = /^gitdir: (.*)/.exec((await files.readIfExists(git)) ?? "")?.[1];
    if (link !== undefined) git = resolvePath(directory, link);
    git = resolvePath(git, (await files.readIfExists(`${git}/commondir`))?.trim() ?? "");
  }
  const [exclude, config] = await Promise.all(
    ["info/exclude", "config"].map((name) => files.readIfExists(`${git}/${name}`)),
  );
  return { exclude, config };
}

async function read(files: Files, directory: string): Promise<IgnoreTexts> {
  const [ignore, gitignore, repository] = await Promise.all([
    files.readIfExists(`${directory}/.ignore`),
    files.readIfExists(`${directory}/.gitignore`),
    readRepository(files, directory),
  ]);
  return { ignore, gitignore, repository };
}

/** ワークスペースフォルダー `top` の中で、常に除外するディレクトリにあるか。 */
export function isInExcludedDirectory(path: string, top: string): boolean {
  const relative = path.startsWith(`${top}/`) ? path.slice(top.length) : path;
  return relative.split("/").some((name) => EXCLUDED_DIRECTORIES.has(name));
}

/**
 * リポジトリの中ではそのルートから、外では `top` から、対象までの無視ファイルを適用する。
 */
export async function isIgnored(files: Files, path: string, top: string): Promise<boolean> {
  const directories = ancestors(parent(path)!);
  const texts = await Promise.all(directories.map((directory) => read(files, directory)));
  const root = texts.findIndex(({ repository }) => repository !== undefined);
  // `top` の外のファイルでは、そのディレクトリの無視ファイルだけを使う。
  const last = root === -1 ? Math.max(0, directories.indexOf(top)) : root;
  let ignores = Ignores.none;
  for (let i = last; i >= 0; i--) {
    const directory = directories[i]!;
    if (ignores.matches(directory, true)) return true;
    ignores = ignores.enter(directory, texts[i]!);
  }
  return ignores.matches(path, false);
}
