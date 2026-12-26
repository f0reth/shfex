# 整形スタイルの一本化 計画書

状態: 計画のみ。未着手。完了したら、決定事項を [plan.md](plan.md) に反映し、このファイルを削除する。

## 1. 目的

gofmt のように、整形のスタイルを 1 つだけにする。同じスクリプトは、誰がどの環境で整形しても同じ結果になる。

スタイルを変える設定、CLI オプション、API のオプションをすべて削除し、追加もしない。v1.0 より前のため、後方互換と移行処理は設けない。

## 2. 現状

スタイルを変える設定は 3 つあり、指定の経路は 5 つある。

| 設定 | 値 | 既定値 |
| --- | --- | --- |
| `indentStyle` | `tab`、`space` | `tab` |
| `indentWidth` | 正の整数 | `2` |
| `lineEnding` | `preserve`、`lf` | `preserve` |

経路: CLI の `--line-ending`、`shfex.json` の `format` と `overrides[].format`、`.editorconfig`、VS Code の `insertSpaces` / `tabSize`、JS API の `FormatOptions`。

## 3. 決定事項

| 項目 | 統一後 | 理由 |
| --- | --- | --- |
| インデント | 常にタブ | 現在の既定値で、gofmt と同じ。表示幅は各自がエディターで変えられる |
| 改行コード | 常に LF | CRLF のスクリプトは、多くの環境で正しく動作しない |
| そのほか | 変更しない | plan.md 19章のスタイルには、もともと選択肢がない |

### タブの表示幅

整形結果に入るのはタブだけなので、幅の設定は整形に必要ない。VS Code での表示幅は、利用者の `editor.tabSize` に従う。拡張機能は `tabSize` の既定値を変えず、整形結果も `tabSize` によって変わらない。

### 改行コード

整形では、方言の自動判定と構文解析の前に、入力全体の改行コードを LF に統一する。引用文字列、heredoc の本文と終端、行継続にも同じ規則を適用する。

| 入力（エスケープ表記） | 正規化後 |
| --- | --- |
| LF `\n` | `\n` |
| CRLF `\r\n` | `\n` |
| LF の直前に連続する CR `\r\r\n` など | `\n` |
| 単独の CR `\r` | `\n` |

LF の直前にある CR はすべて取り除き、それ以外の CR は 1 文字ずつ LF に置き換える。例えば `a\r\rb` は `a\n\nb` になる。

- 正規化後の入力を解析し、構文エラーがあれば原文を変更せず `ok: false` を返す。診断位置は原文を基準とする。
- 抑制範囲と等価性は正規化後の入力を基準に判定する。`# shfex-ignore format` の範囲は、正規化後の内容をそのまま出力する。
- `# shfex-ignore-file format` が適用される場合は原文を返す。除外したファイルも改行コードを変えない。
- `changed` は原文と最終出力を比較して決める。改行コードだけの変更も含める。

SH014（CRLF 改行）は残す。整形せずに Lint だけを使う場合にも、問題を知らせるため。修正の動作も変えない。

### CR をデータとして含める場合

ファイル中の見えない CR に頼らず、`\r` と明示して書いてもらう。整形しても変わらず、読む人にも意図が伝わる。次の書き方は POSIX sh でも使え、Bash と dash で出力を確認した。

```sh
# 1 行ずつ出力する
printf 'HTTP/1.1 200 OK\r\n'

# 変数に入れて使う
cr=$(printf '\r')
printf '%s\n' "text$cr"

# heredoc の各行の末尾に付ける
awk '{ printf "%s\r\n", $0 }' <<EOF
first
second
EOF
```

この説明は、利用者向けに `docs/rules/SH014.md` の「CR をデータとして含める場合」にあたる節に載せる。`packages/shfex/README.md` と `packages/vscode/README.md` では、改行コードが常に LF になることの説明から、そこへリンクする。

### VS Code の既定値

拡張機能の `configurationDefaults` で、`[shellscript]` に次を設定する。利用者がシェルスクリプト用に指定した設定は、これより優先される。

| 設定 | 値 | 目的 |
| --- | --- | --- |
| `editor.insertSpaces` | `false` | 入力時のインデントもタブにする |
| `files.eol` | `"\n"` | Windows でも、新しいファイルを LF で作る |

- 既存のファイルのインデントは、`editor.detectIndentation` による判定に従う。整形後はタブと判定される。
- `files.eol` は新しいファイルにだけ効く。既存の CRLF のファイルは、整形か SH014 の修正で LF になる。
- 保存時の整形は有効にしない。

### 残す設定

次はスタイルではないため残す。

- `format.exclude` と `files.exclude`: 整形の対象
- `# shfex-ignore format` などのコメント: 整形の抑制
- `dialect`: 構文の解釈

`overrides[].format` は中身がなくなるため、項目ごと削除する。

### `.editorconfig`

読み取る項目がすべてなくなるため、対応自体を削除する。

## 4. 利用者への影響

- スペースでインデントしているスクリプトは、最初の整形でほぼ全行に差分が出る。
- CRLF と単独の CR は LF になる。単独の CR はコマンドの区切りにもなりうる。引用文字列や heredoc のデータを含め、正規化によって実行結果が変わる場合がある。
- Git の `core.autocrlf=true` でチェックアウトした Windows の作業ツリーでは、ファイルが CRLF になるため、`format --check` が失敗する。`.gitattributes` に `*.sh text eol=lf` を書く方法を README で案内する。
- 削除した設定が `shfex.json` に残っていると、`unknown key` のエラーになる（既存の動作）。無視はしない。
- `--line-ending` は不明なオプションとしてエラーになる。
- `.editorconfig` の内容は、整形結果に影響しなくなる。

## 5. 変更箇所

### コア

| 場所 | 変更 |
| --- | --- |
| `core/format/format.mbt` | `Options` をなくし、整形オプションは方言だけにする。`convert_to_lf` は解析前の文字列に対して 3 章の規則を適用し、診断位置を原文に戻すために削除した CR の位置を記録する。再解析と `ConversionError` は不要になる |
| `core/format/printer.mbt`、`nodes.mbt` | インデントをタブ、改行を LF に固定する。`new_line_ending`、`is_after_cr`、`has_crlf_continuation`、CRLF の直前の空白と `;` の保持、末尾の改行の CRLF の判定を削除する |
| `core/config/editorconfig.mbt` | ファイルごと削除。`glob.mbt` の `parse_integer` は glob でも使うため残す |
| `core/config/values.mbt` | `Values` の 3 項目、`with_format`、`positive_integer` を削除 |
| `core/config/config.mbt` | `editor_config_paths`、`editor_defaults`、`Resolved` の 3 項目、`load_editor_configs`、`overrides[].format` を削除。`format` で認める項目は `exclude` だけにする |
| `core/api/api.mbt` | `format` だけが正規化後の入力を `analyze` に渡す。診断は原文のオフセットに戻してから原文の行・列に変換する。ファイル全体の抑制時は原文を返す。`format` のスタイルの解釈と、`resolveConfig` の入出力の該当項目を削除 |

### パッケージ

| 場所 | 変更 |
| --- | --- |
| `packages/shfex/src/types.ts` | `LineEnding`、`FormatOptions` の 3 項目、`ConfigValues.format`、`ResolvedConfig` の `format`、`editorConfigPaths`、`editorDefaults` を削除 |
| `packages/shfex/schema.json` | 3 項目の定義と `overrides[].format` を削除 |
| `packages/shfex/src/cli.ts`、`src/cli/config.ts` | `--line-ending` と `.editorconfig` の探索を削除 |
| `packages/vscode/src/formatter.ts`、`settings.ts`、`extension.ts` | エディターのインデントの受け渡しと、`.editorconfig` の読み込みと監視を削除 |
| `packages/vscode/src/edits.ts` | Lint の修正では CRLF が残りうるため、CRLF の扱いは残す |
| `packages/vscode/package.json` | `configurationDefaults` を追加 |
| `packages/playground` | インデントの選択欄を削除 |

### 証明

- `proofs/Shfex/Config.lean`: EditorConfig の節と `editor_precedence` を削除し、`resolve_precedence` を「CLI、後に書かれた `overrides`、設定ファイル、既定値」の順に直す。
- `proofs/Shfex/Crlf.lean`: `convert_to_lf` のモデルを 3 章の規則に合わせ、正規化後に CR が残らず、再度正規化しても変わらないことを証明する。SH014 の修正の証明は、今の定義のまま残す。
- `proofs/README.md`: 記述を合わせる。

### ドキュメント

- `README.md`、`packages/shfex/README.md`、`packages/vscode/README.md`: 設定例、オプション、`.editorconfig`、改行コードの混在の記述を削除する。スタイルはタブと LF の 1 つで、変更できないことを書く。
- `docs/rules/SH014.md`: 整形でも直ることと、CR をデータとして含める場合の書き方（3章）を書く。
- `plan.md`: 1章「他のツールとの関係」の近くにスタイルを 1 つにする方針を加え、8章の型、9章の CLI、11章の改行コード、19章のスタイルと改行コード、20章の設定と優先順位、テスト項目を直す。完了した Phase の記録は、当時の記録として残す。

## 6. テスト

- 削除: `preserve`、EditorConfig、インデントの設定、設定の優先順位のうち該当する部分。
- 変更:
  - Fuzz Test と `corpus.mjs` は改行設定のループを削除し、冪等性の確認を残す。CRLF の入力は減らさない。
  - `execution.test.ts` は、改行を正規化した入力と整形結果を実行して比較する。
  - 抑制範囲の CRLF が残ることを期待するテストは、LF になることの確認に変える。
  - `--stdin-filename` による設定の選択と `overrides` のテストは、インデントの代わりに `format.exclude` や `dialect` で確認する。設定の選択自体の検証は減らさない。
- 追加:
  - `docs/rules/SH014.md` に載せる CR の書き方が、整形しても変わらず、診断も報告されない。
  - 削除した設定が、`shfex.json` でエラーになる。
  - `insertSpaces` と `tabSize` を変えても、`.editorconfig` があっても、整形結果が変わらない。
  - 3 章の各入力とその混在、末尾の CR、`{ a\nb\r; }`、引用文字列、heredoc、行継続、部分抑制を含む入力で、整形結果に CR が残らず、再整形しても変わらない。
  - CR 区切りの shebang と複合コマンドが正規化後に正しく解析される。正規化後に構文エラーがある場合は、原文が保持され、診断位置が原文と一致する。
  - ファイル全体の抑制と除外では、単独の CR も CRLF も変わらない。
  - VS Code で、CRLF の文書が整形後に LF になる。
  - VS Code で、新しいシェルスクリプトの入力時のインデントがタブになり、改行コードが LF になる。`files.eol` の言語ごとの既定値が、無題の文書と新規ファイルに効くかは、ここで確認する。

## 7. 手順

各段階の終わりに、ビルド、型チェック、テストが通る状態にする。

1. 作業中のルール説明ページの変更を、先に別のコミットにする。
2. 変更前の Formatter で、OSS のスクリプトの整形結果を保存する。8章の比較に使う。
3. コア、API、型、スキーマ、CLI、拡張機能、Playground から設定を削除し、テストを直す。API の両側を同時に変える必要があるため、まとめて行う。
4. 証明を直す。
5. ドキュメントを直し、この計画書を削除する。

最後に `npm run build`、`npm run check`、`npm test` に加え、`test:vscode`（Desktop と Web）、`test:playground`、`test:fuzz`、`test:corpus`、`test:proofs` を実行する。

## 8. 完了条件

- 整形対象となる同じ入力・同じ方言の整形結果が、設定、CLI オプション、エディターの設定によって変わらない。
- ファイル全体の抑制と除外を除き、整形に成功した出力に CR が含まれず、再整形しても変わらない。
- `indentStyle`、`indentWidth`、`lineEnding`、`editorconfig` への参照が、過去の記録と、エラーや影響がないことを確認するテストを除いて残っていない。
- CLI と VS Code に同じ入力を渡したときの整形結果が一致する。
- OSS のスクリプトを変更前の `lf` の結果と比較する。差分がある場合は、単独の CR、LF 直前の連続する CR、抑制範囲の改行の正規化と、それに伴う解析結果の変化で説明できることを確認する。
