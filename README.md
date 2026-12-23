# shfex

MoonBit で開発中の、シェルスクリプト向け Linter / Formatter。設計と予定は [plan.md](plan.md) を参照。

現在は Phase 1（技術検証）の段階で、`lint`、`format`、`fix`、`resolveConfig` は FFI を検証するためのプレースホルダー。解析、整形、設定の解釈はまだ行わない。

## 開発

MoonBit（moon 0.1.20261218 で確認）と Node.js（26.13.1 で確認）が必要。

```bash
npm ci
npm run build   # MoonBit を JS / Wasm GC にビルドし、TypeScript をコンパイル
npm run check   # フォーマットと型のチェック
npm test        # MoonBit と TypeScript のテスト（build の後に実行）
npm run bench   # ベンチマーク
```

| ディレクトリ | 内容 |
| --- | --- |
| `core/api` | npm パッケージに同梱するコアの FFI |
| `core/lexer` | 小規模 Lexer |
| `core/bench` | ベンチマーク用の FFI |
| `packages/shfex` | npm パッケージ |
| `benchmarks` | [ベンチマーク](benchmarks/README.md)と[結果](benchmarks/results/2026-12-23-phase1.md) |
| `tests/integration` | JS API とバックエンドの一致のテスト |
