// テストで開くワークスペース。`cli/` のスクリプトは、CLI と結果を比較する。
const SCRIPT = `#!/bin/bash
# 日本語 😀
name=\`date\`
if [ -n "$name" ]
then
  echo $name 😀 $name
  cat <<EOF
  $name
EOF
fi
cd /tmp
echo ok # shfex-ignore SH001
`;

export const files = {
  "cli/shfex.jsonc": `{
  // コメント
  "extends": "./base.json",
  "files": { "exclude": ["excluded.sh"] },
  "lint": { "ignore": ["SH005"], "exclude": ["format-only.sh"] },
  "format": { "exclude": ["lint-only.sh"] },
  "overrides": [{ "includes": ["posix/**"], "dialect": "posix", "format": { "indentStyle": "tab" } }],
}
`,
  "cli/base.json": '{ "format": { "indentStyle": "space", "indentWidth": 3 } }\n',
  "cli/.gitignore": "ignored.sh\nbuild/\n",
  "cli/script.sh": SCRIPT,
  "cli/crlf.sh": SCRIPT.replaceAll("\n", "\r\n"),
  "cli/no-newline.bash": "if a\nthen b; fi",
  "cli/broken.sh": "#!/bin/sh\necho $a\nif a; then\n",
  "cli/zsh.sh": "#!/bin/zsh\necho $a\n",
  "cli/excluded.sh": SCRIPT,
  "cli/format-only.sh": SCRIPT,
  "cli/lint-only.sh": SCRIPT,
  "cli/ignored.sh": SCRIPT,
  "cli/build/a.sh": SCRIPT,
  "cli/node_modules/a.sh": SCRIPT,
  "cli/worktree/.git": "gitdir: ../git/worktrees/a\n",
  "cli/worktree/hidden.sh": SCRIPT,
  "cli/worktree/a.sh": SCRIPT,
  "cli/git/worktrees/a/commondir": "../..\n",
  "cli/git/config": "[core]\n\tignorecase = true\n",
  "cli/git/info/exclude": "HIDDEN.sh\n",
  "cli/posix/a.sh": `a=(1)\n${SCRIPT.replace("#!/bin/bash\n", "")}`,
  "cli/editorconfig/shfex.json": "{}",
  "cli/editorconfig/.editorconfig": "root = true\n[*.sh]\nindent_style = space\nindent_size = 5\nend_of_line = lf\n",
  "cli/editorconfig/crlf.sh": SCRIPT.replaceAll("\n", "\r\n"),
  "cli/editorconfig/only-eol.sh": "#!/bin/sh\r\necho hi\r\n",
  "defaults/a.sh": SCRIPT,
  "defaults/on-save.sh": SCRIPT,
  "defaults/crlf.sh": "#!/bin/sh\r\necho hi\r\n",
  "defaults/a.zsh": "print -l ${(k)a}\n",
  "defaults/typing.sh": "#!/bin/sh\n",
  "config/shfex.json": "{}",
  "config/a.sh": "#!/bin/sh\necho $a\n",
};
