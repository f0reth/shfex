// Worker のエントリーポイント。Engine を 1 つだけ持ち、要求を順に処理する。
import { connect } from "#platform";
import type { Engine } from "shfex";
import { toEngine } from "../../shfex/dist/engine.js";
import { loadCore } from "../../shfex/dist/loader.js";
import type { Request, Setup } from "./protocol.js";

const channel = connect();
let engine: Promise<Engine>;

/** `auto` は js を使う。根拠は benchmarks/results/2026-12-25-phase5.md。 */
async function load({ backend, wasm }: Setup): Promise<Engine> {
  return toEngine(await loadCore(backend, async () => wasm!));
}

async function run({ method, args }: Request): Promise<unknown> {
  if (method === "setup") {
    engine = load(args[0] as Setup);
    return (await engine).backend;
  }
  return ((await engine)[method] as (...args: unknown[]) => unknown)(...args);
}

channel.onMessage(async (request) => {
  const { id } = request;
  try {
    channel.post({ id, result: await run(request) });
  } catch (error) {
    channel.post({ id, error: (error as Error).message });
  }
});
