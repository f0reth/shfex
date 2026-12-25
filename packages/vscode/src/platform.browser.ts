// ブラウザの Extension Host（Web Worker）。
import type { Uri } from "vscode";
import type { Channel, Request, Response, WorkerHandle } from "./protocol.js";

export const directory = "dist/browser";

export function spawn(script: Uri): WorkerHandle {
  const worker = new Worker(script.toString(true));
  return {
    post: (message) => worker.postMessage(message),
    onMessage: (listener) =>
      worker.addEventListener("message", ({ data }: MessageEvent<Response>) => listener(data)),
    onError: (listener) =>
      worker.addEventListener("error", ({ message }) => listener(message || "the worker failed to start")),
    terminate: () => worker.terminate(),
  };
}

/** Worker の側。 */
export function connect(): Channel<Response, Request> {
  return {
    post: (message) => postMessage(message),
    onMessage: (listener) =>
      addEventListener("message", ({ data }: MessageEvent<Request>) => listener(data)),
  };
}
