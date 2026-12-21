# Developer Environment: Plan

Stand: 2026-12-15 · Status: freigegeben

## Ziel

An einen neuen Linux-Rechner setzen, das Repo klonen, **einen** Installer ausführen, und danach ist alles wie auf dem Hauptrechner:

- dieselbe zsh mit Powerlevel10k und denselben Dotfiles, auf dem Host und in jeder Box
- dieselbe Dev-Box, gebaut aus einem Containerfile im Repo
- ein zentrales VS Code, das sich mit `code .` an die Box hängt
- Projekte unter `~/src`, mit frei wählbaren Git-Profilen je Ordner (z. B. `private`, `work`, Nebenprofile), GitHub und GitLab

Die Host-Distribution ist austauschbar. Bazzite ist das aktuelle System, aber kein Sonderfall.

## Grundprinzipien

1. **Der Host ist ein dünner Träger.** Alles Wertvolle liegt in Git (Config, Containerfiles, Dotfiles) oder in `$HOME` (Projekte, Runtimes). Secrets kommen aus dem Passwortmanager.
2. **Nichts Teures passiert automatisch.** Images werden nicht automatisch gebaut, Boxen nicht automatisch neu erstellt, Runtimes nicht automatisch installiert, und nichts wird automatisch aktualisiert.
3. **Nichts wird still gelöscht oder überschrieben.** Vorher gibt es ein Backup, eine Rückfrage oder einen `--dry-run`.
4. **Idempotent.** Jeder Schritt erkennt, was schon erledigt ist. Ein zweiter Lauf ändert nichts.
5. **Versionen sind gepinnt.** Tools, Plugins und Basis-Images haben feste Versionen. Updates heißen: Pin im Repo ändern.
6. **Klein anfangen.** Neue Funktionen kommen erst dazu, wenn sie wirklich fehlen.

## Architektur in Schichten

| Schicht | Was | Wo | Wie verwaltet |
|---|---|---|---|
| Host | bash, git, curl, zsh, podman/docker, distrobox | System | Host-Adapter (`atomic`, `dnf`, `apt`, `pacman`) installieren nur, was fehlt |
| Userland | chezmoi, mise, fzf, zoxide, Nerd Font, `dev` | `~/.local/bin`, `~/.local/share/fonts` | `host/userland.sh`, gepinnte Release-Binaries mit Checksumme |
| Dotfiles | zsh, p10k, git, ssh-config, mise-config, VS-Code-Settings | `$HOME` | chezmoi, Source ist dieses Repo (`.chezmoiroot` → `home/`) |
| Images | System-Pakete und Tools der Boxen | `images/<name>/Containerfile` | `dev build`, Tags `devenv-<name>:<datum>` + `:current` |
| Boxen | laufende Distrobox-Instanzen | Podman | `boxes/distrobox.ini` + `dev plan/apply/recreate` |
| Runtimes | Node, Python, Go, PHP, … | `~/.local/share/mise/<os>-<version>` | mise, nur explizit installieren |
| Projekte | Code + Abhängigkeiten | `~/src/{private,work}/…` | Git, Abhängigkeiten pro Projekt (pnpm, uv, composer) |
| Services | Datenbanken etc. | Podman auf dem Host | Compose pro Projekt |

### Host-Vertrag

Ein Host muss nur `bash`, `git`, `curl`, `zsh`, `podman` (oder `docker`) und `distrobox` bereitstellen. Der Adapter wird über `/etc/os-release` und ostree/bootc erkannt.

- Auf atomic-Systemen wird nichts automatisch gelayert. Fehlt etwas, gibt es einen Hinweis plus Rückfrage. Die einzige erlaubte Ausnahme ist zsh.
- Auf einem unbekannten System zeigt der Installer an, was fehlt, und macht mit dem Rest weiter.

### Shell

- zsh, Powerlevel10k, zsh-autosuggestions und zsh-syntax-highlighting sind **Pflicht** auf dem Host und in jeder Box.
- Die Plugins kommen über `.chezmoiexternal.toml`, gepinnt auf Tags. Es gibt keinen Plugin-Manager.
- Die Login-Shell wird mit Rückfrage auf zsh umgestellt.
- Es gibt **eine** `.zshrc`. Unterschiede zwischen Host und Box erkennt die Shell zur Laufzeit über `$CONTAINER_ID`. Optionale Overrides liegen in `~/.config/zsh/box/<name>.zsh`.
- Prompt: zwei Zeilen. Angezeigt werden Verzeichnis, Git-Branch und -Status sowie Node/Python/PHP/Java/Go über die nativen p10k-Segmente (die mise-Shims setzen `PATH`). Dazu der kube-Kontext, wenn `kubectl` läuft, und der Exit-Status.
- p10k wird nur noch eingeschränkt gepflegt (siehe `docs/decisions.md`). Ausweichoption ist Starship.

### Runtimes (mise)

- mise läuft auf dem Host und in den Boxen, gleiches Binary in `~/.local/bin`.
- `auto_install = false`, `not_found_auto_install = false`. Beim `cd` gibt es keine Netzwerkzugriffe.
- Idiomatic Version Files (`.nvmrc`, `.node-version`, `.python-version`, `.ruby-version`) sind explizit aktiviert.
- `MISE_DATA_DIR`, `CARGO_HOME` und `RUSTUP_HOME` werden pro Plattform (`<os-id>-<version>`) gesetzt. Boxen aus demselben Image teilen sich so die Runtimes, und ein Host mit anderer glibc bekommt einen eigenen Bereich. Paket-Caches (npm, pnpm, uv, pip, composer) sind plattformunabhängig und werden geteilt.
- Shell-Helfer: `mcurrent`, `minstall`, `mupgrade`, `mdoctor` als dünne Aliase auf mise.

### Images und Boxen

- **Containerfile ist die Wahrheit.** Ein neues Tool oder Paket kommt ins Containerfile, danach folgen `dev build`, dann `dev recreate` mit Rückfrage. `dev update <box>` macht beides.
- Basis: `registry.fedoraproject.org/fedora-toolbox:<version>`, die Version ist gepinnt.
- Ein `dev build` erzeugt `devenv-<name>:<YYYYMMDD-HHMM>` und verschiebt `:current`. `dev plan` meldet eine Box als veraltet, wenn ihre Image-ID nicht mehr der von `:current` entspricht.
- Boxen:
  - **`dev`** ist die Arbeitsbox.
  - **`vscode`** ist die zentrale VS-Code-Box.
  - Weitere Boxen gibt es nur mit konkretem Grund.
- `dev doctor` warnt, wenn in einer Box Pakete installiert sind, die nicht im Image stehen.
- Distrobox nutzt rootless Podman. In den Boxen läuft keine eigene Container-Engine. `DOCKER_HOST`/`CONTAINER_HOST` zeigen auf den Podman-Socket des Hosts.

### Storage

- In einer Box liegt nur, was aus dem Image wieder neu gebaut werden kann.
- Projekte liegen unter `~/src` (konfigurierbar) und sind über das geteilte Home in jeder Box unter **demselben Pfad** sichtbar. Liegt der Projektordner außerhalb von `$HOME`, mountet `dev` ihn unter identischem Pfad.
- Daten von Services liegen in benannten Volumes oder im Projektordner und sind in der Backup-Doku beschrieben.

### Git und SSH

- **Git-Profile statt fester Identitäten:** Jedes Profil verbindet einen Ordner (Standard `~/src/<profil>`) mit Name, E-Mail, SSH-Key und Host (GitHub, gitlab.com, eigener GitLab-Server).
  - Es gibt kein Pflichtprofil. Auf jedem Rechner werden nur die Profile angelegt, die dort gebraucht werden, z. B. auf dem Arbeitsrechner nur `work`. Nebenprofile kommen jederzeit dazu.
  - `dev git-profile add|list|remove`. Beim Bootstrap wird interaktiv angeboten, Profile anzulegen; das kann man überspringen.
  - Die Profile sind Maschinendaten (`~/.config/git/profiles/*.gitconfig`) und liegen nicht im Repo. `~/.gitconfig` bindet den generierten Index `~/.config/git/profiles.gitconfig` ein, der pro Profil ein `includeIf "gitdir:…"` enthält.
  - Außerhalb eines Profilordners verweigert git den Commit (`useConfigOnly`), statt eine falsche Identität zu raten. Optional kann ein Profil mit `--default` überall gelten.
- **GitHub und GitLab:** Der Weg ist SSH mit einem eigenen Key pro Profil (`core.sshCommand … IdentitiesOnly=yes`), der funktioniert mit jedem Host. Für HTTPS werden `gh` bzw. `glab` als Credential-Helper genutzt, wenn sie installiert sind.
- Die SSH-Keys liegen einmal in `~/.ssh` und kommen aus dem Passwortmanager. Fehlt ein Key, bietet `dev git-profile add` an, einen neuen zu erzeugen, und zeigt den Public Key zum Hinterlegen beim Host. `~/.ssh/config` wird von chezmoi verwaltet.
- Ein ssh-agent läuft auf dem Host, sein Socket gilt in allen Boxen.

### VS Code

- Es gibt **eine** VS-Code-Installation, und zwar in der Box `vscode` mit festem Fedora-Image und offiziellem Microsoft-Repo. Sie ist per `distrobox-export` ins App-Menü des Hosts exportiert.
- Dev Containers „Attach“ hängt VS Code an die Box `dev`. Die vscode-Box steuert Podman über den Host-Socket (`podman-remote`).
- `code` in der Box `dev` ist ein Wrapper. Er öffnet den aktuellen Ordner im zentralen VS Code, angehängt an die eigene Box.
- `dev` erzeugt pro Box eine Attached-Container-Config: `remoteUser` ist dein User, das Standard-Terminal ist zsh.
- **Risiko:** Die vscode-Box steuert die anderen Boxen über den Socket. Das wird zuerst als Prototyp nachgewiesen. Fallback ist VS Code nativ auf dem Host über den Adapter.

## Repo-Struktur

```text
developer-environment/
├── bootstrap.sh            # Einstieg auf einem neuen Rechner
├── .chezmoiroot            # → home
├── home/                   # chezmoi-Source (dot_zshrc, dot_p10k.zsh, dot_config/…)
├── host/
│   ├── adapters/           # atomic.sh dnf.sh apt.sh pacman.sh
│   ├── userland.sh         # Binaries + Font nach ~/.local
│   └── versions.env        # gepinnte Versionen + Checksummen
├── images/
│   ├── dev/Containerfile
│   └── vscode/Containerfile
├── boxes/distrobox.ini     # Soll-Zustand der Boxen
├── bin/dev                 # CLI
├── lib/                    # gemeinsame Bash-Bibliothek
├── tests/
│   ├── unit/               # bats
│   ├── hosts/              # Installer in frischen Distro-Containern
│   └── vm-checklist.md     # manuelle Abnahme in einer frischen VM
├── docs/                   # plan, tasks, decisions, README-Kapitel
└── Makefile                # make check / make test
```

## `dev`-CLI

| Befehl | Zweck |
|---|---|
| `dev setup [--stage …] [--yes] [--dry-run]` | alle Stufen: host → userland → dotfiles → shell → git → (images → boxes → doctor) |
| `dev git-profile add\|list\|remove` | Git-Identitäten pro Ordner verwalten |
| `dev status` | Ist-Zustand von Boxen, Images und Tools |
| `dev plan` | Abweichungen Soll/Ist (fehlende Box, veraltetes Image, unbekannte Box) |
| `dev apply` | fehlende Boxen anlegen; nichts wird gelöscht |
| `dev build <image\|all>` | Image bauen (nur explizit) |
| `dev recreate <box>` | Box aus `:current` neu erstellen (Rückfrage) |
| `dev update <box>` | build + recreate |
| `dev enter <box>` | in die Box wechseln |
| `dev doctor` | alles prüfen und konkrete Hinweise geben |
| `dev ssh-host add\|edit\|remove [name]` | SSH-Hosts in `~/.ssh/config.d` geführt anlegen/ändern/entfernen (`sshz add\|edit\|rm`) |
| `dev remote-shell [--remove] <host>…` | eigene zsh im VS-Code-Terminal auf SSH-Hosts (eigener Ordner, VS-Code-Profil dort) |

`bootstrap.sh` macht nur das Minimum, nämlich Host-Vertrag, Userland und `dev` in den PATH. Danach ruft es `dev setup` auf. Es gibt **einen** Codepfad.

## Testen

- `make check`: ShellCheck und hadolint, beide laufen im Container und brauchen deshalb nichts auf dem Host.
- `make test`: bats-Unit-Tests für Bibliothek und CLI.
- `make test-hosts`: Installer-Stufen `host,userland,dotfiles` in frischen Containern (Fedora, Ubuntu, Arch), jeweils zweimal hintereinander. Der zweite Lauf muss „nichts zu tun“ melden.
- **Abnahme in einer frischen VM** (`tests/vm-checklist.md`), z. B. mit GNOME Boxes: Bazzite und eine Nicht-Fedora-Distro, vom `git clone` bis `code .` in der Box.

## Bewusst nicht im Umfang

- Eigener Backup-Code: Backups laufen mit vorhandenen Tools, `docs/` listet, was gesichert werden muss.
- Eine Box pro Sprache.
- Automatische Updates jeglicher Art.
- Ein eigenes Host-OS-Image (BlueBuild o. ä.).
