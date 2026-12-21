#!/usr/bin/env python3
"""nettree (dev net): draw this machine's network as a tree.

This machine -> active interfaces (LAN, Wi-Fi, VPN) -> the SSH hosts from
~/.ssh/config.d/*.conf, grouped by the interface their traffic leaves
through -> on Proxmox hosts their VMs and containers. Each host: ping,
key login, devenv shell. Read-only; nothing is changed anywhere.

usage: nettree.py [--scan [NET,...]] [--all] [--no-ssh]
  --scan    also look for devices that are not in the SSH config: ping
            every address of the networks this machine is in and of the
            /24 networks of your hosts (larger networks: the /24 around
            this machine's address), plus devices in the ARP table that
            do not answer ping
  --scan NET[,NET]  only these networks, e.g. 192.168.68.0/22
                    (at most 4096 addresses each)
  --devices only the scan, as tab-separated lines for scripts
            (ip, ping ms, ssh port open|closed, DNS name, network);
            used by `sshz add --scan`
  --all     also show interfaces that are down (docker0, virbr0, ...)
  --no-ssh  only ping (no SSH logins, no Proxmox details)
"""
import ipaddress
import json
import os
import re
import shutil
import socket
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

SSH_DIR = os.environ.get("DEVENV_SSH_CONFIG_D", os.path.expanduser("~/.ssh/config.d"))
COLOR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")


def c(code, text):
    return f"\033[{code}m{text}\033[0m" if COLOR else text


RED, DIM, BOLD, GREEN, YELLOW = "38;2;224;36;36", "2", "1", "38;2;143;163;122", "38;2;211;155;58"


def run(cmd, timeout=10):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout
    except (OSError, subprocess.TimeoutExpired):
        return 1, ""


# ---------------------------------------------------------------- this machine

def interfaces(show_all):
    _, out = run(["ip", "-j", "addr"])
    result = []
    for i in json.loads(out or "[]"):
        name = i.get("ifname", "")
        if name == "lo":
            continue
        up = "UP" in i.get("flags", []) and i.get("operstate") != "DOWN"
        addrs = [f"{a['local']}/{a['prefixlen']}" for a in i.get("addr_info", []) if a.get("family") == "inet"]
        if not addrs or (not up and not show_all):
            continue
        result.append({"name": name, "addrs": addrs, "up": up, "kind": i.get("link_type", "")})
    return result


def nm_connections():
    """device -> (connection name, type) from NetworkManager, if available."""
    tool = shutil.which("nmcli")
    cmd = [tool] if tool else None
    if not cmd and shutil.which("distrobox-host-exec"):
        cmd = ["distrobox-host-exec", "nmcli"]
    if not cmd:
        return {}
    _, out = run(cmd + ["-t", "-f", "NAME,TYPE,DEVICE", "connection", "show", "--active"])
    conns = {}
    for line in out.splitlines():
        parts = line.rsplit(":", 2)
        if len(parts) == 3:
            conns[parts[2]] = (parts[0], parts[1])
    return conns


def gateway(dev):
    _, out = run(["ip", "-j", "route", "show", "default", "dev", dev])
    try:
        return json.loads(out)[0].get("gateway")
    except (ValueError, IndexError):
        return None


def route_get(ip):
    _, out = run(["ip", "-j", "route", "get", ip])
    try:
        r = json.loads(out)[0]
        return r.get("dev", "?"), r.get("gateway")
    except (ValueError, IndexError):
        return "?", None


def kind_label(dev, conn):
    if conn:
        name, typ = conn
        name = name.strip()
        t = {"802-11-wireless": "Wi-Fi", "802-3-ethernet": "LAN", "wireguard": "WireGuard VPN",
             "vpn": "VPN", "bridge": "bridge", "tun": "VPN"}.get(typ, typ)
        return f'{t} "{name}"'
    if dev.startswith(("wl",)):
        return "Wi-Fi"
    if dev.startswith(("en", "eth")):
        return "LAN"
    if dev.startswith(("wg", "tun", "tailscale")):
        return "VPN"
    return ""


# ---------------------------------------------------------------- ssh hosts

GROUP_FILES = {}


def ssh_hosts():
    """[(group, host)] from config.d files, own-block hosts first, in order.
    Fills GROUP_FILES: group -> config file name."""
    hosts, seen = [], set()
    try:
        files = sorted(f for f in os.listdir(SSH_DIR) if f.endswith(".conf"))
    except OSError:
        files = []
    for f in files:
        path = os.path.join(SSH_DIR, f)
        group = f[:-5]
        with open(path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
        for line in lines:
            m = re.match(r"#\s*vscode-group:\s*(.+?)\s*$", line)
            if m:
                group = m.group(1)
        GROUP_FILES[group] = f
        for line in lines:
            m = re.match(r"\s*host\s+([^#]+)", line, re.I)
            if not m:
                continue
            for h in m.group(1).split():
                if not re.search(r"[*?!]", h) and h not in seen:
                    seen.add(h)
                    hosts.append((group, h))
    return hosts


def ssh_resolve(host):
    _, out = run(["ssh", "-G", host], timeout=5)
    cfg = dict(l.split(" ", 1) for l in out.splitlines() if " " in l)
    name = cfg.get("hostname", host)
    try:
        ip = socket.gethostbyname(name)
    except OSError:
        ip = None
    return {"user": cfg.get("user", ""), "hostname": name, "ip": ip}


def ping(ip):
    if not ip:
        return None
    code, out = run(["ping", "-c1", "-W1", "-n", ip], timeout=3)
    if code != 0:
        return None
    m = re.search(r"time=([\d.]+)", out)
    return float(m.group(1)) if m else 0.0


PROBE = r"""
ls -d "$HOME"/.local/share/devenv-shell-* >/dev/null 2>&1 && echo shell=yes
[ -r /etc/os-release ] && . /etc/os-release && echo "os=$PRETTY_NAME"
if command -v pveversion >/dev/null 2>&1; then
  echo "pve=$(pveversion | cut -d/ -f2)"
  run=$(qm list 2>/dev/null | awk 'NR>1 && $3=="running" {print $1}' | tr '\n' ' ')
  crun=$(pct list 2>/dev/null | awk 'NR>1 && $2=="running" {print $1}' | tr '\n' ' ')
  for f in /etc/pve/qemu-server/*.conf /etc/pve/lxc/*.conf; do
    [ -r "$f" ] || continue
    id=$(basename "$f" .conf)
    case "$f" in */lxc/*) kind=ct; n=$(sed -n 's/^hostname: //p' "$f" | head -1); st=" $crun " ;;
                 *) kind=vm; n=$(sed -n 's/^name: //p' "$f" | head -1); st=" $run " ;; esac
    case "$st" in *" $id "*) state=running ;; *) state=stopped ;; esac
    mac=$(sed -n '/^\[/q; s/^net0: .*\([0-9A-Fa-f]\{2\}\(:[0-9A-Fa-f]\{2\}\)\{5\}\).*/\1/p' "$f" | head -1)
    ip=""
    [ -n "$mac" ] && ip=$(ip -4 neigh | grep -i " $mac " | awk '{print $1}' | head -1)
    echo "guest=$kind|$id|$n|$state|$ip"
  done
fi
"""


def ssh_probe(host):
    code, out = run(["ssh", "-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", host, PROBE], timeout=20)
    if code != 0 and not out:
        return None
    info = {"shell": False, "os": "", "pve": None, "guests": []}
    for line in out.splitlines():
        k, _, v = line.partition("=")
        if k == "shell":
            info["shell"] = True
        elif k == "os":
            info["os"] = v
        elif k == "pve":
            info["pve"] = v
        elif k == "guest":
            kind, gid, name, state, ip = (v.split("|") + [""] * 5)[:5]
            info["guests"].append({"kind": kind, "id": int(gid), "name": name, "state": state, "ip": ip or None})
    info["guests"].sort(key=lambda g: g["id"])
    return info


MAX_SCAN = 4096


def scan_defaults(ifaces, host_ips):
    """Networks to scan without an explicit list, and notes about limits."""
    nets, notes = set(), []
    for ip in host_ips:
        nets.add(ipaddress.ip_network(f"{ip}/24", strict=False))
    for i in ifaces:
        if not i["up"]:
            continue
        for a in i["addrs"]:
            iface = ipaddress.ip_interface(a)
            net = iface.network
            if net.num_addresses > 1024:
                net = ipaddress.ip_network(f"{iface.ip}/24", strict=False)
                notes.append(f"{iface.network} on {i['name']} is large: scanning {net} "
                             f"(--scan {iface.network} for all of it)")
            nets.add(net)
    return merge_networks(nets), notes


def merge_networks(nets):
    """Drop networks contained in others, so no address is scanned twice."""
    nets = sorted(set(nets), key=lambda n: (n.version, n.prefixlen))
    kept = []
    for n in nets:
        if not any(n.version == k.version and n.subnet_of(k) for k in kept):
            kept.append(n)
    return sorted(kept, key=lambda n: (n.version, n.network_address))


def arp_neighbours():
    """ip -> state for IPv4 neighbours this machine has seen."""
    _, out = run(["ip", "-j", "-4", "neigh"])
    try:
        return {n["dst"]: n.get("state", [""])[0] for n in json.loads(out or "[]")
                if "lladdr" in n and n.get("state", [""])[0] not in ("FAILED", "INCOMPLETE")}
    except (ValueError, KeyError, IndexError):
        return {}


def scan(networks, known):
    """[(network, [(ip, ping_ms_or_None, name)])] of devices not in known."""
    networks = merge_networks(networks)
    addrs = [str(a) for n in networks for a in n.hosts() if str(a) not in known]
    with ThreadPoolExecutor(128) as pool:
        times = dict(zip(addrs, pool.map(ping, addrs)))
    neigh = arp_neighbours()
    hits = [a for a in addrs if times[a] is not None or a in neigh]
    with ThreadPoolExecutor(32) as pool:
        names = dict(zip(hits, pool.map(reverse_name, hits)))
    result = []
    for n in networks:
        rows = [(a, times[a], names[a]) for a in hits if ipaddress.ip_address(a) in n]
        result.append((n, rows))
    return result


def ssh_port_open(ip):
    try:
        with socket.create_connection((ip, 22), timeout=1):
            return True
    except OSError:
        return False


def devices(scan_nets):
    """--devices: scan only, one tab-separated line per unknown device."""
    groups = ssh_hosts()
    with ThreadPoolExecutor(32) as pool:
        resolved = list(pool.map(ssh_resolve, [h for _, h in groups]))
    host_ips = {r["ip"] for r in resolved if r["ip"]}
    ifaces = interfaces(False)
    known = host_ips | {ipaddress.ip_interface(a).ip.compressed for i in ifaces for a in i["addrs"]}
    if scan_nets is None:
        scan_nets, notes = scan_defaults(ifaces, sorted(host_ips))
        for note in notes:
            print(f"note: {note}", file=sys.stderr)
    rows = [(net, row) for net, found in scan(scan_nets, known) for row in found]
    with ThreadPoolExecutor(64) as pool:
        ports = list(pool.map(ssh_port_open, [r[0] for _, r in rows]))
    for (net, (ip, t, name)), port in zip(rows, ports):
        ms = "" if t is None else f"{t:.0f}"
        print("\t".join([ip, ms, "open" if port else "closed", name, str(net)]))
    return 0


def reverse_name(ip):
    try:
        return socket.gethostbyaddr(ip)[0]
    except OSError:
        return ""


# ---------------------------------------------------------------- drawing

ANSI = re.compile(r"\x1b\[[0-9;]*m")


def vlen(text):
    return len(ANSI.sub("", text))


def status(t):
    if t is None:
        return c(RED, "○ offline")
    return c(GREEN, "●") + c(DIM, f" {t:.0f} ms" if t >= 1 else " <1 ms")


def target_of(h):
    return f"{(h['user'] + '@') if h['user'] else ''}{h['ip'] or h['hostname']}"


def host_cells(label, alias, h, probe, use_ssh):
    """Row for a host from the SSH config:
    label | status | user@address | ssh | shell | system."""
    name = c(BOLD, label)
    if alias != label:
        name += c(DIM, f" (sshz {alias})")
    ssh = shell = system = ""
    if use_ssh and h["ping"] is not None:
        if probe is None:
            ssh = c(YELLOW, "ssh ✗")
        else:
            ssh = c(GREEN, "ssh ✓")
            shell = c(RED, "zsh") if probe["shell"] else ""
            system = c(DIM, f"Proxmox {probe['pve']}" if probe["pve"] else probe["os"])
    return [name, status(h["ping"]), target_of(h), ssh, shell, system]


def guest_cells(g):
    """Row for a VM/CT that is not in the SSH config."""
    tag = "%s %4d" % ("CT" if g["kind"] == "ct" else "VM", g["id"])
    if g["state"] != "running":
        return [c(DIM, f"{tag}  {g['name']}"), c(DIM, "○ stopped"), "", "", "", ""]
    if g["ip"]:
        return [c(DIM, tag) + f"  {g['name']}", c(GREEN, "● running"), g["ip"], "", "",
                c(DIM, "not in SSH config (sshz add)")]
    # No ARP entry on the Proxmox host: the VM has been quiet or blocks
    # ping (typical for Windows). Nothing is asked inside the VM.
    return [c(DIM, tag) + f"  {g['name']}", c(GREEN, "● running"), c(DIM, "IP unknown"), "", "",
            c(DIM, "not in SSH config; no recent traffic seen by Proxmox (or blocks ping)")]


def tree(lines):
    """lines: (depth, text) or (depth, [cells]). Drawn with ├── └── │;
    cell rows are aligned in columns across all depths."""
    drawn = []
    for i, (depth, item) in enumerate(lines):
        if depth == 0:
            drawn.append(("", item))
            continue
        prefix = ""
        for d in range(1, depth):
            more = False
            for dd, _ in lines[i + 1:]:
                if dd < d:
                    break
                if dd == d:
                    more = True
                    break
            prefix += "│   " if more else "    "
        last = True
        for dd, _ in lines[i + 1:]:
            if dd < depth:
                break
            if dd == depth:
                last = False
                break
        drawn.append((c(DIM, prefix + ("└── " if last else "├── ")), item))
    widths = {}
    for prefix, item in drawn:
        if isinstance(item, list):
            for k, cell in enumerate(item):
                w = vlen(cell) + (vlen(prefix) if k == 0 else 0)
                widths[k] = max(widths.get(k, 0), w)
    out = []
    for prefix, item in drawn:
        if not isinstance(item, list):
            out.append(prefix + item)
            continue
        last = max((k for k, cell in enumerate(item) if cell), default=0)
        parts = []
        for k, cell in enumerate(item[:last + 1]):
            text = (prefix + cell) if k == 0 else cell
            parts.append(text if k == last else text + " " * (widths[k] - vlen(text)))
        out.append("  ".join(parts).rstrip())
    return "\n".join(out)


def main(argv):
    args, opts, scan_nets = argv[1:], set(), None
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--scan" and i + 1 < len(args) and not args[i + 1].startswith("-"):
            try:
                scan_nets = [ipaddress.ip_network(n.strip(), strict=False) for n in args[i + 1].split(",") if n.strip()]
            except ValueError as e:
                print(f"nettree: {e}", file=sys.stderr)
                return 2
            too_big = [n for n in scan_nets if n.num_addresses > MAX_SCAN]
            if too_big:
                print(f"nettree: {too_big[0]} is too large to ping (max {MAX_SCAN} addresses)", file=sys.stderr)
                return 2
            i += 1
        opts.add(a)
        i += 1
    unknown = opts - {"--scan", "--all", "--no-ssh", "--devices", "-h", "--help"}
    if unknown or {"-h", "--help"} & opts:
        print(__doc__.strip())
        return 0 if not unknown else 2
    use_ssh = "--no-ssh" not in opts

    if "--devices" in opts:
        return devices(scan_nets)

    ifaces = interfaces("--all" in opts)
    conns = nm_connections()
    inet_dev, inet_gw = route_get("1.1.1.1")

    groups = ssh_hosts()
    with ThreadPoolExecutor(32) as pool:
        resolved = dict(zip([h for _, h in groups], pool.map(ssh_resolve, [h for _, h in groups])))
        for h in resolved.values():
            h["dev"], _ = route_get(h["ip"]) if h["ip"] else ("?", None)
        pings = list(pool.map(ping, [resolved[h]["ip"] for _, h in groups]))
        for (_, h), t in zip(groups, pings):
            resolved[h]["ping"] = t
        probes = {}
        if use_ssh:
            alive = [h for _, h in groups if resolved[h]["ping"] is not None]
            probes = dict(zip(alive, pool.map(ssh_probe, alive)))

    # guests of a Proxmox host that are also SSH hosts: drawn below it
    ip_to_alias = {resolved[h]["ip"]: h for _, h in groups if resolved[h]["ip"]}
    nested = set()
    for h, p in probes.items():
        if p and p["pve"]:
            for g in p["guests"]:
                alias = ip_to_alias.get(g["ip"]) or (g["name"].lower() if g["name"].lower() in resolved else None)
                if alias and alias != h:
                    g["alias"] = alias
                    nested.add(alias)

    lines = [(0, c(BOLD, socket.gethostname()) + c(DIM, "  (this machine)"))]
    for i in ifaces:
        label = kind_label(i["name"], conns.get(i["name"]))
        extra = []
        if i["name"] == inet_dev:
            extra.append(c(YELLOW, "internet goes here") + (c(DIM, f" via {inet_gw}") if inet_gw else ""))
        gw = gateway(i["name"])
        if gw and i["name"] != inet_dev:
            extra.append(c(DIM, f"gateway {gw}"))
        if not i["up"]:
            extra.append(c(DIM, "down"))
        lines.append((1, f"{c(RED, i['name'])}  {label}  {', '.join(i['addrs'])}  " + "  ".join(extra)))
        by_group = {}
        for group, h in groups:
            if h in nested or resolved[h]["dev"] != i["name"]:
                continue
            by_group.setdefault(group, []).append(h)
        for group, hs in by_group.items():
            total = sum(1 for g, _ in groups if g == group)
            lines.append((2, c(BOLD, group) + c(DIM, f"  SSH group: ~/.ssh/config.d/{GROUP_FILES.get(group, '?')}, {total} hosts")))
            for h in hs:
                p = probes.get(h)
                lines.append((3, host_cells(h, h, resolved[h], p, use_ssh)))
                if p and p["pve"]:
                    for g in p["guests"]:
                        tag = "%s %4d" % ("CT" if g["kind"] == "ct" else "VM", g["id"])
                        a = g.get("alias")
                        if a:
                            cells = host_cells(g["name"], a, resolved[a], probes.get(a), use_ssh)
                            cells[0] = c(DIM, tag) + "  " + cells[0]
                        else:
                            cells = guest_cells(g)
                        lines.append((4, cells))
    unrouted = [h for _, h in groups if h not in nested and resolved[h]["dev"] not in {i["name"] for i in ifaces}]
    if unrouted:
        lines.append((1, c(DIM, "not reachable through an active interface")))
        for h in unrouted:
            lines.append((2, host_cells(h, h, resolved[h], probes.get(h), use_ssh)))

    print(tree(lines))
    if groups:
        print(c(DIM, "\nbold: in your SSH config (sshz NAME)   dim: only seen on Proxmox"
                     + (" or in the scan" if "--scan" in opts else "")
                     + "   ssh ✓ key login works   zsh your shell is there"))

    if "--scan" in opts:
        notes = []
        if scan_nets is None:
            scan_nets, notes = scan_defaults(ifaces, [r["ip"] for r in resolved.values() if r["ip"]])
        known = {r["ip"] for r in resolved.values() if r["ip"]}
        known |= {ipaddress.ip_interface(a).ip.compressed for i in ifaces for a in i["addrs"]}
        for p in probes.values():
            for g in (p or {}).get("guests", []):
                if g["ip"]:
                    known.add(g["ip"])
        print()
        print(c(BOLD, "Other devices") + c(DIM, "  (not in your SSH config, not a known VM)"))
        for note in notes:
            print(c(DIM, f"  note: {note}"))
        lines = []
        for net, rows in scan(scan_nets, known):
            dev, _ = route_get(str(net.network_address + 1))
            lines.append((1, c(BOLD, str(net)) + c(DIM, f"  via {dev}  {len(rows)} found")))
            for a, t, name in rows:
                mark = status(t) if t is not None else c(YELLOW, "◐ no ping (ARP)")
                lines.append((2, [a, mark, c(DIM, name)]))
        print("\n".join(tree([(0, "")] + lines).splitlines()[1:]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
