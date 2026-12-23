// `bash -n` / `dash -n` と shfex の構文判定の比較。
import { spawn, spawnSync } from "node:child_process";
import { availableParallelism } from "node:os";
import { loadBench } from "../../benchmarks/backend.mjs";

/** @typedef {"bash" | "dash"} Shell */
/** @type {Shell[]} */
export const SHELLS = ["bash", "dash"];

const core = await loadBench("js");

/** 比較できるシェルがあるか。文法の異なる古い Bash（macOS の 3.2 など）は除く。 */
export function hasShells() {
  const probe = 'test "${BASH_VERSINFO[0]}" -ge 5';
  return (
    spawnSync("bash", ["-c", probe]).status === 0 && spawnSync("dash", ["-c", ":"]).status === 0
  );
}

/**
 * 終了コード 0 なら構文は正しい。`-n` のため、入力は実行されない。
 * @param {Shell} shell
 * @param {string} source
 * @returns {Promise<{ valid: boolean, message: string }>}
 */
export function askShell(shell, source) {
  return new Promise((resolve, reject) => {
    // `-n` では `shopt -s extglob` が実行されないため、最初から有効にする。
    const options = shell === "bash" ? ["-O", "extglob", "-n"] : ["-n"];
    const child = spawn(shell, options, { stdio: ["pipe", "ignore", "pipe"] });
    let message = "";
    child.stderr.setEncoding("utf8").on("data", (text) => (message += text));
    child.on("error", reject);
    child.on("close", (status) => resolve({ valid: status === 0, message: message.trim() }));
    // 構文エラーを見つけたシェルは、入力を最後まで読まずに終了する。
    child.stdin.on("error", () => {});
    child.stdin.end(source);
  });
}

/**
 * @param {Shell} shell
 * @param {string} source
 */
export function askShfex(shell, source) {
  const posix = shell === "dash";
  if (core.restore(source, posix) !== source) throw new Error("the source was not restored");
  const verdict = core.verdict(source, posix);
  return {
    valid: !verdict.startsWith("error "),
    /** Bash 固有構文を含む。 */
    extended: verdict.startsWith("extension "),
    message: verdict,
  };
}

/**
 * 同時に実行する数を制限して、全要素を処理する。
 * @template T, R
 * @param {T[]} items
 * @param {(item: T) => Promise<R>} run
 * @returns {Promise<R[]>}
 */
export async function mapConcurrently(items, run) {
  /** @type {R[]} */
  const results = [];
  let next = 0;
  const work = async () => {
    while (next < items.length) {
      const index = next++;
      results[index] = await run(/** @type {T} */ (items[index]));
    }
  };
  await Promise.all(Array.from({ length: Math.min(8, availableParallelism()) }, work));
  return results;
}
