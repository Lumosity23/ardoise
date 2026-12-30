#!/usr/bin/env bash
# Ardoise-atelier, sur ton serveur.
#   ./installer.sh                       installe (ou reprend l'installation là où elle s'est arrêtée)
#   ./installer.sh --adresse https://…   sans Tailscale : ton propre nom de domaine, déjà relié à 127.0.0.1:7420
#   ./installer.sh appareil              un nouveau lien (et son QR code) pour relier un appareil
#   ./installer.sh claude                connecte ton compte Claude, ou change de compte
#   ./installer.sh tailscale             se reconnecte à Tailscale, ou change de compte
#   ./installer.sh mettre-a-jour         reconstruit tout, avec la dernière version de Claude Code
set -euo pipefail
cd "$(dirname "$0")"
dire() { printf '\n\033[1m%s\033[0m\n' "$*"; }
rate() { printf '\n%s\n' "$*" >&2; exit 1; }
# .env : une ligne NOM=valeur, remplacée si elle existe
garder() { touch .env; chmod 600 .env; { grep -v "^$1=" .env || true; echo "$1=$2"; } > .env.neuf; mv .env.neuf .env; }
lu() { { grep "^$1=" .env 2>/dev/null || true; } | tail -1 | cut -d= -f2-; }

command -v docker >/dev/null || rate "Il faut Docker : https://docs.docker.com/engine/install/"
docker compose version >/dev/null 2>&1 || rate "Il faut « docker compose » (version 2) : https://docs.docker.com/compose/install/"
docker info >/dev/null 2>&1 || rate "Docker ne répond pas. Est-il lancé, et as-tu le droit de l'utiliser ? (sudo usermod -aG docker \$USER, puis reconnecte-toi)"

inviter() { dire "Relie un appareil : dans l'app Ardoise, Paramètres, « Ton atelier ». Colle ce lien, ou scanne le code."; docker compose exec -T ardoise node bin/inviter.js </dev/null; echo "Il sert une seule fois, pendant 10 minutes. Un autre : ./installer.sh appareil"; }
relie() { docker compose exec -T prof claude auth status </dev/null 2>/dev/null | grep -q '"loggedIn": *true'; }
claude_() { dire "Ton compte Claude : ouvre le lien, connecte-toi, puis colle ici le code."; docker compose exec prof claude auth login; docker compose restart prof >/dev/null 2>&1; }

# ce qu'un appareil trouvera : la porte de Tailscale mène-t-elle au tableau ?
verifier() {
  [ "$(lu COMPOSE_PROFILES)" = tailscale ] || return 0
  for _ in $(seq 1 20); do docker compose exec -T tailscale wget -q -T 5 -O /dev/null http://tableau.interne:7420/web/style.css </dev/null 2>/dev/null && return; sleep 2; done
  rate "L'atelier tourne, mais Tailscale ne le trouve pas. Regarde : docker compose logs tailscale ardoise"
}

case "${1:-}" in
  appareil) inviter; exit ;;
  claude) claude_; exit ;;
  mettre-a-jour) garder JOUR "$(date +%F-%H%M)"; docker compose build --pull; docker compose pull -q --ignore-buildable; docker compose up -d --wait --force-recreate; verifier; dire "À jour."; exit ;;
  --adresse) [[ "${2:-}" =~ ^https://[a-zA-Z0-9.-]+(:[0-9]+)?$ ]] || rate "Donne l'adresse comme ceci : --adresse https://ardoise.exemple.com"; garder ADRESSE "$2"; garder COMPOSE_PROFILES "" ;;
  tailscale) garder ADRESSE ""; garder TAILSCALE "" ;;
  "") ;;
  *) sed -n '2,8p' "$0" | cut -c3-; exit 2 ;;
esac

# --- les dossiers, à toi
moi=$(id -u) groupe=$(id -g "$(id -un)"); # le groupe de la personne, même lancé par « sg docker »
 [ "$moi" = 0 ] && moi=1000 groupe=1000
mkdir -p donnees/ardoise donnees/lien donnees/prof donnees/tailscale cours; chmod 700 donnees
[ "$(id -u)" = 0 ] && chown -R 1000:1000 donnees/ardoise donnees/lien donnees/prof
garder ATELIER_UID "$moi"; garder ATELIER_GID "$groupe"
[ -n "$(lu FUSEAU)" ] || garder FUSEAU "$(cat /etc/timezone 2>/dev/null || readlink /etc/localtime 2>/dev/null | sed 's|.*zoneinfo/||' || true)"
[ -n "$(lu FUSEAU)" ] || garder FUSEAU Europe/Brussels

# --- l'adresse, par Tailscale
etat() { ADRESSE=x docker compose --profile tailscale exec -T tailscale tailscale status --json </dev/null 2>/dev/null || true; }
champ() { sed -nE "s/^  \"$1\": \"(.*)\",?$/\1/p" | head -1; }
if [ -z "$(lu ADRESSE)" ]; then
  dire "1. L'adresse de ton atelier, avec Tailscale (gratuit pour un usage personnel)."
  garder COMPOSE_PROFILES tailscale
  # le conteneur de Tailscale abandonne au bout d'une minute : la première connexion se fait à part, sans limite
  if [ "$(lu TAILSCALE)" != relie ]; then
    ADRESSE=x docker compose stop tailscale >/dev/null 2>&1 || true
    echo "Ouvre le lien qui va s'afficher, puis connecte-toi (ou crée un compte). J'attends…"
    ADRESSE=x docker compose run --rm --no-deps -T --entrypoint sh tailscale /reglages/connexion.sh </dev/null || rate "Pas de connexion à Tailscale. Relance ./installer.sh quand tu veux."
    garder TAILSCALE relie
  fi
  ADRESSE=x docker compose up -d --no-deps tailscale
  s=
  for _ in $(seq 1 45); do s=$(etat | champ BackendState); [ "$s" = Running ] && break; sleep 2; done
  [ "$s" = Running ] || rate "Tailscale ne démarre pas. Regarde : docker compose logs tailscale. Pour te reconnecter : ./installer.sh tailscale"
  montre=
  for _ in $(seq 1 300); do
    nom=$(etat | tr -d '\n' | sed -nE 's/.*"CertDomains": *\[ *"([^"]+)".*/\1/p'); [ -n "$nom" ] && break
    [ -n "$montre" ] || { montre=1; printf '\nEncore un réglage, une seule fois. Ouvre https://login.tailscale.com/admin/dns\net active « MagicDNS », puis tout en bas « HTTPS Certificates ».\n\nJ'"'"'attends…\n'; }
    sleep 3
  done
  [ -n "${nom:-}" ] || rate "Le HTTPS n'est pas encore activé dans Tailscale. Relance ./installer.sh ensuite."
  garder ADRESSE "https://$nom"
fi

dire "2. Je construis l'atelier. La première fois, compte quelques minutes."
docker compose build
docker compose up -d --wait
verifier

dire "3. Ton prof."
if relie; then echo "Ton compte Claude est relié."
elif [ -t 0 ]; then claude_ || true; relie && echo "C'est relié." || echo "Pas encore relié. Quand tu veux : ./installer.sh claude"
else echo "Il reste à connecter ton compte Claude : ./installer.sh claude"; fi

dire "Ton atelier est prêt : $(lu ADRESSE)"
[ "$(lu COMPOSE_PROFILES)" = tailscale ] && echo "Installe aussi Tailscale sur ton téléphone, ta tablette et ton PC, avec le même compte : https://tailscale.com/download"
inviter
