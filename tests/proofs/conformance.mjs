// 証明の対象である Lean のモデル（proofs）と、MoonBit の実装の出力が一致することを確認する。
//
//   node tests/proofs/conformance.mjs [--count 20000] [--seed 1]
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";
import { loadBench } from "../../benchmarks/backend.mjs";
import { createEngine } from "../../packages/shfex/dist/node.js";
import { cases } from "../compatibility/cases.mjs";

const { values } = parseArgs({
  options: {
    count: { type: "string", default: "20000" },
    seed: { type: "string", default: "1" },
  },
});

// Lexer が区別するすべての文字と、その範囲の両端とその外側。
const ALPHABET = [
  ..." \t\r\n'\"\\$`<>;&|(){}[]#?*+@!-=:%/^,_~.",
  ..."09azAZé\0\x01\x1f\x7f",
  "\ud7ff", "\ud800", "\udbff", "\udc00", "\udfff", "\ue000", "\uffff",
];

/** 入力ごとの、文字列、要求の種類、モデルの出力と比べる実際の出力。 */
function* requests() {
  const sources = ["", ...ALPHABET];
  for (const a of ALPHABET) for (const b of ALPHABET) sources.push(a + b);
  sources.push(...cases.filter((source) => source.length <= 200));
  let state = Number(values.seed);
  const next = (/** @type {number} */ limit) => {
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return Math.floor((state / 2 ** 32) * limit);
  };
  for (let i = 0; i < Number(values.count); i++) {
    // 文字を絞ると、複数の文字からなる字句が現れやすい。
    const letters = Array.from({ length: 1 + next(8) }, () => ALPHABET[next(ALPHABET.length)]);
    sources.push(Array.from({ length: 3 + next(12) }, () => letters[next(letters.length)]).join(""));
  }
  for (const source of sources) {
    for (const kind of ["bash", "posix", "positions", "json"]) yield { source, kind };
  }
}

/** エラーメッセージに埋め込まれた値から、`write_json_string` の出力を取り出す。 */
function encodeJson(/** @type {import("shfex").Engine} */ engine, /** @type {string} */ source) {
  try {
    engine.lint("", { dialect: /** @type {any} */ (source) });
  } catch (error) {
    const { message } = /** @type {TypeError} */ (error);
    return message.slice('dialect must be "auto", "posix" or "bash": '.length);
  }
  throw new Error("the dialect must be rejected");
}

const units = (/** @type {string} */ text) =>
  Array.from({ length: text.length }, (_, i) => text.charCodeAt(i)).join(" ");

const all = [...requests()];
const model = spawnSync(
  fileURLToPath(new URL("../../proofs/.lake/build/bin/model", import.meta.url)),
  { input: all.map(({ source, kind }) => `${kind} ${units(source)}\n`).join(""), maxBuffer: 2 ** 30 },
);
if (model.error) throw model.error;
const expected = model.stdout.toString().split("\n");
if (model.status !== 0 || expected.length !== all.length + 1) {
  throw new Error(`the model failed: ${model.stderr}`);
}

for (const backend of /** @type {const} */ (["js", "wasm"])) {
  const bench = await loadBench(backend);
  const engine = await createEngine({ backend });
  all.forEach(({ source, kind }, i) => {
    const actual =
      kind === "positions" ? bench.positions(source)
      : kind === "json" ? units(encodeJson(engine, source))
      : bench.tokens(source, kind === "posix");
    if (actual !== expected[i]) {
      throw new Error(
        `${backend} disagrees with the model on ${kind} ${JSON.stringify(source)}:\n${actual}\n${expected[i]}`,
      );
    }
  });
}
console.log(`${all.length} requests agree`);
