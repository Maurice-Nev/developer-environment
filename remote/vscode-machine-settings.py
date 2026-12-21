#!/usr/bin/env python3
"""Add or remove the devenv terminal profile in VS Code's machine settings.

Runs on the SSH host (sent by `dev remote-shell`), so it uses only the
standard library. Only our two keys are touched; everything else in the file
stays as it is.

usage: vscode-machine-settings.py add|remove SETTINGS_FILE PROFILE [ZDOTDIR]
"""
import json
import os
import re
import shutil
import sys

PROFILES = "terminal.integrated.profiles.linux"
DEFAULT = "terminal.integrated.defaultProfile.linux"


def load(path):
    if not os.path.exists(path):
        return {}
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if not text.strip():
        return {}
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        pass
    # VS Code writes JSONC: drop // and /* */ comments and trailing commas
    # (outside strings), then try again.
    pattern = r'("(?:\\.|[^"\\])*")|//[^\n]*|/\*.*?\*/'
    stripped = re.sub(pattern, lambda m: m.group(1) or "", text, flags=re.S)
    stripped = re.sub(r",(\s*[}\]])", r"\1", stripped)
    try:
        return json.loads(stripped)
    except json.JSONDecodeError as e:
        sys.exit(f"cannot parse {path}: {e}")


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path):
        shutil.copy2(path, path + ".devenv-backup")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=4)
        f.write("\n")
    os.replace(tmp, path)


def main(argv):
    if len(argv) < 4 or argv[1] not in ("add", "remove"):
        sys.exit(__doc__)
    action, path, profile = argv[1], argv[2], argv[3]
    data = load(path)
    if not isinstance(data, dict):
        sys.exit(f"{path}: expected a JSON object")
    profiles = data.get(PROFILES)
    if not isinstance(profiles, dict):
        profiles = {}

    if action == "add":
        if len(argv) < 5:
            sys.exit("add needs ZDOTDIR")
        profiles[profile] = {"path": "zsh", "env": {"ZDOTDIR": argv[4]}}
        data[PROFILES] = profiles
        data[DEFAULT] = profile
    else:
        profiles.pop(profile, None)
        if profiles:
            data[PROFILES] = profiles
        else:
            data.pop(PROFILES, None)
        if data.get(DEFAULT) == profile:
            data.pop(DEFAULT)
        if not os.path.exists(path):
            return
    save(path, data)


if __name__ == "__main__":
    main(sys.argv)
