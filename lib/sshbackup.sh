#!/usr/bin/env bash
# dev ssh-backup / dev ssh-restore: SSH keys, host list and known_hosts in one
# passphrase-encrypted file (gpg, AES256), for moving to a new machine.
#
# In the backup: ~/.ssh/config.d/, ~/.ssh/id_* (private and public keys),
# ~/.ssh/known_hosts. Not: ~/.ssh/config (comes from chezmoi).
# The passphrase is asked interactively; DEVENV_BACKUP_PASSPHRASE is only
# meant for tests.

SSHBK_DIR="${DEVENV_SSH_DIR:-$HOME/.ssh}"
SSHBK_STAMP="$DEVENV_STATE_DIR/ssh-backup.txt"

# sshbackup_files: names (relative to ~/.ssh) that go into the backup.
sshbackup_files() {
	local f
	[[ -d "$SSHBK_DIR/config.d" ]] && printf '%s\n' config.d
	for f in "$SSHBK_DIR"/id_*; do
		[[ -f "$f" ]] && printf '%s\n' "${f##*/}"
	done
	[[ -f "$SSHBK_DIR/known_hosts" ]] && printf '%s\n' known_hosts
	return 0
}

# _sshbk_pass [new]: read the passphrase into _SSHBK_PASS (from the terminal,
# twice for a new one; or DEVENV_BACKUP_PASSPHRASE in tests). gpg itself
# asks only once in loopback mode, so a typo would make the backup useless.
_sshbk_pass() {
	if [[ -n "${DEVENV_BACKUP_PASSPHRASE:-}" ]]; then
		_SSHBK_PASS="$DEVENV_BACKUP_PASSPHRASE"
		return 0
	fi
	[[ -r /dev/tty ]] || die "needs a terminal for the passphrase"
	local again
	IFS= read -rs -p "    passphrase: " _SSHBK_PASS </dev/tty
	printf '\n' >&2
	[[ "${1:-}" == new ]] || return 0
	((${#_SSHBK_PASS} >= 8)) || die "use at least 8 characters"
	IFS= read -rs -p "    again: " again </dev/tty
	printf '\n' >&2
	[[ "$again" == "$_SSHBK_PASS" ]] || die "the passphrases differ"
}

# _sshbk_gpg ARGS...: gpg with _SSHBK_PASS on fd 3 (never on the command line).
_sshbk_gpg() {
	gpg --batch --yes --quiet --no-symkey-cache --pinentry-mode loopback --passphrase-fd 3 "$@" 3<<<"$_SSHBK_PASS"
}

# sshbackup_changed: files changed since the last backup (empty: none or never).
sshbackup_changed() {
	[[ -f "$SSHBK_STAMP" ]] || return 0
	local f
	while IFS= read -r f; do
		find "$SSHBK_DIR/$f" -newer "$SSHBK_STAMP" -print 2>/dev/null
	done < <(sshbackup_files)
}

sshbackup_cmd() {
	local out="" force=0 dir
	while (($#)); do
		case "$1" in
		-o | --output) out="${2:?}"; shift 2 ;;
		--force) force=1; shift ;;
		-h | --help)
			printf 'usage: dev ssh-backup [PATH] [--force]   (also: sshz export|backup [PATH])\n'
			printf '  encrypts ~/.ssh/config.d, ~/.ssh/id_* and known_hosts with a passphrase\n'
			printf '  PATH: a file, or a folder (e.g. a USB stick) for ssh-backup-DATE.tar.gpg;\n'
			printf '  default: the current folder. Never inside a git repo without --force\n'
			return 0
			;;
		-*) die "ssh-backup: unknown option $1" ;;
		*) out="$1"; shift ;;
		esac
	done
	has gpg || die "ssh-backup needs gpg"
	local -a files
	mapfile -t files < <(sshbackup_files)
	((${#files[@]})) || die "nothing to back up in $SSHBK_DIR"
	[[ -n "$out" ]] || out="$PWD"
	[[ "$out" == /* ]] || out="$PWD/$out"
	[[ -d "$out" ]] && out="${out%/}/ssh-backup-$(date +%Y-%m-%d).tar.gpg"
	dir="$(dirname "$out")"
	[[ -d "$dir" ]] || die "$dir does not exist"
	if ((!force)) && git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
		die "$dir is inside a git repo: keys do not belong there (cd elsewhere, -o FILE, or --force)"
	fi
	if [[ -e "$out" ]]; then
		confirm "$out exists, overwrite?" || die "aborted"
	fi

	log_step "SSH backup"
	local f
	for f in "${files[@]}"; do
		if [[ -d "$SSHBK_DIR/$f" ]]; then
			log_info "$f/ ($(find "$SSHBK_DIR/$f" -type f | wc -l) files)"
		else
			log_info "$f"
		fi
	done
	is_dry_run && { log_info "dry run: would write $out"; return 0; }
	[[ -n "${DEVENV_BACKUP_PASSPHRASE:-}" ]] || log_info "choose a passphrase and keep it in Passbolt"
	_sshbk_pass new
	local tmp="$out.tmp.$$"
	(
		umask 077
		tar -C "$SSHBK_DIR" -cf - "${files[@]}" | _sshbk_gpg --symmetric --cipher-algo AES256 -o "$tmp"
	) || { rm -f "$tmp"; die "encryption failed"; }
	mv -f "$tmp" "$out"
	chmod 600 "$out"
	mkdir -p "$(dirname "$SSHBK_STAMP")"
	printf '%s %s\n' "$(date -Iseconds)" "$out" >"$SSHBK_STAMP"
	log_ok "wrote $out"
	log_info "keep it outside your homelab (USB stick, cloud), the passphrase in Passbolt"
	log_info "on a new machine: sshz import $out"
}

sshrestore_cmd() {
	local file="${1:-}"
	case "$file" in
	"" | -h | --help)
		printf 'usage: dev ssh-restore FILE   (also: sshz import|restore FILE)\n  restores ~/.ssh/config.d, keys and known_hosts from dev ssh-backup\n'
		[[ -n "$file" ]] && return 0
		return 2
		;;
	esac
	[[ -f "$file" ]] || die "$file not found"
	has gpg || die "ssh-restore needs gpg"
	local tmp
	tmp="$(mktemp -d)"
	# shellcheck disable=SC2064 # expand now
	trap "rm -rf '$tmp'" EXIT
	chmod 700 "$tmp"
	log_step "SSH restore from $(basename "$file")"
	_sshbk_pass
	_sshbk_gpg --decrypt "$file" 2>/dev/null | tar -C "$tmp" -xf - 2>/dev/null || die "decryption failed (wrong passphrase?)"

	local -a changes=()
	local f rel
	while IFS= read -r f; do
		rel="${f#"$tmp"/}"
		if [[ ! -e "$SSHBK_DIR/$rel" ]]; then
			changes+=("new      $rel")
		elif ! cmp -s "$f" "$SSHBK_DIR/$rel"; then
			if [[ "$rel" == known_hosts ]]; then
				changes+=("merge    $rel")
			else
				changes+=("replace  $rel (old copy kept)")
			fi
		fi
	done < <(find "$tmp" -type f | sort)
	if ((!${#changes[@]})); then
		log_ok "everything in the backup is already here"
		return 0
	fi
	for f in "${changes[@]}"; do log_info "$f"; done
	confirm "restore these into $SSHBK_DIR?" || die "aborted"
	is_dry_run && return 0

	mkdir -p "$SSHBK_DIR"
	chmod 700 "$SSHBK_DIR"
	while IFS= read -r f; do
		rel="${f#"$tmp"/}"
		[[ -e "$SSHBK_DIR/$rel" ]] && cmp -s "$f" "$SSHBK_DIR/$rel" && continue
		if [[ "$rel" == known_hosts && -f "$SSHBK_DIR/known_hosts" ]]; then
			backup_path "$SSHBK_DIR/known_hosts" >/dev/null
			# keep existing order, append what is new
			awk 'NR == FNR { seen[$0] = 1; next } !seen[$0]++' "$SSHBK_DIR/known_hosts" "$f" >"$tmp/.kh"
			cat "$SSHBK_DIR/known_hosts" "$tmp/.kh" >"$tmp/.kh2"
			mv -f "$tmp/.kh2" "$SSHBK_DIR/known_hosts"
			continue
		fi
		[[ -e "$SSHBK_DIR/$rel" ]] && backup_path "$SSHBK_DIR/$rel" >/dev/null
		mkdir -p "$(dirname "$SSHBK_DIR/$rel")"
		cp -f "$f" "$SSHBK_DIR/$rel"
	done < <(find "$tmp" -type f | sort)

	# permissions ssh insists on
	[[ -d "$SSHBK_DIR/config.d" ]] && chmod 700 "$SSHBK_DIR/config.d" && find "$SSHBK_DIR/config.d" -type f -exec chmod 600 {} +
	for f in "$SSHBK_DIR"/id_*; do
		[[ -f "$f" ]] || continue
		if [[ "$f" == *.pub ]]; then chmod 644 "$f"; else chmod 600 "$f"; fi
	done
	[[ -f "$SSHBK_DIR/known_hosts" ]] && chmod 644 "$SSHBK_DIR/known_hosts"
	log_ok "restored (replaced files are in $DEVENV_STATE_DIR/backups/)"

	if has python3 && [[ -z "${DEVENV_SSH_DIR:-}" ]]; then
		# shellcheck source=vscode.sh
		source "$DEVENV_ROOT/lib/vscode.sh"
		vscode_ssh_projects || true
	fi
	log_info "check: sshz list, nettree"
}
