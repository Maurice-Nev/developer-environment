#!/usr/bin/env bash
# dev remote-shell: the devenv zsh (prompt, colors, aliases, plugins) on SSH
# hosts, bound to VS Code. Everything lives in one folder on the host,
# ~/.local/share/devenv-shell-<owner>, and only a VS Code terminal profile
# (machine settings on the host) starts zsh with ZDOTDIR pointing there.
# Login shell, ~/.zshrc and ~/.bashrc of the account stay untouched.
# shellcheck source=common.sh
source "$DEVENV_ROOT/lib/common.sh"

REMOTESHELL_SRC="$DEVENV_ROOT/remote"
REMOTESHELL_PLUGINS=(powerlevel10k zsh-autosuggestions zsh-syntax-highlighting)
# Workstation files that go into the bundle (paths below home/dot_config/zsh).
REMOTESHELL_ZSH_FILES=(aliases.zsh functions.zsh help.zsh p10k-theme.zsh p10k-devenv.zsh banner.ans)
# Help topics (cheat COMMAND) that also fit a server; remote/zsh/help adds
# server versions (and overrides same-named ones).
REMOTESHELL_HELP=(files git search)
# Static, pinned tools from ~/.local/bin (host/versions.env) for ls/lt, Ctrl+R
# and z. Only shipped when the server has this machine's architecture.
REMOTESHELL_TOOLS=(eza fzf zoxide)

# remoteshell_owner: whose shell it is; part of the folder and profile name,
# so several people can have their own shell on a shared account.
remoteshell_owner() {
	local owner="${DEVENV_REMOTE_SHELL_OWNER:-$(id -un)}"
	[[ "$owner" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid owner name '$owner'"
	printf '%s\n' "$owner"
}

# The owner is assigned first: a failing $(...) inside printf's arguments
# would not stop the script.
remoteshell_dirname() {
	local owner
	owner="$(remoteshell_owner)"
	printf 'devenv-shell-%s\n' "$owner"
}
remoteshell_profile() {
	local owner
	owner="$(remoteshell_owner)"
	printf 'devenv-%s\n' "$owner"
}

# remoteshell_bundle DEST ARCH: assemble the remote ZDOTDIR in DEST.
# Config comes from the repo, plugins and gitstatusd from this machine (the
# versions chezmoi installed, pinned in home/.chezmoiexternal.toml).
remoteshell_bundle() {
	local dest="$1" arch="$2" f p
	local plugins="${XDG_DATA_HOME:-$HOME/.local/share}/zsh/plugins"
	local gs_dir="${GITSTATUS_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/gitstatus}"
	mkdir -p "$dest/zsh" "$dest/plugins" "$dest/gitstatus" "$dest/bin"
	cp "$REMOTESHELL_SRC/zsh/zshenv" "$dest/.zshenv"
	cp "$REMOTESHELL_SRC/zsh/zshrc" "$dest/.zshrc"
	cp "$DEVENV_ROOT/home/dot_p10k.zsh" "$dest/.p10k.zsh"
	for f in "${REMOTESHELL_ZSH_FILES[@]}"; do
		cp "$DEVENV_ROOT/home/dot_config/zsh/$f" "$dest/zsh/"
	done
	cp "$REMOTESHELL_SRC/zsh/remote.zsh" "$dest/zsh/"
	mkdir -p "$dest/zsh/help"
	for f in "${REMOTESHELL_HELP[@]}"; do
		cp "$DEVENV_ROOT/home/dot_config/zsh/help/$f.txt" "$dest/zsh/help/"
	done
	cp "$REMOTESHELL_SRC"/zsh/help/*.txt "$dest/zsh/help/"
	for p in "${REMOTESHELL_PLUGINS[@]}"; do
		[[ -d "$plugins/$p" ]] || die "plugin '$p' missing in $plugins (run: chezmoi apply)"
		cp -a "$plugins/$p" "$dest/plugins/"
	done
	# p10k would download gitstatusd on first use; ship ours instead. Without
	# it the prompt works, only the git segment stays empty.
	if [[ -x "$gs_dir/gitstatusd-linux-$arch" ]]; then
		cp "$gs_dir/gitstatusd-linux-$arch" "$dest/gitstatus/"
	else
		log_warn "no gitstatusd for linux-$arch in $gs_dir: git status in the prompt stays empty"
	fi
	if [[ "$arch" == "$(arch_name)" ]]; then
		for f in "${REMOTESHELL_TOOLS[@]}"; do
			if [[ -x "$HOME/.local/bin/$f" ]]; then
				cp "$HOME/.local/bin/$f" "$dest/bin/"
			else
				log_warn "$f not in ~/.local/bin (dev setup --stage userland): not shipped"
			fi
		done
	else
		log_warn "server is $arch, this machine $(arch_name): eza, fzf and zoxide not shipped"
	fi
}

_rs_ssh() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$@"; }

# remoteshell_probe HOST: print key=value lines about the host.
remoteshell_probe() {
	# shellcheck disable=SC2016 # expanded on the remote side
	_rs_ssh -n "$1" 'printf "arch=%s\nhome=%s\n" "$(uname -m)" "$HOME"
		command -v zsh >/dev/null 2>&1 && echo zsh=yes || echo zsh=no
		command -v python3 >/dev/null 2>&1 && echo python3=yes || echo python3=no
		command -v apt-get >/dev/null 2>&1 && echo apt=yes || echo apt=no'
}

_rs_get() { sed -n "s/^$1=//p" <<<"$2" | head -n1; }

_rs_check_host() {
	[[ -n "$1" && "$1" != -* ]] || die "invalid host '$1'"
}

# remoteshell_install HOST: install or update the shell on HOST.
remoteshell_install() {
	local host="$1" info arch home dir zdotdir profile tmp
	_rs_check_host "$host"
	log_step "remote shell on $host"
	info="$(remoteshell_probe "$host")" || die "$host: ssh failed (key login set up? try: ssh $host)"
	arch="$(_rs_get arch "$info")" home="$(_rs_get home "$info")"
	[[ -n "$arch" && "$home" == /* ]] || die "$host: unexpected answer from probe"
	[[ "$(_rs_get python3 "$info")" == yes ]] || die "$host: python3 is needed for the VS Code settings"
	dir="$(remoteshell_dirname)" profile="$(remoteshell_profile)"
	zdotdir="$home/.local/share/$dir"

	if [[ "$(_rs_get zsh "$info")" == yes ]]; then
		log_ok "zsh is installed"
	elif [[ "$(_rs_get apt "$info")" == yes ]]; then
		confirm "install zsh on $host (apt-get; as non-root with sudo, may ask for the password)?" || die "zsh is needed"
		# root (e.g. Proxmox Backup Server) often has no sudo.
		run ssh -t "$host" 'if [ "$(id -u)" -eq 0 ]; then s=; else s=sudo; fi
			$s apt-get update -qq && $s apt-get install -y zsh' || die "$host: installing zsh failed"
	else
		die "$host: zsh missing and no apt-get; install zsh there first"
	fi

	if is_dry_run; then
		log_info "[dry-run] would copy shell to $host:$zdotdir and set VS Code profile '$profile'"
		return 0
	fi

	tmp="$(mktemp -d)"
	_RS_TMPDIRS+=("$tmp")
	remoteshell_bundle "$tmp" "$arch"
	# Replace config and plugins, keep history, cache and zshrc.local.
	tar -C "$tmp" -czf - . | _rs_ssh "$host" "set -e; d=\"\$HOME/.local/share/$dir\"
		mkdir -p \"\$d\"; rm -rf \"\$d/zsh\" \"\$d/plugins\" \"\$d/gitstatus\" \"\$d/bin\"
		tar -xzf - -C \"\$d\"; chmod 700 \"\$d\"" || die "$host: copying the shell failed"
	log_ok "shell in $zdotdir"

	_rs_ssh "$host" python3 - add "$(printf '%q' "$home/.vscode-server/data/Machine/settings.json")" \
		"$profile" "$(printf '%q' "$zdotdir")" <"$REMOTESHELL_SRC/vscode-machine-settings.py" ||
		die "$host: updating VS Code machine settings failed"
	log_ok "VS Code: default terminal on $host is '$profile'"
	log_info "in VS Code: close the terminals that are already open (trash icon), new ones (+) start your shell"
}

# remoteshell_remove HOST: remove folder and VS Code profile; zsh stays.
remoteshell_remove() {
	local host="$1" dir profile
	_rs_check_host "$host"
	dir="$(remoteshell_dirname)" profile="$(remoteshell_profile)"
	log_step "remove remote shell from $host"
	confirm "remove ~/.local/share/$dir and the VS Code profile '$profile' on $host?" || return 0
	is_dry_run && return 0
	# shellcheck disable=SC2016 # $HOME is the remote one
	_rs_ssh "$host" python3 - remove '"$HOME/.vscode-server/data/Machine/settings.json"' "$profile" \
		<"$REMOTESHELL_SRC/vscode-machine-settings.py" || die "$host: updating VS Code machine settings failed"
	_rs_ssh -n "$host" "rm -rf \"\$HOME/.local/share/$dir\"" || die "$host: removing the folder failed"
	log_ok "removed (zsh itself stays installed)"
}

_RS_TMPDIRS=()
_rs_cleanup() { ((${#_RS_TMPDIRS[@]} == 0)) || rm -rf "${_RS_TMPDIRS[@]}"; }

# remoteshell_cmd [--remove] HOST...
remoteshell_cmd() {
	trap _rs_cleanup EXIT
	local action=install
	local -a hosts=()
	while (($#)); do
		case "$1" in
		--remove) action=remove; shift ;;
		-h | --help) printf 'usage: dev remote-shell [--remove] HOST...\n'; return 0 ;;
		-*) die "remote-shell: unknown option '$1'" ;;
		*) hosts+=("$1"); shift ;;
		esac
	done
	((${#hosts[@]})) || die "usage: dev remote-shell [--remove] HOST..."
	local host
	for host in "${hosts[@]}"; do "remoteshell_$action" "$host"; done
}
