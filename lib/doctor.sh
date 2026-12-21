#!/usr/bin/env bash
# dev doctor: check the whole environment and say how to fix what is wrong.
# Read-only: never changes anything. Exit code 1 if any check failed.
# shellcheck shell=bash
# shellcheck disable=SC2015 # "check && ok || warn": ok/warn always return 0
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=../host/host.sh
source "$DEVENV_ROOT/host/host.sh"
# shellcheck source=../host/userland.sh
source "$DEVENV_ROOT/host/userland.sh"
# shellcheck source=boxes.sh
source "$DEVENV_ROOT/lib/boxes.sh"
# shellcheck source=gitprofiles.sh
source "$DEVENV_ROOT/lib/gitprofiles.sh"

_doc_fail=0 _doc_warn=0
_ok() { log_ok "$*"; }
_warn() {
	log_warn "$1"
	[[ -n "${2:-}" ]] && log_info "  fix: $2"
	_doc_warn=$((_doc_warn + 1))
}
_fail() {
	printf '    %sFAIL%s %s\n' "$_c_red" "$_c_reset" "$1" >&2
	[[ -n "${2:-}" ]] && log_info "  fix: $2"
	_doc_fail=$((_doc_fail + 1))
}

doctor_host() {
	log_step "Host ($(in_container && echo "inside box ${CONTAINER_ID:-?}" || adapter_describe))"
	local tool
	for tool in bash git curl zsh; do
		has "$tool" && _ok "$tool" || _fail "$tool missing" "dev setup --stage host"
	done
	if host_engine >/dev/null; then _ok "container engine: $(host_engine)"; else _fail "no podman/docker" "dev setup --stage host"; fi
	if in_container; then
		[[ -S "/run/user/$(id -u)/podman/podman.sock" ]] && _ok "host podman socket reachable" ||
			_fail "host podman socket missing" "on the host: systemctl --user enable --now podman.socket"
		return 0
	fi
	has distrobox && _ok "distrobox" || _fail "distrobox missing" "dev setup --stage host"
	if has systemctl; then
		systemctl --user is-active --quiet podman.socket && _ok "podman.socket active" ||
			_warn "podman.socket not active (boxes cannot reach host podman)" "systemctl --user enable --now podman.socket"
	fi
	local shell
	shell="$(getent passwd "$(id -un)" | cut -d: -f7)"
	[[ "${shell##*/}" == zsh ]] && _ok "login shell zsh" || _warn "login shell is $shell" "dev setup --stage shell"
}

doctor_userland() {
	log_step "Userland (~/.local/bin)"
	local tool
	for tool in "${USERLAND_TOOLS[@]}"; do
		if userland_is_current "$tool"; then
			_ok "$tool $(_pin "$tool" VERSION)"
		else
			_fail "$tool not at pinned version $(_pin "$tool" VERSION)" "dev setup --stage userland"
		fi
	done
	local entry font_missing=0
	for entry in "${FONT_FILES[@]}"; do
		[[ -f "$USERLAND_FONTS/${entry%%:*}" ]] || font_missing=1
	done
	((font_missing)) && _warn "MesloLGS NF incomplete" "dev setup --stage userland" || _ok "MesloLGS NF"
	[[ -L "$USERLAND_BIN/dev" ]] && _ok "dev on PATH" || _warn "dev not linked in $USERLAND_BIN" "dev setup --stage userland"
}

doctor_dotfiles() {
	log_step "Dotfiles (chezmoi)"
	local cz="$USERLAND_BIN/chezmoi" status count
	[[ -x "$cz" ]] || { _fail "chezmoi missing" "dev setup --stage userland"; return 0; }
	local src
	src="$("$cz" source-path 2>/dev/null || true)"
	# Same directory? (/home vs /var/home differ by path on atomic hosts and in boxes)
	if [[ -z "$src" || ! "$src" -ef "$DEVENV_ROOT/home" ]]; then
		_fail "chezmoi does not use $DEVENV_ROOT" "dev setup --stage dotfiles"
		return 0
	fi
	status="$("$cz" status 2>/dev/null || true)"
	count="$(grep -c . <<<"$status" || true)"
	if ((count == 0)); then
		_ok "all managed files match the repo"
	else
		_warn "$count managed file(s) differ from the repo: $(awk '{print $2}' <<<"$status" | head -5 | tr '\n' ' ')" \
			"review with 'chezmoi diff'; keep repo: 'chezmoi apply'; keep local: copy into home/ and commit"
	fi
}

doctor_runtimes() {
	log_step "Runtimes (mise, $DEVENV_PLATFORM_KEY)"
	local mise="$USERLAND_BIN/mise" missing
	[[ -x "$mise" ]] || { _fail "mise missing" "dev setup --stage userland"; return 0; }
	export MISE_DATA_DIR="${MISE_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/mise/$DEVENV_PLATFORM_KEY}"
	missing="$(cd "$HOME" && "$mise" ls --missing --no-header 2>/dev/null | awk '{print $1"@"$2}' | tr '\n' ' ')"
	[[ -z "${missing// /}" ]] && _ok "global runtimes installed" || _warn "global runtimes not installed: $missing" "mise install"
	[[ -d "$MISE_DATA_DIR/shims" ]] && _ok "shims for non-interactive processes" || _warn "no mise shims" "mise reshim"
}

doctor_git() {
	log_step "Git profiles"
	local key keyfile any=0
	while IFS= read -r key; do
		any=1
		keyfile="$(_gp_get "$key" core.sshCommand | sed -E 's/.*-i ([^ ]+).*/\1/')"
		keyfile="$(_gp_expand "$keyfile")"
		if [[ -f "$keyfile" ]]; then
			_ok "$key: $(_gp_get "$key" user.email) in $(_gp_get "$key" devenv.dir)"
		else
			_warn "$key: SSH key $keyfile missing" "restore it from your password manager, or: ssh-keygen -t ed25519 -f $keyfile"
		fi
	done < <(gitprofile_keys)
	((any)) || _warn "no git profiles (git will refuse to commit)" "dev git-profile add"
}

# Packages distrobox itself installs when it creates a box (not by hand).
DOC_DISTROBOX_PKGS="gpg-pubkey glibc-locale-source libsecret libutempter pinentry util-linux-script"

# Packages in a box that are not in its image = installed by hand; lost on recreate.
_doc_hand_installed() {
	local box="$1" image="$2"
	comm -13 \
		<(engine run --rm --entrypoint rpm "$image" -qa --qf '%{NAME}\n' 2>/dev/null | sort -u) \
		<(engine exec "$box" rpm -qa --qf '%{NAME}\n' 2>/dev/null | sort -u)
}

doctor_boxes() {
	log_step "Boxes (boxes/distrobox.ini)"
	local box check image extra
	while IFS= read -r box; do
		check="$(box_check "$box")"
		image="$(box_get "$box" image)"
		case "$check" in
		ok) _ok "$box ($image)" ;;
		missing) _warn "$box not created" "dev apply" ;;
		no-image) _warn "$box: image $image not built" "dev build $box && dev apply" ;;
		outdated) _warn "$box runs an older image" "dev recreate $box" ;;
		esac
		if [[ "$check" == ok || "$check" == outdated ]]; then
			extra="$({ _doc_hand_installed "$box" "$image" | grep -vxF -f <(tr ' ' '\n' <<<"$DOC_DISTROBOX_PKGS") || true; } | tr '\n' ' ')"
			[[ -z "${extra// /}" ]] ||
				_warn "$box: installed by hand (lost on recreate): $extra" "add to images/$box/Containerfile, then dev update $box"
		fi
	done < <(box_names)
}

doctor_vscode() {
	log_step "VS Code"
	local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
	if ! engine container inspect "${DEVENV_VSCODE_BOX:-vscode}" >/dev/null 2>&1; then
		_warn "central VS Code box missing" "dev build vscode && dev apply"
		return 0
	fi
	compgen -G "$apps/${DEVENV_VSCODE_BOX:-vscode}-*VSCode.desktop" >/dev/null &&
		_ok "exported to the app menu" || _warn "VS Code not in the app menu" "dev recreate vscode"
	[[ -f "$HOME/.config/Code/User/settings.json" ]] &&
		python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$HOME/.config/Code/User/settings.json" 2>/dev/null &&
		_ok "settings.json is plain JSON (chezmoi can merge it)" ||
		_warn "settings.json is not plain JSON (comments?)" "remove // comments, then chezmoi apply"
	local box server
	while IFS= read -r box; do
		[[ "$box" == "${DEVENV_VSCODE_BOX:-vscode}" ]] && continue
		engine container inspect "$box" >/dev/null 2>&1 || continue
		server="$(box_vscode_server_dir "$box")"
		if [[ -z "$server" ]]; then
			_warn "$box: no own VS Code server directory (extensions shared with other boxes)" \
				"add volume= and init_hooks= like [dev] in boxes/distrobox.ini, then dev recreate $box"
			continue
		fi
		case "$(box_vscode_server_state "$box")" in
		old) _warn "$box: sees the shared ~/.vscode-server (created with the old mount)" "dev recreate $box" ;;
		shared) _warn "$box: sees the shared ~/.vscode-server instead of its own" "dev recreate $box" ;;
		stopped) log_skip "$box: not running, VS Code server directory not checked" ;;
		*)
			if compgen -G "$server/bin/*" >/dev/null; then
				_ok "$box: own VS Code server"
			else
				_warn "$box: VS Code never attached" "dev enter $box, then: code ."
			fi
			;;
		esac
	done < <(box_names)
}

doctor_usb() {
	log_step "USB (PlatformIO udev rules)"
	# shellcheck source=../host/versions.env
	source "$DEVENV_ROOT/host/versions.env"
	local rules=/etc/udev/rules.d/99-platformio-udev.rules
	if [[ -f "$rules" && "$(sha256_of "$rules")" == "$PIO_UDEV_SHA256" ]]; then
		_ok "udev rules $PIO_UDEV_VERSION installed"
	else
		_warn "udev rules for USB-serial boards missing or outdated" "on the host: dev setup --stage usb"
	fi
}

doctor_ssh() {
	log_step "SSH hosts and backup"
	# shellcheck source=sshbackup.sh
	source "$DEVENV_ROOT/lib/sshbackup.sh"
	if [[ -z "$(sshbackup_files)" ]]; then
		log_skip "no keys or hosts in $SSHBK_DIR"
		return 0
	fi
	if [[ ! -f "$SSHBK_STAMP" ]]; then
		_warn "no SSH backup yet (keys, ~/.ssh/config.d)" "sshz export /path/to/usb-stick (keep the passphrase in Passbolt)"
		return 0
	fi
	local changed when
	changed="$(sshbackup_changed | sed "s|^$SSHBK_DIR/||" | sort -u | paste -sd' ')"
	when="$(cut -d' ' -f1 "$SSHBK_STAMP" | cut -dT -f1)"
	if [[ -n "$changed" ]]; then
		_warn "changed since the SSH backup of $when: $changed" "sshz export"
	else
		_ok "SSH backup of $when is up to date"
	fi
}

doctor_run() {
	DEVENV_PLATFORM_KEY="$(platform_key)"
	doctor_host
	doctor_userland
	doctor_dotfiles
	doctor_runtimes
	doctor_git
	doctor_ssh
	doctor_boxes
	doctor_vscode
	doctor_usb
	log_step "Summary"
	if ((_doc_fail)); then
		log_error "$_doc_fail failed, $_doc_warn warning(s)"
		return 1
	fi
	((_doc_warn)) && log_warn "$_doc_warn warning(s), nothing broken" || log_ok "everything looks good"
	return 0
}
