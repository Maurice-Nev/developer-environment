# Shell functions - managed by chezmoi (developer-environment).

# mkcd DIR: create a directory and change into it.
mkcd() { mkdir -p -- "$1" && cd -- "$1"; }

# p, pi, prep, cheat: see project.zsh

# whereami: host or box, platform and container engine socket.
whereami() {
  print -r -- "context:  $DEVENV_CONTEXT"
  print -r -- "platform: $DEVENV_PLATFORM"
  print -r -- "mise:     $MISE_DATA_DIR"
}
