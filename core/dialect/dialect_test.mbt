///|
fn detected(source : String) -> String {
  match @dialect.detect(source) {
    Supported(Posix) => "posix"
    Supported(Bash) => "bash"
    Unsupported(start, end) => "unsupported \{source[start:end]}"
  }
}

///|
test "shebang" {
  for
    source, expected in {
      "": "bash",
      "echo": "bash",
      "#!\n": "bash",
      "#!/bin/sh": "posix",
      "#!/bin/sh -e\n": "posix",
      "#! /usr/bin/dash\r\n": "posix",
      "#!/bin/busybox ash": "posix",
      "#!/usr/bin/env bash\n": "bash",
      "#!/usr/bin/env -S bash -e\n": "bash",
      "#!/usr/bin/env -S A=/x/y sh\n": "posix",
      "#!/usr/bin/env -S -u BASH_ENV bash\n": "bash",
      "#!/usr/bin/env -S -iu A -C /x --unset B --chdir=/y sh\n": "posix",
      "#!/usr/bin/env -S -uA sh\n": "posix",
      "#!/usr/bin/env -Ssh -e\n": "posix",
      "#!/bin/zsh\n": "unsupported zsh",
      "#!/usr/bin/env python3\n": "unsupported python3",
      " #!/bin/sh\n": "bash",
    } {
    assert_eq(detected(source), expected)
  }
}

///|
test "a leading shellcheck directive wins over the shebang" {
  for
    source, expected in {
      "# shellcheck shell=sh\n": "posix",
      "#!/bin/bash\n\n# comment\n# shellcheck disable=SC1 shell=dash\r\necho": "posix",
      "#!/bin/sh\n# shellcheck shell=ksh\n": "unsupported ksh",
      "#!/bin/sh\n# shellcheck shell=\n": "unsupported ",
      "echo\n# shellcheck shell=sh\n": "bash",
      "# shellcheck disable=SC1\n": "bash",
    } {
    assert_eq(detected(source), expected)
  }
}
