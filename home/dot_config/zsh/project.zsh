# Project helpers - managed by chezmoi (developer-environment).
#   p [name]   jump to a project (fzf), then show what it needs
#   pi         project info: box, git identity, versions, package manager
#   prep       install what this project needs (runtimes + dependencies), asks first
#   cheat      list all shortcuts
# Python: a .venv in the project (or a parent up to the git root) is activated
# on cd and deactivated when you leave.

# ---------------------------------------------------------------- helpers

# _proj_root: git root of $PWD, or $PWD (no subprocess).
_proj_root() {
  local d=$PWD
  while [[ $d != / ]]; do
    [[ -e $d/.git ]] && { REPLY=$d; return 0 }
    d=${d:h}
  done
  REPLY=$PWD
}

# _proj_pm: package manager / dependency tool of the project in $PWD.
# Prints "name|install command" lines (several for mixed projects).
_proj_deps() {
  [[ -f pnpm-lock.yaml ]]     && print -r -- "pnpm|pnpm install"
  [[ -f yarn.lock ]]          && print -r -- "yarn|yarn install"
  [[ -f bun.lockb || -f bun.lock ]] && print -r -- "bun|bun install"
  [[ -f package-lock.json ]]  && print -r -- "npm|npm ci"
  [[ -f package.json && ! -f pnpm-lock.yaml && ! -f yarn.lock && ! -f package-lock.json && ! -f bun.lockb && ! -f bun.lock ]] \
                              && print -r -- "npm|npm install"
  [[ -f uv.lock ]]            && print -r -- "uv|uv sync"
  [[ -f poetry.lock ]]        && print -r -- "poetry|poetry install"
  [[ -f requirements.txt && ! -f uv.lock && ! -f poetry.lock ]] \
                              && print -r -- "pip|_proj_venv && .venv/bin/pip install -r requirements.txt"
  [[ -f pyproject.toml && ! -f uv.lock && ! -f poetry.lock && ! -f requirements.txt ]] \
                              && print -r -- "pip|_proj_venv && .venv/bin/pip install -e ."
  [[ -f Gemfile ]]            && print -r -- "bundler|bundle install"
  [[ -f go.mod ]]             && print -r -- "go|go mod download"
  [[ -f Cargo.toml ]]         && print -r -- "cargo|cargo fetch"
  [[ -f composer.json ]]      && print -r -- "composer|composer install"
  [[ -f platformio.ini ]]     && print -r -- "platformio|pio pkg install"
  return 0
}

# _proj_venv: create .venv with the Python mise selected here (if missing).
_proj_venv() {
  [[ -d .venv ]] && return 0
  print -P "%F{244}creating .venv with $(python3 --version 2>&1)%f"
  python3 -m venv .venv && _proj_auto_venv
}

# _proj_missing: runtimes this directory asks for that are not installed.
_proj_missing() {
  (( $+commands[mise] )) || return 0
  mise ls --current --missing --no-header 2>/dev/null | awk '{print $1"@"$2}'
}

# ---------------------------------------------------------------- python venv on cd

_proj_auto_venv() {
  local d=$PWD root
  _proj_root; root=$REPLY
  while :; do
    if [[ -r $d/.venv/bin/activate ]]; then
      [[ $VIRTUAL_ENV == $d/.venv ]] && return 0
      (( $+functions[deactivate] )) && deactivate
      VIRTUAL_ENV_DISABLE_PROMPT=1 source "$d/.venv/bin/activate"
      return 0
    fi
    [[ $d == $root || $d == / ]] && break
    d=${d:h}
  done
  # Left the project: drop a venv we activated.
  if [[ -n $VIRTUAL_ENV ]] && (( $+functions[deactivate] )); then
    [[ $PWD/ == ${VIRTUAL_ENV:h}/* ]] || deactivate
  fi
}
autoload -Uz add-zsh-hook
add-zsh-hook chpwd _proj_auto_venv
_proj_auto_venv

# ---------------------------------------------------------------- commands

# pi: what is this project and what does it need?
pi() {
  local root missing deps email
  _proj_root; root=$REPLY
  print -P "%B${root:t}%b  %F{244}${root/#$HOME/~}%f"
  print -P "  box       %F{red}${DEVENV_CONTEXT:-host}%f"
  email=$(git config user.email 2>/dev/null)
  if [[ -n $email ]]; then
    print -P "  git       $email"
  else
    print -P "  git       %F{yellow}no identity here (dev git-profile list)%f"
  fi
  if (( $+commands[mise] )); then
    print -P "  versions  $(mise current 2>/dev/null | tr '\n' ' ')"
    missing=$(_proj_missing | tr '\n' ' ')
    [[ -n ${missing// } ]] && print -P "  %F{yellow}missing   $missing -> prep%f"
  fi
  deps=$(_proj_deps | cut -d'|' -f1 | sort -u | tr '\n' ' ')
  if [[ -n $deps ]]; then
    print -P "  deps      $deps"
  else
    print -P "  deps      %F{244}none detected%f"
  fi
  [[ -n $VIRTUAL_ENV ]] && print -P "  venv      ${VIRTUAL_ENV/#$HOME/~}"
  return 0
}

# prep: install runtimes (mise) and dependencies of this project. Asks first.
prep() {
  local missing line answer
  local -a steps
  missing=$(_proj_missing | tr '\n' ' ')
  [[ -n ${missing// } ]] && steps+=("runtimes|mise install")
  while IFS= read -r line; do [[ -n $line ]] && steps+=("$line"); done < <(_proj_deps)
  if (( ! $#steps )); then
    print -P "%F{green}nothing to do here%f (runtimes installed, no dependency file found)"
    return 0
  fi
  print -P "%Bprep%b will run in ${PWD/#$HOME/~}:"
  for line in $steps; do print -P "  %F{red}${line%%|*}%f  ${line#*|}"; done
  read -q "answer?run these? [y/N] " || { print; return 1 }
  print
  for line in $steps; do
    print -P "%F{244}\$ ${line#*|}%f"
    eval "${line#*|}" || { print -P "%F{red}failed:%f ${line#*|}"; return 1 }
  done
  print -P "%F{green}ready%f"
}

# cheat: all shortcuts in one place.
cheat() {
  print -P "%BProjects%b"
  print -P "  %F{red}p%f [name]     jump to a project (fzf)"
  print -P "  %F{red}pi%f           what this project is and needs"
  print -P "  %F{red}prep%f         install runtimes + dependencies here (asks first)"
  print -P "  %F{red}code .%f       open in VS Code, attached to this box"
  print -P "%BRuntimes (mise)%b"
  print -P "  %F{red}mcurrent%f     active versions here"
  print -P "  %F{red}minstall%f     install the versions this project asks for"
  print -P "  mise use node@20   pin a version for this project (writes mise.toml)"
  print -P "%BFiles%b"
  print -P "  %F{red}ls --tree%f / %F{red}lt%f [depth] [dir]   tree;  %F{red}ll%f, %F{red}la%f lists;  %F{red}z%f dir  jump (zoxide)"
  print -P "%BGit%b"
  print -P "  %F{red}gs%f status  %F{red}gl%f log  %F{red}gd%f diff  %F{red}gco%f checkout   identity comes from the folder"
  print -P "%BBoxes%b (host terminal)"
  print -P "  %F{red}dev enter%f [box]   %F{red}dev status%f   %F{red}dev doctor%f   %F{red}dev update%f <box>   %F{red}dev help%f"
}

# p: jump to a project, then a short look at what it needs.
p() {
  local root="$HOME/${DEVENV_PROJECTS_DIR:-src}" dir missing
  dir=$(cd "$root" && find . -mindepth 2 -maxdepth 4 -name .git -type d -prune 2>/dev/null \
    | sed 's|/\.git$||; s|^\./||' | sort | fzf --query="${1:-}" --select-1) || return
  cd -- "$root/$dir" || return
  missing=$(_proj_missing | tr '\n' ' ')
  [[ -n ${missing// } ]] && print -P "%F{yellow}missing runtimes: $missing-> prep%f"
  return 0
}
