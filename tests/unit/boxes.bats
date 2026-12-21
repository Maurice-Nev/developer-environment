#!/usr/bin/env bats
# lib/boxes.sh: ini parsing and box state, against a fake engine.
load helper

setup() { common_setup; }

@test "box_names and box_get read the ini" {
	[ "$(lib boxes.sh box_names | tr '\n' ' ')" = "dev esp " ]
	[ "$(lib boxes.sh box_get dev image)" = localhost/devenv-dev:current ]
	[ "$(lib boxes.sh box_get dev pull)" = false ]
	run lib boxes.sh box_get esp pull
	[ "$status" -eq 1 ]
}

@test "box_check: no-image, missing, outdated, ok" {
	[ "$(lib boxes.sh box_check dev)" = no-image ]
	fake_image localhost/devenv-dev:current sha256:new
	[ "$(lib boxes.sh box_check dev)" = missing ]
	fake_box dev sha256:old
	[ "$(lib boxes.sh box_check dev)" = outdated ]
	fake_box dev new
	[ "$(lib boxes.sh box_check dev)" = ok ]
}

@test "plan names the next step per box" {
	fake_image localhost/devenv-dev:current sha256:new
	fake_box dev sha256:old
	run lib boxes.sh boxes_plan
	[[ "$output" == *"recreate dev"* ]]
	[[ "$output" == *"build    localhost/devenv-esp:current"* ]]
}

@test "plan is quiet when everything matches" {
	fake_image localhost/devenv-dev:current sha256:a
	fake_image localhost/devenv-esp:current sha256:b
	fake_box dev sha256:a
	fake_box esp sha256:b
	run lib boxes.sh boxes_plan
	[ "$status" -eq 0 ]
	[[ "$output" == *"everything matches"* ]]
}

@test "image_names lists every images/<name>/Containerfile" {
	run lib boxes.sh image_names
	[[ "$output" == *dev* && "$output" == *vscode* && "$output" == *esp* ]]
}

@test "prune keeps the newest, :current and images in use" {
	for t in 20260101-0000 20260102-0000 20260103-0000 20260104-0000 20260105-0000; do
		fake_image "localhost/devenv-dev:$t" "sha256:id$t"
	done
	fake_image localhost/devenv-dev:current sha256:id20260105-0000
	fake_box dev sha256:id20260101-0000
	run lib boxes.sh image_prune_candidates 2
	[ "$status" -eq 0 ]
	[ "$output" = "localhost/devenv-dev:20260103-0000
localhost/devenv-dev:20260102-0000" ]
}

@test "prune without --yes removes nothing" {
	fake_image localhost/devenv-dev:20260101-0000 sha256:a
	fake_image localhost/devenv-dev:20260102-0000 sha256:b
	fake_image localhost/devenv-dev:20260103-0000 sha256:c
	run lib boxes.sh images_prune 1 </dev/null
	[ "$status" -eq 0 ]
	[[ "$output" == *"20260101-0000"* ]]
	[ ! -e "$FAKE_ENGINE_DIR/calls" ]
}

@test "box_volumes expands \$HOME and only lists the box's own volumes" {
	run lib boxes.sh box_volumes esp
	[ "$output" = "$HOME/.local/share/devenv/vscode-server/esp" ]
	run lib boxes.sh box_volumes dev
	[ -z "$output" ]
}

@test "box_extension_list reads images/<box>/extensions.txt without comments" {
	run lib vscode.sh box_extension_list esp
	[ "$status" -eq 0 ]
	[[ "$output" == *platformio.platformio-ide* ]]
	[[ "$output" != *"#"* ]]
	run lib vscode.sh box_extension_list nosuchbox
	[ -z "$output" ]
}

@test "box_vscode_server_dir finds the VS Code server volume of a box" {
	run lib boxes.sh box_vscode_server_dir esp
	[ "$output" = "$HOME/.local/share/devenv/vscode-server/esp" ]
	run lib boxes.sh box_vscode_server_dir dev
	[ -z "$output" ]
}

@test "the real distrobox.ini mounts VS Code server dirs at the neutral path with a hook" {
	local ini="$REPO/boxes/distrobox.ini"
	# A volume straight onto ~/.vscode-server is hidden by distrobox's home mount.
	! grep -E '^volume=.*:\$HOME/\.vscode-server' "$ini"
	[ "$(grep -c '^volume=.*vscode-server/.*:/var/lib/devenv/vscode-server$' "$ini")" -eq \
		"$(grep -c '^init_hooks=mount --bind /var/lib/devenv/vscode-server \$HOME/\.vscode-server$' "$ini")" ]
}
