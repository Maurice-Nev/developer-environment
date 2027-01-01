#!/usr/bin/env bash
# Images (images/<name>/Containerfile) and boxes (boxes/distrobox.ini).
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

BOXES_INI="${DEVENV_BOXES_INI:-$DEVENV_ROOT/boxes/distrobox.ini}"
IMAGE_PREFIX="localhost/devenv-"

engine() {
	if [[ -n "${DEV_ENGINE:-}" ]]; then "$DEV_ENGINE" "$@"; elif has podman; then podman "$@"; else docker "$@"; fi
}

# ---------------------------------------------------------------- images

image_names() {
	local d
	for d in "$DEVENV_ROOT"/images/*/Containerfile; do
		[[ -e "$d" ]] || continue
		d="${d%/Containerfile}"
		printf '%s\n' "${d##*/}"
	done
}

image_ref() { printf '%s%s:%s\n' "$IMAGE_PREFIX" "$1" "${2:-current}"; }

image_id() { engine image inspect --format '{{.Id}}' "$1" 2>/dev/null; }

image_build() {
	local name="$1" dir="$DEVENV_ROOT/images/$1" stamp commit dirty=""
	[[ -f "$dir/Containerfile" ]] || die "no image '$name' (available: $(image_names | tr '\n' ' '))"
	stamp="$(date +%Y%m%d-%H%M)"
	commit="$(git -C "$DEVENV_ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
	git -C "$DEVENV_ROOT" diff --quiet -- "images/$name" 2>/dev/null || dirty="-dirty"
	log_step "Build image $name -> $(image_ref "$name" "$stamp")"
	run engine build \
		--label "devenv.image=$name" \
		--label "devenv.commit=$commit$dirty" \
		--label "devenv.built=$stamp" \
		-t "$(image_ref "$name" "$stamp")" \
		-t "$(image_ref "$name")" \
		-f "$dir/Containerfile" "$dir"
	is_dry_run || log_ok "built $(image_ref "$name" "$stamp") (also tagged :current)"
}

# image_prune_candidates [KEEP]: dated tags of devenv images that can go.
# Kept per image: the KEEP newest dated tags (default 2, for rolling back),
# the tag :current points to, and every image a container still uses.
image_prune_candidates() {
	local keep="${1:-2}" name ref id n used current
	used=" $(engine ps -a --format '{{.ImageID}}' 2>/dev/null | tr '\n' ' ') "
	while IFS= read -r name; do
		current="$(image_id "$(image_ref "$name")" || true)"
		current="${current#sha256:}"
		n=0
		while read -r ref id; do
			[[ "$ref" == *:current ]] && continue
			n=$((n + 1))
			((n <= keep)) && continue
			id="${id#sha256:}"
			[[ -n "$current" && "$current" == "$id"* ]] && continue
			[[ "$used" == *" ${id:0:12}"* ]] && continue
			printf '%s\n' "$ref"
		done < <(engine images --format '{{.Repository}}:{{.Tag}} {{.ID}}' "$IMAGE_PREFIX$name" 2>/dev/null | sort -r)
	done < <(image_names)
	return 0
}

images_prune() {
	local keep="${1:-2}" ref
	local -a refs=()
	[[ "$keep" =~ ^[0-9]+$ ]] || die "usage: dev prune [KEEP]  (KEEP = dated versions to keep per image, default 2)"
	while IFS= read -r ref; do refs+=("$ref"); done < <(image_prune_candidates "$keep")
	if ((${#refs[@]} == 0)); then
		log_ok "nothing to prune (keeping the $keep newest versions per image)"
		return 0
	fi
	log_step "Old image versions (keeping the $keep newest per image and all in use)"
	printf '    %s\n' "${refs[@]}"
	confirm "remove these ${#refs[@]} image(s)?" || return 0
	for ref in "${refs[@]}"; do
		run engine rmi "$ref" >/dev/null && log_ok "removed $ref"
	done
}

# ---------------------------------------------------------------- boxes (ini)

box_names() {
	local line
	while IFS= read -r line; do
		[[ "$line" =~ ^\[([A-Za-z0-9_.-]+)\]$ ]] && printf '%s\n' "${BASH_REMATCH[1]}"
	done <"$BOXES_INI"
	return 0
}

# box_get BOX KEY: value of KEY in section [BOX].
box_get() {
	local box="$1" key="$2" line section=""
	while IFS= read -r line; do
		if [[ "$line" =~ ^\[([A-Za-z0-9_.-]+)\]$ ]]; then
			section="${BASH_REMATCH[1]}"
		elif [[ "$section" == "$box" && "$line" == "$key="* ]]; then
			printf '%s\n' "${line#*=}"
			return 0
		fi
	done <"$BOXES_INI"
	return 1
}

# box_volumes BOX: host side of every volume= of BOX, with $HOME expanded
# (distrobox assemble expands it the same way).
box_volumes() {
	local box="$1" line section="" src
	while IFS= read -r line; do
		if [[ "$line" =~ ^\[([A-Za-z0-9_.-]+)\]$ ]]; then
			section="${BASH_REMATCH[1]}"
		elif [[ "$section" == "$box" && "$line" == volume=* ]]; then
			src="${line#volume=}"
			src="${src%%:*}"
			src="${src//\$\{HOME\}/$HOME}"
			src="${src//\$HOME/$HOME}"
			printf '%s\n' "$src"
		fi
	done <"$BOXES_INI"
	return 0
}

# Where a box's own VS Code server directory is mounted inside the box; an
# init hook binds it over ~/.vscode-server (see boxes/distrobox.ini).
BOX_VSCODE_SERVER_MOUNT=/var/lib/devenv/vscode-server

# box_vscode_server_dir BOX: host side of the box's VS Code server volume.
box_vscode_server_dir() {
	box_volumes "$1" | grep '/vscode-server/' | head -n1
}

# box_vscode_server_state BOX: how ~/.vscode-server looks inside the box:
#   own      the box's own directory (inode equals the host side)
#   shared   something else, e.g. the shared ~/.vscode-server
#   stopped  box not running (not started just to check)
#   old      created without the neutral mount point: needs recreate
box_vscode_server_state() {
	local box="$1" dir inner outer
	dir="$(box_vscode_server_dir "$box")"
	if ! engine container inspect --format '{{range .Mounts}}{{.Destination}} {{end}}' "$box" 2>/dev/null |
		grep -q -- "$BOX_VSCODE_SERVER_MOUNT"; then
		echo old
		return 0
	fi
	if [[ "$(engine container inspect --format '{{.State.Running}}' "$box" 2>/dev/null)" != true ]]; then
		echo stopped
		return 0
	fi
	# shellcheck disable=SC2016 # expanded inside the box
	inner="$(engine exec -u "$(id -un)" "$box" sh -c 'stat -c %i "$HOME/.vscode-server"' 2>/dev/null || true)"
	outer="$(stat -c %i "$dir" 2>/dev/null || true)"
	if [[ -n "$inner" && "$inner" == "$outer" ]]; then echo own; else echo shared; fi
}

# _box_create BOX: create host directories for its volumes, then assemble.
_box_create() {
	local box="$1" dir
	while IFS= read -r dir; do
		[[ -n "$dir" && ! -e "$dir" ]] && run mkdir -p "$dir"
	done < <(box_volumes "$box")
	run distrobox assemble create --file "$BOXES_INI" --name "$box"
	# distrobox writes the exported menu entry anew (exported_apps) and so
	# drops the window flags of the vscode stage: put them back.
	if [[ "$box" == "${DEVENV_VSCODE_BOX:-vscode}" && -n "$(box_get "$box" exported_apps)" ]] && ! is_dry_run; then
		# Not followed by shellcheck: vscodeserver.sh sources this file, and
		# following vscode.sh from here makes its analysis run for ages.
		# shellcheck source=/dev/null
		source "$DEVENV_ROOT/lib/vscode.sh"
		vscode_desktop_flags
	fi
}

box_require() {
	box_names | grep -x -- "$1" >/dev/null || die "unknown box '$1' (defined: $(box_names | tr '\n' ' '))"
}

box_exists() { engine container inspect "$1" >/dev/null 2>&1; }
box_image_id() { engine container inspect --format '{{.Image}}' "$1" 2>/dev/null; }
box_state() { engine container inspect --format '{{.State.Status}}' "$1" 2>/dev/null || echo missing; }

# box_check BOX: prints one of missing|no-image|outdated|ok
box_check() {
	local box="$1" image want have
	image="$(box_get "$box" image)"
	if ! box_exists "$box"; then
		image_id "$image" >/dev/null && echo missing || echo no-image
		return 0
	fi
	want="$(image_id "$image" || true)"
	have="$(box_image_id "$box")"
	if [[ -n "$want" && "${have#sha256:}" != "${want#sha256:}" ]]; then echo outdated; else echo ok; fi
}

boxes_status() {
	local box state check image
	printf '%-12s %-10s %-10s %s\n' BOX STATE CHECK IMAGE
	while IFS= read -r box; do
		state="$(box_state "$box")"
		check="$(box_check "$box")"
		image="$(box_get "$box" image)"
		printf '%-12s %-10s %-10s %s\n' "$box" "$state" "$check" "$image"
	done < <(box_names)
	# Boxes that exist but are not declared (never touched by dev).
	local declared other
	declared=" $(box_names | tr '\n' ' ') "
	while IFS= read -r other; do
		[[ -n "$other" && "$declared" != *" $other "* ]] && printf '%-12s %-10s %-10s %s\n' "$other" "$(box_state "$other")" unmanaged "-"
	done < <(distrobox list --no-color 2>/dev/null | awk -F'|' 'NR>1 {gsub(/ /,"",$2); print $2}')
	return 0
}

boxes_plan() {
	local box check any=0
	while IFS= read -r box; do
		check="$(box_check "$box")"
		case "$check" in
		ok) continue ;;
		missing) echo "create   $box   (dev apply)" ;;
		no-image) echo "build    $(box_get "$box" image)   (dev build ${box})" ;;
		outdated) echo "recreate $box   newer image available (dev recreate $box)" ;;
		esac
		any=1
	done < <(box_names)
	((any)) || log_ok "everything matches boxes/distrobox.ini"
}

boxes_apply() {
	local box check
	while IFS= read -r box; do
		check="$(box_check "$box")"
		case "$check" in
		missing)
			if confirm "create box '$box' from $(box_get "$box" image)?"; then
				_box_create "$box"
			fi
			;;
		no-image) log_warn "$box: image $(box_get "$box" image) not built - run: dev build $box" ;;
		outdated) log_info "$box: newer image available - run: dev recreate $box" ;;
		ok) log_skip "$box up to date" ;;
		esac
	done < <(box_names)
}

box_recreate() {
	local box="$1"
	box_require "$box"
	image_id "$(box_get "$box" image)" >/dev/null || die "image for '$box' not built - run: dev build $box"
	log_warn "recreating '$box' removes the container (packages installed by hand inside it)."
	log_info "home, projects and mise runtimes are outside the box and stay."
	confirm "recreate box '$box'?" || return 1
	if box_exists "$box"; then
		run distrobox stop --yes "$box" >/dev/null 2>&1 || true
		run distrobox rm --force "$box"
	fi
	_box_create "$box"
}
