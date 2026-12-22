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
  _cheat_table \
    "#Files" \
    "%F{red}ls --tree%f / %F{red}lt%f [depth] [dir] :: tree (lt hides what .gitignore excludes)" \
    "%F{red}ll%f / %F{red}la%f :: long list with git status / with hidden files" \
    "%F{red}z%f dir / %F{red}zi%f :: jump to a folder you visited (zoxide) / pick one" \
    "%F{red}mkcd%f dir  %F{red}..%f  %F{red}...%f :: create + enter / up one / up two" \
    "#Search (fzf)" \
    "%F{red}Ctrl+R%f :: search the command history" \
    "%F{red}Ctrl+T%f / %F{red}Alt+C%f :: insert a file path / cd into a folder" \
    "#Git" \
    "%F{red}g%f %F{red}gs%f %F{red}gl%f %F{red}gd%f %F{red}gco%f :: git, status, log, diff, checkout" \
    "#Shell" \
    "%F{red}whereami%f :: which server and system" \
    "%F{red}sshz%f host :: ssh on to another server, into this shell there"
  print -P "  local additions: ${DEVENV_SHELL_DIR/#$HOME/~}/zshrc.local (kept on updates)"
  print -P "  %F{244}the workstation's p, pi, prep, mise and dev are not available here%f"
  (( $+functions[_devenv_help_footer] )) && _devenv_help_footer
  return 0
}
