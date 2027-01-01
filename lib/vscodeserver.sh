#!/usr/bin/env bash
# dev vscode-server HOST...: put the VS Code Server on SSH hosts from here, so
# they need no internet and VS Code connects without "Downloading VS Code
# Server". The files come from the vscode image (/opt/vscode-server, fetched
# at build time for the commit of its VS Code, images/vscode/server/fetch.sh).
#
# On a host they go where VS Code's own installer puts them:
#   ~/.vscode-server/code-<commit>                       the VS Code CLI
#   ~/.vscode-server/cli/servers/Stable-<commit>/server  the server
# A host that has both is left alone. Old commits are cleaned up by VS Code.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=boxes.sh
source "$DEVENV_ROOT/lib/boxes.sh"

VSCS_BOX="${DEVENV_VSCODE_BOX:-vscode}"
VSCS_PRODUCT=/usr/share/code/resources/app/product.json
# Free space a host needs for the unpacked server (about 550 MB) plus margin.
VSCS_NEED_KB=$((800 * 1024))

_vscs_ssh() { ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o RequestTTY=no "$@"; }

# vscodeserver_running_commit: commit of the VS Code in the running vscode box
# (empty if the box is not running).
vscodeserver_running_commit() {
	engine exec "$VSCS_BOX" sed -n 's/.*"commit": *"\([0-9a-f]*\)".*/\1/p' "$VSCS_PRODUCT" 2>/dev/null | head -n1
}

# vscodeserver_dist: print a local folder with commit, server-linux-ARCH.tar.gz
# and cli-linux-ARCH.tar.gz. Taken from the running vscode box, else from its
# image, and kept in the state dir per commit. DEVENV_VSCODE_SERVER_DIST
# points to such a folder instead (tests).
vscodeserver_dist() {
	if [[ -n "${DEVENV_VSCODE_SERVER_DIST:-}" ]]; then
		[[ -f "$DEVENV_VSCODE_SERVER_DIST/commit" ]] || die "no commit file in $DEVENV_VSCODE_SERVER_DIST"
		printf '%s\n' "$DEVENV_VSCODE_SERVER_DIST"
		return 0
	fi
	local -a from commit cache
	if engine exec "$VSCS_BOX" test -f /opt/vscode-server/commit 2>/dev/null; then
		from=(exec "$VSCS_BOX")
	elif engine image exists "$(image_ref vscode)" 2>/dev/null &&
		engine run --rm --entrypoint test "$(image_ref vscode)" -f /opt/vscode-server/commit 2>/dev/null; then
		from=(run --rm --entrypoint "" "$(image_ref vscode)")
	else
		die "the vscode image has no VS Code Server yet: dev build vscode, then dev recreate vscode (host terminal)"
	fi
	commit="$(engine "${from[@]}" cat /opt/vscode-server/commit)"
	[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "unexpected commit '$commit' in the vscode image"
	cache="$DEVENV_STATE_DIR/vscode-server/$commit"
	if [[ ! -f "$cache/commit" ]]; then
		log_info "copying the VS Code Server files out of the vscode box (once per VS Code version)"
		rm -rf "$cache.tmp"
		mkdir -p "$cache.tmp"
		engine "${from[@]}" tar -C /opt/vscode-server -c . | tar -x -C "$cache.tmp" ||
			{ rm -rf "$cache.tmp"; die "could not copy the files out of the vscode box"; }
		# older versions are not needed any more
		find "$DEVENV_STATE_DIR/vscode-server" -mindepth 1 -maxdepth 1 ! -name "$commit.tmp" -exec rm -rf {} +
		mv "$cache.tmp" "$cache"
	fi
	printf '%s\n' "$cache"
}

# _vscs_arch MACHINE: uname -m -> VS Code's name (empty = not supported).
_vscs_arch() {
	case "$1" in
	x86_64 | amd64) printf 'x64\n' ;;
	aarch64 | arm64) printf 'arm64\n' ;;
	*) printf '\n' ;;
	esac
}

# vscodeserver_push DIST HOST [CHECK]: install on HOST unless it is there.
# CHECK=1 only reports. Returns 1 when HOST could not be done.
vscodeserver_push() {
	local dist="$1" host="$2" check="${3:-}" commit probe machine libc arch free have_cli have_server
	commit="$(cat "$dist/commit")"
	# Runs in the host's login shell (sh syntax).
	if ! probe="$(_vscs_ssh "$host" "uname -m
		if ls /lib/ld-musl-* >/dev/null 2>&1; then echo musl; else echo glibc; fi
		d=\"\$HOME/.vscode-server\"
		[ -x \"\$d/code-$commit\" ] && echo cli=yes
		[ -f \"\$d/cli/servers/Stable-$commit/server/product.json\" ] && echo server=yes
		echo free=\$(df -Pk \"\$HOME\" | awk 'NR==2 {print \$4}')" 2>/dev/null)"; then
		log_warn "$host: no SSH login with the key (sshz $host, ssh-copy-id)"
		return 1
	fi
	machine="$(sed -n 1p <<<"$probe")"
	libc="$(sed -n 2p <<<"$probe")"
	have_cli="$(grep -c '^cli=yes' <<<"$probe" || true)"
	have_server="$(grep -c '^server=yes' <<<"$probe" || true)"
	free="$(sed -n 's/^free=//p' <<<"$probe")"
	if ((have_cli && have_server)); then
		log_skip "$host: VS Code Server ${commit:0:10} is there"
		return 0
	fi
	arch="$(_vscs_arch "$machine")"
	if [[ -z "$arch" ]]; then
		log_warn "$host: $machine is not supported by VS Code"
		return 1
	fi
	if [[ "$libc" == musl ]]; then
		log_warn "$host: musl (Alpine) needs the alpine build, not included"
		return 1
	fi
	if [[ ! -f "$dist/server-linux-$arch.tar.gz" || ! -f "$dist/cli-linux-$arch.tar.gz" ]]; then
		log_warn "$host: $arch is not in the vscode image (VSCODE_SERVER_ARCHES in images/vscode/Containerfile)"
		return 1
	fi
	if [[ "$free" =~ ^[0-9]+$ ]] && ((free < VSCS_NEED_KB)); then
		log_warn "$host: only $((free / 1024)) MB free in its home, the server needs about 800 MB"
		return 1
	fi
	if [[ -n "$check" ]]; then
		log_info "$host: would install VS Code Server ${commit:0:10} ($arch)"
		return 0
	fi
	if is_dry_run; then
		log_info "[dry-run] $host: would copy VS Code Server ${commit:0:10} ($arch)"
		return 0
	fi
	local size
	size="$(du -m "$dist/server-linux-$arch.tar.gz" | cut -f1)"
	if ((!have_server)); then
		log_info "$host: copying the server ($size MB) ..."
		# Unpacked next to the target and moved at the end: an interrupted copy
		# never looks like a finished server to VS Code.
		ssh -o BatchMode=yes -o ConnectTimeout=10 -o RequestTTY=no "$host" "set -e
			d=\"\$HOME/.vscode-server/cli/servers\"
			t=\"\$d/.Stable-$commit.devenv\"
			rm -rf \"\$t\"; mkdir -p \"\$t/server\"
			tar -xzf - -C \"\$t/server\" --strip-components=1
			rm -rf \"\$d/Stable-$commit\"
			mv \"\$t\" \"\$d/Stable-$commit\"" <"$dist/server-linux-$arch.tar.gz" ||
			{ log_warn "$host: copying the server failed"; return 1; }
	fi
	if ((!have_cli)); then
		ssh -o BatchMode=yes -o ConnectTimeout=10 -o RequestTTY=no "$host" "set -e
			d=\"\$HOME/.vscode-server\"
			t=\"\$d/.code-$commit.devenv\"
			rm -rf \"\$t\"; mkdir -p \"\$t\"
			tar -xzf - -C \"\$t\"
			chmod 755 \"\$t/code\"
			mv \"\$t/code\" \"\$d/code-$commit\"
			rm -rf \"\$t\"" <"$dist/cli-linux-$arch.tar.gz" ||
			{ log_warn "$host: copying the CLI failed"; return 1; }
	fi
	log_ok "$host: VS Code Server ${commit:0:10} installed ($arch)"
}

vscodeserver_cmd() {
	local check="" host dist running commit failed=0
	local -a hosts=()
	while (($#)); do
		case "$1" in
		--check) check=1; shift ;;
		-h | --help) hosts=(); break ;;
		-*) die "vscode-server: unknown option '$1'" ;;
		all)
			# shellcheck source=sshhosts.sh
			source "$DEVENV_ROOT/lib/sshhosts.sh"
			mapfile -t -O "${#hosts[@]}" hosts < <(sshhost_names)
			shift
			;;
		*) hosts+=("$1"); shift ;;
		esac
	done
	((${#hosts[@]})) || die "usage: dev vscode-server [--check] HOST...|all   (also: sshz vscode HOST)"
	dist="$(vscodeserver_dist)"
	commit="$(cat "$dist/commit")"
	running="$(vscodeserver_running_commit || true)"
	if [[ -n "$running" && "$running" != "$commit" ]]; then
		log_warn "the running VS Code is ${running:0:10}, the image has ${commit:0:10}: dev recreate vscode (host terminal) first"
	fi
	log_step "VS Code Server ${commit:0:10} on ${#hosts[@]} host(s)"
	for host in "${hosts[@]}"; do
		vscodeserver_push "$dist" "$host" "$check" || failed=1
	done
	return "$failed"
}
