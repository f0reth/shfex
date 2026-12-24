// `.gitignore`、`.ignore`、`.git/info/exclude` の読み込みと判定。
import { existsSync, readFileSync, statSync } from "node:fs";
import { resolve } from "node:path";
import { isMissing, parent } from "./files.js";

interface Rule {
  pattern: RegExp;
  isNegated: boolean;
  isDirectoryOnly: boolean;
  /** パターンが `/` を含めば相対パス、含まなければ名前と照合する。 */
  isAnchored: boolean;
}
/** `rules` は優先する順（記述の逆順）。 */
interface IgnoreFile { directory: string; rules: Rule[] }

const POSIX_CLASSES: Record<string, string> = {
  alnum: "a-zA-Z0-9",
  alpha: "a-zA-Z",
  blank: " \\t",
  cntrl: "\\x00-\\x1f\\x7f",
  digit: "0-9",
  graph: "\\x21-\\x7e",
  lower: "a-z",
  print: "\\x20-\\x7e",
  punct: "\\x21-\\x2f\\x3a-\\x40\\x5b-\\x60\\x7b-\\x7e",
  space: "\\s",
  upper: "A-Z",
  xdigit: "0-9a-fA-F",
};

const literal = (char: string) => `\\u{${char.codePointAt(0)!.toString(16)}}`;

/** `[...]` の内側。空（閉じていない場合を含む）や未知のクラスは undefined。 */
function classSource(body: string): string | undefined {
  let source = "";
  for (const [token, name, escaped] of body.matchAll(/\[:([a-z]+):\]|\\(.)|./gsu)) {
    if (name !== undefined) {
      if (POSIX_CLASSES[name] === undefined) return undefined;
      source += POSIX_CLASSES[name];
    } else {
      source += token === "-" ? token : literal(escaped ?? token);
    }
  }
  return source || undefined;
}

/**
 * Git の wildmatch と同じ glob。ただし、`?` と `[...]` は 1 バイトではなく 1 文字に一致する。
 * `ignoreCase` なら、ASCII 以外の文字や `[A]` でも大文字と小文字を区別しない
 * （Git は前者を区別し、後者を何にも一致させない）。
 * 何にも一致しないパターンは undefined。
 */
function toRegExp(glob: string, ignoreCase: boolean): RegExp | undefined {
  const tokens = /\*+\/?|\?|\[([!^]?)(\]?(?:\[:[a-z]+:\]|\\.|[^\]\\])*)\]|\\(.)|./gsu;
  let source = "";
  for (const match of glob.matchAll(tokens)) {
    const [token, negation, body, escaped] = match;
    const end = match.index + token.length;
    if (token.startsWith("*")) {
      const isSegment =
        token.startsWith("**") &&
        (match.index === 0 || glob[match.index - 1] === "/") &&
        (token.endsWith("/") || end === glob.length);
      if (isSegment) source += token.endsWith("/") ? "(?:.*/)?" : ".*";
      else source += token.endsWith("/") ? "[^/]*/" : "[^/]*";
    } else if (token === "?") {
      source += "[^/]";
    } else if (body !== undefined) {
      const inside = classSource(body);
      if (inside === undefined) return undefined;
      source += `(?!/)[${negation && "^"}${inside}]`;
    } else if (token === "[" || token === "\\") {
      return undefined;
    } else {
      source += literal(escaped ?? token);
    }
  }
  try {
    return new RegExp(`^${source}$`, ignoreCase ? "isu" : "su");
  } catch {
    // `[z-a]` のような範囲。
    return undefined;
  }
}

function parseRule(line: string, ignoreCase: boolean): Rule | undefined {
  if (line.startsWith("#")) return undefined;
  // エスケープされていない末尾の空白を除く。
  let glob = /^(?:\\.|[^\\ ]|\\$| (?! *$))*/su.exec(line)![0];
  const isNegated = glob.startsWith("!");
  if (isNegated) glob = glob.slice(1);
  const isDirectoryOnly = glob.endsWith("/");
  if (isDirectoryOnly) glob = glob.slice(0, -1);
  const isAnchored = glob.includes("/");
  if (glob.startsWith("/")) glob = glob.slice(1);
  const pattern = glob === "" ? undefined : toRegExp(glob, ignoreCase);
  return pattern && { pattern, isNegated, isDirectoryOnly, isAnchored };
}

function readIfExists(path: string): string | undefined {
  try {
    return readFileSync(path, "utf8");
  } catch (error) {
    if (isMissing(error) || (error as NodeJS.ErrnoException).code === "EISDIR") return undefined;
    throw error;
  }
}

function load(directory: string, path: string, ignoreCase: boolean): IgnoreFile[] {
  const text = readIfExists(path)?.replace(/^\ufeff/, "");
  const rules = text?.split(/\r?\n/).flatMap((line) => parseRule(line, ignoreCase) ?? []) ?? [];
  return rules.length > 0 ? [{ directory, rules: rules.reverse() }] : [];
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

/** Git の設定ファイルの `core.ignorecase`。`git init` がファイルシステムに合わせて書き込む。 */
function readIgnoreCase(path: string): boolean {
  let section = "";
  let ignoreCase = false;
  for (const line of readIfExists(path)?.split(/\r?\n/) ?? []) {
    const [, header, entry] = /^\s*(?:\[([^\]]*)\])?(.*)$/su.exec(line)!;
    if (header !== undefined) section = header.trim().toLowerCase();
    if (section !== "core") continue;
    const match = /^\s*ignorecase\s*(?:=\s*"?(\w*)|$|[#;])/iu.exec(entry!);
    // 値を省略すると真になる。
    if (match) ignoreCase = /^(?:true|yes|on|0*[1-9]\d*)$/iu.test(match[1] ?? "true");
  }
  return ignoreCase;
}

/** あるディレクトリの直下に適用する無視ファイル。優先する順に持つ。 */
export class Ignores {
  private constructor(
    private readonly files: IgnoreFile[],
    /** リポジトリの `core.ignorecase`。 */
    private readonly ignoreCase: boolean,
  ) {}

  /**
   * リポジトリのルートから `directory` まで。リポジトリの外では、`top` から `directory` まで。
   * `directory` 自体が無視されていれば undefined。
   */
  static open(directory: string, top: string): Ignores | undefined {
    const chain: string[] = [];
    let current: string | undefined = directory;
    for (; current !== undefined; current = parent(current)) {
      chain.unshift(current);
      if (existsSync(`${current}/.git`)) break;
    }
    if (current === undefined) chain.splice(0, chain.indexOf(chain.includes(top) ? top : directory));
    let ignores = new Ignores([], false);
    for (const path of chain) {
      if (ignores.matches(path, true)) return undefined;
      ignores = ignores.enter(path);
    }
    return ignores;
  }

  enter(directory: string): Ignores {
    let { files, ignoreCase } = this;
    if (existsSync(`${directory}/.git`)) {
      const git = gitDirectory(directory);
      ignoreCase = readIgnoreCase(`${git}/config`);
      files = load(directory, `${git}/info/exclude`, ignoreCase);
    }
    return new Ignores(
      [
        ...load(directory, `${directory}/.ignore`, ignoreCase),
        ...load(directory, `${directory}/.gitignore`, ignoreCase),
        ...files,
      ],
      ignoreCase,
    );
  }

  /** `path` の親ディレクトリは無視されていないものとする。 */
  matches(path: string, isDirectory: boolean): boolean {
    const name = path.slice(path.lastIndexOf("/") + 1);
    for (const { directory, rules } of this.files) {
      const relative = path.slice(directory.length + 1);
      const rule = rules.find(
        ({ pattern, isDirectoryOnly, isAnchored }) =>
          (isDirectory || !isDirectoryOnly) && pattern.test(isAnchored ? relative : name),
      );
      if (rule) return !rule.isNegated;
    }
    return false;
  }
}
