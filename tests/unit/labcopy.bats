#!/usr/bin/env bats
# labcopy (lib/lab.py copy): plan, same-host and host-to-host copy, resume,
# stop. Hosts are faked (tests/unit/fixtures/fake-ssh-hosts).
load helper

setup() {
	common_setup
	command -v python3 >/dev/null || skip "python3 not available"
	command -v rsync >/dev/null || skip "rsync not available"
	command -v ssh-keygen >/dev/null || skip "ssh-keygen not available"
	T="$BATS_TEST_TMPDIR"
	mkdir -p "$T/bin" "$T/cfg" "$T/src/sub" "$T/nas"
	cp "$REPO/tests/unit/fixtures/fake-ssh-hosts" "$T/bin/ssh"
	printf '#!/bin/sh\nexit 0\n' >"$T/bin/ssh-add"
	chmod +x "$T/bin/ssh" "$T/bin/ssh-add"
	printf '# vscode-group: Test\nHost alpha\n    HostName alpha.fake\nHost beta\n    HostName beta.fake\n' >"$T/cfg/t.conf"
	printf 'beta ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n' >"$T/known_hosts"
	head -c 200000 /dev/urandom >"$T/src/a.mkv"
	echo hello >"$T/src/sub/b.txt"
	export FAKE_DIR="$T" PATH="$T/bin:$PATH" DEVENV_SSH_CONFIG_D="$T/cfg" DEVENV_SSH_KNOWN_HOSTS="$T/known_hosts"
}

lab() { python3 "$REPO/lib/lab.py" "$@"; }

wait_done() {
	local i
	for i in $(seq 1 50); do
		ls "$T"/home-alpha/.local/state/devenv-labcopy/*/exit >/dev/null 2>&1 &&
			[ "$(find "$T"/home-alpha/.local/state/devenv-labcopy -name exit | wc -l)" -ge "$1" ] && return 0
		sleep 0.2
	done
	return 1
}

@test "without -y and without a terminal only the plan is shown, nothing is created" {
	run lab copy alpha:"$T/src" beta:"$T/nas/x" </dev/null
	[ "$status" -eq 0 ]
	[[ "$output" == *"alpha → beta directly"* ]]
	[[ "$output" == *"nothing started"* ]]
	[ ! -e "$T/nas/x" ]
	[ ! -e "$T/home-alpha/.local/state/devenv-labcopy" ]
}

@test "same host and host-to-host copies end identical; status shows done" {
	run lab copy alpha:"$T/src" alpha:"$T/nas/same" -y
	[ "$status" -eq 0 ]
	run lab copy alpha:"$T/src" beta:"$T/nas/cross" -y
	[ "$status" -eq 0 ]
	wait_done 2
	diff -r "$T/src" "$T/nas/same"
	diff -r "$T/src" "$T/nas/cross"
	run lab copy status
	[ "$(grep -c ' done ' <<<"$output")" -eq 2 ]
}

@test "the same copy again transfers nothing new" {
	lab copy alpha:"$T/src" beta:"$T/nas/cross" -y
	wait_done 1
	lab copy alpha:"$T/src" beta:"$T/nas/cross" -y
	wait_done 2
	run lab copy status
	[[ "$output" == *"nothing new to copy"* ]]
}

@test "refuses a missing source, a target inside the source, unknown hosts, no host key" {
	run lab copy alpha:"$T/nope" beta:"$T/nas/x" -y
	[ "$status" -ne 0 ]
	run lab copy alpha:"$T/src" alpha:"$T/src/inner" -y
	[[ "$output" == *"inside the source"* ]]
	run lab copy gamma:"$T/src" beta:"$T/nas/x" -y
	[[ "$output" == *"not in ~/.ssh/config.d"* ]]
	: >"$T/known_hosts"
	run lab copy alpha:"$T/src" beta:"$T/nas/x" -y
	[ "$status" -eq 1 ]
	[[ "$output" == *"no known host key for beta"* ]]
	[ ! -e "$T/nas/x" ]
}

@test "copies from and to this machine (local:/path or /path)" {
	run lab copy "$T/src" alpha:"$T/nas/up" -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"through this machine"* ]]
	diff -r "$T/src" "$T/nas/up"
	run lab copy alpha:"$T/nas/up" local:"$T/back" -y
	[ "$status" -eq 0 ]
	diff -r "$T/src" "$T/back"
}

@test "guided mode without a terminal explains itself" {
	run lab copy </dev/null
	[ "$status" -eq 2 ]
	[[ "$output" == *"guided mode needs a terminal"* ]]
}

@test "paths with spaces survive the remote shells" {
	mkdir -p "$T/nas/with space"
	run lab copy alpha:"$T/src" beta:"$T/nas/with space/new dir" -y
	[ "$status" -eq 0 ]
	wait_done 1
	diff -r "$T/src" "$T/nas/with space/new dir"
}
