#!/usr/bin/env bats
# dev remote-shell: bundle layout, names, argument checks, VS Code settings.
load helper

setup() {
	common_setup
	export XDG_CACHE_HOME="$HOME/.cache"
	local p
	for p in powerlevel10k zsh-autosuggestions zsh-syntax-highlighting; do
		mkdir -p "$XDG_DATA_HOME/zsh/plugins/$p"
		touch "$XDG_DATA_HOME/zsh/plugins/$p/$p.zsh"
	done
	mkdir -p "$XDG_CACHE_HOME/gitstatus"
	printf '#!/bin/sh\n' >"$XDG_CACHE_HOME/gitstatus/gitstatusd-linux-x86_64"
	chmod +x "$XDG_CACHE_HOME/gitstatus/gitstatusd-linux-x86_64"
	export DEVENV_REMOTE_SHELL_OWNER=alice
}

@test "folder and profile names contain the owner" {
	run lib remoteshell.sh remoteshell_dirname
	[ "$status" -eq 0 ]
	[ "$output" = devenv-shell-alice ]
	run lib remoteshell.sh remoteshell_profile
	[ "$output" = devenv-alice ]
}

@test "owner names with odd characters are rejected" {
	DEVENV_REMOTE_SHELL_OWNER='a b' run lib remoteshell.sh remoteshell_dirname
	[ "$status" -ne 0 ]
}

@test "bundle contains config, plugins and gitstatusd" {
	local b="$BATS_TEST_TMPDIR/bundle"
	run lib remoteshell.sh remoteshell_bundle "$b" x86_64
	[ "$status" -eq 0 ]
	for f in .zshenv .zshrc .p10k.zsh zsh/aliases.zsh zsh/functions.zsh \
		zsh/p10k-theme.zsh zsh/p10k-devenv.zsh zsh/banner.ans \
		plugins/powerlevel10k/powerlevel10k.zsh gitstatus/gitstatusd-linux-x86_64; do
		[ -e "$b/$f" ] || { echo "missing $f"; return 1; }
	done
	# Workstation-only parts stay out.
	[ ! -e "$b/zsh/project.zsh" ]
}

@test "bundle without gitstatusd for the arch only warns" {
	run lib remoteshell.sh remoteshell_bundle "$BATS_TEST_TMPDIR/bundle" aarch64
	[ "$status" -eq 0 ]
	[[ "$output" == *"no gitstatusd for linux-aarch64"* ]]
}

@test "bundle fails when a plugin is missing" {
	rm -rf "$XDG_DATA_HOME/zsh/plugins/zsh-autosuggestions"
	run lib remoteshell.sh remoteshell_bundle "$BATS_TEST_TMPDIR/bundle" x86_64
	[ "$status" -ne 0 ]
	[[ "$output" == *"zsh-autosuggestions"* ]]
}

@test "remote-shell needs a host and rejects option-like hosts" {
	run "$REPO/bin/dev" remote-shell
	[ "$status" -ne 0 ]
	[[ "$output" == *usage* ]]
	run "$REPO/bin/dev" remote-shell --bogus
	[ "$status" -ne 0 ]
	run lib remoteshell.sh remoteshell_install -oProxyCommand=x
	[ "$status" -ne 0 ]
	[[ "$output" == *"invalid host"* ]]
}

@test "VS Code settings: add keeps other keys, remove restores them" {
	command -v python3 >/dev/null || skip "python3 not available"
	local f="$BATS_TEST_TMPDIR/settings.json" py="$REPO/remote/vscode-machine-settings.py"
	printf '{\n  // c\n  "editor.tabSize": 2,\n}\n' >"$f"
	python3 "$py" add "$f" devenv-alice /home/x/.local/share/devenv-shell-alice
	grep -q '"terminal.integrated.defaultProfile.linux": "devenv-alice"' "$f"
	grep -q '"ZDOTDIR": "/home/x/.local/share/devenv-shell-alice"' "$f"
	grep -q '"editor.tabSize": 2' "$f"
	python3 "$py" remove "$f" devenv-alice
	! grep -q devenv-alice "$f"
	grep -q '"editor.tabSize": 2' "$f"
}
