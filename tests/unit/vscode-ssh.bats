#!/usr/bin/env bats
# vscode stage: removing the old SSH favorites from Project Manager; own extensions.
load helper

setup() {
	common_setup
}

@test "projects sync: adds hosts, keeps own entries, removes vanished hosts" {
	command -v python3 >/dev/null || skip "python3 not available"
	local py="$REPO/lib/vscode-ssh-projects.py" pj="$BATS_TEST_TMPDIR/projects.json" st="$BATS_TEST_TMPDIR/state.txt"
	printf '[{"name": "mine", "rootPath": "/home/x/src/mine", "tags": []}]\n' >"$pj"
	printf 'Lab\ta\t/root\nLab\tb\t/home/bob\n' | python3 "$py" "$pj" "$st"
	grep -q '"rootPath": "/home/x/src/mine"' "$pj"
	grep -q '"rootPath": "vscode-remote://ssh-remote+a/root"' "$pj"
	grep -q '"rootPath": "vscode-remote://ssh-remote+b/home/bob"' "$pj"
	printf 'Lab\ta\t/root\n' | python3 "$py" "$pj" "$st"
	! grep -q 'ssh-remote+b' "$pj"
	grep -q '"rootPath": "/home/x/src/mine"' "$pj"
	[ "$(grep -c 'ssh-remote+a' "$pj")" -eq 1 ]
}

@test "own extensions pack into a vsix with manifest and package.json (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run python3 "$REPO/lib/vscode-vsix.py" "$REPO/vscode/extensions/devenv-tools" "$BATS_TEST_TMPDIR/t.vsix"
	[ "$status" -eq 0 ]
	[[ "$output" == devenv.devenv-tools@* ]]
	run python3 -c 'import sys, zipfile; print(" ".join(sorted(zipfile.ZipFile(sys.argv[1]).namelist())))' "$BATS_TEST_TMPDIR/t.vsix"
	[[ "$output" == *"extension.vsixmanifest"* && "$output" == *"extension/package.json"* && "$output" == *"extension/extension.js"* ]]
}

@test "projects cleanup: empty input removes only the synced entries (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	local py="$REPO/lib/vscode-ssh-projects.py" pj="$BATS_TEST_TMPDIR/p.json" st="$BATS_TEST_TMPDIR/s.txt"
	printf '[{"name": "mine", "rootPath": "/home/x/src/mine", "tags": []}]\n' >"$pj"
	printf 'Lab\ta\t/root\n' | python3 "$py" "$pj" "$st"
	python3 "$py" "$pj" "$st" </dev/null
	! grep -q 'ssh-remote+a' "$pj"
	grep -q '"rootPath": "/home/x/src/mine"' "$pj"
}
