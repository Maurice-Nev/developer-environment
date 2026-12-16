#!/usr/bin/env bash
# Terminal stage: font and color palette for the desktop's terminal, so the
# prompt icons (MesloLGS NF) and colors look the same on every machine.
# Supported: Ptyxis (Fedora/Bazzite default), GNOME Terminal. Others: hint.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

TERMINAL_FONT="${DEVENV_TERMINAL_FONT:-MesloLGS NF 11}"
TERMINAL_PALETTE="devenv" # ~/.local/share/org.gnome.Ptyxis/palettes/devenv.palette (chezmoi)

_gs_has_schema() { gsettings list-schemas 2>/dev/null | grep -x "$1" >/dev/null; }

# _gs_set SCHEMA[:PATH] KEY VALUE: set if different, report.
_gs_set() {
	local schema="$1" key="$2" value="$3" current
	current="$(gsettings get "$schema" "$key" 2>/dev/null || true)"
	if [[ "$current" == "$value" ]]; then
		log_skip "$key = $value"
		return 0
	fi
	run gsettings set "$schema" "$key" "$value" && log_ok "$key = $value"
}

_terminal_ptyxis() {
	local uuid profile
	log_step "Terminal: Ptyxis (font $TERMINAL_FONT, palette $TERMINAL_PALETTE)"
	_gs_set org.gnome.Ptyxis use-system-font false
	_gs_set org.gnome.Ptyxis font-name "'$TERMINAL_FONT'"
	uuid="$(gsettings get org.gnome.Ptyxis default-profile-uuid 2>/dev/null | tr -d "'")"
	if [[ -z "$uuid" ]]; then
		log_warn "Ptyxis has no default profile yet; open Ptyxis once, then: dev setup --stage terminal"
		return 0
	fi
	profile="org.gnome.Ptyxis.Profile:/org/gnome/Ptyxis/Profiles/$uuid/"
	_gs_set "$profile" palette "'$TERMINAL_PALETTE'"
	_gs_set "$profile" bold-is-bright false
}

_terminal_gnome_terminal() {
	local uuid profile
	log_step "Terminal: GNOME Terminal (font $TERMINAL_FONT)"
	uuid="$(gsettings get org.gnome.Terminal.ProfilesList default 2>/dev/null | tr -d "'")"
	[[ -n "$uuid" ]] || { log_skip "no GNOME Terminal profile"; return 0; }
	profile="org.gnome.Terminal.Legacy.Profile:/org/gnome/terminal/legacy/profiles:/:$uuid/"
	_gs_set "$profile" use-system-font false
	_gs_set "$profile" font "'$TERMINAL_FONT'"
}

terminal_stage() {
	if in_container; then
		log_step "Terminal"
		log_skip "inside a container: terminal settings belong to the host desktop"
		return 0
	fi
	if ! has gsettings || [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}${XDG_RUNTIME_DIR:-}" ]]; then
		log_step "Terminal"
		log_skip "no desktop session; set the terminal font to '$TERMINAL_FONT' by hand"
		return 0
	fi
	local any=0
	_gs_has_schema org.gnome.Ptyxis && { _terminal_ptyxis; any=1; }
	_gs_has_schema org.gnome.Terminal.ProfilesList && { _terminal_gnome_terminal; any=1; }
	if ((any == 0)); then
		log_step "Terminal"
		log_skip "no supported terminal (Ptyxis, GNOME Terminal); set the font to '$TERMINAL_FONT' by hand"
	fi
	return 0
}
