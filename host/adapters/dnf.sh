#!/usr/bin/env bash
# Host adapter: Fedora Workstation, RHEL-like (mutable, dnf).
# shellcheck shell=bash

adapter_describe() { printf 'dnf (Fedora/RHEL, mutable)\n'; }

# adapter_pkg TOOL: package that provides TOOL ("" = not installable).
adapter_pkg() {
	case "$1" in
	fc-cache) printf 'fontconfig\n' ;;
	chsh) printf 'util-linux-user\n' ;;
	*) printf '%s\n' "$1" ;;
	esac
}

adapter_install() {
	as_root dnf install -y -q --setopt=install_weak_deps=False "$@"
}
