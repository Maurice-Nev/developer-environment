#!/usr/bin/env bats
# dev vscode-server: copies server + CLI to a host over ssh (fake ssh here).
load helper

setup() {
	common_setup
	export DEVENV_STATE_DIR="$HOME/.local/state/devenv" DEVENV_VSCODE_BOX=nobox
	commit=0123456789abcdef0123456789abcdef01234567
	dist="$BATS_TEST_TMPDIR/dist"
	mkdir -p "$dist" "$BATS_TEST_TMPDIR/src/vscode-server-linux-x64" "$BATS_TEST_TMPDIR/cli" "$BATS_TEST_TMPDIR/bin"
	echo '{"commit": "x"}' >"$BATS_TEST_TMPDIR/src/vscode-server-linux-x64/product.json"
	tar -czf "$dist/server-linux-x64.tar.gz" -C "$BATS_TEST_TMPDIR/src" vscode-server-linux-x64
	printf '#!/bin/sh\necho fake cli\n' >"$BATS_TEST_TMPDIR/cli/code"
	tar -czf "$dist/cli-linux-x64.tar.gz" -C "$BATS_TEST_TMPDIR/cli" code
	echo "$commit" >"$dist/commit"
	export DEVENV_VSCODE_SERVER_DIST="$dist" FAKE_DIR="$BATS_TEST_TMPDIR"
	# fake ssh: runs the remote script locally, HOME = FAKE_DIR/home-HOST;
	# host "arm" reports aarch64, host "down" is unreachable
	cat >"$BATS_TEST_TMPDIR/bin/ssh" <<-'SSH'
		#!/bin/bash
		nostdin=0; for a; do [[ $a == -n ]] && nostdin=1; done
		script="${!#}"; host="${@: -2:1}"
		[[ $host == down ]] && exit 255
		mkdir -p "$FAKE_DIR/home-$host"
		[[ $host == arm ]] && script="${script/uname -m/echo aarch64}"
		# the test container is Alpine itself; the fake hosts are glibc
		script="${script/ls \/lib\/ld-musl-\*/false}"
		if ((nostdin)); then HOME="$FAKE_DIR/home-$host" bash -c "$script" </dev/null
		else HOME="$FAKE_DIR/home-$host" bash -c "$script"; fi
	SSH
	chmod +x "$BATS_TEST_TMPDIR/bin/ssh"
	export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

@test "installs server and CLI where VS Code looks for them" {
	run "$REPO/bin/dev" vscode-server alpha
	[ "$status" -eq 0 ]
	local d="$BATS_TEST_TMPDIR/home-alpha/.vscode-server"
	[ -f "$d/cli/servers/Stable-$commit/server/product.json" ]
	[ -x "$d/code-$commit" ]
	[ "$("$d/code-$commit")" = "fake cli" ]
	# no leftovers of the temporary folders
	[ -z "$(find "$d" -name '.*devenv')" ]
}

@test "a host that has it is left alone; --check changes nothing" {
	run "$REPO/bin/dev" vscode-server --check beta
	[ "$status" -eq 0 ]
	[[ "$output" == *"would install"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/home-beta/.vscode-server/code-$commit" ]
	"$REPO/bin/dev" vscode-server beta
	run "$REPO/bin/dev" vscode-server beta
	[ "$status" -eq 0 ]
	[[ "$output" == *"is there"* ]]
}

@test "unreachable host or missing architecture: warning, exit 1, others still done" {
	run "$REPO/bin/dev" vscode-server down arm gamma
	[ "$status" -eq 1 ]
	[[ "$output" == *"down: no SSH login"* ]]
	[[ "$output" == *"arm: arm64 is not in the vscode image"* ]]
	[ -x "$BATS_TEST_TMPDIR/home-gamma/.vscode-server/code-$commit" ]
}
