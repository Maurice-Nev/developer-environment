# Prompt colors: calm pastels on dark (inspired by Catppuccin Macchiato).
# Loaded after ~/.p10k.zsh, so everything here wins. Change a color by
# editing the palette below, then `exec zsh`.
#
# Truecolor (#rrggbb). Terminals without truecolor get the nearest 256 color.
[[ $COLORTERM == (24bit|truecolor) ]] || zmodload zsh/nearcolor 2>/dev/null

# ---------------------------------------------------------------- palette
typeset -gA devenv_c=(
  crust    '#181926'  # darkest: text on light backgrounds
  base     '#24273a'
  surface  '#363a4f'  # dark segment background
  overlay  '#494d64'  # second dark background
  text     '#cad3f5'  # light text
  subtext  '#a5adcb'
  blue     '#8aadf4'
  lavender '#b7bdf8'
  teal     '#8bd5ca'
  green    '#a6da95'
  yellow   '#eed49f'
  peach    '#f5a97f'
  red      '#ed8796'
  mauve    '#c6a0f6'
  pink     '#f5bde6'
)

# ---------------------------------------------------------------- left
typeset -g POWERLEVEL9K_OS_ICON_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_OS_ICON_FOREGROUND=$devenv_c[text]

typeset -g POWERLEVEL9K_DIR_BACKGROUND=$devenv_c[blue]
typeset -g POWERLEVEL9K_DIR_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_DIR_SHORTENED_FOREGROUND=$devenv_c[overlay]
typeset -g POWERLEVEL9K_DIR_ANCHOR_FOREGROUND=$devenv_c[crust]
typeset -g POWERLEVEL9K_DIR_ANCHOR_BOLD=true
typeset -g POWERLEVEL9K_DIR_{NOT_WRITABLE,NON_EXISTENT}_BACKGROUND=$devenv_c[peach]

# Git: segment color shows the state, text stays dark.
typeset -g POWERLEVEL9K_VCS_CLEAN_BACKGROUND=$devenv_c[green]
typeset -g POWERLEVEL9K_VCS_MODIFIED_BACKGROUND=$devenv_c[yellow]
typeset -g POWERLEVEL9K_VCS_UNTRACKED_BACKGROUND=$devenv_c[teal]
typeset -g POWERLEVEL9K_VCS_CONFLICTED_BACKGROUND=$devenv_c[red]
typeset -g POWERLEVEL9K_VCS_LOADING_BACKGROUND=$devenv_c[overlay]
typeset -g POWERLEVEL9K_VCS_{CLEAN,MODIFIED,UNTRACKED,CONFLICTED}_FOREGROUND=$devenv_c[base]
typeset -g DEVENV_P10K_VCS_META="%F{$devenv_c[surface]}"
typeset -g DEVENV_P10K_VCS_{CLEAN,MODIFIED,UNTRACKED}="%F{$devenv_c[base]}"
typeset -g DEVENV_P10K_VCS_CONFLICTED="%F{$devenv_c[crust]}"

typeset -g POWERLEVEL9K_PROMPT_CHAR_OK_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=$devenv_c[green]
typeset -g POWERLEVEL9K_PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=$devenv_c[red]

# ---------------------------------------------------------------- right
typeset -g POWERLEVEL9K_STATUS_{OK,OK_PIPE}_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_STATUS_{OK,OK_PIPE}_FOREGROUND=$devenv_c[green]
typeset -g POWERLEVEL9K_STATUS_{ERROR,ERROR_SIGNAL,ERROR_PIPE}_BACKGROUND=$devenv_c[red]
typeset -g POWERLEVEL9K_STATUS_{ERROR,ERROR_SIGNAL,ERROR_PIPE}_FOREGROUND=$devenv_c[base]

typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_BACKGROUND=$devenv_c[overlay]
typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_FOREGROUND=$devenv_c[yellow]
typeset -g POWERLEVEL9K_BACKGROUND_JOBS_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_BACKGROUND_JOBS_FOREGROUND=$devenv_c[teal]

# Runtimes from mise (own segment) and the box name.
typeset -g POWERLEVEL9K_DEVENV_RUNTIMES_BACKGROUND=$devenv_c[lavender]
typeset -g POWERLEVEL9K_DEVENV_RUNTIMES_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_{TOOLBOX,CONTEXT}_BACKGROUND=$devenv_c[pink]
typeset -g POWERLEVEL9K_{TOOLBOX,CONTEXT}_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_CONTEXT_{ROOT,REMOTE,REMOTE_SUDO}_BACKGROUND=$devenv_c[peach]
typeset -g POWERLEVEL9K_CONTEXT_{ROOT,REMOTE,REMOTE_SUDO}_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_KUBECONTEXT_DEFAULT_BACKGROUND=$devenv_c[mauve]
typeset -g POWERLEVEL9K_KUBECONTEXT_DEFAULT_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_{VIRTUALENV,ANACONDA,PYENV}_BACKGROUND=$devenv_c[teal]
typeset -g POWERLEVEL9K_{VIRTUALENV,ANACONDA,PYENV}_FOREGROUND=$devenv_c[base]

typeset -g POWERLEVEL9K_TIME_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_TIME_FOREGROUND=$devenv_c[subtext]
