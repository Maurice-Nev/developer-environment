#!/usr/bin/env bats
# vscode stage: own extensions (vscode/extensions).
load helper

setup() {
	common_setup
}

@test "own extensions pack into a vsix with manifest and package.json (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run python3 "$REPO/lib/vscode-vsix.py" "$REPO/vscode/extensions/devenv-tools" "$BATS_TEST_TMPDIR/t.vsix"
	[ "$status" -eq 0 ]
	[[ "$output" == devenv.devenv-tools@* ]]
	run python3 -c 'import sys, zipfile; print(" ".join(sorted(zipfile.ZipFile(sys.argv[1]).namelist())))' "$BATS_TEST_TMPDIR/t.vsix"
	[[ "$output" == *"extension.vsixmanifest"* && "$output" == *"extension/package.json"* && "$output" == *"extension/extension.js"* ]]
}
