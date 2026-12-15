#!/usr/bin/env bash
# Dotfiles stage: chezmoi with this repository as source, plus login shell.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

CHEZMOI_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/chezmoi/chezmoi.toml"

_chezmoi() { "${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" "$@"; }

# Answers for `chezmoi init` can be given via environment for unattended runs.
_chezmoi_prompt_args() {
	local -a args=()
	[[ -n "${DEVENV_GIT_NAME:-}" ]] && args+=(--promptString "Git name=$DEVENV_GIT_NAME")
	[[ -n "${DEVENV_EMAIL_PRIVATE:-}" ]] && args+=(--promptString "Git email for private repos=$DEVENV_EMAIL_PRIVATE")
	[[ -n "${DEVENV_EMAIL_WORK:-}" ]] && args+=(--promptString "Git email for work repos (empty to reuse the private one)=$DEVENV_EMAIL_WORK")
	if [[ ! -t 0 || "$DEVENV_YES" == 1 ]]; then
		args+=(--promptDefaults)
	fi
	printf '%s\0' "${args[@]}"
}

dotfiles_init() {
	if [[ -f "$CHEZMOI_CONFIG" ]] && grep -qF "sourceDir = \"$DEVENV_ROOT\"" "$CHEZMOI_CONFIG"; then
		log_skip "chezmoi already initialised with $DEVENV_ROOT"
		return 0
	fi
	if [[ -f "$CHEZMOI_CONFIG" ]]; then
		local backup
		backup="$(backup_path "$CHEZMOI_CONFIG")"
		log_warn "existing chezmoi config points elsewhere; backup: $backup"
		confirm "re-initialise chezmoi with $DEVENV_ROOT as source?" || return 1
	fi
	local -a prompt_args=()
	mapfile -d '' -t prompt_args < <(_chezmoi_prompt_args)
	run _chezmoi init --source "$DEVENV_ROOT" "${prompt_args[@]}"
	is_dry_run || log_ok "chezmoi initialised (answers in $CHEZMOI_CONFIG)"
}

# dotfiles_apply: back up every file chezmoi would change, then apply.
dotfiles_apply() {
	if is_dry_run && [[ ! -f "$CHEZMOI_CONFIG" ]]; then
		run _chezmoi apply
		return 0
	fi
	local status line target changed=()
	status="$(_chezmoi status --exclude=externals 2>/dev/null || true)"
	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		target="$HOME/${line:3}"
		# Second column: what apply would do to the target; back up existing ones.
		if [[ -e "$target" && ! -d "$target" ]]; then
			changed+=("$target")
		fi
	done <<<"$status"

	# Externals (pinned zsh plugins) count as changes only when missing.
	if ((${#changed[@]} == 0)) && [[ -z "$status" ]] && _chezmoi verify --include=externals >/dev/null 2>&1; then
		log_skip "dotfiles up to date"
	else
		if ((${#changed[@]})); then
			log_info "existing files that will be replaced (a backup is made first):"
			printf '      %s\n' "${changed[@]#"$HOME"/}" >&2
		fi
		confirm "apply dotfiles from $DEVENV_ROOT/home?" || {
			log_warn "dotfiles not applied"
			return 1
		}
		local f dest
		for f in "${changed[@]}"; do
			dest="$(backup_path "$f")"
			[[ -n "$dest" ]] && log_info "backup: ${f#"$HOME"/} -> $dest"
		done
		run _chezmoi apply --force
		is_dry_run || log_ok "dotfiles applied"
	fi
}

# Run zsh once so p10k fetches gitstatusd and caches are built now, not later.
dotfiles_warmup() {
	is_dry_run && return 0
	if TERM="${TERM:-xterm-256color}" zsh -ic 'exit' </dev/null >/dev/null 2>&1; then
		log_ok "zsh starts cleanly"
	else
		log_warn "interactive zsh reported errors; run 'zsh -i' to see them"
	fi
}

dotfiles_login_shell() {
	local current zsh_path="" candidate
	# Prefer the canonical path listed in /etc/shells.
	for candidate in /usr/bin/zsh /bin/zsh "$(command -v zsh || true)"; do
		if [[ -x "$candidate" ]] && grep -qx "$candidate" /etc/shells 2>/dev/null; then
			zsh_path="$candidate"
			break
		fi
	done
	[[ -n "$zsh_path" ]] || zsh_path="$(command -v zsh || true)"
	[[ -n "$zsh_path" ]] || {
		log_warn "zsh not installed; cannot set login shell"
		return 0
	}
	current="$(getent passwd "$(id -un)" | cut -d: -f7)"
	if [[ "$(basename "$current")" == zsh ]]; then
		log_skip "login shell is already zsh"
		return 0
	fi
	if ! confirm "change login shell from $current to $zsh_path?"; then
		return 0
	fi
	# usermod via sudo needs no extra password prompt and exists on atomic
	# images without chsh; chsh is the fallback (e.g. for non-local users).
	if has usermod && grep -q "^$(id -un):" /etc/passwd; then
		as_root usermod --shell "$zsh_path" "$(id -un)" && return 0
	fi
	if has chsh; then
		run chsh -s "$zsh_path" && return 0
	fi
	log_warn "could not change the login shell; set your terminal profile to run '$zsh_path'"
}

dotfiles_stage() {
	log_step "Dotfiles: chezmoi (source $DEVENV_ROOT/home)"
	has_userland_chezmoi || die "chezmoi missing; run the userland stage first"
	dotfiles_init || return 1
	dotfiles_apply || return 1
	dotfiles_warmup
}

shell_stage() {
	log_step "Shell: zsh as login shell"
	dotfiles_login_shell
}

has_userland_chezmoi() { [[ -x "${USERLAND_BIN:-$HOME/.local/bin}/chezmoi" ]] || is_dry_run; }
