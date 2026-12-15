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
    p10k segment -s ${(U)tool} -f 66 -i "$icon" -t "${${p#*/installs/$tool/}%%/*}"
  done
}

# Ensure our segments are on the first line of the right prompt.
() {
  local seg idx
  for seg in devenv_runtimes kubecontext toolbox; do
    (( ${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[(Ie)$seg]} )) && continue
    idx=${POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[(i)newline]}
    POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS[idx,idx-1]=($seg)
  done
}

# Show kubernetes context only while typing a related command.
typeset -g POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND=${POWERLEVEL9K_KUBECONTEXT_SHOW_ON_COMMAND:-'kubectl|helm|kubens|kubectx|oc|istioctl|kogito|k9s|helmfile|flux|fluxctl|stern|kubeseal|skaffold|kubent|kubecolor|cmctl|sparkctl'}
