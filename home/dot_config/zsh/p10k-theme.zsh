# Prompt colors: crimson, steel grey and near-black, matching the banner
# (~/.config/zsh/banner.ans). Loaded after ~/.p10k.zsh, so everything here
# wins. Change a color in the palette below, then `exec zsh`.
#
# Truecolor (#rrggbb). Terminals without truecolor get the nearest 256 color.
[[ $COLORTERM == (24bit|truecolor) ]] || zmodload zsh/nearcolor 2>/dev/null

# ---------------------------------------------------------------- palette
# Key names stay generic so the mapping below reads the same for any theme.
typeset -gA devenv_c=(
  crust    '#0e0e10'  # darkest: text on light/red backgrounds
  base     '#151518'
  surface  '#1f2024'  # dark segment background
  overlay  '#2e3036'  # second dark background
  text     '#e8e3e3'  # light text
  subtext  '#8f949b'  # steel grey text
  blue     '#a3161f'  # main accent (dir): deep crimson
  lavender '#1c1d20'  # runtimes: near-black, like the editor surfaces
  teal     '#6f8a94'  # untracked / jobs: cold steel blue
  green    '#9aa0a6'  # clean / ok: steel grey
  yellow   '#d39b3a'  # modified / durations: dim amber
  peach    '#c2410c'  # warnings: burnt orange
  red      '#e02424'  # errors / conflicts: bright red
  mauve    '#6b1d2a'  # kubernetes: wine
  pink     '#7a1118'  # box name: dark red
)

# ---------------------------------------------------------------- left
typeset -g POWERLEVEL9K_OS_ICON_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_OS_ICON_FOREGROUND=$devenv_c[red]

typeset -g POWERLEVEL9K_DIR_BACKGROUND=$devenv_c[blue]
typeset -g POWERLEVEL9K_DIR_FOREGROUND=$devenv_c[text]
typeset -g POWERLEVEL9K_DIR_SHORTENED_FOREGROUND='#d9a3a3'
typeset -g POWERLEVEL9K_DIR_ANCHOR_FOREGROUND='#ffffff'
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
typeset -g DEVENV_P10K_VCS_CONFLICTED="%F{$devenv_c[text]}"

typeset -g POWERLEVEL9K_PROMPT_CHAR_OK_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=$devenv_c[red]
typeset -g POWERLEVEL9K_PROMPT_CHAR_ERROR_{VIINS,VICMD,VIVIS,VIOWR}_FOREGROUND=$devenv_c[yellow]

# ---------------------------------------------------------------- right
typeset -g POWERLEVEL9K_STATUS_{OK,OK_PIPE}_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_STATUS_{OK,OK_PIPE}_FOREGROUND=$devenv_c[green]
typeset -g POWERLEVEL9K_STATUS_{ERROR,ERROR_SIGNAL,ERROR_PIPE}_BACKGROUND=$devenv_c[red]
typeset -g POWERLEVEL9K_STATUS_{ERROR,ERROR_SIGNAL,ERROR_PIPE}_FOREGROUND=$devenv_c[text]

typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_BACKGROUND=$devenv_c[overlay]
typeset -g POWERLEVEL9K_COMMAND_EXECUTION_TIME_FOREGROUND=$devenv_c[yellow]
typeset -g POWERLEVEL9K_BACKGROUND_JOBS_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_BACKGROUND_JOBS_FOREGROUND=$devenv_c[teal]

# Missing runtime (own segment): dim amber, dark text.
typeset -g POWERLEVEL9K_DEVENV_MISSING_BACKGROUND=$devenv_c[yellow]
typeset -g POWERLEVEL9K_DEVENV_MISSING_FOREGROUND=$devenv_c[base]

# Runtimes from mise (own segment) and the box name.
typeset -g POWERLEVEL9K_DEVENV_RUNTIMES_BACKGROUND=$devenv_c[lavender]
typeset -g POWERLEVEL9K_DEVENV_RUNTIMES_FOREGROUND=$devenv_c[red]
typeset -g POWERLEVEL9K_{TOOLBOX,CONTEXT}_BACKGROUND=$devenv_c[pink]
typeset -g POWERLEVEL9K_{TOOLBOX,CONTEXT}_FOREGROUND=$devenv_c[text]
typeset -g POWERLEVEL9K_CONTEXT_{ROOT,REMOTE,REMOTE_SUDO}_BACKGROUND=$devenv_c[peach]
typeset -g POWERLEVEL9K_CONTEXT_{ROOT,REMOTE,REMOTE_SUDO}_FOREGROUND=$devenv_c[base]
typeset -g POWERLEVEL9K_KUBECONTEXT_DEFAULT_BACKGROUND=$devenv_c[mauve]
typeset -g POWERLEVEL9K_KUBECONTEXT_DEFAULT_FOREGROUND=$devenv_c[text]
typeset -g POWERLEVEL9K_{VIRTUALENV,ANACONDA,PYENV}_BACKGROUND=$devenv_c[teal]
typeset -g POWERLEVEL9K_{VIRTUALENV,ANACONDA,PYENV}_FOREGROUND=$devenv_c[base]

typeset -g POWERLEVEL9K_TIME_BACKGROUND=$devenv_c[surface]
typeset -g POWERLEVEL9K_TIME_FOREGROUND=$devenv_c[subtext]
