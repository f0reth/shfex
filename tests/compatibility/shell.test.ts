import { expect, test } from "vitest";
import { cases } from "./cases.mjs";
import { differences } from "./differences.mjs";
import { askShell, askShfex, hasShells, mapConcurrently, SHELLS } from "./shells.mjs";

test.skipIf(!hasShells()).each(SHELLS)("syntax verdicts match %s -n", { timeout: 60_000 }, async (shell) => {
  const known = differences.filter(({ shells }) => shells.includes(shell));
  const found = await mapConcurrently(cases, async (source) => {
    const theirs = await askShell(shell, source);
    const ours = askShfex(shell, source);
    // dash が受け付けない Bash 固有構文は、構文エラーではなく方言違反とする。
    const isDialectViolation = shell === "dash" && !theirs.valid && ours.extended;
    return theirs.valid === ours.valid || isDialectViolation ? [] : [source];
  });
  const optional = new Set(known.filter((group) => group.optional).flatMap((group) => group.cases));
  const required = known.filter((group) => !group.optional).flatMap((group) => group.cases);
  expect(new Set(found.flat().filter((source) => !optional.has(source)))).toEqual(new Set(required));
});
