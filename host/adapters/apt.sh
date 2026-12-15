#!/usr/bin/env bash
# Host adapter: Debian, Ubuntu and derivatives (apt).
# shellcheck shell=bash

adapter_describe() { printf 'apt (Debian/Ubuntu)\n'; }

adapter_pkg() {
	case "$1" in
	fc-cache) printf 'fontconfig\n' ;;
	chsh) printf 'passwd\n' ;;
	*) printf '%s\n' "$1" ;;
	esac
}

adapter_install() {
	as_root env DEBIAN_FRONTEND=noninteractive apt-get update -q
	as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends "$@"
}
