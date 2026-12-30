#!/usr/bin/env bash
# telephone.sh <actions>     joue des actions sur le faux téléphone allumé (voir Dockerfile.telephone)
#   Dans <actions> : « photo nom », « toucher motif [s] », « clic x y [s] », « stylet x0 y0 x1 y1 », « tape texte », « lire ».
O=/app/.atelier/tel; mkdir -p $O
photo() { adb exec-out screencap -p > "$O/$1.png"; }
lire() { adb shell "uiautomator dump /sdcard/u.xml >/dev/null 2>&1; cat /sdcard/u.xml" | grep -oE '(content-desc|text)="[^"]+"[^>]*bounds="[^"]+"' | sed -E 's/" .*bounds=/" /'; }
milieu() { set -- $(lire | grep -E "$1" | head -1 | grep -oE '\[[0-9]+,[0-9]+\]\[.*' | tr -c '0-9' ' '); [ -n "$4" ] && echo "$((($1+$3)/2)) $((($2+$4)/2))"; }
toucher() { local m; m=$(milieu "$1"); if [ -n "$m" ]; then adb shell input tap $m; sleep "${2:-1.5}"; else echo "pas trouvé : $1"; fi; }
clic() { adb shell input tap "$1" "$2"; sleep "${3:-1.5}"; }
stylet() { adb shell input stylus swipe "$1" "$2" "$3" "$4" 300; sleep .4; }
tape() { adb shell input text "$1"; sleep .8; }
. "$1"
