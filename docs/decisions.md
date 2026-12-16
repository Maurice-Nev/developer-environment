# Entscheidungen

Kurz und datiert: was entschieden wurde und warum. Neue Einträge unten anfügen.

## 2026-12-15: Host ist austauschbar
Bazzite ist das aktuelle System, aber der Wechsel auf eine andere Distribution soll ohne Umbau gehen. Deshalb gibt es einen minimalen Host-Vertrag mit kleinen Adaptern (atomic, dnf, apt, pacman). Alle Tools werden als gepinnte Binaries nach `~/.local` installiert, nicht über den Paketmanager oder Brew.

## 2026-12-15: zsh + Powerlevel10k sind Pflicht, überall
Auf dem Host und in jeder Box gilt dieselbe Shell, damit beim Wechsel keine Umgewöhnung nötig ist. Die Plugins sind per chezmoi-Externals auf Tags und sha256 gepinnt. Es gibt keinen Plugin-Manager.

## 2026-12-15: Powerlevel10k trotz eingeschränkter Wartung
Das README sagt „very limited support“, das letzte Release ist v1.21.0 vom 2026-11. Es funktioniert und ist schnell. Risiko: künftige zsh-Änderungen. Ausweichoption: Starship. Wird nicht automatisch ersetzt.

## 2026-12-15: Boxen über Containerfiles
Ein neues Tool oder Paket kommt ins Containerfile, danach folgen `dev build` und `dev recreate`. Pakete werden nie per Hand in eine laufende Box installiert. Projekte, Home und Runtimes liegen außerhalb der Box, deshalb ist Neuerstellen gefahrlos.

## 2026-12-15: Eine Box `dev` + eine zentrale VS-Code-Box
Bei geteiltem Home bringen mehrere Boxen kaum Isolation. Die Isolation kommt von mise und projektlokalen Abhängigkeiten. VS Code läuft in einer festen Fedora-Box und hängt sich per Dev Containers an `dev`. Das muss als Prototyp noch nachgewiesen werden.

## 2026-12-15: Binärdaten pro Plattform getrennt
`MISE_DATA_DIR`, `CARGO_HOME`, `RUSTUP_HOME` und `GOPATH` liegen unter `…/<os-id>-<version>`. Boxen aus demselben Image teilen sich die Runtimes, ein Host mit anderer glibc bekommt eigene. Paket-Caches (npm, uv, pip, composer, Go-Module) sind plattformunabhängig und werden geteilt.

## 2026-12-16: p10k-Instant-Prompt-Cache pro Kontext
p10k liest `XDG_CACHE_HOME` nur beim Laden. `.zshrc` setzt den Wert deshalb nur dafür auf `~/.cache/p10k/<host|box>`, damit Host und Boxen sich den gecachten Prompt nicht gegenseitig überschreiben. Alle anderen Caches bleiben geteilt.

## 2026-12-16: Login-Shell über `sudo usermod`
Bazzite hat kein `chsh`, und `chsh` fragt sonst nach dem Passwort. `usermod` über sudo funktioniert auf allen getesteten Distributionen, `chsh` ist der Fallback.

## 2026-12-16: Git-Profile statt fester private/work-Identitäten
Nicht jeder Rechner hat jedes Konto, z. B. hat der Arbeitsrechner nur `work`. Deshalb gibt es kein Pflichtprofil: Profile werden pro Rechner mit `dev git-profile add` angelegt, Nebenprofile jederzeit. Sie sind Maschinendaten und nicht im Repo. SSH mit einem Key pro Profil macht das unabhängig vom Host (GitHub, gitlab.com, eigenes GitLab).

## 2026-12-16: Fedora-Ableger teilen den Plattform-Schlüssel, mise-Shims im PATH
Bazzite (`ID=bazzite`, `ID_LIKE=fedora`) ist technisch Fedora 44. Der Schlüssel `bazzite-44` trennte Host und Box (`fedora-44`) unnötig: Node, das auf dem Host installiert war, fehlte in der Box. Fedora-Ableger zählen jetzt als `fedora-<version>`. Außerdem stehen die mise-Shims in `.zshenv` im PATH, damit Runtimes auch in nicht-interaktiven Prozessen verfügbar sind (VS-Code-Server, Extension-Hooks, Skripte). Interaktive Shells nutzen weiter `mise activate`.
