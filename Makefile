# Checks run in containers, so nothing needs to be installed on the host.
ENGINE ?= $(shell command -v podman || command -v docker)
SHELLCHECK_IMAGE ?= docker.io/koalaman/shellcheck:v0.11.0
BATS_IMAGE ?= docker.io/bats/bats:1.14.0
SH_FILES := bootstrap.sh bin/dev tests/unit/fixtures/fake-engine $(shell find lib host tests -name '*.sh' -o -name '*.env' -o -name '*.bash' | sort)

.PHONY: check shellcheck zsh-syntax test-unit test-hosts

check: shellcheck zsh-syntax test-unit

shellcheck:
	$(ENGINE) run --rm -v "$(CURDIR):/mnt:ro" --security-opt label=disable -w /mnt $(SHELLCHECK_IMAGE) -x -P SCRIPTDIR $(SH_FILES)

zsh-syntax:
	@for f in home/dot_zshrc home/dot_p10k.zsh home/dot_config/zsh/*.zsh remote/zsh/zshrc remote/zsh/zshenv remote/zsh/remote.zsh; do zsh -n "$$f" || exit 1; done; echo "zsh syntax ok"

# Unit tests for dev and lib/ (bats, fake container engine, temp HOME).
# python3/rsync/ssh-keygen/gpg/git for the lab/net/backup tests come from the image's Alpine
# release; offline those tests are skipped.
test-unit:
	$(ENGINE) run --rm -v "$(CURDIR):/mnt:ro" --security-opt label=disable -w /mnt --entrypoint sh $(BATS_IMAGE) \
		-c 'apk add -q --no-progress python3 rsync openssh-keygen gnupg git >/dev/null 2>&1 || echo "(offline: python tests skipped)"; exec bats tests/unit'

# Full bootstrap in fresh Fedora/Ubuntu/Arch containers (takes a few minutes).
test-hosts:
	tests/hosts/run.sh
