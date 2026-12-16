#!/usr/bin/env bash
# USB stage: PlatformIO udev rules on the host, so USB-serial boards (ESP32,
# Arduino, …) are accessible without extra groups - also inside boxes, which
# share /dev with the host. /etc is writable on image-based systems too.
# shellcheck shell=bash
# shellcheck source=common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# shellcheck source=../host/versions.env
source "$DEVENV_ROOT/host/versions.env"

USB_RULES_DEST="${DEVENV_UDEV_RULES:-/etc/udev/rules.d/99-platformio-udev.rules}"

usb_stage() {
	log_step "USB: PlatformIO udev rules ($PIO_UDEV_VERSION)"
	if in_container; then
		log_skip "inside a container: udev rules belong on the host"
		return 0
	fi
	if [[ -f "$USB_RULES_DEST" && "$(sha256_of "$USB_RULES_DEST")" == "$PIO_UDEV_SHA256" ]]; then
		log_skip "rules already installed"
		return 0
	fi
	confirm "install udev rules for USB-serial boards to $USB_RULES_DEST (sudo)?" || return 0
	if is_dry_run; then
		run install "$PIO_UDEV_URL" "-> $USB_RULES_DEST"
		return 0
	fi
	local tmp actual
	tmp="$(mktemp)"
	curl -fsSL --retry 3 -o "$tmp" "$PIO_UDEV_URL" || {
		rm -f "$tmp"
		log_warn "download failed: $PIO_UDEV_URL"
		return 0
	}
	actual="$(sha256_of "$tmp")"
	if [[ "$actual" != "$PIO_UDEV_SHA256" ]]; then
		rm -f "$tmp"
		log_warn "checksum mismatch for udev rules; not installed"
		return 0
	fi
	as_root install -m 0644 "$tmp" "$USB_RULES_DEST"
	rm -f "$tmp"
	if has udevadm; then
		as_root udevadm control --reload-rules 2>/dev/null || true
		as_root udevadm trigger 2>/dev/null || true
	fi
	log_ok "udev rules installed; re-plug connected boards"
}
