# Aliases - managed by chezmoi (developer-environment).

alias ls='ls --color=auto'
alias ll='ls -lh'
alias la='ls -lAh'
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
