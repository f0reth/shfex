# shfex

A linter and formatter for POSIX sh and Bash scripts, written in MoonBit.

> **Experimental.** This is a preview. Rules, output and the API will change without notice. Do not rely on it in CI yet.

```bash
npx shfex check script.sh other.sh
```

Requires Node.js; nothing else needs to be installed.

## What works

- Syntax checking for POSIX sh and Bash. The dialect comes from `# shellcheck shell=...` or the shebang, and defaults to Bash.
- 15 rules:

| Rule | Reports |
| --- | --- |
| SH001 | Unquoted variables that undergo word splitting and globbing |
| SH002 | Unquoted command substitutions |
| SH003 | Unquoted `$@` |
| SH004 | Backticks instead of `$(...)` |
| SH005 | `cd` without handling a failure |
| SH006 | `read` without `-r` |
| SH007 | `for x in $(ls ...)` |
| SH008 | Missing spaces around comparison operators, as in `[ $a=b ]` |
| SH009 | `==` inside `[ ... ]` in POSIX sh |
| SH010 | Bash syntax in POSIX sh |
| SH011 | Redirections in the wrong order, as in `2>&1 >file` |
| SH012 | Exit statuses hidden by `local x=$(cmd)` or `export x=$(cmd)` |
| SH013 | `rm -r "$dir/"*` and others that delete `/` if the variable is empty |
| SH014 | CRLF line endings |
| SH015 | Missing shebang |

`check` exits with 0 when there is nothing to fix, 1 when a warning or an error is reported, and 2 when a file cannot be read or its dialect is not supported.

- Suppression comments: `# shfex-ignore SH001: reason` before a command or at the end of a line, `# shfex-ignore-start` / `# shfex-ignore-end`, and `# shfex-ignore-file`.
- Formatting and automatic fixes, only from JavaScript:

```js
import { createEngine } from "shfex";

const engine = await createEngine();
const formatted = engine.format("if a\nthen b; fi\n");
const fixed = engine.fix("echo `date`\n", { unsafeFixes: false });
if (formatted.ok) console.log(formatted.output);
if (fixed.ok) console.log(fixed.output);
```

## What does not work yet

- `format` and `--fix` on the command line.
- Configuration files, directories, standard input and JSON output.
- Shells other than POSIX sh and Bash, such as zsh and ksh.

## Feedback

Please report false positives, missed problems and crashes at <https://github.com/f0reth/shfex/issues>, with a minimal script that reproduces them.

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `THIRD_PARTY_LICENSES`.
