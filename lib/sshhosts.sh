#!/usr/bin/env bash
# dev ssh-host add|edit|remove: guided editing of SSH hosts in
# ~/.ssh/config.d/*.conf (machine data, not in the repo). `sshz add|edit|rm`
# calls this. One file per group; a "# vscode-group: NAME" line in a file
# names its group in VS Code's Servers view (devenv-tools).
#
# A host managed here is a block like
#   Host docker
#       HostName 10.0.10.5
#       HostKeyAlias docker
#       User docker
#       IdentityFile ~/.ssh/id_homelab
#       IdentitiesOnly yes
# Lines in a block that are not managed here are kept on edit. Hosts that
# share a "Host a b c" line lose only their name there on remove/rename.
# HostKeyAlias = the host's name: ssh stores and checks its host key under
# the name, so a new IP (same server) needs no new confirmation, while
# another machine on the old IP still fails the key check.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

SSHHOSTS_DIR="${DEVENV_SSH_CONFIG_D:-$HOME/.ssh/config.d}"
SSHHOSTS_KNOWN_HOSTS="${DEVENV_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"
# Keys written by this tool (lower case); other lines in a block are kept.
SSHHOSTS_MANAGED=(hostname hostkeyalias user port identityfile identitiesonly)

# ---------------------------------------------------------------- reading

sshhost_files() {
	local f
	for f in "$SSHHOSTS_DIR"/*.conf; do
		[[ -f "$f" ]] && printf '%s\n' "$f"
	done
	return 0
}

# _sh_group FILE: the vscode-group name of FILE (empty if none).
_sh_group() {
	sed -n 's/^#[[:space:]]*vscode-group:[[:space:]]*//p' "$1" | head -n1 | sed 's/[[:space:]]*$//'
}

# sshhost_names [FILE]: hosts with their own block ("Host NAME" alone).
sshhost_names() {
	local f
	while IFS= read -r f; do
		awk 'tolower($1) == "host" && (NF == 2 || $3 ~ /^#/) && $2 !~ /[*?!]/ { print $2 }' "$f"
	done < <(if (($#)); then printf '%s\n' "$1"; else sshhost_files; fi)
}

# _sh_all_names: every concrete host name in ~/.ssh/config and config.d.
_sh_all_names() {
	local f
	for f in "$HOME/.ssh/config" "$SSHHOSTS_DIR"/*.conf; do
		[[ -f "$f" ]] || continue
		awk 'tolower($1) == "host" { for (i = 2; i <= NF; i++) { if ($i ~ /^#/) break; if ($i !~ /[*?!]/) print $i } }' "$f"
	done
}

# sshhost_file HOST: the config.d file holding HOST's own block.
sshhost_file() {
	local f
	while IFS= read -r f; do
		sshhost_names "$f" | grep -xF -- "$1" >/dev/null && { printf '%s\n' "$f"; return 0; }
	done < <(sshhost_files)
	return 1
}

# _sh_get FILE HOST KEY: value of KEY (case-insensitive) in HOST's block.
_sh_get() {
	awk -v host="$2" -v key="$(tr '[:upper:]' '[:lower:]' <<<"$3")" '
		tolower($1) == "host" { inblock = ($2 == host && (NF == 2 || $3 ~ /^#/)); next }
		inblock && /^[[:space:]]+[^[:space:]#]/ {
			if (tolower($1) == key) { $1 = ""; sub(/^[[:space:]]+/, ""); print; exit }
			next
		}
		inblock && !/^[[:space:]]/ { inblock = 0 }
	' "$1"
}

# _sh_extra FILE HOST: lines of HOST's block that this tool does not manage.
_sh_extra() {
	local managed
	managed="$(printf '%s ' "${SSHHOSTS_MANAGED[@]}")"
	awk -v host="$2" -v managed=" $managed" '
		tolower($1) == "host" { inblock = ($2 == host && (NF == 2 || $3 ~ /^#/)); next }
		inblock && /^[[:space:]]+[^[:space:]]/ {
			if (index(managed, " " tolower($1) " ") == 0) print
			next
		}
		inblock && !/^[[:space:]]/ { inblock = 0 }
	' "$1"
}

# ---------------------------------------------------------------- writing

# _sh_block HOST HOSTNAME USER PORT KEY [EXTRA]: the text of a block.
_sh_block() {
	local host="$1" hostname="$2" user="$3" port="$4" key="$5" extra="${6:-}"
	printf 'Host %s\n' "$host"
	printf '    HostName %s\n' "$hostname"
	printf '    HostKeyAlias %s\n' "$host"
	[[ -n "$user" ]] && printf '    User %s\n' "$user"
	[[ -n "$port" && "$port" != 22 ]] && printf '    Port %s\n' "$port"
	if [[ -n "$key" ]]; then
		printf '    IdentityFile %s\n' "$key"
		printf '    IdentitiesOnly yes\n'
	fi
	[[ -n "$extra" ]] && printf '%s\n' "$extra"
	return 0
}

# _sh_rewrite FILE HOST [NEWNAME BLOCKFILE]: replace HOST's own block with
# the content of BLOCKFILE (or drop it), and rename/drop HOST on shared
# "Host a b c" lines. A shared line that loses its last name goes with its
# options.
_sh_rewrite() {
	local file="$1" host="$2" newname="${3:-}" blockfile="${4:-/dev/null}" tmp
	tmp="$(mktemp)"
	awk -v host="$host" -v newname="$newname" -v blockfile="$blockfile" '
		function flush_block() {
			while ((getline line < blockfile) > 0) print line
			close(blockfile)
		}
		tolower($1) == "host" {
			skip = 0
			own = ($2 == host && (NF == 2 || $3 ~ /^#/))
			if (own) { skip = 1; if (newname != "") flush_block(); next }
			out = $1; kept = 0
			for (i = 2; i <= NF; i++) {
				if ($i ~ /^#/) { for (; i <= NF; i++) out = out " " $i; break }
				if ($i == host) { if (newname == "") continue; $i = newname }
				out = out " " $i; kept++
			}
			if (kept == 0) { skip = 1; next }
			print out; next
		}
		skip && /^[[:space:]]+[^[:space:]]/ { next }
		{ skip = 0; print }
	' "$file" >"$tmp"
	cat "$tmp" >"$file"
	rm -f "$tmp"
}

# ---------------------------------------------------------------- prompts

# _sh_ask VAR "Question" DEFAULT: prompt with DEFAULT prefilled, unless VAR is
# set already; without a terminal the default is taken.
_sh_ask() {
	local __var="$1" question="$2" default="${3:-}" answer
	[[ -n "${!__var:-}" ]] && return 0
	if [[ ! -t 0 ]]; then
		printf -v "$__var" '%s' "$default"
		return 0
	fi
	read -r -e -p "    $question: " -i "$default" answer
	printf -v "$__var" '%s' "$answer"
}

# _sh_pick "Prompt" ITEM...: print the chosen item (fzf if there, else a
# numbered list). Without a terminal: fails.
_sh_pick() {
	local prompt="$1" choice i
	shift
	(($#)) || return 1
	[[ -t 0 ]] || return 1
	if has fzf; then
		printf '%s\n' "$@" | fzf --height=~15 --reverse --prompt="$prompt> " || return 1
		return 0
	fi
	i=1
	for choice in "$@"; do printf '    %d) %s\n' "$i" "$choice" >&2; ((i++)); done
	read -r -p "    $prompt [1-$#]: " i
	[[ "$i" =~ ^[0-9]+$ ]] && ((i >= 1 && i <= $#)) || return 1
	printf '%s\n' "${!i}"
}

_sh_slug() { tr '[:upper:]' '[:lower:]' <<<"$1" | sed -e 's/[^a-z0-9]\+/-/g' -e 's/^-//' -e 's/-$//'; }

# _sh_choose_file GROUP_OR_FILE: print the config.d file to use, creating it
# for a new group. Argument: a group name or file name (flag), else asks.
_sh_choose_file() {
	local want="$1" f g name="" file i
	local -a items=() files=()
	while IFS= read -r f; do
		g="$(_sh_group "$f")"
		files+=("$f")
		items+=("${g:-(no VS Code group)}  ·  ${f##*/}")
	done < <(sshhost_files)
	if [[ -n "$want" ]]; then
		for f in "${files[@]}"; do
			if [[ "$(_sh_group "$f")" == "$want" || "${f##*/}" == "$want" || "${f##*/}" == "$want.conf" ]]; then
				printf '%s\n' "$f"
				return 0
			fi
		done
		name="$want"
	elif ((${#files[@]} == 1)) && [[ ! -t 0 ]]; then
		printf '%s\n' "${files[0]}"
		return 0
	else
		local pick
		pick="$(_sh_pick "group" "${items[@]}" "+ new group")" || die "no group chosen"
		if [[ "$pick" != "+ new group" ]]; then
			for i in "${!items[@]}"; do
				[[ "${items[$i]}" == "$pick" ]] && { printf '%s\n' "${files[$i]}"; return 0; }
			done
		fi
		_sh_ask name "Name of the new group (shown as folder in VS Code)" ""
	fi
	[[ -n "$name" ]] || die "group name is empty"
	file="$SSHHOSTS_DIR/$(_sh_slug "$name").conf"
	[[ -e "$file" ]] && die "$file exists but has another group name"
	if ! is_dry_run; then
		mkdir -p "$SSHHOSTS_DIR"
		chmod 700 "$SSHHOSTS_DIR"
		printf '# vscode-group: %s\n# SSH hosts of this machine (dev ssh-host / sshz add), not managed by chezmoi.\n' "$name" >"$file"
		chmod 600 "$file"
	fi
	log_ok "new group '$name': ${file/#$HOME/\~}" >&2
	printf '%s\n' "$file"
}

# _sh_default_key FILE: the key most hosts in FILE use, else id_ed25519.
_sh_default_key() {
	local k
	k="$(grep -ih '^[[:space:]]*IdentityFile' "$1" 2>/dev/null | awk '{print $2}' | sort | uniq -c | sort -rn | awk 'NR==1 {print $2}')"
	printf '%s\n' "${k:-~/.ssh/id_ed25519}"
}

_sh_expand() {
	local p="$1"
	# shellcheck disable=SC2088 # matching a literal tilde on purpose
	[[ "$p" == "~/"* ]] && p="$HOME/${p:2}"
	printf '%s\n' "$p"
}

# _sh_ensure_key KEY: offer to create KEY if it does not exist.
_sh_ensure_key() {
	local key path
	key="$1" path="$(_sh_expand "$1")"
	[[ -f "$path" ]] && return 0
	log_warn "key $key does not exist"
	if confirm "create a new ed25519 key $key now?"; then
		run ssh-keygen -t ed25519 -C "$(id -un)@$(hostname)" -f "$path"
	else
		log_info "restore it from your password manager before connecting"
	fi
}

# _sh_after HOST KEY: copy key, test, remote shell, VS Code folder.
_sh_after() {
	local host="$1" key="$2" path
	path="$(_sh_expand "$key")"
	if has ssh && [[ -f "$path.pub" ]] && confirm "copy your key to $host now (ssh-copy-id, asks for the password once)?"; then
		run ssh-copy-id -i "$path.pub" "$host" || log_warn "ssh-copy-id failed"
	fi
	if has ssh && ! is_dry_run; then
		if ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" true 2>/dev/null; then
			log_ok "login to $host with the key works"
			if confirm "copy the VS Code Server to $host (dev vscode-server; then it needs no internet for VS Code)?"; then
				"$DEVENV_ROOT/bin/dev" vscode-server "$host" || true
			fi
			if confirm "set up your shell on $host (dev remote-shell $host)?"; then
				"$DEVENV_ROOT/bin/dev" remote-shell "$host" || true
			fi
		else
			log_warn "no key login to $host yet (first time: ssh $host, then ssh-copy-id -i ${key}.pub $host)"
		fi
	fi
	_sh_changed
}

# _sh_known_alias HOST HOSTNAME PORT [OLDNAME]: make sure known_hosts has
# HOST's key under the name HOST (what HostKeyAlias looks up). Copied from
# the entries for OLDNAME (rename) or the address; nothing to copy = ssh asks
# on the first login as usual. No connection is made.
_sh_known_alias() {
	local host="$1" hostname="$2" port="${3:-22}" old="${4:-}" from lines
	[[ -f "$SSHHOSTS_KNOWN_HOSTS" ]] && has ssh-keygen || return 0
	ssh-keygen -F "$host" -f "$SSHHOSTS_KNOWN_HOSTS" 2>/dev/null | grep -q '^[^#]' && return 0
	for from in ${old:+"$old"} "$hostname"; do
		[[ "$from" == "$hostname" && "$port" != 22 ]] && from="[$hostname]:$port"
		lines="$(ssh-keygen -F "$from" -f "$SSHHOSTS_KNOWN_HOSTS" 2>/dev/null | grep -v '^[#@]' || true)"
		[[ -n "$lines" ]] && break
	done
	[[ -n "$lines" ]] || return 0
	is_dry_run && { log_info "[dry-run] would store the host key of $from as $host"; return 0; }
	awk -v h="$host" '{ $1 = h; print }' <<<"$lines" >>"$SSHHOSTS_KNOWN_HOSTS"
	log_ok "host key of $from now also stored as $host"
}

# The Servers view in VS Code follows config.d by itself.
_sh_changed() {
	log_info "hosts changed: update your backup with sshz export"
}

_sh_check_name() {
	[[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid host name '$1' (letters, digits, . _ -)"
	case "$1" in add | edit | rm | remove | delete | list | backup | restore | export | import | run | keyalias | vscode) die "'$1' is a sshz subcommand; choose another name" ;; esac
}

# ---------------------------------------------------------------- commands

# _sh_scan_pick [NETS]: scan (nettree --devices), let the user pick a
# device; prints "ip<TAB>suggested name".
_sh_scan_pick() {
	local nets="${1:-}" out line ip ms ssh name net label i
	local -a items=() ips=() names=()
	has python3 || die "--scan needs python3"
	[[ -t 0 ]] || die "--scan needs a terminal to pick a device"
	log_step "scanning ${nets:-your networks} (10-20 s) ..."
	out="$(python3 "$DEVENV_ROOT/lib/nettree.py" --devices ${nets:+--scan "$nets"})" || die "scan failed"
	[[ -n "$out" ]] || die "no unknown devices found${nets:+ in $nets}"
	# Tab is IFS whitespace: empty fields would collapse, so read with \037.
	while IFS=$'\037' read -r ip ms ssh name net; do
		[[ -n "$ip" ]] || continue
		if [[ "$ssh" == open ]]; then ssh="ssh ✓"; else ssh="ssh ✗"; fi
		if [[ -n "$ms" ]]; then ms="$ms ms"; else ms="ARP"; fi
		printf -v label '%-15s  %-7s  %-6s  %-28s  %s' "$ip" "$ms" "$ssh" "${name:--}" "$net"
		items+=("$label") ips+=("$ip") names+=("$name")
	done < <(tr '\t' '\037' <<<"$out")
	line="$(_sh_pick "device" "${items[@]}")" || die "no device chosen"
	for i in "${!items[@]}"; do
		if [[ "${items[$i]}" == "$line" ]]; then
			[[ "$line" == *"ssh ✗"* ]] && log_warn "${ips[$i]}: port 22 is closed (SSH off or another port)"
			# pi-hole.fritz.box -> pi-hole
			name="${names[$i]%%.*}"
			name="$(tr '[:upper:]' '[:lower:]' <<<"$name" | tr -c 'a-z0-9._\n-' '-')"
			printf '%s\t%s\n' "${ips[$i]}" "$name"
			return 0
		fi
	done
	die "no device chosen"
}

# shellcheck disable=SC2120 # called with and without arguments
sshhost_add() {
	local host="" hostname="" user="" port="" key="" group="" file block
	local scan=0 scan_nets="" suggested=""
	while (($#)); do
		case "$1" in
		--scan)
			scan=1
			if [[ -n "${2:-}" && "$2" != -* && "$2" == *[0-9]/[0-9]* ]]; then scan_nets="$2"; shift; fi
			shift
			;;
		--hostname) hostname="${2:?}"; shift 2 ;;
		--user) user="${2:?}"; shift 2 ;;
		--port) port="${2:?}"; shift 2 ;;
		--key) key="${2:?}"; shift 2 ;;
		--group) group="${2:?}"; shift 2 ;;
		-*) die "ssh-host add: unknown option '$1'" ;;
		*) [[ -z "$host" ]] || die "ssh-host add: only one host name"; host="$1"; shift ;;
		esac
	done
	if ((scan)) && [[ -z "$hostname" ]]; then
		local picked
		picked="$(_sh_scan_pick "$scan_nets")"
		hostname="${picked%%$'\t'*}" suggested="${picked#*$'\t'}"
	fi
	log_step "new SSH host${hostname:+ ($hostname)}"
	_sh_ask host "Name (what you type: sshz NAME)" "$suggested"
	_sh_check_name "$host"
	_sh_all_names | grep -xF -- "$host" >/dev/null && die "'$host' exists already (sshz edit $host)"
	_sh_ask hostname "IP address or DNS name" ""
	[[ -n "$hostname" && "$hostname" != *[[:space:]]* ]] || die "invalid address '$hostname'"
	_sh_ask user "User on the server" "root"
	_sh_ask port "SSH port" "22"
	[[ "$port" =~ ^[0-9]+$ ]] || die "invalid port '$port'"
	file="$(_sh_choose_file "$group")"
	_sh_ask key "Key" "$(_sh_default_key "$file")"
	_sh_ensure_key "$key"

	block="$(_sh_block "$host" "$hostname" "$user" "$port" "$key")"
	if is_dry_run; then
		log_info "[dry-run] would append to ${file/#$HOME/\~}:"
		printf '      %s\n' "${block//$'\n'/$'\n      '}" >&2
		return 0
	fi
	printf '\n%s\n' "$block" >>"$file"
	log_ok "$host added to ${file/#$HOME/\~}"
	_sh_known_alias "$host" "$hostname" "$port"
	_sh_after "$host" "$key"
}

sshhost_edit() {
	local host="" hostname="" user="" port="" key="" newname="" file extra block tmp
	while (($#)); do
		case "$1" in
		--hostname) hostname="${2:?}"; shift 2 ;;
		--user) user="${2:?}"; shift 2 ;;
		--port) port="${2:?}"; shift 2 ;;
		--key) key="${2:?}"; shift 2 ;;
		--rename) newname="${2:?}"; shift 2 ;;
		-*) die "ssh-host edit: unknown option '$1'" ;;
		*) [[ -z "$host" ]] || die "ssh-host edit: only one host name"; host="$1"; shift ;;
		esac
	done
	if [[ -z "$host" ]]; then
		local -a names
		mapfile -t names < <(sshhost_names)
		host="$(_sh_pick "edit" "${names[@]}")" || die "no host chosen"
	fi
	file="$(sshhost_file "$host")" || die "'$host' has no own block in ${SSHHOSTS_DIR/#$HOME/\~}/*.conf"
	log_step "edit $host (${file/#$HOME/\~})"
	_sh_ask newname "Name" "$host"
	if [[ "$newname" != "$host" ]]; then
		_sh_check_name "$newname"
		_sh_all_names | grep -xF -- "$newname" >/dev/null && die "'$newname' exists already"
	fi
	_sh_ask hostname "IP address or DNS name" "$(_sh_get "$file" "$host" HostName)"
	_sh_ask user "User on the server" "$(_sh_get "$file" "$host" User)"
	_sh_ask port "SSH port" "$(_sh_get "$file" "$host" Port || true)"
	[[ -z "$port" || "$port" =~ ^[0-9]+$ ]] || die "invalid port '$port'"
	local current_key
	current_key="$(_sh_get "$file" "$host" IdentityFile)"
	_sh_ask key "Key" "${current_key:-$(_sh_default_key "$file")}"
	_sh_ensure_key "$key"
	extra="$(_sh_extra "$file" "$host")"

	block="$(_sh_block "$newname" "$hostname" "$user" "${port:-22}" "$key" "$extra")"
	if is_dry_run; then
		log_info "[dry-run] would write:"
		printf '      %s\n' "${block//$'\n'/$'\n      '}" >&2
		return 0
	fi
	tmp="$(mktemp)"
	printf '%s\n' "$block" >"$tmp"
	_sh_rewrite "$file" "$host" "$newname" "$tmp"
	rm -f "$tmp"
	log_ok "$newname saved"
	[[ "$newname" != "$host" ]] && log_info "renamed: open VS Code windows on '$host' use the old name"
	_sh_known_alias "$newname" "$hostname" "${port:-22}" "$host"
	_sh_after "$newname" "$key"
}

sshhost_remove() {
	local host="${1:-}" file hostname
	if [[ -z "$host" ]]; then
		local -a names
		mapfile -t names < <(sshhost_names)
		host="$(_sh_pick "remove" "${names[@]}")" || die "no host chosen"
	fi
	file="$(sshhost_file "$host")" || die "'$host' has no own block in ${SSHHOSTS_DIR/#$HOME/\~}/*.conf"
	hostname="$(_sh_get "$file" "$host" HostName)"
	log_step "remove $host ($(_sh_get "$file" "$host" User)@$hostname, ${file/#$HOME/\~})"
	confirm "remove $host from your SSH config?" || return 0
	if has ssh && ! is_dry_run && ssh -n -o BatchMode=yes -o ConnectTimeout=5 "$host" \
		'ls -d "$HOME"/.local/share/devenv-shell-* >/dev/null 2>&1' 2>/dev/null; then
		if confirm "remove your shell on $host too (dev remote-shell --remove)?"; then
			DEVENV_YES=1 "$DEVENV_ROOT/bin/dev" remote-shell --remove "$host" || true
		fi
	fi
	is_dry_run && return 0
	_sh_rewrite "$file" "$host"
	log_ok "$host removed"
	# The host key belongs to the address; keep it while another host uses it.
	if [[ -n "$hostname" ]] && grep -qiE "^[[:space:]]+HostName[[:space:]]+${hostname//./\\.}[[:space:]]*$" "$SSHHOSTS_DIR"/*.conf 2>/dev/null; then
		log_skip "host key of $hostname kept: another host uses the same address"
	elif [[ -n "$hostname" && -f "$SSHHOSTS_KNOWN_HOSTS" ]] && has ssh-keygen &&
		confirm "forget its host key too (known_hosts; a copy stays in known_hosts.old)?"; then
		ssh-keygen -f "$SSHHOSTS_KNOWN_HOSTS" -R "$hostname" >/dev/null 2>&1 || true
		ssh-keygen -f "$SSHHOSTS_KNOWN_HOSTS" -R "$host" >/dev/null 2>&1 || true
		log_ok "host key of $hostname ($host) removed"
	fi
	_sh_changed
}

# sshhost_keyalias: give every host with its own block a HostKeyAlias line
# (hosts added before it existed) and store its known host key under the
# name. Both files are backed up first. Safe to run again.
sshhost_keyalias() {
	local host file n=0 stamp tmp
	stamp="$(date +%Y%m%d-%H%M%S)"
	log_step "HostKeyAlias for hosts in ${SSHHOSTS_DIR/#$HOME/\~}"
	while IFS= read -r host; do
		file="$(sshhost_file "$host")" || continue
		if [[ -z "$(_sh_get "$file" "$host" HostKeyAlias)" ]]; then
			if is_dry_run; then
				log_info "[dry-run] would add HostKeyAlias $host"
			else
				if [[ ! -f "$DEVENV_STATE_DIR/backups/$(basename "$file").$stamp" ]]; then
					mkdir -p "$DEVENV_STATE_DIR/backups"
					cp -p "$file" "$DEVENV_STATE_DIR/backups/$(basename "$file").$stamp"
					[[ -f "$SSHHOSTS_KNOWN_HOSTS" && ! -f "$DEVENV_STATE_DIR/backups/known_hosts.$stamp" ]] &&
						cp -p "$SSHHOSTS_KNOWN_HOSTS" "$DEVENV_STATE_DIR/backups/known_hosts.$stamp"
				fi
				tmp="$(mktemp)"
				awk -v host="$host" '
					{ print }
					tolower($1) == "host" && $2 == host && (NF == 2 || $3 ~ /^#/) {
						print "    HostKeyAlias " host
					}
				' "$file" >"$tmp"
				cat "$tmp" >"$file"
				rm -f "$tmp"
				log_ok "$host: HostKeyAlias added"
			fi
			n=$((n + 1))
		fi
		_sh_known_alias "$host" "$(_sh_get "$file" "$host" HostName)" "$(_sh_get "$file" "$host" Port || true)"
	done < <(sshhost_names)
	((n)) || log_skip "all hosts have it already"
	((n)) && ! is_dry_run && log_info "backups: ${DEVENV_STATE_DIR/#$HOME/\~}/backups/*.$stamp"
	return 0
}

# sshhost_cmd add|edit|remove [args]
sshhost_cmd() {
	local sub="${1:-}"
	(($#)) && shift
	case "$sub" in
	add) sshhost_add "$@" ;;
	edit) sshhost_edit "$@" ;;
	remove | rm | delete) sshhost_remove "$@" ;;
	list | ls) sshhost_names ;;
	keyalias) sshhost_keyalias ;;
	*) die "ssh-host: add [NAME] [--scan [NET]] [--hostname H --user U --port P --key K --group G] | edit [NAME] | remove [NAME] | list | keyalias" ;;
	esac
}
