# Shell functions - managed by chezmoi (developer-environment).

# mkcd DIR: create a directory and change into it.
mkcd() { mkdir -p -- "$1" && cd -- "$1"; }

# p, pi, prep, cheat: see project.zsh

# sshz [ssh options] HOST: ssh straight into the devenv shell that
# `dev remote-shell HOST` installed there; plain login shell (with a hint) if
# it is not installed. A plain `ssh HOST` stays the server's own shell.
# Normally just `ssh -P devenv`: the start command sits in ~/.ssh/config
# (Match tagged devenv), so the command line, which terminals show in the
# title, stays short. Spelled out when that block does not apply (on a
# server, or with another owner name).
sshz() {
  (( $# )) || { print -u2 "usage: sshz [ssh options] HOST | sshz add|edit|rm [HOST] | sshz keyalias | sshz vscode HOST|all | sshz list | sshz run TARGET CMD | sshz export [PATH] | sshz import FILE"; return 1 }
  case $1 in
    (-l|--list|list) _sshz_list; return ;;
    # Guided editing of ~/.ssh/config.d (dev ssh-host in the devenv repo).
    (run)
      shift; _devenv_lab "sshz run" run "$@"; return ;;
    (vscode)
      (( $+commands[dev] )) || { print -u2 "sshz vscode: only on the workstation (needs dev)"; return 1 }
      shift; dev vscode-server "$@"; return ;;
    (backup|export|restore|import)
      (( $+commands[dev] )) || { print -u2 "sshz $1: only on the workstation (needs dev)"; return 1 }
      local sub=ssh-backup; [[ $1 == (restore|import) ]] && sub=ssh-restore
      shift; dev $sub "$@"; return ;;
    (add|edit|rm|remove|delete|keyalias)
      (( $+commands[dev] )) || { print -u2 "sshz $1: only on the workstation (needs dev)"; return 1 }
      if [[ $1 == (rm|remove|delete) ]]; then shift; dev ssh-host remove "$@"; else dev ssh-host "$@"; fi
      return ;;
  esac
  if [[ $DEVENV_CONTEXT != remote && -z $DEVENV_REMOTE_SHELL_OWNER ]]; then
    ssh -P devenv "$@"
    return
  fi
  local dir
  if [[ $DEVENV_CONTEXT == remote && -n $DEVENV_SHELL_DIR ]]; then
    dir=${DEVENV_SHELL_DIR:t}  # hopping on from a server: same folder name
  else
    dir="devenv-shell-${DEVENV_REMOTE_SHELL_OWNER}"
  fi
  # Runs in the server's login shell (sh syntax).
  ssh -t "$@" "d=\"\$HOME/.local/share/$dir\"
    if [ -r \"\$d/.zshrc\" ] && command -v zsh >/dev/null 2>&1; then
      DEVENV_BANNER_SHOWN=1 ZDOTDIR=\"\$d\" exec zsh -i
    fi
    echo 'sshz: no devenv shell here (dev remote-shell <host>), using the default shell' >&2
    exec \"\${SHELL:-/bin/sh}\" -l"
}
# nettree [--scan] [--all] [--no-ssh]: this machine's network as a tree
# (interfaces, VPN, SSH hosts, Proxmox VMs); dev net in the devenv repo.
nettree() {
  (( $+commands[dev] )) || { print -u2 "nettree: only on the workstation (needs dev)"; return 1 }
  dev net "$@"
}

# Homelab helpers (lib/lab.py): labstatus [TARGET], labdisk [TARGET...], labcopy [SRC DEST], certs, fwd HOST [PORT], myip.
_devenv_lab() {
  (( $+commands[dev] )) || { print -u2 "$1: only on the workstation (needs dev)"; return 1 }
  local sub=$2; shift 2
  dev lab $sub "$@"
}
labstatus() { _devenv_lab labstatus status "$@" }
labdisk()   { _devenv_lab labdisk disk "$@" }
labcopy()   { _devenv_lab labcopy copy "$@" }
certs()     { _devenv_lab certs certs "$@" }
fwd()       { _devenv_lab fwd fwd "$@" }
myip()      { _devenv_lab myip myip "$@" }
# completion: host names from ~/.ssh/config.d (no patterns)
_devenv_ssh_names() {
  local f line
  for f in ~/.ssh/config.d/*.conf(N); do
    for line in "${(@f)$(<$f)}"; do
      [[ $line =~ '^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+([^#]*)' ]] || continue
      print -rl -- ${${=match[1]}:#*[\*\?\!]*}
    done
  done
}
_fwd() { (( CURRENT == 2 )) && compadd -- ${(u)${(f)"$(_devenv_ssh_names)"}} }
(( $+functions[compdef] )) && compdef _fwd fwd
# labdisk/labstatus: any number of host names
_labhosts() { compadd -- ${(u)${(f)"$(_devenv_ssh_names)"}} }
(( $+functions[compdef] )) && compdef _labhosts labdisk labstatus
_labcopy() {
  (( CURRENT == 2 )) && compadd -- status log stop forget
  compadd -S : -- local ${(u)${(f)"$(_devenv_ssh_names)"}}
  _files -/
}
(( $+functions[compdef] )) && compdef _labcopy labcopy

# _sshz_list: hosts from ~/.ssh/config and its config.d files, grouped by
# file, with user@address as ssh resolves them (ssh -G, no connection).
_sshz_list() {
  local f line h name info user addr
  local -a files hosts
  local -A seen
  files=(~/.ssh/config(N) ~/.ssh/config.d/*.conf(N))
  for f in $files; do
    hosts=()
    for line in "${(@f)$(<$f)}"; do
      [[ $line =~ '^[[:space:]]*[Hh][Oo][Ss][Tt][[:space:]]+([^#]*)' ]] || continue
      for h in ${=match[1]}; do
        [[ $h == *[*?!]* || -n ${seen[$h]} ]] && continue
        seen[$h]=1; hosts+=($h)
      done
    done
    (( $#hosts )) || continue
    name=${f:t}; [[ $f == */config ]] && name=config
    print -P "%B${name%.conf}%b"
    for h in $hosts; do
      info=$(ssh -G "$h" 2>/dev/null)
      user=${${(M)${(f)info}:#user *}#user }
      addr=${${(M)${(f)info}:#hostname *}#hostname }
      print -P "  %F{red}${(r:12:)h}%f ${user}@${addr}"
    done
  done
  (( $#seen )) || print "no hosts in ~/.ssh/config or ~/.ssh/config.d/*.conf"
}
(( $+functions[compdef] )) && compdef sshz=ssh

# whereami: host or box, platform and container engine socket.
whereami() {
  print -r -- "context:  $DEVENV_CONTEXT"
  print -r -- "platform: $DEVENV_PLATFORM"
  print -r -- "mise:     $MISE_DATA_DIR"
}
