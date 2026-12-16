# CLAUDE.md

Kontext für Claude-Sessions in diesem Repo, auf dem Host und in den Boxen.
Ausführlich: [docs/plan.md](docs/plan.md), Entscheidungen: [docs/decisions.md](docs/decisions.md), Stand: [docs/tasks.md](docs/tasks.md).

## Ziel
Neuer Linux-Rechner → `git clone` → `./bootstrap.sh`. Danach ist alles wie auf dem Hauptrechner: zsh + Powerlevel10k, Dotfiles (chezmoi), Runtimes (mise), Dev-Boxen aus Containerfiles (Distrobox), ein zentrales VS Code in einer Box. Die Host-Distribution ist austauschbar. Aktuell läuft Bazzite-DX 44 (atomic).

## Regeln
- Nichts Teures oder Zerstörerisches automatisch: Images nur mit `dev build`, Boxen nur mit Rückfrage neu erstellen, Runtimes nie automatisch installieren.
- Was in eine Box gehört, kommt ins Containerfile (`images/<box>/Containerfile`), nie per `dnf install` in die laufende Box.
- Versionen sind gepinnt: Tools in `host/versions.env`, Plugins in `home/.chezmoiexternal.toml`, Basis-Image per Digest.
- Keine Secrets und keine persönlichen Daten im Repo. Git-Identitäten sind Maschinendaten (`dev git-profile`).
- Doku auf Deutsch, Code und Kommentare auf Englisch.
- Vor jedem Commit `make check` (ShellCheck + zsh-Syntax, läuft im Container). Größere Änderungen am Bootstrap: `make test-hosts` (Fedora/Ubuntu/Arch-Container).
- Commit/Push nach jeder abgeschlossenen Aufgabe. Der Nutzer hat das Pushen nach `origin` (GitHub, privat) freigegeben.

## Wo was läuft
- **Host-Terminal**: Boxen/Images verwalten, also `dev status|plan|apply|build|recreate|update`, `dev setup`, `dev git-profile`. Kein `dev recreate <box>` aus derselben Box heraus.
- **Box `dev`**: entwickeln. `code .` hängt das zentrale VS Code an die Box.
- **Box `vscode`**: nur VS Code (Microsoft-Repo). `code` auf dem Host startet es (`~/.local/bin/code`); das VS Code des Host-Images ist im Menü ausgeblendet.
- Pfad-Falle: Auf dem Host ist `/home` → `/var/home`, in Boxen ist `/home/maurice` ein echter Ordner. Claude-Sessions aus Host-Zeiten liegen unter dem `/var/home/...`-Pfad: `cd /var/home/maurice/src/...` und dann `claude --resume`.

## Aufbau
- `bootstrap.sh` → `bin/dev setup` (Stufen: host, userland, dotfiles, shell, git, vscode)
- `lib/` (common, dotfiles, gitprofiles, boxes, vscode), `host/` (Adapter atomic/dnf/apt/pacman, userland.sh, versions.env)
- `home/` = chezmoi-Source (`.chezmoiroot`); Daten in `home/.chezmoidata/` (z. B. `vscode.yaml`: Settings und Extensions)
- `images/<name>/Containerfile`, `boxes/distrobox.ini`
- `tests/hosts/run.sh`, `Makefile`

## Stand (2026-12-16)
Fertig und auf diesem Rechner im Einsatz:
- Bootstrap, gleiche Shell, Git-Profile
- mise: Node 20 und 24, nvm entfernt
- Boxen `dev` und `vscode`, `code .` mit Attach, Extensions pro Box per `dev setup --stage vscode`
- Copilot aus

Bekannte Probleme:
- Die Claude-Code-Extension lädt im angehängten VS Code nicht (leeres Panel). Sie ist aus den Box-Extensions entfernt. In der Box stattdessen die CLI `claude` nutzen.
- Die zsh-Startzeit ohne Terminal liegt bei ca. 0,16 s; im Terminal kaschiert das der Instant Prompt.

## Nächster Schritt: Box `esp` (vom Nutzer bestätigt)
Eigene Box für ESP-Entwicklung (PlatformIO, Wokwi):
1. `images/esp/Containerfile`: Basis wie `dev`, dazu python3, PlatformIO-Abhängigkeiten, usbutils.
2. `[esp]` in `boxes/distrobox.ini`. USB/Seriell: `/dev` ist in Distrobox geteilt. Zugriff auf `/dev/ttyUSB*`/`ttyACM*` braucht `--group-add keep-groups` (`additional_flags`) und auf dem Host passende udev-Regeln bzw. die Gruppe `dialout`. Test mit angestecktem Board.
3. Extensions pro Box trennen. `vscode.yaml` bekommt Listen pro Box (`dev`: Python, Pylance, debugpy, Python Envs, Container Tools; `esp`: PlatformIO, Wokwi, C/C++). Problem: `~/.vscode-server` liegt im geteilten Home, also sähe jede Box alle Extensions. Lösung prüfen: eigenes Server-/Extensions-Verzeichnis pro Box (z. B. per Attach-Config oder `remote.SSH`-ähnlicher Einstellung für Dev Containers), sonst eigenes Home für `esp`.
4. Attach-Config `nameConfigs/esp.json` analog zu `dev.json`, `dev setup --stage vscode` pro Box.

Danach: `dev doctor` (Scheibe 3.4), bats-Tests, VM-Abnahme, Terminal-Emulator-Entscheidung (siehe `docs/tasks.md`).
