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
		_box_exec "$VSCODE_BOX" /usr/bin/code "$@"
	elif [[ -x /usr/bin/code ]] && ! in_container; then
		/usr/bin/code "$@"
	else
		return 127
	fi
}

_vscode_list() {
	"${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template \
		"{{ range .vscode.$1 }}{{ . }}{{ \"\\n\" }}{{ end }}" 2>/dev/null
}

# _box_exec BOX CMD...: run as the user inside BOX (starts it if needed).
# Uses podman directly, so it works from the host and from inside a box.
_box_exec() {
	local box="$1"
	shift
	podman start "$box" >/dev/null 2>&1 || true
	podman exec -u "$(id -un)" -e HOME="$HOME" -w "$HOME" "$box" "$@"
}

vscode_remote_extensions() {
	log_step "VS Code: extensions per box"
	local box ext current="" server="" installed=""
	# shellcheck disable=SC2016 # chezmoi template, not shell expansion
	while read -r box ext; do
		[[ -n "$ext" ]] || continue
		if [[ "$box" != "$current" ]]; then
			current="$box" server="" installed=""
			if ! podman container exists "$box" 2>/dev/null; then
				log_skip "$box: box does not exist"
				continue
			fi
			# Each box may have its own ~/.vscode-server (volume in distrobox.ini).
			# shellcheck disable=SC2016 # expanded inside the box
			server="$(_box_exec "$box" sh -c 'ls -td "$HOME"/.vscode-server/bin/*/ 2>/dev/null | head -n1')"
			if [[ -z "$server" ]]; then
				log_skip "$box: VS Code was not attached yet (dev enter $box, code .), then re-run"
				continue
			fi
			server="${server}bin/code-server"
			installed="$(_box_exec "$box" "$server" --list-extensions 2>/dev/null || true)"
		fi
		[[ -n "$server" ]] || continue
		if grep -qix "$ext" <<<"$installed"; then
			log_skip "$box: $ext"
		else
			run _box_exec "$box" "$server" --install-extension "$ext" >/dev/null && log_ok "$box: $ext installed"
		fi
	done < <("${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template \
		'{{ range $box, $exts := .vscode.box_extensions }}{{ range $exts }}{{ $box }} {{ . }}{{ "\n" }}{{ end }}{{ end }}' 2>/dev/null)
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

# Menu entries exported from the vscode box start /usr/share/code/code
# directly; add or remove the XWayland flag there (vscode.x11_window).
vscode_desktop_flags() {
	local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications" want f changed=0
	want="$("${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template '{{ .vscode.x11_window }}' 2>/dev/null || echo false)"
	log_step "VS Code: window mode ($([[ "$want" == true ]] && echo "XWayland, for opacity" || echo native))"
	for f in "$apps/$VSCODE_BOX"-*.desktop; do
		[[ -f "$f" ]] || continue
		if [[ "$want" == true ]] && ! grep -q -- '/usr/share/code/code --ozone-platform=x11' "$f"; then
			run sed -i 's#/usr/share/code/code #/usr/share/code/code --ozone-platform=x11 #' "$f" && changed=1
		elif [[ "$want" != true ]] && grep -q -- '--ozone-platform=x11' "$f"; then
			run sed -i 's# --ozone-platform=x11##' "$f" && changed=1
		fi
	done
	if ((changed)); then
		log_ok "menu entries updated; close all VS Code windows and start it again"
	else
		log_skip "menu entries already match"
	fi
}

vscode_stage() {
	vscode_hide_host_install
	vscode_desktop_flags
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
