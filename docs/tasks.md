# Aufgaben

Gebaut wird in Scheiben. Nach jeder Scheibe funktioniert etwas von Anfang bis Ende. Bei jeder Aufgabe gehören Tests und Doku dazu.

Legende: `[ ]` offen · `[~]` in Arbeit · `[x]` erledigt

## Scheibe 1: Klonen, installieren, gleiche Shell auf dem Host

- [x] 1.1 Repo-Grundgerüst, `Makefile` (`check`, `test-hosts`), README
- [x] 1.2 `lib/common.sh`: Logging, Rückfragen (`--yes`), `--dry-run`, OS-/Adapter-Erkennung, Backup-Helfer
- [x] 1.3 (atomic nur per Dry-Run auf Bazzite getestet) Host-Adapter `atomic`, `dnf`, `apt`, `pacman` + Prüfung des Host-Vertrags
- [x] 1.4 `host/userland.sh` + `host/versions.env`: chezmoi, mise, fzf, zoxide, Nerd Font (gepinnt, mit Checksumme)
- [x] 1.5 chezmoi-Source: `.chezmoiroot`, `.chezmoi.toml.tmpl` (Abfrage der Identitäten), `.chezmoiexternal.toml` (p10k + Plugins)
- [x] 1.6 zsh: `.zshrc` (Instant Prompt, Plugins, fzf, zoxide, mise, Box-Erkennung), Aliase, Funktionen
- [x] 1.7 `.p10k.zsh`: zweizeiliger Prompt mit allen gewünschten Segmenten
- [x] 1.8 Git: Basis-`.gitconfig`, **Git-Profile** (`dev git-profile`, keins Pflicht, Nebenprofile, GitHub + GitLab), SSH-Config
- [x] 1.9 mise: globale Config (kein Auto-Install, Idiomatic Files), `MISE_DATA_DIR` pro Plattform, Helfer
- [x] 1.10 `bootstrap.sh` + `bin/dev setup` (Stufen host/userland/dotfiles), Login-Shell mit Rückfrage
- [x] 1.11 Migration auf diesem Rechner: bestehende `.bashrc`/`.gitconfig` sichern, nvm → mise (Node 20 + 24)
- [x] 1.12 Tests: `make check` (ShellCheck, zsh-Syntax, bats), `make test-hosts`
- [x] 1.13 Doku: README-Kapitel „Neuer Rechner“, `docs/decisions.md`
- [x] 1.14 **Abnahme:** echter Lauf auf diesem Rechner (Shell-Start ohne Terminal ca. 0,16 s, mit Instant Prompt gefühlt sofort)

## Scheibe 2: Dev-Box und zentrales VS Code

- [x] 2.1 `images/dev/Containerfile` (fedora-toolbox, zsh, Build-Toolchain, Libs für mise, `podman-remote`, `code`-Wrapper)
- [x] 2.2 `boxes/distrobox.ini` + `dev build` / `apply` / `enter` / `status` / `plan` / `recreate` / `update`
- [x] 2.3 (vom Nutzer bestätigt: `code .` hängt sich ohne Nachfrage an `dev`, Terminal = zsh der Box) **Prototyp:** `images/vscode/Containerfile`, Export ins App-Menü, Attach an die Box `dev` über den Host-Socket
- [x] 2.4 (per chezmoi: `nameConfigs/dev.json`, verwaltete Einstellungen, Extensions in `home/.chezmoidata/vscode.yaml`, Copilot aus) Attached-Container-Config pro Box (`remoteUser`, zsh-Terminal), `dev.containers.dockerPath`
- [x] 2.5 Socket-Weitergabe in die Boxen: `DOCKER_HOST`/`CONTAINER_HOST`, ssh-agent
- [x] 2.6 **Abnahme:** `dev enter dev` → `cd ~/src/private/<repo>` → `code .` → Terminal ist zsh der Box, `node -v` passt zur `.nvmrc`

## Scheibe 2b: Box `esp` (vom Nutzer bestätigt)

- [x] 2b.1 (Box läuft; udev-Regeln als Stufe `usb`, auf dem Host noch auszuführen) `images/esp/Containerfile` + `[esp]` in `boxes/distrobox.ini`, USB/Seriell-Zugriff (keep-groups, dialout/udev)
- [x] 2b.2 Extensions pro Box (`vscode.yaml` → `box_extensions`). Dateien liegen geteilt in `~/.vscode-server`, die ESP-Extensions aktivieren sich aber nur in passenden Projekten (PlatformIO nur bei `platformio.ini`)
- [x] 2b.3 Attach-Config `esp.json`, `dev setup --stage vscode` pro Box (läuft auch aus einer Box heraus)
- [x] 2b.4 **Abnahme:** ESP-Projekt mit PlatformIO bauen und über USB flashen (2026-12-20: Blink-Test mit `esp32dev`/Arduino in der Box gebaut, über den Board-USB (CH340) geflasht, serielle Ausgabe geprüft; `code .` vom Nutzer bestätigt)

## Scheibe 3: `dev`-CLI vollständig

- [x] 3.1 Image-Tagging (`<datum>` + `:current`), `dev build all`
- [x] 3.2 `dev status` / `dev plan` (fehlend, veraltet, unbekannt)
- [x] 3.3 `dev recreate` / `dev update` mit Rückfrage und `--dry-run`
- [x] 3.4 `dev doctor` (Host, Userland, Dotfiles, Runtimes, Git-Profile, Boxen inkl. von Hand installierter Pakete, VS Code, USB)
- [x] 3.5 bats-Tests für Argumente und Fehlerfälle (`tests/unit`, 23 Tests, Fake-Container-Engine)

## Scheibe 4: Extras und Abnahme

- [x] 4.1 Terminal: Standard-Terminal bleibt; Stufe `terminal` setzt Schrift und Palette per gsettings (Ptyxis, GNOME Terminal)
- [ ] 4.2 Optionale Host-Extras: `host/flatpaks.txt`, optional `Brewfile`
- [ ] 4.3 Compose-Workflow für Services (Podman auf dem Host), Doku
- [x] 4.4 Doku: Backup und Migration → `docs/migration.md` (Troubleshooting steckt in `dev doctor`)
- [ ] 4.5 VM-Abnahme nach `tests/vm-checklist.md` (Bazzite + Nicht-Fedora)
- [ ] 4.6 Optional: Images über GitHub Actions nach GHCR bauen
- [x] 4.7 `dev remote-shell`: zsh-Setup auf SSH-Hosts, nur im VS-Code-Terminal (`ZDOTDIR` per Terminalprofil), schlanke zshrc in `remote/zsh/`

## Notizen für die Umsetzung

Gepinnte chezmoi-Externals für `home/.chezmoiexternal.toml` (Archive von `github.com/<repo>/archive/refs/tags/<tag>.tar.gz`, `stripComponents = 1`, kein automatischer Refresh):

| Plugin | Tag | sha256 (Archiv) |
|---|---|---|
| romkatv/powerlevel10k | v1.21.0 | `352e277a60dbdda0a2005758b0c20b35e04a315b98f06bb8a75ef649e9b8c881` |
| zsh-users/zsh-autosuggestions | v0.7.1 | `0df7affff21cd87ed298e6a3970ed08a1dd66a6efa676454ee5b091ad503badf` |
| zsh-users/zsh-syntax-highlighting | 0.8.0 | `5981c19ebaab027e356fe1ee5284f7a021b89d4405cc53dc84b476c3aee9cc32` |

Gelöste technische Punkte (siehe `docs/decisions.md`): p10k-Cache pro Kontext, gitstatusd-Warmup im Bootstrap, `sourceDir` über `.chezmoi.workingTree`.

Für die echte Abnahme (1.14) auf Bazzite noch offen:
- Der Bootstrap muss im eigenen Terminal laufen, weil `sudo usermod` ein Passwort braucht.
- Die bestehende `~/.gitconfig` wird gesichert und ersetzt. Die Identität kommt danach aus einem Git-Profil (`dev git-profile add private`). Der gh-Credential-Helper nutzt `gh` aus dem PATH statt eines festen Brew-Pfads.

## Feinschliff (2026-12-16)
- [x] `dev prune`: alte Image-Versionen löschen (behält die zwei neuesten, `:current` und alles in Benutzung)
- [x] `dev outdated`: Pins mit Upstream vergleichen (Tools, Plugins, Basis-Image-Digest, Hinweis auf neue Fedora-Version)
- [x] eza als `ls` (`ls --tree`, `lt`), gepinnt in `host/versions.env`
- [x] Eigener VS-Code-Server pro Box (Volume), Extensions pro Box in `images/<box>/extensions.txt`, Attach-Configs automatisch für jede Box

## Ideen
- [ ] `nettree` für SPS/Industrie-Netze (Studium): PROFINET-Geräte per DCP-Identify finden (Layer 2, Ethertype 0x8892, braucht Raw-Socket/`CAP_NET_RAW`), dazu bekannte OT-Ports nur per TCP-Connect prüfen (S7 102, Modbus 502, EtherNet/IP 44818, OPC UA 4840). Nur als ausdrückliche Option, nur in eigenen/Lab-Netzen mit Erlaubnis; nichts schreiben, keine Protokoll-Befehle an Steuerungen. Erst testen, wenn ein Lab-Netz verfügbar ist.
