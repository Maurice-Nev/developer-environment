# Umzug und Backup

Das Repo stellt die **Umgebung** wieder her: Shell, Dotfiles, Tools, Boxen, VS Code.
Die **Daten** liegen außerhalb und müssen extra gesichert werden. Diese Seite sagt, was wohin gehört.

## Was das Repo abdeckt (nichts zu sichern)

| Was | Wo im Repo |
|---|---|
| zsh, Prompt, Aliase, Banner | `home/` (chezmoi) |
| Git-Grundkonfiguration, SSH-Config ohne Keys | `home/dot_gitconfig`, `home/private_dot_ssh/config` |
| Tools in festen Versionen (chezmoi, mise, fzf, zoxide, eza) | `host/versions.env` |
| Boxen und ihre Pakete | `images/*/Containerfile`, `boxes/distrobox.ini` |
| VS Code: Settings und Extensions | `home/.chezmoidata/vscode.yaml`, pro Box `images/<box>/extensions.txt` |
| Terminal-Schrift und Farben (Ptyxis) | Stufe `terminal`, Palette unter `home/dot_local/share/org.gnome.Ptyxis/` |
| Globale Runtime-Versionen (z. B. Node 24) | `home/dot_config/mise/config.toml` |

Boxen, Images und installierte Runtimes werden auf dem neuen Rechner **neu gebaut**, nicht kopiert.

## Was gesichert werden muss

| Was | Pfad | Hinweis |
|---|---|---|
| SSH-Keys, Server-Liste, known_hosts | `~/.ssh/id_*`, `~/.ssh/config.d/`, `~/.ssh/known_hosts` | `sshz export /pfad/zum/usb-stick` erzeugt eine mit Passwort verschlüsselte Datei, Passwort in den Passwortmanager (Passbolt). Zusätzlich Keys und Config als Text in Passbolt. Nie ins Repo. |
| GPG-Keys (falls genutzt) | `gpg --export-secret-keys --armor` | Ebenfalls in den Passwortmanager. |
| Git-Profile | `~/.config/git/profiles/*.gitconfig` | Enthalten Name, E-Mail und Key-Pfad. Klein, lassen sich aber auch mit `dev git-profile add` neu anlegen. |
| Projekte | `~/src` | Alles, was gepusht ist, kommt per `git clone` zurück. Ungepushte Branches und Stashes vorher pushen oder mitsichern. |
| Lokale Ergänzungen | `~/.zshrc.local`, `~/.gitconfig.local`, `~/.ssh/config.d/` | Bewusst nicht im Repo (maschinenspezifisch). |
| Datenbanken und Services (Compose) | Podman-Volumes (`podman volume ls`) oder `~/src/<projekt>/.data` | Siehe unten. |
| Login-Daten von CLIs | `gh auth login`, `glab auth login` | Neu einloggen statt kopieren. |

Nicht sichern müssen: `~/.local/share/mise` (Runtimes, per `mise install` neu), `~/.cache`, `~/.vscode-server` und `~/.local/share/devenv/vscode-server` (lädt VS Code neu), Container-Images.

### Ungepushte Arbeit finden

```bash
# Repos mit uncommitteten Änderungen, Stashes oder ungepushten Commits
for d in ~/src/**/.git(N/); do
  r=${d:h}
  s=$(git -C $r status --porcelain | head -1)
  a=$(git -C $r log --branches --not --remotes --oneline | head -1)
  t=$(git -C $r stash list | head -1)
  [[ -n $s$a$t ]] && print "$r"
done
```

### Podman-Volumes sichern

```bash
podman volume ls
podman volume export <name> > ~/backup/<name>.tar     # sichern
podman volume create <name> && podman volume import <name> ~/backup/<name>.tar   # zurückspielen
```

Bei Datenbanken ist ein Dump robuster als das Volume (z. B. `pg_dump`, `mysqldump`).

## Ablauf: alter Rechner → neuer Rechner

**Auf dem alten Rechner**

1. Alles pushen (siehe „Ungepushte Arbeit finden“), auch dieses Repo.
2. `sshz export /pfad/zum/usb-stick` (SSH-Keys, Server-Liste), GPG-Keys im Passwortmanager prüfen.
3. Volumes oder DB-Dumps sichern, falls Services laufen.
4. Optional: `~/.config/git/profiles/` und `~/.zshrc.local` mitnehmen.

**Auf dem neuen Rechner**

1. ```bash
   git clone https://github.com/<du>/developer-environment.git ~/src/private/git_projects/developer-environment
   cd ~/src/private/git_projects/developer-environment
   ./bootstrap.sh
   ```
2. `sshz import /pfad/ssh-backup-DATUM.tar.gpg` (oder die Keys aus Passbolt nach `~/.ssh/` legen, `chmod 600 ~/.ssh/id_*`).
3. Git-Profile anlegen oder zurückkopieren: `dev git-profile add …` bzw. Dateien nach `~/.config/git/profiles/`, dann `dev setup --stage git`.
4. Boxen bauen: `dev build all && dev apply`.
5. `dev setup --stage vscode` (Extensions), auf dem Host `dev setup --stage usb` (ESP-Boards).
6. Neu einloggen, dann `dev doctor`. Alles, was noch fehlt, steht dort mit dem passenden Befehl.
7. Projekte klonen, Runtimes pro Projekt mit `minstall` installieren.

## Pflege

- `dev outdated`: zeigt, ob es neuere Versionen der gepinnten Tools, Plugins oder des Basis-Images gibt. Ändert nichts.
- `dev prune`: löscht alte Image-Versionen (behält die zwei neuesten und alles, was eine Box nutzt), mit Rückfrage.
- `dev doctor`: Gesamtcheck mit Fix-Hinweisen.
