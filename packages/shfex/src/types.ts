export type Backend = "auto" | "js" | "wasm";
export type ResolvedDialect = "posix" | "bash" | "bats" | "zsh";
export type Dialect = "auto" | ResolvedDialect;
export type LineEnding = "preserve" | "lf";
export interface EngineOptions { backend?: Backend }

/** 0 始まり。character は UTF-16 コードユニット単位。 */
export interface Position { line: number; character: number }
/** end は範囲に含まない。 */
export interface Range { start: Position; end: Position }
export interface TextEdit { range: Range; newText: string }
export type FixSafety = "safe" | "unsafe";
/** 1つの修正候補。edits はすべて同時に適用する。 */
export interface Fix { title: string; safety: FixSafety; edits: TextEdit[] }

export interface Diagnostic {
  /**
   * "SH001" など。ルール以外: "syntax-error"、"unsupported-dialect"、
   * "invalid-suppression"、"unused-suppression"。
   */
  code: string;
  message: string;
  severity: "error" | "warning" | "info";
  range: Range;
  /** 修正候補。先頭を推奨とし、なければ空配列。 */
  fixes: Fix[];
}

export interface RuleSelection {
  /** 有効にするルール ID。省略時は既定のルール。 */
  select?: string[];
  /** 無効にするルール ID。select より優先。 */
  ignore?: string[];
}
export interface SourceOptions {
  /** 明示指定。"auto"（既定）なら 17章の手順で判定する。 */
  dialect?: Dialect;
  /** 方言の判定と、`source` で読み込むファイルのパスの解決に使うファイル名またはパス。読み込みは行わない。 */
  filename?: string;
}
export interface LintOptions extends SourceOptions {
  rules?: RuleSelection;
  /**
   * `source` で読み込むファイルの内容。キーは `LintResult.missingSources` のパスで、存在しなければ null。
   */
  sources?: Record<string, string | null>;
}
export interface FixOptions extends LintOptions {
  /** true なら unsafe な修正も適用。既定は false。 */
  unsafeFixes?: boolean;
}
export interface FormatOptions extends SourceOptions {
  /** 既定は "tab"。 */
  indentStyle?: "space" | "tab";
  /** "space" の場合の幅。1 以上の整数。既定は 2。 */
  indentWidth?: number;
  /** 既定は "preserve"。"lf" は引用文字列や Here Document 内も変換。 */
  lineEnding?: LineEnding;
}

export interface LintResult {
  /** 解析に使った方言。未対応の方言なら null。 */
  dialect: ResolvedDialect | null;
  /** 解析して syntax-error がなければ true。SH010 などの方言違反は含めない。未対応の方言なら false。 */
  syntaxValid: boolean;
  /** 構文エラーも含む。 */
  diagnostics: Diagnostic[];
  /**
   * `source` で読み込むファイルのうち、変数の診断（SH016 と SH017）を確定するのに必要で、`sources` にないもの。
   * `filename` を基準とする "/" 区切りのパス。空でなければ、読み込んで `sources` に加え、再度呼び出す。
   */
  missingSources: string[];
}
export interface TransformFailure { ok: false; diagnostics: Diagnostic[] }
export type FormatResult = { ok: true; output: string; changed: boolean } | TransformFailure;
/** remaining は修正後の output に残る診断。 */
export type FixResult =
  | { ok: true; output: string; appliedCount: number; remaining: Diagnostic[] }
  | TransformFailure;

/** 設定で指定できる項目。省略した項目は下位の指定に従う。 */
export interface ConfigValues {
  dialect?: Dialect;
  lint?: RuleSelection;
  format?: Pick<FormatOptions, "indentStyle" | "indentWidth" | "lineEnding">;
}
/** パスはすべて "/" 区切りの絶対パス。 */
export interface ConfigRequest {
  /** 設定を適用するファイル。 */
  target: string;
  /** 使用する設定ファイル。なければ省略。 */
  configPath?: string;
  /** 対象に近い順の .editorconfig。 */
  editorConfigPaths?: string[];
  /** 読み込み済みの設定ファイルの内容。存在しなければ null。 */
  files: Record<string, string | null>;
  /** CLI オプション。 */
  overrides?: ConfigValues;
  /** VS Code の tabSize / insertSpaces。 */
  editorDefaults?: ConfigValues;
}
export interface ResolvedConfig {
  dialect: Dialect;
  rules: RuleSelection;
  format: Required<NonNullable<ConfigValues["format"]>>;
  /** files.extendInclude に一致するか。 */
  included: boolean;
  /** files.exclude と、lint.exclude / format.exclude を反映した除外の有無。 */
  excluded: { lint: boolean; format: boolean };
  respectGitignore: boolean;
}
export type ConfigResult =
  | { status: "resolved"; config: ResolvedConfig }
  /** paths を読み込んで files に加え、再度呼び出す。 */
  | { status: "needs-files"; paths: string[] }
  | { status: "error"; errors: { path: string; message: string }[] };

export interface Engine {
  readonly backend: "js" | "wasm";
  lint(source: string, options?: LintOptions): LintResult;
  format(source: string, options?: FormatOptions): FormatResult;
  fix(source: string, options?: FixOptions): FixResult;
  resolveConfig(request: ConfigRequest): ConfigResult;
}
