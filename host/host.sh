#!/usr/bin/env bash
# Host stage: make sure the host provides the minimal "host contract".
# shellcheck shell=bash
# shellcheck source=../lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"

# Tools every host must provide. A container engine (podman or docker)
# is checked separately.
HOST_REQUIRED=(bash git curl tar gzip zsh distrobox)
# Nice to have; missing ones only produce a warning.
HOST_OPTIONAL=(fc-cache chsh)

host_load_adapter() {
	DEVENV_HOST_ADAPTER="$(detect_adapter)"
	local file="$DEVENV_ROOT/host/adapters/$DEVENV_HOST_ADAPTER.sh"
	if [[ -r "$file" ]]; then
		# shellcheck source=/dev/null
		source "$file"
	else
		DEVENV_HOST_ADAPTER=unknown
		adapter_describe() { printf 'unknown (%s)\n' "$(os_release_get PRETTY_NAME || echo '?')"; }
		adapter_pkg() { printf '\n'; }
		adapter_install() { return 1; }
	fi
}

# host_engine: print the container engine to use (podman preferred).
host_engine() {
	if [[ -n "${DEV_ENGINE:-}" ]]; then
		printf '%s\n' "$DEV_ENGINE"
	elif has podman; then
		printf 'podman\n'
	elif has docker; then
		printf 'docker\n'
	else
		return 1
	fi
}

# host_missing: print missing required tools, one per line.
host_missing() {
	local tool
	for tool in "${HOST_REQUIRED[@]}"; do
		has "$tool" || printf '%s\n' "$tool"
	done
	host_engine >/dev/null || printf 'podman\n'
}

host_stage() {
	log_step "Host: $(adapter_describe)"
	local missing=() installable=() manual=() tool pkg
	mapfile -t missing < <(host_missing)

	if ((${#missing[@]} == 0)); then
		log_ok "host contract satisfied ($(host_engine), distrobox, zsh, git, curl)"
	else
		for tool in "${missing[@]}"; do
			pkg="$(adapter_pkg "$tool")"
			if [[ -n "$pkg" ]]; then installable+=("$pkg"); else manual+=("$tool"); fi
		done
		if ((${#installable[@]})); then
			if confirm "install missing host packages: ${installable[*]}?"; then
				adapter_install "${installable[@]}" || log_warn "package installation failed"
			else
				manual+=("${installable[@]}")
			fi
		fi
		for tool in "${manual[@]}"; do
			if declare -F adapter_hint >/dev/null; then
				log_warn "missing: $tool - $(adapter_hint "$tool")"
			else
				log_warn "missing: $tool - please install it with your package manager"
			fi
		done
	fi

	for tool in "${HOST_OPTIONAL[@]}"; do
		has "$tool" || log_warn "optional tool missing: $tool"
	done

	if [[ "${DEVENV_REBOOT_REQUIRED:-0}" == 1 ]]; then
		log_warn "packages were layered: reboot, then run ./bootstrap.sh again"
		return 2
	fi
	# Report the final state; the caller decides whether to continue.
	if ! is_dry_run && [[ -n "$(host_missing)" ]]; then
		log_warn "still missing: $(host_missing | tr '\n' ' ')"
		return 1
	fi
	return 0
}

host_load_adapter
