#!/usr/bin/env python3
"""nettree (dev net): draw this machine's network as a tree.

This machine -> active interfaces (LAN, Wi-Fi, VPN) -> the SSH hosts from
~/.ssh/config.d/*.conf, grouped by the interface their traffic leaves
through -> on Proxmox hosts their VMs and containers. Each host: ping,
key login, devenv shell. Read-only; nothing is changed anywhere.

usage: nettree.py [--scan [NET,...]] [--services] [--watch [SEC]]
                  [--mermaid] [--all] [--no-ssh]
       nettree.py name [IP LABEL | --rm IP]
  --scan    also look for devices that are not in the SSH config: ping
            every address of the networks this machine is in and of the
            /24 networks of your hosts (larger networks: the /24 around
            this machine's address), plus devices in the ARP table that
            do not answer ping
  --scan NET[,NET]  only these networks, e.g. 192.168.68.0/22
                    (at most 4096 addresses each)
  --services  below each host the TCP ports it listens on (ss) and, where
            you may use docker, its containers with published ports
  --watch [SEC]  redraw every SEC seconds (default 10), mark hosts that
            went down or came back; Ctrl+C ends
  --mermaid print the tree as a Mermaid flowchart (for GitLab, Nextcloud,
            Markdown), with --scan including the other devices
  --devices only the scan, as tab-separated lines for scripts
            (ip, ping ms, ssh port open|closed, name, network);
            used by `sshz add --scan`
  --all     also show interfaces that are down (docker0, virbr0, ...)
  --no-ssh  only ping (no SSH logins, no Proxmox details, no services)
  name      list your names for devices; name IP LABEL sets one (shown in
            the scan instead of the DNS name), name --rm IP removes it
"""
import ipaddress
import json
import os
import re
import shutil
import time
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
    labels = load_names()
    for (net, (ip, t, name)), port in zip(rows, ports):
        name = labels.get(ip, name)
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
    st = status(h["ping"])
    if h.get("change"):
        up, when = h["change"]
        st += c(GREEN if up else RED, f" {'↑ back' if up else '↓ down'} {when}")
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
    return [name, st, target_of(h), ssh, shell, system]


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


# ---------------------------------------------------------------- device names

NAMES_FILE = os.path.join(os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config")),
                          "devenv", "net-names.tsv")


def load_names():
    names = {}
    try:
        with open(NAMES_FILE, encoding="utf-8") as fh:
            for line in fh:
                ip, _, label = line.rstrip("\n").partition("\t")
                if ip and label and not ip.startswith("#"):
                    names[ip] = label
    except OSError:
        pass
    return names


def save_names(names):
    os.makedirs(os.path.dirname(NAMES_FILE), exist_ok=True)
    tmp = NAMES_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        fh.write("# nettree name IP LABEL - names for devices found by nettree --scan\n")
        for ip in sorted(names, key=lambda a: ipaddress.ip_address(a)):
            fh.write(f"{ip}\t{names[ip]}\n")
    os.replace(tmp, NAMES_FILE)


def cmd_name(args):
    names = load_names()
    if not args:
        if not names:
            print(c(DIM, "no names yet: nettree name IP LABEL"))
        for ip, label in sorted(names.items(), key=lambda kv: ipaddress.ip_address(kv[0])):
            print(f"{ip:<15}  {label}")
        return 0
    if args[0] == "--rm" and len(args) == 2:
        if names.pop(args[1], None) is None:
            print(f"nettree: no name for {args[1]}", file=sys.stderr)
            return 1
        save_names(names)
        print(f"removed {args[1]}")
        return 0
    if len(args) >= 2:
        try:
            ip = str(ipaddress.ip_address(args[0]))
        except ValueError:
            print(f"nettree: '{args[0]}' is not an IP address", file=sys.stderr)
            return 2
        label = " ".join(args[1:]).replace("\t", " ").strip()
        names[ip] = label
        save_names(names)
        print(f"{ip} = {label}")
        return 0
    print("usage: nettree name [IP LABEL | --rm IP]", file=sys.stderr)
    return 2


# ---------------------------------------------------------------- services

SERVICES = r"""
if [ "$(id -u)" -eq 0 ]; then ss -Htlnp 2>/dev/null; else ss -Htln 2>/dev/null; fi | sed 's/^/ss /'
docker ps --format '{{.Names}}|{{.Ports}}' 2>/dev/null | sed 's/^/ct /'
"""
# Only unambiguous names; the system's services list has many misleading
# ones for high ports. Ports published by a container get its name instead.
KNOWN_PORTS = {21: "ftp", 22: "ssh", 25: "smtp", 53: "dns", 80: "http", 111: "rpcbind", 139: "smb",
               443: "https", 445: "smb", 2049: "nfs", 2283: "immich", 3306: "mysql", 5432: "postgres",
               6379: "redis", 8006: "proxmox", 8007: "pbs", 8096: "jellyfin", 3128: "spice"}


def port_name(port):
    return KNOWN_PORTS.get(port, "")


def parse_services(out):
    """ss / docker ps lines -> {"ports": {port: {"local": bool, "procs": set}}, "containers": [...]}."""
    ports, containers = {}, []
    for line in out.splitlines():
        kind, _, rest = line.partition(" ")
        if kind == "ss":
            f = rest.split()
            if len(f) < 4:
                continue
            addr, _, port = f[3].rpartition(":")
            if not port.isdigit():
                continue
            local = addr.startswith("127.") or addr in ("[::1]", "::1") or "%lo" in addr
            e = ports.setdefault(int(port), {"local": True, "procs": set()})
            e["local"] = e["local"] and local
            for m in re.finditer(r'\("([^"]+)"', " ".join(f[5:])):
                e["procs"].add(m.group(1))
        elif kind == "ct":
            name, _, spec = rest.partition("|")
            published = []
            for part in spec.split(","):
                part = part.strip()
                if "->" not in part:
                    continue
                host, _, inner = part.partition("->")
                hport = host.rpartition(":")[2]
                proto = inner.partition("/")[2]
                label = hport + ("/udp" if proto == "udp" else "")
                if label not in published:
                    published.append(label)
            containers.append({"name": name, "ports": published})
    return {"ports": ports, "containers": containers}


def services_probe(host):
    code, out = run(["ssh", "-n", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4", host, SERVICES], timeout=20)
    if code != 0 and not out:
        return None
    return parse_services(out)


def services_entries(svc):
    """(entries, rest) for one host. entries: (sort key, ports, name, detail);
    ports with the same name share a row, unnamed ones end up in "other"."""
    ports = svc["ports"]
    in_container = set()
    for ct in svc["containers"]:
        in_container |= {int(p) for p in ct["ports"] if p.isdigit()}
    named, other = {}, []
    for p in sorted(ports):
        e = ports[p]
        if e["local"] or p in in_container:
            continue
        name = port_name(p)
        if name:
            row = named.setdefault(name, [p, [], set()])
            row[1].append(str(p))
            row[2] |= e["procs"]
        else:
            other.append((p, e["procs"]))
    entries = [(v[0], ", ".join(v[1]), k, ", ".join(sorted(v[2]))) for k, v in named.items()]
    quiet = []
    for ct in svc["containers"]:
        if not ct["ports"]:
            quiet.append(ct["name"])
            continue
        first = min((int(x.split("/")[0]) for x in ct["ports"]), default=0)
        entries.append((first, ", ".join(ct["ports"]), ct["name"], "container"))
    entries.sort(key=lambda e: e[0])
    if other:
        procs = sorted({pr for _, ps in other for pr in ps})
        entries.append((99999, ", ".join(str(p) for p, _ in other), "other", ", ".join(procs)))
    rest = []
    local = sum(1 for e in ports.values() if e["local"])
    if local:
        rest.append(f"{local} local only")
    if quiet:
        names = ", ".join(quiet[:3]) + (", …" if len(quiet) > 3 else "")
        rest.append(f"{len(quiet)} container{'s' if len(quiet) > 1 else ''} without published ports ({names})")
    if not entries and not rest:
        rest.append("no open TCP ports")
    return entries, rest


def services_widths(all_svc):
    """Column widths shared by all hosts, so the rows line up everywhere."""
    pw = nw = 0
    for svc in all_svc:
        if svc:
            for key, pt, name, _ in services_entries(svc)[0]:
                if key != 99999:  # "other" is written differently
                    pw, nw = max(pw, len(pt)), max(nw, len(name))
    return min(pw, 24), min(nw, 28)


def services_rows(svc, widths=None):
    """Child rows for --services. Plain text, so they do not widen the host
    table's columns."""
    entries, rest = services_entries(svc)
    pw, nw = widths or services_widths([svc])
    rows = []
    for key, pt, name, detail in entries:
        if key == 99999:
            rows.append(c(DIM, "other: ") + pt + (c(DIM, f"  ({detail})") if detail else ""))
            continue
        rows.append(c(BOLD, pt) + " " * (pw - len(pt) + 2) + name
                    + " " * (nw - len(name) + 2) + c(DIM, detail))
    if rest:
        rows.append(c(DIM, "+ " + ", ".join(rest)))
    return [r.rstrip() for r in rows]


# ---------------------------------------------------------------- collect + render

def collect(opts, scan_nets):
    use_ssh = "--no-ssh" not in opts
    ctx = {"opts": opts, "use_ssh": use_ssh, "ifaces": interfaces("--all" in opts), "conns": nm_connections()}
    ctx["inet_dev"], ctx["inet_gw"] = route_get("1.1.1.1")
    groups = ssh_hosts()
    ctx["groups"] = groups
    with ThreadPoolExecutor(32) as pool:
        resolved = dict(zip([h for _, h in groups], pool.map(ssh_resolve, [h for _, h in groups])))
        for h in resolved.values():
            h["dev"], _ = route_get(h["ip"]) if h["ip"] else ("?", None)
        pings = list(pool.map(ping, [resolved[h]["ip"] for _, h in groups]))
        for (_, h), t in zip(groups, pings):
            resolved[h]["ping"] = t
        probes, services = {}, {}
        if use_ssh:
            alive = [h for _, h in groups if resolved[h]["ping"] is not None]
            probes = dict(zip(alive, pool.map(ssh_probe, alive)))
            if "--services" in opts:
                ok = [h for h in alive if probes.get(h)]
                services = dict(zip(ok, pool.map(services_probe, ok)))
    ctx.update(resolved=resolved, probes=probes, services=services)
    ctx["svc_widths"] = services_widths(services.values())
    ip_to_alias = {resolved[h]["ip"]: h for _, h in groups if resolved[h]["ip"]}
    nested = set()
    for h, p in probes.items():
        if p and p["pve"]:
            for g in p["guests"]:
                alias = ip_to_alias.get(g["ip"]) or (g["name"].lower() if g["name"].lower() in resolved else None)
                if alias and alias != h:
                    g["alias"] = alias
                    nested.add(alias)
    ctx["nested"] = nested
    ctx["scan"] = None
    if "--scan" in opts:
        notes = []
        nets = scan_nets
        if nets is None:
            nets, notes = scan_defaults(ctx["ifaces"], [r["ip"] for r in resolved.values() if r["ip"]])
        known = {r["ip"] for r in resolved.values() if r["ip"]}
        known |= {ipaddress.ip_interface(a).ip.compressed for i in ctx["ifaces"] for a in i["addrs"]}
        for p in probes.values():
            for g in (p or {}).get("guests", []):
                if g["ip"]:
                    known.add(g["ip"])
        ctx["scan"] = {"notes": notes, "result": scan(nets, known)}
    return ctx


def node(item, mm, cls=None, children=None):
    return {"item": item, "mm": mm, "cls": cls, "children": children or []}


def host_node(label, alias, ctx):
    h, p = ctx["resolved"][alias], ctx["probes"].get(alias)
    cells = host_cells(label, alias, h, p, ctx["use_ssh"])
    mm = f"{label}<br/>{target_of(h)}" + (f"<br/>{p['pve'] and 'Proxmox ' + p['pve'] or p['os']}" if p else "")
    n = node(cells, mm, "ok" if h["ping"] is not None else "off")
    svc = ctx["services"].get(alias)
    if svc:
        parent = n
        if p and p["pve"]:
            # keep the host's own ports apart from its VMs
            parent = node(c(DIM, "services of this host"), None)
            n["children"].append(parent)
        for row in services_rows(svc, ctx.get("svc_widths")):
            parent["children"].append(node(row, None))
    return n


def build(ctx):
    """The tree as nested nodes (shared by the terminal and Mermaid output)."""
    resolved, probes, groups = ctx["resolved"], ctx["probes"], ctx["groups"]
    root = node(c(BOLD, socket.gethostname()) + c(DIM, "  (this machine)"), socket.gethostname(), "me")
    for i in ctx["ifaces"]:
        conn = ctx["conns"].get(i["name"])
        label = kind_label(i["name"], conn)
        extra = []
        if i["name"] == ctx["inet_dev"]:
            extra.append(c(YELLOW, "internet goes here") + (c(DIM, f" via {ctx['inet_gw']}") if ctx["inet_gw"] else ""))
        gw = gateway(i["name"])
        if gw and i["name"] != ctx["inet_dev"]:
            extra.append(c(DIM, f"gateway {gw}"))
        if not i["up"]:
            extra.append(c(DIM, "down"))
        text = f"{c(RED, i['name'])}  {label}  {', '.join(i['addrs'])}  " + "  ".join(extra)
        mm = f"{i['name']}<br/>{ANSI.sub('', label)}<br/>{', '.join(i['addrs'])}"
        if i["name"] == ctx["inet_dev"]:
            mm += "<br/>internet"
        inode = node(text, mm, "if")
        root["children"].append(inode)
        by_group = {}
        for group, h in groups:
            if h in ctx["nested"] or resolved[h]["dev"] != i["name"]:
                continue
            by_group.setdefault(group, []).append(h)
        for group, hs in by_group.items():
            total = sum(1 for g, _ in groups if g == group)
            gnode = node(c(BOLD, group) + c(DIM, f"  SSH group: ~/.ssh/config.d/{GROUP_FILES.get(group, '?')}, {total} hosts"),
                         f"{group}<br/>SSH group", "group")
            inode["children"].append(gnode)
            for h in hs:
                hn = host_node(h, h, ctx)
                gnode["children"].append(hn)
                p = probes.get(h)
                if p and p["pve"]:
                    for g in p["guests"]:
                        tag = "%s %4d" % ("CT" if g["kind"] == "ct" else "VM", g["id"])
                        a = g.get("alias")
                        if a:
                            gn = host_node(g["name"], a, ctx)
                            gn["item"][0] = c(DIM, tag) + "  " + gn["item"][0]
                            gn["mm"] = f"{tag.split()[0]} {g['id']}<br/>" + gn["mm"]
                        else:
                            gn = node(guest_cells(g), f"{tag.split()[0]} {g['id']}<br/>{g['name']}"
                                      + (f"<br/>{g['ip']}" if g["ip"] else ""),
                                      "ok" if g["state"] == "running" else "off")
                        hn["children"].append(gn)
    active = {i["name"] for i in ctx["ifaces"]}
    unrouted = [h for _, h in groups if h not in ctx["nested"] and resolved[h]["dev"] not in active]
    if unrouted:
        un = node(c(DIM, "not reachable through an active interface"), "not reachable", "off")
        root["children"].append(un)
        for h in unrouted:
            un["children"].append(host_node(h, h, ctx))
    if ctx["scan"]:
        names = load_names()
        other = node(c(BOLD, "other devices") + c(DIM, "  (not in your SSH config, not a known VM)"),
                     "other devices", "group")
        for net, rows in ctx["scan"]["result"]:
            dev, _ = route_get(str(net.network_address + 1))
            nn = node(c(BOLD, str(net)) + c(DIM, f"  via {dev}  {len(rows)} found"), f"{net}", "group")
            for a, t, name in rows:
                mark = status(t) if t is not None else c(YELLOW, "◐ no ping (ARP)")
                label = c(BOLD, names[a]) + c(DIM, f"  {name}" if name else "") if a in names else c(DIM, name)
                shown = names.get(a) or name
                nn["children"].append(node([a, mark, label], a + (f"<br/>{shown}" if shown else ""), "dev"))
            other["children"].append(nn)
        ctx["other"] = other
    return root


def flatten(n, depth=0, out=None):
    out = [] if out is None else out
    out.append((depth, n["item"]))
    for ch in n["children"]:
        flatten(ch, depth + 1, out)
    return out


def render_tree(ctx):
    root = build(ctx)
    text = tree(flatten(root))
    if ctx["groups"]:
        text += c(DIM, "\n\nbold: in your SSH config (sshz NAME)   dim: only seen on Proxmox"
                  + (" or in the scan" if ctx["scan"] else "")
                  + "   ssh ✓ key login works   zsh your shell is there")
    if ctx["scan"]:
        text += "\n\n" + c(BOLD, "Other devices") + c(DIM, "  (not in your SSH config, not a known VM)")
        for note in ctx["scan"]["notes"]:
            text += "\n" + c(DIM, f"  note: {note}")
        lines = flatten(ctx["other"])[1:]
        text += "\n" + "\n".join(tree([(0, "")] + lines).splitlines()[1:])
    return text


def render_mermaid(ctx):
    root = build(ctx)
    out = ["flowchart LR"]
    counter = [0]

    def walk(n, parent):
        if n["mm"] is None:
            return
        counter[0] += 1
        nid = f"n{counter[0]}"
        label = n["mm"].replace('"', "'")
        out.append(f'  {nid}["{label}"]')
        if n["cls"]:
            out.append(f"  class {nid} {n['cls']}")
        if parent:
            out.append(f"  {parent} --> {nid}")
        for ch in n["children"]:
            walk(ch, nid)

    walk(root, None)
    if ctx.get("other"):
        walk(ctx["other"], "n1")
    out += ["  classDef me fill:#e02424,color:#fff,stroke:#e02424",
            "  classDef if fill:#2b2d31,color:#fff,stroke:#e02424",
            "  classDef group fill:#1b1c1e,color:#fff,stroke:#888",
            "  classDef ok fill:#1f2a1a,color:#fff,stroke:#8fa37a",
            "  classDef off fill:#222,color:#888,stroke:#555,stroke-dasharray:3 3",
            "  classDef dev fill:#222,color:#ddd,stroke:#d39b3a"]
    return "\n".join(out)


def watch(opts, scan_nets, interval):
    prev, changes = {}, {}
    try:
        while True:
            ctx = collect(opts, scan_nets)
            for alias, h in ctx["resolved"].items():
                up = h["ping"] is not None
                if alias in prev and prev[alias] != up:
                    changes[alias] = (up, time.strftime("%H:%M:%S"))
                prev[alias] = up
                if alias in changes:
                    h["change"] = changes[alias]
            frame = render_tree(ctx)
            sys.stdout.write("\033[H\033[2J" + frame + "\n\n"
                             + c(DIM, f"{time.strftime('%H:%M:%S')}  every {interval} s, Ctrl+C ends") + "\n")
            sys.stdout.flush()
            time.sleep(interval)
    except KeyboardInterrupt:
        print()
        return 0


def main(argv):
    args = argv[1:]
    if args and args[0] == "name":
        return cmd_name(args[1:])
    opts, scan_nets, interval = set(), None, 10
    i = 0
    while i < len(args):
        a = args[i]
        nxt = args[i + 1] if i + 1 < len(args) else None
        if a == "--scan" and nxt and not nxt.startswith("-"):
            try:
                scan_nets = [ipaddress.ip_network(n.strip(), strict=False) for n in nxt.split(",") if n.strip()]
            except ValueError as e:
                print(f"nettree: {e}", file=sys.stderr)
                return 2
            too_big = [n for n in scan_nets if n.num_addresses > MAX_SCAN]
            if too_big:
                print(f"nettree: {too_big[0]} is too large to ping (max {MAX_SCAN} addresses)", file=sys.stderr)
                return 2
            i += 1
        elif a == "--watch" and nxt and nxt.isdigit():
            interval = max(2, int(nxt))
            i += 1
        opts.add(a)
        i += 1
    unknown = opts - {"--scan", "--all", "--no-ssh", "--devices", "--services", "--watch", "--mermaid", "-h", "--help"}
    if unknown or {"-h", "--help"} & opts:
        print(__doc__.strip())
        return 0 if not unknown else 2
    if "--devices" in opts:
        return devices(scan_nets)
    if "--watch" in opts:
        return watch(opts, scan_nets, interval)
    ctx = collect(opts, scan_nets)
    if "--mermaid" in opts:
        global COLOR
        COLOR = False
        print(render_mermaid(ctx))
    else:
        print(render_tree(ctx))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
