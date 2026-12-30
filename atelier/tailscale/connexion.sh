#!/bin/sh
# La première connexion à Tailscale, lancée par installer.sh : elle affiche le lien et attend.
# Ce qu'elle enregistre dans /etat, le vrai conteneur le reprend.
mkdir -p /var/run/tailscale
tailscaled --tun=userspace-networking --statedir=/etat 2>/tmp/journal &
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S /var/run/tailscale/tailscaled.sock ] && break; sleep 1; done
echo "Le lien :"
tailscale up "$@" 2>&1 | while read -r l; do case "$l" in ""|*"To authenticate"*) ;; *) echo "  $l" ;; esac; done
tailscale status >/dev/null 2>&1 || { tail -5 /tmp/journal >&2; exit 1; }
kill $!; wait
