#!/usr/bin/env bash
# Host adapter: image-based systems (Bazzite, Silverblue, Kinoite, Aurora, …).
# The OS image is not modified automatically. The only exception is zsh,
# which may be layered with rpm-ostree after explicit confirmation.
# shellcheck shell=bash

adapter_describe() { printf 'atomic (image-based, %s)\n' "$(os_release_get NAME || echo unknown)"; }

adapter_pkg() {
	case "$1" in
	zsh) printf 'zsh\n' ;;
	*) printf '\n' ;; # everything else: report only
	esac
}

adapter_install() {
	if ! has rpm-ostree; then
		log_warn "rpm-ostree not found; install manually: $*"
		return 1
	fi
	log_warn "layering packages into the OS image: $* (a reboot is required afterwards)"
	as_root rpm-ostree install --idempotent --allow-inactive "$@"
	# shellcheck disable=SC2034 # read by host_stage in host.sh
	DEVENV_REBOOT_REQUIRED=1
}

# Hint for tools the adapter refuses to layer.
adapter_hint() {
	printf 'install "%s" via your image (e.g. ujust, a -dx variant) or rpm-ostree, then re-run\n' "$1"
}
