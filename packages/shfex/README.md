# shfex

A linter and formatter for POSIX sh and Bash scripts, written in MoonBit.

> **Experimental.** This is a preview of the parser and three lint rules. Rules, output and the API will change without notice. Do not rely on it in CI yet.

```bash
npx shfex check script.sh other.sh
```

Requires Node.js; nothing else needs to be installed.

## What works

- Syntax checking for POSIX sh and Bash. The dialect comes from `# shellcheck shell=...` or the shebang, and defaults to Bash.
- Three rules:

| Rule | Reports |
| --- | --- |
| SH001 | Unquoted variables that undergo word splitting and globbing |
| SH004 | Backticks instead of `$(...)` |
| SH009 | `==` inside `[ ... ]` in POSIX sh |

`check` exits with 0 when there is nothing to fix, 1 when a warning or an error is reported, and 2 when a file cannot be read or its dialect is not supported.

## What does not work yet

- Formatting and automatic fixes. `engine.format()` and `engine.fix()` validate the source but return it unchanged.
- Configuration files, suppression comments, directories, standard input and JSON output.
- Shells other than POSIX sh and Bash, such as zsh and ksh.

## Feedback

Please report false positives, missed problems and crashes at <https://github.com/f0reth/shfex/issues>, with a minimal script that reproduces them.

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `THIRD_PARTY_LICENSES`.
