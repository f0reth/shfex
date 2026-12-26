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
  "overrides": [{ "includes": ["posix/**"], "dialect": "posix" }],
}
`,
  "cli/base.json": '{ "lint": { "select": ["SH001", "SH004", "SH010", "SH014", "SH017"] } }\n',
  "cli/.gitignore": "ignored.sh\nbuild/\n",
  "cli/script.sh": SCRIPT,
  "cli/crlf.sh": SCRIPT.replaceAll("\n", "\r\n"),
  "cli/sourcing.sh": '#!/bin/bash\n. "$DIR/lib/names.sh"\necho "$name" "$undefined"\n',
  "cli/lib/names.sh": "#!/bin/bash\nname=1\n",
  "cli/test.bats": '@test  "a" {\n  unused=1\n  echo $1\n}\n',
  "cli/no-newline.bash": "if a\nthen b; fi",
  "cli/broken.sh": "#!/bin/sh\necho $a\nif a; then\n",
  "cli/ksh.sh": "#!/bin/ksh\necho $a\n",
  "cli/a.zsh": "if [[ a ]] {echo `b`}\n",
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
  "cli/editorconfig/.editorconfig": "root = true\n[*.sh]\nindent_style = space\nindent_size = 5\nend_of_line = crlf\n",
  "cli/editorconfig/crlf.sh": SCRIPT.replaceAll("\n", "\r\n"),
  "cli/editorconfig/only-eol.sh": "#!/bin/sh\r\necho hi\r\n",
  "defaults/a.sh": SCRIPT,
  "defaults/on-save.sh": SCRIPT,
  "defaults/crlf.sh": "#!/bin/sh\r\necho hi\r\n",
  "defaults/empty.sh": "",
  "defaults/a.fish": "echo `a`\n",
  "defaults/typing.sh": "#!/bin/sh\n",
  "config/shfex.json": "{}",
  "config/a.sh": "#!/bin/sh\necho $1\n",
  "sourcing/a.sh": '#!/bin/sh\n. ./lib.sh\necho "$name"\n',
  "sourcing/lib.sh": "#!/bin/sh\nname=1\n",
};
