# ベンチマーク

JS と Wasm GC のバックエンドを、同じ MoonBit ソースの release ビルドで比較する。

```bash
npm ci
npm run build
npm run --silent bench > benchmarks/results/<日付>-<名前>.md   # 約 2 分
```

CLI の総実行時間は `npm run --silent bench:cli` で計測する（約 1〜2 分）。CLI の既定のバックエンドはこの結果で決める。

変更前のビルドとの比較は `node benchmarks/compare.mjs <変更前の packages/shfex/dist のコピー>` で計測する（約 1 分）。同じビルド同士でも、js では 5% 程度の差が出る。先に同じビルド同士を比べ、誤差の大きさを確かめる。

VS Code での Warm Execution は `npm run test:vscode -- <desktop|chromium> bench` で計測する（約 1 分）。

他の処理と並行して実行しない。

## 計測方法

- 条件ごとに独立した Node.js プロセスで直列に実行し、バックエンドの順序をラウンドごとに入れ替える。
- 自動フォールバックは使わない。両バックエンドの出力のハッシュが異なれば失敗する。
- 表の値はラウンドごとの値の中央値。

| 項目 | 内容 |
| --- | --- |
| Cold Start | プロセスの起動から、10 文字程度の `lint` を終えて終了するまで。20 ラウンド |
| Initialization | 同じプロセスでの、パッケージの読み込みと `createEngine` の時間 |
| p50 / p95 / p99 | ウォームアップ 200 ms の後、350 ms 以上かつ 30 サンプル以上を計測。3 ラウンド。p99 は 1,000 サンプル以上の場合だけ示す |
| Peak RSS | プロセス全体の最大常駐メモリ |

短い処理はタイマーの分解能を避けるため、1 サンプルが0.1 ms 以上になるまで繰り返した平均を使う。そのため p95 と p99 は、1 回ごとの実行時間のばらつきより小さく出る。

## 処理

| 名前 | 内容 |
| --- | --- |
| parse | 構文解析だけ。FFI の戻り値は構文エラーの数 |
| engine.lint | 公開 API の呼び出し。構文解析、ルール、JSON のコストを含む |
| engine.format | 公開 API の呼び出し。既定の設定での整形と、出力を再解析する等価性の判定を含む。インデントを変えた入力を使う |
| engine.fix | 公開 API の呼び出し。unsafe な修正も適用し、収束するまでの再解析を含む |
| baseline | 入力をそのまま返す JS の関数。計測ループ自体のコストを示す |
| identity | FFI の往復だけ。baseline との差が FFI のコストにあたる |
| scan | コードユニットの逐次読み取り |
| build | 1 文字ずつの文字列の構築 |
| stringify | JSON 文字列へのシリアライズ |

入力は `fixtures/` の自作スクリプトの行を繰り返して作る。
