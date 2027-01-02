# Detailed help for the own shortcuts - managed by chezmoi (developer-environment).
#   cheat COMMAND   help for one command (cheat sshz, cheat lt, cheat p)
#   man COMMAND     the same for commands without a real manual page
# Topics are text files in help/ next to this file. First line:
# "names: topic alias...". Lines without indent are headings; in indented
# lines the part before the first double space is the command.

typeset -g _devenv_help_dir=${${(%):-%x}:A:h}/help

# _devenv_help_file NAME: path of the topic for NAME in REPLY.
_devenv_help_file() {
  local f line
  REPLY=""
  [[ -r $_devenv_help_dir/$1.txt ]] && { REPLY=$_devenv_help_dir/$1.txt; return 0 }
  for f in $_devenv_help_dir/*.txt(N); do
    IFS= read -r line <$f
    [[ " ${line#names:} " == *" $1 "* ]] && { REPLY=$f; return 0 }
  done
  return 1
}

# _devenv_help_names: every name a topic answers to.
_devenv_help_names() {
  local f line
  for f in $_devenv_help_dir/*.txt(N); do
    IFS= read -r line <$f
    print -rl -- ${=line#names:}
  done
}

# _devenv_help_render FILE COLOR(0|1)
_devenv_help_render() {
  local line rest cmd b=$'\e[1m' r=$'\e[31m' n=$'\e[0m'
  (( $2 )) || { b= r= n= }
  while IFS= read -r line; do
    [[ $line == names:* ]] && continue
    if [[ -n $line && $line != ' '* ]]; then
      print -r -- "$b$line$n"
    elif [[ $line == '  '[^' ']* ]]; then
      rest=${line#  }
      if [[ $rest == *'  '* ]]; then
        cmd=${rest%%  *}
        print -r -- "  $r$cmd$n${rest#"$cmd"}"
      else
        print -r -- "$line"
      fi
    else
      print -r -- "$line"
    fi
  done <$1
}

# _devenv_help_section FILE NAME: the section of a topic that documents NAME,
# when NAME is not the topic's main name and the topic has several sections.
# Sets reply=(first last) as lines of the rendered topic; empty = whole topic.
# The section runs on through following headings that mention NAME
# (LABCOPY: KEYS ... after COPY BETWEEN SERVERS (labcopy)).
_devenv_help_section() {
  local line main n=0 heading=0 count=0 start=0 end=0
  local -a words
  reply=()
  while IFS= read -r line; do
    if [[ $line == names:* ]]; then
      main=${${=line#names:}[1]}
      [[ $2 == $main ]] && return 0
      continue
    fi
    (( ++n ))
    if [[ -n $line && $line != ' '* ]]; then
      (( ++count ))
      if (( start )); then
        [[ ${line:l} == *${2:l}* ]] || { end=$(( n - 1 )); break }
      elif (( count > 1 )) && [[ $line == *\(*\)* ]]; then
        # the heading names it in brackets: "RUN ... (sshz run)"
        words=(${=${${line#*\(}%%\)*}//,/ })
        (( ${words[(Ie)$2]} )) && start=$n
      fi
      heading=$n
    elif (( ! start )) && (( count > 1 )) && [[ $line == "  $2" || $line == "  $2 "* ]]; then
      start=$heading
    fi
  done <$1
  (( start )) || return 0
  (( end )) || end=$n
  reply=($start $end)
}

# _devenv_help NAME: show the topic (or only the section of NAME, see above),
# paged when it is longer than the screen.
_devenv_help() {
  if ! _devenv_help_file "$1"; then
    print -u2 "no help for '$1'. Topics: ${(j:, :)${(f)$(cd $_devenv_help_dir 2>/dev/null && print -l *.txt(N:r))}}"
    return 1
  fi
  local out color=0 file=$REPLY
  [[ -t 1 && -z $NO_COLOR ]] && color=1
  out=$(_devenv_help_render $file $color; print -n x)
  out=${out%x}
  _devenv_help_section $file "$1"
  if (( $#reply )); then
    # title, the section, and where the rest is
    local -a lines=("${(@f)out}")
    local topic=${${=$(head -n1 $file)#names:}[1]}
    out="${lines[1]}"$'\n\n'"${(F)lines[reply[1],reply[2]]}"
    out="${out%$'\n'}"$'\n\n'"(the whole topic: cheat $topic)"$'\n'
  fi
  if [[ -t 1 ]] && (( ${#${(f)out}} > LINES - 2 )) && (( $+commands[less] )); then
    # own screen like man: nothing is left in the scrollback
    print -rn -- "$out" | less -R
  else
    print -rn -- "$out"
  fi
}

# man: own help for own commands; everything with a real manual page is untouched.
man() {
  if (( $# == 1 )) && [[ $1 != -* ]] && ! command man -w "$1" >/dev/null 2>&1 && _devenv_help_file "$1"; then
    _devenv_help "$1"
  else
    command man "$@"
  fi
}

# Rows both cheat variants show (workstation: project.zsh, servers:
# remote.zsh), so they cannot drift apart. Keep commands from aliases.zsh
# and functions.zsh here or in a cheat; tests/unit/cheat.bats checks it.
typeset -ga _cheat_shared=(
  "#Files"
  "%F{red}ls --tree%f / %F{red}lt%f [depth] [dir] :: tree (lt hides what .gitignore excludes)"
  "%F{red}ll%f / %F{red}la%f :: long list with git status / with hidden files"
  "%F{red}z%f dir / %F{red}zi%f :: jump to a folder you visited (zoxide) / pick one"
  "%F{red}mkcd%f dir  %F{red}..%f  %F{red}...%f :: create + enter / up one / up two"
  "#Search (fzf)"
  "%F{red}Ctrl+R%f :: search the command history"
  "%F{red}Ctrl+T%f / %F{red}Alt+C%f :: insert a file path / cd into a folder"
  "#Git"
  "%F{red}g%f %F{red}gs%f %F{red}gl%f %F{red}gd%f %F{red}gco%f :: git, status, log, diff, checkout"
)

# _cheat_table ROW...: the cheat overview. A row is "#Heading" or
# "COMMAND :: DESCRIPTION"; COMMAND may use prompt colors (%F{red}...%f).
# Descriptions start in one column across all sections.
_cheat_table() {
  setopt local_options extended_glob
  local row cmd width=0 w
  local -a cmds
  for row in "$@"; do
    [[ $row == \#* ]] && continue
    cmd=${(%)${row%% :: *}}
    w=${#${cmd//$'\e'\[[0-9;]#m/}}
    (( w > width )) && width=$w
  done
  for row in "$@"; do
    if [[ $row == \#* ]]; then
      print -P "%B${row#\#}%b"
      continue
    fi
    cmd=${(%)${row%% :: *}}
    w=${#${cmd//$'\e'\[[0-9;]#m/}}
    print -r -- "  $cmd${(l:width - w:: :)}   ${row#* :: }"
  done
}

_devenv_help_footer() {
  print -P "%F{244}details: %F{red}cheat%F{244} COMMAND (or man COMMAND), e.g. cheat sshz.  Topics: ${(j:, :)${(f)$(cd $_devenv_help_dir 2>/dev/null && print -l *.txt(N:r))}}%f"
}

_cheat_topics() { compadd -- ${(f)"$(_devenv_help_names)"} }
(( $+functions[compdef] )) && compdef _cheat_topics cheat
