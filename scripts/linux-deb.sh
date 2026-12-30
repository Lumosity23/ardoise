#!/usr/bin/env bash
# linux-deb.sh     après « flutter build linux », fait Ardoise-Linux.deb, à la racine du projet
#   Pour Ubuntu 24.04, Debian 13 et ceux qui en viennent (Mint 22, Pop!_OS 24.04).
set -euo pipefail
cd "$(dirname "$0")/.."
ID=com.lumosity23.ardoise APP=build/linux/x64/release/bundle D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
[ -x "$APP/ardoise" ] || { echo "Compile d'abord : flutter build linux --release"; exit 1; }
version=$(sed -n 's/^version: \(.*\)+.*/\1/p' pubspec.yaml)

P=$D/paquet
mkdir -p "$P/DEBIAN" "$P/opt" "$P/usr/bin" "$P/usr/share/applications" "$P/usr/share/doc/ardoise" \
  "$P/usr/share/pixmaps" "$P/usr/share/icons/hicolor/scalable/apps"
cp -r "$APP" "$P/opt/ardoise"
ln -s /opt/ardoise/ardoise "$P/usr/bin/ardoise"
cp assets/icon/icon_linux.png "$P/usr/share/pixmaps/$ID.png"
cp assets/icon/icon_linux.svg "$P/usr/share/icons/hicolor/scalable/apps/$ID.svg"
cp LICENSE.md "$P/usr/share/doc/ardoise/copyright"
cat > "$P/usr/share/applications/$ID.desktop" <<F
[Desktop Entry]
Type=Application
Name=Ardoise
GenericName=Notes et cours
Comment=Tes cours, tes notes, et un prof qui t'explique au tableau
Exec=/opt/ardoise/ardoise
Icon=$ID
StartupWMClass=$ID
Categories=Education;Office;
Keywords=notes;cours;tableau;stylet;
F
chmod -R u=rwX,go=rX "$P"

# ce que l'app demande au système : lu dans l'app elle-même
mkdir "$D/debian"; printf 'Source: ardoise\n\nPackage: ardoise\nArchitecture: amd64\n' > "$D/debian/control"
demande=$(cd "$D" && find paquet/opt/ardoise -type f \( -name '*.so*' -o -name ardoise \) -print0 \
  | xargs -0 dpkg-shlibdeps -O --ignore-missing-info -lpaquet/opt/ardoise/lib 2>/dev/null | sed -n 's/^shlibs:Depends=//p')
[ -n "$demande" ]
cat > "$P/DEBIAN/control" <<F
Package: ardoise
Version: ${version/-/\~}
Architecture: amd64
Maintainer: Lumosity23 <154614693+Lumosity23@users.noreply.github.com>
Installed-Size: $(du -sk "$P" | cut -f1)
Depends: $demande, xdg-user-dirs
Recommends: gnome-keyring | kwalletmanager, gstreamer1.0-plugins-good
Section: education
Priority: optional
Homepage: https://github.com/Lumosity23/ardoise
Description: Tes cours, tes notes, et un prof qui t'explique au tableau
 Des notes écrites à la main, un dossier par cours, des cartes pour réviser,
 et une IA de ton choix qui écrit et dessine sur un tableau blanc.
F
dpkg-deb --root-owner-group --build "$P" Ardoise-Linux.deb
dpkg-deb --field Ardoise-Linux.deb Version Depends
