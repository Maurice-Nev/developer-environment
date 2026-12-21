#!/usr/bin/env bats
# dev ssh-backup / ssh-restore: encrypted round trip, merge, permissions.
load helper

setup() {
	common_setup
	command -v gpg >/dev/null || skip "gpg not available"
	export GNUPGHOME="$BATS_TEST_TMPDIR/gnupg" DEVENV_BACKUP_PASSPHRASE="test pass"
	mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
	mkdir -p "$HOME/.ssh/config.d" "$BATS_TEST_TMPDIR/out"
	printf 'Host alpha\n    HostName 10.0.0.1\n' >"$HOME/.ssh/config.d/lab.conf"
	printf 'PRIVATE\n' >"$HOME/.ssh/id_lab"
	printf 'PUBLIC\n' >"$HOME/.ssh/id_lab.pub"
	printf '10.0.0.1 ssh-ed25519 AAAA1\n' >"$HOME/.ssh/known_hosts"
	printf 'Host *\n' >"$HOME/.ssh/config"
}

@test "backup writes an encrypted file with keys, hosts and known_hosts" {
	run "$REPO/bin/dev" ssh-backup -o "$BATS_TEST_TMPDIR/out/b.tar.gpg"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/out/b.tar.gpg" ]
	! grep -q PRIVATE "$BATS_TEST_TMPDIR/out/b.tar.gpg"
	[ "$(stat -c %a "$BATS_TEST_TMPDIR/out/b.tar.gpg")" = 600 ]
	run sh -c 'gpg --batch --quiet --pinentry-mode loopback --passphrase "test pass" -d "$1" | tar -tf -' _ "$BATS_TEST_TMPDIR/out/b.tar.gpg"
	[[ "$output" == *"config.d/lab.conf"* && "$output" == *"id_lab.pub"* && "$output" == *"known_hosts"* ]]
	[[ "$output" != *"config"$'\n'* ]]
}

@test "backup refuses to write into a git repo" {
	command -v git >/dev/null || skip "git not available"
	git init -q "$BATS_TEST_TMPDIR/repo"
	run "$REPO/bin/dev" ssh-backup -o "$BATS_TEST_TMPDIR/repo/b.tar.gpg"
	[ "$status" -ne 0 ]
	[[ "$output" == *"git repo"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/repo/b.tar.gpg" ]
}

@test "restore brings everything back, merges known_hosts, fixes permissions" {
	"$REPO/bin/dev" ssh-backup -o "$BATS_TEST_TMPDIR/out/b.tar.gpg" 2>/dev/null
	rm -rf "$HOME/.ssh/config.d" "$HOME/.ssh/id_lab" "$HOME/.ssh/id_lab.pub"
	printf '10.0.0.9 ssh-ed25519 NEW\n' >"$HOME/.ssh/known_hosts"
	DEVENV_YES=1 DEVENV_SSH_DIR="$HOME/.ssh" run "$REPO/bin/dev" ssh-restore "$BATS_TEST_TMPDIR/out/b.tar.gpg"
	[ "$status" -eq 0 ]
	[ "$(cat "$HOME/.ssh/id_lab")" = PRIVATE ]
	[ "$(stat -c %a "$HOME/.ssh/id_lab")" = 600 ]
	[ "$(stat -c %a "$HOME/.ssh/config.d/lab.conf")" = 600 ]
	grep -q "HostName 10.0.0.1" "$HOME/.ssh/config.d/lab.conf"
	grep -q NEW "$HOME/.ssh/known_hosts"
	grep -q AAAA1 "$HOME/.ssh/known_hosts"
	[ "$(wc -l <"$HOME/.ssh/known_hosts")" -eq 2 ]
}

@test "restore with the wrong passphrase changes nothing" {
	"$REPO/bin/dev" ssh-backup -o "$BATS_TEST_TMPDIR/out/b.tar.gpg" 2>/dev/null
	rm -f "$HOME/.ssh/id_lab"
	DEVENV_BACKUP_PASSPHRASE=wrong DEVENV_YES=1 DEVENV_SSH_DIR="$HOME/.ssh" run "$REPO/bin/dev" ssh-restore "$BATS_TEST_TMPDIR/out/b.tar.gpg"
	[ "$status" -ne 0 ]
	[ ! -e "$HOME/.ssh/id_lab" ]
}

@test "doctor: changes after the backup are reported" {
	"$REPO/bin/dev" ssh-backup -o "$BATS_TEST_TMPDIR/out/b.tar.gpg" 2>/dev/null
	sleep 1
	printf 'Host beta\n' >>"$HOME/.ssh/config.d/lab.conf"
	run bash -c 'source "$1/lib/common.sh"; source "$1/lib/doctor.sh"; doctor_ssh' _ "$REPO"
	[[ "$output" == *"changed since the SSH backup"*"config.d"* ]]
}

@test "backup to a folder names the file by date" {
	run "$REPO/bin/dev" ssh-backup "$BATS_TEST_TMPDIR/out"
	[ "$status" -eq 0 ]
	ls "$BATS_TEST_TMPDIR/out"/ssh-backup-*.tar.gpg
}
