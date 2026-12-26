# shfex for VS Code

A linter and formatter for POSIX sh, Bash, Bats and Zsh scripts. It works on the desktop, in remote windows, and in VS Code for the Web, without installing anything else. Scripts are never sent anywhere.

- Problems are reported while you type. Click the code of a problem, such as `SH001`, to read why it matters and how to fix it. Variables are followed into sourced files, as they are saved on disk.
- **Format Document** and format on save.
- Quick fixes, including comments that suppress a rule.
- **Fix All** applies every safe fix.

The results are the same as those of the [`shfex` command](https://www.npmjs.com/package/shfex). See its page for the rules, suppression comments and the configuration file.

## Fix and format on save

```jsonc
{
  "[shellscript]": {
    "editor.defaultFormatter": "f0reth.shfex-vscode",
    "editor.formatOnSave": true,
    "editor.codeActionsOnSave": { "source.fixAll.shfex": "explicit" }
  }
}
```

Fixes that may change what a script does, such as quoting variables, are only offered one by one as quick fixes.

## Configuration

The nearest `shfex.json` or `shfex.jsonc` is used, as it is by the command. The editor completes and validates it.

These are not processed:

- files excluded in the configuration, ignored by `.gitignore` or `.ignore`, or in `node_modules`
- scripts of other shells, such as Ksh and Fish
- documents that cannot be saved, such as the original side of a diff

| Setting | Description |
| --- | --- |
| `shfex.lint.run` | When to lint: `onType` (default), `onSave` or `off` |
| `shfex.backend` | `auto` (default), `js`, or `wasm` for WebAssembly GC. The results are the same |

## Style

There is one style, and no setting changes it: lines are indented with tabs and end with LF, whatever `.editorconfig` and the indentation of the editor say. Set `editor.tabSize` to change how wide a tab looks. If a script needs a CR as data, [write it as `\r`](https://github.com/f0reth/shfex/blob/main/docs/rules/SH014.md#cr-as-data).

To match, the extension sets these defaults for shell scripts. Your own settings under `[shellscript]` take precedence.

| Setting | Default | Effect |
| --- | --- | --- |
| `editor.insertSpaces` | `false` | Typing indents with tabs. In existing files, `editor.detectIndentation` still decides |
| `files.eol` | `"\n"` | New files use LF, also on Windows |

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `dist/THIRD_PARTY_LICENSES`.
