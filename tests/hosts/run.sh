#!/usr/bin/env bash
# Runs the bootstrap (stages host, userland, dotfiles, shell) in fresh
# containers of several distributions, twice, as a normal user with sudo.
# Checks: adapter detection, idempotency, zsh + p10k load, git identities.
#
# Usage: tests/hosts/run.sh [image ...]
set -Eeuo pipefail
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.."

ENGINE="${DEV_ENGINE:-$(command -v podman || command -v docker)}"
IMAGES=("$@")
((${#IMAGES[@]})) || IMAGES=(
	registry.fedoraproject.org/fedora:44
	docker.io/library/ubuntu:24.04
	docker.io/library/archlinux:latest
)

# Executed inside the container as root.
read -r -d '' INNER <<'INNER' || true
set -euo pipefail
mkdir -p /repo && tar -xf - -C /repo
# Test harness prerequisites only (sudo + a user); everything else is the bootstrap's job.
if command -v dnf >/dev/null; then dnf install -y -q sudo shadow-utils >/dev/null
elif command -v apt-get >/dev/null; then apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sudo ca-certificates >/dev/null
elif command -v pacman >/dev/null; then pacman -Sy --noconfirm --needed sudo >/dev/null
fi
useradd -m -s /bin/bash tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
chown -R tester: /repo

as_tester() { (cd /home/tester && sudo -u tester -H env HOME=/home/tester USER=tester "$@"); }
# zsh -i without a terminal: zle cannot be enabled; that message is expected here.
zsh_errors() { grep -v -e "can't change option: zle" -e '^$' "$1"; }

echo "::: run 1"
as_tester bash -c 'cd /repo && ./bootstrap.sh --yes' 2>&1 | tee /tmp/run1.log
echo "::: run 2"
as_tester bash -c 'cd /repo && ./bootstrap.sh --yes' 2>&1 | tee /tmp/run2.log

fail=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi; }

check "second run changes nothing" "! grep -E ' ok (.* installed|dotfiles applied|chezmoi initialised|dev ->)' /tmp/run2.log"
check "login shell is zsh" "getent passwd tester | grep -q '/zsh\$'"
check "zsh loads p10k without errors" "as_tester zsh -ic '(( \$+functions[p10k] ))' 2>/tmp/zsh.err && ! zsh_errors /tmp/zsh.err"
check "mise, fzf, zoxide, chezmoi on PATH" "as_tester zsh -ic 'whence mise fzf zoxide chezmoi' >/dev/null"
check "MISE_DATA_DIR is per platform" "as_tester zsh -c 'print \$MISE_DATA_DIR' | grep -qE '/mise/[a-z]+-[0-9a-z.]+\$'"
check "no identity before any profile" "! as_tester bash -c 'mkdir -p ~/src/x && cd ~/src/x && git init -q && git config user.email'"
check "add profile work (gitlab)" "as_tester /repo/bin/dev git-profile add work --name 'Test User' --email work@example.com --host gitlab.example.com --ssh-key id_work </dev/null >/dev/null"
check "work identity in ~/src/work only" "as_tester bash -c 'mkdir -p ~/src/work/w && cd ~/src/work/w && git init -q && git config user.email' | grep -qx work@example.com"
check "add side profile later" "as_tester /repo/bin/dev git-profile add oss --dir '~/code/oss' --name 'Test User' --email oss@example.com </dev/null >/dev/null"
check "side profile in its own folder" "as_tester bash -c 'cd ~/code/oss && git init -q && git config user.email' | grep -qx oss@example.com"
check "work ssh key per profile" "as_tester bash -c 'cd ~/src/work/w && git config core.sshCommand' | grep -q id_work"
check "profile list" "as_tester /repo/bin/dev git-profile list | grep '^oss ' >/dev/null"
check "dev on PATH" "as_tester zsh -ic 'dev help' >/dev/null"
exit $fail
INNER

rc=0
for image in "${IMAGES[@]}"; do
	echo "=================== $image"
	if tar --exclude=./tests/.tmp -cf - . |
		"$ENGINE" run --rm -i --security-opt label=disable "$image" bash -c "$INNER"; then
		echo "=================== $image: PASS"
	else
		echo "=================== $image: FAIL"
		rc=1
	fi
done
exit $rc
