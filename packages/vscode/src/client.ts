// Worker で動く Engine の呼び出し。
import { directory, spawn } from "#platform";
import type { Backend, Engine } from "shfex";
import * as vscode from "vscode";
import type { Method, Methods, WorkerHandle } from "./protocol.js";

/** 再起動や終了で、結果が不要になった要求。 */
export class StoppedError extends Error {
  override name = "StoppedError";
}

interface Pending {
  resolve(result: unknown): void;
  reject(error: Error): void;
}

class Connection {
  readonly #worker: WorkerHandle;
  readonly #pending = new Map<number, Pending>();
  #nextId = 0;
  #stopped?: Error;

  constructor(script: vscode.Uri, onFailure: (message: string) => void) {
    this.#worker = spawn(script);
    this.#worker.onMessage((response) => {
      const pending = this.#pending.get(response.id);
      this.#pending.delete(response.id);
      if ("error" in response) pending?.reject(new Error(response.error));
      else pending?.resolve(response.result);
    });
    this.#worker.onError((message) => {
      if (this.#stopped) return;
      this.stop(new Error(message));
      onFailure(message);
    });
  }

  call<M extends Method>(method: M, args: Parameters<Methods[M]>): Promise<ReturnType<Methods[M]>> {
    return new Promise((resolve, reject) => {
      if (this.#stopped) return reject(this.#stopped);
      const id = this.#nextId++;
      this.#pending.set(id, { resolve: resolve as Pending["resolve"], reject });
      this.#worker.post({ id, method, args });
    });
  }

  stop(reason: Error): void {
    this.#stopped = reason;
    this.#worker.terminate();
    for (const { reject } of this.#pending.values()) reject(reason);
    this.#pending.clear();
  }
}

export class EngineClient implements vscode.Disposable {
  /** 最初の呼び出しまで Worker を起動しない。 */
  #connection?: { connection: Connection; ready: Promise<Engine["backend"]> };

  constructor(
    private readonly extensionUri: vscode.Uri,
    private readonly log: vscode.LogOutputChannel,
  ) {}

  #start() {
    const base = vscode.Uri.joinPath(this.extensionUri, directory);
    const connection = new Connection(vscode.Uri.joinPath(base, "worker.js"), (message) => {
      this.log.error(message);
      // 次の呼び出しで起動し直す。
      if (this.#connection?.connection === connection) this.#connection = undefined;
    });
    const setup = async () => {
      const backend = vscode.workspace.getConfiguration("shfex").get<Backend>("backend", "auto");
      const wasm =
        backend === "wasm"
          ? new Uint8Array(await vscode.workspace.fs.readFile(vscode.Uri.joinPath(base, "../core.wasm")))
          : undefined;
      return connection.call("setup", [{ backend, wasm }]);
    };
    const ready = setup();
    ready.then(
      (backend) => this.log.info(`backend: ${backend}`),
      (error: Error) => {
        if (error instanceof StoppedError) return;
        this.log.error(error);
        void vscode.window.showErrorMessage(`shfex could not start: ${error.message}`);
      },
    );
    return (this.#connection = { connection, ready });
  }

  /** 実際に使っているバックエンド。 */
  backend(): Promise<Engine["backend"]> {
    return (this.#connection ?? this.#start()).ready;
  }

  async call<M extends Method>(method: M, ...args: Parameters<Methods[M]>): Promise<ReturnType<Methods[M]>> {
    const { connection, ready } = this.#connection ?? this.#start();
    await ready;
    return connection.call(method, args);
  }

  /** 次の呼び出しで、その時点の設定を使って起動し直す。 */
  dispose(): void {
    this.#connection?.connection.stop(new StoppedError());
    this.#connection = undefined;
  }
}
