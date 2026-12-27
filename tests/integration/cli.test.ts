import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { afterEach, beforeEach, describe, expect, test } from "vitest";

const cli = fileURLToPath(new URL("../../packages/shfex/dist/cli.js", import.meta.url));

let root: string;
beforeEach(() => {
  root = realpathSync.native(mkdtempSync(join(tmpdir(), "shfex-")));
});
afterEach(() => rmSync(root, { recursive: true, force: true }));

function write(files: Record<string, string | Uint8Array>) {
  for (const [path, content] of Object.entries(files)) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), content);
  }
}
const read = (path: string) => readFileSync(join(root, path), "utf8");

function run(args: string[], { input = "", cwd = "." } = {}) {
  const { status, stdout, stderr } = spawnSync(process.execPath, [cli, ...args], {
    cwd: join(root, cwd),
    encoding: "utf8",
    input,
  });
  return { status, stdout, stderr };
}

/** 探索で見つかったファイル。 */
function found(args: string[] = [], cwd = "."): string[] {
  const { stdout } = run(["check", "--output-format", "json", ...args], { cwd });
  return JSON.parse(stdout).files.map(({ path }: { path: string }) => path);
}

const CLEAN = "#!/bin/sh\necho hi\n";
const UNFORMATTED = "#!/bin/sh\nif a\nthen b; fi\n";
const FORMATTED = "#!/bin/sh\nif a; then b; fi\n";
const BROKEN = "#!/bin/sh\nif a; then\n";

describe("check", () => {
  test("prints one-based positions and fails on errors", () => {
    write({ "a.sh": '#!/bin/sh\n[ "$1" == b ] && echo $1\n' });
    expect(run(["check", "a.sh"])).toEqual({
      status: 1,
      stdout: [
        "a.sh:2:8: error SH009 `==` is not defined for `[` in POSIX sh; use `=`",
        "a.sh:2:23: warning SH001 `$1` is unquoted and undergoes word splitting and globbing",
        "",
      ].join("\n"),
      stderr: "",
    });
  });

  // 終了コードは、既定と `--error-on-warnings` の順。
  test.each<[string, string | Uint8Array | null, number, number]>([
    ["no diagnostics", CLEAN, 0, 0],
    ["info only", "#!/bin/sh\na=`date`\n", 0, 0],
    ["warnings", "#!/bin/sh\necho $1\n", 0, 1],
    ["errors", '#!/bin/sh\n[ "$1" == b ]\n', 1, 1],
    ["syntax errors", BROKEN, 1, 1],
    ["an unsupported dialect", "#!/bin/ksh\n", 2, 2],
    ["invalid UTF-8", new Uint8Array([0x65, 0xff]), 2, 2],
    ["a missing file", null, 2, 2],
  ])("exits according to the result: %s", (_name, content, status, strictStatus) => {
    if (content !== null) write({ "a.sh": content });
    expect(run(["check", "a.sh"]).status).toBe(status);
    expect(run(["check", "--error-on-warnings", "a.sh"]).status).toBe(strictStatus);
  });

  test("the remaining files are checked after an error", () => {
    write({ "a.sh": "#!/bin/sh\necho $a\n" });
    const { status, stdout, stderr } = run(["check", "missing.sh", "a.sh"]);
    expect(status).toBe(2);
    expect(stderr).toBe("missing.sh: no such file or directory\n");
    expect(stdout).toContain("SH001");
  });

  test("--fix applies safe fixes, and --unsafe-fixes the others", () => {
    write({ "a.sh": "#!/bin/sh\necho `date`\n" });
    expect(run(["check", "--fix", "--error-on-warnings", "a.sh"])).toMatchObject({
      status: 1,
      stdout: expect.stringMatching(/^a\.sh:2:6: warning SH002 .*\na\.sh: applied 1 fix\n$/),
    });
    expect(read("a.sh")).toBe("#!/bin/sh\necho $(date)\n");
    expect(run(["check", "--fix", "--unsafe-fixes", "--error-on-warnings", "a.sh"]).status).toBe(0);
    expect(read("a.sh")).toBe('#!/bin/sh\necho "$(date)"\n');
  });

  test("--fix leaves a file with syntax errors unchanged", () => {
    const source = "#!/bin/sh\necho `date`\nif a; then\n";
    write({ "a.sh": source });
    expect(run(["check", "--fix", "a.sh"])).toMatchObject({
      status: 2,
      stdout: expect.stringContaining("syntax-error"),
    });
    expect(read("a.sh")).toBe(source);
  });

  test("CRLF is converted only by an unsafe fix", () => {
    const source = "#!/bin/sh\r\necho hi\r\n";
    write({ "a.sh": source });
    expect(run(["check", "--fix", "a.sh"]).status).toBe(1);
    expect(read("a.sh")).toBe(source);
    expect(run(["check", "--fix", "--unsafe-fixes", "a.sh"]).status).toBe(0);
    expect(read("a.sh")).toBe("#!/bin/sh\necho hi\n");
  });

  test("a BOM is kept, but is not a part of the script", () => {
    write({ a: "\ufeff#!/bin/zsh\nrepeat 3 {  echo `date` }\n", "b.sh": "\ufeff#!/bin/ksh\n" });
    const { files } = JSON.parse(run(["check", "--output-format", "json", "."]).stdout);
    expect(files).toEqual([
      expect.objectContaining({ path: "a", dialect: "zsh", syntaxValid: true }),
    ]);
    run(["check", "--fix", "a"]);
    expect(read("a")).toBe("\ufeff#!/bin/zsh\nrepeat 3 {  echo $(date) }\n");
    const formatted = "\ufeff#!/bin/zsh\nrepeat 3 { echo $(date); }\n";
    expect(run(["format", "--stdin-filename", "a", "-"], { input: read("a") }).stdout).toBe(formatted);
    expect(run(["format", "--diff", "a"]).stdout).toContain(" \ufeff#!/bin/zsh\n");
    run(["format", "a"]);
    expect(read("a")).toBe(formatted);
  });

  test("JSON output", () => {
    write({ "sub/a.sh": "#!/bin/sh\nread -r a\necho `date` \"$a\"\n", "b.sh": BROKEN });
    const { status, stdout, stderr } = run([
      "check", "--fix", "--output-format", "json", "sub/a.sh", "missing.sh", "b.sh",
    ]);
    expect({ status, stderr }).toEqual({ status: 2, stderr: "" });
    expect(JSON.parse(stdout)).toEqual({
      version: 1,
      files: [
        {
          path: "b.sh",
          dialect: "posix",
          syntaxValid: false,
          appliedCount: 0,
          diagnostics: [expect.objectContaining({ code: "syntax-error" })],
        },
        {
          path: "sub/a.sh",
          dialect: "posix",
          syntaxValid: true,
          appliedCount: 1,
          diagnostics: [
            expect.objectContaining({
              code: "SH002",
              range: { start: { line: 2, character: 5 }, end: { line: 2, character: 12 } },
            }),
          ],
        },
      ],
      errors: [{ path: "missing.sh", code: "not-found", message: "no such file or directory" }],
    });
  });

  test("--dialect wins over the shebang", () => {
    write({ "a.sh": "#!/bin/ksh\na=(1)\necho \"${a[0]}\"\n" });
    expect(run(["check", "--dialect", "bash", "a.sh"]).status).toBe(0);
    expect(run(["check", "--dialect", "posix", "a.sh"]).stdout).toContain("SH010");
  });

  test("sourced files are read to resolve variables", () => {
    write({
      "bin/a.sh": '#!/bin/bash\n. "$(dirname "$0")/../lib/a.sh"\necho "$name" "$undefined"\nunused=1\n',
      "bin/missing.sh": '#!/bin/bash\n. ./missing/lib.sh\necho "$name"\n',
      "lib/a.sh": "\ufeff#!/bin/bash\n. ./b.sh\n",
      "lib/b.sh": "#!/bin/bash\nname=1\n",
    });
    const expected = [
      "bin/a.sh:3:15: warning SH017 `undefined` is not assigned in this scope",
      "bin/a.sh:4:1: warning SH016 `unused` is never used",
      "",
    ].join("\n");
    expect(run(["check", "bin"])).toEqual({ status: 0, stdout: expected, stderr: "" });
    expect(run(["check", "a.sh"], { cwd: "bin" }).stdout).toBe(expected.replaceAll("bin/", ""));
    const { files } = JSON.parse(run(["check", "--output-format", "json", "bin/a.sh"]).stdout);
    expect(Object.keys(files[0])).toEqual(["path", "dialect", "syntaxValid", "diagnostics", "appliedCount"]);
    write({ "bin/a.sh": "#!/bin/bash\n. ../lib/a.sh\necho $name `date`\n" });
    expect(run(["check", "--fix", "bin/a.sh"]).stdout).not.toContain("SH017");
  });

  test("sourced files are resolved from --stdin-filename", () => {
    write({ "bin/lib.sh": "name=1\n" });
    for (const path of [join("bin", "a.sh"), join(root, "bin", "a.sh")]) {
      const { stdout } = run(["check", "--dialect", "bash", "--stdin-filename", path, "-"], {
        input: '. ./lib.sh\necho "$name" "$undefined"\n',
      });
      expect(stdout).toBe(`${path}:2:15: warning SH017 \`undefined\` is not assigned in this scope\n`);
    }
  });

  test("a sourced file can be named __proto__", () => {
    write({ "a.sh": '#!/bin/bash\nsource __proto__\necho "$foo"\n', ["__proto__"]: "foo=ok\n" });
    expect(run(["check", "a.sh"])).toEqual({ status: 0, stdout: "", stderr: "" });
  });

  test.skipIf(process.platform === "win32")("sourced named pipes are not read", () => {
    write({ "a.sh": '#!/bin/bash\n. ./pipe\necho "$name"\n' });
    execFileSync("mkfifo", [join(root, "pipe")]);
    expect(run(["check", "a.sh"])).toEqual({ status: 0, stdout: "", stderr: "" });
  });

  test("backends agree", () => {
    write({ "a.sh": "#!/bin/sh\necho `date` $a\n", "b.sh": BROKEN });
    const outputs = ["auto", "js", "wasm"].map((backend) => run(["check", "--backend", backend, "."]));
    expect(outputs[0]!.status).toBe(1);
    expect(outputs[1]).toEqual(outputs[0]);
    expect(outputs[2]).toEqual(outputs[0]);
  });
});

describe("format", () => {
  test("rewrites and lists the changed files", () => {
    write({ "a.sh": UNFORMATTED, "b.sh": FORMATTED });
    expect(run(["format"])).toEqual({ status: 0, stdout: "a.sh\n", stderr: "" });
    expect(read("a.sh")).toBe(FORMATTED);
    expect(run(["format"])).toEqual({ status: 0, stdout: "", stderr: "" });
  });

  test("--check and --diff do not write", () => {
    write({ "a.sh": UNFORMATTED });
    expect(run(["format", "--check"])).toEqual({ status: 1, stdout: "a.sh\n", stderr: "" });
    const diff = {
      status: 1,
      stdout: "--- a.sh\n+++ a.sh\n@@ -1,3 +1,2 @@\n #!/bin/sh\n-if a\n-then b; fi\n+if a; then b; fi\n",
      stderr: "",
    };
    expect(run(["format", "--diff"])).toEqual(diff);
    expect(run(["format", "--diff", "--check"])).toEqual(diff);
    expect(read("a.sh")).toBe(UNFORMATTED);
  });

  test("a file with syntax errors is not changed", () => {
    write({ "a.sh": BROKEN, "b.sh": UNFORMATTED });
    expect(run(["format"])).toMatchObject({
      status: 2,
      stdout: "b.sh\n",
      stderr: expect.stringContaining("a.sh:2:1: error syntax-error"),
    });
    expect(read("a.sh")).toBe(BROKEN);
    expect(read("b.sh")).toBe(FORMATTED);
  });

  test("CRLF is converted to LF, except for excluded and suppressed files", () => {
    const source = "#!/bin/sh\r\necho hi\r\r\necho 'a\rb'\r\n";
    const suppressed = `# shfex-ignore-file format\r\n${source}`;
    write({ "a.sh": source, "b.sh": source, "c.sh": suppressed });
    write({ "shfex.json": '{ "format": { "exclude": ["b.sh"] } }' });
    expect(run(["format", "--check"])).toMatchObject({ status: 1, stdout: "a.sh\n" });
    expect(run(["format", "--diff"]).status).toBe(1);
    expect(read("a.sh")).toBe(source);
    run(["format"]);
    expect(read("a.sh")).toBe("#!/bin/sh\necho hi\necho 'a\nb'\n");
    expect(read("b.sh")).toBe(source);
    expect(read("c.sh")).toBe(suppressed);
    expect(run(["format", "--check"]).status).toBe(0);
  });

  test(".editorconfig does not change the style", () => {
    write({
      "a.sh": "{\r\na\r\n}\r\n",
      ".editorconfig": "root = true\n[*]\nindent_style = space\nindent_size = 4\nend_of_line = crlf\n",
    });
    run(["format"]);
    expect(read("a.sh")).toBe("{\n\ta\n}\n");
  });

  test.each(["indentStyle", "indentWidth", "lineEnding"])("format.%s is an unknown key", (key) => {
    write({ "a.sh": CLEAN, "shfex.json": `{ "format": { "${key}": 2 } }` });
    expect(run(["format"])).toMatchObject({
      status: 2,
      stderr: expect.stringContaining(`unknown key: "format.${key}"`),
    });
  });

  test.each([
    ["insertion at the start", "b\n", "a\nb\n"],
    ["from empty", "", "a\n"],
    ["to empty", "a\n", ""],
    ["missing final newline", "a\nb", "a\nc\n"],
    ["final newline removed", "a\n", "a"],
    ["repeated lines", "x\nfi\nfi\ny\nfi\n", "x2\nfi\ny\nfi\nfi\n"],
    [
      "separate hunks",
      Array.from({ length: 30 }, (_, i) => `${i}\n`).join(""),
      Array.from({ length: 30 }, (_, i) => (i % 9 === 4 ? `-${i}\n` : i === 20 ? "" : `${i}\n`)).join(""),
    ],
    ["moved lines", "a\nb\nc\nd\n", "c\nd\na\nb\n"],
  ])("diffs can be applied with git: %s", async (_name, before, after) => {
    const { unifiedDiff } = await import("../../packages/shfex/dist/cli/diff.js");
    write({ file: before, patch: unifiedDiff("file", before, after) });
    // Git for Windows の既定の core.autocrlf=true では、適用結果が CRLF になる。
    execFileSync("git", ["-c", "core.autocrlf=false", "apply", "-p0", "--unidiff-zero", "patch"], { cwd: root });
    expect(existsSync(join(root, "file")) ? read("file") : "").toBe(after);
  });
});

describe("standard input", () => {
  test("format writes the result to standard output", () => {
    expect(run(["format", "-"], { input: UNFORMATTED })).toEqual({
      status: 0,
      stdout: FORMATTED,
      stderr: "",
    });
    expect(run(["format", "--check", "-"], { input: UNFORMATTED })).toMatchObject({ status: 1, stdout: "-\n" });
  });

  test("check --fix writes the diagnostics to standard error", () => {
    expect(run(["check", "--fix", "-"], { input: "#!/bin/sh\necho `date`\n" })).toEqual({
      status: 0,
      stdout: "#!/bin/sh\necho $(date)\n",
      stderr: expect.stringMatching(/^-:2:6: warning SH002 .*\n$/),
    });
    expect(run(["check", "--fix", "-"], { input: CLEAN })).toEqual({ status: 0, stdout: CLEAN, stderr: "" });
  });

  test.each([
    ["syntax errors", BROKEN],
    ["an unsupported dialect", "#!/bin/ksh\n"],
  ])("a failure writes nothing to standard output: %s", (_name, input) => {
    for (const args of [["format", "-"], ["check", "--fix", "-"]]) {
      expect(run(args, { input })).toMatchObject({ status: 2, stdout: "", stderr: expect.stringMatching(/./) });
    }
  });

  test("--stdin-filename selects the configuration", () => {
    write({ "scripts/shfex.json": '{ "dialect": "zsh", "format": { "exclude": ["b.sh"] } }' });
    // Zsh だけで有効な構文。
    const input = "if [[ a ]] {\nb\n}\n";
    const output = "if [[ a ]] {\n\tb\n}\n";
    const format = (...args: string[]) => run(["format", ...args, "-"], { input }).stdout;
    expect(format()).toBe("");
    expect(format("--stdin-filename", "scripts/a.sh")).toBe(output);
    expect(format("--stdin-filename", "scripts/b.sh")).toBe(output);
    expect(format("--stdin-filename", "scripts/b.sh", "--force-exclude")).toBe(input);
    expect(
      run(["check", "--output-format", "json", "--stdin-filename", "scripts/a.sh", "-"], { input }).stdout,
    ).toContain('"path": "scripts/a.sh"');
  });
});

describe("discovery", () => {
  test("finds scripts by extension and shebang", () => {
    write({
      "z.sh": CLEAN,
      "a.bash": CLEAN,
      "test.bats": "@test \"a\" { b; }\n",
      ".github/run": "#!/usr/bin/env -S bash -e\n",
      ".envrc": "#!/usr/bin/env bash\n",
      "a.zsh": "() { :; }\n",
      "b.zsh-theme": CLEAN,
      ".bashrc": "echo\n",
      ".zshrc": "echo\n",
      _a: "#compdef a\n",
      ksh: "# shellcheck shell=ksh\n",
      "ksh.sh": "# shellcheck shell=ksh\n",
      python: "#!/usr/bin/env python3\n",
      "a.txt": CLEAN,
      README: "text\n",
      ".git/hooks/x.sh": CLEAN,
      "node_modules/x/x.sh": CLEAN,
    });
    expect(found()).toEqual([
      ".bashrc", ".envrc", ".github/run", ".zshrc", "_a", "a.bash", "a.zsh", "b.zsh-theme", "test.bats", "z.sh",
    ]);
    expect(run(["check"]).status).toBe(0);
    expect(found(["z.sh", ".", "./z.sh", "a.txt"])).toEqual([
      ".bashrc", ".envrc", ".github/run", ".zshrc", "_a", "a.bash", "a.txt", "a.zsh", "b.zsh-theme", "test.bats", "z.sh",
    ]);
    expect(found(["node_modules/x"])).toEqual(["node_modules/x/x.sh"]);
    expect(found([".."], ".github")).toEqual([
      "../.bashrc", "../.envrc", "../.zshrc", "../_a", "../a.bash", "../a.zsh", "../b.zsh-theme", "../test.bats", "../z.sh", "run",
    ]);
    // Bats は shebang を見ない。
    write({ "bats/a.bats": "#!/bin/ksh\n@test \"a\" { b; }\n" });
    expect(found(["bats"])).toEqual(found(["bats/a.bats"]));
    expect(found(["bats"])).toEqual(["bats/a.bats"]);
  });

  test("symbolic links are followed only when given as arguments", (context) => {
    write({ "real/a.sh": CLEAN });
    try {
      symlinkSync(join(root, "real"), join(root, "link"), "junction");
    } catch {
      context.skip();
    }
    expect(found()).toEqual(["real/a.sh"]);
    expect(found(["link"])).toEqual(["link/a.sh"]);
    expect(found(["real", "link"])).toEqual(["real/a.sh"]);
  });

  test("no files is a warning, and errors take precedence", () => {
    expect(run(["check"])).toEqual({ status: 0, stdout: "", stderr: "warning: no shell scripts found\n" });
    expect(run(["check", "missing.sh"])).toMatchObject({ status: 2, stderr: "missing.sh: no such file or directory\n" });
  });

  test("files.extendInclude, files.exclude and the excludes of each command", () => {
    write({
      "shfex.jsonc": `{
        // コメント
        "files": { "extendInclude": ["*.txt", "ksh.*"], "exclude": ["vendor/**"] },
        "lint": { "exclude": ["f.sh"] },
        "format": { "exclude": ["l.sh"] },
      }`,
      "a.txt": UNFORMATTED,
      "ksh.txt": "#!/bin/ksh\n",
      "vendor/a.sh": UNFORMATTED,
      "f.sh": UNFORMATTED,
      "l.sh": UNFORMATTED,
    });
    expect(found()).toEqual(["a.txt", "l.sh"]);
    expect(run(["format", "--check"]).stdout).toBe("a.txt\nf.sh\n");
    expect(found(["vendor/a.sh", "f.sh"])).toEqual(["f.sh", "vendor/a.sh"]);
    expect(found(["--force-exclude", "vendor/a.sh", "f.sh", "l.sh"])).toEqual(["l.sh"]);
  });

  test("ignore files", () => {
    write({
      ".gitignore": "*.gen.sh\n/build/\n",
      ".ignore": "local.sh\n",
      "a.sh": CLEAN,
      "a.gen.sh": CLEAN,
      "local.sh": CLEAN,
      "build/b.sh": CLEAN,
      "sub/.gitignore": "!keep.gen.sh\n",
      "sub/keep.gen.sh": CLEAN,
      "sub/drop.gen.sh": CLEAN,
    });
    // リポジトリの外では、指定したディレクトリ以下の無視ファイルだけを使う。
    expect(found()).toEqual(["a.sh", "sub/keep.gen.sh"]);
    expect(found(["sub"])).toEqual(["sub/drop.gen.sh", "sub/keep.gen.sh"]);

    execFileSync("git", ["init", "-q"], { cwd: root });
    write({ ".git/info/exclude": "a.sh\n" });
    expect(found()).toEqual(["sub/keep.gen.sh"]);
    expect(found(["sub"])).toEqual(["sub/keep.gen.sh"]);
    expect(found(["build"])).toEqual([]);
    expect(found(["a.sh"])).toEqual(["a.sh"]);
    expect(found(["--force-exclude", "a.sh", "build/b.sh", "sub/keep.gen.sh"])).toEqual(["sub/keep.gen.sh"]);

    write({ "shfex.json": '{ "files": { "respectGitignore": false } }' });
    expect(found()).toHaveLength(6);
    expect(found(["build"])).toEqual(["build/b.sh"]);
  });

  test("ignore files are not read unless files.respectGitignore is true", () => {
    write({
      // 読み取りがエラーになるパス。
      ".git": "gitdir: \0",
      "sub/.git": "gitdir: \0",
      "a.sh": CLEAN,
      "sub/a.sh": CLEAN,
    });
    expect(run(["check"]).status).toBe(2);
    write({ "shfex.json": '{ "files": { "respectGitignore": false } }' });
    expect(run(["check"])).toEqual({ status: 0, stdout: "", stderr: "" });
    expect(found()).toEqual(["a.sh", "sub/a.sh"]);
  });

  test("files.respectGitignore can differ between directories", () => {
    write({
      ".gitignore": "*.gen.sh\nbuild/\n",
      "shfex.json": '{ "files": { "respectGitignore": false } }',
      "a.gen.sh": CLEAN,
      "sub/shfex.json": "{}",
      "sub/a.gen.sh": CLEAN,
      "sub/a.sh": CLEAN,
      "build/a.sh": CLEAN,
      "build/deep/shfex.json": "{}",
      "build/deep/a.sh": CLEAN,
    });
    expect(found()).toEqual(["a.gen.sh", "build/a.sh", "sub/a.sh"]);
  });

  test("core.ignorecase", () => {
    write({ ".gitignore": "GENERATED.sh\n/Build/\n[X-Z]1.sh\n[^a]2.sh\n[[:upper:]]3.sh\n" });
    for (const path of ["generated.sh", "build/a.sh", "y1.sh", "A2.sh", "b2.sh", "c3.sh"]) write({ [path]: CLEAN });
    execFileSync("git", ["init", "-q"], { cwd: root });
    const git = (...args: string[]) => execFileSync("git", args, { cwd: root, encoding: "utf8" });
    const expected = () =>
      git("-c", "core.excludesFile=", "ls-files", "--others", "--exclude-standard", "*.sh").split("\n").filter(Boolean);
    git("config", "core.ignorecase", "true");
    expect(found()).toEqual(["A2.sh"]);
    expect(found()).toEqual(expected());
    git("config", "core.ignorecase", "false");
    expect(found()).toEqual(["build/a.sh", "c3.sh", "generated.sh", "y1.sh"]);
    expect(found()).toEqual(expected());
  });

  test("a file given by different paths is processed once", (context) => {
    write({ "sub/a.sh": CLEAN });
    if (!existsSync(join(root, "SUB/A.sh"))) context.skip();
    expect(found(["sub/a.sh", "SUB/A.sh"])).toHaveLength(1);
    expect(found([".", "SUB"])).toEqual(["sub/a.sh"]);
    expect(found([".", "SUB/A.sh"])).toEqual(["SUB/A.sh"]);
  });

  test("a nested repository does not inherit ignore files", () => {
    write({ ".gitignore": "*.gen.sh\n", "a.gen.sh": CLEAN, "nested/a.gen.sh": CLEAN });
    for (const cwd of [root, join(root, "nested")]) execFileSync("git", ["init", "-q"], { cwd });
    expect(found()).toEqual(["nested/a.gen.sh"]);
  });

  test("ignore patterns match like git", () => {
    const patterns = [
      "a*.sh", "/b?.sh", "dir/", "x/**/y.sh", "**/deep.sh", "end/**", "[c-e]1.sh", "[!c-e]2.sh",
      "[^x]3.sh", "[[:digit:]]4.sh", "[]a]5.sh", "[z-a]6.sh", "[7.sh", "\\#8.sh", "#9.sh",
      "\\!10.sh", "s11.sh   ", "s12.sh\\ ", "mid/*.sh", "!mid/keep.sh", "tail\\", "**", "!**", "s**13.sh",
      "!", "/", "x[/]14.sh", "[a\\]]15.sh", "[a-]16.sh", "{17,18}.sh", "日*.sh", "crlf.sh\r", "**/", "!*/",
      "[[:nope:]]19.sh", "up/*/z.sh", "[]20.sh",
    ];
    const paths = [
      "a.sh", "sub/ab.sh", "b1.sh", "sub/b1.sh", "dir/f.sh", "sub/dir/f.sh", "x/y.sh", "x/1/y.sh",
      "x/1/2/y.sh", "deep.sh", "p/q/deep.sh", "end/e.sh", "end/f/g.sh", "c1.sh", "f1.sh", "c2.sh", "f2.sh",
      "x3.sh", "y3.sh", "44.sh", "x4.sh", "]5.sh", "a5.sh", "b5.sh", "m6.sh", "[7.sh", "#8.sh", "#9.sh",
      "!10.sh", "s11.sh", "s12.sh", "mid/m.sh", "mid/keep.sh", "mid/n/m.sh", "sxx13.sh", "x/14.sh",
      "]15.sh", "-16.sh", "b16.sh", "17.sh", "{17,18}.sh", "日本語.sh", "crlf.sh", "n19.sh", "up/1/z.sh",
      "up/1/2/z.sh", "[]20.sh", "zz/zz.sh",
    ];
    execFileSync("git", ["init", "-q"], { cwd: root });
    // 大文字と小文字の区別が既定で異なる OS がある。
    execFileSync("git", ["config", "core.ignorecase", "false"], { cwd: root });
    write(Object.fromEntries(paths.map((path) => [path, CLEAN])));
    const expected = () =>
      execFileSync("git", ["-c", "core.excludesFile=", "ls-files", "-z", "--others", "--exclude-standard", "*.sh"], {
        cwd: root,
        encoding: "utf8",
      }).split("\0").filter(Boolean).sort();
    write({ ".gitignore": patterns.filter((pattern) => !["**", "!**", "**/", "!*/"].includes(pattern)).join("\n") });
    expect(found()).toEqual(expected());
    write({ ".gitignore": "**\n!*/\n!a*.sh\n" });
    expect(found()).toEqual(expected());
    write({ ".gitignore": "**/\n!mid/\nmid/*\n!mid/keep.sh\n" });
    expect(found()).toEqual(expected());
  });
});

describe("configuration", () => {
  const WARNING = "#!/bin/sh\necho $1\n";

  test("the nearest file wins, extends is resolved and --config replaces the search", () => {
    write({
      "shfex.json": '{ "lint": { "ignore": ["SH001"] } }',
      "a.sh": WARNING,
      "near/shfex.json": "{}",
      "near/a.sh": WARNING,
      "extended/shfex.json": '{ "extends": "../shfex.json" }',
      "extended/deep/a.sh": WARNING,
    });
    expect(run(["check"]).stdout.match(/^\S+?:/gm)).toEqual(["near/a.sh:"]);
    expect(run(["check", "--config", "near/shfex.json"]).stdout.match(/^\S+?:/gm)).toEqual([
      "a.sh:", "extended/deep/a.sh:", "near/a.sh:",
    ]);
  });

  test.each<[string, Record<string, string>, string[], RegExp]>([
    ["both names", { "shfex.json": "{}", "shfex.jsonc": "{}" }, [], /^shfex\.json: .*same directory\n$/],
    ["unknown key", { "shfex.json": '{ "linter": {} }' }, [], /^shfex\.json: unknown key: "linter"\n$/],
    ["cycle", { "shfex.json": '{ "extends": "shfex.json" }' }, [], /^shfex\.json: circular/],
    ["missing parent", { "shfex.json": '{ "extends": "x.json" }' }, [], /^shfex\.json: .*does not exist: .*x\.json\n$/],
    ["missing --config", {}, ["--config", "x.json"], /^x\.json: .*does not exist\n$/],
  ])("errors are reported once: %s", (_name, files, args, message) => {
    write({ ...files, "a.sh": WARNING, "b.sh": WARNING, "sub/c.sh": WARNING });
    expect(run(["check", ...args])).toEqual({ status: 2, stdout: "", stderr: expect.stringMatching(message) });
  });

  test("files under a valid configuration are processed despite an error elsewhere", () => {
    write({ "shfex.json": "{", "a.sh": WARNING, "ok/shfex.json": "{}", "ok/a.sh": WARNING });
    const { status, stdout } = run(["check", "--output-format", "json"]);
    expect(status).toBe(2);
    expect(JSON.parse(stdout)).toMatchObject({
      files: [{ path: "ok/a.sh" }],
      errors: [{ path: "shfex.json", code: "invalid-config" }],
    });
  });
});

describe("usage", () => {
  test("--version and --help", () => {
    expect(run(["--version"])).toMatchObject({ status: 0, stdout: expect.stringMatching(/^\d+\.\d+\.\d+\n$/) });
    for (const args of [["--help"], ["check", "--help"], ["format", "--help"]]) {
      expect(run(args)).toMatchObject({ status: 0, stdout: expect.stringContaining("Usage") });
    }
  });

  test.each([
    [[]],
    [["lint"]],
    [["check", "--check"]],
    [["check", "--unsafe-fixes"]],
    [["check", "--output-format", "xml"]],
    [["check", "--fix", "--output-format", "json", "-"]],
    [["check", "-", "a.sh"]],
    [["check", "--stdin-filename", "a.sh"]],
    [["check", "--backend", "native"]],
    [["check", "--dialect", "fish"]],
    [["format", "--fix"]],
    [["format", "--line-ending", "lf"]],
  ])("invalid arguments: %j", (args) => {
    expect(run(args)).toEqual({ status: 2, stdout: "", stderr: expect.stringContaining("--help") });
  });
});
