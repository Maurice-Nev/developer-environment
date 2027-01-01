#!/usr/bin/env bats
# dev ssh-host: add, edit (rename, kept options), remove, shared Host lines.
load helper

setup() {
	common_setup
	export DEVENV_SSH_CONFIG_D="$HOME/.ssh/config.d" DEVENV_SSH_KNOWN_HOSTS="$HOME/.ssh/known_hosts"
	export DEVENV_STATE_DIR="$HOME/.local/state/devenv"
	mkdir -p "$DEVENV_SSH_CONFIG_D"
	cat >"$DEVENV_SSH_CONFIG_D/lab.conf" <<-'CONF'
		# vscode-group: Lab
		Host alpha
		    HostName 10.0.0.1
		    User root
		    ServerAliveCountMax 5
		Host beta
		    HostName 10.0.0.2
		    User bob
		Host alpha beta
		    IdentityFile ~/.ssh/id_lab
		    IdentitiesOnly yes
	CONF
	touch "$HOME/.ssh/id_lab"
}

conf() { cat "$DEVENV_SSH_CONFIG_D/lab.conf"; }

@test "list shows hosts with their own block" {
	run "$REPO/bin/dev" ssh-host list
	[ "$status" -eq 0 ]
	[ "$output" = "$(printf 'alpha\nbeta')" ]
}

@test "add appends a block to the chosen group, with the group's key" {
	run "$REPO/bin/dev" ssh-host add gamma --hostname 10.0.0.3 --user git --port 2222 --group Lab </dev/null
	[ "$status" -eq 0 ]
	conf | grep -qx 'Host gamma'
	conf | grep -qx '    Port 2222'
	conf | grep -qx '    IdentityFile ~/.ssh/id_lab'
}

@test "add with a new group creates a file with the vscode-group line" {
	run "$REPO/bin/dev" ssh-host add delta --hostname 10.0.1.1 --group "Server Work" --key '~/.ssh/id_lab' </dev/null
	[ "$status" -eq 0 ]
	grep -qx '# vscode-group: Server Work' "$DEVENV_SSH_CONFIG_D/server-work.conf"
	grep -qx 'Host delta' "$DEVENV_SSH_CONFIG_D/server-work.conf"
}

@test "add refuses existing names and sshz subcommands" {
	run "$REPO/bin/dev" ssh-host add alpha --hostname 1.1.1.1 --group Lab </dev/null
	[ "$status" -ne 0 ]
	[[ "$output" == *"exists already"* ]]
	run "$REPO/bin/dev" ssh-host add list --hostname 1.1.1.1 --group Lab </dev/null
	[ "$status" -ne 0 ]
}

@test "edit renames on shared lines and keeps unmanaged options" {
	run "$REPO/bin/dev" ssh-host edit alpha --rename one --user admin </dev/null
	[ "$status" -eq 0 ]
	conf | grep -qx 'Host one'
	! conf | grep -qx 'Host alpha'
	conf | grep -qx 'Host one beta'
	conf | grep -qx '    User admin'
	conf | grep -qx '    ServerAliveCountMax 5'
	conf | grep -qx '    HostName 10.0.0.1'
}

@test "remove drops the block and the name on shared lines" {
	DEVENV_YES=1 run "$REPO/bin/dev" ssh-host remove beta </dev/null
	[ "$status" -eq 0 ]
	! conf | grep -q beta
	conf | grep -qx 'Host alpha'
	# the shared line keeps its options for the remaining host
	conf | grep -qx '    IdentityFile ~/.ssh/id_lab'
}

@test "remove of the last name on a shared line drops that line's options" {
	DEVENV_YES=1 "$REPO/bin/dev" ssh-host remove beta </dev/null
	DEVENV_YES=1 run "$REPO/bin/dev" ssh-host remove alpha </dev/null
	[ "$status" -eq 0 ]
	! conf | grep -q '^Host'
	! conf | grep -q IdentityFile
}

@test "remove without --yes and without a terminal changes nothing" {
	run "$REPO/bin/dev" ssh-host remove beta </dev/null
	conf | grep -qx 'Host beta'
}

@test "add writes HostKeyAlias and copies a known key of the address" {
	command -v ssh-keygen >/dev/null || skip "ssh-keygen not available"
	printf '10.0.0.3 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n' >"$DEVENV_SSH_KNOWN_HOSTS"
	run "$REPO/bin/dev" ssh-host add gamma --hostname 10.0.0.3 --user git --group Lab </dev/null
	[ "$status" -eq 0 ]
	conf | grep -qx '    HostKeyAlias gamma'
	grep -q '^gamma ssh-ed25519 ' "$DEVENV_SSH_KNOWN_HOSTS"
}

@test "keyalias adds the line once, copies keys, backs up, keeps the rest" {
	command -v ssh-keygen >/dev/null || skip "ssh-keygen not available"
	printf '10.0.0.1 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n' >"$DEVENV_SSH_KNOWN_HOSTS"
	run "$REPO/bin/dev" ssh-host keyalias </dev/null
	[ "$status" -eq 0 ]
	[ "$(conf | grep -c 'HostKeyAlias')" -eq 2 ]
	conf | grep -A1 -x 'Host alpha' | grep -qx '    HostKeyAlias alpha'
	conf | grep -qx '    ServerAliveCountMax 5'
	grep -q '^alpha ssh-ed25519 ' "$DEVENV_SSH_KNOWN_HOSTS"
	! grep -q '^beta ' "$DEVENV_SSH_KNOWN_HOSTS"
	ls "$DEVENV_STATE_DIR"/backups/lab.conf.* >/dev/null
	run "$REPO/bin/dev" ssh-host keyalias </dev/null
	[ "$(conf | grep -c 'HostKeyAlias')" -eq 2 ]
	[ "$(grep -c '^alpha ' "$DEVENV_SSH_KNOWN_HOSTS")" -eq 1 ]
}

@test "edit keeps HostKeyAlias in step with a rename" {
	run "$REPO/bin/dev" ssh-host edit alpha --rename one </dev/null
	[ "$status" -eq 0 ]
	conf | grep -qx '    HostKeyAlias one'
	! conf | grep -q 'HostKeyAlias alpha'
}
