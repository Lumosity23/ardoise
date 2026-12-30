#!/usr/bin/env bash
# essai.sh <dossier de sortie> <actions>     ouvre l'app compilée sur un écran caché, comme à la première installation
#   Dans <actions> : « photo nom », « clic x y », « glisse x0 y0 x1 y1 », « tape texte », « touche Return », « relance ».
set -u
O=$1; A=$2; B=${BUNDLE:-/app/build/linux/x64/release/bundle}; mkdir -p "$O"
export DISPLAY=:97 HOME=${MAISON:-$(mktemp -d)} LANG=fr_FR.UTF-8 LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11 WEBKIT_DISABLE_DMABUF_RENDERER=1
export XDG_RUNTIME_DIR=$(mktemp -d); chmod 700 "$XDG_RUNTIME_DIR"
mkdir -p "$HOME/Documents" "$HOME/bin"; printf '#!/bin/sh\necho "$HOME/Documents"\n' > "$HOME/bin/xdg-user-dir"; chmod +x "$HOME/bin/xdg-user-dir"; export PATH=$HOME/bin:$PATH
Xvfb :97 -screen 0 1400x900x24 +extension GLX > "$O/ecran.log" 2>&1 & X=$!; sleep 1
eval "$(dbus-launch --sh-syntax)"; echo -n essai | gnome-keyring-daemon --unlock --components=secrets > /dev/null 2>&1
ouvrir() {
  "$B/ardoise" --verbose >> "$O/app.log" 2>&1 & APP=$!
  for _ in $(seq 60); do W=$(xdotool search --onlyvisible --name . 2>/dev/null | tail -1); [[ -n $W ]] && break; sleep .25; done
  xdotool windowmove "$W" 0 0 windowsize "$W" 1400 900; sleep 4
}
photo() { import -window root "$O/$1.png"; }
clic() { xdotool mousemove "$1" "$2" sleep .1 click 1; sleep "${3:-1}"; }
glisse() { local c=(mousemove "$1" "$2" mousedown 1) i; for i in $(seq 20); do c+=(mousemove $(($1 + ($3 - $1) * i / 20)) $(($2 + ($4 - $2) * i / 20)) sleep 0.012); done; xdotool "${c[@]}" mouseup 1; sleep .4; }
tape() { xdotool type --delay 30 "$1"; sleep .4; }
touche() { xdotool key "$1"; sleep 1; }
relance() { kill "$APP"; wait "$APP" 2>/dev/null; ouvrir; }
ouvrir; . "$A"
kill "$APP" "$X" "$DBUS_SESSION_BUS_PID" 2>/dev/null; wait 2>/dev/null
grep -E 'SEVERE|WARNING|Exception|ERROR' "$O/app.log" | sort | uniq -c | sort -rn | head -20
