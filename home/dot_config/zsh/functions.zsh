# Shell functions - managed by chezmoi (developer-environment).

# mkcd DIR: create a directory and change into it.
mkcd() { mkdir -p -- "$1" && cd -- "$1"; }

# p: jump to a project below the projects directory (fzf picker).
p() {
  local root="$HOME/${DEVENV_PROJECTS_DIR:-src}" dir
  dir=$(cd "$root" && find . -mindepth 2 -maxdepth 4 -name .git -type d -prune 2>/dev/null \
    | sed 's|/\.git$||; s|^\./||' | sort | fzf --query="${1:-}" --select-1) || return
  cd -- "$root/$dir"
}

# whereami: host or box, platform and container engine socket.
whereami() {
  print -r -- "context:  $DEVENV_CONTEXT"
  print -r -- "platform: $DEVENV_PLATFORM"
  print -r -- "mise:     $MISE_DATA_DIR"
}
