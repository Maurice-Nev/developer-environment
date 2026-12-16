#!/usr/bin/env bash
# Shared helpers for bootstrap.sh, bin/dev and host scripts.
# Source this file; it does not change shell options of the caller.

# Guard against double sourcing.
[[ -n "${_DEVENV_COMMON_LOADED:-}" ]] && return 0
_DEVENV_COMMON_LOADED=1

# Repository root (directory containing lib/).
DEVENV_ROOT="${DEVENV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export DEVENV_ROOT

# Global behaviour flags, set by the CLI parsers.
DEVENV_YES="${DEVENV_YES:-0}"         # 1 = answer "yes" to every confirmation
DEVENV_DRY_RUN="${DEVENV_DRY_RUN:-0}" # 1 = print actions instead of running them
DEVENV_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/devenv"

# ---------------------------------------------------------------- logging

if [[ -t 2 && -z "${NO_COLOR:-}" ]]; then
	_c_reset=$'\e[0m' _c_dim=$'\e[2m' _c_red=$'\e[31m' _c_green=$'\e[32m'
	_c_yellow=$'\e[33m' _c_blue=$'\e[34m' _c_bold=$'\e[1m'
else
	_c_reset='' _c_dim='' _c_red='' _c_green='' _c_yellow='' _c_blue='' _c_bold=''
fi

log_step() { printf '%s==>%s %s%s%s\n' "$_c_blue" "$_c_reset" "$_c_bold" "$*" "$_c_reset" >&2; }
log_info() { printf '    %s\n' "$*" >&2; }
log_ok() { printf '    %sok%s %s\n' "$_c_green" "$_c_reset" "$*" >&2; }
log_skip() { printf '    %s-- %s%s\n' "$_c_dim" "$*" "$_c_reset" >&2; }
log_warn() { printf '    %swarn%s %s\n' "$_c_yellow" "$_c_reset" "$*" >&2; }
log_error() { printf '%serror%s %s\n' "$_c_red" "$_c_reset" "$*" >&2; }
die() {
	log_error "$*"
	exit 1
}

# ---------------------------------------------------------------- helpers

has() { command -v "$1" >/dev/null 2>&1; }

is_dry_run() { [[ "$DEVENV_DRY_RUN" == 1 ]]; }

# run CMD...: execute, or only print it in dry-run mode.
run() {
	if is_dry_run; then
		printf '    %s[dry-run]%s %s\n' "$_c_yellow" "$_c_reset" "$*" >&2
		return 0
	fi
	"$@"
}

# as_root CMD...: run with root privileges (directly if already root).
as_root() {
	if [[ $EUID -eq 0 ]]; then
		run "$@"
	elif has sudo; then
		run sudo "$@"
	else
		die "need root privileges for: $* (sudo not found)"
	fi
}

# confirm "question": returns 0 for yes.
# --yes answers yes; without a terminal the answer is no.
confirm() {
	local question="$1" answer
	if [[ "$DEVENV_YES" == 1 ]]; then
		log_info "$question [auto-yes]"
		return 0
	fi
	if is_dry_run; then
		log_info "$question [dry-run: assumed yes]"
		return 0
	fi
	if [[ ! -t 0 ]]; then
		log_warn "$question -> no (non-interactive, use --yes)"
		return 1
	fi
	read -r -p "    $question [y/N] " answer
	[[ "$answer" =~ ^([yY]|[yY][eE][sS]|[jJ]|[jJ][aA])$ ]]
}

# ---------------------------------------------------------------- platform

# os_release_get KEY [FILE]: print value of KEY from os-release.
os_release_get() {
	local key="$1" file="${2:-${DEVENV_OS_RELEASE:-/etc/os-release}}" line value
	[[ -r "$file" ]] || return 1
	while IFS= read -r line; do
		if [[ "$line" == "$key="* ]]; then
			value="${line#*=}"
			value="${value#\"}"
			value="${value%\"}"
			value="${value#\'}"
			value="${value%\'}"
			printf '%s\n' "$value"
			return 0
		fi
	done <"$file"
	return 1
}

# is_atomic: true on image-based systems (Silverblue, Bazzite, Aurora, …).
is_atomic() {
	[[ -e "${DEVENV_OSTREE_BOOTED:-/run/ostree-booted}" ]]
}

# detect_adapter: print host adapter name (atomic|dnf|apt|pacman|unknown).
# DEVENV_ADAPTER overrides detection.
detect_adapter() {
	if [[ -n "${DEVENV_ADAPTER:-}" ]]; then
		printf '%s\n' "$DEVENV_ADAPTER"
		return 0
	fi
	if is_atomic; then
		printf 'atomic\n'
		return 0
	fi
	local id like
	id="$(os_release_get ID || true)"
	like="$(os_release_get ID_LIKE || true)"
	case " $id $like " in
	*" fedora "* | *" rhel "* | *" centos "*) printf 'dnf\n' ;;
	*" debian "* | *" ubuntu "*) printf 'apt\n' ;;
	*" arch "*) printf 'pacman\n' ;;
	*) printf 'unknown\n' ;;
	esac
}

# platform_key: "<id>-<version>" used to separate binary data (e.g. fedora-44).
platform_key() {
	local id version like
	id="$(os_release_get ID || echo linux)"
	like="$(os_release_get ID_LIKE || true)"
	version="$(os_release_get VERSION_ID || echo rolling)"
	# Same rule as ~/.zshenv: Fedora derivatives share the fedora key.
	[[ " $like " == *" fedora "* ]] && id=fedora
	printf '%s-%s\n' "$id" "$version"
}

# arch_name: normalized CPU architecture (x86_64|aarch64).
arch_name() {
	local m
	m="$(uname -m)"
	case "$m" in
	x86_64 | amd64) printf 'x86_64\n' ;;
	aarch64 | arm64) printf 'aarch64\n' ;;
	*) printf '%s\n' "$m" ;;
	esac
}

in_container() {
	[[ -n "${CONTAINER_ID:-}" || -e /run/.containerenv || -e /.dockerenv ]]
}

# ---------------------------------------------------------------- files

# backup_path PATH: copy an existing file/dir into the state backup dir.
# Prints the backup location. Does nothing if PATH does not exist.
backup_path() {
	local src="$1" stamp dest
	[[ -e "$src" || -L "$src" ]] || return 0
	stamp="${DEVENV_BACKUP_STAMP:-$(date +%Y%m%d-%H%M%S)}"
	DEVENV_BACKUP_STAMP="$stamp"
	dest="$DEVENV_STATE_DIR/backups/$stamp${src#"$HOME"}"
	run mkdir -p "$(dirname "$dest")"
	run cp -a "$src" "$dest"
	printf '%s\n' "$dest"
}

# sha256_of FILE: print the sha256 hex digest.
sha256_of() {
	sha256sum "$1" | cut -d' ' -f1
}
