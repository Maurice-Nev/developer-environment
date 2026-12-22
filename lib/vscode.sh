#!/usr/bin/env bash
# VS Code stage: install the extensions listed in home/.chezmoidata/vscode.yaml.
# - local_extensions: into the central VS Code (UI side)
# - remote_extensions: into the boxes, with the VS Code server CLI that VS Code
#   put into ~/.vscode-server on the first attach. Dev Containers' own
#   mechanisms (defaultExtensions, attach config) do not install them for
#   attached containers. ~/.vscode-server is in the shared home, so installing
#   once covers every box.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# shellcheck source=boxes.sh
source "$DEVENV_ROOT/lib/boxes.sh"

VSCODE_BOX="${DEVENV_VSCODE_BOX:-vscode}"

_vscode_cli() {
	if has podman && podman container exists "$VSCODE_BOX" 2>/dev/null; then
		_box_exec "$VSCODE_BOX" /usr/bin/code "$@"
	elif [[ -x /usr/bin/code ]] && ! in_container; then
		/usr/bin/code "$@"
	else
		return 127
	fi
}

_vscode_list() {
	"${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template \
		"{{ range .vscode.$1 }}{{ . }}{{ \"\\n\" }}{{ end }}" 2>/dev/null
}

# _box_exec BOX CMD...: run as the user inside BOX (starts it if needed).
# Uses podman directly, so it works from the host and from inside a box.
_box_exec() {
	local box="$1"
	shift
	podman start "$box" >/dev/null 2>&1 || true
	podman exec -u "$(id -un)" -e HOME="$HOME" -w "$HOME" "$box" "$@"
}

# box_extension_list BOX: extensions from images/BOX/extensions.txt.
box_extension_list() {
	local file="$DEVENV_ROOT/images/$1/extensions.txt"
	[[ -f "$file" ]] || return 0
	sed -e 's/#.*//' -e 's/[[:space:]]//g' "$file" | grep -v '^$' || true
}

# Boxes VS Code attaches to: every box in distrobox.ini except the VS Code box.
_vscode_attach_boxes() {
	box_names | grep -vx "$VSCODE_BOX" || true
}

# Dev Containers "attach" settings per box: work as your user (not root),
# zsh as terminal. Written for every box, so a new box needs no extra file.
vscode_attach_configs() {
	local dir="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/globalStorage/ms-vscode-remote.remote-containers/nameConfigs"
	local box file content
	log_step "VS Code: attach settings per box"
	while IFS= read -r box; do
		file="$dir/$box.json"
		content="$(printf '{\n  "remoteUser": "%s",\n  "settings": {\n    "terminal.integrated.defaultProfile.linux": "zsh",\n    "terminal.integrated.profiles.linux": {\n      "zsh": { "path": "/usr/bin/zsh", "args": ["-l"] }\n    }\n  }\n}' "$(id -un)")"
		if [[ -f "$file" && "$(cat "$file")" == "$content" ]]; then
			log_skip "$box"
		else
			run mkdir -p "$dir"
			is_dry_run || printf '%s\n' "$content" >"$file"
			log_ok "$box: $file"
		fi
	done < <(_vscode_attach_boxes)
}

vscode_remote_extensions() {
	log_step "VS Code: extensions per box (images/<box>/extensions.txt)"
	local box ext server installed wanted
	while IFS= read -r box; do
		wanted="$(box_extension_list "$box")"
		[[ -n "$wanted" ]] || { log_skip "$box: no extensions listed"; continue; }
		if ! podman container exists "$box" 2>/dev/null; then
			log_skip "$box: box does not exist"
			continue
		fi
		# Each box has its own ~/.vscode-server (volume in distrobox.ini). A box
		# created before the volume was added would install into the shared
		# directory, so it is skipped until it is recreated.
		if [[ -n "$(box_vscode_server_dir "$box")" ]]; then
			podman start "$box" >/dev/null 2>&1 || true
			case "$(box_vscode_server_state "$box")" in
			own) ;;
			*)
				log_warn "$box: does not see its own VS Code server directory - on the host: dev recreate $box"
				continue
				;;
			esac
		fi
		# shellcheck disable=SC2016 # expanded inside the box
		server="$(_box_exec "$box" sh -c 'ls -td "$HOME"/.vscode-server/bin/*/ 2>/dev/null | head -n1')"
		if [[ -z "$server" ]]; then
			log_skip "$box: VS Code was not attached yet (dev enter $box, code .), then re-run"
			continue
		fi
		server="${server}bin/code-server"
		installed="$(_box_exec "$box" "$server" --list-extensions 2>/dev/null || true)"
		while IFS= read -r ext; do
			if grep -qix "$ext" <<<"$installed"; then
				log_skip "$box: $ext"
			else
				run _box_exec "$box" "$server" --install-extension "$ext" >/dev/null && log_ok "$box: $ext installed"
			fi
		done <<<"$wanted"
	done < <(_vscode_attach_boxes)
	return 0
}

# Hide a VS Code that ships with the host OS (e.g. Bazzite-DX) from the app
# menu, so only the central one is used. It cannot be uninstalled from an
# image-based OS; a user-level desktop entry with Hidden=true overrides it.
vscode_hide_host_install() {
	local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications" f name
	for f in /usr/share/applications/com.microsoft.VSCode.desktop \
		/usr/share/applications/com.microsoft.VSCode.UrlHandler.desktop \
		/usr/share/applications/code.desktop; do
		[[ -e "$f" ]] || continue
		name="${f##*/}"
		if [[ -f "$apps/$name" ]] && grep -qx 'Hidden=true' "$apps/$name"; then
			log_skip "host VS Code entry $name already hidden"
			continue
		fi
		run mkdir -p "$apps"
		if ! is_dry_run; then
			printf '[Desktop Entry]\nType=Application\nName=Visual Studio Code (host, hidden by devenv)\nHidden=true\n' >"$apps/$name"
		fi
		log_ok "hid host VS Code entry $name"
	done
	return 0
}

# Menu entries exported from the vscode box start /usr/share/code/code
# directly; add or remove the XWayland flag there (vscode.x11_window).
vscode_desktop_flags() {
	local apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications" want f changed=0
	want="$("${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" execute-template '{{ .vscode.x11_window }}' 2>/dev/null || echo false)"
	log_step "VS Code: window mode ($([[ "$want" == true ]] && echo "XWayland, for opacity" || echo native))"
	for f in "$apps/$VSCODE_BOX"-*.desktop; do
		[[ -f "$f" ]] || continue
		if [[ "$want" == true ]] && ! grep -q -- '/usr/share/code/code --ozone-platform=x11' "$f"; then
			run sed -i 's#/usr/share/code/code #/usr/share/code/code --ozone-platform=x11 #' "$f" && changed=1
		elif [[ "$want" != true ]] && grep -q -- '--ozone-platform=x11' "$f"; then
			run sed -i 's# --ozone-platform=x11##' "$f" && changed=1
		fi
	done
	if ((changed)); then
		log_ok "menu entries updated; close all VS Code windows and start it again"
	else
		log_skip "menu entries already match"
	fi
}

# _ssh_conf_hosts FILE: concrete host names of the Host lines in FILE
# (patterns with * ? ! are skipped), each once, in file order.
_ssh_conf_hosts() {
	awk 'tolower($1) == "host" {
		for (i = 2; i <= NF; i++) {
			if ($i ~ /^#/) break
			if ($i ~ /[*?!]/ || seen[$i]++) continue
			print $i
		}
	}' "$1"
}

# vscode_ssh_hosts_tsv: "group<TAB>host<TAB>home" for every host in an ssh
# config.d file that has a "# vscode-group: NAME" line. Home is /root for
# root, else /home/<user> (user as ssh resolves it; no connection).
vscode_ssh_hosts_tsv() {
	local dir="${DEVENV_SSH_CONFIG_D:-$HOME/.ssh/config.d}" f group host user cfg address
	for f in "$dir"/*.conf; do
		[[ -f "$f" ]] || continue
		group="$(sed -n 's/^#[[:space:]]*vscode-group:[[:space:]]*//p' "$f" | head -n1 | sed 's/[[:space:]]*$//')"
		[[ -n "$group" ]] || continue
		while IFS= read -r host; do
			cfg="$(ssh -n -G "$host" 2>/dev/null)"
			user="$(sed -n 's/^user //p' <<<"$cfg" | head -n1)"
			address="$(sed -n 's/^hostname //p' <<<"$cfg" | head -n1)"
			[[ -n "$user" ]] || continue
			if [[ "$user" == root ]]; then
				printf '%s\t%s\t/root\t%s\n' "$group" "$host" "$address"
			else
				printf '%s\t%s\t/home/%s\t%s\n' "$group" "$host" "$user" "$address"
			fi
		done < <(_ssh_conf_hosts "$f")
	done
}

# Project Manager (alefragnani.project-manager): one tag group per ssh
# config.d file that has "# vscode-group: NAME", one entry per host that
# opens it over SSH. Your own entries in projects.json stay untouched.
vscode_ssh_projects() {
	local file="${XDG_CONFIG_HOME:-$HOME/.config}/Code/User/globalStorage/alefragnani.project-manager/projects.json"
	local state="$DEVENV_STATE_DIR/vscode-ssh-projects.txt" tsv out
	log_step "VS Code: SSH hosts in Project Manager (# vscode-group: in ~/.ssh/config.d/*.conf)"
	tsv="$(vscode_ssh_hosts_tsv)"
	if [[ -z "$tsv" && ! -s "$state" ]]; then
		log_skip "no ssh config.d file with a vscode-group line"
		return 0
	fi
	if is_dry_run; then
		log_info "[dry-run] would write $(grep -c . <<<"$tsv") hosts to $file"
		return 0
	fi
	if out="$(python3 "$DEVENV_ROOT/lib/vscode-ssh-projects.py" "$file" "$state" <<<"$tsv")"; then
		log_ok "$out"
	else
		log_warn "could not update $file"
	fi
	return 0
}

vscode_stage() {
	vscode_hide_host_install
	vscode_desktop_flags
	vscode_attach_configs
	vscode_local_extensions
	vscode_own_extensions
	vscode_remote_extensions
	vscode_ssh_projects
}

# vscode_own_extensions: the extensions in vscode/extensions/ of this repo
# (packed to .vsix here, installed into the central VS Code when the
# installed version differs).
vscode_own_extensions() {
	log_step "VS Code: own extensions (vscode/extensions)"
	local dir id installed vsix
	if ! has python3; then
		log_skip "python3 missing: not packed"
		return 0
	fi
	if ! installed="$(_vscode_cli --list-extensions --show-versions 2>/dev/null)"; then
		log_skip "no VS Code yet"
		return 0
	fi
	for dir in "$DEVENV_ROOT"/vscode/extensions/*/; do
		[[ -f "$dir/package.json" ]] || continue
		mkdir -p "$DEVENV_STATE_DIR/vsix"
		vsix="$DEVENV_STATE_DIR/vsix/$(basename "$dir").vsix"
		id="$(python3 "$DEVENV_ROOT/lib/vscode-vsix.py" "$dir" "$vsix")" || {
			log_warn "$(basename "$dir"): packing failed"
			continue
		}
		if grep -qixF -- "$id" <<<"$installed"; then
			log_skip "$id"
		else
			run _vscode_cli --install-extension "$vsix" --force >/dev/null && log_ok "$id installed (reload VS Code windows)"
		fi
	done
	return 0
}

vscode_local_extensions() {
	log_step "VS Code: local extensions"
	local wanted installed ext
	wanted="$(_vscode_list local_extensions)" || {
		log_warn "could not read extension list (chezmoi not initialised?)"
		return 0
	}
	if ! installed="$(_vscode_cli --list-extensions 2>/dev/null)"; then
		log_skip "no VS Code yet (create the '$VSCODE_BOX' box: dev build vscode && dev apply)"
		return 0
	fi
	while IFS= read -r ext; do
		[[ -n "$ext" ]] || continue
		if grep -qix "$ext" <<<"$installed"; then
			log_skip "$ext"
		else
			run _vscode_cli --install-extension "$ext" >/dev/null && log_ok "$ext installed"
		fi
	done <<<"$wanted"
	return 0
}
