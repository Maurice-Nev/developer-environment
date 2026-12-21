# Shell functions - managed by chezmoi (developer-environment).

# mkcd DIR: create a directory and change into it.
mkcd() { mkdir -p -- "$1" && cd -- "$1"; }

# p, pi, prep, cheat: see project.zsh

# sshz [ssh options] HOST: ssh straight into the devenv shell that
# `dev remote-shell HOST` installed there; plain login shell (with a hint) if
# it is not installed. A plain `ssh HOST` stays the server's own shell.
sshz() {
  (( $# )) || { print -u2 "usage: sshz [ssh options] HOST"; return 1 }
  local dir
  if [[ $DEVENV_CONTEXT == remote && -n $DEVENV_SHELL_DIR ]]; then
    dir=${DEVENV_SHELL_DIR:t}  # hopping on from a server: same folder name
  else
    dir="devenv-shell-${DEVENV_REMOTE_SHELL_OWNER:-${USER:-$(id -un)}}"
  fi
  # Runs in the server's login shell (sh syntax).
  ssh -t "$@" "d=\"\$HOME/.local/share/$dir\"
    if [ -r \"\$d/.zshrc\" ] && command -v zsh >/dev/null 2>&1; then
      ZDOTDIR=\"\$d\" exec zsh -i
    fi
    echo 'sshz: no devenv shell here (dev remote-shell <host>), using the default shell' >&2
    exec \"\${SHELL:-/bin/sh}\" -l"
}
(( $+functions[compdef] )) && compdef sshz=ssh

# whereami: host or box, platform and container engine socket.
whereami() {
  print -r -- "context:  $DEVENV_CONTEXT"
  print -r -- "platform: $DEVENV_PLATFORM"
  print -r -- "mise:     $MISE_DATA_DIR"
}
