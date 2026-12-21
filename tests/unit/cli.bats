#!/usr/bin/env bats
# dev: arguments and error cases (no side effects).
load helper

setup() { common_setup; }

@test "help lists all commands" {
	run "$REPO/bin/dev" help
	[ "$status" -eq 0 ]
	for c in setup status plan apply build recreate update enter doctor git-profile; do
		[[ "$output" == *"  $c"* ]]
	done
}

@test "no command prints usage and fails" {
	run "$REPO/bin/dev"
	[ "$status" -eq 1 ]
	[[ "$output" == *Usage:* ]]
}

@test "unknown command fails with hint" {
	run "$REPO/bin/dev" frobnicate
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown command 'frobnicate'"* ]]
}

@test "unknown global option fails" {
	run "$REPO/bin/dev" --bogus status
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown option '--bogus'"* ]]
}

@test "setup rejects unknown stage" {
	run "$REPO/bin/dev" setup --stage host,nope
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown stage 'nope'"* ]]
}

@test "setup rejects unknown argument" {
	run "$REPO/bin/dev" setup --everything
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown argument '--everything'"* ]]
}

@test "setup --stage needs a value" {
	run "$REPO/bin/dev" setup --stage
	[ "$status" -ne 0 ]
	[[ "$output" == *"--stage needs a value"* ]]
}

@test "git-profile rejects unknown subcommand" {
	run "$REPO/bin/dev" git-profile frob
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown subcommand 'frob'"* ]]
}

@test "recreate needs a box name" {
	run "$REPO/bin/dev" recreate
	[ "$status" -ne 0 ]
	[[ "$output" == *"usage: dev recreate <box>"* ]]
}

@test "update and enter reject undeclared boxes" {
	run "$REPO/bin/dev" update nosuchbox
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown box 'nosuchbox'"* ]]
	run "$REPO/bin/dev" enter nosuchbox
	[ "$status" -eq 1 ]
	[[ "$output" == *"unknown box 'nosuchbox'"* ]]
}

@test "build rejects unknown image" {
	run "$REPO/bin/dev" build nosuchimage
	[ "$status" -eq 1 ]
	[[ "$output" == *"no image 'nosuchimage'"* ]]
}

@test "build --dry-run only prints the build command" {
	run "$REPO/bin/dev" --dry-run build dev
	[ "$status" -eq 0 ]
	[[ "$output" == *"[dry-run]"*"build"*"localhost/devenv-dev:current"* ]]
	[ ! -e "$FAKE_ENGINE_DIR/calls" ]
}

@test "prune rejects a non-numeric KEEP" {
	run "$REPO/bin/dev" prune many
	[ "$status" -eq 1 ]
	[[ "$output" == *"usage: dev prune"* ]]
}

@test "net --help shows the options (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run "$REPO/bin/dev" net --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"--scan"* ]]
	run "$REPO/bin/dev" net --bogus
	[ "$status" -eq 2 ]
}

@test "net --scan rejects networks that are too large or invalid (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run "$REPO/bin/dev" net --scan 10.0.0.0/16
	[ "$status" -eq 2 ]
	[[ "$output" == *"too large"* ]]
	run "$REPO/bin/dev" net --scan bogus
	[ "$status" -eq 2 ]
}

@test "net --devices is accepted and validates --scan (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run "$REPO/bin/dev" net --devices --scan bogus
	[ "$status" -eq 2 ]
	run "$REPO/bin/dev" net --help
	[[ "$output" == *"--devices"* ]]
}
