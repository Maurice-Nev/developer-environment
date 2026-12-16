#!/usr/bin/env bash
# dev outdated: compare pinned versions with the newest upstream releases.
# Read-only: only reports, never changes a pin. Needs network.
# GITHUB_TOKEN (or a logged-in gh) raises the GitHub API rate limit.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=../host/versions.env
source "$DEVENV_ROOT/host/versions.env"

_od_updates=0 _od_errors=0

_od_token() {
	if [[ -n "${GITHUB_TOKEN:-}" ]]; then
		printf '%s\n' "$GITHUB_TOKEN"
	elif has gh; then
		gh auth token 2>/dev/null || true
	fi
}

# _od_latest OWNER/REPO: tag of the newest release (falls back to newest tag).
_od_latest() {
	local repo="$1" token json
	local -a auth=()
	token="$(_od_token)"
	[[ -n "$token" ]] && auth=(-H "Authorization: Bearer $token")
	json="$(curl -fsSL --retry 2 "${auth[@]}" "https://api.github.com/repos/$repo/releases/latest" 2>/dev/null)" ||
		json="$(curl -fsSL --retry 2 "${auth[@]}" "https://api.github.com/repos/$repo/tags?per_page=1" 2>/dev/null)" ||
		return 1
	sed -n -E 's/.*"(tag_name|name)": *"([^"]+)".*/\2/p' <<<"$json" | head -n1
}

# _od_report LABEL PINNED LATEST [HOW]
_od_report() {
	local label="$1" pinned="${2#v}" latest="${3#v}" how="${4:-}"
	if [[ -z "$latest" ]]; then
		log_warn "$label: could not check (network or API limit)"
		_od_errors=$((_od_errors + 1))
	elif [[ "$pinned" == "$latest" ]]; then
		log_ok "$label $pinned"
	else
		printf '    %sUPDATE%s %s %s -> %s\n' "$_c_yellow" "$_c_reset" "$label" "$pinned" "$latest" >&2
		[[ -n "$how" ]] && log_info "  $how"
		_od_updates=$((_od_updates + 1))
	fi
}

outdated_tools() {
	log_step "Tools (host/versions.env)"
	local tool var url repo
	for tool in "${USERLAND_TOOLS[@]}"; do
		var="${tool^^}_X86_64_URL"
		url="${!var}"
		repo="$(sed -E 's#https://github.com/([^/]+/[^/]+)/.*#\1#' <<<"$url")"
		var="${tool^^}_VERSION"
		_od_report "$tool" "${!var}" "$(_od_latest "$repo" || true)" \
			"edit ${tool^^}_* in host/versions.env (sha256 from the release page), then dev setup --stage userland"
	done
	_od_report "platformio udev rules" "$PIO_UDEV_VERSION" "$(_od_latest platformio/platformio-core || true)" \
		"edit PIO_UDEV_* in host/versions.env, then on the host: dev setup --stage usb"
}

outdated_plugins() {
	log_step "zsh plugins (home/.chezmoiexternal.toml)"
	local url repo tag
	while IFS= read -r url; do
		repo="$(sed -E 's#https://github.com/([^/]+/[^/]+)/.*#\1#' <<<"$url")"
		tag="$(sed -E 's#.*/refs/tags/(.+)\.tar\.gz#\1#' <<<"$url")"
		_od_report "${repo#*/}" "$tag" "$(_od_latest "$repo" || true)" \
			"edit url + checksum in home/.chezmoiexternal.toml, then chezmoi apply"
	done < <(sed -n -E 's/^url = "(https:\/\/github.com\/[^"]+\/refs\/tags\/[^"]+)"/\1/p' "$DEVENV_ROOT/home/.chezmoiexternal.toml")
}

# _od_registry_digest REGISTRY REPO TAG: manifest digest (anonymous registry API).
_od_registry_digest() {
	curl -fsSI --retry 2 \
		-H 'Accept: application/vnd.oci.image.index.v1+json' \
		-H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' \
		-H 'Accept: application/vnd.oci.image.manifest.v1+json' \
		-H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
		"https://$1/v2/$2/manifests/$3" 2>/dev/null |
		tr -d '\r' | sed -n -E 's/^[Dd]ocker-[Cc]ontent-[Dd]igest: *(.+)$/\1/p'
}

outdated_images() {
	log_step "Base images (images/*/Containerfile)"
	local from seen="" registry repo tag pinned latest next
	while IFS= read -r from; do
		[[ " $seen " == *" $from "* ]] && continue
		seen+=" $from"
		[[ "$from" =~ ^([^/]+)/(.+):([^@]+)@(sha256:[0-9a-f]+)$ ]] || continue
		registry="${BASH_REMATCH[1]}" repo="${BASH_REMATCH[2]}" tag="${BASH_REMATCH[3]}" pinned="${BASH_REMATCH[4]}"
		latest="$(_od_registry_digest "$registry" "$repo" "$tag")"
		if [[ -z "$latest" ]]; then
			log_warn "$repo:$tag: could not check"
			_od_errors=$((_od_errors + 1))
		elif [[ "$latest" == "$pinned" ]]; then
			log_ok "$repo:$tag (digest current)"
		else
			printf '    %sUPDATE%s %s:%s has a newer build (%s)\n' "$_c_yellow" "$_c_reset" "$repo" "$tag" "${latest:7:12}" >&2
			log_info "  set @$latest in the FROM lines, then dev build all && dev recreate <box>"
			_od_updates=$((_od_updates + 1))
		fi
		if [[ "$tag" =~ ^[0-9]+$ ]]; then
			next=$((tag + 1))
			[[ -n "$(_od_registry_digest "$registry" "$repo" "$next")" ]] &&
				log_info "  note: $repo:$next exists (new Fedora release; switch when the host moves too)"
		fi
	done < <(sed -n -E 's/^FROM +([^ ]+).*/\1/p' "$DEVENV_ROOT"/images/*/Containerfile)
	return 0
}

outdated_run() {
	outdated_tools
	outdated_plugins
	outdated_images
	log_step "Summary"
	((_od_errors)) && log_warn "$_od_errors check(s) failed"
	if ((_od_updates)); then
		log_warn "$_od_updates update(s) available; pins change only when you edit them"
	else
		log_ok "all pins are current"
	fi
	return 0
}
