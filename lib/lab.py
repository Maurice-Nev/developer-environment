#!/usr/bin/env python3
"""dev lab: the SSH hosts from ~/.ssh/config.d as a homelab.

usage: lab.py status [TARGET] [--watch [SEC]]
                                         uptime, load, RAM, disks, updates, reboot;
                                         --watch: live view (default every 5 s)
       lab.py disk [TARGET...] [--interval S]
                                         live disk activity per host, like htop
                                         (MB/s, IOPS, latency, busy %, fill level)
       lab.py copy [HOST:SRC HOST:DEST] [-y]  copy a folder between hosts; the data
                                         goes from server to server (rsync), never
                                         through here; runs on, resumable. /path or
                                         local:/path = this machine (runs here).
                                         No arguments: guided, with fzf
       lab.py copy status [--watch] | log ID | stop ID | forget ID
       lab.py run [-y] [--timeout S] TARGET COMMAND
                                         run COMMAND on hosts in parallel (asks first)
       lab.py certs [list|add HOST[:PORT]|rm HOST[:PORT]]
                                         TLS certificates: days left, trusted or not
       lab.py fwd HOST [PORT | TARGET:PORT] [LOCAL_PORT]
                                         port forward over SSH, opens the browser
       lab.py myip                       public IP, way out, DNS servers

TARGET: all (default for status), a group (vscode-group name or file name
in ~/.ssh/config.d), a host, or several comma-separated.
status, certs and myip only read. run executes what you give it.
"""
import datetime
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import nettree as nt  # noqa: E402

c, BOLD, DIM, RED, GREEN, YELLOW = nt.c, nt.BOLD, nt.DIM, nt.RED, nt.GREEN, nt.YELLOW
CONFIG_DIR = os.path.join(os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config")), "devenv")
SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5"]


def die(msg, code=1):
    print(f"lab: {msg}", file=sys.stderr)
    sys.exit(code)


# ---------------------------------------------------------------- targets

def resolve_targets(spec):
    """'all' / group / host / comma list -> [(group, host)] in config order."""
    hosts = nt.ssh_hosts()
    if not hosts:
        die("no hosts in ~/.ssh/config.d (sshz add)")
    files = {g: f[:-5] for g, f in nt.GROUP_FILES.items()}
    picked = []
    for part in [p.strip() for p in (spec or "all").split(",") if p.strip()]:
        if part == "all":
            match = hosts
        else:
            match = [(g, h) for g, h in hosts if part in (h, g, files.get(g))]
        if not match:
            names = sorted({g for g, _ in hosts}) + [h for _, h in hosts]
            die(f"'{part}' is no host or group (known: all, {', '.join(names)})")
        picked += [m for m in match if m not in picked]
    return picked


def ssh(host, script, timeout=30, extra=()):
    try:
        p = subprocess.run(["ssh", "-n", *SSH_OPTS, *extra, host, script],
                           capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"


def table(rows, header=None):
    rows = ([header] if header else []) + rows
    widths = [max(nt.vlen(r[k]) for r in rows if k < len(r)) for k in range(max(len(r) for r in rows))]
    out = []
    for i, r in enumerate(rows):
        cells = [cell + " " * (widths[k] - nt.vlen(cell)) for k, cell in enumerate(r)]
        line = "  ".join(cells).rstrip()
        out.append(c(DIM, line) if header and i == 0 else line)
    return "\n".join(out)


# ---------------------------------------------------------------- status

STATUS_FAST = r"""
echo "up=$(cut -d. -f1 /proc/uptime)"
echo "load=$(cut -d' ' -f1 /proc/loadavg)"
echo "cpus=$(nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo)"
awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{print "mem=" t " " a}' /proc/meminfo
df -P -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null |
  awk 'NR>1 {gsub("%","",$5); print "disk=" $5 " " $4 " " $6}'
"""

# apt list takes a moment: in --watch it runs only every SLOW_EVERY seconds.
STATUS_SLOW = r"""
if command -v apt >/dev/null 2>&1; then
  l=$(apt list --upgradable 2>/dev/null | grep -c upgradable)
  sec=$(apt list --upgradable 2>/dev/null | grep -c -- '-security')
  age=$(find /var/lib/apt/lists -maxdepth 1 -name '*Release' -printf '%T@\n' 2>/dev/null | sort -n | tail -1 | cut -d. -f1)
  echo "updates=$l $sec ${age:-0}"
fi
[ -f /var/run/reboot-required ] && echo reboot=yes
exit 0
"""
STATUS = STATUS_FAST + STATUS_SLOW
SLOW_EVERY = 300


def human_uptime(sec):
    d, rest = divmod(sec, 86400)
    h = rest // 3600
    return f"{d}d {h}h" if d else f"{h}h {rest % 3600 // 60}m"


def parse_status(out):
    st = {"disks": []}
    for line in out.splitlines():
        k, _, v = line.partition("=")
        if k == "up":
            st["up"] = int(v or 0)
        elif k == "load":
            st["load"] = float(v or 0)
        elif k == "cpus":
            st["cpus"] = max(1, int(v or 1))
        elif k == "mem":
            t, a = (v.split() + ["0", "0"])[:2]
            st["mem"] = (int(t), int(a))
        elif k == "disk":
            pct, avail_kb, mnt = (v.split(" ", 2) + ["", "", ""])[:3]
            if pct.isdigit():
                st["disks"].append((int(pct), int(avail_kb or 0), mnt))
        elif k == "updates":
            n, sec, age = (v.split() + ["0", "0", "0"])[:3]
            st["updates"] = (int(n), int(sec), int(age))
        elif k == "reboot":
            st["reboot"] = True
    return st


def level(value, warn, bad):
    return RED if value >= bad else YELLOW if value >= warn else GREEN


def gib(kib):
    g = kib / 1048576
    return f"{g:.0f}G" if g >= 10 else f"{g:.1f}G"


def cmd_status(args):
    interval, rest = None, []
    while args:
        a = args.pop(0)
        if a in ("-w", "--watch"):
            interval = 5
            if args and args[0].isdigit():
                interval = max(2, int(args.pop(0)))
        else:
            rest.append(a)
    targets = resolve_targets(rest[0] if rest else "all")
    if interval:
        return watch_status(targets, interval)
    with ThreadPoolExecutor(16) as pool:
        results = list(pool.map(lambda gh: ssh(gh[1], STATUS), targets))
    print(render_status(targets, results))
    print(c(DIM, "\nread-only. cpu load: 1-minute load average per core. updates: as of apt's last list refresh"))
    return 0


def arrow(now, before, step):
    """Trend marker for --watch: up/down when the value moved by step or more."""
    if before is None or abs(now - before) < step:
        return ""
    return c(YELLOW, "↑") if now > before else c(GREEN, "↓")


def watch_status(targets, interval):
    """Redraw the status every interval seconds. One SSH connection per host
    stays open (ControlMaster), so the servers see one login, not one per
    round. apt is asked every SLOW_EVERY seconds; in between its last answer
    is reused."""
    sockdir = tempfile.mkdtemp(prefix="devenv-labwatch-")
    extra = ("-o", "ControlMaster=auto", "-o", f"ControlPath={sockdir}/%C",
             "-o", "ControlPersist=120")
    slow_cache, slow_at, prev, reach_change = {}, 0.0, {}, {}

    def probe(host, full):
        code, out, err = ssh(host, STATUS if full else STATUS_FAST + "exit 0\n", extra=extra)
        if code == 0 or out:
            if full:
                slow_cache[host] = "\n".join(l for l in out.splitlines()
                                             if l.startswith(("updates=", "reboot=")))
            elif host in slow_cache:
                out = out + "\n" + slow_cache[host]
        return code, out, err

    try:
        while True:
            full = time.time() - slow_at >= SLOW_EVERY
            with ThreadPoolExecutor(16) as pool:
                results = list(pool.map(lambda gh: probe(gh[1], full), targets))
            if full:
                slow_at = time.time()
            trends = {}
            for (_, host), (code, out, _) in zip(targets, results):
                up = code == 0 or bool(out)
                st = parse_status(out) if up else {}
                load = st.get("load", 0) / st.get("cpus", 1) * 100 if up else None
                total, avail = st.get("mem", (0, 0))
                mem = 100 - (avail * 100 // total) if total else None
                was = prev.get(host)
                if was and was["up"] != up:
                    reach_change[host] = (up, time.strftime("%H:%M:%S"))
                t = {}
                if was and up and was["up"]:
                    t["load"] = arrow(load, was["load"], 10)
                    t["mem"] = arrow(mem, was["mem"], 3)
                trends[host] = t
                prev[host] = {"up": up, "load": load, "mem": mem}
            frame = render_status(targets, results, trends)
            if reach_change:
                frame += "\n\n" + c(BOLD, "Changes while watching")
                for host, (back, when) in sorted(reach_change.items(), key=lambda kv: kv[1][1]):
                    frame += "\n  " + c(GREEN if back else RED, "↑ back " if back else "↓ down ") \
                        + c(BOLD, f"{host:<10}") + f" {when}"
            next_apt = int(SLOW_EVERY - (time.time() - slow_at)) // 60 + 1
            sys.stdout.write("\033[H\033[2J" + frame + "\n\n" + c(
                DIM, f"{time.strftime('%H:%M:%S')}  every {interval} s, Ctrl+C ends.  "
                     f"↑↓ = changed since the last round; updates refresh in ~{next_apt} min") + "\n")
            sys.stdout.flush()
            time.sleep(interval)
    except KeyboardInterrupt:
        print()
        return 0
    finally:
        for f in os.listdir(sockdir):
            subprocess.run(["ssh", "-o", f"ControlPath={sockdir}/{f}", "-O", "exit", "x"],
                           capture_output=True)
        shutil.rmtree(sockdir, ignore_errors=True)


def render_status(targets, results, trends=None):
    rows, attention, now = [], [], time.time()
    group_prev = None
    for (group, host), (code, out, err) in zip(targets, results):
        trend = (trends or {}).get(host, {})
        if group != group_prev:
            rows.append([c(BOLD, group)])
            group_prev = group
        if code != 0 and not out:
            rows.append(["  " + c(BOLD, host), c(RED, "unreachable")])
            attention.append((RED, host, "unreachable: " + ((err.strip().splitlines() or ["?"])[-1][:70])))
            continue
        st = parse_status(out)
        cpus = st.get("cpus", 1)
        load = st.get("load", 0) / cpus
        total, avail = st.get("mem", (0, 0))
        mem = 100 - (avail * 100 // total) if total else 0
        disks = sorted(st["disks"], reverse=True)
        worst = disks[0] if disks else (0, 0, "")
        disk = c(level(worst[0], 80, 90), f"{worst[0]:>3}%") + f" {worst[2]}"
        free_cell = c(DIM, f"{gib(worst[1]):>5} free")
        for pct, free, mnt in disks:
            if pct >= 90:
                attention.append((RED, host, f"{mnt} is {pct}% full, {gib(free)} free"))
            elif pct >= 80:
                attention.append((YELLOW, host, f"{mnt} is {pct}% full, {gib(free)} free"))
        if "updates" in st:
            n, sec, age = st["updates"]
            upd = (c(RED, f"{n:>3}") + c(RED, f"  {sec} security")) if sec else c(YELLOW if n else GREEN, f"{n:>3}")
            if sec:
                attention.append((RED, host, f"{sec} security update{'s' if sec > 1 else ''} waiting"))
            if age and now - age > 7 * 86400:
                upd += c(DIM, f"  (list {int((now - age) // 86400)}d old)")
        else:
            upd = c(DIM, "  -")
        if st.get("reboot"):
            attention.append((YELLOW, host, "reboot needed (after updates)"))
        rows.append([
            "  " + c(BOLD, host),
            human_uptime(st.get("up", 0)),
            c(level(load, 0.8, 1.5), f"{load * 100:>3.0f}%") + trend.get("load", "") + c(DIM, f" of {cpus} cores"),
            c(level(mem, 80, 90), f"{mem:>3}%") + trend.get("mem", "") + c(DIM, f" of {gib(total)}"),
            disk,
            free_cell,
            upd,
        ])
    lines = [table(rows, ["host", "up", "cpu load", "ram", "fullest disk", "", "updates"])]
    if attention:
        lines.append("\n" + c(BOLD, "Needs attention"))
        for color, host, text in sorted(attention, key=lambda a: (a[0] != RED, a[1])):
            lines.append(f"  {c(color, '●')} {c(BOLD, f'{host:<10}')} {text}")
    else:
        lines.append("\n" + c(GREEN, "● everything looks fine"))
    return "\n".join(lines)




# ---------------------------------------------------------------- disk

# Streams one sample per interval over a single SSH connection: the disks
# once (lsblk), then /proc/diskstats and df each round. Read-only.
DISK_PROBE = r"""
lsblk -Pno NAME,PKNAME,TYPE,FSTYPE,MOUNTPOINT 2>/dev/null | sed 's/^/L /'
while :; do
  echo "T $(cut -d' ' -f1 /proc/uptime)"
  cat /proc/diskstats
  df -Pk -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs 2>/dev/null |
    awk 'NR>1 {gsub("%","",$5); print "D", $1, $5, $4, $6}'
  echo E
  sleep %INTERVAL%
done
"""
WHOLE_DISK = re.compile(r"^(sd[a-z]+|vd[a-z]+|xvd[a-z]+|hd[a-z]+|nvme\d+n\d+|mmcblk\d+)$")


def parse_lsblk(lines):
    """lsblk -P lines -> (set of whole disks, {disk: [where...]})."""
    rows = [dict(re.findall(r'(\w+)="([^"]*)"', l)) for l in lines]
    parent = {r.get("NAME"): r.get("PKNAME", "") for r in rows}
    disks = {r["NAME"] for r in rows if r.get("TYPE") == "disk"}
    where = {d: [] for d in disks}
    for r in rows:
        label = r.get("MOUNTPOINT") or ("zfs" if r.get("FSTYPE") == "zfs_member" else
                                        "lvm" if r.get("FSTYPE") == "LVM2_member" else "")
        if not label:
            continue
        top, seen = r.get("NAME"), set()
        while parent.get(top) and top not in seen:
            seen.add(top)
            top = parent[top]
        if top in where and label not in where[top]:
            where[top].append(label)
    return disks, where


class DiskWatcher:
    """One SSH connection per host; keeps the newest computed rates."""

    def __init__(self, host, interval):
        import threading
        self.host, self.interval = host, interval
        self.rates, self.df, self.error, self.peak = None, {}, "", {}
        self.disks, self.where = set(), {}
        self.proc = subprocess.Popen(
            ["ssh", "-n", *SSH_OPTS, "-o", "ServerAliveInterval=15", "-o", "RequestTTY=no", host,
             DISK_PROBE.replace("%INTERVAL%", str(interval))],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        lsblk, prev, block, t = [], None, [], None
        for line in self.proc.stdout:
            tag, _, rest = line.rstrip("\n").partition(" ")
            if tag == "L":
                lsblk.append(rest)
            elif tag == "T":
                if lsblk and not self.disks:
                    self.disks, self.where = parse_lsblk(lsblk)
                t, block = float(rest or 0), []
            elif tag == "E":
                stats, df = {}, {}
                for l in block:
                    f = l.split()
                    if f[0] == "D" and len(f) >= 5:
                        df[f[4]] = (int(f[2]), int(f[3]), f[1])
                    elif len(f) >= 14 and (f[2] in self.disks if self.disks else WHOLE_DISK.match(f[2])):
                        stats[f[2]] = [int(x) for x in f[3:14]]
                self.df = df
                if prev and t > prev[0]:
                    self.rates = self._rates(prev[1], stats, t - prev[0])
                prev = (t, stats)
            else:
                block.append(line)
        err = self.proc.stderr.read().strip().splitlines()
        self.error = (err or ["connection closed"])[-1][:80]

    def _rates(self, old, new, dt):
        out = {}
        for d, n in new.items():
            o = old.get(d)
            if not o:
                continue
            # diskstats: reads, r-merged, r-sectors, r-ms, writes, w-merged,
            # w-sectors, w-ms, in-flight, io-ms, weighted-ms
            rd, wr = n[0] - o[0], n[4] - o[4]
            busy = min(100.0, (n[9] - o[9]) / (dt * 10))
            out[d] = {
                "rmb": (n[2] - o[2]) * 512 / dt / 1e6, "wmb": (n[6] - o[6]) * 512 / dt / 1e6,
                "riops": rd / dt, "wiops": wr / dt,
                "await": ((n[3] - o[3]) + (n[7] - o[7])) / (rd + wr) if rd + wr else 0.0,
                "busy": busy,
            }
            self.peak[d] = max(self.peak.get(d, 0.0), busy)
        return out

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()


def busy_bar(pct, width=16):
    filled = int(round(pct / 100 * width))
    return c(level(pct, 50, 90), "█" * filled) + c(DIM, "·" * (width - filled)) + f" {pct:>3.0f}%"


def disk_fill(watcher, disk):
    """Fullest filesystem on this disk (from df), e.g. '97%'."""
    best = None
    for mnt in watcher.where.get(disk, []):
        if mnt in watcher.df:
            pct = watcher.df[mnt][0]
            best = pct if best is None else max(best, pct)
    return c(level(best, 80, 90), f"{best}%") if best is not None else c(DIM, "-")


def render_disks(targets, watchers, interval):
    rows = []
    for _, host in targets:
        w = watchers[host]
        if w.rates is None:
            state = c(RED, "unreachable: " + w.error) if w.error else c(DIM, "measuring ...")
            rows.append([c(BOLD, host), state])
            continue
        rows.append([c(BOLD, host)])
        if not w.rates:
            rows.append(["", c(DIM, "no local disks (network shares only)")])
        for d in sorted(w.rates):
            r = w.rates[d]
            where = ", ".join(w.where.get(d, [])) or "-"
            if len(where) > 26:
                where = where[:25] + "…"
            idle = r["busy"] < 1 and r["rmb"] < 0.05 and r["wmb"] < 0.05
            fmt = (lambda x: c(DIM, x)) if idle else (lambda x: x)
            rows.append([
                "  " + fmt(d), fmt(where),
                fmt(f"{r['rmb']:7.1f}"), fmt(f"{r['wmb']:7.1f}"),
                fmt(f"{r['riops']:5.0f} / {r['wiops']:<5.0f}"),
                fmt(f"{r['await']:6.1f}"),
                busy_bar(r["busy"]), c(DIM, f"{w.peak.get(d, 0):>3.0f}%"),
                disk_fill(w, d),
            ])
    head = ["host / disk", "used for", "read MB/s", "write MB/s", "IOPS r / w", "wait ms",
            "busy", "peak", "full"]
    return table(rows, head)


def cmd_disk(args):
    interval, rest = 2, []
    while args:
        a = args.pop(0)
        if a in ("-i", "--interval", "-n") and args and args[0].isdigit():
            interval = max(1, int(args.pop(0)))
        elif a.startswith("-"):
            die(f"disk: unknown option {a}", 2)
        else:
            rest.append(a)
    targets = resolve_targets(",".join(rest) or "all")
    watchers = {h: DiskWatcher(h, interval) for _, h in targets}
    try:
        while True:
            time.sleep(interval)
            frame = render_disks(targets, watchers, interval)
            sys.stdout.write("\033[H\033[2J" + frame + "\n\n" + c(
                DIM, f"{time.strftime('%H:%M:%S')}  every {interval} s, Ctrl+C ends.  busy = share of "
                     "time the disk was working (100% = saturated); peak = highest since start; "
                     "full = fullest filesystem on it. Network shares (cifs/nfs) count on the host "
                     "that has the disk.") + "\n")
            sys.stdout.flush()
    except KeyboardInterrupt:
        print()
        return 0
    finally:
        for w in watchers.values():
            w.stop()


# ---------------------------------------------------------------- copy

COPY_STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")),
                          "devenv", "labcopy.tsv")
COPY_DIR = "$HOME/.local/state/devenv-labcopy"   # on the host that runs the job
SMB_FS = ("smb2", "cifs", "smb", "smbfs")


def sh_q(text):
    import shlex
    return shlex.quote(text)


LOCAL = "local"   # "this machine" as a copy end: local:/path or just /path


def split_spec(spec):
    if spec.startswith("/"):
        return LOCAL, spec.rstrip("/") or "/"
    host, sep, path = spec.partition(":")
    if not sep or not host or not path.startswith("/"):
        die(f"copy: '{spec}' is not HOST:/absolute/path (or local:/path, /path for this machine)", 2)
    return host, path.rstrip("/") or "/"


def where(host):
    return "this machine" if host == LOCAL else host


def run_on(host, script, timeout=30):
    """Run a sh script on HOST, or here for LOCAL; (code, stdout, stderr)."""
    if host != LOCAL:
        return ssh(host, script, timeout)
    try:
        p = subprocess.run(["sh", "-c", script], capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"


def ssh_target(host):
    """user, hostname, port as ssh resolves HOST here (no connection)."""
    out = subprocess.run(["ssh", "-G", host], capture_output=True, text=True).stdout
    cfg = {}
    for line in out.splitlines():
        k, _, v = line.partition(" ")
        cfg.setdefault(k, v)
    return cfg.get("user", ""), cfg.get("hostname", host), cfg.get("port", "22")


def known_key_lines(host):
    """Our known_hosts lines for HOST (stored under its name, HostKeyAlias)."""
    extra = ["-f", os.environ["DEVENV_SSH_KNOWN_HOSTS"]] if os.environ.get("DEVENV_SSH_KNOWN_HOSTS") else []
    out = subprocess.run(["ssh-keygen", "-F", host, *extra], capture_output=True, text=True).stdout
    return [f"{host} {l.split(None, 1)[1]}" for l in out.splitlines()
            if l.strip() and not l.startswith(("#", "@"))]


def probe_kv(out):
    kv = {}
    for line in out.splitlines():
        k, _, v = line.partition("=")
        kv.setdefault(k.strip(), v.strip())
    return kv


def human_bytes(n):
    n = float(n)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if n < 1024 or unit == "TB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} TB"


def rsync_opts(dest_fs):
    # Never --delete: the source stays; files already there with the same size
    # and time are skipped, so a second run resumes.
    opts = ["-rlt", "--partial", "--info=progress2", "--no-human-readable"]
    if dest_fs in SMB_FS:
        opts.append("--modify-window=2")     # SMB keeps times with 2 s steps
    else:
        opts.append("-p")                    # permissions where the target has them
    return opts


def copy_plan(src_host, src, dst_host, dst):
    """Read-only look at both sides. Returns a dict with what it found."""
    src_probe = f"""p={sh_q(src)}
[ -d "$p" ] || {{ echo missing=yes; exit 0; }}
echo "size=$(timeout 120 du -sb "$p" 2>/dev/null | cut -f1)"
echo "files=$(timeout 120 find "$p" -type f 2>/dev/null | wc -l)"
echo "rsync=$(command -v rsync)"
"""
    dst_probe = f"""p={sh_q(dst)}; q="$p"
while [ ! -d "$q" ]; do q=$(dirname "$q"); done
[ -d "$p" ] && echo exists=yes
echo "parent=$q"
echo "free=$(df -Pk "$q" | awk 'NR==2 {{print $4}}')"
echo "fs=$(stat -f -c %T "$q")"
[ -w "$q" ] && echo writable=yes
[ -d "$p" ] && echo "have=$(timeout 120 du -sb "$p" 2>/dev/null | cut -f1)"
echo "rsync=$(command -v rsync)"
"""
    with ThreadPoolExecutor(2) as pool:
        fs_ = pool.submit(run_on, src_host, src_probe, 300)
        fd_ = pool.submit(run_on, dst_host, dst_probe, 300)
        (cs, outs, errs), (cd, outd, errd) = fs_.result(), fd_.result()
    if cs != 0 and not outs:
        die(f"copy: no SSH login to {src_host}: {(errs.strip().splitlines() or ['?'])[-1]}")
    if cd != 0 and not outd:
        die(f"copy: no SSH login to {dst_host}: {(errd.strip().splitlines() or ['?'])[-1]}")
    return probe_kv(outs), probe_kv(outd)


def copy_load():
    try:
        with open(COPY_STATE) as f:
            return [l.rstrip("\n").split("\t") for l in f if l.count("\t") >= 4]
    except OSError:
        return []


def copy_save(rows):
    os.makedirs(os.path.dirname(COPY_STATE), exist_ok=True)
    with open(COPY_STATE, "w") as f:
        for r in rows:
            f.write("\t".join(r) + "\n")


def copy_start(args):
    yes = False
    specs = []
    for a in args:
        if a in ("-y", "--yes"):
            yes = True
        elif a.startswith("-"):
            die(f"copy: unknown option {a}", 2)
        else:
            specs.append(a)
    if not specs:
        specs = copy_guided()
        if not specs:
            return 0
    if len(specs) != 2:
        die("usage: copy HOST:/SRC HOST:/DEST [-y]   e.g. copy immich:/mnt/hdd/filme immich:/mnt/ugreen-nas/filme\n"
            "       (local:/path or /path = this machine; no arguments = guided)", 2)
    (src_host, src), (dst_host, dst) = split_spec(specs[0]), split_spec(specs[1])
    known = {h for _, h in nt.ssh_hosts()}
    for h in (src_host, dst_host):
        if h != LOCAL and h not in known:
            die(f"copy: '{h}' is not in ~/.ssh/config.d (sshz add)")
    same = src_host == dst_host
    if same and (dst == src or dst.startswith(src + "/")):
        die("copy: the target is inside the source")

    local = LOCAL in (src_host, dst_host)
    print(c(DIM, f"looking at {where(src_host)}:{src} and {where(dst_host)}:{dst} (read-only) ..."))
    ps, pd = copy_plan(src_host, src, dst_host, dst)
    if ps.get("missing"):
        die(f"copy: {where(src_host)}:{src} does not exist")
    problems = []
    if not ps.get("rsync"):
        problems.append(f"rsync is missing on {where(src_host)}")
    if not same and not pd.get("rsync"):
        problems.append(f"rsync is missing on {where(dst_host)}")
    if not pd.get("writable"):
        problems.append(f"{where(dst_host)}: {pd.get('parent', dst)} is not writable"
                        + ("" if dst_host == LOCAL else " for the SSH user"))
    size = int(ps["size"]) if ps.get("size", "").isdigit() else None
    have = int(pd["have"]) if pd.get("have", "").isdigit() else 0
    free = int(pd["free"]) * 1024 if pd.get("free", "").isdigit() else None
    if size is not None and free is not None and size - have > free:
        problems.append(f"not enough space on {where(dst_host)}: needs up to {human_bytes(size - have)}, "
                        f"{human_bytes(free)} free")
    if not same and not local:
        lines = known_key_lines(dst_host)
        if not lines:
            problems.append(f"no known host key for {dst_host} here (connect once: sshz {dst_host})")
        agent = subprocess.run(["ssh-add", "-l"], capture_output=True, text=True)
        if agent.returncode != 0:
            problems.append("no SSH agent with your key here (ssh-add ~/.ssh/id_homelab): "
                            f"{src_host} logs in to {dst_host} with it, forwarded once")

    fs = pd.get("fs", "?")
    if local:
        route = (f"{where(src_host)} → {where(dst_host)}" +
                 ("" if same else " (the data goes through this machine; runs here, Ctrl+C stops)"))
    elif same:
        route = f"on {src_host} itself (both paths are there)"
    else:
        route = f"{src_host} → {dst_host} directly over SSH (your key is forwarded once for the login)"
    print()
    print(table([
        ["from", f"{where(src_host)}:{src}/", c(DIM, f"{human_bytes(size) if size is not None else 'size unknown (slow to count)'}"
                                              f", {ps.get('files', '?')} files")],
        ["to", f"{where(dst_host)}:{dst}/", c(DIM, ("exists, " + human_bytes(have) + " there already") if pd.get("exists")
                                        else "will be created")],
        ["target", f"{fs}" + (" (network share: no owners/permissions)" if fs in SMB_FS else ""),
         c(DIM, f"{human_bytes(free)} free" if free is not None else "")],
        ["route", route, ""],
        ["mode", "copy; nothing is deleted; files already there are skipped (resume)", ""],
    ]))
    if problems:
        print()
        for p_ in problems:
            print(f"  {c(RED, '●')} {p_}")
        return 1
    if not yes and not confirm(f"\nstart the copy{'' if local else ' on ' + src_host}?"):
        print("nothing started")
        return 0
    if local:
        return copy_local(src_host, src, dst_host, dst, fs)

    job = time.strftime("%Y%m%d-%H%M%S") + "-" + os.urandom(2).hex()
    user, hostname, port = ssh_target(dst_host)
    target = f"{src.rstrip('/')}/" if src != "/" else "/"
    if same:
        dest_arg = sh_q(dst + "/")
        e_opt = ""
        master = ""
        master_exit = ""
        known_file = ""
    else:
        dest_arg = sh_q(f"{user + '@' if user else ''}{hostname}:{dst}/")
        ssh_common = (f"-o BatchMode=yes -o StrictHostKeyChecking=yes -o HostKeyAlias={sh_q(dst_host)} "
                      f"-o UserKnownHostsFile=\"$J/known_hosts\" -p {sh_q(port)}")
        known_file = "cat > known_hosts <<'DEVENV_KNOWN'\n" + "\n".join(known_key_lines(dst_host)) + "\nDEVENV_KNOWN\n"
        # The master logs in with the forwarded key and stays up on its own;
        # rsync's ssh reuses it, so the copy does not need this session.
        master = (f"ssh -M -S \"$J/ctl\" -fN -o ControlPersist=yes {ssh_common} "
                  f"{sh_q((user + '@' if user else '') + hostname)} || "
                  f"{{ echo 'labcopy: {src_host} cannot log in to {dst_host}' >&2; exit 3; }}\n")
        e_opt = f"-e \"ssh -S $J/ctl {ssh_common}\""
        master_exit = f"ssh -S \"$J/ctl\" -O exit x >/dev/null 2>&1\n"
        if dst_host and "mkdir" not in e_opt:
            pass
    mkdir_dest = (f"mkdir -p {sh_q(dst)}" if same else
                  f"ssh -S \"$J/ctl\" {ssh_common} {sh_q((user + '@' if user else '') + hostname)} "
                  f"mkdir -p {sh_q(sh_q(dst))}")
    opts = " ".join(rsync_opts(fs))
    run_sh = f"""#!/bin/sh
J="$(cd "$(dirname "$0")" && pwd)"
cd "$J"
echo $$ > pid
{mkdir_dest} 2>>error.log
rsync {opts} {e_opt} {sh_q(target)} {dest_arg} >progress.log 2>>error.log
echo $? > exit
{master_exit}"""
    launcher = f"""set -e
J="{COPY_DIR}/{job}"
mkdir -p "$J"
cd "$J"
{known_file}cat > run.sh <<'DEVENV_RUN'
{run_sh}
DEVENV_RUN
printf '%s\\n' {sh_q(f"{src_host}:{src}")} {sh_q(f"{dst_host}:{dst}")} > info
{master}setsid nohup sh "$J/run.sh" >/dev/null 2>&1 </dev/null &
echo started
"""
    cmd = ["ssh", "-n", *SSH_OPTS] + ([] if same else ["-A"]) + [src_host, launcher]
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    if "started" not in p.stdout:
        die(f"copy: could not start on {src_host}: {(p.stderr.strip().splitlines() or ['?'])[-1]}")
    rows = copy_load()
    rows.append([job, src_host, f"{src_host}:{src}", f"{dst_host}:{dst}", time.strftime("%Y-%m-%d %H:%M")])
    copy_save(rows)
    print(c(GREEN, f"started: job {job} on {src_host}") +
          c(DIM, "  (runs on there; laptop may sleep).  labcopy status [--watch] · labcopy log "
                 f"{job} · labcopy stop {job}"))
    return 0


def copy_local(src_host, src, dst_host, dst, fs):
    """A copy with this machine on one side: rsync runs here, in the foreground."""
    if dst_host == LOCAL:
        os.makedirs(dst, exist_ok=True)
    else:
        code, _, err = ssh(dst_host, f"mkdir -p {sh_q(dst)}")
        if code != 0:
            die(f"copy: cannot create {dst} on {dst_host}: {err.strip()[-100:]}")
    src_arg = (src.rstrip("/") + "/") if src_host == LOCAL else f"{src_host}:{src.rstrip('/')}/"
    dst_arg = dst + "/" if dst_host == LOCAL else f"{dst_host}:{dst}/"
    # progress2 with human units here: this is for reading, not parsing
    opts = [o for o in rsync_opts(fs) if o != "--no-human-readable"] + ["--human-readable"]
    try:
        rc = subprocess.run(["rsync", *opts, src_arg, dst_arg]).returncode
    except KeyboardInterrupt:
        print(c(YELLOW, "\nstopped. The same labcopy again resumes (files already there are skipped)."))
        return 130
    print(c(GREEN, "done") if rc == 0 else c(RED, f"rsync ended with {rc}; the same labcopy again resumes"))
    return rc


# ---------------------------------------------------------------- guided copy

# Folder browser: one listing per step (the folder's subfolders), over one SSH
# master per host. Read-only.
LIST_ONE = r"""cd -- %PATH% 2>/dev/null || exit 3
pwd
find . -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sed 's|^\./||' | LC_ALL=C sort
"""
# "search below here": every folder up to 5 levels down, hidden ones left out.
LIST_DEEP = r"""timeout 20 find %PATH% -mindepth 1 -maxdepth 5 -type d -not -path '*/.*' 2>/dev/null | head -n 30000"""

USE, UP, DEEP = "✔ use this folder", "..", "⌕ search below here"


def fzf_pick(lines, prompt, header, preview=None, query_ok=False, expect=(), query=""):
    """fzf on LINES (shown up to a tab, see --with-nth). Returns (key, line,
    query): line is None when cancelled or, with query_ok, nothing matched."""
    cmd = ["fzf", "--prompt", prompt, "--header", header, "--height", "80%", "--reverse",
           "--no-multi", "--ansi", "--delimiter", "\t", "--with-nth", "1", "--query", query]
    if query_ok:
        # Alt+Enter takes the typed text even when it matches a listed folder
        cmd += ["--print-query", "--bind", "alt-enter:print-query"]
    if expect:
        cmd += ["--expect", ",".join(expect)]
    if preview:
        cmd += ["--preview", preview, "--preview-window", "right,45%,border-left"]
    p = subprocess.run(cmd, input="\n".join(lines) + "\n", capture_output=True, text=True)
    out = p.stdout.split("\n")
    typed = out.pop(0) if query_ok and out else ""
    key = out.pop(0) if expect and out else ""
    line = out[0] if p.returncode == 0 and out and out[0] else None
    if p.returncode not in (0, 1):
        return None, None, None          # Esc / Ctrl+C
    return key, line, typed


def guided_host(prompt, header):
    hosts = nt.ssh_hosts()
    lines = [f"{LOCAL:<12} this machine"] + [f"{h:<12} {g}" for g, h in hosts]
    _, pick, _ = fzf_pick(lines, prompt, header)
    return pick.split()[0] if pick else None


class Browser:
    """Runs the listing scripts here or on a host (through one SSH master)."""

    def __init__(self, host, ctl):
        self.host, self.ctl = host, ctl

    def run(self, script, timeout=60):
        if self.host == LOCAL:
            return run_on(LOCAL, script, timeout)[1]
        p = subprocess.run(["ssh", "-n", *SSH_OPTS, "-o", "ControlMaster=auto", "-o", f"ControlPath={self.ctl}",
                            "-o", "ControlPersist=120", self.host, script],
                           capture_output=True, text=True, timeout=timeout + 30)
        return p.stdout

    def preview(self):
        if self.host == LOCAL:
            return "ls -lah --group-directories-first -- {2} 2>/dev/null | head -60"
        # fzf quotes {2} for the local shell; this helper quotes it again for
        # the remote one.
        helper = os.path.join(os.path.dirname(self.ctl), "preview.sh")
        with open(helper, "w") as f:
            f.write("#!/bin/sh\n"
                    "p=$(printf '%s' \"$1\" | sed \"s/'/'\\\\\\\\''/g\")\n"
                    f"exec ssh -o ControlPath={sh_q(self.ctl)} -o BatchMode=yes {sh_q(self.host)} "
                    "\"ls -lah --group-directories-first -- '$p' 2>/dev/null | head -60\"\n")
        return f"sh {sh_q(helper)} {{2}}"

    def listing(self, path):
        """(real path, subfolders) or (None, [])."""
        out = self.run(LIST_ONE.replace("%PATH%", sh_q(path)) if path else
                       LIST_ONE.replace("cd -- %PATH% 2>/dev/null", "cd"))
        lines = out.splitlines()
        if not lines or not lines[0].startswith("/"):
            return None, []
        subs = lines[1:]
        return lines[0], [d for d in subs if not d.startswith(".")] + [d for d in subs if d.startswith(".")]


NEW = "＋ new folder here"


def ask_name(cur):
    """Name of a new folder inside CUR, typed on the terminal; None = cancel."""
    try:
        name = input(f"new folder in {cur}  (name or a/b, empty = back): ").strip().strip("/")
    except EOFError:
        return None
    if not name or any(part in ("", ".", "..") for part in name.split("/")):
        return None
    return os.path.normpath(f"{cur.rstrip('/')}/{name}")


def guided_dir(host, ctl, prompt, header, allow_new):
    """Browse folders on HOST. Returns the chosen folder, None when cancelled.
    With allow_new (the target), new folders can be added; they exist only
    here until the copy creates them (mkdir -p), so cancelling leaves none."""
    b = Browser(host, ctl)
    print(c(DIM, f"connecting to {where(host)} ..."), file=sys.stderr)
    cur, subs = b.listing(None)
    if cur is None:
        die(f"copy: cannot list folders on {where(host)}")
    planned = set()                       # new folders, not created yet
    query = ""
    keys_help = "Enter/→ open · ←/.. up · type /path to jump"

    def go(path):
        nonlocal cur, subs
        path = os.path.normpath(path)
        if path in planned:
            cur, subs = path, []
            return True
        real, s2 = b.listing(path)
        if real is None:
            return False
        cur, subs = real, s2
        return True

    while True:
        new_here = sorted(os.path.basename(p) for p in planned if os.path.dirname(p) == cur)
        mark = c(YELLOW, "  (new: created when the copy starts)") if cur in planned else ""
        lines = [f"{USE}  {cur}{mark}\t{cur}", f"{UP}\t{os.path.dirname(cur) or '/'}"]
        if allow_new:
            lines.append(f"{NEW}\t{cur}")
        if cur not in planned:
            lines.append(f"{DEEP}\t{cur}")
        lines += [f"{d}/  " + c(YELLOW, "(new)") + f"\t{cur.rstrip('/')}/{d}" for d in new_here]
        lines += [f"{d}/\t{cur.rstrip('/')}/{d}" for d in subs if d not in new_here]
        key, line, typed = fzf_pick(lines, prompt, f"{header}\n{keys_help}", b.preview(),
                                    query_ok=True, expect=("left", "right"), query=query)
        query = ""
        if key is None and line is None and typed is None:
            return None
        if key == "left":
            if typed:                      # ← moved the cursor in the query: keep it
                query = typed
            else:
                go(os.path.dirname(cur) or "/")
            continue
        if line is None:
            if not typed:
                return None
            path = typed if typed.startswith("/") else f"{cur.rstrip('/')}/{typed}"
            if not go(path):
                if allow_new:              # a path that does not exist yet: plan it
                    planned.add(os.path.normpath(path))
                    go(path)
                else:
                    query = typed
            continue
        label, _, full = line.partition("\t")
        if label.startswith(USE) and key != "right":
            return cur
        if label.startswith(NEW):
            name = ask_name(cur)
            if name:
                planned.add(name)
                go(name)
            continue
        if label.startswith(DEEP):
            print(c(DIM, f"searching below {cur} ..."), file=sys.stderr)
            found = [f"{d}\t{d}" for d in b.run(LIST_DEEP.replace("%PATH%", sh_q(cur)), 30).splitlines() if d]
            if found:
                _, pick, _ = fzf_pick(found, prompt, f"folders below {cur}: Enter opens it", b.preview())
                if pick:
                    go(pick.partition("\t")[2])
            continue
        go(full)


def copy_guided():
    """Pick source and target with fzf; returns [SRC, DEST] specs or None."""
    if not (sys.stdin.isatty() and shutil.which("fzf")):
        die("copy: the guided mode needs a terminal and fzf; or: copy HOST:/SRC HOST:/DEST", 2)
    # short folder: a unix socket path may not exceed ~100 bytes
    ctl_dir = tempfile.mkdtemp(prefix="lc-", dir="/tmp" if os.path.isdir("/tmp") else None)
    ctl = os.path.join(ctl_dir, "%C")
    try:
        src_host = guided_host("from> ", "1/4  copy FROM which machine?  (type to search, Enter picks)")
        if not src_host:
            return None
        src = guided_dir(src_host, ctl, f"{where(src_host)}:from> ",
                         "2/4  which FOLDER?  (type to search; preview right)", False)
        if not src:
            return None
        dst_host = guided_host("to> ", f"3/4  copy {src} TO which machine?")
        if not dst_host:
            return None
        base = os.path.basename(src.rstrip("/")) or "root"
        picked = guided_dir(dst_host, ctl, f"{where(dst_host)}:into> ",
                            f"4/4  INTO which folder? '{base}' goes inside it", True)
        if not picked:
            return None
        dst = picked if os.path.basename(picked) == base else f"{picked.rstrip('/')}/{base}"
        answer = input(f"target folder: {where(dst_host)}:{dst}   Enter = ok, or type another path: ").strip()
        if answer:
            if not answer.startswith("/"):
                die("copy: the path must start with /", 2)
            dst = answer.rstrip("/")
        spec = (lambda h, pth: pth if h == LOCAL else f"{h}:{pth}")
        show = (lambda h, pth: sh_q(spec(h, pth)))
        print(c(DIM, f"(next time without asking: labcopy {show(src_host, src)} {show(dst_host, dst)})"))
        return [spec(src_host, src), spec(dst_host, dst)]
    finally:
        for f in os.listdir(ctl_dir):
            subprocess.run(["ssh", "-o", f"ControlPath={os.path.join(ctl_dir, f)}", "-O", "exit", "x"],
                           capture_output=True)
        shutil.rmtree(ctl_dir, ignore_errors=True)


COPY_STATUS = r"""J="%DIR%/%JOB%"
[ -d "$J" ] || { echo state=gone; exit 0; }
if [ -f "$J/exit" ]; then echo "state=done"; echo "exit=$(cat "$J/exit")"
elif kill -0 "$(cat "$J/pid" 2>/dev/null)" 2>/dev/null; then echo state=running
else echo state=dead; fi
echo "progress=$(tail -c 600 "$J/progress.log" 2>/dev/null | tr '\r' '\n' | grep . | tail -n1)"
echo "error=$(grep -v '^$' "$J/error.log" 2>/dev/null | tail -n1)"
"""


def parse_progress(line):
    """rsync --info=progress2: '  123456789  45%   12.34MB/s    0:12:34 (xfr#5, ...)'."""
    # newer rsync writes "5000003B 100% 993447000B/s" with --no-human-readable
    m = re.match(r"\s*([\d,]+)B?\s+(\d+)%\s+(\S+)\s+(\d+:\d+:\d+)", line or "")
    if not m:
        return None
    speed = m.group(3)
    num = re.match(r"^([\d,.]+)B?/s$", speed)
    if num:
        speed = human_bytes(float(num.group(1).replace(",", ""))) + "/s"
    return int(m.group(1).replace(",", "")), int(m.group(2)), speed, m.group(4)


def copy_status(args):
    watch = "--watch" in args or "-w" in args
    rows = copy_load()
    if not rows:
        print("no copies started from here (labcopy HOST:SRC HOST:DEST)")
        return 0
    while True:
        def probe(r):
            script = COPY_STATUS.replace("%DIR%", COPY_DIR).replace("%JOB%", r[0])
            code, out, err = ssh(r[1], script, 30)
            return probe_kv(out) if (code == 0 or out) else {"state": "unreachable", "error": err.strip()[-80:]}
        with ThreadPoolExecutor(8) as pool:
            states = list(pool.map(probe, rows))
        table_rows = []
        for r, st in zip(rows, states):
            state = st.get("state", "?")
            prog = parse_progress(st.get("progress", ""))
            if state == "done":
                ok = st.get("exit") == "0"
                label = c(GREEN, "done") if ok else c(RED, f"failed (rsync {st.get('exit')})")
            elif state == "running":
                label = c(YELLOW, "running")
            elif state == "dead":
                label = c(RED, "stopped") + c(DIM, " (run labcopy again to resume)")
            else:
                label = c(DIM, state)
            if prog and state == "done" and prog[0] == 0 and st.get("exit") == "0":
                detail = c(DIM, "nothing new to copy: everything was there already")
            elif prog:
                done_b, pct, speed, eta = prog
                bar_w = 20
                fill = int(pct / 100 * bar_w)
                bar = c(GREEN, "█" * fill) + c(DIM, "·" * (bar_w - fill))
                detail = (f"{bar} {pct:>3}%  {human_bytes(done_b)}" +
                          (f"  {speed}  eta {eta}" if state == "running" else ""))
            else:
                detail = c(DIM, "preparing (building the file list) ..." if state == "running" else "")
            table_rows.append([r[0], label, f"{r[2]} → {r[3]}", detail])
            if st.get("error") and state != "running" and st.get("exit") != "0":
                table_rows.append(["", "", c(RED, st["error"][:100]), ""])
        frame = table(table_rows, ["job", "state", "copy", "progress"])
        if not watch:
            print(frame)
            print(c(DIM, "\nprogress counts the whole transfer; eta is rsync's estimate."))
            return 0
        sys.stdout.write("\033[H\033[2J" + frame + "\n\n" +
                         c(DIM, f"{time.strftime('%H:%M:%S')}  every 5 s, Ctrl+C ends (the copies go on)") + "\n")
        sys.stdout.flush()
        try:
            time.sleep(5)
        except KeyboardInterrupt:
            print()
            return 0


def copy_find(job):
    for r in copy_load():
        if r[0] == job:
            return r
    die(f"copy: no job '{job}' (labcopy status)")


def copy_cmd(args):
    if not args:
        return copy_start([])
    sub = args[0]
    if sub == "status":
        return copy_status(args[1:])
    if sub in ("log", "stop", "forget"):
        if len(args) < 2:
            die(f"usage: copy {sub} ID", 2)
        r = copy_find(args[1])
        j = f"{COPY_DIR}/{r[0]}"
        if sub == "log":
            code, out, err = ssh(r[1], f'J="{j}"; echo "== errors"; tail -n 20 "$J/error.log" 2>/dev/null; '
                                       f'echo "== progress"; tail -c 400 "$J/progress.log" 2>/dev/null | '
                                       f"tr '\\r' '\\n' | grep . | tail -n 3")
            print(out or err)
            return 0
        if sub == "stop":
            if "-y" not in args and "--yes" not in args and not confirm(f"stop job {r[0]} on {r[1]} (run labcopy again later to resume)?"):
                return 0
            code, out, err = ssh(r[1], f'J="{j}"; kill -TERM -- -"$(cat "$J/pid")" 2>/dev/null; '
                                       f'ssh -S "$J/ctl" -O exit x >/dev/null 2>&1; echo stopped')
            print(out.strip() or err.strip())
            return 0
        # forget: drop from the list; the job folder on the host goes too
        ssh(r[1], f'J="{j}"; [ -f "$J/exit" ] || ! kill -0 "$(cat "$J/pid" 2>/dev/null)" 2>/dev/null '
                  f'&& rm -rf "$J"')
        copy_save([x for x in copy_load() if x[0] != r[0]])
        print(f"job {r[0]} forgotten")
        return 0
    return copy_start(args)


# ---------------------------------------------------------------- run

def confirm(question):
    try:
        with open("/dev/tty") as tty:
            sys.stderr.write(f"{question} [y/N] ")
            sys.stderr.flush()
            return tty.readline().strip().lower() in ("y", "yes", "j", "ja")
    except OSError:
        return False


def cmd_run(args):
    yes, timeout = False, 60
    while args and args[0].startswith("-"):
        a = args.pop(0)
        if a in ("-y", "--yes"):
            yes = True
        elif a == "--timeout" and args:
            timeout = int(args.pop(0))
        else:
            die(f"run: unknown option {a}", 2)
    if len(args) < 2:
        die("usage: run [-y] [--timeout S] TARGET COMMAND   e.g. run Server-Felix 'df -h /'", 2)
    targets = resolve_targets(args[0])
    command = " ".join(args[1:])
    print(c(BOLD, "command  ") + command, file=sys.stderr)
    print(c(BOLD, "on       ") + ", ".join(h for _, h in targets), file=sys.stderr)
    if not yes and not confirm(f"run it on {len(targets)} host(s)?"):
        print("aborted", file=sys.stderr)
        return 1

    def one(gh):
        start = time.time()
        code, out, err = ssh(gh[1], command, timeout=timeout)
        return code, out, err, time.time() - start

    with ThreadPoolExecutor(16) as pool:
        results = list(pool.map(one, targets))
    failed = 0
    for (_, host), (code, out, err, took) in zip(targets, results):
        mark = c(GREEN, "ok") if code == 0 else c(RED, f"exit {code}")
        failed += code != 0
        print(f"\n{c(BOLD, host)}  {mark}  {c(DIM, f'{took:.1f} s')}")
        for line in (out + err).rstrip("\n").splitlines():
            print("  " + line)
    print(c(DIM, f"\n{len(targets) - failed} ok, {failed} failed"))
    return 1 if failed else 0


# ---------------------------------------------------------------- certs

CERTS_FILE = os.path.join(CONFIG_DIR, "certs.txt")
TLS_PORTS = (443, 8006, 8007, 8443, 9443)


def cert_targets():
    extra = []
    try:
        with open(CERTS_FILE, encoding="utf-8") as fh:
            extra = [l.strip() for l in fh if l.strip() and not l.startswith("#")]
    except OSError:
        pass
    return extra


def split_target(t):
    host, _, port = t.rpartition(":") if re.search(r":\d+$", t) else (t, "", "443")
    return host, int(port)


def port_open(host, port):
    try:
        with socket.create_connection((host, port), timeout=1.5):
            return True
    except OSError:
        return False


def cert_info(host, port, sni):
    """(days_left, subject, issuer, trusted, error)."""
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    try:
        with socket.create_connection((host, port), timeout=4) as sock:
            with ctx.wrap_socket(sock, server_hostname=sni) as tls:
                der = tls.getpeercert(binary_form=True)
    except (OSError, ssl.SSLError) as e:
        return None, "", "", False, str(e)[:60]
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as fh:
        fh.write(ssl.DER_cert_to_PEM_cert(der))
        path = fh.name
    try:
        info = ssl._ssl._test_decode_cert(path)  # stdlib decoder; no extra packages
    finally:
        os.unlink(path)
    end = datetime.datetime.strptime(info["notAfter"], "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
    days = (end - datetime.datetime.now(datetime.timezone.utc)).days
    name = lambda field: ", ".join(v for rdn in info.get(field, ()) for k, v in rdn if k in ("commonName", "organizationName"))
    trusted = False
    if sni:
        try:
            with socket.create_connection((host, port), timeout=4) as sock:
                with ssl.create_default_context().wrap_socket(sock, server_hostname=sni):
                    trusted = True
        except (OSError, ssl.SSLError):
            trusted = False
    return days, name("subject"), name("issuer"), trusted, ""


def cmd_certs(args):
    if args and args[0] in ("add", "rm"):
        if len(args) != 2:
            die(f"usage: certs {args[0]} HOST[:PORT]", 2)
        items = cert_targets()
        if args[0] == "add" and args[1] not in items:
            items.append(args[1])
        elif args[0] == "rm":
            if args[1] not in items:
                die(f"{args[1]} is not in the list")
            items.remove(args[1])
        os.makedirs(CONFIG_DIR, exist_ok=True)
        with open(CERTS_FILE, "w", encoding="utf-8") as fh:
            fh.write("# certs add HOST[:PORT] - names to check (your domains)\n" + "".join(i + "\n" for i in items))
        print(f"{args[0]} {args[1]}  ({CERTS_FILE})")
        return 0
    if args and args[0] == "list":
        for t in cert_targets():
            print(t)
        return 0
    checks = []  # (label, host, port, sni)
    for t in cert_targets():
        host, port = split_target(t)
        checks.append((f"{host}:{port}", host, port, host))
    hosts = nt.ssh_hosts()
    with ThreadPoolExecutor(32) as pool:
        resolved = dict(zip([h for _, h in hosts], pool.map(nt.ssh_resolve, [h for _, h in hosts])))
        probes = [(h, resolved[h]["ip"], p) for _, h in hosts if resolved[h]["ip"] for p in TLS_PORTS]
        opened = list(pool.map(lambda x: port_open(x[1], x[2]), probes))
    for (h, ip, p), ok in zip(probes, opened):
        if ok:
            checks.append((f"{h}:{p}", ip, p, None))
    if not checks:
        print("nothing to check: no TLS ports open on your hosts; add your domains: certs add cloud.example.org")
        return 0
    with ThreadPoolExecutor(16) as pool:
        infos = list(pool.map(lambda x: cert_info(x[1], x[2], x[3]), checks))
    rows = []
    for (label, _, _, sni), (days, subj, issuer, trusted, err) in zip(checks, infos):
        if days is None:
            if not sni and ("UNRECOGNIZED_NAME" in err or "HANDSHAKE" in err.upper()):
                rows.append([c(BOLD, label), c(DIM, "-"), c(DIM, "by IP"), "",
                             c(DIM, "answers only for a name (reverse proxy): certs add YOUR.DOMAIN")])
            else:
                rows.append([c(BOLD, label), c(RED, "no TLS"), "", "", c(DIM, err)])
            continue
        left = c(RED if days < 7 else YELLOW if days < 21 else GREEN, f"{days} days")
        trust = (c(GREEN, "trusted") if trusted else c(YELLOW, "not trusted")) if sni else c(DIM, "by IP")
        self_signed = subj and subj == issuer
        rows.append([c(BOLD, label), left, trust, subj, c(DIM, "self-signed" if self_signed else issuer)])
    print(table(rows, ["where", "expires in", "chain", "for", "issued by"]))
    print(c(DIM, "\nread-only. Hosts by IP: the TLS ports of your SSH hosts (no name, so no trust check);"
                 "\nyour domains (certs add NAME) are checked with name and chain."))
    return 0


# ---------------------------------------------------------------- fwd

WEB = {8006: "https", 8007: "https", 443: "https", 8443: "https", 9443: "https"}


def free_port(want):
    for port in [want] + list(range(max(want, 1024), max(want, 1024) + 50)) + [0]:
        try:
            with socket.socket() as s:
                s.bind(("127.0.0.1", port))
                return s.getsockname()[1]
        except OSError:
            continue
    return 0


def web_probe(host, port, timeout=2.0):
    """(scheme, status, title) if HOST:PORT answers HTTP(S), else None.
    One plain GET /; nothing is changed."""
    def get(sock):
        sock.settimeout(timeout)
        sock.sendall(f"GET / HTTP/1.0\r\nHost: {host}\r\nUser-Agent: devenv-fwd\r\n\r\n".encode())
        data = b""
        while len(data) < 65536:
            chunk = sock.recv(8192)
            if not chunk:
                break
            data += chunk
        return data
    for scheme in ("https", "http"):
        try:
            raw = socket.create_connection((host, port), timeout=timeout)
            if scheme == "https":
                ctx = ssl.create_default_context()
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
                raw = ctx.wrap_socket(raw, server_hostname=None)
            with raw:
                data = get(raw)
        except (OSError, ssl.SSLError):
            continue
        m = re.match(rb"HTTP/\d(?:\.\d)? (\d{3})", data)
        if not m:
            continue
        t = re.search(rb"<title[^>]*>([^<]{1,80})", data, re.I)
        title = t.group(1).decode("utf-8", "replace").strip() if t else ""
        return scheme, int(m.group(1)), title
    return None


def open_browser(url):
    if os.environ.get("DEVENV_NO_BROWSER"):
        return False
    # In a box the host decides (its default browser), not the box.
    cmds = (["xdg-open", url], ["distrobox-host-exec", "xdg-open", url])
    if os.environ.get("CONTAINER_ID") and shutil.which("distrobox-host-exec"):
        cmds = cmds[::-1]
    for cmd in cmds:
        if shutil.which(cmd[0]):
            try:
                subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                return True
            except OSError:
                continue
    return False


def pick_port(host):
    svc = nt.services_probe(host)
    if not svc:
        die(f"cannot reach {host} (sshz {host} first)")
    ip = nt.ssh_resolve(host)["ip"] or host
    by_container = {}
    for ct in svc["containers"]:
        for label in ct["ports"]:
            if label.isdigit():
                by_container.setdefault(int(label), ct["name"])
    ports = sorted(p for p in svc["ports"] if p != 22)
    if not ports:
        die(f"{host} listens on no TCP port besides ssh")
    print(c(DIM, f"checking which ports of {host} are web pages ..."), file=sys.stderr)
    with ThreadPoolExecutor(16) as pool:
        webs = list(pool.map(lambda p: None if svc["ports"][p]["local"] else web_probe(ip, p), ports))
    items = []
    for p, web in zip(ports, webs):
        e = svc["ports"][p]
        name = by_container.get(p) or nt.port_name(p) or ",".join(sorted(e["procs"]))
        if web:
            scheme, code, title = web
            kind = f"web {scheme} {code}" + (f"  {title}" if title else "")
        elif e["local"]:
            kind = "local only"
        else:
            kind = "no web page"
        items.append((0 if web and web[1] < 400 else 1 if web else 2, f"{p:<6} {name:<26} {kind}"))
    items = [it for _, it in sorted(items, key=lambda x: (x[0], int(x[1].split()[0])))]
    if shutil.which("fzf") and sys.stdin.isatty():
        p = subprocess.run(["fzf", "--prompt", f"{host} port> ", "--height", "40%", "--reverse",
                            "--header", "web pages first; 4xx = answers, but not at /"],
                           input="\n".join(items), stdout=subprocess.PIPE, text=True)
        choice = p.stdout.strip()
    else:
        for i, it in enumerate(items, 1):
            print(f"  {i:>2}  {it}", file=sys.stderr)
        try:
            with open("/dev/tty") as tty:
                sys.stderr.write("number: ")
                sys.stderr.flush()
                n = int(tty.readline().strip())
            choice = items[n - 1]
        except (OSError, ValueError, IndexError):
            choice = ""
    if not choice:
        die("no port chosen")
    return int(choice.split()[0])


def cmd_fwd(args):
    if not args:
        die("usage: fwd HOST [PORT | TARGET:PORT] [LOCAL_PORT]   (no PORT: pick from what HOST listens on)", 2)
    host = args[0]
    target = args[1] if len(args) > 1 else str(pick_port(host))
    if ":" in target:
        dest, _, rport = target.rpartition(":")
    else:
        dest, rport = "localhost", target
    if not rport.isdigit():
        die(f"'{target}' is no port", 2)
    rport = int(rport)
    lport = free_port(int(args[2]) if len(args) > 2 else rport)
    if not lport:
        die("no free local port")
    proc = subprocess.Popen(["ssh", "-N", *SSH_OPTS, "-o", "ExitOnForwardFailure=yes",
                             "-L", f"127.0.0.1:{lport}:{dest}:{rport}", host])
    for _ in range(50):
        if proc.poll() is not None:
            die(f"ssh ended (exit {proc.returncode})")
        if port_open("127.0.0.1", lport):
            break
        time.sleep(0.2)
    web = web_probe("127.0.0.1", lport)
    scheme = web[0] if web else WEB.get(rport, "http")
    url = f"{scheme}://localhost:{lport}"
    print(c(BOLD, f"{url}") + c(DIM, f"  ->  {host}: {dest}:{rport}   Ctrl+C ends the tunnel"))
    if web is None:
        print(c(YELLOW, "no web page answers there: the tunnel stays open for other programs"))
    elif open_browser(url):
        print(c(DIM, f"opened in your default browser (HTTP {web[1]}{', ' + web[2] if web[2] else ''})"))
    try:
        proc.wait()
    except KeyboardInterrupt:
        proc.terminate()
        proc.wait()
        print()
    return 0


# ---------------------------------------------------------------- myip

def fetch(url):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "devenv-myip"})
        with urllib.request.urlopen(req, timeout=4) as r:
            return r.read().decode().strip()
    except OSError:
        return None


def dns_servers():
    """[(link, server)] from resolvectl (host), else resolv.conf."""
    cmd = ["resolvectl", "dns"]
    if not shutil.which("resolvectl") and shutil.which("distrobox-host-exec"):
        cmd = ["distrobox-host-exec"] + cmd
    code, out = nt.run(cmd)
    result = []
    if code == 0:
        for line in out.splitlines():
            m = re.match(r"(Global|Link \d+ \(([^)]+)\)):\s*(.*)", line)
            if m and m.group(3).strip():
                link = m.group(2) or "global"
                result += [(link, s) for s in m.group(3).split()]
    if not result:
        try:
            with open("/etc/resolv.conf") as fh:
                result = [("resolv.conf", l.split()[1]) for l in fh if l.startswith("nameserver")]
        except OSError:
            pass
    return result


def cmd_myip(args):
    dev, gw = nt.route_get("1.1.1.1")
    conn = nt.nm_connections().get(dev)
    kind = nt.kind_label(dev, conn)
    with ThreadPoolExecutor(4) as pool:
        v4, v6 = pool.map(fetch, ["https://api.ipify.org", "https://api6.ipify.org"])
    try:
        name = socket.gethostbyaddr(v4)[0] if v4 else ""
    except OSError:
        name = ""
    print(c(BOLD, "public IPv4  ") + (v4 or c(RED, "unknown (offline?)")) + (c(DIM, f"  {name}") if name else ""))
    print(c(BOLD, "public IPv6  ") + (v6 if v6 and ":" in v6 else c(DIM, "none")))
    print(c(BOLD, "way out      ") + f"{c(RED, dev)}  {kind}" + (c(DIM, f"  via {gw}") if gw else ""))
    print(c(BOLD, "DNS          "), end="")
    servers = dns_servers()
    if not servers:
        print(c(DIM, "unknown"))
    for i, (link, s) in enumerate(servers):
        try:
            n = socket.gethostbyaddr(s)[0]
        except OSError:
            n = ""
        print(("" if i == 0 else " " * 13) + f"{s}" + (c(DIM, f"  {n}") if n else "") + c(DIM, f"  ({link})"))
    try:
        socket.gethostbyname("pi.hole")
        print(c(BOLD, "Pi-hole      ") + c(GREEN, "answers your DNS queries (pi.hole resolves)"))
    except OSError:
        pass
    print(c(DIM, "\nthe public IP comes from api.ipify.org"))
    return 0


def main(argv):
    if len(argv) < 2 or argv[1] in ("-h", "--help", "help"):
        print(__doc__.strip())
        return 0
    cmd, args = argv[1], argv[2:]
    handlers = {"status": cmd_status, "disk": cmd_disk, "copy": copy_cmd, "run": cmd_run, "certs": cmd_certs, "fwd": cmd_fwd, "myip": cmd_myip}
    if cmd not in handlers:
        die(f"unknown command '{cmd}'\n\n{__doc__.strip()}", 2)
    return handlers[cmd](args)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
