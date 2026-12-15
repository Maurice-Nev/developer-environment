# Aufgaben

Gebaut wird in Scheiben. Nach jeder Scheibe funktioniert etwas von Anfang bis Ende. Bei jeder Aufgabe gehören Tests und Doku dazu.

Legende: `[ ]` offen · `[~]` in Arbeit · `[x]` erledigt

## Scheibe 1: Klonen, installieren, gleiche Shell auf dem Host

- [~] 1.1 Repo-Grundgerüst: `git init`, `.gitignore`, `.chezmoiroot`, Ordner ✔ · offen: `Makefile` (`check`, `test`), README-Stub
- [~] 1.2 (geschrieben, ungetestet) `lib/common.sh`: Logging, Rückfragen (`--yes`), `--dry-run`, OS-/Adapter-Erkennung, Backup-Helfer
- [~] 1.3 (geschrieben, ungetestet: `host/host.sh`, `host/adapters/*.sh`) Host-Adapter `atomic`, `dnf`, `apt`, `pacman` + Prüfung des Host-Vertrags
- [~] 1.4 (geschrieben, ungetestet) `host/userland.sh` + `host/versions.env`: chezmoi, mise, fzf, zoxide, Nerd Font (gepinnt, mit Checksumme)
- [ ] 1.5 chezmoi-Source: `.chezmoiroot`, `.chezmoi.toml.tmpl` (Abfrage der Identitäten), `.chezmoiexternal.toml` (p10k + Plugins)
- [ ] 1.6 zsh: `.zshrc` (Instant Prompt, Plugins, fzf, zoxide, mise, Box-Erkennung), Aliase, Funktionen
- [ ] 1.7 `.p10k.zsh`: zweizeiliger Prompt mit allen gewünschten Segmenten
- [ ] 1.8 Git: Basis-`.gitconfig` + `includeIf` für `private`/`work`, SSH-Config, ssh-agent
- [ ] 1.9 mise: globale Config (kein Auto-Install, Idiomatic Files), `MISE_DATA_DIR` pro Plattform, Helfer
- [ ] 1.10 `bootstrap.sh` + `bin/dev setup` (Stufen host/userland/dotfiles), Login-Shell mit Rückfrage
- [ ] 1.11 Migration auf diesem Rechner: bestehende `.bashrc`/`.gitconfig` sichern, nvm → mise (Node 20 + 24)
- [ ] 1.12 Tests: bats-Unit-Tests, `make test-hosts` (Fedora/Ubuntu/Arch, zwei Läufe)
- [ ] 1.13 Doku: README-Kapitel „Neuer Rechner“, `docs/decisions.md`
- [ ] 1.14 **Abnahme:** echter Lauf auf diesem Rechner (nach Freigabe), Shell-Start < 100 ms

## Scheibe 2: Dev-Box und zentrales VS Code

- [ ] 2.1 `images/dev/Containerfile` (fedora-toolbox, zsh, Build-Toolchain, Libs für mise, `podman-remote`, `code`-Wrapper)
- [ ] 2.2 `boxes/distrobox.ini` + minimales `dev build` / `dev apply` / `dev enter`
- [ ] 2.3 **Prototyp:** `images/vscode/Containerfile`, Export ins App-Menü, Attach an die Box `dev` über den Host-Socket
- [ ] 2.4 Attached-Container-Config pro Box (`remoteUser`, zsh-Terminal), `dev.containers.dockerPath`
- [ ] 2.5 Socket-Weitergabe in die Boxen: `DOCKER_HOST`/`CONTAINER_HOST`, ssh-agent
- [ ] 2.6 **Abnahme:** `dev enter dev` → `cd ~/src/private/<repo>` → `code .` → Terminal ist zsh der Box, `node -v` passt zur `.nvmrc`

## Scheibe 3: `dev`-CLI vollständig

- [ ] 3.1 Image-Tagging (`<datum>` + `:current`), `dev build all`
- [ ] 3.2 `dev status` / `dev plan` (fehlend, veraltet, unbekannt)
- [ ] 3.3 `dev recreate` / `dev update` mit Rückfrage und `--dry-run`
- [ ] 3.4 `dev doctor` (Host, Userland, Dotfiles, Boxen, VS Code, manuell installierte Pakete)
- [ ] 3.5 bats-Tests für Argumente und Fehlerfälle

## Scheibe 4: Extras und Abnahme

- [ ] 4.1 Entscheidung Terminal-Emulator (Datei-Config wie Ghostty/Kitty/WezTerm vs. Standard-Terminal + dconf)
- [ ] 4.2 Optionale Host-Extras: `host/flatpaks.txt`, optional `Brewfile`
- [ ] 4.3 Compose-Workflow für Services (Podman auf dem Host), Doku
- [ ] 4.4 Doku: Backup und Migration (SSH/GPG, Volumes), Troubleshooting, Workflows
- [ ] 4.5 VM-Abnahme nach `tests/vm-checklist.md` (Bazzite + Nicht-Fedora)
- [ ] 4.6 Optional: Images über GitHub Actions nach GHCR bauen

## Notizen für die Umsetzung

Gepinnte chezmoi-Externals für `home/.chezmoiexternal.toml` (Archive von `github.com/<repo>/archive/refs/tags/<tag>.tar.gz`, `stripComponents = 1`, kein automatischer Refresh):

| Plugin | Tag | sha256 (Archiv) |
|---|---|---|
| romkatv/powerlevel10k | v1.21.0 | `352e277a60dbdda0a2005758b0c20b35e04a315b98f06bb8a75ef649e9b8c881` |
| zsh-users/zsh-autosuggestions | v0.7.1 | `0df7affff21cd87ed298e6a3970ed08a1dd66a6efa676454ee5b091ad503badf` |
| zsh-users/zsh-syntax-highlighting | 0.8.0 | `5981c19ebaab027e356fe1ee5284f7a021b89d4405cc53dc84b476c3aee9cc32` |

Offene technische Punkte:
- p10k Instant-Prompt-Cache (`$XDG_CACHE_HOME/p10k-instant-prompt-<user>.zsh`) wäre zwischen Host und Boxen geteilt. Lösung prüfen: Cache-Pfad pro Box trennen, ohne die anderen Caches zu trennen.
- gitstatusd lädt p10k beim ersten Shell-Start herunter. Damit das nicht später passiert, soll `bootstrap.sh` nach `chezmoi apply` einmal `zsh -ic exit` ausführen.
- chezmoi-Config: `sourceDir` auf den Repo-Root setzen (`.chezmoi.workingTree`) und mit `.chezmoiroot` im Container-Test verifizieren.
