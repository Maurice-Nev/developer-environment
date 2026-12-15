#!/usr/bin/env bash
# Entry point on a new machine:
#   git clone <repo> && cd developer-environment && ./bootstrap.sh
# Options are passed to `dev setup`, e.g. --yes, --dry-run, --stage host,userland
set -Eeuo pipefail
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"

global=() setup=()
for arg in "$@"; do
	case "$arg" in
	-y | --yes | -n | --dry-run) global+=("$arg") ;;
	*) setup+=("$arg") ;;
	esac
done
exec ./bin/dev "${global[@]}" setup "${setup[@]}"
