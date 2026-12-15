#!/usr/bin/env bash
# Host adapter: Arch Linux and derivatives (pacman).
# shellcheck shell=bash

adapter_describe() { printf 'pacman (Arch)\n'; }

adapter_pkg() {
	case "$1" in
	fc-cache) printf 'fontconfig\n' ;;
	chsh) printf 'util-linux\n' ;;
	*) printf '%s\n' "$1" ;;
	esac
}

adapter_install() {
	as_root pacman -Sy --needed --noconfirm --quiet "$@"
}
