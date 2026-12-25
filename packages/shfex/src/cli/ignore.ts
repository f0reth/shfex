// 無視ファイルの読み込み。解釈と判定は `../ignore.ts` が担う。
import { existsSync, readFileSync, statSync } from "node:fs";
import { resolve } from "node:path";
import { Ignores } from "../ignore.js";
import { isMissing, parent } from "./files.js";

function readIfExists(path: string): string | undefined {
  try {
    return readFileSync(path, "utf8");
  } catch (error) {
    if (isMissing(error) || (error as NodeJS.ErrnoException).code === "EISDIR") return undefined;
    throw error;
  }
}

/** worktree とサブモジュールの `.git` は、実際のディレクトリの場所を書いたファイル。 */
function gitDirectory(directory: string): string {
  let git = `${directory}/.git`;
  if (statSync(git).isFile()) {
    const link = /^gitdir: (.*)/.exec(readFileSync(git, "utf8"))?.[1];
    if (link !== undefined) git = resolve(`${directory}/`, link);
    git = resolve(git, readIfExists(`${git}/commondir`)?.trim() ?? "");
  }
  return git;
}

/** `directory` の直下に適用するもの。`outer` は親ディレクトリに適用するもの。 */
export function enter(outer: Ignores, directory: string): Ignores {
  const git = existsSync(`${directory}/.git`) ? gitDirectory(directory) : undefined;
  return outer.enter(directory, {
    ignore: readIfExists(`${directory}/.ignore`),
    gitignore: readIfExists(`${directory}/.gitignore`),
    repository: git === undefined ? undefined : {
      exclude: readIfExists(`${git}/info/exclude`),
      config: readIfExists(`${git}/config`),
    },
  });
}

/**
 * リポジトリのルートから `directory` まで。リポジトリの外では、`top` から `directory` まで。
 * `directory` 自体が無視されていれば undefined。
 */
export function open(directory: string, top: string): Ignores | undefined {
  const chain: string[] = [];
  let current: string | undefined = directory;
  for (; current !== undefined; current = parent(current)) {
    chain.unshift(current);
    if (existsSync(`${current}/.git`)) break;
  }
  if (current === undefined) chain.splice(0, chain.indexOf(chain.includes(top) ? top : directory));
  let ignores = Ignores.none;
  for (const path of chain) {
    if (ignores.matches(path, true)) return undefined;
    ignores = enter(ignores, path);
  }
  return ignores;
}
