// Desktop とリモートの Extension Host（Node.js）。
import { parentPort, Worker } from "node:worker_threads";
import type { Uri } from "vscode";
import type { Channel, Request, Response, WorkerHandle } from "./protocol.js";

export const directory = "dist/node";

export function spawn(script: Uri): WorkerHandle {
  const worker = new Worker(script.fsPath);
  return {
    post: (message) => worker.postMessage(message),
    onMessage: (listener) => void worker.on("message", listener),
    onError(listener) {
      worker.on("error", (error) => listener(String(error)));
      worker.on("exit", (code) => listener(`the worker exited with code ${code}`));
    },
    terminate: () => void worker.terminate(),
  };
}

/** Worker の側。 */
export function connect(): Channel<Response, Request> {
  return {
    post: (message) => parentPort!.postMessage(message),
    onMessage: (listener) => void parentPort!.on("message", listener),
  };
}
