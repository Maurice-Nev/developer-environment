# Checks run in containers, so nothing needs to be installed on the host.
ENGINE ?= $(shell command -v podman || command -v docker)
SHELLCHECK_IMAGE ?= docker.io/koalaman/shellcheck:v0.11.0
SH_FILES := bootstrap.sh bin/dev $(shell find lib host tests -name '*.sh' -o -name '*.env' | sort)

.PHONY: check shellcheck zsh-syntax test-hosts

check: shellcheck zsh-syntax

shellcheck:
	$(ENGINE) run --rm -v "$(CURDIR):/mnt:ro" --security-opt label=disable -w /mnt $(SHELLCHECK_IMAGE) -x -P SCRIPTDIR $(SH_FILES)

zsh-syntax:
	@for f in home/dot_zshrc home/dot_p10k.zsh home/dot_config/zsh/*.zsh; do zsh -n "$$f" || exit 1; done; echo "zsh syntax ok"

# Full bootstrap in fresh Fedora/Ubuntu/Arch containers (takes a few minutes).
test-hosts:
	tests/hosts/run.sh
