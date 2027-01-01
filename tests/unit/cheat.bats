#!/usr/bin/env bats
# cheat lists every command the shell files define, locally and on servers.
load helper

# Names defined in aliases.zsh / functions.zsh (aliases and functions, not _private).
defined() {
	grep -hoE "^[[:space:]]*alias [a-zA-Z.]+=|^[[:space:]]*[a-zA-Z][a-zA-Z0-9_-]*\(\) *\{" \
		"$REPO/home/dot_config/zsh/aliases.zsh" "$REPO/home/dot_config/zsh/functions.zsh" |
		sed -E 's/^[[:space:]]*alias //; s/=$//; s/\(\).*//; s/^[[:space:]]+//' | sort -u
}

# Command names a cheat shows: %F{red}NAME ...%f, first word.
shown() {
	{
		sed -n '/^typeset -ga _cheat_shared=(/,/^)/p' "$REPO/home/dot_config/zsh/help.zsh"
		sed -n '/^cheat() {/,/^}/p' "$1"
	} | grep -oE '%F\{red\}[^%]+%f' | sed -E 's/%F\{red\}//; s/%f//; s/ .*//' | sort -u
}

# Not meant for cheat: wrappers of standard commands.
IGNORE="grep ls man"

@test "workstation cheat shows every defined command" {
	local missing=() n
	local have
	have="$(shown "$REPO/home/dot_config/zsh/project.zsh")"
	while IFS= read -r n; do
		[[ " $IGNORE " == *" $n "* ]] && continue
		grep -qxF -- "$n" <<<"$have" || missing+=("$n")
	done < <(defined)
	[ "${#missing[@]}" -eq 0 ] || { echo "missing in cheat: ${missing[*]}"; return 1; }
}

@test "server cheat shows every command that works on servers" {
	# workstation-only: need dev or mise
	local workstation="mcurrent minstall mupgrade mdoctor nettree labstatus labdisk labcopy certs fwd myip"
	local missing=() n have
	have="$(shown "$REPO/remote/zsh/remote.zsh")"
	while IFS= read -r n; do
		[[ " $IGNORE $workstation " == *" $n "* ]] && continue
		grep -qxF -- "$n" <<<"$have" || missing+=("$n")
	done < <(defined)
	[ "${#missing[@]}" -eq 0 ] || { echo "missing in server cheat: ${missing[*]}"; return 1; }
}
