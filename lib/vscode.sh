#!/usr/bin/env bash
# VS Code stage: install the extensions listed in home/.chezmoidata/vscode.yaml.
# - local_extensions: into the central VS Code (UI side)
# - remote_extensions: into the boxes, with the VS Code server CLI that VS Code
#   put into ~/.vscode-server on the first attach. Dev Containers' own
#   mechanisms (defaultExtensions, attach config) do not install them for
#   attached containers. ~/.vscode-server is in the shared home, so installing
#   once covers every box.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

VSCODE_BOX="${DEVENV_VSCODE_BOX:-vscode}"

_vscode_cli() {
	if has podman && podman container exists "$VSCODE_BOX" 2>/dev/null; then
		distrobox enter "$VSCODE_BOX" -- code "$@"
	elif has code; then
		code "$@"
	else
		return 127
	fi
}

_vscode_list() {
	"${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template \
		"{{ range .vscode.$1 }}{{ . }}{{ \"\\n\" }}{{ end }}" 2>/dev/null
}

vscode_remote_extensions() {
	log_step "VS Code: extensions in the boxes"
	local server box="${DEVENV_DEFAULT_BOX:-dev}" installed ext
	# shellcheck disable=SC2012 # commit-hash dirs, newest first by mtime
	server="$(ls -td "$HOME"/.vscode-server/bin/*/ 2>/dev/null | head -n1)"
	if [[ -z "$server" ]]; then
		log_skip "VS Code was not attached to a box yet; open it once (code . in a box), then re-run"
		return 0
	fi
	server="${server}bin/code-server"
	if ! has podman || ! podman container exists "$box" 2>/dev/null; then
		log_skip "box '$box' does not exist"
		return 0
	fi
	installed="$(distrobox enter "$box" -- "$server" --list-extensions 2>/dev/null || true)"
	while IFS= read -r ext; do
		[[ -n "$ext" ]] || continue
		if grep -qix "$ext" <<<"$installed"; then
			log_skip "$ext"
		else
			run distrobox enter "$box" -- "$server" --install-extension "$ext" >/dev/null && log_ok "$ext installed"
		fi
	done < <(_vscode_list remote_extensions)
	return 0
}

# Hide a VS Code that ships with the host OS (e.g. Bazzite-DX) from the app
# menu, so only the central one is used. It cannot be uninstalled from an
# image-based OS; a user-level desktop entry with Hidden=true overrides it.
vscode_hide_host_install() {
	local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications" f name
	for f in /usr/share/applications/com.microsoft.VSCode.desktop \
		/usr/share/applications/com.microsoft.VSCode.UrlHandler.desktop \
		/usr/share/applications/code.desktop; do
		[[ -e "$f" ]] || continue
		name="${f##*/}"
		if [[ -f "$apps/$name" ]] && grep -qx 'Hidden=true' "$apps/$name"; then
			log_skip "host VS Code entry $name already hidden"
			continue
		fi
		run mkdir -p "$apps"
		if ! is_dry_run; then
			printf '[Desktop Entry]\nType=Application\nName=Visual Studio Code (host, hidden by devenv)\nHidden=true\n' >"$apps/$name"
		fi
		log_ok "hid host VS Code entry $name"
	done
	return 0
}

vscode_stage() {
	vscode_hide_host_install
	vscode_local_extensions
	vscode_remote_extensions
}

vscode_local_extensions() {
	log_step "VS Code: local extensions"
	local wanted installed ext
	wanted="$(_vscode_list local_extensions)" || {
		log_warn "could not read extension list (chezmoi not initialised?)"
		return 0
	}
	if ! installed="$(_vscode_cli --list-extensions 2>/dev/null)"; then
		log_skip "no VS Code yet (create the '$VSCODE_BOX' box: dev build vscode && dev apply)"
		return 0
	fi
	while IFS= read -r ext; do
		[[ -n "$ext" ]] || continue
		if grep -qix "$ext" <<<"$installed"; then
			log_skip "$ext"
		else
			run _vscode_cli --install-extension "$ext" >/dev/null && log_ok "$ext installed"
		fi
	done <<<"$wanted"
	return 0
}
