// `bash -n`、`dash -n`、`zsh -n` と shfex の構文判定の比較。
import { spawn, spawnSync } from "node:child_process";
import { availableParallelism } from "node:os";
import { loadBench } from "../../benchmarks/backend.mjs";

/** @typedef {"bash" | "dash" | "zsh"} Shell */

/**
 * 方言の構文を判定するシェル。
 * @type {Record<Shell, { dialect: import("shfex").ResolvedDialect, options: string[], probe: string }>}
 */
export const SHELLS = {
  // `-n` では `shopt -s extglob` が実行されないため、最初から有効にする。文法の異なる古い Bash
  // （macOS の 3.2 など）は使わない。
  bash: { dialect: "bash", options: ["-O", "extglob", "-n"], probe: 'test "${BASH_VERSINFO[0]}" -ge 5' },
  dash: { dialect: "posix", options: ["-n"], probe: ":" },
  // 利用者の設定を読み込まない。
  zsh: { dialect: "zsh", options: ["-f", "-n"], probe: "[[ $ZSH_VERSION == 5.<9->* ]]" },
};

/**
 * 対応表にない方言は、比較の漏れに気づけるようにエラーとする。
 * @param {import("shfex").ResolvedDialect} dialect
 */
export function shellFor(dialect) {
  const shell = /** @type {Shell[]} */ (Object.keys(SHELLS)).find((shell) => SHELLS[shell].dialect === dialect);
  if (!shell) throw new Error(`no shell to compare with for ${dialect}`);
  return shell;
}

const core = await loadBench("js");

/** 比較できるシェル。 */
export const availableShells = /** @type {Shell[]} */ (Object.keys(SHELLS)).filter(
  (shell) => spawnSync(shell, ["-c", SHELLS[shell].probe]).status === 0,
);

/**
 * `-n` のため、入力は実行されない。
 * @param {Shell} shell
 * @param {string} source
 * @returns {Promise<{ valid: boolean, message: string }>}
 */
export function askShell(shell, source) {
  return new Promise((resolve, reject) => {
    const child = spawn(shell, SHELLS[shell].options, { stdio: ["pipe", "ignore", "pipe"] });
    let output = "";
    child.stderr.setEncoding("utf8").on("data", (text) => (output += text));
    child.on("error", reject);
    child.on("close", (status) => {
      const message = output.trim();
      // `zsh -n` は、`! a` のような正しい入力でも、終了コードが 1 になる。
      resolve({ valid: shell === "zsh" ? message === "" : status === 0, message });
    });
    // 構文エラーを見つけたシェルは、入力を最後まで読まずに終了する。
    child.stdin.on("error", () => {});
    // 標準入力の終わりでは、Zsh は `if [[ a ]] { b }` などの最後のトークンを読み違える。
    child.stdin.end(shell === "zsh" ? `${source}\n` : source);
  });
}

/**
 * @param {Shell} shell
 * @param {string} source
 */
export function askShfex(shell, source) {
  const { dialect } = SHELLS[shell];
  if (core.restore(source, dialect) !== source) throw new Error("the source was not restored");
  const verdict = core.verdict(source, dialect);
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
