# shfex 開発計画書

## 1. プロジェクト概要

shfex は、MoonBit で開発する高速・クロスプラットフォームなシェルスクリプト向け Linter / Formatter。Ruff や Biome のように、静的解析・整形・自動修正を単一ツールで提供することを目指す。

### 開発目標

- Linter と Formatter の統合、高速な構文解析と静的解析
- クロスプラットフォーム対応、外部ツールへの依存の最小化
- npm パッケージとして公開し、CLI、JavaScript（以下 JS） / TypeScript ライブラリ、VS Code 拡張機能、ブラウザで利用可能にする
- 将来的なネイティブ CLI の提供

### 他のツールとの関係

ShellCheck や shfmt などとの互換は目標とせず、何を指摘し、どう整形するかは shfex が独自に判断する。

整形のスタイルは gofmt のように 1 つだけにする。同じスクリプトは、誰がどの環境で整形しても同じ結果になる。スタイルを変える設定、CLI オプション、API のオプションは設けず、`.editorconfig` とエディターのインデントの設定も使わない。

### 基本方針

- コアロジックは MoonBit で実装し、プラットフォーム固有の処理を分離する。
- 単一のコードベースから複数のバックエンドを生成し、JS と WebAssembly の性能を実測で比較する。
- 実行速度だけでなく、互換性、起動時間、メモリ使用量も重視する。
- VS Code 拡張機能の利用者に別途ツールをインストールさせない。

## 2. 対応環境

- OS・CPU: Windows / macOS / Linux、x64 / ARM64
- VS Code: Desktop、for the Web、vscode.dev、github.dev、WSL、Remote SSH、Dev Containers、GitHub Codespaces
- JS ランタイム: Node.js、Bun、Deno、Web Browser

各環境の対応状況は実際の動作検証で確認する。

## 3. 技術スタック

| 項目 | 採用技術 |
| --- | --- |
| コアロジック、字句解析、構文解析、静的解析、整形 | MoonBit |
| コンパイルターゲット | JS / Wasm GC |
| 公開 API、VS Code 拡張機能 | TypeScript |
| CLI | Node.js / TypeScript（将来のネイティブ版は MoonBit Native） |
| バンドラー / パッケージ管理 | esbuild / npm workspaces |
| バックグラウンド処理 | Worker |
| テスト | moon test（MoonBit）、Vitest（TypeScript） |
| ベンチマーク | Node.js perf_hooks |
| CI/CD | GitHub Actions |
| 配布 | npm Registry、VS Code Marketplace |

## 4. アーキテクチャ

### 全体構成

```mermaid
flowchart TD
    Core["MoonBit Core"] --> Parser
    Parser <-->|"字句モード / Token"| Lexer
    Parser --> CST["ロスレス CST"] --> AST["AST ビュー"] --> Linter
    CST --> Formatter
    Core --> JS["JavaScript"] & WASM["Wasm GC"] --> Loader["Runtime Loader"] --> NPM["npm Package"]
    NPM --> CLI & VSCode["VS Code Extension"] & API["JavaScript API"] & Web["Web Application"]
    Core -.-> Native -.-> NativeCLI["Native CLI"]
```

### レイヤー分離

| レイヤー | 役割 | 構成要素 |
| --- | --- | --- |
| Core | MoonBit によるプラットフォーム非依存の実装 | Lexer、Parser、ロスレス CST / AST ビュー、Diagnostics、Lint Rules、Formatter、Auto Fix、Semantic Analysis、Configuration、Source Location、Incremental Parsing |
| Runtime | コンパイル済みコアを使う共通層 | JS / Wasm GC バックエンドとその選択、WebAssembly の初期化、FFI、TypeScript 型定義、エラーハンドリング |
| Application | 各実行環境への対応 | CLI、VS Code Extension、JS API、Web Application、Native CLI |

### 字句解析と構文解析の連携

シェルでは同じ文字列でも構文上の位置で字句の区切りが変わる。そのため Lexer が全トークンを先に生成する一方向の構成にはせず、Parser が字句モードを指定して次のトークンを取得する。

| 字句モード | 対象 |
| --- | --- |
| Command | コマンドの先頭。`!(` は否定とサブシェルとして読む |
| Word | 引数、リダイレクト先、`case` のパターンなど、単語が始まりうる位置 |
| WordPart | 単語の途中。`#` はコメントにならない |
| Conditional | `[[ ... ]]` の単語と演算子 |
| Regex / Group | `=~` の右辺 / その括弧や extglob の内側 |
| DoubleQuote | 二重引用符内の文字列と展開 |
| Parameter / QuotedParameter | `${...}` の演算子より後ろ / そのうち `'` が引用符にならない場合 |
| Arithmetic | `$((...))`、`((...))`、`$[...]`、配列の添字 |
| Heredoc | Here Document（以下 heredoc）の本文 |

- Lexer は状態を持たず、モードの入れ子は Parser の再帰で管理する。`"$(cmd "$x")"` のような入れ子にも対応する。構文の入れ子は 200 段までとし、超えた場合は構文エラーにする。
- バッククォートは閉じる位置を先に決め、エスケープを外した内側を、元の位置との対応表を持つ別の Parser で解析する。
- Bash の `"${a:-'$b'}"` では、`'` は文字になり内側も展開されるが、`}` は `'...'` の内側では閉じ括弧にならない。`'...'` の終わりを先に決め、内側を heredoc の本文と同じ方法で解析する。`'$(echo 'a')'` のように展開が `'...'` の終わりをまたぐ場合は、`'...'` を分けずに代替値の終わりを決めてから、代替値全体を読み直す。読み直しても展開が閉じなければ、分けずに引用文字列として残す。`"${a:-$'$b'}"` の `$'...'` は、エスケープを復元した内容を、バッククォートと同じく元の位置との対応表を持つ別の Parser で解析し、二重引用符の文字列として扱う。展開がない場合と、`\x24` のように印字可能な ASCII 文字を番号で表すエスケープがある場合は、分けずに残す。heredoc の本文では、`$` と `'...'` として読む。
- heredoc は開始演算子を読んだ時点で待ち行列に入れ、次の改行後に本文を読む。
- 方言は字句解析にも影響するため、解析開始前に確定する。
- `$((` は算術展開とコマンド置換（`$( (...) ...)`）のどちらにもなりうる。まず arithmetic として読み、対応する `))` で閉じなければ開始位置まで巻き戻してコマンド置換として読み直す。コマンド位置の `((` も同様とする。入れ子で処理時間が指数的に増えないよう、開始位置ごとに判定結果を記録し、試し読みの入れ子と読み直しの総量に上限を設ける。
- extglob（`!(a|b)`、`@(...)` など）は、`shopt -s extglob` の有無を静的に確定できないため、Bash モードでは単語の中で常に受理する。ただし、コマンド位置の `!(` は否定とサブシェル、コマンドの最初の単語に続く `+()` のような空の括弧は関数定義として読む。
- 上の 2 点は `bash -n` や `dash -n` と判定が異なりうる（`bash -n` は `shopt` を実行せず extglob を構文エラーとし、dash は `$((echo a); (echo b))` を構文エラーとする）。意図した差として記録する。
- そのほかの意図した差と理由は、`tests/compatibility/differences.mjs` に記録する。記録にない差はテストの失敗になる。

### 構文木

ロスレス CST を唯一の正とし、AST は CST を参照する型付きビューとする（独立データとして複製しない）。

- CST は空白、コメント、改行、行継続、エラー部分を含む全ソースを保持する。不正な構文でも、全トークンの連結は元のソースと完全に一致する。
- Linter は主に AST ビュー、Formatter は CST を使う。
- Auto Fix は木を書き換えず、ソースへの TextEdit として表現する。

## 5. コンパイルターゲット

| ターゲット | 用途 | 対応時期 |
| --- | --- | --- |
| js / wasm-gc | npm、CLI、VS Code、ブラウザ | 初期 |
| wasm | 追加の互換性・性能比較 | 必要に応じて |
| native | ネイティブ CLI | 将来 |

JS と Wasm GC の両方をビルドし、同じ API を提供する。Wasm GC では JS String Builtins で JS・MoonBit 間の文字列の相互運用を簡略化する。

### バックエンド選択の方針

- auto: 用途ごとの既定を使う。Wasm GC 非対応環境では JS へフォールバックする。
- js / wasm: JS / Wasm GC を強制し、自動フォールバックしない。

Wasm GC が常に JS より高速とは仮定しない。auto の既定は、次をすべて満たした場合に限り、リリース単位で用途ごとに Wasm GC へ変更する。実行時に計測して選択することはしない。

- Parser、Linter、Formatter を含む実際の処理で計測している。
- CLI は Cold Start を含む総実行時間の p50、VS Code は Warm Execution の p95 が 20% 以上改善する。
- 出力が JS バックエンドと一致し、Peak RSS が 1.5 倍を超えない。

既定は、対象の用途を実環境で計測できる段階で決める。CLI は計測の結果（24章の Phase 4）から Wasm GC とした。VS Code は計測の結果（24章の Phase 5）から js とした。JS API でも js を使う。

## 6. ディレクトリ構成

```text
shfex/
├── core/
│   ├── syntax/ dialect/ lexer/ parser/ ast/ diagnostic/ semantic/
│   ├── lint/           # 1 ルール 1 ファイル。変数を使うルールは semantic/ の結果を報告する
│   ├── format/ fix/ config/
│   ├── api/            # moon.pkg, api.mbt
│   └── bench/          # ベンチマークと Fuzz Test 用の FFI。npm には含めない
├── packages/
│   ├── shfex/
│   │   ├── src/        # engine.ts, loader.ts, types.ts, ignore.ts, node.ts, browser.ts, cli.ts, cli/
│   │   ├── dist/       # core.js, core.wasm
│   │   └── schema.json, package.json
│   ├── vscode/
│   │   ├── src/        # extension.ts, diagnostics.ts, formatter.ts, actions.ts, settings.ts, client.ts, worker.ts など
│   │   └── package.json
│   └── playground/     # index.html, style.css, src/main.ts。静的なサイト
├── benchmarks/         # fixtures/, results/, benchmark.mjs, README.md
├── tests/              # integration/, compatibility/, vscode/, playground/, fuzz/, proofs/
├── scripts/
├── .github/workflows/
└── moon.mod, package.json, README.md, plan.md, LICENSE
```

## 7. MoonBit API

初期段階では、JS と Wasm GC の双方で使える共通 API を提供する。

### API の例

```moonbit
#export_name("lint")
pub fn lint(source : String, options : String) -> String

#export_name("format")
pub fn format(source : String, options : String) -> String

#export_name("fix")
pub fn fix(source : String, options : String) -> String

#export_name("resolveConfig")
pub fn resolve_config(request : String) -> String
```

- `options`、`request` と戻り値は JSON 文字列とし、形式は「8. JS / TypeScript API」の型に対応させる。
- 構文エラーは例外ではなく戻り値で表す。
- 不正なオプションは `{"error": "..."}` で返し、Runtime Layer が `TypeError` に変換する。内部エラーは `{"internalError": "..."}` で返し、`Error` に変換する。
- 各関数は状態を持たず、呼び出しごとにソースを解析する。呼び出し間で構文木を共有する API は提供しない（16章）。
- JSON のコストを計測し、問題になる場合だけ別形式を検討する。

### moon.pkg

```moonbit
pkgtype(kind: "foreign_library")

options(
  link: {
    "js": {
      "format": "esm",
    },
    "wasm-gc": {
      "use-js-builtin-string": true,
    },
  },
)
```

### ビルドコマンド

```bash
moon build --target js --release
moon build --target wasm-gc --release
moon build --target wasm --release    # 必要に応じて
moon build --target native --release  # 将来
```

成果物は配布用ディレクトリへコピーし、npm パッケージや VSIX に同梱する。

`foreign_library` の native ビルドは静的ライブラリ（`.a`）を生成するため、ネイティブ CLI にはコアを利用する実行用パッケージを別途作成する。

設定とサンプルは moon 0.1.20261218 で確認した。このバージョンでは `moon.mod.json` は廃止され、`moon.mod` を使う。

## 8. JavaScript / TypeScript API

### 基本的な利用方法

```typescript
import { createEngine } from "shfex";

// backend は "js"（JavaScript）、"wasm"（Wasm GC）も指定可
const engine = await createEngine({ backend: "auto" });
const source = 'echo $name';
const { diagnostics } = engine.lint(source, { filename: "deploy.sh" });

const result = engine.format(source);
if (result.ok) console.log(result.output);
else console.error(result.diagnostics);
```

### API の型定義案

```typescript
type Backend = "auto" | "js" | "wasm";
type ResolvedDialect = "posix" | "bash" | "bats" | "zsh";
type Dialect = "auto" | ResolvedDialect;
interface EngineOptions { backend?: Backend }

/** 0 始まり。character は UTF-16 コードユニット単位。 */
interface Position { line: number; character: number }
/** end は範囲に含まない。 */
interface Range { start: Position; end: Position }
interface TextEdit { range: Range; newText: string }
type FixSafety = "safe" | "unsafe";
/** 1つの修正候補。edits はすべて同時に適用する。 */
interface Fix { title: string; safety: FixSafety; edits: TextEdit[] }

interface Diagnostic {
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

interface RuleSelection {
  /** 有効にするルール ID。省略時は既定のルール。 */
  select?: string[];
  /** 無効にするルール ID。select より優先。 */
  ignore?: string[];
}
interface SourceOptions {
  /** 明示指定。"auto"（既定）なら 17章の手順で判定する。 */
  dialect?: Dialect;
  /** 方言の判定と、`source` で読み込むファイルのパスの解決に使うファイル名またはパス。読み込みは行わない。 */
  filename?: string;
}
interface LintOptions extends SourceOptions {
  rules?: RuleSelection;
  /** `source` で読み込むファイルの内容。キーは `missingSources` のパスで、存在しなければ null。 */
  sources?: Record<string, string | null>;
}
interface FixOptions extends LintOptions {
  /** true なら unsafe な修正も適用。既定は false。 */
  unsafeFixes?: boolean;
}
/** スタイルは 1 つだけで、変更できない。 */
type FormatOptions = SourceOptions;

interface LintResult {
  /** 解析に使った方言。未対応の方言なら null。 */
  dialect: ResolvedDialect | null;
  /** 解析して syntax-error がなければ true。SH010 などの方言違反は含めない。未対応の方言なら false。 */
  syntaxValid: boolean;
  /** 構文エラーも含む。 */
  diagnostics: Diagnostic[];
  /** 変数の診断を確定するのに必要なファイル。空でなければ、読み込んで `sources` に加え、再度呼び出す。 */
  missingSources: string[];
}
interface TransformFailure { ok: false; diagnostics: Diagnostic[] }
type FormatResult = { ok: true; output: string; changed: boolean } | TransformFailure;
/** remaining は修正後の output に残る診断。 */
type FixResult =
  | { ok: true; output: string; appliedCount: number; remaining: Diagnostic[] }
  | TransformFailure;

/** 設定で指定できる項目。省略した項目は下位の指定に従う。 */
interface ConfigValues {
  dialect?: Dialect;
  lint?: RuleSelection;
}
/** パスはすべて "/" 区切りの絶対パス。 */
interface ConfigRequest {
  /** 設定を適用するファイル。 */
  target: string;
  /** 使用する設定ファイル。なければ省略。 */
  configPath?: string;
  /** 読み込み済みの設定ファイルの内容。存在しなければ null。 */
  files: Record<string, string | null>;
  /** CLI オプション。 */
  overrides?: ConfigValues;
}
interface ResolvedConfig {
  dialect: Dialect;
  rules: RuleSelection;
  /** files.extendInclude に一致するか。 */
  included: boolean;
  /** files.exclude と、lint.exclude / format.exclude を反映した除外の有無。 */
  excluded: { lint: boolean; format: boolean };
  respectGitignore: boolean;
}
type ConfigResult =
  | { status: "resolved"; config: ResolvedConfig }
  /** paths を読み込んで files に加え、再度呼び出す。 */
  | { status: "needs-files"; paths: string[] }
  | { status: "error"; errors: { path: string; message: string }[] };

interface Engine {
  readonly backend: "js" | "wasm";
  lint(source: string, options?: LintOptions): LintResult;
  format(source: string, options?: FormatOptions): FormatResult;
  fix(source: string, options?: FixOptions): FixResult;
  resolveConfig(request: ConfigRequest): ConfigResult;
}
declare function createEngine(options?: EngineOptions): Promise<Engine>;
```

文字位置は VS Code API に合わせ UTF-16 コードユニット基準。CLI 表示の行・列は 1 始まりに変換する。

### 整形・修正できない入力と例外

- `lint`: 構文エラーがあっても、回復できた範囲の診断を返す。回復後の構造は実際と異なりうるため、ルールの診断は最初の構文エラーより前だけとする。構文エラーは 20 件までとする。
- `format` / `fix`: 構文エラーがあれば `ok: false` を返し、ソースを変更しない。
- 未対応の方言: ソースを解析せず、`unsupported-dialect`（重大度は error、範囲は方言を示す記述）だけを返す。`lint` は `dialect: null` と `syntaxValid: false`、`format` / `fix` は `ok: false` とする。`dialect` で対応方言を明示した場合は、その方言で解析する。
- `format` は LF、CRLF、単独の CR と、それらが混在する入力を受け付け、LF で出力する。`changed` は元の入力と最終出力の比較で決め、改行コードだけの変更も含む。診断位置は正規化前の入力が基準。
- 例外は、不正なオプション、初期化の失敗、内部エラーに限定する。
- `lint` / `format` / `fix` は対象・除外の設定を考慮しない。除外の判定結果は `resolveConfig` が返し、処理するかどうかは CLI と拡張機能が決める。

### 修正の適用規則

1. 各診断の先頭候補だけを対象とし、`unsafeFixes` が false なら `safe` に限る。
2. 候補内の最も早い編集開始位置、診断コード、診断の開始位置、終了位置の昇順で選ぶ。同順位なら、開始位置・終了位置・置換文字列でソートした編集列を辞書順で比較する。文字列比較は UTF-16 コードユニット順。
3. 先に選んだ候補と 1 件でも編集が競合したら、その候補の全編集を次回の再解析まで見送る。競合とは、半開区間の重複、同じ位置への挿入、置換範囲の両端または内部への挿入。候補内の競合は内部エラー。
4. 全位置をその回の入力に対して解釈し、選んだ編集を末尾から適用する。`appliedCount` は全ラウンドの適用候補数。
5. 各回の適用後に再解析し、適用可能な候補がなくなれば成功。見送った候補を古い位置のまま再利用しない。

構文エラーの発生、既出のソースへの循環、10 回適用後の再解析でも適用可能な候補が残る場合は内部エラー。処理中の出力は返さず、CLI と拡張機能はそのファイルへの変更をすべて破棄する。

## 9. CLI

コマンド体系は Ruff や Biome を参考にする。

```bash
# インストール（-g の代わりに -D で開発依存関係）
npm install -g shfex
npx shfex check script.sh   # npx でも実行可（format も同様）
shfex --version

# Lint（対象はファイルまたはディレクトリ）
shfex check script.sh
shfex check --fix .
shfex check --fix --unsafe-fixes .
shfex check --error-on-warnings .   # warning でも終了コード 1
shfex check --output-format json .
shfex check --backend auto .   # auto | js | wasm。format も同様
shfex check --dialect posix .  # auto | posix | bash。format も同様

# Format
shfex format .
shfex format --check .
shfex format --diff .

# 標準入力・標準出力
cat script.sh | shfex check -
cat script.sh | shfex format --stdin-filename scripts/deploy.sh -
```

- `format` は既定でファイルを書き換え、`--check` と `--diff` では書き換えない。標準入力の結果は標準出力に書き出す。書き換えたファイル（`--check` では差分があるファイル）のパスを標準出力に表示する。
- スタイルを変えるオプションはない。改行コードの統一は引用文字列や heredoc のデータも変更しうるため、導入時は `--diff` での確認を推奨する。
- `--stdin-filename` のパスをもとに設定ファイルを決定する。パスは作業ディレクトリからの相対パス（区切りは `/`）にして Engine の `filename` にも渡し、方言判定と `source` の解決に使う。
- `check --fix -` は修正後のソースだけを標準出力に、残った診断を標準エラーに書き出す。
- 標準入力の整形・修正に失敗した場合は、標準出力に何も書き出さず終了コード 2 を返す。
- `check --fix -` と `--output-format json` の併用は、出力先が競合するためエラーとする。

### JSON 出力

`check --output-format json` は、次の形式の JSON を 1 つだけ標準出力に書き出す。

```json
{
  "version": 1,
  "files": [
    {
      "path": "scripts/deploy.sh",
      "dialect": "bash",
      "syntaxValid": true,
      "appliedCount": 0,
      "diagnostics": []
    }
  ],
  "errors": [
    { "path": "missing.sh", "code": "not-found", "message": "..." }
  ]
}
```

- `path` は作業ディレクトリからの相対パス（区切りは `/`）。標準入力では `--stdin-filename` の値、なければ `-` とする。
- `diagnostics` は「8. JS / TypeScript API」の `Diagnostic` と同じ形式で、位置も 0 始まり。`--fix` では修正後に残った診断を入れる。
- `errors` には設定・探索・入力・実行時のエラーを入れる。
- `errors` の `code` は `not-found`、`read-error`、`write-error`、`invalid-utf8`、`invalid-config`、`unsupported-dialect`、`internal-error` のいずれか。
- 互換性のない変更では `version` を上げる。

### 対象ファイルの探索

`check` と `format` で共通。パス省略時は `.` とみなす。ディレクトリは再帰的に探索し、次のいずれかに該当するファイルを対象とする。

1. 拡張子が `.sh`、`.bash`、`.bats`、`.zsh`、`.zsh-theme`
2. 名前が `.bashrc`、`.bash_profile`、`.bash_login`、`.bash_logout`、`.bash_aliases`、`.zshrc`、`.zshenv`、`.zprofile`、`.zlogin`、`.zlogout`。`.profile` は、どのシェルが読むか決まらないため含めない
3. 拡張子がなく、shebang が `sh`、`dash`、`ash`、`bash`、`bats`、`zsh` を示す（`/usr/bin/env` と `env -S` 経由を含む）か、Zsh の補完関数の `#compdef`、`#autoload` で始まる
4. 設定ファイルの `files.extendInclude` に一致

次は除外し、`files.extendInclude` より優先する。

- `.git`、`.hg`、`.svn`、`node_modules` ディレクトリ
- `.gitignore`、`.ignore`、`.git/info/exclude` で無視されるファイル（`files.respectGitignore` で無効化可）
- 設定ファイルの `files.exclude` に一致するファイル
- シンボリックリンク
- 未対応の方言を示す shebang を持つファイル（shebang を見ない `.bats` を除く）

その他の規則:

- `.github` などの隠しディレクトリも探索する。
- `.gitignore` は、リポジトリのルートから対象ファイルのディレクトリまでを Git と同じ優先順位で適用する。リポジトリ外では、指定ディレクトリ以下のものを適用する。大文字と小文字を区別するかは、リポジトリの `core.ignorecase` に従う。
- 利用者ごとのグローバルな gitignore は、環境で結果が変わるため参照しない。
- 直接指定したファイル（`shfex check path/to/file`）は、拡張子や除外設定にかかわらず処理する。pre-commit などでは `--force-exclude` で除外設定を適用できる。標準入力が除外される場合、変換の結果として入力をそのまま返す。
- 引数の glob は展開せずシェルに任せる。パターンは設定ファイルで指定する。
- 結果はパス順に出力し、重複ファイルは 1 回だけ処理する。大文字と小文字の違いやシンボリックリンクで表記が異なっても、同じファイルとみなす。
- 存在しないパス、読み取れないファイル、不正な UTF-8、直接指定された未対応方言のファイルはエラーとし、残りの処理は続ける。
- ファイルの先頭の BOM は、内容に含めない。書き戻すときは残す。
- エラーなく探索を終えて対象が 0 件なら、警告を表示して終了コード 0。探索・入力エラーが 1 件でもあれば（存在しないパスだけの指定など）、対象件数にかかわらず 2。

### 終了コード

| 終了コード | 意味 |
| --- | --- |
| 0 | 成功。error の Lint 違反がない（`--fix` で全件解消した場合を含む） |
| 1 | error の Lint 違反が残る（`--error-on-warnings` では warning も含む）、または `format --check` / `--diff` で差分がある（改行コードだけの差分を含む） |
| 2 | 設定・探索・入力・実行時のエラー、または構文エラーによる整形・修正の失敗 |

`check` は構文エラーを Lint 違反と同様に扱い、`--fix` なしなら 1。warning と info だけなら診断を表示して 0。warning は有効な書き方への指摘なので（18章）、検出範囲を広げても既存の CI を止めない。CI で warning も許さない場合は `--error-on-warnings` を指定する。複数該当時は大きい方を返す。

### npm scripts

```json
{
  "scripts": {
    "lint:sh": "shfex check .",
    "lint:sh:fix": "shfex check --fix .",
    "format:sh": "shfex format .",
    "format:sh:check": "shfex format --check ."
  }
}
```

## 10. npm パッケージ

パッケージ名とコマンド名はともに `shfex`。2026-12-23 時点で、npm と VS Code Marketplace のどちらにも登録がない。最初の公開（Phase 2 の `0.0.x`）の直前に再確認し、npm で使えなければスコープ付きの名前にする。

### package.json

```json
{
  "name": "shfex",
  "version": "0.1.0",
  "type": "module",
  "bin": {
    "shfex": "./dist/cli.js"
  },
  "exports": {
    ".": {
      "node": {
        "types": "./dist/node.d.ts",
        "default": "./dist/node.js"
      },
      "default": {
        "types": "./dist/browser.d.ts",
        "default": "./dist/browser.js"
      }
    }
  },
  "files": [
    "dist",
    "schema.json"
  ]
}
```

CLI のエントリーポイントには shebang `#!/usr/bin/env node` を設定する。

### 配布方針

- ビルド済みの JS と Wasm GC を同梱し、利用者に MoonBit のインストールを要求しない。
- postinstall による外部バイナリのダウンロードを避け、OS や CPU ごとのパッケージ分割も可能な限り避ける。
- ESM を基本とし、TypeScript の型定義を提供する。
- Node.js とブラウザでエントリーポイントを分離する。
- 対応ランタイムの最低バージョンは動作検証に基づいて定める。

npm 版 CLI には Node.js などの対応ランタイムが必要となる。

## 11. VS Code 拡張機能

### 提供機能

- リアルタイム Lint、保存時の Lint、Problems パネルへの診断表示
- Format Document、Format on Save、Quick Fix、Fix All
- 設定ファイルの読み込み、バックエンド選択、バックグラウンド処理、Web Extension 対応

### アーキテクチャ

```mermaid
flowchart TD
    VSCode["VS Code"] <--> Extension["TypeScript Extension"] <--> Worker <--> Engine["shfex npm Package"]
    Engine --> Loader["Runtime Loader"] --> JS["JavaScript Backend"] & WASM["Wasm GC Backend"]
```

### 実装方針

- Web Extension の制約を考慮し、Node.js 固有 API への依存を最小化する。main と browser のエントリーポイントを分け、違いは Worker の起動と通信だけにする。
- Engine は再利用し、毎回初期化しない。重い処理は Worker に分離する。
- Format Document と Format on Save の結果は、エディターの `insertSpaces` と `tabSize` によらず CLI と同じにする。改行コードだけの変更もエディターに反映する。
- 入力時のインデントと新しいファイルの改行コードも整形結果に合わせるため、`configurationDefaults` で `[shellscript]` の `editor.insertSpaces` を `false`、`files.eol` を `"\n"` にする。利用者がシェルスクリプト用に指定した設定は、これより優先される。タブの表示幅は `editor.tabSize` に従い、既定値を変えない。保存時の整形は有効にしない。
- JS と Wasm GC の両方を VSIX に同梱する。
- 開いた文書は、CLI でファイルを直接指定し `--force-exclude` を付けた場合と同じ規則で扱う。ただし、未対応の方言のファイルはエラーにせず対象外とする。VS Code では Fish や ksh なども shellscript になるため、名前からほかのシェルとわかるファイルも、方言の指定か `files.extendInclude` がなければ対象外とする。
- ルールの診断のコードから、説明のページ（18章）へリンクする。ページはブラウザで開き、拡張機能自体は通信しない。
- 設定ファイルの誤りは、対象の文書の診断として表示する。
- Fix All は `safe` な修正だけを適用する。`unsafe` な修正は、動作が変わりうることを示して Quick Fix で提供する。
- 抑制コメントは、挿入後に Lint をやり直して、実際に抑制できる位置だけを候補とする。
- エディターは改行コードを文書ごとに 1 つしか持てない。改行コードが混在するファイルは、開いた時点で統一されるため、Lint の結果が CLI と異なりうる。Lint の修正後に CRLF が残る場合（一部を抑制した場合など）は、文書全体を CRLF のままとする。
- ShellCheck、shfmt、MoonBit SDK のインストールや外部プロセスの起動を必要としない。
- オフラインで動作可能とし、ワークスペースのコードを外部サービスへ送信しない。

### プラットフォーム非依存 API

| 避ける依存 | 代替手段 |
| --- | --- |
| node:fs | vscode.workspace.fs |
| node:path | vscode.Uri |
| child_process | WebAssembly / JS |
| OS 固有パス | URI |
| 外部バイナリ | 同梱された WASM / JS |

## 12. パフォーマンス比較

### 目的

同じ MoonBit コードを異なるバックエンドへコンパイルし、性能差を定量的に検証する。最初から WebAssembly の方が高速とは仮定しない。

### 比較対象

| バックエンド | 初期段階 | 将来 |
| --- | --- | --- |
| JS / Wasm GC | 対応 | 対応 |
| Wasm Linear Memory | 任意 | 検討 |
| Native | 対象外 | 対応 |

### 計測項目

| 項目 | 内容 |
| --- | --- |
| Cold Start | 新規プロセスの起動時間 |
| Initialization | モジュール読み込みと初期化時間 |
| Warm Execution | 初期化後の繰り返し実行時間 |
| Parse / Lint / Format Time | 構文解析（字句解析を含む）/ 静的解析 / 整形の時間 |
| FFI Overhead | JS と WASM 間の呼び出しコスト |
| Throughput | 単位時間あたりの処理量 |
| Peak RSS | プロセス全体のピークメモリ |
| Bundle Size | パッケージ・成果物のサイズ |
| p50 / p95 / p99 | 実行時間の中央値 / 95 / 99 パーセンタイル |

### 用途別の重点項目

- CLI: Cold Start、Initialization Time、Throughput、Peak RSS
- VS Code: Warm Execution、p95 / p99 Latency、常駐メモリ使用量、入力から診断表示までの時間、Extension Host の応答性

### ベンチマーク用 CLI

`shfex benchmark --backend <js|wasm|all>`

開発用ツールとして実装し、一般公開するかは別途判断する。

## 13. ベンチマークの実装例

```javascript
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";

const WARMUP_MS = 500, MEASURE_MS = 3000;
const MIN_SAMPLES = 30, MAX_SAMPLES = 10000, ROUNDS = 3;
const now = () => performance.now();
const percentile = (sorted, p) =>
  sorted[Math.max(0, Math.ceil(sorted.length * p) - 1)];

async function measure(backend, fixture) {
  const source = readFileSync(new URL(`./fixtures/${fixture}`, import.meta.url), "utf8");

  const initStart = now();
  const { createEngine } = await import("../packages/shfex/dist/node.js");
  const engine = await createEngine({ backend });
  const initMs = now() - initStart;

  const run = () => {
    const start = now();
    const result = engine.format(source);
    const elapsed = now() - start;
    if (!result.ok) throw new Error(`format failed: ${fixture}`);
    return elapsed;
  };

  const warmupEnd = now() + WARMUP_MS;
  while (now() < warmupEnd) run();

  const samples = [];
  const measureEnd = now() + MEASURE_MS;
  while (samples.length < MIN_SAMPLES ||
    (samples.length < MAX_SAMPLES && now() < measureEnd)) samples.push(run());
  samples.sort((a, b) => a - b);

  return {
    backend: engine.backend, fixture, samples: samples.length, initMs,
    p50: percentile(samples, 0.5),
    p95: percentile(samples, 0.95),
    // p99 は十分なサンプル数がある場合だけ報告する
    p99: samples.length >= 1000 ? percentile(samples, 0.99) : null
  };
}

const [backend, fixture = "large.sh"] = process.argv.slice(2);
if (backend) {
  console.log(JSON.stringify(await measure(backend, fixture)));
} else {
  // バックエンドごとに別プロセスで実行し、順序を毎回入れ替える
  for (let round = 0; round < ROUNDS; round++) {
    for (const name of round % 2 === 0 ? ["js", "wasm"] : ["wasm", "js"]) {
      const output = execFileSync(process.execPath,
        [fileURLToPath(import.meta.url), name], { encoding: "utf8" });
      console.log({ round, ...JSON.parse(output) });
    }
  }
}
```

これはウォーム状態の簡易計測例。独立プロセスによる Cold Start 計測とピークメモリ計測は別途実装する。

### ベンチマークの注意事項

- 両バックエンドで同一の MoonBit ソース、release ビルド、同じ入力を使い、出力の一致を検証する。
- ウォームアップと複数回の試行を行い、実行順序の影響を抑える。
- Cold Start は独立プロセスで計測する。
- ファイル読み込みと処理、初期化と解析の時間をそれぞれ分離する。
- 平均値だけでなく p50、p95、p99 を確認する。
- 結果キャッシュの有無を区別し、GC の影響を考慮する。
- バックエンドの自動フォールバックを無効化する。
- 実行環境、OS、CPU、ランタイムと MoonBit コンパイラのバージョンを記録する。
- FFI や JSON シリアライズのコストも測定する。

## 14. ベンチマーク用データセット

| サイズ | 用途 |
| --- | --- |
| 10行 | 小規模スクリプト |
| 100行 | 一般的な自動化スクリプト |
| 1,000行 | 大規模スクリプト |
| 10,000行 | ストレステスト |
| 複数ファイル | CI/CD、ワークスペース解析 |
| 不完全な構文 | 編集中のリアルタイム解析 |
| Unicode を含むコード | 文字列処理、位置情報の検証 |

実際の OSS シェルスクリプトも、ライセンスを確認した上で使用する。

### 計測結果の記録形式

次の項目を行、JS と Wasm GC を列とする表に記録する（現在はすべて未計測）: Cold Start、Initialization、Parse Time、Lint Time、Format Time、p50、p95、p99、Throughput、Peak RSS、Bundle Size

## 15. パフォーマンス目標

初期の暫定目標:

| 処理 | 目標値 |
| --- | --- |
| 拡張機能の初期化 | 100ms以内 |
| 100行の Lint | 5ms以内 |
| 100行の Format | 10ms以内 |
| 1,000行の Lint | 30ms以内 |
| 1,000行の Format | 60ms以内 |
| CLI で 10行のファイルを 1件 check | 200ms以内 |

### 測定条件

- 基準環境は GitHub Actions の `ubuntu-latest`（x64）と、その時点の Node.js Active LTS とする。
- 既定のバックエンドの release ビルドを使い、初期 Lint ルールをすべて有効にする。
- Lint と Format は、構文解析を含む Warm Execution の p95 で判定する。
- Format は、出力の再解析と等価性の判定（19章）を含めて、整形が必要な入力で計測する。
- CLI は、新規プロセスの起動から終了までの p50 で判定する。
- 共有ランナーは変動が大きいため、CI では前回比 20% 以上の悪化を警告として報告し、それだけでは失敗にしない。

目標は、実際の測定結果、対象ハードウェア、Lint ルール数、対応構文の範囲に応じて見直す。

## 16. パフォーマンス最適化方針

### 構文解析結果の扱い

Lint と Format は同じ Parser と CST の定義を使う。初期の API は状態を持たないため、共有するのは 1 回の呼び出しの中だけとし、`lint` と `format` の呼び出し間では共有しない。

呼び出し間の共有と Incremental Parsing には、解析済みの文書を保持するハンドル型の API（例: `openDocument()`）が必要になる。Phase 6 で計測した結果、再解析は問題にならないため、いずれも採用しない（[計測結果](benchmarks/results/2026-12-25-phase6.md)）。

- 1,000 行の Lint は、解析を含めて数 ms で終わる。入力から診断までの時間の大半は 150 ms の待ち時間で、処理は Worker で行うためエディターを止めない。
- 検証に使う OSS のスクリプトは、99% が約 2,000 行以下に収まる。
- 解放が必要な状態を API に持ち込むと、CLI、拡張機能、2 つのバックエンドのすべてが複雑になる。

10,000 行を超えるスクリプトの編集が遅いという報告があれば、再検討する。

```mermaid
flowchart TD
    Source["Source Code"] --> Parser["Lexer / Parser"] --> CST["ロスレス CST / AST ビュー"]
    CST --> Linter --> Fixer["Auto Fix"]
    CST --> Formatter
```

### 最適化項目

優先順位はベンチマーク結果をもとに決定する。

- 解析: 1 回の呼び出し内での CST の再利用、変更されていないファイルの再解析回避、Lint ルールの効率的な実行、大規模ファイルへの対策
- 実行制御: Lazy Initialization、Debounce、Worker による並行処理、古い解析リクエストのキャンセル
- コスト削減: FFI 呼び出しの最小化、不要な文字列コピー・メモリアロケーション・JSON シリアライズの削減

## 17. 対応するシェル方言

- 対応済み: POSIX sh、Bash、Bats、Zsh
- 将来候補: mksh、ksh。文法が Bash と異なり、実際のシェルとの比較による検証も必要なため、1 つずつ対応する
- dash 固有の拡張は、`local` を POSIX sh で報告しないことで対応し、独立した方言にはしない
- Fish は文法の違いが大きいため、専用の Parser を作る

### 方言の判定方法

次の順で最初に決まったものを使う。

1. CLI または API による明示指定
2. 設定ファイル（`auto` 以外）
3. 拡張子 `.bats`（Bats。shebang が `bash` でも、`bats` コマンドで実行するため優先する）
4. ファイル先頭の `# shellcheck shell=...`（shebang のない `source` 用ファイルで広く使われるため、互換性のために認識）
5. Shebang（`bats` を含む）。Zsh の補完関数の `#compdef` と `#autoload` は、Zsh の shebang とみなす
6. ファイル名（`.bash` と `.bashrc` などは Bash、`.zsh` と `.zshrc` などは Zsh。`.sh` では判定しない）
7. 既定の方言（Bash）

`sh`、`dash`、`ash` は POSIX sh として扱う。未対応の方言を示す場合は、既定の方言で代用しない。

手順 4 または 5 が未対応の方言を示す場合は、`unsupported-dialect` とする（8章）。

判定はすべて Core Layer で行う。CLI と拡張機能は、設定で決まった `dialect` と `filename` を渡すだけとし、拡張子から判定した方言を明示指定として渡さない（shebang より優先されてしまうため）。CLI の探索時の shebang の確認（9章）は、対象ファイルの選別だけに使う。

### Bats

Bash の文法に、`@test 名前 {` で始まるテストの定義を加えたものとする。Bats は行ごとの正規表現で変換するため、次のように扱う。

- 行内で最後の、空白に続く `{` を本体の始まりとする。名前はその前までの文字列で、シェルの単語としては読まない。
- 名前は関数名になるため、内部の空白も保持する。
- `@test` の行に `}` があれば、本体は空でもよい。
- 整形で `@test` の行に別の `{` が加わりうる本体は、原文のまま出力する。

解析では次のように扱う。

- テストは errexit が有効な関数として扱う。SH005 は報告せず、`local` と `return` を認める。
- `run` が設定する `status`、`output`、`lines` などは、定義済みの変数とみなす。
- `load name` は、`name.bash` の読み込みとして扱う。

### Zsh

- `zsh -f` の既定の文法と動作を前提とする。`setopt` と `emulate` による変化は追わない。
- 短い形の複合コマンド（`for x (a b) cmd` など）は、整形しても `do ... done` に書き換えない。
- SH001、SH003、SH018、SH019 は、前提となる動作が Zsh にないため報告しない。
- shebang のない Zsh のファイルと、`.bashrc` などの設定ファイルは、シェルに読み込まれるものとして扱う。`.plugin.zsh` と `.zsh-theme` は、shebang があっても同じ扱いとする。SH005 は `exit` ではなく `return` を提案し、SH016 と SH017 はローカル変数だけを調べる。
- SH002 は、`a=($(b))` のように配列の唯一の要素である場合と、`compadd`、`_arguments`、`_values`、`_wanted` の引数全体である場合は報告しない。リストを作るための分割で、引用すると壊れる。
- SH002 と SH007 は、`${ cmd; }` と `${| cmd; }` を報告しない。Zsh 5.10 は、これらの結果を分割しない。

### 方言違反と構文エラー

- POSIX sh の基準は POSIX.1-2024 とする。
- POSIX sh モードでも、SH010 の対象となる Bash 固有構文を識別できれば、Parser が対応ノードを構築して解析を続ける。構文が完結していれば Linter が SH010 を報告し、同じ理由で `syntax-error` は出さない。
- 例: POSIX sh モードの `a=(one two)` は SH010 の対象で `syntaxValid` は true。閉じ括弧を欠く `a=(one two` は `syntax-error` とし、未完成のノードには SH010 を出さない。
- SH010 の無効化や抑制で解析結果や `syntaxValid` は変わらない。Bash モードでは SH010 を報告しない。

POSIX sh モードでの扱いは次の表のとおりとする。SH010 の対象は、Parser が構文の完結を確認して記録する。

| 構文 | 扱い |
| --- | --- |
| `[[ ]]`、`((...))`、`for ((;;))`、`select`、`coproc`、`function` | SH010。`[[` や `select` は POSIX sh では通常のコマンド名だが、Bash の構文として解析する |
| `for` と `select` の本体の `{ ...; }`、`! ! cmd`、変数名の形ではない関数名（`f-g()`） | SH010 |
| 配列（`a=(...)`、`a+=(...)`、`a[0]=x`、`${a[0]}`）、`+=` による代入 | SH010 |
| `${a//x/y}`、`${a:0:1}`、`${!a}`、`${a^^}`、`${ cmd; }` などの Bash 固有の展開 | SH010 |
| `<<<`、プロセス置換、`\|&`、`;;&`、extglob | SH010 |
| `>&1>file` のように、複製元の記述子に空白なしで続くリダイレクト | SH010 |
| `&>`、`&>>` | SH010。POSIX では `echo &>f` が「`echo &` と `>f`」として有効なため、AST は POSIX の意味で構築する |
| `$'...'`、`;&` | 報告しない（POSIX.1-2024 で標準化。dash 0.5.12 など未対応の実装がある点は文書化する） |
| `local` | 報告しない（標準外だが、dash と ash を含む多くの実装が対応） |
| `declare`、`source`、`shopt` などの Bash 固有のコマンド、`time`、`{a,b}`、`{fd}>file`、`$"..."`、`$[...]` | 初期リリースでは報告しない（構文としては POSIX sh でも有効）。AST は POSIX の意味で構築する |

`dash -n` は `[[ a == b ]]`、`${a//x/y}`、`echo &>f` などを構文エラーにしないため、方言違反の判定基準には使わない。

## 18. 初期 Lint ルール

SH001 から SH015 は、変数・スコープ解析が不要な初期のルール。SH016 以降は Phase 6 で追加した。OSS スクリプトでの誤検出を確認して調整する。

重大度は、次の基準で決める。

- error: 構文が壊れているか、対象の方言では意図どおりに動かない書き方。
- warning: 構文は有効だが、バグや事故につながりやすい書き方。被害の大きさでは error にしない。
- info: 動作に問題はないが、改善を勧める書き方。

| ID | 名前 | 検出内容 | 重大度 | 自動修正 |
| --- | --- | --- | --- | --- |
| SH001 | unquoted-variable | 単語分割や glob 展開が起きる位置の、引用符のない `$var`。`$?` などの特殊変数、コマンド名、`for` の単語、`${dir:+-C "$dir"}` の形は対象外 | warning | unsafe |
| SH002 | unquoted-command-substitution | 同様の位置の、引用符のない `$(...)` | warning | unsafe |
| SH003 | unquoted-arguments | 引用符のない `$@`、`$*`、`${a[@]}`、`${a[*]}` と、連想配列の `${!a[@]}`、`${!a[*]}` | warning | unsafe |
| SH004 | legacy-backtick | `` `...` `` によるコマンド置換 | info | safe（条件付き） |
| SH005 | unchecked-cd | 失敗時の処理がない `cd`。errexit が有効と判断できる場合は対象外 | warning | unsafe |
| SH006 | read-without-r | `-r` のない `read` | warning | unsafe |
| SH007 | for-in-ls | `for x in $(ls ...)` | warning | なし |
| SH008 | test-missing-spaces | `[ $a=b ]` など、比較演算子の前後の空白欠落が疑われる式 | warning | なし |
| SH009 | posix-test-equality | POSIX sh と Zsh の `[ ... ]` での `==` | error | safe |
| SH010 | posix-bashism | POSIX sh での Bash 固有構文（対象は17章の表） | error | なし |
| SH011 | redirect-order | `2>&1 >file` の順序のリダイレクト | warning | なし |
| SH012 | masked-exit-status | `local x=$(cmd)` や `export x=$(cmd)` による終了コードの喪失 | warning | なし |
| SH013 | dangerous-rm | 変数が空のとき `/` 配下を削除しうる `rm -r "$dir/"*` など | warning | unsafe |
| SH014 | crlf-line-ending | CRLF 改行。1 ファイルにつき 1 件 | error | unsafe |
| SH015 | missing-shebang | shebang がなく、方言の判定手順（17章）の 1〜4 でも決まらない | info | なし |
| SH016 | unused-variable | どこからも参照されない変数 | warning | なし |
| SH017 | undefined-variable | どこでも代入されない変数の参照 | warning | なし |
| SH018 | lost-assignment | パイプラインの中で代入し、その後で参照する変数。値はサブシェルとともに失われる | warning | なし |
| SH019 | local-outside-function | 関数の外の `local` | error | なし |
| SH020 | unreachable-command | `exit` や `return` の後の、実行されないコマンド | warning | なし |
| SH021 | dollar-assignment | `$x=1` | error | unsafe |
| SH022 | spaced-assignment | `x = 1` と `x =1` | error | なし |

### ルールの補足

- SH001、SH003: `${a:-'b'}`、`${a:-b\ c}`、`${a:-~}`、`${a:-<(b)}` のように、引用すると分割の有無のほかに値も変わる展開は、報告だけして修正しない。`${a:--v $@}` のように、空白と一覧が並ぶ既定値も同様。`${a:-$*}` や `${*:-${a[*]}}` のような既定値の中の `*` は、引用と同時に `@` に置き換える。
- SH002、SH007: Bash 5.3 の `${ cmd; }` も `$(cmd)` と同じ扱いとする。`${| cmd; }` は `REPLY` の値になるため、SH002 だけの対象とする。
- SH001、SH002: `exit`、`return`、`shift` の引数と、`-eq` などの数値比較の被演算子は対象外とする。
- SH003: `$*` と `${a[*]}` は、引用すると 1 つの引数に結合されるため、`"$@"` と `"${a[@]}"` に置き換える。`${@:2}` のように演算子が付いた展開も含む。`${#a[@]}` と、代替値だけに展開される `${*:+-v}` は対象外とする。`${@:+$@}` や `${1+$@}` では、代替値の `$@` を報告し、内側だけを引用する。`${!a[@]}` は、連想配列でなければ数値だけになるため、Bash と Bats で `declare -A a` などの宣言が届きうる場合だけ報告する。別の関数、読み込むファイル、条件分岐の中の宣言も含む。参照を含まないサブシェルの中の宣言と、同じ関数の中で参照より前に `unset a` を必ず実行する宣言は除く。条件分岐、ループ、`&&` と `||` の中の `unset a` は、同じ分岐の中の参照に対してだけ、必ず実行するとみなす。`unset 'a[@]'` と `unset 'a[*]'` は、Bash 5.2 以降の連想配列ではそのキーだけを削除するため、宣言は残るとみなす。通常の配列でも引用して結果は変わらないため、確定しなくても報告する。
- SH011: 標準出力がパイプやコマンド置換につながる場合は、標準エラーだけを渡す意図とみなして報告しない。`2>&1 >file 2>&1` のように後のリダイレクトが行き先を変える場合があるため、すべて適用した後の行き先で判断する。Zsh の MULTIOS では元の行き先も残るため、`2>&-` で閉じる場合だけを対象外とする。
- SH012: `${y:-$(cmd)}`、`${y#$(cmd)}`、`$((1 + $(cmd)))` のように、展開の内側にあるコマンド置換も含む。`${y:?$(cmd)}` の代替値は、評価するとシェルが終了するため対象外とする。プロセス置換の終了コードは、分けて代入しても得られないため対象外とする。
- SH013: `$HOME` と `$PWD` は対象外とする。`/`、`/*`、`/usr` などのシステムのディレクトリになりうる場合だけ報告する。`"$dir"/./*` のように、`.`、`..`、連続する `/` を除くとこれらになるパスも含む。`$@`、`$*`、`${dirs[@]}`、`${dirs[0]}` も、引数や要素がなければ空になるとみなす。複数の引数になる展開は、空でない引数がほかにあれば空の引数が残るため、`:?` などがあっても報告し、自動修正しない。Zsh の引用しない `$dirs` と `${dirs[1,2]}` は、参照から見える代入と宣言がすべて配列なら同じ扱いとし、すべて文字列なら自動修正する。型が確定しなければ、`:?` などがなければ報告だけし、あれば報告しない。`KSH_ARRAYS` が有効なら、添字のない `$dirs` は先頭の要素だけになるため、文字列と同じ扱いとする。配列と連想配列の代入や宣言が混在すれば、`$dirs` は配列と同じ扱いとし、`${dirs[1,2]}` は型が確定しないものとする。自動修正は、引用しない展開を `:?` の追加と同時に引用する。引用しなければ、値が空白で終わると `/*` が別の引数になるため。条件分岐の中で変更するなど、有効か判断できなければ、配列でも型が確定しない場合と同じ扱いとする。`${dir:-}` のように、代替値も空になりうる展開と、変数が空なら空になる `${dir:+...}` を含む。代替値の中のコマンド置換は、`$(pwd)` を除いて、空になりうるとみなす。
- SH005: shebang の `-e`、または `cd` より前の最上位で無条件に実行される `set -e` / `set -o errexit` があれば報告しない。`cd` までに `set +e` / `set +o errexit` がある場合や、判断できない場合は報告する。errexit の効果がない `if` などの条件、`&&` / `||` の最後以外、`!` の内側でも報告する。Bash のコマンド置換は errexit を引き継がないため、その中に `set -e` があるか、`shopt -s inherit_errexit` がある場合だけ対象外とする。`&` で実行する `set` と `shopt` は、以降に影響しないものとする。関数の中の `cd` は、同じファイルに、errexit の効果がない場所での呼び出し（`f || :`、`if f`、Bash の `$(f)`、Bats の `run f` など）が 1 つでもあれば報告する。他の関数を通した呼び出しと、`"f" || :` のように引用した名前での呼び出しも含む。関数の本体の直下に `set -e` があれば、コマンド置換が解除した errexit は再び有効になるため、以降の `cd` は `$(f)` で呼び出しても報告しない。`f || :` や `run f` のように終了ステータスを使う呼び出しでは、`set -e` に効果がないため報告する。関数の中のコマンド置換が errexit を引き継ぐかは、関数を呼び出すときの `inherit_errexit` の状態で判断し、呼び出しが見つからなければ定義したときの状態で判断する。関数の中で `inherit_errexit` を変更すると、その関数が戻った後の呼び出し元にも反映する。条件分岐、ループ、早期の `return` などで結果が確定しなければ、有効とはみなさない。呼び出した時点で必ず定義済みの関数でなければ、同じ名前のコマンドを実行しうるとみなす。関数の中からの呼び出しでは、その関数を呼び出した時点の定義を引き継ぎ、関数の中で追加した定義は呼び出し元にも反映する。最上位からの呼び出しが見つからない関数と、Bats の `@test` の本体では、すべての関数を定義済みとみなす。`"$@"` や `eval` のように、呼び出す関数が静的に決まらないものは考慮しない。
- SH014: 範囲は、抑制されていない最初の CRLF とする。修正候補は 1 つで、抑制されていないすべての CRLF を LF に変換する編集を含む。ただし、直前にも CR がある CRLF は、残った CR が LF と結合するため変換しない。すべて抑制されていれば報告しない。

- SH016、SH017、SH018: 変数の持ち主（関数の `local` か、最上位）と、関数の呼び出し関係から判断する。制御の流れは追わないため、代入より前の参照は報告しない。
  - 構文エラーがあれば報告しない。
  - `eval`、`${!x}`、nameref、内容のわからない `source` などがあれば、変数の有無を断定できないため、SH016 と SH017 は報告しない。
  - shebang などで方言が決まらないファイルと、最上位に定義と設定しかないファイルは、他のファイルから読み込まれるとみなし、SH016 はローカル変数だけを報告し、SH017 は報告しない。
  - SH016: `_` で始まる名前、`read` と `for` の変数、export した変数、シェルが読み取る変数は対象外とする。引数の説明として書かれた `declare desc="..."` のような未使用の変数は報告する。
  - `trap` に渡した文字列は、コマンドとして解析する。いつ実行されるかわからないため、その中の代入は SH018 では上書きとみなさない。
  - SH017: 大文字だけの名前は環境変数とみなす。`${x:-}` や `[ -v x ]` で未設定の場合に備えている変数も対象外とする。`x=1 cmd` は、`cmd` から呼び出す関数の中でだけ代入とみなす。ただし POSIX の特殊組み込みコマンドでは、後に残るものとして扱う。
  - SH018: `lastpipe` が有効で、ジョブ制御（`set -m`）が無効な範囲では、パイプラインの最後のコマンドを対象外とする。ジョブ制御は、コマンド置換を除くサブシェルの中では無効になる。`unset` は参照とみなさない。有効にする関数は、最上位から呼び出した時点で効果があるとみなす。関数はいつ呼び出されるか追わないため、どこかで有効にしていれば、関数の中は対象外とする。`( )`、置換、`&` や `coproc` で実行するコマンドの中の代入は、その外側では上書きとみなさない。
- SH019: 方言が決まらないファイルは、関数の中から読み込まれることがあるため対象外とする。
- SH020: 引数が 2 つ以上の `exit` と `return` は、シェルがエラーを出して実行を続けることがあるため対象外とする。リダイレクトがある場合も、失敗すると終了しないため対象外とする。
- SH022: `assert_count = 1 file` のように演算子を引数に取る関数と区別するため、値が 1 つまでの場合に限る。`grep = file` のような有効なコマンドもあるため、同じファイルで `$x` のように参照し、同名の関数がない名前だけを報告する。構文エラーがあれば報告しない。意図が代入か比較か決まらないため、修正しない。

### ファイル間解析

SH016、SH017、SH018、SH022 は、`source` と `.` で読み込むファイルの変数、関数、`lastpipe` の設定も調べる。コアはファイルを読まず、`resolveConfig` と同じ方式で、必要なファイルを `missingSources` で返す（8章）。読み込んだファイル自体の診断は報告しない。

- 相対パスは、`source` を書いたファイルのディレクトリを基準とする。実際の基準は作業ディレクトリだが、静的には決まらない。
- `"$DIR/lib.sh"` のような先頭の展開は、スクリプトのディレクトリとみなす。
- 直前の `# shellcheck source=<path>` を優先する。`/dev/null` なら、読み込みを無視する。
- 絶対パスと `~` は、結果が環境に依存するため読み込まない。この場合と、ファイルが見つからない場合は、SH016 と SH017 を報告しない。
- 拡張機能は、読み込まれるファイルを保存すると、それを読み込む文書の診断を更新する。

### 自動修正の安全性

- safe: 対象の方言で正常に動作していたスクリプトの動作を変えない、または方言で定義されない構文を等価な構文に直すもの。
- unsafe: 意図した動作に近づくが、実行結果が変わりうるもの。

#### SH004 の修正条件

内側にバックスラッシュ、コメント、heredoc がある場合や、先頭が `(` の場合は修正しない。さらに前後の字句と引用状態を確認し、置換後も単語の境界、展開の種類、コマンド置換の内部構造が保たれると判断できる場合だけ `safe` な候補を返す。判断できなければ診断だけを返す。

例えば次の入力では、開始バッククォート直前の `$` と置換後の `$` が結合して `$$` になるため、候補を返さない。

```bash
printf '%s\n' "$`printf x`"
```

### ルールの管理

- ルール ID は公開後に再利用しない。
- 各ルールに、検出例、非検出例、修正前後の例、対象方言のテストを用意する。
- 各ルールに、問題と直し方を例で示す `docs/rules/<ID>.md` を用意する。問題の例でそのルールだけが報告され、修正後の例で何も報告されないことをテストする。

### ShellCheck との関係

- 差別化の軸は、整形と自動修正の統合、npm だけでの導入、ブラウザでの動作とし、ルール数では競わない。
- ShellCheck は GPLv3 のため、コード、メッセージ、ドキュメントを流用せず、POSIX 仕様、Bash マニュアル、実際のシェルの動作をもとに独自実装する。
- 対応する SC 番号があれば、移行用の参照情報としてドキュメントへの記載を検討する。

## 19. Formatter 仕様

shfmt の既定スタイルを参考にした 1 つのスタイルだけを提供し、選択肢は設けない（1章）。完全な出力互換は目標とせず、差異は文書化する。

### 基本原則

- 改行コードを LF に統一した後、構文上の空白、改行、インデント、行継続、改行と等価な `;` だけを整形する。`(time;)` のように、`!` か `time` だけのコマンドを区切る `;` は除かない。以下のスタイルより、内容の保持を優先する。
- 引用符の追加、バッククォートの置換、`function` の除去などの書き換えは行わず、必要なものだけを Linter で扱う。
- 構文エラーがあるファイルは変更しない。
- 最大行幅は設けず自動で折り返さない。既存の改行位置は原則維持する。

### スタイル

| 項目 | 仕様 |
| --- | --- |
| インデント | タブ。表示幅は各自がエディターで変えられる |
| 改行コード | LF |
| `then` / `do` | `if ...; then`、`while ...; do` のように同じ行 |
| 関数 | `name() {` とし、`{` は同じ行 |
| `case` のパターン | `case` と同じ深さ。本体は 1 段下げる |
| `case` の `;;` | 本体が複数行なら独立した行 |
| パイプ、`&&`、`\|\|` | 複数行なら行末に置き、続きを 1 段下げる |
| リダイレクト | 演算子と対象の間の空白を除く。`< <(cmd)` のように必要な空白は残す |
| 連続する空行 | 1 行にまとめる |
| 行末の空白 | Lexer が構文上の空白と判定した部分だけ削除し、エスケープされた空白は保持 |
| 行末コメント | コードとの間は空白 1 つ。縦位置は揃えない |
| ファイル末尾 | 改行 1 つ |

```bash
deploy() {
	if [ -f "$config" ]; then
		case "$mode" in
		fast) run --fast ;;
		*)
			prepare
			run
			;;
		esac
	fi
}
```

shfmt との主な違い：

- 二重引用符、`${...}`、バッククォート、`${ cmd; }`、算術式、extglob の内側は整形しない。`$(...)` と `<(...)` は、引用符の外にある場合だけ内側も整形する。
- 1 行に書かれた `a; b` や `if a; then b; fi` は分割しない。ブロックの内側に改行があれば、開始と終了のトークンをそれぞれ独立した行に置く。
- `case` の最後の `;;` は補わない。
- 前後に空白のない行継続には空白を加えない。

### 内容を変更しない部分

引用文字列、heredoc の本文と終端（`<<-` の先頭タブを含む）、コメントの本文、Shebang は、次節の改行コードの正規化を除いて原文を保持する。

### 改行コード

CRLF のスクリプトは多くの環境で正しく動作しないため、整形結果は常に LF とする。方言の自動判定と構文解析の前に、入力全体の改行コードを LF に統一する。引用文字列、heredoc の本文と終端、行継続、`format` の抑制範囲にも同じ規則を適用する。

- LF の直前に連続する CR はすべて取り除き、それ以外の CR は 1 文字ずつ LF に置き換える。例えば（エスケープ表記）、`\r\n` と `\r\r\n` は `\n`、`a\r\rb` は `a\n\nb` になる。
- 正規化後の入力を解析し、構文エラーがあれば原文を変更せず `ok: false` を返す。診断位置は原文を基準とする。
- 抑制範囲と等価性は、正規化後の入力を基準に判定する。`# shfex-ignore format` の範囲は、正規化後の内容をそのまま出力する。
- `# shfex-ignore-file format` が適用される場合は原文を返す。設定で除外したファイルと同じく、改行コードも変えない。
- 単独の CR はコマンドの区切りになり、引用文字列や heredoc のデータも変わるため、正規化の前後で実行結果が等しいことは保証しない。CR をデータとして含める場合は、`printf '\r'` のように明示して書いてもらう（`docs/rules/SH014.md`）。

Lint と修正は正規化せずに解析する。Lexer は LF と CRLF を改行として認識し、CST では区別して保持する。

#### SH014 との関係

| 操作 | CRLF の扱い |
| --- | --- |
| `check` | 既定で SH014 を報告 |
| `check --fix` | 保持 |
| `check --fix --unsafe-fixes` | 有効かつ抑制されていない SH014 の修正として LF に変換可 |
| `format` | SH014 の有効・無効や抑制にかかわらず、LF に統一 |

整形せずに Lint だけを使う場合にも問題を知らせるため、SH014 は残す。

### 等価性の判定

整形結果を返す前に毎回、本番環境でも実行する。比較の基準は、改行コードを正規化した直後の入力。出力が基準と完全に一致すれば、以下の判定は省略する。

1. 出力を同じ方言で再解析し、構文エラーがないことを確認する。
2. AST から位置情報と整形可能な空白を除き、同じコマンド区切りを表す改行と `;` を正規化して、木の構造と値を比較する。コマンドの境界、引数の区切り、引用と展開、リダイレクトの対象と順序を保持する。
3. CST で引用文字列、コメントの本文・順序・対応する構文、Shebang、heredoc の本文と終端、`format` 抑制範囲の原文を照合する。抑制コメントの適用先も変わってはならない。

失敗した場合は内部エラーとし、整形結果を返さず、ファイルを書き換えない。

改行位置の変更は、等価性の判定の対象に含めない。このため、`$LINENO` のように行番号を参照するスクリプトでは、整形によって実行結果が変わりうる。

## 20. 設定ファイル

最も近い設定をファイルごとに使う方式は Ruff、ツール別の構成と JSON Schema の提供は Biome を参考にする。

### 形式とファイル名

- `shfex.json` または `shfex.jsonc`。同じディレクトリに両方あればエラー。どちらもコメントと末尾のカンマを認める。
- JSON Schema を npm パッケージに同梱し、エディターでの補完と検証に使う。
- 設定ファイルがなくても既定値で動作する。

```jsonc
{
  "$schema": "./node_modules/shfex/schema.json",
  "dialect": "auto",
  "files": {
    // 自動判定されないファイルを追加する
    "extendInclude": ["dotfiles/.profile"],
    "exclude": ["vendor/**"],
    "respectGitignore": true
  },
  "lint": { "ignore": ["SH015"] },
  "format": { "exclude": ["generated/**"] },
  "overrides": [
    {
      "includes": ["scripts/posix/**"],
      "dialect": "posix",
      "lint": { "ignore": ["SH012"] }
    }
  ]
}
```

### 設定項目

| 項目 | 既定値 | 内容 |
| --- | --- | --- |
| `$schema` | なし | エディター用のスキーマ参照（文字列）。shfex は参照先を読み込まず、解析設定にも使わない |
| `extends` | なし | 継承する設定ファイルの相対パス、またはその配列 |
| `dialect` | `"auto"` | `"auto"`、`"posix"`、`"bash"`、`"bats"`、`"zsh"` |
| `files.extendInclude` | `[]` | 自動判定に追加する対象 |
| `files.exclude` | `[]` | Lint と Format の両方から除外する対象 |
| `files.respectGitignore` | `true` | 無視ファイルを尊重するか |
| `lint.select` | すべてのルール | 有効にするルール ID |
| `lint.ignore` | `[]` | 無効にするルール ID。`select` より優先 |
| `lint.exclude` | `[]` | Lint だけから除外する対象 |
| `format.exclude` | `[]` | Format だけから除外する対象 |
| `overrides` | `[]` | `includes` に一致するファイルに適用する `dialect` と `lint` |

### 探索と継承

- 対象ファイルのディレクトリから親方向に探索し、最初に見つかった設定ファイルだけを使う。
- 親の設定は自動で結合せず、`extends` で明示的に引き継ぐ。
- `extends` は継承元、継承先の順に項目単位で上書きする。配列は連結せず置き換える。循環参照はエラー。
- `overrides` は記載順に適用し、後のものを優先する。
- 相対パスと glob は、それを記述した設定ファイルのディレクトリが基準。
- `--config <path>` 指定時は探索せず、全ファイルにその設定を使う。
- 未知の項目、不正な値、存在しないルール ID はエラーとし、終了コード 2 を返す。
- 利用者ごとのグローバル設定、npm パッケージや URL からの継承は、初期段階では対応しない。

### 優先順位

1. CLI オプション
2. `shfex.json` / `shfex.jsonc`
3. 既定値

### 実装の分担

設定の解釈と検証は Core Layer、ファイルの探索と読み込みは Application Layer が担う。VS Code 拡張機能も同じ設定と除外規則を使う。

両者は `resolveConfig`（8章）で連携する。

1. Application Layer が設定ファイルを探し、パスと内容を渡す。
2. Core Layer は `extends` の参照先など不足するファイルがあれば `needs-files` を返す。Application Layer はそれを読み込み、再度呼び出す。
3. Core Layer が継承、`overrides`、優先順位、glob を処理し、対象ファイルに適用する設定を返す。循環参照や不正な値、存在しない参照先は `error` とする。

- `.gitignore` などの無視ファイルの読み込みと判定は Application Layer が担う。
- 設定ファイルのキャッシュは Application Layer が管理する。

## 21. 抑制コメント

適用範囲は ShellCheck、理由の記述と形式は Biome、未使用の検出は Ruff と Biome を参考にする。

### 形式

`# shfex-ignore <対象>[, <対象>...][: <理由>]`

| コメント | 適用範囲 |
| --- | --- |
| `# shfex-ignore` | 単独行では直後のコマンド全体、行末ではその行 |
| `# shfex-ignore-start` / `# shfex-ignore-end` | 開始から終了まで |
| `# shfex-ignore-file` | ファイル全体。最初のコマンドより前に記述 |

対象は、`SH001` などの Lint ルール、`lint`（すべての Lint ルール）、`format`（Formatter）。

```bash
#!/usr/bin/env bash
# shfex-ignore-file SH004: 旧環境との互換性のため

# shfex-ignore SH001: 複数のオプションに分割する
run $options

cd "$dir" # shfex-ignore SH005

# shfex-ignore format: 表の縦位置を保つ
matrix=(
  1  0  0
  0  1  0
)

# shfex-ignore-start SH001, SH002
run $first
run $(second)
# shfex-ignore-end SH001, SH002
```

### 規則

- 直後のコマンドには、パイプライン、`&&` / `||` で連結したコマンド、`if`、ループ、関数定義などの全体を含む。
- 対象は必須、理由は任意（記述を推奨）。
- 開始と終了は、同じ対象を指定し、同じブロック内に置く。
- `else` や `case` の各パターンの直前など、コマンドが続かない位置には記述できない。
- `format` の抑制範囲は、改行コードを除き、インデントを含めて原文のまま出力する。`format` は行末コメントでは指定できない。
- 抑制した診断は結果に含めず、自動修正も適用しない。
- 構文エラーと `unsupported-dialect` は抑制できない。

### 抑制コメント自体の診断

| コード | 内容 | 重大度 | 自動修正 |
| --- | --- | --- | --- |
| invalid-suppression | 形式、対象、位置の誤り、または開始と終了の不一致 | warning | なし |
| unused-suppression | 何も抑制していないコメント | warning | safe（該当する対象の削除） |

無効化されたルールと `format` への抑制は、未使用として報告しない。`syntaxValid` が false の場合は、解析できなかった範囲の診断が欠けている可能性があるため、`unused-suppression` を一切報告しない。これらの診断は抑制できない。

次の行が `#!` で始まるコメントは、削除すると shebang が有効になり方言が変わりうるため、修正候補を付けない。

### その他

- VS Code の Quick Fix で抑制コメントを挿入できるようにする。
- `# shellcheck disable=...` はルール体系が異なるため解釈しない。対応表を用意した上での移行支援は将来検討する。

## 22. テスト方針

### Unit Test

Lexer、Parser、ロスレス CST / AST ビュー、CST からの元ソースの完全復元、Lint Rules、Formatter、Auto Fix、Source Location、Error Recovery

### Parser Test

- 正常系は AST を Golden Test で照合し、異常系は `syntaxValid: false`、診断位置、エラー回復後の構造を確認する。
- コマンド置換の入れ子と複数の heredoc を組み合わせ、本文の読み取り順と入れ子ごとの終端を確認する。
- POSIX sh と Bash で同じ入力を解析し、17章の表に沿って SH010 の対象、報告しない構文、構文エラーの区別を検証する。`echo &>f` は方言ごとに異なる AST になることを確認する。
- 方言判定の優先順位を検証する。`.bash` ファイルに `#!/bin/sh` があれば POSIX sh、`#!/bin/ksh` なら `unsupported-dialect` とする。
- `$((1 + 2))` と `$((echo a); (echo b))` の区別、`((` の深い入れ子での処理時間、単語中の extglob とコマンド位置の `!(` の区別を検証する。
- Linux で Bash 用の入力を `bash -n`、POSIX sh 用の入力を `dash -n`、Zsh 用の入力を `zsh -n` と比較する。この比較は構文エラーの判定だけに使い、方言違反の判定には使わない。CRLF の入力は LF に変換してから比較する。方言拡張やエラー回復による差は個別に確認し、理由を記録する。
- 不完全な入力や深い入れ子を含む Fuzz Test を時間・メモリ上限付きで実行する。異常終了、タイムアウト、上限超過の原因となった入力は縮小して回帰テストに加える。

### Lint / Auto Fix Test

- SH004 は直前の `$` と結合する例で候補を返さず、SH008 は `a='! '` のときの `[ $a=b ]` を常に真と断定しない。
- SH014 の LF 変換は `unsafeFixes` が有効な場合に限り、無効化・抑制された診断には適用しない。
- SH014 は CRLF が何行あっても 1 件とし、一部の行だけを抑制した場合は残りの CRLF だけを変換する。
- SH001 は `$?` などの特殊変数を報告せず、SH005 は `set -e` の有無と位置で結果が変わる。
- 構文エラーがある入力では `unused-suppression` を報告しない。
- 同一位置や置換境界への挿入、複数編集の一部競合を検証する。診断の列挙順を変えても結果が同じで、候補が部分適用されない。
- 循環、10 回目での収束、10 回適用後の未収束、修正による構文エラーを区別し、失敗時は元のファイルを保持する。
- `safe` な修正は、リポジトリで管理するレビュー済みのテスト専用スクリプトに限り、隔離した一時ディレクトリで修正前後を実行する。同一シェル・同一条件で標準出力、標準エラー、終了コード、生成ファイルの名前と内容を比較する。対象方言で元の構文が未定義なら、修正後の期待結果を別途指定する。

### Integration Test

- CLI、JS API、Wasm API、VS Code Extension
- 設定ファイルの探索、継承、優先順位
- `resolveConfig` の `needs-files` による段階的な読み込み、循環参照、存在しない参照先
- 削除した `format.indentStyle`、`format.indentWidth`、`format.lineEnding` と `--line-ending` がエラーになること
- `.editorconfig`、`insertSpaces`、`tabSize` によって整形結果が変わらないこと
- 改行だけが異なる整形済み入力で `changed: true`、`format --check` / `--diff` は終了コード 1 となり、元ファイルは不変
- VS Code で改行コードだけを変更した場合も、保存後の内容が同じ入力・設定の CLI 出力と一致。新しいシェルスクリプトは、入力時のインデントがタブ、改行コードが LF になる
- 対象ファイルの探索と除外、抑制コメント、標準入力・標準出力（`check --fix -` の成功時と失敗時の出力先を含む）
- `--output-format json` の出力が9章の形式に従うこと
- 終了コード（正常な探索で対象 0 件なら 0、存在しないパスだけの場合や正常なファイルと混在する場合は 2）
- `npm pack --dry-run` で `schema.json` の同梱を確認し、実際の配布物をインストールして設定例の `$schema` を解決できること

### Compatibility Test

Windows / macOS / Linux、x64 / ARM64、Node.js / Bun / Deno、Chrome / Firefox / Safari、VS Code Desktop / Web、WSL / Remote SSH / Dev Containers

### Formatter Test

- Golden Test、Snapshot Test、冪等性、不正な構文を破壊しないこと
- 整形前後の等価性（19章の判定方法による）
- コメント、heredoc、抑制範囲、エスケープされた行末空白の保持
- 2 行の `echo one` と `echo two` を `echo one echo two` に結合した出力を等価性検証で拒否
- LF、CRLF、単独の CR、LF の直前に連続する CR、混在、末尾改行なしの各入力で、整形結果に CR が残らないこと。引用文字列、heredoc、行継続、部分抑制を含む
- テスト用スクリプトの改行コードを正規化したものと、整形結果を Bash と dash で実行し、生成ファイル名と出力を比較
- ファイル全体の抑制と除外では、改行コードも変わらないこと
- 等価性の判定が失敗した場合に、整形結果を返さず内部エラーになること
- 正規化後に構文エラーがあれば原文を保持し、診断位置は元の入力を指すこと

整形に成功した入力を再び整形したとき、以下を満たすこと。

```text
first = format(source, options)
second = format(first.output, options)
second.ok && second.output == first.output && !second.changed
```

### Backend Parity Test

JS と Wasm GC で、Lint・Format・Auto Fix の結果、診断位置、エラーハンドリングが一致することを検証する。

## 23. CI/CD

GitHub Actions を使用する。

- Pull Request: MoonBit のフォーマットチェック・型チェック・テスト、JS / Wasm GC ビルド、TypeScript の型チェック、Integration Test、Backend Parity Test、CLI の動作検証、VS Code 拡張機能のビルド検証
- Main Branch: 全テスト、ベンチマークと結果の記録、成果物の生成
- VS Code 拡張機能の公開: main への push で、`packages/vscode` の版が未公開なら、全テストの後に Trusted Publishing（OIDC）で公開し、タグ `vscode-v<version>` と GitHub Release を作成する
- Release: npm パッケージの生成と npm Registry への公開、GitHub Releases の作成、CHANGELOG の更新

将来的には Native CLI のプラットフォーム別ビルドと配布も追加する。

## 24. 開発ロードマップ

### Phase 1: 技術検証（最優先）

- [x] MoonBit プロジェクト作成
- [x] npm workspaces 構築
- [x] JS バックエンドのビルド
- [x] Wasm GC バックエンドのビルド
- [x] JS String Builtins の動作検証
- [x] JS からの MoonBit 関数呼び出し
- [x] バックエンド共通 API（`filename`、解決後の方言、`resolveConfig` を含む8章の型を確定）
- [x] バックエンド自動選択
- [x] JS フォールバック
- [x] 文字列処理のベンチマーク
- [x] 小規模 Lexer
- [x] JS と Wasm GC の性能比較
- [x] 成果物サイズの比較
- [x] ベンチマーク結果の文書化

完了条件：

- 同じ MoonBit コードを JS / Wasm GC にビルドし、共通 API から呼び出せ、実行結果が一致する。
- 再現可能なベンチマーク環境があり、実行速度、初期化時間、メモリ使用量、サイズを比較できる。

この段階の計測は環境の検証が目的で、既定のバックエンドの決定には使わない。

### Phase 2: Lexer / Parser

- [x] Token と字句モードの定義
- [x] ロスレス CST の設計
- [x] AST ビューの設計
- [x] Parser から制御する Lexer
- [x] 方言の判定と `unsupported-dialect`
- [x] POSIX sh Parser
- [x] Bash Parser
- [x] `$((` / `((` の巻き戻しと extglob の処理
- [x] POSIX sh モードでの Bash 固有構文の表（17章）の確定
- [x] CST から元のソースを復元するテスト
- [x] Source Location
- [x] Error Recovery
- [x] AST の Golden Test、異常系、コマンド置換の入れ子と複数の heredoc のテスト
- [x] `bash -n` / `dash -n` との構文判定の差分テスト
- [x] 時間・メモリ上限付きの Fuzz Test
- [x] Parser のベンチマーク
- [x] 縦断検証: SH001、SH004、SH009 と最小限の `check` コマンド
- [x] パッケージ名の空きの確認
- [ ] 試験版 `0.0.x` の npm 公開（最小限の `check` のみ。README に実験的な版であることと未対応の機能を明記）

完了条件：

- 選定した OSS スクリプト 100 本以上を構文エラーなしで解析できる。
- 正常系の AST が期待値と一致し、不正な構文を検出でき、方言違反と構文エラーを区別できる。
- `bash -n` / `dash -n` との判定差を解消するか、意図した差の理由を記録している。
- すべてのテスト入力で、CST から元のソースを完全に復元できる。
- 不完全な入力を含む Fuzz Test で、異常終了、タイムアウト、メモリ上限超過がない。
- 最小限の `check` を実際のスクリプトに実行し、問題点を Phase 3 の設計に反映している。
- 試験版を新規環境にインストールして `check` を実行でき、誤検出の報告を受け付ける窓口がある。

未完了の条件：試験版の npm 公開。誤検出の報告は GitHub の Issues で受け付ける。配布物を Windows と Linux の新規環境にインストールして `check` を実行できることは確認済み。公開の設定（MIT ライセンス、`package.json`、公開前の自動テスト）は済み。

検証結果（2026-12-23）：

- OSS 13 リポジトリの 2,897 本を解析し、`bash -n` / `dash -n` との食い違いはなかった。構文エラーは 9 本で、いずれもシェルも構文エラーとする（多くは `#!/bin/sh` から始まる Tcl スクリプト）。`npm run test:corpus` で再現できる。
- Fuzz Test は、最終版の Parser で 5 つのシード（1、32、51〜53）、約 9 万入力を実行し、異常終了、1 回の呼び出しで 300 ms の超過、ヒープ 256 MiB の超過がなかった。

Phase 3 の設計で検討する点（`check` を実行してわかった問題）：

- SH001 の検出の多くは、`$opts` のような意図した分割と、`exit $status` や `[ $n -ge 1 ]` のような数値。引用で壊れる `${dir:+-C "$dir"}` は対象外にした。残りをどこまで絞るかは、重大度とあわせて決める。
- シェルではないファイル（Tcl など）では、1 ファイルで数百件の構文エラーが出る。報告件数の上限か、最初のエラー以降の扱いを決める。
- 構文エラーのあるファイルでは、回復後の構造をもとにしたルールの検出が的外れになりやすい。構文エラーより後ろの診断を抑えるかを決める。

### Phase 3: Linter / Formatter

- [x] Diagnostics の設計
- [x] Lint Rule Engine
- [x] 初期 Lint ルール 15 個（18章）
- [x] Formatter（19章）
- [x] `lineEnding` の `lf` と `preserve`（19章の保持規則）、混在改行の回帰テスト
- [x] EditorConfig の `end_of_line` から `lineEnding` への変換規則
- [x] Auto Fix（safe / unsafe の区別を含む）
- [x] 設定の解釈と検証、`resolveConfig`（20章）
- [x] 抑制コメント（21章）
- [x] Golden Test の作成
- [x] Formatter の冪等性、AST の構造的等価性、CST 上の保持対象の検証
- [x] 修正の競合・収束・失敗時のテストと、safe な修正前後の実行結果の比較
- [x] JS / Wasm GC の性能再比較（既定の決定は Phase 4 と 5）

完了条件：

- 初期 Lint ルール 15 個すべてに、検出例と非検出例のテストがある。
- OSS スクリプトでの検出結果を確認し、既知の誤検出を修正または文書化している。
- 整形対象の OSS スクリプトが冪等性と等価性の検証をすべて通過し、整形できない入力は変更されない。
- 明示指定の `lf` で CRLF・混在改行のテストに合格する。
- `preserve` も同じテストに合格し、改行コードだけを理由に整形を拒否しない。
- safe な自動修正後に構文エラーが発生せず、22章の実行結果の比較に合格する。
- 競合する修正の選択が決定的で、未収束や内部エラーの際に部分的な修正結果を返さない。

検証結果（2026-12-24）：

- OSS 13 リポジトリの 2,897 本のうち構文エラーのないものすべてが、`preserve` と `lf` の両方で整形の等価性の判定と冪等性を満たし、safe と unsafe の修正も内部エラーなしで終わった。`npm run test:corpus` で再現できる。
- 別の確認として、改行に CR を含まず整形で変わる約 2,200 本を関数で包み、Bash の `declare -f` の出力を整形前後で比較した。途中で見つかった 1 本の違い（`a=\` と改行の後に `$(...)` が続く入力の解析の誤り）を修正し、最終版では違いがない。
- safe な修正の前後と、`preserve` で整形した CRLF のスクリプトの前後を Bash と dash で実行し、出力、終了コード、生成ファイルが一致した（`tests/compatibility/execution.test.ts`）。
- Fuzz Test に整形（両モードの冪等性）と修正を加えた。最終版のコアで 3 つのシード（38〜40）、約 2.7 万入力を実行し、失敗はなかった。
- 性能は[ベンチマーク結果](benchmarks/results/2026-12-24-phase3.md)を参照。

OSS での検出結果と、既知の誤検出：

- SH001（2,286 件）、SH002（167 件）、SH003（16 件）: `$opts` や `COMPREPLY=($(compgen ...))` のような意図した分割も報告する。構文だけでは区別できないため、抑制コメントか設定で対処する。
- SH005（76 件）: `cd` の失敗が後続に影響しないと人が判断できる場合も報告する。
- SH011（12 件）: `cmd 2>&1 >/dev/null` は、標準エラーだけを端末に残す意図でも書かれる。
- SH006（128 件）、SH012（472 件）: バックスラッシュを含まない入力や、失敗しないコマンドでも報告する。
- SH015（147 件）: 他のスクリプトから `source` で読み込むファイルも報告する。
- 件数の多いルールは抜き出して確認した。SH004、SH007、SH009、SH010、SH013 では、確認した範囲で誤検出はなかった。SH008 の検出は 0 件で、SH014 はこのコーパスでは検出がない。

### Phase 4: npm / CLI

- [x] CLI の実装
- [x] check コマンド
- [x] format コマンドと `--line-ending preserve|lf` オプション
- [x] fix / unsafe-fixes オプション
- [x] check オプション
- [x] バックエンド選択オプション
- [x] 標準入力・標準出力
- [x] JSON 出力（9章の形式）
- [x] 終了コード
- [x] 対象ファイルの探索と `.gitignore` 対応
- [x] 設定ファイルの探索と `.editorconfig` の読み込み（`end_of_line` を含む）
- [x] JSON Schema
- [x] TypeScript 型定義
- [x] README
- [x] CLI の総実行時間の計測と、CLI の既定バックエンドの決定
- [ ] npm パッケージの正式公開（`0.1.0`）

完了条件：

- Windows、macOS、Linux で CLI の Integration Test が通過する。
- 公開用パッケージを新規環境にインストールし、`check` と `format` を実行できる。
- 公開用パッケージに `schema.json` が含まれ、設定例の `$schema` が解決され、設定の検証を通過する。
- 15章の目標を満たすか、未達の項目と理由を記録している。

未完了の条件：

- 正式公開。`package.json` の版は `0.1.0` にした。公開には npm へのログインが必要。
- macOS での Integration Test。`.github/workflows/ci.yml` で Windows、macOS、Linux のテストを実行するが、push するまで動作を確認できない。
- 15章の基準環境（GitHub Actions）での計測。同じ CI が結果を記録する。

検証結果（2026-12-24）：

- Integration Test は Windows（Node.js 26）と Linux（WSL 2、Node.js 24）で通過した。配布物を新規の環境にインストールし、`check` と `format` の実行、設定例の検証、`$schema` の参照先を確認するテストを含む。
- 無視ファイルの判定は、`git ls-files` の結果と比較している。
- Node.js 20 と 22 は Wasm GC か JS String Builtins に対応していないが、`auto` が js にフォールバックして動作する。最低バージョンは 20 とした。
- CLI の `auto` は Wasm GC とした。根拠は[ベンチマーク結果](benchmarks/results/2026-12-24-phase4.md)を参照。
- 15章の目標は、手元の環境ではすべて満たした（拡張機能の初期化は Phase 5 で計測する）。

### Phase 5: VS Code Extension

- [x] 拡張機能プロジェクト作成
- [x] npm パッケージとの統合
- [x] リアルタイム Lint
- [x] Diagnostics
- [x] Format Document
- [x] Format on Save
- [x] Quick Fix
- [x] Fix All
- [x] Worker による処理
- [x] バックエンド選択
- [x] Web Extension 対応
- [x] クロスプラットフォームテスト
- [x] Warm Execution の計測と、VS Code の既定バックエンドの決定
- [ ] VS Code Marketplace への公開

完了条件：

- VS Code Desktop と vscode.dev で、Lint、Format、Quick Fix が動作する。
- 同じファイルと設定に対して、CLI と同じ結果になる。
- 外部ツールとネットワーク接続なしで動作する。

未完了の条件：

- VS Code Marketplace への公開。main への push で CI が公開する。事前に Trusted Publishing のポリシーの登録が必要。拡張機能の ID は `f0reth.shfex-vscode`、版は `0.1.0` とした。
- vscode.dev での確認。公開した拡張機能しか使えないため、同じ Web 版の VS Code を `@vscode/test-web` で動かして確認した。
- macOS と Linux の Desktop でのテスト。`.github/workflows/ci.yml` で実行するが、push するまで動作を確認できない。

検証結果（2026-12-25）：

- 同じテストが、Windows の Desktop と、Web 版（Chromium、Firefox、WebKit）で通過した。Lint、Format、Fix All の結果を CLI の出力と比較し、Quick Fix、抑制コメントの挿入、Format on Save、設定の変更、バックエンドの選択も確認している。
- 外部プロセスの起動とネットワークへの接続は、実装に含まれない。
- VS Code の `auto` は js とした。根拠は[ベンチマーク結果](benchmarks/results/2026-12-25-phase5.md)を参照。
- 拡張機能の初期化は、最初の Worker の起動を含めて 63 ms だった（目標は 100 ms 以内）。

### Phase 6: 高度な機能

- [x] ハンドル型 API の検討（採用しない。16章）
- [x] 変数・スコープ解析
- [x] ファイル間解析
- [x] 追加 Lint Rules（SH016〜SH022。18章）
- [x] Bats への対応（17章）
- [x] Zsh への対応（17章）
- [ ] mksh、ksh、Fish への対応
- [x] Web Playground
- [ ] Web Playground の公開
- [x] Language Server の必要性を検討（作らない）

実施しないこと：

- Incremental Parsing と Incremental Analysis。計測の結果、再解析が問題にならないため（16章）。
- Language Server。利用者は VS Code だけで、拡張機能が Worker を介して同じエンジンを使えている。ほかのエディターからの要望があれば、`packages/shfex` の API を使う薄い層として追加する。

未完了の条件：

- mksh、ksh、Fish への対応。未対応の方言として扱い、対象外とする動作は変わらない。
- Web Playground の公開。`npm run build` で `packages/playground/dist` に静的なファイルを出力する。公開先は決めていない。

検証結果（2026-12-25）：

- OSS のスクリプト 3,434 本（うち Bats 537 本）で、`bash -n` / `dash -n` との食い違い、整形と修正の失敗はなかった。
- 同じスクリプトでの追加ルールの検出は、SH016 が 185 件、SH017 が 6 件、SH018 が 1 件、SH020 が 2 件、ほかは 0 件。SH016 の大半は、dokku の `declare desc="..."` という、使われない説明用の変数だった。SH017 の 1 件（nvm の補完スクリプト）は、Zsh の変数を参照しているための誤検出。
- 同じ Playground のテストが、Chromium、Firefox、WebKit で、両方のバックエンドで通過した。
- 1,000 行の Lint の p95 は、変数の解析を加えて js で 2.51 ms から 3.99 ms、wasm で 1.90 ms から 2.76 ms になった（15章の目標は 30 ms 以内）。`source` を多用する git のリポジトリの 1,310 本では、合計が wasm で 0.25 秒から 3.5 秒に増えた。詳細は[ベンチマーク結果](benchmarks/results/2026-12-25-phase6.md)を参照。

### Phase 7: Native CLI

- [ ] MoonBit Native バックエンド対応
- [ ] ネイティブ CLI の実装
- [ ] JS / Wasm GC / Native の性能比較
- [ ] Windows / macOS / Linux 向けビルド
- [ ] x64 / ARM64 向けビルド
- [ ] GitHub Releases による配布
- [ ] Homebrew などのパッケージマネージャー対応

## 25. 技術的なリスク

| リスク | 対策 |
| --- | --- |
| Wasm GC 非対応環境 | JS フォールバック |
| JS String Builtins の互換性 | 実行環境での機能検出 |
| Wasm が想定より遅い | ベンチマークに基づく採用判断 |
| FFI のオーバーヘッド | 呼び出し回数とデータ変換を削減 |
| シェル文法の複雑さ | 対応する方言を 1 つずつ増やし、Parser が字句モードを制御 |
| 整形による意味の変化 | Golden Test と等価性検証 |
| CRLF の扱いによる引数・ファイル名・出力の変化 | 整形で LF に統一することと、CR をデータとして含める書き方を文書化し、`--diff` での確認を推奨。Lint の修正では `unsafe` とする |
| 不完全なコードの解析失敗 | Error Recovery |
| Extension Host のブロック | Worker への処理分離 |
| パッケージサイズの増大 | 成果物サイズの継続計測 |
| MoonBit の仕様変更 | CI と開発環境で同じバージョンに固定し、更新は専用の PR で全テストを通す |
| JS / WASM の挙動差 | Backend Parity Test |
| ランタイム固有の挙動 | クロスプラットフォームテスト |

## 26. 初期開発で実施しないこと

まず技術検証と基本機能の実装を優先し、以下は実施しない。

- 全シェル方言への対応
- ShellCheck の全ルール、shfmt の全機能の実装
- Native CLI の配布
- Language Server、Incremental Parsing の実装
- WebAssembly が高速であることを前提とした最適化

## 27. 成功基準

- MoonBit の単一コードベースから複数の成果物を生成できる。
- JS / Wasm GC の実行性能を定量的に比較でき、解析結果が一致する。
- CLI と VS Code 拡張機能で同じ解析エンジンを利用できる。
- Lint と Format が単一のツールで完結する。
- npm パッケージとして簡単に導入でき、VS Code では拡張機能のインストールだけで利用できる。
- 対象とする VS Code の各実行環境で動作する。
- コード解析にネットワーク接続を必要としない。
- 将来的な Native CLI への移行を妨げない。

## 28. 参考資料

### MoonBit

- <https://www.moonbitlang.com/>
- <https://docs.moonbitlang.com/>
- <https://docs.moonbitlang.com/en/stable/language/ffi.html>
- <https://docs.moonbitlang.com/en/stable/toolchain/moon/package.html>
- <https://www.moonbitlang.com/blog/js-string-builtins>
- <https://www.moonbitlang.com/blog/call-wasm-from-js>

### VS Code

- <https://code.visualstudio.com/api>
- <https://code.visualstudio.com/api/extension-guides/web-extensions>
- <https://code.visualstudio.com/api/advanced-topics/extension-host>
- <https://code.visualstudio.com/blogs/2024/05/08/wasm>
- <https://code.visualstudio.com/blogs/2024/06/07/wasm-part2>

### WebAssembly

- <https://webassembly.org/>
- <https://developer.mozilla.org/en-US/docs/WebAssembly>

### 参考となる既存ツール

- ShellCheck: <https://github.com/koalaman/shellcheck>
- ShellCheck Directive: <https://github.com/koalaman/shellcheck/wiki/Directive>
- shfmt: <https://github.com/mvdan/sh>
- Ruff: <https://github.com/astral-sh/ruff>
- Ruff の設定とファイル探索: <https://docs.astral.sh/ruff/configuration/>
- Ruff の抑制コメント: <https://docs.astral.sh/ruff/linter/>
- Biome: <https://github.com/biomejs/biome>
- Biome の設定: <https://biomejs.dev/guides/configure-biome/>
- Biome の抑制コメント: <https://biomejs.dev/analyzer/suppressions/>

### npm / Node.js

- <https://docs.npmjs.com/files/package.json/>
- <https://nodejs.org/api/packages.html>
- <https://nodejs.org/api/perf_hooks.html>
