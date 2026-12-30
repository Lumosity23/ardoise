#!/usr/bin/env bash
# lecon.sh <dossier de sortie, nouveau>     joue integration_test dans la vraie app, sur un écran caché
O=$1; mkdir -p "$O"
export DISPLAY=:98 HOME=$(mktemp -d) XDG_RUNTIME_DIR=$(mktemp -d) PUB_CACHE=/home/ubuntu/.pub-cache
export LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11 WEBKIT_DISABLE_DMABUF_RENDERER=1
mkdir -p "$HOME/Documents"
Xvfb :98 -screen 0 1400x900x24 +extension GLX >/dev/null 2>&1 &
sleep 1; eval "$(dbus-launch --sh-syntax)"; echo -n essai | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1
(until [ -f "$O/ecran-pret" ]; do sleep .5; done; import -window root "$O/ecran.png") &
ARDOISE_PHOTOS=$O timeout 900 flutter test integration_test -d linux; echo "fin $?"
