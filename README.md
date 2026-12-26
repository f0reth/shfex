# shfex

MoonBit で開発中の、シェルスクリプト向け Linter / Formatter。設計と予定は [plan.md](plan.md) を参照。

Phase 6（変数とファイル間の解析、Bats、Web Playground）までと、Zsh への対応を実装した。ほかの方言の予定は [plan-dialects.md](plan-dialects.md) を参照。使い方は [CLI と JS API](packages/shfex/README.md)、[VS Code 拡張機能](packages/vscode/README.md)を参照。

## 開発

MoonBit（moon 0.1.20261218 で確認）と Node.js（26.13.1 で確認）が必要。

```bash
npm ci
npm run build   # MoonBit を JS / Wasm GC にビルドし、TypeScript をコンパイル
npm run check   # フォーマットと型のチェック
npm test        # MoonBit と TypeScript のテスト（build の後に実行）
npm run test:vscode   # 実際の VS Code でのテスト（build の後に実行。初回は VS Code をダウンロードする）
npm run test:playground   # ブラウザでの Playground のテスト（build の後に実行。初回は npx playwright install が必要）
npm run test:fuzz -- --seconds 60 --seed 2   # Fuzz Test
npm run test:corpus   # OSS のスクリプトでの検証（初回はネットワーク接続が必要）
npm run test:proofs   # Lean 4 による証明の検査と、モデルと実装の比較（build の後に実行）
npm run bench   # ベンチマーク
npm run bench:cli   # CLI の総実行時間
```

| ディレクトリ | 内容 |
| --- | --- |
| `core/api` | npm パッケージに同梱するコアの FFI |
| `core/syntax` | ロスレス CST とソースの位置 |
| `core/dialect` | 方言の判定 |
| `core/lexer` | Parser が字句モードを指定する Lexer |
| `core/parser` | Parser |
| `core/ast` | CST を参照する型付きビュー |
| `core/semantic` | 変数、スコープ、`source` の解析 |
| `core/diagnostic`、`core/lint` | 診断とルール |
| `core/suppression` | 抑制コメント |
| `core/fix` | 自動修正の選択と適用 |
| `core/format` | Formatter と等価性の判定 |
| `core/config` | 設定ファイルと `.editorconfig` の解釈 |
| `core/bench` | ベンチマークと Fuzz Test 用の FFI |
| `packages/shfex` | npm パッケージ。CLI は `src/cli.ts` と `src/cli/` |
| `packages/vscode` | VS Code 拡張機能 |
| `packages/playground` | Web Playground。`dist` を静的なサイトとして配信する |
| `benchmarks` | [ベンチマーク](benchmarks/README.md)と結果（[コア](benchmarks/results/2026-12-24-phase3.md)、[CLI](benchmarks/results/2026-12-24-phase4.md)、[VS Code](benchmarks/results/2026-12-25-phase5.md)、[Phase 6](benchmarks/results/2026-12-25-phase6.md)） |
| `tests/integration` | JS API、CLI、設定のスキーマ、配布物、バックエンドの一致のテスト |
| `tests/compatibility` | `bash -n` / `dash -n` との比較、[意図した差](tests/compatibility/differences.mjs)、変換前後の実行結果の比較、OSS のスクリプトでの検証 |
| `tests/vscode` | VS Code の Desktop と Web で動くテストと計測 |
| `tests/playground` | Playground をブラウザで動かすテスト |
| `tests/fuzz` | Fuzz Test |
| `proofs`、`tests/proofs` | [Lean 4 による証明](proofs/README.md)と、モデルと実装の比較 |

`bash -n` / `dash -n` との比較は、Bash 5 以降と dash の両方が PATH にある場合だけ実行する。`test:proofs` には [elan](https://github.com/leanprover/elan) が必要。

`test:vscode` は、Web 版では `-- chromium`、`-- firefox`、`-- webkit` を付けて実行する。`test:playground` にも同じ引数を渡せる（既定は Chromium）。初回は `npx playwright install` でブラウザをインストールする。

## npm への公開

`packages/shfex/package.json` の `version` を上げて `npm install --package-lock-only` を実行し、次を実行する。公開の前に、ビルド、チェック、テストが自動で走る。

```bash
npm login
npm publish -w shfex --dry-run   # 内容の確認
npm publish -w shfex
```

## VS Code Marketplace への公開

`packages/vscode/package.json` の `version` を上げて `npm install --package-lock-only` を実行し、main に push する。[CI](.github/workflows/ci.yml) は、`vscode-v<version>` のタグがなければ、すべてのテストの後に Marketplace への公開と GitHub Release の作成を行う。

公開には Trusted Publishing（OIDC）を使い、アクセストークンは保存しない。事前に Marketplace の発行者 `f0reth` の管理画面で、リポジトリ `f0reth/shfex`、ワークフロー `ci.yml`、環境 `release` のポリシーを登録する。

## ライセンス

[MIT](LICENSE)。配布物に含まれる MoonBit 標準ライブラリは Apache-2.0（[THIRD_PARTY_LICENSES](packages/shfex/THIRD_PARTY_LICENSES)）。
