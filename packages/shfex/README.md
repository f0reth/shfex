# shfex

A linter and formatter for POSIX sh, Bash, Bats and Zsh scripts, written in MoonBit.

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
| `check --error-on-warnings` | Exit with 1 if warnings remain, not only errors |
| `check --output-format json` | Print the result as JSON |
| `format --check` | List files that would change, without writing them |
| `format --diff` | Print the changes, without writing them |
| `--config <path>` | Use this configuration file for all files |
| `--dialect <auto\|posix\|bash\|bats\|zsh>` | Shell dialect |
| `--stdin-filename <path>` | File name that standard input is treated as |
| `--force-exclude` | Apply exclusions to files given as arguments, for example from pre-commit |
| `--backend <auto\|js\|wasm>` | `auto` uses WebAssembly GC where it is available, and JavaScript otherwise |

The path `-` reads standard input. `format -` and `check --fix -` write the resulting script to standard output, and nothing if they fail:

```bash
shfex format --stdin-filename scripts/deploy.sh - < scripts/deploy.sh
```

| Exit code | Meaning |
| --- | --- |
| 0 | No errors. Warnings and `info` diagnostics may remain |
| 1 | Errors remain, or warnings with `--error-on-warnings`, or `format --check` / `--diff` found differences |
| 2 | A file could not be read, formatted or fixed, or the configuration or the arguments are invalid |

An error is code that is broken, or does not work in the dialect of the script. A warning is valid code that is likely to cause bugs. To make CI fail on warnings as well, use `--error-on-warnings`.

### Files

Directories are searched for:

- `*.sh`, `*.bash`, `*.bats`, `*.zsh` and `*.zsh-theme`
- `.bashrc`, `.bash_profile`, `.bash_login`, `.bash_logout`, `.bash_aliases`, `.zshrc`, `.zshenv`, `.zprofile`, `.zlogin` and `.zlogout`
- extensionless files with a shebang of `sh`, `dash`, `ash`, `bash`, `bats` or `zsh`, or starting with `#compdef` or `#autoload`

These are skipped:

- `.git`, `.hg`, `.svn` and `node_modules`
- files ignored by `.gitignore`, `.ignore` or `.git/info/exclude`
- symbolic links
- scripts with a shebang of another shell, such as fish

Files given as arguments are always processed, unless `--force-exclude` is set.

## Rules

| Rule | Reports | Fix |
| --- | --- | --- |
| [SH001](https://github.com/f0reth/shfex/blob/main/docs/rules/SH001.md) | Unquoted variables that undergo word splitting and globbing | unsafe |
| [SH002](https://github.com/f0reth/shfex/blob/main/docs/rules/SH002.md) | Unquoted command substitutions | unsafe |
| [SH003](https://github.com/f0reth/shfex/blob/main/docs/rules/SH003.md) | Unquoted `$@`, `$*` and `${array[@]}` | unsafe |
| [SH004](https://github.com/f0reth/shfex/blob/main/docs/rules/SH004.md) | Backticks instead of `$(...)` | safe |
| [SH005](https://github.com/f0reth/shfex/blob/main/docs/rules/SH005.md) | `cd` without handling a failure | unsafe |
| [SH006](https://github.com/f0reth/shfex/blob/main/docs/rules/SH006.md) | `read` without `-r` | unsafe |
| [SH007](https://github.com/f0reth/shfex/blob/main/docs/rules/SH007.md) | `for x in $(ls ...)` | |
| [SH008](https://github.com/f0reth/shfex/blob/main/docs/rules/SH008.md) | Missing spaces around comparison operators, as in `[ $a=b ]` | |
| [SH009](https://github.com/f0reth/shfex/blob/main/docs/rules/SH009.md) | `==` inside `[ ... ]` in POSIX sh and Zsh | safe |
| [SH010](https://github.com/f0reth/shfex/blob/main/docs/rules/SH010.md) | Bash syntax in POSIX sh | |
| [SH011](https://github.com/f0reth/shfex/blob/main/docs/rules/SH011.md) | Redirections in the wrong order, as in `2>&1 >file` | |
| [SH012](https://github.com/f0reth/shfex/blob/main/docs/rules/SH012.md) | Exit statuses hidden by `local x=$(cmd)` or `export x=$(cmd)` | |
| [SH013](https://github.com/f0reth/shfex/blob/main/docs/rules/SH013.md) | `rm -r "$dir/"*` and others that delete `/` if the variable is empty | unsafe |
| [SH014](https://github.com/f0reth/shfex/blob/main/docs/rules/SH014.md) | CRLF line endings | unsafe |
| [SH015](https://github.com/f0reth/shfex/blob/main/docs/rules/SH015.md) | Missing shebang | |
| [SH016](https://github.com/f0reth/shfex/blob/main/docs/rules/SH016.md) | Variables that are never used | |
| [SH017](https://github.com/f0reth/shfex/blob/main/docs/rules/SH017.md) | Variables that are never assigned | |
| [SH018](https://github.com/f0reth/shfex/blob/main/docs/rules/SH018.md) | Variables assigned in a pipeline and read after it, where the value is lost | |
| [SH019](https://github.com/f0reth/shfex/blob/main/docs/rules/SH019.md) | `local` outside a function | |
| [SH020](https://github.com/f0reth/shfex/blob/main/docs/rules/SH020.md) | Commands after `exit` or `return` that never run | |
| [SH021](https://github.com/f0reth/shfex/blob/main/docs/rules/SH021.md) | `$x=1` instead of `x=1` | unsafe |
| [SH022](https://github.com/f0reth/shfex/blob/main/docs/rules/SH022.md) | `x = 1` instead of `x=1`, when the script reads `$x` | |

`*.bats` files are Bats. The dialect of other files comes from `# shellcheck shell=...` or the shebang, then from names such as `*.zsh` and `.zshrc`, and defaults to Bash.

In Zsh, SH001, SH003, SH018 and SH019 report nothing: variables are not split, the last command of a pipeline runs in the current shell, and `local` works outside functions. SH002 allows the splitting that builds a list, as in `a=($(cmd))` and `compadd $(cmd)`. SH002 and SH007 ignore `${ cmd; }`, which Zsh does not split. The default options of Zsh are assumed, whatever `setopt` and `emulate` say.

SH016 and SH017 follow `source` and `.`, relative to the directory of the script. A leading expansion, as in `"$DIR/lib.sh"`, is taken as that directory; write `# shellcheck source=path/to/lib.sh` before the command if it is not. These rules report nothing if a sourced file cannot be found, or if the script uses `eval` or other constructs that make variables unpredictable. Names in capitals are assumed to come from the environment, and startup files, Zsh files without a shebang, `*.plugin.zsh`, `*.zsh-theme`, and files that only contain definitions to be sourced by others.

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
    "extendInclude": ["dotfiles/.profile"],
    "exclude": ["vendor/**"],
    "respectGitignore": true
  },
  "lint": { "ignore": ["SH015"], "exclude": [] },
  "format": { "exclude": ["generated/**"] },
  "overrides": [
    { "includes": ["scripts/posix/**"], "dialect": "posix", "lint": { "ignore": ["SH012"] } }
  ]
}
```

`lint.select` limits the enabled rules.

## Style

There is one style, as with `gofmt`, and no setting changes it: lines are indented with tabs and end with LF. `.editorconfig` is not used. The width of a tab is up to your editor.

CRLF and lone CR characters become LF, also inside quoted strings and here-documents, which can change what a script does. Review the changes with `--diff` first. If a script needs a CR as data, [write it as `\r`](https://github.com/f0reth/shfex/blob/main/docs/rules/SH014.md#cr-as-data). Files that are excluded, or have `# shfex-ignore-file format`, are left as they are.

On Windows, Git may check out scripts with CRLF, and `format --check` then fails. Add this line to `.gitattributes`:

```gitattributes
*.sh text eol=lf
```

Formatting can move commands to other lines, so scripts that depend on line numbers, such as `$LINENO`, can print different values afterwards.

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

The engine does not read files. To resolve variables across `source`, pass the files that `lint` asks for:

```js
const options = { filename: "/project/deploy.sh", sources: Object.create(null) };
let result = engine.lint(source, options);
while (result.missingSources.length > 0) {
  for (const path of result.missingSources) options.sources[path] = readFileOrNull(path);
  result = engine.lint(source, options);
}
```

Until then, SH016 and SH017 are not reported. Pass the same `sources` to `fix` to include them in `remaining`.

It also works in browsers, and TypeScript definitions are included. Positions are zero-based and count UTF-16 code units.

## Feedback

Please report false positives, missed problems and crashes at <https://github.com/f0reth/shfex/issues>, with a minimal script that reproduces them.

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `THIRD_PARTY_LICENSES`.
