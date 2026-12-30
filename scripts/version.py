#!/usr/bin/env python3
"""Les versions d'Ardoise.

  version.py nouvelle 0.1.0-alpha.2 "Ce qui change" "Autre chose"
      change le numéro partout et ajoute les nouveautés dans nouveautes.json
  version.py verifier [v0.1.0-alpha.2]
      dit si un numéro n'est pas le même partout
  version.py nouveautes
      donne ce que la dernière version apporte
  version.py decrire <dossier>
      écrit <dossier>/version.json, que l'app lit pour se mettre à jour
"""
import datetime
import hashlib
import json
import pathlib
import re
import sys

ICI = pathlib.Path(__file__).resolve().parent.parent
NOUVEAUTES = ICI / "nouveautes.json"
FICHIERS = {
    "android": "Ardoise-Android.apk",
    "windows": "Ardoise-Windows.exe",
    "macos": "Ardoise-Mac.zip",
}
# où le numéro est écrit : le fichier, puis ce qui entoure le nom et le numéro
ENDROITS = [
    ("pubspec.yaml", r"(?m)^version: (?P<nom>\S+)\+(?P<numero>\d+)$", "version: {nom}+{numero}"),
    ("lib/data/version.dart", r"const buildNumber = (?P<numero>\d+);", "const buildNumber = {numero};"),
    ("lib/data/version.dart", r"const buildName = '(?P<nom>[^']+)';", "const buildName = '{nom}';"),
    ("installers/desktop_inno_script.iss", r'#define MyAppVersion "(?P<nom>[^"]+)"', '#define MyAppVersion "{nom}"'),
]


def lire():
    return json.loads(NOUVEAUTES.read_text(encoding="utf-8"))


def nouvelle(nom, *textes):
    if not re.fullmatch(r"\d+\.\d+\.\d+(-(alpha|beta)\.\d+)?", nom):
        sys.exit(f"« {nom} » n'est pas un nom de version, comme 0.2.0 ou 0.1.0-alpha.2")
    if not textes:
        sys.exit("Dis ce qui change : c'est ce que les gens lisent avant de mettre à jour.")
    versions = lire()
    if any(version["nom"] == nom for version in versions):
        sys.exit(f"La version {nom} existe déjà.")
    numero = versions[0]["numero"] + 1
    for fichier, motif, texte in ENDROITS:
        chemin = ICI / fichier
        ancien = chemin.read_text(encoding="utf-8")
        change, fois = re.subn(motif, texte.format(nom=nom, numero=numero), ancien)
        if fois != 1:
            sys.exit(f"Numéro introuvable dans {fichier}")
        chemin.write_text(change, encoding="utf-8")
    versions.insert(0, {
        "numero": numero, "nom": nom,
        "date": datetime.date.today().isoformat(), "textes": list(textes),
    })
    NOUVEAUTES.write_text(json.dumps(versions, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    verifier(f"v{nom}")


def verifier(etiquette=None):
    derniere = lire()[0]
    if etiquette not in (None, f"v{derniere['nom']}"):
        sys.exit(f"L'étiquette {etiquette} n'est pas la version {derniere['nom']} de nouveautes.json")
    for fichier, motif, _ in ENDROITS:
        trouve = re.search(motif, (ICI / fichier).read_text(encoding="utf-8"))
        for nom, valeur in (trouve.groupdict() if trouve else {"nom": "rien"}).items():
            if valeur != str(derniere[nom]):
                sys.exit(f"{fichier} dit {valeur}, nouveautes.json dit {derniere[nom]}")
    print(f"Version {derniere['nom']} ({derniere['numero']}) partout")


def decrire(dossier):
    versions = lire()
    fichiers = {}
    for systeme, nom in FICHIERS.items():
        chemin = pathlib.Path(dossier) / nom
        if not chemin.exists():
            sys.exit(f"Il manque {nom} : ceux qui l'ont ne pourraient plus se mettre à jour.")
        octets = chemin.read_bytes()
        fichiers[systeme] = {
            "fichier": nom, "taille": len(octets),
            "sha256": hashlib.sha256(octets).hexdigest(),
        }
    jour = datetime.datetime.now(datetime.timezone.utc)
    (pathlib.Path(dossier) / "version.json").write_text(json.dumps({
        "numero": versions[0]["numero"], "nom": versions[0]["nom"],
        "date": int(jour.timestamp() * 1000),
        "nouveautes": [{k: v[k] for k in ("numero", "textes")} for v in versions],
        "fichiers": fichiers,
    }, ensure_ascii=False), encoding="utf-8")


def nouveautes():
    print("\n".join(f"- {texte}" for texte in lire()[0]["textes"]))


if __name__ == "__main__":
    commandes = {"nouveautes": nouveautes, "nouvelle": nouvelle, "verifier": verifier, "decrire": decrire}
    if len(sys.argv) < 2 or sys.argv[1] not in commandes:
        sys.exit(__doc__)
    commandes[sys.argv[1]](*sys.argv[2:])
