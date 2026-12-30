#!/usr/bin/env python3
"""Essaie la mise à jour pour de vrai, sur Windows ou sur Mac.

Une vieille Ardoise est installée. Elle trouve la nouvelle (celle qui vient
d'être compilée) sur une fausse page GitHub, la télécharge et se remplace. À la
fin, c'est la nouvelle qui doit être installée et ouverte.

Seulement sur une machine d'essai : l'app installée est remplacée.
"""
import functools
import hashlib
import http.server
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ICI = pathlib.Path(__file__).resolve().parent.parent
WINDOWS = sys.platform == "win32"
PORT = 8123
if not os.environ.get("CI"):
    sys.exit("Seulement sur une machine d'essai (CI).")


def fenetres():
    if WINDOWS:
        subprocess.run(["powershell", "-Command", "Get-Process | Where-Object MainWindowTitle"
                        " | Format-Table -AutoSize Name, MainWindowTitle"])


def lancer(*commande, minutes=30):
    print("+", *commande, flush=True)
    try:
        subprocess.run([str(mot) for mot in commande], check=True, cwd=ICI, timeout=minutes * 60)
    except subprocess.TimeoutExpired:
        fenetres()  # laquelle attend un clic ?
        raise


def empreinte(chemin):
    return hashlib.sha256(chemin.read_bytes()).hexdigest() if chemin.exists() else None


if WINDOWS:
    construit = ICI / "build/windows/x64/runner/Release"
    nouveau = ICI / "installers/Ardoise-Windows.exe"
    installee = pathlib.Path(os.environ["LOCALAPPDATA"]) / "Programs/Ardoise"
    code = "data/app.so"
else:
    construit = ICI / "build/macos/Build/Products/Release/Ardoise.app"
    nouveau = ICI / "Ardoise-Mac.zip"
    installee = pathlib.Path("/Applications/Ardoise.app")
    code = "Contents/Frameworks/App.framework/Versions/A/App"
attendu = empreinte(construit / code)
assert attendu, "compile d'abord l'app"

# la fausse page GitHub, avec la nouvelle version
page = pathlib.Path(tempfile.mkdtemp())
nom = json.loads((ICI / "nouveautes.json").read_text(encoding="utf-8"))[0]["nom"]
fichiers = page / f"releases/download/v{nom}"
fichiers.mkdir(parents=True)
for autre in ("Ardoise-Android.apk", "Ardoise-Windows.exe", "Ardoise-Mac.zip"):
    (fichiers / autre).write_bytes(b"rien")
shutil.copy(nouveau, fichiers / nouveau.name)
lancer(sys.executable, "scripts/version.py", "decrire", fichiers)
derniere = page / "releases/latest/download"
derniere.mkdir(parents=True)
shutil.copy(fichiers / "version.json", derniere)
serveur = http.server.ThreadingHTTPServer(
    ("127.0.0.1", PORT),
    functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(page)),
)
threading.Thread(target=serveur.serve_forever, daemon=True).start()

# la vieille version
flutter = shutil.which("flutter")
lancer(flutter, "build", "windows" if WINDOWS else "macos", "--release",
       "-t", "scripts/essai-mise-a-jour.dart",
       f"--dart-define=ARDOISE_VERSIONS=http://127.0.0.1:{PORT}/releases")
if WINDOWS:
    vieux = pathlib.Path(tempfile.mkdtemp())
    lancer(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe", f"/O{vieux}", "/Fvieille",
           "installers/desktop_inno_script.iss")
    lancer(vieux / "vieille.exe", "/VERYSILENT", "/NORESTART", minutes=3)
    vieille_empreinte = empreinte(installee / code)
    subprocess.Popen([str(installee / "ardoise.exe")])
else:
    shutil.rmtree(installee, ignore_errors=True)
    lancer("ditto", construit, installee)
    vieille_empreinte = empreinte(installee / code)
    lancer("open", installee)
assert vieille_empreinte not in (None, attendu), "la vieille version n'est pas installée"


def ouvertes():
    if WINDOWS:
        sortie = subprocess.run(["tasklist", "/FI", "IMAGENAME eq ardoise.exe"],
                                capture_output=True, text=True).stdout
        return sortie.lower().count("ardoise.exe")
    return subprocess.run(["pgrep", "-f", str(installee / "Contents/MacOS")],
                          capture_output=True, text=True).stdout.count("\n")


debut = time.time()
while time.time() - debut < 180 and empreinte(installee / code) != attendu:
    time.sleep(1)
if empreinte(installee / code) != attendu:
    fenetres()
assert empreinte(installee / code) == attendu, "la vieille version est toujours là"
print(f"Remplacée en {time.time() - debut:.0f} s", flush=True)
time.sleep(15)
assert ouvertes() == 1, f"{ouvertes()} Ardoise ouverte(s) au lieu d'une"
print("La nouvelle version est installée et ouverte.")
