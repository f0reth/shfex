// 処理するファイルの探索（plan.md の 9章）。
import { closeSync, openSync, readdirSync, readSync, statSync } from "node:fs";
import { basename, extname } from "node:path";
import { EXCLUDED_DIRECTORIES, type Ignores } from "../ignore.js";
import type { Engine, ResolvedConfig } from "../types.js";
import type { ConfigLoader } from "./config.js";
import { absolute, canonical, display, parent, splitBom, toFileError } from "./files.js";
import { enter, open } from "./ignore.js";
import type { Report } from "./report.js";

export interface Target {
  path: string;
  /** 引数で直接指定されたファイル。 */
  isExplicit: boolean;
  config: ResolvedConfig;
}

const SCRIPT =
  /\.(?:sh|bash|bats|zsh|zsh-theme)$|^\.(?:bashrc|bash_profile|bash_login|bash_logout|bash_aliases|zshrc|zshenv|zprofile|zlogin|zlogout)$/;

const SHEBANG_LIMIT = 1024;

/** 先頭の行。`#!` か、Zsh の補完関数の `#compdef` か `#autoload` で始まらなければ undefined。 */
function readShebang(path: string): string | undefined {
  const file = openSync(path, "r");
  try {
    const buffer = Buffer.alloc(SHEBANG_LIMIT);
    const head = buffer.toString("utf8", 0, readSync(file, buffer, 0, SHEBANG_LIMIT, 0));
    const { source } = splitBom(head);
    return /^#(?:!|compdef|autoload)/.test(source) ? source.split("\n", 1)[0] : undefined;
  } finally {
    closeSync(file);
  }
}

export class Discovery {
  /** キーは `canonical` のパス。 */
  readonly #targets = new Map<string, Target>();
  readonly #shebangs = new Map<string, boolean>();

  constructor(
    private readonly engine: Engine,
    private readonly configs: ConfigLoader,
    private readonly report: Report,
    private readonly operation: "lint" | "format",
    private readonly forceExclude: boolean,
  ) {}

  /** 表示するパスの順に並べたファイル。 */
  run(args: string[]): Target[] {
    for (const arg of args) this.#visit(absolute(arg));
    return [...this.#targets.values()]
      .map((target) => ({ target, key: display(target.path) }))
      .sort((a, b) => (a.key < b.key ? -1 : a.key > b.key ? 1 : 0))
      .map(({ target }) => target);
  }

  #visit(path: string): void {
    try {
      // ルートとドライブのルートには "/" が必要。
      if (!statSync(path.includes("/") ? path : `${path}/`).isDirectory()) {
        const config = this.configs.resolve(path);
        if (config && !this.isExcluded(path, config)) {
          this.#targets.set(canonical(path), { path, isExplicit: true, config });
        }
        return;
      }
      if (this.forceExclude && this.#isInExcludedDirectory(path)) return;
      this.#walk(path, canonical(path), path);
    } catch (error) {
      this.report.addAt(path, toFileError(error));
    }
  }

  /** `--force-exclude` で、直接指定されたファイルを除外するか。 */
  isExcluded(path: string, config: ResolvedConfig): boolean {
    if (!this.forceExclude) return false;
    if (config.excluded[this.operation] || this.#isInExcludedDirectory(path)) return true;
    if (!config.respectGitignore) return false;
    const ignores = open(parent(path)!, absolute("."));
    return !ignores || ignores.matches(path, false);
  }

  #isInExcludedDirectory(path: string): boolean {
    return display(path).split("/").some((name) => EXCLUDED_DIRECTORIES.has(name));
  }

  /** `files.respectGitignore` は、同じディレクトリのすべてのファイルで共通。 */
  #respectsIgnores(directory: string): boolean {
    return this.configs.resolve(`${directory}/-`)?.respectGitignore ?? true;
  }

  /**
   * `real` は `directory` の `canonical` のパス、`top` は引数で指定されたディレクトリ。
   * `outer` は親ディレクトリの直下に適用する無視ファイル。読み込んでいなければ undefined。
   */
  #walk(directory: string, real: string, top: string, outer?: Ignores): void {
    let ignores: Ignores | undefined;
    if (this.#respectsIgnores(directory)) {
      ignores = outer ? enter(outer, directory) : open(directory, top);
      if (!ignores) return;
    }
    for (const entry of readdirSync(`${directory}/`, { withFileTypes: true })) {
      const path = `${directory}/${entry.name}`;
      const isDirectory = entry.isDirectory();
      // シンボリックリンクは、どちらにもあたらない。
      if (!isDirectory && !entry.isFile()) continue;
      if (isDirectory && EXCLUDED_DIRECTORIES.has(entry.name)) continue;
      if (ignores?.matches(path, isDirectory)) continue;
      const realPath = `${real}/${entry.name}`;
      try {
        if (isDirectory) this.#walk(path, realPath, top, ignores);
        else this.#consider(directory, path, realPath);
      } catch (error) {
        this.report.addAt(path, toFileError(error));
      }
    }
  }

  #consider(directory: string, path: string, real: string): void {
    // 直接指定されたファイルは、そのまま優先する。
    if (this.#targets.has(real)) return;
    const extension = extname(path);
    const isScript = SCRIPT.test(basename(path));
    // ほとんどのファイルは、名前だけで対象外とわかる。
    if (!isScript && extension !== "" && !this.configs.hasConfig(directory)) return;
    const config = this.configs.resolve(path);
    if (!config || config.excluded[this.operation]) return;
    if (!isScript && extension !== "" && !config.included) return;
    // コアは、`.bats` のファイルでは shebang を見ない。
    const shebang = path.endsWith(".bats") ? undefined : readShebang(path);
    const isTarget =
      shebang === undefined ? isScript || config.included : this.#isSupportedShebang(shebang);
    if (isTarget) this.#targets.set(real, { path, isExplicit: false, config });
  }

  /** 判定はコアに任せる。shebang だけを渡すと、その方言が返る。 */
  #isSupportedShebang(shebang: string): boolean {
    let isSupported = this.#shebangs.get(shebang);
    if (isSupported === undefined) {
      isSupported = this.engine.lint(shebang).dialect !== null;
      this.#shebangs.set(shebang, isSupported);
    }
    return isSupported;
  }
}
