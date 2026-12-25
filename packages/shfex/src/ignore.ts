// `.gitignore`、`.ignore`、`.git/info/exclude` の解釈と判定。読み込みは CLI と拡張機能が担う。

/** 無視ファイルや設定にかかわらず、常に除外するディレクトリの名前。 */
export const EXCLUDED_DIRECTORIES: ReadonlySet<string> = new Set([".git", ".hg", ".svn", "node_modules"]);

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

function parse(directory: string, text: string | undefined, ignoreCase: boolean): IgnoreFile[] {
  const lines = text?.replace(/^\ufeff/, "").split(/\r?\n/) ?? [];
  const rules = lines.flatMap((line) => parseRule(line, ignoreCase) ?? []);
  return rules.length > 0 ? [{ directory, rules: rules.reverse() }] : [];
}

/** Git の設定ファイルの `core.ignorecase`。`git init` がファイルシステムに合わせて書き込む。 */
function parseIgnoreCase(text = ""): boolean {
  let section = "";
  let ignoreCase = false;
  for (const line of text.split(/\r?\n/)) {
    const [, header, entry] = /^\s*(?:\[([^\]]*)\])?(.*)$/su.exec(line)!;
    if (header !== undefined) section = header.trim().toLowerCase();
    if (section !== "core") continue;
    const match = /^\s*ignorecase\s*(?:=\s*"?(\w*)|$|[#;])/iu.exec(entry!);
    // 値を省略すると真になる。
    if (match) ignoreCase = /^(?:true|yes|on|0*[1-9]\d*)$/iu.test(match[1] ?? "true");
  }
  return ignoreCase;
}

/** あるディレクトリにある無視ファイルの内容。存在しなければ undefined。 */
export interface IgnoreTexts {
  ignore?: string;
  gitignore?: string;
  /** リポジトリのルートなら、`.git` の `info/exclude` と `config`。 */
  repository?: { exclude?: string; config?: string };
}

/** あるディレクトリの直下に適用する無視ファイル。優先する順に持つ。 */
export class Ignores {
  static readonly none = new Ignores([], false);

  private constructor(
    private readonly files: IgnoreFile[],
    /** リポジトリの `core.ignorecase`。 */
    private readonly ignoreCase: boolean,
  ) {}

  /** 子ディレクトリの `directory` に適用するもの。 */
  enter(directory: string, { ignore, gitignore, repository }: IgnoreTexts): Ignores {
    let { files, ignoreCase } = this;
    if (repository) {
      ignoreCase = parseIgnoreCase(repository.config);
      files = parse(directory, repository.exclude, ignoreCase);
    }
    return new Ignores(
      [...parse(directory, ignore, ignoreCase), ...parse(directory, gitignore, ignoreCase), ...files],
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
