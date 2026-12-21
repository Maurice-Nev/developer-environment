# Shared setup for the bats unit tests. Runs in a container (make test-unit);
# nothing touches the real home: HOME and state live in a temp dir.
REPO="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
export DEVENV_ROOT="$REPO"

common_setup() {
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_STATE_HOME="$HOME/.local/state"
	export DEVENV_YES=0 DEVENV_DRY_RUN=0 NO_COLOR=1
	unset CONTAINER_ID DEVENV_ADAPTER DEV_ENGINE
	# Fake container engine: state comes from files in $FAKE_ENGINE_DIR.
	export FAKE_ENGINE_DIR="$BATS_TEST_TMPDIR/engine"
	mkdir -p "$FAKE_ENGINE_DIR/images" "$FAKE_ENGINE_DIR/containers"
	export DEV_ENGINE="$BATS_TEST_DIRNAME/fixtures/fake-engine"
	export DEVENV_BOXES_INI="$BATS_TEST_DIRNAME/fixtures/distrobox.ini"
}

# fake_image REF ID / fake_box NAME IMAGE_ID [STATE]
fake_image() { echo "$2" >"$FAKE_ENGINE_DIR/images/${1//\//_}"; }
fake_box() { printf '%s %s\n' "$2" "${3:-running}" >"$FAKE_ENGINE_DIR/containers/$1"; }

# os_release KEY=VALUE...: write a fake /etc/os-release.
os_release() {
	export DEVENV_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
	printf '%s\n' "$@" >"$DEVENV_OS_RELEASE"
}

# lib FILE FUNC ARGS...: call a library function in a fresh bash.
# (lib/common.sh defines its own `run`, which would shadow bats' `run`.)
lib() {
	local file="$1"
	shift
	bash -c 'set -Eeuo pipefail; source "$DEVENV_ROOT/lib/$0"; "$@"' "$file" "$@"
}
