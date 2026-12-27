// 変換の前後のスクリプトを実行し、結果を比較する。ここにあるレビュー済みのスクリプトだけを実行する。
import { spawnSync } from "node:child_process";
import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createEngine } from "shfex";
import { describe, expect, test } from "vitest";
import { availableShells, SHELLS } from "./shells.mjs";

type Shell = keyof typeof SHELLS;
const engine = await createEngine();

/** 新しい一時ディレクトリで実行した結果。 */
function execute(shell: Shell, source: string) {
  const cwd = mkdtempSync(join(tmpdir(), "shfex-"));
  try {
    writeFileSync(join(cwd, "script"), source);
    const { status, stdout, stderr } = spawnSync(shell, ["script", "one", "two words"], {
      cwd,
      encoding: "utf8",
      timeout: 20_000,
    });
    const files = readdirSync(cwd)
      .filter((name) => name !== "script")
      .sort()
      .map((name) => [name, readFileSync(join(cwd, name), "utf8")]);
    return { status, stdout, stderr, files };
  } finally {
    rmSync(cwd, { recursive: true });
  }
}

/** safe な修正だけを適用した結果。 */
function fix(shell: Shell, source: string) {
  const result = engine.fix(source, { dialect: SHELLS[shell].dialect });
  if (!result.ok) throw new Error("the source is invalid");
  expect(result.appliedCount).toBeGreaterThan(0);
  return result.output;
}

function format(shell: Shell, source: string) {
  const result = engine.format(source, { dialect: SHELLS[shell].dialect });
  if (!result.ok) throw new Error("the source is invalid");
  expect(result.changed).toBe(true);
  return result.output;
}

describe.each(availableShells)("%s", { timeout: 60_000 }, (shell) => {
  test.each([
    ["words", "a=`echo 'x  y'`; echo $a \"`echo 'p  q'`\" b`echo c`d \"$`echo x`\"\n"],
    ["nesting", "echo `echo \"$1\" | tr o 0` \"$(echo `echo $2`)\"\n"],
    ["status", "a=`exit 3`; echo $?; `echo echo` `echo hi; exit 4`; echo $? `false` $?\n"],
    ["contexts", "for i in `echo 1 2`; do case `echo $i` in 1) echo one;; esac; done >`echo out`\n"],
    ["heredoc", "cat <<A >out\n`echo a` $x`echo b`c\nA\n"],
    ["errors", "echo `echo a >&2; no-such-command`; exit `echo 5`\n"],
    ["escaped spaces", "echo foo\\  # shfex-ignore SH001\necho bar\n"],
    ["suppressions", "# shfex-ignore SH001\necho a # shfex-ignore SH004\n# shfex-ignore-file x\nexit 2\n"],
  ])("safe fixes keep the behavior: %s", (_name, source) => {
    expect(execute(shell, fix(shell, source))).toEqual(execute(shell, source));
  });

  test("formatting keeps the behavior", () => {
    // Zsh では、`f ( )` は glob のグループになる。
    const source = `f ${shell === "zsh" ? "()" : "( )"}
{
  if [ "$1" = one ] ; then echo  yes >  out
  else  echo no 2>& 1 ; fi
  for x in "$@" ; do
     case $x in one|two) echo  "1  $x";; *) printf '%s\\n'   "$x"
       echo \\  end ;; esac
  done | sort |
  cat
}
f  "$@"   &&  echo ok \\
  || echo ng
( cd / ; pwd ) ; a=$( echo  b
echo c )
echo "$a" ; cat  <<-A | tr a b ; echo   $?
	a  a
	A
! false ; { echo x ; exit 7 ; }`;
    expect(execute(shell, format(shell, source))).toEqual(execute(shell, source));
  });

  // 整形は改行コードを LF にしてから行うため、LF にした入力と比較する。
  test.each([
    ["spaces before CRLF", "echo   hi   >out \r\necho  a  >b\r\n"],
    ["semicolons before CRLF", "echo  hi ;\r\necho  a;\r\n  echo b\r\n"],
    ["continuations", "echo  a \\\r\n  b\r\n  echo c   d \\\r\n"],
    ["no final newline", "echo  a\r\n  printf  '%s'  b"],
    ["a final CR", "echo  a\r\n  printf  '%s'  b\r"],
    ["mixed", "echo  a\r\n  echo b\n\n\ncat  <<A\r\nx\r\nA\r\n"],
    ["quotes", "echo  'a \r\n b' \"c \r\n\" >out\r\n"],
    ["compound commands", "if true\r\nthen  echo a >out\r\nfi\r\n"],
    ["CR alone and before CRLF", "if true\rthen  echo a\r\r\nfi\recho  'b\rc'\r"],
  ])("formatting keeps the behavior of the script converted to LF: %s", (_name, source) => {
    const converted = source.replace(/\r+\n|\r/g, "\n");
    expect(execute(shell, format(shell, source))).toEqual(execute(shell, converted));
  });
});

// dash は構文エラーにし、Zsh は `-2` を複製元として読む。
test.runIf(availableShells.includes("bash"))("formatting keeps redirections right after `>&-` in bash", () => {
  const source = "echo  hi 3>&-2>err\n(echo hi; echo no >&2)  <&-2>err2\necho a 3>&-b\n";
  const result = execute("bash", source);
  expect(result.stdout).toBe("hi\nhi\na b\n");
  expect(execute("bash", format("bash", source))).toEqual(result);
});

for (const shell of ["bash", "zsh"] as const) {
  test.runIf(availableShells.includes(shell))(`formatting keeps continued assignment targets in ${shell}`, () => {
    const source = 'a\\\n=(1   2)\na+\\\n=(3   4)\nab\\\n1c=(5   6)\nprintf "<%s>\\n" "${a[@]}" "${ab1c[@]}"\n';
    const result = execute(shell, source);
    expect(result.stdout).toBe("<1>\n<2>\n<3>\n<4>\n<5>\n<6>\n");
    expect(execute(shell, format(shell, source))).toEqual(result);
  });
}

test.runIf(availableShells.includes("bash"))("formatting keeps arrays after a line continuation in bash", () => {
  const source = "a=\\\n(1   2)\na+=\\\n(3)\ndeclare b=\\\n(4   5)\necho  ${#a[@]} ${#b[@]}\n";
  const result = execute("bash", source);
  expect(result.stdout).toBe("3 2\n");
  expect(execute("bash", format("bash", source))).toEqual(result);
});

// Zsh では、= の直後で行を継続すると括弧内の空白も値に含まれる。
test.runIf(availableShells.includes("zsh"))("formatting keeps values after a line continuation in zsh", () => {
  const source = "a=\\\n(1   2)\nprint  -r -- \"$a\"\n";
  const result = execute("zsh", source);
  expect(result.stdout).toBe("(1   2)\n");
  expect(execute("zsh", format("zsh", source))).toEqual(result);
});

// 閉じない ( の後に空白や改行を加えると、値が変わる。
test.runIf(availableShells.includes("zsh"))("formatting keeps values with an unclosed parenthesis in zsh", () => {
  const source = 'a=\\\n(1  2;  print  -r -- "[$a]"\nb=x(3  4&&print  -r -- "[$b]"\n';
  const result = execute("zsh", source);
  expect(result.stdout).toBe("[(1  2]\n[x(3  4]\n");
  expect(execute("zsh", format("zsh", source))).toEqual(result);
});

// 標準出力が閉じるまで待つため、プロセス置換の出力もすべて含まれる。
test.runIf(availableShells.includes("zsh"))("formatting keeps `>>(cmd)` in zsh", () => {
  const source = "echo  hi >>(cat; echo end)\n";
  const result = execute("zsh", source);
  expect(result).toEqual({ status: 0, stdout: "hi\nend\n", stderr: "", files: [] });
  expect(execute("zsh", format("zsh", source))).toEqual(result);
});

test.runIf(availableShells.includes("zsh"))("lines after `<<(cmd)` are not a here-document in zsh", () => {
  const source = "cat  <<(echo hi)\necho '`date`'\necho `echo a`\ncat  << (b)\n$1\n(b)\n";
  const result = execute("zsh", source);
  expect(result).toEqual({ status: 0, stdout: "hi\n`date`\na\none\n", stderr: "", files: [] });
  expect(execute("zsh", format("zsh", source))).toEqual(result);
  expect(execute("zsh", fix("zsh", source))).toEqual(result);
});

// 元の `==` は POSIX で定義されず dash では失敗するため、修正後の結果を指定する。
test.each(availableShells)("SH009 is fixed to work in %s", (shell) => {
  const { output } = engine.fix('#!/bin/sh\n[ "$1" == one ] && echo yes\n') as { output: string };
  expect(execute(shell, output)).toEqual({ status: 0, stdout: "yes\n", stderr: "", files: [] });
});
