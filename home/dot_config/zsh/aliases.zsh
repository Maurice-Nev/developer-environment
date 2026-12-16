# Aliases - managed by chezmoi (developer-environment).

# ls is eza when available (pinned in host/versions.env): icons, git status,
# `ls --tree`. Flags differ a bit from GNU ls (e.g. -h = header, sizes are
# human-readable anyway); `command ls` is the plain one.
if (( $+commands[eza] )); then
  alias ls='eza --group-directories-first --icons=auto'
  alias ll='ls -l --git'
  alias la='ls -la --git'
  # Tree, two levels deep, without what .gitignore excludes: lt, lt 3, lt src
  lt() {
    local level=2
    [[ $1 == <-> ]] && { level=$1; shift }
    eza --group-directories-first --icons=auto --tree --level=$level --git-ignore "$@"
  }
else
  alias ls='ls --color=auto'
  alias ll='ls -lh'
  alias la='ls -lAh'
fi
alias grep='grep --color=auto'
alias ..='cd ..'
alias ...='cd ../..'

# git
alias g='git'
alias gs='git status -sb'
alias gl='git log --oneline --graph --decorate -20'
alias gd='git diff'
alias gco='git checkout'

# mise (runtime versions). Nothing installs or upgrades implicitly.
alias mcurrent='mise current'          # active versions in this directory
alias minstall='mise install'          # install versions required here
alias mupgrade='mise upgrade --interactive'
alias mdoctor='mise doctor'
