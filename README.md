# shfex

MoonBit で開発中の、シェルスクリプト向け Linter / Formatter。設計と予定は [plan.md](plan.md) を参照。

Phase 3（Linter / Formatter）までを実装した。JS API では 15 のルールによる `lint`、`format`、`fix`、設定を解釈する `resolveConfig` が動く。CLI は `check` だけで、`format`、`--fix`、設定ファイルの読み込みは Phase 4 で追加する。

## 開発

MoonBit（moon 0.1.20261218 で確認）と Node.js（26.13.1 で確認）が必要。

```bash
npm ci
npm run build   # MoonBit を JS / Wasm GC にビルドし、TypeScript をコンパイル
npm run check   # フォーマットと型のチェック
npm test        # MoonBit と TypeScript のテスト（build の後に実行）
npm run test:fuzz -- --seconds 60 --seed 2   # Fuzz Test
npm run test:corpus   # OSS のスクリプトでの検証（初回はネットワーク接続が必要）
npm run test:proofs   # Lean 4 による証明の検査と、モデルと実装の比較（build の後に実行）
npm run bench   # ベンチマーク
```

| ディレクトリ | 内容 |
| --- | --- |
| `core/api` | npm パッケージに同梱するコアの FFI |
| `core/syntax` | ロスレス CST とソースの位置 |
| `core/dialect` | 方言の判定 |
| `core/lexer` | Parser が字句モードを指定する Lexer |
| `core/parser` | Parser |
| `core/ast` | CST を参照する型付きビュー |
| `core/diagnostic`、`core/lint` | 診断とルール |
| `core/suppression` | 抑制コメント |
| `core/fix` | 自動修正の選択と適用 |
| `core/format` | Formatter と等価性の判定 |
| `core/config` | 設定ファイルと `.editorconfig` の解釈 |
| `core/bench` | ベンチマークと Fuzz Test 用の FFI |
| `packages/shfex` | npm パッケージ |
| `benchmarks` | [ベンチマーク](benchmarks/README.md)と[結果](benchmarks/results/2026-12-24-phase3.md) |
| `tests/integration` | JS API、CLI、バックエンドの一致のテスト |
| `tests/compatibility` | `bash -n` / `dash -n` との比較、[意図した差](tests/compatibility/differences.mjs)、変換前後の実行結果の比較、OSS のスクリプトでの検証 |
| `tests/fuzz` | Fuzz Test |
| `proofs`、`tests/proofs` | [Lean 4 による証明](proofs/README.md)と、モデルと実装の比較 |

`bash -n` / `dash -n` との比較は、Bash 5 以降と dash の両方が PATH にある場合だけ実行する。`test:proofs` には [elan](https://github.com/leanprover/elan) が必要。

## npm への公開

`packages/shfex/package.json` の `version` を上げて `npm install --package-lock-only` を実行し、次を実行する。公開の前に、ビルド、チェック、テストが自動で走る。

```bash
npm login
npm publish -w shfex --dry-run   # 内容の確認
npm publish -w shfex
```

## ライセンス

[MIT](LICENSE)。配布物に含まれる MoonBit 標準ライブラリは Apache-2.0（[THIRD_PARTY_LICENSES](packages/shfex/THIRD_PARTY_LICENSES)）。
