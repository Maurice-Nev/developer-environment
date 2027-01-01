#!/bin/sh
# fetch.sh DEST COMMIT [ARCH...]: download the VS Code Server and CLI for
# COMMIT (the VS Code in this image) into DEST, so `dev vscode-server` can copy
# them to SSH hosts that have no internet. ARCH: x64, arm64 (default: both).
# Used at image build time; the commit is read from VS Code's product.json.
set -eu
dest="$1" commit="$2"
shift 2
[ $# -gt 0 ] || set -- x64 arm64
case "$commit" in *[!0-9a-f]* | "") echo "fetch.sh: bad commit '$commit'" >&2; exit 1 ;; esac
url="https://update.code.visualstudio.com/commit:$commit"
mkdir -p "$dest"
for arch in "$@"; do
	curl -fsSL --retry 3 -o "$dest/server-linux-$arch.tar.gz" "$url/server-linux-$arch/stable"
	curl -fsSL --retry 3 -o "$dest/cli-linux-$arch.tar.gz" "$url/cli-linux-$arch/stable"
	# fail the build on a broken download, not later on a host
	tar -tzf "$dest/server-linux-$arch.tar.gz" >/dev/null
	tar -tzf "$dest/cli-linux-$arch.tar.gz" >/dev/null
done
printf '%s\n' "$commit" >"$dest/commit"
