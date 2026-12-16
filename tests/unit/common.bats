#!/usr/bin/env bats
# lib/common.sh helpers.
load helper

setup() { common_setup; }

@test "os_release_get strips quotes" {
	os_release 'ID="fedora"' "VERSION_ID='44'" 'NAME=Fedora Linux'
	[ "$(lib common.sh os_release_get ID)" = fedora ]
	[ "$(lib common.sh os_release_get VERSION_ID)" = 44 ]
	[ "$(lib common.sh os_release_get NAME)" = "Fedora Linux" ]
	run lib common.sh os_release_get MISSING
	[ "$status" -eq 1 ]
}

@test "platform_key: Fedora derivatives share the fedora key" {
	os_release ID=bazzite ID_LIKE=fedora VERSION_ID=44
	[ "$(lib common.sh platform_key)" = fedora-44 ]
	os_release ID=ubuntu ID_LIKE=debian VERSION_ID=24.04
	[ "$(lib common.sh platform_key)" = ubuntu-24.04 ]
	os_release ID=arch
	[ "$(lib common.sh platform_key)" = arch-rolling ]
}

@test "detect_adapter picks the package manager family" {
	export DEVENV_OSTREE_BOOTED="$BATS_TEST_TMPDIR/none"
	os_release ID=fedora; [ "$(lib common.sh detect_adapter)" = dnf ]
	os_release ID=ubuntu ID_LIKE=debian; [ "$(lib common.sh detect_adapter)" = apt ]
	os_release ID=endeavouros ID_LIKE=arch; [ "$(lib common.sh detect_adapter)" = pacman ]
	os_release ID=gentoo; [ "$(lib common.sh detect_adapter)" = unknown ]
	touch "$BATS_TEST_TMPDIR/ostree"
	export DEVENV_OSTREE_BOOTED="$BATS_TEST_TMPDIR/ostree"
	os_release ID=bazzite ID_LIKE=fedora; [ "$(lib common.sh detect_adapter)" = atomic ]
	export DEVENV_ADAPTER=apt; [ "$(lib common.sh detect_adapter)" = apt ]
}

@test "run executes, or only prints in dry-run" {
	run lib common.sh run touch "$BATS_TEST_TMPDIR/made"
	[ -e "$BATS_TEST_TMPDIR/made" ]
	export DEVENV_DRY_RUN=1
	run lib common.sh run touch "$BATS_TEST_TMPDIR/not-made"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[dry-run] touch"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/not-made" ]
}

@test "confirm: --yes says yes, non-interactive says no" {
	export DEVENV_YES=1
	run lib common.sh confirm "do it?"
	[ "$status" -eq 0 ]
	export DEVENV_YES=0
	run lib common.sh confirm "do it?" </dev/null
	[ "$status" -eq 1 ]
	[[ "$output" == *"non-interactive"* ]]
}

@test "backup_path copies into the state dir and leaves the original" {
	echo hi >"$HOME/.zshrc"
	export DEVENV_BACKUP_STAMP=stamp
	lib common.sh backup_path "$HOME/.zshrc"
	[ "$(cat "$HOME/.local/state/devenv/backups/stamp/.zshrc")" = hi ]
	[ -f "$HOME/.zshrc" ]
	run lib common.sh backup_path "$HOME/does-not-exist"
	[ "$status" -eq 0 ]
}
