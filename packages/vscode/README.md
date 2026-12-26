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

The nearest `shfex.json` or `shfex.jsonc`, and `.editorconfig`, are used as they are by the command. Where they do not specify the indentation, the indentation of the editor is used. The editor completes and validates both configuration files.

These are not processed:

- files excluded in the configuration, ignored by `.gitignore` or `.ignore`, or in `node_modules`
- scripts of other shells, such as Ksh and Fish
- documents that cannot be saved, such as the original side of a diff

| Setting | Description |
| --- | --- |
| `shfex.lint.run` | When to lint: `onType` (default), `onSave` or `off` |
| `shfex.backend` | `auto` (default), `js`, or `wasm` for WebAssembly GC. The results are the same |

VS Code keeps a single type of line ending per file. A file that mixes LF and CRLF is therefore converted to one of them when it is saved, unlike with the command.

## License

MIT. The bundled MoonBit core library is licensed under Apache-2.0; see `dist/THIRD_PARTY_LICENSES`.
