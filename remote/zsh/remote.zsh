# Server versions of workstation helpers - installed by `dev remote-shell`.
# Sourced after aliases.zsh and functions.zsh; replaces what only makes sense
# on the workstation (projects, mise, boxes).

# whereami: which server, user and system.
whereami() {
  local os=linux line
  if [[ -r /etc/os-release ]]; then
    for line in "${(@f)$(</etc/os-release)}"; do
      [[ $line == PRETTY_NAME=* ]] && os=${${line#PRETTY_NAME=}//\"/}
    done
  fi
  print -r -- "host:     ${HOST}"
  print -r -- "user:     ${USER:-$(id -un)}"
  print -r -- "system:   $os ($(uname -m))"
  print -r -- "address:  ${${(z)$(hostname -I 2>/dev/null)}[1]:-?}"
  print -r -- "shell:    ${DEVENV_SHELL_DIR/#$HOME/~}"
}

# cheat: shortcuts available in this shell.
cheat() {
  (( $# )) && { _devenv_help "$1"; return }
  print -P "%BFiles%b"
  print -P "  %F{red}ls --tree%f / %F{red}lt%f [depth] [dir]   tree;  %F{red}ll%f, %F{red}la%f lists;  %F{red}mkcd%f dir  create + enter"
  print -P "  %F{red}z%f dir       jump to a directory you visited (zoxide);  %F{red}..%f  %F{red}...%f  up"
  print -P "%BSearch (fzf)%b"
  print -P "  %F{red}Ctrl+R%f history   %F{red}Ctrl+T%f insert a file   %F{red}Alt+C%f cd into a directory"
  print -P "%BGit%b"
  print -P "  %F{red}g%f git  %F{red}gs%f status  %F{red}gl%f log  %F{red}gd%f diff  %F{red}gco%f checkout"
  print -P "%BShell%b"
  print -P "  %F{red}whereami%f   which server and system"
  print -P "  %F{red}sshz%f host  ssh on to another server, into this shell there"
  print -P "  local additions: ${DEVENV_SHELL_DIR/#$HOME/~}/zshrc.local (kept on updates)"
  print -P "  %F{244}the workstation's p, pi, prep, mise and dev are not available here%f"
  (( $+functions[_devenv_help_footer] )) && _devenv_help_footer
  return 0
}
