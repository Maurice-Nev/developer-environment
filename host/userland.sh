#!/usr/bin/env bash
# Userland stage: pinned user-level tools in ~/.local, independent of the
# host distribution. No root needed.
# shellcheck shell=bash
# shellcheck source=../lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
# shellcheck source=versions.env
source "$DEVENV_ROOT/host/versions.env"

USERLAND_BIN="${USERLAND_BIN:-$HOME/.local/bin}"
USERLAND_FONTS="${USERLAND_FONTS:-${XDG_DATA_HOME:-$HOME/.local/share}/fonts/devenv}"

# _pin TOOL FIELD: read <TOOL>_<ARCH>_<FIELD> (or <TOOL>_<FIELD>) from versions.env.
_pin() {
	local tool="${1^^}" field="$2" arch var
	arch="$(arch_name)"
	arch="${arch^^}"
	var="${tool}_${arch}_${field}"
	[[ "$field" == VERSION ]] && var="${tool}_VERSION"
	[[ -n "${!var:-}" ]] || return 1
	printf '%s\n' "${!var}"
}

# _download URL SHA256 DEST: download and verify, abort on mismatch.
_download() {
	local url="$1" sha="$2" dest="$3" actual
	curl -fsSL --retry 3 --connect-timeout 15 -o "$dest" "$url" || {
		log_error "download failed: $url"
		return 1
	}
	actual="$(sha256_of "$dest")"
	if [[ "$actual" != "$sha" ]]; then
		log_error "checksum mismatch for $url"
		log_error "  expected $sha"
		log_error "  got      $actual"
		rm -f "$dest"
		return 1
	fi
}

# userland_installed_version TOOL: true if the pinned version is installed.
userland_is_current() {
	local tool="$1" version bin="$USERLAND_BIN/$1"
	version="$(_pin "$tool" VERSION)"
	[[ -x "$bin" ]] && "$bin" --version 2>/dev/null | grep -qF "$version"
}

userland_install_tool() {
	local tool="$1" version url sha type tmp
	version="$(_pin "$tool" VERSION)"
	if userland_is_current "$tool"; then
		log_skip "$tool $version already installed"
		return 0
	fi
	url="$(_pin "$tool" URL)" || die "no pinned download for $tool on $(arch_name)"
	sha="$(_pin "$tool" SHA256)"
	type="$(_pin "$tool" TYPE)"

	if [[ -x "$USERLAND_BIN/$tool" ]]; then
		confirm "replace $USERLAND_BIN/$tool with pinned version $version?" || {
			log_warn "keeping existing $tool"
			return 0
		}
	fi
	if is_dry_run; then
		run install "$tool $version" "-> $USERLAND_BIN/$tool"
		return 0
	fi

	tmp="$(mktemp -d)"
	# shellcheck disable=SC2064
	trap "rm -rf '$tmp'" RETURN
	_download "$url" "$sha" "$tmp/download" || return 1
	case "$type" in
	bin) mv "$tmp/download" "$tmp/$tool" ;;
	tgz) tar -xzf "$tmp/download" -C "$tmp" ;;
	*) die "unknown download type '$type' for $tool" ;;
	esac
	local found
	found="$(find "$tmp" -type f -name "$tool" | head -n1)"
	[[ -n "$found" ]] || die "$tool binary not found in $url"
	mkdir -p "$USERLAND_BIN"
	install -m 0755 "$found" "$USERLAND_BIN/$tool"
	log_ok "$tool $version installed"
}

userland_install_fonts() {
	local entry name sha dest missing=0
	for entry in "${FONT_FILES[@]}"; do
		name="${entry%%:*}"
		sha="${entry##*:}"
		dest="$USERLAND_FONTS/$name"
		if [[ -f "$dest" && "$(sha256_of "$dest")" == "$sha" ]]; then
			continue
		fi
		missing=1
		if is_dry_run; then
			run install "font '$name'" "-> $USERLAND_FONTS"
			continue
		fi
		mkdir -p "$USERLAND_FONTS"
		_download "$FONT_BASE_URL/${name// /%20}" "$sha" "$dest" || return 1
	done
	if ((missing)); then
		if has fc-cache && ! is_dry_run; then fc-cache -f "$USERLAND_FONTS" >/dev/null 2>&1 || true; fi
		is_dry_run || log_ok "MesloLGS NF installed in $USERLAND_FONTS"
	else
		log_skip "MesloLGS NF already installed"
	fi
}

userland_link_dev() {
	local target="$DEVENV_ROOT/bin/dev" link="$USERLAND_BIN/dev"
	if [[ -L "$link" && "$(readlink "$link")" == "$target" ]]; then
		log_skip "dev already linked"
		return 0
	fi
	if [[ -e "$link" && ! -L "$link" ]]; then
		die "$link exists and is not a symlink; move it away first"
	fi
	run mkdir -p "$USERLAND_BIN"
	run ln -sfn "$target" "$link"
	is_dry_run || log_ok "dev -> $target"
}

userland_stage() {
	log_step "Userland: pinned tools in $USERLAND_BIN"
	local tool
	for tool in "${USERLAND_TOOLS[@]}"; do
		userland_install_tool "$tool" || return 1
	done
	userland_install_fonts || return 1
	userland_link_dev
	case ":$PATH:" in
	*":$USERLAND_BIN:"*) ;;
	*) export PATH="$USERLAND_BIN:$PATH" ;;
	esac
}
