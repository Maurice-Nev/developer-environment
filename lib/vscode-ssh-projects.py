#!/usr/bin/env python3
"""Sync SSH hosts into Project Manager's projects.json (vscode stage).

usage: vscode-ssh-projects.py PROJECTS_JSON STATE_FILE < hosts.tsv
hosts.tsv: one "group<TAB>host<TAB>remote_home[<TAB>address]" line per host;
with an address the entry is named "host · address".

Entries this script wrote before are listed in STATE_FILE (one rootPath per
line): they are updated or, when the host is gone, removed. Everything else
in projects.json (projects you saved yourself) stays as it is.
"""
import json
import os
import sys


def root_path(host, home):
    return f"vscode-remote://ssh-remote+{host}{home}"


def main(argv):
    if len(argv) != 3:
        sys.exit(__doc__)
    projects_file, state_file = argv[1], argv[2]

    wanted = []
    for line in sys.stdin:
        parts = line.rstrip("\n").split("\t")
        if len(parts) == 3:
            parts.append("")
        if len(parts) != 4 or not all(parts[:3]):
            continue
        group, host, home, address = parts
        wanted.append({
            "name": f"{host} · {address}" if address and address != host else host,
            "rootPath": root_path(host, home),
            "paths": [],
            "tags": [group],
            "enabled": True,
            "profile": "",
        })

    projects = []
    if os.path.exists(projects_file):
        with open(projects_file, encoding="utf-8") as f:
            text = f.read()
        if text.strip():
            projects = json.loads(text)
        if not isinstance(projects, list):
            sys.exit(f"{projects_file}: expected a JSON list")

    previous = set()
    if os.path.exists(state_file):
        with open(state_file, encoding="utf-8") as f:
            previous = {l.strip() for l in f if l.strip()}

    wanted_roots = {p["rootPath"] for p in wanted}
    # Keep your own entries; drop ours (they are re-added below) and any
    # entry for the same remote root, so a host never shows up twice.
    kept = [p for p in projects
            if p.get("rootPath") not in previous and p.get("rootPath") not in wanted_roots]
    result = kept + wanted

    added = len(wanted_roots - previous)
    removed = len(previous - wanted_roots)
    if result != projects:
        os.makedirs(os.path.dirname(projects_file), exist_ok=True)
        tmp = projects_file + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(result, f, indent=4)
            f.write("\n")
        os.replace(tmp, projects_file)
    os.makedirs(os.path.dirname(state_file), exist_ok=True)
    with open(state_file, "w", encoding="utf-8") as f:
        f.writelines(r + "\n" for r in sorted(wanted_roots))
    print(f"{len(wanted)} hosts, {added} new, {removed} removed")


if __name__ == "__main__":
    main(sys.argv)
