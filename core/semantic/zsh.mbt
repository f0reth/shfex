///|
/// Zsh と、その標準のモジュール、補完、行編集が使う変数。
fn is_zsh_parameter(name : String) -> Bool {
  name.has_prefix("ZSH") ||
  name.has_prefix("ZLE") ||
  name.has_prefix("zle_") ||
  name.has_prefix("PROMPT") ||
  name.has_prefix("RPROMPT") ||
  name.has_prefix("REPORT") ||
  name.has_prefix("dis_") ||
  name.has_prefix("vcs_info_msg_") ||
  // `precmd_functions` など。
  name.has_suffix("_functions") ||
  name
  is ("ARGC"
  | "BUFFER"
  | "BUFFERLINES"
  | "COMPLETION_WAITING_DOTS"
  | "CONTEXT"
  | "CURRENT"
  | "CURSOR"
  | "CUTBUFFER"
  | "DIRSTACKSIZE"
  | "EPOCHREALTIME"
  | "EPOCHSECONDS"
  | "FPATH"
  | "IPREFIX"
  | "ISUFFIX"
  | "KEYMAP"
  | "KEYS"
  | "KEYTIMEOUT"
  | "LASTWIDGET"
  | "LBUFFER"
  | "LISTMAX"
  | "LOGCHECK"
  | "MANPATH"
  | "MARK"
  | "MATCH"
  | "MBEGIN"
  | "MEND"
  | "MENUSELECT"
  | "NULLCMD"
  | "NUMERIC"
  | "POSTDISPLAY"
  | "POSTEDIT"
  | "PREDISPLAY"
  | "PREFIX"
  | "QIPREFIX"
  | "QISUFFIX"
  | "RBUFFER"
  | "READNULLCMD"
  | "REGION_ACTIVE"
  | "REPLY"
  | "RPS1"
  | "RPS2"
  | "SAVEHIST"
  | "SPROMPT"
  | "SUFFIX"
  | "TMPPREFIX"
  | "TRY_BLOCK_ERROR"
  | "TRY_BLOCK_INTERRUPT"
  | "WATCH"
  | "WATCHFMT"
  | "WIDGET"
  | "WORDCHARS"
  | "aliases"
  | "argv"
  | "bg"
  | "bg_bold"
  | "bold_color"
  | "builtins"
  | "cdpath"
  | "colors"
  | "commands"
  | "comppostfuncs"
  | "compprefuncs"
  | "compstate"
  | "context"
  | "curcontext"
  | "dirstack"
  | "epochtime"
  | "errnos"
  | "expl"
  | "fg"
  | "fg_bold"
  | "fg_no_bold"
  | "fignore"
  | "fpath"
  | "funcfiletrace"
  | "funcsourcetrace"
  | "funcstack"
  | "functions"
  | "functrace"
  | "galiases"
  | "histchars"
  | "history"
  | "historywords"
  | "jobdirs"
  | "jobstates"
  | "jobtexts"
  | "keymaps"
  | "killring"
  | "langinfo"
  | "line"
  | "mailpath"
  | "manpath"
  | "mapfile"
  | "match"
  | "mbegin"
  | "mend"
  | "module_path"
  | "modules"
  | "nameddirs"
  | "opt_args"
  | "options"
  | "parameters"
  | "patchars"
  | "path"
  | "pipestatus"
  | "prompt"
  | "psvar"
  | "region_highlight"
  | "reply"
  | "reset_color"
  | "reswords"
  | "saliases"
  | "service"
  | "signals"
  | "state"
  | "state_descr"
  | "status"
  | "sysparams"
  | "termcap"
  | "terminfo"
  | "userdirs"
  | "usergroups"
  | "watch"
  | "widgets"
  | "words"
  | "zsh_eval_context"
  | "zsh_loaded_plugins"
  | "zsh_scheduled_events"
  | "zstyle")
}

///|
/// `${name...}` の名前より前にあるフラグと記号。
fn Collector::zsh_prefix(
  self : Collector,
  expansion : @ast.ParameterExpansion,
) -> String {
  let prefix = StringBuilder()
  for child in expansion.0.children {
    match child {
      Token({ kind: ParameterOpen, .. }) => ()
      Token({ kind: ParameterOperator, .. } as token) =>
        prefix.write_view(token.text(self.source))
      _ => break
    }
  }
  prefix.to_string()
}

///|
/// `(P)` や `(e)` のように、値から参照する変数が決まるフラグがある。
fn is_indirect(prefix : String) -> Bool {
  // 引数を取るフラグの中身は区別しない。
  prefix.has_prefix("(") && (prefix.contains("P") || prefix.contains("e"))
}

///|
/// Zsh だけにあるコマンド。該当しなければ false を返す。
fn Collector::zsh_command(
  self : Collector,
  name : String,
  arguments : ArrayView[@syntax.Node],
  scope : Scope,
) -> Bool {
  let text = (word : @syntax.Node) => self.source[word.start:word.end]
  match name {
    "integer" | "float" => self.declaration(name, arguments, scope)
    // 引数の内容に応じて、複数の変数を設定する。
    "zparseopts" => self.program.is_opaque = true
    "setopt" =>
      if arguments.any(argument => is_option(text(argument), "allexport")) {
        self.program.exports_all = true
      }
    _ => return false
  }
  true
}
