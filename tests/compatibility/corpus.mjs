// OSS のシェルスクリプトで、構文エラーの誤検出がないこと、整形と修正が失敗しないこと、ルールの検出結果を確認する。
//
//   node tests/compatibility/corpus.mjs [--show SH001]
//
// 取得したアーカイブは .cache/ に保存する。スクリプトは展開も実行もせず、リポジトリにも含めない。
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { parseArgs } from "node:util";
import { gunzipSync } from "node:zlib";
import { createEngine } from "../../packages/shfex/dist/node.js";
import { askShell, askShfex, hasShells, mapConcurrently } from "./shells.mjs";

const REPOSITORIES = [
  { name: "acmesh-official/acme.sh", license: "GPL-3.0", commit: "f5e0d74f8472e1088ee9c9b116da1e1ef609fe75" },
  { name: "asdf-vm/asdf", license: "MIT", commit: "9ad49eeea685f3f7768a61b470d19be799998648" },
  { name: "bats-core/bats-core", license: "MIT", commit: "5b252c171df0478e620ee30035c4bd1c347fbfad" },
  { name: "docker/docker-install", license: "Apache-2.0", commit: "8ad27bd3ac871feabe62f1d926c4067800c1732f" },
  { name: "dokku/dokku", license: "MIT", commit: "37f662c0cbb3e66c2812cb92beff64fc7a558955" },
  { name: "dylanaraps/neofetch", license: "MIT", commit: "ccd5d9f52609bbdcd5d8fa78c4fdb0f12954125f" },
  { name: "git/git", license: "GPL-2.0", commit: "dec13ab65fd1479d0d70a320aeac692fd289dcf2" },
  { name: "Homebrew/install", license: "BSD-2-Clause", commit: "6e00322e1cb8d4a9f048a35857771ab8a3f4eb00" },
  { name: "junegunn/fzf", license: "MIT", commit: "9438a918fbdefe05b1ead1fcfe598d906c3011f1" },
  { name: "nvm-sh/nvm", license: "MIT", commit: "bf07ca57ce61b1b82aefeb0fa3c64d36c2eb9c7e" },
  { name: "pyenv/pyenv", license: "MIT", commit: "ed8a3ecbc1a51a6de405f84bc5cd60d5665532c9" },
  { name: "rbenv/rbenv", license: "MIT", commit: "305403b95d9676f60218904ea7bdd33694ba366e" },
  { name: "tj/n", license: "MIT", commit: "443f75e6bb425f1a2d6e36c4b2032e6e9b6e1e99" },
];

const cache = new URL(".cache/", import.meta.url);

/** @param {{ name: string, commit: string }} repository */
async function download({ name, commit }) {
  const file = new URL(`${name.replace("/", "-")}-${commit}.tar.gz`, cache);
  if (!existsSync(file)) {
    const response = await fetch(`https://codeload.github.com/${name}/tar.gz/${commit}`);
    if (!response.ok) throw new Error(`failed to download ${name}: ${response.status}`);
    mkdirSync(cache, { recursive: true });
    writeFileSync(file, Buffer.from(await response.arrayBuffer()));
  }
  return gunzipSync(readFileSync(file));
}

/**
 * tar の通常ファイル。
 * @param {Buffer} archive
 */
function* entries(archive) {
  for (let offset = 0; archive[offset]; ) {
    const field = (/** @type {number} */ start, /** @type {number} */ length) =>
      archive.toString("utf8", offset + start, offset + start + length).replace(/\0.*$/s, "");
    const size = parseInt(field(124, 12), 8);
    const start = offset + 512;
    const prefix = field(345, 155);
    // 最上位のディレクトリ名（リポジトリ名とコミット）は除く。
    const path = `${prefix && `${prefix}/`}${field(0, 100)}`.replace(/^[^/]*\//, "");
    if (field(156, 1) === "0") yield { path, content: archive.subarray(start, start + size) };
    offset = start + Math.ceil(size / 512) * 512;
  }
}

/** 9章の探索規則にあたるファイル。 @param {string} path @param {string} source */
function isShellScript(path, source) {
  const name = path.slice(path.lastIndexOf("/") + 1);
  return /\.(sh|bash)$/.test(name) || (!name.includes(".") && /^#!.*\b(ba|da|a)?sh\b/.test(source));
}

const { values } = parseArgs({ options: { show: { type: "string" } } });
const engine = await createEngine();
const compare = hasShells();
if (!compare) console.log("bash 5 or dash is not available; skipping the comparison");

const files = (
  await Promise.all(
    REPOSITORIES.map(async (repository) =>
      [...entries(await download(repository))]
        .map(({ path, content }) => ({
          path: `${repository.name}/${path}`,
          source: content.toString("utf8"),
        }))
        .filter(({ path, source }) => isShellScript(path, source)),
    ),
  )
).flat();

/**
 * 整形と修正に成功し、整形結果をさらに整形しても変わらない。
 * @param {string} source
 * @param {import("shfex").ResolvedDialect} dialect
 */
function checkTransforms(source, dialect) {
  for (const lineEnding of /** @type {const} */ (["preserve", "lf"])) {
    const options = { dialect, lineEnding };
    const first = engine.format(source, options);
    if (!first.ok) throw new Error("format failed");
    const second = engine.format(first.output, options);
    if (!second.ok || second.changed) throw new Error("format is not idempotent");
  }
  for (const unsafeFixes of [false, true]) {
    if (!engine.fix(source, { dialect, unsafeFixes }).ok) throw new Error("fix failed");
  }
}

/** @type {Map<string, number>} */
const counts = new Map();
let supported = 0;
let failures = 0;
let transformFailures = 0;
let elapsed = 0;
await mapConcurrently(files, async ({ path, source }) => {
  const start = performance.now();
  const { dialect, syntaxValid, diagnostics } = engine.lint(source);
  elapsed += performance.now() - start;
  if (dialect === null) return;
  supported++;
  for (const { code, range } of diagnostics) {
    counts.set(code, (counts.get(code) ?? 0) + 1);
    if (code === values.show) {
      console.log(`${path}:${range.start.line + 1}: ${source.split("\n")[range.start.line]?.trim()}`);
    }
  }
  if (syntaxValid) {
    try {
      checkTransforms(source, dialect);
    } catch (error) {
      transformFailures++;
      console.log(`${path}: ${/** @type {Error} */ (error).message}`);
    }
  }
  const shell = dialect === "posix" ? "dash" : "bash";
  const ours = askShfex(shell, source);
  if (!compare) {
    if (!ours.valid) console.log(`${path} is invalid: ${ours.message}`);
    return;
  }
  const theirs = await askShell(shell, source);
  if (shell === "dash" && !theirs.valid && ours.extended) {
    console.log(`${path} uses Bash constructs in POSIX sh: ${ours.message}`);
  } else if (ours.valid !== theirs.valid) {
    failures++;
    console.log(`${path} (${shell})\n  shfex: ${ours.message}\n  ${shell}: ${theirs.message || "ok"}`);
  } else if (!ours.valid) {
    console.log(`${path} is invalid in both: ${ours.message}`);
  }
});

console.log(`${supported} scripts, ${files.length - supported} in unsupported dialects`);
console.log(compare ? `${failures} disagreements` : "not compared with the shells");
console.log(`${transformFailures} failures of format or fix`);
console.log(`lint: ${elapsed.toFixed(0)} ms in total`);
for (const [code, count] of [...counts].sort()) console.log(`${code}: ${count}`);
process.exitCode = failures + transformFailures > 0 ? 1 : 0;
