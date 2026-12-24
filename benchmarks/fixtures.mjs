// 小さな元データの行を繰り返し、指定した行数の入力を作る。
import { readFileSync } from "node:fs";

function repeat(name, count) {
  const text = readFileSync(new URL(`./fixtures/${name}`, import.meta.url), "utf8");
  const lines = text.trimEnd().split("\n");
  return Array.from({ length: count }, (_, i) => `${lines[i % lines.length]}\n`).join("");
}

export const fixtures = {
  "10 lines": () => repeat("script.sh", 10),
  "100 lines": () => repeat("script.sh", 100),
  "1,000 lines": () => repeat("script.sh", 1_000),
  "10,000 lines": () => repeat("script.sh", 10_000),
  "unicode, 1,000 lines": () => repeat("unicode.sh", 1_000),
  "incomplete, 1,000 lines": () => `${repeat("script.sh", 999)}echo "$(printf 'unterminated`,
};

/** インデントが既定と異なり、整形で変わる入力。変わらない入力では等価性の判定が省略される。 */
export const unformatted = Object.fromEntries(
  ["100 lines", "1,000 lines", "10,000 lines"].map((name) => [
    `unformatted, ${name}`,
    () => fixtures[name]().replaceAll("\t", "  "),
  ]),
);
