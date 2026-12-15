#!/usr/bin/env bash
# VS Code stage: install the local (UI-side) extensions listed in
# home/.chezmoidata/vscode.yaml into the central VS Code. Remote extensions
# are installed by VS Code itself on attach (dev.containers.defaultExtensions).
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

vscode_stage() {
	log_step "VS Code: local extensions"
	local wanted installed ext
	wanted="$("${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template \
		'{{ range .vscode.local_extensions }}{{ . }}{{ "\n" }}{{ end }}' 2>/dev/null)" || {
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
