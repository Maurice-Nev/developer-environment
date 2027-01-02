#!/usr/bin/env bats
# Help topics (cheat NAME) keep one layout: rows "  COMMAND  description" with
# the description in column 26, a command too long for the column stands alone
# with its description on the next line, nothing wider than 86 columns.
load helper

setup() {
	common_setup
	command -v python3 >/dev/null || skip "python3 not available"
}

@test "help topics keep the column layout" {
	run python3 - "$REPO"/home/dot_config/zsh/help/*.txt "$REPO"/remote/zsh/help/*.txt <<'PY'
import sys, unicodedata, re
def width(s):
    return sum(2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in s)
bad = []
for path in sys.argv[1:]:
    name = path.split("/")[-1]
    for no, line in enumerate(open(path, encoding="utf-8"), 1):
        line = line.rstrip("\n")
        if no == 1 or not line.startswith("  ") or line.startswith("   "):
            if width(line) > 86:
                bad.append(f"{name}:{no}: wider than 86 columns")
            continue
        if width(line) > 86:
            bad.append(f"{name}:{no}: wider than 86 columns")
        m = re.match(r"  (\S.*?)  +(\S.*)$", line)
        if m and width("  " + m.group(1)) <= 23:
            col = width(line[:line.index(m.group(2), 2 + len(m.group(1)))])
            if col != 25:
                bad.append(f"{name}:{no}: description starts in column {col + 1}, not 26")
        elif m:
            bad.append(f"{name}:{no}: command too long for the column: put the description on the next line")
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
PY
	echo "$output"
	[ "$status" -eq 0 ]
}
