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

let state = Number(values.seed);
const next = (/** @type {number} */ limit) => {
  state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
  return Math.floor((state / 2 ** 32) * limit);
};

/** `items` から選んだ、最大 `limit` 個をつないだ文字列。 */
const soup = (/** @type {readonly string[]} */ items, /** @type {number} */ limit) =>
  Array.from({ length: next(limit + 1) }, () => items[next(items.length)]).join("");

const text = (/** @type {string} */ value) => String.fromCharCode(value.length) + value;

/** 任意の修正候補。範囲と文字列を狭く取り、競合を起こしやすくする。 */
function fixRequest() {
  const source = soup(["a", "b", " ", "\n"], 8);
  const range = () => {
    const start = next(source.length + 1);
    const length = next(4) === 0 ? 0 : next(3);
    return String.fromCharCode(start, Math.min(start + length, source.length));
  };
  const diagnostics = Array.from({ length: next(6) }, () => {
    const edits = Array.from({ length: next(5) === 0 ? 2 : next(2) }, () => range() + text(soup(["a", "x"], 2)));
    const code = soup(["A", "B"], 2);
    return text(code) + range() + String.fromCharCode(Number(next(4) > 0), edits.length) + edits.join("");
  });
  return String.fromCharCode(next(2)) + text(source) + diagnostics.join("");
}

const SHEBANG = [
  "#!", "#", "/", " ", "\t", "\r", "\n", "/bin/", "env", "busybox", "sh", "bash", "bats", "dash", "zsh", "A=1",
  "-S", "-i", "-u", "-iu", "--unset", "--chdir", "-", "--", "shellcheck", "shell=", "=", "x", "compdef", "autoload",
];
const PREFIXES = ["", "#!", "#!/bin/", "#!/usr/bin/env ", "# shellcheck ", "\n# shellcheck shell="];
const GLOB = ["*", "**", "**/", "?", "[", "]", "!", "-", "{", "}", ",", "..", ".", "/", "\\", "a", "b", "1", "9", "12"];
const PATH = ["a", "b", "1", "/", "/", ".", "-", "{", "[", "12"];
const JSONC = [
  '"/a"', '"/b//c"', '"/*"', '"/*/"', '"/\\""', '"/\\\\"', "1", ",", ",", ",", "[", "]", "{", "}", ":", " ", "\n",
  "//", "// x,]\n", "/* , */", "/*/", "*/", "/", "*", '"', "\\",
];
const DIRECTORIES = ["", "/a", "/a/b", "/a.b/1", "C:", "C:/a"];

/** 要求の種類と、モデルにも渡す入力。 */
function* requests() {
  const sources = ["", ...ALPHABET];
  for (const a of ALPHABET) for (const b of ALPHABET) sources.push(a + b);
  sources.push(...cases.filter((source) => source.length <= 200));
  const count = Number(values.count);
  for (let i = 0; i < count; i++) {
    // 文字を絞ると、複数の文字からなる字句が現れやすい。
    const letters = Array.from({ length: 1 + next(8) }, () => ALPHABET[next(ALPHABET.length)]);
    sources.push(Array.from({ length: 3 + next(12) }, () => letters[next(letters.length)]).join(""));
  }
  for (const source of sources) {
    for (const kind of ["bash", "posix", "positions", "json", "detect"]) yield { source, kind };
  }
  for (let i = 0; i < count; i++) {
    yield { source: fixRequest(), kind: "fix" };
    yield { source: PREFIXES[next(PREFIXES.length)] + soup(SHEBANG, 8), kind: "detect" };
    yield { source: soup(["a", " ", "\r", "\n", "\r\n"], 8), kind: "crlf" };
    const directory = DIRECTORIES[next(DIRECTORIES.length)];
    const target = `${next(8) === 0 ? "" : directory}/${soup(PATH, 5)}`;
    yield { source: text(directory) + text(soup(GLOB, 6)) + target, kind: "globs" };
    yield { source: text(directory) + soup(["a", "b", ".", "..", "/", "/../", ":/"], 7), kind: "path" };
    yield { source: `{"extends":[${soup(JSONC, 7)}]${soup(JSONC, 2)}}`, kind: "jsonc" };
  }
}

/** エラーメッセージに埋め込まれた値から、`write_json_string` の出力を取り出す。 */
function encodeJson(/** @type {import("shfex").Engine} */ engine, /** @type {string} */ source) {
  try {
    engine.lint("", { dialect: /** @type {any} */ (source) });
  } catch (error) {
    const { message } = /** @type {TypeError} */ (error);
    return message.slice('dialect must be "auto", "posix", "bash", "bats" or "zsh": '.length);
  }
  throw new Error("the dialect must be rejected");
}

/** 先頭の長さの分と、残り。 */
const split = (/** @type {string} */ source) => {
  const end = 1 + source.charCodeAt(0);
  return [source.slice(1, end), source.slice(end)];
};

/** `directory` にある設定ファイルだけを読み込んだ結果。 */
function resolveConfig(
  /** @type {import("shfex").Engine} */ engine,
  /** @type {string} */ directory,
  /** @type {string} */ config,
  target = "/target",
) {
  const configPath = `${directory}/shfex.json`;
  return engine.resolveConfig({ target, configPath, files: { [configPath]: config } });
}

/** 設定の内容を JSON として読んだ結果。`actual` と同じ形にする。 */
function readExtends(/** @type {string} */ json) {
  try {
    const { extends: paths } = JSON.parse(json);
    if (!paths.every((/** @type {unknown} */ path) => typeof path === "string")) return "invalid value";
    // `/` から始まらない文字列は、相対パスとして解決される。入力に `.` は現れない。
    const resolved = paths.map((/** @type {string} */ path) =>
      path.startsWith("/") ? path : `/${path.split("/").filter(Boolean).join("/")}`,
    );
    return JSON.stringify([...new Set(resolved)]);
  } catch {
    return "invalid JSON";
  }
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

/** モデルの出力と比べる、実装の出力。 */
function respond(
  /** @type {Awaited<ReturnType<typeof loadBench>>} */ bench,
  /** @type {import("shfex").Engine} */ engine,
  /** @type {string} */ kind,
  /** @type {string} */ source,
) {
  switch (kind) {
    case "positions":
      return bench.positions(source);
    case "json":
      return units(encodeJson(engine, source));
    case "detect":
      return bench.detect(source);
    case "fix":
      return bench.applyFixes(source);
    case "crlf": {
      const result = engine.fix(source, { dialect: "bash", rules: { select: ["SH014"] }, unsafeFixes: true });
      return result.ok ? units(result.output) : "syntax error";
    }
    case "globs": {
      const [directory, rest] = split(source);
      const [pattern, target] = split(rest);
      const config = JSON.stringify({ format: { exclude: [pattern] } });
      const result = resolveConfig(engine, directory, config, target);
      return result.status === "resolved" ? String(result.config.excluded.format) : result.status;
    }
    case "path": {
      const [directory, path] = split(source);
      const result = resolveConfig(engine, directory, JSON.stringify({ extends: path }));
      return result.status === "needs-files" ? units(result.paths[0]) : result.status;
    }
    case "jsonc": {
      const result = resolveConfig(engine, "", source);
      if (result.status === "needs-files") return JSON.stringify(result.paths);
      if (result.status === "resolved") return "[]";
      return result.errors[0].message.startsWith("invalid JSON") ? "invalid JSON" : "invalid value";
    }
    default:
      return bench.tokens(source, kind);
  }
}

for (const backend of /** @type {const} */ (["js", "wasm"])) {
  const bench = await loadBench(backend);
  const engine = await createEngine({ backend });
  all.forEach(({ source, kind }, i) => {
    const actual = respond(bench, engine, kind, source);
    // JSONC のモデルは、コメントを除いた JSON を返す。
    const model =
      kind === "jsonc" ? readExtends(String.fromCharCode(...expected[i].split(" ").map(Number))) : expected[i];
    if (actual !== model) {
      throw new Error(
        `${backend} disagrees with the model on ${kind} ${JSON.stringify(source)}:\n${actual}\n${model}`,
      );
    }
  });
}
console.log(`${all.length} requests agree`);
