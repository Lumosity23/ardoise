#!/usr/bin/env bash
# Ardoise-atelier, en partant de rien, sur un ordinateur sous Linux :
#   curl -fsSL https://github.com/Lumosity23/ardoise/releases/latest/download/atelier.sh | bash
# Il installe Docker s'il manque (il demande avant), prend la dernière version de l'atelier dans ~/ardoise-atelier, puis lance installer.sh.
# La même commande, plus tard, met l'atelier à jour. Tes données (donnees/, cours/, .env) ne sont jamais touchées.
set -euo pipefail

SOURCE=${ARDOISE_SOURCE:-https://github.com/Lumosity23/ardoise/releases/latest/download/atelier.tar.gz}
OU=${ARDOISE_ATELIER:-$HOME/ardoise-atelier}
dire() { printf '\n\033[1m%s\033[0m\n' "$*"; }
rate() { printf '\n%s\n' "$*" >&2; exit 1; }
# lancé par « curl … | bash », l'entrée est le script lui-même : les réponses viennent du clavier
demander() { local r; [ -r /dev/tty ] && { true </dev/tty; } 2>/dev/null || rate "Lance cette commande dans un terminal."; printf '%s [O/n] ' "$1"; read -r r </dev/tty; [[ -z "$r" || "$r" =~ ^[oOyY] ]]; }

commencer() {
  [ "$(uname -s)" = Linux ] || rate "L'atelier s'installe sur un ordinateur sous Linux qui reste allumé."
  case "$(uname -m)" in x86_64|aarch64|arm64) ;; *) rate "Il faut un ordinateur 64 bits." ;; esac
  command -v curl >/dev/null || rate "Il faut « curl » : sudo apt install curl"
  local root=; [ "$(id -u)" = 0 ] || root=sudo

  if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    dire "Il manque Docker, le programme qui fait tourner l'atelier."
    demander "Je l'installe, avec le script officiel de Docker ? Ton mot de passe peut être demandé." || rate "D'accord. Quand Docker est là, relance la même commande : https://docs.docker.com/engine/install/"
    echo "J'installe Docker. Compte quelques minutes, rien ne s'affiche pendant ce temps."
    local script; script=$(mktemp); curl -fsSL https://get.docker.com -o "$script"
    $root sh "$script" >"$script.journal" 2>&1 || { tail -15 "$script.journal" >&2; rate "Docker ne s'est pas installé. Voir https://docs.docker.com/engine/install/"; }
    rm -f "$script" "$script.journal"; echo "Docker est installé."
  fi
  $root docker info >/dev/null 2>&1 || { $root systemctl enable --now docker >/dev/null 2>&1 || true; sleep 3; $root docker info >/dev/null 2>&1 || rate "Docker est installé mais ne démarre pas. Redémarre l'ordinateur, puis relance la même commande."; }
  if [ -n "$root" ] && ! id -nG "$(id -un)" | grep -qw docker; then sudo usermod -aG docker "$(id -un)"; fi

  dire "Je prends l'atelier."
  local neuf; neuf=$(mktemp -d); curl -fsSL "$SOURCE" | tar xz -C "$neuf" || rate "Le téléchargement a raté. Relance la même commande."
  [ -f "$neuf/atelier/installer.sh" ] || rate "Ce téléchargement n'est pas l'atelier."
  mkdir -p "$OU/atelier/cours"
  # tout est remplacé, sauf ce qui est à toi
  find "$OU/atelier" -mindepth 1 -maxdepth 1 ! -name donnees ! -name cours ! -name .env -exec rm -rf {} +; rm -rf "$OU/assets"
  [ ! -e "$OU/atelier/cours/LISEZ-MOI.md" ] || rm -rf "$neuf/atelier/cours"
  cp -R "$neuf/." "$OU/"; rm -rf "$neuf"; echo "Il est dans $OU"

  cd "$OU/atelier"; local quoi=(); if grep -qs '^ADRESSE=https' .env && [ -d donnees/ardoise/config ]; then quoi=(mettre-a-jour); fi
  # le droit d'utiliser Docker, donné à l'instant, ne vaut qu'à la prochaine connexion : sg le prend tout de suite
  if docker info >/dev/null 2>&1; then exec ./installer.sh "${quoi[@]}" </dev/tty; else exec sg docker -c "./installer.sh ${quoi[*]:-}" </dev/tty; fi
}
commencer
