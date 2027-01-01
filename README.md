# developer-environment

Meine reproduzierbare Entwicklungsumgebung: gleiche zsh/Powerlevel10k-Shell,
Dotfiles, Runtimes (mise) und Dev-Boxen (Distrobox) auf jedem Linux-Rechner.
Architektur und Entscheidungen: [docs/plan.md](docs/plan.md), [docs/decisions.md](docs/decisions.md).
Stand der Arbeit: [docs/tasks.md](docs/tasks.md). Umzug und Backup: [docs/migration.md](docs/migration.md).

## Neuer Rechner

```bash
mkdir -p ~/src/private && cd ~/src/private
git clone https://github.com/Maurice-Nev/developer-environment.git
cd developer-environment
./bootstrap.sh            # fragt vor jeder Änderung nach
```

Was passiert, Stufe für Stufe (`./bootstrap.sh --stage host,userland,…`):

| Stufe | Ergebnis |
|---|---|
| `host` | prüft Host-Vertrag (bash, git, curl, tar, zsh, fontconfig, podman/docker, distrobox) und installiert Fehlendes über den Paketmanager. Atomic-Systeme (Bazzite, Silverblue) werden nicht verändert, nur zsh darf nach Rückfrage gelayert werden |
| `userland` | chezmoi, mise, fzf, zoxide und MesloLGS NF in festen Versionen nach `~/.local` (Checksumme geprüft), `dev` nach `~/.local/bin` |
| `dotfiles` | `chezmoi init` (fragt nur den Projektordner, Standard `src`) und `chezmoi apply`; vorhandene Dateien werden vorher nach `~/.local/state/devenv/backups/` gesichert |
| `shell` | Login-Shell auf zsh (Rückfrage, braucht sudo) |
| `terminal` | Ptyxis bzw. GNOME Terminal: Schrift MesloLGS NF, Ptyxis-Palette „Devenv Crimson“ |
| `git` | bietet an, Git-Profile anzulegen (überspringbar) |
| `usb` | udev-Regeln von PlatformIO für USB-Seriell-Boards (ESP32, Arduino); braucht sudo |
| `vscode` | Extensions im zentralen VS Code und pro Box (`home/.chezmoidata/vscode.yaml`) |

Optionen: `--dry-run` zeigt nur an, `--yes` beantwortet alle Rückfragen mit ja.

Danach von Hand:

1. SSH-Keys aus dem Passwortmanager nach `~/.ssh` legen (`chmod 600`).
2. Nur bei anderen Terminals als Ptyxis/GNOME Terminal: Schrift **MesloLGS NF** einstellen.
3. Neu einloggen (Login-Shell) oder `zsh` starten.

## Täglich

- **Übersicht aller Befehle:** `cheat`. Ausführlich zu einem Befehl: `cheat sshz`, `cheat lt`,
  `cheat p` (Tab ergänzt die Themen); `man <befehl>` zeigt dasselbe für eigene Befehle ohne echte
  Handbuchseite. Die Texte liegen als Dateien in `home/dot_config/zsh/help/` (erste Zeile
  `names: thema alias…`), Server-Varianten in `remote/zsh/help/`.
- Eigene VS-Code-Extensions liegen in `vscode/extensions/<name>/` (ohne Build-Schritt, nur
  `package.json` + JS). Die Stufe `vscode` packt sie mit `lib/vscode-vsix.py` zu einer `.vsix` und
  installiert sie, wenn die Version abweicht (Version in `package.json` erhöhen). Bisher:
  `devenv-tools`, ein Button „Open in Current Window“ neben „Open in New Window“ im Project
  Manager (Klick auf den Namen macht dasselbe).
- **Projekt öffnen:** `p` (Auswahl mit fzf, `p name` filtert), dann `pi` (Box, Git-Identität,
  Versionen, Abhängigkeiten) und `prep` (installiert fehlende Runtimes und Abhängigkeiten,
  fragt vorher). Verlangt ein Git-Projekt eine Version, die fehlt (`.nvmrc`, `mise.toml` …
im Projekt), steht das beim Betreten einmal im Terminal und als `⚠`-Segment im Prompt.
Außerhalb von Git-Projekten und für globale Standardversionen bleibt es still. Eine `.venv` im Projekt
  wird beim `cd` automatisch aktiviert.

- **Prüfen:** `dev doctor` geht alles durch (Host, Tools, Dotfiles, Runtimes, Git-Profile,
  Boxen, VS Code, USB) und nennt zu jedem Problem den Befehl, der es behebt. Er ändert
  nichts. Er meldet auch Pakete, die von Hand in eine Box installiert wurden und beim
  Neuerstellen verloren gehen.
- `ls` ist eza: `ls --tree`, `lt` (Baum, 2 Ebenen, ohne .gitignore-Inhalt), `lt 3 src`, `ll`, `la`.
  Die echte GNU-Variante: `command ls`.
- Pflege: `dev outdated` zeigt neuere Versionen der Pins (ändert nichts), `dev prune` löscht alte
  Image-Versionen (behält die zwei neuesten, fragt vorher).
- Boxen (im Host-Terminal): `dev status`, `dev plan`, `dev apply`, `dev update <box>`.
  Neues Tool → ins Containerfile unter `images/<box>/` → `dev update <box>`.

- Dotfiles ändern: Datei unter `home/` bearbeiten → `chezmoi apply` → committen.
  Oder `chezmoi edit ~/.zshrc`. Die Source ist dieses Repo.
- Runtimes: `mise use node@24` im Projekt, `minstall` installiert, `mcurrent` zeigt an.
  Es wird nie automatisch etwas installiert.
- Git-Identität kommt aus dem Ordner. Profile pro Rechner, keins ist Pflicht:

  ```bash
  dev git-profile add work --email ich@firma.de --host gitlab.firma.de --ssh-key id_work
  dev git-profile add private          # fragt interaktiv
  dev git-profile add oss --dir ~/code/oss   # Nebenprofil, jederzeit
  dev git-profile list
  ```

  Jedes Profil gilt in seinem Ordner (Standard `~/src/<name>`), mit eigenem SSH-Key.
  Funktioniert mit GitHub und GitLab (auch selbst gehostet).
- Eigene Shell auf Servern (im Host-Terminal): `dev remote-shell <host>…` bringt Prompt,
  Farben, Aliase und Plugins auf einen SSH-Host. Alles liegt dort in einem Ordner
  (`~/.local/share/devenv-shell-<benutzer>`), und nur das VS-Code-Terminal startet diese zsh
  (Profil in den Maschinen-Einstellungen von VS Code auf dem Host). Login-Shell, `~/.zshrc`
  und `~/.bashrc` bleiben unangetastet, ein normales `ssh` landet weiter in der bash.
  eza, fzf und zoxide (gepinnt, statisch) kommen mit, wenn der Server dieselbe Architektur hat,
  also gehen `ls --tree`, `lt`, `z` und Strg+R. `cheat` zeigt dort die Server-Variante
  (`remote/zsh/remote.zsh`); `p`, `pi`, `prep`, mise und `dev` gibt es dort nicht.
  Erneut aufrufen aktualisiert (History bleibt), `--remove` entfernt Ordner und Profil.
  Im normalen Terminal: `sshz <host>` geht per SSH direkt in diese Shell, `sshz list` zeigt alle Hosts aus der SSH-Config. Das Banner kommt dabei nur lokal.
- Server verwalten: `sshz add` führt durch einen neuen Host (Name, Adresse, Benutzer, Port,
  Gruppe, Key), bietet danach `ssh-copy-id`, einen Login-Test und `dev remote-shell` an und
  aktualisiert den VS-Code-Ordner. `sshz edit [host]` (Werte vorausgefüllt, Umbenennen möglich,
  fremde Optionen bleiben) und `sshz rm [host]` (auf Wunsch auch Host-Key und Server-Shell).
  `sshz add --scan [NETZ]` sucht vorher unbekannte Geräte (wie `nettree --scan`, dazu ob Port 22
  offen ist), lässt eins auswählen und übernimmt IP und einen Namen aus dem DNS-Namen.
- Homelab: `labstatus [gruppe|host]` (Uptime, Last, RAM, vollste Platte, offene Updates,
  Neustart nötig; nur lesend), `sshz run ZIEL 'befehl'` (parallel auf Gruppe/Hosts, fragt vorher),
  `fwd HOST [PORT]` (Port per SSH-Tunnel auf localhost, öffnet den Browser; ohne Port Auswahl
  aus den Ports des Servers), `certs` (TLS-Ablauf der Hosts und eigener Domains, `certs add`),
  `myip` (öffentliche IP, Weg raus, DNS). Dahinter `dev lab …` (`lib/lab.py`). `nettree` kann
  außerdem `--services` (Ports und Container pro Host), `--watch` (live), `--mermaid`
  (Netzplan als Diagramm-Code) und `nettree name IP NAME` (eigene Gerätenamen,
  `~/.config/devenv/net-names.tsv`)
- SSH sichern: `sshz export [PFAD]` (= `dev ssh-backup`) verschlüsselt `~/.ssh/config.d/`, alle
  `~/.ssh/id_*` und `known_hosts` mit einem Passwort (gpg, AES256, zweimal abgefragt) in eine
  Datei; PFAD ist eine Datei oder ein Ordner wie ein USB-Stick (`ssh-backup-DATUM.tar.gpg`), nie
  in einem Git-Repo. `sshz import DATEI` (= `dev ssh-restore`) zeigt vorher, was neu ist oder
  ersetzt wird, sichert Ersetztes, führt `known_hosts` zusammen, setzt die Rechte und
  aktualisiert den VS-Code-Ordner. `dev doctor` meldet, wenn sich seit dem letzten Export etwas
  geändert hat
  Dahinter steckt `dev ssh-host add|edit|remove`, auch mit Flags ohne Rückfragen
  (`--hostname`, `--user`, `--port`, `--key`, `--group`). Jede Gruppe ist eine Datei
  `~/.ssh/config.d/<gruppe>.conf`
- Netzwerk-Baum: `nettree` (= `dev net`) zeigt diesen Rechner mit seinen aktiven Schnittstellen
  (WLAN, LAN, VPN, wohin das Internet geht), darunter die SSH-Hosts nach Gruppe und dem Weg,
  über den sie erreichbar sind, mit Ping, Key-Login und eigener Shell; bei Proxmox-Hosts alle
  VMs und Container. `--scan` sucht zusätzlich unbekannte Geräte: in den Netzen, in denen der
  Rechner hängt (WLAN, LAN, VPN; große Netze nur das /24 um die eigene Adresse), und in den
  /24-Netzen der Hosts, per Ping und ARP-Tabelle. `--scan 192.168.68.0/22,10.0.20.0/24` sucht
  genau dort (max. 4096 Adressen je Netz). Geht auch in fremden Netzen ohne hinterlegte Hosts,
  `--no-ssh` nur Ping, `--all` auch inaktive Schnittstellen. Ändert nichts
- VS Code Server ohne Internet auf dem Server: `sshz vscode HOST|all` kopiert den VS Code Server
  von hier auf die Hosts, VS Code verbindet sich dann ohne „Downloading VS Code Server“. Die Dateien
  stecken im `vscode`-Image, passend zu genau dessen VS-Code-Version (geladen bei `dev build vscode`,
  nur x64; arm64 über `VSCODE_SERVER_ARCHES`). Nach einem VS-Code-Update erneut `sshz vscode all`.
  Zusätzlich lädt VS Code den Server nie auf dem Host selbst, sondern hier, und kopiert ihn
  (`remote.SSH.localServerDownload: always`).
- Server in VS Code: Die Seitenleiste „Servers“ (eigene Extension `devenv-tools`) zeigt alle Hosts aus
  `~/.ssh/config.d/*.conf`, gruppiert nach der Zeile `# vscode-group: NAME` (sonst nach Dateiname), mit
  Adresse daneben. Klick öffnet den Host per SSH im aktuellen Fenster, Buttons für aktuelles/neues Fenster,
  das verbundene Fenster ist markiert. Änderungen durch `sshz add|edit|rm` erscheinen sofort.
  Umzug: `config.d` und Keys mitnehmen, `dev setup --stage vscode` laufen lassen. Auf dem Server gilt
  das Terminalprofil von `dev remote-shell` (ohne sie: Hinweis,
  dann die normale Shell des Servers).
  Fehlt zsh, wird es per `sudo apt-get` installiert (fragt vorher).

## Tests

```bash
make check        # ShellCheck + zsh-Syntax + bats-Unit-Tests (alles im Container)
make test-unit    # nur die bats-Tests (tests/unit, Fake-Engine, temporäres HOME)
make test-hosts   # kompletter Bootstrap in frischen Fedora/Ubuntu/Arch-Containern, 2 Läufe
```
