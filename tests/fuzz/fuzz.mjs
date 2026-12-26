// 不完全な入力で、異常終了、極端に遅い処理、メモリの上限超過、復元できない CST、整形と修正の
// 失敗がないことを確認する。
//
//   node tests/fuzz/fuzz.mjs [--seconds 20] [--seed 1]
//
// 入力はシードと番号だけで決まる。失敗した入力は縮小し、パーサーの回帰テストに加える。
import { execFileSync, fork } from "node:child_process";
import { performance } from "node:perf_hooks";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { fixtures } from "../../benchmarks/fixtures.mjs";
import { loadBench } from "../../benchmarks/backend.mjs";
import { createEngine } from "../../packages/shfex/dist/node.js";
import { cases, zshCases } from "../compatibility/cases.mjs";

const HEAP_LIMIT_MIB = 256;
/** 1 回の呼び出しの上限。GC などの一時的な遅れと区別するため、超えた入力は計測し直す。 */
const CALL_LIMIT_MS = 1_000;
/** 応答がないときに停止するまでの時間。 */
const HANG_LIMIT_MS = 20_000;

const TOKENS = [
  "always", "foreach", "end", "repeat", "$a[", "<1-2>", "=(", "&!", ";|", ">!", "${(f)", "${${",
  "if", "then", "elif", "else", "fi", "while", "until", "for", "in", "do", "done", "case", "esac",
  "function", "select", "coproc", "time", "!", "{", "}", "[[", "]]", "((", "))", "(", ")", "$((",
  "$(", "${", "$[", "`", "\\`", "\"", "'", "$'", "$\"", "\\", "\\\n", "\n", "\r\n", "\r", " ", "\t",
  ";", ";;", ";&", ";;&", "&", "&&", "|", "||", "|&", "<", ">", "<<A\n", "<<-A\n", "<<$'A'\n", "A\n", "for ((", "<<<",
  "<(", ">(", "&>", "2>&1", "cd a", "# shfex-ignore format\n", "# shfex-ignore SH001\n", "read a", "rm -r $a/", "@test ", ". ./x\n", "local a", "read b", "eval ", "${!a}", "exit\n", "@(", "!(", "a", "a=", "a=(", "a[", "]=", "+=", "$a", "$?", "#", "~",
  "=~", "==", "-f", "*", "/", ":-", "%%", "é", "😀", "\ud83d", "\0",
];

/** @param {number} seed */
function random(seed) {
  let state = seed >>> 0;
  /** 0 以上 `limit` 未満の整数。 @param {number} limit */
  return (limit) => {
    // mulberry32
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) % limit;
  };
}

const corpus = [...cases, ...cases, ...zshCases, fixtures["100 lines"](), fixtures["10 lines"]()];

/**
 * @param {number} seed
 * @param {number} index
 */
function generate(seed, index) {
  const next = random(Math.imul(seed, 0x9e3779b1) ^ index);
  /** @template T @param {T[]} items */
  const pick = (items) => /** @type {T} */ (items[next(items.length)]);
  const tokens = (/** @type {number} */ count) =>
    Array.from({ length: count }, () => pick(TOKENS)).join("");
  switch (next(10)) {
    case 0: // 同じトークン列の繰り返し。入れ子の深さと、長さに対する処理時間を調べる。
      return tokens(1 + next(4)).repeat(1 + next(5_000)) + tokens(next(4));
    case 1:
    case 2:
      return tokens(1 + next(200));
    default: {
      let source = pick(corpus);
      for (let edits = 1 + next(6); edits > 0; edits--) {
        const start = next(source.length + 1);
        const end = Math.min(source.length, start + next(next(4) === 0 ? 200 : 4));
        const inserted = pick([
          () => "",
          () => tokens(1 + next(3)),
          () => pick(corpus),
          () => source.slice(start, end).repeat(2),
        ])();
        source = source.slice(0, start) + inserted + source.slice(end);
        if (next(6) === 0) source = source.slice(0, next(source.length + 1));
      }
      return source;
    }
  }
}

/** @param {number} seed @param {number} seconds */
async function work(seed, seconds) {
  const js = await loadBench("js");
  const wasm = await loadBench("wasm");
  const engine = await createEngine({ backend: "js" });
  const end = performance.now() + seconds * 1_000;
  let index = 0;
  for (; performance.now() < end; index++) {
    const source = generate(seed, index);
    process.send?.(index);
    /** 最も遅い呼び出しの時間を返す。 */
    const check = () => {
      let slowest = 0;
      const timed = (/** @type {() => unknown} */ call) => {
        const start = performance.now();
        const result = call();
        slowest = Math.max(slowest, performance.now() - start);
        return result;
      };
      for (const dialect of /** @type {const} */ (["bash", "posix", "bats", "zsh"])) {
        const options = { dialect, filename: "a", sources: { x: source } };
        const result = /** @type {import("shfex").LintResult} */ (timed(() => engine.lint(source, options)));
        if (dialect !== "bats") {
          const verdict = String(timed(() => js.verdict(source, dialect)));
          if (timed(() => js.restore(source, dialect)) !== source) {
            throw new Error("the source was not restored");
          }
          if (timed(() => wasm.verdict(source, dialect)) !== verdict) {
            throw new Error("backends disagree");
          }
          if (result.syntaxValid === verdict.startsWith("error ")) {
            throw new Error("lint disagrees with the parser");
          }
        }
        for (const lineEnding of /** @type {const} */ (["preserve", "lf"])) {
          // 整形で意味が変わると、内部エラーの例外になる。
          const options = { dialect, lineEnding };
          const first = /** @type {import("shfex").FormatResult} */ (
            timed(() => engine.format(source, options))
          );
          if (!first.ok) continue;
          const second = engine.format(first.output, options);
          if (!second.ok || second.output !== first.output || second.changed) {
            throw new Error(`formatting is not idempotent with ${lineEnding}`);
          }
        }
        for (const unsafeFixes of [false, true]) {
          timed(() => engine.fix(source, { dialect, unsafeFixes }));
        }
      }
      return slowest;
    };
    if (check() > CALL_LIMIT_MS && Math.min(check(), check()) > CALL_LIMIT_MS) {
      throw new Error(`a call took more than ${CALL_LIMIT_MS} ms`);
    }
  }
  console.log(`seed ${seed}: ${index} inputs`);
}

const { values } = parseArgs({
  options: {
    seconds: { type: "string", default: "20" },
    seed: { type: "string", default: "1" },
    print: { type: "string" },
  },
});
const seed = Number(values.seed);

if (values.print !== undefined) {
  process.stdout.write(JSON.stringify(generate(seed, Number(values.print))));
} else if (process.send) {
  await work(seed, Number(values.seconds));
  process.disconnect();
} else {
  // 上限を超えても親は動き続け、原因の入力を報告する。
  const script = fileURLToPath(import.meta.url);
  let index = 0;
  let timer = setTimeout(() => {}, 0);
  const child = fork(script, process.argv.slice(2), {
    execArgv: [`--max-old-space-size=${HEAP_LIMIT_MIB}`],
  });
  const watch = () => {
    clearTimeout(timer);
    timer = setTimeout(() => child.kill("SIGKILL"), HANG_LIMIT_MS);
  };
  watch();
  child.on("message", (message) => {
    index = Number(message);
    watch();
  });
  child.on("close", (status, signal) => {
    clearTimeout(timer);
    if (status === 0) return;
    const input = execFileSync(process.execPath, [script, "--seed", String(seed), "--print", String(index)], {
      encoding: "utf8",
      maxBuffer: 1 << 26,
    });
    console.error(`input ${index} of seed ${seed} failed (${signal ?? status}):\n${input.slice(0, 2_000)}`);
    process.exitCode = 1;
  });
}
