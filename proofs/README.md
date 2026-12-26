# 証明

コアの処理を Lean 4 のモデルに書き写し、その性質を証明する。Lean は MoonBit のコードを直接検査できないため、モデルを変えずに実装だけを変えても証明は通る。実装を変えたらモデルも更新する。

| モデル | 対象 | 証明した性質 | 実装との比較 |
| --- | --- | --- | --- |
| `Lexer`、`LexerProofs` | `core/lexer` | どの字句モードでもトークンは空にならず範囲を越えない。モードをどう切り替えても停止し、トークンをつなぐと元に戻る。変数名、`'...'`、コメント、エスケープの範囲が仕様どおりになる | あり |
| `LineIndex` | `core/syntax/line_index.mbt` | 行は前にある LF の数、桁は行の先頭からの距離になる | あり |
| `Json` | `core/config/json_text.mbt` の `write_json_string` | 出力を JSON の文字列として読むと元に戻る | あり |
| `Backtick` | `core/parser/word.mbt` の `backtick`、`unescaped_backtick` | エスケープを外した文字列と位置の対応表が 1 文字ずつ対応し、対応表は閉じる位置で終わる | なし |
| `Fix`、`Search` | `core/fix` | 選んだ編集は位置の順に並び、互いに競合しない。1 つの候補の編集はすべて選ぶか、競合するので選ばないかのどちらかになる。まとめて適用した結果は、後ろから 1 つずつ適用した結果に等しい。成功すれば構文エラーも適用できる候補も残らない | あり |
| `Suppression`、`Scan` | `core/suppression` の範囲と文字列の処理、`core/format/printer.mbt` の `is_in_raw_region` | まとめた範囲は昇順で離れていて、元と同じ位置を覆う。診断を抑制する条件と、不要なコメントの判定が仕様どおりになる。コメントの削除は前後の空白と改行のほかを消さない | なし |
| `Crlf` | `core/format/format.mbt` の `convert_to_lf`、SH014 の修正 | 取り除くのは LF の直前に連続する CR だけで、ほかの CR は LF になる。変換後に CR は残らず、もう一度変換しても変わらない。診断の位置は元の位置に戻る | SH014 だけあり |
| `Heredoc` | `core/format/printer.mbt` の `is_heredoc_pending` | 二分探索の結果は、本文がまだ現れていない heredoc があることと同じ | なし |
| `Equivalence` | `core/format/equivalence.mbt` の `Signature::visit` | `events` が等しければ、空白、改行、`;`、コメント、heredoc の本文を除いた構文木は完全に一致する | なし |
| `Glob` | `core/config/glob.mbt` | 必ず停止し、照合の結果は規則 `Matches` と一致する。`*` は `/` を越えない | あり |
| `Path` | `core/config/path.mbt` | 相対パスの解決は、要素を順にたどった結果と一致し、`.` と `..` を残さない | あり |
| `Jsonc` | `core/config/jsonc.mbt` の `strip_comments` | 文字列の外にあるコメントと末尾のカンマだけを空白にする。長さと LF の位置は変わらない | あり |
| `Config` | `core/config` の優先順位と `extends` | 値は優先する順で最初に見つかったものになる。循環する `extends` でも停止し、成功すれば循環はない | なし |
| `Dialect` | `core/dialect` | 必ず停止し、方言は `shell=` か `#!` の行の名前だけから決まる。報告する範囲はソースを越えない | あり |
| `Rules` | `core/lint` の修正の編集、`limit`、`following`、`start_of_continuations` | 複数の編集からなる修正は競合せず、意図した文字列になる。構文エラーがあれば、それより前の診断だけを報告する | なし |
| `Tree` | `core/parser/parser.mbt` の CST 構築 | スタックの操作をどの順序で呼んでも、CST はソースを隙間も重複もなく覆い、復元できる。巻き戻しは元の状態を復元する | なし（`tests/fuzz` が復元を確認する） |

## 証明していないこと

- 文法規則が Bash や POSIX sh と一致すること、エラーの位置と内容、Parser の停止性。
- `Tree` の前提。Parser が渡すトークンの終わりが後戻りせず範囲を越えないこと（Lexer のトークンについては `next_bounds` が示す）と、`list(0)` と内側の Parser が範囲の終端まで読むこと。
- 各ルールが何を報告するかと、修正がシェルでの意味を保つこと。`cd` の失敗の扱いや errexit の追跡（SH005）も含む。
- Printer の空白と改行の選択。誤りは `verify` が内部エラーにする。`verify` の比較が見逃さない範囲だけを `Equivalence` で証明している。
- 抑制コメントの解析と適用範囲の決定（`Analyzer`）、設定の項目の検証、API の JSON 変換。
- `Rules` の前提。各ルールが渡す範囲が空でなく、ソースを越えないこと。
- heredoc の終端の探索、TypeScript の層。
- 整数のオーバーフロー。モデルの位置は上限のない自然数で、実装は `Int32`。
