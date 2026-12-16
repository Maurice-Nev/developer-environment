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
