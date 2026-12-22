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

@test "nettree merges overlapping scan networks (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run python3 -c 'import sys, ipaddress as i; sys.path.insert(0, "'"$REPO"'/lib"); import nettree as n
print(" ".join(map(str, n.merge_networks([i.ip_network("192.168.68.0/24"), i.ip_network("192.168.68.0/22"), i.ip_network("10.0.10.0/24")]))))'
	[ "$status" -eq 0 ]
	[ "$output" = "10.0.10.0/24 192.168.68.0/22" ]
}

@test "nettree aligns cell rows across tree depths (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run env NO_COLOR=1 python3 -c 'import sys; sys.path.insert(0, "'"$REPO"'/lib"); import nettree as n
print(n.tree([(0, "root"), (1, ["pve", "a@1.1.1.1", "ok"]), (2, ["VM 101  longer-name", "b@2.2.2.2", "ok"])]))'
	[ "$status" -eq 0 ]
	# the address column starts at the same position in both rows
	a="${lines[1]%%a@*}"; b="${lines[2]%%b@*}"
	[ "${#a}" -eq "${#b}" ]
}

@test "lab parses status and services output (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run python3 - "$REPO/lib" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
import lab, nettree as n
st = lab.parse_status("up=90061\nload=0.5\ncpus=4\nmem=1000 250\ndisk=97 10 /mnt/media\ndisk=41 99 /\nupdates=6 5 0\nreboot=yes\n")
assert st["up"] == 90061 and st["cpus"] == 4 and st["reboot"] and st["updates"] == (6, 5, 0)
assert sorted(st["disks"], reverse=True)[0] == (97, 10, "/mnt/media")
svc = n.parse_services('ss LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=1,fd=3))\n'
                       'ss LISTEN 0 4096 127.0.0.1:631 0.0.0.0:*\n'
                       'ct web|0.0.0.0:8080->3000/tcp, [::]:8080->3000/tcp, 10022/tcp\n')
assert svc["ports"][22] == {"local": False, "procs": {"sshd"}} and svc["ports"][631]["local"]
assert svc["containers"] == [{"name": "web", "ports": ["8080"]}]
print("ok")
PY
	[ "$status" -eq 0 ]
	[ "$output" = ok ]
}

@test "lab --help and unknown commands (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run "$REPO/bin/dev" lab --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"status"*"run"*"certs"*"fwd"*"myip"* ]]
	run "$REPO/bin/dev" lab bogus
	[ "$status" -eq 2 ]
}

@test "nettree --services: one row per service, containers not listed twice (needs python3)" {
	command -v python3 >/dev/null || skip "python3 not available"
	run env NO_COLOR=1 python3 - "$REPO/lib" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
import nettree as n
n.COLOR = False
svc = n.parse_services('ss LISTEN 0 4096 0.0.0.0:22 0.0.0.0:* users:(("sshd",pid=1,fd=3))\n'
                       'ss LISTEN 0 4096 0.0.0.0:8080 0.0.0.0:*\n'
                       'ss LISTEN 0 4096 127.0.0.1:631 0.0.0.0:*\n'
                       'ct web|0.0.0.0:8080->3000/tcp\nct quiet|\n')
print("\n".join(n.services_rows(svc)))
PY
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 3 ]
	[[ "${lines[0]}" == "22 "*"ssh"*"sshd" ]]
	[[ "${lines[1]}" == "8080"*"web"*"container" ]]
	[[ "${lines[2]}" == "+ 1 local only, 1 container without published ports (quiet)" ]]
}
