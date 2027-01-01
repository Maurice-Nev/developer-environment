# Project helpers - managed by chezmoi (developer-environment).
#   p [name]   jump to a project (fzf)
#   pi         project info: box, git identity, versions, package manager
#   prep       install what this project needs (runtimes + dependencies), asks first
#   cheat      list all shortcuts; cheat COMMAND: details (help.zsh)
# Runtimes a git project asks for but are missing: hint on cd, prompt segment.
# Python: a .venv in the project (or a parent up to the git root) is activated
# on cd and deactivated when you leave.

# ---------------------------------------------------------------- helpers

# _proj_root: git root of $PWD in REPLY (no subprocess). Outside a git
# project: REPLY=$PWD and status 1.
_proj_root() {
  local d=$PWD
  while [[ $d != / ]]; do
    [[ -e $d/.git ]] && { REPLY=$d; return 0 }
    d=${d:h}
  done
  REPLY=$PWD
  return 1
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

# _proj_missing: runtimes the current git project asks for (a version file or
# mise.toml inside the project) that are not installed, as tool@version lines.
# Outside git projects and for global defaults nothing is reported.
_proj_missing() {
  (( $+commands[mise] )) || return 0
  _proj_root || return 0
  setopt local_options extended_glob
  local root=${REPLY:A} line src
  for line in ${(f)"$(mise ls --current --missing --no-header 2>/dev/null)"}; do
    # "<tool>  <version> (missing)  <source file>  <requested>"
    src=${line#*\(missing\)}
    src=${src##[[:space:]]##}
    src=${src%[[:space:]]##[^[:space:]]##}
    src=${${src%%[[:space:]]##}/#\~/$HOME}
    [[ ${src:A} == $root/* ]] && print -r -- "${${=line}[1]}@${${=line}[2]}"
  done
  return 0
}

# ---------------------------------------------------------------- missing runtimes
# _devenv_missing holds what _proj_missing reports here; the prompt segment
# devenv_missing (p10k-devenv.zsh) shows it. Updated on cd and after commands
# that install runtimes, never while drawing the prompt. On cd a hint is
# printed once per project (not again for its subdirectories).
typeset -g _devenv_missing="" _proj_missing_seen=""
_proj_missing_check() {  # $1 = print: announce a newly entered project
  _devenv_missing=${(j: :)${(f)"$(_proj_missing)"}}
  local key=""
  if [[ -n $_devenv_missing ]]; then _proj_root; key="$REPLY|$_devenv_missing"; fi
  if [[ $1 == print && -n $key && $key != "$_proj_missing_seen" ]]; then
    print -P "%F{yellow}⚠ missing: ${_devenv_missing//@/ } → prep%f"
  fi
  _proj_missing_seen=$key
}
_proj_missing_chpwd() { _proj_missing_check print }
_proj_missing_preexec() {
  [[ $1 == (prep|minstall|mise|mupgrade)(| *) ]] && typeset -g _proj_missing_dirty=1
  return 0
}
_proj_missing_precmd() {
  (( ${_proj_missing_dirty:-0} )) || return 0
  _proj_missing_dirty=0
  _proj_missing_check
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
add-zsh-hook chpwd _proj_missing_chpwd
add-zsh-hook preexec _proj_missing_preexec
add-zsh-hook precmd _proj_missing_precmd
_proj_auto_venv
_proj_missing_check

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
  local line answer
  local -a steps
  local -a runtimes=(${(f)"$(_proj_missing)"})
  (( $#runtimes )) && steps+=("runtimes|mise install ${(j: :)${(u)runtimes%%@*}}")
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
  (( $# )) && { _devenv_help "$1"; return }
  _cheat_table \
    "#Projects" \
    "%F{red}p%f [name] :: jump to a project (fzf)" \
    "%F{red}pi%f :: what this project is and needs" \
    "%F{red}prep%f :: install runtimes + dependencies here (asks first)" \
    "%F{red}code .%f :: open in VS Code, attached to this box" \
    "#Runtimes (mise)" \
    "%F{red}mcurrent%f :: active versions here" \
    "%F{red}minstall%f :: install the versions this project asks for" \
    "%F{red}mise use%f node@20 :: pin a version for this project (writes mise.toml)" \
    "%F{red}mupgrade%f / %F{red}mdoctor%f :: upgrade versions (interactive) / mise doctor" \
    "${_cheat_shared[@]}" \
    "%F{red}dev git-profile list%f :: which git identity applies in which folder" \
    "#Shell" \
    "%F{red}whereami%f :: host or box, platform, mise folder" \
    "#Servers" \
    "%F{red}sshz%f host :: ssh into your own shell there (dev remote-shell host sets it up)" \
    "%F{red}sshz list%f :: all hosts by group" \
    "%F{red}sshz add%f [--scan [net]] :: guided new server, optionally picked from a network scan" \
    "%F{red}sshz edit%f / %F{red}rm%f [host] :: change / remove a server (also the VS Code folder)" \
    "%F{red}sshz export%f [path] / %F{red}import%f file :: encrypted backup of keys and server list" \
    "%F{red}sshz vscode%f host|all :: copy the VS Code Server there (server needs no internet)" \
    "%F{red}nettree%f [--scan] :: network tree: VPN, servers, Proxmox VMs (--scan: unknown devices)" \
    "%F{red}nettree --services%f :: ports and containers per server" \
    "%F{red}nettree --watch%f / %F{red}--mermaid%f :: live view / network diagram as Mermaid" \
    "%F{red}nettree name%f ip label :: your name for a device in scans" \
    "#Homelab" \
    "%F{red}labstatus%f [group|host] [--watch] :: uptime, load, RAM, disks, updates of all servers (live)" \
    "%F{red}labdisk%f host host ... :: live disk activity side by side, like htop (MB/s, IOPS, busy)" \
    "%F{red}labcopy%f (guided) | host:/src host:/dest :: copy between servers directly, or from/to here (/path); %F{red}labcopy status%f" \
    "%F{red}sshz run%f target 'cmd' :: run a command on several servers at once (asks first)" \
    "%F{red}fwd%f host [port] :: a server's port on localhost, opens the browser (Ctrl+C ends)" \
    "%F{red}certs%f :: TLS certificate expiry of your servers and domains" \
    "%F{red}myip%f :: public IP, way out (VPN?), DNS servers" \
    "#Boxes (host terminal)" \
    "%F{red}dev enter%f [box] :: enter a box (default: dev)" \
    "%F{red}dev status%f / %F{red}doctor%f :: boxes up to date? / check everything, with fixes" \
    "%F{red}dev update%f box :: rebuild its image and recreate it (asks first)" \
    "%F{red}dev help%f :: all dev commands"
  (( $+functions[_devenv_help_footer] )) && _devenv_help_footer
  return 0
}

# p: jump to a project, then a short look at what it needs.
p() {
  local root="$HOME/${DEVENV_PROJECTS_DIR:-src}" dir
  dir=$(cd "$root" && find . -mindepth 2 -maxdepth 4 -name .git -type d -prune 2>/dev/null \
    | sed 's|/\.git$||; s|^\./||' | sort | fzf --query="${1:-}" --select-1) || return
  cd -- "$root/$dir"  # missing runtimes are announced by the cd hook
}
