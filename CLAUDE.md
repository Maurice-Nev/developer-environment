# CLAUDE.md

Kontext für Claude-Sessions in diesem Repo, auf dem Host und in den Boxen.
Ausführlich: [docs/plan.md](docs/plan.md), Entscheidungen: [docs/decisions.md](docs/decisions.md), Stand: [docs/tasks.md](docs/tasks.md).

## Ziel
Neuer Linux-Rechner → `git clone` → `./bootstrap.sh`. Danach ist alles wie auf dem Hauptrechner: zsh + Powerlevel10k, Dotfiles (chezmoi), Runtimes (mise), Dev-Boxen aus Containerfiles (Distrobox), ein zentrales VS Code in einer Box. Die Host-Distribution ist austauschbar. Aktuell läuft Bazzite-DX 45 (atomic; Boxen weiter auf Fedora 44).

## Regeln
- Nichts Teures oder Zerstörerisches automatisch: Images nur mit `dev build`, Boxen nur mit Rückfrage neu erstellen, Runtimes nie automatisch installieren.
- Was in eine Box gehört, kommt ins Containerfile (`images/<box>/Containerfile`), nie per `dnf install` in die laufende Box.
- Versionen sind gepinnt: Tools in `host/versions.env`, Plugins in `home/.chezmoiexternal.toml`, Basis-Image per Digest.
- Keine Secrets und keine persönlichen Daten im Repo. Git-Identitäten sind Maschinendaten (`dev git-profile`).
- Doku auf Deutsch, Code und Kommentare auf Englisch.
- Vor jedem Commit `make check` (ShellCheck, zsh-Syntax, bats-Tests in `tests/unit`; läuft im Container). Größere Änderungen am Bootstrap: `make test-hosts` (Fedora/Ubuntu/Arch-Container).
- Commit/Push nach jeder abgeschlossenen Aufgabe. Der Nutzer hat das Pushen nach `origin` (GitHub, privat) freigegeben.

## Wo was läuft
- **Host-Terminal**: Boxen/Images verwalten, also `dev status|plan|apply|build|recreate|update`, `dev setup`, `dev git-profile`. Kein `dev recreate <box>` aus derselben Box heraus.
- **Box `dev`**: entwickeln. `code .` hängt das zentrale VS Code an die Box.
- **Box `vscode`**: nur VS Code (Microsoft-Repo). `code` auf dem Host startet es (`~/.local/bin/code`); das VS Code des Host-Images ist im Menü ausgeblendet.
- Pfad-Falle: Auf dem Host ist `/home` → `/var/home`, in Boxen ist `/home/maurice` ein echter Ordner. Claude-Sessions aus Host-Zeiten liegen unter dem `/var/home/...`-Pfad: `cd /var/home/maurice/src/...` und dann `claude --resume`.

## Aufbau
- `bootstrap.sh` → `bin/dev setup` (Stufen: host, userland, dotfiles, shell, terminal, git, usb, vscode)
- `lib/` (common, dotfiles, gitprofiles, boxes, vscode, usb, doctor, terminal, outdated, remoteshell), `remote/` (Shell für SSH-Hosts), `host/` (Adapter atomic/dnf/apt/pacman, userland.sh, versions.env)
- `home/` = chezmoi-Source (`.chezmoiroot`); Daten in `home/.chezmoidata/` (z. B. `vscode.yaml`: Settings und Extensions)
- `vscode/extensions/<name>/` eigene VS-Code-Extensions (Stufe `vscode` packt per `lib/vscode-vsix.py` und installiert bei neuer Version; `devenv-tools`: Seitenleiste „Servers“ mit den Hosts aus `~/.ssh/config.d` (Gruppe = `# vscode-group:` oder Dateiname, Adresse per `ssh -G`); ersetzt Project Manager)
- `images/<name>/Containerfile` und `images/<name>/extensions.txt`, `boxes/distrobox.ini`
- `tests/unit/*.bats` (bats, Fake-Engine), `tests/hosts/run.sh`, `Makefile`

## Stand (2026-12-16)
Fertig und auf diesem Rechner im Einsatz:
- Bootstrap, gleiche Shell, Git-Profile
- mise: Node 20 und 24, nvm entfernt
- Boxen `dev`, `esp` und `vscode`, `code .` mit Attach, Extensions pro Box per `dev setup --stage vscode`
- Copilot aus
- Prompt: p10k rainbow mit runden Kanten, Farben Rot/Stahlgrau/Schwarz passend zum ASCII-Banner (`home/dot_config/zsh/banner.ans`); Palette in `home/dot_config/zsh/p10k-theme.zsh`
- `dev doctor` (read-only Gesamtcheck mit Fix-Hinweisen), bats-Unit-Tests
- `dev prune` (alte Images), `dev outdated` (Pins prüfen), `ls` = eza mit `--tree`, Ptyxis-Palette per Stufe `terminal`
- Umzug/Backup: `docs/migration.md`
- Projekt-Helfer (`home/dot_config/zsh/project.zsh`): `p`, `pi`, `prep`, `cheat`, `.venv` automatisch beim `cd`; fehlende Runtimes nur in Git-Projekten und nur, wenn das Projekt selbst die Version verlangt: Hinweis einmal beim Betreten, Prompt-Segment `devenv_missing` (geprüft bei `cd` und nach prep/minstall/mise); mises eigene Warnung ist aus (`status.missing_tools = "never"`). Dazu Segment `virtualenv`
- `dev remote-shell <host>`: Prompt/Aliase/Plugins auf SSH-Hosts, nur im VS-Code-Terminal. Ordner `~/.local/share/devenv-shell-<owner>` als `ZDOTDIR`, gesetzt von einem Terminalprofil in `~/.vscode-server/data/Machine/settings.json` des Hosts. Schlanke zshrc in `remote/zsh/` (gemeinsame Teile mit `home/dot_zshrc` synchron halten), Plugins, gitstatusd sowie eza/fzf/zoxide (statisch, aus `~/.local/bin`) kommen von diesem Rechner; `cheat`/`whereami` in Server-Variante (`remote/zsh/remote.zsh`). Ausführliche Hilfe: `cheat BEFEHL` / `man BEFEHL` (`home/dot_config/zsh/help.zsh`, Themen als `help/*.txt`; auf Server gehen `REMOTESHELL_HELP` + `remote/zsh/help/`). Neue eigene Befehle bekommen ein Hilfethema und eine `cheat`-Zeile; was lokal und auf Servern gilt, steht einmal in `_cheat_shared` (`help.zsh`), `tests/unit/cheat.bats` prüft, dass jeder Alias/jede Funktion aus `aliases.zsh`/`functions.zsh` in `cheat` auftaucht. `sshz <host>` (in `functions.zsh`) = `ssh -P devenv <host>`; der Startbefehl steht in `home/private_dot_ssh/config` (`Match tagged devenv`, Ordner per `%u`), damit die Befehlszeile im Ptyxis-Titel kurz bleibt. `sshz list` listet Hosts, `sshz add|edit|rm` = `dev ssh-host` (`add --scan [NET]`: Auswahl aus `nettree --devices`). `sshz export|import` = `dev ssh-backup|ssh-restore` (`lib/sshbackup.sh`, gpg symmetrisch, Passwort selbst zweimal gelesen und per fd 3 übergeben; Stand in `$DEVENV_STATE_DIR/ssh-backup.txt` für `dev doctor`) (`lib/sshhosts.sh`, Blöcke pro Host in `~/.ssh/config.d/<gruppe>.conf`, verwaltete Schlüssel HostName/User/Port/IdentityFile/IdentitiesOnly, Rest bleibt; Tests nutzen `DEVENV_SSH_CONFIG_D`/`DEVENV_SSH_KNOWN_HOSTS`). Homelab: `labstatus`, `labdisk`, `labcopy`, `sshz run`, `fwd`, `certs`, `myip` = `dev lab status|disk|copy|run|fwd|certs|myip` (`labcopy`: ohne Argumente geführt per fzf als Ordner-Browser (ein `find -maxdepth 1` pro Schritt über einen SSH-Master, ←/`..` hoch, Pfad tippen = Sprung, Suche 5 Ebenen tief, Vorschau `ls`); `local:/pfad` bzw. `/pfad` = dieser Rechner, dann rsync im Vordergrund; sonst rsync direkt Server→Server bzw. auf dem Host selbst, Login per einmal weitergereichtem Agent-Key über einen SSH-Master auf der Quelle, Known-Host-Zeile aus unserer `known_hosts`, Job-Ordner `~/.local/state/devenv-labcopy/ID` auf der Quelle, lokale Liste `$XDG_STATE_HOME/devenv/labcopy.tsv`, nie `--delete`) (`lib/lab.py`, importiert `nettree.py`; Maschinendaten `~/.config/devenv/certs.txt`, `net-names.tsv`). `nettree` (`--services`, `--watch`, `--mermaid`, `name`) = `dev net` (`lib/nettree.py`, nur Standardbibliothek, liest nur: `ip -j`, nmcli, ping, ein SSH-Probe pro Host, Proxmox-Gäste aus `/etc/pve/*/*.conf` + ARP). VS Code: Hosts erscheinen in der Seitenleiste „Servers“ (`devenv-tools`), sie folgt `config.d` selbst. `sshz vscode HOST|all` = `dev vscode-server` (`lib/vscodeserver.sh`): kopiert VS Code Server + CLI per SSH auf Hosts (`~/.vscode-server/code-<commit>`, `cli/servers/Stable-<commit>/server`), Dateien für genau den Commit des VS Code im Image, geladen beim `dev build vscode` (`images/vscode/server/fetch.sh` → `/opt/vscode-server`, nur x64, `VSCODE_SERVER_ARCHES`), lokal zwischengespeichert in `$DEVENV_STATE_DIR/vscode-server/<commit>`; dazu `remote.SSH.localServerDownload: always`. `sshz add` bietet es nach dem Login-Test an. SSH-Hosts selbst sind Maschinendaten (`~/.ssh/config.d/`), nicht im Repo
- VS Code schreibt seinen Git-Credential-Helper nach `/etc/gitconfig` der Box statt ins geteilte `~/.gitconfig` (`dev.containers.gitCredentialHelperConfigLocation: system`)

Bekannte Probleme:
- Die Claude-Code-Extension lädt im angehängten VS Code nicht (leeres Panel). Sie ist aus den Box-Extensions entfernt. In der Box stattdessen die CLI `claude` nutzen.
- Die zsh-Startzeit ohne Terminal liegt bei ca. 0,16 s; im Terminal kaschiert das der Instant Prompt.

## Box `esp` (2026-12-16)
- `images/esp/Containerfile` (FROM devenv-dev:current, dazu python3, usbutils, picocom), `[esp]` in `boxes/distrobox.ini`.
- `pio` und `esptool` sind Wrapper in `images/esp/bin/` (→ `/usr/local/bin`) für das PlatformIO in `~/.platformio`. Dessen venv kommt absichtlich nicht in den PATH, es würde `python` und `pip` verdecken. `esptool` ist die Kopie, mit der PlatformIO auch flasht.
- USB: Setup-Stufe `usb` installiert die PlatformIO-udev-Regeln (gepinnt in `host/versions.env`) nach `/etc/udev/rules.d`. Sie braucht sudo und muss auf dem Host laufen.
- Extensions pro Box in `images/<box>/extensions.txt` (neben dem Containerfile), zusätzlich zu den globalen `local_extensions` in `vscode.yaml`. Jede Box hat ein eigenes `~/.vscode-server` (Host-Seite `~/.local/share/devenv/vscode-server/<box>`): Volume nach `/var/lib/devenv/vscode-server`, ein `init_hooks`-Bind legt es über `~/.vscode-server`. Ein Volume direkt auf `~/.vscode-server` überdeckt distrobox mit dem Home (war bis 2026-12-21 so: alle Boxen teilten sich den Ordner). `dev doctor` prüft das per Inode in der Box. Installiert mit `dev setup --stage vscode` über `podman exec`; Attach-Configs (`nameConfigs/<box>.json`) erzeugt dieselbe Stufe für jede Box.
- Abnahme erledigt (2026-12-20): Blink-Test (`esp32dev`, Arduino) in der Box gebaut, über den USB-Anschluss des Boards (CH340, `/dev/ttyUSB0`) geflasht, serielle Ausgabe geprüft. `code .` (VS Code an die Box angehängt) funktioniert ebenfalls, vom Nutzer bestätigt.

## Danach
VM-Abnahme, GitHub Actions, Flatpak-Liste (siehe `docs/tasks.md`).
