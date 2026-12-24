# shfex

A linter and formatter for POSIX sh and Bash scripts, written in MoonBit.

```bash
npm install -D shfex

npx shfex check .          # lint
npx shfex check --fix .    # lint and apply safe fixes
npx shfex format .         # format in place
npx shfex format --check . # list the files that would change
```

Requires Node.js 20 or later; nothing else needs to be installed. Until 1.0, rules, output and the API may change between minor versions.

## Commands

`check` reports problems. `format` rewrites files and lists the ones it changed. Both take files and directories, and default to the current directory.

| Option | Description |
| --- | --- |
| `check --fix` | Apply safe fixes, which do not change what a working script does |
| `check --fix --unsafe-fixes` | Also apply fixes that may change behavior, such as quoting variables |
| `check --output-format json` | Print the result as JSON |
| `format --check` | List files that would change, without writing them |
| `format --diff` | Print the changes, without writing them |
| `format --line-ending <preserve\|lf>` | Keep CRLF (default), or convert it to LF |
| `--config <path>` | Use this configuration file for all files |
| `--dialect <auto\|posix\|bash>` | Shell dialect |
| `--stdin-filename <path>` | File name that standard input is treated as |
| `--force-exclude` | Apply exclusions to files given as arguments, for example from pre-commit |
| `--backend <auto\|js\|wasm>` | `auto` uses WebAssembly GC where it is available, and JavaScript otherwise |

`--line-ending lf` also converts line endings inside quoted strings and here-documents. Review the changes with `--diff` first.

The path `-` reads standard input. `format -` and `check --fix -` write the resulting script to standard output, and nothing if they fail:

```bash
shfex format --stdin-filename scripts/deploy.sh - < scripts/deploy.sh
```

| Exit code | Meaning |
| --- | --- |
| 0 | No problems, or only `info` diagnostics |
| 1 | Warnings or errors remain, or `format --check` / `--diff` found differences |
| 2 | A file could not be read, formatted or fixed, or the configuration or the arguments are invalid |

### Files

Directories are searched for `*.sh`, `*.bash`, and extensionless files with a shebang of `sh`, `dash`, `ash` or `bash`. These are skipped:

- `.git`, `.hg`, `.svn` and `node_modules`
- files ignored by `.gitignore`, `.ignore` or `.git/info/exclude`
- symbolic links
- scripts with a shebang of another shell, such as zsh

Files given as arguments are always processed, unless `--force-exclude` is set.

## Rules

| Rule | Reports | Fix |
| --- | --- | --- |
| SH001 | Unquoted variables that undergo word splitting and globbing | unsafe |
| SH002 | Unquoted command substitutions | unsafe |
| SH003 | Unquoted `$@` | unsafe |
| SH004 | Backticks instead of `$(...)` | safe |
| SH005 | `cd` without handling a failure | unsafe |
| SH006 | `read` without `-r` | unsafe |
| SH007 | `for x in $(ls ...)` | |
| SH008 | Missing spaces around comparison operators, as in `[ $a=b ]` | |
| SH009 | `==` inside `[ ... ]` in POSIX sh | safe |
| SH010 | Bash syntax in POSIX sh | |
| SH011 | Redirections in the wrong order, as in `2>&1 >file` | |
| SH012 | Exit statuses hidden by `local x=$(cmd)` or `export x=$(cmd)` | |
| SH013 | `rm -r "$dir/"*` and others that delete `/` if the variable is empty | unsafe |
| SH014 | CRLF line endings | unsafe |
| SH015 | Missing shebang | |

The dialect comes from `# shellcheck shell=...` or the shebang, and defaults to Bash.

To suppress a rule, write a comment before a command or at the end of a line. `format` can be suppressed before a command as well.

```bash
# shfex-ignore SH001: split into options
run $options

# shfex-ignore-start SH001
run $first
run $second
# shfex-ignore-end SH001
```

`# shfex-ignore-file SH001` before the first command applies to the whole file.

## Configuration

shfex uses the nearest `shfex.json` or `shfex.jsonc` in the directory of each file or above it. Comments and trailing commas are allowed. All settings are optional.

```jsonc
{
  "$schema": "./node_modules/shfex/schema.json",
  "extends": "./base.json",
  "dialect": "auto",
  "files": {
    "extendInclude": ["dotfiles/.bashrc"],
    "exclude": ["vendor/**"],
    "respectGitignore": true
  },
  "lint": { "ignore": ["SH015"], "exclude": [] },
  "format": {
    "indentStyle": "space",
    "indentWidth": 2,
    "lineEnding": "lf",
    "exclude": ["generated/**"]
  },
  "overrides": [
    { "includes": ["scripts/posix/**"], "dialect": "posix", "lint": { "ignore": ["SH012"] } }
  ]
}
```

`lint.select` limits the enabled rules. Settings not found there come from `indent_style`, `indent_size`, `tab_width` and `end_of_line = lf` in `.editorconfig`. The default indentation is a tab.

## JavaScript API

```js
import { createEngine } from "shfex";

const engine = await createEngine();
const { diagnostics } = engine.lint("echo $name\n", { filename: "deploy.sh" });
const formatted = engine.format("if a\nthen b; fi\n");
const fixed = engine.fix("echo `date`\n", { unsafeFixes: false });
if (formatted.ok) console.log(formatted.output);
if (fixed.ok) console.log(fixed.output);
```

It also works in browsers, and TypeScript definitions are included. Positions are zero-based and count UTF-16 code units.

## Feedback

Please report false positives, missed problems and crashes at <https://github.com/f0reth/shfex/issues>, with a minimal script that reproduces them.

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `THIRD_PARTY_LICENSES`.
