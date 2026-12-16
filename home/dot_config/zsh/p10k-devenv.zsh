# Additions to powerlevel10k - managed by chezmoi (developer-environment).
# Sourced after ~/.p10k.zsh, so they survive `p10k configure` and work with
# every style (lean, classic, rainbow, pure). p10k reads its settings at the
# first prompt, so changing them here needs no reload.

# devenv_runtimes: runtime versions activated by mise. The version is read
# from the binary's path (…/mise/<platform>/installs/<tool>/<version>/bin/…),
# so the segment costs no subprocess. Non-mise (system) runtimes are not shown.
function prompt_devenv_runtimes() {
  local spec tool bin icon p
  for spec in node:node:NODE_ICON python:python3:PYTHON_ICON php:php:PHP_ICON \
              java:java:JAVA_ICON go:go:GO_ICON ruby:ruby:RUBY_ICON bun:bun:''; do
    tool=${spec%%:*}; spec=${spec#*:}; bin=${spec%%:*}; icon=${spec#*:}
    p=${commands[$bin]}
    [[ $p == */installs/$tool/*/* ]] || continue
    # mise links "24" -> "24.24.0"; :A resolves it without a subprocess.
    # -r: -i is the name of a p10k icon (NODE_ICON), not literal text.
    p=${p:A}
    p10k segment -r -s ${(U)tool} -b 4 -f 0 -i "$icon" -t "${${p#*/installs/$tool/}%%/*}"
  done
}

# devenv_missing: runtimes this directory asks for that are not installed
# (".nvmrc says 18, but no node 18"). Checked with mise on cd and after
# commands that install runtimes (prep, minstall, mise …), not on every
# prompt, so drawing the prompt stays free of subprocesses.
typeset -g _devenv_missing=""
_devenv_missing_update() {
  (( $+functions[_proj_missing] )) || return 0
  _devenv_missing=${(j: :)${(f)"$(_proj_missing)"}}
}
_devenv_missing_preexec() {
  [[ $1 == (prep|minstall|mise|mupgrade)(| *) ]] && typeset -g _devenv_missing_dirty=1
}
_devenv_missing_precmd() {
  (( ${_devenv_missing_dirty:-0} )) || return 0
  _devenv_missing_dirty=0
  _devenv_missing_update
}
autoload -Uz add-zsh-hook
add-zsh-hook chpwd _devenv_missing_update
add-zsh-hook preexec _devenv_missing_preexec
add-zsh-hook precmd _devenv_missing_precmd
_devenv_missing_update

function prompt_devenv_missing() {
  [[ -n $_devenv_missing ]] || return
  p10k segment -b 3 -f 0 -i '⚠' -t "${_devenv_missing//@/ } → prep"
}

# Ensure our segments are on the first line of the right prompt.
() {
  local seg idx
  for seg in devenv_missing devenv_runtimes kubecontext toolbox; do
    (( ${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[(Ie)$seg]} )) && continue
    idx=${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[(i)newline]}
    POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[idx,idx-1]=($seg)
  done
}

# Right prompt on the input line instead of the first line: the first line
# then never spans the whole width, so terminals do not re-wrap it when the
# window gets narrower (which leaves prompt fragments behind on resize).
() {
  local idx=${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[(i)newline]}
  (( idx > $#POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS )) && return
  (( idx == 1 )) && return  # already moved
  local -a first=(${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[1,idx-1]})
  local -a rest=(${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[idx+1,-1]})
  typeset -ga POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(newline $first $rest)
}

# Show kubernetes context only while typing a related command.
typeset -g POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND=${POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND:-'kubectl|helm|kubens|kubectx|oc|istioctl|kogito|k9s|helmfile|flux|fluxctl|stern|kubeseal|skaffold|kubent|kubecolor|cmctl|sparkctl'}

# ---------------------------------------------------------------- git status auto refresh
# p10k computes the git status only when a new prompt is drawn. This re-queries
# gitstatusd while the prompt waits for input, so changes made elsewhere (VS
# Code, another terminal) show up without pressing Enter. The query is async
# and cheap; p10k redraws the prompt when the answer arrives.
# Interval in seconds; 0 disables it (set in ~/.zshrc.local or ~/.zshenv.local).
typeset -gi DEVENV_GIT_REFRESH_SECONDS=${DEVENV_GIT_REFRESH_SECONDS:-3}

function _devenv_git_refresh() {
  # Only at an idle prompt, never while a completion menu is open.
  zle || return 0
  [[ $WIDGET == *complet* || $WIDGET == *menu* ]] && return 0
  # Relies on p10k internals (pinned version); skip silently if they change.
  (( $+functions[gitstatus_query_p9k_] && $+functions[_p9k_vcs_resume] )) || return 0
  (( ${_p9k_vcs_index:-0} && $+GITSTATUS_DAEMON_PID_POWERLEVEL9K )) || return 0
  [[ -n ${_p9k__cwd_a:-} && ${VCS_STATUS_RESULT:-} == ok-* ]] || return 0
  # A query is already in flight.
  (( $+_p9k__gitstatus_next_dir )) && return 0
  gitstatus_query_p9k_ -d "$_p9k__cwd_a" -t 0 -c '_p9k_vcs_resume 1' POWERLEVEL9K 2>/dev/null
  return 0
}

if (( DEVENV_GIT_REFRESH_SECONDS > 0 )); then
  # TMOUT + TRAPALRM: zsh raises ALRM after TMOUT idle seconds at the prompt
  # and re-arms it after the trap ran.
  TMOUT=$DEVENV_GIT_REFRESH_SECONDS
  TRAPALRM() { _devenv_git_refresh }
fi
