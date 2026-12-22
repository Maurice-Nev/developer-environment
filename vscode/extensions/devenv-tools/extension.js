// devenv tools
// - Servers view: the hosts in ~/.ssh/config.d/*.conf (what `sshz add` writes),
//   one group per file ("# vscode-group: NAME" or the file name), each host
//   shown with its address; click opens it over Remote-SSH in this window.
// - A button next to Project Manager's "Open in New Window" that opens the
//   entry in the current window (runs the command Project Manager itself runs
//   when you click an entry's name, with that entry's arguments).
const vscode = require("vscode");
const fs = require("fs");
const os = require("os");
const path = require("path");
const { execFile } = require("child_process");

const CONFIG_D = process.env.DEVENV_SSH_CONFIG_D || path.join(os.homedir(), ".ssh", "config.d");

// Concrete host names of "Host" lines (no patterns), in file order, once.
function hostsOf(text) {
  const seen = new Set();
  const out = [];
  for (const line of text.split("\n")) {
    const words = line.trim().split(/\s+/);
    if (words[0].toLowerCase() !== "host") continue;
    for (const w of words.slice(1)) {
      if (w.startsWith("#")) break;
      if (/[*?!]/.test(w) || seen.has(w)) continue;
      seen.add(w);
      out.push(w);
    }
  }
  return out;
}

function groupOf(text, file) {
  const m = text.match(/^#\s*vscode-group:\s*(.+?)\s*$/m);
  return m ? m[1] : path.basename(file, ".conf");
}

// What ssh itself makes of a host (user, hostname, port); no connection.
function resolve(host) {
  return new Promise((done) => {
    execFile("ssh", ["-G", host], { timeout: 5000 }, (err, stdout) => {
      const cfg = {};
      if (!err) {
        for (const line of stdout.split("\n")) {
          const i = line.indexOf(" ");
          if (i > 0 && !(line.slice(0, i) in cfg)) cfg[line.slice(0, i)] = line.slice(i + 1);
        }
      }
      done(cfg);
    });
  });
}

async function readServers() {
  let files = [];
  try {
    files = fs.readdirSync(CONFIG_D).filter((f) => f.endsWith(".conf")).sort();
  } catch {
    return [];
  }
  const groups = [];
  for (const f of files) {
    const file = path.join(CONFIG_D, f);
    let text;
    try {
      text = fs.readFileSync(file, "utf8");
    } catch {
      continue;
    }
    const names = hostsOf(text);
    if (names.length === 0) continue;
    const hosts = await Promise.all(
      names.map(async (name) => {
        const cfg = await resolve(name);
        const user = cfg.user || "";
        return {
          name,
          user,
          address: cfg.hostname && cfg.hostname !== name ? cfg.hostname : "",
          port: cfg.port && cfg.port !== "22" ? cfg.port : "",
          home: user === "root" ? "/root" : user ? `/home/${user}` : "/",
        };
      })
    );
    groups.push({ name: groupOf(text, file), file, hosts });
  }
  return groups;
}

function uriOf(host) {
  return vscode.Uri.parse(`vscode-remote://ssh-remote+${host.name}${host.home}`);
}

// The host this window is connected to, if any.
function connectedHost() {
  if (vscode.env.remoteName !== "ssh-remote") return "";
  const folder = (vscode.workspace.workspaceFolders || [])[0];
  const authority = folder ? folder.uri.authority : "";
  return authority.startsWith("ssh-remote+") ? decodeURIComponent(authority.slice(11)) : "";
}

class ServersProvider {
  constructor() {
    this.groups = [];
    this.emitter = new vscode.EventEmitter();
    this.onDidChangeTreeData = this.emitter.event;
  }

  async refresh() {
    this.groups = await readServers();
    this.emitter.fire();
  }

  getTreeItem(el) {
    return el.item;
  }

  getChildren(el) {
    if (!el) {
      return this.groups.map((g) => {
        const item = new vscode.TreeItem(g.name, vscode.TreeItemCollapsibleState.Expanded);
        item.iconPath = new vscode.ThemeIcon("folder-library");
        item.description = `${g.hosts.length}`;
        item.tooltip = g.file;
        item.contextValue = "group";
        return { group: g, item };
      });
    }
    if (!el.group) return [];
    const here = connectedHost();
    return el.group.hosts.map((h) => {
      const item = new vscode.TreeItem(h.name, vscode.TreeItemCollapsibleState.None);
      const where = (h.address || h.name) + (h.port ? `:${h.port}` : "");
      item.description = h.address ? where : h.port ? `:${h.port}` : "";
      const connected = h.name === here;
      item.iconPath = new vscode.ThemeIcon(connected ? "vm-active" : "vm");
      if (connected) item.description = `${item.description}  ● connected`.trim();
      item.tooltip = new vscode.MarkdownString(
        `**${h.name}**\n\n${h.user ? h.user + "@" : ""}${where}\n\nopens \`${h.home}\` · group ${el.group.name}`
      );
      item.contextValue = connected ? "server-connected" : "server";
      item.command = { command: "devenv.servers.openHere", title: "Open", arguments: [{ host: h }] };
      return { host: h, group: el.group, item };
    });
  }
}

function activate(context) {
  const servers = new ServersProvider();
  const open = (newWindow) => (el) => {
    if (!el || !el.host) return;
    vscode.commands.executeCommand("vscode.openFolder", uriOf(el.host), { forceNewWindow: newWindow });
  };

  let timer;
  const later = () => {
    clearTimeout(timer);
    timer = setTimeout(() => servers.refresh(), 300);
  };
  const watcher = vscode.workspace.createFileSystemWatcher(
    new vscode.RelativePattern(vscode.Uri.file(CONFIG_D), "*.conf")
  );

  context.subscriptions.push(
    vscode.window.registerTreeDataProvider("devenv.servers", servers),
    watcher,
    watcher.onDidChange(later),
    watcher.onDidCreate(later),
    watcher.onDidDelete(later),
    vscode.commands.registerCommand("devenv.servers.openHere", open(false)),
    vscode.commands.registerCommand("devenv.servers.openNew", open(true)),
    vscode.commands.registerCommand("devenv.servers.refresh", () => servers.refresh()),
    vscode.commands.registerCommand("devenv.servers.copyAddress", (el) => {
      if (el && el.host) vscode.env.clipboard.writeText(el.host.address || el.host.name);
    }),
    vscode.commands.registerCommand("devenv.servers.editConfig", (el) => {
      const file = el && el.group ? el.group.file : CONFIG_D;
      vscode.commands.executeCommand("vscode.open", vscode.Uri.file(file));
    }),
    vscode.commands.registerCommand("devenv.projectManager.openHere", async (node) => {
      const args = node && node.command && node.command.arguments;
      if (!Array.isArray(args) || args.length === 0) {
        vscode.window.showWarningMessage("devenv: this entry has no project to open");
        return;
      }
      await vscode.commands.executeCommand("_projectManager.open", ...args);
    })
  );
  servers.refresh();
}

function deactivate() {}

module.exports = {
  activate,
  deactivate,
  _test: { hostsOf, groupOf },
};
