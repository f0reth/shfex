// 拡張機能と Worker の間のメッセージ。
import type { Backend, Engine } from "shfex";

/** 最初に 1 回だけ送る。`wasm` は core.wasm の内容で、`backend` が "wasm" の場合だけ必要になる。 */
export interface Setup { backend: Backend; wasm?: Uint8Array<ArrayBuffer> }

/** Worker で実行する処理。`setup` は実際に使うバックエンドを返す。 */
export interface Methods extends Pick<Engine, "lint" | "format" | "fix" | "resolveConfig"> {
  setup(options: Setup): Engine["backend"];
}
export type Method = keyof Methods;

export interface Request { id: number; method: Method; args: unknown[] }
export type Response = { id: number; result: unknown } | { id: number; error: string };

/** Worker とのメッセージの送受信。Node.js とブラウザの違いを隠す。 */
export interface Channel<Sent, Received> {
  post(message: Sent): void;
  onMessage(listener: (message: Received) => void): void;
}
export interface WorkerHandle extends Channel<Request, Response> {
  /** Worker 自体の異常終了。 */
  onError(listener: (message: string) => void): void;
  terminate(): void;
}
